import Foundation
import Testing
@testable import CTR2Core

/// Records what the engine asks the radio to do.
final class FakeLink: RadioLink {
    var onUpdate: ((RadioUpdate) -> Void)?
    let catalogue: CIVCatalogue = .ic7300MK2
    private(set) var sets: [(String, Int)] = []
    private(set) var ptt: [Bool] = []

    func start() throws {}
    func requestState() {}
    func requestFrequencyAndMode() {}
    func setFrequency(_ hz: Int) {}
    func setMode(_ mode: RadioMode, filter: Int?) {}
    func set(_ id: String, _ value: Int) { sets.append((id, value)) }
    func read(_ id: String) {}
    func setRITOffset(_ hz: Int) {}
    func setRITEnabled(_ on: Bool) {}
    func setXITOffset(_ hz: Int) {}
    func setXITEnabled(_ on: Bool) {}
    func setPTT(_ on: Bool) { ptt.append(on) }

    var lastSet: (String, Int)? { sets.last }
}

/// An engine with one control per test, driven by MIDI events.
struct EngineHarness {
    let link = FakeLink()
    let engine: Engine

    init(_ controlsJSON: String) throws {
        let json = """
        { "link": { "type": "civ-serial" }, "levelStep": 3, "controls": [\(controlsJSON)] }
        """
        let cfg = try JSONDecoder().decode(Config.self, from: Data(json.utf8))
        engine = Engine(config: cfg, link: link)
        try engine.start()
    }

    func cc(_ number: Int, _ value: Int) {
        engine.handle(MIDIEvent(source: "test", kind: .cc, channel: 1, number: number, value: value))
        engine.waitUntilIdle()
    }

    func note(_ number: Int, on: Bool) {
        engine.handle(MIDIEvent(source: "test", kind: on ? .noteOn : .noteOff, channel: 1, number: number, value: on ? 127 : 0))
        engine.waitUntilIdle()
    }

    func press(_ number: Int) { note(number, on: true); note(number, on: false) }

    func radioSays(_ u: RadioUpdate) {
        link.onUpdate?(u)
        engine.waitUntilIdle()
    }
}

@Suite("Engine: controls drive catalogued features")
struct EngineTests {
    @Test func aWheelANudgesALevelFromWhatTheRadioReported() throws {
        let h = try EngineHarness(#"{ "midi": { "type": "cc", "channel": 1, "number": 101 }, "action": "afGain", "encoder": "WheelA" }"#)
        h.radioSays(.feature("afGain", 100))
        h.cc(101, 65)
        #expect(h.link.lastSet! == ("afGain", 103))
        h.cc(101, 62)
        #expect(h.link.lastSet! == ("afGain", 97))
    }

    @Test func agcCyclesThroughItsChoices() throws {
        let h = try EngineHarness(#"{ "midi": { "type": "note", "channel": 1, "number": 5 }, "action": "agcCycle" }"#)
        h.radioSays(.feature("agc", 2))   // SLOW
        h.press(5)
        #expect(h.link.lastSet! == ("agc", 0))   // FAST
        h.press(5)
        #expect(h.link.lastSet! == ("agc", 1))   // MID
    }

    @Test func anUnknownChoiceCountsAsTheFirst() throws {
        let h = try EngineHarness(#"{ "midi": { "type": "note", "channel": 1, "number": 5 }, "action": "preampCycle" }"#)
        h.press(5)
        #expect(h.link.lastSet! == ("preamp", 1))
    }

    @Test(arguments: ["noiseBlanker", "noiseReduction", "split"])
    func buttonsToggleOnOffFeatures(action: String) throws {
        let h = try EngineHarness(#"{ "midi": { "type": "note", "channel": 1, "number": 7 }, "action": "\#(action)" }"#)
        h.press(7)
        #expect(h.link.lastSet! == (action, 1))
        h.radioSays(.feature(action, 0))   // changed back on the radio's front panel
        h.press(7)
        #expect(h.link.lastSet! == (action, 1))
    }

    @Test func atuTuneSendsTheMomentaryCommand() throws {
        let h = try EngineHarness(#"{ "midi": { "type": "note", "channel": 1, "number": 9 }, "action": "atuTune" }"#)
        h.press(9)
        #expect(h.link.lastSet! == ("atuTune", 0))
    }

    @Test func pttKeysWhileHeld() throws {
        let h = try EngineHarness(#"{ "midi": { "type": "note", "channel": 1, "number": 99 }, "action": "ptt" }"#)
        h.note(99, on: true)
        h.note(99, on: false)
        #expect(h.link.ptt == [true, false])
    }

    @Test func pttUnkeysWhenMIDIDevicesChange() throws {
        let h = try EngineHarness(#"{ "midi": { "type": "note", "channel": 1, "number": 99 }, "action": "ptt" }"#)
        h.note(99, on: true)
        h.engine.midiSetupChanged()
        h.engine.waitUntilIdle()
        #expect(h.link.ptt == [true, false])
    }
}
