// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - The Step Sequencer (DAWBREAKER's own, built from BreakBoss's)
//
// The step grid is a second view of the track's MIDI region, like Logic's Step Sequencer: every
// lit step IS a note in `Region.notes`. Nothing is kept anywhere else, so the piano roll shows
// what the steps wrote, a note drawn or moved in the piano roll lights its step, the transport
// plays and records them like any region, and the notes drive whatever instrument the track
// has (BreakBoss's pads, Quick Sampler, MS26, an AUv3).
//
// A row owns a set of pitches (a drum row one note; BreakBoss's 808 row the whole 808 range).
// A step owns the row's notes that start nearest to it. Its lanes (from BreakBoss's sequencer):
// VELOCITY, REPEAT (1-4 hits in the step, BreakBoss's note repeat), LENGTH (in steps, for 808
// ties), PITCH (pitched rows), OFFSET (push / pull, BreakBoss's NOTE OFFSET). SWING moves every
// odd step late by BreakBoss's 50-72 % (MPC) swing. Everything here is pure: [MidiNote] in,
// [MidiNote] out; Session puts the result through the edit funnel (one undo step each).

/// One row of the grid.
struct StepRow: Equatable, Identifiable {
    /// Stable within its row set ("p36", "808").
    var id: String
    var name: String
    /// The note a new step writes.
    var pitch: Int
    /// Every note this row owns (drawn in this row, edited by its steps).
    var pitches: Set<Int>
    /// Pitched rows (BreakBoss's 808) get the PITCH lane: a step can sit on any of `pitches`.
    var pitched: Bool = false
    /// The BreakBoss pad it plays (PATTERNS, the dice), nil for others.
    var pad: Int? = nil
    /// Made for a note in the clip that no row of the set owns (shown so nothing is hidden).
    var extra: Bool = false

    static func single(_ name: String, _ pitch: Int, pad: Int? = nil) -> StepRow {
        StepRow(id: "p\(pitch)", name: name, pitch: pitch, pitches: [pitch], pad: pad)
    }
}

/// Which rows the grid shows.
enum StepRowSet: String, CaseIterable, Identifiable {
    case breakBoss = "BREAKBOSS PADS", gmDrums = "GM DRUMS", key = "KEY NOTES", chromatic = "CHROMATIC"
    var id: String { rawValue }
}

/// The grid's time: where step 0 sits in the region's content, how long a step is, how many.
struct StepGrid: Equatable {
    /// Content beat of step 0 (the region's trim offset).
    var startBeat: Double
    var stepBeats: Double
    var steps: Int
    /// 0 … 1 = BreakBoss's SWING 50 … 72 %.
    var swing: Double = 0

    /// The furthest a step's notes are pushed or pulled (OFFSET lane), in steps.
    static let maxOffset = 0.45
    /// MPC swing at 72 %: the odd 16th lands 0.44 of a step late.
    static let maxSwingShift = 0.44

    /// Straight steps (1/8, 1/16, 1/32) swing; triplet steps don't.
    var swings: Bool {
        let perBeat = 1 / stepBeats
        let n = Int(perBeat.rounded())
        return abs(perBeat - Double(n)) < 1e-6 && n >= 2 && n & (n - 1) == 0      // 1/8, 1/16, 1/32, 1/64
    }

    func swingShift(_ i: Int, swing: Double? = nil) -> Double {
        guard swings, i % 2 != 0 else { return 0 }
        return (swing ?? self.swing)._stepClamp01 * StepGrid.maxSwingShift * stepBeats
    }

    /// Where step i's beat is (with swing, before any offset).
    func beat(_ i: Int) -> Double { startBeat + Double(i) * stepBeats + swingShift(i) }

    /// The step line nearest `beat`, nil outside the pattern. (Which step a note belongs to is
    /// `StepSequencer.cellMap`: a step's repeat hits all belong to the step of its first hit.)
    func index(of beat: Double) -> Int? {
        let x = (beat - startBeat) / stepBeats
        let i = Int((x + 0.5 - 1e-9).rounded(.down))
        return i >= 0 && i < steps ? i : nil
    }

