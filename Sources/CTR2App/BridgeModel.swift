import AppKit
import CTR2Core
import Foundation
import Observation
import ServiceManagement

/// The app's state: the stored config, the running bridge and its status, and the log.
@MainActor @Observable
final class BridgeModel {
    let store = ConfigStore()
    private(set) var config: Config?
    private(set) var status = BridgeStatus()
    /// Why the bridge isn't running, if it should be.
    private(set) var problem: String?
    /// What happened on first launch, shown once in the window.
    private(set) var firstLaunch: ConfigStore.FirstLaunch?
    private(set) var log: [String] = []

    /// The user's choice; remembered between launches.
    var bridgeEnabled: Bool {
        didSet {
            UserDefaults.standard.set(bridgeEnabled, forKey: "bridgeEnabled")
            bridgeEnabled ? startBridge() : stopBridge()
        }
    }

    var verboseLog = false {
        didSet { Log.verbose = verboseLog }
    }

    private var bridge: Bridge?
    private let logFile = LogFile()

    init() {
        let store = self.store
        let prepared = Result { try store.prepare() }
        // A new user's Quad isn't programmed yet, and a slider read as WheelA would send the volume (and more)
        // to one end at the first turn, so a fresh start waits to be switched on.
        let fresh = (try? prepared.get()) == .startedFresh
        if fresh { UserDefaults.standard.set(false, forKey: "bridgeEnabled") }
        bridgeEnabled = UserDefaults.standard.object(forKey: "bridgeEnabled") as? Bool ?? true
        Log.printsToStdout = false
        Log.sink = { [logFile, weak self] line in
            logFile.append(line)
            Task { @MainActor in self?.appendLog(line) }
        }
        do {
            firstLaunch = try prepared.get()
            config = try store.load()
        } catch {
            problem = "Couldn't read the config: \(error.localizedDescription)"
        }
        if bridgeEnabled { startBridge() }
    }

    // MARK: - Bridge

    func startBridge() {
        guard bridge == nil, let config else { return }
        problem = nil
        do {
            let b = try Bridge(config: config)
            b.onStatus = { [weak self] s in Task { @MainActor in self?.statusChanged(s) } }
            try b.start()
            bridge = b
            status = b.status
        } catch {
            problem = error.localizedDescription
            Log.error(error.localizedDescription)
        }
    }

    private let stepDisplay = StepDisplay()

    private func statusChanged(_ s: BridgeStatus) {
        let before = status.radio?.stepPicks ?? 0
        status = s
        if let r = s.radio, r.stepPicks > before {
            stepDisplay.show(step: r.stepHz, of: config?.tuningSteps ?? [r.stepHz])
        }
    }

    func stopBridge() {
        bridge?.stop()
        bridge = nil
        status = BridgeStatus()
    }

    /// Saves a changed config (backing up the old one) and restarts the bridge with it.
    func save(_ new: Config) throws {
        try store.save(new)
        config = new
        if bridgeEnabled {
            stopBridge()
            startBridge()
        }
    }

    /// Puts an earlier config back and restarts the bridge with it.
    func restore(_ backup: URL) throws {
        try store.restore(backup)
        let restored = try store.load()
        config = restored
        if bridgeEnabled {
            stopBridge()
            startBridge()
        }
    }

    /// On quit: stop cleanly, unkeying only if the bridge keyed the radio.
    func shutdown() {
        bridge?.stop()
        bridge = nil
    }

    // MARK: - Log

    private func appendLog(_ line: String) {
        log.append(line)
        if log.count > 2000 { log.removeFirst(log.count - 2000) }
    }

    var logFileURL: URL { logFile.url }

    // MARK: - Status in words

    enum Light { case good, waiting, bad, off }

    var radioLine: (String, Light) {
        guard bridgeEnabled else { return ("Bridge switched off", .off) }
        if let problem { return (problem, .bad) }
        guard let r = status.radio else { return ("Starting…", .waiting) }
        guard let port = r.radioPort else { return ("Radio: waiting for its USB cable", .waiting) }
        guard r.radioAnswering else {
            return ("Radio: not answering on \(Self.short(port)) (switched off?)", .waiting)
        }
        var s = "Radio: " + (r.frequency.map(Self.frequency) ?? "?")
        if let m = r.mode { s += "  \(m.rawValue)" }
        return (s, .good)
    }

    var quadLine: (String, Light) {
        guard bridgeEnabled, problem == nil else { return ("Quad: –", .off) }
        if status.midiSources.isEmpty { return ("Quad: not connected", .waiting) }
        return ("Quad: \(status.midiSources.joined(separator: ", "))", .good)
    }

    var transmitting: Bool { status.radio?.transmitting == true }

    static func frequency(_ hz: Int) -> String {
        // 14.060.00 MHz, as the radio shows it.
        let mhz = hz / 1_000_000, khz = (hz / 1000) % 1000, tens = (hz % 1000) / 10
        return String(format: "%d.%03d.%02d MHz", mhz, khz, tens)
    }

    static func short(_ port: String) -> String {
        port.replacingOccurrences(of: "/dev/cu.", with: "")
    }

    static func step(_ hz: Int) -> String {
        hz >= 1000 ? (hz % 1000 == 0 ? "\(hz / 1000) kHz" : String(format: "%.1f kHz", Double(hz) / 1000)) : "\(hz) Hz"
    }
}

/// ~/Library/Logs/CTR2 Bridge/bridge.log, moved to bridge.log.1 when it passes 5 MB.
final class LogFile: @unchecked Sendable {
    let url: URL
    private let queue = DispatchQueue(label: "logfile")
    private var handle: FileHandle?

    init() {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/CTR2 Bridge", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        url = dir.appendingPathComponent("bridge.log")
    }

    func append(_ line: String) {
        let stamped = Self.day.string(from: Date()) + " " + line + "\n"
        queue.async { [self] in
            if handle == nil {
                if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
                handle = try? FileHandle(forWritingTo: url)
                _ = try? handle?.seekToEnd()
            }
            handle?.write(Data(stamped.utf8))
            if let size = try? handle?.offset(), size > 5_000_000 { rotate() }
        }
    }

    private func rotate() {
        try? handle?.close()
        handle = nil
        let old = url.appendingPathExtension("1")
        try? FileManager.default.removeItem(at: old)
        try? FileManager.default.moveItem(at: url, to: old)
    }

    /// The log lines carry the time; the file adds the UTC date.
    private static let day: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
}

/// Registers the app as a login item. Only works from the built .app bundle.
@MainActor @Observable
final class LaunchAtLogin {
    private(set) var isEnabled = false
    private(set) var needsApproval = false

    init() { reload() }

    func reload() {
        let s = SMAppService.mainApp.status
        isEnabled = s == .enabled
        needsApproval = s == .requiresApproval
    }

    func setEnabled(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            Log.error("Start at login: \(error.localizedDescription)")
        }
        reload()
        if on && needsApproval { SMAppService.openSystemSettingsLoginItems() }
    }
}
