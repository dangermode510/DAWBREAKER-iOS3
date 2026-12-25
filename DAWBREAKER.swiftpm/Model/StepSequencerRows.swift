// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Step Sequencer rows, edit modes and playback (the pure part)
//
// The Step Sequencer keeps its steps as notes in each lane (`BeatLane.pattern`, Model/BeatGrid.swift).
// What a note can't hold lives beside it, per step (`BeatStepMeta`), per row (`BeatRowSettings`) and
// per pattern (the fields on `BeatSequencer`). This file is everything those add, as pure rules:
//
//   Edit modes      every step value a mode edits (`StepEditMode`, `StepEdit.value` / `StepEdit.set`):
//                   On/Off, Velocity 1–127, Gate 1–100 % of the step, Note 0–127, Octave −4…+4,
//                   Note Repeat 1–16 (with a velocity ramp, a curve and accelerating / decelerating
//                   timing), Chance 0–100 %, Offset −49…+50 % of the step, Tie, Skip, Loop Start,
//                   Loop End, Step Rate, Condition and MIDI Channel. Velocity, gate, note, repeats,
//                   chance, offset and tie live in the notes (so the piano roll and the clips PIANO ROLL
//                   makes carry them); skip, rate, condition, channel and octave live in the meta.
//   Rows            each lane has its own length (1–64), loop start / end, start offset, rate,
//                   direction, transposition and MIDI channel (polymeter, polyrhythm). A row is a
//                   drum piece, a fixed note, a melodic row (follows the key and scale) or a chord
//                   degree (root, 3rd, 5th, 7th, 9th, 11th, 13th of the chord sounding at the time).
//   Pattern         a length of any 1–64 steps (the 3-, 4-, 5- and 7-based families on the menu), a
//                   rate (straight, dotted and triplet 1/1 … 1/64), a direction, swing on the off 8ths
//                   or 16ths, key and scale, follow the project key, no transpose, transpose, scale
//                   quantize, legato, mono and chord following (Chord Track or a track's chords).
//   Directions      Forward, Backward, Ping-Pong (ends played twice), Pendulum (ends once), Wander
//                   (a step either way, or stay), Shuffle (every step once per cycle in a new order),
//                   Random (any step each time).
//   Playback        `StepRender.render` walks every row on its own clock from the start of the span
//                   to its end and writes the notes and controller changes it plays: a step that is
//                   skipped leaves the cycle (the row's cycle gets shorter), an inactive step just
//                   plays nothing. Conditions pick the cycles a step plays in (always, pass k of
//                   every n, first, not first, last, not last); ties stretch a note through the
//                   following steps; legato stretches every note to the next. Chance is rolled by
//                   the engine each time (MidiTrackPlayer), as for clips. Built on the main thread
//                   when an edit lands, never on the audio thread.
//   Automation rows `BeatAutoRow` (on the sequencer): a value per step for a MIDI controller,
//                   pitch bend or pressure (written as region controllers on the bound lane only) or
//                   any automation target of a lane's track (written as that lane's automation while
//                   the steps play). Held or sliding values; never a note.
//
// Foundation, Region and MidiNote only: tools/beatseq/check.sh compiles it on Linux.

// MARK: Rates, directions, conditions

/// A step's length as a note value: 1/1 … 1/64, straight, dotted or triplet.
struct StepRate: Codable, Hashable {
    enum Feel: String, Codable, CaseIterable { case straight, dotted, triplet }
    var division: Int
    var feel: Feel = .straight

    static let divisions = [1, 2, 4, 8, 16, 32, 64]
    /// Every rate, longest first within each feel: what the rate menus list.
    static let all: [StepRate] = Feel.allCases.flatMap { f in divisions.map { StepRate(division: $0, feel: f) } }
    static let sixteenth = StepRate(division: 16)
    static let eighth = StepRate(division: 8)

    /// In beats (a beat is a quarter note).
    var beats: Double {
        let base = 4 / Double(max(1, division))
        switch feel {
        case .straight: return base
        case .dotted: return base * 1.5
        case .triplet: return base * 2 / 3
        }
    }

    var label: String { "1/\(division)" + (feel == .dotted ? "." : (feel == .triplet ? "T" : "")) }
}

/// Which way a row (or the pattern) moves through its steps.
enum StepDirection: String, Codable, CaseIterable, Identifiable {
    case forward, backward, pingPong, pendulum, wander, shuffle, random
    var id: String { rawValue }

    var title: String {
        switch self {
        case .forward: return "Forward"
        case .backward: return "Backward"
        case .pingPong: return "Ping-Pong"
        case .pendulum: return "Pendulum"
        case .wander: return "Wander"
        case .shuffle: return "Shuffle"
        case .random: return "Random"
        }
    }

    var icon: String {
        switch self {
        case .forward: return "arrow.right"
        case .backward: return "arrow.left"
        case .pingPong: return "arrow.left.arrow.right"
        case .pendulum: return "arrow.left.and.right"
        case .wander: return "point.topleft.down.curvedto.point.bottomright.up"
        case .shuffle: return "shuffle"
        case .random: return "dice"
        }
    }
}

/// The cycles a step plays in. `pass` counts the row's cycles from 1.
enum StepCondition: Codable, Hashable {
    case always
    /// Pass `pass` of every `every` cycles (2:4 = the second of every four).
    case cycle(every: Int, pass: Int)
    case first, notFirst, last, notLast

    /// Every choice the condition menus list.
    static let all: [StepCondition] = [.always, .first, .notFirst, .last, .notLast]
        + (2...8).flatMap { n in (1...n).map { StepCondition.cycle(every: n, pass: $0) } }

    var label: String {
        switch self {
        case .always: return "Always"
        case .cycle(let n, let k): return "\(k):\(n)"
        case .first: return "First"
        case .notFirst: return "Not First"
        case .last: return "Last"
        case .notLast: return "Not Last"
        }
    }

    /// Whether the step plays in cycle `pass` (0-based) of `passes` in the span.
    func plays(pass: Int, passes: Int) -> Bool {
        switch self {
        case .always: return true
        case .cycle(let n, let k): return n <= 1 || pass % n == (min(max(1, k), n) - 1)
        case .first: return pass == 0
        case .notFirst: return pass != 0
        case .last: return pass == passes - 1
        case .notLast: return pass != passes - 1
        }
    }
}

// MARK: Steps and rows

