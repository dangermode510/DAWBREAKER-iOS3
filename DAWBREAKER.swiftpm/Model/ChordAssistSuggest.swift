// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

// MARK: - Chord Assist, part 2: what could come next
//
// Pure rules (Model/ChordAssistTheory.swift reads the chords; this file answers):
//
//   ChordAssistOptions  Settings › App Settings › Chord Assist (on / off, automatic or manual,
//                       harmonic style, Simple / Advanced, voice leading, borrowed chords, audition).
//   HarmonyStyle        style profiles that shift the ranking (never fixed progressions).
//   ChordScoreWeights   the weighted score: function 30 %, key 25 %, voice leading 20 %,
//                       tension 15 %, variety 10 % (starting heuristics, adjustable here).
//   NextChord           builds a pool of candidates from the key (diatonic triads and sevenths,
//                       harmonic-minor dominants, secondary dominants, modal interchange, tritone
//                       substitutes, passing diminished chords, extensions), scores each against the
//                       progression before the insertion point, and picks four distinct ones:
//                       Resolve, Movement, Tension and Color. The best of the four leads.
//   ChordVoicer         voicings (root position, inversions, open) placed by least movement from
//                       the chord before.
//   ChordAssistSlot     where the next chord goes and how long it lasts (the progression's own
//                       harmonic rhythm, on the snap).
//   ChordAssistGate     when the sparkle shows: only while a progression is being built.
//   ChordBubbleLayout   where the bubble sits: beside the next chord, clear of notes, inside the grid.

// MARK: Settings

enum HarmonyStyle: String, Codable, CaseIterable, Identifiable {
    case general = "General", trap = "Trap", rnb = "R&B", trapSoul = "Trap Soul", neoSoul = "Neo-Soul",
         jazz = "Jazz", gospel = "Gospel", pop = "Pop", hipHop = "Hip-Hop"
    var id: String { rawValue }

    /// Bonus (or cost) per chord shape id.
    var shapeBonus: [String: Double] {
        switch self {
        case .general: return [:]
        case .trap: return ["min": 0.16, "sus2": 0.12, "sus4": 0.1, "5": 0.06, "m7": 0.04, "madd9": 0.06,
                            "7": -0.1, "maj7": -0.05, "maj": -0.02, "6": -0.08]
        case .rnb: return ["maj7": 0.12, "m7": 0.12, "m9": 0.16, "maj9": 0.12, "add9": 0.1, "madd9": 0.08, "9": 0.05,
                           "maj": -0.1, "min": -0.1]
        case .trapSoul: return ["m9": 0.16, "maj7": 0.12, "m7": 0.1, "add9": 0.1, "madd9": 0.1, "sus2": 0.05, "maj9": 0.08,
                                "maj": -0.08, "min": -0.06, "7": -0.04]
        case .neoSoul: return ["maj9": 0.16, "m9": 0.16, "m11": 0.16, "13": 0.12, "6/9": 0.1, "9": 0.08, "maj7": 0.04, "m7": 0.04,
                               "maj": -0.15, "min": -0.15]
        case .jazz: return ["m7": 0.1, "7": 0.1, "maj7": 0.1, "m7b5": 0.08, "7alt": 0.12, "7b9": 0.1, "7#9": 0.06, "13": 0.1,
                            "maj9": 0.08, "m9": 0.08, "6/9": 0.06, "maj": -0.2, "min": -0.2, "5": -0.3]
        case .gospel: return ["7": 0.08, "dim7": 0.15, "9": 0.08, "13": 0.08, "maj7": 0.05, "m6": 0.08, "7sus4": 0.06, "m7": 0.04]
        case .pop: return ["maj": 0.12, "min": 0.12, "add9": 0.08, "sus2": 0.06, "sus4": 0.06, "m7": -0.02, "maj7": -0.02,
                           "m7b5": -0.08, "dim": -0.06, "7alt": -0.2, "7b9": -0.15]
        case .hipHop: return ["m7": 0.12, "m9": 0.1, "min": 0.08, "sus2": 0.05, "sus4": 0.04, "maj7": 0.05, "7": -0.02]
        }
    }

    /// Bonus by where the chord comes from.
    func sourceBonus(_ s: ChordSource) -> Double {
        switch (self, s) {
        case (.gospel, .secondaryDominant): return 0.15
        case (.gospel, .borrowed): return 0.1
        case (.gospel, .chromatic): return 0.08
        case (.jazz, .secondaryDominant): return 0.08
        case (.jazz, .chromatic): return 0.1
        case (.neoSoul, .borrowed): return 0.1
        case (.neoSoul, .chromatic): return 0.04
        case (.trap, .borrowed), (.hipHop, .borrowed): return 0.08
        case (.pop, .diatonic): return 0.05
        case (.trapSoul, .borrowed), (.rnb, .borrowed): return 0.04
        default: return 0
        }
    }

