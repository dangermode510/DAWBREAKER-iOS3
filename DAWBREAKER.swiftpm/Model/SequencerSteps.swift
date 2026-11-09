// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - The drum step sequencer: lanes, steps and the notes they play (pure)
//
// FL Studio style (2026-11-06): 4-bar lanes of 16 steps, drop-down lanes, pull-down note
// repeats, lane fills (every step / 2 / 4), swing, humanize and quantize.
//
// A sequencer stack (Model/Session+Sequencer.swift) is a Summing Stack whose main carries
// `SequencerSettings`; every subtrack is one lane (one sound on Quick Sampler). A lane's steps
// live on its track as a `DrumLane`: 64 steps (4 bars of 16ths), each with
//
//   on        lit or not (the key looks the same either way; only its lamp lights)
//   velocity  1 … 127                         VELOCITY drop-down lane
//   pitch     −24 … +24 semitones on the lane  PITCH drop-down lane
//   offset    −0.5 … +0.5 of a step (late +)   OFFSET drop-down lane
//   chance    0 … 1, how often it plays        CHANCE drop-down lane (the engine rolls it per pass)
//   repeats   1 … 8 note repeats in the step   pull down on a lit step
//
// The steps are the source; the lane's MIDI region holding the pattern start is rendered from
// them (`rendered`), so the Tracks area, the engine, Undo and save all see ordinary notes.
// The pattern is `bars` × 16 steps of 1/16 (4/4 bars), looping in the region.
//
// Only Foundation, Region and MidiNote are used here, so tools/sequencer/check.sh can compile
// it on Linux.

/// The kit sounds a lane can be (the drum kits' pad order; Patterns.json names lanes by key).
enum DrumPad: Int, CaseIterable, Codable {
    case kick, snare, clap, rim, hat, openHat, bass808, perc1, perc2, tomLow, tomHigh, cymbal

    var title: String {
        switch self {
        case .kick: return "KICK"
        case .snare: return "SNARE"
        case .clap: return "CLAP"
        case .rim: return "RIM"
        case .hat: return "HI HATS"
        case .openHat: return "OPEN HAT"
        case .bass808: return "808"
        case .perc1: return "PERC 1"
        case .perc2: return "PERC 2"
        case .tomLow: return "LOW TOM"
        case .tomHigh: return "HIGH TOM"
        case .cymbal: return "CYMBAL"
        }
    }

    /// The pattern file's lane keys.
    static let laneKeys: [String: DrumPad] = ["k": .kick, "s": .snare, "c": .clap, "r": .rim, "h": .hat, "o": .openHat,
                                              "b": .bass808, "p1": .perc1, "p2": .perc2, "lt": .tomLow, "ht": .tomHigh, "cr": .cymbal]
}

/// One step of a lane.
struct DrumStep: Codable, Equatable {
    var on = false
    var velocity = 100
    var pitch = 0
    var offset = 0.0
    var chance = 1.0
    var repeats = 1

    static let maxRepeats = 8
    static let pitchRange = -24...24

    init(on: Bool = false, velocity: Int = 100, pitch: Int = 0, offset: Double = 0, chance: Double = 1, repeats: Int = 1) {
        self.on = on
        self.velocity = velocity
        self.pitch = pitch
        self.offset = offset
        self.chance = chance
        self.repeats = repeats
        clamp()
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        on = (try? c.decodeIfPresent(Bool.self, forKey: .on)) ?? false
        velocity = (try? c.decodeIfPresent(Int.self, forKey: .velocity)) ?? 100
        pitch = (try? c.decodeIfPresent(Int.self, forKey: .pitch)) ?? 0
        offset = (try? c.decodeIfPresent(Double.self, forKey: .offset)) ?? 0
        chance = (try? c.decodeIfPresent(Double.self, forKey: .chance)) ?? 1
        repeats = (try? c.decodeIfPresent(Int.self, forKey: .repeats)) ?? 1
        clamp()
    }

