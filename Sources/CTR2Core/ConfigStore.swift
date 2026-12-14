import Foundation

/// Keeps the bridge's config where it can't easily be deleted by accident, with a backup of every
/// earlier version:
///
///     ~/Library/Application Support/CTR2 Bridge/
///         config.json
///         Backups/config-2026-12-14T194500.123Z.json   (newest `maxBackups` kept)
///         Quad Backups/                                 (exports of the Quad's own settings)
public final class ConfigStore {
    public let folder: URL
    public var configURL: URL { folder.appendingPathComponent("config.json") }
    public var backupsURL: URL { folder.appendingPathComponent("Backups", isDirectory: true) }
    public var quadBackupsURL: URL { folder.appendingPathComponent("Quad Backups", isDirectory: true) }
    public var maxBackups = 50

    public static var defaultFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CTR2 Bridge", isDirectory: true)
    }

    /// The config the command line used before the app: imported (copied, never moved) on first launch.
    public static var legacyConfigURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("ctr2.json")
    }

    public init(folder: URL = ConfigStore.defaultFolder) {
        self.folder = folder
    }

    public var exists: Bool { FileManager.default.fileExists(atPath: configURL.path) }

    /// What `prepare` did.
    public enum FirstLaunch: Equatable {
        case alreadyThere
        case imported(from: String)
        case startedFresh
    }

    /// Makes sure there's a config: if not, copies `legacy` (normally ~/ctr2.json) when it exists and
    /// is a valid config, otherwise writes `Config.starter`.
    @discardableResult
    public func prepare(importing legacy: URL? = ConfigStore.legacyConfigURL) throws -> FirstLaunch {
        try makeFolders()
        if exists { return .alreadyThere }
        if let legacy, let data = try? Data(contentsOf: legacy),
           (try? JSONDecoder().decode(Config.self, from: data)) != nil {
            // Copy the file as it is, so nothing in it is lost (comments in names, formatting).
            try data.write(to: configURL, options: .atomic)
            Log.info("Config: imported \(legacy.path) into \(configURL.path) (the original is untouched)")
            return .imported(from: legacy.path)
        }
        try write(Self.encode(.starter))
        Log.info("Config: started a new one at \(configURL.path)")
        return .startedFresh
    }

    public func load() throws -> Config {
        try JSONDecoder().decode(Config.self, from: Data(contentsOf: configURL))
    }

    /// Saves the config. The version it replaces goes to Backups first (unless nothing changed).
    public func save(_ config: Config) throws {
        try makeFolders()
        let data = try Self.encode(config)
        if let old = try? Data(contentsOf: configURL) {
            if old == data { return }
            try backUp(old)
        }
        try write(data)
    }

    /// Earlier versions, newest first.
    public func backups() -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: backupsURL, includingPropertiesForKeys: nil)) ?? []
        return urls.filter { $0.lastPathComponent.hasPrefix("config-") && $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    /// Puts a backup back. The current config is backed up first, so a restore can be undone.
    public func restore(_ backup: URL) throws {
        let data = try Data(contentsOf: backup)
        _ = try JSONDecoder().decode(Config.self, from: data)     // refuse anything that isn't a config
        if let old = try? Data(contentsOf: configURL), old != data { try backUp(old) }
        try write(data)
    }

    // MARK: -

    public static func encode(_ config: Config) throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try e.encode(config)
    }

    private func makeFolders() throws {
        for url in [folder, backupsURL, quadBackupsURL] {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
    }

    private func write(_ data: Data) throws {
        try data.write(to: configURL, options: .atomic)
    }

    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd'T'HHmmss.SSS'Z'"
        return f
    }()

    private func backUp(_ data: Data) throws {
        var name = "config-\(Self.stamp.string(from: Date())).json"
        var n = 2
        while FileManager.default.fileExists(atPath: backupsURL.appendingPathComponent(name).path) {
            name = "config-\(Self.stamp.string(from: Date()))-\(n).json"; n += 1
        }
        try data.write(to: backupsURL.appendingPathComponent(name), options: .atomic)
        for old in backups().dropFirst(maxBackups) { try? FileManager.default.removeItem(at: old) }
    }
}

extension Config {
    /// A config to start from: the measured Quad layout (VFO, volume, RIT, XIT, PTT) and the radio found
    /// by itself. The same as config.example.json (a test checks).
    public static var starter: Config {
        func cc(_ n: Int) -> MIDIMatch { MIDIMatch(type: .cc, channel: 1, number: n) }
        let slot = { (s: String) in [QuadSlot(s)!] }
        return Config(
            midiSource: "M5STACK",
            link: LinkConfig(type: .civSerial, port: "auto", baud: 115200, radioAddress: "B6", controllerAddress: "E0"),
            tuningSteps: [10, 50, 100, 500, 1000, 5000],
            snapToStep: true, levelStep: 3, ritStep: 10,
            modes: [.CW, .USB, .LSB],
            bands: Band.amateurHF,
            pollSeconds: 1, pttTimeoutSeconds: 180,
            controls: [
                ControlMapping(name: "Knob D turn: VFO", midi: cc(100), action: ControlAction("tune"), encoder: .wheelA, quad: slot("knobD.turn")),
                ControlMapping(name: "Knob A turn: Volume", midi: cc(101), action: ControlAction("afGain"), encoder: .wheelA, quad: slot("knobA.turn")),
                ControlMapping(name: "Knob B turn: RIT fq", midi: cc(107), action: ControlAction("rit"), encoder: .sliderB, quad: slot("knobB.turn")),
                ControlMapping(name: "Knob C turn: XIT fq", midi: cc(108), action: ControlAction("xit"), encoder: .sliderB, quad: slot("knobC.turn")),
                ControlMapping(name: "PTT (SW1 / Key-PTT jack / PTT page), PTT->MIDI 99",
                               midi: MIDIMatch(type: .note, channel: 1, number: 99), action: ControlAction("ptt")),
            ])
    }
}

extension Band {
    /// 160 m to 6 m (UK band edges), landing on each band's CW calling area the first time.
    public static let amateurHF: [Band] = [
        Band(name: "160m", low: 1_810_000, high: 2_000_000, start: 1_836_000),
        Band(name: "80m", low: 3_500_000, high: 3_800_000, start: 3_560_000),
        Band(name: "60m", low: 5_258_500, high: 5_406_500, start: 5_262_000),
        Band(name: "40m", low: 7_000_000, high: 7_200_000, start: 7_030_000),
        Band(name: "30m", low: 10_100_000, high: 10_150_000, start: 10_116_000),
        Band(name: "20m", low: 14_000_000, high: 14_350_000, start: 14_060_000),
        Band(name: "17m", low: 18_068_000, high: 18_168_000, start: 18_086_000),
        Band(name: "15m", low: 21_000_000, high: 21_450_000, start: 21_060_000),
        Band(name: "12m", low: 24_890_000, high: 24_990_000, start: 24_906_000),
        Band(name: "10m", low: 28_000_000, high: 29_700_000, start: 28_060_000),
        Band(name: "6m", low: 50_000_000, high: 52_000_000, start: 50_090_000),
    ]
}
