import Foundation

/// A CTR2-Dial `.CTR2` settings file (firmware v3.00.00), as exported by the Quad. Format notes:
/// docs/ctr2-settings-format.md.
///
/// Kept as the original lines so that writing it back changes nothing but the values set: unknown keys,
/// comments, sections, macros and line endings (`\n\r`) all survive untouched.
public struct QuadSettings {
    /// Each line without its "\n", including any leading "\r" (the file ends lines with "\n\r").
    private var lines: [String]
    private var index: [String: Int] = [:]

    public init(bytes: [UInt8]) throws {
        // Latin-1 maps every byte to one character and back, so nothing is lost.
        guard let text = String(bytes: bytes, encoding: .isoLatin1) else { throw QuadSettingsError.notText }
        lines = text.components(separatedBy: "\n")
        for (i, line) in lines.enumerated() {
            let l = line.hasPrefix("\r") ? String(line.dropFirst()) : line
            if l.hasPrefix("#") { continue }
            if let eq = l.firstIndex(of: "="), index[String(l[..<eq])] == nil {
                index[String(l[..<eq])] = i
            }
        }
        guard index["Version"] != nil, lines.contains(where: { $0.contains("### SOF=IN") }) else {
            throw QuadSettingsError.notASettingsFile
        }
    }

    public var bytes: [UInt8] {
        Array(lines.joined(separator: "\n").data(using: .isoLatin1)!)
    }

    public subscript(key: String) -> String? {
        guard let i = index[key] else { return nil }
        let l = lines[i].hasPrefix("\r") ? String(lines[i].dropFirst()) : lines[i]
        return String(l[l.index(after: l.firstIndex(of: "=")!)...])
    }

    /// Change an existing key. Keys are never added: an unknown key means the file isn't what we expect.
    public mutating func set(_ key: String, _ value: String) throws {
        guard let i = index[key] else { throw QuadSettingsError.missingKey(key) }
        let prefix = lines[i].hasPrefix("\r") ? "\r" : ""
        lines[i] = prefix + key + "=" + value
    }

    public var version: String? { self["Version"] }
    /// The layout MIDI mode is using: 0 or 1 (`opt.map_D`).
    public var activeMap: Int { Int(self["opt.map_D"] ?? "0") ?? 0 }

    /// The active map's name, shown on the Quad's screen in MIDI mode ("SmartSDR" by default).
    public var mapName: String? { self["opt.dialMapName_D\(activeMap)"] }

    /// Renames the active map.
    public mutating func setMapName(_ name: String) throws {
        guard Self.isValidMapName(name) else { throw QuadProgrammerError.badMapName(name) }
        try set("opt.dialMapName_D\(activeMap)", name)
    }

    /// 1–8 characters (as long as the default "SmartSDR"), plain ASCII that's safe in the file.
    public static func isValidMapName(_ name: String) -> Bool {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " -_./"))
        return (1...8).contains(name.count) && name.allSatisfy { $0.isASCII }
            && name.unicodeScalars.allSatisfy { allowed.contains($0) } && name.trimmingCharacters(in: .whitespaces) == name
    }

    /// The active map's Button labels, by Button number (1–60).
    public var buttonLabels: [Int: String] {
        let base = activeMap == 0 ? 0 : 0x3c
        var out: [Int: String] = [:]
        for n in 1...60 { if let l = self["btnLbl_D\(String(base + n - 1, radix: 16))"] { out[n] = l } }
        return out
    }
}

public enum QuadSettingsError: Error, LocalizedError, Equatable {
    case notText
    case notASettingsFile
    case missingKey(String)

    public var errorDescription: String? {
        switch self {
        case .notText: return "That file isn't text."
        case .notASettingsFile: return "That isn't a CTR2-Dial settings export (no Version line or SOF=IN section)."
        case .missingKey(let k): return "The settings file has no \(k) line. Export a fresh one from the Quad (firmware v3.00.00)."
        }
    }
}

// MARK: - Physical controls

