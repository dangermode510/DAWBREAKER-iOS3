// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: key and scale of MIDI clips (Model/MidiKeyDetect.swift)
//
// Known answers: chord progressions and riffs in a known key and scale, the bass deciding
// between relative keys, too little to go by, drums left out of a MIDI file, only the notes
// inside a clip counting, and the cache reading a clip again only when its notes change. Pure
// Foundation, so tools/midikey/check.sh runs exactly these lines on Linux.

enum MidiKeySelfTest {

    static func run(_ check: (Bool, String) -> Void) {
        progressions(check)
        scales(check)
        unclear(check)
        window(check)
        cache(check)
    }

    /// Block chords, `beats` each.
    static func chords(_ list: [[Int]], beats: Double = 2) -> [MidiNote] {
        list.enumerated().flatMap { i, chord in chord.map { MidiNote(pitch: $0, startBeats: Double(i) * beats, lengthBeats: beats) } }
    }

    /// One note after another, `beats` each.
    static func line(_ pitches: [Int], beats: Double = 0.5) -> [MidiNote] {
        pitches.enumerated().map { MidiNote(pitch: $1, startBeats: Double($0) * beats, lengthBeats: beats) }
    }

    static func label(_ notes: [MidiNote]) -> String { MidiKeyDetect.key(notes)?.label ?? "nil" }

    static func progressions(_ check: (Bool, String) -> Void) {
        let c = label(chords([[48, 60, 64, 67], [53, 60, 65, 69], [55, 59, 62, 67], [48, 60, 64, 67]]))
        check(c == "C MAJ", "R MIDI KEY: C–F–G–C must read C MAJ (got \(c))")
        let am = label(chords([[45, 57, 60, 64], [50, 57, 62, 65], [52, 56, 59, 64], [45, 57, 60, 64]]))
        check(am == "A HAR", "R MIDI KEY: Am–Dm–E–Am (G# in the E chord) must read A HAR (got \(am))")
        let natural = label(chords([[45, 57, 60, 64], [50, 57, 62, 65], [52, 55, 59, 64], [45, 57, 60, 64]]))
        check(natural == "A MIN", "R MIDI KEY: Am–Dm–Em–Am must read A MIN (got \(natural))")
        // Same notes as C major, but the bass sits on A and the clip ends on Am: the bass decides.
        let relative = label(chords([[45, 60, 64], [41, 60, 65], [48, 55, 64], [43, 59, 62], [45, 60, 64]]))
        check(relative == "A MIN", "R MIDI KEY: Am–F–C–G–Am must read A MIN, not its relative major (got \(relative))")
        let fm = label(chords([[41, 56, 60], [46, 58, 61, 65], [48, 55, 60, 64], [41, 56, 60, 65]]))
        check(fm.hasPrefix("F "), "R MIDI KEY: Fm–Bbm–C–Fm must read F minor (got \(fm))")
        let bb = label(chords([[46, 58, 62, 65], [51, 58, 63, 67], [53, 57, 60, 65], [46, 58, 62, 65]]))
        check(bb == "A# MAJ", "R MIDI KEY: Bb–Eb–F–Bb must read A# MAJ (got \(bb))")
        // A melody alone (no chords): G major, F# on the way up, ending on G.
        let g = label(line([67, 69, 71, 72, 74, 72, 71, 69, 67, 66, 67, 71, 74, 79, 78, 74, 71, 67]))
        check(g == "G MAJ", "R MIDI KEY: a G major melody must read G MAJ (got \(g))")
        // Transposed up a fifth, the same clip reads a fifth up.
        let up = label(chords([[48, 60, 64, 67], [53, 60, 65, 69], [55, 59, 62, 67], [48, 60, 64, 67]].map { $0.map { $0 + 7 } }))
        check(up == "G MAJ", "R MIDI KEY: C–F–G–C up a fifth must read G MAJ (got \(up))")
    }

