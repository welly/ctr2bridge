import AppKit
import CTR2Core
import SwiftUI

@main
struct CTR2App: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model: BridgeModel
    @State private var editor: ConfigEditor
    @State private var login = LaunchAtLogin()

    init() {
        let m = BridgeModel()
        let e = ConfigEditor(model: m)
        _model = State(initialValue: m)
        _editor = State(initialValue: e)
        AppDelegate.model = m
        AppDelegate.editor = e
    }

    var body: some Scene {
        Window("CTR2 Bridge", id: MainWindow.id) {
            MainWindow(model: model, editor: editor)
        }
        .defaultSize(width: 1100, height: 720)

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
    @MainActor static var editor: ConfigEditor?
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
        let reply: NSApplication.TerminateReply = MainActor.assumeIsolated {
            guard let editor = Self.editor, editor.hasChanges else { return .terminateNow }
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "Save your changes to the config?"
            alert.informativeText = "If you don't save, the bridge keeps the config it has now."
            alert.addButton(withTitle: "Save")
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Don't Save")
            switch alert.runModal() {
            case .alertFirstButtonReturn:
                editor.save()
                return editor.hasChanges ? .terminateCancel : .terminateNow
            case .alertSecondButtonReturn: return .terminateCancel
            default: return .terminateNow
            }
        }
        if reply == .terminateNow { AppTerminating.flag = true }
        return reply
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
