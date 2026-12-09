import Foundation

/// Guesses a CTR2 Dial type from the values a control sends.
///
/// Checking only which values occur misreads sliders: a slider sweeping past 63 and 65 looks like WheelA.
/// The order matters too. WheelA repeats the same value (65, 65, 65) while turning and never sends 64,
/// whereas a slider steps through neighbouring values (65, 66, 67) and passes through 64.
public struct EncoderHistory {
    public init() {}

    public private(set) var count = 0
    private var values = Set<Int>()
    private var repeats = 0
    private var last: Int?

    public mutating func add(_ v: Int) {
        if v == last { repeats += 1 }
        last = v
        values.insert(v)
        count += 1
    }

    public var guess: String? {
        guard count >= 3, let lo = values.min(), let hi = values.max() else { return nil }
        if values.isSubset(of: [1, 126]) { return values.count == 2 ? "WheelB" : nil }
        let repeatRatio = Double(repeats) / Double(count - 1)
        let slider = values.contains(64) || hi - lo > 24 || (count >= 4 && repeatRatio < 0.15)
        if slider {
            return lo < 64 && hi > 64
                ? "a slider centred on 64 (SliderB), or SliderA"
                : "a slider (SliderA), or SliderB"
        }
        if lo >= 40 && hi <= 88 { return "WheelA" }
        return nil
    }
}
