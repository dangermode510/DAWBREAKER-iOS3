// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Follow Chord Track (Track Inspector › Follow Chords)
//
// A MIDI track can follow the song's Chord Track as it plays: every note of its regions is moved,
// as it plays and never in the region, to the nearest pitch that fits the chord sounding at the
// note's start.
//   Off           the notes play as written (the default)
//   Chord Tones   the nearest tone of the chord (a melody or pad follows the changes)
//   Roots         the nearest root of the chord (a bass line follows the roots)
// Nearest means fewest semitones; a tie goes down. Notes before the first chord play as written.
// Change a chord on the Chord Track and the following tracks play the new one at once (the
// track's plan is rebuilt), so a part can be written once and the harmony composed over it.
// Keys played live are not moved. Step Sequencer rows (pads) never follow. Pure: tools/trackplayback.

enum ChordFollow: String, Codable, CaseIterable, Identifiable {
    case off = "Off", chordTones = "Chord Tones", roots = "Roots"
    var id: String { rawValue }
}

/// What a following track plays against: each chord's start and its pitch classes.
struct ChordFollowMap: Equatable {
    struct Span: Equatable {
        let beat: Double
        /// Bit c set = pitch class c fits.
        let mask: UInt16
    }
    let spans: [Span]

    /// `chords`: start beat, root (0–11) and the chord's pitch classes above the root. nil when
    /// the mode is Off or there are no chords (nothing to follow).
    init?(mode: ChordFollow, chords: [(beat: Double, root: Int, classes: [Int])]) {
        guard mode != .off, !chords.isEmpty else { return nil }
        spans = chords.sorted { $0.beat < $1.beat }.map { c in
            let root = ((c.root % 12) + 12) % 12
            var m: UInt16 = 1 << UInt16(root)
            if mode == .chordTones { for t in c.classes { m |= 1 << UInt16((root + ((t % 12) + 12) % 12) % 12) } }
            return Span(beat: c.beat, mask: m)
        }
    }

    /// `pitch` moved to the nearest pitch that fits the chord at `beat` (unchanged before the
    /// first chord), kept in 0 … 127.
    func pitch(_ pitch: Int, at beat: Double) -> Int {
        var low = 0, high = spans.count
        while low < high {
            let mid = low + (high - low) / 2
            if spans[mid].beat <= beat + 1e-9 { low = mid + 1 } else { high = mid }
        }
        guard low > 0 else { return pitch }
        let mask = spans[low - 1].mask
        @inline(__always) func fits(_ p: Int) -> Bool { p >= 0 && p <= 127 && mask & (1 << UInt16(p % 12)) != 0 }
        for d in 0...11 {
            if fits(pitch - d) { return pitch - d }
            if fits(pitch + d) { return pitch + d }
        }
        return pitch
    }
}