    mutating func clamp() {
        velocity = min(127, max(1, velocity))
        pitch = min(DrumStep.pitchRange.upperBound, max(DrumStep.pitchRange.lowerBound, pitch))
        offset = min(0.5, max(-0.5, offset))
        chance = min(1, max(0, chance))
        repeats = min(DrumStep.maxRepeats, max(1, repeats))
    }
}

/// The drop-down lane under a lane: which value of its steps it edits.
enum DrumLaneParam: String, CaseIterable, Identifiable {
    case velocity, pitch, offset, chance
    var id: String { rawValue }
    var title: String { rawValue.uppercased() }
}

/// A lane's steps, on its track (`Track.drumLane`).
struct DrumLane: Codable, Equatable {
    static let maxSteps = 64
    var steps: [DrumStep] = Array(repeating: DrumStep(), count: DrumLane.maxSteps)
    /// The kit sound the lane is (a kit swaps its sound; a pattern fills it). nil = a sound of your own.
    var pad: DrumPad? = nil
    /// The sound's own name (under the lane's name).
    var sound: String? = nil

    init(pad: DrumPad? = nil, sound: String? = nil) {
        self.pad = pad
        self.sound = sound
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        var s = (try? c.decodeIfPresent([DrumStep].self, forKey: .steps)) ?? []
        if s.count > DrumLane.maxSteps { s = Array(s.prefix(DrumLane.maxSteps)) }
        while s.count < DrumLane.maxSteps { s.append(DrumStep()) }
        steps = s
        pad = (try? c.decodeIfPresent(DrumPad.self, forKey: .pad)) ?? nil
        sound = (try? c.decodeIfPresent(String.self, forKey: .sound)) ?? nil
    }

    var litCount: Int { steps.filter(\.on).count }
}

/// On a sequencer stack's main track: the pattern's length, groove and kit.
struct SequencerSettings: Codable, Equatable {
    /// Pattern length in 4/4 bars of 16 steps: 1, 2 or 4.
    var bars = 4
    /// The song beat the lanes play from (kept on a bar line).
    var patternStartBeat = 0.0
    /// SWING: every second 16th is pushed late by this fraction of a step (0 … 0.5) while on.
    var swing = 0.25
    var swingOn = false
    /// HUMANIZE's amount (0 … 1): how far one press moves velocity and timing.
    var humanize = 0.35
    /// The kit and pattern last loaded (shown on the drop-downs).
    var kitID: String? = nil
    var patternName: String? = nil
    /// The PITCH lane's key (0 = C) and scale (MusicScale id), and whether dragged pitches snap to it.
    var keyRoot = 0
    var scaleID = "minor"
    var snap = true

    static let barChoices = [1, 2, 4]
    static let stepsPerBar = 16
    static let stepBeats = 0.25
    static let maxRows = 32

    init(bars: Int = 4, patternStartBeat: Double = 0) {
        self.bars = bars
        self.patternStartBeat = patternStartBeat
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let legacy = try decoder.container(keyedBy: LegacyKeys.self)
        if let b = try? c.decodeIfPresent(Int.self, forKey: .bars) {
            bars = SequencerSettings.fitBars(b)
        } else {
            // The first sequencer stacks (earlier 2026-11-06) saved a step count of 1/16 steps.
            let steps = (try? legacy.decodeIfPresent(Int.self, forKey: .steps)) ?? 16
            bars = SequencerSettings.fitBars(max(1, steps / 16))
        }
        patternStartBeat = max(0, (try? c.decodeIfPresent(Double.self, forKey: .patternStartBeat)) ?? 0)
        // The first stacks saved a swing amount only (0 = straight): on when it was set.
        let saved = ((try? c.decodeIfPresent(Double.self, forKey: .swing)) ?? nil).map { min(0.5, max(0, $0)) }
        swing = saved.flatMap { $0 > 0 ? $0 : nil } ?? 0.25
        swingOn = (try? c.decodeIfPresent(Bool.self, forKey: .swingOn)) ?? ((saved ?? 0) > 0)
        humanize = min(1, max(0, (try? c.decodeIfPresent(Double.self, forKey: .humanize)) ?? 0.35))
        kitID = (try? c.decodeIfPresent(String.self, forKey: .kitID)) ?? nil
        patternName = (try? c.decodeIfPresent(String.self, forKey: .patternName)) ?? nil
        keyRoot = min(11, max(0, (try? c.decodeIfPresent(Int.self, forKey: .keyRoot)) ?? 0))
        scaleID = (try? c.decodeIfPresent(String.self, forKey: .scaleID)) ?? "minor"
        snap = (try? c.decodeIfPresent(Bool.self, forKey: .snap)) ?? true
    }

