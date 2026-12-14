import Foundation
import Testing
@testable import CTR2Core

private func tempFolder() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("ctr2-store-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

@Suite("Config store")
struct ConfigStoreTests {
    @Test func starterMatchesTheExampleConfig() throws {
        let example = try Config.load(path: repo.appendingPathComponent("config.example.json").path)
        #expect(Config.starter == example)
    }

    @Test func firstLaunchCopiesTheOldConfigAndLeavesItAlone() throws {
        let dir = try tempFolder()
        let legacy = dir.appendingPathComponent("ctr2.json")
        let original = try Data(contentsOf: repo.appendingPathComponent("config.example.json"))
        try original.write(to: legacy)
        let store = ConfigStore(folder: dir.appendingPathComponent("store"))

        #expect(try store.prepare(importing: legacy) == .imported(from: legacy.path))
        #expect(try Data(contentsOf: store.configURL) == original)        // copied as it is
        #expect(try Data(contentsOf: legacy) == original)                 // and the original is still there
        #expect(try store.prepare(importing: legacy) == .alreadyThere)    // only the first time
    }

    @Test func withNothingToImportItStartsFromTheStarter() throws {
        let dir = try tempFolder()
        let store = ConfigStore(folder: dir)
        #expect(try store.prepare(importing: dir.appendingPathComponent("missing.json")) == .startedFresh)
        #expect(try store.load() == .starter)
    }

    @Test func aBrokenOldConfigIsNotImported() throws {
        let dir = try tempFolder()
        let legacy = dir.appendingPathComponent("ctr2.json")
        try Data("{ not json".utf8).write(to: legacy)
        let store = ConfigStore(folder: dir.appendingPathComponent("store"))
        #expect(try store.prepare(importing: legacy) == .startedFresh)
    }

    @Test func savingBacksUpTheVersionItReplaces() throws {
        let store = ConfigStore(folder: try tempFolder())
        try store.prepare(importing: nil)
        var cfg = try store.load()
        cfg.pttTimeoutSeconds = 60
        try store.save(cfg)
        #expect(try store.load().pttTimeoutSeconds == 60)
        #expect(store.backups().count == 1)
        let backedUp = try JSONDecoder().decode(Config.self, from: Data(contentsOf: store.backups()[0]))
        #expect(backedUp.pttTimeoutSeconds == 180)

        try store.save(cfg)                     // unchanged: no new backup
        #expect(store.backups().count == 1)
    }

    @Test func keepsOnlyTheNewestBackups() throws {
        let store = ConfigStore(folder: try tempFolder())
        store.maxBackups = 3
        try store.prepare(importing: nil)
        var cfg = try store.load()
        for t in 1...6 {
            cfg.pttTimeoutSeconds = Double(t)
            try store.save(cfg)
        }
        let kept = try store.backups().map { try JSONDecoder().decode(Config.self, from: Data(contentsOf: $0)).pttTimeoutSeconds }
        #expect(kept == [5, 4, 3])              // newest first
    }

    @Test func restoringCanItselfBeUndone() throws {
        let store = ConfigStore(folder: try tempFolder())
        try store.prepare(importing: nil)
        var cfg = try store.load()
        cfg.pttTimeoutSeconds = 60
        try store.save(cfg)                     // backup: 180
        try store.restore(store.backups()[0])
        #expect(try store.load().pttTimeoutSeconds == 180)
        #expect(try store.backups().map { try JSONDecoder().decode(Config.self, from: Data(contentsOf: $0)).pttTimeoutSeconds }.first == 60)
    }

    @Test func roundTripsTheRealConfigShape() throws {
        // Every kind of field survives encode and decode.
        var cfg = Config.starter
        cfg.controls.append(ControlMapping(name: "AGC fast", midi: MIDIMatch(type: .note, channel: 1, number: 12),
                                           action: ControlAction("agc"), set: .name("FAST"), quad: [QuadSlot("sw2.long")!], label: "AGC F"))
        cfg.controls.append(ControlMapping(midi: MIDIMatch(type: .note, channel: 1, number: 13), action: ControlAction("civ"), bytes: "07 B0"))
        let back = try JSONDecoder().decode(Config.self, from: ConfigStore.encode(cfg))
        #expect(back == cfg)
    }
}
