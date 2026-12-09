import Foundation

/// How a catalogued feature's value is sent and read back.
///
/// Values are always plain `Int`s, so the engine can treat every feature the same way:
/// - `level`: 0...255 (the radio's own scale)
/// - `toggle`: 0 = off, 1 = on
/// - `choice`: the index into `choices`
/// - `number`: the number itself, within `min...max`
/// - `momentary`: no value; the feature is an action (VFO swap, ATU tune)
public enum CIVValueKind: Codable, Equatable {
    /// 2 bytes BCD, 0000...0255 (CI-V `14 xx`, and many `1A 05` settings).
    case level
    /// 1 byte, with the radio's own off and on bytes (usually 00/01; the attenuator's "on" is 20).
    case toggle(off: UInt8, on: UInt8)
    /// 1 byte from a fixed list, e.g. AGC FAST/MID/SLOW.
    case choice([CIVChoice])
    /// 1 byte BCD in a range, e.g. IF filter width 00...40.
    case number(min: Int, max: Int)
    /// Fixed data sent as is. Not readable.
    case momentary(data: [UInt8])

    /// The usual 00 = off, 01 = on.
    public static let onOff = CIVValueKind.toggle(off: 0x00, on: 0x01)
}

public struct CIVChoice: Codable, Equatable {
    public var name: String
    public var byte: UInt8

    public init(_ name: String, _ byte: UInt8) {
        self.name = name
        self.byte = byte
    }
}

/// One radio feature that can be set (and usually read) with a single CI-V command.
public struct CIVFeature: Codable, Equatable {
    /// Stable id used in configs, e.g. "afGain".
    public var id: String
    /// Short human name for logs and the configurator, e.g. "AF gain".
    public var name: String
    /// Command and sub-command bytes, e.g. [0x14, 0x01]. Data follows these.
    public var command: [UInt8]
    public var kind: CIVValueKind
    /// Levels only: the value that means "centre" (PBT, notch position, APF), shown as ±.
    /// Also where a knob starts if the radio hasn't reported the value yet.
    public var centre: Int?

    public init(_ id: String, _ name: String, _ command: [UInt8], _ kind: CIVValueKind, centre: Int? = nil) {
        self.id = id
        self.name = name
        self.command = command
        self.kind = kind
        self.centre = centre
    }

    public var isReadable: Bool {
        if case .momentary = kind { return false }
        return true
    }

    /// The range of values the engine may use.
    public var valueRange: ClosedRange<Int> {
        switch kind {
        case .level: return 0...255
        case .toggle: return 0...1
        case .choice(let c): return 0...max(0, c.count - 1)
        case .number(let lo, let hi): return lo...hi
        case .momentary: return 0...0
        }
    }

    /// The command body (without preamble, addresses or FD) that sets `value`. The value is clamped first.
    public func setBody(_ value: Int) -> [UInt8] {
        let v = min(valueRange.upperBound, max(valueRange.lowerBound, value))
        switch kind {
        case .level:
            return command + CIV.encodeLevel(v)
        case .toggle(let off, let on):
            return command + [v == 0 ? off : on]
        case .choice(let c):
            return command + [c[v].byte]
        case .number:
            return command + [CIV.encodeBCDByte(v)]
        case .momentary(let data):
            return command + data
        }
    }

    /// The command body that asks the radio for the current value, or nil if the feature can't be read.
    public var readBody: [UInt8]? { isReadable ? command : nil }

    /// Decodes the data after `command` in a reply. Nil if it isn't a value this feature understands.
    public func decode(_ data: ArraySlice<UInt8>) -> Int? {
        let d = Array(data)
        switch kind {
        case .level:
            guard d.count >= 2 else { return nil }
            return CIV.decodeLevel(d[0], d[1])
        case .toggle(let off, let on):
            guard let b = d.first else { return nil }
            if b == on { return 1 }
            if b == off { return 0 }
            return nil
        case .choice(let c):
            guard let b = d.first else { return nil }
            return c.firstIndex { $0.byte == b }
        case .number:
            guard let b = d.first, let v = CIV.decodeBCDByte(b), valueRange.contains(v) else { return nil }
            return v
        case .momentary:
            return nil
        }
    }

    /// A display string for a value: "ON", "MID", "42".
    public func describe(_ value: Int) -> String {
        switch kind {
        case .toggle: return value == 0 ? "OFF" : "ON"
        case .choice(let c): return c.indices.contains(value) ? c[value].name : "\(value)"
        default: return "\(value)"
        }
    }
}

/// The features a radio supports, looked up by id or by a reply's bytes.
public struct CIVCatalogue {
    public let features: [CIVFeature]
    private let byID: [String: CIVFeature]

    public init(_ features: [CIVFeature]) {
        self.features = features
        var byID: [String: CIVFeature] = [:]
        for f in features {
            precondition(byID[f.id] == nil, "Duplicate catalogue id \(f.id)")
            byID[f.id] = f
        }
        self.byID = byID
    }

    public subscript(id: String) -> CIVFeature? { byID[id] }

    /// Matches a reply body (command, sub-command and data, without preamble, addresses or FD) to a readable
    /// feature and decodes its value. The longest matching command wins, so `16 02` is never mistaken for `16`.
    public func match(reply body: [UInt8]) -> (feature: CIVFeature, value: Int)? {
        let candidates = features
            .filter { $0.isReadable && body.count > $0.command.count && body.starts(with: $0.command) }
            .sorted { $0.command.count > $1.command.count }
        for f in candidates {
            if let v = f.decode(body[f.command.count...]) { return (f, v) }
        }
        return nil
    }
}

extension CIV {
    /// 0...99 -> one BCD byte. 40 -> 0x40
    static func encodeBCDByte(_ v: Int) -> UInt8 {
        let c = min(99, max(0, v))
        return UInt8((c / 10) << 4 | (c % 10))
    }

    /// One BCD byte -> 0...99, or nil if either nibble isn't a decimal digit.
    static func decodeBCDByte(_ b: UInt8) -> Int? {
        let hi = Int(b >> 4), lo = Int(b & 0x0F)
        guard hi <= 9, lo <= 9 else { return nil }
        return hi * 10 + lo
    }
}