    private enum LegacyKeys: String, CodingKey { case steps }

    static func fitBars(_ b: Int) -> Int { b >= 4 ? 4 : (b >= 2 ? 2 : 1) }

    var steps: Int { bars * SequencerSettings.stepsPerBar }
    var patternLengthBeats: Double { Double(steps) * SequencerSettings.stepBeats }
    /// The swing in force (0 while SWING is off).
    var activeSwing: Double { swingOn ? swing : 0 }

    /// Where step `i` starts, counted from the pattern start (swing included, offset not).
    func gridBeat(ofStep i: Int) -> Double {
        Double(i) * SequencerSettings.stepBeats + (i % 2 == 1 ? activeSwing * SequencerSettings.stepBeats : 0)
    }
}

/// A pattern from the pattern bank (Resources/DrumKits/Patterns.json): one character a step.
///   X accent · x hit · o soft · g ghost · r / t / q a 2 / 3 / 4 note repeat · . rest
///   808 lane ("b"): 0–9, a, b, c = semitones up, A–L = 1–12 down, "-" holds the note.
struct DrumPattern: Decodable, Equatable {
    let style: String
    let name: String
    let bpm: Double
    /// MPC swing percent (50 = straight).
    let swing: Double
    let lanes: [String: String]
    var shift: [String: Double]? = nil
    var swingLanes: [String: Double]? = nil
    var ghostChance: [String: Double]? = nil
}

/// A kit (Resources/DrumKits/Kits.json): its sounds by pad.
struct DrumKit: Decodable, Equatable, Identifiable {
    struct Sound: Decodable, Equatable {
        let pad: Int
        let file: String
        let name: String
    }
    let id: String
    let name: String
    /// VINTAGE (acoustic drums only), MODERN, TEXTURE or DRUM MACHINE ERA (DrumKitLibrary.Bank).
    var bank: String = "MODERN"
    let tab: String
    let genre: String
    /// Kept only so old projects still name their kit; never listed.
    var hidden: Bool = false
    let sounds: [Sound]

    init(id: String, name: String, bank: String = "MODERN", tab: String, genre: String, hidden: Bool = false, sounds: [Sound]) {
        self.id = id; self.name = name; self.bank = bank; self.tab = tab; self.genre = genre; self.hidden = hidden; self.sounds = sounds
    }

    private enum CodingKeys: String, CodingKey { case id, name, bank, tab, genre, hidden, sounds }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        bank = try c.decodeIfPresent(String.self, forKey: .bank) ?? "MODERN"
        tab = try c.decode(String.self, forKey: .tab)
        genre = try c.decode(String.self, forKey: .genre)
        hidden = try c.decodeIfPresent(Bool.self, forKey: .hidden) ?? false
        sounds = try c.decode([Sound].self, forKey: .sounds)
    }
}

/// The Step Sequencer window's sideways view of a lane's 64 steps. Keys keep one size
/// (`keyWidth`) however the window is resized: a wider window shows more of them, a narrower one
/// fewer, and two fingers (or a trackpad / mouse scroll) move the view sideways through the bars.
struct SequencerViewport: Equatable {
    static let keyWidth: CGFloat = 22
    static var contentWidth: CGFloat { CGFloat(DrumLane.maxSteps) * keyWidth }
    /// The grid's width on screen (never wider than all 64 keys).
    let width: CGFloat
    /// How far the view is scrolled from step 1 (points).
    let scroll: CGFloat

