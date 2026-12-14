import AppKit
import SwiftUI

/// Shows the tuning step over other windows for a moment when it's picked, like the volume display:
/// MIDI mode is one-way, so the Quad's own screen can't show it.
@MainActor
final class StepDisplay {
    static let enabledKey = "showStepOnScreen"
    static var enabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }

    private var panel: NSPanel?
    private var hide: Task<Void, Never>?

    func show(step: Int, of steps: [Int]) {
        guard Self.enabled else { return }
        let p = panel ?? makePanel()
        panel = p
        let host = NSHostingView(rootView: StepBadge(step: step, steps: steps))
        host.setFrameSize(host.fittingSize)
        p.contentView = host
        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let area = screen.visibleFrame, size = host.fittingSize
            p.setFrame(NSRect(x: area.midX - size.width / 2, y: area.minY + 80, width: size.width, height: size.height), display: true)
        }
        p.alphaValue = 1
        p.orderFrontRegardless()
        hide?.cancel()
        hide = Task { [weak p] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            p?.orderOut(nil)
        }
    }

    private func makePanel() -> NSPanel {
        // Never takes the keyboard or the mouse from the app being used.
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.title = "Tuning step"
        p.level = .statusBar
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.ignoresMouseEvents = true
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        return p
    }
}

/// The step in large figures, with all the steps below it and this one picked out.
private struct StepBadge: View {
    let step: Int
    let steps: [Int]

    var body: some View {
        VStack(spacing: 10) {
            Text("Tuning step").font(.callout).foregroundStyle(.secondary)
            Text(BridgeModel.step(step)).font(.system(size: 44, weight: .semibold, design: .rounded)).monospacedDigit()
            HStack(spacing: 6) {
                ForEach(steps, id: \.self) { s in
                    Text(BridgeModel.step(s))
                        .font(.caption)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(s == step ? Color.accentColor : .clear, in: Capsule())
                        .foregroundStyle(s == step ? Color.white : Color.secondary)
                }
            }
        }
        .fixedSize()
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
    }
}
