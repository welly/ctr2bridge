import Foundation
import Testing
@testable import CTR2Core

/// Records what the engine asks the radio to do.
final class FakeLink: RadioLink {
    var onUpdate: ((RadioUpdate) -> Void)?
    var onConnectionChange: ((Bool) -> Void)?
    let catalogue: CIVCatalogue = .ic7300MK2
    private(set) var sets: [(String, Int)] = []
    private(set) var ptt: [Bool] = []

    func start() throws {}
    private(set) var stopped = false
    func stop() { stopped = true }
    var connectedTo: String? { stopped ? nil : "fake" }
    private(set) var stateRequests: [[String]] = []
    func requestState(features: [String]) { stateRequests.append(features) }
    func requestFrequencyAndMode() {}
    func setFrequency(_ hz: Int) {}
    private(set) var modes: [RadioMode] = []
    func setMode(_ mode: RadioMode, filter: Int?) { modes.append(mode) }
    func set(_ id: String, _ value: Int) { sets.append((id, value)) }
    func read(_ id: String) {}
    private(set) var rit: [String] = []   // "offset 0", "rit on", "xit off"...
    func setRITOffset(_ hz: Int) { rit.append("offset \(hz)") }
    func setRITEnabled(_ on: Bool) { rit.append("rit \(on ? "on" : "off")") }
    func setXITOffset(_ hz: Int) { rit.append("offset \(hz)") }
    func setXITEnabled(_ on: Bool) { rit.append("xit \(on ? "on" : "off")") }
    func setPTT(_ on: Bool) { ptt.append(on) }
    private(set) var raw: [[UInt8]] = []
    func sendRaw(_ body: [UInt8]) { raw.append(body) }

    var lastSet: (String, Int)? { sets.last }
}

/// An engine with one control per test, driven by MIDI events.
struct EngineHarness {
    let link = FakeLink()
    let engine: Engine

