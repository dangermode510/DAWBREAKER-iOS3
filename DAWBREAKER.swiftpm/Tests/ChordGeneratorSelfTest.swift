// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - R CHORD GENERATOR: LOCKSMITH's music (Model/ChordGenerator.swift)
//
// Pure: runs in the app's self-test and on Linux (tools/chordgen/check.sh). Every chord symbol of
// the factory progressions reads; every TYPE has progressions in the common scales; every clip is
// in the project's key, its notes belong to their chords, voices move smoothly, the length is
// whole bars, and the same settings make the same clip. The Session side (the drop and Place)
// is R CHORD PLACE in Tests/ChordGeneratorSessionSelfTest.swift.

enum ChordGeneratorSelfTest {
    static let scales = ["major", "minor", "dorian", "mixolydian", "harmonic-minor", "phrygian", "blues", "lydian",
                         "melodic-minor", "major-pentatonic", "minor-pentatonic", "chromatic"]

    static func run(_ check: (Bool, String) -> Void) {
        let all = MIDIPatternLibrary.all
        check(all.count >= 1700 && all.allSatisfy { $0.progression != nil }, "R CHORD GENERATOR: every factory pattern lists its progression")

        // Every symbol reads.
        var unread = Set<String>()
        for p in all {
            for sym in (p.progression ?? "").split(whereSeparator: { $0 == "|" || $0 == " " }) where GeneratorChord.parse(String(sym)) == nil {
                unread.insert(String(sym))
            }
        }
        check(unread.isEmpty, "R CHORD GENERATOR: every chord symbol reads" + (unread.isEmpty ? "" : " (not: \(unread.sorted().prefix(8).joined(separator: ", ")))"))

        // Spelling and transposition.
        check(GeneratorChord.parse("Abmaj7").map { c in [0, 4, 7, 11].map { c.spell($0, flats: true) } } == ["Ab", "C", "Eb", "G"],
              "R CHORD GENERATOR: Abmaj7 is spelled Ab C Eb G")
        check(GeneratorChord.parse("E7#9").map { c in [0, 4, 10, 15].map { c.spell($0, flats: false) } } == ["E", "G#", "D", "G"],
              "R CHORD GENERATOR: E7#9 is spelled E G# D G")
        check(GeneratorChord.transpose("F/G", by: 2, flats: false) == "G/A" && GeneratorChord.transpose("Cm9", by: 10, flats: true) == "Bbm9",
              "R CHORD GENERATOR: chords move into the new key with their slash bass")
        check(ChordGenerator.usesFlats(root: 5, scaleID: "major", minor: false) && !ChordGenerator.usesFlats(root: 7, scaleID: "major", minor: false)
              && ChordGenerator.usesFlats(root: 2, scaleID: "minor", minor: true) && !ChordGenerator.usesFlats(root: 4, scaleID: "minor", minor: true),
              "R CHORD GENERATOR: F major and D minor spell with flats, G major and E minor with sharps")

        // Every TYPE has progressions in every common scale, at 4 and 8 bars.
        var empty: [String] = []
        for g in MIDIPatternLibrary.genres {
            for sc in scales {
                let minor = !["major", "mixolydian", "lydian", "major-pentatonic"].contains(sc)
                for bars in ChordGeneratorSettings.barChoices where ChordGenerator.pool(all, genre: g, scaleID: sc, minor: minor, bars: bars).isEmpty {
                    empty.append("\(g) \(sc) \(bars)")
                }
            }
        }
        check(empty.isEmpty, "R CHORD GENERATOR: every type has progressions in every common scale" + (empty.isEmpty ? "" : " (none: \(empty.prefix(6).joined(separator: ", ")))"))
        let neoMinor = ChordGenerator.pool(all, genre: "Neo Soul", scaleID: "minor", minor: true, bars: 4)
        check(neoMinor.count >= 8 && neoMinor.allSatisfy { ChordGenerator.splitKey($0.key)?.mode == "minor" },
              "R CHORD GENERATOR: a minor project gets minor progressions (\(neoMinor.count) Neo Soul)")

        // Clips: every type, every key, a spread of controls.
        var bad: [String] = []
        var moves: [Double] = []
        var clips = 0
        for (gi, g) in MIDIPatternLibrary.genres.enumerated() {
            for root in 0..<12 {
                let minor = (root + gi) % 2 == 0
                let sc = minor ? "minor" : "major"
                var s = ChordGeneratorSettings()
                s.genre = g
                s.colour = ChordGenColour.allCases[(root + gi) % 4]
                s.rhythm = ChordGenRhythm.allCases[(root * 3 + gi) % ChordGenRhythm.allCases.count]
                s.voicing = ChordGenVoicing.allCases[(root + 2 * gi) % 3]
                s.bass = root % 3 != 0
                s.octave = root % 3 - 1
                s.bars = root % 2 == 0 ? 4 : 8
                s.seed = UInt64(root * 31 + gi + 1)
                let pool = ChordGenerator.pool(all, genre: g, scaleID: sc, minor: minor, bars: s.bars)
                guard let pat = ChordGenerator.pick(pool, seed: s.seed, avoiding: nil) else { bad.append("\(g): no progression"); continue }
                let p = ChordGenerator.make(from: pat, settings: s, root: root, scaleID: sc, minor: minor)
                clips += 1
                let label = "\(g) \(GeneratorChord.sharpNames[root]) \(sc) \(s.colour.rawValue)/\(s.rhythm.rawValue)/\(s.voicing.rawValue)"
                if let e = problem(p, pattern: pat, settings: s, root: root, scaleID: sc, minor: minor) { bad.append(label + ": " + e) }
                if s.voicing == .close && s.rhythm == .held { moves.append(topMovement(p, bass: s.bass)) }
                // The same settings make the same clip.
                if ChordGenerator.make(from: pat, settings: s, root: root, scaleID: sc, minor: minor).notes.map(\.pitch) != p.notes.map(\.pitch) {
                    bad.append(label + ": not repeatable")
                }
            }
        }
        check(bad.isEmpty, "R CHORD GENERATOR: \(clips) clips in their key, chord notes in their chords, whole bars" + (bad.isEmpty ? "" : " (\(bad.prefix(4).joined(separator: "; ")))"))
        let avg = moves.isEmpty ? 0 : moves.reduce(0, +) / Double(moves.count)
        check(avg <= 4.5, "R CHORD GENERATOR: the top voice moves \(String(format: "%.1f", avg)) semitones a chord on average (voice-led)")

        // GENERATE never repeats the last progression; ‹ › walk the pool.
        if neoMinor.count > 1 {
            var last = neoMinor[0].id, repeats = 0
            for seed in 1...50 as ClosedRange<UInt64> {
                let p = ChordGenerator.pick(neoMinor, seed: seed, avoiding: last)!
                if p.id == last { repeats += 1 }
                last = p.id
            }
            check(repeats == 0, "R CHORD GENERATOR: Generate never gives the same progression twice in a row")
        }

        // Triads are three notes; Full keeps the extensions.
        if let pat = neoMinor.first {
            var s = ChordGeneratorSettings(); s.genre = "Neo Soul"; s.bass = false; s.humanize = false
            s.colour = .triads
            let tri = ChordGenerator.make(from: pat, settings: s, root: 9, scaleID: "minor", minor: true)
            s.colour = .full
            let full = ChordGenerator.make(from: pat, settings: s, root: 9, scaleID: "minor", minor: true)
            let chordSizes = { (p: GeneratedProgression) -> [Int] in p.spans.map { sp in p.notes.filter { abs($0.startBeats - sp.startBeats) < 1e-6 }.count } }
            check(chordSizes(tri).allSatisfy { $0 <= 3 } && chordSizes(full).contains { $0 >= 4 },
                  "R CHORD GENERATOR: Triads play three notes, Full keeps the 7ths and extensions")
            // Octave moves the chords by twelve.
            s.octave = 1
            let up = ChordGenerator.make(from: pat, settings: s, root: 9, scaleID: "minor", minor: true)
            check(zip(up.notes, full.notes).allSatisfy { $0.pitch == $1.pitch + 12 }, "R CHORD GENERATOR: Octave +1 is the same clip an octave up")
            // The sphere's names are the chords' notes.
            let names = Set(full.allNoteNames.compactMap { GeneratorChord.pitchClass(Substring($0)) })
            let played = Set(full.notes.map { $0.pitch % 12 })
            check(played.isSubset(of: names), "R CHORD GENERATOR: the sphere shows every note the clip plays")
        }

        // Fast enough to make on a tap (the window makes one per control change).
        if let pat = neoMinor.first {
            var s = ChordGeneratorSettings(); s.bars = 8; s.rhythm = .arpUpDown
            let t0 = Date()
            for i in 0..<200 { s.seed = UInt64(i + 1); _ = ChordGenerator.make(from: pat, settings: s, root: i % 12, scaleID: "minor", minor: true) }
            let ms = Date().timeIntervalSince(t0) / 200 * 1000
            check(ms < 2, "R CHORD GENERATOR: one progression takes \(String(format: "%.3f", ms)) ms to make (under 2 ms)")
        }
    }

