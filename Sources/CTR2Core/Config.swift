import Foundation

/// How a knob reports rotation. The CTR2 "Dial control" types are accepted by their Lynovation names.
enum EncoderMode: String, Codable {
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

enum Action: String, Codable {
    // knobs
    case tune, afGain, rfGain, rfPower, nrLevel, pbtInner, pbtOuter, keySpeed, cwPitch, rit, xit
    // buttons
    case stepCycle, bandUp, bandDown, modeCycle, filterCycle
    case noiseBlanker, noiseReduction, preampCycle, agcCycle
    case pbtReset, ritToggle, ritClear, xitToggle, split, atuTune
    /// Transmit while held (footswitch or button). Releases on button-up.
    case ptt
    /// Press once to transmit, press again to return to receive.
    case pttToggle

    var isKnob: Bool {
        switch self {
        case .tune, .afGain, .rfGain, .rfPower, .nrLevel, .pbtInner, .pbtOuter, .keySpeed, .cwPitch, .rit, .xit:
            return true
        default:
            return false
        }
    }
}

struct MIDIMatch: Codable, Hashable {
    enum Kind: String, Codable { case cc, note }
    var type: Kind
    /// 1...16
    var channel: Int
    var number: Int
}

struct ControlMapping: Codable {
    var name: String?
    var midi: MIDIMatch
    var action: Action
    /// Knobs only. Default relative-twos.
    var encoder: EncoderMode?
    /// Multiplier for each knob click. Default 1.
    var sensitivity: Int?
    var invert: Bool?
}

struct Band: Codable {
    var name: String
    var low: Int
    var high: Int
    /// Where to land the first time this band is selected.
    var start: Int
}

struct LinkConfig: Codable {
    enum Kind: String, Codable {
        case civSerial = "civ-serial"
        case rigctld
    }
    var type: Kind
    // civ-serial
    var port: String?
    var baud: Int?
    /// Hex string, e.g. "94". Must match MENU > SET > Connectors > CI-V > CI-V Address.
    var radioAddress: String?
    /// Hex string, e.g. "E0".
    var controllerAddress: String?
    // rigctld
    var host: String?
    var tcpPort: Int?
}

public struct Config: Codable {
    /// Only use MIDI sources whose name contains this (case-insensitive). Empty or missing = all sources.
    var midiSource: String?
    var link: LinkConfig
    /// Tuning steps in Hz, cycled by `stepCycle`. The first is used at start-up.
    var tuningSteps: [Int]?
    /// Snap the frequency to the step grid while tuning. Default true.
    var snapToStep: Bool?
    /// Level change per knob click on the 0...255 scale. Default 3.
    var levelStep: Int?
    /// RIT/XIT change per knob click in Hz (or per SliderB step). Default 10.
    var ritStep: Int?
    /// Modes cycled by `modeCycle`.
    var modes: [RadioMode]?
    var bands: [Band]?
    /// Poll frequency and mode every N seconds (0 = off; rely on CI-V Transceive).
    var pollSeconds: Double?
    /// Safety: drop PTT after this many seconds of continuous transmit. Default 180. 0 disables (not advised).
    var pttTimeoutSeconds: Double?
    var controls: [ControlMapping]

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
