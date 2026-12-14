import AppKit
import CTR2Core
import SwiftUI

/// A physical part of the Quad: a knob, a switch or the gray ring.
enum QuadPart: Hashable, CaseIterable {
    case knob(QuadSlot.Knob), sw(QuadSlot.Switch), ring

    static var allCases: [QuadPart] {
        [.knob(.knobD), .knob(.knobA), .knob(.knobB), .knob(.knobC), .sw(.sw1), .sw(.sw2), .ring]
    }

    var name: String {
        switch self {
        case .knob(let k): return "Knob " + k.rawValue.dropFirst(4)
        case .sw(let s): return s.rawValue.uppercased()
        case .ring: return "Gray ring"
        }
    }

    var about: String {
        switch self {
        case .knob(.knobD): return "The large smooth knob, usually the VFO."
        case .knob: return "Detent knob with a push switch."
        case .sw(.sw1): return "Pushbutton. Also the PTT switch when the Quad's PTT setting is on (wired to the Key/PTT jack's ring)."
        case .sw: return "Pushbutton with short and long press."
        case .ring: return "The ring around the screen, 12 clicks a turn. Program Quad sets the Quad's Ring CTL to what you choose here: one of its own modes, or an action."
        }
    }

    var slots: [QuadSlot] {
        switch self {
        case .knob(let k): return [.turn(k), .pushTurn(k), .press(.knob(k), long: false), .press(.knob(k), long: true)]
        case .sw(let s): return [.press(.switch(s), long: false), .press(.switch(s), long: true)]
        case .ring: return [.ring]
        }
    }

    /// Centre and radius in the drawing's 560 × 540 space (the same layout as the web configurator).
    var geometry: (x: CGFloat, y: CGFloat, r: CGFloat) {
        switch self {
        case .knob(.knobD): return (390, 378, 80)
        case .knob(.knobA): return (190, 410, 34)
        case .knob(.knobB): return (440, 92, 32)
        case .knob(.knobC): return (452, 228, 32)
        case .sw(.sw1): return (82, 322, 22)
        case .sw(.sw2): return (82, 404, 22)
        case .ring: return (190, 175, 121)
        }
    }
}

extension QuadSlot {
    /// The slot's name within its part: "Turn", "Push and turn", "Short press", "Long press".
    var shortName: String {
        switch self {
        case .turn: return "Turn"
        case .pushTurn: return "Push and turn"
        case .press(_, let long): return long ? "Long press" : "Short press"
        case .ring: return "Turn"
        }
    }
}

struct ControlsView: View {
    let model: BridgeModel
    @Bindable var editor: ConfigEditor
    @State private var part: QuadPart = .knob(.knobD)
    @State private var session: QuadSession?

    var body: some View {
        // Not HSplitView: it won't shrink its panes with the window, so a small window lost both edges.
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                QuadDrawing(editor: editor, model: model, selection: $part)
                    .padding(20)
                    .frame(minWidth: 300, maxWidth: .infinity, maxHeight: .infinity)
                ProblemsBar(editor: editor)
            }
            Divider()
            PartInspector(editor: editor, part: part)
                .frame(width: 370)
        }
        .navigationTitle("Controls")
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button { session = QuadSession(editor: editor) } label: {
                    Label("Program Quad…", systemImage: "square.and.arrow.down.on.square")
                        .labelStyle(.titleAndIcon)
                }
                .help("Back up the Quad and write this layout to it")
            }
            SaveButtons(editor: editor)
        }
        .sheet(item: $session) { s in ProgramQuadSheet(session: s) }
    }
}

/// Save and Revert, for every page that edits the config.
struct SaveButtons: ToolbarContent {
    @Bindable var editor: ConfigEditor
    @Environment(\.undoManager) private var undo

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            if editor.hasChanges {
                Text("Not saved").foregroundStyle(.secondary)
            }
            Button("Revert") { editor.revert(undo: undo) }
                .disabled(!editor.hasChanges)
                .help("Go back to the saved config")
            Button("Save") { editor.save() }
                .keyboardShortcut("s")
                .disabled(!editor.hasChanges)
                .help("Save (the old config is backed up) and restart the bridge with it")
        }
    }
}

/// What the bridge would refuse, and anything else that needs fixing, under the drawing.
struct ProblemsBar: View {
    let editor: ConfigEditor

    var body: some View {
        let problems = editor.problems + editor.labelProblems
        if let error = editor.error {
            message(error, symbol: "exclamationmark.triangle.fill", colour: .red)
        } else if !problems.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(problems.enumerated()), id: \.offset) { _, p in
                    Label(p.message, systemImage: "exclamationmark.circle.fill").foregroundStyle(.red)
                }
                if !editor.problems.isEmpty {
                    Text("The bridge won't start with these. Fix them before saving.").foregroundStyle(.secondary)
                }
            }
            .font(.callout)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.red.opacity(0.08))
        }
    }

    private func message(_ s: String, symbol: String, colour: Color) -> some View {
        Label(s, systemImage: symbol)
            .foregroundStyle(colour)
            .font(.callout)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(colour.opacity(0.08))
    }
}

// MARK: - The drawing

struct QuadDrawing: View {
    let editor: ConfigEditor
    let model: BridgeModel
    @Binding var selection: QuadPart

