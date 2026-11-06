// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Sequencer stacks: the pattern and its steps (pure)
//
// A sequencer stack (Model/Session+Sequencer.swift) is a Summing Stack whose main carries
// `SequencerSettings`; every subtrack is one sound (a row). The steps are ordinary MIDI notes
// in each row's own region, so the Tracks area, the piano roll, Undo, export and the engine all
// see them with nothing extra: a lit step is a note at that step's beat, on the row's pitch.
//
//   pattern start   the song beat the step grid edits from (a bar line)
//   steps × rate    the pattern's length (16 × 1/16 = one bar of 4/4)
//   swing           every second step is pushed late by this fraction of a step
//
// The region a row edits is its MIDI region that holds the pattern start. Positions follow
// the engine's looping rule (MidiPlan.build): in each repeat the region plays content beats
// offset ..< offset + period. A step that would fall in a later repeat of a region shorter
// than the pattern, or past the region's end, is `.outside`: it shows, but can't be lit.
//
// Only Foundation, Region and MidiNote are used here, so tools/sequencer/check.sh can compile
// it on Linux.

/// The step length of a sequencer stack (Logic's step rate).
enum SequencerRate: String, Codable, CaseIterable, Identifiable {
    case quarter = "1/4", eighth = "1/8", eighthTriplet = "1/8T", sixteenth = "1/16", sixteenthTriplet = "1/16T", thirtySecond = "1/32"
    var id: String { rawValue }
    /// One step, in beats (quarter notes).
    var beats: Double {
        switch self {
        case .quarter: return 1
        case .eighth: return 0.5
        case .eighthTriplet: return 1.0 / 3
        case .sixteenth: return 0.25
        case .sixteenthTriplet: return 1.0 / 6
        case .thirtySecond: return 0.125
        }
    }
    /// Steps that make one beat group on the grid (shaded alternately).
    var groupSize: Int {
        switch self {
        case .quarter: return 4
        case .eighth: return 2
        case .eighthTriplet: return 3
        case .sixteenth: return 4
        case .sixteenthTriplet: return 6
        case .thirtySecond: return 8
        }
    }
}

/// On a sequencer stack's main track: how its step grid is laid out.
struct SequencerSettings: Codable, Equatable {
    var steps = 16
    var rate: SequencerRate = .sixteenth
    /// The song beat the grid edits from (kept on a bar line).
    var patternStartBeat = 0.0
    /// 0 … 0.5 of a step: how late every second step plays.
    var swing = 0.0

    static let stepChoices = [8, 12, 16, 24, 32, 48, 64]
    static let swingChoices = [0.0, 0.1, 0.2, 0.3, 0.4, 0.5]
    static let maxRows = 32

    init(steps: Int = 16, rate: SequencerRate = .sixteenth, patternStartBeat: Double = 0, swing: Double = 0) {
        self.steps = steps
        self.rate = rate
        self.patternStartBeat = patternStartBeat
        self.swing = swing
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        steps = min(64, max(1, (try? c.decodeIfPresent(Int.self, forKey: .steps)) ?? 16))
        rate = ((try? c.decodeIfPresent(SequencerRate.self, forKey: .rate)) ?? nil) ?? .sixteenth
        patternStartBeat = max(0, (try? c.decodeIfPresent(Double.self, forKey: .patternStartBeat)) ?? 0)
        swing = min(0.5, max(0, (try? c.decodeIfPresent(Double.self, forKey: .swing)) ?? 0))
    }

    var patternLengthBeats: Double { Double(steps) * rate.beats }

    /// Where step `i` starts, counted from the pattern start (swing included).
    func offset(ofStep i: Int) -> Double {
        Double(i) * rate.beats + (i % 2 == 1 ? swing * rate.beats : 0)
    }
}

/// What one cell of a row shows.
enum SequencerCell: Equatable {
    case off
    case on(velocity: Int)
    /// Past the end of the row's region, or in a later repeat of a shorter loop.
    case outside

