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

// MARK: - Finding the radio's USB (B) port

private func radioPorts(_ suffix: String, serial: String = "IC-7300MK2 12345678", location: Int = 1) -> [USBSerialPort] {
    [USBSerialPort(path: "/dev/cu.usbmodem\(suffix)1", vendorID: 0x0C26, productID: 0x52, productName: "IC-7300MK2",
                   serialNumber: serial, interfaceNumber: 1, locationID: location),
     USBSerialPort(path: "/dev/cu.usbmodem\(suffix)3", vendorID: 0x0C26, productID: 0x52, productName: "IC-7300MK2",
                   serialNumber: serial, interfaceNumber: 3, locationID: location)]
}

private let quad = USBSerialPort(path: "/dev/cu.usbmodem14301", vendorID: 0x303A, productName: "M5STACK_DIAL",
                                 interfaceNumber: 1, locationID: 9)

@Suite("Finding an Icom radio's USB (B) port")
struct IcomPortFinderTests {
    @Test func usbBIsTheRadiosSecondPortWhicheverSocketItsIn() {
        for suffix in ["14110", "14210"] {
            let found = try? IcomPortFinder.usbB(in: [quad] + radioPorts(suffix)).get()
            #expect(found?.path == "/dev/cu.usbmodem\(suffix)3")
            #expect(found?.radio == "IC-7300MK2 12345678")
        }
    }

    @Test func goesByInterfaceNumberNotName() {
        var ports = radioPorts("14110")
        ports[0].path = "/dev/cu.usbmodemZZZ"          // USB (A) sorting last by name
        #expect((try? IcomPortFinder.usbB(in: ports).get())?.path == "/dev/cu.usbmodem141103")
    }

    @Test func noRadio() {
        #expect(IcomPortFinder.usbB(in: [quad]) == .failure(.noRadio))
    }

    @Test func twoRadiosNeedASerialNumber() {
        let ports = radioPorts("14110") + radioPorts("14210", serial: "IC-7300MK2 99", location: 2)
        #expect(IcomPortFinder.usbB(in: ports) == .failure(.severalRadios(["IC-7300MK2 12345678", "IC-7300MK2 99"])))
        #expect((try? IcomPortFinder.usbB(in: ports, serial: "IC-7300MK2 99").get())?.path == "/dev/cu.usbmodem142103")
        #expect(IcomPortFinder.usbB(in: ports, serial: "nope") == .failure(.notFound(serial: "nope")))
    }

    @Test func oneSerialPortIsNotEnough() {
        #expect(IcomPortFinder.usbB(in: [radioPorts("14110")[0]]) == .failure(.noUSBB("IC-7300MK2 12345678")))
    }

    @Test func labelsUSBAAndB() {
        let ports = [quad] + radioPorts("14110")
        #expect(ports.map { IcomPortFinder.role(of: $0, in: ports) } == [nil, "USB (A)", "USB (B)"])
    }
}

/// The serial ports an "auto" link sees, changed by the test.
private final class PortList: @unchecked Sendable {
    private let lock = NSLock()
    private var ports: [USBSerialPort] = []
    func set(_ p: [USBSerialPort]) { lock.lock(); ports = p; lock.unlock() }
    func get() -> [USBSerialPort] { lock.lock(); defer { lock.unlock() }; return ports }

    /// The radio plugged in with USB (B) at `path`.
    func radio(at path: String) {
        set([USBSerialPort(path: "/dev/cu.no-such-usb-a", vendorID: 0x0C26, serialNumber: "R1", interfaceNumber: 1),
             USBSerialPort(path: path, vendorID: 0x0C26, serialNumber: "R1", interfaceNumber: 3)])
    }
}

@Suite("CI-V serial link with \"port\": \"auto\"", .serialized)
struct AutoPortTests {
    @Test func followsTheRadioToAnotherSocket() throws {
        let socket1 = try FakeRadioPort(), socket2 = try FakeRadioPort()
        let ports = PortList()
        let log = ConnectionLog()
        let l = CIVSerialLink(port: "auto", baud: 115200, radioAddress: 0xB6, controllerAddress: 0xE0)
        l.retryInterval = 0.1
        l.listPorts = { ports.get() }
        l.onConnectionChange = { log.add($0) }

        try l.start()                          // no radio yet: waits
        try socket1.plugIn()
        ports.radio(at: socket1.path)
        #expect(log.wait(for: 1) == [true])

        socket1.unplug()
        ports.set([])
        l.requestFrequencyAndMode()
        #expect(log.wait(for: 2) == [true, false])

        try socket2.plugIn()                   // back, in a different socket
        ports.radio(at: socket2.path)
        #expect(log.wait(for: 3) == [true, false, true])
    }

    @Test func twoRadiosWithoutASerialNumberStopsAtStart() {
        let l = CIVSerialLink(port: "auto", baud: 115200, radioAddress: 0xB6, controllerAddress: 0xE0)
        l.listPorts = { radioPorts("14110") + radioPorts("14210", serial: "IC-7300MK2 99", location: 2) }
        #expect(throws: (any Error).self) { try l.start() }
    }
}

@Suite("Engine state for a status display")
struct EngineStateTests {
    let ptt = #"{ "midi": { "type": "note", "channel": 1, "number": 99 }, "action": "ptt" }"#

    @Test func reportsThePortAndWhetherTheRadioAnswers() throws {
        let h = try EngineHarness(ptt)
        var s = h.engine.state
        #expect(s.radioPort == "fake")
        #expect(!s.radioAnswering)              // port open, nothing heard yet
        h.radioSays(.frequency(14_060_000))
        s = h.engine.state
        #expect(s.radioAnswering)
        #expect(s.frequency == 14_060_000)

        h.link.onConnectionChange?(false)
        h.engine.waitUntilIdle()
        #expect(!h.engine.state.radioAnswering)
    }

    @Test func publishesChangesOnly() throws {
        let h = try EngineHarness(ptt)
        var seen: [EngineState] = []
        h.engine.onStateChanged = { seen.append($0) }
        h.radioSays(.frequency(7_030_000))
        h.radioSays(.frequency(7_030_000))      // the same again: nothing new to show
        h.note(99, on: true)
        h.note(99, on: false)
        #expect(seen.map(\.frequency) == [7_030_000, 7_030_000, 7_030_000])
        #expect(seen.map(\.transmitting) == [false, true, false])
    }

    @Test func stoppingUnkeysOnlyIfItKeyed() throws {
        let h = try EngineHarness(ptt)
        h.engine.stop()
        #expect(h.link.ptt.isEmpty)
        #expect(h.link.stopped)

        let k = try EngineHarness(ptt)
        k.note(99, on: true)
        k.engine.stop()
        #expect(k.link.ptt == [true, false])
        #expect(k.engine.state.radioPort == nil)
    }
}
