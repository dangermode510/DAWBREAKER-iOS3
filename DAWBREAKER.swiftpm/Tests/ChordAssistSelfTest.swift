// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

// MARK: - Self-test: Chord Assist's theory (Model/ChordAssistTheory.swift, Model/ChordAssistSuggest.swift)
//
// R CHORD READ      chords from notes: triads, power, sus, sevenths, extensions, altered dominants,
//                   inversions and slash chords, octaves and doublings, strums, melody kept apart.
// R CHORD KEY       the key from the progression (not from its first chord), Scale Lock's key kept.
// R CHORD NEXT      four distinct suggestions in four directions, from the progression's context
//                   (cadences, secondary dominants, minor keys), Simple / Advanced, borrowing and
//                   Scale Lock, style profiles, an empty region, deterministic.
// R CHORD VOICING   least movement from the chord before, inversions, register.
// R CHORD SLOT      where the next chord goes and how long it lasts.
// R CHORD GATE      the sparkle only while a progression is being built.
// R CHORD BUBBLE    the bubble beside the next chord, inside the grid, off the notes.
// Pure: also runs on Linux (tools/chordassist/check.sh).

enum ChordAssistSelfTest {
    static func notes(_ pitches: [Int], at start: Double, length: Double = 4, velocity: Int = 100) -> [MidiNote] {
        pitches.map { MidiNote(pitch: $0, startBeats: start, lengthBeats: length, velocity: velocity) }
    }

    static func read(_ pitches: [Int]) -> RecognizedChord? { ChordGrouping.recognize(notes(pitches, at: 0)) }

    static func name(_ pitches: [Int], flats: Bool = false) -> String { read(pitches)?.name(flats: flats) ?? "nil" }

    /// A progression, one chord per `length` beats.
    static func progression(_ chords: [[Int]], length: Double = 4) -> [MidiNote] {
        var out: [MidiNote] = []
        for (i, c) in chords.enumerated() { out += notes(c, at: Double(i) * length, length: length) }
        return out
    }

    static func key(root: Int = 2, minor: Bool = true, lock: Bool = false) -> MusicalKey {
        var k = MusicalKey(); k.root = root; k.minor = minor; k.scaleLock = lock
        return k
    }

    static func suggest(_ ns: [MidiNote], key k: MusicalKey = key(), options: ChordAssistOptions = ChordAssistOptions(), insertAt: Double? = nil) -> ChordSuggestionSet {
        NextChord.suggest(notes: ns, projectKey: k, options: options, insertAt: insertAt, snap: 0.25, beatsPerBar: 4, contentStart: 0)
    }

    static func run(_ check: (Bool, String) -> Void) {
        readRegressions(check)
        selectionLabels(check)
        keyRegressions(check)
        nextRegressions(check)
        voicingRegressions(check)
        slotGateBubbleRegressions(check)
    }

    static func selectionLabels(_ check: (Bool, String) -> Void) {
        let c = key(root: 0, minor: false)
        let a = notes([57, 60, 64], at: 0)
        let am = RollSelectionHarmony.labels(a, key: c)
        check(am.contains(RollSelectionLabel(noteID: a[2].id, text: "Am")) &&
              am.contains(RollSelectionLabel(noteID: a[1].id, text: "vi")),
              "R SELECTION LABEL: Am above vi on the top/middle notes")
        let sequence = progression([[60,64,67], [55,59,62], [57,60,64], [53,57,60]])
        let marks = RollSelectionHarmony.labels(sequence, key: c).map(\.text)
        check(marks == ["C","I","G","V","Am","vi","F","IV"], "R SELECTION LABEL: progression groups stay separate")
        let g = notes([55,59,62,65], at: 0)
        let seven = RollSelectionHarmony.labels(g, key: c)
        check(seven.contains(RollSelectionLabel(noteID: g[3].id, text: "G7")) &&
              seven.contains(RollSelectionLabel(noteID: g[1].id, text: "V7")), "R SELECTION LABEL: seventh chord, lower middle")
        let bFlat = notes([58], at: 0)
        check(RollSelectionHarmony.labels(bFlat, key: key(root: 5, minor: false)).first?.text == "Bb",
              "R SELECTION LABEL: key-aware flat spelling")
        check(RollSelectionHarmony.labels(bFlat, key: key(root: 4, minor: false)).first?.text == "A#",
              "R SELECTION LABEL: key-aware sharp spelling")
        check(RollSelectionHarmony.pitchName(59, key: key(root: 6, minor: false)) == "Cb",
              "R SELECTION LABEL: diatonic enharmonic spelling")
        let melody = notes([60], at: 0, length: 0.04) + notes([64], at: 0.08, length: 0.04)
        check(RollSelectionHarmony.labels(melody, key: c).map(\.text) == ["C","E"], "R SELECTION LABEL: consecutive melody is not a chord")
        check(RollSelectionHarmony.labels([], key: c).isEmpty, "R SELECTION LABEL: no selection no labels")
    }

