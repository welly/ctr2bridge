import Foundation
import Testing
@testable import CTR2Core

private func slot(_ s: String) -> QuadSlot { QuadSlot(s)! }
private func numbers(_ c: Config) -> [String: Int] {
    Dictionary(uniqueKeysWithValues: c.controls.flatMap { ctl in (ctl.quad ?? []).map { ($0.description, ctl.midi.number) } })
}

@Suite("Editing the Quad layout")
struct QuadLayoutEditingTests {
    @Test func existingNumbersNeverChange() throws {
        var c = Config.starter
        let before = numbers(c)
        try c.place(ControlAction("ritClear"), at: slot("knobB.short"), label: "RIT Clr")
        try c.place(ControlAction("nrLevel"), at: slot("knobC.push"), label: "NR Lvl")
        for (k, v) in before { #expect(numbers(c)[k] == v) }
    }

    @Test func aNewDialLeavesTheRingsDialsFree() throws {
        var c = Config.starter                                     // uses 100, 101, 107, 108
        let d = try c.place(ControlAction("rfGain"), at: slot("knobA.push"))
        #expect(d.midi == MIDIMatch(type: .cc, channel: 1, number: 106))
        #expect(d.encoder == .wheelA)
        let r = try c.place(ControlAction("rit"), at: slot("knobD.push"))
        #expect(r.midi.number == 107)                              // shares Knob B's RIT Dial
        #expect(c.control(at: slot("knobB.turn"))?.quad == [slot("knobB.turn"), slot("knobD.push")])
    }

    @Test func buttonsPreferOneAlreadyLabelledForTheJob() throws {
        var c = Config.starter
        var labels = Dictionary(uniqueKeysWithValues: (1...60).map { ($0, "Btn\($0)") })
        labels[11] = "XIT Tgl"
        labels[7] = "CW"                                           // relabelled: not free
        let x = try c.place(ControlAction("xitToggle"), at: slot("knobC.short"), label: "XIT Tgl", quadLabels: labels)
        #expect(x.midi == MIDIMatch(type: .note, channel: 1, number: 11))
        let s = try c.place(ControlAction("split"), at: slot("knobC.long"), label: "Split", quadLabels: labels)
        #expect(s.midi.number == 8)                                // 7 is relabelled "CW"
    }

    @Test func withoutTheQuadsLabelsButtonsStartAfterTheTouchscreenPage() throws {
        var c = Config.starter
        #expect(try c.place(ControlAction("split"), at: slot("sw2.short")).midi.number == 7)
    }

    @Test func replacingASlotDropsAControlLeftWithNowhereToGo() throws {
        var c = Config.starter
        try c.place(ControlAction("rfGain"), at: slot("knobA.turn"))
        #expect(!c.controls.contains { $0.action == ControlAction("afGain") })
        #expect(c.control(at: slot("knobA.turn"))?.action == ControlAction("rfGain"))
        #expect(c.controls.contains { $0.action == ControlAction("ptt") })   // never placed, so untouched
    }

    @Test func placingTheSameAgainKeepsItsNumber() throws {
        var c = Config.starter
        let before = c.control(at: slot("knobB.turn"))!.midi.number
        let after = try c.place(ControlAction("rit"), at: slot("knobB.turn"), label: "RIT", encoder: .wheelA)
        #expect(after.midi.number == before)
        #expect(after.label == "RIT" && after.encoder == .wheelA)
    }

    @Test func oneShotSettingsAreDifferentControls() throws {
        var c = Config.starter
        let fast = try c.place(ControlAction("agc"), set: .name("FAST"), at: slot("sw2.short"))
        let slow = try c.place(ControlAction("agc"), set: .name("SLOW"), at: slot("sw2.long"))
        #expect(fast.midi.number != slow.midi.number)
    }

    @Test func runsOutPolitely() throws {
        var c = Config.starter
        c.controls = (100...117).map { ControlMapping(midi: MIDIMatch(type: .cc, channel: 1, number: $0), action: .feature("x\($0)")) }
        #expect(throws: QuadLayoutEditError.noFreeDial) { try c.place(ControlAction("rfGain"), at: slot("knobA.push")) }
        c.controls = (1...60).map { ControlMapping(midi: MIDIMatch(type: .note, channel: 1, number: $0), action: .feature("y\($0)")) }
        #expect(throws: QuadLayoutEditError.noFreeButton) { try c.place(ControlAction("split"), at: slot("sw2.short")) }
    }

    @Test func theRingOnlyGetsDialsItCanBeSetTo() throws {
        var c = Config.starter                                     // uses 100, 101, 107, 108
        #expect(try c.place(ControlAction("band"), at: .ring).midi.number == 102)
        // Already on a Dial the ring can't use: it gets one of its own.
        #expect(try c.place(ControlAction("rit"), at: .ring).midi.number == 102)
        #expect(c.control(at: slot("knobB.turn"))?.midi.number == 107)
        c.controls = (100...105).map { ControlMapping(midi: MIDIMatch(type: .cc, channel: 1, number: $0), action: .feature("x\($0)")) }
        #expect(throws: QuadLayoutEditError.noFreeRingDial) { try c.place(ControlAction("band"), at: .ring) }
    }

    @Test func slotNamesForPeople() {
        #expect(slot("knobD.turn").displayName == "Knob D turn")
        #expect(slot("knobA.push").displayName == "Knob A push and turn")
        #expect(slot("sw2.long").displayName == "SW2 long press")
        #expect(QuadSlot.ring.displayName == "Gray ring")
    }

    @Test func aPlacedLayoutWritesToTheQuad() throws {
        // What the configurator makes must pass the same checks as `quad write` and the bridge's start-up.
        var c = Config.starter
        try c.place(ControlAction("stepCycle"), at: slot("knobD.short"), label: "Step ^")
        try c.place(ControlAction("bandUp"), at: slot("sw2.short"), label: "Band ^")
        try c.place(ControlAction("keySpeed"), at: .ring, label: "Key Spd")
        let engine = Engine(config: c, link: FakeLink())
        try engine.check()
    }

    @Test func rawCommandsAreNeverShared() throws {
        var c = Config.starter
        let a = try c.place(.builtIn(.civ), at: QuadSlot("knobA.short")!)
        let b = try c.place(.builtIn(.civ), at: QuadSlot("knobA.long")!)
        #expect(a.midi.number != b.midi.number)
    }
}