    var patternBeats: Double { Double(steps) * stepBeats }

    /// The most hits one step can repeat (a hit is never shorter than the shortest note).
    var maxRepeat: Int { max(1, min(4, Int((stepBeats / MidiNote.minimumLengthBeats + 1e-9).rounded(.down)))) }

    /// The step under the playhead, from a song beat, or nil when the region isn't playing there.
    static func playingStep(songBeat: Double, region: Region, grid: StepGrid) -> Int? {
        guard songBeat >= region.startBeats, songBeat < region.endBeats else { return nil }
        let period = region.looped ? max(region.loopLengthBeats > 0 ? region.loopLengthBeats : region.lengthBeats, Region.minimumLengthBeats) : .infinity
        var into = songBeat - region.startBeats
        if period.isFinite { into = into.truncatingRemainder(dividingBy: period) }
        let content = region.offsetBeats + into
        let i = Int(((content - grid.startBeat) / grid.stepBeats).rounded(.down))
        return i >= 0 && i < grid.steps ? i : nil
    }
}

/// What one step holds, read back from the notes.
struct StepCell: Equatable {
    var notes: [MidiNote]
    var velocity: Int { notes.first?.velocity ?? 0 }
    var count: Int { notes.count }
    var pitch: Int { notes.first?.pitch ?? 0 }
    var lengthBeats: Double { notes.first?.lengthBeats ?? 0 }
}

enum StepSequencer {
    struct StepChoice: Hashable { let label: String; let beats: Double }
    /// The step's length, in the STEP menu's order.
    static let stepChoices: [StepChoice] = [
        StepChoice(label: "1/8", beats: 0.5), StepChoice(label: "1/8T", beats: 1.0 / 3), StepChoice(label: "1/16", beats: 0.25),
        StepChoice(label: "1/16T", beats: 1.0 / 6), StepChoice(label: "1/32", beats: 0.125)
    ]
    static let barChoices = [1, 2, 4, 8]

    // MARK: Rows

    /// General MIDI drum notes, top to bottom (an AUv3 drum kit, Quick Sampler kits, Extract Drums).
    static let gmRows: [StepRow] = [
        .single("CRASH", 49, pad: 11), .single("RIDE", 51), .single("OPEN HAT", 46, pad: 5), .single("PEDAL HAT", 44),
        .single("CLOSED HAT", 42, pad: 4), .single("HIGH TOM", 50, pad: 10), .single("MID TOM", 47), .single("LOW TOM", 45, pad: 9),
        .single("COWBELL", 56, pad: 7), .single("TAMBOURINE", 54, pad: 8), .single("CLAP", 39, pad: 2), .single("SNARE", 38, pad: 1),
        .single("SIDE STICK", 37, pad: 3), .single("KICK", 36, pad: 0), .single("BASS DRUM", 35, pad: 6)
    ]

    /// Two octaves of the key's notes from the root in octave 3, highest at the top.
    static func keyRows(root: Int, degrees: [Int]) -> [StepRow] {
        let degs = degrees.isEmpty ? Array(0..<12) : degrees
        var pitches: [Int] = []
        for octave in 0..<2 { for d in degs { pitches.append(48 + root + d + 12 * octave) } }
        pitches.append(48 + root + 24)
        return pitches.filter { (0...127).contains($0) }.reversed().map { .single(noteName($0), $0) }
    }

    /// C2 … C5 a semitone a row.
    static let chromaticRows: [StepRow] = (36...72).reversed().map { .single(noteName($0), $0) }

    /// `base` plus a row for every pitch in `notes` no row owns, so nothing in the clip is hidden.
    /// Extra rows go under the set, highest first.
    static func rows(_ base: [StepRow], covering notes: [MidiNote]) -> [StepRow] {
        let owned = base.reduce(into: Set<Int>()) { $0.formUnion($1.pitches) }
        let missing = Set(notes.map(\.pitch)).subtracting(owned).sorted(by: >)
        return base + missing.map { var r = StepRow.single(noteName($0), $0); r.extra = true; return r }
    }

