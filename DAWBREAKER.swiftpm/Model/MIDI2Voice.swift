// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// Universal MIDI Packet, MIDI 2.0 Channel Voice (MT 4). Words remain in UMP
// numerical order, not the machine's byte order. No heap storage is carried into
// the renderer. The MIDI 1.0 view below is a compatibility view, not storage.
struct UMPVoice: Codable, Hashable {
    private(set) var word0: UInt32
    private(set) var word1: UInt32

    init?(word0: UInt32, word1: UInt32) {
        let kind = (word0 >> 20) & 15
        guard word0 >> 28 == 4, kind != 7 else { return nil }
        if kind <= 6 || kind == 8 || kind == 9 || kind == 10 || kind == 11 || kind == 15 { guard word0 & 0x8000 == 0 else { return nil } }
        // Channel RPN/NRPN addresses use 7-bit Bank/Index; per-note
        // controller indices (statuses 0/1) are all eight bits (0...255).
        if (2...5).contains(kind) { guard word0 & 0x80 == 0 else { return nil } }
        if kind == 12 {
            guard word1 & 0x80000000 == 0 else { return nil }
            if word0 & 1 != 0 { guard word1 & 0x00008080 == 0 else { return nil } }
        }
        if kind == 15 { guard word0 & 0xFC == 0, word1 == 0 else { return nil } }
        self.word0 = word0
        self.word1 = word1
    }