    /// Bonus for a root motion (semitones from the last root): descending lines for R&B / soul,
    /// ii–V–I fifths for jazz, plagal moves for gospel.
    func motionBonus(_ step: Int, from: HarmonicFunction?, to: HarmonicFunction) -> Double {
        switch self {
        case .rnb, .trapSoul, .neoSoul: return (step == 10 || step == 11 || step == 9 || step == 8) ? 0.06 : 0
        case .jazz: return step == 5 ? 0.1 : (step == 11 && to == .dominant ? 0.05 : 0)
        case .gospel: return (from == .predominant && to == .tonic) ? 0.08 : (step == 5 ? 0.04 : 0)
        case .trap: return (step == 1 || step == 11 || step == 8) ? 0.05 : 0
        default: return 0
        }
    }

    /// Minor-sounding styles lean on minor chords.
    var minorLean: Double { [.trap, .hipHop, .trapSoul].contains(self) ? 0.05 : 0 }
}

/// Settings › App Settings › Chord Assist (saved on this iPad).
struct ChordAssistOptions: Codable, Equatable {
    var enabled = true
    /// The sparkle shows by itself while a progression is being built (off: only a long press on
    /// empty grid opens the suggestions).
    var automatic = true
    var style: HarmonyStyle = .general
    /// Advanced: extensions, altered dominants, substitutions and chromatic approach chords.
    var advanced = false
    var autoVoiceLeading = true
    /// Borrowed and chromatic chords. With Scale Lock on and this off, every suggestion stays in the key.
    var includeBorrowed = true
    var audition = true

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ChordAssistOptions()
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? d.enabled
        automatic = (try? c.decodeIfPresent(Bool.self, forKey: .automatic)) ?? d.automatic
        style = (try? c.decodeIfPresent(HarmonyStyle.self, forKey: .style)) ?? d.style
        advanced = (try? c.decodeIfPresent(Bool.self, forKey: .advanced)) ?? d.advanced
        autoVoiceLeading = (try? c.decodeIfPresent(Bool.self, forKey: .autoVoiceLeading)) ?? d.autoVoiceLeading
        includeBorrowed = (try? c.decodeIfPresent(Bool.self, forKey: .includeBorrowed)) ?? d.includeBorrowed
        audition = (try? c.decodeIfPresent(Bool.self, forKey: .audition)) ?? d.audition
    }
}

/// The weighted score's parts. Starting heuristics: change them here, never per call.
struct ChordScoreWeights: Equatable {
    var function = 0.30
    var key = 0.25
    var voiceLeading = 0.20
    var tension = 0.15
    var variety = 0.10
    static let standard = ChordScoreWeights()
}

// MARK: Suggestions

/// The four directions a suggestion can take.
enum ChordRole: String, CaseIterable, Equatable {
    case resolve = "Resolve", movement = "Movement", tension = "Tension", color = "Color"
}

struct ChordVoicing: Equatable {
    enum Kind: String, Equatable { case root = "Root position", first = "1st inversion", second = "2nd inversion", third = "3rd inversion", open = "Open" }
    var pitches: [Int]
    var kind: Kind
    var cost: Double
}

struct ChordSuggestion: Equatable {
    var root: Int
    var shape: ChordShape
    var place: ChordInKey
    var role: ChordRole
    var score: Double
    var name: String
    /// Best first (auto voice leading) or root position first (off); the bubble's ↻ cycles them.
    var voicings: [ChordVoicing]

    func voicing(_ step: Int) -> ChordVoicing? {
        guard !voicings.isEmpty else { return nil }
        return voicings[((step % voicings.count) + voicings.count) % voicings.count]
    }
}

/// What the assistant knows and proposes for one region and insertion point.
struct ChordSuggestionSet: Equatable {
    var key: TonalCenter
    /// The progression was read from the notes (false: only the key was known, nothing recognised).
    var recognized: Bool
    /// The chord before the insertion point, its name and place.
    var lastName: String?
    var lastPlace: ChordInKey?
    /// Where the chord goes (content beats) and for how long.
    var start: Double
    var length: Double
    /// Pitch span of the chord before (for placing the sparkle and bubble), nil = none.
    var lowPitch: Int?
    var highPitch: Int?
    /// When the last chord of the progression ends (content beats): the sparkle sits there.
    var lastEnd: Double?
    /// The newest notes are chords, not melody (HarmonicReading.progressionIsLatest).
    var progression: Bool
    var suggestions: [ChordSuggestion]
    var style: HarmonyStyle
}

enum NextChord {
    struct Candidate {
        var root: Int
        var shape: ChordShape
        var place: ChordInKey
        /// The plain chord this is a version of (so Cmaj7 and Cmaj9 count as one choice).
        var baseID: String
    }

    // MARK: The pool