/// What a step holds that its notes can't (keyed by step index in `BeatLane.meta`).
struct BeatStepMeta: Codable, Equatable {
    /// SKIP: the step leaves the row's cycle (the cycle is a step shorter), unlike an unlit step.
    var skip: Bool? = nil
    /// The step's own length (nil = the row's, else the pattern's).
    var rate: StepRate? = nil
    var condition: StepCondition? = nil
    /// MIDI channel 1–16 (nil = the row's, else the pattern's).
    var channel: Int? = nil
    /// −4 … +4 octaves on top of the note.
    var octave: Int? = nil
    /// The velocity an unlit step takes when it lights (the velocity lane's inactive-step edit).
    var pendingVelocity: Int? = nil
    /// Note repeat shape: the last repeat's velocity as a fraction of the first (0 … 2), the ramp's
    /// curve (−1 … 1, 0 straight) and the timing (−1 slowing down … 1 speeding up, 0 even).
    var repeatEnd: Double? = nil
    var repeatCurve: Double? = nil
    var repeatTiming: Double? = nil

    var isEmpty: Bool { self == BeatStepMeta() }
}

/// What a row plays.
enum BeatRowKind: String, Codable, CaseIterable, Identifiable {
    /// A kit piece or a sound of your own: never transposed by a key or chords.
    case drum
    /// One fixed note (a sound at a pitch): transposed only by the row's own transpose.
    case note
    /// Notes in the pattern's key and scale: follow the project key and scale quantize.
    case melodic
    /// A chord tone (`BeatRowSettings.degree`) of the chord sounding at the time.
    case chordDegree
    var id: String { rawValue }

    var title: String {
        switch self {
        case .drum: return "Drum Piece"
        case .note: return "Fixed Note"
        case .melodic: return "Melodic"
        case .chordDegree: return "Chord Degree"
        }
    }

    var pitched: Bool { self == .melodic || self == .chordDegree }
}

/// A row's own settings (`BeatLane.row`); nil fields inherit the pattern's.
struct BeatRowSettings: Codable, Equatable {
    var kind: BeatRowKind? = nil
    /// The chord tone a chord-degree row plays: 0 root, 1 3rd, 2 5th, 3 7th, 4 9th, 5 11th, 6 13th.
    var degree: Int? = nil
    /// The row's own length in steps (1 … 64); nil = the pattern's.
    var length: Int? = nil
    var rate: StepRate? = nil
    var direction: StepDirection? = nil
    /// The steps the row loops between (inclusive).
    var loopStart: Int? = nil
    var loopEnd: Int? = nil
    /// Steps the row starts late by.
    var startOffset: Int? = nil
    /// Semitones up or down (−48 … 48).
    var transpose: Int? = nil
    var channel: Int? = nil

    var isDefault: Bool { self == BeatRowSettings() }
    var rowKind: BeatRowKind { kind ?? .drum }

    static let degreeNames = ["Root", "3rd", "5th", "7th", "9th", "11th", "13th"]
}

// MARK: Edit modes

enum StepEditMode: String, Codable, CaseIterable, Identifiable {
    case onOff, velocity, gate, note, octave, repeats, chance, offset, tie, skip, loopStart, loopEnd, rate, condition, channel
    var id: String { rawValue }

    var title: String {
        switch self {
        case .onOff: return "Step On/Off"
        case .velocity: return "Velocity"
        case .gate: return "Gate"
        case .note: return "Note"
        case .octave: return "Octave"
        case .repeats: return "Note Repeat"
        case .chance: return "Chance"
        case .offset: return "Offset"
        case .tie: return "Tie"
        case .skip: return "Skip"
        case .loopStart: return "Loop Start"
        case .loopEnd: return "Loop End"
        case .rate: return "Step Rate"
        case .condition: return "Condition"
        case .channel: return "MIDI Channel"
        }
    }

    var icon: String {
        switch self {
        case .onOff: return "power"
        case .velocity: return "chart.bar.fill"
        case .gate: return "rectangle.lefthalf.filled"
        case .note: return "music.note"
        case .octave: return "arrow.up.arrow.down"
        case .repeats: return "repeat"
        case .chance: return "dice"
        case .offset: return "arrow.left.and.right.square"
        case .tie: return "link"
        case .skip: return "forward.end"
        case .loopStart: return "arrow.right.to.line"
        case .loopEnd: return "arrow.left.to.line"
        case .rate: return "metronome"
        case .condition: return "questionmark.diamond"
        case .channel: return "number"
        }
    }

    /// Tapped on / off (or tapped to place) rather than dragged as a value.
    var isToggle: Bool { self == .onOff || self == .tie || self == .skip || self == .loopStart || self == .loopEnd }
    /// The mode reads and writes a lit step's notes (an unlit step has no value).
    var needsNote: Bool { [.velocity, .gate, .note, .repeats, .chance, .offset].contains(self) }
    /// The raw values a step can take.
    var range: ClosedRange<Int> {
        switch self {
        case .onOff, .tie, .skip, .loopStart, .loopEnd: return 0...1
        case .velocity: return 1...127
        case .gate: return 1...100
        case .note: return 0...127
        case .octave: return -4...4
        case .repeats: return 1...BeatGrid.maxRepeats
        case .chance: return 0...100
        case .offset: return -49...50
        case .rate: return 0...StepRate.all.count
        case .condition: return 0...(StepCondition.all.count - 1)
        case .channel: return 0...16
        }
    }
    /// The value a reset puts back.
    var neutral: Int {
        switch self {
        case .velocity: return 100
        case .gate: return 100
        case .note: return 48
        case .repeats: return 1
        case .chance: return 100
        default: return 0
        }
    }
    /// A double tap clears the selected step's deviation, not the step itself.
    /// Note is an absolute MIDI pitch internally, so zero transposition is the row's home.
    /// Chance intentionally becomes 0%, not the bulk Reset command's 100%.
    var supportsTapReset: Bool { self == .offset || self == .note || self == .octave || self == .chance }
    func tapResetValue(home: Int) -> Int? {
        guard supportsTapReset else { return nil }
        return self == .note ? min(127, max(0, home)) : 0
    }

    /// The modes a subrow can show (every mode but On/Off, which the row itself is).
    static let subrowModes: [StepEditMode] = allCases.filter { $0 != .onOff }

    /// A raw value as the step shows it.
    func text(_ v: Int) -> String {
        switch self {
        case .onOff, .tie, .skip, .loopStart, .loopEnd: return v != 0 ? "On" : "Off"
        case .gate, .chance: return "\(v)%"
        case .offset: return v > 0 ? "+\(v)%" : "\(v)%"
        case .note: return StepEdit.noteName(v)
        case .octave: return v > 0 ? "+\(v)" : "\(v)"
        case .repeats: return "\(v)×"
        case .rate: return v == 0 ? "Row" : StepRate.all[min(StepRate.all.count, max(1, v)) - 1].label
        case .condition: return StepCondition.all[min(StepCondition.all.count - 1, max(0, v))].label
        case .channel: return v == 0 ? "Row" : "Ch \(v)"
        case .velocity: return "\(v)"
        }
    }
}