    private let size = CGSize(width: 560, height: 540)
    private let amber = Color(red: 0.96, green: 0.73, blue: 0.26)

    var body: some View {
        GeometryReader { geo in
            let scale = min(geo.size.width / size.width, geo.size.height / size.height)
            ZStack(alignment: .topLeading) {
                // Body
                RoundedRectangle(cornerRadius: 84)
                    .fill(LinearGradient(colors: [Color(white: 0.15), Color(white: 0.075)], startPoint: .top, endPoint: .bottom))
                    .frame(width: 500, height: 490)
                    .shadow(color: .black.opacity(0.35), radius: 12, y: 10)
                    .offset(x: 30, y: 20)
                Text("CTR2-QUAD")
                    .font(.system(size: 15, weight: .semibold)).tracking(1.8)
                    .foregroundStyle(Color(white: 0.43))
                    .position(x: 280, y: 492)

                ring
                screen
                ForEach(QuadPart.allCases.filter { $0 != .ring }, id: \.self) { p in knob(p) }
            }
            .frame(width: size.width, height: size.height)
            .scaleEffect(scale, anchor: .center)
            .frame(width: size.width * scale, height: size.height * scale)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("CTR2-Quad")
    }

    private var ring: some View {
        let g = QuadPart.ring.geometry
        let on = selection == .ring
        return ZStack {
            Circle().fill(on ? amber : Color(white: 0.30))
            Circle().fill(Color(white: 0.37)).padding(15)
            Circle().strokeBorder(Color(white: 0.48), style: StrokeStyle(lineWidth: 12, dash: [3, 9])).padding(15)
        }
        .frame(width: g.r * 2, height: g.r * 2)
        .contentShape(Circle())
        .onTapGesture { selection = .ring }
        .position(x: g.x, y: g.y)
        .accessibilityElement()
        .accessibilityLabel("Gray ring: \(caption(.ring) ?? "nothing")")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { selection = .ring }
    }

    /// The screen shows the radio's frequency while the bridge has it, and what the ring does.
    private var screen: some View {
        let g = QuadPart.ring.geometry
        return ZStack {
            Circle().fill(Color(white: 0.02)).frame(width: 188, height: 188)
            Circle().fill(Color(red: 0.10, green: 0.32, blue: 0.62)).frame(width: 164, height: 164)
            VStack(spacing: 4) {
                if let f = model.status.radio?.frequency, model.radioLine.1 == .good {
                    Text(BridgeModel.frequency(f).replacingOccurrences(of: " MHz", with: ""))
                        .font(.system(size: 22, weight: .semibold, design: .rounded)).monospacedDigit()
                    Text(model.status.radio?.mode?.rawValue ?? "").font(.system(size: 14))
                } else {
                    Text("IC-7300").font(.system(size: 20, weight: .semibold, design: .rounded))
                }
                if let c = caption(.ring) {
                    Text("Ring: \(c)").font(.system(size: 12)).opacity(0.8)
                }
            }
            .foregroundStyle(.white)
        }
        .allowsHitTesting(false)
        .position(x: g.x, y: g.y)
    }

    private func knob(_ p: QuadPart) -> some View {
        let g = p.geometry
        let on = selection == p
        let isSwitch: Bool = { if case .sw = p { return true }; return false }()
        return ZStack {
            if on { Circle().fill(amber).frame(width: g.r * 2 + 14, height: g.r * 2 + 14) }
            Circle()
                .fill(RadialGradient(colors: [Color(white: 0.29), Color(white: 0.11), Color(white: 0.04)],
                                     center: UnitPoint(x: 0.4, y: 0.35), startRadius: 0, endRadius: g.r * 1.4))
                .frame(width: g.r * 2, height: g.r * 2)
            if !isSwitch {
                // Marker
                Capsule().fill(Color(white: 0.75)).frame(width: 4, height: g.r * 0.35).offset(y: -g.r * 0.6)
            }
            Text(p.name.replacingOccurrences(of: "Knob ", with: ""))
                .font(.system(size: isSwitch ? 12 : 15, weight: .semibold))
                .foregroundStyle(Color(white: 0.65))
        }
        .frame(width: g.r * 2 + 14, height: g.r * 2 + 14)
        .contentShape(Circle())
        .onTapGesture { selection = p }
        .overlay(alignment: .bottom) {
            if let c = caption(p) {
                Text(c)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(on ? amber : Color(white: 0.78))
                    .lineLimit(1)
                    .fixedSize()
                    .offset(y: 22)
            }
        }
        .position(x: g.x, y: g.y)
        .accessibilityElement()
        .accessibilityLabel("\(p.name): \(caption(p) ?? "nothing")")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { selection = p }
    }

    /// What the part's first slot does: the turn for a knob, the short press for a switch.
    private func caption(_ p: QuadPart) -> String? {
        for slot in p.slots {
            if let c = editor.draft.control(at: slot) {
                return c.label ?? ActionMenu.choice(for: c.action)?.title ?? c.action.name
            }
        }
        if p == .ring { return editor.draft.quadRingMode?.title }
        if case .sw(.sw1) = p, editor.draft.pttControlIndex != nil { return "PTT" }
        return nil
    }
}
