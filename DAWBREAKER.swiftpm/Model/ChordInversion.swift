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
// What counts as a chord is Chord Assist's rule (Model/ChordAssistTheory.swift › ChordGrouping):
// notes starting within a strum of each other (an eighth of a beat, so a loose hand still
// counts) that sound three or more note names, or a root and fifth. Several chords in the
// selection each turn on their own; selected notes that are not part of a chord stay where they
// are. A chord that would leave the 0…127 note range is left alone.
//
// Pure: no SwiftUI, no Session. Also run on Linux by tools/chordinversion/check.sh.

enum ChordInversion {
    /// The selected notes' new pitches (by note id) for one press; empty when the notes hold no
    /// chord (or every chord would leave the note range). `down` = Control-↓.
    static func pitches(_ notes: [MidiNote], down: Bool) -> [UUID: Int] {
        var out: [UUID: Int] = [:]
        for chord in chords(in: notes) {
            guard let low = chord.map(\.pitch).min(), let high = chord.map(\.pitch).max() else { continue }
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

    /// The chords among `notes`: Chord Assist's clusters (notes starting within a strum of the
    /// cluster's first) that read as a chord. Each chord's notes, in the given order.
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
            if ChordGrouping.isChordal(cluster) { out.append(cluster) }
        }
        return out
    }

    /// What the flash line calls the result: the first inverted chord's name with its bass
    /// ("C/E"), or how many chords turned.
    static func summary(_ inverted: [[MidiNote]], down: Bool, flats: Bool) -> String {
        let arrow = down ? "↓" : "↑"
        guard inverted.count == 1, let chord = ChordGrouping.recognize(inverted[0]) else {
            return "\(inverted.count) CHORDS INVERTED \(arrow)"
        }
        return "CHORD INVERTED \(arrow) · \(chord.name(flats: flats))"
    }
}
