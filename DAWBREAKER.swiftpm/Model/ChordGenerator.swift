// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - LOCKSMITH (the pop-up window's music; UI/ChordGeneratorWindow.swift)
//
// Makes a chord progression in the project's key and scale, ready to drag onto the tracks as
// a MIDI clip. The progressions come from the factory patterns' chord progressions
// (Model/MIDIPatternLibrary.swift, 1,700 of them, each checked note by note by
// tools/midipatterns): the chosen TYPE (genre) gives the pool, the project's scale picks the
// progressions written in the same mode (or the same family: major or minor), and the chords
// are moved into the project's key. The window's controls then shape it:
//   COLOUR   Triads, 7ths, 9ths or Full (as written: 11ths, 13ths, altered, sus, slash).
//   RHYTHM   Held, Halves, Quarters, 8ths, Stabs, Strum, Arp Up, Arp Up/Down.
//   VOICING  Close, Open (drop 2) or Spread (root low, the rest above), always voice-led so each
//            chord moves to the nearest notes of the next.
//   BASS     adds the chord's bass note (the slash bass when there is one) in the bass octave.
//   OCTAVE, LENGTH (4 or 8 bars), HUMANIZE (timing and velocity, seeded so a clip repeats).
// Every result is pure and repeatable from its settings and seed; nothing here touches the
// Session, so tools/chordgen/check.sh runs it on Linux.

/// One chord symbol read the way a player writes it: "Cm9", "Abmaj7#11", "G7alt", "F/G".
struct GeneratorChord: Equatable {
    /// The symbol as shown (in the project's key).
    let symbol: String
    /// The root's letter name with its accidental: "Ab", "C#".
    let rootName: String
    let root: Int
    let quality: String
    /// Intervals above the root; extensions above the octave (9 = 14, 11 = 17, 13 = 21).
    let intervals: [Int]
    /// The bass note's pitch class (the root unless it is a slash chord).
    let bass: Int
    let bassName: String

    /// Chord qualities and their intervals (the same table as tools/midipatterns/theory.py).
    static let qualities: [String: [Int]] = [
        "": [0, 4, 7], "m": [0, 3, 7], "5": [0, 7], "dim": [0, 3, 6], "aug": [0, 4, 8], "+": [0, 4, 8],
        "sus2": [0, 2, 7], "sus4": [0, 5, 7], "add9": [0, 4, 7, 14], "m(add9)": [0, 3, 7, 14],
        "add4": [0, 4, 5, 7], "6": [0, 4, 7, 9], "m6": [0, 3, 7, 9], "69": [0, 4, 7, 9, 14], "m69": [0, 3, 7, 9, 14],
        "maj7": [0, 4, 7, 11], "maj9": [0, 4, 7, 11, 14], "maj13": [0, 4, 7, 11, 14, 21],
        "maj7#11": [0, 4, 7, 11, 18], "maj9#11": [0, 4, 7, 11, 14, 18], "maj7#5": [0, 4, 8, 11],
        "7": [0, 4, 7, 10], "9": [0, 4, 7, 10, 14], "11": [0, 7, 10, 14, 17], "13": [0, 4, 7, 10, 14, 21],
        "7b9": [0, 4, 7, 10, 13], "7#9": [0, 4, 7, 10, 15], "7#5": [0, 4, 8, 10], "7b13": [0, 4, 7, 10, 20],
        "7#11": [0, 4, 7, 10, 18], "9#11": [0, 4, 7, 10, 14, 18], "13#11": [0, 4, 10, 14, 18, 21],
        "7alt": [0, 4, 10, 15, 20], "7b9b13": [0, 4, 10, 13, 20], "13b9": [0, 4, 10, 13, 21],
        "7sus4": [0, 5, 7, 10], "9sus4": [0, 5, 7, 10, 14], "13sus4": [0, 5, 10, 14, 21],
        "m7": [0, 3, 7, 10], "m9": [0, 3, 7, 10, 14], "m11": [0, 3, 7, 10, 14, 17], "m13": [0, 3, 7, 10, 14, 21],
        "m7add11": [0, 3, 7, 10, 17], "m7b5": [0, 3, 6, 10], "m9b5": [0, 3, 6, 10, 14], "dim7": [0, 3, 6, 9],
        "m(maj7)": [0, 3, 7, 11], "m(maj9)": [0, 3, 7, 11, 14],
    ]

