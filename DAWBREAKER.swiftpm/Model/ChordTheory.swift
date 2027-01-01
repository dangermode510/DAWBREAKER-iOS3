// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// Shared, pure harmony primitives for the Play Surface, Chord Track, Step Sequencer
// and selected-note names / Roman numerals. No autonomous suggestion, playback or UI state.
// Shape identifiers are persisted by existing chord guides and custom banks.
//
// MARK: Chord shapes

enum ChordFamily: String, Equatable {
    case major, minor, dominant, diminished, halfDiminished, augmented, suspended, power
}

/// One chord shape over a root. `tones` are semitones above the root in voicing order (a ninth is
/// 14); `required` are the pitch classes (0…11 above the root) that must sound for the shape to be
/// read from notes. `level`: 0 triads, power and sus chords; 1 sevenths and sixths; 2 added
/// tones, extensions and altered dominants.
struct ChordShape: Equatable, Hashable {
    let id: String
    let symbol: String
    let tones: [Int]
    let required: [Int]
    let family: ChordFamily
    let level: Int

    /// Pitch classes above the root (0…11), in voicing order, no doubles.
    var classes: [Int] {
        var out: [Int] = []
        for t in tones { let c = t % 12; if !out.contains(c) { out.append(c) } }
        return out
    }
    /// The same as a 12-bit mask (bit i = i semitones above the root).
    var classMask: UInt16 { classes.reduce(UInt16(0)) { $0 | (UInt16(1) << UInt16($1)) } }

    static let major = ChordShape(id: "maj", symbol: "", tones: [0, 4, 7], required: [0, 4, 7], family: .major, level: 0)
    static let minor = ChordShape(id: "min", symbol: "m", tones: [0, 3, 7], required: [0, 3, 7], family: .minor, level: 0)
    static let diminished = ChordShape(id: "dim", symbol: "dim", tones: [0, 3, 6], required: [0, 3, 6], family: .diminished, level: 0)
    static let augmented = ChordShape(id: "aug", symbol: "aug", tones: [0, 4, 8], required: [0, 4, 8], family: .augmented, level: 0)
    static let sus2 = ChordShape(id: "sus2", symbol: "sus2", tones: [0, 2, 7], required: [0, 2, 7], family: .suspended, level: 0)
    static let sus4 = ChordShape(id: "sus4", symbol: "sus4", tones: [0, 5, 7], required: [0, 5, 7], family: .suspended, level: 0)
    static let power = ChordShape(id: "5", symbol: "5", tones: [0, 7, 12], required: [0, 7], family: .power, level: 0)
    static let major7 = ChordShape(id: "maj7", symbol: "maj7", tones: [0, 4, 7, 11], required: [0, 4, 11], family: .major, level: 1)
    static let minor7 = ChordShape(id: "m7", symbol: "m7", tones: [0, 3, 7, 10], required: [0, 3, 10], family: .minor, level: 1)
    static let dominant7 = ChordShape(id: "7", symbol: "7", tones: [0, 4, 7, 10], required: [0, 4, 10], family: .dominant, level: 1)
    static let minorMajor7 = ChordShape(id: "mMaj7", symbol: "mMaj7", tones: [0, 3, 7, 11], required: [0, 3, 11], family: .minor, level: 1)
    static let halfDiminished7 = ChordShape(id: "m7b5", symbol: "m7b5", tones: [0, 3, 6, 10], required: [0, 3, 6, 10], family: .halfDiminished, level: 1)
    static let diminished7 = ChordShape(id: "dim7", symbol: "dim7", tones: [0, 3, 6, 9], required: [0, 3, 6, 9], family: .diminished, level: 1)
    static let major6 = ChordShape(id: "6", symbol: "6", tones: [0, 4, 7, 9], required: [0, 4, 7, 9], family: .major, level: 1)
    static let minor6 = ChordShape(id: "m6", symbol: "m6", tones: [0, 3, 7, 9], required: [0, 3, 7, 9], family: .minor, level: 1)
    static let sevenSus4 = ChordShape(id: "7sus4", symbol: "7sus4", tones: [0, 5, 7, 10], required: [0, 5, 10], family: .suspended, level: 1)
    static let add9 = ChordShape(id: "add9", symbol: "add9", tones: [0, 4, 7, 14], required: [0, 2, 4, 7], family: .major, level: 2)
    static let minorAdd9 = ChordShape(id: "madd9", symbol: "m(add9)", tones: [0, 3, 7, 14], required: [0, 2, 3, 7], family: .minor, level: 2)
    static let major9 = ChordShape(id: "maj9", symbol: "maj9", tones: [0, 4, 7, 11, 14], required: [0, 2, 4, 11], family: .major, level: 2)
    static let minor9 = ChordShape(id: "m9", symbol: "m9", tones: [0, 3, 7, 10, 14], required: [0, 2, 3, 10], family: .minor, level: 2)
    static let dominant9 = ChordShape(id: "9", symbol: "9", tones: [0, 4, 7, 10, 14], required: [0, 2, 4, 10], family: .dominant, level: 2)
    static let sixNine = ChordShape(id: "6/9", symbol: "6/9", tones: [0, 4, 7, 9, 14], required: [0, 2, 4, 9], family: .major, level: 2)
    static let dominant11 = ChordShape(id: "11", symbol: "11", tones: [0, 7, 10, 14, 17], required: [0, 2, 5, 10], family: .dominant, level: 2)
    static let minor11 = ChordShape(id: "m11", symbol: "m11", tones: [0, 3, 7, 10, 14, 17], required: [0, 3, 5, 10], family: .minor, level: 2)
    static let dominant13 = ChordShape(id: "13", symbol: "13", tones: [0, 4, 10, 14, 21], required: [0, 4, 9, 10], family: .dominant, level: 2)
    static let flat9 = ChordShape(id: "7b9", symbol: "7b9", tones: [0, 4, 7, 10, 13], required: [0, 1, 4, 10], family: .dominant, level: 2)
    static let sharp9 = ChordShape(id: "7#9", symbol: "7#9", tones: [0, 4, 7, 10, 15], required: [0, 3, 4, 10], family: .dominant, level: 2)
    static let sharp5 = ChordShape(id: "7#5", symbol: "7#5", tones: [0, 4, 8, 10], required: [0, 4, 8, 10], family: .dominant, level: 2)
    static let flat5 = ChordShape(id: "7b5", symbol: "7b5", tones: [0, 4, 6, 10], required: [0, 4, 6, 10], family: .dominant, level: 2)
    static let altered = ChordShape(id: "7alt", symbol: "7alt", tones: [0, 4, 10, 13, 20], required: [0, 1, 4, 8, 10], family: .dominant, level: 2)

