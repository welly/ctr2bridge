import Foundation

/// What the engine knows, for a status display.
public struct EngineState: Equatable {
    public var frequency: Int?
    public var mode: RadioMode?
    public var stepHz: Int
    public var transmitting: Bool
    /// The radio's port (or rigctld address) while connected; nil while waiting for it.
    public var radioPort: String?
    /// The radio has answered recently (the port can be open with the radio switched off).
    public var radioAnswering: Bool
    /// Goes up each time a control picks a tuning step, even at either end, so the app can show the step.
    public var stepPicks = 0
}

/// Turns controller events into radio commands and keeps a copy of the radio's state.
final class Engine {
    private let cfg: Config
    private let link: RadioLink
    private let q = DispatchQueue(label: "engine")

    // Radio state, as last reported by the radio (or as we last set it).
    private var frequency: Int?
    private var mode: RadioMode?
    private var filter: Int?
    /// Catalogued features by id ("afGain", "agc", "split"...), in the catalogue's units.
    private var values: [String: Int] = [:]
    private var ritOffset = 0
    private var ritOn = false
    private var xitOn = false

    // Local state
    private let steps: [Int]
    private var stepIndex = 0
    private var stepPicks = 0
    private var unassignedSeen: Set<String> = []
    /// For actions that choose from a short list with a smooth knob (see `oneAtATime`).
    private var gestures: [MIDIMatch: (lastMessage: Date, lastMove: Date)] = [:]
    /// A pause this long ends a flick; turning without a pause moves once per `repeatTime`.
    private let flickGap: TimeInterval = 0.2
    private let repeatTime: TimeInterval = 0.6
    private var pendingTune = 0
    private var tuneFlushScheduled = false
    /// One setting the radio reports, for `changedHere`.
    private enum Setting: Hashable { case frequency, mode, feature(String), ritOffset, rit, xit }
    /// When the controller last changed each setting. The radio may answer a poll sent before the change just
    /// after it, still with the old value, so its answers for that setting are ignored for `settleTime`.
    /// The next poll puts things right if the radio refused the change.
    private var changedHere: [Setting: Date] = [:]
    private let settleTime: TimeInterval = 0.4
    private var lastAbsolute: [MIDIMatch: Int] = [:]
    private var bandMemory: [String: Int] = [:]
    private var bandMemoryMode: [String: RadioMode] = [:]
    private var pollTimer: DispatchSourceTimer?
    /// Called on the engine's queue whenever `EngineState` changes.
    var onStateChanged: ((EngineState) -> Void)?
    private var lastPublished: EngineState?
    private var radioPort: String?
    private var lastReply: Date?
    private var stopped = false
    /// Features some control uses: the only ones the full poll reads.
    private(set) var polledFeatures: [String] = []
    /// The mode for each "mode" control, filled in by `checkControls`.
    private var modeButtons: [MIDIMatch: RadioMode] = [:]
    /// Parsed `bytes` for each "civ" control, filled in by `checkControls`.
    private var rawCommands: [MIDIMatch: [UInt8]] = [:]

    init(config: Config, link: RadioLink) {
        self.cfg = config
        self.link = link
        let s = (config.tuningSteps ?? [10, 50, 100, 500, 1000]).filter { $0 > 0 }
        self.steps = s.isEmpty ? [100] : s
    }

    /// The start-up check on its own: throws if a control can't work. Opens nothing.
    func check() throws {
        try checkControls()
    }

