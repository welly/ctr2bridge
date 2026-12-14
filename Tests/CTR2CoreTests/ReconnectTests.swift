import Foundation
import Testing
@testable import CTR2Core

@Suite("Losing and regaining the radio")
struct EngineReconnectTests {
    let ptt = #"{ "midi": { "type": "note", "channel": 1, "number": 99 }, "action": "ptt" }"#

    @Test func losingTheRadioMidTransmitUnkeysItWhenItsBack() throws {
        let h = try EngineHarness(ptt)
        h.note(99, on: true)
        #expect(h.engine.isTransmitting)

        h.link.onConnectionChange?(false)
        h.engine.waitUntilIdle()
        #expect(!h.engine.isTransmitting)
        h.note(99, on: false)                 // releasing the switch while the radio's away sends nothing
        #expect(h.link.ptt == [true])

        let polls = h.link.stateRequests.count
        h.link.onConnectionChange?(true)
        h.engine.waitUntilIdle()
        #expect(h.link.ptt == [true, false])   // unkey as soon as it's back
        #expect(h.link.stateRequests.count == polls + 1)
    }

    @Test func comingBackWithoutHavingTransmittedOnlyPolls() throws {
        let h = try EngineHarness(ptt)
        h.link.onConnectionChange?(false)
        h.link.onConnectionChange?(true)
        h.engine.waitUntilIdle()
        #expect(h.link.ptt.isEmpty)
        #expect(h.link.stateRequests.count == 2)   // start, then back
    }

    @Test func pttWorksAgainAfterTheRadioIsBack() throws {
        let h = try EngineHarness(ptt)
        h.note(99, on: true)
        h.link.onConnectionChange?(false)
        h.link.onConnectionChange?(true)
        h.engine.waitUntilIdle()
        h.note(99, on: true)
        h.note(99, on: false)
        #expect(h.link.ptt == [true, false, true, false])
    }
}

/// A pseudo-terminal standing in for the radio's USB port. The link opens it through a symlink,
/// so the "port" can be made to appear (link it) and vanish (close the master side).
private final class FakeRadioPort {
    let dir: URL
    let path: String
    private var master: Int32 = -1

    init() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("ctr2-reconnect-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        path = dir.appendingPathComponent("cu.radio").path
    }

    /// Plugs the radio in: a new pseudo-terminal, linked at `path`.
    func plugIn() throws {
        var m: Int32 = -1, s: Int32 = -1
        var name = [CChar](repeating: 0, count: 128)
        guard openpty(&m, &s, &name, nil, nil) == 0 else { throw POSIXError(.ENXIO) }
        close(s)
        master = m
        try? FileManager.default.removeItem(atPath: path)
        try FileManager.default.createSymbolicLink(atPath: path, withDestinationPath: String(cString: name))
    }

    /// Pulls the cable: the port vanishes.
    func unplug() {
        try? FileManager.default.removeItem(atPath: path)
        if master >= 0 { close(master); master = -1 }
    }

    deinit {
        unplug()
        try? FileManager.default.removeItem(at: dir)
    }
}

/// Collects connection changes from the link's queue.
private final class ConnectionLog: @unchecked Sendable {
    private let lock = NSLock()
    private var events: [Bool] = []
    func add(_ up: Bool) { lock.lock(); events.append(up); lock.unlock() }
    var all: [Bool] { lock.lock(); defer { lock.unlock() }; return events }

    /// Waits up to `seconds` for `count` events.
    func wait(for count: Int, seconds: Double = 3) -> [Bool] {
        let deadline = Date().addingTimeInterval(seconds)
        while all.count < count && Date() < deadline { usleep(20_000) }
        return all
    }
}

@Suite("CI-V serial link: waits for the port and reconnects", .serialized)
struct SerialReconnectTests {
    private func link(_ port: FakeRadioPort, _ log: ConnectionLog) -> CIVSerialLink {
        let l = CIVSerialLink(port: port.path, baud: 115200, radioAddress: 0xB6, controllerAddress: 0xE0)
        l.retryInterval = 0.1
        l.onConnectionChange = { log.add($0) }
        return l
    }

    @Test func aMissingPortAtStartIsWaitedFor() throws {
        let port = try FakeRadioPort()
        let log = ConnectionLog()
        let l = link(port, log)
        try l.start()                        // doesn't throw: the radio may just be off
        l.requestFrequencyAndMode()          // dropped quietly while there's no port
        try port.plugIn()
        #expect(log.wait(for: 1) == [true])
    }

    @Test func aPortThatVanishesIsReopenedWhenItsBack() throws {
        let port = try FakeRadioPort()
        try port.plugIn()
        let log = ConnectionLog()
        let l = link(port, log)
        try l.start()
        #expect(log.all.isEmpty)             // the first open isn't reported

        port.unplug()
        l.requestFrequencyAndMode()          // a write to the vanished port also notices
        #expect(log.wait(for: 1) == [false])

        try port.plugIn()
        #expect(log.wait(for: 2) == [false, true])
    }
}
