// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Ported from CPTP (Can't Play The Piano), Danger Audio's piano roll, with the DAW's transport as the host.
import Foundation

// MARK: - Genre styles for GENERATE (Tyrone, Oct 28)
//
// What the Chords / Melody / Bass generators know about each genre: the progressions producers
// in that lane reach for (from published breakdowns: BeatKey, eMastered, PianoGroove,
// Hooktheory, LANDR, Output, SoundSelection — see Research/genres.md), how the chords are
// voiced, how the 808 moves and how a lead line sits. No artist or producer names in the app.

enum GenStyle: Int, Codable, CaseIterable, Identifiable {
    case rnb, neoSoul, trapRnb, trap, detroit, bayArea
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .rnb: return "R&B"
        case .neoSoul: return "Neo Soul"
        case .trapRnb: return "Trap R&B"
        case .trap: return "Trap"
        case .detroit: return "Detroit"
        case .bayArea: return "Bay Area"
        }
    }
}

enum ChordQuality {
    case major, minor, dom7, min7, maj7, min9, maj9, min11, dom9, sus2, sus4, halfDim7, dom7b9, add9, maj13, dom13sus
    /// Semitones above the chord root.
    var intervals: [Int] {
        switch self {
        case .major: return [0, 4, 7]
        case .minor: return [0, 3, 7]
        case .dom7: return [0, 4, 7, 10]
        case .min7: return [0, 3, 7, 10]
        case .maj7: return [0, 4, 7, 11]
        case .min9: return [0, 3, 7, 10, 14]
        case .maj9: return [0, 4, 7, 11, 14]
        case .min11: return [0, 3, 7, 10, 14, 17]
        case .dom9: return [0, 4, 7, 10, 14]
        case .sus2: return [0, 2, 7]
        case .sus4: return [0, 5, 7]
        case .halfDim7: return [0, 3, 6, 10]
        case .dom7b9: return [0, 4, 7, 10, 13]
        case .add9: return [0, 4, 7, 14]
        case .maj13: return [0, 4, 7, 11, 14, 21]
        case .dom13sus: return [0, 5, 7, 10, 14, 21]
        }
    }
}

/// One chord of a progression: its root in semitones above the key's tonic, and its quality.
struct StyleChord {
    var root: Int
    var quality: ChordQuality
}

struct Progression {
    var name: String
    var minor: Bool                 // written for a minor-family key (else major)
    var chords: [StyleChord]
    var barsPerChord: Int = 1
}

/// How a style voices its chords and plays them in time.
struct ChordFeel {
    enum Rhythm { case sustained, stabs([Int]), pulse }   // stabs: 16th positions in a bar
    var octave: Int                 // where the root sits (C4 = 4)
    var rootless: Bool              // leave the root to the bass
    var spread: Bool                // root low, upper notes an octave up
    var rhythm: Rhythm
    var staccato: Bool
    var velocity: Int
}

struct BassFeel {
    enum Pattern { case rootHeld, rootFifth, tresillo, bounce, melodic, octaveAccent, longSlide }
    var octave: Int                 // 1 = C1 region
    var patterns: [Pattern]
    var velocity: Int
}

struct MelodyFeel {
    var low: Int, high: Int         // MIDI range
    var pentatonic: Bool            // stay on the minor / major pentatonic
    var density: Double             // notes per beat, roughly
    var chromaticApproach: Double   // chance a note is reached from a half step below
    var repeatMotif: Bool           // bars 3-4 repeat bars 1-2
    var stepBias: Double            // chance of a step vs a leap
    var velocity: Int
}

enum StyleBook {
    // Intervals above the tonic: i=0  II=2  III=3  iv=5  v/V=7  VI=8  VII=10  (minor); I=0 ii=2 iii=4 IV=5 V=7 vi=9 (major)

