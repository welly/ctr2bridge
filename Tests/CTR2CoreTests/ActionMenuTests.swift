import Testing
@testable import CTR2Core

@Suite struct ActionMenuTests {
    @Test func everyActionIsListedOnceInAKnownGroup() {
        let all = ActionMenu.choices()
        #expect(Set(all.map(\.id)).count == all.count)
        for a in Action.allCases { #expect(all.contains { $0.action == .builtIn(a) }) }
        for f in CIVCatalogue.ic7300MK2.features where Action(rawValue: f.id) == nil {
            #expect(all.contains { $0.action == .feature(f.id) })
        }
        for c in all { #expect(ActionMenu.groups.contains(c.group), "\(c.id) in \(c.group)") }
    }

    @Test func knobsAndButtons() {
        #expect(ActionMenu.choice(for: .builtIn(.tune))?.onKnob == true)
        #expect(ActionMenu.choice(for: .builtIn(.tune))?.onButton == false)
        #expect(ActionMenu.choice(for: .feature("vfoSwap"))?.onKnob == false)
        #expect(ActionMenu.choice(for: .feature("agc"))?.onKnob == true)
        #expect(ActionMenu.choice(for: .feature("agc"))?.onButton == true)
    }

    @Test func defaultLabelsFitTheQuad() {
        for c in ActionMenu.choices() { #expect(c.defaultLabel().count <= 8, "\(c.id)") }
        #expect(ActionMenu.choice(for: .feature("agc"))?.defaultLabel(set: .name("FAST")) == "AGC FAST")
        #expect(ActionMenu.choice(for: .builtIn(.mode))?.defaultLabel(set: .name("CW")) == "CW")
        #expect(ActionMenu.choice(for: .builtIn(.ritClear))?.defaultLabel() == "RIT Clr")
    }

    @Test func problemsPointAtTheControl() {
        var c = Config.starter
        c.controls.append(ControlMapping(midi: MIDIMatch(type: .note, channel: 1, number: 7), action: .feature("afGain")))
        c.controls.append(ControlMapping(midi: MIDIMatch(type: .note, channel: 1, number: 8), action: .builtIn(.mode)))
        let p = c.problems()
        #expect(p.map(\.control) == [5, 6])
        #expect(p[0].why.contains("needs \"set\""))
        #expect(Config.starter.problems().isEmpty)
    }

    @Test func labelProblems() {
        var c = Config.starter
        c.controls[0].label = "Too long!"
        c.controls[1].label = "a=b"
        #expect(c.labelProblems().map(\.control) == [0, 1])
    }

    @Test func findsThePTTControl() {
        #expect(Config.starter.pttControlIndex == 4)
    }
}
