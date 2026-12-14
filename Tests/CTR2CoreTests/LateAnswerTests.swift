import Foundation
import Testing
@testable import CTR2Core

/// The radio can answer a poll just after a press has changed the same setting, still giving the old value.
/// Believing it made the next press repeat the last one ("Lock ON" twice, seen on the radio 2026-12-14).
@Suite("Engine: late answers from the radio")
struct LateAnswerTests {
    private static func button(_ action: String) -> String {
        #"{ "midi": { "type": "note", "channel": 1, "number": 44 }, "action": "\#(action)" }"#
    }

    @Test func aLateAnswerDoesNotUndoAToggle() throws {
        let h = try EngineHarness(Self.button("lock"))
        h.radioSays(.feature("lock", 0))
        h.press(44)
        h.radioSays(.feature("lock", 0))    // asked for before the press
        h.press(44)
        #expect(h.link.sets.map(\.1) == [1, 0])
    }

    @Test func aLateAnswerDoesNotRepeatAChoiceOrALevelStep() throws {
        let agc = try EngineHarness(Self.button("agc"))
        agc.radioSays(.feature("agc", 0))
        agc.press(44)
        agc.radioSays(.feature("agc", 0))
        agc.press(44)
        #expect(agc.link.sets.map(\.1) == [1, 2])

        let vol = try EngineHarness(#"{ "midi": { "type": "cc", "channel": 1, "number": 101 }, "action": "afGain" }"#)
        vol.radioSays(.feature("afGain", 100))
        vol.cc(101, 65)
        vol.radioSays(.feature("afGain", 100))
        vol.cc(101, 65)
        #expect(vol.link.sets.map(\.1) == [103, 106])
    }

    @Test func aLateAnswerDoesNotUndoRITOrXIT() throws {
        let rit = try EngineHarness(Self.button("ritToggle"))
        rit.press(44)
        rit.radioSays(.ritEnabled(false))
        rit.press(44)
        #expect(rit.link.rit == ["rit on", "rit off"])

        let xit = try EngineHarness(Self.button("xitToggle"))
        xit.press(44)
        xit.radioSays(.xitEnabled(false))
        xit.press(44)
        #expect(xit.link.rit == ["xit on", "xit off"])

        let knob = try EngineHarness(#"{ "midi": { "type": "cc", "channel": 1, "number": 107 }, "action": "rit", "encoder": "WheelA" }"#)
        knob.cc(107, 65)
        knob.radioSays(.ritOffset(0))
        knob.cc(107, 65)
        #expect(knob.link.rit == ["rit on", "offset 10", "offset 20"])
    }

    @Test func aLateAnswerDoesNotRepeatAMode() throws {
        let h = try EngineHarness(Self.button("modeCycle"), settings: #""modes": ["CW", "USB", "LSB"],"#)
        h.radioSays(.mode(.CW, filter: 1))
        h.press(44)
        h.radioSays(.mode(.CW, filter: 1))
        h.press(44)
        #expect(h.link.modes == [.USB, .LSB])
    }

    /// Only the setting just changed is guarded, and only briefly: front-panel changes still count.
    @Test func otherSettingsAndLaterAnswersAreBelieved() throws {
        let h = try EngineHarness(Self.button("lock") + #", { "midi": { "type": "note", "channel": 1, "number": 45 }, "action": "vox" }"#)
        h.press(44)                          // lock on
        h.radioSays(.feature("vox", 1))      // someone else switched VOX on
        h.press(45)
        #expect(h.link.lastSet! == ("vox", 0))

        h.waitOutLateAnswers()
        h.radioSays(.feature("lock", 0))     // unlocked on the front panel
        h.press(44)
        #expect(h.link.lastSet! == ("lock", 1))
    }

    /// After the cable has been out, the radio's answers are the truth, however recent the last change.
    @Test func answersAfterAReconnectAreBelieved() throws {
        let h = try EngineHarness(Self.button("lock"))
        h.press(44)
        h.link.onConnectionChange?(false)
        h.link.onConnectionChange?(true)
        h.engine.waitUntilIdle()
        h.radioSays(.feature("lock", 0))
        h.press(44)
        #expect(h.link.sets.map(\.1) == [1, 1])
    }
}
