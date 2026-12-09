import Foundation

/// Operating modes, with their Icom CI-V codes.
enum RadioMode: String, Codable, CaseIterable {
    case LSB, USB, AM, CW, RTTY, FM, CWR = "CW-R", RTTYR = "RTTY-R"

    var civCode: UInt8 {
        switch self {
        case .LSB: return 0x00
        case .USB: return 0x01
        case .AM: return 0x02
        case .CW: return 0x03
        case .RTTY: return 0x04
        case .FM: return 0x05
        case .CWR: return 0x07
        case .RTTYR: return 0x08
        }
    }

    init?(civCode: UInt8) {
        guard let m = RadioMode.allCases.first(where: { $0.civCode == civCode }) else { return nil }
        self = m
    }
}

/// Continuous controls. Every value is held as the radio's native 0...255 scale.
enum Level: String, CaseIterable {
    case afGain, rfGain, rfPower, nrLevel, pbtInner, pbtOuter, keySpeed, cwPitch

    /// CI-V command 0x14 sub-command.
    var civSub: UInt8 {
        switch self {
        case .afGain: return 0x01
        case .rfGain: return 0x02
        case .nrLevel: return 0x06
        case .pbtInner: return 0x07
        case .pbtOuter: return 0x08
        case .cwPitch: return 0x09
        case .rfPower: return 0x0A
        case .keySpeed: return 0x0C
        }
    }

    init?(civSub: UInt8) {
        guard let l = Level.allCases.first(where: { $0.civSub == civSub }) else { return nil }
        self = l
    }
}

/// On/off and multi-position functions.
enum RadioFunction: String, CaseIterable {
    case noiseBlanker, noiseReduction, preamp, agc

    /// CI-V command 0x16 sub-command.
    var civSub: UInt8 {
        switch self {
        case .preamp: return 0x02          // 00 off, 01 P.AMP1, 02 P.AMP2
        case .agc: return 0x12             // 01 fast, 02 mid, 03 slow
        case .noiseBlanker: return 0x22    // 00 / 01
        case .noiseReduction: return 0x40  // 00 / 01
        }
    }

    init?(civSub: UInt8) {
        guard let f = RadioFunction.allCases.first(where: { $0.civSub == civSub }) else { return nil }
        self = f
    }
}

/// Something the radio told us.
enum RadioUpdate {
    case frequency(Int)
    case mode(RadioMode, filter: Int?)
    case level(Level, Int)
    case function(RadioFunction, Int)
    case ritOffset(Int)
    case ritEnabled(Bool)
    case xitEnabled(Bool)
    case split(Bool)
}

/// A connection to the radio. Implementations: CIVSerialLink (REMOTE jack / USB) and RigctldLink.
protocol RadioLink: AnyObject {
    var onUpdate: ((RadioUpdate) -> Void)? { get set }
    func start() throws
    func requestState()
    func requestFrequencyAndMode()
    func setFrequency(_ hz: Int)
    func setMode(_ mode: RadioMode, filter: Int?)
    func setLevel(_ level: Level, _ value: Int)
    func setFunction(_ function: RadioFunction, _ value: Int)
    func setRITOffset(_ hz: Int)
    func setRITEnabled(_ on: Bool)
    /// XIT (Icom calls it ΔTX).
    func setXITOffset(_ hz: Int)
    func setXITEnabled(_ on: Bool)
    func setSplit(_ on: Bool)
    func atuTune()
    func setPTT(_ on: Bool)
}
