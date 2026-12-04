// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Scales
//
// One list for the whole app: the piano roll's key highlighting, Scale Lock on the typing
// keyboard, MIDI keyboards and the Play Surface, and the LCD's key readout all read it.

struct MusicScale: Identifiable, Equatable {
    let id: String
    let name: String
    /// Semitone offsets from the root, ascending, within one octave.
    let degrees: [Int]

    static let all: [MusicScale] = [
        MusicScale(id: "major", name: "Major", degrees: [0, 2, 4, 5, 7, 9, 11]),
        MusicScale(id: "minor", name: "Natural Minor", degrees: [0, 2, 3, 5, 7, 8, 10]),
        MusicScale(id: "harmonic-minor", name: "Harmonic Minor", degrees: [0, 2, 3, 5, 7, 8, 11]),
        MusicScale(id: "melodic-minor", name: "Melodic Minor", degrees: [0, 2, 3, 5, 7, 9, 11]),
        MusicScale(id: "dorian", name: "Dorian", degrees: [0, 2, 3, 5, 7, 9, 10]),
        MusicScale(id: "phrygian", name: "Phrygian", degrees: [0, 1, 3, 5, 7, 8, 10]),
        MusicScale(id: "lydian", name: "Lydian", degrees: [0, 2, 4, 6, 7, 9, 11]),
        MusicScale(id: "mixolydian", name: "Mixolydian", degrees: [0, 2, 4, 5, 7, 9, 10]),
        MusicScale(id: "locrian", name: "Locrian", degrees: [0, 1, 3, 5, 6, 8, 10]),
        MusicScale(id: "major-pentatonic", name: "Major Pentatonic", degrees: [0, 2, 4, 7, 9]),
        MusicScale(id: "minor-pentatonic", name: "Minor Pentatonic", degrees: [0, 3, 5, 7, 10]),
        MusicScale(id: "blues", name: "Blues", degrees: [0, 3, 5, 6, 7, 10]),
        MusicScale(id: "chromatic", name: "Chromatic", degrees: Array(0..<12)),
        // From CPTP's list (2026-11-06). Added after Chromatic so the KEY MAP / TUNE modules'
        // saved SCALE positions keep meaning the same scales.
        MusicScale(id: "whole-tone", name: "Whole Tone", degrees: [0, 2, 4, 6, 8, 10]),
        MusicScale(id: "diminished", name: "Diminished", degrees: [0, 2, 3, 5, 6, 8, 9, 11]),
        MusicScale(id: "phrygian-dominant", name: "Phrygian Dominant", degrees: [0, 1, 4, 5, 7, 8, 10]),
        MusicScale(id: "hungarian-minor", name: "Hungarian Minor", degrees: [0, 2, 3, 6, 7, 8, 11]),
        MusicScale(id: "japanese", name: "Japanese", degrees: [0, 1, 5, 7, 10]),
    ]

    /// Three letters for the LCD's key readout ("D MIN", "C PHD").
    var shortName: String {
        switch id {
        case "minor": return "MIN"
        case "phrygian-dominant": return "PHD"
        case "melodic-minor": return "MEL"
        case "harmonic-minor": return "HAR"
        case "major-pentatonic": return "MJP"
        case "minor-pentatonic": return "MNP"
        default: return String(name.prefix(3)).uppercased()
        }
    }

    static func named(_ id: String) -> MusicScale { all.first { $0.id == id } ?? all[0] }

    /// Bit i set = pitch class i is in the scale (root applied).
    func mask(root: Int) -> UInt16 {
        var m: UInt16 = 0
        for d in degrees { m |= 1 << UInt16((d + root) % 12) }
        return m
    }

    /// Scale Lock: the nearest pitch in the scale (down first on ties, like a keyboard's
    /// white-key fold). Pure, so the audio thread can call it with a precomputed mask.
    @inline(__always) static func snap(_ pitch: Int, mask: UInt16) -> Int {
        guard mask != 0 else { return pitch }
        if mask & (1 << UInt16(pitch % 12)) != 0 { return pitch }
        for step in 1...6 {
            let down = pitch - step
            if down >= 0, mask & (1 << UInt16(down % 12)) != 0 { return down }
            let up = pitch + step
            if up <= 127, mask & (1 << UInt16(up % 12)) != 0 { return up }
        }
        return pitch
    }

    /// Fit to Scale's rule for one note (Model/ScaleFit.swift; also Scale Lock's live notes and
    /// the roll's notes): the nearest scale note; exactly between two, 1) the side `taken` says is
    /// free (not already sounding), 2) the melody's direction from `previous` (up if this note is
    /// higher), 3) down. Pure and allocation-free, so the audio thread calls it too.
    @inline(__always) static func fitPitch(_ pitch: Int, mask: UInt16, previous: Int?, taken: (Int) -> Bool) -> Int {
        guard mask != 0, !inScale(pitch, mask: mask) else { return pitch }
        var down = pitch, up = pitch
        while down > 0 && !inScale(down, mask: mask) { down -= 1 }
        while up < 127 && !inScale(up, mask: mask) { up += 1 }
        let downOK = inScale(down, mask: mask), upOK = inScale(up, mask: mask)
        if downOK && (!upOK || pitch - down < up - pitch) { return down }
        if upOK && (!downOK || up - pitch < pitch - down) { return up }
        let downTaken = taken(down), upTaken = taken(up)
        if downTaken != upTaken { return downTaken ? up : down }
        if let previous, previous != pitch { return pitch > previous ? up : down }
        return down
    }

