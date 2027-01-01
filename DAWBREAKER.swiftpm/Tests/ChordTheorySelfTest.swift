// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Shared chord recognition and selection labels
// Pure: also runs on the hosted Swift regression runner.

enum ChordTheorySelfTest {
    static func notes(_ pitches: [Int], at start: Double, length: Double = 4, velocity: Int = 100) -> [MidiNote] {
        pitches.map { MidiNote(pitch: $0, startBeats: start, lengthBeats: length, velocity: velocity) }
    }

    static func read(_ pitches: [Int]) -> RecognizedChord? { ChordGrouping.recognize(notes(pitches, at: 0)) }

    static func name(_ pitches: [Int], flats: Bool = false) -> String { read(pitches)?.name(flats: flats) ?? "nil" }

    /// A progression, one chord per `length` beats.
    static func progression(_ chords: [[Int]], length: Double = 4) -> [MidiNote] {
        var out: [MidiNote] = []
        for (i, c) in chords.enumerated() { out += notes(c, at: Double(i) * length, length: length) }
        return out
    }

    static func key(root: Int = 2, minor: Bool = true, lock: Bool = false) -> MusicalKey {
        var k = MusicalKey(); k.root = root; k.minor = minor; k.scaleLock = lock
        return k
    }

    static func run(_ check: (Bool, String) -> Void) {
        readRegressions(check)
        selectionLabels(check)
        savedNotes(check)
    }

    /// Earlier Chord Assist committed ordinary MIDI notes; identity, pitch, velocity and
    /// duration are identical when those notes are read without the retired suggestion feature.
    static func savedNotes(_ check: (Bool, String) -> Void) {
        let oldNotes = notes([60, 64, 67, 71], at: 1.25, length: 2.5, velocity: 87)
            + notes([55, 59, 62, 65], at: 4.5, length: 1.75, velocity: 113)
        guard let data = try? JSONEncoder().encode(oldNotes),
              let recalled = try? JSONDecoder().decode([MidiNote].self, from: data) else {
            check(false, "R CHORD RECALL: existing MIDI notes round-trip as normal note data")
            return
        }
        check(recalled == oldNotes, "R CHORD RECALL: existing chord notes retain IDs, pitches, starts, lengths and velocities")
        check(RollSelectionHarmony.labels(recalled, key: key(root: 0, minor: false)).map(\.text) == ["Cmaj7", "Imaj7", "G7", "V7"],
              "R CHORD RECALL: recalled ordinary chord notes still receive their exact names and Roman numerals")
    }

    static func selectionLabels(_ check: (Bool, String) -> Void) {
        let c = key(root: 0, minor: false)
        let a = notes([57, 60, 64], at: 0)
        let am = RollSelectionHarmony.labels(a, key: c)
        check(am.contains(RollSelectionLabel(noteID: a[2].id, text: "Am")) &&
              am.contains(RollSelectionLabel(noteID: a[1].id, text: "vi")),
              "R SELECTION LABEL: Am above vi on the top/middle notes")
        let sequence = progression([[60,64,67], [55,59,62], [57,60,64], [53,57,60]])
        let marks = RollSelectionHarmony.labels(sequence, key: c).map(\.text)
        check(marks == ["C","I","G","V","Am","vi","F","IV"], "R SELECTION LABEL: progression groups stay separate")
        let g = notes([55,59,62,65], at: 0)
        let seven = RollSelectionHarmony.labels(g, key: c)
        check(seven.contains(RollSelectionLabel(noteID: g[3].id, text: "G7")) &&
              seven.contains(RollSelectionLabel(noteID: g[1].id, text: "V7")), "R SELECTION LABEL: seventh chord, lower middle")
        let bFlat = notes([58], at: 0)
        check(RollSelectionHarmony.labels(bFlat, key: key(root: 5, minor: false)).first?.text == "Bb",
              "R SELECTION LABEL: key-aware flat spelling")
        check(RollSelectionHarmony.labels(bFlat, key: key(root: 4, minor: false)).first?.text == "A#",
              "R SELECTION LABEL: key-aware sharp spelling")
        check(RollSelectionHarmony.pitchName(59, key: key(root: 6, minor: false)) == "Cb",
              "R SELECTION LABEL: diatonic enharmonic spelling")
        let melody = notes([60], at: 0, length: 0.04) + notes([64], at: 0.08, length: 0.04)
        check(RollSelectionHarmony.labels(melody, key: c).map(\.text) == ["C","E"], "R SELECTION LABEL: consecutive melody is not a chord")
        check(RollSelectionHarmony.labels([], key: c).isEmpty, "R SELECTION LABEL: no selection no labels")
    }

    // MARK: Reading chords

