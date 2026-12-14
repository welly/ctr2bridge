import Foundation
import CTR2Core

let usage = """
ctr2bridge: use a Lynovation CTR2 controller (CTR2-Dial MIDI mode) with an Icom radio over CI-V

  ctr2bridge monitor [source-filter]   Show every MIDI message the controller sends (use this to fill in the config)
  ctr2bridge ports                      List serial ports (find your CI-V cable)
  ctr2bridge run <config.json> [-v]     Run the bridge. -v also prints raw CI-V traffic. If the radio is off
                                        or its cable is out, it waits, and reconnects when the radio is back
  ctr2bridge check <config.json>        Check a config the way run does, without touching the radio or MIDI
  ctr2bridge actions                    List every action a control can use (Markdown)

  ctr2bridge quad export <port> <file.ctr2>
        Save the Quad's settings. <port> is the Quad's own serial port (e.g. /dev/cu.usbmodem14301), not the
        radio's. Start this first, then choose export on the Quad's Settings page.
  ctr2bridge quad import <port> <file.ctr2>
        Send a settings file to the Quad (replaces its settings; keep an export to go back to).
        Start this first, then go to the Quad's Settings page and choose import.
  ctr2bridge quad write <config.json> <base.ctr2> <out.ctr2> [--clear-presses]
        Write the config's Quad layout (each control's "quad", "label" and encoder) into a copy of an export.
        --clear-presses also empties every knob and switch press the config doesn't place.
        Nothing is sent to the Quad.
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
    let ports = USBSerialPort.all()
    if ports.isEmpty { print("No serial ports found."); return }
    for p in ports {
        var what: [String] = []
        if let name = p.productName { what.append(name) }
        if let role = IcomPortFinder.role(of: p, in: ports) { what.append(role) }
        if let serial = p.serialNumber, serial != p.productName { what.append("serial \"\(serial)\"") }
        print(what.isEmpty ? p.path : "\(p.path)   \(what.joined(separator: ", "))")
    }
    switch IcomPortFinder.usbB(in: ports) {
    case .success(let found):
        print("\nWith \"port\": \"auto\" the bridge uses \(found.path) (USB (B) of \(found.radio)).")
    case .failure(let why):
        print("\nWith \"port\": \"auto\" the bridge would wait: \(why).")
    }
}

func check(configPath: String) {
    do {
        let bridge = try Bridge(config: try Config.load(path: configPath))
        try bridge.check()
        Log.info("\(configPath): OK, \(bridge.controlCount) controls")
    } catch let error as DecodingError {
        Log.error("Could not read \(configPath): \(error)"); exit(1)
    } catch {
        Log.error("\(configPath): \(error.localizedDescription)"); exit(1)
    }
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

func quadExport(port: String, file: String) {
    let path = (file as NSString).expandingTildeInPath
    if FileManager.default.fileExists(atPath: path) {
        Log.error("\(file) already exists. Choose another name so an earlier export isn't lost."); exit(1)
    }
    do {
        let quad = try QuadSerialPort(path: port)
        Log.info("Listening on \(port) for 3 minutes. Now choose export on the Quad's Settings page (settings only is enough).")
        var shown = 0
        let data = try XModem.receive(on: quad) { blocks in
            if blocks - shown >= 10 { shown = blocks; Log.info("\(blocks) blocks…") }
        }
        let settings = try QuadSettings(bytes: data)
        try Data(data).write(to: URL(fileURLWithPath: path))
        Log.info("Saved \(data.count) bytes to \(file) (firmware \(settings.version ?? "?"), map \(settings.activeMap) active).")
        if settings.version != "v3.00.00" {
            Log.info("Note: this was decoded for firmware v3.00.00; check the file before writing to it.")
        }
    } catch {
        Log.error(error.localizedDescription); exit(1)
    }
}

/// The Quad's screen text from raw terminal bytes: escape sequences and control characters removed.
func screenText(_ bytes: [UInt8]) -> String {
    let s = String(decoding: bytes, as: UTF8.self)
        .replacingOccurrences(of: "\u{1B}\\[[0-9;?]*[A-Za-z]", with: "\n", options: .regularExpression)
    return s.components(separatedBy: .newlines)
        .map { $0.filter { $0.isASCII && !$0.isNewline && ($0.asciiValue! >= 0x20) }.trimmingCharacters(in: .whitespaces) }
        .filter { !$0.isEmpty && !$0.allSatisfy { $0 == "=" } }
        .joined(separator: "\n")
}

func quadImport(port: String, file: String) {
    let path = (file as NSString).expandingTildeInPath
    var heard: [UInt8] = []
    do {
        let data = Array(try Data(contentsOf: URL(fileURLWithPath: path)))
        guard data.count < 64 * 1024 else { Log.error("\(file) is too big for a settings file."); exit(1) }
        let settings = try QuadSettings(bytes: data)
        guard settings.version == "v3.00.00" else {
            Log.error("\(file) is for firmware \(settings.version ?? "?"); this was only worked out for v3.00.00."); exit(1)
        }
        let quad = try QuadSerialPort(path: port)
        Log.info("Ready to send \(file) (\(data.count) bytes, map \(settings.activeMap) active). Waiting up to 3 minutes:")
        Log.info("now go to the Quad's Settings page and choose import.")
        try XModem.send(data, on: quad, startTimeout: 180, heard: { heard += $0 }) { done, total in
            if done == 1 { Log.info("The Quad asked for the file. Sending \(total) blocks…") }
            else if done == total || done % 10 == 0 { Log.info("\(done)/\(total)") }
        }
        Log.info("Sent. The Quad acknowledged the whole file.")
        var after: [UInt8] = []
        let end = Date().addingTimeInterval(3)
        while end.timeIntervalSinceNow > 0 { after += (try? quad.read(max: 4096, timeout: 0.3)) ?? [] }
        let text = screenText(after)
        if !text.isEmpty { Log.info("The Quad says:\n\(text)") }
        Log.info("Check the Quad's layout, then run `ctr2bridge monitor` to see what each control sends.")
    } catch {
        Log.error(error.localizedDescription)
        let text = screenText(heard)
        if !text.isEmpty { Log.info("While waiting, the Quad sent:\n\(text.split(separator: "\n").suffix(12).joined(separator: "\n"))") }
        else if case XModemError.noReceiver = error { Log.info("The Quad sent nothing at all while waiting.") }
        Log.info("Nothing was changed on the Quad unless it says otherwise.")
        exit(1)
    }
}

func quadWrite(configPath: String, base: String, out: String, clearPresses: Bool) {
    let outPath = (out as NSString).expandingTildeInPath
    let basePath = (base as NSString).expandingTildeInPath
    if outPath == basePath || FileManager.default.fileExists(atPath: outPath) {
        Log.error("\(out) already exists. Write to a new file so the export stays as your backup."); exit(1)
    }
    do {
        let config = try Config.load(path: configPath)
        let settings = try QuadSettings(bytes: Array(try Data(contentsOf: URL(fileURLWithPath: basePath))))
        let result = try settings.applying(config, clearUnusedPresses: clearPresses)
        if result.changes.isEmpty { print("No changes: the export already matches the config.") }
        else {
            print("Changes (map \(settings.activeMap)):")
            for c in result.changes { print("  \(c)") }
        }
        if !result.warnings.isEmpty {
            print("\nStill set on the Quad but not handled by the config:")
            for w in result.warnings { print("  \(w)") }
        }
        try Data(result.settings.bytes).write(to: URL(fileURLWithPath: outPath))
        print("\nWrote \(out). Nothing has been sent to the Quad.")
    } catch let error as DecodingError {
        Log.error("Could not read \(configPath): \(error)"); exit(1)
    } catch {
        Log.error(error.localizedDescription); exit(1)
    }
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
case "quad" where args.count == 4 && args[1] == "export":
    quadExport(port: args[2], file: args[3])
case "quad" where args.count == 4 && args[1] == "import":
    quadImport(port: args[2], file: args[3])
case "quad" where args.count >= 5 && args[1] == "write":
    let options = Array(args[5...])
    guard options.allSatisfy({ $0 == "--clear-presses" }) else { print(usage); exit(1) }
    quadWrite(configPath: args[2], base: args[3], out: args[4], clearPresses: options.contains("--clear-presses"))
case "check" where args.count == 2:
    check(configPath: args[1])
case "run" where args.count > 1:
    run(configPath: args[1])
default:
    print(usage)
    exit(args.isEmpty ? 0 : 1)
}
