// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import CoreMIDI
import Foundation

/// Apple API boundary only. UMP words arrive in native endian, not as byte-stream MIDI.
enum MIDIUMPApple {
    private static let firstOffset = MemoryLayout<MIDIEventList>.offset(of: \.packet)
    private static let wordsOffset = MemoryLayout<MIDIEventPacket>.offset(of: \.words)
    /// Resolve static keypaths before installing realtime callbacks.
    static func prepare() { _ = firstOffset; _ = wordsOffset }
    @inline(__always) static func wordCount(_ word: UInt32) -> Int { MIDIUMPFraming.wordCount(word) }

    /// Walk the variable packet lists without copying/allocating. Respect CoreMIDI's 64KiB list
    /// limit; a truncated message is ignored and never consumes words from the next packet.
    @inline(__always) static func visit(_ list: UnsafePointer<MIDIEventList>,
                                        _ visit: (MIDITimeStamp, UInt32, UInt32, Int) -> Void) {
        guard let firstOffset, let wordsOffset else { return }
        let base = UnsafeRawPointer(list)
        let byteLimit = 65_536
        var packet = base.advanced(by: firstOffset).assumingMemoryBound(to: MIDIEventPacket.self)
        for _ in 0..<min(list.pointee.numPackets, UInt32(byteLimit / max(1, wordsOffset))) {
            let offset = Int(bitPattern: UnsafeRawPointer(packet)) - Int(bitPattern: base)
            guard offset >= firstOffset, offset <= byteLimit - wordsOffset else { return }
            let count = Int(packet.pointee.wordCount)
            guard count <= (byteLimit - offset - wordsOffset) / 4 else { return }
            let words = UnsafeRawPointer(packet).advanced(by: wordsOffset).assumingMemoryBound(to: UInt32.self)
            var i = 0
            while i < count {
                let first = words[i]
                let n = wordCount(first)
                guard n <= count - i else { break }
                visit(packet.pointee.timeStamp, first, n >= 2 ? words[i + 1] : 0, n)
                i += n
            }
            packet = UnsafePointer(MIDIEventPacketNext(packet))
        }
    }

    @inline(__always) static func legacyWord(_ b0: UInt8, _ b1: UInt8, _ b2: UInt8, group: UInt8 = 0) -> UInt32 {
        MIDIUMPFraming.legacyWord(b0, b1, b2, group: group)
    }

    static func endpointProtocol(_ endpoint: MIDIEndpointRef) -> MIDIProtocolID {
        var value: Int32 = 0
        // A reported MIDI 1.0 source keeps its byte-level semantics (especially legacy
        // control-surface protocols and NRPN surfaces). Unknown endpoints prefer MIDI 2.0, with system conversion.
        if MIDIObjectGetIntegerProperty(endpoint, kMIDIPropertyProtocolID, &value) == noErr,
           value == MIDIProtocolID._1_0.rawValue { return ._1_0 }
        return ._2_0
    }
}
