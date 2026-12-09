import Testing
@testable import CTR2Core

@Suite("Guessing a Quad Dial type from what a control sends")
struct EncoderHistoryTests {
    private func guess(_ values: [Int]) -> String? {
        var h = EncoderHistory()
        values.forEach { h.add($0) }
        return h.guess
    }

    @Test func needsAFewValuesFirst() {
        #expect(guess([65, 65]) == nil)
    }

    @Test func wheelARepeatsAndNeverSends64() {
        #expect(guess([65, 65, 65, 66, 65, 63, 63, 62]) == "WheelA")
    }

    @Test func wheelBOnlySends1And126() {
        #expect(guess([1, 1, 126, 1]) == "WheelB")
    }

    @Test func aSliderSteppingPast64IsASlider() {
        #expect(guess([60, 61, 62, 63, 64, 65, 66])?.contains("SliderB") == true)
    }

    @Test func aSliderAboveCentreIsSliderAFirst() {
        #expect(guess([10, 11, 12, 13, 14, 15])?.hasPrefix("a slider (SliderA)") == true)
    }
}
