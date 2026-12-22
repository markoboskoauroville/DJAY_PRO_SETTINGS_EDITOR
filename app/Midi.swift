// Midi.swift: listening only. The app opens the inputs of the Mac's MIDI devices, never an output, and makes no device
// of its own (djay would see it). Parser from DJControl Mix Ultra (app).
import CoreMIDI
import Foundation

struct MidiMsg { let type: Int; let channel: Int; let data: Int; let value: Int }   // type as in djay's file: 1, 2, 3, 6

final class Midi {
    var onReceive: ((MidiMsg, String) -> Void)?     // on the main queue
    private var client = MIDIClientRef(), port = MIDIPortRef()
    private var connected: [MIDIEndpointRef] = []
    private var names: [String] = []
    private let lock = NSLock()

    func start() {
        guard MIDIClientCreateWithBlock("djay Pro Settings Editor" as CFString, &client, { [weak self] n in
            if n.pointee.messageID == .msgSetupChanged { DispatchQueue.main.async { self?.connectAll() } }
        }) == noErr else { NSLog("[Midi] no client"); return }
        let st = MIDIInputPortCreateWithBlock(client, "in" as CFString, &port) { [weak self] list, ref in
            guard let self else { return }
            let i = Int(bitPattern: ref) - 1
            self.lock.lock(); let name = self.names.indices.contains(i) ? self.names[i] : "?"; self.lock.unlock()
            for m in Midi.parse(list) { DispatchQueue.main.async { self.onReceive?(m, name) } }
        }
        guard st == noErr else { NSLog("[Midi] no input port"); return }
        connectAll()
    }

    func connectAll() {
        let now = (0..<MIDIGetNumberOfSources()).map { MIDIGetSource($0) }
        connected.removeAll { !now.contains($0) }
        now.forEach { connect($0) }
    }
    func connect(_ e: MIDIEndpointRef, name: String? = nil) {
        guard port != 0, !connected.contains(e) else { return }
        lock.lock(); names.append(name ?? Midi.name(e)); let i = names.count; lock.unlock()
        if MIDIPortConnectSource(port, e, UnsafeMutableRawPointer(bitPattern: i)) == noErr { connected.append(e) }
    }

    static func name(_ e: MIDIEndpointRef) -> String {
        var s: Unmanaged<CFString>?
        return MIDIObjectGetStringProperty(e, kMIDIPropertyDisplayName, &s) == noErr ? (s?.takeRetainedValue() as String? ?? "?") : "?"
    }

    static func parse(_ list: UnsafePointer<MIDIPacketList>) -> [MidiMsg] {
        var out: [MidiMsg] = []
        for pkt in list.unsafeSequence() {
            let len = Int(pkt.pointee.length)
            let b: [UInt8] = withUnsafeBytes(of: pkt.pointee.data) { Array($0.prefix(len)) }
            var i = 0, running: UInt8 = 0
            while i < b.count {
                if b[i] >= 0xF8 { i += 1; continue }
                if b[i] >= 0xF0 { running = 0; i += 1; while i < b.count && b[i] < 0x80 { i += 1 }; continue }
                if b[i] >= 0x80 { running = b[i]; i += 1 }
                guard running != 0 else { i += 1; continue }
                let hi = running & 0xF0, need = (hi == 0xC0 || hi == 0xD0) ? 1 : 2
                guard i + need <= b.count else { break }
                let a = Int(b[i]), v = need == 2 ? Int(b[i + 1]) : 0, ch = Int(running & 0x0F)
                i += need
                switch hi {
                case 0x90 where v > 0: out.append(MidiMsg(type: 1, channel: ch, data: a, value: v))
                case 0xA0: out.append(MidiMsg(type: 2, channel: ch, data: a, value: v))
                case 0xB0: out.append(MidiMsg(type: 3, channel: ch, data: a, value: v))
                case 0xE0: out.append(MidiMsg(type: 6, channel: ch, data: 0, value: v))
                default: break                                 // a release is not a press
                }
            }
        }
        return out
    }
}
