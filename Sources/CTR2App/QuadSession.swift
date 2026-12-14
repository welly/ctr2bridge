import CTR2Core
import Foundation
import Observation

/// One run of the Program Quad sheet: back up the Quad, show what will change, send it, and put the backup back if
/// anything goes wrong. The radio and the Quad's MIDI aren't touched: this uses the Quad's own serial port.
@MainActor @Observable
final class QuadSession: Identifiable {
    enum Step: Equatable {
        /// Before anything: options, and what to do on the Quad.
        case start
        /// Waiting for (or receiving) the Quad's export.
        case exporting(blocks: Int)
        /// The backup is safe; here is what will change.
        case review
        /// Waiting for the Quad to start the import, then sending.
        case sending(done: Int, total: Int, restoring: Bool)
        /// Finished: what the Quad said.
        case done(quadSaid: String, restored: Bool)
        case failed(String)
    }

    let editor: ConfigEditor
    private(set) var step: Step = .start

    /// Empty presses the config doesn't place, so old assignments can't send notes nothing handles.
    var clearPresses = true { didSet { recompute() } }
    var renameMap = false { didSet { recompute() } }
    var mapName = "IC-7300" { didSet { if renameMap { recompute() } } }

    private(set) var backupURL: URL?
    private(set) var backup: [UInt8]?
    private(set) var currentMapName: String?
    private(set) var result: QuadLayoutResult?
    private(set) var reviewError: String?
    private var port: QuadSerialPort?

    init(editor: ConfigEditor) { self.editor = editor }

    /// The saved config: what the bridge runs. Unsaved edits aren't sent.
    var config: Config? { editor.model.config }

    var isBusy: Bool {
        switch step {
        case .exporting, .sending: return true
        default: return false
        }
    }

    // MARK: - Steps

    func startBackup() {
        let quad: QuadSerialPort
        do { quad = try QuadProgrammer.open() } catch {
            step = .failed(error.localizedDescription)
            return
        }
        port = quad
        step = .exporting(blocks: 0)
        Task.detached { [weak self] in
            do {
                let (data, _) = try QuadProgrammer.export(on: quad) { n in
                    Task { @MainActor in if case .exporting = self?.step { self?.step = .exporting(blocks: n) } }
                }
                await self?.received(data)
            } catch {
                await self?.ended(error)
            }
        }
    }

    private func received(_ data: [UInt8]) {
        port = nil
        do {
            let settings = try QuadProgrammer.checkForImport(data)
            backupURL = try QuadProgrammer.saveBackup(data, in: editor.model.store.quadBackupsURL)
            backup = data
            currentMapName = settings.mapName
            editor.loadQuadLabels()
            recompute()
            step = .review
        } catch {
            step = .failed("The export arrived but can't be used: \(error.localizedDescription)")
        }
    }

    private func recompute() {
        guard let backup, let config, let settings = try? QuadSettings(bytes: backup) else { return }
        do {
            result = try QuadProgrammer.prepare(config, onto: settings, clearUnusedPresses: clearPresses,
                                                mapName: renameMap ? mapName : nil)
            reviewError = nil
        } catch {
            result = nil
            reviewError = error.localizedDescription
        }
    }

    func send() {
        guard let result else { return }
        transfer(result.settings.bytes, restoring: false)
    }

    /// Sends the backup made at the start, putting the Quad back as it was.
    func restoreBackup() {
        guard let backup else { return }
        transfer(backup, restoring: true)
    }

    private func transfer(_ data: [UInt8], restoring: Bool) {
        let quad: QuadSerialPort
        do { quad = try QuadProgrammer.open() } catch {
            step = .failed(error.localizedDescription)
            return
        }
        port = quad
        step = .sending(done: 0, total: 0, restoring: restoring)
        Task.detached { [weak self] in
            do {
                let said = try QuadProgrammer.importSettings(data, on: quad) { done, total in
                    Task { @MainActor in
                        if case .sending = self?.step { self?.step = .sending(done: done, total: total, restoring: restoring) }
                    }
                }
                await self?.sent(said, restoring: restoring)
            } catch {
                await self?.ended(error)
            }
        }
    }

    private func sent(_ said: String, restoring: Bool) {
        port = nil
        step = .done(quadSaid: said, restored: restoring)
    }

    private func ended(_ error: Error) {
        port = nil
        if case QuadPortError.cancelled = error {
            // Back to where the user can try again.
            step = backup == nil ? .start : .review
            return
        }
        step = .failed(error.localizedDescription)
    }

    func cancel() {
        port?.cancel()
    }

    func startAgain() {
        step = backup == nil ? .start : .review
    }
}
