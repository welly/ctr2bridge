import Foundation
import Network

/// Alternative link: a Hamlib rigctld (or anything speaking its protocol) that already owns the radio.
/// Supports the core controls (see `hamlib`); everything else in the catalogue is CI-V only.
final class RigctldLink: RadioLink {
    var onUpdate: ((RadioUpdate) -> Void)?
    var onConnectionChange: ((Bool) -> Void)?   // not used: rigctld keeps the radio connection itself
    /// Value kinds and names come from the Icom catalogue; only the ids in `hamlib` below can be used.
    let catalogue: CIVCatalogue = .ic7300MK2

    private let host: String
    private let port: UInt16
    private var conn: NWConnection?
    private let queue = DispatchQueue(label: "rigctld")
    private var buffer = ""
    private var pending: [(String) -> Void] = []   // one handler per command, FIFO
    private var responseLines: [String] = []
    private var warned = Set<String>()

    init(host: String, port: Int) {
        self.host = host
        self.port = UInt16(port)
    }

    func start() throws {
        let c = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
        c.stateUpdateHandler = { [host, port] state in
            switch state {
            case .ready: Log.info("rigctld: connected to \(host):\(port)")
            case .failed(let e): Log.error("rigctld: \(e)")
            default: break
            }
        }
        c.start(queue: queue)
        conn = c
        receive()
    }

    func stop() {
        queue.sync { conn?.cancel(); conn = nil }
    }

    var connectedTo: String? {
        queue.sync { conn?.state == .ready ? "\(host):\(port)" : nil }
    }

    private func receive() {
        conn?.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, done, err in
            guard let self else { return }
            if let data, let s = String(data: data, encoding: .utf8) {
                self.buffer += s
                self.processLines()
            }
            if done || err != nil { Log.error("rigctld: connection closed"); return }
            self.receive()
        }
    }

    private func processLines() {
        while let nl = buffer.firstIndex(of: "\n") {
            let line = String(buffer[..<nl]).trimmingCharacters(in: .whitespacesAndNewlines)
            buffer.removeSubrange(...nl)
            if line.hasPrefix("RPRT") {
                // End of an extended response: hand the value line (the last "Key: value" line) to the handler.
                let handler = pending.isEmpty ? nil : pending.removeFirst()
                let lines = responseLines
                responseLines = []
                handler?(lines.joined(separator: "\n"))
            } else if !line.isEmpty {
                responseLines.append(line)
            }
        }
    }

    /// Commands use the "+" extended-response prefix so every reply ends with an RPRT line.
    private func command(_ cmd: String, handler: @escaping (String) -> Void = { _ in }) {
        queue.async { [weak self] in
            guard let self, let conn = self.conn else { return }
            self.pending.append(handler)
            Log.debug("rigctld >> +\(cmd)")
            conn.send(content: ("+" + cmd + "\n").data(using: .utf8), completion: .contentProcessed { _ in })
        }
    }

    private static func value(_ response: String, key: String) -> String? {
        for line in response.split(separator: "\n") {
            let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2, parts[0].caseInsensitiveCompare(key) == .orderedSame { return parts[1] }
        }
        return nil
    }

    /// How each supported catalogue id maps to Hamlib. Levels are 0...1 floats in Hamlib, except key speed (WPM).
    private enum Hamlib {
        case level(String)
        case keySpeed
        case function(String)
        case split
        case tune
    }

    private static let hamlib: [String: Hamlib] = [
        "afGain": .level("AF"),
        "rfGain": .level("RF"),
        "rfPower": .level("RFPOWER"),
        "nrLevel": .level("NR"),
        "keySpeed": .keySpeed,
        "noiseBlanker": .function("NB"),
        "noiseReduction": .function("NR"),
        "split": .split,
        "atuTune": .tune,
    ]

    private static func hamlibMode(_ m: RadioMode) -> String {
        switch m {
        case .CWR: return "CWR"
        case .RTTYR: return "RTTYR"
        default: return m.rawValue
        }
    }

    private func unsupported(_ what: String) {
        if warned.insert(what).inserted { Log.info("rigctld link: \(what) is not supported (CI-V link only)") }
    }

    func requestState(features: [String]) {
        requestFrequencyAndMode()
        for id in features where Self.hamlib[id] != nil { read(id) }
        command("j") { [weak self] r in
            if let v = Self.value(r, key: "RIT").flatMap(Int.init) { self?.onUpdate?(.ritOffset(v)) }
        }
    }

    func requestFrequencyAndMode() {
        command("f") { [weak self] r in
            if let v = Self.value(r, key: "Frequency").flatMap(Double.init) { self?.onUpdate?(.frequency(Int(v))) }
        }
        command("m") { [weak self] r in
            guard let s = Self.value(r, key: "Mode") else { return }
            let mode = RadioMode.allCases.first { Self.hamlibMode($0) == s }
            if let mode { self?.onUpdate?(.mode(mode, filter: nil)) }
        }
    }

    func setFrequency(_ hz: Int) { command("F \(hz)") }

    func setMode(_ mode: RadioMode, filter: Int?) {
        if filter != nil { unsupported("filter selection") }
        command("M \(Self.hamlibMode(mode)) 0")
    }

    func set(_ id: String, _ value: Int) {
        switch Self.hamlib[id] {
        case .level(let name)?: command(String(format: "L %@ %.3f", name, Double(value) / 255))
        case .keySpeed?: command("L KEYSPD \(6 + Int((Double(value) * 42 / 255).rounded()))")
        case .function(let name)?: command("U \(name) \(value == 0 ? 0 : 1)")
        case .split?: command("S \(value == 0 ? 0 : 1) VFOB")
        case .tune?: command("G TUNE")
        case nil: unsupported(id)
        }
    }

    func read(_ id: String) {
        switch Self.hamlib[id] {
        case .level(let name)?:
            command("l \(name)") { [weak self] r in
                guard let v = Self.value(r, key: name).flatMap(Double.init) else { return }
                self?.onUpdate?(.feature(id, Int((v * 255).rounded())))
            }
        case .keySpeed?:
            command("l KEYSPD") { [weak self] r in
                guard let v = Self.value(r, key: "KEYSPD").flatMap(Double.init) else { return }
                self?.onUpdate?(.feature(id, Int(((v - 6) * 255 / 42).rounded())))
            }
        case .function(let name)?:
            command("u \(name)") { [weak self] r in
                if let v = Self.value(r, key: name).flatMap(Int.init) { self?.onUpdate?(.feature(id, v == 0 ? 0 : 1)) }
            }
        case .split?:
            command("s") { [weak self] r in
                if let v = Self.value(r, key: "Split").flatMap(Int.init) { self?.onUpdate?(.feature(id, v == 0 ? 0 : 1)) }
            }
        case .tune?, nil:
            break
        }
    }

    func setRITOffset(_ hz: Int) { command("J \(hz)") }
    func setRITEnabled(_ on: Bool) { command("U RIT \(on ? 1 : 0)") }
    func setXITOffset(_ hz: Int) { command("Z \(hz)") }
    func setXITEnabled(_ on: Bool) { command("U XIT \(on ? 1 : 0)") }
    func setPTT(_ on: Bool) { command("T \(on ? 1 : 0)") }
    func sendRaw(_ body: [UInt8]) { unsupported("raw CI-V (\"civ\")") }
}
