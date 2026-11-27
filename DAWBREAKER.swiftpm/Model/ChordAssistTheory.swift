// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Chord Assist, part 1: reading the chords in a MIDI region
//
// Pure rules on plain values (no UI, no engine), run on a background queue by
// Model/Session+ChordAssist.swift and checked on Linux by tools/chordassist/check.sh:
//
//   ChordShape       every chord the assistant knows: triads, power chords, sus, sevenths, sixths,
//                    added tones, ninths, elevenths, thirteenths and altered dominants.
//   ChordGrouping    the region's notes cut into chord events: notes that start together (within a
//                    strum) and hold three or more pitch classes (or root + fifth) are a chord; a
//                    single note is melody and never becomes a chord on its own.
//   ChordRecognizer  the best root and shape for an event by pitch-class scoring (octaves, order
//                    and doublings don't matter; each tone counts by how long and how hard it
//                    plays), its bass (inversions and slash chords) and its name.
//   TonalReading     the key the chords sit in: the project key when Scale Lock is on, else found
//                    from all the notes and the chords (never from the first chord alone).
//   ChordInKey       a chord's Roman numeral, harmonic function (tonic / predominant / dominant),
//                    where it comes from (diatonic, secondary dominant, borrowed, chromatic) and
//                    how much tension it carries.

// MARK: Chord shapes

enum ChordFamily: String, Equatable {
    case major, minor, dominant, diminished, halfDiminished, augmented, suspended, power
}

/// One chord shape over a root. `tones` are semitones above the root in voicing order (a ninth is
/// 14); `required` are the pitch classes (0…11 above the root) that must sound for the shape to be
/// read from notes. `level`: 0 triads, power and sus chords; 1 sevenths and sixths; 2 added
/// tones, extensions and altered dominants (Advanced only).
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

    /// Every shape the recogniser tries and the suggestions draw from.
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

    /// A suggested chord's name: lowered degrees (♭VI, ♭VII…) by flats, diminished passing chords
    /// by sharps, everything else by the key's signature.
    static func chordName(root: Int, shape: ChordShape, place: ChordInKey, keyFlats: Bool) -> String {
        var flats = keyFlats
        if place.roman.contains("♭") { flats = true }
        else if shape.family == .diminished && !place.source.isDiatonic { flats = false }
        return name(root, flats: flats) + shape.symbol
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

    /// The same chord (root and pitch classes) whatever its bass.
    func sameHarmony(_ o: RecognizedChord) -> Bool { root == o.root && classMask == o.classMask }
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
    /// Every note's pitch-class weight (chords and melody), for the key.
    var histogram: [Double] = [Double](repeating: 0, count: 12)

    /// The progression is what is being written at its end: no melody note starts at or after the
    /// last chord stops. Notes drawn after the last chord (a melody line being drawn) hide the
    /// assistant until a chord comes again.
    func progressionIsLatest(tolerance: Double = ChordGrouping.strum) -> Bool {
        guard let last = chords.last else { return false }
        return !melody.contains { $0.startBeats >= last.end - tolerance }
    }

    /// Consecutive repeats of the same chord count once (stabs of one chord are one step).
    var steps: [ChordEvent] {
        var out: [ChordEvent] = []
        for e in chords {
            if let l = out.last, l.chord.sameHarmony(e.chord), e.start - l.end < 0.26 {
                out[out.count - 1].end = max(l.end, e.end)
            } else {
                out.append(e)
            }
        }
        return out
    }
}

enum ChordGrouping {
    /// Notes starting this close together (beats) are struck together (a strum or a loose hand).
    static let strum = 0.125

