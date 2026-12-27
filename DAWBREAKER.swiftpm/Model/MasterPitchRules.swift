// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

/// Master Pitch is an absolute semitone value, not a destructive edit. It sits at the sound
/// source rather than on Stereo Out, so buses, returns, metronome and drums are never shifted.
enum MasterPitchRules {
    static let range = -12...12
    static func clamped(_ value: Int) -> Int { max(range.lowerBound, min(range.upperBound, value)) }

    /// A printed clip is already shifted by its baked value. Preserve that print at the same
    /// master value; move only by the difference on subsequent changes.
    static func delta(master: Int, baked: Int?, exempt: Bool) -> Int {
        guard !exempt else { return 0 }
        return clamped(master) - clamped(baked ?? 0)
    }

    /// Key-following correction receives the *heard* key; the original project key remains
    /// the scale for editing, MIDI FX and saved notes.
    static func shiftedMask(_ mask: UInt16, by semitones: Int) -> UInt16 {
        let n = ((semitones % 12) + 12) % 12
        let bits = mask & 0x0FFF
        if n == 0 { return bits }
        return ((bits << n) | (bits >> (12 - n))) & 0x0FFF
    }

    /// Drum classification comes from actual source metadata, never the arbitrary track title.
    /// 808s are pitched bass. Broad words such as "beat" or "kit" alone do not identify drums.
    static func drumType(_ type: SampleType?, words: [String], explicitlyTagged: Bool = false) -> Bool {
        guard let type else { return false }
        switch type {
        case .kick, .snare, .clap, .hiHat, .cymbal, .percussion: return true
        case .drums: return explicitlyTagged || words.contains("drum") || words.contains("drums")
        default: return false
        }
    }

    static func drumSound(_ name: String) -> Bool {
        let words = SoundFacts.words((name as NSString).deletingPathExtension)
        return drumType(SampleType.classify(words), words: words)
    }
}
