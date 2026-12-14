import Foundation

/// Everything a status display needs: the engine's view of the radio plus the MIDI side.
public struct BridgeStatus: Equatable {
    public var running = false
    public var radio: EngineState?
    /// The MIDI sources being listened to (normally just "M5STACK_DIAL").
    public var midiSources: [String] = []

    public init() {}
}

/// The whole bridge for one config: the radio link, the engine and the MIDI input, wired together.
/// The command-line tool and the app only need this. To change the config, `stop()` it and make a new one.
public final class Bridge {
    public let config: Config
    private let link: RadioLink
    private let engine: Engine
    private let input: MIDIInput
    private let lock = NSLock()
    private var _status = BridgeStatus()

    /// Called (on a background queue) whenever `status` changes.
    public var onStatus: ((BridgeStatus) -> Void)?

    public var status: BridgeStatus {
        lock.lock(); defer { lock.unlock() }
        return _status
    }

    public init(config: Config) throws {
        self.config = config
        switch config.link.type {
        case .civSerial:
            guard let port = config.link.port else { throw BridgeError.missingPort }
            link = CIVSerialLink(port: port,
                                 usbSerial: config.link.usbSerial,
                                 baud: config.link.baud ?? 115200,
                                 radioAddress: parseHexByte(config.link.radioAddress, default: 0xB6),
                                 controllerAddress: parseHexByte(config.link.controllerAddress, default: 0xE0))
        case .rigctld:
            link = RigctldLink(host: config.link.host ?? "127.0.0.1", port: config.link.tcpPort ?? 4532)
        }
        let engine = Engine(config: config, link: link)
        self.engine = engine
        input = MIDIInput(sourceFilter: config.midiSource) { engine.handle($0) }
        input.onSetupChanged = { engine.midiSetupChanged() }
        engine.onStateChanged = { [weak self] s in self?.update { $0.radio = s } }
        input.onSourcesChanged = { [weak self] names in self?.update { $0.midiSources = names } }
    }

    public var controlCount: Int { config.controls.count }

    /// Runs the start-up check without opening the radio's port or MIDI.
    public func check() throws {
        try engine.check()
    }

    public func start() throws {
        try engine.start()
        try input.start()
        update { $0.running = true }
    }

    /// Stops for good: MIDI first (so nothing new comes in), then the radio. Unkeys only if the bridge keyed it.
    public func stop() {
        input.stop()
        engine.stop()
        update { $0.running = false; $0.midiSources = [] }
    }

    /// Call on quit. Unkeys the radio only if the bridge keyed it.
    public func shutdown() {
        engine.shutdown()
    }

    private func update(_ change: (inout BridgeStatus) -> Void) {
        lock.lock()
        var s = _status
        change(&s)
        let changed = s != _status
        _status = s
        lock.unlock()
        if changed { onStatus?(s) }
    }
}

public enum BridgeError: LocalizedError {
    case missingPort

    public var errorDescription: String? {
        switch self {
        case .missingPort: return "link.port is required for civ-serial"
        }
    }
}
