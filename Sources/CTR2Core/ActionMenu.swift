import Foundation

/// A problem the start-up check found in one control.
public struct ControlProblem: Equatable {
    /// Index into `Config.controls`.
    public var control: Int
    /// The full message, naming the control (as the bridge logs it).
    public var message: String
    /// Only the reason, for showing next to the control.
    public var why: String
}

extension Config {
    /// What the bridge would refuse to start with, by control. Opens nothing.
    public func problems(catalogue: CIVCatalogue = .ic7300MK2) -> [ControlProblem] {
        Engine.review(controls, catalogue: catalogue).problems
    }

    /// Problems with labels, which only matter when writing the layout to the Quad.
    public func labelProblems() -> [ControlProblem] {
        var out: [ControlProblem] = []
        for (i, c) in controls.enumerated() {
            guard let l = c.label else { continue }
            if l.count > 8 { out.append(ControlProblem(control: i, message: "\"\(l)\" is longer than 8 characters", why: "The Quad shows 8 characters at most")) }
            if l.contains("=") || l.contains("\n") || l.contains("\r") {
                out.append(ControlProblem(control: i, message: "\"\(l)\" contains = or a line break", why: "Labels can't contain = or line breaks"))
            }
        }
        return out
    }

    /// The PTT control (the Quad's PTT note, 96–99), if there is one.
    public var pttControlIndex: Int? {
        controls.firstIndex { $0.action == .builtIn(.ptt) && $0.midi.type == .note && (96...99).contains($0.midi.number) }
    }
}

/// Everything a control can do, with names and groups for a menu.
public struct ActionChoice: Identifiable, Equatable {
    /// What `set` can be for this action.
    public enum SetKind: Equatable {
        /// No `set`.
        case none
        /// `mode`: one of these is required.
        case required([String])
        /// Choices and on/off: a button can pick one; without, it steps or flips.
        case pick([String])
        /// Levels: a button needs a value (0–255); a knob doesn't take one.
        case level
        /// Numbers: a button may set one; without, it cycles.
        case number(ClosedRange<Int>)
    }

    public var action: ControlAction
    public var id: String { action.name }
    public var title: String
    public var group: String
    public var onKnob: Bool
    public var onButton: Bool
    public var set: SetKind
    /// One line on what it does.
    public var help: String

    /// A label for the Quad (8 characters at most), with the `set` value if there is one: "AGC FAST".
    public func defaultLabel(set: ConfigValue? = nil) -> String {
        var parts = [shortTitle]
        switch set {
        case .name(let n)?: parts.append(n)
        case .number(let n)?: parts.append("\(n)")
        case nil: break
        }
        return String(parts.filter { !$0.isEmpty }.joined(separator: " ").prefix(8))
    }

    var shortTitle: String
}

public enum ActionMenu {
    /// Groups in menu order.
    public static let groups = ["Tuning", "RIT and XIT", "Mode and filter", "CW", "Transmit",
                                "Radio levels", "Radio on/off", "Radio choices", "Radio numbers", "Radio actions", "Advanced"]

    public static func choices(catalogue: CIVCatalogue = .ic7300MK2) -> [ActionChoice] {
        var out: [ActionChoice] = []
        for a in Action.allCases {
            let (title, short, group) = names(a)
            let set: ActionChoice.SetKind = a == .mode ? .required(RadioMode.allCases.map(\.rawValue)) : .none
            out.append(ActionChoice(action: .builtIn(a), title: title, group: group, onKnob: a.isKnob, onButton: !a.isKnob,
                                    set: set, help: help(a), shortTitle: short))
        }
        for f in catalogue.features where Action(rawValue: f.id) == nil {
            let group: String, set: ActionChoice.SetKind, onKnob: Bool, help: String
            switch f.kind {
            case .level:
                group = "Radio levels"; set = .level; onKnob = true
                help = "A knob nudges it; a button sets it to a value."
            case .toggle:
                group = "Radio on/off"; set = .pick(["OFF", "ON"]); onKnob = true
                help = "A button flips it, or sets ON or OFF. A knob switches it on clockwise, off anticlockwise."
            case .choice(let c):
                group = "Radio choices"; set = .pick(c.map(\.name)); onKnob = true
                help = "A button steps round, or picks one. A knob steps through, stopping at the ends."
            case .number(let lo, let hi):
                group = "Radio numbers"; set = .number(lo...hi); onKnob = true
                help = "A knob steps through \(lo)–\(hi). A button cycles, or sets one value."
            case .momentary:
                group = "Radio actions"; set = .none; onKnob = false
                help = "Buttons only."
            }
            out.append(ActionChoice(action: .feature(f.id), title: f.name, group: group, onKnob: onKnob, onButton: true,
                                    set: set, help: help, shortTitle: f.name))
        }
        return out
    }