/// A single tap waits for a second tap on the SAME cell; a drag flushes the pending tap
/// before applying its own edits. Uses monotonic uptime and never resets another step.
struct StepValueTap: Equatable {
    static let window: TimeInterval = 0.30
    static let travel: Double = 5
    let step: Int
    let value: Int
    let time: TimeInterval

    func matches(step other: Int, time now: TimeInterval) -> Bool {
        other == step && now >= time && now - time <= Self.window
    }
}

/// Reading and writing one step's value in any edit mode.
enum StepEdit {
    static let step = BeatSequencer.stepBeats
    private static let eps = 1e-9

    static func noteName(_ p: Int) -> String {
        let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
        let q = min(127, max(0, p))
        return names[q % 12] + "\(q / 12 - 2)"
    }

    /// Whether step `i` is tied: an earlier lit step's notes reach on through it and it is unlit.
    static func isTied(_ cells: [BeatCell], notes: [MidiNote], _ i: Int) -> Bool {
        guard cells.indices.contains(i), !cells[i].step.on, i > 0 else { return false }
        let at = Double(i) * step + step * 0.5
        guard let k = (0..<i).last(where: { cells[$0].step.on }) else { return false }
        let ids = Set(cells[k].noteIDs)
        return notes.contains { ids.contains($0.id) && $0.endBeats > at }
    }

    /// The step's raw value in `mode` (nil: nothing to show, e.g. an unlit step's velocity).
    static func value(_ mode: StepEditMode, step i: Int, cells: [BeatCell], notes: [MidiNote], meta: [Int: BeatStepMeta],
                      row: BeatRowSettings, patternSteps: Int) -> Int? {
        guard cells.indices.contains(i) else { return nil }
        let cell = cells[i]
        let m = meta[i]
        if mode.needsNote && !cell.step.on { return nil }
        let first = notes.first { $0.id == cell.noteIDs.first }
        switch mode {
        case .onOff: return cell.step.on ? 1 : 0
        case .velocity: return cell.step.velocity
        case .gate:
            let span = step / Double(max(1, cell.step.repeats))
            return Int(min(100, max(1, ((first?.lengthBeats ?? step) / span * 100).rounded())))
        case .note: return first?.pitch
        case .octave: return m?.octave ?? 0
        case .repeats: return cell.step.repeats
        case .chance: return Int((cell.step.chance * 100).rounded())
        case .offset: return Int(((cell.start - Double(i) * step) / step * 100).rounded())
        case .tie: return isTied(cells, notes: notes, i) ? 1 : 0
        case .skip: return m?.skip == true ? 1 : 0
        case .loopStart: return (row.loopStart ?? 0) == i ? 1 : 0
        case .loopEnd: return (row.loopEnd ?? (row.length ?? patternSteps) - 1) == i ? 1 : 0
        case .rate: return m?.rate.flatMap { r in StepRate.all.firstIndex(of: r).map { $0 + 1 } } ?? 0
        case .condition: return m?.condition.flatMap { c in StepCondition.all.firstIndex(of: c) } ?? 0
        case .channel: return m?.channel ?? 0
        }
    }

    /// Step `i` takes raw value `v` in `mode`: the lane's notes, meta and row afterwards.
    /// `pitch` / `velocity`: what a step lit by this edit gets.
    static func set(_ mode: StepEditMode, step i: Int, value raw: Int, notes: [MidiNote], meta: [Int: BeatStepMeta],
                    row: BeatRowSettings, count: Int, pitch: Int, velocity: Int) -> (notes: [MidiNote], meta: [Int: BeatStepMeta], row: BeatRowSettings) {
        guard i >= 0, i < BeatSequencer.maxSteps else { return (notes, meta, row) }
        let v = min(mode.range.upperBound, max(mode.range.lowerBound, raw))
        var out = notes, m = meta, r = row
        let cells = BeatGrid.cells(notes, count: max(count, i + 1))
        let cell = cells[i]
        func editNotes(_ change: (inout MidiNote, Int) -> Void) {
            let ids = cell.noteIDs
            for (k, id) in ids.enumerated() { if let j = out.firstIndex(where: { $0.id == id }) { change(&out[j], k) } }
        }
        func editMeta(_ change: (inout BeatStepMeta) -> Void) {
            var x = m[i] ?? BeatStepMeta()
            change(&x)
            m[i] = x.isEmpty ? nil : x
        }
        switch mode {
        case .onOff:
            let lit = v != 0
            let vel = lit ? (meta[i]?.pendingVelocity ?? velocity) : velocity
            out = BeatGrid.withStep(out, i, on: lit, velocity: vel, pitch: pitch, count: max(count, i + 1))
            if lit { editMeta { $0.pendingVelocity = nil } }
        case .velocity:
            guard cell.step.on else { editMeta { $0.pendingVelocity = v }; return (out, m, r) }
            out = BeatGrid.withVelocities(out, [i: v], count: max(count, i + 1))
        case .gate:
            guard cell.step.on else { break }
            let span = step / Double(max(1, cell.step.repeats))
            editNotes { n, _ in n.lengthBeats = max(MidiNote.minimumLengthBeats / 4, span * Double(v) / 100) }
        case .note:
            guard cell.step.on else { break }
            let first = out.first { $0.id == cell.noteIDs.first }?.pitch ?? v
            editNotes { n, _ in n.pitch = min(127, max(0, n.pitch + (v - first))) }
        case .octave:
            editMeta { $0.octave = v == 0 ? nil : v }
        case .repeats:
            guard cell.step.on else { break }
            out = BeatGrid.withRepeats(out, i, repeats: v, count: max(count, i + 1), shape: meta[i])
        case .chance:
            guard cell.step.on else { break }
            editNotes { n, _ in n.chance = v >= 100 ? nil : Double(v) / 100 }
        case .offset:
            guard cell.step.on else { break }
            let target = Double(i) * step + step * Double(v) / 100
            let d = target - cell.start
            editNotes { n, _ in n.startBeats = max(0, n.startBeats + d) }
        case .tie:
            out = tied(out, cells: cells, step: i, on: v != 0)
        case .skip:
            editMeta { $0.skip = v != 0 ? true : nil }
        case .loopStart:
            r.loopStart = v != 0 ? i : nil
            if let e = r.loopEnd, let s = r.loopStart, e < s { r.loopEnd = nil }
        case .loopEnd:
            r.loopEnd = v != 0 ? i : nil
            if let e = r.loopEnd, let s = r.loopStart, e < s { r.loopStart = nil }
        case .rate:
            editMeta { $0.rate = v == 0 ? nil : StepRate.all[min(StepRate.all.count, v) - 1] }
        case .condition:
            editMeta { $0.condition = v == 0 ? nil : StepCondition.all[v] }
        case .channel:
            editMeta { $0.channel = v == 0 ? nil : v }
        }
        return (out, m, r)
    }

