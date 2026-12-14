import Foundation

/// The list of everything a control can do, built from the code so it can't fall out of date.
/// `ctr2bridge actions` prints it; README's "Actions you can map" section is this text.
public enum ActionReference {
    /// Markdown: built-in actions, then the radio's catalogue features grouped by kind.
    public static func markdown(catalogue: CIVCatalogue = .ic7300MK2) -> String {
        var out = """
        **Built in**

        | Action | On | Does |
        |---|---|---|

        """
        for a in Action.allCases {
            out += "| `\(a.rawValue)` | \(a.isKnob ? "knob" : "button") | \(describe(a)) |\n"
        }

        // Built-in names win (keySpeed and cwPitch), so those features can't be named directly.
        let features = catalogue.features.filter { Action(rawValue: $0.id) == nil }
        func section(_ title: String, _ intro: String, _ rows: [CIVFeature], _ detail: (CIVFeature) -> String) {
            guard !rows.isEmpty else { return }
            out += "\n**\(title)**\n\n\(intro)\n\n| Action | Name | Values |\n|---|---|---|\n"
            for f in rows { out += "| `\(f.id)` | \(f.name) | \(detail(f)) |\n" }
        }
        let levels = features.filter { if case .level = $0.kind { return true }; return false }
        let toggles = features.filter { if case .toggle = $0.kind { return true }; return false }
        let choices = features.filter { if case .choice = $0.kind { return true }; return false }
        let numbers = features.filter { if case .number = $0.kind { return true }; return false }
        let momentary = features.filter { if case .momentary = $0.kind { return true }; return false }

        section("Radio levels",
                "A knob nudges the level (or a slider sets it). A button needs `\"set\"`, e.g. `\"set\": 128`.",
                levels) { f in f.centre.map { "0–255, centre \($0) (shown as ±)" } ?? "0–255" }
        section("Radio on/off",
                "A button flips it, or sets it with `\"set\": \"ON\"`/`\"OFF\"`. A knob with an `encoder` switches it on clockwise, off anticlockwise.",
                toggles) { _ in "`OFF`, `ON`" }
        section("Radio choices",
                "A button cycles round (only `\"values\"` if given) or picks one with `\"set\"`. A knob with an `encoder` steps through them, stopping at the ends.",
                choices) { f in
            guard case .choice(let c) = f.kind else { return "" }
            return c.map { "`\($0.name)`" }.joined(separator: ", ")
        }
        section("Radio numbers",
                "A knob steps through the range, stopping at the ends. A button cycles or uses `\"set\"`.",
                numbers) { f in
            guard case .number(let lo, let hi) = f.kind else { return "" }
            return "\(lo)–\(hi)"
        }
        section("Radio actions", "Buttons only.", momentary) { _ in "" }
        return out
    }

    // Exhaustive, so a new built-in action can't be added without describing it.
    private static func describe(_ a: Action) -> String {
        switch a {
        case .tune: return "VFO, in the current tuning step"
        case .tuningStep: return "Larger or smaller tuning step from `tuningSteps`, one per click, stopping at the ends"
        case .modeStep: return "Next or previous mode in `modes`, one per click, stopping at the ends"
        case .band: return "Next or previous band in `bands`, one per click, remembering the last frequency and mode on each"
        case .keySpeed: return "Keyer speed in WPM, 6–48 (for your paddle)"
        case .cwPitch: return "CW pitch in 5 Hz steps, 300–900 Hz"
        case .rit: return "RIT offset; switches RIT on. Icom radios share one offset between RIT and XIT"
        case .xit: return "XIT (ΔTX) offset; switches XIT on. Same offset as RIT"
        case .stepCycle: return "Next tuning step from `tuningSteps`, wrapping round"
        case .stepDown: return "Previous tuning step, stopping at the smallest"
        case .stepReset: return "Back to the first tuning step"
        case .bandUp: return "Next band in `bands`, remembering the last frequency and mode on each"
        case .bandDown: return "Previous band"
        case .mode: return "Select the mode in `\"set\"`: \(RadioMode.allCases.map { "`\($0.rawValue)`" }.joined(separator: ", "))"
        case .modeCycle: return "Next mode in `modes`"
        case .filterCycle: return "FIL1 > FIL2 > FIL3"
        case .pbtReset: return "Centre both Twin PBT controls"
        case .ritToggle: return "RIT on/off"
        case .ritClear: return "Zero the RIT/XIT offset and switch both off"
        case .xitToggle: return "XIT (ΔTX) on/off"
        case .ptt: return "**Transmit while held**, with the PTT safeguards"
        case .pttToggle: return "Press to transmit, press again to receive (same safeguards)"
        case .civ: return "Send the CI-V command in `\"bytes\"`, e.g. `\"07 B0\"`. Can't key the radio"
        }
    }
}
