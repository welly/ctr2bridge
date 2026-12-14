import Foundation
import Testing
@testable import CTR2Core

/// Hands out queued bytes and records what's written. `onWrite` can queue a reply.
private final class FakePort: XModemPort {
    var incoming: [UInt8] = []
    var written: [[UInt8]] = []
    var onWrite: (([UInt8], FakePort) -> Void)?
    /// Arrives once everything in `incoming` has been read, like the Quad's screen after a transfer.
    var later: [UInt8] = []

    func read(max: Int, timeout: TimeInterval) throws -> [UInt8] {
        if incoming.isEmpty { incoming = later; later = [] }
        let n = min(max, incoming.count)
        let out = Array(incoming.prefix(n))
        incoming.removeFirst(n)
        return out
    }
    func write(_ bytes: [UInt8]) throws {
        written.append(bytes)
        onWrite?(bytes, self)
    }
}

private func packet(_ n: UInt8, _ data: [UInt8], corruptSum: Bool = false) -> [UInt8] {
    var d = data + [UInt8](repeating: 0x1A, count: 128 - data.count)
    d = Array(d.prefix(128))
    var sum = XModem.checksum(d)
    if corruptSum { sum &+= 1 }
    return [0x01, n, ~n] + d + [sum]
}

@Suite("XModem, checksum variant as the Quad uses it")
struct XModemTests {
    @Test func checksumMatchesTheQuadsFirstBlock() {
        // The first block of a real export summed to 0x13.
        let text = "### SOF=EX\n\r### CTR2-Dial Export File - v3.00.00\n\r\n\r### SOF=IN\n\r### CTR2-Dial Initialization File\n\r\n\rVersion=v3.00.00\n\ropt.dialM"
        #expect(text.utf8.count == 128)
        #expect(XModem.checksum(Array(text.utf8)) == 0x13)
    }

    @Test func receivesThroughNoiseErrorsAndRepeats() throws {
        let a = [UInt8](repeating: 0x41, count: 128), b = Array("tail".utf8)
        let port = FakePort()
        port.incoming = Array("SETTINGS PAGE\r\n".utf8) + [0x18, 0x18]    // screen text and a stale cancel
            + packet(1, a, corruptSum: true)                                // damaged: NAK
            + packet(1, a) + packet(1, a)                                   // good, then a repeat: both ACKed, kept once
            + packet(2, b) + [0x04]
        let data = try XModem.receive(on: port, startTimeout: 5)
        #expect(data == a + b)
        #expect(port.written.first == [0x15])                       // starts with NAK, never 'C'
        #expect(!port.written.contains([0x43]))
        #expect(port.written.filter { $0 == [0x15] }.count >= 2)   // the damaged block was refused
        #expect(port.written.filter { $0 == [0x06] }.count == 4)   // three good packets and EOT
    }

    @Test func cancelAfterStartIsReported() {
        let port = FakePort()
        port.incoming = packet(1, [1, 2, 3]) + [0x18]
        #expect(throws: XModemError.cancelled) { try XModem.receive(on: port, startTimeout: 5) }
    }

    @Test func givesUpWhenNothingIsSent() {
        let port = FakePort()
        #expect(throws: XModemError.noSender) { try XModem.receive(on: port, startTimeout: 0.3) }
    }

    @Test func sendWaitsThroughScreenTextAndResendsOnNAK() throws {
        let port = FakePort()
        port.incoming = Array("CTR2-Dial SETTINGS PAGE\r\n".utf8) + [0x15]   // text full of 'C's, then NAK
        var acked = 0
        port.onWrite = { bytes, p in
            guard bytes.first == 0x01 || bytes == [0x04] else { return }
            if bytes.first == 0x01 && acked == 0 { acked += 1; p.incoming += Array("C".utf8) + [0x15]; return }   // refuse once
            p.incoming.append(0x06)
        }
        var heard: [UInt8] = []
        try XModem.send(Array("hello".utf8), on: port, startTimeout: 5, heard: { heard += $0 })
        #expect(String(decoding: heard, as: UTF8.self).hasPrefix("CTR2-Dial SETTINGS PAGE"))
        #expect(port.written.filter { $0.first == 0x01 }.count == 2)   // sent twice: refused, then accepted
        #expect(port.written.last == [0x04])
    }

