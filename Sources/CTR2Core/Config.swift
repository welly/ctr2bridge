import Foundation

/// How a knob reports rotation. The CTR2 "Dial control" types are accepted by their Lynovation names.
public enum EncoderMode: String, Codable, CaseIterable {
    /// CTR2 WheelA: centred on 64, 65+ clockwise, 63- anticlockwise (distance from 64 = speed)
    case wheelA = "WheelA"
    /// CTR2 WheelB: 1 = one step up, 126 = one step down
    case wheelB = "WheelB"
    /// CTR2 WheelB-r: 1 = one step down, 126 = one step up
    case wheelBr = "WheelB-r"
    /// CTR2 SliderA: position 0...127
    case sliderA = "SliderA"
    /// CTR2 SliderB: position 0...127 centred on 64 (RIT/XIT style)
    case sliderB = "SliderB"
    /// 1, 2, 3... clockwise; 127, 126, 125... anticlockwise (two's complement)
    case relativeTwos = "relative-twos"
    /// 65, 66... clockwise; 63, 62... anticlockwise
    case relativeOffset64 = "relative-offset64"
    /// 1, 2... clockwise; 65, 66... anticlockwise
    case relativeSignBit = "relative-signbit"
    /// 0...127 position
    case absolute
}

/// Behaviours built into the engine: more than one radio command, local state, or safety rules.
/// Everything else is a catalogue feature named by its id (see `ControlAction`).
public enum Action: String, Codable, CaseIterable {
    // knobs
    /// `band`, `tuningStep` and `modeStep` move through `bands`, `tuningSteps` and `modes`, one for each click.
    case tune, tuningStep, band, modeStep, keySpeed, cwPitch, rit, xit
    // buttons
    /// Tuning step: `stepCycle` goes up and wraps round; `stepDown` goes down and stops at the smallest;
    /// `stepReset` goes back to the first.
    case stepCycle, stepDown, stepReset
    /// `mode` selects the mode named in `set` ("LSB", "CW"...); `modeCycle` steps through `modes`.
    case bandUp, bandDown, mode, modeCycle, filterCycle
    /// `ritClear` zeroes the shared RIT/ΔTX offset and switches both off.
    case pbtReset, ritToggle, ritClear, xitToggle
    /// Transmit while held (footswitch or button). Releases on button-up.
    case ptt
    /// Press once to transmit, press again to return to receive.
    case pttToggle
    /// Send the control's `bytes` as a CI-V command. The escape hatch for anything not in the catalogue.
    case civ

    public var isKnob: Bool {
        switch self {
        case .tune, .tuningStep, .band, .modeStep, .keySpeed, .cwPitch, .rit, .xit: return true
        default: return false
        }
    }
}

/// What a control does: a built-in behaviour, or a catalogue feature by id ("afGain", "agc", "attenuator"...).
///
/// In the config it is just a string. Built-in names win; `keySpeed` and `cwPitch` are built in so a knob moves
/// them in WPM and 5 Hz steps.
public enum ControlAction: Codable, Equatable {
    case builtIn(Action)
    case feature(String)

    /// Names from before the catalogue that now mean a feature.
    static let aliases = ["preampCycle": "preamp", "agcCycle": "agc"]

    public init(_ name: String) {
        if let a = Action(rawValue: name) { self = .builtIn(a) }
        else { self = .feature(Self.aliases[name] ?? name) }
    }

    public init(from decoder: Decoder) throws {
        self.init(try decoder.singleValueContainer().decode(String.self))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(name)
    }

    public var name: String {
        switch self {
        case .builtIn(let a): return a.rawValue
        case .feature(let id): return id
        }
    }
}

