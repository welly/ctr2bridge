import Foundation

/// A byte stream XModem can run over: the Quad's serial port, or a fake in tests.
public protocol XModemPort: AnyObject {
    /// Up to `max` bytes, waiting at most `timeout` seconds for the first. Empty on timeout.
    func read(max: Int, timeout: TimeInterval) throws -> [UInt8]
    func write(_ bytes: [UInt8]) throws
}

public enum XModemError: Error, LocalizedError, Equatable {
    case noSender
    case timedOut
    case cancelled
    case tooManyErrors
    case noReceiver

    public var errorDescription: String? {
        switch self {
        case .noSender: return "Nothing was sent. Choose export on the Quad while this is waiting."
        case .timedOut: return "The transfer stopped part-way."
        case .cancelled: return "The Quad cancelled the transfer."
        case .tooManyErrors: return "Too many damaged blocks; the transfer was abandoned."
        case .noReceiver: return "The Quad didn't ask for the file (no NAK)."
        }
    }
}

/// XModem as the CTR2-Dial firmware speaks it: the **checksum** variant (the receiver starts with NAK; each
/// packet is SOH, block, ~block, 128 data bytes, one-byte sum). The Quad repeats block 1 and cancels if the
/// receiver asks for CRC with 'C', so CRC isn't offered.
public enum XModem {
    static let SOH: UInt8 = 0x01, EOT: UInt8 = 0x04, ACK: UInt8 = 0x06, NAK: UInt8 = 0x15, CAN: UInt8 = 0x18
    static let pad: UInt8 = 0x1A
    static let blockSize = 128

    /// Receive one file. Keeps asking (NAK every 3 s) for up to `startTimeout` seconds, so it can be started
    /// before the Quad's export is chosen; the Quad starts sending as soon as it is, and gives up within
    /// seconds if nobody answers. Bytes before the first packet (the Quad's screen redraws, a cancel left over
    /// from an earlier attempt) are ignored. Trailing padding (0x1A) is removed.
    public static func receive(on port: XModemPort, startTimeout: TimeInterval = 180,
                               progress: ((Int) -> Void)? = nil) throws -> [UInt8] {
        var buf: [UInt8] = []
        var out: [UInt8] = []
        var expected: UInt8 = 1
        var started = false
        var errors = 0
        let start = Date()
        var lastNAK = Date.distantPast

        /// Make sure `buf` holds at least `n` bytes.
        func need(_ n: Int, within t: TimeInterval) throws -> Bool {
            let end = Date().addingTimeInterval(t)
            while buf.count < n {
                let left = end.timeIntervalSinceNow
                if left <= 0 { return false }
                buf += try port.read(max: 4096, timeout: min(left, 0.2))
            }
            return true
        }

        while true {
            if !started {
                if Date().timeIntervalSince(start) > startTimeout { throw XModemError.noSender }
                if Date().timeIntervalSince(lastNAK) >= 3 { try port.write([NAK]); lastNAK = Date() }
                if !(try need(1, within: 0.5)) { continue }
            } else if !(try need(1, within: 15)) {
                throw XModemError.timedOut
            }
            let head = buf[0]
            switch head {
            case SOH:
                guard try need(4 + blockSize, within: started ? 15 : 3) else {
                    if started { throw XModemError.timedOut }
                    buf.removeFirst(); continue
                }
                started = true
                let block = buf[1], inverse = buf[2]
                let data = Array(buf[3..<(3 + blockSize)])
                let sum = buf[3 + blockSize]
                buf.removeFirst(4 + blockSize)
                guard block ^ inverse == 0xFF, checksum(data) == sum else {
                    errors += 1
                    if errors > 10 { try port.write([CAN, CAN, CAN]); throw XModemError.tooManyErrors }
                    try port.write([NAK]); continue
                }
                if block == expected {
                    out += data
                    expected &+= 1
                    progress?(out.count / blockSize)
                }
                // A repeat of the previous block (our ACK was lost) is acknowledged and dropped.
                try port.write([ACK])
            case EOT where started:
                try port.write([ACK])
                while out.last == pad { out.removeLast() }
                return out
            case CAN where started:
                throw XModemError.cancelled
            default:
                buf.removeFirst()   // noise before the first packet
            }
        }
    }

    /// Send one file. Waits up to `startTimeout` seconds for the receiver's NAK; other bytes before it (the
    /// Quad's screen text) are passed to `heard` and otherwise ignored. 'C' (a CRC request) isn't supported.
    public static func send(_ data: [UInt8], on port: XModemPort, startTimeout: TimeInterval = 60,
                            heard: (([UInt8]) -> Void)? = nil,
                            progress: ((Int, Int) -> Void)? = nil) throws {
        /// The first of `wanted` to arrive within `t` seconds; everything else goes to `heard`.
        func waitFor(_ wanted: Set<UInt8>, _ t: TimeInterval) throws -> UInt8? {
            let end = Date().addingTimeInterval(t)
            while end.timeIntervalSinceNow > 0 {
                let got = try port.read(max: 256, timeout: min(end.timeIntervalSinceNow, 0.2))
                if let i = got.firstIndex(where: wanted.contains) {
                    if i > 0 { heard?(Array(got[..<i])) }
                    return got[i]
                }
                if !got.isEmpty { heard?(got) }
            }
            return nil
        }
        switch try waitFor([NAK, CAN], startTimeout) {
        case NAK?: break
        case CAN?: throw XModemError.cancelled
        default: throw XModemError.noReceiver
        }
        let blocks = stride(from: 0, to: max(data.count, 1), by: blockSize).map { i -> [UInt8] in
            var b = Array(data[i..<min(i + blockSize, data.count)])
            b += [UInt8](repeating: pad, count: blockSize - b.count)
            return b
        }
        for (i, payload) in blocks.enumerated() {
            let n = UInt8((i + 1) & 0xFF)
            let packet = [SOH, n, ~n] + payload + [checksum(payload)]
            var tries = 0
            while true {
                try port.write(packet)
                let reply = try waitFor([ACK, NAK, CAN], 10)
                if reply == ACK { break }
                if reply == CAN { throw XModemError.cancelled }
                tries += 1
                if tries > 10 { try port.write([CAN, CAN, CAN]); throw XModemError.tooManyErrors }
            }
            progress?(i + 1, blocks.count)
        }
        for _ in 0..<10 {
            try port.write([EOT])
            if try waitFor([ACK, NAK, CAN], 5) == ACK { return }
        }
        throw XModemError.timedOut
    }

    static func checksum(_ data: [UInt8]) -> UInt8 {
        UInt8(data.reduce(0) { ($0 + Int($1)) & 0xFF })
    }
}