    @inline(__always) static func inScale(_ pitch: Int, mask: UInt16) -> Bool {
        mask & (1 << UInt16(((pitch % 12) + 12) % 12)) != 0
    }

    /// Map to Whites: a white key's place among the seven white keys (C = 0 … B = 6), or nil
    /// for a black key.
    @inline(__always) static func whiteIndex(pitchClass pc: Int) -> Int? {
        switch pc {
        case 0: return 0
        case 2: return 1
        case 4: return 2
        case 5: return 3
        case 7: return 4
        case 9: return 5
        case 11: return 6
        default: return nil
        }
    }

    /// The semitone offset from the root of the scale's `step`th note (0 = the root), read
    /// straight from the mask so the audio thread needs no array.
    @inline(__always) static func degreeOffset(_ step: Int, mask: UInt16, root: Int) -> Int {
        var seen = 0
        for offset in 0..<12 where mask & (1 << UInt16((root + offset) % 12)) != 0 {
            if seen == step { return offset }
            seen += 1
        }
        return 0
    }

    /// What a live key press plays while Scale Lock is on (pure; the audio thread calls it):
    ///   • Map to Whites: the white keys play the scale's notes in order (C4 plays the root
    ///     nearest middle C, D4 the second note, and so on, wrapping into the next octave after
    ///     the last note), and the black keys play nothing.
    ///   • Reject Out: a note outside the scale plays nothing (and so is never recorded).
    ///   • Otherwise: the note moves to the nearest note in the scale by Fit to Scale's rule: a note
    ///     exactly between two goes to the side not already sounding (`sounding`), then the way
    ///     the melody moved from `previous` (the last key pressed), then down.
    /// nil = rejected. A mask of 0 (Scale Lock off) passes every note through.
    @inline(__always) static func liveNote(_ pressed: Int, mask: UInt16, root: Int, mapToWhites: Bool, rejectOut: Bool,
                                          previous: Int? = nil, sounding: (Int) -> Bool = { _ in false }) -> Int? {
        guard mask != 0 else { return pressed }
        if mapToWhites {
            guard let white = whiteIndex(pitchClass: ((pressed % 12) + 12) % 12) else { return nil }
            let count = mask.nonzeroBitCount
            let rel = (pressed / 12) * 7 + white - 35            // white keys from C4 (MIDI 60)
            let octave = rel >= 0 ? rel / count : -((-rel + count - 1) / count)
            let step = rel - octave * count
            let r = ((root % 12) + 12) % 12
            let base = 60 + (r <= 6 ? r : r - 12)                // the root nearest middle C
            let pitch = base + octave * 12 + degreeOffset(step, mask: mask, root: r)
            return (0...127).contains(pitch) ? pitch : nil
        }
        if inScale(pressed, mask: mask) { return pressed }
        return rejectOut ? nil : fitPitch(pressed, mask: mask, previous: previous, taken: sounding)
    }
}

extension MusicScale {
    /// The pitches a move drag puts its notes on (Scale Lock: snapped). Used for the move itself
    /// and for when the move is heard again: it retriggers only when these change.
    /// Scale Lock (2026-11-13): a note dragged up lands on the next scale note at or above the
    /// row under the finger, dragged down on the next one at or below, so every row of the drag
    /// moves it the way the finger goes and it never sticks on its old pitch. Each note of a
    /// multi-selection snaps the same way, so the chord keeps its shape as closely as the scale
    /// allows. Moved only sideways, a note outside the scale goes to the nearest scale note.
    static func movedPitches(_ pitches: [Int], by dPitch: Int, mask: UInt16) -> [Int] {
        pitches.map { p in
            let q = max(0, min(127, p + dPitch))
            guard mask != 0, !inScale(q, mask: mask) else { return q }
            guard dPitch != 0 else { return fitPitch(q, mask: mask, previous: nil, taken: { _ in false }) }
            return directedPitch(q, up: dPitch > 0, mask: mask)
        }
    }

    /// The scale note at or above (`up`) or at or below `pitch`, inside MIDI range; the other way
    /// only when the range runs out first.
    @inline(__always) static func directedPitch(_ pitch: Int, up: Bool, mask: UInt16) -> Int {
        guard mask != 0 else { return pitch }
        let dir = up ? 1 : -1
        var q = pitch
        while (0...127).contains(q) {
            if inScale(q, mask: mask) { return q }
            q += dir
        }
        return fitPitch(pitch, mask: mask, previous: nil, taken: { _ in false })
    }
}

extension MusicalKey {
    var scale: MusicScale { MusicScale.named(scaleID ?? (minor ? "minor" : "major")) }
    var mask: UInt16 { scale.mask(root: root) }
    var rootName: String { MusicalKey.noteNames[max(0, min(11, root))] }
    /// The piano roll's scale highlighting (keyboard and rows): the key's scale while Scale Lock
    /// is on, nothing while it is off (2026-11-04: Scale Lock turns highlighting on too).
    var highlightMask: UInt16 { scaleLock ? mask : 0 }
}
