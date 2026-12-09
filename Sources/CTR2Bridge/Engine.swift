import Foundation

/// Turns controller events into radio commands and keeps a copy of the radio's state.
final class Engine {
    private let cfg: Config
    private let link: RadioLink
    private let q = DispatchQueue(label: "engine")

    // Radio state, as last reported by the radio (or as we last set it).
    private var frequency: Int?
    private var mode: RadioMode?
    private var filter: Int?
    private var levels: [Level: Int] = [:]
    private var functions: [RadioFunction: Int] = [:]
    private var ritOffset = 0
    private var ritOn = false
    private var xitOn = false
    private var splitOn = false

    // Local state
    private let steps: [Int]
    private var stepIndex = 0
    private var pendingTune = 0
    private var tuneFlushScheduled = false
    private var lastLocalFrequencySet = Date.distantPast
    private var lastAbsolute: [MIDIMatch: Int] = [:]
    private var bandMemory: [String: Int] = [:]
    private var bandMemoryMode: [String: RadioMode] = [:]
    private var pollTimer: DispatchSourceTimer?

    init(config: Config, link: RadioLink) {
        self.cfg = config
        self.link = link
        let s = (config.tuningSteps ?? [10, 50, 100, 500, 1000]).filter { $0 > 0 }
        self.steps = s.isEmpty ? [100] : s
    }

    func start() throws {
        link.onUpdate = { [weak self] u in self?.q.async { self?.apply(u) } }
        try link.start()
        link.requestState()
        Log.info("Tuning step \(stepLabel(steps[stepIndex]))")

        if let secs = cfg.pollSeconds, secs > 0 {
            let t = DispatchSource.makeTimerSource(queue: q)
            t.schedule(deadline: .now() + secs, repeating: secs)
            var ticks = 0
            t.setEventHandler { [weak self] in
                guard let self else { return }
                ticks += 1
                // Frequency/mode every tick; everything else (levels, NB/NR, RIT...) every 5th,
                // so knobs carry on from values changed on the front panel or by other apps.
                if ticks % 5 == 0 { self.link.requestState() } else { self.link.requestFrequencyAndMode() }
            }
            t.resume()
            pollTimer = t
        }
    }

    // MARK: - Radio -> state

    private func apply(_ u: RadioUpdate) {
        switch u {
        case .frequency(let f):
            // While the knob is turning, ignore the radio's echoes of our own changes.
            if Date().timeIntervalSince(lastLocalFrequencySet) > 0.4 || frequency == nil { frequency = f }
        case .mode(let m, let fil):
            mode = m
            if let fil { filter = fil }
        case .level(let l, let v): levels[l] = v
        case .function(let f, let v): functions[f] = v
        case .ritOffset(let v): ritOffset = v
        case .ritEnabled(let on): ritOn = on
        case .xitEnabled(let on): xitOn = on
        case .split(let on): splitOn = on
        }
    }

    // MARK: - Controller -> radio

    func handle(_ ev: MIDIEvent) {
        q.async { self.process(ev) }
    }

    private func process(_ ev: MIDIEvent) {
        let kind: MIDIMatch.Kind = ev.kind == .cc ? .cc : .note
        guard let ctl = cfg.controls.first(where: {
            $0.midi.type == kind && $0.midi.channel == ev.channel && $0.midi.number == ev.number
        }) else {
            Log.debug("Unmapped: \(kind.rawValue) ch\(ev.channel) #\(ev.number) = \(ev.value)")
            return
        }

        if ctl.action.isKnob {
            guard ev.kind == .cc else { return }
            knob(ctl, rawValue: ev.value)
        } else if ctl.action == .ptt {
            // Momentary: transmit while held.
            let down = (ev.kind == .noteOn) || (ev.kind == .cc && ev.value > 0)
            setTransmit(down)
        } else {
            // Buttons fire on press only: note-on, or a CC with a non-zero value.
            let pressed = (ev.kind == .noteOn) || (ev.kind == .cc && ev.value > 0)
            if pressed { button(ctl.action) }
        }
    }