    static func progressions(_ s: GenStyle) -> [Progression] {
        switch s {
        case .rnb: return [
            Progression(name: "Minor 7 vamp", minor: true, chords: [.init(root: 0, quality: .min7), .init(root: 5, quality: .min7)], barsPerChord: 2),
            Progression(name: "VI-VII lift", minor: true, chords: [.init(root: 0, quality: .min9), .init(root: 8, quality: .maj7), .init(root: 10, quality: .dom7), .init(root: 0, quality: .min9)]),
            Progression(name: "Dorian vamp", minor: true, chords: [.init(root: 0, quality: .min7), .init(root: 5, quality: .dom7)], barsPerChord: 2),
            Progression(name: "Chromatic walk", minor: true, chords: [.init(root: 0, quality: .min7), .init(root: 11, quality: .min7), .init(root: 8, quality: .maj7), .init(root: 7, quality: .dom7)]),
            Progression(name: "Between the sheets", minor: true, chords: [.init(root: 8, quality: .maj9), .init(root: 7, quality: .dom7b9), .init(root: 0, quality: .min9), .init(root: 10, quality: .min7)]),
            Progression(name: "Gospel lift", minor: false, chords: [.init(root: 0, quality: .maj7), .init(root: 5, quality: .maj7), .init(root: 7, quality: .dom9), .init(root: 9, quality: .min7)]),
            Progression(name: "Never lands on I", minor: false, chords: [.init(root: 5, quality: .maj7), .init(root: 2, quality: .min9), .init(root: 4, quality: .min7), .init(root: 9, quality: .min7)]),
            Progression(name: "iii IV ii", minor: false, chords: [.init(root: 4, quality: .min7), .init(root: 5, quality: .maj7), .init(root: 2, quality: .min7), .init(root: 5, quality: .maj7)]),
        ]
        case .neoSoul: return [
            Progression(name: "Dorian m9 vamp", minor: true, chords: [.init(root: 0, quality: .min9), .init(root: 5, quality: .maj9)], barsPerChord: 2),
            Progression(name: "Minor ii-V-i", minor: true, chords: [.init(root: 0, quality: .min9), .init(root: 0, quality: .min9), .init(root: 2, quality: .halfDim7), .init(root: 7, quality: .dom7b9)]),
            Progression(name: "Clusters", minor: true, chords: [.init(root: 0, quality: .min11), .init(root: 10, quality: .min9), .init(root: 8, quality: .maj13), .init(root: 5, quality: .min11)]),
            Progression(name: "Bittersweet major", minor: false, chords: [.init(root: 0, quality: .maj9), .init(root: 5, quality: .maj9), .init(root: 4, quality: .min7), .init(root: 10, quality: .maj7)]),
            Progression(name: "Gospel maj9", minor: false, chords: [.init(root: 0, quality: .maj9), .init(root: 5, quality: .maj9), .init(root: 10, quality: .maj9), .init(root: 5, quality: .maj9)]),
            Progression(name: "2-5-1 secondary", minor: false, chords: [.init(root: 2, quality: .min9), .init(root: 7, quality: .dom13sus), .init(root: 0, quality: .maj9), .init(root: 9, quality: .dom7)]),
            Progression(name: "Pedal i", minor: true, chords: [.init(root: 0, quality: .min11), .init(root: 5, quality: .min9), .init(root: 0, quality: .min11), .init(root: 2, quality: .halfDim7)]),
        ]
        case .trapRnb: return [
            Progression(name: "Trap soul vamp", minor: true, chords: [.init(root: 0, quality: .min7), .init(root: 10, quality: .major), .init(root: 8, quality: .major), .init(root: 10, quality: .major)]),
            Progression(name: "Two-chord loop", minor: true, chords: [.init(root: 0, quality: .min7), .init(root: 10, quality: .major)], barsPerChord: 2),
            Progression(name: "Minor 9 vamp", minor: true, chords: [.init(root: 0, quality: .min9), .init(root: 5, quality: .min9)], barsPerChord: 2),
            Progression(name: "Four-chord V7", minor: true, chords: [.init(root: 0, quality: .minor), .init(root: 10, quality: .major), .init(root: 8, quality: .major), .init(root: 7, quality: .dom7)]),
            Progression(name: "Brightness lift", minor: true, chords: [.init(root: 0, quality: .min7), .init(root: 8, quality: .maj7), .init(root: 10, quality: .major), .init(root: 0, quality: .min7)]),
            Progression(name: "Suspended drift", minor: true, chords: [.init(root: 0, quality: .minor), .init(root: 0, quality: .sus2), .init(root: 10, quality: .major), .init(root: 8, quality: .major)]),
            Progression(name: "Minor 7 vamp", minor: true, chords: [.init(root: 0, quality: .min7), .init(root: 5, quality: .min7)], barsPerChord: 2),
        ]
        case .trap: return [
            Progression(name: "i VI v i", minor: true, chords: [.init(root: 0, quality: .minor), .init(root: 8, quality: .major), .init(root: 7, quality: .minor), .init(root: 0, quality: .minor)]),
            Progression(name: "i v iv", minor: true, chords: [.init(root: 0, quality: .minor), .init(root: 7, quality: .minor), .init(root: 5, quality: .minor), .init(root: 5, quality: .minor)]),
            Progression(name: "i III V iv", minor: true, chords: [.init(root: 0, quality: .minor), .init(root: 3, quality: .add9), .init(root: 7, quality: .major), .init(root: 5, quality: .min7)]),
            Progression(name: "III i", minor: true, chords: [.init(root: 3, quality: .major), .init(root: 0, quality: .minor)], barsPerChord: 2),
            Progression(name: "i v VI VII", minor: true, chords: [.init(root: 0, quality: .minor), .init(root: 7, quality: .minor), .init(root: 8, quality: .major), .init(root: 10, quality: .major)]),
            Progression(name: "sus2 drift", minor: true, chords: [.init(root: 0, quality: .sus2), .init(root: 0, quality: .minor), .init(root: 8, quality: .add9), .init(root: 8, quality: .add9)]),
            Progression(name: "i VI held", minor: true, chords: [.init(root: 0, quality: .minor), .init(root: 8, quality: .major)], barsPerChord: 2),
            Progression(name: "m7 drift", minor: true, chords: [.init(root: 0, quality: .min7), .init(root: 8, quality: .maj7), .init(root: 7, quality: .min7), .init(root: 7, quality: .sus2)]),
        ]
        case .detroit: return [
            Progression(name: "i VI", minor: true, chords: [.init(root: 0, quality: .minor), .init(root: 8, quality: .major)], barsPerChord: 2),
            Progression(name: "i VII", minor: true, chords: [.init(root: 0, quality: .minor), .init(root: 10, quality: .major)], barsPerChord: 2),
            Progression(name: "i VI VII", minor: true, chords: [.init(root: 0, quality: .minor), .init(root: 0, quality: .minor), .init(root: 8, quality: .major), .init(root: 10, quality: .major)]),
            Progression(name: "i iv", minor: true, chords: [.init(root: 0, quality: .minor), .init(root: 5, quality: .minor)], barsPerChord: 2),
            Progression(name: "i v iv", minor: true, chords: [.init(root: 0, quality: .minor), .init(root: 7, quality: .minor), .init(root: 5, quality: .minor), .init(root: 5, quality: .minor)]),
            Progression(name: "Dark walk", minor: true, chords: [.init(root: 0, quality: .minor), .init(root: 10, quality: .major), .init(root: 8, quality: .major), .init(root: 7, quality: .minor)]),
        ]
        case .bayArea: return [
            Progression(name: "Cruiser m7", minor: true, chords: [.init(root: 0, quality: .min7), .init(root: 5, quality: .min7)], barsPerChord: 2),
            Progression(name: "Cruiser m9", minor: true, chords: [.init(root: 0, quality: .min9), .init(root: 5, quality: .min7)], barsPerChord: 2),
            Progression(name: "Mobb i VI VII", minor: true, chords: [.init(root: 0, quality: .minor), .init(root: 0, quality: .minor), .init(root: 8, quality: .major), .init(root: 10, quality: .major)]),
            Progression(name: "Mobb i iv VII", minor: true, chords: [.init(root: 0, quality: .minor), .init(root: 5, quality: .minor), .init(root: 10, quality: .major), .init(root: 10, quality: .major)]),
            Progression(name: "Dorian cruiser", minor: true, chords: [.init(root: 0, quality: .min7), .init(root: 5, quality: .dom7)], barsPerChord: 2),
            Progression(name: "Stabs", minor: true, chords: [.init(root: 0, quality: .minor), .init(root: 10, quality: .major), .init(root: 8, quality: .major), .init(root: 8, quality: .major)]),
        ]
        }
    }