    static let letterPC: [Character: Int] = ["C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11]
    static let letters: [Character] = ["C", "D", "E", "F", "G", "A", "B"]
    static let sharpNames = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
    static let flatNames = ["C", "Db", "D", "Eb", "E", "F", "Gb", "G", "Ab", "A", "Bb", "B"]

    /// A note name's pitch class ("Bb" = 10, "C#" = 1); nil when it is not a note name.
    static func pitchClass(_ name: Substring) -> Int? {
        guard let first = name.first, let pc = letterPC[first] else { return nil }
        var out = pc
        for ch in name.dropFirst() {
            switch ch {
            case "#": out += 1
            case "b": out -= 1
            default: return nil
            }
        }
        return ((out % 12) + 12) % 12
    }

    /// Reads a symbol; nil for anything it does not know.
    static func parse(_ symbol: String) -> GeneratorChord? {
        let parts = symbol.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
        let body = parts[0]
        var i = body.index(after: body.startIndex)
        while i < body.endIndex, body[i] == "#" || body[i] == "b" { i = body.index(after: i) }
        let rootName = body[body.startIndex..<i]
        let quality = String(body[i...])
        guard let root = pitchClass(rootName), let iv = qualities[quality] else { return nil }
        var bass = root, bassName = String(rootName)
        if parts.count > 1 {
            guard let b = pitchClass(parts[1]) else { return nil }
            bass = b
            bassName = String(parts[1])
        }
        return GeneratorChord(symbol: symbol, rootName: String(rootName), root: root, quality: quality,
                              intervals: iv, bass: bass, bassName: bassName)
    }

    /// The symbol moved by `semis`, spelled with flats or sharps.
    static func transpose(_ symbol: String, by semis: Int, flats: Bool) -> String {
        guard let c = parse(symbol) else { return symbol }
        let names = flats ? flatNames : sharpNames
        var out = names[((c.root + semis) % 12 + 12) % 12] + c.quality
        if c.bass != c.root || symbol.contains("/") { out += "/" + names[((c.bass + semis) % 12 + 12) % 12] }
        return out
    }

    func has(_ interval: Int) -> Bool { intervals.contains { $0 % 12 == interval % 12 } }

    /// How many letters above the root an interval is spelled (a third is two letters up, a
    /// sharp ninth one, a flat fifth four, a sharp eleventh three).
    static func letterSteps(_ interval: Int) -> Int {
        switch interval {
        case 0: return 0
        case 1, 2, 13, 14, 15: return 1
        case 3, 4: return 2
        case 5, 17, 18: return 3
        case 6, 7, 8: return 4
        case 9, 20, 21: return 5
        default: return 6          // 10, 11: sevenths
        }
    }

    /// A chord tone spelled from the chord's root letter ("Ab" + major third = "C", "E" + major
    /// third = "G#"); a plain name when the spelling would need a double sharp or flat.
    func spell(_ interval: Int, flats: Bool) -> String {
        let pc = (root + interval) % 12
        guard let rootLetter = rootName.first, let li = GeneratorChord.letters.firstIndex(of: rootLetter) else {
            return (flats ? GeneratorChord.flatNames : GeneratorChord.sharpNames)[pc]
        }
        let letter = GeneratorChord.letters[(li + GeneratorChord.letterSteps(interval)) % 7]
        var diff = (pc - (GeneratorChord.letterPC[letter] ?? 0)) % 12
        if diff > 6 { diff -= 12 }
        if diff < -6 { diff += 12 }
        switch diff {
        case 0: return String(letter)
        case 1: return String(letter) + "#"
        case -1: return String(letter) + "b"
        default: return (flats ? GeneratorChord.flatNames : GeneratorChord.sharpNames)[pc]
        }
    }
}

// MARK: Settings

enum ChordGenColour: String, CaseIterable, Codable, Identifiable {
    case triads = "Triads", sevenths = "7ths", ninths = "9ths", full = "Full"
    var id: String { rawValue }
}

enum ChordGenRhythm: String, CaseIterable, Codable, Identifiable {
    case held = "Held", halves = "Halves", quarters = "Quarters", eighths = "8ths", stabs = "Stabs",
         strum = "Strum", arpUp = "Arp Up", arpUpDown = "Arp Up/Down"
    var id: String { rawValue }
}

enum ChordGenVoicing: String, CaseIterable, Codable, Identifiable {
    case close = "Close", open = "Open", spread = "Spread"
    var id: String { rawValue }
}

/// The window's controls, kept between opens.
struct ChordGeneratorSettings: Codable, Equatable {
    /// The TYPE: one of the factory patterns' genres ("Neo Soul", "Trap" …).
    var genre: String = "Neo Soul"
    var colour: ChordGenColour = .full
    var rhythm: ChordGenRhythm = .held
    var voicing: ChordGenVoicing = .close
    var bass: Bool = true
    /// -1, 0 or +1 octaves from the middle of the keyboard.
    var octave: Int = 0
    /// 4 or 8 bars.
    var bars: Int = 4
    var humanize: Bool = true
    /// Which progression of the pool, and the seed for humanize.
    var seed: UInt64 = 1