    private func clicks(_ ctl: ControlMapping, rawValue v: Int) -> Int {
        var d: Int
        switch ctl.encoder ?? .wheelA {
        case .relativeTwos: d = v < 64 ? v : v - 128
        case .relativeOffset64, .wheelA: d = v - 64
        case .relativeSignBit: d = v < 64 ? v : -(v - 64)
        case .wheelB: d = v == 0 || v == 64 ? 0 : (v < 64 ? 1 : -1)
        case .wheelBr: d = v == 0 || v == 64 ? 0 : (v < 64 ? -1 : 1)
        case .absolute, .sliderA, .sliderB:
            let last = lastAbsolute[ctl.midi] ?? v
            lastAbsolute[ctl.midi] = v
            d = v - last
        }
        if ctl.invert == true { d = -d }
        return d * max(1, ctl.sensitivity ?? 1)
    }

    private func knob(_ ctl: ControlMapping, rawValue: Int) {
        let isAbsolute = ctl.encoder == .absolute || ctl.encoder == .sliderA
        let d = clicks(ctl, rawValue: rawValue)
        let levelStep = max(1, cfg.levelStep ?? 3)

        switch ctl.action {
        case .tune:
            guard d != 0 else { return }
            pendingTune += d
            scheduleTuneFlush()

        case .afGain, .rfGain, .rfPower, .nrLevel, .pbtInner, .pbtOuter:
            let level = Level(rawValue: ctl.action.rawValue)!
            let new: Int
            if isAbsolute {
                // An absolute knob sets the level directly from its position.
                let pos = ctl.invert == true ? 127 - rawValue : rawValue
                new = pos * 255 / 127
            } else {
                guard d != 0 else { return }
                let fallback = (level == .pbtInner || level == .pbtOuter) ? 128 : 0
                new = clamp((levels[level] ?? fallback) + d * levelStep, 0, 255)
            }
            levels[level] = new
            link.setLevel(level, new)
            Log.info("\(label(level)) \(describe(level, new))")

        case .keySpeed:
            guard d != 0 else { return }
            let wpm = clamp(wpmFrom(levels[.keySpeed] ?? 64) + d, 6, 48)
            let v = Int((Double(wpm - 6) * 255 / 42).rounded())
            levels[.keySpeed] = v
            link.setLevel(.keySpeed, v)
            Log.info("Key speed \(wpm) wpm")

        case .cwPitch:
            guard d != 0 else { return }
            let hz = clamp(pitchFrom(levels[.cwPitch] ?? 128) + d * 5, 300, 900)
            let v = Int((Double(hz - 300) * 255 / 600).rounded())
            levels[.cwPitch] = v
            link.setLevel(.cwPitch, v)
            Log.info("CW pitch \(hz) Hz")

        case .rit, .xit:
            // Icom radios hold a single offset shared by RIT and ΔTX (XIT), so both knobs drive ritOffset.
            if ctl.encoder == .sliderB {
                // SliderB is a centred position: 64 = zero offset (touching the label on the Quad re-centres it).
                let pos = ctl.invert == true ? 128 - rawValue : rawValue
                ritOffset = clamp((pos - 64) * max(1, cfg.ritStep ?? 10) * max(1, ctl.sensitivity ?? 1), -9999, 9999)
            } else {
                guard d != 0 else { return }
                ritOffset = clamp(ritOffset + d * max(1, cfg.ritStep ?? 10), -9999, 9999)
            }
            let sign = ritOffset >= 0 ? "+" : ""
            if ctl.action == .rit {
                if !ritOn { ritOn = true; link.setRITEnabled(true) }
                link.setRITOffset(ritOffset)
                Log.info("RIT \(sign)\(ritOffset) Hz")
            } else {
                if !xitOn { xitOn = true; link.setXITEnabled(true) }
                link.setXITOffset(ritOffset)
                Log.info("XIT \(sign)\(ritOffset) Hz")
            }

        default:
            break
        }
    }