    /// TIE on step `i`: the nearest lit step before it holds on through it (its notes stretched to
    /// the end of `i`); off: notes reaching into `i` stop where it starts.
    static func tied(_ notes: [MidiNote], cells: [BeatCell], step i: Int, on: Bool) -> [MidiNote] {
        guard i > 0, cells.indices.contains(i) else { return notes }
        let begin = Double(i) * step, end = Double(i + 1) * step
        if on {
            guard !cells[i].step.on, let k = (0..<i).last(where: { cells[$0].step.on }) else { return notes }
            let ids = Set(cells[k].noteIDs)
            let starts = notes.filter { ids.contains($0.id) }.map(\.startBeats)
            let lastStart = starts.max() ?? 0
            return notes.map { n in
                guard ids.contains(n.id), abs(n.startBeats - lastStart) < 1e-6 || n.endBeats > lastStart + 1e-6 else { return n }
                var x = n
                x.lengthBeats = max(n.lengthBeats, end - n.startBeats)
                return x
            }
        }
        return notes.map { n in
            guard n.startBeats < begin - eps, n.endBeats > begin + eps else { return n }
            var x = n
            x.lengthBeats = begin - n.startBeats
            return x
        }
    }

    // MARK: Whole-row edits

    /// The raw values of steps `0..<count` in `mode` (nil where a step has none).
    static func values(_ mode: StepEditMode, notes: [MidiNote], meta: [Int: BeatStepMeta], row: BeatRowSettings, count: Int,
                       patternSteps: Int? = nil) -> [Int?] {
        let cells = BeatGrid.cells(notes, count: count)
        // Display capacity and logical length differ in the editor: its 64 visible slots do
        // not move the default Loop End of a 16/32-step pattern.
        return (0..<count).map { value(mode, step: $0, cells: cells, notes: notes, meta: meta, row: row,
                                       patternSteps: patternSteps ?? count) }
    }

    /// Several steps at once: `values` (step → raw value). The ramp tool and multi-selection edits.
    static func setMany(_ mode: StepEditMode, _ values: [Int: Int], notes: [MidiNote], meta: [Int: BeatStepMeta], row: BeatRowSettings,
                        count: Int, pitch: Int, velocity: Int) -> (notes: [MidiNote], meta: [Int: BeatStepMeta], row: BeatRowSettings) {
        var acc = (notes: notes, meta: meta, row: row)
        for (i, v) in values.sorted(by: { $0.key < $1.key }) {
            acc = set(mode, step: i, value: v, notes: acc.notes, meta: acc.meta, row: acc.row, count: count, pitch: pitch, velocity: velocity)
        }
        return acc
    }

    /// Relative change for a selection: each step's value moved by `delta` (mixed values keep their
    /// differences), clamped to the mode's range.
    static func nudged(_ mode: StepEditMode, steps: [Int], by delta: Int, notes: [MidiNote], meta: [Int: BeatStepMeta], row: BeatRowSettings,
                       count: Int, pitch: Int, velocity: Int) -> (notes: [MidiNote], meta: [Int: BeatStepMeta], row: BeatRowSettings) {
        let now = values(mode, notes: notes, meta: meta, row: row, count: count)
        var target: [Int: Int] = [:]
        for i in steps where now.indices.contains(i) {
            guard let v = now[i] else { continue }
            target[i] = min(mode.range.upperBound, max(mode.range.lowerBound, v + delta))
        }
        return setMany(mode, target, notes: notes, meta: meta, row: row, count: count, pitch: pitch, velocity: velocity)
    }

    /// A straight ramp from `from` (at the first step) to `to` (at the last) across `steps`.
    static func ramp(_ steps: [Int], from a: Int, to b: Int) -> [Int: Int] {
        let s = steps.sorted()
        guard let lo = s.first, let hi = s.last else { return [:] }
        var out: [Int: Int] = [:]
        for i in s {
            let t = hi == lo ? 0 : Double(i - lo) / Double(hi - lo)
            out[i] = Int((Double(a) + t * Double(b - a)).rounded())
        }
        return out
    }

    /// Reset a mode on some steps (its neutral value; On/Off clears them).
    static func reset(_ mode: StepEditMode, steps: [Int], notes: [MidiNote], meta: [Int: BeatStepMeta], row: BeatRowSettings,
                      count: Int, pitch: Int) -> (notes: [MidiNote], meta: [Int: BeatStepMeta], row: BeatRowSettings) {
        if mode == .note {
            var vals: [Int: Int] = [:]
            for i in steps { vals[i] = pitch }
            return setMany(.note, vals, notes: notes, meta: meta, row: row, count: count, pitch: pitch, velocity: 100)
        }
        var vals: [Int: Int] = [:]
        for i in steps { vals[i] = mode == .onOff ? 0 : mode.neutral }
        return setMany(mode, vals, notes: notes, meta: meta, row: row, count: count, pitch: pitch, velocity: 100)
    }

    /// ROTATE the row: every step (its notes and meta) moves `by` steps (negative: left), wrapping
    /// inside the row's `count` steps.
    static func rotated(_ notes: [MidiNote], meta: [Int: BeatStepMeta], by k: Int, count: Int) -> (notes: [MidiNote], meta: [Int: BeatStepMeta]) {
        guard count > 0 else { return (notes, meta) }
        let shift = ((k % count) + count) % count
        guard shift != 0 else { return (notes, meta) }
        let span = Double(count) * step
        let cells = BeatGrid.cells(notes, count: count)
        var stepOf: [UUID: Int] = [:]
        for (i, c) in cells.enumerated() { for id in c.noteIDs { stepOf[id] = i } }
        let moved = notes.map { n -> MidiNote in
            guard let i = stepOf[n.id] else { return n }
            var x = n
            let to = (i + shift) % count
            x.startBeats = n.startBeats + Double(to - i) * step
            if x.startBeats < 0 { x.startBeats += span }
            return x
        }
        var m: [Int: BeatStepMeta] = [:]
        for (i, v) in meta {
            guard i < count else { m[i] = v; continue }
            m[(i + shift) % count] = v
        }
        return (moved, m)
    }

