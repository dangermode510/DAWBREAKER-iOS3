// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

extension MidiNote {
    var validNativeProjectNote: Bool {
        if midi2OnWord0 == nil && midi2OnWord1 == nil { return midi2OffWord0 == nil && midi2OffWord1 == nil }
        guard let a = midi2OnWord0, let b = midi2OnWord1, let on = UMPVoice(word0: a, word1: b), on.isNoteOn else { return false }
        if midi2OffWord0 == nil && midi2OffWord1 == nil { return true }
        guard let c = midi2OffWord0, let d = midi2OffWord1, let off = UMPVoice(word0: c, word1: d), off.isNoteOff else { return false }
        return off.group == on.group && off.channel == on.channel && off.index == on.index
    }
    var recordedVoice: UMPVoice? {
        guard let w0 = midi2OnWord0, let w1 = midi2OnWord1,
              let u = UMPVoice(word0: w0, word1: w1), u.isNoteOn else { return nil }
        return u.reconciled(status: 0x90 | UInt8(max(0, min(15, Int(channel ?? (u.channel + 1)) - 1))),
                            data1: UInt8(max(0, min(127, pitch))), data2: UInt8(max(1, min(127, velocity))))
    }
    var recordedRelease: UMPVoice? {
        guard let w0 = midi2OffWord0, let w1 = midi2OffWord1,
              let u = UMPVoice(word0: w0, word1: w1), u.isNoteOff else { return nil }
        return u.withPitch(UInt8(max(0, min(127, pitch)))).withChannel(UInt8(max(0, min(15, Int(channel ?? (u.channel + 1)) - 1))))
    }
    /// New editor notes adopt native representation; loaded legacy notes remain unchanged.
    mutating func useNativeDefault() {
        guard recordedVoice == nil else { return }
        let ch = UInt8(clamping: max(0, min(15, Int(channel ?? 1) - 1)))
        let p = UInt8(clamping: max(0, min(127, pitch))), v = UInt8(clamping: max(1, min(127, velocity)))
        let on = UMPVoice.fromLegacy(status: 0x90 | ch, data1: p, data2: v)
        setRecordedVoice(on: on, off: on?.noteOff())
    }
    mutating func setRecordedVoice(on: UMPVoice?, off: UMPVoice?) {
        midi2OnWord0 = on?.word0; midi2OnWord1 = on?.word1
        // A legacy attack cannot acquire a native release if a device changed
        // its protocol mid-note. If needed synthesize a valid release from the
        // native attack, rather than persisting a mismatched note identity.
        let release = on.flatMap { attack in
            if let off, off.isNoteOff, off.group == attack.group, off.channel == attack.channel, off.index == attack.index { return off }
            return attack.noteOff()
        }
        midi2OffWord0 = release?.word0; midi2OffWord1 = release?.word1
        if let on { channel = on.channel + 1 }
    }
}

/// Main-thread note being recorded. Its stable source address pairs releases
/// without conflating two devices or two UMP groups playing the same pitch.
struct MIDIRecordOpen {
    let pitch: Int
    let beat: Double
    let velocity: Int
    let channel: UInt8
    let voice: UMPVoice?
}