    private enum CodingKeys: String, CodingKey { case word0, word1 }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let a = try c.decode(UInt32.self, forKey: .word0), b = try c.decode(UInt32.self, forKey: .word1)
        guard let value = Self(word0: a, word1: b) else { throw DecodingError.dataCorruptedError(forKey: .word0, in: c, debugDescription: "Invalid MIDI 2.0 channel voice UMP") }
        self = value
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self); try c.encode(word0, forKey: .word0); try c.encode(word1, forKey: .word1)
    }

    var group: UInt8 { UInt8((word0 >> 24) & 15) }
    var status: UInt8 { UInt8((word0 >> 16) & 255) }
    var kind: UInt8 { status & 0xF0 }
    var channel: UInt8 { status & 15 }
    var index: UInt8 { UInt8((word0 >> 8) & 127) }
    var auxiliary: UInt8 { UInt8(word0 & 255) }
    var velocity16: UInt16 { UInt16(word1 >> 16) }
    var controller32: UInt32 { word1 }
    var isNoteAddressed: Bool {
        switch kind { case 0x00, 0x10, 0x60, 0x80, 0x90, 0xA0, 0xF0: return true; default: return false }
    }
    var isNoteOn: Bool { kind == 0x90 }   // Unlike MIDI 1.0, velocity zero is a note-on.
    var isNoteOff: Bool { kind == 0x80 }
    var legacyLength: Int { kind == 0xC0 || kind == 0xD0 ? 2 : 3 }
    /// Program Change's optional bank selection uses two CCs before the MIDI 1.0 Program Change.
    var bank: (UInt8, UInt8)? {
        guard kind == 0xC0, word0 & 1 != 0 else { return nil }
        return (UInt8((word1 >> 8) & 127), UInt8(word1 & 127))
    }

    /// MIDI Association M2-115 scaling: expand MSBs; keep zero and midpoint exact,
    /// replicate the bits below the midpoint into the added low bits above midpoint.
    /// Downscaling discards LSBs; a nonzero MIDI 1 note-on cannot be represented by 0.
    @inline(__always) static func upscale(_ value: UInt32, from inputBits: Int, to outputBits: Int) -> UInt32 {
        precondition(inputBits > 1 && inputBits < outputBits && outputBits <= 32)
        let shift = outputBits - inputBits, midpoint = UInt32(1) << (inputBits - 1)
        let v = min(value, (midpoint << 1) - 1)
        var result = v << shift
        guard v > midpoint else { return result }
        let pattern = v & (midpoint - 1), bits = inputBits - 1
        var remaining = shift
        while remaining >= bits {
            remaining -= bits
            result |= pattern << remaining
        }
        if remaining > 0 { result |= pattern >> (bits - remaining) }
        return result
    }

    @inline(__always) static func velocity(_ value: UInt8) -> UInt16 {
        UInt16(upscale(UInt32(value & 127), from: 7, to: 16))
    }
    @inline(__always) static func control(_ value: UInt8) -> UInt32 {
        upscale(UInt32(value & 127), from: 7, to: 32)
    }
    @inline(__always) static func bend(_ value: UInt16) -> UInt32 {
        upscale(UInt32(value & 16383), from: 14, to: 32)
    }

    @inline(__always) static func fromLegacy(status: UInt8, data1: UInt8, data2: UInt8, group: UInt8 = 0) -> UMPVoice? {
        guard status >= 0x80, status < 0xF0 else { return nil }
        var st = status
        if status & 0xF0 == 0x90 && data2 & 127 == 0 { st = 0x80 | (status & 15) }
        let d1 = UInt32(data1 & 127), d2 = data2 & 127
        let prefix = (UInt32(4) << 28) | (UInt32(group & 15) << 24) | (UInt32(st) << 16)
        switch st & 0xF0 {
        case 0x80, 0x90:
            return UMPVoice(word0: prefix | (d1 << 8), word1: UInt32(velocity(d2)) << 16)
        case 0xA0, 0xB0:
            return UMPVoice(word0: prefix | (d1 << 8), word1: control(d2))
        case 0xC0:
            return UMPVoice(word0: prefix, word1: d1 << 24)
        case 0xD0:
            return UMPVoice(word0: prefix, word1: control(data1))
        case 0xE0:
            return UMPVoice(word0: prefix, word1: bend(UInt16(d1 | (UInt32(d2) << 7))))
        default: return nil
        }
    }

    /// A representable MIDI 1.0 event; nil for native-only per-note/registered/
    /// assignable/relative controllers and per-note management. Never fabricate a CC
    /// or channel bend from a per-note message.
    var legacyBytes: (UInt8, UInt8, UInt8)? {
        switch kind {
        case 0x80: return (status, index, UInt8(velocity16 >> 9))
        case 0x90: return (status, index, max(1, UInt8(velocity16 >> 9)))
        case 0xA0, 0xB0: return (status, index, UInt8(word1 >> 25))
        case 0xC0: return (status, UInt8((word1 >> 24) & 127), 0)
        case 0xD0: return (status, UInt8(word1 >> 25), 0)
        case 0xE0:
            let v = UInt16(word1 >> 18)
            return (status, UInt8(v & 127), UInt8(v >> 7))
        default: return nil
        }
    }

    /// M2-104-UM D.2.3: absolute RPN/NRPN converts to selector MSB/LSB
    /// followed by 14-bit Data Entry. Relative and per-note controllers have
    /// no default MIDI1 equivalent. The closure is synchronous, no allocation.
    @inline(__always) func legacyParameter(_ send: (UInt8, UInt8, UInt8) -> Void) -> Bool {
        guard kind == 0x20 || kind == 0x30 else { return false }
        let status = UInt8(0xB0) | channel
        send(status, kind == 0x20 ? 101 : 99, index)
        send(status, kind == 0x20 ? 100 : 98, auxiliary)
        send(status, 6, UInt8(word1 >> 25))
        send(status, 38, UInt8((word1 >> 18) & 127))
        return true
    }
    /// Nonrepresentable native-only events retain their type/index in the internal
    /// view. Callers must NOT send this view to MIDI 1.0 endpoints.
    var projection: (UInt8, UInt8, UInt8) {
        legacyBytes ?? (status, index, auxiliary & 127)
    }

    var pitchAttributeOffset: Double {
        guard (kind == 0x90 || kind == 0x80) && auxiliary == 3 else { return 0 }
        return Double(word1 & 0xFFFF) / 512 - Double(index)
    }

    func withPitch(_ pitch: UInt8) -> UMPVoice {
        guard isNoteAddressed else { return self }
        var copy = self
        copy.word0 = (word0 & ~UInt32(0x7F00)) | (UInt32(pitch & 127) << 8)
        // Pitch 7.9 is an absolute pitch attribute, not a controller offset.
        // Transposing the key must transpose that attribute by the same semitones.
        if (kind == 0x90 || kind == 0x80) && auxiliary == 3 {
            let value = Int(word1 & 0xFFFF) + (Int(pitch & 127) - Int(index)) * 512
            copy.word1 = (word1 & 0xFFFF0000) | UInt32(UInt16(clamping: value))
        }
        return copy
    }
    func withChannel(_ channel: UInt8) -> UMPVoice {
        var copy = self; copy.word0 = (word0 & ~UInt32(0x000F0000)) | (UInt32(channel & 15) << 16); return copy
    }
    func withGroup(_ group: UInt8) -> UMPVoice {
        var copy = self; copy.word0 = (word0 & ~UInt32(0x0F000000)) | (UInt32(group & 15) << 24); return copy
    }
    func withVelocity(_ velocity: UInt16) -> UMPVoice {
        var copy = self; copy.word1 = (word1 & 0xFFFF) | (UInt32(velocity) << 16); return copy
    }
    func withControllerValue(_ value: UInt32) -> UMPVoice {
        var copy = self; copy.word1 = value; return copy
    }
    func noteOff(velocity: UInt16 = 0) -> UMPVoice {
        var copy = withVelocity(velocity)
        copy.word0 = (copy.word0 & ~UInt32(0x00F000FF)) | 0x00800000
        copy.word1 &= 0xFFFF0000     // synthetic off has no attribute
        return copy
    }

    /// Convert a compatibility-view mutation made by older in-place processors without
    /// losing a native message whose bytes are unchanged. Pitch/channel shifts preserve
    /// the full note attribute and 16-bit value; changed values use the new byte's range.
    func reconciled(status st: UInt8, data1 d1: UInt8, data2 d2: UInt8) -> UMPVoice? {
        let old = projection
        if st == old.0 && d1 == old.1 && d2 == old.2 { return self }
        guard st & 0xF0 == kind else { return Self.fromLegacy(status: st, data1: d1, data2: d2, group: group) }
        var copy = withChannel(st & 15)
        if isNoteAddressed { copy = copy.withPitch(d1) }
        switch kind {
        case 0x80, 0x90:
            if d2 != old.2 { copy = copy.withVelocity(Self.velocity(d2)) }
        case 0xA0, 0xB0:
            if kind == 0xB0 { copy.word0 = (copy.word0 & ~UInt32(0x7F00)) | (UInt32(d1 & 127) << 8) }
            if d2 != old.2 { copy.word1 = Self.control(d2) }
        case 0xC0:
            if d1 != old.1 { copy.word1 = (copy.word1 & 0x00FFFFFF) | (UInt32(d1 & 127) << 24) }
        case 0xD0:
            if d1 != old.1 { copy.word1 = Self.control(d1) }
        case 0xE0:
            if d1 != old.1 || d2 != old.2 { copy.word1 = Self.bend(UInt16(d1 & 127) | (UInt16(d2 & 127) << 7)) }
        default: break
        }
        return copy
    }
}

/// Live note identity is endpoint + UMP group + channel + pitch, not just pitch.
struct MIDINoteAddress: Hashable {
    var port: UInt8
    var group: UInt8
    var channel: UInt8
    var pitch: UInt8
}


extension MIDINoteAddress {
    var packed: UInt32 {
        1 + (UInt32(port) << 15) + (UInt32(group & 15) << 11) + (UInt32(channel & 15) << 7) + UInt32(pitch & 127)
    }
    static func packed(port: UInt8, group: UInt8, status: UInt8, pitch: UInt8) -> UInt32 {
        MIDINoteAddress(port: port, group: group, channel: status & 15, pitch: pitch).packed
    }
}