    /// Every chord worth considering in this key. Simple: triads, sevenths, sus chords and
    /// secondary dominants; Advanced adds extensions, altered dominants and chromatic chords.
    /// Borrowed chords come only with `includeBorrowed`; with Scale Lock on and borrowing off,
    /// nothing leaves the scale.
    static func candidates(key: TonalCenter, options: ChordAssistOptions) -> [Candidate] {
        var out: [Candidate] = []
        var seen = Set<String>()
        let strict = key.locked && !options.includeBorrowed
        func add(_ rootOffset: Int, _ shape: ChordShape, base: String) {
            let root = ((key.root + rootOffset) % 12 + 12) % 12
            let tag = "\(root)-\(shape.id)"
            guard !seen.contains(tag) else { return }
            if !options.advanced && shape.level >= 2 { return }
            let place = ChordAnalysis.place(root: root, shape: shape, in: key)
            let mask = ChordRecognizer.rotate(shape.classMask, by: root)
            if strict && mask & ~key.mask & 0xFFF != 0 { return }
            if !options.includeBorrowed {
                switch place.source {
                case .borrowed, .chromatic: return
                default: break
                }
            }
            seen.insert(tag)
            out.append(Candidate(root: root, shape: shape, place: place, baseID: "\(root)-\(base)"))
        }
        // Diatonic: thirds stacked on each degree of the key's scale.
        let deg = key.degrees
        for i in 0..<deg.count {
            let third = (deg[(i + 2) % 7] - deg[i] + 12) % 12
            let fifth = (deg[(i + 4) % 7] - deg[i] + 12) % 12
            let seventh = (deg[(i + 6) % 7] - deg[i] + 12) % 12
            let ninth = (deg[(i + 1) % 7] - deg[i] + 12) % 12
            guard let triad = shape(third: third, fifth: fifth, seventh: nil) else { continue }
            let base = triad.id
            add(deg[i], triad, base: base)
            if let s7 = shape(third: third, fifth: fifth, seventh: seventh) { add(deg[i], s7, base: base) }
            if fifth == 7 {
                // Suspended colours on degrees whose second / fourth are in the scale.
                if ninth == 2 { add(deg[i], .sus2, base: base) }
                if (deg[(i + 3) % 7] - deg[i] + 12) % 12 == 5 { add(deg[i], .sus4, base: base) }
            }
            // Extensions that stay in the scale.
            if ninth == 2, let s7 = shape(third: third, fifth: fifth, seventh: seventh) {
                switch s7.id {
                case "maj7": add(deg[i], .major9, base: base); add(deg[i], .add9, base: base); add(deg[i], .sixNine, base: base)
                case "m7": add(deg[i], .minor9, base: base); add(deg[i], .minorAdd9, base: base); add(deg[i], .minor11, base: base)
                case "7": add(deg[i], .dominant9, base: base); add(deg[i], .dominant13, base: base); add(deg[i], .dominant11, base: base)
                default: break
                }
            }
        }
        // Minor keys: the harmonic-minor dominant and leading-tone diminished seventh.
        if key.minor {
            add(7, .major, base: "maj"); add(7, .dominant7, base: "maj"); add(7, .flat9, base: "maj")
            add(7, .sevenSus4, base: "maj"); add(11, .diminished7, base: "dim")
        } else {
            add(7, .sevenSus4, base: "maj")
        }
        // Secondary dominants: V7 of each diatonic chord but the tonic (V/V, V/ii, V/vi …).
        for t in deg where t != 0 {
            add(t + 7, .dominant7, base: "sec")
            add(t + 7, .flat9, base: "sec")
        }
        // Borrowed chords (modal interchange).
        if key.minor {
            add(5, .major, base: "maj"); add(5, .dominant7, base: "maj"); add(5, .dominant9, base: "maj")   // IV (dorian)
            add(2, .minor7, base: "min")                                                                  // ii (dorian)
            add(1, .major, base: "maj"); add(1, .major7, base: "maj")                                     // ♭II (phrygian)
            add(10, .dominant7, base: "maj"); add(10, .sus2, base: "maj")
            add(8, .major7, base: "maj"); add(3, .major7, base: "maj")
        } else {
            add(5, .minor, base: "min"); add(5, .minor6, base: "min"); add(5, .minor7, base: "min")        // iv
            add(8, .major, base: "maj"); add(8, .major7, base: "maj")                                     // ♭VI
            add(10, .major, base: "maj"); add(10, .dominant7, base: "maj"); add(10, .dominant9, base: "maj") // ♭VII
            add(3, .major, base: "maj"); add(3, .major7, base: "maj")                                     // ♭III
            add(2, .halfDiminished7, base: "dim")                                                         // iiø
            add(7, .minor7, base: "min")                                                                  // v
            add(1, .major7, base: "maj")                                                                  // ♭II
        }
        // Chromatic: the tritone substitute for V, passing diminished sevenths, altered dominants.
        if options.advanced {
            add(1, .dominant7, base: "sub")
            add(1, .dominant9, base: "sub")
            add(1, .diminished7, base: "pass"); add(6, .diminished7, base: "pass"); add(8, .diminished7, base: "pass")
            add(7, .altered, base: "maj"); add(7, .sharp9, base: "maj"); add(7, .sharp5, base: "maj")
        }
        return out
    }

