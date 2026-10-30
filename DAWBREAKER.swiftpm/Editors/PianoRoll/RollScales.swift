// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Ported from CPTP (Can't Play The Piano), Danger Audio's piano roll, with the DAW's transport as the host.
import Foundation

// MARK: - Scales, scale lock and chord stamps

struct MusicScale: Equatable {
    let name: String
    /// Semitones above the root.
    let steps: [Int]

    static let all: [MusicScale] = [
        MusicScale(name: "Major", steps: [0, 2, 4, 5, 7, 9, 11]),
        MusicScale(name: "Natural Minor", steps: [0, 2, 3, 5, 7, 8, 10]),
        MusicScale(name: "Harmonic Minor", steps: [0, 2, 3, 5, 7, 8, 11]),
        MusicScale(name: "Melodic Minor", steps: [0, 2, 3, 5, 7, 9, 11]),
        MusicScale(name: "Dorian", steps: [0, 2, 3, 5, 7, 9, 10]),
        MusicScale(name: "Phrygian", steps: [0, 1, 3, 5, 7, 8, 10]),
        MusicScale(name: "Lydian", steps: [0, 2, 4, 6, 7, 9, 11]),
        MusicScale(name: "Mixolydian", steps: [0, 2, 4, 5, 7, 9, 10]),
        MusicScale(name: "Locrian", steps: [0, 1, 3, 5, 6, 8, 10]),
        MusicScale(name: "Major Pentatonic", steps: [0, 2, 4, 7, 9]),
        MusicScale(name: "Minor Pentatonic", steps: [0, 3, 5, 7, 10]),
        MusicScale(name: "Blues", steps: [0, 3, 5, 6, 7, 10]),
        MusicScale(name: "Whole Tone", steps: [0, 2, 4, 6, 8, 10]),
        MusicScale(name: "Diminished", steps: [0, 2, 3, 5, 6, 8, 9, 11]),
        MusicScale(name: "Phrygian Dominant", steps: [0, 1, 4, 5, 7, 8, 10]),
        MusicScale(name: "Hungarian Minor", steps: [0, 2, 3, 6, 7, 8, 11]),
        MusicScale(name: "Japanese", steps: [0, 1, 5, 7, 10]),
        MusicScale(name: "Chromatic", steps: Array(0..<12)),
    ]

    static let noteNames = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]

    static func named(_ name: String) -> MusicScale {
        all.first { $0.name == name } ?? all[1]
    }

    static func index(of name: String) -> Int {
        all.firstIndex { $0.name == name } ?? 1
    }

    /// Bit per pitch class (relative to C) that is in the scale with this root.
    func mask(root: Int) -> UInt16 {
        var m: UInt16 = 0
        for s in steps { m |= UInt16(1) << UInt16(((s + root) % 12 + 12) % 12) }
        return m
    }

    func contains(_ note: Int, root: Int) -> Bool {
        steps.contains((((note - root) % 12) + 12) % 12)
    }

    /// The nearest note in the scale (a tie goes down).
    func snap(_ note: Int, root: Int) -> Int {
        Self.snap(note, mask: mask(root: root))
    }

    /// The nearest note in a pitch-class mask (what the engine uses on the audio thread).
    @inline(__always)
    static func snap(_ note: Int, mask: UInt16) -> Int {
        guard mask != 0 else { return note }
        func inMask(_ n: Int) -> Bool { mask & (UInt16(1) << UInt16(((n % 12) + 12) % 12)) != 0 }
        if inMask(note) { return note }
        for d in 1...6 {
            if note - d >= 0, inMask(note - d) { return note - d }
            if note + d <= 127, inMask(note + d) { return note + d }
        }
        return note
    }

    /// Scale degree (1 based) of a note, or nil when it isn't in the scale.
    func degree(of note: Int, root: Int) -> Int? {
        let pc = (((note - root) % 12) + 12) % 12
        guard let i = steps.firstIndex(of: pc) else { return nil }
        return i + 1
    }

    /// The MIDI note of a scale degree (1 based, any octave offset by `octave` from the root at C4 = 60).
    func note(degree: Int, root: Int, octave: Int = 4) -> Int {
        let count = steps.count
        let d = degree - 1
        let octaves = Int((Double(d) / Double(count)).rounded(.down))
        let index = ((d % count) + count) % count
        return (octave + 1) * 12 + root + steps[index] + octaves * 12
    }

    /// Moves a note by whole scale steps (used by transpose-in-scale and the generators).
    func step(_ note: Int, by amount: Int, root: Int) -> Int {
        let snapped = snap(note, root: root)
        let pc = (((snapped - root) % 12) + 12) % 12
        guard let index = steps.firstIndex(of: pc) else { return note }
        let base = snapped - pc
        let count = steps.count
        let target = index + amount
        let octaves = Int((Double(target) / Double(count)).rounded(.down))
        let i = ((target % count) + count) % count
        return base + steps[i] + octaves * 12
    }

    static func noteName(_ note: Int) -> String {
        "\(noteNames[((note % 12) + 12) % 12])\(Int((Double(note) / 12).rounded(.down)) - 1)"
    }

    static let lowestNote = 12, highestNote = 120
}

