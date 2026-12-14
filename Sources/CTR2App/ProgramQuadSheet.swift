import AppKit
import CTR2Core
import SwiftUI

/// Programs the Quad with the saved config's layout, in the order that keeps a way back:
/// back up (export) → review the changes → send (import) → check, or put the backup back.
struct ProgramQuadSheet: View {
    @Bindable var session: QuadSession
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "dial.medium").font(.system(size: 28)).foregroundStyle(.tint)
                VStack(alignment: .leading) {
                    Text("Program the Quad").font(.title2.bold())
                    Text(stepsLine).font(.callout).foregroundStyle(.secondary)
                }
            }
            Divider()
            content
                .frame(maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 0)
            Divider()
            buttons
        }
        .padding(24)
        .frame(width: 600, height: 560)
        .onDisappear { session.cancel() }
        .interactiveDismissDisabled(session.isBusy)
    }

    private var stepsLine: String {
        let names = ["1 Back up", "2 Check", "3 Send"]
        let current: Int
        switch session.step {
        case .start, .exporting: current = 0
        case .review: current = 1
        case .sending, .done, .failed: current = 2
        }
        return names.enumerated().map { $0.offset == current ? "[\($0.element)]" : $0.element }.joined(separator: "   ")
    }

    // MARK: - Each step

    @ViewBuilder private var content: some View {
        switch session.step {
        case .start: start
        case .exporting(let blocks): exporting(blocks)
        case .review: review
        case .sending(let done, let total, let restoring): sending(done, total, restoring)
        case .done(let said, let restored): finished(said, restored)
        case .failed(let why): failed(why)
        }
    }

    @ViewBuilder private var start: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("This writes your saved layout to the Quad: what each knob and press sends, the labels and the Dial types. Nothing else changes (your macros and other settings stay as they are).")
            if session.editor.hasChanges {
                Label {
                    HStack {
                        Text("You have unsaved changes. Only the saved config is sent.")
                        Button("Save Now") { session.editor.save() }
                    }
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
            }
            if !session.editor.problems.isEmpty || !session.editor.labelProblems.isEmpty {
                Label("The config has problems (see Controls). Fix them first.", systemImage: "exclamationmark.circle.fill")
                    .foregroundStyle(.red)
            }
            Text("First, a backup").font(.headline).padding(.top, 6)
            instructions([
                "Connect the Quad with its USB cable (Bluetooth alone isn't enough).",
                "Press Start Backup below.",
                "On the Quad, open Settings and choose Export (settings only is enough).",
            ])
            Text("The backup is kept in Application Support › CTR2 Bridge › Quad Backups. It holds your CW macros, so it stays on this Mac.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func exporting(_ blocks: Int) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if blocks == 0 {
                Label("Waiting for the Quad…", systemImage: "hourglass")
                Text("On the Quad, open Settings and choose Export. This waits for 3 minutes.")
                    .foregroundStyle(.secondary)
                ProgressView().progressViewStyle(.linear)
            } else {
                Label("Receiving the backup…", systemImage: "arrow.down.circle")
                ProgressView(value: Double(min(blocks, 65)), total: 65) {
                    Text("\(blocks) blocks")
                }
            }
        }
    }

    @ViewBuilder private var review: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let url = session.backupURL {
                Label("Backup saved as \(url.lastPathComponent)", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            }
            Toggle("Empty the presses this config doesn't use", isOn: $session.clearPresses)
            Text("So an old assignment can't send something the bridge doesn't handle. Knob turns are left alone.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Toggle("Rename the map on the Quad's screen", isOn: $session.renameMap)
                TextField("Name", text: $session.mapName)
                    .frame(width: 110)
                    .disabled(!session.renameMap)
            }
            Text("It shows \"\(session.currentMapName ?? "SmartSDR")\" now, the Quad's name for this layout. 8 characters at most.")
                .font(.caption).foregroundStyle(.secondary)

            if let why = session.reviewError {
                Label(why, systemImage: "exclamationmark.circle.fill").foregroundStyle(.red)
            } else if let r = session.result {
                if r.changes.isEmpty {
                    Label("The Quad already has this layout. Nothing to send.", systemImage: "checkmark.seal")
                } else {
                    Text("\(r.changes.count) change\(r.changes.count == 1 ? "" : "s") to send").font(.headline)
                    list(r.changes.map(Self.readable), symbol: "arrow.right.circle")
                }
                if !r.warnings.isEmpty {
                    Text("Still on the Quad, not used by the bridge").font(.headline)
                    list(r.warnings.map(Self.readable), symbol: "exclamationmark.triangle")
                }
            }
        }
    }

    private func sending(_ done: Int, _ total: Int, _ restoring: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if total == 0 {
                Label(restoring ? "Ready to put the backup back" : "Ready to send", systemImage: "hourglass")
                instructions(["On the Quad, open Settings and choose Import. This waits for 3 minutes."])
                ProgressView().progressViewStyle(.linear)
            } else {
                Label(restoring ? "Putting the backup back…" : "Sending…", systemImage: "arrow.up.circle")
                ProgressView(value: Double(done), total: Double(max(total, 1))) { Text("\(done) of \(total) blocks") }
            }
        }
    }

    private func finished(_ said: String, _ restored: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(restored ? "The Quad has its old settings back." : "Sent.", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green).font(.headline)
            if !said.isEmpty {
                Text("The Quad said:").foregroundStyle(.secondary)
                Text(said).font(.body.monospaced()).textSelection(.enabled)
                    .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
            }
            if !restored {
                Text("Check it: turn each knob and press each switch, and watch the Log page (or the radio). If anything is wrong, put the backup back.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func failed(_ why: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("That didn't work", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red).font(.headline)
            Text(why).textSelection(.enabled)
            if session.backup != nil {
                Text("Your backup is safe. If the Quad isn't right now, put it back.").foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Buttons

    @ViewBuilder private var buttons: some View {
        HStack {
            switch session.step {
            case .exporting, .sending:
                Spacer()
                Button("Cancel") { session.cancel() }
            case .start:
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Start Backup") { session.startBackup() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(session.config == nil || !session.editor.problems.isEmpty || !session.editor.labelProblems.isEmpty)
            case .review:
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if let url = session.backupURL {
                    Button("Show Backup") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                }
                Button("Send to the Quad") { session.send() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(session.result?.changes.isEmpty != false)
            case .done(_, let restored):
                if !restored, session.backup != nil {
                    Button("Put the Backup Back") { session.restoreBackup() }
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            case .failed:
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if session.backup != nil {
                    Button("Put the Backup Back") { session.restoreBackup() }
                }
                Button("Try Again") { session.startAgain() }.keyboardShortcut(.defaultAction)
            }
        }
    }

    // MARK: - Helpers

    private func instructions(_ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(lines.enumerated()), id: \.offset) { i, l in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(i + 1).").monospacedDigit().foregroundStyle(.secondary)
                    Text(l)
                }
            }
        }
    }

    private func list(_ lines: [String], symbol: String) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, l in
                    Label(l, systemImage: symbol).font(.callout)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: 150)
    }

    /// "knobA.short: 255 → 43" → "Knob A short press: 255 → 43".
    static func readable(_ line: String) -> String {
        var s = line
        for slot in QuadSlot.all where slot != .ring {
            s = s.replacingOccurrences(of: slot.description, with: slot.displayName)
        }
        if s.hasPrefix("ring") { s = "Gray ring" + s.dropFirst(4) }
        return s
    }
}