    /// Reads a region's notes (content beats). Notes starting together form a cluster; a cluster
    /// with three or more pitch classes, or a root and fifth (a power chord), is a chord. Shorter
    /// notes in a chord count for less. `recognize` lets the caller cache a cluster's result.
    static func read(_ notes: [MidiNote], recognize: ([MidiNote]) -> RecognizedChord? = ChordGrouping.recognize) -> HarmonicReading {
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
            for n in cluster {
                let d = max(0.01, n.lengthBeats)
                reading.histogram[((n.pitch % 12) + 12) % 12] += d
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

    /// A cluster's cache key: its pitches, lengths (to 1/64 beat) and velocities. Two clusters
    /// with the same key always read as the same chord.
    static func fingerprint(_ cluster: [MidiNote]) -> Int {
        var h = Hasher()
        for n in cluster.sorted(by: { $0.pitch < $1.pitch }) {
            h.combine(n.pitch)
            h.combine(Int((n.lengthBeats * 64).rounded()))
            h.combine(n.velocity)
        }
        return h.finalize()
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
        let flats = ChordSpelling.usesFlats(root: root, minor: TonalReading.minorQuality(key))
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
        let center = TonalCenter(root: key.root, minor: TonalReading.minorQuality(key), mask: key.mask, locked: true, confidence: 1)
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
                let place = ChordAnalysis.place(root: chord.root, shape: chord.shape, in: center)
                let name = pitchName(chord.root, key: key) + chord.shape.symbol +
                    (chord.bass == chord.root ? "" : "/" + pitchName(chord.bass, key: key))
                output.append(RollSelectionLabel(noteID: highest.id, text: name))
                // For even voicings use the lower of the two middle notes;
                // for a power chord the bottom note receives the degree.
                let middle = voicing[(voicing.count - 1) / 2]
                output.append(RollSelectionLabel(noteID: middle.id, text: place.roman))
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

// MARK: The key

/// The key the progression is read in.
struct TonalCenter: Equatable {
    var root: Int
    var minor: Bool
    /// The scale's pitch classes (the project scale when locked; major / natural minor when found).
    var mask: UInt16
    /// From Scale Lock (the user's key), not found from the notes.
    var locked: Bool
    /// 0 … 1: how clearly the notes pointed at this key (1 when locked).
    var confidence: Double

    var flats: Bool { ChordSpelling.usesFlats(root: root, minor: minor) }
    var name: String { ChordSpelling.name(root, flats: flats) + (minor ? " minor" : " major") }
    /// Seven scale degrees (semitones above the root) to build diatonic chords on.
    var degrees: [Int] {
        var out: [Int] = []
        for i in 0..<12 where mask & (UInt16(1) << UInt16((root + i) % 12)) != 0 { out.append(i) }
        if out.count == 7 { return out }
        return minor ? [0, 2, 3, 5, 7, 8, 10] : [0, 2, 4, 5, 7, 9, 11]
    }
}

enum TonalReading {
    static func majorMask(_ root: Int) -> UInt16 { MusicScale.named("major").mask(root: ((root % 12) + 12) % 12) }
    static func minorMask(_ root: Int) -> UInt16 { MusicScale.named("minor").mask(root: ((root % 12) + 12) % 12) }

    /// The key: the project's when Scale Lock is on (the user's key is the reference), otherwise
    /// the best of the 24 major and minor keys for these notes and chords. The project key gets a
    /// small head start, so an unclear handful of notes keeps the key the song is set to.
    static func estimate(_ reading: HarmonicReading, projectKey: MusicalKey) -> TonalCenter {
        let projectMinor = minorQuality(projectKey)
        if projectKey.scaleLock {
            return TonalCenter(root: projectKey.root, minor: projectMinor, mask: projectKey.mask, locked: true, confidence: 1)
        }
        let h = reading.histogram
        guard h.reduce(0, +) > 1e-9 else {
            let m = projectMinor ? minorMask(projectKey.root) : majorMask(projectKey.root)
            return TonalCenter(root: projectKey.root, minor: projectMinor, mask: m, locked: false, confidence: 0)
        }
        let steps = reading.steps
        var scored: [(root: Int, minor: Bool, score: Double)] = []
        for minor in [false, true] {
            for root in 0..<12 {
                var s = KeyProfile.correlation(h, root: root, minor: minor)
                s += 0.6 * chordFit(steps, root: root, minor: minor)
                s += 0.25 * tonicWeight(steps, root: root, minor: minor)
                s += 0.15 * cadenceWeight(steps, root: root, minor: minor)
                // The song's own key leads while there is little to go by.
                if root == projectKey.root && minor == projectMinor { s += 0.06 + 0.15 / Double(max(1, steps.count)) }
                scored.append((root, minor, s))
            }
        }
        scored.sort { $0.score > $1.score }
        let best = scored[0]
        let margin = scored.count > 1 ? best.score - scored[1].score : 1
        let mask = best.minor ? minorMask(best.root) : majorMask(best.root)
        return TonalCenter(root: best.root, minor: best.minor, mask: mask, locked: false, confidence: max(0, min(1, margin * 4)))
    }

    /// A project scale reads as minor when it has a minor third and no major third.
    static func minorQuality(_ key: MusicalKey) -> Bool {
        let d = key.scale.degrees
        if d.contains(3) && !d.contains(4) { return true }
        if d.contains(4) { return false }
        return key.minor
    }

    /// The share of chord time whose every tone is in the key (minor keys allow the raised
    /// seventh of their dominant).
    static func chordFit(_ steps: [ChordEvent], root: Int, minor: Bool) -> Double {
        guard !steps.isEmpty else { return 0 }
        var mask = minor ? minorMask(root) : majorMask(root)
        if minor { mask |= UInt16(1) << UInt16((root + 11) % 12) }
        var inKey = 0.0, total = 0.0
        for e in steps {
            let d = max(0.25, e.length)
            total += d
            if e.chord.classMask & ~mask & 0xFFF == 0 { inKey += d }
        }
        return total > 0 ? inKey / total : 0
    }

    /// The key's own tonic chord sounding (any time, longer counts more; first or last a bit more).
    static func tonicWeight(_ steps: [ChordEvent], root: Int, minor: Bool) -> Double {
        guard !steps.isEmpty else { return 0 }
        var w = 0.0, total = 0.0
        for (i, e) in steps.enumerated() {
            let d = max(0.25, e.length)
            total += d
            guard e.chord.root == root else { continue }
            let fam = e.chord.shape.family
            let fits = minor ? (fam == .minor) : (fam == .major)
            guard fits || fam == .power || fam == .suspended else { continue }
            var bonus = d
            if i == 0 { bonus *= 1.2 }
            if i == steps.count - 1 { bonus *= 1.3 }
            w += bonus
        }
        return min(1, w / max(total, 1e-9))
    }

    /// A dominant (major or seventh on the fifth) followed by the tonic.
    static func cadenceWeight(_ steps: [ChordEvent], root: Int, minor: Bool) -> Double {
        guard steps.count >= 2 else { return 0 }
        var hits = 0.0
        for i in 1..<steps.count {
            let a = steps[i - 1].chord, b = steps[i].chord
            let fifth = (root + 7) % 12
            let dominant = a.root == fifth && (a.shape.family == .dominant || a.shape.family == .major)
            if dominant && b.root == root { hits += 1 }
        }
        return min(1, hits)
    }
}

// MARK: A chord in the key

enum HarmonicFunction: String, Equatable {
    case tonic = "Tonic", predominant = "Predominant", dominant = "Dominant", chromatic = "Chromatic"
}

/// Where a chord comes from, relative to the key.
enum ChordSource: Equatable {
    case diatonic
    /// A dominant seventh on the fifth above a diatonic chord (`target`: semitones above the tonic).
    case secondaryDominant(target: Int)
    /// From the parallel major / minor (modal interchange).
    case borrowed
    /// Outside both: a tritone substitute, a passing diminished chord, a chromatic approach.
    case chromatic

    var isDiatonic: Bool { if case .diatonic = self { return true }; return false }
}

struct ChordInKey: Equatable {
    var roman: String
    var function: HarmonicFunction
    var source: ChordSource
    /// Semitones from the tonic to the root.
    var degree: Int
    /// 0 (home) … 1 (wants to move most).
    var tension: Double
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

    /// The scale's pitch classes plus the raised seventh in minor (its dominant).
    static func keyMask(_ key: TonalCenter) -> UInt16 {
        var m = key.mask
        if key.minor && !key.locked { m |= UInt16(1) << UInt16((key.root + 11) % 12) }
        return m
    }

    /// A chord's place in the key: numeral, function, source and tension.
    static func place(root: Int, shape: ChordShape, in key: TonalCenter) -> ChordInKey {
        let degree = ((root - key.root) % 12 + 12) % 12
        let mask = ChordRecognizer.rotate(shape.classMask, by: root)
        let roman = self.roman(degree: degree, shape: shape)
        let diatonic = mask & ~keyMask(key) & 0xFFF == 0
        let fam = shape.family
        let dominantShape = fam == .dominant || (fam == .suspended && shape.id == "7sus4")
        var source: ChordSource = .diatonic
        if !diatonic {
            let target = ((degree - 7) % 12 + 12) % 12
            let targetInKey = key.degrees.contains(target) && target != 0
            if (dominantShape || fam == .major) && targetInKey && degree != 7 {
                source = .secondaryDominant(target: target)
            } else if mask & ~modalMixture(key) & 0xFFF == 0 {
                source = .borrowed
            } else {
                source = .chromatic
            }
        }
        let function = self.function(degree: degree, shape: shape, source: source, minor: key.minor)
        let tension = self.tension(degree: degree, shape: shape, function: function, source: source)
        return ChordInKey(roman: roman, function: function, source: source, degree: degree, tension: tension)
    }

    /// The modes a borrowed chord commonly comes from: parallel minor / major, dorian, phrygian
    /// (♭II) and mixolydian (♭VII).
    static func modalMixture(_ key: TonalCenter) -> UInt16 {
        let r = key.root
        var m = TonalReading.minorMask(r) | TonalReading.majorMask(r)
        m |= MusicScale.named("dorian").mask(root: ((r % 12) + 12) % 12)
        m |= UInt16(1) << UInt16((r + 1) % 12)
        return m
    }

    static func function(degree: Int, shape: ChordShape, source: ChordSource, minor: Bool) -> HarmonicFunction {
        let fam = shape.family
        switch source {
        case .secondaryDominant: return .dominant
        case .chromatic:
            if fam == .diminished || fam == .dominant { return .dominant }
            return .chromatic
        default: break
        }
        switch degree {
        case 0: return fam == .dominant ? .dominant : .tonic          // I7 heads to IV
        case 3: return minor ? .tonic : .predominant                   // ♭III
        case 4: return .tonic                                          // iii
        case 9: return fam == .minor || fam == .power ? .tonic : .predominant   // vi
        case 8: return .predominant                                    // ♭VI
        case 2, 5, 1: return .predominant                              // ii, IV, ♭II
        case 7, 11: return .dominant                                   // V, vii°
        case 10: return minor ? .dominant : .predominant               // ♭VII
        default: return .chromatic
        }
    }

    static func tension(degree: Int, shape: ChordShape, function: HarmonicFunction, source: ChordSource) -> Double {
        var t: Double
        switch function {
        case .tonic: t = degree == 0 ? 0 : (degree == 9 ? 0.15 : 0.25)
        case .predominant: t = degree == 2 ? 0.42 : 0.36
        case .dominant: t = 0.7
        case .chromatic: t = 0.55
        }
        switch shape.family {
        case .dominant where function == .dominant: t += 0.1
        case .diminished, .halfDiminished: t += 0.12
        case .augmented: t += 0.15
        case .suspended: t += 0.05
        default: break
        }
        if ["7b9", "7#9", "7alt", "7#5", "7b5"].contains(shape.id) { t += 0.12 }
        if case .borrowed = source { t += 0.08 }
        if case .chromatic = source { t += 0.1 }
        return min(1, t)
    }
}
