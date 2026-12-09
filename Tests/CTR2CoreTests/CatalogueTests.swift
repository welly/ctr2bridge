import Foundation
import Testing
@testable import CTR2Core

@Suite("Catalogue value kinds")
struct ValueKindTests {
    @Test func levelSendsTwoBCDBytesAndClamps() {
        let f = CIVFeature("afGain", "AF gain", [0x14, 0x01], .level)
        #expect(f.setBody(128) == [0x14, 0x01, 0x01, 0x28])
        #expect(f.setBody(999) == [0x14, 0x01, 0x02, 0x55])
        #expect(f.setBody(-4) == [0x14, 0x01, 0x00, 0x00])
        #expect(f.decode([0x02, 0x12]) == 212)
        #expect(f.decode([0x02]) == nil)
    }

    @Test func toggleUsesItsOwnOnByte() {
        // The attenuator is 00 = off, 20 = on.
        let att = CIVFeature("attenuator", "ATT", [0x11], .toggle(off: 0x00, on: 0x20))
        #expect(att.setBody(1) == [0x11, 0x20])
        #expect(att.setBody(0) == [0x11, 0x00])
        #expect(att.setBody(7) == [0x11, 0x20])
        #expect(att.decode([0x20]) == 1)
        #expect(att.decode([0x00]) == 0)
        #expect(att.decode([0x01]) == nil)
        #expect(att.describe(1) == "ON")
    }

    @Test func choiceValuesAreIndexesIntoTheList() {
        let agc = CIVCatalogue.ic7300MK2["agc"]!
        #expect(agc.valueRange == 0...2)
        #expect(agc.setBody(0) == [0x16, 0x12, 0x01])
        #expect(agc.setBody(2) == [0x16, 0x12, 0x03])
        #expect(agc.setBody(9) == [0x16, 0x12, 0x03])
        #expect(agc.decode([0x02]) == 1)
        #expect(agc.decode([0x00]) == nil)
        #expect(agc.describe(1) == "MID")
    }

    @Test func numberIsOneBCDByteInItsRange() {
        let width = CIVFeature("ifFilterWidth", "Filter width", [0x1A, 0x03], .number(min: 0, max: 40))
        #expect(width.setBody(40) == [0x1A, 0x03, 0x40])
        #expect(width.setBody(9) == [0x1A, 0x03, 0x09])
        #expect(width.setBody(41) == [0x1A, 0x03, 0x40])
        #expect(width.decode([0x25]) == 25)
        #expect(width.decode([0x41]) == nil)   // out of range
        #expect(width.decode([0x0A]) == nil)   // not BCD
    }

    @Test func momentarySendsItsDataAndCantBeRead() {
        let atu = CIVCatalogue.ic7300MK2["atuTune"]!
        #expect(atu.setBody(0) == [0x1C, 0x01, 0x02])
        #expect(atu.readBody == nil)
        #expect(!atu.isReadable)
    }

    @Test func readBodyIsJustTheCommand() {
        #expect(CIVCatalogue.ic7300MK2["rfGain"]!.readBody == [0x14, 0x02])
        #expect(CIVCatalogue.ic7300MK2["split"]!.readBody == [0x0F])
    }
}

@Suite("Matching radio replies to features")
struct ReplyMatchingTests {
    let cat = CIVCatalogue.ic7300MK2

    // Reply bodies (after FE FE E0 B6, before FD) the radio sent during the first radio test.
    @Test(arguments: [
        ([0x14, 0x01, 0x00, 0x26], "afGain", 26),
        ([0x14, 0x02, 0x02, 0x12], "rfGain", 212),
        ([0x14, 0x0A, 0x02, 0x17], "rfPower", 217),
        ([0x14, 0x0C, 0x00, 0x25], "keySpeed", 25),
        ([0x16, 0x12, 0x01], "agc", 0),
        ([0x16, 0x22, 0x00], "noiseBlanker", 0),
        ([0x16, 0x02, 0x00], "preamp", 0),
        ([0x0F, 0x00], "split", 0),
    ] as [([UInt8], String, Int)])
    func matchesRealReplies(body: [UInt8], id: String, value: Int) {
        let m = cat.match(reply: body)
        #expect(m?.feature.id == id)
        #expect(m?.value == value)
    }

    @Test func ignoresRepliesItDoesntKnow() {
        #expect(cat.match(reply: [0x03, 0x00, 0x23, 0x03, 0x14, 0x00]) == nil)  // frequency
        #expect(cat.match(reply: [0x21, 0x00, 0x00, 0x00, 0x00]) == nil)        // RIT offset
        #expect(cat.match(reply: [0x14, 0x01]) == nil)                          // no data
        #expect(cat.match(reply: [0xFB]) == nil)                                // OK
    }

    @Test func theLongestCommandWins() {
        let c = CIVCatalogue([
            CIVFeature("short", "Short", [0x16], .onOff),
            CIVFeature("long", "Long", [0x16, 0x02], .onOff),
        ])
        #expect(c.match(reply: [0x16, 0x02, 0x01])?.feature.id == "long")
    }
}

