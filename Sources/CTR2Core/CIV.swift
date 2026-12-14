import Foundation

/// Icom CI-V encoding helpers.
enum CIV {
    static let preamble: UInt8 = 0xFE
    static let end: UInt8 = 0xFD
    static let ok: UInt8 = 0xFB
    static let ng: UInt8 = 0xFA

    static func frame(to: UInt8, from: UInt8, _ body: [UInt8]) -> [UInt8] {
        [preamble, preamble, to, from] + body + [end]
    }

    /// Frequency in Hz -> 5 bytes BCD, least significant first. 14.074000 MHz -> 00 40 07 14 00
    static func encodeFrequency(_ hz: Int) -> [UInt8] {
        var v = max(0, hz)
        var out: [UInt8] = []
        for _ in 0..<5 {
            let lo = v % 10; v /= 10
            let hi = v % 10; v /= 10
            out.append(UInt8(hi << 4 | lo))
        }
        return out
    }

    static func decodeFrequency<C: Collection>(_ bytes: C) -> Int where C.Element == UInt8 {
        var hz = 0, mult = 1
        for b in bytes {
            hz += Int(b & 0x0F) * mult; mult *= 10
            hz += Int(b >> 4) * mult; mult *= 10
        }
        return hz
    }

    /// 0...255 -> 2 bytes BCD, most significant first. 128 -> 01 28
    static func encodeLevel(_ value: Int) -> [UInt8] {
        let v = min(255, max(0, value))
        return [UInt8(v / 100), UInt8(((v / 10) % 10) << 4 | (v % 10))]
    }

    static func decodeLevel(_ b0: UInt8, _ b1: UInt8) -> Int {
        Int(b0 >> 4) * 1000 + Int(b0 & 0x0F) * 100 + Int(b1 >> 4) * 10 + Int(b1 & 0x0F)
    }

    /// RIT offset -9999...+9999 Hz -> [10Hz|1Hz] [1kHz|100Hz] [sign]
    static func encodeRIT(_ hz: Int) -> [UInt8] {
        let a = min(9999, abs(hz))
        return [
            UInt8(((a / 10) % 10) << 4 | (a % 10)),
            UInt8(((a / 1000) % 10) << 4 | ((a / 100) % 10)),
            hz < 0 ? 0x01 : 0x00,
        ]
    }

    static func decodeRIT(_ b: [UInt8]) -> Int {
        guard b.count >= 3 else { return 0 }
        let v = Int(b[0] & 0x0F) + Int(b[0] >> 4) * 10 + Int(b[1] & 0x0F) * 100 + Int(b[1] >> 4) * 1000
        return b[2] == 0x01 ? -v : v
    }
}

/// Talks CI-V over a serial port: the IC-7300 MK2 USB (B) virtual COM port (recommended),
/// or a CI-V cable on the REMOTE jack.
///
/// If the port isn't there (radio off, cable out) or goes away while running, the link waits and
/// reopens it when it comes back, then reports `onConnectionChange(true)`.
final class CIVSerialLink: RadioLink {
    var onUpdate: ((RadioUpdate) -> Void)?
    var onConnectionChange: ((Bool) -> Void)?
    let catalogue: CIVCatalogue

    /// What the config says: a path, or "auto".
    private let portSetting: String
    private let usbSerial: String?
    /// The port in use, or last used. For "auto" it's found again on every open.
    private var path: String
    private let baud: Int
    private let radio: UInt8
    private let me: UInt8
    /// The open port, or -1 while waiting for it. Only touched on `io`.
    private var fd: Int32 = -1
    private var readSource: DispatchSourceRead?
    /// Every read, write, open and close happens here, one at a time.
    private let io = DispatchQueue(label: "civ.io")
    private var retryTimer: DispatchSourceTimer?
    private var stopped = false
    private var lastRetryProblem: String?
    private var rx: [UInt8] = []
    private var warned = Set<String>()
    /// How often to look for the port while it's missing.
    var retryInterval: TimeInterval = 2