    /// ROTATE a subrow: the mode's values move `by` steps among the steps that have one (lit steps
    /// for note values); the rhythm stays where it is.
    static func rotatedValues(_ mode: StepEditMode, by k: Int, notes: [MidiNote], meta: [Int: BeatStepMeta], row: BeatRowSettings,
                              count: Int) -> (notes: [MidiNote], meta: [Int: BeatStepMeta], row: BeatRowSettings) {
        guard mode != .onOff, mode != .loopStart, mode != .loopEnd else { return (notes, meta, row) }
        let now = values(mode, notes: notes, meta: meta, row: row, count: count)
        let slots = now.indices.filter { now[$0] != nil && (!mode.needsNote || true) }
        guard slots.count > 1 else { return (notes, meta, row) }
        let vals = slots.map { now[$0]! }
        let n = slots.count
        let shift = ((k % n) + n) % n
        var target: [Int: Int] = [:]
        for (j, i) in slots.enumerated() { target[i] = vals[(j - shift + n) % n] }
        return setMany(mode, target, notes: notes, meta: meta, row: row, count: count, pitch: 48, velocity: 100)
    }

    /// LENGTH grows: what plays repeats into the new steps (a 16-step row going to 48 plays its 16
    /// three times); shrinking keeps the steps past the end out of play (they come back).
    static func expanded(_ notes: [MidiNote], meta: [Int: BeatStepMeta], from old: Int, to new: Int) -> (notes: [MidiNote], meta: [Int: BeatStepMeta]) {
        guard old > 0, new > old else { return (notes, meta) }
        let end = Double(old) * step
        let source = notes.filter { $0.startBeats < end - eps }
        var out = notes.filter { $0.startBeats < end - eps }
        var m = meta.filter { $0.key < old }
        var at = old
        while at < new {
            for n in source {
                var x = n
                x.id = UUID()
                x.startBeats = n.startBeats + Double(at) * step
                if x.startBeats < Double(new) * step - eps { out.append(x) }
            }
            for (i, v) in meta where i < old && at + i < new { m[at + i] = v }
            at += old
        }
        return (out, m)
    }

    // MARK: Copy, paste, pages

    /// Copied steps: their notes (relative to the first copied step) and meta.
    struct Clip: Equatable {
        var width: Int
        var notes: [MidiNote]
        var meta: [Int: BeatStepMeta]
        /// Copied with Copy Settings only: the row's settings, no steps.
        var row: BeatRowSettings? = nil
    }

    static func copy(_ notes: [MidiNote], meta: [Int: BeatStepMeta], steps: ClosedRange<Int>, count: Int) -> Clip {
        let cells = BeatGrid.cells(notes, count: max(count, steps.upperBound + 1))
        var ids: Set<UUID> = []
        for i in steps where cells.indices.contains(i) { ids.formUnion(cells[i].noteIDs) }
        let base = Double(steps.lowerBound) * step
        let picked = notes.filter { ids.contains($0.id) }.map { n -> MidiNote in var x = n; x.startBeats -= base; return x }
        var m: [Int: BeatStepMeta] = [:]
        for (i, v) in meta where steps.contains(i) { m[i - steps.lowerBound] = v }
        return Clip(width: steps.count, notes: picked, meta: m)
    }

    /// Paste at step `at`: the steps there are replaced (cleared first), the clip's steps land.
    static func paste(_ clip: Clip, at: Int, notes: [MidiNote], meta: [Int: BeatStepMeta], count: Int) -> (notes: [MidiNote], meta: [Int: BeatStepMeta]) {
        let hi = min(BeatSequencer.maxSteps - 1, at + clip.width - 1)
        guard at >= 0, at <= hi else { return (notes, meta) }
        var c = cleared(notes, meta: meta, steps: at...hi, count: count)
        let base = Double(at) * step
        for n in clip.notes {
            var x = n
            x.id = UUID()
            x.startBeats = max(0, n.startBeats + base)
            if x.startBeats < Double(hi + 1) * step - eps { c.notes.append(x) }
        }
        for (i, v) in clip.meta where at + i <= hi { c.meta[at + i] = v }
        return c
    }

    static func cleared(_ notes: [MidiNote], meta: [Int: BeatStepMeta], steps: ClosedRange<Int>, count: Int) -> (notes: [MidiNote], meta: [Int: BeatStepMeta]) {
        let cells = BeatGrid.cells(notes, count: max(count, steps.upperBound + 1))
        var gone: Set<UUID> = []
        for i in steps where cells.indices.contains(i) { gone.formUnion(cells[i].noteIDs) }
        return (notes.filter { !gone.contains($0.id) }, meta.filter { !steps.contains($0.key) })
    }

    // MARK: Randomize

    /// RANDOMIZE in a mode over `steps`: On/Off lights each step with `probability`; value modes
    /// take a new value in `range` (absolute) or move by up to ± `relative` (relative). Seeded
    /// (undoable and repeatable).
    static func randomized(_ mode: StepEditMode, steps: [Int], probability: Double, range: ClosedRange<Int>?, relative: Int?,
                           notes: [MidiNote], meta: [Int: BeatStepMeta], row: BeatRowSettings, count: Int, pitch: Int, velocity: Int,
                           seed: UInt64) -> (notes: [MidiNote], meta: [Int: BeatStepMeta], row: BeatRowSettings) {
        var rng = BeatRandom(seed: seed)
        let now = values(mode, notes: notes, meta: meta, row: row, count: count)
        var target: [Int: Int] = [:]
        let p = min(1, max(0, probability))
        // Loop bounds are single markers, not per-step switches. Pick one legal location
        // (prefer a different one) rather than overwriting the marker repeatedly as the
        // per-step randomizer walks the row. Preserve the opposite bound.
        if mode == .loopStart || mode == .loopEnd {
            let last = max(0, min(count, row.length ?? count) - 1)
            let current = mode == .loopStart ? (row.loopStart ?? 0) : (row.loopEnd ?? last)
            let valid = Array(Set(steps.filter { i in
                i >= 0 && i < count && i <= last &&
                (mode == .loopStart ? i <= (row.loopEnd ?? last) : i >= (row.loopStart ?? 0))
            })).sorted()
            let choices = valid.filter { $0 != current }
            guard rng.unit() < p, !choices.isEmpty else { return (notes, meta, row) }
            let i = choices[min(choices.count - 1, Int(rng.unit() * Double(choices.count)))]
            return set(mode, step: i, value: 1, notes: notes, meta: meta, row: row, count: count, pitch: pitch, velocity: velocity)
        }
        for i in steps where i >= 0 && i < count {
            if mode == .onOff || mode == .tie || mode == .skip {
                target[i] = rng.unit() < p ? 1 : 0
                continue
            }
            guard rng.unit() < p else { continue }
            if mode.needsNote && now[i] == nil { continue }
            if let rel = relative, let v = now[i] {
                target[i] = v + Int((rng.signed() * Double(rel)).rounded())
            } else {
                let r = range ?? mode.range
                target[i] = r.lowerBound + min(r.count - 1, Int(rng.unit() * Double(r.count)))
            }
        }
        return setMany(mode, target, notes: notes, meta: meta, row: row, count: count, pitch: pitch, velocity: velocity)
    }
}