    static let barChoices = [4, 8]
    static let octaveRange = -1...1
}

/// A short repeatable random sequence (splitmix64).
struct ChordGenRandom: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

// MARK: Result

/// A generated progression: the clip it makes and the names the sphere shows.
struct GeneratedProgression: Equatable {
    struct Span: Equatable {
        let startBeats: Double
        let lengthBeats: Double
        let chord: GeneratorChord
        /// The chord's notes spelled from its root ("Eb", "G", "Bb", "D").
        let noteNames: [String]
    }
    /// The factory progression it came from (its id), for the window's line and the next pick.
    let sourceID: String
    let spans: [Span]
    let notes: [MidiNote]
    let lengthBeats: Double
    /// One time round the source progression (shorter than `lengthBeats` when it repeats).
    let cycleBeats: Double

    /// The chords as one line: "Ebmaj9 · Cm11 · Fm9 · Bb13".
    var chordLine: String {
        var seen: [String] = []
        for s in spans where s.startBeats < cycleBeats - 1e-9 && seen.last != s.chord.symbol { seen.append(s.chord.symbol) }
        return seen.joined(separator: " · ")
    }

    /// Every chord's note names, in order (the sphere's glyphs).
    var allNoteNames: [String] { spans.flatMap(\.noteNames) }
}

// MARK: The generator

enum ChordGenerator {
    /// The beats in a bar: the factory progressions are all read in four.
    static let beatsPerBar = 4.0
    /// Middle of the chord voicings (E3 … G5 at octave 0) and the bass octave.
    static let voiceLow = 52, voiceHigh = 79
    static let bassLow = 36, bassHigh = 47

    /// The factory patterns' modes that suit a project scale, best first.
    static func modes(for scaleID: String, minor: Bool) -> [String] {
        switch scaleID {
        case "major", "major-pentatonic": return ["major"]
        case "lydian": return ["major"]
        case "mixolydian": return ["mixolydian", "major blues", "major"]
        case "minor", "minor-pentatonic": return ["minor"]
        case "harmonic-minor", "hungarian-minor": return ["harmonic minor", "minor"]
        case "melodic-minor": return ["minor", "harmonic minor"]
        case "dorian": return ["dorian", "minor"]
        case "phrygian", "phrygian-dominant", "locrian", "japanese": return ["phrygian", "harmonic minor", "minor"]
        case "blues": return ["blues", "minor", "dorian"]
        default: return minor ? ["minor"] : ["major"]
        }
    }