    init(available: CGFloat, scroll: CGFloat) {
        width = max(0, min(available, SequencerViewport.contentWidth))
        self.scroll = SequencerViewport.clamped(scroll, width: width)
    }

    /// A scroll kept between step 1 at the left and step 64 at the right edge.
    static func clamped(_ x: CGFloat, width: CGFloat) -> CGFloat {
        min(max(0, x), max(0, contentWidth - width))
    }

    /// Two fingers moved `dx` sideways: the keys follow the fingers.
    func scrolled(by dx: CGFloat) -> SequencerViewport { SequencerViewport(available: width, scroll: scroll - dx) }

    /// Where step `i`'s left edge is drawn.
    func x(ofStep i: Int) -> CGFloat { CGFloat(i) * SequencerViewport.keyWidth - scroll }

    /// The step under a point `x` across the grid.
    func step(at x: CGFloat) -> Int? {
        guard x >= 0, x < width else { return nil }
        let k = Int(((x + scroll) / SequencerViewport.keyWidth).rounded(.down))
        return k >= 0 && k < DrumLane.maxSteps ? k : nil
    }

    /// The steps at least partly on screen.
    var visibleSteps: Range<Int> {
        let lo = max(0, Int((scroll / SequencerViewport.keyWidth).rounded(.down)))
        let hi = min(DrumLane.maxSteps, Int(((scroll + width) / SequencerViewport.keyWidth).rounded(.up)))
        return lo..<max(lo, hi)
    }

    /// The bars at least partly on screen ("1–2", "2–4"…), for the ruler.
    var barsText: String {
        let r = visibleSteps
        guard !r.isEmpty else { return "" }
        let a = r.lowerBound / SequencerSettings.stepsPerBar + 1, b = (r.upperBound - 1) / SequencerSettings.stepsPerBar + 1
        return a == b ? "BAR \(a)" : "BARS \(a)–\(b)"
    }
}

enum SequencerSteps {
    /// The lane pitch new sounds get: Quick Sampler maps a dropped sound from C1 (QSPatch.defaultRootKey),
    /// so this note plays it at its own pitch. Checked against QSPatch in the self-test.
    static let defaultPitch = 24
    private static let eps = 1e-9

    // MARK: Steps → notes

    /// The notes a lane plays in one pass of the pattern, from the pattern start (content beats).
    /// A step's repeats split it evenly; its offset moves all of them; nothing starts before 0
    /// or at / after the pattern's end.
    static func notes(lane: DrumLane, rowPitch: Int, settings s: SequencerSettings) -> [MidiNote] {
        var out: [MidiNote] = []
        let step = SequencerSettings.stepBeats
        let end = s.patternLengthBeats
        for i in 0..<min(s.steps, lane.steps.count) {
            let st = lane.steps[i]
            guard st.on else { continue }
            let n = max(1, st.repeats)
            let sub = step / Double(n)
            let base = s.gridBeat(ofStep: i) + st.offset * step
            for r in 0..<n {
                let start = max(0, base + Double(r) * sub)
                guard start < end - eps else { continue }
                var note = MidiNote(pitch: min(127, max(0, rowPitch + st.pitch)), startBeats: start,
                                    lengthBeats: max(1.0 / 64, min(sub, end - start)), velocity: st.velocity)
                note.chance = st.chance < 1 ? st.chance : nil
                out.append(note)
            }
        }
        return out
    }

    /// The lane's region with its notes rendered from the steps, looping the pattern.
    static func rendered(_ region: Region, lane: DrumLane, rowPitch: Int, settings s: SequencerSettings, nextRegionStart: Double?) -> Region {
        var r = resized(region, settings: s, nextRegionStart: nextRegionStart)
        r.notes = notes(lane: lane, rowPitch: rowPitch, settings: s).map { n in
            var n = n
            n.startBeats += r.offsetBeats
            return n
        }
        return r
    }

