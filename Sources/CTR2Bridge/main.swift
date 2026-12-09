import Foundation
import CTR2Core

let usage = """
ctr2bridge: use a Lynovation CTR2 controller (CTR2-Dial MIDI mode) with an Icom radio over CI-V

  ctr2bridge monitor [source-filter]   Show every MIDI message the controller sends (use this to fill in the config)
  ctr2bridge ports                      List serial ports (find your CI-V cable)
  ctr2bridge run <config.json> [-v]     Run the bridge. -v also prints raw CI-V traffic
  ctr2bridge actions                    List every action a control can use (Markdown)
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
    let bridge: Bridge
    do {
        bridge = try Bridge(config: try Config.load(path: configPath))
    } catch let error as DecodingError {
        Log.error("Could not read \(configPath): \(error)"); exit(1)
    } catch {
        Log.error("\(configPath): \(error.localizedDescription)"); exit(1)
    }
    do {
        try bridge.start()
    } catch {
        Log.error(error.localizedDescription); exit(1)
    }
    onQuit { bridge.shutdown() }
    Log.info("Running. \(bridge.controlCount) controls mapped. Ctrl-C to quit.")
    withExtendedLifetime(bridge) { dispatchMain() }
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
case "actions":
    print(ActionReference.markdown(), terminator: "")
case "run" where args.count > 1:
    run(configPath: args[1])
default:
    print(usage)
    exit(args.isEmpty ? 0 : 1)
}
