import AppKit
import CTR2Core
import SwiftUI

@main
struct CTR2App: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model: BridgeModel
    @State private var login = LaunchAtLogin()

    init() {
        let m = BridgeModel()
        _model = State(initialValue: m)
        AppDelegate.model = m
    }

    var body: some Scene {
        Window("CTR2 Bridge", id: MainWindow.id) {
            MainWindow(model: model)
        }
        .defaultSize(width: 900, height: 640)

        MenuBarExtra {
            MenuContent(model: model, login: login)
        } label: {
            Image(systemName: menuBarSymbol)
        }
    }

    private var menuBarSymbol: String {
        if model.transmitting { return "dial.high.fill" }
        return model.radioLine.1 == .good ? "dial.medium.fill" : "dial.medium"
    }
}

/// Quits cleanly, and keeps the window closed at launch if it was closed when the app last quit
/// (so starting at login stays in the menu bar).
final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor static var model: BridgeModel?
    /// The window was closed when the app last quit: SwiftUI still opens it at launch, so it closes itself once.
    @MainActor static var launchHidden = UserDefaults.standard.object(forKey: MainWindow.wasOpenKey) as? Bool == false

    /// Opening the app again (Finder, Spotlight, the Dock) brings its window back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows, let w = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix(MainWindow.id) == true }) {
            NSApp.setActivationPolicy(.regular)
            w.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        AppTerminating.flag = true
        return .terminateNow
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { Self.model?.shutdown() }
    }
}

struct MenuContent: View {
    let model: BridgeModel
    let login: LaunchAtLogin
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if model.transmitting { Text("● TRANSMITTING") }
        Text(model.radioLine.0)
        Text(model.quadLine.0)
        if let step = model.status.radio?.stepHz, model.radioLine.1 == .good {
            Text("Step: \(BridgeModel.step(step))")
        }
        Divider()
        Toggle("Bridge On", isOn: Binding(get: { model.bridgeEnabled }, set: { model.bridgeEnabled = $0 }))
        Button("Open CTR2 Bridge…") {
            openWindow(id: MainWindow.id)
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
        }
        .keyboardShortcut("o")
        Toggle("Start at Login", isOn: Binding(get: { login.isEnabled }, set: { login.setEnabled($0) }))
        if login.needsApproval {
            Button("Allow in Login Items Settings…") { SMAppServiceSettings.open() }
        }
        Divider()
        Button("Quit CTR2 Bridge") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}

import ServiceManagement
enum SMAppServiceSettings {
    static func open() { SMAppService.openSystemSettingsLoginItems() }
}