    /// Export to the arrangement: one pass of the lane as its own MIDI region at the pattern
    /// start (not looped), one pattern long, the notes on C1 + each step's pitch.
    static func exportRegion(lane: DrumLane, name: String, settings s: SequencerSettings) -> Region {
        var r = Region(kind: .midi, name: name, startBeats: s.patternStartBeat, lengthBeats: s.patternLengthBeats)
        r.notes = notes(lane: lane, rowPitch: defaultPitch, settings: s)
        return r
    }

    /// A lane read from the notes of a region (projects saved before lanes kept their steps):
    /// a note lights the step nearest it; more than one note in a step are its repeats.
    static func lane(fromNotes region: Region?, rowPitch: Int, settings s: SequencerSettings) -> DrumLane {
        var lane = DrumLane()
        guard let r = region else { return lane }
        let step = SequencerSettings.stepBeats
        // A short note within a step of the last step's first note is one of its repeats.
        var last: (index: Int, start: Double)? = nil
        for n in r.notes.sorted(by: { $0.startBeats < $1.startBeats }) {
            let c = n.startBeats - r.offsetBeats
            guard c >= -eps else { continue }
            if let l = last, n.lengthBeats < step * 0.95, c < l.start + step - eps {
                lane.steps[l.index].repeats = min(DrumStep.maxRepeats, lane.steps[l.index].repeats + 1)
                continue
            }
            let i = Int((c / step + 0.25).rounded(.down))
            guard i >= 0, i < min(s.steps, DrumLane.maxSteps), !lane.steps[i].on else { continue }
            lane.steps[i] = DrumStep(on: true, velocity: n.velocity, pitch: n.pitch - rowPitch, chance: n.chance ?? 1)
            last = (i, c)
        }
        return lane
    }

    // MARK: Lane edits

    /// The lane menu's fill: every `n`th step lit (1 = every step, 2 = every 2 steps, 4 = every
    /// 4 steps) through the pattern, every other step off. Lit steps keep their values.
    static func filled(_ lane: DrumLane, every n: Int, steps count: Int, velocity: Int) -> DrumLane {
        var l = lane
        let every = max(1, n)
        for i in 0..<min(count, l.steps.count) {
            let on = i % every == 0
            if on && !l.steps[i].on { l.steps[i] = DrumStep(on: true, velocity: velocity) } else { l.steps[i].on = on }
        }
        return l
    }

    /// Clear: every step off and back to its defaults.
    // MARK: The Step Sequencer window: bars past the pattern, growing it, copying bars forward

    /// Lighting a step previews its sound only while the transport is stopped; while playing
    /// the step sounds when the playhead reaches it (a preview too would hit twice).
    static func previewsAddedStep(playing: Bool) -> Bool { !playing }

    /// The steps the window draws from `first` (`count` of them): steps past the pattern's
    /// length show empty (a 2-bar pattern's bars 3–4 stay blank until something is lit there).
    static func shown(_ lane: DrumLane, patternSteps: Int, first: Int, count: Int) -> [DrumStep] {
        (first..<(first + count)).map { i in
            i < patternSteps && lane.steps.indices.contains(i) ? lane.steps[i] : DrumStep()
        }
    }

    /// The pattern length (1, 2 or 4 bars) that holds step `i` (a step in bar 3 makes it 4 bars).
    static func barsToFit(step i: Int) -> Int {
        let b = max(0, i) / SequencerSettings.stepsPerBar + 1
        return b > 2 ? 4 : b
    }

    /// The lane as the pattern grows from `old` to `new` steps: the steps that were past the
    /// pattern (shown empty) really are empty, so nothing old comes back.
    static func grown(_ lane: DrumLane, from old: Int, to new: Int) -> DrumLane {
        var l = lane
        for i in max(0, old)..<min(new, l.steps.count) { l.steps[i] = DrumStep() }
        return l
    }

