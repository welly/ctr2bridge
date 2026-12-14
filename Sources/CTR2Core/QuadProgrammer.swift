import Foundation

/// Backing up and programming the Quad over its own serial port: the steps behind `ctr2bridge quad …` and the
/// app's Program Quad sheet. Every call blocks while it waits for the Quad, so run them off the main thread.
public enum QuadProgrammer {
    /// The only firmware whose settings files have been worked out.
    public static let knownFirmware = "v3.00.00"
    /// The Quad's USB product name.
    public static let productName = "M5STACK_DIAL"

    /// The Quad's serial port (its settings terminal), found by its USB product name.
    public static func findPort(in ports: [USBSerialPort] = USBSerialPort.all()) -> String? {
        ports.first { $0.productName == productName }?.path
    }

    /// Opens the Quad's serial port: `port` if given (or "auto"), else the one found.
    public static func open(_ port: String? = nil) throws -> QuadSerialPort {
        if let port, port.caseInsensitiveCompare("auto") != .orderedSame { return try QuadSerialPort(path: port) }
        guard let found = findPort() else { throw QuadProgrammerError.noQuad }
        return try QuadSerialPort(path: found)
    }

    /// Receives an export. Start it first; the Quad sends as soon as export is chosen on its Settings page.
    /// `progress` gets the number of blocks so far.
    public static func export(on port: XModemPort, startTimeout: TimeInterval = 180,
                              progress: ((Int) -> Void)? = nil) throws -> (data: [UInt8], settings: QuadSettings) {
        let data = try XModem.receive(on: port, startTimeout: startTimeout, progress: progress)
        return (data, try QuadSettings(bytes: data))
    }

    /// Checks a settings file before it's sent: parses, known firmware, sensible size.
    @discardableResult
    public static func checkForImport(_ data: [UInt8]) throws -> QuadSettings {
        guard data.count < 64 * 1024 else { throw QuadProgrammerError.tooBig }
        let settings = try QuadSettings(bytes: data)
        guard settings.version == knownFirmware else { throw QuadProgrammerError.unknownFirmware(settings.version) }
        return settings
    }

    /// Sends a settings file. Start it first, then choose import on the Quad's Settings page.
    /// `progress` gets (blocks sent, total). Returns what the Quad showed afterwards ("Settings have been
    /// imported from PC"). On failure throws `QuadProgrammerError.importFailed` with what the Quad said.
    public static func importSettings(_ data: [UInt8], on port: XModemPort, startTimeout: TimeInterval = 180,
                                      progress: ((Int, Int) -> Void)? = nil) throws -> String {
        try checkForImport(data)
        var heard: [UInt8] = []
        do {
            try XModem.send(data, on: port, startTimeout: startTimeout, heard: { heard += $0 }, progress: progress)
        } catch {
            if case QuadPortError.cancelled = error { throw error }
            throw QuadProgrammerError.importFailed(error.localizedDescription,
                                                   quadSaid: screenText(heard).split(separator: "\n").suffix(12).joined(separator: "\n"))
        }
        var after: [UInt8] = []
        let end = Date().addingTimeInterval(3)
        while end.timeIntervalSinceNow > 0 { after += (try? port.read(max: 4096, timeout: 0.3)) ?? [] }
        return screenText(after)
    }

    /// What to send: the config's layout written into a fresh export (and the map renamed, if asked).
    /// Throws `QuadLayoutError.problems` if the config can't be written, or `QuadProgrammerError.badMapName`.
    public static func prepare(_ config: Config, onto export: QuadSettings, clearUnusedPresses: Bool,
                               mapName: String? = nil) throws -> QuadLayoutResult {
        var result = try export.applying(config, clearUnusedPresses: clearUnusedPresses)
        if let mapName, mapName != result.settings.mapName {
            guard QuadSettings.isValidMapName(mapName) else { throw QuadProgrammerError.badMapName(mapName) }
            let old = result.settings.mapName ?? "?"
            try result.settings.setMapName(mapName)
            result.changes.append("Map name: \(old) → \(mapName)")
        }
        return result
    }

    /// Saves an export into `folder` as quad-<UTC time>.ctr2, never overwriting. Returns where.
    public static func saveBackup(_ data: [UInt8], in folder: URL) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd'T'HHmmss'Z'"
        let stamp = f.string(from: Date())
        var url = folder.appendingPathComponent("quad-\(stamp).ctr2")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("quad-\(stamp)-\(n).ctr2"); n += 1
        }
        try Data(data).write(to: url, options: .withoutOverwriting)
        return url
    }

    /// The Quad's screen text from raw terminal bytes: escape sequences and control characters removed.
    public static func screenText(_ bytes: [UInt8]) -> String {
        let s = String(decoding: bytes, as: UTF8.self)
            .replacingOccurrences(of: "\u{1B}\\[[0-9;?]*[A-Za-z]", with: "\n", options: .regularExpression)
        return s.components(separatedBy: .newlines)
            .map { $0.filter { $0.isASCII && !$0.isNewline && ($0.asciiValue! >= 0x20) }.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.allSatisfy { $0 == "=" } }
            .joined(separator: "\n")
    }
}

public enum QuadProgrammerError: Error, LocalizedError, Equatable {
    case noQuad
    case tooBig
    case unknownFirmware(String?)
    case importFailed(String, quadSaid: String)
    case badMapName(String)

    public var errorDescription: String? {
        switch self {
        case .noQuad:
            return "The Quad's serial port isn't there. Check its USB cable (Bluetooth MIDI alone isn't enough)."
        case .tooBig:
            return "That file is too big to be a Quad settings file."
        case .unknownFirmware(let v):
            return "That file is for firmware \(v ?? "?"); settings files have only been worked out for \(QuadProgrammer.knownFirmware)."
        case .badMapName(let n):
            return "\"\(n)\" can't be the map name: use 1 to 8 letters, digits, spaces or - _ . /"
        case .importFailed(let why, let said):
            return said.isEmpty ? "\(why). Nothing was changed on the Quad unless it says otherwise."
                                : "\(why). The Quad said:\n\(said)"
        }
    }
}