    /// Splits a factory key ("C# harmonic minor") into its tonic's pitch class and its mode.
    static func splitKey(_ key: String) -> (tonic: Int, mode: String)? {
        let parts = key.split(separator: " ", maxSplits: 1)
        guard parts.count == 2, let pc = GeneratorChord.pitchClass(parts[0]) else { return nil }
        return (pc, String(parts[1]))
    }

    /// The factory modes that read as major (the rest read as minor).
    static let majorModes: Set<String> = ["major", "mixolydian", "major blues", "lydian"]

    /// Whether a project scale reads as major.
    static func isMajor(scaleID: String, minor: Bool) -> Bool {
        modes(for: scaleID, minor: minor).first.map { majorModes.contains($0) } ?? !minor
    }

    /// The progressions a TYPE offers in a scale: 4/4 chord progressions whose length fits the
    /// clip, written in the scale's mode (the exact mode when it has enough, else the scale's
    /// family), each progression once. A TYPE with few in that family also offers the other
    /// family's, played from the relative key (a minor progression in a major key starts on its
    /// sixth: the same notes), so every TYPE works in every key.
    static func pool(_ patterns: [MIDIPattern], genre: String, scaleID: String, minor: Bool, bars: Int) -> [MIDIPattern] {
        let wanted = modes(for: scaleID, minor: minor)
        var seen = Set<String>()
        let usable = patterns.filter { p in
            guard p.genre == genre, p.beatsPerBar == 4, p.bars <= bars, bars % p.bars == 0,
                  let prog = p.progression, splitKey(p.key) != nil else { return false }
            // The same chords in the same key appear in a progression and its melody / loop.
            return seen.insert(prog + "|" + p.key).inserted
        }
        let fits = usable.filter { wanted.contains(splitKey($0.key)!.mode) }
        // Prefer the exact mode when it has enough to choose from.
        let exact = fits.filter { splitKey($0.key)?.mode == wanted.first }
        if exact.count >= 6 { return exact }
        if fits.count >= 8 { return fits }
        let major = isMajor(scaleID: scaleID, minor: minor)
        let relative = usable.filter { p in
            let m = splitKey(p.key)!.mode
            return !wanted.contains(m) && majorModes.contains(m) != major && ["major", "minor", "dorian"].contains(m)
        }
        return fits + relative
    }

    /// Where a pattern's tonic goes in the project's key: the project's root, or its relative
    /// (a minor progression in a major key sits on the sixth, a major one in a minor key on the
    /// third).
    static func targetTonic(_ pattern: MIDIPattern, root: Int, scaleID: String, minor: Bool) -> Int {
        guard let k = splitKey(pattern.key) else { return root }
        let patternMajor = majorModes.contains(k.mode)
        let projectMajor = isMajor(scaleID: scaleID, minor: minor)
        if patternMajor == projectMajor { return root }
        return (root + (projectMajor ? 9 : 3)) % 12
    }

    /// Flats or sharps for the project's key (the key signature's way).
    static func usesFlats(root: Int, scaleID: String, minor: Bool) -> Bool {
        // The major key that shares the signature.
        let offset: Int
        switch scaleID {
        case "dorian": offset = 10
        case "phrygian", "phrygian-dominant", "japanese": offset = 8
        case "lydian": offset = 7
        case "mixolydian": offset = 5
        case "locrian": offset = 1
        case "major", "major-pentatonic": offset = 0
        case "minor", "minor-pentatonic", "harmonic-minor", "melodic-minor", "blues", "hungarian-minor": offset = 3
        default: offset = minor ? 3 : 0
        }
        let major = (root + offset) % 12
        // F, Bb, Eb, Ab, Db, Gb (Gb rather than F#).
        return [5, 10, 3, 8, 1, 6].contains(major)
    }

    /// The progression's chord symbols per bar, moved from the pattern's key into the project's.
    static func bars(of progression: String, from key: String, toRoot root: Int, flats: Bool) -> [[String]] {
        let tonic = splitKey(key)?.tonic ?? 0
        var semis = (root - tonic) % 12
        if semis < 0 { semis += 12 }
        return progression.split(separator: "|").map { bar in
            bar.split(separator: " ").map { GeneratorChord.transpose(String($0), by: semis, flats: flats) }
        }
    }