    static func scales(_ check: (Bool, String) -> Void) {
        // D Dorian: D minor with B natural, over a D drone.
        var dorian = line([62, 64, 65, 67, 69, 71, 72, 74, 72, 71, 69, 67, 65, 64, 62, 71, 69, 71, 62])
        dorian.append(MidiNote(pitch: 38, startBeats: 0, lengthBeats: 4))
        dorian.append(MidiNote(pitch: 38, startBeats: 4, lengthBeats: 4))
        let d = label(dorian)
        check(d == "D DOR", "R MIDI KEY: a D minor line with B natural over a D bass must read D DOR (got \(d))")
        // E minor pentatonic riff.
        var penta = line([64, 67, 69, 71, 74, 76, 74, 71, 69, 67, 64, 67, 64])
        penta.append(MidiNote(pitch: 40, startBeats: 0, lengthBeats: 6))
        let e = label(penta)
        check(e == "E MNP", "R MIDI KEY: E G A B D riff over E must read E MNP (got \(e))")
        // A blues: the pentatonic plus the flat five.
        var blues = line([57, 60, 62, 63, 64, 67, 69, 67, 64, 63, 62, 60, 57])
        blues.append(MidiNote(pitch: 45, startBeats: 0, lengthBeats: 6))
        let a = label(blues)
        check(a == "A BLU", "R MIDI KEY: A C D Eb E G riff over A must read A BLU (got \(a))")
        // Scale lock is never switched on by a clip's key.
        check(MidiKeyDetect.key(chords([[48, 60, 64, 67], [53, 60, 65, 69], [55, 59, 62, 67]]))?.scaleLock == false,
              "R MIDI KEY: a clip's key is a label, never Scale Lock")
    }

    static func unclear(_ check: (Bool, String) -> Void) {
        check(MidiKeyDetect.key([]) == nil, "R MIDI KEY: an empty clip has no key")
        check(MidiKeyDetect.key(line([60, 60, 60, 60, 60, 60])) == nil, "R MIDI KEY: one repeated note (a drum lane) has no key")
        check(MidiKeyDetect.key(line([60, 64, 67])) == nil, "R MIDI KEY: three notes are too few")
        check(MidiKeyDetect.key(line([60, 67, 60, 67, 60, 67])) == nil, "R MIDI KEY: two pitch classes are too few")
        check(MidiKeyDetect.key(line(Array(60..<72))) == nil, "R MIDI KEY: all twelve notes evenly (chromatic) has no key")
        // A MIDI file: drums (channel 10, index 9) are left out.
        let keys = chords([[48, 60, 64, 67], [53, 60, 65, 69], [55, 59, 62, 67], [48, 60, 64, 67]])
        let drums = line([36, 38, 42, 46, 49, 42, 38, 36, 37, 39, 41, 43, 45, 47], beats: 0.25)
        let file = MidiKeyDetect.key(parts: [(channel: 0, notes: keys), (channel: 9, notes: drums + drums + drums)])
        check(file?.label == "C MAJ", "R MIDI KEY: a MIDI file must read its melodic parts only (got \(file?.label ?? "nil"))")
        check(MidiKeyDetect.key(parts: [(channel: 9, notes: drums)]) == nil, "R MIDI KEY: a drums-only MIDI file has no key")
    }

    static func window(_ check: (Bool, String) -> Void) {
        let notes = chords([[48, 60, 64, 67], [53, 60, 65, 69], [55, 59, 62, 67], [48, 60, 64, 67]])
        let heard = MidiKeyDetect.heard(notes, offsetBeats: 2, windowBeats: 4)
        check(heard.count == 8 && heard.allSatisfy { $0.startBeats >= 2 && $0.startBeats < 6 },
              "R MIDI KEY: only the notes inside the clip count (got \(heard.count))")
        check(MidiKeyDetect.heard(notes, offsetBeats: 0, windowBeats: 8).count == notes.count,
              "R MIDI KEY: an untrimmed clip counts every note")
    }

    static func cache(_ check: (Bool, String) -> Void) {
        let cache = MidiKeyCache()
        let id = UUID()
        var notes = chords([[48, 60, 64, 67], [53, 60, 65, 69], [55, 59, 62, 67], [48, 60, 64, 67]])
        let first = cache.key(regionID: id, notes: notes, offsetBeats: 0, windowBeats: 8)
        _ = cache.key(regionID: id, notes: notes, offsetBeats: 0, windowBeats: 8)
        check(first?.label == "C MAJ" && cache.computed == 1, "R MIDI KEY CACHE: an unchanged clip is read once (computed \(cache.computed))")
        for i in notes.indices { notes[i].pitch += 7 }
        let moved = cache.key(regionID: id, notes: notes, offsetBeats: 0, windowBeats: 8)
        check(moved?.label == "G MAJ" && cache.computed == 2, "R MIDI KEY CACHE: changed notes are read again at once (got \(moved?.label ?? "nil"))")
        _ = cache.key(regionID: id, notes: notes, offsetBeats: 2, windowBeats: 4)
        check(cache.computed == 3, "R MIDI KEY CACHE: a trim is read again")
    }
}