    /// The shape a stack of thirds makes (nil = no shape for it).
    static func shape(third: Int, fifth: Int, seventh: Int?) -> ChordShape? {
        switch (third, fifth, seventh) {
        case (4, 7, nil): return .major
        case (3, 7, nil): return .minor
        case (3, 6, nil): return .diminished
        case (4, 8, nil): return .augmented
        case (4, 7, 11): return .major7
        case (3, 7, 10): return .minor7
        case (4, 7, 10): return .dominant7
        case (3, 7, 11): return .minorMajor7
        case (3, 6, 10): return .halfDiminished7
        case (3, 6, 9): return .diminished7
        case (4, 8, 10): return .sharp5
        default: return nil
        }
    }

    // MARK: Scoring

    struct Context {
        var key: TonalCenter
        /// The progression before the insertion point (repeated chords merged), oldest first.
        var steps: [(chord: RecognizedChord, place: ChordInKey)]
        var previousPitches: [Int]
    }

    struct Scored {
        var candidate: Candidate
        var total: Double
        var voicings: [ChordVoicing]
    }

    static func score(_ c: Candidate, context: Context, options: ChordAssistOptions,
                      weights: ChordScoreWeights = .standard) -> Scored {
        let last = context.steps.last
        let voicings = ChordVoicer.voicings(root: c.root, shape: c.shape, previous: context.previousPitches,
                                            autoVoiceLeading: options.autoVoiceLeading)
        let f = functionScore(c, context: context)
        let k = keyScore(c.place.source, confidence: context.key.confidence, locked: context.key.locked)
        let v = voiceScore(c, best: voicings.first, previous: context.previousPitches)
        let t = tensionScore(c.place.tension, last: last?.place)
        let r = varietyScore(c, context: context)
        var total = weights.function * f + weights.key * k + weights.voiceLeading * v + weights.tension * t + weights.variety * r
        let style = options.style
        total += style.shapeBonus[c.shape.id] ?? 0
        total += style.sourceBonus(c.place.source)
        if c.shape.family == .minor { total += style.minorLean }
        if let last {
            let step = ((c.root - last.chord.root) % 12 + 12) % 12
            total += style.motionBonus(step, from: last.place.function, to: c.place.function)
        }
        // Simple mode keeps to triads and sevenths; Advanced likes a little colour.
        if !options.advanced && c.shape.level == 1 && style == .general { total -= 0.01 }
        // A suspended chord is a colour, not the plain chord's stand-in (styles that want it say so).
        if c.shape.family == .suspended { total -= 0.07 }
        return Scored(candidate: c, total: total, voicings: voicings)
    }

    /// Harmonic function and the progression: how naturally this follows what came before.
    static func functionScore(_ c: Candidate, context: Context) -> Double {
        let fn = c.place.function
        guard let last = context.steps.last else {
            // No progression yet: start at home, or on the chords that lead away from it.
            switch fn {
            case .tonic: return c.place.degree == 0 ? 1 : 0.55
            case .predominant: return 0.6
            case .dominant: return 0.45
            case .chromatic: return 0.2
            }
        }
        let from = last.place.function
        var s: Double
        switch (from, fn) {
        case (.tonic, .tonic): s = 0.55
        case (.tonic, .predominant): s = 0.9
        case (.tonic, .dominant): s = 0.72
        case (.predominant, .tonic): s = 0.62
        case (.predominant, .predominant): s = 0.55
        case (.predominant, .dominant): s = c.place.degree == 7 || c.place.degree == 11 ? 1.1 : 0.85
        case (.dominant, .tonic): s = 1.0
        case (.dominant, .predominant): s = 0.3
        case (.dominant, .dominant): s = 0.42
        case (.chromatic, _): s = 0.7
        case (_, .chromatic): s = 0.4
        }
        let step = ((c.root - last.chord.root) % 12 + 12) % 12
        switch step {
        case 5: s += 0.22                 // down a fifth: the strongest root motion
        case 8, 9: s += 0.1               // down a third
        case 2: s += 0.08                 // up a step (IV → V)
        case 10: s += 0.05                // down a step
        case 3, 4: s += 0.04
        case 1: s += (fn == .tonic || fn == .predominant) && from == .chromatic ? 0.15 : 0   // a chromatic approach lands
        default: break
        }
        // A secondary dominant resolves to its own target; the key's dominant to the tonic.
        if case let .secondaryDominant(target) = last.place.source {
            if c.place.degree == target { s = max(s, 1.15) } else { s -= 0.15 }
        }
        if last.place.function == .dominant && last.place.degree == 7 {
            if c.place.degree == 0 && fn == .tonic { s += 0.2 }          // authentic cadence
            else if c.place.degree == 9 && fn == .tonic { s += 0.05 }    // deceptive
        }
        // A passing diminished chord heads a half step up.
        if last.chord.shape.family == .diminished && step == 1 { s += 0.25 }
        // Phrases: the chord that starts a new four-chord phrase leans home; the fourth leans to
        // the dominant (a half cadence) unless the dominant just played.
        let slot = context.steps.count
        if slot % 4 == 0 && fn == .tonic { s += 0.12 }
        if slot % 4 == 3 && fn == .dominant && from != .dominant { s += 0.1 }
        // Repetition: a loop that has started repeating continues; a four-chord phrase may go round.
        if let loop = loopNext(context.steps.map(\.chord)), loop.sameHarmony(RecognizedChord(root: c.root, shape: c.shape, bass: c.root, inversion: 0, score: 0)) {
            s += 0.3
        }
        return min(1.3, max(0, s))
    }

