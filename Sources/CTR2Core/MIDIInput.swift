import CoreMIDI
import Foundation

public struct MIDIEvent {
    public enum Kind { case cc, noteOn, noteOff }
    public var source: String
    public var kind: Kind
    public var channel: Int   // 1...16
    public var number: Int
    public var value: Int     // CC value or note velocity
}

/// Listens to every CoreMIDI source (USB and paired Bluetooth MIDI devices) and reconnects when devices come and go.
public final class MIDIInput {
    private var client = MIDIClientRef()
    private var port = MIDIPortRef()
    private var connected: [MIDIEndpointRef: String] = [:]
    private var names: [Int: String] = [:]
    private let filter: String?
    private let handler: (MIDIEvent) -> Void
    private let queue = DispatchQueue(label: "midi")
    /// Called when MIDI devices are added or removed.
    public var onSetupChanged: (() -> Void)?
    /// Called with the names of the sources being listened to, whenever that changes.
    public var onSourcesChanged: (([String]) -> Void)?
    private var stopped = false

    public init(sourceFilter: String?, handler: @escaping (MIDIEvent) -> Void) {
        let f = sourceFilter?.trimmingCharacters(in: .whitespaces)
        self.filter = (f?.isEmpty ?? true) ? nil : f
        self.handler = handler
    }

    public func start() throws {
        var status = MIDIClientCreateWithBlock("CTR2Bridge" as CFString, &client) { [weak self] note in
            if note.pointee.messageID == .msgSetupChanged {
                self?.onSetupChanged?()
                self?.queue.async { self?.connectSources() }
            }
        }
        guard status == noErr else { throw err("MIDIClientCreate failed (\(status))") }

        status = MIDIInputPortCreateWithProtocol(client, "CTR2Bridge In" as CFString, ._1_0, &port) { [weak self] list, refCon in
            guard let self else { return }
            let id = Int(bitPattern: refCon)
            let name = self.queue.sync { self.names[id] } ?? "?"
            for packet in list.unsafeSequence() {
                self.decode(packet, source: name)
            }
        }
        guard status == noErr else { throw err("MIDIInputPortCreate failed (\(status))") }
        queue.sync { connectSources() }
    }

    /// Stops listening. The input can't be started again; make a new one.
    public func stop() {
        queue.sync {
            stopped = true
            for (ep, _) in connected { MIDIPortDisconnectSource(port, ep) }
            connected.removeAll()
            names.removeAll()
        }
        if port != 0 { MIDIPortDispose(port); port = 0 }
        if client != 0 { MIDIClientDispose(client); client = 0 }
    }

    private func err(_ s: String) -> NSError {
        NSError(domain: "CTR2Bridge", code: 10, userInfo: [NSLocalizedDescriptionKey: s])
    }

    static func endpointName(_ ep: MIDIEndpointRef) -> String {
        var cf: Unmanaged<CFString>?
        if MIDIObjectGetStringProperty(ep, kMIDIPropertyDisplayName, &cf) == noErr, let s = cf?.takeRetainedValue() {
            return s as String
        }
        return "Unknown source"
    }

    private func connectSources() {
        guard !stopped else { return }
        for (ep, _) in connected { MIDIPortDisconnectSource(port, ep) }
        connected.removeAll()
        names.removeAll()

        let count = MIDIGetNumberOfSources()
        var used = 0
        for i in 0..<count {
            let ep = MIDIGetSource(i)
            let name = Self.endpointName(ep)
            if let f = filter, name.range(of: f, options: .caseInsensitive) == nil { continue }
            let id = i + 1
            names[id] = name
            if MIDIPortConnectSource(port, ep, UnsafeMutableRawPointer(bitPattern: id)) == noErr {
                connected[ep] = name
                used += 1
                Log.info("MIDI: listening to \"\(name)\"")
            }
        }
        if used == 0 {
            Log.info("MIDI: no matching sources yet" + (filter.map { " (filter \"\($0)\")" } ?? "")
                     + ". Plug in the controller, or pair it in Audio MIDI Setup > MIDI Studio > Bluetooth.")
        }
        onSourcesChanged?(connected.values.sorted())
    }

    private func decode(_ packet: UnsafePointer<MIDIEventPacket>, source: String) {
        let count = Int(packet.pointee.wordCount)
        var words: [UInt32] = []
        withUnsafeBytes(of: packet.pointee.words) { raw in
            let w = raw.bindMemory(to: UInt32.self)
            for i in 0..<min(count, w.count) { words.append(w[i]) }
        }
        for word in words {
            // Universal MIDI Packet, message type 2 = MIDI 1.0 channel voice (one 32-bit word)
            guard word >> 28 == 0x2 else { continue }
            let status = UInt8((word >> 16) & 0xFF)
            let d1 = Int((word >> 8) & 0x7F)
            let d2 = Int(word & 0x7F)
            let channel = Int(status & 0x0F) + 1
            let ev: MIDIEvent?
            switch status & 0xF0 {
            case 0xB0: ev = MIDIEvent(source: source, kind: .cc, channel: channel, number: d1, value: d2)
            case 0x90: ev = MIDIEvent(source: source, kind: d2 == 0 ? .noteOff : .noteOn, channel: channel, number: d1, value: d2)
            case 0x80: ev = MIDIEvent(source: source, kind: .noteOff, channel: channel, number: d1, value: d2)
            default: ev = nil
            }
            if let ev { handler(ev) }
        }
    }
}
