// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Trim Note End to Remove Overlaps (the piano roll's \ key)
//
// Each target note that is still sounding when a later note starts is cut back so it ends exactly
// where that next note begins: a line plays legato with no two notes on top of each other.
//   • The next note can be any pitch, selected or not (the clip's other notes count too).
//   • Notes struck together (starting within `together`, one sixty-fourth note, which also covers a
//     loose hand or a short strum) are a chord, never overlaps of each other, so a chord keeps its
//     notes whole and is only cut where the next chord or note starts.
//   • Only ends move, and only shorter: starts, pitches, velocities and ids never change, and a
//     note that overlaps nothing is left exactly as it was.
// Pure (no Session, no SwiftUI); the edit is `Session.trimNoteEndsToRemoveOverlaps` (one undo step).

enum NoteOverlaps {
    /// Notes starting this close together are one chord, not an overlap (beats).
    static let together = MidiNote.minimumLengthBeats

    /// The new length of every target note that overlaps a later note (by id). Notes not in the
    /// result stay as they are.
    static func trimmedLengths(_ notes: [MidiNote], targets: Set<UUID>) -> [UUID: Double] {
        guard !targets.isEmpty, notes.count > 1 else { return [:] }
        let starts = notes.map(\.startBeats).sorted()
        var out: [UUID: Double] = [:]
        for n in notes where targets.contains(n.id) {
            // The first start that comes later than this note's own chord (binary search).
            let after = n.startBeats + together
            var lo = 0, hi = starts.count
            while lo < hi { let mid = (lo + hi) / 2; if starts[mid] <= after { lo = mid + 1 } else { hi = mid } }
            guard lo < starts.count else { continue }
            let next = starts[lo]
            if next < n.endBeats - 1e-9 { out[n.id] = next - n.startBeats }
        }
        return out
    }

    /// `notes` with the trims applied (same order, same ids).
    static func trimmed(_ notes: [MidiNote], targets: Set<UUID>) -> (notes: [MidiNote], count: Int) {
        let lengths = trimmedLengths(notes, targets: targets)
        guard !lengths.isEmpty else { return (notes, 0) }
        return (notes.map { n in var m = n; if let l = lengths[n.id] { m.lengthBeats = l }; return m }, lengths.count)
    }
}

// MARK: - Invert the selected notes (the piano roll's Shift-I)
//
// The selected notes turn upside down: the highest becomes the lowest and every note in between
// mirrors across the middle, so a line rising C D E falls E D C over the same span. When every
// selected note is in the project's scale the mirror counts scale steps, so the notes stay in key;
// otherwise it counts semitones and keeps the exact shape. Only pitch changes, only on selected
// notes; starts, lengths, velocities, ids and every other note stay. A single note never moves.

enum NoteFlip {
    /// The new pitch of every selected note that moves (by id).
    static func pitches(_ notes: [MidiNote], selected: Set<UUID>, mask: UInt16) -> [UUID: Int] {
        let picked = notes.filter { selected.contains($0.id) }
        guard let lo = picked.map(\.pitch).min(), let hi = picked.map(\.pitch).max(), lo < hi else { return [:] }
        var out: [UUID: Int] = [:]
        if mask != 0, picked.allSatisfy({ MusicScale.inScale($0.pitch, mask: mask) }) {
            let scale = (0...127).filter { MusicScale.inScale($0, mask: mask) }
            var index: [Int: Int] = [:]
            for (i, p) in scale.enumerated() { index[p] = i }
            let sum = index[lo]! + index[hi]!
            for n in picked { let to = scale[sum - index[n.pitch]!]; if to != n.pitch { out[n.id] = to } }
        } else {
            for n in picked { let to = lo + hi - n.pitch; if to != n.pitch { out[n.id] = to } }
        }
        return out
    }
}