    /// The chord that continues a repeating loop (period 2, 3 or 4), or that starts a four-chord
    /// phrase again after exactly four.
    static func loopNext(_ chords: [RecognizedChord]) -> RecognizedChord? {
        let n = chords.count
        for p in 2...4 where n > p {
            var repeats = true
            for j in 0..<min(p, n - p) where !chords[n - 1 - j].sameHarmony(chords[n - 1 - j - p]) { repeats = false; break }
            if repeats { return chords[n - p] }
        }
        if n == 4 { return chords[0] }
        return nil
    }

    /// Key / scale fit. With an unclear key the gap between in-key and outside narrows.
    static func keyScore(_ source: ChordSource, confidence: Double, locked: Bool) -> Double {
        var s: Double
        switch source {
        case .diatonic: s = 1
        case .secondaryDominant: s = 0.66
        case .borrowed: s = 0.55
        case .chromatic: s = 0.38
        }
        if !locked && confidence < 0.3 { s = 0.75 + (s - 0.75) * (0.4 + 2 * confidence) }
        return s
    }

    /// Voice leading: little movement and shared tones score high.
    static func voiceScore(_ c: Candidate, best: ChordVoicing?, previous: [Int]) -> Double {
        guard !previous.isEmpty, let best else { return 0.7 }
        let voices = Double(max(previous.count, best.pitches.count))
        var shared = 0
        let prevClasses = Set(previous.map { (($0 % 12) + 12) % 12 })
        for p in Set(best.pitches.map { (($0 % 12) + 12) % 12 }) where prevClasses.contains(p) { shared += 1 }
        let move = ChordVoicer.movement(previous, best.pitches)
        return min(1, max(0, 1 - move / (4 * voices) + 0.05 * Double(shared)))
    }

    /// Tension and release: after a tense chord, release; after a calm one, a step up in tension.
    static func tensionScore(_ t: Double, last: ChordInKey?) -> Double {
        guard let last else { return 1 - abs(0.1 - t) }
        let wanted = last.tension >= 0.65 ? 0.1 : min(0.8, last.tension + 0.32)
        return 1 - abs(wanted - t)
    }

    /// Variety: a chord just heard scores low; one not used yet scores high.
    static func varietyScore(_ c: Candidate, context: Context) -> Double {
        let probe = RecognizedChord(root: c.root, shape: c.shape, bass: c.root, inversion: 0, score: 0)
        let recent = context.steps.suffix(2)
        if recent.contains(where: { $0.chord.root == c.root }) { return 0.2 }
        if context.steps.contains(where: { $0.chord.sameHarmony(probe) }) { return 0.6 }
        if context.steps.contains(where: { $0.chord.root == c.root }) { return 0.75 }
        return 1
    }

    // MARK: The four

    /// Which roles a candidate can fill.
    static func fits(_ c: Candidate, _ role: ChordRole, last: (chord: RecognizedChord, place: ChordInKey)?) -> Bool {
        let p = c.place
        switch role {
        case .resolve:
            if let last, case let .secondaryDominant(target) = last.place.source, p.degree == target { return true }
            return p.function == .tonic && c.shape.family != .dominant
        case .movement:
            guard p.source.isDiatonic else { return false }
            if p.function == .predominant { return true }
            return p.function == .tonic && p.degree != 0
        case .tension:
            return p.function == .dominant
        case .color:
            switch p.source {
            case .borrowed, .chromatic: return true
            default: return c.shape.level >= 2 || c.shape.family == .suspended
            }
        }
    }