    /// Every supported shape, in the original stable order.
    static let all: [ChordShape] = [
        major, minor, diminished, augmented, sus2, sus4, power,
        major7, minor7, dominant7, minorMajor7, halfDiminished7, diminished7, major6, minor6, sevenSus4,
        add9, minorAdd9, major9, minor9, dominant9, sixNine, dominant11, minor11, dominant13,
        flat9, sharp9, sharp5, flat5, altered,
    ]
}

// MARK: Note names

enum ChordSpelling {
    static let sharps = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
    static let flats = ["C", "Db", "D", "Eb", "E", "F", "Gb", "G", "Ab", "A", "Bb", "B"]

    /// Flat names in keys whose signature has flats (F, Bb, Eb, Ab, Db, Gb major and their
    /// relative minors), sharp names elsewhere.
    static func usesFlats(root: Int, minor: Bool) -> Bool {
        let major = ((minor ? root + 3 : root) % 12 + 12) % 12
        return [5, 10, 3, 8, 1, 6].contains(major)
    }

    /// A project scale reads as minor when it has a minor third and no major third.
    static func minorQuality(_ key: MusicalKey) -> Bool {
        let d = key.scale.degrees
        if d.contains(3) && !d.contains(4) { return true }
        if d.contains(4) { return false }
        return key.minor
    }

    static func name(_ pitchClass: Int, flats: Bool) -> String {
        let pc = ((pitchClass % 12) + 12) % 12
        return flats ? Self.flats[pc] : sharps[pc]
    }
}

// MARK: A recognised chord

