import Foundation

/// Operating modes, with their Icom CI-V codes.
public enum RadioMode: String, Codable, CaseIterable {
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

/// Something the radio told us.
enum RadioUpdate: Equatable {
    case frequency(Int)
    case mode(RadioMode, filter: Int?)
    /// A catalogued feature's value (see `CIVFeature` for what the number means for each kind).
    case feature(String, Int)
    case ritOffset(Int)
    case ritEnabled(Bool)
    case xitEnabled(Bool)
}

/// A connection to the radio. Implementations: CIVSerialLink (USB / REMOTE jack) and RigctldLink.
///
/// Frequency, mode, RIT/ΔTX and PTT have their own methods. Everything else is a catalogued feature,
/// set and read by id ("afGain", "agc", "split"...).
protocol RadioLink: AnyObject {
    var onUpdate: ((RadioUpdate) -> Void)? { get set }
    /// Called with false when the radio's port goes away and true when it's back (not for the first open).
    var onConnectionChange: ((Bool) -> Void)? { get set }
    /// The features this radio has: ids, names and value kinds.
    var catalogue: CIVCatalogue { get }
    func start() throws
    /// Closes the connection for good (no reconnecting). Doesn't unkey: the engine does that first if it keyed.
    func stop()
    /// What the link is connected to ("/dev/cu.usbmodem141103", "127.0.0.1:4532"), or nil while waiting.
    var connectedTo: String? { get }
    /// Frequency, mode, RIT/ΔTX and the given features (the ones some control uses). Unreadable or
    /// unknown ids are skipped.
    func requestState(features: [String])
    func requestFrequencyAndMode()
    func setFrequency(_ hz: Int)
    func setMode(_ mode: RadioMode, filter: Int?)
    /// Sets a catalogued feature. Unknown ids are logged once and ignored.
    func set(_ id: String, _ value: Int)
    /// Asks the radio for a catalogued feature's value; the answer arrives as `.feature`.
    func read(_ id: String)
    func setRITOffset(_ hz: Int)
    func setRITEnabled(_ on: Bool)
    /// XIT (Icom calls it ΔTX).
    func setXITOffset(_ hz: Int)
    func setXITEnabled(_ on: Bool)
    func setPTT(_ on: Bool)
    /// Sends a raw command body (command, sub-command, data). For the "civ" action; never used for PTT.
    func sendRaw(_ body: [UInt8])
}