/// A value written in the config for `set` or `values`: a number, or a name such as "MID" or "ON".
public enum ConfigValue: Codable, Equatable, CustomStringConvertible {
    case number(Int)
    case name(String)

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let n = try? c.decode(Int.self) { self = .number(n) }
        else { self = .name(try c.decode(String.self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .number(let n): try c.encode(n)
        case .name(let s): try c.encode(s)
        }
    }

    public var description: String {
        switch self {
        case .number(let n): return "\(n)"
        case .name(let s): return "\"\(s)\""
        }
    }

    /// The feature's own value for this, or nil if it doesn't fit.
    /// Choices take a name ("MID") or a position (1); toggles take "ON"/"OFF" or 1/0; levels and numbers a number.
    func resolve(for f: CIVFeature) -> Int? {
        switch (self, f.kind) {
        case (.name(let s), .choice(let c)):
            return c.firstIndex { $0.name.caseInsensitiveCompare(s) == .orderedSame }
        case (.name(let s), .toggle):
            switch s.uppercased() {
            case "ON": return 1
            case "OFF": return 0
            default: return nil
            }
        case (.number(let n), .momentary):
            return n == 0 ? 0 : nil
        case (.number(let n), _):
            return f.valueRange.contains(n) ? n : nil
        default:
            return nil
        }
    }
}

public struct MIDIMatch: Codable, Hashable {
    public enum Kind: String, Codable { case cc, note }
    public var type: Kind
    /// 1...16
    public var channel: Int
    public var number: Int

    public init(type: Kind, channel: Int, number: Int) {
        self.type = type; self.channel = channel; self.number = number
    }
}

public struct ControlMapping: Codable, Equatable {
    public var name: String?
    public var midi: MIDIMatch
    public var action: ControlAction
    /// Buttons: set the feature to this value instead of stepping it (e.g. "FAST", "ON", 128).
    public var set: ConfigValue?
    /// Choices and numbers: step through only these values (e.g. ["FAST", "SLOW"]).
    public var values: [ConfigValue]?
    /// For "civ": the command to send, as hex: command, sub-command and data, e.g. "07 B0" (VFO A/B swap).
    /// The link adds the preamble, addresses and FD.
    public var bytes: String?
    /// Knobs only. Default WheelA.
    public var encoder: EncoderMode?
    /// Multiplier for each knob click. Default 1.
    public var sensitivity: Int?
    public var invert: Bool?
    /// Where this control is on the Quad, for `ctr2bridge quad write`: "knobD.turn", "knobA.push", "sw2.short",
    /// "knobB.long", "ring". The bridge itself ignores it.
    public var quad: [QuadSlot]?
    /// The Dial or Button label to write to the Quad (8 characters at most). The bridge itself ignores it.
    public var label: String?

    public init(name: String? = nil, midi: MIDIMatch, action: ControlAction, set: ConfigValue? = nil, values: [ConfigValue]? = nil,
                bytes: String? = nil, encoder: EncoderMode? = nil, sensitivity: Int? = nil, invert: Bool? = nil,
                quad: [QuadSlot]? = nil, label: String? = nil) {
        self.name = name; self.midi = midi; self.action = action; self.set = set; self.values = values
        self.bytes = bytes; self.encoder = encoder; self.sensitivity = sensitivity; self.invert = invert
        self.quad = quad; self.label = label
    }
}

public struct Band: Codable, Equatable {
    public var name: String
    public var low: Int
    public var high: Int
    /// Where to land the first time this band is selected.
    public var start: Int

    public init(name: String, low: Int, high: Int, start: Int) {
        self.name = name; self.low = low; self.high = high; self.start = start
    }
}

public struct LinkConfig: Codable, Equatable {
    public enum Kind: String, Codable {
        case civSerial = "civ-serial"
        case rigctld
    }
    public var type: Kind
    // civ-serial
    /// A path such as "/dev/cu.usbmodem141103", or "auto" to find the Icom radio's USB (B) port
    /// (whichever USB socket it's in).
    public var port: String?
    /// With "auto": the radio's USB serial number ("IC-7300MK2 12345678"), only needed if several
    /// Icom radios are plugged in. `ctr2bridge ports` shows it.
    public var usbSerial: String?
    public var baud: Int?
    /// Hex string, e.g. "94". Must match MENU > SET > Connectors > CI-V > CI-V Address.
    public var radioAddress: String?
    /// Hex string, e.g. "E0".
    public var controllerAddress: String?
    // rigctld
    public var host: String?
    public var tcpPort: Int?