    @Test func sendGivesUpWithoutARequest() {
        let port = FakePort()
        port.incoming = Array("CCCC".utf8)
        #expect(throws: XModemError.noReceiver) { try XModem.send([1], on: port, startTimeout: 0.3) }
        #expect(port.written.isEmpty)   // nothing sent to a Quad that didn't ask
    }

    @Test func sendThenReceiveGivesTheSameBytes() throws {
        let file = Array((0..<300).map { UInt8($0 % 251) })
        let sender = FakePort()
        sender.incoming = [0x15]
        sender.onWrite = { bytes, port in
            if bytes.first == 0x01 || bytes == [0x04] { port.incoming.append(0x06) }
        }
        try XModem.send(file, on: sender, startTimeout: 5)
        #expect(sender.written.count == 4)   // three packets and EOT
        #expect(sender.written.dropLast().allSatisfy { $0.count == 132 })

        let receiver = FakePort()
        receiver.incoming = sender.written.flatMap { $0 }
        #expect(try XModem.receive(on: receiver, startTimeout: 5) == file)
    }
}

/// A settings file shaped like a v3.00.00 export: same keys and table sizes for map 0 and map 1, `\n\r` lines.
private func fixture(map: Int = 0) -> [UInt8] {
    var l = ["### SOF=EX", "### CTR2-Dial Export File - v3.00.00", "", "### SOF=IN", "### CTR2-Dial Initialization File", "",
             "Version=v3.00.00", "opt.map_D=\(map)", "opt.dialMapName_D0=SmartSDR", "opt.dialMapName_D1=THETIS", "opt.pttCtrl_D=99", "opt.ringMode_D0=0", "opt.ringMode_D1=0", "macro0=cq cq de test =k",
             "knobACmd_D0=101", "knobACtl_D0=1"]
    for i in 0..<0x24 { l.append("dialType_D\(String(i, radix: 16))=1") }
    for i in 0..<0x24 { l.append("dialLbl_D\(String(i, radix: 16))=Dial\(100 + i % 0x12)") }
    for i in 0..<0x14 { l.append("knobCtl_D\(String(i, radix: 16))=0"); l.append("KnobType_D\(String(i, radix: 16))=3") }
    for i in 0..<0x18 { l.append("gSw_D\(String(i, radix: 16))=255") }
    for i in 0..<0x78 { l.append("btnLbl_D\(String(i, radix: 16))=Btn\(i % 60 + 1)") }
    l += ["### EOF=IN", "", "### EOF=EX", ""]
    return Array(l.joined(separator: "\n\r").utf8)
}

private func config(_ controls: String) throws -> Config {
    let json = #"{ "link": { "type": "civ-serial", "port": "/dev/null" }, "controls": [\#(controls)] }"#
    return try JSONDecoder().decode(Config.self, from: Data(json.utf8))
}

@Suite("Quad settings file")
struct QuadSettingsTests {
    @Test func roundTripsByteForByte() throws {
        let raw = fixture() + [0xB0, 0x0A, 0x0D]   // a non-ASCII byte must survive too
        let s = try QuadSettings(bytes: raw)
        #expect(s.bytes == raw)
        #expect(s.version == "v3.00.00")
        #expect(s["macro0"] == "cq cq de test =k")   // only the first = splits
    }

    @Test func setChangesOnlyThatLine() throws {
        var s = try QuadSettings(bytes: fixture())
        try s.set("gSw_D5", "42")
        let before = String(decoding: fixture(), as: UTF8.self).components(separatedBy: "\n")
        let after = String(decoding: s.bytes, as: UTF8.self).components(separatedBy: "\n")
        #expect(before.count == after.count)
        let diff = zip(before, after).filter { $0 != $1 }
        #expect(diff.count == 1)
        #expect(diff.first?.1 == "\rgSw_D5=42")
    }

