import AppKit
import CTR2Core
import Foundation
import Observation

/// The configurator's draft: edits collect here (with undo) until Save writes them to the store, with a backup,
/// and restarts the bridge.
@MainActor @Observable
final class ConfigEditor {
    let model: BridgeModel
    var draft: Config
    /// The Quad's Button labels (newest file in Quad Backups), so new presses reuse or take free Buttons.
    private(set) var quadLabels: [Int: String]?
    private(set) var quadLabelsFile: URL?
    var error: String?

    init(model: BridgeModel) {
        self.model = model
        draft = model.config ?? .starter
        loadQuadLabels()
    }

    var hasChanges: Bool { draft != model.config }
    var problems: [ControlProblem] { draft.problems() }
    var labelProblems: [ControlProblem] { draft.labelProblems() }

    // MARK: - Editing

    /// Makes a change that Edit > Undo can take back.
    func change(_ undo: UndoManager?, _ name: String, _ edit: (inout Config) throws -> Void) {
        let before = draft
        var c = draft
        do { try edit(&c) } catch {
            self.error = error.localizedDescription
            return
        }
        guard c != before else { return }
        error = nil
        draft = c
        registerUndo(undo, back: before, name: name)
    }

    private func registerUndo(_ undo: UndoManager?, back to: Config, name: String) {
        guard let undo else { return }
        undo.registerUndo(withTarget: self) { editor in
            MainActor.assumeIsolated {
                let now = editor.draft
                editor.draft = to
                editor.registerUndo(undo, back: now, name: name)
            }
        }
        undo.setActionName(name)
    }

    func place(_ choice: ActionChoice, set: ConfigValue?, at slot: QuadSlot, undo: UndoManager?) {
        change(undo, "Change \(slot.displayName)") { c in
            let label = choice.defaultLabel(set: set)
            try c.place(choice.action, set: set, at: slot, label: label.isEmpty ? nil : label,
                        encoder: slot.isDial ? Config.defaultEncoder(for: choice.action) : nil, quadLabels: quadLabels)
            // A raw CI-V command needs its bytes; start with an empty one for the field to fill.
            if choice.action == .builtIn(.civ), let i = c.controls.firstIndex(where: { $0.quad?.contains(slot) == true }),
               c.controls[i].bytes == nil {
                c.controls[i].bytes = ""
            }
        }
    }

    func setRing(_ mode: QuadRingMode, undo: UndoManager?) {
        change(undo, "Change Gray ring") { $0.setRing(mode) }
    }

    func clear(_ slot: QuadSlot, undo: UndoManager?) {
        change(undo, "Clear \(slot.displayName)") { $0.clear(slot) }
    }

    /// Edits the control at `slot` in place (label, encoder, bytes...): its number stays.
    func edit(_ slot: QuadSlot, _ name: String, undo: UndoManager?, _ f: @escaping (inout ControlMapping) -> Void) {
        change(undo, name) { c in
            guard let i = c.controls.firstIndex(where: { $0.quad?.contains(slot) == true }) else { return }
            f(&c.controls[i])
        }
    }

    func index(at slot: QuadSlot) -> Int? {
        draft.controls.firstIndex { $0.quad?.contains(slot) == true }
    }

    // MARK: - Saving

    func save() {
        do {
            try model.save(draft)
            error = nil
        } catch {
            self.error = "Couldn't save: \(error.localizedDescription)"
        }
    }

    func revert(undo: UndoManager?) {
        guard let saved = model.config else { return }
        change(undo, "Revert") { $0 = saved }
    }

    func restore(_ backup: URL) {
        do {
            try model.restore(backup)
            if let c = model.config { draft = c }
            error = nil
        } catch {
            self.error = "Couldn't restore: \(error.localizedDescription)"
        }
    }

    // MARK: - The Quad's labels

    func loadQuadLabels() {
        let dir = model.store.quadBackupsURL
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]))?
            .filter { $0.pathExtension.lowercased() == "ctr2" } ?? []
        let newest = files.max { a, b in
            let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return da < db
        }
        guard let newest, let data = try? Data(contentsOf: newest), let s = try? QuadSettings(bytes: Array(data)) else {
            quadLabels = nil; quadLabelsFile = nil
            return
        }
        quadLabels = s.buttonLabels
        quadLabelsFile = newest
    }

    /// Copies a Quad export into Quad Backups (it holds CW macros, so it stays on this Mac) and reads its labels.
    func importQuadFile(_ url: URL) {
        do {
            let data = try Data(contentsOf: url)
            _ = try QuadSettings(bytes: Array(data))
            try FileManager.default.createDirectory(at: model.store.quadBackupsURL, withIntermediateDirectories: true)
            _ = try QuadProgrammer.saveBackup(Array(data), in: model.store.quadBackupsURL)
            loadQuadLabels()
            error = nil
        } catch {
            self.error = "Couldn't read \(url.lastPathComponent): \(error.localizedDescription)"
        }
    }
}
