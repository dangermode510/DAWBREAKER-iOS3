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
    ]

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

    @inline(__always) static func inScale(_ pitch: Int, mask: UInt16) -> Bool {
        mask & (1 << UInt16(((pitch % 12) + 12) % 12)) != 0
    }
}

extension MusicalKey {
    var scale: MusicScale { MusicScale.named(scaleID ?? (minor ? "minor" : "major")) }
    var mask: UInt16 { scale.mask(root: root) }
    var rootName: String { MusicalKey.noteNames[max(0, min(11, root))] }
    /// The piano roll's scale highlighting (keyboard and rows): the key's scale while Scale Lock
    /// is on, nothing while it is off (Tyrone, 2026-11-04: Scale Lock turns highlighting on too).
    var highlightMask: UInt16 { scaleLock ? mask : 0 }
}
