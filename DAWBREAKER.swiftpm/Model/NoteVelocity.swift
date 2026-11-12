// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - The velocity new notes get
//
// One value (`Session.noteVelocity`) is the velocity of everything put down by hand: notes drawn,
// painted or stamped in the piano roll, lit sequencer steps, and the Play Surface / typing keys.
// It starts at the hard end (127); every menu that sets it offers the same list. A drawn note and
// a played key at the same velocity reach the instrument as the same MIDI byte (plan, live keys
// and auditions all go through `MidiShape.note`): checked by R VELOCITY (tools/velocity/check.sh).

enum NoteVelocity {
    /// New notes start hard (other DAWs start at 80–100, which read as soft next to a played key).
    static let newNotes = 127
    /// Before 2026-11-12 every song saved 100 here without anyone choosing it.
    static let legacyDefault = 100
    /// The New notes / New steps menus (both themes, the Step Sequencer's VEL).
    static let menu = [127, 121, 110, 100, 80, 64, 40]

    /// Kept in 1 … 127.
    static func clamped(_ v: Int) -> Int { max(1, min(127, v)) }

    /// A song saved before the hard default: its untouched 100 becomes the new default, a value
    /// someone picked stays.
    static func restored(legacy v: Int) -> Int { v == legacyDefault ? newNotes : clamped(v) }

    /// How long a note put down or tapped in the piano roll sounds (long enough to hear a
    /// sampler's or pad's attack, as a key held that long would).
    static let auditionSeconds = 0.3
}

// MARK: - How long a drawn note is
//
// The Pencil's new note copies the length of the last note drawn, trimmed or tapped (Logic and
// FL Studio do the same). Until then it is one beat (or the snap, when the snap is longer):
// a one-snap note (a 1/16, or a 1/64 zoomed in) let a chord drawn note by note end before
// a sampler's or pad's attack had finished, so it sounded clipped and soft next to held keys.
// It never runs into the next note on the same row, nor past the region.

enum NewNoteLength {
    static let firstNote = 1.0

    /// `start` and `contentEnd` in the region's content beats; `notes` are the region's.
    static func length(remembered: Double?, grid: Double, start: Double, pitch: Int,
                       notes: [MidiNote], contentEnd: Double) -> Double {
        let wanted = max(remembered ?? max(firstNote, grid), MidiNote.minimumLengthBeats)
        var end = min(start + wanted, contentEnd)
        for n in notes where n.pitch == pitch && n.startBeats > start + 1e-9 && n.startBeats < end { end = n.startBeats }
        let floor = min(grid > 0 ? grid : MidiNote.minimumLengthBeats, wanted)
        return max(end - start, floor)
    }
}