    static func noteName(_ midi: Int) -> String {
        let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
        return "\(names[((midi % 12) + 12) % 12])\(Int(floor(Double(midi) / 12)) - 1)"
    }

    // MARK: Reading the notes

    /// Which step each of a row's notes belongs to. A step is the line nearest its first note, so
    /// swing and push / pull (each under half a step) never move a note to another step. A later
    /// note joins that step (its repeat hits, BreakBoss's rolls) when it starts before the next
    /// step's line and either still sits nearest this step's line, follows two hits of it already,
    /// or comes less than half a step after its first hit; otherwise it starts its own step (a
    /// next step pushed early).
    static func cellMap(_ notes: [MidiNote], row: StepRow, grid: StepGrid) -> [Int: [MidiNote]] {
        cellMap(notes.filter { row.pitches.contains($0.pitch) }, grid: grid)
    }

    static func cellMap(_ rowNotes: [MidiNote], grid: StepGrid) -> [Int: [MidiNote]] {
        var out: [Int: [MidiNote]] = [:]
        var first: Double? = nil
        var current: Int? = nil
        var count = 0
        for n in rowNotes.sorted(by: { $0.startBeats < $1.startBeats || ($0.startBeats == $1.startBeats && $0.pitch < $1.pitch) }) {
            if let f = first, let c = current, n.startBeats < grid.startBeat + Double(c + 1) * grid.stepBeats - 1e-9,
               (grid.index(of: n.startBeats) ?? c + 1) <= c || count >= 2 || n.startBeats - f < grid.stepBeats * 0.5 - 1e-9 {
                out[c, default: []].append(n)
                count += 1
                continue
            }
            count = 1
            first = n.startBeats
            current = grid.index(of: n.startBeats)
            if let c = current { out[c, default: []].append(n) }
        }
        return out
    }

    /// Every lit step of a row: step → its notes (sorted by start).
    static func cells(_ notes: [MidiNote], row: StepRow, grid: StepGrid) -> [Int: StepCell] {
        cellMap(notes, row: row, grid: grid).mapValues { StepCell(notes: $0) }
    }

    static func cell(_ notes: [MidiNote], row: StepRow, step: Int, grid: StepGrid) -> StepCell? {
        cellMap(notes, row: row, grid: grid)[step].map { StepCell(notes: $0) }
    }

    private static func ids(_ notes: [MidiNote], row: StepRow, step: Int, grid: StepGrid) -> Set<UUID> {
        Set((cellMap(notes, row: row, grid: grid)[step] ?? []).map(\.id))
    }

    // MARK: Writing

    /// The notes one step writes: `count` evenly spaced hits from the step's beat (+ offset) to the
    /// next step's line, so a step's repeats never reach into the next step.
    static func hits(row: StepRow, step: Int, grid: StepGrid, pitch: Int? = nil, velocity: Int, count: Int = 1,
                     lengthBeats: Double? = nil, offsetSteps: Double = 0) -> [MidiNote] {
        let n = max(1, min(count, grid.maxRepeat))
        let start = grid.beat(step) + offsetSteps.stepClamp(-StepGrid.maxOffset, StepGrid.maxOffset) * grid.stepBeats
        let nextLine = grid.startBeat + Double(step + 1) * grid.stepBeats
        let slot = max(nextLine - start, grid.stepBeats * 0.05) / Double(n)
        // A single hit is at least the shortest note; repeat hits end where the next one starts
        // (MidiPlan sends that note-off first, so every hit retriggers).
        let len = n > 1 ? slot : max(MidiNote.minimumLengthBeats, lengthBeats ?? grid.stepBeats)
        let p = max(0, min(127, pitch ?? row.pitch))
        return (0..<n).map { k in
            MidiNote(pitch: p, startBeats: max(0, start + Double(k) * slot), lengthBeats: len, velocity: max(1, min(127, velocity)))
        }
    }

    /// The step's offset now, in steps (from its first note).
    static func offsetSteps(_ cell: StepCell, step: Int, grid: StepGrid) -> Double {
        guard let first = cell.notes.first else { return 0 }
        return (first.startBeats - grid.beat(step)) / grid.stepBeats
    }

