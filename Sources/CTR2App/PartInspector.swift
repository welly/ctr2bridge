import AppKit
import CTR2Core
import SwiftUI

/// The selected part's slots: what each turn or press does, its label and Dial type.
struct PartInspector: View {
    @Bindable var editor: ConfigEditor
    let part: QuadPart
    @Environment(\.undoManager) private var undo

    var body: some View {
        Form {
            Section {
                Text(part.about).foregroundStyle(.secondary)
            } header: {
                Text(part.name).font(.title2.bold()).foregroundStyle(.primary)
            }
            ForEach(part.slots, id: \.self) { slot in
                SlotEditor(editor: editor, slot: slot)
            }
            if case .sw(.sw1) = part { PTTSection(editor: editor) }
            QuadLabelsSection(editor: editor)
        }
        .formStyle(.grouped)
    }
}

struct SlotEditor: View {
    @Bindable var editor: ConfigEditor
    let slot: QuadSlot
    @Environment(\.undoManager) private var undo

    private var index: Int? { editor.index(at: slot) }
    private var control: ControlMapping? { index.map { editor.draft.controls[$0] } }
    private var choice: ActionChoice? { control.flatMap { ActionMenu.choice(for: $0.action) } }

    var body: some View {
        Section(slot.shortName) {
            Picker("Does", selection: actionBinding) {
                Text(slot == .ring ? "Leave as it is on the Quad" : "Nothing").tag("")
                if slot == .ring {
                    Section("The Quad's own modes") {
                        ForEach(QuadRingMode.allCases, id: \.self) { m in Text(m.title).tag("ring:\(m.rawValue)") }
                    }
                }
                ForEach(ActionMenu.groups, id: \.self) { g in
                    let items = ActionMenu.choices().filter { $0.group == g && (slot.isDial ? $0.onKnob : $0.onButton) }
                        .filter { $0.action != .builtIn(.ptt) }   // PTT is the Quad's PTT note, set under SW1
                    if !items.isEmpty {
                        Section(g) {
                            ForEach(items) { c in Text(c.title).tag(c.id) }
                        }
                    }
                }
                // Something the menu doesn't offer here (from a hand-written config): keep it visible.
                if let c = control, !ActionMenu.choices().contains(where: { $0.action == c.action && (slot.isDial ? $0.onKnob : $0.onButton) }) {
                    Text(c.action.name).tag(c.action.name)
                }
            }
            if slot == .ring, control == nil {
                Text(ringHelp).font(.caption).foregroundStyle(.secondary)
            }
            if let choice, let control {
                Text(choice.help).font(.caption).foregroundStyle(.secondary)
                if !slot.isDial { setEditor(choice, control) }
                if control.action == .builtIn(.civ) {
                    CommitField("CI-V bytes", text: control.bytes ?? "", prompt: "07 B0") { v in
                        editor.edit(slot, "Change CI-V bytes", undo: undo) { $0.bytes = v }
                    }
                    .font(.body.monospaced())
                }
                CommitField("Label", text: control.label ?? "", prompt: choice.defaultLabel(set: control.set)) { v in
                    editor.edit(slot, "Change label", undo: undo) { $0.label = v.isEmpty ? nil : v }
                }
                if let l = control.label, l.count > 8 {
                    Text("The Quad shows 8 characters at most (this is \(l.count)).").font(.caption).foregroundStyle(.red)
                }
                if slot.isDial {
                    Picker("Dial type", selection: encoderBinding) {
                        ForEach([EncoderMode.wheelA, .wheelB, .wheelBr, .sliderA, .sliderB], id: \.self) { e in
                            Text(e.rawValue).tag(e)
                        }
                    }
                    Text(encoderHelp(control.encoder ?? .wheelA)).font(.caption).foregroundStyle(.secondary)
                }
                numberLine(control)
                ForEach(problems, id: \.self) { p in
                    Label(p, systemImage: "exclamationmark.circle.fill").foregroundStyle(.red).font(.callout)
                }
            }
        }
    }

    private var problems: [String] {
        guard let index else { return [] }
        return (editor.problems + editor.labelProblems).filter { $0.control == index }.map(\.why)
    }