struct RecognizedChord: Equatable {
    var root: Int
    var shape: ChordShape
    /// The lowest pitch class sounding.
    var bass: Int
    /// 0 root position, 1 third, 2 fifth, 3 seventh (or sixth) in the bass; -1 = a bass note
    /// outside the chord (a slash chord).
    var inversion: Int
    var score: Double

    var classMask: UInt16 { ChordRecognizer.rotate(shape.classMask, by: root) }

    func name(flats: Bool) -> String {
        let main = ChordSpelling.name(root, flats: flats) + shape.symbol
        return bass == root ? main : main + "/" + ChordSpelling.name(bass, flats: flats)
    }
}

enum ChordRecognizer {
    /// A mask of pitch classes moved up by `n` semitones.
    @inline(__always) static func rotate(_ mask: UInt16, by n: Int) -> UInt16 {
        let k = UInt16(((n % 12) + 12) % 12)
        let wide = UInt32(mask) << UInt32(k)
        return UInt16((wide | (wide >> 12)) & 0xFFF)
    }

    /// Which inversion a bass pitch class makes over a root and shape.
    static func inversion(bass: Int, root: Int, shape: ChordShape) -> Int {
        let i = ((bass - root) % 12 + 12) % 12
        guard shape.classes.contains(i) else { return -1 }
        switch i {
        case 0: return 0
        case 1, 2, 3, 4, 5: return shape.family == .power ? -1 : 1
        case 6, 7, 8: return 2
        default: return 3
        }
    }

    /// The best chord for one event: `weights` per pitch class (how long and hard each sounds),
    /// `bass` the lowest pitch class. Nil when fewer than two pitch classes really sound.
    /// Every root and shape is scored by how much of the sound it explains, minus tones it needs
    /// but doesn't hear, minus a little for complexity; the bass and a strong root tip close calls
    /// (Am7 over A, C6 over C).
    static func recognize(weights: [Double], bass: Int) -> RecognizedChord? {
        guard weights.count == 12 else { return nil }
        let total = weights.reduce(0, +)
        let top = weights.max() ?? 0
        guard total > 1e-9 else { return nil }
        let sounding = weights.filter { $0 > top * 0.08 }.count
        guard sounding >= 2 else { return nil }
        var best: RecognizedChord? = nil
        for root in 0..<12 where weights[root] > 1e-9 {
            for shape in ChordShape.all {
                var ok = true
                for r in shape.required where weights[(root + r) % 12] <= 1e-9 { ok = false; break }
                if !ok { continue }
                var explained = 0.0
                var missing = 0
                for c in shape.classes {
                    let w = weights[(root + c) % 12]
                    explained += w
                    if w <= 1e-9 { missing += 1 }
                }
                var score = explained / total * 10
                score -= Double(missing) * 0.35
                score -= Double(shape.level) * 0.25
                score -= Double(shape.classes.count) * 0.02
                if bass == root { score += 0.6 }
                score += 0.5 * weights[root] / max(top, 1e-9)
                if best == nil || score > best!.score + 1e-9 {
                    best = RecognizedChord(root: root, shape: shape, bass: bass,
                                           inversion: inversion(bass: bass, root: root, shape: shape), score: score)
                }
            }
        }
        return best
    }

    /// Pitch-class weights of some notes: length (beats) × a velocity factor.
    static func weights(of notes: [MidiNote], span: Double? = nil) -> [Double] {
        var w = [Double](repeating: 0, count: 12)
        for n in notes {
            let d = max(0.01, min(n.lengthBeats, span ?? n.lengthBeats))
            let v = 0.6 + 0.4 * Double(max(1, min(127, n.velocity))) / 127
            w[((n.pitch % 12) + 12) % 12] += d * v
        }
        return w
    }
}

// MARK: Chord events in a region

/// One chord in the region: the notes that start it, when it starts and stops (content beats),
/// and what it was read as.
struct ChordEvent: Equatable {
    var start: Double
    /// When its notes stop (the longest of them).
    var end: Double
    /// Pitches, low to high.
    var pitches: [Int]
    var chord: RecognizedChord
    var length: Double { max(0, end - start) }
}