/// A physical place on the Quad that a config control is assigned to: "knobD.turn", "knobA.long", "sw2.short", "ring".
public enum QuadSlot: Hashable, Codable, CustomStringConvertible {
    public enum Knob: String, CaseIterable { case knobA, knobB, knobC, knobD }
    public enum Switch: String, CaseIterable { case sw1, sw2 }

    case turn(Knob)
    case pushTurn(Knob)
    case press(PressOwner, long: Bool)
    case ring

    public enum PressOwner: Hashable {
        case knob(Knob)
        case `switch`(Switch)
        var name: String {
            switch self {
            case .knob(let k): return k.rawValue
            case .switch(let s): return s.rawValue
            }
        }
    }

    public init?(_ s: String) {
        if s == "ring" { self = .ring; return }
        let parts = s.split(separator: ".").map(String.init)
        guard parts.count == 2 else { return nil }
        let owner: PressOwner
        if let k = Knob(rawValue: parts[0]) { owner = .knob(k) }
        else if let w = Switch(rawValue: parts[0]) { owner = .switch(w) }
        else { return nil }
        switch (owner, parts[1]) {
        case (.knob(let k), "turn"): self = .turn(k)
        case (.knob(let k), "push"): self = .pushTurn(k)
        case (_, "short"): self = .press(owner, long: false)
        case (_, "long"): self = .press(owner, long: true)
        default: return nil
        }
    }

    public init(from decoder: Decoder) throws {
        let s = try decoder.singleValueContainer().decode(String.self)
        guard let slot = QuadSlot(s) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription:
                "\"\(s)\" isn't a Quad control. Use knobA–knobD with .turn, .push, .short or .long; sw1/sw2 with .short or .long; or ring."))
        }
        self = slot
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(description)
    }

    public var description: String {
        switch self {
        case .turn(let k): return "\(k.rawValue).turn"
        case .pushTurn(let k): return "\(k.rawValue).push"
        case .press(let o, let long): return "\(o.name).\(long ? "long" : "short")"
        case .ring: return "ring"
        }
    }

    public var isDial: Bool {
        switch self {
        case .turn, .pushTurn, .ring: return true
        case .press: return false
        }
    }

    /// Slot within one map of `knobCtl_D*` (10 per map).
    var knobIndex: Int? {
        let base: [Knob: Int] = [.knobA: 2, .knobB: 4, .knobC: 6, .knobD: 8]
        switch self {
        case .turn(let k): return base[k]
        case .pushTurn(let k): return base[k]! + 1
        default: return nil
        }
    }

    /// Slot within one map of `gSw_D*` (12 per map).
    var pressIndex: Int? {
        guard case .press(let o, let long) = self else { return nil }
        let base: Int
        switch o {
        case .switch(.sw1): base = 0
        case .switch(.sw2): base = 2
        case .knob(.knobA): base = 4
        case .knob(.knobB): base = 6
        case .knob(.knobC): base = 8
        case .knob(.knobD): base = 10
        }
        return base + (long ? 1 : 0)
    }

    public static var all: [QuadSlot] {
        Knob.allCases.flatMap { [QuadSlot.turn($0), .pushTurn($0)] } + [.ring]
            + Switch.allCases.flatMap { [QuadSlot.press(.switch($0), long: false), .press(.switch($0), long: true)] }
            + Knob.allCases.flatMap { [QuadSlot.press(.knob($0), long: false), .press(.knob($0), long: true)] }
    }
}

// MARK: - Writing a layout

public struct QuadLayoutResult {
    public var settings: QuadSettings
    /// What was changed, one line each, for the user to check.
    public var changes: [String]
    /// Things that will still happen on the Quad but that the config doesn't handle.
    public var warnings: [String]
}

public enum QuadLayoutError: Error, LocalizedError, Equatable {
    case problems([String])
    public var errorDescription: String? {
        if case .problems(let p) = self { return "The config can't be written to the Quad:\n  - " + p.joined(separator: "\n  - ") }
        return nil
    }
}