// MARK: - Automation rows

/// What an automation row moves.
enum StepAutoTarget: Codable, Hashable {
    /// A MIDI controller 0–119, pitch bend (128) or channel pressure (129), sent to the lane's instrument.
    case controller(Int)
    /// A mixer, instrument or plug-in parameter of the lane's track (its stable automation target),
    /// by its automation target's text form (`AutomationTarget` lives in the app layer).
    case parameter(key: String, label: String, low: Double, high: Double)

    var isController: Bool { if case .controller = self { return true }; return false }
}

/// A row of values on a lane's track (never a sound, never notes).
struct BeatAutoRow: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    /// The lane whose track the values reach (no other track ever hears them).
    var trackID: UUID
    var target: StepAutoTarget
    /// Step → value, 0 … 1 of the target's range.
    var values: [Int: Double] = [:]
    /// Steps whose value slides to the next step's (else held).
    var slides: Set<Int> = []
    var meta: [Int: BeatStepMeta] = [:]
    var row = BeatRowSettings()
    var on = true

    /// The raw MIDI value of a 0…1 value for a controller target.
    static func midiValue(_ v: Double, controller: Int) -> Int {
        let x = min(1, max(0, v))
        return controller == 128 ? Int((x * 16383).rounded()) : Int((x * 127).rounded())
    }
}

// MARK: - Playback

/// The harmony a pitched row reads at a time: each chord's start, root and pitch classes above it.
struct StepHarmony: Equatable {
    struct Chord: Equatable { var beat: Double; var root: Int; var classes: [Int] }
    var chords: [Chord]
    /// The key: its root and scale (bit c = pitch class c in the scale).
    var keyRoot: Int
    var scaleMask: UInt16

    static let major: UInt16 = 0b1010_1011_0101      // C D E F G A B

    func chord(at beat: Double) -> Chord? {
        var found: Chord? = nil
        for c in chords where c.beat <= beat + 1e-9 { found = c }
        return found
    }

    /// The pitch class of chord tone `degree` (0 root … 6 13th) at `beat`: the chord's own tone
    /// when it has one, else the key's scale stacked in thirds from the chord's (or key's) root.
    func degreeClass(_ degree: Int, at beat: Double) -> Int {
        let d = min(6, max(0, degree))
        let root = ((chord(at: beat)?.root ?? keyRoot) % 12 + 12) % 12
        if let c = chord(at: beat) {
            let rel = Set(c.classes.map { (($0 % 12) + 12) % 12 })
            let wants: [[Int]] = [[0], [4, 3], [7, 6, 8], [10, 11, 9], [2, 1, 3], [5, 6], [9, 8]]
            if let hit = wants[d].first(where: { rel.contains($0) }) { return (root + hit) % 12 }
        }
        // Stack the scale in thirds: degree d is 2d scale steps above the root.
        var pc = root, steps = 0
        let mask = scaleMask == 0 ? StepHarmony.major : scaleMask
        while steps < 2 * d {
            pc = (pc + 1) % 12
            if mask & (1 << UInt16(pc)) != 0 { steps += 1 }
        }
        return pc
    }
}

/// What one sequencer pattern plays.
struct StepPatternSettings: Equatable {
    var steps: Int
    var rate: StepRate
    var direction: StepDirection
    var swing: Double
    /// The swung note value in beats: 0.25 (off 16ths) or 0.5 (off 8ths).
    var swingStep: Double
    var transpose: Int
    var noTranspose: Bool
    var legato: Bool
    var channel: Int
    /// Melodic rows snap to the scale.
    var scaleQuantize: Bool
    /// Semitones the key moved (project key follow): melodic and chord rows move with it.
    var keyShift: Int
}

enum StepRender {
    static let step = BeatSequencer.stepBeats
    private static let eps = 1e-9

    /// One step played: the step index, when (beats from the span's start), for how long, and in
    /// which of the row's cycles.
    struct Tick: Equatable { var step: Int; var beat: Double; var length: Double; var pass: Int }

    /// The steps a row plays, in order, from `0` to `length` beats: its own length, loop, skips,
    /// direction, rates and start offset. Deterministic for a seed (Random, Wander, Shuffle).
    static func ticks(rowSteps: Int, row: BeatRowSettings, meta: [Int: BeatStepMeta], pattern: StepPatternSettings,
                      length: Double, seed: UInt64, limit: Int = 100_000) -> [Tick] {
        let count = min(BeatSequencer.maxSteps, max(1, row.length ?? rowSteps))
        let lo = min(count - 1, max(0, row.loopStart ?? 0))
        let hi = min(count - 1, max(lo, row.loopEnd ?? count - 1))
        let cycle = (lo...hi).filter { meta[$0]?.skip != true }
        guard !cycle.isEmpty, length > 0 else { return [] }
        let dir = row.direction ?? pattern.direction
        let rowRate = row.rate ?? pattern.rate
        var rng = BeatRandom(seed: seed == 0 ? 1 : seed)
        var out: [Tick] = []
        var t = Double(max(0, row.startOffset ?? 0)) * rowRate.beats
        var pass = 0
        var wanderAt = 0
        func order(_ pass: Int) -> [Int] {
            switch dir {
            case .forward: return cycle
            case .backward: return cycle.reversed()
            case .pingPong: return cycle + cycle.reversed()
            case .pendulum: return cycle.count > 2 ? cycle + cycle.dropFirst().dropLast().reversed() : cycle
            case .shuffle:
                var c = cycle
                for i in stride(from: c.count - 1, to: 0, by: -1) {
                    let j = Int(rng.unit() * Double(i + 1))
                    c.swapAt(i, min(i, j))
                }
                return c
            case .random: return cycle.map { _ in cycle[min(cycle.count - 1, Int(rng.unit() * Double(cycle.count)))] }
            case .wander:
                var c: [Int] = []
                for _ in cycle {
                    let move = Int((rng.unit() * 3).rounded(.down)) - 1          // −1, 0 or +1
                    wanderAt = min(cycle.count - 1, max(0, wanderAt + move))
                    c.append(cycle[wanderAt])
                }
                return c
            }
        }
        while t < length - eps && out.count < limit {
            for i in order(pass) {
                guard t < length - eps else { break }
                let d = (meta[i]?.rate ?? rowRate).beats
                out.append(Tick(step: i, beat: t, length: d, pass: pass))
                t += d
            }
            pass += 1
        }
        return out
    }

