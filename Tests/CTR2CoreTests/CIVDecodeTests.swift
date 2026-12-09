import Testing
@testable import CTR2Core

@Suite("Decoding radio replies into updates")
struct CIVDecodeTests {
    private func decode(_ body: [UInt8]) -> [RadioUpdate] {
        CIVSerialLink.decode(body, catalogue: .ic7300MK2)
    }

    // Reply bodies (after FE FE E0 B6, before FD) from the first radio test.
    @Test func frequency() {
        #expect(decode([0x03, 0x00, 0x23, 0x03, 0x14, 0x00]) == [.frequency(14_032_300)])
    }

    @Test func modeAndFilter() {
        #expect(decode([0x04, 0x03, 0x02]) == [.mode(.CW, filter: 2)])
    }

    @Test func ritAndXIT() {
        #expect(decode([0x21, 0x00, 0x60, 0x00, 0x01]) == [.ritOffset(-60)])
        #expect(decode([0x21, 0x01, 0x01]) == [.ritEnabled(true)])
        #expect(decode([0x21, 0x02, 0x00]) == [.xitEnabled(false)])
    }

    @Test func cataloguedFeatures() {
        #expect(decode([0x14, 0x01, 0x00, 0x26]) == [.feature("afGain", 26)])
        #expect(decode([0x16, 0x12, 0x01]) == [.feature("agc", 0)])
        #expect(decode([0x0F, 0x00]) == [.feature("split", 0)])
    }

    @Test func acknowledgementsAndUnknownRepliesGiveNothing() {
        #expect(decode([0xFB]).isEmpty)
        #expect(decode([0xFA]).isEmpty)
        #expect(decode([0x16, 0x99, 0x01]).isEmpty)
        #expect(decode([]).isEmpty)
    }
}