// MARK: Chord stamps

enum ChordBuilder {
    /// Pitches (ascending, in the octave of C4 = 60 for the root) for a chord on a scale degree.
    static func pitches(scale: MusicScale, root: Int, degree: Int, type: ChordType, voicing: Voicing, octave: Int = 4) -> [Int] {
        let base = scale.note(degree: degree, root: root, octave: octave)
        var notes: [Int]
        if scale.steps.count == 7 {
            // Stack thirds through the scale: the chord the key gives on that degree.
            let d = degree
            switch type {
            case .triad: notes = [d, d + 2, d + 4]
            case .seventh: notes = [d, d + 2, d + 4, d + 6]
            case .ninth: notes = [d, d + 2, d + 4, d + 6, d + 8]
            case .sus: notes = [d, d + 3, d + 4]
            }
            notes = notes.map { scale.note(degree: $0, root: root, octave: octave) }
        } else {
            // Other scales: a chord by semitones, bent into the scale where it has a note.
            let third = scale.contains(base + 3, root: root) ? 3 : (scale.contains(base + 4, root: root) ? 4 : 3)
            let fifth = scale.contains(base + 7, root: root) ? 7 : (scale.contains(base + 6, root: root) ? 6 : 7)
            let seventh = scale.contains(base + 10, root: root) ? 10 : (scale.contains(base + 11, root: root) ? 11 : 10)
            switch type {
            case .triad: notes = [0, third, fifth]
            case .seventh: notes = [0, third, fifth, seventh]
            case .ninth: notes = [0, third, fifth, seventh, 14]
            case .sus: notes = [0, 5, fifth]
            }
            notes = notes.map { base + $0 }
        }
        return voiced(notes, voicing)
    }

    static func voiced(_ close: [Int], _ voicing: Voicing) -> [Int] {
        guard close.count >= 3 else { return close }
        var out = close
        switch voicing {
        case .close:
            break
        case .open:
            // Root, fifth, then the third (and any extensions) an octave up.
            out = [close[0], close[2]] + [close[1] + 12] + close.dropFirst(3).map { $0 }
        case .drop2:
            // The second note from the top drops an octave.
            let i = close.count - 2
            out[i] = close[i] - 12
        case .spread:
            // Every other note up an octave, so the chord spans two octaves.
            for i in stride(from: 1, to: close.count, by: 2) { out[i] = close[i] + 12 }
        }
        return out.sorted()
    }

    /// Roman numeral for a degree in a 7-note scale (quality from the stacked triad), or the number.
    static func numeral(scale: MusicScale, degree: Int) -> String {
        let numerals = ["I", "II", "III", "IV", "V", "VI", "VII"]
        let d = ((degree - 1) % 7 + 7) % 7
        guard scale.steps.count == 7 else { return "\(d + 1)" }
        let root = scale.steps[d]
        let third = (scale.steps[(d + 2) % 7] - root + 12) % 12
        let fifth = (scale.steps[(d + 4) % 7] - root + 12) % 12
        let n = numerals[d]
        switch (third, fifth) {
        case (4, 7): return n
        case (3, 7): return n.lowercased()
        case (3, 6): return n.lowercased() + "°"
        case (4, 8): return n + "+"
        default: return n
        }
    }
}