    /// What is wrong with a clip, nil when nothing.
    static func problem(_ p: GeneratedProgression, pattern: MIDIPattern, settings s: ChordGeneratorSettings, root: Int,
                        scaleID: String, minor: Bool) -> String? {
        guard !p.notes.isEmpty, !p.spans.isEmpty else { return "no notes" }
        guard abs(p.lengthBeats - Double(s.bars) * 4) < 1e-9 else { return "length \(p.lengthBeats) beats for \(s.bars) bars" }
        for n in p.notes {
            if n.pitch < 24 || n.pitch > 100 { return "note \(n.pitch) out of range" }
            if n.startBeats < 0 || n.endBeats > p.lengthBeats + 1e-6 || n.lengthBeats < MidiNote.minimumLengthBeats - 1e-9 { return "note outside the clip" }
            if n.velocity < 1 || n.velocity > 127 { return "velocity \(n.velocity)" }
        }
        // In the key: the first chord sits where the pattern's first chord sits in its own key.
        guard let first = (pattern.progression ?? "").split(whereSeparator: { $0 == "|" || $0 == " " }).first,
              let src = GeneratorChord.parse(String(first)), let tonic = ChordGenerator.splitKey(pattern.key)?.tonic else { return "unreadable source" }
        let want = ((src.root - tonic) % 12 + 12 + ChordGenerator.targetTonic(pattern, root: root, scaleID: scaleID, minor: minor)) % 12
        if p.spans[0].chord.root != want { return "first chord on \(p.spans[0].chord.root), wanted \(want)" }
        // Every note belongs to the chord sounding when it starts (the bass may be the slash bass).
        for sp in p.spans {
            var allowed = Set(ChordGenerator.colour(sp.chord, s.colour).map { (sp.chord.root + $0) % 12 })
            allowed.insert(sp.chord.bass)
            for n in p.notes where n.startBeats >= sp.startBeats - 0.02 && n.startBeats < sp.startBeats + sp.lengthBeats - 0.02 {
                if !allowed.contains(n.pitch % 12) { return "\(n.pitch) not in \(sp.chord.symbol)" }
            }
            // The chord's third (or sus) is there.
            let third = [4, 3, 5, 2].first { sp.chord.has($0) }
            if let th = third, s.colour != .triads || sp.chord.intervals.contains(th) {
                let pc = (sp.chord.root + th) % 12
                if !p.notes.contains(where: { $0.startBeats >= sp.startBeats - 0.02 && $0.startBeats < sp.startBeats + sp.lengthBeats - 0.02 && $0.pitch % 12 == pc }) {
                    return "\(sp.chord.symbol) has no third"
                }
            }
        }
        return nil
    }

    /// The top voice's average move from chord to chord.
    static func topMovement(_ p: GeneratedProgression, bass: Bool) -> Double {
        var tops: [Int] = []
        for sp in p.spans {
            let at = p.notes.filter { abs($0.startBeats - sp.startBeats) < 0.03 }.map(\.pitch)
            if let t = at.max() { tops.append(t) }
        }
        guard tops.count > 1 else { return 0 }
        return Double(zip(tops, tops.dropFirst()).reduce(0) { $0 + abs($1.0 - $1.1) }) / Double(tops.count - 1)
    }
}
