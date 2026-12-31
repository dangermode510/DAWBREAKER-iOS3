// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Piano roll note keys: split, join, mute, repeat, extend ends to the next chord
//
//   ⌘T      Split Notes at Playhead: the selected notes the playhead crosses are cut there (none
//           selected: every note under the playhead). The left piece keeps the note's id; the right
//           piece is a new note with the same pitch, velocity and mute, so it plays its own note-on.
//   ⌘J      Join Selected Notes: selected notes of one pitch become one note, from the first one's
//           start to the last one's end (the first one's id, velocity and mute). A note of that
//           pitch that is not selected and starts in between keeps the two sides apart.
//   ⌃M      Mute / Unmute Selected Notes: any selected note playing → all of them muted; all
//           muted → all play again. A muted note is drawn dimmed and never sounds.
//   ⌘R      Repeat Notes: a copy of the selection goes straight after itself, one selection length
//           later (rounded up to the roll's Snap step, so a groove stays on the grid). The copies
//           become the selection, so pressing again keeps going.
//   ⌥⇧\      Extend Ends to Next Chord (force legato): each selected note ends exactly where the next
//           chord (or single note, any pitch, selected or not) starts: longer or shorter, so every
//           note of a chord ends together on the next chord's start. Notes struck together are a
//           chord (as \), and the last chord, with nothing after it, stays.
//
// Pure (no Session, no SwiftUI); each edit is one undo step in Model/Session+Notes.swift.
// Also run on Linux by tools/rollkeys/check.sh.

enum RollNoteKeys {
    /// Notes this close to a cut or a neighbour count as touching it (beats).
    static let eps = 1e-6

    /// "1 NOTE", "3 NOTES" for the notices.
    static func count(_ n: Int, _ word: String = "NOTE") -> String { "\(n) \(word)\(n == 1 ? "" : "S")" }

    // MARK: ⌘T split at the playhead

    /// The notes ⌘T cuts: the selected ones the beat crosses, or with none selected every note
    /// under it. A note that only starts or ends on the beat has nothing to cut.
    static func splitTargets(_ notes: [MidiNote], selected: Set<UUID>, atContentBeat b: Double) -> Set<UUID> {
        Set(notes.filter { (selected.isEmpty || selected.contains($0.id)) && crosses($0, b) }.map(\.id))
    }

    static func crosses(_ n: MidiNote, _ b: Double) -> Bool { b > n.startBeats + eps && b < n.endBeats - eps }

    /// Every target note cut at `b`; `right` lists the new right-hand pieces' ids.
    static func split(_ notes: [MidiNote], targets: Set<UUID>, atContentBeat b: Double) -> (notes: [MidiNote], right: [UUID]) {
        var out = notes, pieces: [MidiNote] = []
        for i in out.indices where targets.contains(out[i].id) && crosses(out[i], b) {
            var r = out[i]
            r.id = UUID()
            r.startBeats = b
            r.lengthBeats = out[i].endBeats - b
            out[i].lengthBeats = b - out[i].startBeats
            pieces.append(r)
        }
        out.append(contentsOf: pieces)
        return (out, pieces.map(\.id))
    }

    // MARK: ⌘J join

    /// The selected notes joined: per pitch, each run of selected notes (in time order, unbroken
    /// by an unselected note of that pitch) becomes its first note stretched to the run's last end.
    /// `joined` counts the notes that went into another.
    static func join(_ notes: [MidiNote], selected: Set<UUID>) -> (notes: [MidiNote], joined: Int, kept: Set<UUID>) {
        var byPitch: [Int: [Int]] = [:]
        for (i, n) in notes.enumerated() { byPitch[n.pitch, default: []].append(i) }
        var newEnd: [UUID: Double] = [:], gone = Set<UUID>()
        for (_, indices) in byPitch {
            let row = indices.sorted { notes[$0].startBeats != notes[$1].startBeats ? notes[$0].startBeats < notes[$1].startBeats : $0 < $1 }
            var run: [MidiNote] = []
            func close() {
                if run.count > 1, let first = run.first {
                    newEnd[first.id] = run.map(\.endBeats).max()!
                    for n in run.dropFirst() { gone.insert(n.id) }
                }
                run = []
            }
            for i in row {
                if selected.contains(notes[i].id) { run.append(notes[i]) } else { close() }
            }
            close()
        }
        guard !gone.isEmpty else { return (notes, 0, []) }
        var out: [MidiNote] = []
        out.reserveCapacity(notes.count - gone.count)
        for var n in notes where !gone.contains(n.id) {
            if let e = newEnd[n.id] { n.lengthBeats = e - n.startBeats }
            out.append(n)
        }
        return (out, gone.count, Set(newEnd.keys))
    }

    // MARK: ⌃M mute

    /// Ctrl-M: true = the selection gets muted (some selected note still plays), false = all play again.
    static func muting(_ notes: [MidiNote], selected: Set<UUID>) -> Bool {
        notes.contains { selected.contains($0.id) && !$0.isMuted }
    }

    static func setMuted(_ notes: inout [MidiNote], selected: Set<UUID>, _ on: Bool) {
        for i in notes.indices where selected.contains(notes[i].id) { notes[i].muted = on ? true : nil }
    }

    // MARK: ⌘R repeat

    /// How far ⌘R moves the copies: the selection's length (first start to last end), rounded up
    /// to `step` when one is given.
    static func repeatSpan(_ notes: [MidiNote], selected: Set<UUID>, step: Double) -> Double {
        let picked = notes.filter { selected.contains($0.id) }
        guard let lo = picked.map(\.startBeats).min(), let hi = picked.map(\.endBeats).max() else { return 0 }
        let span = hi - lo
        guard step > eps else { return span }
        return max(step, (span / step - 1e-6).rounded(.up) * step)
    }

    /// The copies ⌘R adds (new ids, `span` later), in the selection's order.
    static func repeated(_ notes: [MidiNote], selected: Set<UUID>, span: Double) -> [MidiNote] {
        notes.filter { selected.contains($0.id) }.map { var c = $0; c.id = UUID(); c.startBeats += span; return c }
    }

    // MARK: ⌥⇧\ extend ends to the next chord (force legato)

    /// The new length of every target note whose end is not already where the next chord starts
    /// (by id): longer or shorter, every note of a chord ends on the same beat. Notes with
    /// nothing after them stay.
    static func legatoLengths(_ notes: [MidiNote], targets: Set<UUID>) -> [UUID: Double] {
        var out: [UUID: Double] = [:]
        let next = NoteOverlaps.nextChordStarts(notes, targets: targets)
        for n in notes {
            guard let at = next[n.id] else { continue }
            let length = at - n.startBeats
            if abs(length - n.lengthBeats) > 1e-9 { out[n.id] = length }
        }
        return out
    }

    /// `notes` with the legato lengths applied (same order, same ids).
    static func legato(_ notes: [MidiNote], targets: Set<UUID>) -> (notes: [MidiNote], count: Int) {
        let lengths = legatoLengths(notes, targets: targets)
        guard !lengths.isEmpty else { return (notes, 0) }
        return (notes.map { n in var m = n; if let l = lengths[n.id] { m.lengthBeats = l }; return m }, lengths.count)
    }
}
