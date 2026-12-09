import Foundation

let usage = """
ctr2bridge: use a Lynovation CTR2 controller (CTR2-Dial MIDI mode) with an Icom radio over CI-V

  ctr2bridge monitor [source-filter]   Show every MIDI message the controller sends (use this to fill in the config)
  ctr2bridge ports                      List serial ports (find your CI-V cable)
  ctr2bridge run <config.json> [-v]     Run the bridge. -v also prints raw CI-V traffic
"""

var signalSources: [DispatchSourceSignal] = []

func onQuit(_ action: @escaping () -> Void) {
    for sig in [SIGINT, SIGTERM, SIGHUP] {
        signal(sig, SIG_IGN)
        let s = DispatchSource.makeSignalSource(signal: sig, queue: .main)
        s.setEventHandler {
            action()
            exit(0)
        }
        s.resume()
        signalSources.append(s)
    }
}

/// Guesses a CTR2 Dial type from the values a control sends.
///
/// Checking only which values occur misreads sliders: a slider sweeping past 63 and 65 looks like WheelA.
/// The order matters too. WheelA repeats the same value (65, 65, 65) while turning and never sends 64,
/// whereas a slider steps through neighbouring values (65, 66, 67) and passes through 64.
struct EncoderHistory {
    private(set) var count = 0
    private var values = Set<Int>()
    private var repeats = 0
    private var last: Int?

    mutating func add(_ v: Int) {
        if v == last { repeats += 1 }
        last = v
        values.insert(v)
        count += 1
    }

    var guess: String? {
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

func monitor(filter: String?) {
    // Remember what each control has sent so we can guess its Dial type.
    var history: [String: EncoderHistory] = [:]
    let input = MIDIInput(sourceFilter: filter) { ev in
        let type = ev.kind == .cc ? "cc" : "note"
        let key = "\(type)-\(ev.channel)-\(ev.number)"
        let what: String
        switch ev.kind {
        case .cc: what = "CC   ch\(ev.channel)  #\(ev.number)  value \(ev.value)"
        case .noteOn: what = "NOTE ch\(ev.channel)  #\(ev.number)  ON  (vel \(ev.value))"
        case .noteOff: what = "NOTE ch\(ev.channel)  #\(ev.number)  off"
        }
        var hint = ""
        if ev.kind == .cc {
            history[key, default: EncoderHistory()].add(ev.value)
            if let guess = history[key]!.guess { hint = "   encoder looks like: \(guess)" }
        }
        Log.info("[\(ev.source)] \(what)   ->  \"midi\": {\"type\": \"\(type)\", \"channel\": \(ev.channel), \"number\": \(ev.number)}\(hint)")
    }
    do {
        try input.start()
        Log.info("Monitoring MIDI. Turn each knob both ways and press each button/switch. Ctrl-C to stop.")
    } catch {
        Log.error(error.localizedDescription); exit(1)
    }
    withExtendedLifetime(input) { dispatchMain() }
}

func listPorts() {
    let items = (try? FileManager.default.contentsOfDirectory(atPath: "/dev")) ?? []
    let ports = items.filter { $0.hasPrefix("cu.") }.sorted()
    if ports.isEmpty { print("No serial ports found.") }
    for p in ports { print("/dev/\(p)") }
    print("\nThe IC-7300 MK2 shows up as two usbmodem ports (USB A and USB B). Unplug the radio and run this again to see which pair disappears.")
}

func run(configPath: String) {
    let cfg: Config
    do { cfg = try Config.load(path: configPath) } catch {
        Log.error("Could not read \(configPath): \(error)"); exit(1)
    }

    let link: RadioLink
    switch cfg.link.type {
    case .civSerial:
        guard let port = cfg.link.port else { Log.error("link.port is required for civ-serial"); exit(1) }
        link = CIVSerialLink(port: port,
                             baud: cfg.link.baud ?? 115200,
                             radioAddress: parseHexByte(cfg.link.radioAddress, default: 0xB6),
                             controllerAddress: parseHexByte(cfg.link.controllerAddress, default: 0xE0))
    case .rigctld:
        link = RigctldLink(host: cfg.link.host ?? "127.0.0.1", port: cfg.link.tcpPort ?? 4532)
    }

    let engine = Engine(config: cfg, link: link)
    let input = MIDIInput(sourceFilter: cfg.midiSource) { engine.handle($0) }
    input.onSetupChanged = { engine.midiSetupChanged() }

    do {
        try engine.start()
        try input.start()
    } catch {
        Log.error(error.localizedDescription); exit(1)
    }
    onQuit { engine.shutdown() }
    Log.info("Running. \(cfg.controls.count) controls mapped. Ctrl-C to quit.")
    withExtendedLifetime((engine, input, link)) { dispatchMain() }
}

var args = Array(CommandLine.arguments.dropFirst())
if let i = args.firstIndex(where: { $0 == "-v" || $0 == "--verbose" }) {
    Log.verbose = true
    args.remove(at: i)
}

switch args.first {
case "monitor":
    monitor(filter: args.count > 1 ? args[1] : nil)
case "ports":
    listPorts()
case "run" where args.count > 1:
    run(configPath: args[1])
default:
    print(usage)
    exit(args.isEmpty ? 0 : 1)
}