    static func chordFeel(_ s: GenStyle) -> ChordFeel {
        switch s {
        case .rnb: return ChordFeel(octave: 3, rootless: false, spread: true, rhythm: .sustained, staccato: false, velocity: 80)
        case .neoSoul: return ChordFeel(octave: 4, rootless: true, spread: false, rhythm: .pulse, staccato: false, velocity: 76)
        case .trapRnb: return ChordFeel(octave: 3, rootless: false, spread: false, rhythm: .sustained, staccato: false, velocity: 78)
        case .trap: return ChordFeel(octave: 4, rootless: false, spread: false, rhythm: .stabs([0, 6, 8, 14]), staccato: true, velocity: 92)
        case .detroit: return ChordFeel(octave: 5, rootless: false, spread: false, rhythm: .stabs([0, 2, 4, 6, 8, 10, 12, 14]), staccato: true, velocity: 96)
        case .bayArea: return ChordFeel(octave: 3, rootless: false, spread: false, rhythm: .sustained, staccato: false, velocity: 74)
        }
    }

    static func bassFeel(_ s: GenStyle) -> BassFeel {
        switch s {
        case .rnb: return BassFeel(octave: 1, patterns: [.rootFifth, .melodic], velocity: 96)
        case .neoSoul: return BassFeel(octave: 1, patterns: [.melodic, .rootFifth], velocity: 92)
        case .trapRnb: return BassFeel(octave: 1, patterns: [.longSlide, .rootHeld], velocity: 110)
        case .trap: return BassFeel(octave: 1, patterns: [.tresillo, .tresillo, .rootHeld], velocity: 118)
        case .detroit: return BassFeel(octave: 1, patterns: [.bounce, .bounce, .tresillo], velocity: 120)
        case .bayArea: return BassFeel(octave: 1, patterns: [.octaveAccent, .rootHeld, .tresillo], velocity: 104)
        }
    }