    // MARK: Reading chords

    static func readRegressions(_ check: (Bool, String) -> Void) {
        let cases: [([Int], String)] = [
            ([60, 64, 67], "C"), ([57, 60, 64], "Am"), ([59, 62, 65], "Bdim"), ([60, 64, 68], "Caug"),
            ([60, 62, 67], "Csus2"), ([60, 65, 67], "Csus4"), ([48, 55, 60], "C5"),
            ([60, 64, 67, 71], "Cmaj7"), ([62, 65, 69, 72], "Dm7"), ([55, 59, 62, 65], "G7"), ([60, 63, 67, 71], "CmMaj7"),
            ([59, 62, 65, 69], "Bm7b5"), ([59, 62, 65, 68], "Bdim7"), ([60, 64, 67, 69], "C6"), ([57, 60, 64, 67], "Am7"),
            ([60, 64, 67, 71, 74], "Cmaj9"), ([50, 65, 69, 72, 76], "Dm9"), ([43, 59, 62, 65, 69], "G9"),
            ([60, 64, 67, 74], "Cadd9"), ([43, 53, 59, 64], "G13"), ([50, 60, 65, 67, 69, 76], "Dm11"),
            ([43, 59, 65, 68, 75], "G7alt"), ([43, 59, 62, 65, 68], "G7b9"), ([43, 59, 65, 70], "G7#9"),
            ([48, 60, 64, 67, 72, 76], "C"), ([55, 64, 72], "C/G"),
        ]
        for (p, want) in cases {
            check(name(p) == want, "R CHORD READ: \(p) must read \(want), read \(name(p))")
        }
        check(name([53, 56, 60, 63, 67], flats: true) == "Fm9", "R CHORD READ: F Ab C Eb G reads Fm9 (flat names)")
        check(name([61, 65, 68, 72], flats: true) == "Dbmaj7", "R CHORD READ: Db F Ab C reads Dbmaj7")
        // Inversions.
        check(read([64, 67, 72])?.inversion == 1 && name([64, 67, 72]) == "C/E", "R CHORD READ: E G C is C first inversion (C/E)")
        check(read([67, 72, 76])?.inversion == 2, "R CHORD READ: G C E is C second inversion")
        check(read([58, 60, 64, 67])?.inversion == 3 && name([58, 60, 64, 67]) == "C7/A#", "R CHORD READ: Bb under C E G is C7 third inversion")
        check(read([60, 64, 67])?.inversion == 0, "R CHORD READ: root position is inversion 0")
        let slash = read([54, 60, 64, 67])
        check(slash.map { $0.bass == 6 && $0.root == 0 && $0.inversion == -1 } ?? false, "R CHORD READ: C over an F# bass is a slash chord (\(name([54, 60, 64, 67])))")
        check(name([54, 60, 64, 67]) == "C/F#", "R CHORD READ: a slash chord is named root/bass")
        check(name([55, 65, 69, 72]) == "G11", "R CHORD READ: F over a G bass reads as the G eleventh it is")
        // Order, octaves and doublings don't matter.
        check(name([76, 60, 67, 64, 72]) == "C", "R CHORD READ: note order and doublings never change the chord")
        // Grouping: strummed chords, melody kept apart, single notes never chords.
        var strum = notes([60], at: 0) + notes([64], at: 0.04) + notes([67], at: 0.09)
        strum += notes([72], at: 0.5, length: 0.25) + notes([74], at: 1, length: 0.25)
        let r = ChordGrouping.read(strum)
        check(r.chords.count == 1 && r.chords.first?.chord.root == 0 && r.melody.count == 2,
              "R CHORD READ: a strum is one chord and passing melody notes stay melody")
        let line = notes([60], at: 0, length: 1) + notes([64], at: 1, length: 1) + notes([67], at: 2, length: 1)
        check(ChordGrouping.read(line).chords.isEmpty, "R CHORD READ: a melody (an arpeggio one note at a time) is never a chord")
        check(ChordGrouping.read(notes([60, 64], at: 0)).chords.isEmpty, "R CHORD READ: two notes a third apart are not a chord")
        // A short note in a chord counts for less than the held ones.
        let held = notes([60, 64, 67], at: 0) + notes([66], at: 0, length: 0.25)
        check(ChordGrouping.read(held).chords.first?.chord.name(flats: false) == "C", "R CHORD READ: a short grace note doesn't change the held chord")
        // Velocity weighs in: a quiet note is a lighter vote.
        let wLoud = ChordRecognizer.weights(of: notes([60], at: 0, velocity: 127))[0]
        let wSoft = ChordRecognizer.weights(of: notes([60], at: 0, velocity: 10))[0]
        check(wLoud > wSoft, "R CHORD READ: velocity weighs each tone")
    }