    /// Replace one step's notes (nil / empty = clear the step).
    static func replace(_ notes: inout [MidiNote], row: StepRow, step: Int, grid: StepGrid, with new: [MidiNote]) {
        let gone = ids(notes, row: row, step: step, grid: grid)
        notes.removeAll { gone.contains($0.id) }
        notes.append(contentsOf: new)
    }

    /// Tap: a lit step goes out, an empty one lights with one hit at `velocity`. Returns true when lit.
    @discardableResult
    static func toggle(_ notes: inout [MidiNote], row: StepRow, step: Int, grid: StepGrid, velocity: Int) -> Bool {
        if cell(notes, row: row, step: step, grid: grid) != nil {
            replace(&notes, row: row, step: step, grid: grid, with: [])
            return false
        }
        replace(&notes, row: row, step: step, grid: grid, with: hits(row: row, step: step, grid: grid, velocity: velocity))
        return true
    }

    /// Paint / erase drag: set the step on or off (an already lit step keeps its notes).
    static func set(_ notes: inout [MidiNote], row: StepRow, step: Int, grid: StepGrid, on: Bool, velocity: Int) {
        let lit = cell(notes, row: row, step: step, grid: grid) != nil
        if on && !lit { replace(&notes, row: row, step: step, grid: grid, with: hits(row: row, step: step, grid: grid, velocity: velocity)) }
        if !on && lit { replace(&notes, row: row, step: step, grid: grid, with: []) }
    }

    /// VELOCITY lane: every hit in the step.
    static func setVelocity(_ notes: inout [MidiNote], row: StepRow, step: Int, grid: StepGrid, _ v: Int) {
        let v = max(1, min(127, v))
        let hit = ids(notes, row: row, step: step, grid: grid)
        for i in notes.indices where hit.contains(notes[i].id) { notes[i].velocity = v }
    }

    /// REPEAT lane: 1-4 hits in the step (BreakBoss's note repeat), keeping pitch, velocity, offset.
    static func setRepeat(_ notes: inout [MidiNote], row: StepRow, step: Int, grid: StepGrid, _ count: Int) {
        guard let c = cell(notes, row: row, step: step, grid: grid) else { return }
        let n = max(1, min(count, grid.maxRepeat))
        guard n != c.count else { return }
        let len: Double? = c.count == 1 ? c.lengthBeats : nil
        replace(&notes, row: row, step: step, grid: grid,
                with: hits(row: row, step: step, grid: grid, pitch: c.pitch, velocity: c.velocity, count: n,
                           lengthBeats: n == 1 ? (len ?? grid.stepBeats) : nil, offsetSteps: offsetSteps(c, step: step, grid: grid)))
    }

    /// LENGTH lane: the step's note held for `steps` steps (a quarter step up to the whole pattern; 808 ties).
    static func setLength(_ notes: inout [MidiNote], row: StepRow, step: Int, grid: StepGrid, steps: Double) {
        guard let c = cell(notes, row: row, step: step, grid: grid), c.count == 1, let id = c.notes.first?.id else { return }
        let maxSteps = Double(max(1, grid.steps - step))
        let len = max(MidiNote.minimumLengthBeats, steps.stepClamp(0.25, maxSteps) * grid.stepBeats)
        if let i = notes.firstIndex(where: { $0.id == id }) { notes[i].lengthBeats = len }
    }

    /// PITCH lane: move every hit in the step to `pitch` (kept inside the row's notes).
    static func setPitch(_ notes: inout [MidiNote], row: StepRow, step: Int, grid: StepGrid, _ pitch: Int) {
        guard row.pitches.contains(pitch) else { return }
        let hit = ids(notes, row: row, step: step, grid: grid)
        for i in notes.indices where hit.contains(notes[i].id) { notes[i].pitch = pitch }
    }

