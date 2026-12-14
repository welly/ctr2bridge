import AppKit
import CTR2Core
import SwiftUI

/// The app's one window. While it's open the app is in the Dock; closing it leaves the menu-bar item.
struct MainWindow: View {
    static let id = "main"
    static let wasOpenKey = "mainWindowWasOpen"

    let model: BridgeModel
    let editor: ConfigEditor

    enum Tab: String, CaseIterable, Identifiable {
        case status = "Status", controls = "Controls", radio = "Radio", history = "History", log = "Log"
        var id: String { rawValue }
        var symbol: String {
            switch self {
            case .status: return "dial.medium"
            case .controls: return "slider.horizontal.3"
            case .radio: return "antenna.radiowaves.left.and.right"
            case .history: return "clock.arrow.circlepath"
            case .log: return "text.alignleft"
            }
        }
    }

    @State private var tab: Tab = .status

    var body: some View {
        NavigationSplitView {
            List(Tab.allCases, selection: $tab) { t in
                Label(t.rawValue, systemImage: t.symbol).tag(t)
            }
            .navigationSplitViewColumnWidth(min: 160, ideal: 180)
        } detail: {
            switch tab {
            case .status: StatusView(model: model)
            case .controls: ControlsView(model: model, editor: editor)
            case .radio: RadioSettingsView(editor: editor)
            case .history: HistoryView(editor: editor)
            case .log: LogView(model: model)
            }
        }
        .frame(minWidth: 940, minHeight: 600)
        .background(WindowFinder { window in
            if AppDelegate.launchHidden {
                AppDelegate.launchHidden = false
                window.close()
            }
        })
        .onAppear {
            guard !AppDelegate.launchHidden else { return }
            UserDefaults.standard.set(true, forKey: Self.wasOpenKey)
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
        }
        .onDisappear {
            // Closed by the user (not by quitting): stay in the menu bar only.
            if !NSApp.isTerminating {
                UserDefaults.standard.set(false, forKey: Self.wasOpenKey)
                NSApp.setActivationPolicy(.accessory)
            }
        }
    }
}

/// Hands over the NSWindow a view is in, as soon as it has one.
struct WindowFinder: NSViewRepresentable {
    let found: (NSWindow) -> Void
    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        DispatchQueue.main.async { if let w = v.window { found(w) } }
        return v
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

private extension NSApplication {
    /// Set while the app is quitting, so closing the window then doesn't count as the user closing it.
    var isTerminating: Bool { AppTerminating.flag }
}

enum AppTerminating {
    nonisolated(unsafe) static var flag = false
}

struct StatusLight: View {
    let light: BridgeModel.Light
    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 10, height: 10)
    }
    private var color: Color {
        switch light {
        case .good: return .green
        case .waiting: return .orange
        case .bad: return .red
        case .off: return .secondary
        }
    }
}

enum Beta {
    static let issues = URL(string: "https://github.com/welly/ctr2bridge/issues")!
    static var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "–" }
}

struct StatusView: View {
    let model: BridgeModel
    @AppStorage(StepDisplay.enabledKey) private var showStep = true

    var body: some View {
        Form {
            if let first = model.firstLaunch, first != .alreadyThere {
                Section {
                    switch first {
                    case .imported(let from):
                        Text("Your config was copied from \(from). That file is untouched; the app now keeps its own copy, with a backup of every change.")
                    case .startedFresh:
                        Text("""
                            The bridge is switched off until you're ready:
                            1. Set the radio's USB (B) Function to CI-V, and make sure USB SEND and USB Keying don't use USB (B). Otherwise switching the bridge on could key the transmitter.
                            2. On Controls, look over the starting layout (VFO, volume, RIT, XIT and PTT), press Save if you change it, then use Program Quad. If the Quad and the app don't match, the first turn of a knob can send the volume to full.
                            3. On Radio, check the bands: they follow the UK band plan.
                            4. Turn the volume down, then switch the bridge on below. Try PTT into a dummy load first.
                            """)
                    case .alreadyThere:
                        EmptyView()
                    }
                }
            }
            Section {
                Toggle("Bridge on", isOn: Binding(get: { model.bridgeEnabled }, set: { model.bridgeEnabled = $0 }))
                Toggle("Show the tuning step on screen when it changes", isOn: $showStep)
                row(model.radioLine)
                row(model.quadLine)
                if model.transmitting {
                    Label("Transmitting", systemImage: "antenna.radiowaves.left.and.right")
                        .foregroundStyle(.red)
                }
            }
            if let r = model.status.radio, model.radioLine.1 == .good {
                Section("Radio") {
                    LabeledContent("Frequency", value: r.frequency.map(BridgeModel.frequency) ?? "–")
                    LabeledContent("Mode", value: r.mode?.rawValue ?? "–")
                    LabeledContent("Tuning step", value: BridgeModel.step(r.stepHz))
                    LabeledContent("Port", value: r.radioPort.map(BridgeModel.short) ?? "–")
                }
            }
            Section("Files") {
                LabeledContent("Config") {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([model.store.configURL]) }
                }
                LabeledContent("Backups", value: "\(model.store.backups().count)")
                LabeledContent("Log") {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([model.logFileURL]) }
                }
            }
            Section("Beta") {
                LabeledContent("Version \(Beta.version)") {
                    Link("Report a Problem…", destination: Beta.issues)
                }
                Text("CTR2 Bridge is still being tested. Please say what you did, which Quad firmware you have, and attach the log. Don't attach Quad backups: they hold your CW macros.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Status")
    }

    private func row(_ line: (String, BridgeModel.Light)) -> some View {
        HStack(spacing: 8) {
            StatusLight(light: line.1)
            Text(line.0)
        }
    }
}

struct LogView: View {
    let model: BridgeModel

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(Array(model.log.enumerated()), id: \.offset) { i, line in
                        Text(line)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id(i)
                    }
                }
                .padding(8)
            }
            .onChange(of: model.log.count) { _, n in
                if n > 0 { proxy.scrollTo(n - 1, anchor: .bottom) }
            }
        }
        .toolbar {
            Toggle("Show raw CI-V", isOn: Binding(get: { model.verboseLog }, set: { model.verboseLog = $0 }))
            Button("Show Log File") { NSWorkspace.shared.activateFileViewerSelecting([model.logFileURL]) }
        }
        .navigationTitle("Log")
    }
}