    // MARK: Key

    static func keyRegressions(_ check: (Bool, String) -> Void) {
        let iiVI = progression([[62, 65, 69, 72], [55, 59, 62, 65], [60, 64, 67, 71]])
        var k = TonalReading.estimate(ChordGrouping.read(iiVI), projectKey: key())
        check(k.root == 0 && !k.minor, "R CHORD KEY: Dm7 G7 Cmaj7 is in C major (got \(k.name))")
        let fm = progression([[53, 56, 60, 63, 67], [61, 65, 68, 72], [58, 61, 65, 68]])
        k = TonalReading.estimate(ChordGrouping.read(fm), projectKey: key(root: 0, minor: false))
        check(k.root == 5 && k.minor, "R CHORD KEY: Fm9 Dbmaj7 Bbm7 is in F minor (got \(k.name))")
        let am = progression([[57, 60, 64], [62, 65, 69], [52, 56, 59, 62], [57, 60, 64]])
        k = TonalReading.estimate(ChordGrouping.read(am), projectKey: key(root: 0, minor: false))
        check(k.root == 9 && k.minor, "R CHORD KEY: Am Dm E7 Am is in A minor (got \(k.name))")
        let g7c = progression([[55, 59, 62, 65], [60, 64, 67], [53, 57, 60], [60, 64, 67]])
        k = TonalReading.estimate(ChordGrouping.read(g7c), projectKey: key())
        check(k.root == 0 && !k.minor, "R CHORD KEY: the first chord doesn't decide the key: G7 C F C is C major (got \(k.name))")
        k = TonalReading.estimate(ChordGrouping.read(iiVI), projectKey: key(root: 7, minor: false, lock: true))
        check(k.root == 7 && !k.minor && k.locked, "R CHORD KEY: with Scale Lock on the project key is kept")
        k = TonalReading.estimate(HarmonicReading(), projectKey: key(root: 4, minor: true))
        check(k.root == 4 && k.minor && k.confidence == 0, "R CHORD KEY: no notes keeps the project key, with no confidence")
        let place = ChordAnalysis.place(root: 7, shape: .dominant7, in: TonalCenter(root: 0, minor: false, mask: TonalReading.majorMask(0), locked: false, confidence: 1))
        check(place.roman == "V7" && place.function == .dominant, "R CHORD KEY: G7 in C is V7, dominant (\(place.roman))")
        let ii = ChordAnalysis.place(root: 2, shape: .minor7, in: TonalCenter(root: 0, minor: false, mask: TonalReading.majorMask(0), locked: false, confidence: 1))
        check(ii.roman == "ii7" && ii.function == .predominant, "R CHORD KEY: Dm7 in C is ii7, predominant (\(ii.roman))")
        let sec = ChordAnalysis.place(root: 9, shape: .dominant7, in: TonalCenter(root: 0, minor: false, mask: TonalReading.majorMask(0), locked: false, confidence: 1))
        check(sec.source == .secondaryDominant(target: 2), "R CHORD KEY: A7 in C is V7 of ii")
        let bor = ChordAnalysis.place(root: 8, shape: .major, in: TonalCenter(root: 0, minor: false, mask: TonalReading.majorMask(0), locked: false, confidence: 1))
        check(bor.source == .borrowed && bor.roman == "♭VI", "R CHORD KEY: Ab in C is borrowed ♭VI (\(bor.roman))")
    }