    var isOn: Bool { if case .on = self { return true } else { return false } }
}

enum SequencerSteps {
    /// The row pitch new sounds get: Quick Sampler maps a dropped sound from C1 (QSPatch.defaultRootKey),
    /// so this note plays it at its own pitch. Checked against QSPatch in the self-test.
    static let defaultPitch = 24
    private static let eps = 1e-9

    /// The region a row edits: its MIDI region that holds the pattern start (one starting there first).
    static func patternRegion(in regions: [Region], at beat: Double) -> Region? {
        let holding = regions.filter { $0.kind == .midi && $0.startBeats <= beat + eps && beat < $0.endBeats - eps }
        return holding.first { abs($0.startBeats - beat) < eps } ?? holding.first
    }

    /// One repeat of a region, in beats.
    static func period(_ r: Region) -> Double {
        r.looped ? max(r.loopLengthBeats > 0 ? r.loopLengthBeats : r.lengthBeats, 1.0 / 64) : .infinity
    }

    /// Where step `i` sits in the region's content (nil = `.outside`).
    static func contentBeat(step i: Int, settings s: SequencerSettings, region r: Region) -> Double? {
        guard i >= 0, i < s.steps else { return nil }
        let p = period(r)
        let fromStart = s.patternStartBeat - r.startBeats
        guard fromStart >= -eps else { return nil }
        // The pattern start's place in its repeat, then the step from there.
        let base = p.isFinite ? fromStart.truncatingRemainder(dividingBy: p) : fromStart
        let inRepeat = base + s.offset(ofStep: i)
        guard inRepeat < p - eps else { return nil }                                   // a later repeat
        guard s.patternStartBeat + s.offset(ofStep: i) < r.endBeats - eps else { return nil }   // past the end
        return inRepeat + r.offsetBeats
    }

    /// The notes on `pitch` that make step `i` lit (starting within half a step of it).
    static func noteIndices(step i: Int, pitch: Int, settings s: SequencerSettings, region r: Region) -> [Int] {
        guard let c = contentBeat(step: i, settings: s, region: r) else { return [] }
        let half = s.rate.beats / 2
        return r.notes.indices.filter { r.notes[$0].pitch == pitch && r.notes[$0].startBeats >= c - half - eps && r.notes[$0].startBeats < c + half - eps }
    }

    /// Every cell of a row (`region` nil = no region yet: every cell is off).
    static func cells(pitch: Int, settings s: SequencerSettings, region r: Region?) -> [SequencerCell] {
        (0..<s.steps).map { i in
            guard let r else { return .off }
            guard contentBeat(step: i, settings: s, region: r) != nil else { return .outside }
            let hits = noteIndices(step: i, pitch: pitch, settings: s, region: r)
            guard let first = hits.first else { return .off }
            return .on(velocity: hits.map { r.notes[$0].velocity }.max() ?? r.notes[first].velocity)
        }
    }

    /// Lights (`on`) or clears the given steps. A step already lit keeps its note.
    static func setting(_ on: Bool, steps: [Int], pitch: Int, velocity: Int, settings s: SequencerSettings, region: Region) -> Region {
        var r = region
        for i in steps {
            let hits = noteIndices(step: i, pitch: pitch, settings: s, region: r)
            if on {
                guard hits.isEmpty, let c = contentBeat(step: i, settings: s, region: r) else { continue }
                r.notes.append(MidiNote(pitch: pitch, startBeats: c, lengthBeats: s.rate.beats,
                                        velocity: min(127, max(1, velocity))))
            } else if !hits.isEmpty {
                let gone = Set(hits)
                r.notes = r.notes.enumerated().filter { !gone.contains($0.offset) }.map(\.element)
            }
        }
        return r
    }