    /// Lists the serial ports, for "auto". Tests replace it.
    var listPorts: () -> [USBSerialPort] = USBSerialPort.all

    static let auto = "auto"

    init(port: String, usbSerial: String? = nil, baud: Int, radioAddress: UInt8, controllerAddress: UInt8,
         catalogue: CIVCatalogue = .ic7300MK2) {
        self.catalogue = catalogue
        self.portSetting = port
        self.usbSerial = usbSerial
        self.path = port
        self.baud = baud
        self.radio = radioAddress
        self.me = controllerAddress
    }

    /// Opens the port. If it isn't there yet, logs that and waits for it rather than failing.
    /// Throws for other problems (in use by another program, can't be configured).
    func start() throws {
        try io.sync {
            switch openPort() {
            case .opened:
                return
            case .missing(let why):
                Log.info("CI-V: \(portSetting == Self.auto ? "radio" : path) isn't there (\(why)). Waiting for the radio: check its USB cable.")
                lastRetryProblem = why
                startRetrying()
            case .failed(let why):
                throw NSError(domain: "CTR2Bridge", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: "Could not open \(path): \(why)"])
            }
        }
    }

    private enum OpenResult { case opened, missing(String), failed(String) }

    func stop() {
        io.sync {
            retryTimer?.cancel()
            retryTimer = nil
            readSource?.cancel()          // closes the file descriptor
            readSource = nil
            fd = -1
            stopped = true
        }
    }

    var connectedTo: String? { io.sync { fd >= 0 ? path : nil } }

    /// On `io`. Opens and configures the port and starts reading.
    private func openPort() -> OpenResult {
        if portSetting.caseInsensitiveCompare(Self.auto) == .orderedSame {
            switch IcomPortFinder.usbB(in: listPorts(), serial: usbSerial) {
            case .success(let found):
                if found.path != path { Log.info("CI-V: found \(found.radio), USB (B) is \(found.path)") }
                path = found.path
            case .failure(.severalRadios(let names)):
                return .failed(IcomPortFinder.Failure.severalRadios(names).description)
            case .failure(.noUSBB(let name)):
                return .failed(IcomPortFinder.Failure.noUSBB(name).description)
            case .failure(let why):
                return .missing(why.description)
            }
        }
        let f = open(path, O_RDWR | O_NOCTTY | O_NONBLOCK)
        guard f >= 0 else {
            let e = errno, why = String(cString: strerror(e))
            switch e {
            case ENOENT, ENXIO, ENODEV: return .missing(why)
            case EBUSY: return .failed("in use by another program (SDR-Control, a logger, WSJT-X?)")
            default: return .failed(why)
            }
        }
        var t = termios()
        tcgetattr(f, &t)
        cfmakeraw(&t)
        cfsetspeed(&t, speed_t(baud))
        t.c_cflag |= tcflag_t(CLOCAL | CREAD)
        t.c_cflag &= ~tcflag_t(CCTS_OFLOW | CRTS_IFLOW)   // no hardware flow control
        guard tcsetattr(f, TCSANOW, &t) == 0 else {
            close(f)
            return .failed("could not set \(baud) baud")
        }
        tcflush(f, TCIOFLUSH)

        fd = f
        rx.removeAll()
        let src = DispatchSource.makeReadSource(fileDescriptor: f, queue: io)
        src.setEventHandler { [weak self] in self?.readAvailable() }
        src.setCancelHandler { close(f) }
        src.resume()
        readSource = src
        Log.info("CI-V: opened \(path) at \(baud) baud, radio \(String(format: "%02X", radio)), controller \(String(format: "%02X", me))")
        return .opened
    }

    /// On `io`. The port has gone (radio switched off, cable pulled): close it and wait for it to return.
    private func lost(_ why: String) {
        guard fd >= 0, !stopped else { return }
        readSource?.cancel()          // closes the file descriptor
        readSource = nil
        fd = -1
        rx.removeAll()
        Log.info("CI-V: lost \(path) (\(why)). Waiting for the radio to come back…")
        lastRetryProblem = why
        onConnectionChange?(false)
        startRetrying()
    }

    /// On `io`. Tries to reopen the port every `retryInterval` seconds until it works.
    private func startRetrying() {
        guard retryTimer == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: io)
        t.schedule(deadline: .now() + retryInterval, repeating: retryInterval)
        t.setEventHandler { [weak self] in
            guard let self else { return }
            switch self.openPort() {
            case .opened:
                self.retryTimer?.cancel()
                self.retryTimer = nil
                self.lastRetryProblem = nil
                Log.info("CI-V: the radio is back on \(self.path)")
                self.onConnectionChange?(true)
            case .missing(let why), .failed(let why):
                // Say so once each time the reason changes, not every couple of seconds.
                if why != self.lastRetryProblem {
                    self.lastRetryProblem = why
                    Log.info("CI-V: still waiting for the radio (\(why))")
                }
            }
        }
        t.resume()
        retryTimer = t
    }

    /// Whether a write or read error means the device itself has gone.
    private static func meansPortGone(_ e: Int32) -> Bool {
        [ENXIO, EIO, ENODEV, EBADF, EPIPE].contains(e)
    }

    // MARK: - Sending

    private func send(_ body: [UInt8]) {
        let bytes = CIV.frame(to: radio, from: me, body)
        io.async { [self] in
            guard fd >= 0 else { return }      // waiting for the port: nothing to send to
            Log.debug("CI-V >> \(bytes.hex)")
            var written = 0
            while written < bytes.count {
                let n = bytes[written...].withUnsafeBufferPointer { write(fd, $0.baseAddress, $0.count) }
                if n > 0 { written += n; continue }
                let e = errno
                if e == EAGAIN || e == EINTR { usleep(1000); continue }
                if Self.meansPortGone(e) { lost(String(cString: strerror(e))) }
                else { Log.error("CI-V write failed: \(String(cString: strerror(e)))") }
                return
            }
            // Leave a short gap between frames (CI-V on the REMOTE jack is a shared half-duplex bus).
            usleep(12_000)
        }
    }

    func requestState(features: [String]) {
        for body in Self.stateQueries(features: features, catalogue: catalogue) { send(body) }
    }

    /// The commands a full poll sends, in order.
    static func stateQueries(features: [String], catalogue: CIVCatalogue) -> [[UInt8]] {
        var out: [[UInt8]] = [[0x03], [0x04]]                  // frequency, mode
        for id in features { if let body = catalogue[id]?.readBody { out.append(body) } }
        out += [[0x21, 0x00], [0x21, 0x01], [0x21, 0x02]]      // RIT offset, RIT on/off, ΔTX on/off
        return out
    }

    func requestFrequencyAndMode() {
        send([0x03])
        send([0x04])
    }

    func setFrequency(_ hz: Int) { send([0x05] + CIV.encodeFrequency(hz)) }

    func setMode(_ mode: RadioMode, filter: Int?) {
        if let f = filter { send([0x06, mode.civCode, UInt8(min(3, max(1, f)))]) }
        else { send([0x06, mode.civCode]) }
    }

    func set(_ id: String, _ value: Int) {
        guard let f = catalogue[id] else { unknown(id); return }
        send(f.setBody(value))
    }

    func read(_ id: String) {
        guard let f = catalogue[id] else { unknown(id); return }
        if let body = f.readBody { send(body) }
    }

    private func unknown(_ id: String) {
        if warned.insert(id).inserted { Log.error("CI-V: \"\(id)\" isn't in this radio's catalogue") }
    }

    func setRITOffset(_ hz: Int) { send([0x21, 0x00] + CIV.encodeRIT(hz)) }
    func setRITEnabled(_ on: Bool) { send([0x21, 0x01, on ? 0x01 : 0x00]) }
    // Icom radios keep one offset for both RIT and ΔTX, so XIT writes the same register.
    func setXITOffset(_ hz: Int) { setRITOffset(hz) }
    func setXITEnabled(_ on: Bool) { send([0x21, 0x02, on ? 0x01 : 0x00]) }
    func setPTT(_ on: Bool) { send([0x1C, 0x00, on ? 0x01 : 0x00]) }
    func sendRaw(_ body: [UInt8]) { send(body) }

    /// Used at shutdown: write an unkey frame immediately, bypassing the queue.
    func forceUnkey() {
        io.sync {
            guard fd >= 0 else { return }
            let bytes = CIV.frame(to: radio, from: me, [0x1C, 0x00, 0x00])
            _ = bytes.withUnsafeBufferPointer { write(fd, $0.baseAddress, $0.count) }
            tcdrain(fd)
        }
    }

    // MARK: - Receiving

    private func readAvailable() {
        var buf = [UInt8](repeating: 0, count: 512)
        guard fd >= 0 else { return }
        let n = buf.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, 512) }
        if n == 0 { lost("the port closed"); return }
        if n < 0 {
            let e = errno
            if Self.meansPortGone(e) { lost(String(cString: strerror(e))) }
            return
        }
        rx.append(contentsOf: buf[0..<n])
        parseFrames()
    }

    private func parseFrames() {
        while true {
            guard let start = rx.firstIndex(of: CIV.preamble) else { rx.removeAll(); return }
            if start > 0 { rx.removeFirst(start) }
            guard let endIdx = rx.firstIndex(of: CIV.end) else {
                if rx.count > 256 { rx.removeAll() }   // junk
                return
            }
            var frame = Array(rx[0...endIdx])
            rx.removeFirst(endIdx + 1)
            while frame.count > 1 && frame[0] == CIV.preamble && frame[1] == CIV.preamble && frame.count > 2 && frame[2] == CIV.preamble {
                frame.removeFirst()  // extra FE bytes
            }
            handle(frame)
        }
    }

    private func handle(_ frame: [UInt8]) {
        // FE FE to from cmd [data...] FD
        guard frame.count >= 6, frame[0] == CIV.preamble, frame[1] == CIV.preamble else { return }
        let to = frame[2], from = frame[3]
        // Ignore our own frames echoed on the bus, and traffic between other devices.
        guard from == radio, to == me || to == 0x00 else { return }
        Log.debug("CI-V << \(frame.hex)")
        let body = Array(frame[4..<(frame.count - 1)])
        if body == [CIV.ng] { Log.debug("CI-V: radio rejected a command (NG)") }
        for u in Self.decode(body, catalogue: catalogue) { onUpdate?(u) }
    }

    /// Turns a reply body (command, sub-command and data; no preamble, addresses or FD) into updates.
    static func decode(_ body: [UInt8], catalogue: CIVCatalogue) -> [RadioUpdate] {
        guard let cmd = body.first else { return [] }
        let data = Array(body.dropFirst())
        switch cmd {
        case 0x00, 0x03:
            return data.count >= 5 ? [.frequency(CIV.decodeFrequency(data.prefix(5)))] : []
        case 0x01, 0x04:
            guard let first = data.first, let m = RadioMode(civCode: first) else { return [] }
            return [.mode(m, filter: data.count > 1 ? Int(data[1]) : nil)]
        case 0x21:
            if data.first == 0x00, data.count >= 4 { return [.ritOffset(CIV.decodeRIT(Array(data[1...])))] }
            if data.first == 0x01, data.count >= 2 { return [.ritEnabled(data[1] == 0x01)] }
            if data.first == 0x02, data.count >= 2 { return [.xitEnabled(data[1] == 0x01)] }
            return []
        case CIV.ok, CIV.ng:
            return []
        default:
            guard let m = catalogue.match(reply: body) else { return [] }
            return [.feature(m.feature.id, m.value)]
        }
    }
}