    // MARK: Next chord

    static func distinct(_ s: ChordSuggestionSet) -> Bool { Set(s.suggestions.map(\.root)).count == s.suggestions.count }

    static func nextRegressions(_ check: (Bool, String) -> Void) {
        let progressions: [(String, [[Int]])] = [
            ("Cmaj7 Am7 Fmaj7", [[60, 64, 67, 71], [57, 60, 64, 67], [53, 57, 60, 64]]),
            ("Fm9 Dbmaj7 Bbm7", [[53, 56, 60, 63, 67], [61, 65, 68, 72], [58, 61, 65, 68]]),
            ("Dm7 G7 Cmaj7", [[62, 65, 69, 72], [55, 59, 62, 65], [60, 64, 67, 71]]),
        ]
        var primaries: [String] = []
        for (label, chords) in progressions {
            for advanced in [false, true] {
                var o = ChordAssistOptions(); o.advanced = advanced
                let s = suggest(progression(chords), options: o)
                let last = ChordGrouping.read(progression(chords)).chords.last?.chord
                check(s.suggestions.count == 4, "R CHORD NEXT: \(label) gives four suggestions (\(s.suggestions.count))")
                check(distinct(s), "R CHORD NEXT: \(label): four different chords (\(s.suggestions.map(\.name)))")
                check(Set(s.suggestions.map(\.role)).count >= 3, "R CHORD NEXT: \(label): at least three directions (\(s.suggestions.map(\.role.rawValue)))")
                check(!s.suggestions.contains { sg in last.map { $0.root == sg.root && $0.shape.family == sg.shape.family } ?? false },
                      "R CHORD NEXT: \(label): never the chord just played")
                check(s.recognized && s.start == 12 && s.length == 4, "R CHORD NEXT: \(label): next chord at beat 12 for 4 beats")
                if !advanced { check(!s.suggestions.contains { $0.shape.level >= 2 }, "R CHORD NEXT: \(label): Simple keeps to triads and sevenths") }
                check(zip(s.suggestions, s.suggestions.dropFirst()).allSatisfy { $0.score >= $1.score }, "R CHORD NEXT: \(label): the best leads")
                if !advanced { primaries.append(s.suggestions.first?.name ?? "") }
            }
        }
        // Context, not memorised answers.
        let fm = suggest(progression(progressions[1].1))
        check(fm.suggestions.contains { $0.root == 0 && $0.place.function == .dominant }, "R CHORD NEXT: after Bbm7 (iv) in F minor, the dominant on C is offered (\(fm.suggestions.map(\.name)))")
        let iiVI = suggest(progression(progressions[2].1))
        check(!iiVI.suggestions.contains { $0.root == 0 }, "R CHORD NEXT: after Cmaj7 the tonic isn't offered again")
        let cav = suggest(progression([[60, 64, 67], [53, 57, 60], [55, 59, 62, 65]]))
        check(cav.suggestions.first { $0.role == .resolve }?.root == 0, "R CHORD NEXT: after G7 in C, Resolve is C (\(cav.suggestions.map(\.name)))")
        let secondary = suggest(progression([[60, 64, 67], [57, 61, 64, 67]]), key: key(root: 0, minor: false))
        check(secondary.suggestions.first { $0.role == .resolve }?.root == 2, "R CHORD NEXT: A7 after C resolves to D (\(secondary.suggestions.map(\.name)))")
        let minor = suggest(progression([[57, 60, 64], [62, 65, 69]]), key: key(root: 9, minor: true))
        check(minor.suggestions.contains { $0.root == 4 && $0.shape.family == .dominant || $0.root == 4 && $0.shape.id == "maj" },
              "R CHORD NEXT: Am Dm offers the major dominant E (raised seventh) (\(minor.suggestions.map(\.name)))")
        let major = suggest(progression([[60, 64, 67], [65, 69, 72]]), key: key(root: 0, minor: false))
        check(major.suggestions.contains { $0.root == 7 && $0.place.function == .dominant }, "R CHORD NEXT: C F offers G (\(major.suggestions.map(\.name)))")
        check(Set(primaries).count > 1 && primaries.contains { !$0.hasPrefix("C") || $0.hasPrefix("C7") || $0.hasPrefix("Cm") },
              "R CHORD NEXT: the lead suggestion isn't always the tonic (\(primaries))")
        // Scale Lock and borrowing.
        var strict = ChordAssistOptions(); strict.includeBorrowed = false; strict.advanced = true
        let lk = key(root: 0, minor: false, lock: true)
        let locked = suggest(progression(progressions[0].1), key: lk, options: strict)
        check(locked.suggestions.allSatisfy { ChordRecognizer.rotate($0.shape.classMask, by: $0.root) & ~lk.mask & 0xFFF == 0 },
              "R CHORD NEXT: Scale Lock on, borrowing off: every suggestion stays in the key (\(locked.suggestions.map(\.name)))")
        var open = ChordAssistOptions(); open.includeBorrowed = true
        let lent = suggest(progression(progressions[0].1), key: lk, options: open)
        check(lent.suggestions.contains { ChordRecognizer.rotate($0.shape.classMask, by: $0.root) & ~lk.mask & 0xFFF != 0 },
              "R CHORD NEXT: Scale Lock on, borrowed chords on: a chord from outside the key may be offered (\(lent.suggestions.map(\.name)))")
        check(lent.key.locked && lent.key.root == 0, "R CHORD NEXT: the locked key stays the reference")
        // Styles change the vocabulary.
        var rnb = ChordAssistOptions(); rnb.style = .rnb; rnb.advanced = true
        let soul = suggest(progression(progressions[0].1), options: rnb)
        check(soul.suggestions.filter { $0.shape.level >= 1 }.count >= 3, "R CHORD NEXT: R&B leans on sevenths and ninths (\(soul.suggestions.map(\.name)))")
        var trap = ChordAssistOptions(); trap.style = .trap
        let tr = suggest(progression([[53, 56, 60], [49, 53, 56]]), key: key(root: 5, minor: true), options: trap)
        check(tr.suggestions.filter { $0.shape.level == 0 }.count >= 3, "R CHORD NEXT: Trap leans on triads and sus chords (\(tr.suggestions.map(\.name)))")
        var jazz = ChordAssistOptions(); jazz.style = .jazz; jazz.advanced = true
        let jz = suggest(progression([[62, 65, 69, 72]]), key: key(root: 0, minor: false), options: jazz)
        check(jz.suggestions.contains { $0.root == 7 && $0.place.function == .dominant }, "R CHORD NEXT: Jazz after ii offers V (\(jz.suggestions.map(\.name)))")
        // Every style answers with four distinct chords.
        for st in HarmonyStyle.allCases {
            var so = ChordAssistOptions(); so.style = st; so.advanced = true
            let s = suggest(progression(progressions[1].1), options: so)
            check(s.suggestions.count == 4 && distinct(s), "R CHORD NEXT: \(st.rawValue) gives four distinct chords")
        }
        // An empty region: the key alone, nothing claimed as recognised.
        let empty = suggest([], key: key(root: 5, minor: true))
        check(!empty.recognized && empty.suggestions.count == 4 && empty.key.root == 5 && empty.start == 0 && empty.length == 4,
              "R CHORD NEXT: an empty region suggests from the project key at the region's start, flagged not recognised")
        check(empty.suggestions.contains { $0.root == 5 }, "R CHORD NEXT: an empty region offers the key's home chord")
        // An insertion point inside the progression reads only what is before it.
        let mid = suggest(progression(progressions[2].1), insertAt: 4)
        check(mid.lastName == "Dm7" && mid.start == 4, "R CHORD NEXT: an insertion point after Dm7 reads the progression up to there (\(mid.lastName ?? "-"))")
        // Deterministic.
        check(suggest(progression(progressions[1].1)) == suggest(progression(progressions[1].1)), "R CHORD NEXT: the same notes always give the same answer")
        // Options survive saving; old saves without them open with the defaults.
        var o = ChordAssistOptions(); o.style = .gospel; o.automatic = false
        let data = (try? JSONEncoder().encode(o)) ?? Data()
        check((try? JSONDecoder().decode(ChordAssistOptions.self, from: data)) == o, "R CHORD NEXT: Chord Assist settings round-trip")
        check((try? JSONDecoder().decode(ChordAssistOptions.self, from: Data("{}".utf8))) == ChordAssistOptions(), "R CHORD NEXT: missing settings read as the defaults")
    }