    /// How a candidate ranks inside a role.
    static func roleScore(_ s: Scored, _ role: ChordRole, last: (chord: RecognizedChord, place: ChordInKey)?) -> Double {
        let p = s.candidate.place
        switch role {
        case .resolve:
            // Home first (unless home just played: then its stand-ins), or a secondary dominant's target.
            var home = 0.0
            if p.degree == 0 && last?.place.degree != 0 { home = 0.25 }
            if let last, case let .secondaryDominant(target) = last.place.source, p.degree == target { home = 0.3 }
            return s.total + 0.2 * (1 - p.tension) + home
        case .movement: return s.total
        case .tension:
            // The key's own dominant and the secondary dominants are the clearest pulls.
            var pull = 0.0
            if p.degree == 7 && s.candidate.shape.family != .suspended { pull = 0.1 }
            if case .secondaryDominant = p.source { pull = 0.08 }
            return s.total + 0.12 * p.tension + pull
        case .color:
            var bonus = 0.0
            switch p.source { case .borrowed: bonus = 0.08; case .chromatic: bonus = 0.04; default: break }
            return s.total + bonus + 0.03 * Double(s.candidate.shape.level)
        }
    }

    /// Four different chords, one per direction where the key allows it (different roots, never
    /// the chord just played). The highest scoring leads.
    static func pick(_ scored: [Scored], context: Context) -> [(Scored, ChordRole)] {
        let last = context.steps.last
        let pool = scored.filter { s in
            guard let last else { return true }
            let probe = RecognizedChord(root: s.candidate.root, shape: s.candidate.shape, bass: s.candidate.root, inversion: 0, score: 0)
            return !last.chord.sameHarmony(probe)
        }
        var chosen: [(Scored, ChordRole)] = []
        var roots = Set<Int>()
        var filled = Set<String>()
        // Every (chord, role) pair it fits, best first: each role takes its best chord on a root
        // nobody has taken yet.
        var pairs: [(Scored, ChordRole, Double)] = []
        for s in pool {
            for role in ChordRole.allCases where fits(s.candidate, role, last: last) {
                pairs.append((s, role, roleScore(s, role, last: last)))
            }
        }
        pairs.sort { $0.2 > $1.2 }
        for (s, role, _) in pairs where !filled.contains(role.rawValue) && !roots.contains(s.candidate.root) {
            chosen.append((s, role)); roots.insert(s.candidate.root); filled.insert(role.rawValue)
            if chosen.count == 4 { break }
        }
        // A role the key can't fill: the best remaining chord on a new root, named by its function.
        for s in pool.sorted(by: { $0.total > $1.total }) where chosen.count < 4 && !roots.contains(s.candidate.root) {
            let role: ChordRole
            switch s.candidate.place.function {
            case .tonic: role = .resolve
            case .predominant: role = .movement
            case .dominant: role = .tension
            case .chromatic: role = .color
            }
            chosen.append((s, role)); roots.insert(s.candidate.root)
        }
        return chosen.sorted { $0.0.total > $1.0.total }
    }

    // MARK: The whole answer

    /// Suggestions for the region's notes (content beats) with the next chord at `insertAt`
    /// (nil: after the last chord). `recognize` lets the caller cache chord reading per cluster.
    static func suggest(notes: [MidiNote], projectKey: MusicalKey, options: ChordAssistOptions,
                        insertAt: Double?, snap: Double, beatsPerBar: Double, contentStart: Double,
                        weights: ChordScoreWeights = .standard,
                        recognize: ([MidiNote]) -> RecognizedChord? = ChordGrouping.recognize) -> ChordSuggestionSet {
        let reading = ChordGrouping.read(notes, recognize: recognize)
        let key = TonalReading.estimate(reading, projectKey: projectKey)
        let before: [ChordEvent]
        if let at = insertAt { before = reading.chords.filter { $0.start < at - 1e-6 } } else { before = reading.chords }
        var merged = HarmonicReading()
        merged.chords = before
        // The context is the last sixteen chords (a long region's start says little about what's next).
        let steps = merged.steps.suffix(16).map { (chord: $0.chord, place: ChordAnalysis.place(root: $0.chord.root, shape: $0.chord.shape, in: key)) }
        let previous = before.last?.pitches ?? []
        let context = Context(key: key, steps: steps, previousPitches: previous)
        let pool = candidates(key: key, options: options)
        // One version per chord (Cmaj7 or Cmaj9, not both): the best scoring of each base.
        var bestOfBase: [String: Scored] = [:]
        for c in pool {
            let s = score(c, context: context, options: options, weights: weights)
            if let o = bestOfBase[c.baseID], o.total >= s.total { continue }
            bestOfBase[c.baseID] = s
        }
        let scored = bestOfBase.values.sorted { $0.total > $1.total }
        let picked = pick(scored, context: context)
        let flats = key.flats
        let suggestions = picked.map { s, role in
            ChordSuggestion(root: s.candidate.root, shape: s.candidate.shape, place: s.candidate.place, role: role, score: s.total,
                            name: ChordSpelling.chordName(root: s.candidate.root, shape: s.candidate.shape, place: s.candidate.place, keyFlats: flats),
                            voicings: s.voicings)
        }
        let slot = ChordAssistSlot.slot(chords: reading.chords, insertAt: insertAt, snap: snap, beatsPerBar: beatsPerBar, contentStart: contentStart)
        let last = before.last
        return ChordSuggestionSet(key: key, recognized: !before.isEmpty, lastName: last.map { $0.chord.name(flats: flats) },
                                  lastPlace: steps.last?.place, start: slot.start, length: slot.length,
                                  lowPitch: last?.pitches.first, highPitch: last?.pitches.last, lastEnd: reading.chords.last?.end,
                                  progression: reading.progressionIsLatest(), suggestions: suggestions, style: options.style)
    }
}

