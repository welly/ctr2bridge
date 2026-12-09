import Foundation

extension CIVCatalogue {
    /// Icom IC-7300 MK2. Command bytes checked against Icom's CI-V Reference Guide for the MK2
    /// (not in this repo: Icom's terms forbid redistributing it).
    ///
    /// Frequency, mode, RIT/ΔTX and PTT aren't here: they need more than one command or carry
    /// safeguards, so the engine and link handle them directly.
    public static let ic7300MK2 = CIVCatalogue([
        // Levels (14 xx), 0...255
        CIVFeature("afGain", "AF gain", [0x14, 0x01], .level),
        CIVFeature("rfGain", "RF gain", [0x14, 0x02], .level),
        CIVFeature("nrLevel", "NR level", [0x14, 0x06], .level),
        CIVFeature("pbtInner", "PBT inner", [0x14, 0x07], .level),
        CIVFeature("pbtOuter", "PBT outer", [0x14, 0x08], .level),
        CIVFeature("cwPitch", "CW pitch", [0x14, 0x09], .level),
        CIVFeature("rfPower", "RF power", [0x14, 0x0A], .level),
        CIVFeature("keySpeed", "Key speed", [0x14, 0x0C], .level),

        // Functions (16 xx)
        CIVFeature("preamp", "Preamp", [0x16, 0x02],
                   .choice([CIVChoice("OFF", 0x00), CIVChoice("P.AMP1", 0x01), CIVChoice("P.AMP2", 0x02)])),
        CIVFeature("agc", "AGC", [0x16, 0x12],
                   .choice([CIVChoice("FAST", 0x01), CIVChoice("MID", 0x02), CIVChoice("SLOW", 0x03)])),
        CIVFeature("noiseBlanker", "NB", [0x16, 0x22], .onOff),
        CIVFeature("noiseReduction", "NR", [0x16, 0x40], .onOff),

        // Other
        CIVFeature("split", "Split", [0x0F], .onOff),
        CIVFeature("atuTune", "ATU tune", [0x1C, 0x01], .momentary(data: [0x02])),
    ])
}