    init(_ controlsJSON: String, settings: String = "") throws {
        let json = """
        { "link": { "type": "civ-serial" }, "levelStep": 3, \(settings) "controls": [\(controlsJSON)] }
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

    /// Just after a press the engine ignores the radio's answers for that setting (see LateAnswerTests).
    func waitOutLateAnswers() { Thread.sleep(forTimeInterval: 0.5) }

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
        h.waitOutLateAnswers()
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

@Suite("Engine: features named in the config")
struct FeatureActionTests {
    private func control(_ midi: String, _ rest: String) -> String {
        #"{ "midi": \#(midi), \#(rest) }"#
    }
    private let note5 = #"{ "type": "note", "channel": 1, "number": 5 }"#
    private let cc20 = #"{ "type": "cc", "channel": 1, "number": 20 }"#

    @Test func aButtonCanSetOneChoice() throws {
        let h = try EngineHarness(control(note5, #""action": "agc", "set": "slow""#))
        h.press(5)
        #expect(h.link.lastSet! == ("agc", 2))
    }

    @Test func aButtonCyclesOnlyTheListedValues() throws {
        let h = try EngineHarness(control(note5, #""action": "agc", "values": ["FAST", "SLOW"]"#))
        h.radioSays(.feature("agc", 0))
        h.press(5)
        #expect(h.link.lastSet! == ("agc", 2))
        h.press(5)
        #expect(h.link.lastSet! == ("agc", 0))
        h.waitOutLateAnswers()
        h.radioSays(.feature("agc", 1))   // MID, set on the radio: not in the list, so start again
        h.press(5)
        #expect(h.link.lastSet! == ("agc", 0))
    }

    @Test func aButtonCanSetALevel() throws {
        let h = try EngineHarness(control(note5, #""action": "pbtInner", "set": 128"#))
        h.press(5)
        #expect(h.link.lastSet! == ("pbtInner", 128))
    }

    @Test func aButtonCanSwitchAToggleOff() throws {
        let h = try EngineHarness(control(note5, #""action": "noiseBlanker", "set": "OFF""#))
        h.radioSays(.feature("noiseBlanker", 1))
        h.press(5)
        h.press(5)
        #expect(h.link.sets.map(\.1) == [0, 0])
    }

    @Test func aKnobStepsAChoiceAndStopsAtTheEnds() throws {
        let h = try EngineHarness(control(cc20, #""action": "preamp", "encoder": "WheelA""#))
        h.radioSays(.feature("preamp", 0))
        h.cc(20, 65)
        h.cc(20, 65)
        h.cc(20, 65)   // already at P.AMP2: nothing sent
        h.cc(20, 63)
        #expect(h.link.sets.map(\.1) == [1, 2, 1])
    }

    @Test func aKnobSwitchesAToggleByDirection() throws {
        let h = try EngineHarness(control(cc20, #""action": "noiseReduction", "encoder": "WheelA""#))
        h.cc(20, 65)
        h.cc(20, 66)   // already on: nothing sent
        h.cc(20, 62)
        #expect(h.link.sets.map(\.1) == [1, 0])
    }

    @Test func aSliderSetsALevelFromItsPosition() throws {
        let h = try EngineHarness(control(cc20, #""action": "rfGain", "encoder": "SliderA""#))
        h.cc(20, 127)
        h.cc(20, 0)
        #expect(h.link.sets.map(\.1) == [255, 0])
    }

    @Test func keySpeedStaysBuiltInAndMovesInWPM() throws {
        let h = try EngineHarness(control(cc20, #""action": "keySpeed", "encoder": "WheelA""#))
        h.radioSays(.feature("keySpeed", 0))   // 6 WPM
        h.cc(20, 65)
        #expect(h.link.lastSet! == ("keySpeed", 6))   // 7 WPM = 6/255
    }
}

@Suite("Engine: checking controls at start-up")
struct ControlCheckTests {
    private func problems(_ controlJSON: String) -> String? {
        do { _ = try EngineHarness(controlJSON); return nil }
        catch { return error.localizedDescription }
    }

    @Test func rejectsAnUnknownAction() {
        let p = problems(#"{ "midi": { "type": "note", "channel": 1, "number": 5 }, "action": "attenuater" }"#)
        #expect(p?.contains("unknown action") == true)
        #expect(p?.contains("agc") == true)   // lists what's available
    }

    @Test func rejectsAChoiceThatDoesntExist() {
        let p = problems(#"{ "midi": { "type": "note", "channel": 1, "number": 5 }, "action": "agc", "set": "VERYSLOW" }"#)
        #expect(p?.contains(#""FAST", "MID", "SLOW""#) == true)
    }

    @Test func rejectsALevelButtonWithoutSet() {
        let p = problems(#"{ "midi": { "type": "note", "channel": 1, "number": 5 }, "action": "afGain" }"#)
        #expect(p?.contains("needs \"set\"") == true)
    }

    @Test func rejectsSetOnABuiltInAction() {
        let p = problems(#"{ "midi": { "type": "note", "channel": 1, "number": 5 }, "action": "ritClear", "set": 1 }"#)
        #expect(p?.contains("only apply to radio features") == true)
    }

    @Test func rejectsAnOutOfRangeLevel() {
        let p = problems(#"{ "midi": { "type": "note", "channel": 1, "number": 5 }, "action": "afGain", "set": 300 }"#)
        #expect(p?.contains("0...255") == true)
    }
}

@Suite("Existing configs keep working")
struct ExistingConfigTests {
    @Test func theExampleConfigLoadsAndPassesTheChecks() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("config.example.json")
        let cfg = try Config.load(path: url.path)
        let engine = Engine(config: cfg, link: FakeLink())
        try engine.start()
        #expect(cfg.controls.map(\.action) == [
            .builtIn(.tune), .feature("afGain"), .builtIn(.rit), .builtIn(.xit), .builtIn(.ptt),
        ])
    }

    @Test(arguments: [
        ("preampCycle", ControlAction.feature("preamp")),
        ("agcCycle", .feature("agc")),
        ("noiseBlanker", .feature("noiseBlanker")),
        ("split", .feature("split")),
        ("atuTune", .feature("atuTune")),
        ("ritClear", .builtIn(.ritClear)),
    ])
    func oldActionNamesStillMeanTheSameThing(name: String, expected: ControlAction) {
        #expect(ControlAction(name) == expected)
    }
}

@Suite("Raw CI-V action")
struct RawCIVTests {
    private func civ(_ bytes: String) -> String {
        #"{ "name": "VFO swap", "midi": { "type": "note", "channel": 1, "number": 8 }, "action": "civ", "bytes": "\#(bytes)" }"#
    }

    @Test(arguments: [
        ("07 B0", [0x07, 0xB0]), ("07B0", [0x07, 0xB0]), ("0x07, 0xB0", [0x07, 0xB0]),
        ("1a 05 00 48 01", [0x1A, 0x05, 0x00, 0x48, 0x01]),
    ] as [(String, [UInt8])])
    func parsesHex(text: String, bytes: [UInt8]) {
        #expect(parseHexBytes(text) == bytes)
    }

    @Test(arguments: ["", "zz", "07 B", "07B", "0x", "7"])
    func rejectsWhatIsntHexBytes(text: String) {
        #expect(parseHexBytes(text) == nil)
    }

    @Test func aButtonSendsTheBytesOnPressOnly() throws {
        let h = try EngineHarness(civ("07 B0"))
        h.press(8)
        #expect(h.link.raw == [[0x07, 0xB0]])
    }

    @Test func refusesToKeyTheRadio() {
        #expect(throws: EngineError.self) { try EngineHarness(civ("1C 00 01")) }
        #expect(RawCheck.problem("1C 00 01")?.contains("ptt") == true)
    }

    @Test func refusesFramingBytes() {
        #expect(RawCheck.problem("FE FE B6 E0 07 B0 FD")?.contains("preamble") == true)
    }

    @Test func needsBytes() throws {
        #expect(RawCheck.problem(nil)?.contains("needs \"bytes\"") == true)
        #expect(throws: EngineError.self) {
            try EngineHarness(#"{ "midi": { "type": "note", "channel": 1, "number": 8 }, "action": "civ" }"#)
        }
    }

    @Test func bytesOnlyGoWithCIV() {
        #expect(throws: EngineError.self) {
            try EngineHarness(#"{ "midi": { "type": "note", "channel": 1, "number": 8 }, "action": "agc", "bytes": "07 B0" }"#)
        }
    }

    @Test func ATUTuneStillAllowed() {
        #expect(RawCheck.problem("1C 01 02") == nil)
    }
}

private enum RawCheck {
    static func problem(_ bytes: String?) -> String? { Engine.checkRaw(bytes) }
}

@Suite("Polling only what's mapped")
struct PollingTests {
    private func ctl(_ n: Int, _ action: String, _ extra: String = "") -> String {
        #"{ "midi": { "type": "note", "channel": 1, "number": \#(n) }, "action": "\#(action)"\#(extra) }"#
    }

    @Test func readsEachUsedFeatureOnceInConfigOrder() throws {
        let h = try EngineHarness([
            #"{ "midi": { "type": "cc", "channel": 1, "number": 100 }, "action": "tune", "encoder": "WheelA" }"#,
            #"{ "midi": { "type": "cc", "channel": 1, "number": 101 }, "action": "afGain", "encoder": "WheelA" }"#,
            ctl(1, "agc"),
            ctl(2, "atuTune"),                         // momentary: nothing to read
            ctl(3, "agc", #", "set": "FAST""#),        // second control on the same feature
            #"{ "midi": { "type": "cc", "channel": 1, "number": 102 }, "action": "keySpeed", "encoder": "WheelA" }"#,
            ctl(4, "civ", #", "bytes": "07 B0""#),
            ctl(5, "ptt"),
        ].joined(separator: ","))
        #expect(h.engine.polledFeatures == ["afGain", "agc", "keySpeed"])
        #expect(h.link.stateRequests == [["afGain", "agc", "keySpeed"]])
    }

    @Test func theExampleConfigOnlyReadsAFGain() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("config.example.json")
        let cfg = try Config.load(path: url.path)
        #expect(Engine.featuresToPoll(cfg.controls, catalogue: .ic7300MK2) == ["afGain"])
    }

    @Test func theCIVPollAlwaysReadsFrequencyModeAndRIT() {
        let q = CIVSerialLink.stateQueries(features: ["agc", "atuTune", "nonsense"], catalogue: .ic7300MK2)
        #expect(q == [[0x03], [0x04], [0x16, 0x12], [0x21, 0x00], [0x21, 0x01], [0x21, 0x02]])
    }
}

@Suite("Engine: batch 1 features")
struct Batch1EngineTests {
    @Test func aCentredLevelStartsFromItsCentre() throws {
        let h = try EngineHarness(#"{ "midi": { "type": "cc", "channel": 1, "number": 20 }, "action": "notchPosition", "encoder": "WheelA" }"#)
        h.cc(20, 65)
        #expect(h.link.lastSet! == ("notchPosition", 131))
    }

    @Test func aButtonSelectsFullBreakIn() throws {
        let h = try EngineHarness(#"{ "midi": { "type": "note", "channel": 1, "number": 5 }, "action": "breakIn", "set": "FULL" }"#)
        h.press(5)
        #expect(h.link.lastSet! == ("breakIn", 2))
    }

    @Test func aKnobStepsTheFilterWidth() throws {
        let h = try EngineHarness(#"{ "midi": { "type": "cc", "channel": 1, "number": 20 }, "action": "ifFilterWidth", "encoder": "WheelA" }"#)
        h.radioSays(.feature("ifFilterWidth", 39))
        h.cc(20, 66)   // two clicks, but 40 is the top
        #expect(h.link.lastSet! == ("ifFilterWidth", 40))
    }

    @Test func vfoSwapIsAButton() throws {
        let h = try EngineHarness(#"{ "midi": { "type": "note", "channel": 1, "number": 5 }, "action": "vfoSwap" }"#)
        h.press(5)
        #expect(h.link.lastSet! == ("vfoSwap", 0))
        #expect(h.engine.polledFeatures.isEmpty)
    }
}

@Suite("Tuning step and RIT clear buttons")
struct StepAndRITTests {
    private func buttons(_ list: [(Int, String)]) -> String {
        list.map { #"{ "midi": { "type": "note", "channel": 1, "number": \#($0.0) }, "action": "\#($0.1)" }"# }
            .joined(separator: ",")
    }

    private func harness() throws -> EngineHarness {
        try EngineHarness(buttons([(1, "stepCycle"), (2, "stepDown"), (3, "stepReset")]),
                          settings: #""tuningSteps": [10, 100, 1000],"#)
    }

    @Test func stepCycleGoesUpAndWrapsRound() throws {
        let h = try harness()
        #expect(h.engine.currentStep == 10)
        h.press(1); #expect(h.engine.currentStep == 100)
        h.press(1); #expect(h.engine.currentStep == 1000)
        h.press(1); #expect(h.engine.currentStep == 10)
    }

    @Test func stepDownStopsAtTheSmallest() throws {
        let h = try harness()
        h.press(1); h.press(1)
        h.press(2); #expect(h.engine.currentStep == 100)
        h.press(2); #expect(h.engine.currentStep == 10)
        h.press(2); #expect(h.engine.currentStep == 10)
    }

    @Test func stepResetGoesBackToTheFirst() throws {
        let h = try harness()
        h.press(1); h.press(1)
        h.press(3); #expect(h.engine.currentStep == 10)
    }

    @Test func ritClearZeroesTheOffsetAndSwitchesRITAndXITOff() throws {
        let h = try EngineHarness(buttons([(4, "ritClear")]))
        h.radioSays(.ritEnabled(true))
        h.radioSays(.xitEnabled(true))
        h.radioSays(.ritOffset(-60))
        h.press(4)
        #expect(h.link.rit == ["offset 0", "rit off", "xit off"])
    }

    @Test func ritClearOnlySwitchesOffWhatIsOn() throws {
        let h = try EngineHarness(buttons([(4, "ritClear")]))
        h.radioSays(.ritEnabled(true))
        h.press(4)
        #expect(h.link.rit == ["offset 0", "rit off"])
    }
}

@Suite("Mode buttons")
struct ModeButtonTests {
    // Measured on the Quad: Knob D short press labelled "CW" sends note 19, Knob B short press "LSB" note 20.
    @Test func eachButtonSelectsItsMode() throws {
        let h = try EngineHarness(#"""
            { "midi": { "type": "note", "channel": 1, "number": 19 }, "action": "mode", "set": "CW" },
            { "midi": { "type": "note", "channel": 1, "number": 20 }, "action": "mode", "set": "lsb" }
            """#)
        h.press(20)
        h.press(19)
        h.press(19)
        #expect(h.link.modes == [.LSB, .CW, .CW])
    }

    @Test func understandsReverseModes() throws {
        let h = try EngineHarness(#"{ "midi": { "type": "note", "channel": 1, "number": 21 }, "action": "mode", "set": "CW-R" }"#)
        h.press(21)
        #expect(h.link.modes == [.CWR])
    }

    @Test func needsAModeName() {
        #expect(throws: EngineError.self) {
            try EngineHarness(#"{ "midi": { "type": "note", "channel": 1, "number": 19 }, "action": "mode" }"#)
        }
        #expect(throws: EngineError.self) {
            try EngineHarness(#"{ "midi": { "type": "note", "channel": 1, "number": 19 }, "action": "mode", "set": "SSB" }"#)
        }
    }
}