// MARK: Voicing

enum ChordVoicer {
    /// Total semitone movement from one chord to the next: voice by voice when the counts match,
    /// else each note to its nearest, plus a cost per added or dropped voice.
    static func movement(_ a: [Int], _ b: [Int]) -> Double {
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        let x = a.sorted(), y = b.sorted()
        if x.count == y.count { return Double(zip(x, y).reduce(0) { $0 + abs($1.0 - $1.1) }) }
        let (small, large) = x.count < y.count ? (x, y) : (y, x)
        var total = 0
        for p in large { total += small.map { abs($0 - p) }.min() ?? 0 }
        return Double(total) + 2 * Double(large.count - small.count)
    }

    /// The tones a voicing uses: up to five (an eleventh drops its fifth).
    static func tones(_ shape: ChordShape) -> [Int] {
        var t = shape.classes
        if t.count > 5, let i = t.firstIndex(of: 7), i > 0 { t.remove(at: i) }
        return t
    }

    /// Close voicing with tone `bassIndex` lowest, every next tone the nearest above.
    static func close(_ classes: [Int], bassIndex: Int) -> [Int] {
        let n = classes.count
        var out: [Int] = []
        var last = -1
        for k in 0..<n {
            var p = classes[(bassIndex + k) % n]
            while p <= last { p += 12 }
            out.append(p)
            last = p
        }
        return out
    }

    /// Voicings of a chord: root position, each inversion, and an open (drop-2) voicing, each in
    /// the octave that moves least from `previous` (or sits around middle C), best first when
    /// `autoVoiceLeading`, else root position first.
    static func voicings(root: Int, shape: ChordShape, previous: [Int], autoVoiceLeading: Bool, center: Int = 60) -> [ChordVoicing] {
        let classes = tones(shape)
        guard !classes.isEmpty else { return [] }
        var shapes: [([Int], ChordVoicing.Kind)] = []
        let kinds: [ChordVoicing.Kind] = [.root, .first, .second, .third]
        for i in 0..<min(classes.count, shape.family == .power ? 1 : 4) { shapes.append((close(classes, bassIndex: i), kinds[i])) }
        if classes.count >= 3 {
            var open = close(classes, bassIndex: 0)
            let k = open.count - 2
            open[k] += 12
            shapes.append((open.sorted(), .open))
        }
        let r = ((root % 12) + 12) % 12
        var out: [ChordVoicing] = []
        for (rel, kind) in shapes {
            var best: ChordVoicing? = nil
            for octave in 1...7 {
                let pitches = rel.map { $0 + r + 12 * octave }
                guard let lo = pitches.first, let hi = pitches.last, lo >= 24, hi <= 108 else { continue }
                let c = cost(pitches, previous: previous, center: center)
                if best == nil || c < best!.cost { best = ChordVoicing(pitches: pitches, kind: kind, cost: c) }
            }
            if let best { out.append(best) }
        }
        if autoVoiceLeading { out.sort { $0.cost < $1.cost } }
        return out
    }

    static func cost(_ pitches: [Int], previous: [Int], center: Int) -> Double {
        var c: Double
        if previous.isEmpty {
            let mean = Double(pitches.reduce(0, +)) / Double(max(1, pitches.count))
            c = abs(mean - Double(center)) * 1.5
        } else {
            c = movement(previous, pitches)
            if let a = previous.min(), let b = pitches.min(), abs(a - b) > 7 { c += Double(abs(a - b) - 7) * 0.5 }
        }
        for p in pitches where p < 40 || p > 86 { c += 6 }
        if pitches.count >= 2, pitches[0] < 52, pitches[1] - pitches[0] < 3 { c += 3 }      // muddy low cluster
        return c
    }
}

// MARK: Where the chord goes