    // MARK: Voicing

    static func voicingRegressions(_ check: (Bool, String) -> Void) {
        let toF = ChordVoicer.voicings(root: 5, shape: .major, previous: [60, 64, 67], autoVoiceLeading: true)
        check(toF.first?.pitches == [60, 65, 69], "R CHORD VOICING: C E G to F moves least as C F A (\(toF.first?.pitches ?? []))")
        let toC = ChordVoicer.voicings(root: 0, shape: .major7, previous: [55, 59, 62, 65], autoVoiceLeading: true)
        check((toC.first.map { ChordVoicer.movement([55, 59, 62, 65], $0.pitches) } ?? 99) <= 5, "R CHORD VOICING: G7 to Cmaj7 moves at most five semitones in all")
        let plain = ChordVoicer.voicings(root: 0, shape: .major7, previous: [55, 59, 62, 65], autoVoiceLeading: false)
        check(plain.first?.kind == .root, "R CHORD VOICING: voice leading off starts in root position")
        check(Set(plain.map(\.kind)) == [.root, .first, .second, .third, .open], "R CHORD VOICING: root position, three inversions and open are offered")
        for v in plain {
            check(Set(v.pitches.map { $0 % 12 }) == [0, 4, 7, 11], "R CHORD VOICING: \(v.kind.rawValue) keeps every chord tone")
        }
        let fresh = ChordVoicer.voicings(root: 7, shape: .dominant7, previous: [], autoVoiceLeading: true)
        check(fresh.allSatisfy { ($0.pitches.first ?? 0) >= 40 && ($0.pitches.last ?? 127) <= 86 }, "R CHORD VOICING: with nothing before, chords sit around middle C")
        let eleven = ChordVoicer.voicings(root: 2, shape: .minor11, previous: [], autoVoiceLeading: true)
        check(eleven.first.map { $0.pitches.count == 5 } ?? false, "R CHORD VOICING: an eleventh drops its fifth (five voices)")
    }