    @Test func refusesUnknownKeysAndOtherFiles() throws {
        var s = try QuadSettings(bytes: fixture())
        #expect(throws: QuadSettingsError.missingKey("gSw_D99")) { try s.set("gSw_D99", "1") }
        #expect(throws: QuadSettingsError.notASettingsFile) { try QuadSettings(bytes: Array("hello=1\n".utf8)) }
    }

    @Test func slotNames() {
        #expect(QuadSlot("knobD.turn") == .turn(.knobD))
        #expect(QuadSlot("knobA.push") == .pushTurn(.knobA))
        #expect(QuadSlot("sw2.long") == .press(.switch(.sw2), long: true))
        #expect(QuadSlot("ring") == .ring)
        #expect(QuadSlot("sw1.turn") == nil)
        #expect(QuadSlot("knobE.turn") == nil)
        // Slot numbers decoded from one-change exports (docs/ctr2-settings-format.md).
        #expect(QuadSlot("knobA.turn")?.knobIndex == 2)
        #expect(QuadSlot("knobD.push")?.knobIndex == 9)
        #expect(QuadSlot("sw2.short")?.pressIndex == 2)
        #expect(QuadSlot("knobA.long")?.pressIndex == 5)
        #expect(QuadSlot("knobD.short")?.pressIndex == 10)
    }
}