@Suite("IC-7300 MK2 catalogue")
struct IC7300MK2CatalogueTests {
    let cat = CIVCatalogue.ic7300MK2

    @Test func idsAndCommandsAreUnique() {
        #expect(Set(cat.features.map(\.id)).count == cat.features.count)
        let commands = cat.features.map { $0.command + (cat.featureData($0)) }
        #expect(Set(commands).count == commands.count)
    }

    // The commands the bridge used before the catalogue existed (all used against the radio on 2026-12-09).
    @Test(arguments: [
        ("afGain", [0x14, 0x01]), ("rfGain", [0x14, 0x02]), ("nrLevel", [0x14, 0x06]),
        ("pbtInner", [0x14, 0x07]), ("pbtOuter", [0x14, 0x08]), ("cwPitch", [0x14, 0x09]),
        ("rfPower", [0x14, 0x0A]), ("keySpeed", [0x14, 0x0C]),
        ("preamp", [0x16, 0x02]), ("agc", [0x16, 0x12]), ("noiseBlanker", [0x16, 0x22]),
        ("noiseReduction", [0x16, 0x40]), ("split", [0x0F]), ("atuTune", [0x1C, 0x01]),
    ] as [(String, [UInt8])])
    func keepsTheOriginalCommands(id: String, command: [UInt8]) {
        #expect(cat[id]?.command == command)
    }

    @Test func survivesAJSONRoundTrip() throws {
        let data = try JSONEncoder().encode(cat.features)
        let back = try JSONDecoder().decode([CIVFeature].self, from: data)
        #expect(back == cat.features)
    }
}

private extension CIVCatalogue {
    /// Momentary features share a command with readable ones (1C 01 is also the tuner status), so compare
    /// commands including their fixed data.
    func featureData(_ f: CIVFeature) -> [UInt8] {
        if case .momentary(let d) = f.kind { return d }
        return []
    }
}

@Suite("IC-7300 MK2 batch 1 features")
struct Batch1CatalogueTests {
    let cat = CIVCatalogue.ic7300MK2

    // What each feature sends for a given value: (id, value, command body).
    @Test(arguments: [
        ("squelch", 255, [0x14, 0x03, 0x02, 0x55]),
        ("apfPeak", 128, [0x14, 0x05, 0x01, 0x28]),
        ("notchPosition", 128, [0x14, 0x0D, 0x01, 0x28]),
        ("nbLevel", 50, [0x14, 0x12, 0x00, 0x50]),
        ("breakInDelay", 100, [0x14, 0x0F, 0x01, 0x00]),
        ("micGain", 128, [0x14, 0x0B, 0x01, 0x28]),
        ("compLevel", 0, [0x14, 0x0E, 0x00, 0x00]),
        ("monitorGain", 200, [0x14, 0x15, 0x02, 0x00]),
        ("voxGain", 1, [0x14, 0x16, 0x00, 0x01]),
        ("antiVox", 2, [0x14, 0x17, 0x00, 0x02]),
        ("backlight", 255, [0x14, 0x19, 0x02, 0x55]),
        ("autoNotch", 1, [0x16, 0x41, 0x01]),
        ("compressor", 1, [0x16, 0x44, 0x01]),
        ("monitor", 0, [0x16, 0x45, 0x00]),
        ("vox", 1, [0x16, 0x46, 0x01]),
        ("breakIn", 1, [0x16, 0x47, 0x01]),
        ("manualNotch", 1, [0x16, 0x48, 0x01]),
        ("lock", 1, [0x16, 0x50, 0x01]),
        ("filterShape", 1, [0x16, 0x56, 0x01]),
        ("notchWidth", 2, [0x16, 0x57, 0x02]),
        ("attenuator", 1, [0x11, 0x20]),
        ("ifFilterWidth", 25, [0x1A, 0x03, 0x25]),
        ("vfoA", 0, [0x07, 0x00]),
        ("vfoB", 0, [0x07, 0x01]),
        ("vfoEqualise", 0, [0x07, 0xA0]),
        ("vfoSwap", 0, [0x07, 0xB0]),
    ] as [(String, Int, [UInt8])])
    func sends(id: String, value: Int, body: [UInt8]) throws {
        let f = try #require(cat[id])
        #expect(f.setBody(value) == body)
        // Readable features decode the radio's reply, which echoes the same bytes.
        if f.isReadable {
            let m = cat.match(reply: body)
            #expect(m?.feature.id == id)
            #expect(m?.value == value)
        } else {
            #expect(f.readBody == nil)
        }
    }

    @Test func centredLevels() {
        for id in ["pbtInner", "pbtOuter", "notchPosition", "apfPeak"] {
            #expect(cat[id]?.centre == 128, "\(id)")
        }
        #expect(cat["afGain"]?.centre == nil)
    }

    @Test func choicesHaveTheRadiosNames() {
        #expect(cat["breakIn"]?.describe(2) == "FULL")
        #expect(cat["notchWidth"]?.describe(0) == "WIDE")
        #expect(cat["filterShape"]?.describe(0) == "SHARP")
    }
}
