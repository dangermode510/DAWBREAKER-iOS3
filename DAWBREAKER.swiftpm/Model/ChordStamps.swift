// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Stamp Chord (the piano roll's chord tool)
//
// The chord list is CPTP's stamp menu, chord for chord (Editors/PianoRoll/RollStampMenu.swift
// before the CPTP port was removed): seven groups of fixed shapes, plus CPTP's "From the key"
// chords (Triad / 7th / 9th / Sus built on the scale degree under the finger, with a voicing).
// The Stamp tool puts the chosen chord down with its root on the row you tap, snapped.

/// How a "From the key" chord is spread (CPTP's Voicing chips).
enum StampVoicing: String, CaseIterable, Identifiable {
    case close = "Close", open = "Open", drop2 = "Drop 2", spread = "Spread"
    var id: String { rawValue }

    /// Re-voices a close chord (ascending pitches). Fewer than three notes stay as they are.
    func voiced(_ close: [Int]) -> [Int] {
        guard close.count >= 3 else { return close }
        var out = close
        switch self {
        case .close: break
        case .open:
            // Root, fifth, then the third (and any extensions) an octave up.
            out = [close[0], close[2], close[1] + 12] + close.dropFirst(3)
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
}

/// CPTP's key-built chord types.
enum StampKeyType: String, CaseIterable, Identifiable {
    case triad = "Triad", seventh = "7th", ninth = "9th", sus = "Sus"
    var id: String { rawValue }
}

/// One stamp: a fixed shape (semitones above the root) or a chord built from the key.
struct StampChord: Equatable, Hashable {
    var name: String
    var intervals: [Int]
    var keyType: StampKeyType? = nil

    static let major = StampChord(name: "Major", intervals: [0, 4, 7])
    static func fromKey(_ t: StampKeyType) -> StampChord { StampChord(name: "Key \(t.rawValue)", intervals: [], keyType: t) }

    struct Group: Identifiable { var title: String; var chords: [StampChord]; var id: String { title } }

    /// CPTP's stamp menu, in its order.
    static let groups: [Group] = [
        Group(title: "Major & Minor", chords: [
            StampChord(name: "Major", intervals: [0, 4, 7]),
            StampChord(name: "Minor", intervals: [0, 3, 7]),
            StampChord(name: "Major (1st inv)", intervals: [0, 3, 8]),
            StampChord(name: "Minor (1st inv)", intervals: [0, 4, 9]),
        ]),
        Group(title: "Sevenths", chords: [
            StampChord(name: "Major 7th", intervals: [0, 4, 7, 11]),
            StampChord(name: "Minor 7th", intervals: [0, 3, 7, 10]),
            StampChord(name: "Dominant 7th", intervals: [0, 4, 7, 10]),
            StampChord(name: "Minor 7♭5", intervals: [0, 3, 6, 10]),
            StampChord(name: "Diminished 7th", intervals: [0, 3, 6, 9]),
            StampChord(name: "Minor-major 7th", intervals: [0, 3, 7, 11]),
        ]),
        Group(title: "Extended", chords: [
            StampChord(name: "9th", intervals: [0, 4, 7, 10, 14]),
            StampChord(name: "Major 9th", intervals: [0, 4, 7, 11, 14]),
            StampChord(name: "Minor 9th", intervals: [0, 3, 7, 10, 14]),
            StampChord(name: "11th", intervals: [0, 4, 7, 10, 14, 17]),
            StampChord(name: "Minor 11th", intervals: [0, 3, 7, 10, 14, 17]),
            StampChord(name: "13th", intervals: [0, 4, 7, 10, 14, 21]),
            StampChord(name: "Minor 13th", intervals: [0, 3, 7, 10, 14, 21]),
        ]),
        Group(title: "Altered & Symmetric", chords: [
            StampChord(name: "Augmented", intervals: [0, 4, 8]),
            StampChord(name: "Diminished", intervals: [0, 3, 6]),
            StampChord(name: "7♭9", intervals: [0, 4, 7, 10, 13]),
            StampChord(name: "7♯9", intervals: [0, 4, 7, 10, 15]),
            StampChord(name: "Augmented 7th", intervals: [0, 4, 8, 10]),
        ]),
        Group(title: "Suspended", chords: [
            StampChord(name: "sus2", intervals: [0, 2, 7]),
            StampChord(name: "sus4", intervals: [0, 5, 7]),
            StampChord(name: "7sus4", intervals: [0, 5, 7, 10]),
            StampChord(name: "9sus4", intervals: [0, 5, 7, 10, 14]),
        ]),
        Group(title: "Added Tones", chords: [
            StampChord(name: "add9", intervals: [0, 4, 7, 14]),
            StampChord(name: "Minor add9", intervals: [0, 3, 7, 14]),
            StampChord(name: "6th", intervals: [0, 4, 7, 9]),
            StampChord(name: "Minor 6th", intervals: [0, 3, 7, 9]),
            StampChord(name: "6/9", intervals: [0, 4, 7, 9, 14]),
        ]),
        Group(title: "Intervals & Octaves", chords: [
            StampChord(name: "Octave", intervals: [0, 12]),
            StampChord(name: "Two octaves", intervals: [0, 12, 24]),
            StampChord(name: "Fifth", intervals: [0, 7]),
            StampChord(name: "Fifth + octave", intervals: [0, 7, 12]),
            StampChord(name: "Major third", intervals: [0, 4]),
            StampChord(name: "Minor third", intervals: [0, 3]),
            StampChord(name: "Fourth", intervals: [0, 5]),
            StampChord(name: "Major 6th interval", intervals: [0, 9]),
            StampChord(name: "Minor 6th interval", intervals: [0, 8]),
            StampChord(name: "Minor 7th interval", intervals: [0, 10]),
        ]),
    ]

    /// The pitches this stamp puts down with its root on `root` (ascending, 0…127 only).
    /// Scale Lock moves the root into the key first (CPTP did the same).
    func pitches(root: Int, key: MusicalKey, voicing: StampVoicing) -> [Int] {
        var r = root
        let mask = key.mask
        if key.scaleLock { r = MusicScale.snap(r, mask: mask) }
        guard let keyType else { return intervals.map { r + $0 }.filter { (0...127).contains($0) } }
        let scale = key.scale
        let close: [Int]
        let pc = ((r - key.root) % 12 + 12) % 12
        if scale.degrees.count == 7, let d = scale.degrees.firstIndex(of: pc) {
            // Stack thirds through the scale from the tapped degree: the chord the key gives there.
            let steps: [Int]
            switch keyType {
            case .triad: steps = [0, 2, 4]
            case .seventh: steps = [0, 2, 4, 6]
            case .ninth: steps = [0, 2, 4, 6, 8]
            case .sus: steps = [0, 3, 4]
            }
            close = steps.map { r + StampChord.semitones(fromDegree: d, up: $0, scale: scale.degrees) }
        } else {
            // Out of the key, or a scale without seven notes: a chord by semitones, bent into the
            // scale where it has the note (minor third / fifth / minor seventh when it has neither).
            func pick(_ a: Int, _ b: Int) -> Int {
                MusicScale.inScale(r + a, mask: mask) ? a : (MusicScale.inScale(r + b, mask: mask) ? b : a)
            }
            let inKey = MusicScale.inScale(r, mask: mask)
            let third = inKey ? pick(3, 4) : 3, fifth = inKey ? pick(7, 6) : 7, seventh = inKey ? pick(10, 11) : 10
            switch keyType {
            case .triad: close = [0, third, fifth].map { r + $0 }
            case .seventh: close = [0, third, fifth, seventh].map { r + $0 }
            case .ninth: close = [0, third, fifth, seventh, 14].map { r + $0 }
            case .sus: close = [0, 5, fifth].map { r + $0 }
            }
        }
        return voicing.voiced(close).filter { (0...127).contains($0) }
    }

    /// The notes a stamp tap makes: every pitch of the chord starting together at `start`
    /// (content beats, already snapped), all `length` long, at `velocity`.
    func notes(root: Int, start: Double, length: Double, velocity: Int, key: MusicalKey, voicing: StampVoicing) -> [MidiNote] {
        pitches(root: root, key: key, voicing: voicing).map {
            MidiNote(pitch: $0, startBeats: start, lengthBeats: length, velocity: velocity)
        }
    }

    /// How long stamped notes are: one snap step, but never shorter than one bar of the song's
    /// time signature (Tyrone, 2026-11-06: "the stamp tool chords need to be atleast 1 bar long").
    /// A snap longer than a bar keeps its length; the chord can still be trimmed afterwards.
    static func length(snap: Double, beatsPerBar: Double) -> Double { max(snap, beatsPerBar, 1) }

    /// Semitones from scale degree `d` up `up` scale steps (wrapping into the next octaves).
    static func semitones(fromDegree d: Int, up: Int, scale: [Int]) -> Int {
        let n = scale.count
        let target = d + up
        return scale[target % n] + 12 * (target / n) - scale[d]
    }
}