    private func scheduleTuneFlush() {
        guard !tuneFlushScheduled else { return }
        tuneFlushScheduled = true
        // Gather knob clicks for 25 ms so a fast spin becomes a few frequency commands, not hundreds.
        q.asyncAfter(deadline: .now() + .milliseconds(25)) { [weak self] in self?.flushTune() }
    }

    private func flushTune() {
        tuneFlushScheduled = false
        let n = pendingTune
        pendingTune = 0
        guard n != 0 else { return }
        guard let f = frequency else {
            Log.info("Frequency not known yet; asking the radio. Check the CI-V connection if this repeats.")
            link.requestFrequencyAndMode()
            return
        }
        let step = steps[stepIndex]
        var nf = f + n * step
        if cfg.snapToStep ?? true {
            nf = Int((Double(nf) / Double(step)).rounded()) * step
        }
        nf = clamp(nf, 30_000, 74_800_000)
        frequency = nf
        lastLocalFrequencySet = Date()
        link.setFrequency(nf)
        Log.debug("Tune \(formatFreq(nf))")
    }

    private func button(_ action: Action) {
        switch action {
        case .stepCycle:
            stepIndex = (stepIndex + 1) % steps.count
            Log.info("Tuning step \(stepLabel(steps[stepIndex]))")

        case .bandUp, .bandDown:
            changeBand(up: action == .bandUp)

        case .modeCycle:
            let list = cfg.modes ?? [.CW, .USB, .LSB]
            guard !list.isEmpty else { return }
            let i = mode.flatMap { list.firstIndex(of: $0) }.map { ($0 + 1) % list.count } ?? 0
            mode = list[i]
            link.setMode(list[i], filter: nil)
            Log.info("Mode \(list[i].rawValue)")

        case .filterCycle:
            guard let m = mode else { link.requestFrequencyAndMode(); return }
            let next = ((filter ?? 1) % 3) + 1
            filter = next
            link.setMode(m, filter: next)
            Log.info("Filter FIL\(next)")

        case .noiseBlanker, .noiseReduction:
            let f: RadioFunction = action == .noiseBlanker ? .noiseBlanker : .noiseReduction
            let v = (functions[f] ?? 0) == 0 ? 1 : 0
            functions[f] = v
            link.setFunction(f, v)
            Log.info("\(f == .noiseBlanker ? "NB" : "NR") \(v == 1 ? "on" : "off")")

        case .preampCycle:
            let v = ((functions[.preamp] ?? 0) + 1) % 3
            functions[.preamp] = v
            link.setFunction(.preamp, v)
            Log.info(["Preamp off", "P.AMP1", "P.AMP2"][v])

        case .agcCycle:
            let v = ((functions[.agc] ?? 1) % 3) + 1
            functions[.agc] = v
            link.setFunction(.agc, v)
            Log.info("AGC " + ["", "FAST", "MID", "SLOW"][v])

        case .pbtReset:
            levels[.pbtInner] = 128; levels[.pbtOuter] = 128
            link.setLevel(.pbtInner, 128)
            link.setLevel(.pbtOuter, 128)
            Log.info("Twin PBT centred")

        case .ritToggle:
            ritOn.toggle()
            link.setRITEnabled(ritOn)
            Log.info("RIT \(ritOn ? "on" : "off")")

        case .xitToggle:
            xitOn.toggle()
            link.setXITEnabled(xitOn)
            Log.info("XIT \(xitOn ? "on" : "off")")

        case .ritClear:
            ritOffset = 0
            link.setRITOffset(0)
            Log.info("RIT/XIT offset cleared")

        case .split:
            splitOn.toggle()
            link.setSplit(splitOn)
            Log.info("Split \(splitOn ? "on" : "off")")

        case .atuTune:
            link.atuTune()
            Log.info("ATU tune started")

        case .pttToggle:
            setTransmit(!transmitting)

        default:
            break
        }
    }

    // MARK: - PTT

    private var transmitting = false
    private var pttTimer: DispatchWorkItem?