@Suite("Writing a layout into a settings file")
struct QuadLayoutTests {
    /// On the Quad, Ring CTL = Band (Dial 102) exported as 5, and Navigation as 0 (2026-12-14).
    @Test func ringCTLMatchesTheRealExport() throws {
        let c = try config(#"{ "midi": { "type": "cc", "channel": 1, "number": 102 }, "action": "band", "quad": ["ring"] }"#)
        #expect(try QuadSettings(bytes: fixture()).applying(c).settings["opt.ringMode_D0"] == "5")
    }

    /// The Quad's Ring Ctl menu has three pages of Dials, so all 18.
    @Test func theRingCanHaveTheLastDial() throws {
        let c = try config(#"{ "midi": { "type": "cc", "channel": 1, "number": 117 }, "action": "band", "quad": ["ring"] }"#)
        #expect(try QuadSettings(bytes: fixture()).applying(c).settings["opt.ringMode_D0"] == "20")
    }

    @Test(arguments: zip(QuadRingMode.allCases, ["0", "1", "2"]))
    func theRingCanHaveOneOfTheQuadsOwnModes(mode: QuadRingMode, value: String) throws {
        var c = try config(#"{ "midi": { "type": "cc", "channel": 1, "number": 102 }, "action": "band", "quad": ["ring"] }"#)
        c.setRing(mode)
        #expect(c.controls.isEmpty)
        c = try JSONDecoder().decode(Config.self, from: JSONEncoder().encode(c))
        var base = try QuadSettings(bytes: fixture())
        try base.set("opt.ringMode_D0", "5")
        #expect(try base.applying(c).settings["opt.ringMode_D0"] == value)
        // Giving the ring an action takes the mode away again.
        try c.place(ControlAction("band"), at: .ring)
        #expect(c.quadRingMode == nil)
        #expect(try base.applying(c).settings["opt.ringMode_D0"] != value)
    }

    @Test func theRingCannotHaveBothAnActionAndAMode() throws {
        var c = try config(#"{ "midi": { "type": "cc", "channel": 1, "number": 102 }, "action": "band", "quad": ["ring"] }"#)
        c.quadRingMode = .navigation              // only by hand-editing the file
        #expect(throws: QuadLayoutError.self) { try QuadSettings(bytes: fixture()).applying(c) }
    }

    @Test func aRingTheConfigDoesNotUseIsListed() throws {
        let c = try config(#"{ "midi": { "type": "cc", "channel": 1, "number": 100 }, "action": "tune", "quad": ["knobD.turn"] }"#)
        var base = try QuadSettings(bytes: fixture())
        try base.set("opt.ringMode_D0", "5")
        #expect(try base.applying(c).warnings == ["ring sends CC 102, which the config doesn't use"])
    }

    @Test func writesDialsKnobsPressesLabelsRingAndPTT() throws {
        let c = try config("""
          { "midi": { "type": "cc", "channel": 1, "number": 100 }, "action": "tune", "encoder": "WheelA", "quad": ["knobD.turn"], "label": "VFO" },
          { "midi": { "type": "cc", "channel": 1, "number": 107 }, "action": "rit", "encoder": "SliderB", "quad": ["knobB.turn", "knobD.push"] },
          { "midi": { "type": "cc", "channel": 1, "number": 105 }, "action": "keySpeed", "quad": ["ring"] },
          { "midi": { "type": "note", "channel": 1, "number": 7 }, "action": "stepCycle", "quad": ["knobD.short"], "label": "Step +" },
          { "midi": { "type": "note", "channel": 1, "number": 42 }, "action": "atuTune", "quad": ["knobA.long", "sw2.short"] },
          { "midi": { "type": "note", "channel": 1, "number": 98 }, "action": "ptt" }
        """)
        let r = try QuadSettings(bytes: fixture()).applying(c)
        let s = r.settings
        #expect(s["dialType_D0"] == "3")
        #expect(s["dialLbl_D0"] == "VFO")
        #expect(s["dialType_D7"] == "2")
        #expect(s["dialType_D5"] == "3")          // keySpeed's default encoder is WheelA
        #expect(s["knobCtl_D8"] == "100")
        #expect(s["KnobType_D8"] == "3")
        #expect(s["knobCtl_D4"] == "107")
        #expect(s["knobCtl_D9"] == "107")
        #expect(s["KnobType_D9"] == "2")
        #expect(s["opt.ringMode_D0"] == "8")      // Ring CTL: Dial 105
        #expect(s["opt.ringMode_D1"] == "0")
        #expect(s["knobACmd_D0"] == "101")        // the Dial on the screen is left alone
        #expect(s["gSw_Da"] == "7")
        #expect(s["gSw_D5"] == "42")
        #expect(s["gSw_D2"] == "42")
        #expect(s["btnLbl_D6"] == "Step +")
        #expect(s["opt.pttCtrl_D"] == "98")
        // Map 1 untouched.
        #expect(s["dialType_D12"] == "1")
        #expect(s["knobCtl_D12"] == "0")
        #expect(s["gSw_D16"] == "255")
        #expect(s["btnLbl_D42"] == "Btn7")
        #expect(r.warnings.isEmpty)
    }

    @Test func writesIntoTheActiveMap() throws {
        let c = try config("""
          { "midi": { "type": "cc", "channel": 1, "number": 101 }, "action": "afGain", "encoder": "WheelA", "quad": ["knobA.turn"], "label": "Vol" },
          { "midi": { "type": "note", "channel": 1, "number": 3 }, "action": "split", "quad": ["sw1.long"], "label": "Split" }
        """)
        let s = try QuadSettings(bytes: fixture(map: 1)).applying(c).settings
        #expect(s["dialType_D13"] == "3")       // 0x12 + 1
        #expect(s["dialLbl_D13"] == "Vol")
        #expect(s["knobCtl_Dc"] == "101")       // 0x0a + 2
        #expect(s["gSw_Dd"] == "3")             // 0x0c + 1
        #expect(s["btnLbl_D3e"] == "Split")     // 0x3c + 2
        #expect(s["dialType_D1"] == "1")        // map 0 untouched
    }

    @Test func warnsAboutPressesTheConfigDoesntHandle() throws {
        var base = try QuadSettings(bytes: fixture())
        try base.set("gSw_Da", "19")
        try base.set("btnLbl_D12", "CW")
        let c = try config(#"{ "midi": { "type": "cc", "channel": 1, "number": 100 }, "action": "tune", "quad": ["knobD.turn"] }"#)
        let r = try base.applying(c)
        #expect(r.warnings == [#"knobD.short sends note 19 ("CW"), which the config doesn't use"#])
    }

    @Test func clearsOnlyPressesTheConfigDoesntPlace() throws {
        var base = try QuadSettings(bytes: fixture())
        try base.set("gSw_Da", "19")          // knobD.short: leftover, cleared
        try base.set("btnLbl_D12", "CW")
        try base.set("gSw_D5", "42")          // knobA.long: placed again by the config, kept
        try base.set("knobCtl_D3", "109")     // knobA.push: a turn, never cleared
        try base.set("gSw_D17", "7")          // map 1: untouched
        let c = try config("""
          { "midi": { "type": "cc", "channel": 1, "number": 100 }, "action": "tune", "quad": ["knobD.turn"] },
          { "midi": { "type": "note", "channel": 1, "number": 42 }, "action": "atuTune", "quad": ["knobA.long"] }
        """)
        let kept = try base.applying(c)
        #expect(kept.settings["gSw_Da"] == "19")
        let r = try base.applying(c, clearUnusedPresses: true)
        #expect(r.settings["gSw_Da"] == "255")
        #expect(r.settings["gSw_D5"] == "42")
        #expect(r.settings["knobCtl_D3"] == "109")
        #expect(r.settings["gSw_D17"] == "7")
        #expect(r.changes.contains(#"knobD.short: 19 ("CW") → nothing"#))
        #expect(!r.warnings.contains { $0.hasPrefix("knobD.short") })
        #expect(r.warnings.contains { $0.hasPrefix("knobA.push") })
    }

    @Test func refusesWhatTheQuadCantDo() throws {
        let c = try config("""
          { "name": "A", "midi": { "type": "cc", "channel": 1, "number": 100 }, "action": "tune", "quad": ["knobD.short"] },
          { "name": "B", "midi": { "type": "note", "channel": 1, "number": 5 }, "action": "split", "quad": ["knobA.turn"] },
          { "name": "C", "midi": { "type": "note", "channel": 1, "number": 6 }, "action": "vox", "quad": ["sw2.long"], "label": "Much too long" },
          { "name": "D", "midi": { "type": "note", "channel": 1, "number": 8 }, "action": "lock", "quad": ["sw2.long"] },
          { "name": "E", "midi": { "type": "cc", "channel": 1, "number": 101 }, "action": "afGain", "encoder": "relative-twos", "quad": ["knobA.turn"] },
          { "name": "F", "midi": { "type": "note", "channel": 1, "number": 90 }, "action": "ptt" }
        """)
        do {
            _ = try QuadSettings(bytes: fixture()).applying(c)
            Issue.record("expected problems")
        } catch QuadLayoutError.problems(let p) {
            #expect(p.count == 6)
            #expect(p.contains { $0.contains("\"A\"") && $0.contains("is a press") })
            #expect(p.contains { $0.contains("\"B\"") && $0.contains("is a turn") })
            #expect(p.contains { $0.contains("longer than 8") })
            #expect(p.contains { $0.contains("sw2.long is given to both") })
            #expect(p.contains { $0.contains("relative-twos isn't a Quad Dial type") })
            #expect(p.contains { $0.contains("PTT note is 96–99") })
        }
    }

    @Test func badSlotNameIsAConfigError() {
        #expect(throws: DecodingError.self) {
            try config(#"{ "midi": { "type": "cc", "channel": 1, "number": 100 }, "action": "tune", "quad": ["knob D turn"] }"#)
        }
    }
}

@Suite("Programming the Quad")
struct QuadProgrammerTests {
    @Test func renamesTheActiveMap() throws {
        var s = try QuadSettings(bytes: fixture())
        #expect(s.mapName == "SmartSDR")
        try s.setMapName("IC-7300")
        #expect(s.mapName == "IC-7300")
        #expect(s["opt.dialMapName_D1"] == "THETIS")
        #expect(throws: QuadProgrammerError.badMapName("Too long name")) { try s.setMapName("Too long name") }
        #expect(!QuadSettings.isValidMapName("a=b"))
        #expect(!QuadSettings.isValidMapName(""))
        #expect(!QuadSettings.isValidMapName(" lead"))
    }

    @Test func prepareListsTheRenameWithTheLayout() throws {
        let export = try QuadSettings(bytes: fixture())
        let same = try QuadProgrammer.prepare(Config.starter, onto: export, clearUnusedPresses: false, mapName: "SmartSDR")
        #expect(!same.changes.contains { $0.hasPrefix("Map name") })
        let renamed = try QuadProgrammer.prepare(Config.starter, onto: export, clearUnusedPresses: false, mapName: "IC-7300")
        #expect(renamed.changes.contains("Map name: SmartSDR → IC-7300"))
        #expect(renamed.settings.mapName == "IC-7300")
        #expect(throws: QuadProgrammerError.badMapName("x=y")) {
            try QuadProgrammer.prepare(Config.starter, onto: export, clearUnusedPresses: false, mapName: "x=y")
        }
    }

    @Test func findsTheQuadByName() {
        let ports = [USBSerialPort(path: "/dev/cu.usbmodem141103", vendorID: 0x0C26, productName: "IC-7300MK2"),
                     USBSerialPort(path: "/dev/cu.usbmodem14301", productName: "M5STACK_DIAL")]
        #expect(QuadProgrammer.findPort(in: ports) == "/dev/cu.usbmodem14301")
        #expect(QuadProgrammer.findPort(in: [ports[0]]) == nil)
    }

    @Test func refusesFilesItCantVouchFor() {
        #expect(throws: Never.self) { try QuadProgrammer.checkForImport(fixture()) }
        let other = Array(String(decoding: fixture(), as: UTF8.self).replacingOccurrences(of: "v3.00.00", with: "v3.01.00").utf8)
        #expect(throws: QuadProgrammerError.unknownFirmware("v3.01.00")) { try QuadProgrammer.checkForImport(other) }
        #expect(throws: QuadProgrammerError.tooBig) { try QuadProgrammer.checkForImport(fixture() + [UInt8](repeating: 0x41, count: 70_000)) }
    }

    @Test func exportReturnsTheParsedSettings() throws {
        let file = fixture()
        let sender = FakePort()
        sender.incoming = [0x15]
        sender.onWrite = { bytes, port in if bytes.first == 0x01 || bytes == [0x04] { port.incoming.append(0x06) } }
        try XModem.send(file, on: sender, startTimeout: 5)

        let quad = FakePort()
        quad.incoming = sender.written.flatMap { $0 }
        let (data, settings) = try QuadProgrammer.export(on: quad, startTimeout: 5)
        #expect(data == file)
        #expect(settings.version == "v3.00.00")
    }

    @Test func importReportsWhatTheQuadSaid() throws {
        let quad = FakePort()
        quad.incoming = [0x15]
        quad.onWrite = { bytes, port in
            if bytes.first == 0x01 { port.incoming.append(0x06) }
            if bytes == [0x04] {
                port.incoming.append(0x06)
                port.later = Array("\u{1B}[2J\u{1B}[1;1HImport Status\u{1B}[3;1HSettings have been imported from PC".utf8)
            }
        }
        let said = try QuadProgrammer.importSettings(fixture(), on: quad, startTimeout: 5)
        #expect(said == "Import Status\nSettings have been imported from PC")
    }

    @Test func aFailedImportCarriesTheQuadsScreen() {
        let quad = FakePort()
        quad.incoming = Array("\u{1B}[1;1HSETTINGS PAGE\u{1B}[2;1HExport Settings".utf8)     // never asks for the file
        #expect(throws: QuadProgrammerError.importFailed(XModemError.noReceiver.localizedDescription,
                                                         quadSaid: "SETTINGS PAGE\nExport Settings")) {
            try QuadProgrammer.importSettings(fixture(), on: quad, startTimeout: 0.3)
        }
        #expect(quad.written.isEmpty)
    }

    @Test func backupsNeverOverwrite() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ctr2-quad-\(UUID().uuidString)")
        let a = try QuadProgrammer.saveBackup([1], in: dir)
        let b = try QuadProgrammer.saveBackup([2], in: dir)
        #expect(a != b)
        #expect(try Data(contentsOf: a) == Data([1]))
        #expect(a.lastPathComponent.hasPrefix("quad-") && a.pathExtension == "ctr2")
    }
}
