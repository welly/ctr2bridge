import Foundation

/// Editing where controls sit on the Quad, for the configurator.
///
/// Numbers stay stable: a control keeps its Dial (CC 100–117) or Button (note 1–60) for as long as it exists, so
/// the Quad and the config never disagree about what an existing number does. A new placement reuses the control
/// that already does the same thing, or takes a number nobody uses.
extension Config {
    /// The control placed at `slot`, if any.
    public func control(at slot: QuadSlot) -> ControlMapping? {
        controls.first { $0.quad?.contains(slot) == true }
    }

    /// Puts `action` (with `set`, for one-press actions such as AGC FAST) on `slot`, replacing whatever was there.
    ///
    /// - `quadLabels`: the Quad's current Button labels (from a backup), so a new Button can reuse one already
    ///   labelled for this job ("XIT Tgl") or take one still called "BtnNN". Without them, any Button the config
    ///   doesn't use is taken.
    /// - Returns the control now at the slot.
    @discardableResult
    public mutating func place(_ action: ControlAction, set: ConfigValue? = nil, at slot: QuadSlot,
                               label: String? = nil, encoder: EncoderMode? = nil,
                               quadLabels: [Int: String]? = nil) throws -> ControlMapping {
        let kind: MIDIMatch.Kind = slot.isDial ? .cc : .note
        // Already there: only the label or encoder can change, and the number stays.
        if let i = controls.firstIndex(where: { $0.quad?.contains(slot) == true && $0.action == action && $0.set == set }) {
            if let label { controls[i].label = label }
            if let encoder { controls[i].encoder = encoder }
            return controls[i]
        }
        clear(slot)

        // Something already does exactly this: share it. (Not raw CI-V: each one sends its own bytes.)
        if action != .builtIn(.civ),
           let i = controls.firstIndex(where: { $0.midi.type == kind && $0.action == action && $0.set == set && $0.quad != nil
               && (slot != .ring || Self.ringDials.contains($0.midi.number)) }) {
            controls[i].quad!.append(slot)
            if let label { controls[i].label = label }
            if let encoder { controls[i].encoder = encoder }
            return controls[i]
        }

        let channel = controls.first?.midi.channel ?? 1
        let number = try freeNumber(kind, slot: slot, label: label, quadLabels: quadLabels)
        var c = ControlMapping(name: "\(slot.displayName): \(label ?? action.name)",
                               midi: MIDIMatch(type: kind, channel: channel, number: number),
                               action: action, set: set, quad: [slot], label: label)
        if kind == .cc { c.encoder = encoder ?? Self.defaultEncoder(for: action) }
        controls.append(c)
        return c
    }

    /// Gives the ring one of the Quad's own modes instead of a control.
    public mutating func setRing(_ mode: QuadRingMode) {
        clear(.ring)
        quadRingMode = mode
    }

    /// Takes whatever is on `slot` off it. A control left with no place on the Quad is removed; controls that
    /// were never placed (PTT, a footswitch) are left alone.
    public mutating func clear(_ slot: QuadSlot) {
        if slot == .ring { quadRingMode = nil }
        for i in controls.indices.reversed() {
            guard var q = controls[i].quad, q.contains(slot) else { continue }
            q.removeAll { $0 == slot }
            if q.isEmpty { controls.remove(at: i) } else { controls[i].quad = q }
        }
    }

    /// RIT and XIT suit SliderB (touch the label to centre); everything else WheelA, which nudges from wherever
    /// the radio is.
    public static func defaultEncoder(for action: ControlAction) -> EncoderMode {
        action == .builtIn(.rit) || action == .builtIn(.xit) ? .sliderB : .wheelA
    }

    /// The only Dials the Quad's Ring CTL setting offers.
    static let ringDials = 100...105

    private func freeNumber(_ kind: MIDIMatch.Kind, slot: QuadSlot, label: String?, quadLabels: [Int: String]?) throws -> Int {
        let used = Set(controls.filter { $0.midi.type == kind }.map(\.midi.number))
        if kind == .cc {
            let free = (100...117).filter { !used.contains($0) }
            if slot == .ring {
                guard let n = free.first(where: Self.ringDials.contains) else { throw QuadLayoutEditError.noFreeRingDial }
                return n
            }
            // Leave the ring's Dials free for as long as there are others.
            guard let n = free.first(where: { !Self.ringDials.contains($0) }) ?? free.first else { throw QuadLayoutEditError.noFreeDial }
            return n
        }
        if let quadLabels {
            // A Button already labelled for this job, then one nobody has relabelled.
            if let label, let n = (1...60).first(where: { !used.contains($0) && quadLabels[$0] == label }) { return n }
            if let n = (7...60).first(where: { !used.contains($0) && quadLabels[$0] == "Btn\($0)" }) { return n }
            throw QuadLayoutEditError.noFreeButton
        }
        // Without the Quad's labels, keep clear of the six touchscreen buttons on page 1.
        guard let n = (7...60).first(where: { !used.contains($0) }) else { throw QuadLayoutEditError.noFreeButton }
        return n
    }
}

public enum QuadLayoutEditError: Error, LocalizedError, Equatable {
    case noFreeDial
    case noFreeRingDial
    case noFreeButton

    public var errorDescription: String? {
        switch self {
        case .noFreeDial: return "All 18 Dials (100–117) are in use. Clear a knob first."
        case .noFreeRingDial: return "The gray ring can only use Dials 100–105, and all six are in use. Clear a knob that uses one first."
        case .noFreeButton: return "No Button is free (each one is in use or relabelled on the Quad). Clear a press first."
        }
    }
}

extension QuadSlot {
    /// For people: "Knob D turn", "Knob A push and turn", "SW2 long press", "Gray ring".
    public var displayName: String {
        func knob(_ k: Knob) -> String { "Knob " + k.rawValue.dropFirst(4) }
        switch self {
        case .turn(let k): return "\(knob(k)) turn"
        case .pushTurn(let k): return "\(knob(k)) push and turn"
        case .press(.knob(let k), let long): return "\(knob(k)) \(long ? "long" : "short") press"
        case .press(.switch(let s), let long): return "\(s.rawValue.uppercased()) \(long ? "long" : "short") press"
        case .ring: return "Gray ring"
        }
    }
}