/// The region read as harmony: its chords, and the notes that are melody (not part of a chord).
struct HarmonicReading: Equatable {
    var chords: [ChordEvent] = []
    var melody: [MidiNote] = []
}

enum ChordGrouping {
    /// Notes starting this close together (beats) are struck together (a strum or a loose hand).
    static let strum = 0.125

    /// Reads a region's notes (content beats). Notes starting together form a cluster; a cluster
    /// with three or more pitch classes, or a root and fifth (a power chord), is a chord. Shorter
    /// notes in a chord count for less.
    static func read(_ notes: [MidiNote]) -> HarmonicReading {
        var reading = HarmonicReading()
        guard !notes.isEmpty else { return reading }
        let sorted = notes.sorted { $0.startBeats != $1.startBeats ? $0.startBeats < $1.startBeats : $0.pitch < $1.pitch }
        var i = 0
        while i < sorted.count {
            let first = sorted[i].startBeats
            var cluster: [MidiNote] = []
            while i < sorted.count && sorted[i].startBeats - first <= strum + 1e-9 {
                cluster.append(sorted[i])
                i += 1
            }
            if isChordal(cluster), let chord = recognize(cluster) {
                let pitches = cluster.map(\.pitch).sorted()
                let end = cluster.map(\.endBeats).max() ?? first
                reading.chords.append(ChordEvent(start: first, end: end, pitches: pitches, chord: chord))
            } else {
                reading.melody.append(contentsOf: cluster)
            }
        }
        return reading
    }

    /// Three or more pitch classes, or two a fifth apart (a power chord).
    static func isChordal(_ cluster: [MidiNote]) -> Bool {
        guard cluster.count >= 2 else { return false }
        var mask: UInt16 = 0
        for n in cluster { mask |= UInt16(1) << UInt16(((n.pitch % 12) + 12) % 12) }
        let classes = mask.nonzeroBitCount
        if classes >= 3 { return true }
        guard classes == 2 else { return false }
        for r in 0..<12 where mask & (UInt16(1) << UInt16(r)) != 0 {
            if mask & (UInt16(1) << UInt16((r + 7) % 12)) != 0 { return true }
        }
        return false
    }

    /// The chord a cluster sounds: duration and velocity weighted, its lowest note the bass.
    static func recognize(_ cluster: [MidiNote]) -> RecognizedChord? {
        let longest = cluster.map(\.lengthBeats).max() ?? 1
        let w = ChordRecognizer.weights(of: cluster, span: longest)
        guard let low = cluster.min(by: { $0.pitch < $1.pitch }) else { return nil }
        return ChordRecognizer.recognize(weights: w, bass: ((low.pitch % 12) + 12) % 12)
    }
}

// MARK: Selected note / chord labels (piano roll, no DSP or playback dependency)

struct RollSelectionLabel: Equatable {
    let noteID: UUID
    let text: String
}

enum RollSelectionHarmony {
    // The project's explicit key is always the reference, even with Scale Lock off.
    // Derive seven-note spelling from the tonic letter so e.g. F major uses Bb,
    // and Gb major uses Cb instead of B. MIDI itself stores no accidental spelling.
    static func pitchName(_ pitch: Int, key: MusicalKey) -> String {
        let pc = ((pitch % 12) + 12) % 12
        let root = ((key.root % 12) + 12) % 12
        let flats = ChordSpelling.usesFlats(root: root, minor: ChordSpelling.minorQuality(key))
        let fallback = ChordSpelling.name(pc, flats: flats)
        let degrees = key.scale.degrees
        let interval = (pc - root + 12) % 12
        let letters = Array("CDEFGAB")
        let natural = [0, 2, 4, 5, 7, 9, 11]
        guard degrees.count == 7, let index = degrees.firstIndex(of: interval),
              let tonic = ChordSpelling.name(root, flats: flats).first,
              let first = letters.firstIndex(of: tonic) else { return fallback }
        let letter = (first + index) % 7
        let accidental = ((pc - natural[letter] + 18) % 12) - 6
        guard abs(accidental) <= 2 else { return fallback }
        return String(letters[letter]) + (accidental < 0 ? String(repeating: "b", count: -accidental) : String(repeating: "#", count: accidental))
    }