    // MARK: Slot, gate, bubble

    static func slotGateBubbleRegressions(_ check: (Bool, String) -> Void) {
        let three = ChordGrouping.read(progression([[60, 64, 67], [65, 69, 72], [67, 71, 74]]))
        var s = ChordAssistSlot.slot(chords: three.chords, insertAt: nil, snap: 0.25, beatsPerBar: 4, contentStart: 0)
        check(s.start == 12 && s.length == 4, "R CHORD SLOT: after three one-bar chords the next is at beat 12 for a bar")
        var stabs: [MidiNote] = []
        for i in 0..<4 { stabs += notes([60, 64, 67], at: Double(i) * 2, length: 0.5) }
        stabs += notes([65, 69, 72], at: 8, length: 0.5)
        s = ChordAssistSlot.slot(chords: ChordGrouping.read(stabs).chords, insertAt: nil, snap: 0.25, beatsPerBar: 4, contentStart: 0)
        check(s.length == 2 && s.start == 8.5, "R CHORD SLOT: stabs every two beats give two-beat chords (\(s))")
        s = ChordAssistSlot.slot(chords: three.chords, insertAt: 5.3, snap: 1, beatsPerBar: 4, contentStart: 0)
        check(s.start == 5, "R CHORD SLOT: a picked insertion point lands on the snap")
        s = ChordAssistSlot.slot(chords: [], insertAt: nil, snap: 0.25, beatsPerBar: 3, contentStart: 8)
        check(s.start == 8 && s.length == 3, "R CHORD SLOT: nothing to go by: a bar at the region's start")
        // Gate: the sparkle only for progressions.
        check(three.progressionIsLatest(), "R CHORD GATE: chords drawn last: a progression is being built")
        let melodyAfter = ChordGrouping.read(progression([[60, 64, 67], [65, 69, 72]]) + notes([72], at: 8, length: 1) + notes([74], at: 9, length: 1))
        check(!melodyAfter.progressionIsLatest(), "R CHORD GATE: a melody drawn after the chords hides the sparkle")
        let melodyOver = ChordGrouping.read(progression([[60, 64, 67], [65, 69, 72]]) + notes([76], at: 5, length: 0.5))
        check(melodyOver.progressionIsLatest(), "R CHORD GATE: a melody over the chords keeps the progression")
        check(!ChordGrouping.read(notes([60], at: 0) + notes([62], at: 1)).progressionIsLatest(), "R CHORD GATE: melody alone: no sparkle")
        let o = ChordAssistOptions()
        check(ChordAssistGate.showsSparkle(options: o, sequencerLane: false, editing: false, toolAllows: true, melodySelected: false, reading: true),
              "R CHORD GATE: a progression shows the sparkle")
        check(!ChordAssistGate.showsSparkle(options: o, sequencerLane: false, editing: true, toolAllows: true, melodySelected: false, reading: true),
              "R CHORD GATE: hidden while a note is being drawn or dragged")
        check(!ChordAssistGate.showsSparkle(options: o, sequencerLane: false, editing: false, toolAllows: true, melodySelected: true, reading: true),
              "R CHORD GATE: hidden while single notes are selected")
        check(!ChordAssistGate.showsSparkle(options: o, sequencerLane: true, editing: false, toolAllows: true, melodySelected: false, reading: true),
              "R CHORD GATE: never on a step sequencer lane")
        check(!ChordAssistGate.showsSparkle(options: o, sequencerLane: false, editing: false, toolAllows: false, melodySelected: false, reading: true),
              "R CHORD GATE: hidden with Paint, Scissors or Marquee")
        var manual = o; manual.automatic = false
        check(!ChordAssistGate.showsSparkle(options: manual, sequencerLane: false, editing: false, toolAllows: true, melodySelected: false, reading: true),
              "R CHORD GATE: Manual shows no sparkle")
        check(ChordAssistGate.showsBubble(options: manual, sequencerLane: false, editing: false, expanded: true), "R CHORD GATE: Manual still opens the bubble on request")
        var off = o; off.enabled = false
        check(!ChordAssistGate.showsBubble(options: off, sequencerLane: false, editing: false, expanded: true), "R CHORD GATE: Chord Assist off shows nothing")
        check(ChordAssistGate.melodySelected(notes([60], at: 0)), "R CHORD GATE: one selected note is melody")
        check(!ChordAssistGate.melodySelected(notes([60, 64, 67], at: 0)), "R CHORD GATE: a selected chord is not melody")
        check(!ChordAssistGate.melodySelected([]), "R CHORD GATE: nothing selected is not melody")
        // Bubble placement.
        let bounds = CGRect(x: 0, y: 24, width: 800, height: 400)
        let size = CGSize(width: 236, height: 120)
        var p = ChordBubbleLayout.place(anchor: CGPoint(x: 300, y: 200), size: size, bounds: bounds, obstacles: [])
        check(p.frame.minX >= 300 && p.pointer == .left, "R CHORD BUBBLE: right of the next chord when there is room")
        p = ChordBubbleLayout.place(anchor: CGPoint(x: 760, y: 200), size: size, bounds: bounds, obstacles: [])
        check(p.frame.maxX <= 760 && p.pointer == .right, "R CHORD BUBBLE: near the right edge it sits on the left")
        p = ChordBubbleLayout.place(anchor: CGPoint(x: 300, y: 30), size: size, bounds: bounds, obstacles: [])
        check(bounds.contains(p.frame), "R CHORD BUBBLE: near the top it stays inside the grid")
        let notesInWay = [CGRect(x: 300, y: 150, width: 400, height: 100)]
        p = ChordBubbleLayout.place(anchor: CGPoint(x: 300, y: 200), size: size, bounds: bounds, obstacles: notesInWay)
        check(p.frame.intersection(notesInWay[0]).isNull || p.frame.intersection(notesInWay[0]).height * p.frame.intersection(notesInWay[0]).width < 0.25 * size.width * size.height,
              "R CHORD BUBBLE: it moves off notes in its way")
        var inside = true
        for x in stride(from: 0.0, through: 800.0, by: 40) {
            for y in stride(from: 24.0, through: 424.0, by: 40) {
                let q = ChordBubbleLayout.place(anchor: CGPoint(x: x, y: y), size: size, bounds: bounds, obstacles: [])
                if !bounds.contains(q.frame) || q.pointerY < 14 || q.pointerY > size.height - 14 { inside = false }
            }
        }
        check(inside, "R CHORD BUBBLE: anywhere on the grid, the bubble and its pointer stay inside")
    }
}