    /// OFFSET lane: push (-) or pull (+) the step's hits, in steps (±0.45).
    static func setOffset(_ notes: inout [MidiNote], row: StepRow, step: Int, grid: StepGrid, steps: Double) {
        guard let c = cell(notes, row: row, step: step, grid: grid) else { return }
        rehit(&notes, row: row, step: step, cell: c, grid: grid, offsetSteps: steps)
    }

    /// A step written again from what it holds (pitch, velocity, hits, length) at a new offset or
    /// on a new grid (swing).
    private static func rehit(_ notes: inout [MidiNote], row: StepRow, step: Int, cell c: StepCell, grid: StepGrid, offsetSteps: Double) {
        let gone = Set(c.notes.map(\.id))
        notes.removeAll { gone.contains($0.id) }
        var fresh = hits(row: row, step: step, grid: grid, pitch: c.pitch, velocity: c.velocity, count: c.count,
                         lengthBeats: c.count == 1 ? c.lengthBeats : nil, offsetSteps: offsetSteps)
        // a single hit keeps its own id (the piano roll's selection follows it)
        if c.count == 1, let id = c.notes.first?.id, !fresh.isEmpty { fresh[0].id = id }
        for k in fresh.indices where k < c.notes.count { fresh[k].velocity = c.notes[k].velocity }
        notes.append(contentsOf: fresh)
    }

    /// SWING: every odd step's notes (each pitch's steps, repeats and all) move by the change in
    /// swing (straight steps only). Repeats are spaced again so they stay inside their step.
    static func applySwing(_ notes: inout [MidiNote], grid: StepGrid, from old: Double, to new: Double) {
        guard grid.swings, old != new else { return }
        var before = grid; before.swing = old
        var after = grid; after.swing = new
        for pitch in Set(notes.map(\.pitch)) {
            let row = StepRow.single("", pitch)
            for (step, hits) in cellMap(notes.filter { $0.pitch == pitch }, grid: before) where step % 2 != 0 {
                let c = StepCell(notes: hits)
                rehit(&notes, row: row, step: step, cell: c, grid: after, offsetSteps: offsetSteps(c, step: step, grid: before))
            }
        }
    }

    /// ◀ ▶ on a row: every step of the row moves one step, wrapping round the pattern.
    static func shiftRow(_ notes: inout [MidiNote], row: StepRow, grid: StepGrid, by delta: Int) {
        guard grid.steps > 0 else { return }
        var moveBy: [UUID: Double] = [:]
        for (i, hits) in cellMap(notes, row: row, grid: grid) {
            let j = ((i + delta) % grid.steps + grid.steps) % grid.steps
            for h in hits { moveBy[h.id] = grid.beat(j) - grid.beat(i) }
        }
        for k in notes.indices { if let d = moveBy[notes[k].id] { notes[k].startBeats = max(0, notes[k].startBeats + d) } }
    }

    static func clearRow(_ notes: inout [MidiNote], row: StepRow, grid: StepGrid) {
        let gone = Set(cellMap(notes, row: row, grid: grid).values.flatMap { $0.map(\.id) })
        notes.removeAll { gone.contains($0.id) }
    }

    /// The dice on a row: new steps for it, from `pick` (a step → velocity, nil = empty).
    static func fillRow(_ notes: inout [MidiNote], row: StepRow, grid: StepGrid, _ pick: (Int) -> Int?) {
        clearRow(&notes, row: row, grid: grid)
        for s in 0..<grid.steps { if let v = pick(s) { notes.append(contentsOf: hits(row: row, step: s, grid: grid, velocity: v)) } }
    }

    /// A light random part for a row no pattern style covers (BreakBoss's fallback: ~1 step in 8).
    static func randomPick(seed: UInt64) -> (Int) -> Int? {
        var state = seed | 1
        return { _ in
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            let r = Double(state % 10_000) / 10_000
            return r < 0.14 ? 70 + Int(state % 50) : nil
        }
    }
}

extension Double {
    fileprivate var _stepClamp01: Double { Swift.min(Swift.max(self, 0), 1) }
    fileprivate func stepClamp(_ lo: Double, _ hi: Double) -> Double { Swift.min(Swift.max(self, lo), hi) }
}