    /// COPY 1–2 → 3–4: what plays in bars 1–2 is copied onto bars 3–4 (a 1-bar pattern plays its
    /// bar twice, so it fills bars 2, 3 and 4 too). The pattern is then 4 bars.
    static func copiedForward(_ lane: DrumLane, patternSteps: Int) -> DrumLane {
        var l = lane
        let half = 2 * SequencerSettings.stepsPerBar
        if patternSteps <= SequencerSettings.stepsPerBar {
            let bar = SequencerSettings.stepsPerBar
            for i in bar..<min(DrumLane.maxSteps, l.steps.count) { l.steps[i] = l.steps[i % bar] }
        } else {
            for i in half..<min(DrumLane.maxSteps, l.steps.count) { l.steps[i] = l.steps[i - half] }
        }
        return l
    }

    static func cleared(_ lane: DrumLane) -> DrumLane {
        var l = lane
        l.steps = Array(repeating: DrumStep(), count: DrumLane.maxSteps)
        return l
    }

    /// The number of note repeats a pull of `pull` points down on a step gives (up takes them away).
    static func repeats(startingAt start: Int, pull: Double, pointsPerRepeat: Double = 14) -> Int {
        let r = start + Int((pull / max(pointsPerRepeat, 1)).rounded(.towardZero))
        return min(DrumStep.maxRepeats, max(1, r))
    }

    /// HUMANIZE: each lit step's velocity and timing nudged at random, by up to `amount` × (28
    /// velocity, 0.2 of a step). Seeded, so the same press can be reproduced in the self-test.
    static func humanized(_ lane: DrumLane, amount: Double, steps count: Int, seed: UInt64) -> DrumLane {
        var l = lane
        var rng = SeqRandom(seed: seed)
        let a = min(1, max(0, amount))
        for i in 0..<min(count, l.steps.count) where l.steps[i].on {
            l.steps[i].velocity += Int((rng.signed() * 28 * a).rounded())
            l.steps[i].offset += rng.signed() * 0.2 * a
            l.steps[i].clamp()
        }
        return l
    }

    /// QUANTIZE: every step back on the grid (offsets to 0).
    static func quantized(_ lane: DrumLane) -> DrumLane {
        var l = lane
        for i in l.steps.indices { l.steps[i].offset = 0 }
        return l
    }

    /// The drop-down lane's dice: new random values of that kind on the lit steps.
    static func randomized(_ lane: DrumLane, param: DrumLaneParam, steps count: Int, keyRoot: Int, degrees: [Int], seed: UInt64) -> DrumLane {
        var l = lane
        var rng = SeqRandom(seed: seed)
        for i in 0..<min(count, l.steps.count) where l.steps[i].on {
            switch param {
            case .velocity: l.steps[i].velocity = 50 + Int(rng.unit() * 77)
            case .pitch:
                let raw = Int((rng.signed() * 12).rounded())
                l.steps[i].pitch = snapped(raw, keyRoot: keyRoot, degrees: degrees)
            case .offset: l.steps[i].offset = rng.signed() * 0.25
            case .chance: l.steps[i].chance = 0.4 + rng.unit() * 0.6
            }
            l.steps[i].clamp()
        }
        return l
    }

    /// The value a drop-down lane shows for a step, 0 … 1 from the bottom of the lane.
    static func level(_ st: DrumStep, _ param: DrumLaneParam) -> Double {
        switch param {
        case .velocity: return Double(st.velocity) / 127
        case .pitch: return Double(st.pitch - DrumStep.pitchRange.lowerBound) / Double(DrumStep.pitchRange.count - 1)
        case .offset: return st.offset + 0.5
        case .chance: return st.chance
        }
    }

    /// A step with a drop-down lane's value set from a height, 0 … 1 from the bottom.
    static func setting(_ st: DrumStep, _ param: DrumLaneParam, level: Double, keyRoot: Int, degrees: [Int], snap: Bool) -> DrumStep {
        var s = st
        let v = min(1, max(0, level))
        switch param {
        case .velocity: s.velocity = max(1, Int((v * 127).rounded()))
        case .pitch:
            let raw = DrumStep.pitchRange.lowerBound + Int((v * Double(DrumStep.pitchRange.count - 1)).rounded())
            s.pitch = snap ? snapped(raw, keyRoot: keyRoot, degrees: degrees) : raw
        case .offset: s.offset = ((v - 0.5) * 100).rounded() / 100
        case .chance: s.chance = (v * 100).rounded() / 100
        }
        s.clamp()
        return s
    }