    private var actionBinding: Binding<String> {
        Binding(get: {
            if let control { return control.action.name }
            if slot == .ring, let m = editor.draft.quadRingMode { return "ring:\(m.rawValue)" }
            return ""
        }, set: { id in
            if id.hasPrefix("ring:") {
                if let m = QuadRingMode(rawValue: String(id.dropFirst(5))) { editor.setRing(m, undo: undo) }
                return
            }
            if id.isEmpty { editor.clear(slot, undo: undo); return }
            guard let c = ActionMenu.choices().first(where: { $0.id == id }) else { return }
            var set: ConfigValue?
            switch c.set {
            case .required(let names): set = .name(names[0])
            case .level where !slot.isDial: set = .number(c.action == .feature("afGain") ? 64 : 128)
            default: set = nil
            }
            editor.place(c, set: set, at: slot, undo: undo)
        })
    }

    private var ringHelp: String {
        switch editor.draft.quadRingMode {
        case nil: return "Program Quad won't change the Quad's Ring CTL setting."
        case .navigation: return "The ring changes menu pages, or the Dial on the Quad's screen. It sends nothing to the radio."
        case .fineTune: return "On the Quad's Dial page, touch the edge of the screen, then turn the ring to change that Dial by one count a click. After 3 seconds without a turn it goes back to navigating."
        case .sync2Dial: return "The ring adjusts whichever Dial is selected on the Quad, from any page. The Dial needs a control in this app to do anything. Use the on-screen controls to change pages."
        }
    }

    private var encoderBinding: Binding<EncoderMode> {
        Binding(get: { control?.encoder ?? .wheelA }, set: { e in
            editor.edit(slot, "Change Dial type", undo: undo) { $0.encoder = e }
        })
    }

    /// One-press actions: which value a press sets (or none, to step round).
    @ViewBuilder
    private func setEditor(_ choice: ActionChoice, _ control: ControlMapping) -> some View {
        switch choice.set {
        case .none:
            EmptyView()
        case .required(let names):
            Picker("Mode", selection: setNameBinding(choice, fallback: names[0])) {
                ForEach(names, id: \.self) { Text($0).tag($0) }
            }
        case .pick(let names):
            Picker("Press", selection: setNameBinding(choice, fallback: "")) {
                Text(names == ["OFF", "ON"] ? "Flips on/off" : "Steps round").tag("")
                ForEach(names, id: \.self) { Text("Sets \($0)").tag($0) }
            }
        case .level:
            LabeledContent("Sets it to") {
                HStack {
                    Slider(value: setNumberBinding(choice, fallback: 128), in: 0...255, step: 1)
                    Text("\(control.set.flatMap { if case .number(let n) = $0 { return n }; return nil } ?? 128)")
                        .monospacedDigit().frame(width: 32, alignment: .trailing)
                }
            }
        case .number(let range):
            Picker("Press", selection: Binding(get: { control.set == nil ? "cycle" : "set" }, set: { v in
                setValue(choice, v == "cycle" ? nil : .number(range.lowerBound))
            })) {
                Text("Steps round").tag("cycle")
                Text("Sets a value").tag("set")
            }
            if case .number(let n)? = control.set {
                Stepper("Value: \(n)", value: Binding(get: { n }, set: { setValue(choice, .number($0)) }), in: range)
            }
        }
    }

    private func setNameBinding(_ choice: ActionChoice, fallback: String) -> Binding<String> {
        Binding(get: {
            if case .name(let s)? = control?.set { return s }
            return fallback
        }, set: { s in setValue(choice, s.isEmpty ? nil : .name(s)) })
    }

    private func setNumberBinding(_ choice: ActionChoice, fallback: Int) -> Binding<Double> {
        Binding(get: {
            if case .number(let n)? = control?.set { return Double(n) }
            return Double(fallback)
        }, set: { d in setValue(choice, .number(Int(d))) })
    }

    /// Changes the value a press sets. Alone on its slot, the control keeps its Button and only the value (and a
    /// label that was the default) changes; shared with another slot, this slot gets a control of its own.
    private func setValue(_ choice: ActionChoice, _ value: ConfigValue?) {
        guard let control, control.set != value else { return }
        if control.quad == [slot] {
            let oldDefault = choice.defaultLabel(set: control.set)
            editor.edit(slot, "Change \(slot.displayName)", undo: undo) { c in
                c.set = value
                if c.label == nil || c.label == oldDefault {
                    let l = choice.defaultLabel(set: value)
                    c.label = l.isEmpty ? nil : l
                }
                c.name = "\(slot.displayName): \(c.label ?? choice.title)"
            }
        } else {
            editor.place(choice, set: value, at: slot, undo: undo)
        }
    }

