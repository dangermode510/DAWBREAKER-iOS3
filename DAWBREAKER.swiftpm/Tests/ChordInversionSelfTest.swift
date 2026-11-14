// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: chord inversion, Control-↓ / Control-↑ (Model/ChordInversion.swift), R CHORD INVERSION
//
// Pure: no Session, no SwiftUI. Also run on Linux by tools/chordinversion/check.sh. The session
// check (the keys through a real Session, one undo) is in `keyFocusRegressions`.

enum ChordInversionSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        func chord(_ pitches: [Int], at start: Double = 0, length: Double = 1, velocity: Int = 100) -> [MidiNote] {
            pitches.map { MidiNote(pitch: $0, startBeats: start, lengthBeats: length, velocity: velocity) }
        }
        func apply(_ notes: [MidiNote], down: Bool) -> [MidiNote] {
            let moves = ChordInversion.pitches(notes, down: down)
            return notes.map { n in var m = n; if let to = moves[n.id] { m.pitch = to }; return m }
        }
        func sorted(_ notes: [MidiNote]) -> [Int] { notes.map(\.pitch).sorted() }

        // C major, root position (C4 E4 G4).
        let c = chord([60, 64, 67])
        let down1 = apply(c, down: true)
        check(sorted(down1) == [55, 60, 64], "R CHORD INVERSION: Control-↓ drops the top note below: C E G → G C E")
        let down2 = apply(down1, down: true)
        check(sorted(down2) == [52, 55, 60], "R CHORD INVERSION: pressed again it walks on: G C E → E G C")
        check(sorted(apply(down2, down: true)) == [48, 52, 55], "R CHORD INVERSION: three presses give the chord an octave down")
        let up1 = apply(c, down: false)
        check(sorted(up1) == [64, 67, 72], "R CHORD INVERSION: Control-↑ lifts the lowest note above: C E G → E G C")
        check(sorted(apply(down1, down: false)) == [60, 64, 67], "R CHORD INVERSION: Control-↑ undoes Control-↓")

        // Note names never change, so the chord stays in key (D minor: D F A C).
        let dm7 = chord([62, 65, 69, 72])
        let names = { (n: [MidiNote]) in Set(n.map { $0.pitch % 12 }) }
        check(names(apply(dm7, down: true)) == names(dm7) && names(apply(dm7, down: false)) == names(dm7),
              "R CHORD INVERSION: the chord keeps its own note names (stays in key, on chord tones)")
        check(sorted(apply(dm7, down: true)) == [60, 62, 65, 69], "R CHORD INVERSION: a seventh chord turns too (Dm7 → Dm7/C)")

        // Starts, lengths, velocities and ids stay; only pitch changes.
        let varied = [MidiNote(pitch: 60, startBeats: 4, lengthBeats: 2, velocity: 90),
                      MidiNote(pitch: 64, startBeats: 4.05, lengthBeats: 1.5, velocity: 70),
                      MidiNote(pitch: 67, startBeats: 4.1, lengthBeats: 0.5, velocity: 127)]
        let turned = apply(varied, down: true)
        check(zip(varied, turned).allSatisfy { $0.id == $1.id && $0.startBeats == $1.startBeats && $0.lengthBeats == $1.lengthBeats && $0.velocity == $1.velocity },
              "R CHORD INVERSION: starts, lengths and velocities are kept")
        check(turned[2].pitch == 55 && turned[0].pitch == 60, "R CHORD INVERSION: a loosely played chord (within a strum) still counts")

        // A wide voicing: the top note lands below the lowest, two octaves down.
        let wide = chord([48, 55, 64])   // C3 G3 E4
        check(sorted(apply(wide, down: true)) == [40, 48, 55], "R CHORD INVERSION: a voicing wider than an octave goes below the lowest note")

        // Any selected notes invert: two notes, a melody line, an arpeggio. One note never moves.
        check(ChordInversion.pitches(chord([60]), down: true).isEmpty && ChordInversion.pitches(chord([60, 60]), down: true).isEmpty,
              "R CHORD INVERSION: a single note (or one pitch twice) never moves")
        check(sorted(apply(chord([60, 64]), down: true)) == [52, 60] && sorted(apply(chord([60, 64]), down: false)) == [64, 72],
              "R CHORD INVERSION: two notes invert too (C E → E C)")
        let melody = [MidiNote(pitch: 60, startBeats: 0, lengthBeats: 1), MidiNote(pitch: 64, startBeats: 1, lengthBeats: 1),
                      MidiNote(pitch: 67, startBeats: 2, lengthBeats: 1)]
        let line = apply(melody, down: true)
        check(line.map(\.pitch) == [60, 64, 55] && zip(melody, line).allSatisfy { $0.startBeats == $1.startBeats },
              "R CHORD INVERSION: notes one after another invert as one chord (the top note drops below, times kept)")
        check(apply(melody, down: false).map(\.pitch) == [72, 64, 67], "R CHORD INVERSION: Control-↑ lifts a melody's lowest note above")
        check(ChordInversion.pitches(chord([60, 67]), down: true).count == 1, "R CHORD INVERSION: a power chord (root and fifth) turns")
        check(ChordInversion.summary([chord([60, 64])], down: true, flats: false) == "2 NOTES INVERTED ↓",
              "R CHORD INVERSION: notes no chord explains are counted in the flash")

        // Several chords at once; melody notes in the selection stay put.
        let two = chord([60, 64, 67]) + chord([65, 69, 72], at: 4)
        let lone = MidiNote(pitch: 74, startBeats: 2, lengthBeats: 1)
        let moves = ChordInversion.pitches(two + [lone], down: true)
        check(moves.count == 2 && moves[lone.id] == nil && moves[two[2].id] == 55 && moves[two[5].id] == 60,
              "R CHORD INVERSION: each selected chord turns on its own; a lone note stays")

        // A doubled note name re-voices: every note to the next chord tone, the doubling moves along.
        let doubled = chord([60, 64, 67, 72])                  // C E G C
        let dd1 = apply(doubled, down: true)
        check(sorted(dd1) == [55, 60, 64, 67], "R CHORD INVERSION: a doubled root re-voices down: C E G C → G C E G")
        let dd2 = apply(dd1, down: true)
        check(sorted(dd2) == [52, 55, 60, 64] && sorted(apply(dd2, down: true)) == [48, 52, 55, 60],
              "R CHORD INVERSION: pressed again: G C E G → E G C E → C E G C an octave down")
        check(sorted(apply(doubled, down: false)) == [64, 67, 72, 76] && sorted(apply(dd1, down: false)) == [60, 64, 67, 72],
              "R CHORD INVERSION: Control-↑ re-voices up (C E G C → E G C E) and undoes Control-↓")
        check(names(dd1) == names(doubled) && Set(dd1.map(\.id)) == Set(doubled.map(\.id)),
              "R CHORD INVERSION: a re-voiced chord keeps its note names (in key) and its notes")
        check(sorted(apply(chord([60, 64, 67, 67]), down: true)) == [55, 55, 60, 64], "R CHORD INVERSION: a doubled top note moves with its twin")
        check(ChordInversion.pitches(chord([0, 4, 7, 12]), down: true).isEmpty, "R CHORD INVERSION: a re-voice that would leave the note range stays")

        // The note range.
        check(ChordInversion.pitches(chord([2, 6, 9]), down: true).isEmpty && ChordInversion.pitches(chord([120, 124, 127]), down: false).isEmpty,
              "R CHORD INVERSION: a chord that would leave the note range stays")

        // The flash line names the result.
        check(ChordInversion.summary([down1], down: true, flats: false) == "CHORD INVERTED ↓ · C/G",
              "R CHORD INVERSION: the flash names the new chord with its bass (C/G)")
        check(ChordInversion.summary([down1, down2], down: false, flats: false) == "2 CHORDS INVERTED ↑",
              "R CHORD INVERSION: several chords are counted")
    }
}
