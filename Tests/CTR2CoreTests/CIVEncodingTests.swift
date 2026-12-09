import Testing
@testable import CTR2Core

// Expected bytes come from frames the IC-7300 MK2 sent and accepted during the first radio test (2026-12-09).

@Suite("CI-V frequency (5-byte BCD, least significant first)")
struct FrequencyTests {
    @Test func encodesFrequencySentToTheRadio() {
        // Tune 14033.270 kHz -> FE FE B6 E0 05 70 32 03 14 00 FD
        #expect(CIV.encodeFrequency(14_033_270) == [0x70, 0x32, 0x03, 0x14, 0x00])
    }

    @Test func decodesFrequencyReadFromTheRadio() {
        // Reply to 03: FE FE E0 B6 03 00 23 03 14 00 FD
        #expect(CIV.decodeFrequency([0x00, 0x23, 0x03, 0x14, 0x00]) == 14_032_300)
    }

    @Test(arguments: [1_810_000, 7_030_000, 14_074_000, 28_060_000, 50_090_000, 0])
    func roundTrips(_ hz: Int) {
        #expect(CIV.decodeFrequency(CIV.encodeFrequency(hz)) == hz)
    }

    @Test func clampsNegativeToZero() {
        #expect(CIV.encodeFrequency(-5) == [0, 0, 0, 0, 0])
    }
}

@Suite("CI-V levels (2-byte BCD, 0000-0255)")
struct LevelTests {
    @Test func encodesTheGuideExample() {
        #expect(CIV.encodeLevel(128) == [0x01, 0x28])
    }

    @Test func decodesLevelsReadFromTheRadio() {
        #expect(CIV.decodeLevel(0x02, 0x12) == 212)  // RF gain at start-up
        #expect(CIV.decodeLevel(0x00, 0x26) == 26)   // AF gain after the volume test
    }

    @Test func clampsToTheRadiosRange() {
        #expect(CIV.encodeLevel(-1) == [0x00, 0x00])
        #expect(CIV.encodeLevel(300) == [0x02, 0x55])
    }

    @Test func roundTripsEveryValue() {
        for v in 0...255 {
            let b = CIV.encodeLevel(v)
            #expect(CIV.decodeLevel(b[0], b[1]) == v)
        }
    }
}

@Suite("CI-V RIT/ΔTX offset ([10|1 Hz] [1k|100 Hz] [sign])")
struct RITTests {
    @Test func encodesOffsetsSentToTheRadio() {
        #expect(CIV.encodeRIT(-80) == [0x80, 0x00, 0x01])
        #expect(CIV.encodeRIT(390) == [0x90, 0x03, 0x00])
    }

    @Test func decodesOffsetsReadFromTheRadio() {
        #expect(CIV.decodeRIT([0x60, 0x00, 0x01]) == -60)
        #expect(CIV.decodeRIT([0x70, 0x00, 0x00]) == 70)
        #expect(CIV.decodeRIT([0x00, 0x00, 0x00]) == 0)
    }

    @Test(arguments: [-9999, -1234, -10, 0, 10, 1234, 9999])
    func roundTrips(_ hz: Int) {
        #expect(CIV.decodeRIT(CIV.encodeRIT(hz)) == hz)
    }

    @Test func clampsToNineThousandNineHundredAndNinetyNine() {
        #expect(CIV.decodeRIT(CIV.encodeRIT(12_000)) == 9999)
        #expect(CIV.decodeRIT(CIV.encodeRIT(-12_000)) == -9999)
    }
}

@Suite("CI-V framing and addresses")
struct FramingTests {
    @Test func framesACommand() {
        #expect(CIV.frame(to: 0xB6, from: 0xE0, [0x1C, 0x00, 0x01]) == [0xFE, 0xFE, 0xB6, 0xE0, 0x1C, 0x00, 0x01, 0xFD])
    }

    @Test func parsesHexAddresses() {
        #expect(parseHexByte("B6", default: 0) == 0xB6)
        #expect(parseHexByte("0x94", default: 0) == 0x94)
        #expect(parseHexByte(" e0 ", default: 0) == 0xE0)
        #expect(parseHexByte(nil, default: 0xB6) == 0xB6)
        #expect(parseHexByte("zz", default: 0xB6) == 0xB6)
    }
}