    @ViewBuilder
    private func numberLine(_ control: ControlMapping) -> some View {
        let others = (control.quad ?? []).filter { $0 != slot }.map(\.displayName)
        let what = control.midi.type == .cc ? "Dial \(control.midi.number) (CC \(control.midi.number))"
                                            : "Button \(control.midi.number) (note \(control.midi.number))"
        LabeledContent("Sends", value: what)
            .foregroundStyle(.secondary)
        if !others.isEmpty {
            Text("Shared with \(others.joined(separator: ", ")).").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func encoderHelp(_ e: EncoderMode) -> String {
        switch e {
        case .wheelA: return "Nudges from wherever the radio is; faster turns move further. Best for most things."
        case .wheelB, .wheelBr: return "One step per click, whatever the speed."
        case .sliderA: return "Sends its own position (0–127), so it can drift away from the radio."
        case .sliderB: return "Centred position, touch the label to re-centre. Suits RIT and XIT, but they share one offset on the radio."
        default: return ""
        }
    }
}

/// SW1's PTT: the Quad sends the PTT note (96–99) from SW1, the Key/PTT jack and the PTT page.
struct PTTSection: View {
    @Bindable var editor: ConfigEditor
    @Environment(\.undoManager) private var undo

    var body: some View {
        Section("PTT") {
            Picker("PTT note", selection: Binding(get: {
                editor.draft.pttControlIndex.map { editor.draft.controls[$0].midi.number } ?? 0
            }, set: { n in
                editor.change(undo, "Change PTT") { c in
                    if let i = c.pttControlIndex {
                        if n == 0 { c.controls.remove(at: i) } else { c.controls[i].midi.number = n }
                    } else if n != 0 {
                        let ch = c.controls.first?.midi.channel ?? 1
                        c.controls.append(ControlMapping(name: "PTT (SW1 / Key-PTT jack / PTT page), PTT->MIDI \(n)",
                                                         midi: MIDIMatch(type: .note, channel: ch, number: n), action: .builtIn(.ptt)))
                    }
                }
            })) {
                Text("Off").tag(0)
                ForEach(96...99, id: \.self) { Text("Note \($0)").tag($0) }
            }
            Text("Transmits while SW1 (with the Quad's PTT setting on), the Key/PTT jack or the PTT page is held. Drops after the PTT timeout (Radio page).")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// Where the Quad's Button labels come from, for choosing free Buttons.
struct QuadLabelsSection: View {
    @Bindable var editor: ConfigEditor

    var body: some View {
        Section("Quad Buttons") {
            if let f = editor.quadLabelsFile {
                LabeledContent("Labels from", value: f.lastPathComponent)
            } else {
                Text("No Quad export yet, so new presses take Buttons 7 and up that this config doesn't use. Choose an export from the Quad so they only take Buttons still called BtnNN.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Button("Choose Quad Export…") {
                let panel = NSOpenPanel()
                panel.allowedContentTypes = []
                panel.allowsOtherFileTypes = true
                panel.message = "Choose a .CTR2 settings file exported from the Quad"
                panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser
                if panel.runModal() == .OK, let url = panel.url { editor.importQuadFile(url) }
            }
        }
    }
}

/// A text field that changes the config when you press Return or leave it, not on every key.
struct CommitField: View {
    let title: String
    let prompt: String?
    let commit: (String) -> Void
    private let value: String
    @State private var text: String
    @FocusState private var focused: Bool

    init(_ title: String, text: String, prompt: String? = nil, commit: @escaping (String) -> Void) {
        self.title = title
        self.value = text
        self.prompt = prompt
        self.commit = commit
        _text = State(initialValue: text)
    }

    var body: some View {
        TextField(title, text: $text, prompt: prompt.map { Text($0) })
            .focused($focused)
            .onSubmit { send() }
            .onChange(of: focused) { _, f in if !f { send() } }
            .onChange(of: value) { _, v in if !focused { text = v } }
    }

    private func send() {
        let t = text.trimmingCharacters(in: .whitespaces)
        if t != value { commit(t) }
    }
}