    static func melodyFeel(_ s: GenStyle) -> MelodyFeel {
        switch s {
        case .rnb: return MelodyFeel(low: 60, high: 79, pentatonic: false, density: 1.5, chromaticApproach: 0.08, repeatMotif: false, stepBias: 0.8, velocity: 86)
        case .neoSoul: return MelodyFeel(low: 62, high: 81, pentatonic: false, density: 1.8, chromaticApproach: 0.3, repeatMotif: false, stepBias: 0.7, velocity: 80)
        case .trapRnb: return MelodyFeel(low: 65, high: 84, pentatonic: true, density: 1.2, chromaticApproach: 0.05, repeatMotif: true, stepBias: 0.75, velocity: 88)
        case .trap: return MelodyFeel(low: 67, high: 88, pentatonic: true, density: 2.0, chromaticApproach: 0.0, repeatMotif: true, stepBias: 0.7, velocity: 100)
        case .detroit: return MelodyFeel(low: 72, high: 91, pentatonic: true, density: 0.9, chromaticApproach: 0.05, repeatMotif: true, stepBias: 0.6, velocity: 98)
        case .bayArea: return MelodyFeel(low: 62, high: 79, pentatonic: true, density: 1.0, chromaticApproach: 0.12, repeatMotif: true, stepBias: 0.8, velocity: 84)
        }
    }

    /// Typical tempo for a preset of the style.
    static func tempo(_ s: GenStyle) -> ClosedRange<Double> {
        switch s {
        case .rnb: return 86...100
        case .neoSoul: return 72...92
        case .trapRnb: return 66...82
        case .trap: return 136...156
        case .detroit: return 142...164
        case .bayArea: return 82...96
        }
    }
}
