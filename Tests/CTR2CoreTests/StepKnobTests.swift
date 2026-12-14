import Foundation
import Testing
@testable import CTR2Core

/// Knob D turns smoothly and sends a message every 20-60 ms, so one flick is several messages.
@Suite("Engine: tuning step and mode on a knob")
struct StepKnobTests {
    private func harness() throws -> EngineHarness {
        try EngineHarness(#"""
            { "midi": { "type": "cc", "channel": 1, "number": 102 }, "action": "tuningStep", "encoder": "WheelA", "quad": ["knobD.push"] },
            { "midi": { "type": "cc", "channel": 1, "number": 103 }, "action": "modeStep", "encoder": "WheelA", "quad": ["knobD.turn"] },
            { "midi": { "type": "cc", "channel": 1, "number": 104 }, "action": "band", "encoder": "WheelA", "quad": ["knobD.push"] },
            { "midi": { "type": "note", "channel": 1, "number": 99 }, "action": "ptt" }
            """#, settings: #""tuningSteps": [10, 100, 1000, 5000], "modes": ["CW", "USB", "LSB"], "bands": [{"name":"40m","low":7000000,"high":7200000,"start":7030000},{"name":"20m","low":14000000,"high":14350000,"start":14060000},{"name":"15m","low":21000000,"high":21450000,"start":21060000}],"#)
    }

    private func pause() { Thread.sleep(forTimeInterval: 0.25) }

    /// Five messages 25 ms apart, as Knob D sent on 2026-12-14.
    private func flick(_ h: EngineHarness, _ cc: Int, up: Bool = true) {
        for _ in 0..<5 { h.cc(cc, up ? 65 : 63); Thread.sleep(forTimeInterval: 0.025) }
    }

    @Test func aFlickMovesOneStep() throws {
        let h = try harness()
        flick(h, 102)
        #expect(h.engine.state.stepHz == 100)
        pause()
        flick(h, 102)
        #expect(h.engine.state.stepHz == 1000)
        pause()
        flick(h, 102, up: false)
        #expect(h.engine.state.stepHz == 100)
    }

    @Test(arguments: ["knobC.push", "ring"])
    func controlsThatClickMoveOncePerClick(place: String) throws {
        let h = try EngineHarness(#"{ "midi": { "type": "cc", "channel": 1, "number": 102 }, "action": "tuningStep", "encoder": "WheelA", "quad": ["\#(place)"] }"#,
                                  settings: #""tuningSteps": [10, 100, 1000, 5000],"#)
        h.cc(102, 65); h.cc(102, 65)
        #expect(h.engine.state.stepHz == 1000)
    }

    @Test func aWobbleBackAtTheEndOfAFlickIsIgnored() throws {
        let h = try harness()
        flick(h, 102)
        h.cc(102, 63)
        #expect(h.engine.state.stepHz == 100)
    }

    @Test func turningWithoutAPauseKeepsMovingSlowly() throws {
        let h = try harness()
        let end = Date().addingTimeInterval(0.9)
        while Date() < end { h.cc(102, 65); Thread.sleep(forTimeInterval: 0.02) }
        #expect(h.engine.state.stepHz == 1000)
    }

    @Test func aTurnAtTheEndStillShowsTheStep() throws {
        let h = try harness()
        h.cc(102, 63)
        #expect(h.engine.state.stepHz == 10)
        #expect(h.engine.state.stepPicks == 1)
    }

    @Test func aFlickMovesOneModeAndOneBand() throws {
        let h = try harness()
        h.radioSays(.mode(.CW, filter: 1))
        h.radioSays(.frequency(7_050_000))
        flick(h, 103)
        #expect(h.link.modes == [.USB])
        flick(h, 104)
        #expect(h.engine.state.frequency == 14_060_000)
    }

    @Test func aModeNotInTheListGoesToTheFirst() throws {
        let h = try harness()
        h.radioSays(.mode(.AM, filter: 1))
        h.cc(103, 63)
        #expect(h.link.modes == [.CW])
    }

    @Test func modeDoesNotChangeWhileTransmitting() throws {
        let h = try harness()
        h.radioSays(.mode(.CW, filter: 1))
        h.note(99, on: true)
        h.cc(103, 65)
        #expect(h.link.modes.isEmpty)
        h.note(99, on: false)
        pause()
        h.cc(103, 65)
        #expect(h.link.modes == [.USB])
    }
}