    func start() throws {
        try checkControls()
        polledFeatures = Self.featuresToPoll(cfg.controls, catalogue: link.catalogue)
        link.onUpdate = { [weak self] u in self?.q.async { self?.apply(u) } }
        link.onConnectionChange = { [weak self] up in self?.q.async { self?.connectionChanged(up) } }
        try link.start()
        let port = link.connectedTo
        q.sync { radioPort = port; publish() }
        link.requestState(features: polledFeatures)
        Log.debug("Polling: \(polledFeatures.isEmpty ? "frequency, mode and RIT/XIT only" : polledFeatures.joined(separator: ", "))")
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
                if ticks % 5 == 0 { self.link.requestState(features: self.polledFeatures) } else { self.link.requestFrequencyAndMode() }
                self.publish()      // "answering" goes stale if the radio stops replying
            }
            t.resume()
            pollTimer = t
        }
    }

    /// Stops for good: no more polling, unkeys if this engine keyed the radio, closes the link.
    func stop() {
        q.sync {
            stopped = true
            pollTimer?.cancel()
            pollTimer = nil
        }
        shutdown()
        link.stop()
        q.sync { radioPort = nil; lastReply = nil; publish() }
    }

    /// The state now, for a status display.
    var state: EngineState { q.sync { currentState() } }

    private func currentState() -> EngineState {
        // Polls go out every pollSeconds; three missed in a row means the radio isn't answering.
        let window = max(3 * (cfg.pollSeconds ?? 0), 3)
        let answering = radioPort != nil && lastReply.map { Date().timeIntervalSince($0) < window } == true
        return EngineState(frequency: frequency, mode: mode, stepHz: steps[stepIndex], transmitting: transmitting,
                           radioPort: radioPort, radioAnswering: answering, stepPicks: stepPicks)
    }

    /// On `q`. Tells `onStateChanged` if anything it shows has changed.
    private func publish() {
        let s = currentState()
        guard s != lastPublished else { return }
        lastPublished = s
        onStateChanged?(s)
    }

    /// True after the port went away mid-transmit: the radio may still be keyed, so unkey it when it's back.
    private var unkeyWhenBack = false

    /// The radio's port went away (false) or came back (true).
    private func connectionChanged(_ up: Bool) {
        defer { publish() }
        guard !stopped else { return }
        radioPort = up ? link.connectedTo : nil
        if !up {
            lastReply = nil
            if transmitting {
                transmitting = false
                pttTimer?.cancel()
                pttTimer = nil
                unkeyWhenBack = true
                Log.info("Lost the radio while transmitting: will send receive as soon as it's back")
            }
            return
        }
        if unkeyWhenBack {
            unkeyWhenBack = false
            link.setPTT(false)
            Log.info("<<< receive (radio back)")
        }
        // Catch up with anything changed on the radio while it was away.
        frequency = nil
        changedHere = [:]
        link.requestState(features: polledFeatures)
    }

    /// For tests: whether the engine thinks it's keying the radio.
    var isTransmitting: Bool { q.sync { transmitting } }

    // MARK: - Radio -> state

    private func apply(_ u: RadioUpdate) {
        lastReply = Date()
        defer { publish() }
        switch u {
        case .frequency(let f):
            if frequency == nil || settled(.frequency) { frequency = f }
        case .mode(let m, let fil):
            guard settled(.mode) else { return }
            mode = m
            if let fil { filter = fil }
        case .feature(let id, let v): if settled(.feature(id)) { values[id] = v }
        case .ritOffset(let v): if settled(.ritOffset) { ritOffset = v }
        case .ritEnabled(let on): if settled(.rit) { ritOn = on }
        case .xitEnabled(let on): if settled(.xit) { xitOn = on }
        }
    }

    /// Call whenever the controller changes a setting.
    private func changed(_ s: Setting) { changedHere[s] = Date() }

    private func settled(_ s: Setting) -> Bool {
        changedHere[s].map { Date().timeIntervalSince($0) > settleTime } ?? true
    }

    // MARK: - Controller -> radio

    func handle(_ ev: MIDIEvent) {
        q.async { self.process(ev) }
    }

    /// The tuning step in Hz.
    var currentStep: Int { q.sync { steps[stepIndex] } }

    /// Waits until every event and radio update queued so far has been handled. For tests.
    func waitUntilIdle() {
        q.sync {}
    }

    private func process(_ ev: MIDIEvent) {
        defer { publish() }
        let kind: MIDIMatch.Kind = ev.kind == .cc ? .cc : .note
        guard let ctl = cfg.controls.first(where: {
            $0.midi.type == kind && $0.midi.channel == ev.channel && $0.midi.number == ev.number
        }) else {
            // Once per control in the ordinary log: it shows a Quad that isn't programmed to match.
            let what = "\(kind == .cc ? "Dial" : "Button") \(ev.number) (\(kind.rawValue), channel \(ev.channel))"
            if unassignedSeen.insert(what).inserted { Log.info("The controller sent \(what), which nothing is assigned to") }
            Log.debug("Unmapped: \(kind.rawValue) ch\(ev.channel) #\(ev.number) = \(ev.value)")
            return
        }

        // Buttons fire on press only: note-on, or a CC with a non-zero value.
        let pressed = (ev.kind == .noteOn) || (ev.kind == .cc && ev.value > 0)

        switch ctl.action {
        case .builtIn(let action):
            if action.isKnob {
                guard ev.kind == .cc else { return }
                knob(ctl, action, rawValue: ev.value)
            } else if action == .ptt {
                // Momentary: transmit while held.
                setTransmit(pressed)
            } else if action == .mode {
                if pressed, let m = modeButtons[ctl.midi] {
                    mode = m
                    changed(.mode)
                    link.setMode(m, filter: nil)
                    Log.info("Mode \(m.rawValue)")
                }
            } else if action == .civ {
                if pressed, let body = rawCommands[ctl.midi] {
                    link.sendRaw(body)
                    Log.info("CI-V \(body.hex)\(ctl.name.map { "  (\($0))" } ?? "")")
                }
            } else if pressed {
                button(action)
            }
        case .feature(let id):
            guard let f = link.catalogue[id] else { return }   // checked at start
            if Self.isKnob(ctl, f) {
                featureKnob(ctl, f, rawValue: ev.value)
            } else if pressed {
                featureButton(ctl, f)
            }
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

    /// Whether a turn should move one place along a short list (steps, modes, bands). Knobs A to C and the gray
    /// ring click, so every message counts. Knob D is smooth and sends a message every 20-60 ms, so there a
    /// flick counts once or it would run from one end to the other.
    private func oneAtATime(_ ctl: ControlMapping) -> Bool {
        let smooth = (ctl.quad ?? []).contains { [.turn(.knobD), .pushTurn(.knobD)].contains($0) }
        guard smooth else { return true }
        let now = Date()
        let last = gestures[ctl.midi] ?? (.distantPast, .distantPast)
        let move = now.timeIntervalSince(last.lastMessage) >= flickGap || now.timeIntervalSince(last.lastMove) >= repeatTime
        gestures[ctl.midi] = (now, move ? now : last.lastMove)
        return move
    }

    private func pickStep(_ i: Int) {
        if i != stepIndex { Log.info("Tuning step \(stepLabel(steps[i]))") }
        stepIndex = i
        stepPicks += 1
    }

    private func knob(_ ctl: ControlMapping, _ action: Action, rawValue: Int) {
        let d = clicks(ctl, rawValue: rawValue)

        switch action {
        case .tune:
            guard d != 0 else { return }
            pendingTune += d
            scheduleTuneFlush()

        case .tuningStep:
            guard d != 0, oneAtATime(ctl) else { return }
            pickStep(clamp(stepIndex + d.signum(), 0, steps.count - 1))

        case .modeStep:
            let list = cfg.modes ?? [.CW, .USB, .LSB]
            guard d != 0, !list.isEmpty, oneAtATime(ctl) else { return }
            guard !transmitting else { Log.info("Mode change ignored while transmitting"); return }
            // A mode that isn't in the list (or isn't known yet) goes to the first one.
            let i = mode.flatMap { list.firstIndex(of: $0) }.map { clamp($0 + d.signum(), 0, list.count - 1) } ?? 0
            guard list[i] != mode else { return }
            mode = list[i]
            changed(.mode)
            link.setMode(list[i], filter: nil)
            Log.info("Mode \(list[i].rawValue)")

        case .band:
            guard d != 0, oneAtATime(ctl) else { return }
            changeBand(up: d > 0)

        case .keySpeed:
            guard d != 0 else { return }
            let wpm = clamp(wpmFrom(values["keySpeed"] ?? 64) + d, 6, 48)
            let v = Int((Double(wpm - 6) * 255 / 42).rounded())
            values["keySpeed"] = v
            changed(.feature("keySpeed"))
            link.set("keySpeed", v)
            Log.info("Key speed \(wpm) wpm")

        case .cwPitch:
            guard d != 0 else { return }
            let hz = clamp(pitchFrom(values["cwPitch"] ?? 128) + d * 5, 300, 900)
            let v = Int((Double(hz - 300) * 255 / 600).rounded())
            values["cwPitch"] = v
            changed(.feature("cwPitch"))
            link.set("cwPitch", v)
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
            changed(.ritOffset)
            let sign = ritOffset >= 0 ? "+" : ""
            if action == .rit {
                if !ritOn { ritOn = true; changed(.rit); link.setRITEnabled(true) }
                link.setRITOffset(ritOffset)
                Log.info("RIT \(sign)\(ritOffset) Hz")
            } else {
                if !xitOn { xitOn = true; changed(.xit); link.setXITEnabled(true) }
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
        changed(.frequency)
        link.setFrequency(nf)
        Log.debug("Tune \(formatFreq(nf))")
        publish()
    }

    private func button(_ action: Action) {
        switch action {
        case .stepCycle:
            pickStep((stepIndex + 1) % steps.count)

        case .stepDown:
            pickStep(max(0, stepIndex - 1))

        case .stepReset:
            pickStep(0)

        case .bandUp, .bandDown:
            changeBand(up: action == .bandUp)

        case .modeCycle:
            let list = cfg.modes ?? [.CW, .USB, .LSB]
            guard !list.isEmpty else { return }
            let i = mode.flatMap { list.firstIndex(of: $0) }.map { ($0 + 1) % list.count } ?? 0
            mode = list[i]
            changed(.mode)
            link.setMode(list[i], filter: nil)
            Log.info("Mode \(list[i].rawValue)")

        case .filterCycle:
            guard let m = mode else { link.requestFrequencyAndMode(); return }
            let next = ((filter ?? 1) % 3) + 1
            filter = next
            changed(.mode)
            link.setMode(m, filter: next)
            Log.info("Filter FIL\(next)")

        case .pbtReset:
            values["pbtInner"] = 128; values["pbtOuter"] = 128
            changed(.feature("pbtInner")); changed(.feature("pbtOuter"))
            link.set("pbtInner", 128)
            link.set("pbtOuter", 128)
            Log.info("Twin PBT centred")

        case .ritToggle:
            ritOn.toggle()
            changed(.rit)
            link.setRITEnabled(ritOn)
            Log.info("RIT \(ritOn ? "on" : "off")")

        case .xitToggle:
            xitOn.toggle()
            changed(.xit)
            link.setXITEnabled(xitOn)
            Log.info("XIT \(xitOn ? "on" : "off")")

        case .ritClear:
            ritOffset = 0
            changed(.ritOffset)
            link.setRITOffset(0)
            if ritOn { ritOn = false; changed(.rit); link.setRITEnabled(false) }
            if xitOn { xitOn = false; changed(.xit); link.setXITEnabled(false) }
            Log.info("RIT/XIT cleared and off")

        case .pttToggle:
            setTransmit(!transmitting)

        default:
            break
        }
    }

    // MARK: - Catalogue features

    /// A control on a feature acts as a knob if it's a CC without `set`, and either names an encoder or drives
    /// a level or number. Anything else (a note, or a CC that sends 127/0) is a button.
    static func isKnob(_ ctl: ControlMapping, _ f: CIVFeature) -> Bool {
        guard ctl.midi.type == .cc, ctl.set == nil else { return false }
        if ctl.encoder != nil { return true }
        switch f.kind {
        case .level, .number: return true
        default: return false
        }
    }

    /// The values a control steps through: its `values`, or the feature's whole range.
    private func stepList(_ ctl: ControlMapping, _ f: CIVFeature) -> [Int] {
        if let vs = ctl.values { return vs.compactMap { $0.resolve(for: f) } }
        return Array(f.valueRange)
    }

    private func featureKnob(_ ctl: ControlMapping, _ f: CIVFeature, rawValue: Int) {
        let isAbsolute = ctl.encoder == .absolute || ctl.encoder == .sliderA
        let pos = ctl.invert == true ? 127 - rawValue : rawValue
        let d = clicks(ctl, rawValue: rawValue)
        let current = values[f.id]
        let new: Int

        switch f.kind {
        case .level:
            if isAbsolute {
                // An absolute knob sets the level directly from its position.
                new = pos * 255 / 127
            } else {
                guard d != 0 else { return }
                new = clamp((current ?? f.centre ?? 0) + d * max(1, cfg.levelStep ?? 3), 0, 255)
            }

        case .toggle:
            if isAbsolute { new = pos >= 64 ? 1 : 0 }
            else {
                guard d != 0 else { return }
                new = d > 0 ? 1 : 0
            }
            guard new != current else { return }

        case .choice, .number:
            let list = stepList(ctl, f)
            guard !list.isEmpty else { return }
            if isAbsolute {
                new = list[min(list.count - 1, pos * list.count / 128)]
            } else {
                guard d != 0 else { return }
                // Stop at the ends rather than wrapping, like a real knob.
                let i = current.flatMap { list.firstIndex(of: $0) } ?? 0
                new = list[clamp(i + d, 0, list.count - 1)]
            }
            guard new != current else { return }

        case .momentary:
            return
        }
        setFeature(f, new)
    }

    private func featureButton(_ ctl: ControlMapping, _ f: CIVFeature) {
        if let v = ctl.set?.resolve(for: f) {
            setFeature(f, v)
            return
        }
        switch f.kind {
        case .toggle:
            setFeature(f, (values[f.id] ?? 0) == 0 ? 1 : 0)
        case .choice, .number:
            // Cycle, wrapping round. An unknown value counts as the first in the list.
            let list = stepList(ctl, f)
            guard !list.isEmpty else { return }
            let next: Int
            if let cur = values[f.id] {
                next = list.firstIndex(of: cur).map { ($0 + 1) % list.count } ?? 0
            } else {
                next = 1 % list.count
            }
            setFeature(f, list[next])
        case .momentary:
            setFeature(f, 0)
        case .level:
            break   // needs `set`; checked at start
        }
    }

    private func setFeature(_ f: CIVFeature, _ v: Int) {
        if f.isReadable { values[f.id] = v; changed(.feature(f.id)) }
        link.set(f.id, v)
        switch f.kind {
        case .level: Log.info("\(f.name) \(describeLevel(f, v))")
        case .momentary: Log.info(f.name)
        default: Log.info("\(f.name) \(f.describe(v))")
        }
    }

    /// The readable features the controls use, in config order, each once. Key speed and CW pitch are
    /// built-in knobs but carry on from the radio's value, so they're read too.
    static func featuresToPoll(_ controls: [ControlMapping], catalogue: CIVCatalogue) -> [String] {
        var out: [String] = []
        for ctl in controls {
            let id: String
            switch ctl.action {
            case .feature(let f): id = f
            case .builtIn(.keySpeed): id = "keySpeed"
            case .builtIn(.cwPitch): id = "cwPitch"
            case .builtIn: continue
            }
            if catalogue[id]?.isReadable == true, !out.contains(id) { out.append(id) }
        }
        return out
    }

    // MARK: - Checking the config

    /// Stops start-up with a clear message if a control names something the radio doesn't have,
    /// or a `set`/`values` that doesn't fit the feature.
    private func checkControls() throws {
        let found = Self.review(cfg.controls, catalogue: link.catalogue)
        for (midi, m) in found.modes where modeButtons[midi] == nil { modeButtons[midi] = m }
        for (midi, b) in found.raw where rawCommands[midi] == nil { rawCommands[midi] = b }
        if !found.problems.isEmpty { throw EngineError.badControls(found.problems.map(\.message)) }
    }

    /// The start-up check, without a link: problems by control index, plus what the engine keeps from it.
    static func review(_ controls: [ControlMapping], catalogue: CIVCatalogue)
        -> (problems: [ControlProblem], modes: [(MIDIMatch, RadioMode)], raw: [(MIDIMatch, [UInt8])]) {
        var problems: [ControlProblem] = []
        var modes: [(MIDIMatch, RadioMode)] = []
        var raw: [(MIDIMatch, [UInt8])] = []
        for (i, ctl) in controls.enumerated() {
            let what = "\(ctl.name ?? "\(ctl.midi.type.rawValue) \(ctl.midi.number)") (\"\(ctl.action.name)\")"
            func problem(_ why: String) { problems.append(ControlProblem(control: i, message: "\(what): \(why)", why: why)) }
            switch ctl.action {
            case .builtIn(let action):
                if action == .mode {
                    let names = RadioMode.allCases.map { "\"\($0.rawValue)\"" }.joined(separator: ", ")
                    if case .name(let s)? = ctl.set,
                       let m = RadioMode.allCases.first(where: { $0.rawValue.caseInsensitiveCompare(s) == .orderedSame }) {
                        modes.append((ctl.midi, m))
                    } else {
                        problem("\"mode\" needs \"set\" with one of \(names)")
                    }
                    if ctl.values != nil { problem("\"values\" doesn't apply to \"mode\"; use \"modeCycle\" and \"modes\"") }
                } else if ctl.set != nil || ctl.values != nil {
                    problem("\"set\" and \"values\" only apply to radio features and \"mode\"")
                }
                if action == .civ {
                    if let p = checkRaw(ctl.bytes) { problem(p) }
                    else { raw.append((ctl.midi, parseHexBytes(ctl.bytes!)!)) }
                } else if ctl.bytes != nil {
                    problem("\"bytes\" only applies to \"civ\"")
                }
            case .feature(let id):
                if ctl.bytes != nil { problem("\"bytes\" only applies to \"civ\"") }
                guard let f = catalogue[id] else {
                    problem("unknown action. Built in: \(Action.allCases.map(\.rawValue).joined(separator: ", ")). "
                            + "Radio features: \(catalogue.features.map(\.id).joined(separator: ", "))")
                    continue
                }
                if let v = ctl.set, v.resolve(for: f) == nil {
                    problem("\"set\": \(v) doesn't fit (\(allowed(f)))")
                }
                for v in ctl.values ?? [] where v.resolve(for: f) == nil {
                    problem("\"values\": \(v) doesn't fit (\(allowed(f)))")
                }
                if case .level = f.kind, !isKnob(ctl, f), ctl.set == nil {
                    problem("a button on a level needs \"set\", e.g. \"set\": 128")
                }
            }
        }
        return (problems, modes, raw)
    }

    /// Why a "civ" control's bytes can't be sent, or nil if they're fine.
    static func checkRaw(_ bytes: String?) -> String? {
        guard let bytes else { return "\"civ\" needs \"bytes\", e.g. \"bytes\": \"07 B0\"" }
        guard let body = parseHexBytes(bytes) else { return "\"bytes\": \"\(bytes)\" isn't hex bytes (e.g. \"07 B0\")" }
        if body.contains(CIV.preamble) || body.contains(CIV.end) {
            return "\"bytes\": leave out the FE FE preamble, the addresses and FD; give only the command and data"
        }
        if body.count >= 2, body[0] == 0x1C, body[1] == 0x00 {
            return "\"bytes\": 1C 00 is transmit/receive. Use \"ptt\" or \"pttToggle\", which have the safety timeout"
        }
        return nil
    }

    private static func allowed(_ f: CIVFeature) -> String {
        switch f.kind {
        case .level: return "0...255"
        case .toggle: return "\"ON\" or \"OFF\""
        case .choice(let c): return c.map { "\"\($0.name)\"" }.joined(separator: ", ")
        case .number(let lo, let hi): return "\(lo)...\(hi)"
        case .momentary: return "no value"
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
        publish()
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
        // A knocked knob mustn't move the radio (and an amplifier or tuner) to another band on transmit.
        guard !transmitting else { Log.info("Band change ignored while transmitting"); return }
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
        changed(.frequency)
        link.setFrequency(nf)
        if let m = bandMemoryMode[target.name], m != mode {
            mode = m
            changed(.mode)
            link.setMode(m, filter: nil)
        }
        Log.info("\(target.name)  \(formatFreq(nf))")
    }

    // MARK: - Helpers

    private func clamp(_ v: Int, _ lo: Int, _ hi: Int) -> Int { min(hi, max(lo, v)) }
    private func wpmFrom(_ v: Int) -> Int { 6 + Int((Double(v) * 42 / 255).rounded()) }
    private func pitchFrom(_ v: Int) -> Int { 300 + Int((Double(v) * 600 / 255 / 5).rounded()) * 5 }

    private func name(_ id: String) -> String { link.catalogue[id]?.name ?? id }

    private func describeLevel(_ f: CIVFeature, _ v: Int) -> String {
        if let c = f.centre { return "\(v - c >= 0 ? "+" : "")\(v - c)" }
        return "\(Int((Double(v) * 100 / 255).rounded()))%"
    }

    private func stepLabel(_ hz: Int) -> String {
        hz >= 1000 ? "\(Double(hz) / 1000) kHz" : "\(hz) Hz"
    }

    private func formatFreq(_ hz: Int) -> String {
        String(format: "%.3f kHz", Double(hz) / 1000)
    }
}

enum EngineError: LocalizedError {
    case badControls([String])

    var errorDescription: String? {
        switch self {
        case .badControls(let p): return "Problems in \"controls\":\n  " + p.joined(separator: "\n  ")
        }
    }
}