    /// A lit step's velocity.
    static func settingVelocity(_ velocity: Int, step i: Int, pitch: Int, settings s: SequencerSettings, region: Region) -> Region {
        var r = region
        for k in noteIndices(step: i, pitch: pitch, settings: s, region: r) { r.notes[k].velocity = min(127, max(1, velocity)) }
        return r
    }

    /// Clears every step of the row (notes elsewhere in the region stay).
    static func clearing(pitch: Int, settings s: SequencerSettings, region: Region) -> Region {
        setting(false, steps: Array(0..<s.steps), pitch: pitch, velocity: 1, settings: s, region: region)
    }

    /// Moves the row's lit steps from where `old` put them in `original` to where `new` puts
    /// them in `resized` (the same region after `resized(_:settings:)`): a new rate, swing or
    /// length keeps step 3 on step 3, like Logic. Steps past the new length keep their notes.
    static func retimed(pitch: Int, from old: SequencerSettings, to new: SequencerSettings, original: Region, resized: Region) -> Region {
        var r = resized
        for i in 0..<old.steps {
            guard let to = contentBeat(step: i, settings: new, region: resized) else { continue }
            for k in noteIndices(step: i, pitch: pitch, settings: old, region: original) where k < r.notes.count {
                r.notes[k].startBeats = to
                r.notes[k].lengthBeats = new.rate.beats
            }
        }
        return r
    }

    /// A new region for a row: at the pattern start, looping the pattern, four bars long (or
    /// the pattern, if that is longer), never running into the row's next region.
    static func newRegion(name: String, settings s: SequencerSettings, beatsPerBar: Double, nextRegionStart: Double?) -> Region {
        let pattern = max(s.patternLengthBeats, 1.0 / 64)
        var length = (max(4 * beatsPerBar, pattern) / pattern).rounded(.up) * pattern
        if let next = nextRegionStart, next > s.patternStartBeat { length = min(length, next - s.patternStartBeat) }
        return Region(kind: .midi, name: name, startBeats: s.patternStartBeat, lengthBeats: max(length, 1.0 / 64),
                      looped: true, loopLengthBeats: pattern)
    }

    /// The pattern changed length: a region that starts at the pattern start loops the new
    /// pattern and is at least one pattern long.
    static func resized(_ region: Region, settings s: SequencerSettings, nextRegionStart: Double?) -> Region {
        guard abs(region.startBeats - s.patternStartBeat) < eps else { return region }
        var r = region
        r.looped = true
        r.offsetBeats = 0
        r.loopLengthBeats = s.patternLengthBeats
        var length = max(r.lengthBeats, s.patternLengthBeats)
        if let next = nextRegionStart, next > r.startBeats { length = min(length, next - r.startBeats) }
        r.lengthBeats = length
        return r
    }

    /// The step the song position is on (for the step lights), or nil.
    static func currentStep(songBeat: Double, settings s: SequencerSettings, region r: Region) -> Int? {
        guard songBeat >= r.startBeats - eps, songBeat < r.endBeats - eps, s.patternStartBeat >= r.startBeats - eps else { return nil }
        let p = period(r)
        let now = p.isFinite ? (songBeat - r.startBeats).truncatingRemainder(dividingBy: p) : songBeat - r.startBeats
        let base = p.isFinite ? (s.patternStartBeat - r.startBeats).truncatingRemainder(dividingBy: p) : s.patternStartBeat - r.startBeats
        let rel = now - base
        guard rel >= -eps else { return nil }
        let i = Int((rel + eps) / s.rate.beats)
        return i < s.steps ? i : nil
    }

    /// The bar line at or before `beat`.
    static func barStart(_ beat: Double, beatsPerBar: Double) -> Double {
        let bpb = max(beatsPerBar, 1)
        return max(0, (beat / bpb + eps).rounded(.down) * bpb)
    }

    /// The note name of a row's pitch (C1 = 24, like the Play Surface).
    static func noteName(_ pitch: Int) -> String {
        let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
        let p = min(127, max(0, pitch))
        return names[p % 12] + String(p / 12 - 1)
    }
}