enum ChordAssistSlot {
    /// Start (content beats) and length of the next chord. Length: the progression's own rhythm
    /// (the middle length of its last four chords) on the snap; one bar with nothing to go by.
    /// Start: the insertion point picked (on the snap), else where the last chord ends.
    static func slot(chords: [ChordEvent], insertAt: Double?, snap: Double, beatsPerBar: Double, contentStart: Double) -> (start: Double, length: Double) {
        let grid = snap >= 1.0 / 64 ? snap : 0
        func onGrid(_ b: Double, _ rule: FloatingPointRoundingRule) -> Double { grid > 0 ? (b / grid).rounded(rule) * grid : b }
        let before = insertAt.map { at in chords.filter { $0.start < at - 1e-6 } } ?? chords
        // Harmonic rhythm: start to start (a stab still lasts until the next chord), the last one its own length.
        var spans: [Double] = []
        for i in before.indices {
            let next = i + 1 < before.count ? before[i + 1].start - before[i].start : before[i].length
            spans.append(max(0.01, next))
        }
        let lengths = spans.suffix(4).sorted()
        var length = lengths.isEmpty ? max(1, beatsPerBar) : lengths[lengths.count / 2]
        if grid > 0 { length = max(grid, (length / grid).rounded() * grid) }
        length = max(length, 0.25)
        let start: Double
        if let at = insertAt { start = max(contentStart, onGrid(at, .down)) }
        else if let last = before.last { start = max(contentStart, onGrid(last.end - 1e-6, .up)) }
        else { start = contentStart }
        return (start, length)
    }
}

// MARK: When it shows

enum ChordAssistGate {
    /// The collapsed sparkle: only while a progression is being built. Hidden while Chord Assist
    /// is off or manual, on a step-sequencer lane, during any edit gesture, with a tool that isn't
    /// for writing chords, while single notes / a melody are selected, and while the newest notes
    /// are melody (drawn after the last chord).
    static func showsSparkle(options: ChordAssistOptions, sequencerLane: Bool, editing: Bool, toolAllows: Bool,
                             melodySelected: Bool, reading progression: Bool) -> Bool {
        options.enabled && options.automatic && !sequencerLane && !editing && toolAllows && !melodySelected && progression
    }

    /// The open bubble stays while nothing is being edited (a manual open needs no progression).
    static func showsBubble(options: ChordAssistOptions, sequencerLane: Bool, editing: Bool, expanded: Bool) -> Bool {
        options.enabled && !sequencerLane && !editing && expanded
    }

    /// Selected notes that are not a chord (one note, or notes that don't start together).
    static func melodySelected(_ selected: [MidiNote]) -> Bool {
        guard !selected.isEmpty else { return false }
        let reading = ChordGrouping.read(selected)
        return reading.chords.isEmpty || !reading.melody.isEmpty
    }
}

// MARK: Where the bubble sits

enum ChordBubbleLayout {
    enum Side: Equatable { case left, right }
    struct Placement: Equatable {
        var frame: CGRect
        /// Which side of the bubble the pointer is on (it points at the next chord).
        var pointer: Side
        /// Pointer tip height inside the bubble.
        var pointerY: CGFloat
    }

    /// Beside the next chord's spot (`anchor`), right of it when there is room, else left; moved
    /// up or down to cover as few notes as it can; always inside `bounds`.
    static func place(anchor: CGPoint, size: CGSize, bounds: CGRect, obstacles: [CGRect], gap: CGFloat = 12) -> Placement {
        var best: (Placement, CGFloat)? = nil
        let shifts: [CGFloat] = [0, -0.5, 0.5, -1, 1, -1.5, 1.5].map { $0 * size.height }
        for side in [Side.right, .left] {
            let x = side == .right ? anchor.x + gap : anchor.x - gap - size.width
            for dy in shifts {
                var f = CGRect(x: x, y: anchor.y - size.height / 2 + dy, width: size.width, height: size.height)
                f.origin.x = min(max(f.minX, bounds.minX + 2), max(bounds.minX + 2, bounds.maxX - size.width - 2))
                f.origin.y = min(max(f.minY, bounds.minY + 2), max(bounds.minY + 2, bounds.maxY - size.height - 2))
                var cover: CGFloat = 0
                for o in obstacles {
                    let i = f.intersection(o)
                    if !i.isNull { cover += i.width * i.height }
                }
                // Never over its own spot: a bubble pushed back across the next chord by an edge loses.
                let crosses = side == .right ? f.minX < anchor.x + gap - 1 : f.maxX > anchor.x - gap + 1
                let covered = f.contains(anchor) || crosses ? size.width * size.height : 0
                let sidePenalty: CGFloat = side == .left ? 400 : 0
                let cost = cover * 4 + covered + abs(f.midY - anchor.y) * 6 + sidePenalty
                let p = Placement(frame: f, pointer: side == .right ? .left : .right,
                                  pointerY: min(max(anchor.y - f.minY, 14), size.height - 14))
                if best == nil || cost < best!.1 { best = (p, cost) }
            }
        }
        return best!.0
    }
}