    /// The row's step playing at `beat` (beats from the span's start), or nil before the first.
    /// A row's random seed from its id: the same on every launch, so Random, Wander and Shuffle
    /// play the same order after the song is saved and opened again.
    static func seed(_ id: UUID) -> UInt64 {
        var s: UInt64 = 0
        withUnsafeBytes(of: id.uuid) { for b in $0.prefix(8) { s = s << 8 | UInt64(b) } }
        return s | 1
    }

    static func stepPlaying(_ ticks: [Tick], at beat: Double) -> Int? {
        var lo = 0, hi = ticks.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if ticks[mid].beat <= beat + eps { lo = mid + 1 } else { hi = mid }
        }
        return lo > 0 ? ticks[lo - 1].step : nil
    }

    /// The pitch a row's note plays: octave, transposition, key follow, scale quantize and chord degrees.
    static func pitch(_ p: Int, row: BeatRowSettings, meta: BeatStepMeta?, pattern: StepPatternSettings,
                      harmony: StepHarmony?, at beat: Double) -> Int {
        var x = p + 12 * (meta?.octave ?? 0)
        let kind = row.rowKind
        x += row.transpose ?? 0
        if kind.pitched && !pattern.noTranspose { x += pattern.transpose + pattern.keyShift }
        if kind == .chordDegree, let h = harmony {
            let pc = h.degreeClass(row.degree ?? 0, at: beat)
            let octaveBase = x - ((x % 12) + 12) % 12
            x = octaveBase + pc
        } else if kind == .melodic && pattern.scaleQuantize, let h = harmony {
            let mask = h.scaleMask == 0 ? StepHarmony.major : h.scaleMask
            let rotated = rotate(mask, by: pattern.keyShift)
            for d in 0...11 {
                if rotated & (1 << UInt16(((x - d) % 12 + 12) % 12)) != 0 { x -= d; break }
                if rotated & (1 << UInt16(((x + d) % 12 + 12) % 12)) != 0 { x += d; break }
            }
        }
        return min(127, max(0, x))
    }

    private static func rotate(_ mask: UInt16, by n: Int) -> UInt16 {
        let k = ((n % 12) + 12) % 12
        guard k != 0 else { return mask }
        return ((mask << UInt16(k)) | (mask >> UInt16(12 - k))) & 0x0FFF
    }

    /// A row's notes over `length` beats from the span's start: each tick plays its step's notes
    /// (offsets, gates and repeats scaled to the tick's length), skips leave the cycle, conditions
    /// pick the cycles, legato joins notes, swing moves the off notes, pitch rules apply.
    /// Returned in beats from the span's start, sorted.
    static func render(notes: [MidiNote], meta: [Int: BeatStepMeta], row: BeatRowSettings, rowSteps: Int,
                       pattern: StepPatternSettings, harmony: StepHarmony?, length: Double, seed: UInt64) -> [MidiNote] {
        let count = min(BeatSequencer.maxSteps, max(1, row.length ?? rowSteps))
        let cells = BeatGrid.cells(notes, count: count)
        let ticks = ticks(rowSteps: rowSteps, row: row, meta: meta, pattern: pattern, length: length, seed: seed)
        guard !ticks.isEmpty else { return [] }
        let passes = (ticks.last?.pass ?? 0) + 1
        let byID = Dictionary(notes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var out: [MidiNote] = []
        for tk in ticks {
            let cell = cells[tk.step]
            guard cell.step.on else { continue }
            let m = meta[tk.step]
            if let c = m?.condition, !c.plays(pass: tk.pass, passes: passes) { continue }
            let scale = tk.length / step
            let origin = Double(tk.step) * step
            for id in cell.noteIDs {
                guard let n = byID[id] else { continue }
                let at = tk.beat + (n.startBeats - origin) * scale
                guard at >= -eps, at < length - eps else { continue }
                let p = pitch(n.pitch, row: row, meta: m, pattern: pattern, harmony: harmony, at: at)
                var x = MidiNote(pitch: p, startBeats: max(0, at), lengthBeats: max(MidiNote.minimumLengthBeats / 4, n.lengthBeats * scale),
                                 velocity: n.velocity)
                x.chance = n.chance
                let ch = channel(step: tk.step, meta: meta, row: row, pattern: pattern)
                x.channel = ch == 1 ? nil : UInt8(ch)
                out.append(x)
            }
        }
        out.sort { $0.startBeats != $1.startBeats ? $0.startBeats < $1.startBeats : $0.pitch < $1.pitch }
        if pattern.legato {
            // Every note holds until the next start (chords hold together).
            let starts = Array(Set(out.map { ($0.startBeats * 1e6).rounded() / 1e6 })).sorted()
            for k in out.indices {
                if let next = starts.first(where: { $0 > out[k].startBeats + eps }) {
                    out[k].lengthBeats = max(out[k].lengthBeats, next - out[k].startBeats)
                } else {
                    out[k].lengthBeats = max(out[k].lengthBeats, length - out[k].startBeats)
                }
            }
        }
        if pattern.swing > 0 {
            for k in out.indices {
                let on = GrooveSwing.warp(out[k].startBeats, amount: pattern.swing, step: pattern.swingStep)
                let off = GrooveSwing.warp(out[k].endBeats, amount: pattern.swing, step: pattern.swingStep)
                out[k].startBeats = on
                out[k].lengthBeats = max(MidiNote.minimumLengthBeats / 4, off - on)
            }
        }
        for k in out.indices where out[k].endBeats > length { out[k].lengthBeats = max(MidiNote.minimumLengthBeats / 4, length - out[k].startBeats) }
        return out
    }

    /// The MIDI channel (1–16) each step plays on (step's own, the row's, else the pattern's).
    static func channel(step i: Int, meta: [Int: BeatStepMeta], row: BeatRowSettings, pattern: StepPatternSettings) -> Int {
        min(16, max(1, meta[i]?.channel ?? row.channel ?? pattern.channel))
    }

    /// An automation row's values over `length` beats: each tick's value from its start; a slide
    /// moves to the next tick's value in eighth-of-a-tick steps; held values stand until the next.
    /// Returns (beat from the span's start, 0…1 value), one point per change.
    static func automation(_ r: BeatAutoRow, rowSteps: Int, pattern: StepPatternSettings, length: Double, seed: UInt64) -> [(beat: Double, value: Double)] {
        let ticks = ticks(rowSteps: rowSteps, row: r.row, meta: r.meta, pattern: pattern, length: length, seed: seed)
        let passes = (ticks.last?.pass ?? 0) + 1
        var out: [(beat: Double, value: Double)] = []
        for (k, tk) in ticks.enumerated() {
            guard let v = r.values[tk.step] else { continue }
            if let c = r.meta[tk.step]?.condition, !c.plays(pass: tk.pass, passes: passes) { continue }
            out.append((tk.beat, min(1, max(0, v))))
            if r.slides.contains(tk.step), k + 1 < ticks.count, let next = r.values[ticks[k + 1].step] {
                for j in 1..<8 {
                    let f = Double(j) / 8
                    out.append((tk.beat + f * tk.length, v + (min(1, max(0, next)) - v) * f))
                }
            }
        }
        return out
    }

    // MARK: Conversions

    /// MIDI → pattern: a clip's notes (content beats, from its start) as steps of `stepBeats`.
    /// Timing off the grid becomes the step's offset (−49 … +50 %); a note longer than a step
    /// keeps its length (tie); notes past 64 steps are dropped and reported, as are controllers.
    static func pattern(fromNotes notes: [MidiNote], stepBeats: Double, controllers: Int = 0) -> (notes: [MidiNote], steps: Int, report: [String]) {
        let sb = max(1.0 / 64, stepBeats)
        var out: [MidiNote] = []
        var dropped = 0
        var maxStep = 0
        for n in notes.sorted(by: { $0.startBeats < $1.startBeats }) {
            let pos = n.startBeats / sb
            var i = Int((pos + 0.5 - 1e-6).rounded(.down))
            if i < 0 { i = 0 }
            guard i < BeatSequencer.maxSteps else { dropped += 1; continue }
            let off = min(0.5, max(-0.49, pos - Double(i)))
            var x = n
            x.id = UUID()
            x.startBeats = (Double(i) + off) * step
            x.lengthBeats = max(MidiNote.minimumLengthBeats / 4, n.lengthBeats / sb * step)
            out.append(x)
            maxStep = max(maxStep, i)
        }
        var report: [String] = []
        if dropped > 0 { report.append("\(dropped) NOTE\(dropped == 1 ? "" : "S") PAST 64 STEPS LEFT OUT") }
        if controllers > 0 { report.append("\(controllers) CONTROLLER EVENT\(controllers == 1 ? "" : "S") NOT CONVERTED (ADD AN AUTOMATION ROW)") }
        return (out, min(BeatSequencer.maxSteps, max(1, maxStep + 1)), report)
    }

    /// Live pattern recording: a note played at `beat` (beats from the pattern loop's start) for
    /// `held` beats lands on the nearest step of `stepBeats`; quantize off keeps its offset.
    static func recordedStep(beat: Double, held: Double, stepBeats: Double, steps: Int, quantize: Bool) -> (step: Int, offset: Double, gate: Double) {
        let sb = max(1.0 / 64, stepBeats)
        let pos = beat / sb
        var i = Int((pos + 0.5 - 1e-6).rounded(.down))
        let off = quantize ? 0 : min(0.5, max(-0.49, pos - Double(i)))
        i = ((i % max(1, steps)) + max(1, steps)) % max(1, steps)
        return (i, off, max(MidiNote.minimumLengthBeats / 4, held / sb * step))
    }
}