    /// The chord's intervals for a COLOUR: Triads keep the root, third (or sus) and fifth; 7ths
    /// add the seventh (a sixth chord stays a sixth); 9ths add the ninth; Full is as written.
    static func colour(_ c: GeneratorChord, _ colour: ChordGenColour) -> [Int] {
        let iv = c.intervals
        switch colour {
        case .full:
            return iv
        case .ninths:
            let kept = iv.filter { $0 <= 15 }
            return kept.count >= 3 ? kept : iv
        case .sevenths:
            let kept = iv.filter { $0 < 12 }
            // An altered chord written without its fifth gets one back for a full seventh chord.
            return kept.count >= 3 ? kept : (kept + [7]).sorted()
        case .triads:
            // An eleventh chord without a third reads as sus4.
            let third = [4, 3, 5, 2].first { iv.contains($0) || ($0 == 5 && iv.contains(17)) }
            let fifth = [7, 6, 8].first { iv.contains($0) } ?? 7
            if c.quality == "5" { return [0, 7] }
            return [0] + (third.map { [$0] } ?? []) + [fifth]
        }
    }

    /// The notes above the bass for a chord: up to five, the plain fifth left out when there are
    /// more (it adds nothing an extension needs), the root left out of colourful chords when the
    /// bass plays it.
    static func upperTones(_ iv: [Int], bassPlaysRoot: Bool) -> [Int] {
        var t = iv
        if t.count > 4, t.contains(7) { t.removeAll { $0 == 7 } }
        if bassPlaysRoot, t.count > 3 { t.removeAll { $0 == 0 } }
        return Array(t.prefix(5))
    }

    /// Every close voicing of the pitch classes with its lowest note in [low, low + 12).
    static func closeVoicings(_ pcs: [Int], low: Int) -> [[Int]] {
        var out: [[Int]] = []
        for rot in 0..<pcs.count {
            let order = Array(pcs[rot...] + pcs[..<rot])
            var base = low
            while ((base % 12) + 12) % 12 != order[0] { base += 1 }
            var notes = [base]
            for pc in order.dropFirst() {
                var n = notes[notes.count - 1] + 1
                while ((n % 12) + 12) % 12 != pc { n += 1 }
                notes.append(n)
            }
            out.append(notes)
        }
        return out
    }

    /// The voicing for a chord, as close to the last one as it can be (each voice moves the least).
    static func voice(_ pcs: [Int], previous: [Int]?, voicing: ChordGenVoicing, low: Int, high: Int) -> [Int] {
        var cands: [[Int]] = []
        for start in [low - 5, low, low + 5] {
            for v in closeVoicings(pcs, low: start) {
                switch voicing {
                case .close:
                    cands.append(v)
                case .open:
                    // Drop 2: the second voice from the top goes down an octave.
                    if v.count >= 4 {
                        var d = v
                        d[d.count - 2] -= 12
                        cands.append(d.sorted())
                    } else {
                        cands.append([v[0], v.count > 2 ? v[2] : v[1], (v.count > 2 ? v[1] : v[0]) + 12].sorted())
                    }
                case .spread:
                    // The lowest note an octave down, the rest above: wide and airy.
                    var d = v
                    d[0] -= 12
                    cands.append(d.sorted())
                }
            }
        }
        let inRange = cands.filter { $0.first! >= low - 12 && $0.last! <= high + 4 }
        let pool = inRange.isEmpty ? cands : inRange
        let centre = Double(low + high) / 2
        func cost(_ c: [Int]) -> Double {
            var k = 0.0
            if let p = previous { k += ChordVoicer.movement(p, c) } else {
                k += abs(Double(c.first! + c.last!) / 2 - centre)
            }
            // Keep the top voice in the middle of the range, and nothing muddy down low.
            k += max(0, Double(c.last! - high)) * 2 + max(0, Double(low - 7 - c.first!)) * 2
            for (a, b) in zip(c, c.dropFirst()) where a < 48 && b - a < 5 { k += 3 }
            return k
        }
        return pool.min { cost($0) < cost($1) } ?? pcs.map { low + $0 }
    }