extension QuadSettings {
    /// The `dialType` code for each Dial type the bridge reads.
    static func dialType(_ e: EncoderMode) -> Int? {
        switch e {
        case .sliderA: return 1
        case .sliderB: return 2
        case .wheelA: return 3
        case .wheelB: return 4
        case .wheelBr: return 5
        default: return nil   // generic MIDI encodings; the Quad has no such Dial type
        }
    }

    static func hex(_ n: Int) -> String { String(n, radix: 16) }

    /// Write the config's Quad layout into these settings, in the active map. Changes only what the config
    /// gives: each control's `quad` slots, its `label`, the Dial type from its `encoder`, and the PTT note.
    /// Slots the config doesn't mention keep their current assignment (listed in `warnings` if the config
    /// doesn't handle what they send), unless `clearUnusedPresses` is set: then every short and long press the
    /// config doesn't place is set to nothing (255). Knob turns aren't cleared: what the Quad stores for "no
    /// Dial" there hasn't been confirmed.
    public func applying(_ config: Config, clearUnusedPresses: Bool = false) throws -> QuadLayoutResult {
        var s = self
        var problems: [String] = []
        var changes: [String] = []
        let map = activeMap
        guard map == 0 || map == 1 else { throw QuadLayoutError.problems(["opt.map_D is \(map); expected 0 or 1"]) }
        let dialBase = map * 0x12, knobBase = map * 0x0a, pressBase = map * 0x0c, labelBase = map * 0x3c

        var used: [QuadSlot: String] = [:]
        func set(_ key: String, _ value: String, _ what: String) {
            let old = s[key]
            do { try s.set(key, value) } catch { problems.append(error.localizedDescription); return }
            if old != value { changes.append("\(what): \(old ?? "?") → \(value)") }
        }

        for (n, c) in config.controls.enumerated() {
            let who = c.name.map { "\"\($0)\"" } ?? "control \(n + 1)"
            if let label = c.label {
                if label.count > 8 { problems.append("\(who): label \"\(label)\" is longer than 8 characters") }
                if label.contains("=") || label.contains("\n") || label.contains("\r") {
                    problems.append("\(who): label can't contain =, or line breaks")
                }
            }
            switch c.midi.type {
            case .cc:
                guard (100...117).contains(c.midi.number) else {
                    if c.quad != nil || c.label != nil { problems.append("\(who): Dial controls are CC 100–117, not \(c.midi.number)") }
                    continue
                }
                let d = dialBase + c.midi.number - 100
                let enc = c.encoder ?? .wheelA
                guard let type = Self.dialType(enc) else {
                    problems.append("\(who): encoder \(enc.rawValue) isn't a Quad Dial type"); continue
                }
                set("dialType_D\(Self.hex(d))", "\(type)", "Dial \(c.midi.number) type")
                if let label = c.label { set("dialLbl_D\(Self.hex(d))", label, "Dial \(c.midi.number) label") }
                for slot in c.quad ?? [] {
                    guard slot.isDial else { problems.append("\(who): \(slot) is a press; a CC control needs a turn, push or ring"); continue }
                    if let other = used[slot] { problems.append("\(slot) is given to both \(other) and \(who)"); continue }
                    used[slot] = who
                    if slot == .ring {
                        guard map == 0 else { problems.append("\(who): the ring can only be written in map 0 (not yet decoded for map 1)"); continue }
                        guard Config.ringDials.contains(c.midi.number) else {
                            problems.append("\(who): the Quad's ring can only use Dials 100–105, not \(c.midi.number)"); continue
                        }
                        // Ring CTL: 0 Navigation, 1 Fine Tune, 2 Sync2Dial, then Dials 100–105.
                        set("opt.ringMode_D0", "\(c.midi.number - 100 + 3)", "ring (Ring CTL)")
                    } else if let k = slot.knobIndex {
                        set("knobCtl_D\(Self.hex(knobBase + k))", "\(c.midi.number)", "\(slot)")
                        set("KnobType_D\(Self.hex(knobBase + k))", "\(type)", "\(slot) type")
                    }
                }
            case .note:
                if case .builtIn(.ptt) = c.action {
                    guard (96...99).contains(c.midi.number) else {
                        problems.append("\(who): the Quad's PTT note is 96–99, not \(c.midi.number)"); continue
                    }
                    set("opt.pttCtrl_D", "\(c.midi.number)", "PTT note")
                    if let q = c.quad, !q.isEmpty { problems.append("\(who): PTT comes from SW1 set to PTT on the Quad, not from a \"quad\" slot") }
                    continue
                }
                guard (1...60).contains(c.midi.number) else {
                    if c.quad != nil || c.label != nil { problems.append("\(who): Buttons are notes 1–60, not \(c.midi.number)") }
                    continue
                }
                if let label = c.label { set("btnLbl_D\(Self.hex(labelBase + c.midi.number - 1))", label, "Button \(c.midi.number) label") }
                for slot in c.quad ?? [] {
                    guard let p = slot.pressIndex else { problems.append("\(who): \(slot) is a turn; a note control needs a .short or .long press"); continue }
                    if let other = used[slot] { problems.append("\(slot) is given to both \(other) and \(who)"); continue }
                    used[slot] = who
                    set("gSw_D\(Self.hex(pressBase + p))", "\(c.midi.number)", "\(slot)")
                }
            }
        }
        if clearUnusedPresses {
            for slot in QuadSlot.all where used[slot] == nil {
                guard let p = slot.pressIndex else { continue }
                let key = "gSw_D\(Self.hex(pressBase + p))"
                guard let old = s[key], old != "255" else { continue }
                do { try s.set(key, "255") } catch { problems.append(error.localizedDescription); continue }
                let label = Int(old).flatMap { (1...60).contains($0) ? s["btnLbl_D\(Self.hex(labelBase + $0 - 1))"] : nil }
                changes.append("\(slot): \(old)\(label.map { " (\"\($0)\")" } ?? "") → nothing")
            }
        }
        if let m = config.quadRingMode {
            if let who = used[.ring] {
                problems.append("The ring is given to \(who) and also set to \(m.title)")
            } else if map != 0 {
                problems.append("The ring can only be written in map 0 (not yet decoded for map 1)")
            } else {
                set("opt.ringMode_D0", "\(m.value)", "ring (Ring CTL)")
            }
        }
        if !problems.isEmpty { throw QuadLayoutError.problems(problems) }

        // What the Quad will still send from slots the config left alone, that nothing handles.
        let handled = Set(config.controls.map { $0.midi })
        let channel = config.controls.first?.midi.channel ?? 1
        var warnings: [String] = []
        if map == 0, used[.ring] == nil, let m = Int(s["opt.ringMode_D0"] ?? ""), (3...8).contains(m),
           !handled.contains(MIDIMatch(type: .cc, channel: channel, number: m + 97)) {
            warnings.append("ring sends CC \(m + 97), which the config doesn't use")
        }
        for slot in QuadSlot.all where used[slot] == nil {
            if let k = slot.knobIndex, let v = Int(s["knobCtl_D\(Self.hex(knobBase + k))"] ?? ""), (100...117).contains(v),
               !handled.contains(MIDIMatch(type: .cc, channel: channel, number: v)) {
                warnings.append("\(slot) sends CC \(v), which the config doesn't use")
            }
            if let p = slot.pressIndex, let v = Int(s["gSw_D\(Self.hex(pressBase + p))"] ?? ""), (1...60).contains(v),
               !handled.contains(MIDIMatch(type: .note, channel: channel, number: v)) {
                let label = s["btnLbl_D\(Self.hex(labelBase + v - 1))"] ?? ""
                warnings.append("\(slot) sends note \(v) (\"\(label)\"), which the config doesn't use")
            }
        }
        return QuadLayoutResult(settings: s, changes: changes, warnings: warnings)
    }
}
