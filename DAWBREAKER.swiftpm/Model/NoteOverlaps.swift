// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Trim Note End to Remove Overlaps (the piano roll's \ key)
//
// Each target note that is still sounding when a later note starts is cut back so it ends exactly
// where that next note begins: a line plays legato with no two notes on top of each other.
//   • The next note can be any pitch, selected or not (the clip's other notes count too).
//   • Notes struck together (starting within `together` of the chord's first note, one
//     sixty-fourth note, which also covers a loose hand or a short strum) are a chord, never
//     overlaps of each other, so a chord keeps its notes whole and is only cut where the next
//     chord or note starts (`nextChordStarts`, shared with ⇧\ in Model/RollNoteKeys.swift).
//   • Only ends move, and only shorter: starts, pitches, velocities and ids never change, and a
//     note that overlaps nothing is left exactly as it was.
// Pure (no Session, no SwiftUI); the edit is `Session.trimNoteEndsToRemoveOverlaps` (one undo step).

enum NoteOverlaps {
    /// Notes starting this close together are one chord, not an overlap (beats).
    static let together = MidiNote.minimumLengthBeats

    /// Where the next chord starts after each target note's own chord (by id; a note with
    /// nothing after it is left out). Starts are grouped into chords from the earliest: a chord
    /// is every note starting less than `together` after its first note, so a strum or a loose
    /// hand is one chord and all its notes see the same next chord.
    static func nextChordStarts(_ notes: [MidiNote], targets: Set<UUID>) -> [UUID: Double] {
        guard !targets.isEmpty, notes.count > 1 else { return [:] }
        let starts = notes.map(\.startBeats).sorted()
        // The first start of each chord, in time order.
        var chords: [Double] = []
        for s in starts where chords.last.map({ s >= $0 + together - 1e-9 }) ?? true { chords.append(s) }
        var out: [UUID: Double] = [:]
        for n in notes where targets.contains(n.id) {
            // The first chord that starts after this note's start (binary search); this note's
            // own chord is the one before it, so the next chord is the one after that.
            var lo = 0, hi = chords.count
            while lo < hi { let mid = (lo + hi) / 2; if chords[mid] <= n.startBeats + 1e-9 { lo = mid + 1 } else { hi = mid } }
            if lo < chords.count { out[n.id] = chords[lo] }
        }
        return out
    }

    /// The new length of every target note that overlaps the next chord (by id). Notes not in
    /// the result stay as they are.
    static func trimmedLengths(_ notes: [MidiNote], targets: Set<UUID>) -> [UUID: Double] {
        let next = nextChordStarts(notes, targets: targets)
        var out: [UUID: Double] = [:]
        for n in notes {
            guard let at = next[n.id] else { continue }
            if at < n.endBeats - 1e-9 { out[n.id] = at - n.startBeats }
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