/// Where a sequencer's pitched rows read their chords.
enum StepChordSource: Codable, Hashable {
    case off
    /// The song's Chord Track.
    case chordTrack
    /// The chords played in a track's MIDI clips at the time (read from its notes).
    case track(UUID)
}

extension BeatGrid {
    /// Whether a lane plays through `StepRender` (its own row settings, or steps with skips,
    /// rates, conditions, channels or octaves), rather than as a plain looping region.
    static func needsRender(_ lane: BeatLane?, settings s: BeatSequencer) -> Bool {
        if s.usesAdvancedPlayback { return true }
        guard let lane else { return false }
        if let r = lane.row, !r.isDefault { return true }
        return (lane.meta ?? [:]).values.contains { m in
            m.skip == true || m.rate != nil || m.condition != nil || m.channel != nil || (m.octave ?? 0) != 0
        }
    }

    /// The pattern settings `StepRender` reads. `keyShift`: semitones from the pattern's key to the
    /// song's (melodic rows follow the project key), 0 when not following.
    static func renderSettings(_ s: BeatSequencer, keyShift: Int) -> StepPatternSettings {
        let swingStep = s.swingEighths == true ? 0.5 : s.playedStepBeats
        return StepPatternSettings(steps: s.steps, rate: s.stepRate, direction: s.direction ?? .forward,
                                   swing: s.activeSwing, swingStep: swingStep, transpose: s.transpose ?? 0,
                                   noTranspose: s.noTranspose == true, legato: s.legato == true, channel: s.midiChannel ?? 1,
                                   scaleQuantize: s.scaleQuantize == true, keyShift: keyShift)
    }

    /// The live pattern through `StepRender`: one region from `start` to `end` holding every note
    /// the lane plays there (its own length, direction, rate, conditions…) and, for controller
    /// automation rows bound to it, its controllers. Not looped (rows of different lengths and
    /// random directions don't repeat in step); the swing is already in the notes.
    static func renderedRegion(id: UUID, name: String, notes: [MidiNote], lane: BeatLane?, settings s: BeatSequencer,
                               autoRows: [BeatAutoRow], start: Double, end: Double, harmony: StepHarmony?, keyShift: Int,
                               seed: UInt64) -> Region {
        let length = max(end - start, max(s.patternLengthBeats, 1.0 / 64))
        let ps = renderSettings(s, keyShift: keyShift)
        var r = Region(id: id, kind: .midi, name: name, startBeats: max(0, start), lengthBeats: length)
        let shifted = harmony.map { h -> StepHarmony in
            var x = h
            x.chords = h.chords.map { StepHarmony.Chord(beat: $0.beat - start, root: $0.root, classes: $0.classes) }
            return x
        }
        r.notes = StepRender.render(notes: trimmed(notes, count: max(s.steps, lane?.row?.length ?? 0)), meta: lane?.meta ?? [:],
                                    row: lane?.row ?? BeatRowSettings(), rowSteps: s.steps, pattern: ps, harmony: shifted,
                                    length: length, seed: seed)
        var controls: [MidiControl] = []
        for a in autoRows where a.on {
            guard case .controller(let cc) = a.target else { continue }
            for p in StepRender.automation(a, rowSteps: s.steps, pattern: ps, length: length, seed: seed &+ 7) {
                controls.append(MidiControl(beat: p.beat, controller: cc, value: BeatAutoRow.midiValue(p.value, controller: cc)))
            }
        }
        r.controls = controls
        r.swing = 0
        return r
    }
}
