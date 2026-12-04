// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

/// One batch edit of MIDI notes. Timing is in 960 PPQ ticks so triplet offsets stay exact;
/// the project keeps its existing beat positions and note identities.
struct MIDITransform: Equatable {
    var semitones = 0
    var timingTicks = 0
    var durationPercent = 100
    var velocityOffset = 0

    var isIdentity: Bool { semitones == 0 && timingTicks == 0 && durationPercent == 100 && velocityOffset == 0 }

    func applying(to note: MidiNote) -> MidiNote {
        var result = note
        result.pitch = min(127, max(0, note.pitch + semitones))
        result.startBeats = max(0, note.startBeats + Double(timingTicks) / 960)
        result.lengthBeats = max(1.0 / 960, note.lengthBeats * Double(durationPercent) / 100)
        result.velocity = min(127, max(1, note.velocity + velocityOffset))
        return result
    }

    /// An empty selection means all notes in the editing region. This is an offline model edit;
    /// note playback and its real-time buffers see only the committed project.
    func applying(to notes: [MidiNote], selected: Set<UUID>) -> [MidiNote] {
        guard !isIdentity else { return notes }
        return notes.map { selected.isEmpty || selected.contains($0.id) ? applying(to: $0) : $0 }
    }
}