    static func labels(_ notes: [MidiNote], key: MusicalKey) -> [RollSelectionLabel] {
        guard !notes.isEmpty else { return [] }
        let sorted = notes.sorted {
            $0.startBeats != $1.startBeats ? $0.startBeats < $1.startBeats :
            ($0.pitch != $1.pitch ? $0.pitch < $1.pitch : $0.id.uuidString < $1.id.uuidString)
        }
        var output: [RollSelectionLabel] = []
        var i = 0
        while i < sorted.count {
            let start = sorted[i].startBeats
            var commonEnd = sorted[i].endBeats
            var group = [sorted[i]]
            i += 1
            // Never collapse successive progression chords or non-overlapping melody
            // notes into one chord. A small strum spread is permitted.
            while i < sorted.count, sorted[i].startBeats - start <= ChordGrouping.strum + 1e-9,
                  sorted[i].startBeats < commonEnd - 1e-9 {
                commonEnd = min(commonEnd, sorted[i].endBeats)
                group.append(sorted[i])
                i += 1
            }
            let voicing = group.sorted {
                $0.pitch != $1.pitch ? $0.pitch < $1.pitch : $0.startBeats < $1.startBeats
            }
            let actual = voicing.reduce(UInt16(0)) { $0 | (UInt16(1) << UInt16(($1.pitch % 12 + 12) % 12)) }
            // Give selected pitches equal weight: velocity and length do not rename
            // a selected voicing. Reject unrelated extra tones instead of guessing.
            var weights = [Double](repeating: 0, count: 12)
            for n in voicing { weights[(n.pitch % 12 + 12) % 12] = 1 }
            if ChordGrouping.isChordal(voicing),
               let chord = ChordRecognizer.recognize(weights: weights, bass: (voicing[0].pitch % 12 + 12) % 12),
               actual & ~(chord.classMask | (UInt16(1) << UInt16(chord.bass))) == 0,
               let highest = voicing.last {
                let roman = ChordAnalysis.roman(degree: chord.root - key.root, shape: chord.shape)
                let name = pitchName(chord.root, key: key) + chord.shape.symbol +
                    (chord.bass == chord.root ? "" : "/" + pitchName(chord.bass, key: key))
                output.append(RollSelectionLabel(noteID: highest.id, text: name))
                // For even voicings use the lower of the two middle notes;
                // for a power chord the bottom note receives the degree.
                let middle = voicing[(voicing.count - 1) / 2]
                output.append(RollSelectionLabel(noteID: middle.id, text: roman))
            } else {
                // Unrecognized clusters and melody keep truthful pitch names.
                for n in voicing {
                    output.append(RollSelectionLabel(noteID: n.id, text: pitchName(n.pitch, key: key)))
                }
            }
        }
        return output
    }
}

enum ChordAnalysis {
    static let numerals = ["I", "bII", "II", "bIII", "III", "IV", "bV", "V", "bVI", "VI", "bVII", "VII"]

    /// What follows the numeral for each shape (a minor seventh is ii7, its case says minor).
    static let romanSuffix: [String: String] = [
        "maj": "", "min": "", "5": "5", "dim": "°", "aug": "+", "sus2": "sus2", "sus4": "sus4",
        "maj7": "maj7", "m7": "7", "7": "7", "mMaj7": "(maj7)", "m7b5": "ø7", "dim7": "°7", "6": "6", "m6": "6",
        "7sus4": "7sus4", "add9": "add9", "madd9": "add9", "maj9": "maj9", "m9": "9", "9": "9", "6/9": "6/9",
        "11": "11", "m11": "11", "13": "13", "7b9": "7♭9", "7#9": "7♯9", "7#5": "7♯5", "7b5": "7♭5", "7alt": "7alt",
    ]

    static func roman(degree: Int, shape: ChordShape) -> String {
        var base = numerals[((degree % 12) + 12) % 12].replacingOccurrences(of: "b", with: "♭")
        let lower: Bool
        switch shape.family {
        case .minor, .diminished, .halfDiminished: lower = true
        default: lower = false
        }
        if lower { base = base.lowercased() }
        return base + (romanSuffix[shape.id] ?? shape.symbol)
    }
}