    private func setTransmit(_ on: Bool) {
        guard on != transmitting else { return }
        transmitting = on
        link.setPTT(on)
        pttTimer?.cancel()
        pttTimer = nil
        if on {
            Log.info(">>> TRANSMIT")
            let limit = cfg.pttTimeoutSeconds ?? 180
            if limit > 0 {
                let w = DispatchWorkItem { [weak self] in
                    guard let self, self.transmitting else { return }
                    Log.info("PTT timeout (\(Int(limit)) s): returning to receive")
                    self.setTransmit(false)
                }
                pttTimer = w
                q.asyncAfter(deadline: .now() + limit, execute: w)
            }
        } else {
            Log.info("<<< receive")
        }
    }

    /// Called when MIDI devices come or go: if the controller vanished mid-transmit, don't leave the radio keyed.
    func midiSetupChanged() {
        q.async {
            if self.transmitting {
                Log.info("MIDI devices changed while transmitting: returning to receive")
                self.setTransmit(false)
            }
        }
    }

    /// Called on quit. Only unkeys if this app keyed the radio, so it never interferes with other software.
    func shutdown() {
        q.sync {
            guard transmitting else { return }
            transmitting = false
            if let civ = link as? CIVSerialLink {
                civ.forceUnkey()
            } else {
                link.setPTT(false)
                usleep(300_000)
            }
            Log.info("<<< receive (on exit)")
        }
    }

    private func changeBand(up: Bool) {
        let bands = (cfg.bands ?? []).sorted { $0.low < $1.low }
        guard !bands.isEmpty else { Log.info("No bands configured"); return }
        guard let f = frequency else { link.requestFrequencyAndMode(); return }

        let currentIndex = bands.firstIndex { f >= $0.low && f <= $0.high }
        if let ci = currentIndex {
            bandMemory[bands[ci].name] = f
            if let m = mode { bandMemoryMode[bands[ci].name] = m }
        }
        let target: Band
        if let ci = currentIndex {
            target = bands[(ci + (up ? 1 : bands.count - 1)) % bands.count]
        } else if up {
            target = bands.first { $0.low > f } ?? bands[0]
        } else {
            target = bands.last { $0.high < f } ?? bands[bands.count - 1]
        }
        let nf = bandMemory[target.name] ?? target.start
        frequency = nf
        lastLocalFrequencySet = Date()
        link.setFrequency(nf)
        if let m = bandMemoryMode[target.name], m != mode {
            mode = m
            link.setMode(m, filter: nil)
        }
        Log.info("\(target.name)  \(formatFreq(nf))")
    }

    // MARK: - Helpers

    private func clamp(_ v: Int, _ lo: Int, _ hi: Int) -> Int { min(hi, max(lo, v)) }
    private func wpmFrom(_ v: Int) -> Int { 6 + Int((Double(v) * 42 / 255).rounded()) }
    private func pitchFrom(_ v: Int) -> Int { 300 + Int((Double(v) * 600 / 255 / 5).rounded()) * 5 }

    private func label(_ l: Level) -> String {
        switch l {
        case .afGain: return "AF gain"
        case .rfGain: return "RF gain"
        case .rfPower: return "RF power"
        case .nrLevel: return "NR level"
        case .pbtInner: return "PBT inner"
        case .pbtOuter: return "PBT outer"
        case .keySpeed: return "Key speed"
        case .cwPitch: return "CW pitch"
        }
    }

    private func describe(_ l: Level, _ v: Int) -> String {
        switch l {
        case .pbtInner, .pbtOuter: return "\(v - 128 >= 0 ? "+" : "")\(v - 128)"
        default: return "\(Int((Double(v) * 100 / 255).rounded()))%"
        }
    }

    private func stepLabel(_ hz: Int) -> String {
        hz >= 1000 ? "\(Double(hz) / 1000) kHz" : "\(hz) Hz"
    }

    private func formatFreq(_ hz: Int) -> String {
        String(format: "%.3f kHz", Double(hz) / 1000)
    }
}
