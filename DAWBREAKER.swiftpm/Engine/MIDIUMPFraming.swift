// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

/// Pure UMP framing shared with the protocol-aware CoreMIDI boundary and regression tests.
enum MIDIUMPFraming {
    @inline(__always) static func wordCount(_ word: UInt32) -> Int {
        switch word >> 28 {
        case 0x0, 0x1, 0x2, 0x6, 0x7: return 1
        case 0x3, 0x4, 0x8, 0x9, 0xA: return 2
        case 0xB, 0xC: return 3
        default: return 4
        }
    }

    /// Type 1 system UMP or type 2 MIDI 1.0 channel UMP. System messages are shared by both protocols.
    @inline(__always) static func legacyWord(_ b0: UInt8, _ b1: UInt8, _ b2: UInt8, group: UInt8 = 0) -> UInt32 {
        let type: UInt32 = b0 >= 0xF0 ? 1 : 2
        return (type << 28) | (UInt32(group & 0xF) << 24) | (UInt32(b0) << 16)
             | (UInt32(b1 & 0x7F) << 8) | UInt32(b2 & 0x7F)
    }

}
/// Bounded per-endpoint/group assembly of the same short SysEx7 messages the legacy
/// byte parser retained (MMC and control-surface feedback), without confusing groups.
/// SysEx8 and arbitrary long property exchange are not interpreted as MIDI 1.0.
struct MIDIUMPShortSysEx {
    private var pending: [UInt8] = []
    private var active = false
    mutating func receive(_ w0: UInt32, _ w1: UInt32) -> [UInt8]? {
        let status = Int((w0 >> 20) & 0xF)
        let n = Int((w0 >> 16) & 0xF)
        guard status <= 3, n <= 6 else { pending.removeAll(keepingCapacity: true); active = false; return nil }
        let data = (UInt8(truncatingIfNeeded: w0 >> 8), UInt8(truncatingIfNeeded: w0),
                    UInt8(truncatingIfNeeded: w1 >> 24), UInt8(truncatingIfNeeded: w1 >> 16),
                    UInt8(truncatingIfNeeded: w1 >> 8), UInt8(truncatingIfNeeded: w1))
        if status == 0 || status == 1 {
            pending.removeAll(keepingCapacity: true)
            pending.append(0xF0)
            active = true
        }
        guard active, pending.count + n + 1 <= MIDIByteParser.sysexKeep else {
            pending.removeAll(keepingCapacity: true); active = false; return nil
        }
        let valid = withUnsafeBytes(of: data) { bytes -> Bool in
            for i in 0..<n {
                guard bytes[i] < 0x80 else { return false }
                pending.append(bytes[i])
            }
            return true
        }
        guard valid else { pending.removeAll(keepingCapacity: true); active = false; return nil }
        if status == 0 || status == 3 {
            pending.append(0xF7)
            active = false
            let result = pending
            pending = []
            return result
        }
        return nil
    }
}