    /// The hits a RHYTHM plays inside a chord: (start, length) in beats from the bar line grid.
    static func hits(_ rhythm: ChordGenRhythm, start: Double, length: Double) -> [(Double, Double)] {
        let end = start + length
        func grid(_ step: Double, _ len: Double) -> [(Double, Double)] {
            var out: [(Double, Double)] = []
            var t = (start / step).rounded(.up) * step
            if t > start + 1e-6 { out.append((start, min(len, t - start))) }
            while t < end - 1e-6 { out.append((t, min(len, end - t))); t += step }
            return out
        }
        switch rhythm {
        case .held, .strum: return [(start, length)]
        case .halves: return grid(2, 1.9)
        case .quarters: return grid(1, 0.85)
        case .eighths: return grid(0.5, 0.4)
        case .stabs:
            // A syncopated keys figure: 1, the "and" of 2 held, a push into 4.
            let figure: [(Double, Double)] = [(0, 0.5), (1.5, 1.0), (3.25, 0.5)]
            var out: [(Double, Double)] = []
            var bar = (start / beatsPerBar).rounded(.down) * beatsPerBar
            while bar < end - 1e-6 {
                for (o, l) in figure {
                    let t = bar + o
                    if t >= start - 1e-6 && t < end - 1e-6 { out.append((t, min(l, end - t))) }
                }
                bar += beatsPerBar
            }
            // A chord that falls between the figure's hits is struck where it starts.
            if out.first.map({ $0.0 > start + 1e-6 }) ?? true { out.insert((start, min(0.5, length)), at: 0) }
            return out
        case .arpUp, .arpUpDown: return grid(0.5, 0.45)
        }
    }