    public init(type: Kind, port: String? = nil, usbSerial: String? = nil, baud: Int? = nil, radioAddress: String? = nil,
                controllerAddress: String? = nil, host: String? = nil, tcpPort: Int? = nil) {
        self.type = type; self.port = port; self.usbSerial = usbSerial; self.baud = baud
        self.radioAddress = radioAddress; self.controllerAddress = controllerAddress; self.host = host; self.tcpPort = tcpPort
    }
}

/// What the Quad's gray ring does when it isn't given a Dial: the first three choices of its Ring CTL setting.
public enum QuadRingMode: String, Codable, CaseIterable {
    case navigation, fineTune, sync2Dial

    public var title: String {
        switch self {
        case .navigation: return "Navigation"
        case .fineTune: return "Fine Tune"
        case .sync2Dial: return "Sync2Dial"
        }
    }

    /// `opt.ringMode_D0`. The Dials 100-105 follow, from 3.
    var value: Int { Self.allCases.firstIndex(of: self)! }
}

public struct Config: Codable, Equatable {
    /// Only use MIDI sources whose name contains this (case-insensitive). Empty or missing = all sources.
    public var midiSource: String?
    public var link: LinkConfig
    /// Tuning steps in Hz, smallest first, for `stepCycle`/`stepDown`/`stepReset`. The first is used at start-up.
    public var tuningSteps: [Int]?
    /// Snap the frequency to the step grid while tuning. Default true.
    public var snapToStep: Bool?
    /// Level change per knob click on the 0...255 scale. Default 3.
    public var levelStep: Int?
    /// RIT/XIT change per knob click in Hz (or per SliderB step). Default 10.
    public var ritStep: Int?
    /// Modes cycled by `modeCycle`.
    public var modes: [RadioMode]?
    public var bands: [Band]?
    /// Poll frequency and mode every N seconds (0 = off; rely on CI-V Transceive).
    public var pollSeconds: Double?
    /// Safety: drop PTT after this many seconds of continuous transmit. Default 180. 0 disables (not advised).
    public var pttTimeoutSeconds: Double?
    /// The Quad's Ring CTL when no control is placed on the ring. Missing = leave it as it is on the Quad.
    public var quadRingMode: QuadRingMode?
    public var controls: [ControlMapping]

    public init(midiSource: String? = nil, link: LinkConfig, tuningSteps: [Int]? = nil, snapToStep: Bool? = nil,
                levelStep: Int? = nil, ritStep: Int? = nil, modes: [RadioMode]? = nil, bands: [Band]? = nil,
                pollSeconds: Double? = nil, pttTimeoutSeconds: Double? = nil, controls: [ControlMapping]) {
        self.midiSource = midiSource; self.link = link; self.tuningSteps = tuningSteps; self.snapToStep = snapToStep
        self.levelStep = levelStep; self.ritStep = ritStep; self.modes = modes; self.bands = bands
        self.pollSeconds = pollSeconds; self.pttTimeoutSeconds = pttTimeoutSeconds; self.controls = controls
    }

    public static func load(path: String) throws -> Config {
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(Config.self, from: data)
    }
}

func parseHexByte(_ s: String?, default d: UInt8) -> UInt8 {
    guard var s = s?.trimmingCharacters(in: .whitespaces), !s.isEmpty else { return d }
    if s.lowercased().hasPrefix("0x") { s = String(s.dropFirst(2)) }
    return UInt8(s, radix: 16) ?? d
}

/// Hex bytes from a config string: "07 B0", "07B0", "0x07, 0xB0". Two digits per byte, so a typo such as
/// "07 B" is rejected rather than read as 07 0B. Nil if it isn't whole bytes of hex.
func parseHexBytes(_ s: String) -> [UInt8]? {
    let tokens = s.split(whereSeparator: { $0 == " " || $0 == "," }).map { t -> Substring in
        t.lowercased().hasPrefix("0x") ? t.dropFirst(2) : t
    }
    var out: [UInt8] = []
    for t in tokens {
        guard !t.isEmpty, t.count % 2 == 0 else { return nil }
        let padded = String(t)
        var i = padded.startIndex
        while i < padded.endIndex {
            let j = padded.index(i, offsetBy: 2)
            guard let b = UInt8(padded[i..<j], radix: 16) else { return nil }
            out.append(b)
            i = j
        }
    }
    return out.isEmpty ? nil : out
}
