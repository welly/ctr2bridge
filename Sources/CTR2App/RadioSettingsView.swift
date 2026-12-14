import AppKit
import CTR2Core
import SwiftUI

/// The radio link, tuning, modes, bands and safety settings.
struct RadioSettingsView: View {
    @Bindable var editor: ConfigEditor
    @Environment(\.undoManager) private var undo
    @State private var ports: [USBSerialPort] = []

    private var c: Config { editor.draft }

    var body: some View {
        Form {
            link
            tuning
            modes
            bands
            safety
        }
        .formStyle(.grouped)
        .navigationTitle("Radio")
        .toolbar { SaveButtons(editor: editor) }
        .onAppear { ports = USBSerialPort.all() }
    }

    private func set(_ name: String, _ f: @escaping (inout Config) -> Void) {
        editor.change(undo, name, f)
    }

    // MARK: Link

    @ViewBuilder private var link: some View {
        Section {
            Picker("Connection", selection: Binding(get: { c.link.type }, set: { t in set("Change connection") { $0.link.type = t } })) {
                Text("CI-V on USB").tag(LinkConfig.Kind.civSerial)
                Text("Hamlib rigctld").tag(LinkConfig.Kind.rigctld)
            }
            if c.link.type == .civSerial {
                HStack {
                    Picker("Port", selection: Binding(get: { c.link.port ?? "auto" }, set: { p in set("Change port") { $0.link.port = p } })) {
                        Text("Find the radio's USB (B) by itself").tag("auto")
                        ForEach(ports.filter { $0.path.hasPrefix("/dev/cu.") }, id: \.path) { p in
                            Text(portTitle(p)).tag(p.path)
                        }
                        if let p = c.link.port, p != "auto", !ports.contains(where: { $0.path == p }) {
                            Text("\(p) (not plugged in)").tag(p)
                        }
                    }
                    Button { ports = USBSerialPort.all() } label: { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(.borderless).help("Look for ports again")
                }
                if c.link.port == "auto" || c.link.port == nil {
                    Text(autoStatus).font(.caption).foregroundStyle(.secondary)
                    CommitField("Radio serial number", text: c.link.usbSerial ?? "", prompt: "only with several Icom radios") { v in
                        set("Change serial number") { $0.link.usbSerial = v.isEmpty ? nil : v }
                    }
                }
                CommitField("CI-V address (hex)", text: c.link.radioAddress ?? "B6", prompt: "B6") { v in
                    set("Change CI-V address") { $0.link.radioAddress = v.uppercased() }
                }
                if !isHexByte(c.link.radioAddress ?? "B6") {
                    Text("Two hex digits, as on the radio: MENU > SET > Connectors > CI-V > CI-V Address.").font(.caption).foregroundStyle(.red)
                }
                Picker("Baud", selection: Binding(get: { c.link.baud ?? 115200 }, set: { b in set("Change baud") { $0.link.baud = b } })) {
                    ForEach([4800, 9600, 19200, 38400, 57600, 115200], id: \.self) { Text("\($0)").tag($0) }
                }
                CommitField("Controller address (hex)", text: c.link.controllerAddress ?? "E0", prompt: "E0") { v in
                    set("Change controller address") { $0.link.controllerAddress = v.uppercased() }
                }
            } else {
                CommitField("Host", text: c.link.host ?? "127.0.0.1") { v in set("Change host") { $0.link.host = v } }
                CommitField("Port", text: "\(c.link.tcpPort ?? 4532)") { v in
                    if let n = Int(v) { set("Change port") { $0.link.tcpPort = n } }
                }
            }
            CommitField("MIDI source", text: c.midiSource ?? "", prompt: "all sources") { v in
                set("Change MIDI source") { $0.midiSource = v.isEmpty ? nil : v }
            }
        } header: {
            Text("Radio")
        } footer: {
            Text("Set the radio's USB (B) Function to CI-V. Never give USB SEND or USB Keying to USB (B) DTR/RTS.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func portTitle(_ p: USBSerialPort) -> String {
        var s = p.path.replacingOccurrences(of: "/dev/cu.", with: "")
        if let role = IcomPortFinder.role(of: p, in: ports) { s += " — \(role)" }
        else if let n = p.productName { s += " — \(n)" }
        return s
    }

    private var autoStatus: String {
        switch IcomPortFinder.usbB(in: ports, serial: c.link.usbSerial) {
        case .success(let f): return "Found: \(f.radio), USB (B) is \(f.path)."
        case .failure(let why): return "\(why)"
        }
    }

    private func isHexByte(_ s: String) -> Bool {
        s.count == 2 && UInt8(s, radix: 16) != nil
    }

    // MARK: Tuning

    @ViewBuilder private var tuning: some View {
        Section("Tuning") {
            CommitField("Tuning steps (Hz)", text: (c.tuningSteps ?? [10, 50, 100, 500, 1000]).map(String.init).joined(separator: ", ")) { v in
                let steps = v.split(whereSeparator: { $0 == "," || $0 == " " }).compactMap { Int($0) }.filter { $0 > 0 }
                if !steps.isEmpty { set("Change tuning steps") { $0.tuningSteps = steps.sorted() } }
            }
            Text("Smallest first. Step up and Step down move through them; the first is used at start-up.")
                .font(.caption).foregroundStyle(.secondary)
            Toggle("Snap to the step while tuning", isOn: Binding(get: { c.snapToStep ?? true }, set: { v in set("Change snap") { $0.snapToStep = v } }))
            Stepper("Level change per click: \(c.levelStep ?? 3)", value: Binding(get: { c.levelStep ?? 3 }, set: { v in set("Change level step") { $0.levelStep = v } }), in: 1...32)
            Stepper("RIT/XIT change per click: \(c.ritStep ?? 10) Hz", value: Binding(get: { c.ritStep ?? 10 }, set: { v in set("Change RIT step") { $0.ritStep = v } }), in: 1...1000)
        }
    }

    // MARK: Modes

    @ViewBuilder private var modes: some View {
        Section {
            let on = c.modes ?? [.USB, .LSB, .CW, .AM, .FM]
            ForEach(RadioMode.allCases, id: \.self) { m in
                Toggle(m.rawValue, isOn: Binding(get: { on.contains(m) }, set: { v in
                    set("Change modes") { cfg in
                        // Keep the order Next mode steps through; a new mode goes last.
                        var list = cfg.modes ?? on
                        if v { if !list.contains(m) { list.append(m) } } else { list.removeAll { $0 == m } }
                        cfg.modes = list
                    }
                }))
            }
        } header: {
            Text("Modes for Next mode")
        } footer: {
            Text("In this order: \((c.modes ?? []).map(\.rawValue).joined(separator: " > ")). A mode switched on goes last.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: Bands

    @ViewBuilder private var bands: some View {
        Section {
            let list = c.bands ?? []
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 6) {
                GridRow {
                    Text("Band"); Text("From kHz"); Text("To kHz"); Text("First tune to kHz"); Text("")
                }
                .font(.caption).foregroundStyle(.secondary)
                ForEach(Array(list.enumerated()), id: \.offset) { i, b in
                    GridRow {
                        CommitField("", text: b.name) { v in set("Change band") { $0.bands?[i].name = v } }.frame(width: 70)
                        khzField(b.low) { v in set("Change band") { $0.bands?[i].low = v } }
                        khzField(b.high) { v in set("Change band") { $0.bands?[i].high = v } }
                        khzField(b.start) { v in set("Change band") { $0.bands?[i].start = v } }
                        Button { set("Remove band") { $0.bands?.remove(at: i) } } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless).help("Remove \(b.name)")
                    }
                    if b.start < b.low || b.start > b.high || b.low >= b.high {
                        GridRow {
                            Text("\(b.name): the first frequency must be inside the band.").font(.caption).foregroundStyle(.red)
                                .gridCellColumns(5)
                        }
                    }
                }
            }
            .labelsHidden()
            HStack {
                Button("Add Band") {
                    set("Add band") { $0.bands = ($0.bands ?? []) + [Band(name: "New", low: 7_000_000, high: 7_200_000, start: 7_030_000)] }
                }
                Button("Use the Standard HF Bands") { set("Standard bands") { $0.bands = Band.amateurHF } }
            }
        } header: {
            Text("Bands for Band up and Band down")
        } footer: {
            Text("Each band remembers its last frequency and mode; the first time, it starts at the frequency given.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func khzField(_ hz: Int, _ commit: @escaping (Int) -> Void) -> some View {
        CommitField("", text: Self.khz(hz)) { v in
            if let d = Double(v.replacingOccurrences(of: ",", with: "")) { commit(Int((d * 1000).rounded())) }
        }
        .frame(width: 100)
        .monospacedDigit()
    }

    static func khz(_ hz: Int) -> String {
        hz % 1000 == 0 ? "\(hz / 1000)" : String(format: "%.1f", Double(hz) / 1000)
    }

    // MARK: Safety

    @ViewBuilder private var safety: some View {
        Section {
            let t = Int(c.pttTimeoutSeconds ?? 180)
            Stepper("PTT timeout: \(t == 0 ? "off" : "\(t) s")",
                    value: Binding(get: { t }, set: { v in set("Change PTT timeout") { $0.pttTimeoutSeconds = Double(v) } }),
                    in: 0...600, step: 10)
            if t == 0 {
                Text("Without a timeout a stuck PTT keeps transmitting. Not advised.").font(.caption).foregroundStyle(.red)
            }
            let p = c.pollSeconds ?? 1
            Stepper("Ask the radio every \(p == 0 ? "– (off)" : String(format: "%g s", p))",
                    value: Binding(get: { p }, set: { v in set("Change polling") { $0.pollSeconds = v } }),
                    in: 0...10, step: 0.5)
        } header: {
            Text("Safety and polling")
        } footer: {
            Text("The bridge also unkeys when the Quad is unplugged, and on quit if it keyed the radio.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// Earlier configs, newest first. Restoring backs up the current one first.
struct HistoryView: View {
    @Bindable var editor: ConfigEditor
    @State private var confirm: URL?

    var body: some View {
        let backups = editor.model.store.backups()
        List {
            Section {
                if backups.isEmpty {
                    Text("No backups yet. Each save keeps the config it replaces here (the newest 50).")
                        .foregroundStyle(.secondary)
                }
                ForEach(backups, id: \.self) { url in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(Self.when(url))
                            Text(summary(url)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                        Button("Restore…") { confirm = url }
                    }
                }
            } header: {
                Text("Saved configs")
            } footer: {
                Text("Restoring keeps a backup of the current config, so it can be undone from here too.")
            }
        }
        .navigationTitle("History")
        .confirmationDialog("Restore the config from \(confirm.map(Self.when) ?? "")?", isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } })) {
            Button("Restore") { if let u = confirm { editor.restore(u) }; confirm = nil }
            Button("Cancel", role: .cancel) { confirm = nil }
        } message: {
            Text(editor.hasChanges ? "Your unsaved changes will be lost. The bridge restarts with the restored config."
                                   : "The bridge restarts with the restored config.")
        }
    }

    private func summary(_ url: URL) -> String {
        guard let data = try? Data(contentsOf: url), let c = try? JSONDecoder().decode(Config.self, from: data) else {
            return "Can't be read"
        }
        let placed = c.controls.filter { $0.quad != nil }.count
        return "\(c.controls.count) controls, \(placed) on the Quad"
    }

    /// "2026-12-14 2003Z" from "config-2026-12-14T200312.345Z.json", else the file's date.
    static func when(_ url: URL) -> String {
        let name = url.deletingPathExtension().lastPathComponent
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd'T'HHmmss.SSS'Z'"
        let stamp = name.dropFirst("config-".count).prefix(22)
        let date = f.date(from: String(stamp))
            ?? (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
        guard let date else { return name }
        f.dateFormat = "yyyy-MM-dd HHmm'Z'"
        return f.string(from: date)
    }
}
