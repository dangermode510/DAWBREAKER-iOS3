// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

/// Note names as the piano roll and Play Surface show them (MIDI 60 = C4, 48 = C3), and the key
/// every sampler maps a sound it loads to.
enum NoteName {
    static let letters = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]

    /// Where Q-Sampler, sequencer lanes and PLATINUM SYNTH's sampler put a newly loaded sound: C3, so it
    /// pitches as far up as down. Saved projects keep the root they were saved with.
    static let sampleRoot = 48

    /// "C3" for 48, "C#4" for 61.
    static func of(_ midi: Int) -> String {
        "\(letters[((midi % 12) + 12) % 12])\(Int(floor(Double(midi) / 12)) - 1)"
    }
}