    /// A step's value as the lane prints it.
    static func valueText(_ st: DrumStep, _ param: DrumLaneParam) -> String {
        switch param {
        case .velocity: return "\(st.velocity)"
        case .pitch: return st.pitch > 0 ? "+\(st.pitch)" : "\(st.pitch)"
        case .offset:
            let p = Int((st.offset * 100).rounded())
            return p > 0 ? "+\(p)%" : "\(p)%"
        case .chance: return "\(Int((st.chance * 100).rounded()))%"
        }
    }

    // MARK: Pitch: key and scale

    /// The nearest semitone (from the lane's note, C1 = C) in the key's scale; ties go down.
    static func snapped(_ semis: Int, keyRoot: Int, degrees: [Int]) -> Int {
        guard !degrees.isEmpty, degrees.count < 12 else { return semis }
        let note = defaultPitch + semis
        func inScale(_ p: Int) -> Bool { degrees.contains(((p - keyRoot) % 12 + 12) % 12) }
        for d in 0...6 {
            if inScale(note - d) { return semis - d }
            if inScale(note + d) { return semis + d }
        }
        return semis
    }

    /// FIT: every lit step's pitch moved to the nearest note of the key's scale.
    static func fitted(_ lane: DrumLane, keyRoot: Int, degrees: [Int]) -> DrumLane {
        var l = lane
        for i in l.steps.indices where l.steps[i].on {
            l.steps[i].pitch = snapped(l.steps[i].pitch, keyRoot: keyRoot, degrees: degrees)
            l.steps[i].clamp()
        }
        return l
    }

    // MARK: Patterns

    /// MPC swing percent → this sequencer's swing (fraction of a step the off 16ths play late).
    static func swingFraction(mpcPercent p: Double) -> Double {
        min(0.5, max(0, (p - 50) / 50))
    }

    /// One pattern lane as steps: tiled to `count` steps (a two-bar pattern plays twice in four
    /// bars), with the lane's push / pull, its own swing and its ghost notes' chance.
    static func lane(fromPattern text: String, key: String, pattern p: DrumPattern, steps count: Int) -> DrumLane {
        var lane = DrumLane(pad: DrumPad.laneKeys[key])
        let chars = Array(text)
        guard !chars.isEmpty else { return lane }
        let shiftSteps = (p.shift?[key] ?? 0) / 24          // the bank's ticks: 24 a step
        let ghost = p.ghostChance?[key]
        let globalSwing = swingFraction(mpcPercent: p.swing)
        // A lane's own swing (0 … 1 like the old SWING knob, 50 … 72 %) differs from the pattern's:
        // the difference goes on its off 16ths as offset.
        let laneSwing = p.swingLanes?[key].map { min(0.5, max(0, $0 * 22 / 50)) }
        let n = min(count, DrumLane.maxSteps)
        if key == "b" {
            var i = 0
            while i < chars.count {
                if let semis = semitones(chars[i]) {
                    var k = i
                    while k < n {
                        lane.steps[k] = DrumStep(on: true, velocity: 115, pitch: semis, offset: shiftSteps)
                        k += chars.count
                    }
                }
                i += 1
            }
            return lane
        }
        for i in 0..<n {
            let c = chars[i % chars.count]
            var st: DrumStep
            switch c {
            case "X": st = DrumStep(on: true, velocity: 127)
            case "x": st = DrumStep(on: true, velocity: 104)
            case "o": st = DrumStep(on: true, velocity: 79)
            case "g": st = DrumStep(on: true, velocity: 48, chance: ghost ?? 1)
            case "r": st = DrumStep(on: true, velocity: 100, repeats: 2)
            case "t": st = DrumStep(on: true, velocity: 100, repeats: 3)
            case "q": st = DrumStep(on: true, velocity: 90, repeats: 4)
            default: continue
            }
            var off = shiftSteps
            if let ls = laneSwing, i % 2 == 1 { off += ls - globalSwing }
            st.offset = off
            st.clamp()
            lane.steps[i] = st
        }
        return lane
    }

