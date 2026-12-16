// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: the factory MIDI patterns (R MIDI PATTERNS)
//
// Model/MIDIPatternLibrary.swift and Resources/MIDIPatterns: the index decodes, there are 1,706
// patterns over 15 genres (at least 113 each), every genre has chords, melodies, basslines and a full loop, and the
// app's own reader (Model/MIDIFile.swift) opens every file with the listed tempo, meter, parts and
// length. Placing one with Match Project Tempo gives clips of the pattern's whole bars, and the
// placed clips get a key tag (Model/MidiKeyDetect.swift).
// Pure Foundation: tools/midipatterns/check.sh runs these lines on Linux.

enum MIDIPatternSelfTest {
    /// Linux: the repository's Resources/MIDIPatterns. On the iPad the app bundle is read.
    static var folder: URL? = nil

    static func run(_ check: (Bool, String) -> Void) {
        if let folder { MIDIPatternLibrary.folderOverride = folder }
        let all = MIDIPatternLibrary.all
        check(MIDIPatternDegrees.shortKey("A minor") == "Am"
              && MIDIPatternDegrees.shortKey("Eb dorian") == "Eb Dorian",
              "R MIDI PATTERNS: compact key labels retain the scale mode")
        check(MIDIPatternDegrees.line(key: "A minor", progression: "Am | G | F") == "1-7-6"
              && MIDIPatternDegrees.line(key: "C major", progression: "C | F | Em") == "1-4-3"
              && MIDIPatternDegrees.line(key: "F# minor", progression: "F#m | A | E | D") == "1-3-7-6",
              "R MIDI PATTERNS: numeric degrees are relative to the declared tonic and mode")
        check(MIDIPatternDegrees.line(key: "C minor", progression: "Cm | . | Abmaj7/G | Cm9 | G7sus4 G7b9") == "1-6-1-5"
              && MIDIPatternDegrees.line(key: "C major", progression: "C | Bb | F#7") == "1-♭7-♯4"
              && MIDIPatternDegrees.line(key: "Eb dorian", progression: "Ebm9 | Ab13 | Gbmaj7#11") == "1-4-3"
              && MIDIPatternDegrees.line(key: "A harmonic minor", progression: "Am | G#dim | G") == "1-7-♭7",
              "R MIDI PATTERNS: slash bass, holds, recurring roots, chromatic roots and modes preserve root order")
        let missingDegrees = all.filter { $0.degreeLine.isEmpty }
        check(!all.isEmpty && missingDegrees.isEmpty,
              "R MIDI PATTERNS: every factory pattern has an ordered degree label (\(missingDegrees.count) missing)")
        check(all.allSatisfy { $0.browserMetadata.hasSuffix("\($0.bpm) BPM") },
              "R MIDI PATTERNS: factory metadata shows the original tempo")
        check(all.count == 1706, "R MIDI PATTERNS: 1,706 factory patterns listed (\(all.count))")
        let ownerPatterns = all.filter { $0.style == "Owner progressions" }
        check(ownerPatterns.count == 6 && Set(ownerPatterns.map(\.title)).count == 6,
              "R MIDI PATTERNS: six distinct owner progressions are playable")
        for g in MIDIPatternLibrary.genres {
            let n = all.filter { $0.genre == g }.count
            check(n >= 113, "R MIDI PATTERNS: \(g) has at least 113 patterns (\(n))")
        }
        check(MIDIPatternLibrary.genres.count == 15, "R MIDI PATTERNS: 15 genres")
        check(Set(all.map(\.id)).count == all.count, "R MIDI PATTERNS: pattern ids are unique")
        for g in MIDIPatternLibrary.genres {
            let parts = Set(MIDIPatternLibrary.patterns(genre: g).map(\.part))
            check(parts == Set(MIDIPatternLibrary.parts), "R MIDI PATTERNS: \(g) has chords, melodies, basslines and a full loop")
        }
        var opened = 0, keyed = 0
        var problems: [String] = []
        for p in all {
            guard let url = MIDIPatternLibrary.url(p), let data = try? Data(contentsOf: url),
                  let file = try? MIDIFile.parse(data) else { problems.append("\(p.file) doesn't open"); continue }
            opened += 1
            if file.openingTempo.map({ abs($0 - Double(p.bpm)) > 0.01 }) ?? true { problems.append("\(p.file) tempo") }
            if file.openingMeter?.numerator != p.beatsPerBar || file.openingMeter?.denominator != 4 { problems.append("\(p.file) meter") }
            if file.parts.map(\.name) != p.tracks { problems.append("\(p.file) parts \(file.parts.map(\.name))") }
            let plan = MIDIFileImport.plan(file, fileName: p.title, choice: .matchProject, songTempo: 120,
                                           songBeatsPerBar: p.beatsPerBar, tempoRange: 20...999)
            let whole = Double(p.bars * p.beatsPerBar)
            if plan.clips.count != p.tracks.count || plan.clips.contains(where: { abs($0.lengthBeats - whole) > 0.001 }) {
                problems.append("\(p.file) clips are not \(p.bars) bars")
            }
            if MidiKeyDetect.key(parts: file.parts.map { (channel: $0.channel, notes: $0.notes) }) != nil { keyed += 1 }
        }
        check(opened == all.count && problems.isEmpty, "R MIDI PATTERNS: every file opens with its tempo, meter, parts and whole-bar clips" + (problems.isEmpty ? "" : " (\(problems.prefix(4).joined(separator: "; ")))"))
        // Once placed, every clip gets a key tag (a sparse bassline may honestly not).
        check(keyed >= all.count * 95 / 100, "R MIDI PATTERNS: placed patterns get a key tag (\(keyed) of \(all.count))")
    }
}
