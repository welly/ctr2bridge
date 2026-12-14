import Foundation

/// The whole bridge for one config: the radio link, the engine and the MIDI input, wired together.
/// The command-line tool (and later a menu-bar app) only needs this.
public final class Bridge {
    public let config: Config
    private let link: RadioLink
    private let engine: Engine
    private let input: MIDIInput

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
    }

    public var controlCount: Int { config.controls.count }

    /// Runs the start-up check without opening the radio's port or MIDI.
    public func check() throws {
        try engine.check()
    }

    public func start() throws {
        try engine.start()
        try input.start()
    }

    /// Call on quit. Unkeys the radio only if the bridge keyed it.
    public func shutdown() {
        engine.shutdown()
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
