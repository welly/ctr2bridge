import Foundation
import Testing
@testable import CTR2Core

@Suite("Engine: bands on a knob")
struct BandKnobTests {
    private static let bands = #""bands": [{"name":"40m","low":7000000,"high":7200000,"start":7030000},{"name":"20m","low":14000000,"high":14350000,"start":14060000},{"name":"15m","low":21000000,"high":21450000,"start":21060000}],"#
    private func harness() throws -> EngineHarness {
        let h = try EngineHarness(#"""
            { "midi": { "type": "cc", "channel": 1, "number": 102 }, "action": "band", "encoder": "WheelA", "quad": ["knobC.turn"] },
            { "midi": { "type": "note", "channel": 1, "number": 4 }, "action": "bandUp" },
            { "midi": { "type": "note", "channel": 1, "number": 99 }, "action": "ptt" }
            """#, settings: Self.bands)
        h.radioSays(.frequency(14_100_000))
        return h
    }

    @Test func eachClickIsOneBandAndRemembersWhereYouWere() throws {
        let h = try harness()
        h.cc(102, 65)
        #expect(h.engine.state.frequency == 21_060_000)
        h.cc(102, 63)
        #expect(h.engine.state.frequency == 14_100_000)
        h.cc(102, 63)
        #expect(h.engine.state.frequency == 7_030_000)
        h.cc(102, 64)
        #expect(h.engine.state.frequency == 7_030_000)
    }

    @Test func aFastTurnDoesNotSkipBands() throws {
        let h = try harness()
        h.cc(102, 60)
        #expect(h.engine.state.frequency == 7_030_000)
    }

    @Test func bandsDoNotChangeWhileTransmitting() throws {
        let h = try harness()
        h.note(99, on: true)
        h.cc(102, 65)
        h.press(4)
        #expect(h.engine.state.frequency == 14_100_000)
        h.note(99, on: false)
        h.cc(102, 65)
        #expect(h.engine.state.frequency == 21_060_000)
    }

    @Test func itFitsTheRingWithAWheelADial() throws {
        var c = Config.starter
        let ctl = try c.place(.builtIn(.band), at: .ring, label: "Band")
        #expect(ctl.encoder == .wheelA)
        #expect(c.problems().isEmpty)
    }
}
