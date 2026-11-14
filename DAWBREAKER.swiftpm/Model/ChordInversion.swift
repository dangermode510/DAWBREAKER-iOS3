// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Chord inversion: the piano roll's Control-↓ / Control-↑
//
// With a chord selected in the piano roll, Control-↓ turns it to the next inversion down: its
// top note drops below its lowest note, landing on the same note name (an octave down, or two
// when the voicing is wider than an octave). Control-↑ is the mirror: the lowest note goes up
// above the top note. The chord keeps its own notes (no note name changes), so it stays in key
// and on the chord's own tones; starts, lengths and velocities never change. Pressed again it
// keeps walking: C E G → G C E → E G C → C E G an octave down.
//
// A chord with a doubled note name (C E G C) is re-voiced instead: every note steps to the next
// chord tone below (above for Control-↑), so the doubling moves with the inversion and the shape
// stays: C E G C → G C E G → E G C E → C E G C an octave down. (Dropping only the top C would
// just stack two Cs at the bottom.)
//
// Any selected notes invert: whatever is selected is the chord. Notes starting within a strum of
// each other (an eighth of a beat, Chord Assist's ChordGrouping.strum, so a loose hand still
// counts) with two or more different pitches are one chord, so a selected progression turns
// chord by chord and a lone note between them stays. When no two selected notes sound together
// (a melody line, an arpeggio), the whole selection is one chord and turns as one: its top note
// drops below its lowest. A single note never moves. A chord that would leave the 0…127 note
// range is left alone.
//
// Pure: no SwiftUI, no Session. Also run on Linux by tools/chordinversion/check.sh.

enum ChordInversion {
    /// The selected notes' new pitches (by note id) for one press; empty when fewer than two
    /// different pitches are selected (or every chord would leave the note range). `down` = Control-↓.
    static func pitches(_ notes: [MidiNote], down: Bool) -> [UUID: Int] {
        var out: [UUID: Int] = [:]
        for chord in chords(in: notes) {
            guard let low = chord.map(\.pitch).min(), let high = chord.map(\.pitch).max() else { continue }
            if let moves = revoiced(chord, down: down) {
                for (id, to) in moves { out[id] = to }
                continue
            }
            // Every note sitting on the moving pitch moves (a doubled top or bottom note).
            let from = down ? high : low
            // The same note name just past the other end: an octave, or more for wide voicings.
            let octaves = (high - low) / 12 + 1
            let to = from + (down ? -12 : 12) * octaves
            guard (0...127).contains(to) else { continue }
            for n in chord where n.pitch == from { out[n.id] = to }
        }
        return out
    }

    /// A chord that doubles a note name: every note to the next chord tone below (or above),
    /// all or nothing (nil when nothing is doubled, or a note would leave the note range).
    static func revoiced(_ chord: [MidiNote], down: Bool) -> [UUID: Int]? {
        var mask: UInt16 = 0
        for n in chord { mask |= UInt16(1) << UInt16(((n.pitch % 12) + 12) % 12) }
        // Twins (the same pitch twice) are one voice, not a doubling.
        guard mask.nonzeroBitCount < Set(chord.map(\.pitch)).count else { return nil }
        var out: [UUID: Int] = [:]
        for n in chord {
            var to = n.pitch
            repeat { to += down ? -1 : 1 } while (0...127).contains(to) && mask & (UInt16(1) << UInt16(to % 12)) == 0
            guard (0...127).contains(to) else { return nil }
            out[n.id] = to
        }
        return out
    }

    /// The chords among `notes`: every cluster (notes starting within a strum of the cluster's
    /// first) with two or more pitches; with none, the whole selection when it has two or more
    /// pitches. Each chord's notes, in time order.
    static func chords(in notes: [MidiNote]) -> [[MidiNote]] {
        let sorted = notes.sorted { $0.startBeats != $1.startBeats ? $0.startBeats < $1.startBeats : $0.pitch < $1.pitch }
        var out: [[MidiNote]] = []
        var i = 0
        while i < sorted.count {
            let first = sorted[i].startBeats
            var cluster: [MidiNote] = []
            while i < sorted.count && sorted[i].startBeats - first <= ChordGrouping.strum + 1e-9 {
                cluster.append(sorted[i])
                i += 1
            }
            if pitchCount(cluster) >= 2 { out.append(cluster) }
        }
        if out.isEmpty && pitchCount(sorted) >= 2 { out = [sorted] }
        return out
    }

    private static func pitchCount(_ notes: [MidiNote]) -> Int { Set(notes.map(\.pitch)).count }

    /// What the flash line calls the result: the first inverted chord's name with its bass
    /// ("C/E"), or how many chords turned.
    static func summary(_ inverted: [[MidiNote]], down: Bool, flats: Bool) -> String {
        let arrow = down ? "↓" : "↑"
        guard inverted.count == 1 else { return "\(inverted.count) CHORDS INVERTED \(arrow)" }
        // Two notes, or notes no chord explains, are named by count.
        guard ChordGrouping.isChordal(inverted[0]), let chord = ChordGrouping.recognize(inverted[0]) else {
            return "\(inverted[0].count) NOTES INVERTED \(arrow)"
        }
        return "CHORD INVERTED \(arrow) · \(chord.name(flats: flats))"
    }
}