    /// Builds the progression for `pattern` (a factory chord progression) in the project's key.
    static func make(from pattern: MIDIPattern, settings s: ChordGeneratorSettings,
                     root: Int, scaleID: String, minor: Bool) -> GeneratedProgression {
        let flats = usesFlats(root: root, scaleID: scaleID, minor: minor)
        let perBar = bars(of: pattern.progression ?? pattern.chords.joined(separator: " | "), from: pattern.key, toRoot: targetTonic(pattern, root: root, scaleID: scaleID, minor: minor), flats: flats)
        let repeats = max(1, s.bars / max(1, pattern.bars))
        var spans: [GeneratedProgression.Span] = []
        for r in 0..<repeats {
            for (b, chords) in perBar.enumerated() {
                let barStart = (Double(r * perBar.count + b)) * beatsPerBar
                let each = beatsPerBar / Double(max(1, chords.count))
                for (i, sym) in chords.enumerated() {
                    guard let c = GeneratorChord.parse(sym) else { continue }
                    let iv = colour(c, s.colour)
                    let names = iv.sorted().map { c.spell($0, flats: flats) }
                    var unique: [String] = []
                    for n in names where !unique.contains(n) { unique.append(n) }
                    if c.bass != c.root { unique.insert(c.bassName, at: 0) }
                    spans.append(.init(startBeats: barStart + Double(i) * each, lengthBeats: each, chord: c, noteNames: unique))
                }
            }
        }
        // Two chords in a row that are the same symbol play as one longer chord.
        var merged: [GeneratedProgression.Span] = []
        for sp in spans {
            if let last = merged.last, last.chord.symbol == sp.chord.symbol,
               abs(last.startBeats + last.lengthBeats - sp.startBeats) < 1e-9 {
                merged[merged.count - 1] = .init(startBeats: last.startBeats, lengthBeats: last.lengthBeats + sp.lengthBeats,
                                                 chord: last.chord, noteNames: last.noteNames)
            } else {
                merged.append(sp)
            }
        }
        let shift = 12 * max(ChordGeneratorSettings.octaveRange.lowerBound, min(ChordGeneratorSettings.octaveRange.upperBound, s.octave))
        var rng = ChordGenRandom(seed: s.seed &* 0x2545_F491_4F6C_DD1D &+ 7)
        var notes: [MidiNote] = []
        var previous: [Int]? = nil
        for sp in merged {
            let c = sp.chord
            let iv = colour(c, s.colour)
            let bassPlaysRoot = s.bass && c.bass == c.root
            var pcs: [Int] = []
            for i in upperTones(iv, bassPlaysRoot: bassPlaysRoot) {
                let pc = (c.root + i) % 12
                if !pcs.contains(pc) { pcs.append(pc) }
            }
            let v = voice(pcs, previous: previous, voicing: s.voicing, low: voiceLow, high: voiceHigh)
            previous = v
            let voiced = v.map { $0 + shift }
            let bassNote: Int? = s.bass ? {
                var n = bassLow
                while n % 12 != c.bass { n += 1 }
                return n + min(0, shift)
            }() : nil
            for (n, (t, len)) in hits(s.rhythm, start: sp.startBeats, length: sp.lengthBeats).enumerated() {
                let onBeat = abs(t.truncatingRemainder(dividingBy: beatsPerBar)) < 1e-6
                var vel = onBeat ? 104 : 92
                func jitter() -> (Double, Int) {
                    guard s.humanize else { return (0, 0) }
                    return (Double.random(in: -0.012...0.012, using: &rng), Int.random(in: -7...7, using: &rng))
                }
                switch s.rhythm {
                case .arpUp, .arpUpDown:
                    let up = voiced
                    let cycle = s.rhythm == .arpUp || up.count < 3 ? up : up + up.dropFirst().dropLast().reversed()
                    let p = cycle[n % cycle.count]
                    let (dt, dv) = jitter()
                    vel = (n % 2 == 0 ? 98 : 84) + dv
                    notes.append(MidiNote(pitch: p, startBeats: max(0, t + dt), lengthBeats: len, velocity: clampVel(vel)))
                default:
                    for (k, p) in voiced.enumerated() {
                        let (dt, dv) = jitter()
                        // Strum: each note a little after the one below (a rolled chord).
                        let roll = s.rhythm == .strum ? Double(k) * 0.045 : 0
                        let start = max(0, t + roll + dt)
                        notes.append(MidiNote(pitch: p, startBeats: start, lengthBeats: max(MidiNote.minimumLengthBeats, t + len - start - 0.02),
                                              velocity: clampVel(vel - k * 2 + dv)))
                    }
                }
                // The bass plays with each chord change (held), and with each hit for Stabs.
                if let b = bassNote, n == 0 || s.rhythm == .stabs {
                    let (dt, dv) = jitter()
                    let bl = s.rhythm == .stabs ? len : sp.lengthBeats
                    notes.append(MidiNote(pitch: b, startBeats: max(0, t + dt), lengthBeats: max(MidiNote.minimumLengthBeats, bl - 0.03),
                                          velocity: clampVel(100 + dv)))
                }
            }
        }
        notes.sort { ($0.startBeats, $0.pitch) < ($1.startBeats, $1.pitch) }
        let length = Double(repeats * perBar.count) * beatsPerBar
        let cycle = Double(perBar.count) * beatsPerBar
        return GeneratedProgression(sourceID: pattern.id, spans: merged, notes: notes, lengthBeats: length, cycleBeats: cycle)
    }

    static func clampVel(_ v: Int) -> Int { max(1, min(127, v)) }

    /// The next progression from the pool after `current` (a seeded pick, never the same one twice
    /// in a row), and its index.
    static func pick(_ pool: [MIDIPattern], seed: UInt64, avoiding current: String?) -> MIDIPattern? {
        guard !pool.isEmpty else { return nil }
        var rng = ChordGenRandom(seed: seed)
        var i = Int(rng.next() % UInt64(pool.count))
        if pool.count > 1, pool[i].id == current { i = (i + 1 + Int(rng.next() % UInt64(pool.count - 1))) % pool.count }
        return pool[i]
    }
}
