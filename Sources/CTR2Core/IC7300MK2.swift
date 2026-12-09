import Foundation

extension CIVCatalogue {
    /// Icom IC-7300 MK2. Command bytes checked against Icom's CI-V Reference Guide for the MK2
    /// (not in this repo: Icom's terms forbid redistributing it).
    ///
    /// Frequency, mode, RIT/ΔTX and PTT aren't here: they need more than one command or carry
    /// safeguards, so the engine and link handle them directly.
    public static let ic7300MK2 = CIVCatalogue([
        // MARK: Levels (14 xx), 0...255

        // Receive
        CIVFeature("afGain", "AF gain", [0x14, 0x01], .level),
        CIVFeature("rfGain", "RF gain", [0x14, 0x02], .level),
        CIVFeature("squelch", "Squelch", [0x14, 0x03], .level),
        CIVFeature("apfPeak", "APF peak", [0x14, 0x05], .level, centre: 128),   // CW pitch ±550 Hz, 10 Hz steps
        CIVFeature("nrLevel", "NR level", [0x14, 0x06], .level),
        CIVFeature("pbtInner", "PBT inner", [0x14, 0x07], .level, centre: 128),
        CIVFeature("pbtOuter", "PBT outer", [0x14, 0x08], .level, centre: 128),
        CIVFeature("notchPosition", "Notch position", [0x14, 0x0D], .level, centre: 128),
        CIVFeature("nbLevel", "NB level", [0x14, 0x12], .level),

        // CW
        CIVFeature("cwPitch", "CW pitch", [0x14, 0x09], .level),          // 300...900 Hz
        CIVFeature("keySpeed", "Key speed", [0x14, 0x0C], .level),        // 6...48 WPM
        CIVFeature("breakInDelay", "Break-in delay", [0x14, 0x0F], .level),  // 2.0d...13.0d

        // Transmit
        CIVFeature("rfPower", "RF power", [0x14, 0x0A], .level),
        CIVFeature("micGain", "Mic gain", [0x14, 0x0B], .level),
        CIVFeature("compLevel", "Comp level", [0x14, 0x0E], .level),      // 0...10
        CIVFeature("monitorGain", "Monitor gain", [0x14, 0x15], .level),
        CIVFeature("voxGain", "VOX gain", [0x14, 0x16], .level),
        CIVFeature("antiVox", "Anti-VOX", [0x14, 0x17], .level),

        // Display
        CIVFeature("backlight", "Backlight", [0x14, 0x19], .level),

        // MARK: Functions (16 xx)

        CIVFeature("preamp", "Preamp", [0x16, 0x02],
                   .choice([CIVChoice("OFF", 0x00), CIVChoice("P.AMP1", 0x01), CIVChoice("P.AMP2", 0x02)])),
        CIVFeature("agc", "AGC", [0x16, 0x12],
                   .choice([CIVChoice("FAST", 0x01), CIVChoice("MID", 0x02), CIVChoice("SLOW", 0x03)])),
        CIVFeature("noiseBlanker", "NB", [0x16, 0x22], .onOff),
        CIVFeature("noiseReduction", "NR", [0x16, 0x40], .onOff),
        CIVFeature("autoNotch", "Auto notch", [0x16, 0x41], .onOff),
        CIVFeature("compressor", "Comp", [0x16, 0x44], .onOff),
        CIVFeature("monitor", "Monitor", [0x16, 0x45], .onOff),
        CIVFeature("vox", "VOX", [0x16, 0x46], .onOff),
        CIVFeature("breakIn", "Break-in", [0x16, 0x47],
                   .choice([CIVChoice("OFF", 0x00), CIVChoice("SEMI", 0x01), CIVChoice("FULL", 0x02)])),
        CIVFeature("manualNotch", "Manual notch", [0x16, 0x48], .onOff),
        CIVFeature("lock", "Lock", [0x16, 0x50], .onOff),                 // dial or panel, per the radio's Lock setting
        CIVFeature("filterShape", "Filter shape", [0x16, 0x56],
                   .choice([CIVChoice("SHARP", 0x00), CIVChoice("SOFT", 0x01)])),
        CIVFeature("notchWidth", "Notch width", [0x16, 0x57],
                   .choice([CIVChoice("WIDE", 0x00), CIVChoice("MID", 0x01), CIVChoice("NAR", 0x02)])),

        // MARK: Other

        CIVFeature("attenuator", "ATT", [0x11], .toggle(off: 0x00, on: 0x20)),   // 20 dB
        CIVFeature("split", "Split", [0x0F], .onOff),
        // IF filter width for the current filter. 0...9 = 50...500 Hz (50 Hz steps), 10...40 = 600 Hz...3.6 kHz
        // (100 Hz steps) in SSB and CW. RTTY stops at 31 (2.7 kHz) and AM uses 0...49 (200 Hz...10 kHz, 200 Hz
        // steps); the radio refuses values outside the current mode's range.
        CIVFeature("ifFilterWidth", "Filter width", [0x1A, 0x03], .number(min: 0, max: 40)),

        // VFO (actions: no readback)
        CIVFeature("vfoA", "VFO A", [0x07], .momentary(data: [0x00])),
        CIVFeature("vfoB", "VFO B", [0x07], .momentary(data: [0x01])),
        CIVFeature("vfoEqualise", "VFO A=B", [0x07], .momentary(data: [0xA0])),
        CIVFeature("vfoSwap", "VFO A/B", [0x07], .momentary(data: [0xB0])),

        CIVFeature("atuTune", "ATU tune", [0x1C, 0x01], .momentary(data: [0x02])),
    ])
}