    static func readRegressions(_ check: (Bool, String) -> Void) {
        let cases: [([Int], String)] = [
            ([60, 64, 67], "C"), ([57, 60, 64], "Am"), ([59, 62, 65], "Bdim"), ([60, 64, 68], "Caug"),
            ([60, 62, 67], "Csus2"), ([60, 65, 67], "Csus4"), ([48, 55, 60], "C5"),
            ([60, 64, 67, 71], "Cmaj7"), ([62, 65, 69, 72], "Dm7"), ([55, 59, 62, 65], "G7"), ([60, 63, 67, 71], "CmMaj7"),
            ([59, 62, 65, 69], "Bm7b5"), ([59, 62, 65, 68], "Bdim7"), ([60, 64, 67, 69], "C6"), ([57, 60, 64, 67], "Am7"),
            ([60, 64, 67, 71, 74], "Cmaj9"), ([50, 65, 69, 72, 76], "Dm9"), ([43, 59, 62, 65, 69], "G9"),
            ([60, 64, 67, 74], "Cadd9"), ([43, 53, 59, 64], "G13"), ([50, 60, 65, 67, 69, 76], "Dm11"),
            ([43, 59, 65, 68, 75], "G7alt"), ([43, 59, 62, 65, 68], "G7b9"), ([43, 59, 65, 70], "G7#9"),
            ([48, 60, 64, 67, 72, 76], "C"), ([55, 64, 72], "C/G"),
        ]
        for (p, want) in cases {
            check(name(p) == want, "R CHORD READ: \(p) must read \(want), read \(name(p))")
        }
        check(name([53, 56, 60, 63, 67], flats: true) == "Fm9", "R CHORD READ: F Ab C Eb G reads Fm9 (flat names)")
        check(name([61, 65, 68, 72], flats: true) == "Dbmaj7", "R CHORD READ: Db F Ab C reads Dbmaj7")
        // Inversions.
        check(read([64, 67, 72])?.inversion == 1 && name([64, 67, 72]) == "C/E", "R CHORD READ: E G C is C first inversion (C/E)")
        check(read([67, 72, 76])?.inversion == 2, "R CHORD READ: G C E is C second inversion")
        check(read([58, 60, 64, 67])?.inversion == 3 && name([58, 60, 64, 67]) == "C7/A#", "R CHORD READ: Bb under C E G is C7 third inversion")
        check(read([60, 64, 67])?.inversion == 0, "R CHORD READ: root position is inversion 0")
        let slash = read([54, 60, 64, 67])
        check(slash.map { $0.bass == 6 && $0.root == 0 && $0.inversion == -1 } ?? false, "R CHORD READ: C over an F# bass is a slash chord (\(name([54, 60, 64, 67])))")
        check(name([54, 60, 64, 67]) == "C/F#", "R CHORD READ: a slash chord is named root/bass")
        check(name([55, 65, 69, 72]) == "G11", "R CHORD READ: F over a G bass reads as the G eleventh it is")
        // Order, octaves and doublings don't matter.
        check(name([76, 60, 67, 64, 72]) == "C", "R CHORD READ: note order and doublings never change the chord")
        // Grouping: strummed chords, melody kept apart, single notes never chords.
        var strum = notes([60], at: 0) + notes([64], at: 0.04) + notes([67], at: 0.09)
        strum += notes([72], at: 0.5, length: 0.25) + notes([74], at: 1, length: 0.25)
        let r = ChordGrouping.read(strum)
        check(r.chords.count == 1 && r.chords.first?.chord.root == 0 && r.melody.count == 2,
              "R CHORD READ: a strum is one chord and passing melody notes stay melody")
        let line = notes([60], at: 0, length: 1) + notes([64], at: 1, length: 1) + notes([67], at: 2, length: 1)
        check(ChordGrouping.read(line).chords.isEmpty, "R CHORD READ: a melody (an arpeggio one note at a time) is never a chord")
        check(ChordGrouping.read(notes([60, 64], at: 0)).chords.isEmpty, "R CHORD READ: two notes a third apart are not a chord")
        // A short note in a chord counts for less than the held ones.
        let held = notes([60, 64, 67], at: 0) + notes([66], at: 0, length: 0.25)
        check(ChordGrouping.read(held).chords.first?.chord.name(flats: false) == "C", "R CHORD READ: a short grace note doesn't change the held chord")
        // Velocity weighs in: a quiet note is a lighter vote.
        let wLoud = ChordRecognizer.weights(of: notes([60], at: 0, velocity: 127))[0]
        let wSoft = ChordRecognizer.weights(of: notes([60], at: 0, velocity: 10))[0]
        check(wLoud > wSoft, "R CHORD READ: velocity weighs each tone")
    }
}
