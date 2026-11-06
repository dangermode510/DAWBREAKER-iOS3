// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Fit to Scale (Tyrone, 2026-11-06, ported from CPTP's ScaleFit.swift)
//
// The piano roll's Fit to Scale: the selected notes (or every note in the region) that are out
// of the project's key move to the nearest note of the scale. Only pitch changes; timing,
// length and velocity stay. Pure, so the self-test (R FIT TO SCALE) runs it on Linux too.
//
// A note exactly between two scale notes (most out-of-key notes) is decided in this order:
//   1) the side that doesn't land on a pitch already sounding at that time;
//   2) the melody's direction: up if the note is higher than the previous note in time order,
//      down if lower;
//   3) otherwise down.
// Afterwards, notes that share a pitch and start (within 2 ticks at 960 per beat) merge into
// one, keeping the later end and the higher velocity.

enum ScaleFit {
    struct Result: Equatable { var notes: [MidiNote]; var moved: Int; var merged: Int }

    /// CPTP's "within 2 ticks" (960 ticks a beat), in beats.
    static let sameStart = 2.0 / 960

    static func fit(_ input: [MidiNote], targets: Set<UUID>, mask: UInt16) -> Result {
        guard mask != 0 else { return Result(notes: input, moved: 0, merged: 0) }
        var notes = input
        let indices = notes.indices.filter { targets.contains(notes[$0].id) }
        func inKey(_ p: Int) -> Bool { MusicScale.inScale(p, mask: mask) }
        var moved = 0
        // Time order, so a melody's previous note is known.
        let order = indices.sorted {
            notes[$0].startBeats != notes[$1].startBeats ? notes[$0].startBeats < notes[$1].startBeats : notes[$0].pitch < notes[$1].pitch
        }
        var previousPitch: Int? = nil
        for i in order {
            let n = notes[i]
            defer { previousPitch = notes[i].pitch }
            guard !inKey(n.pitch) else { continue }
            func taken(_ p: Int) -> Bool {
                notes.indices.contains { j in
                    j != i && notes[j].pitch == p && notes[j].startBeats < n.endBeats && notes[j].endBeats > n.startBeats
                }
            }
            let pick = MusicScale.fitPitch(n.pitch, mask: mask, previous: previousPitch, taken: taken)
            notes[i].pitch = max(0, min(127, pick))
            moved += 1
        }
        // Merge notes that now sit on the same pitch at the same start: the later end, the higher velocity.
        var merged = 0
        var keep = [Bool](repeating: true, count: notes.count)
        let targetIndex = Set(indices)
        for a in notes.indices where keep[a] && targetIndex.contains(a) {
            for b in notes.indices where b != a && keep[b] && notes[b].pitch == notes[a].pitch
                && abs(notes[b].startBeats - notes[a].startBeats) <= sameStart + 1e-9 {
                notes[a].lengthBeats = max(notes[a].lengthBeats, notes[b].endBeats - notes[a].startBeats)
                notes[a].velocity = max(notes[a].velocity, notes[b].velocity)
                keep[b] = false
                merged += 1
            }
        }
        notes = notes.indices.filter { keep[$0] }.map { notes[$0] }
        return Result(notes: notes, moved: moved, merged: merged)
    }

    /// The notice: "Moved N notes into key, merged M doubled", or "Everything is already in key".
    static func notice(_ r: Result) -> String {
        if r.moved == 0 && r.merged == 0 { return "Everything is already in key" }
        return "Moved \(r.moved) note\(r.moved == 1 ? "" : "s") into key" + (r.merged > 0 ? ", merged \(r.merged) doubled" : "")
    }
}