    public static func choice(for action: ControlAction, catalogue: CIVCatalogue = .ic7300MK2) -> ActionChoice? {
        choices(catalogue: catalogue).first { $0.action == action }
    }

    private static func names(_ a: Action) -> (String, String, String) {
        switch a {
        case .tune: return ("VFO", "VFO", "Tuning")
        case .tuningStep: return ("Tuning step", "Step", "Tuning")
        case .modeStep: return ("Mode (knob)", "Mode", "Mode and filter")
        case .band: return ("Band", "Band", "Tuning")
        case .stepCycle: return ("Step up", "Step ^", "Tuning")
        case .stepDown: return ("Step down", "Step v", "Tuning")
        case .stepReset: return ("Step reset", "Step rst", "Tuning")
        case .bandUp: return ("Band up", "Band ^", "Tuning")
        case .bandDown: return ("Band down", "Band v", "Tuning")
        case .rit: return ("RIT offset", "RIT Fq", "RIT and XIT")
        case .xit: return ("XIT offset", "XIT Fq", "RIT and XIT")
        case .ritToggle: return ("RIT on/off", "RIT Tgl", "RIT and XIT")
        case .ritClear: return ("RIT clear", "RIT Clr", "RIT and XIT")
        case .xitToggle: return ("XIT on/off", "XIT Tgl", "RIT and XIT")
        case .mode: return ("Mode", "", "Mode and filter")
        case .modeCycle: return ("Next mode", "Mode", "Mode and filter")
        case .filterCycle: return ("Next filter", "Filter", "Mode and filter")
        case .pbtReset: return ("PBT reset", "PBT Rst", "Mode and filter")
        case .keySpeed: return ("Key speed", "WPM", "CW")
        case .cwPitch: return ("CW pitch", "Pitch", "CW")
        case .ptt: return ("PTT (hold)", "PTT", "Transmit")
        case .pttToggle: return ("PTT on/off", "PTT Tgl", "Transmit")
        case .civ: return ("Raw CI-V command", "CI-V", "Advanced")
        }
    }

    private static func help(_ a: Action) -> String {
        switch a {
        case .tune: return "Tunes the VFO in the current step."
        case .tuningStep: return "Clockwise for a larger step, stopping at the ends. The step shows on the Mac's screen. Best on the ring or Knob A, B or C, which click; Knob D is smooth, so there each flick moves one step."
        case .modeStep: return "One mode per click through those chosen under Radio, stopping at the ends. Ignored while the bridge is transmitting."
        case .band: return "One band per click, back to its last frequency and mode. Ignored while the bridge is transmitting."
        case .keySpeed: return "Keyer speed, 6–48 WPM."
        case .cwPitch: return "CW pitch in 5 Hz steps, 300–900 Hz."
        case .rit: return "RIT offset; switches RIT on. RIT and XIT share one offset on the radio."
        case .xit: return "XIT offset; switches XIT on. Shares the offset with RIT."
        case .stepCycle: return "Next tuning step, wrapping round."
        case .stepDown: return "Previous tuning step, stopping at the smallest."
        case .stepReset: return "Back to the first tuning step."
        case .bandUp: return "Next band, back to its last frequency and mode."
        case .bandDown: return "Previous band."
        case .mode: return "Selects one mode."
        case .modeCycle: return "Steps through the modes chosen under Radio."
        case .filterCycle: return "FIL1 > FIL2 > FIL3."
        case .pbtReset: return "Centres both Twin PBT controls."
        case .ritToggle: return "RIT on/off."
        case .ritClear: return "Zeroes the RIT/XIT offset and switches both off."
        case .xitToggle: return "XIT on/off."
        case .ptt: return "Transmits while held, with the safety timeout."
        case .pttToggle: return "Press to transmit, press again to receive (same safety timeout)."
        case .civ: return "Sends a CI-V command you type in hex, e.g. 07 B0. Can't key the radio."
        }
    }
}