    /// The 808 lane's semitone characters.
    static func semitones(_ c: Character) -> Int? {
        if c.isASCII, let d = c.wholeNumberValue { return d }
        switch c {
        case "a": return 10
        case "b": return 11
        case "c": return 12
        default:
            if let i = Array("ABCDEFGHIJKL").firstIndex(of: c) { return -(i + 1) }
            return nil
        }
    }

    // MARK: Regions and the song position

    /// The region a lane plays: its MIDI region that holds the pattern start (one starting there first).
    static func patternRegion(in regions: [Region], at beat: Double) -> Region? {
        let holding = regions.filter { $0.kind == .midi && $0.startBeats <= beat + eps && beat < $0.endBeats - eps }
        return holding.first { abs($0.startBeats - beat) < eps } ?? holding.first
    }

    /// One repeat of a region, in beats.
    static func period(_ r: Region) -> Double {
        r.looped ? max(r.loopLengthBeats > 0 ? r.loopLengthBeats : r.lengthBeats, 1.0 / 64) : .infinity
    }

    /// A new region for a lane: at the pattern start, looping the pattern, four bars long (or
    /// the pattern, if that is longer), never running into the lane's next region.
    static func newRegion(name: String, settings s: SequencerSettings, beatsPerBar: Double, nextRegionStart: Double?) -> Region {
        let pattern = max(s.patternLengthBeats, 1.0 / 64)
        var length = (max(4 * beatsPerBar, pattern) / pattern).rounded(.up) * pattern
        if let next = nextRegionStart, next > s.patternStartBeat { length = min(length, next - s.patternStartBeat) }
        return Region(kind: .midi, name: name, startBeats: s.patternStartBeat, lengthBeats: max(length, 1.0 / 64),
                      looped: true, loopLengthBeats: pattern)
    }

    /// The region loops the pattern from its first beat and is at least one pattern long.
    static func resized(_ region: Region, settings s: SequencerSettings, nextRegionStart: Double?) -> Region {
        var r = region
        r.looped = true
        r.offsetBeats = 0
        r.loopLengthBeats = s.patternLengthBeats
        var length = max(r.lengthBeats, s.patternLengthBeats)
        if let next = nextRegionStart, next > r.startBeats { length = min(length, next - r.startBeats) }
        r.lengthBeats = max(length, 1.0 / 64)
        return r
    }

    /// Where the song is in the pattern, in steps (fractional), or nil (the ruler's red line).
    static func position(songBeat: Double, settings s: SequencerSettings, region r: Region) -> Double? {
        guard songBeat >= r.startBeats - eps, songBeat < r.endBeats - eps else { return nil }
        let p = period(r)
        let rel = p.isFinite ? (songBeat - r.startBeats).truncatingRemainder(dividingBy: p) : songBeat - r.startBeats
        let at = rel / SequencerSettings.stepBeats
        return at < Double(s.steps) ? at : nil
    }

    /// The bar line at or before `beat`.
    static func barStart(_ beat: Double, beatsPerBar: Double) -> Double {
        let bpb = max(beatsPerBar, 1)
        return max(0, (beat / bpb + eps).rounded(.down) * bpb)
    }

    /// The note name of a pitch (C1 = 24, like the Play Surface).
    static func noteName(_ pitch: Int) -> String {
        let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
        let p = min(127, max(0, pitch))
        return names[p % 12] + String(p / 12 - 1)
    }

    static let keyNames = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
}

/// A small seeded random source (xorshift) for HUMANIZE and the dice.
struct SeqRandom {
    private var state: UInt64
    init(seed: UInt64) { state = seed == 0 ? 0x9E37_79B9_7F4A_7C15 : seed }
    mutating func next() -> UInt64 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return state
    }
    /// 0 ..< 1
    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
    /// −1 … 1
    mutating func signed() -> Double { unit() * 2 - 1 }
}
