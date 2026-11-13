// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: the Step Sequencer's pure rules (Model/BeatGrid.swift), R SEQ GRID
//
// Notes are the steps: notes → steps, step edits → notes, note repeats (pull down), humanize,
// quantize, swing at playback, patterns, lengths, the window's sideways view, old projects.
// Foundation only, so tools/beatseq/check.sh runs it on Linux too.

enum BeatGridSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        let step = BeatSequencer.stepBeats
        func note(_ i: Double, _ len: Double = 0.25, pitch: Int = 24, vel: Int = 100) -> MidiNote {
            MidiNote(pitch: pitch, startBeats: i * step, lengthBeats: len, velocity: vel)
        }
        func lit(_ notes: [MidiNote], _ count: Int = 32) -> [Int] {
            BeatGrid.cells(notes, count: count).enumerated().filter { $0.element.step.on }.map(\.offset)
        }

        // Notes → steps.
        check(lit([note(0), note(4), note(10)]) == [0, 4, 10], "R SEQ GRID: a note lights the step it starts on")
        check(lit([note(4.2), note(7.8)]) == [4, 8], "R SEQ GRID: a note a little early or late still lights its step")
        check(lit([note(40)], 32).isEmpty && lit([note(40)], 64) == [40], "R SEQ GRID: notes past the length show nothing until the pattern holds them")

        // Step edits write notes; the same notes read back.
        var n = BeatGrid.withStep([], 3, on: true, velocity: 90, pitch: 24, count: 32)
        check(n.count == 1 && n[0].startBeats == 3 * step && n[0].velocity == 90 && n[0].pitch == 24, "R SEQ GRID: lighting a step writes one note on its 16th")
        n = BeatGrid.withStep(n, 3, on: true, velocity: 90, pitch: 24, count: 32)
        check(n.count == 1, "R SEQ GRID: lighting a lit step adds nothing")
        n = BeatGrid.withStep(n, 3, on: false, velocity: 90, pitch: 24, count: 32)
        check(n.isEmpty, "R SEQ GRID: clearing a step removes its notes")

        // A note moved in the piano roll moves on the grid.
        var roll = [note(2), note(8)]
        roll[1].startBeats = 6 * step
        check(lit(roll) == [2, 6], "R SEQ GRID: a note moved in the piano roll shows at its new step")
        check(BeatGrid.lanePitch([note(0, pitch: 36), note(4, pitch: 36), note(8, pitch: 24)], home: 48) == 36 && BeatGrid.lanePitch([], home: 48) == 48,
              "R SEQ GRID: new steps follow the lane's pitch (moved in the piano roll), its sampler's root on an empty lane")

        // Note repeats (pull down).
        var r = BeatGrid.withRepeats([note(4, vel: 77)], 4, repeats: 3, count: 32)
        let c4 = BeatGrid.cells(r, count: 32)[4]
        check(r.count == 3 && c4.step.on && c4.step.repeats == 3 && r.allSatisfy { $0.velocity == 77 }
              && abs(r.map(\.startBeats).sorted()[1] - (4 * step + step / 3)) < 1e-9,
              "R SEQ GRID: pulling down makes the step play 3 times, evenly through the step, at its velocity")
        check(lit(r) == [4], "R SEQ GRID: repeats stay one step")
        r = BeatGrid.withRepeats(r, 4, repeats: 1, count: 32)
        check(r.count == 1 && BeatGrid.cells(r, count: 32)[4].step.repeats == 1, "R SEQ GRID: pushing back up takes the repeats away")
        check(BeatGrid.repeats(startingAt: 1, pull: 28) == 3 && BeatGrid.repeats(startingAt: 1, pull: 1000) == BeatGrid.maxRepeats
              && BeatGrid.repeats(startingAt: 4, pull: -1000) == 1 && BeatGrid.repeats(startingAt: 2, pull: 5) == 2,
              "R SEQ GRID: every 14 points of pull is one more repeat, 1 … 8")
        let both = BeatGrid.withRepeats([note(0), note(1)], 0, repeats: 4, count: 32)
        check(lit(both) == [0, 1] && BeatGrid.cells(both, count: 32)[0].step.repeats == 4, "R SEQ GRID: a step's repeats never spill into the next step")

        // Fill, trim, copy, grow.
        let fill = BeatGrid.filled([], every: 4, count: 16, velocity: 100, pitch: 24)
        check(lit(fill, 16) == [0, 4, 8, 12], "R SEQ GRID: Fill Every 4 Steps lights steps 1, 5, 9, 13")
        check(lit(BeatGrid.trimmed([note(2), note(20)], count: 16), 64) == [2], "R SEQ GRID: a shorter length drops the steps past its end")
        let copied = BeatGrid.copiedForward([note(1), note(17)], patternSteps: 32)
        check(lit(copied, 64) == [1, 17, 33, 49], "R SEQ GRID: COPY plays bars 1–2 again in bars 3–4")
        check(lit(BeatGrid.copiedForward([note(5)], patternSteps: 16), 64) == [5, 21, 37, 53], "R SEQ GRID: COPY on one bar fills bars 2–4")
        check(BeatGrid.stepsToFit(step: 20, current: 16) == 32 && BeatGrid.stepsToFit(step: 40, current: 32) == 64
              && BeatGrid.stepsToFit(step: 3, current: 32) == 32, "R SEQ GRID: lighting a step past the end grows the pattern 16 → 32 → 64")
        check(BeatSequencer.stepChoices == [16, 32, 64] && BeatSequencer.fitSteps(20) == 32 && BeatSequencer.fitSteps(64) == 64
              && BeatSequencer.fitSteps(1) == 16 && BeatSequencer().steps == 32, "R SEQ GRID: lengths are 16, 32 or 64 steps; a new sequencer is 2 bars")

        // HUMANIZE: velocity and timing move, the steps stay where they are; QUANTIZE puts timing back.
        let straight = (0..<16).map { note(Double($0), vel: 100) } + BeatGrid.withRepeats([note(20)], 20, repeats: 2, count: 32)
        let human = BeatGrid.humanized(straight, amount: 1, count: 32, seed: 42)
        let moved = zip(straight, human).filter { abs($0.startBeats - $1.startBeats) > 1e-9 }.count
        let louder = zip(straight, human).filter { $0.velocity != $1.velocity }.count
        check(moved > 8 && louder > 8 && zip(straight, human).allSatisfy { abs($0.startBeats - $1.startBeats) <= 0.2 * step + 1e-9 && $1.startBeats >= 0 },
              "R SEQ GRID: HUMANIZE moves velocity and timing a little (at most 1/5 of a step, never before the start)")
        check(lit(human) == lit(straight) && BeatGrid.cells(human, count: 32)[20].step.repeats == 2,
              "R SEQ GRID: HUMANIZE keeps every step and its repeats")
        check(BeatGrid.humanized(straight, amount: 1, count: 32, seed: 42) == human, "R SEQ GRID: HUMANIZE is reproducible from its seed")
        let back = BeatGrid.quantized(human, count: 32)
        check(BeatGrid.cells(back, count: 32).enumerated().allSatisfy { !$0.element.step.on || abs($0.element.start - Double($0.offset) * step) < 1e-9 }
              && zip(human, back).allSatisfy { $0.velocity == $1.velocity }, "R SEQ GRID: QUANTIZE puts every step back on its 16th and keeps velocities")

        // SWING at playback: off 16ths late, on-beat 8ths untouched, order kept; separate from humanize.
        let w = { (b: Double) in GrooveSwing.warp(b, amount: 0.5) }
        check(w(0) == 0 && abs(w(0.25) - 0.375) < 1e-9 && abs(w(0.5) - 0.5) < 1e-9 && abs(w(1.75) - 1.875) < 1e-9,
              "R SEQ GRID: SWING plays every off 16th late (half a step at full swing), the 8ths stay put")
        check(GrooveSwing.warp(0.25, amount: 0) == 0.25, "R SEQ GRID: SWING off changes nothing")
        let ramp = stride(from: 0.0, through: 4.0, by: 1.0 / 96).map(w)
        check(zip(ramp, ramp.dropFirst()).allSatisfy { $0 < $1 }, "R SEQ GRID: SWING keeps every note in order (repeats too)")
        var swung = Region(kind: .midi, name: "S", startBeats: 0, lengthBeats: 1, looped: true, loopLengthBeats: 1)
        swung.notes = [note(0), note(1)]
        swung.swing = 0.25
        check(BeatGrid.cells(swung.notes, count: 4).filter(\.step.on).count == 2 && swung.notes[1].startBeats == step,
              "R SEQ GRID: swing is never written into the notes (the piano roll keeps them on the grid)")

        // Patterns.
        let p = DrumPattern(style: "Test", name: "T", bpm: 90, swing: 50, lanes: ["k": "x...X...o...g...", "h": "r.t.q.x.", "b": "0--5"],
                            ghostChance: ["k": 0.5])
        let kick = BeatGrid.notes(fromPattern: p.lanes["k"]!, key: "k", pattern: p, count: 32, pitch: 48)
        check(lit(kick) == [0, 4, 8, 12, 16, 20, 24, 28] && kick.map(\.velocity).prefix(4) == [104, 127, 79, 48],
              "R SEQ GRID: a pattern part becomes notes, tiled to the length, accents and soft hits kept")
        check(kick[3].chance == 0.5 && kick[0].chance == nil, "R SEQ GRID: a pattern's ghost notes keep their chance")
        let hats = BeatGrid.notes(fromPattern: p.lanes["h"]!, key: "h", pattern: p, count: 8, pitch: 48)
        let hc = BeatGrid.cells(hats, count: 8)
        check(hc[0].step.repeats == 2 && hc[2].step.repeats == 3 && hc[4].step.repeats == 4 && hc[6].step.repeats == 1,
              "R SEQ GRID: a pattern's r / t / q are 2 / 3 / 4 note repeats")
        let bass = BeatGrid.notes(fromPattern: p.lanes["b"]!, key: "b", pattern: p, count: 4, pitch: 48)
        check(bass.count == 2 && bass[0].pitch == 48 && abs(bass[0].lengthBeats - 3 * step) < 1e-9 && bass[1].pitch == 53,
              "R SEQ GRID: the 808 part's numbers are pitches and \"-\" holds the note")
        check(BeatGrid.swingFraction(mpcPercent: 50) == 0 && abs(BeatGrid.swingFraction(mpcPercent: 66) - 0.32) < 1e-9,
              "R SEQ GRID: a pattern's swing percent becomes SWING")

        // No clips until PIANO ROLL: the open window plays the pattern on a loop; PIANO ROLL makes clips.
        var settings = BeatSequencer(steps: 32)
        settings.swingOn = true
        let laneID = UUID()
        let loop = BeatGrid.auditionRegion(id: laneID, name: "KICK", notes: [note(0), note(40)], settings: settings, start: 16, end: 32)
        check(loop.id == laneID && loop.startBeats == 16 && loop.lengthBeats == 16 && loop.looped && loop.loopLengthBeats == 8
              && loop.notes.count == 1 && loop.swing == settings.swing,
              "R SEQ GRID: the open window's loop plays the pattern from the cycle's start to its end, at the swing, steps past the length dropped")
        check(BeatGrid.auditionSpan(cycleOn: true, cycleStart: 16, cycleEnd: 32, songEnd: 128) == (16, 32)
              && BeatGrid.auditionSpan(cycleOn: false, cycleStart: 16, cycleEnd: 32, songEnd: 128) == (0, 128)
              && BeatGrid.auditionSpan(cycleOn: true, cycleStart: 8, cycleEnd: 8, songEnd: 128) == (0, 128),
              "R SEQ GRID: the loop runs through the cycle while Cycle is on, else from bar 1 to the song's end")
        check(BeatGrid.position(songBeat: 26, start: 16, end: 32, steps: 32) == 8 && BeatGrid.position(songBeat: 40, start: 16, end: 32, steps: 32) == nil,
              "R SEQ GRID: the ruler follows the song through the looping pattern")
        let clip = BeatGrid.clip(name: "KICK", notes: [note(0), note(12)], settings: settings, at: 24)
        check(clip.startBeats == 24 && clip.lengthBeats == 8 && !clip.looped && clip.notes.count == 2 && clip.swing == settings.swing,
              "R SEQ PLACE: PIANO ROLL makes a clip one pattern long with the pattern's notes and swing")
        let first = BeatGrid.placeBeat(cycleStart: 16, cycleEnd: 32, placedCycle: nil, next: nil)
        let second = BeatGrid.placeBeat(cycleStart: 16, cycleEnd: 32, placedCycle: [16, 32], next: 24)
        let newCycle = BeatGrid.placeBeat(cycleStart: 64, cycleEnd: 80, placedCycle: [16, 32], next: 32)
        let afterMove = BeatGrid.placeBeat(cycleStart: 64, cycleEnd: 80, placedCycle: [64, 80], next: 72)
        check(first == 16 && second == 24 && newCycle == 64 && afterMove == 72,
              "R SEQ PLACE: clips land at the cycle's start, then right after the last ones, and at a moved cycle's start, then on from there")
        check(BeatGrid.freePlaceBeat(16, length: 8, beatsPerBar: 4, taken: []) == 16
              && BeatGrid.freePlaceBeat(16, length: 8, beatsPerBar: 4, taken: [(16, 24), (24, 32)]) == 32
              && BeatGrid.freePlaceBeat(0, length: 8, beatsPerBar: 4, taken: [(0, 13), (40, 48)]) == 16
              && BeatGrid.freePlaceBeat(0, length: 8, beatsPerBar: 4, taken: [(8, 16)]) == 0,
              "R SEQ PLACE: PIANO ROLL clips never land on top of a lane's clips; they move on to the next free bar")
        let oldRegion = Region(kind: .midi, name: "KICK", startBeats: 8, lengthBeats: 16, looped: true, loopLengthBeats: 8)
        check(BeatGrid.patternRegion(in: [oldRegion], at: 8)?.id == oldRegion.id && BeatGrid.patternRegion(in: [oldRegion], at: 30) == nil,
              "R SEQ GRID: an old lane's steps are read from its region at the old pattern start")

        // The window's view, like Drum Machine Designer: 2 bars to start, 4 bars once stretched,
        // the keys filling the width; while 2 bars show, two fingers move to bars 3–4.
        let two = BeatViewport(available: BeatViewport.twoBarOpening, scroll: 0)
        check(two.visibleSteps == 0..<32 && two.barsShown == 2 && two.keyWidth == BeatViewport.openKeyWidth,
              "R SEQ GRID: the window's first size shows 2 bars (32 steps)")
        let wider = BeatViewport(available: BeatViewport.fourBarMinimum - 20, scroll: 0)
        check(wider.barsShown == 2 && wider.visibleSteps == 0..<32 && wider.keyWidth > two.keyWidth,
              "R SEQ GRID: stretching short of 4 bars must grow the 2 bars' keys")
        let four = BeatViewport(available: BeatViewport.fourBarMinimum, scroll: 0)
        let huge = BeatViewport(available: 5000, scroll: 0)
        check(four.barsShown == 4 && four.visibleSteps == 0..<64 && huge.visibleSteps == 0..<64 && abs(huge.keyWidth * 64 - 5000) < 0.01
              && huge.scrolled(by: -500).scroll == 0,
              "R SEQ GRID: stretched wide enough, all 4 bars must show with the keys filling the width (nothing to scroll)")
        let narrow = BeatViewport(available: 100, scroll: 0)
        check(narrow.keyWidth == BeatViewport.fourBarKeyWidth && narrow.barsShown == 2, "R SEQ GRID: keys never get smaller than the 4-bar size")
        let scrolled = two.scrolled(by: -16 * two.keyWidth)
        check(scrolled.visibleSteps == 16..<48 && two.scrolled(by: -10_000).visibleSteps == 32..<64 && two.scrolled(by: 500).scroll == 0,
              "R SEQ GRID: two fingers move the 2-bar view to bars 3–4 and stop at either end")
        check(two.step(at: two.keyWidth * 3 + 1) == 3 && four.step(at: four.keyWidth * 40 + 1) == 40 && two.step(at: -1) == nil,
              "R SEQ GRID: a touch finds its step at any key width")

        // The velocity lane.
        check(BeatGrid.velocity(fraction: 1) == 127 && BeatGrid.velocity(fraction: 0) == 1 && BeatGrid.velocity(fraction: 0.5) == 64
              && BeatGrid.velocity(fraction: 3) == 127, "R SEQ VELOCITY: the lane's height maps to velocity 1 … 127")
        let rolled = BeatGrid.withRepeats([note(2, vel: 100), note(5, vel: 90)], 2, repeats: 3, count: 32)
        let drawn = BeatGrid.withVelocities(rolled, [2: 40, 5: 127, 9: 80], count: 32)
        let drawnCells = BeatGrid.cells(drawn, count: 32)
        check(drawnCells[2].step.velocity == 40 && drawn.filter { $0.startBeats < 3 * step }.allSatisfy { $0.velocity == 40 }
              && drawnCells[5].step.velocity == 127 && !drawnCells[9].step.on && drawn.count == rolled.count,
              "R SEQ VELOCITY: drawing sets every note of a lit step (its repeats too) and never lights a step")
        let lits = [note(0), note(4), note(8), note(12)]
        let randomA = BeatGrid.randomVelocities(lits, count: 16, seed: 7), randomB = BeatGrid.randomVelocities(lits, count: 16, seed: 7)
        let range = BeatGrid.randomVelocityRange
        check(randomA == randomB && randomA.allSatisfy { range.contains($0.velocity) } && Set(randomA.map(\.velocity)).count > 1
              && lit(randomA, 16) == [0, 4, 8, 12] && randomA.map(\.startBeats) == lits.map(\.startBeats),
              "R SEQ VELOCITY: RANDOMIZE gives the lit steps new velocities in range and keeps the pattern")

        // A step lit while playing is not previewed (the playhead plays it).
        check(BeatGrid.previewsAddedNotes(playing: false) && !BeatGrid.previewsAddedNotes(playing: true),
              "R SEQ PREVIEW: a lit step or a note drawn in the piano roll must be heard when stopped and silent while playing")

        // Old projects: the length in bars becomes steps; swing that was written into the notes stays off.
        let old = #"{"bars":4,"swing":0.3,"swingOn":true,"humanize":0.5,"kitID":"k1","patternStartBeat":4}"#
        let new = try? JSONDecoder().decode(BeatSequencer.self, from: Data(old.utf8))
        check(new?.steps == 64 && new?.swingOn == false && new?.swing == 0.3 && new?.kitID == "k1" && new?.patternStartBeat == 4,
              "R SEQ GRID: an old sequencer opens with its length, kit and place (its swing is already in its notes)")
        var saved = BeatSequencer(steps: 16)
        saved.swingOn = true
        saved.patternName = "P"
        saved.nextPlaceBeat = 24
        saved.placedCycle = [16, 32]
        let round = (try? JSONEncoder().encode(saved)).flatMap { try? JSONDecoder().decode(BeatSequencer.self, from: $0) }
        check(round == saved, "R SEQ GRID: the sequencer's settings survive save and open")
        let lane = try? JSONDecoder().decode(BeatLane.self, from: Data(#"{"steps":[],"pad":0,"sound":"KICK 1"}"#.utf8))
        check(lane?.pad == .kick && lane?.sound == "KICK 1" && lane?.pattern == nil, "R SEQ GRID: an old lane keeps its kit pad and sound name")
        let kept = BeatLane(pad: .snare, sound: "S", pattern: [note(4)])
        let laneBack = (try? JSONEncoder().encode(kept)).flatMap { try? JSONDecoder().decode(BeatLane.self, from: $0) }
        check(laneBack == kept, "R SEQ GRID: a lane's pattern survives save and open")
        check(lane?.soundOff == nil && lane?.isOn == true && lane?.clipIDs == nil,
              "R SEQ HANDOFF: a lane from before the lamp of its own opens undecided (the song's migration decides)")

        // Steps and clips are separate things (2026-11-13).
        handOff(check, note: note)
    }

    /// R SEQ HANDOFF, the pure part: what a lane plays, which keys it shows, UPDATE.
    private static func handOff(_ check: (Bool, String) -> Void, note: (Double, Double, Int, Int) -> MidiNote) {
        let s = BeatSequencer(steps: 16)
        var clip = BeatGrid.clip(name: "KICK", notes: [note(0, 0.25, 48, 100)], settings: s, at: 16)
        let other = Region(kind: .midi, name: "PLAYED IN", startBeats: 40, lengthBeats: 4)
        var lane = BeatLane(pad: .kick, sound: "K", pattern: [note(0, 0.25, 48, 100), note(8, 0.25, 48, 90)], soundOff: true, clipIDs: [clip.id])
        let audition = Region(kind: .midi, name: "LOOP", startBeats: 0, lengthBeats: 64, looped: true, loopLengthBeats: 4)
        let regions = [clip, other]
        check(BeatGrid.lanePlays(regions: regions, lane: lane, windowOpen: false) { audition } == regions,
              "R SEQ HANDOFF: with the window closed a lane plays its clips as they are")
        check(BeatGrid.lanePlays(regions: regions, lane: lane, windowOpen: true) { audition } == regions,
              "R SEQ HANDOFF: a lane that is off plays its clips and not its steps")
        check(lane.keys(regions: regions) == .roll && !BeatGrid.heldQuiet(clip.id, lane: lane, windowOpen: true),
              "R SEQ HANDOFF: a lane that is off shows ROLL and its clip is not held quiet")
        lane.soundOff = false
        let on = BeatGrid.lanePlays(regions: regions, lane: lane, windowOpen: true) { audition }
        check(on.count == 3 && on[0].id == clip.id && on[0].muted && !on[1].muted && on[2] == audition,
              "R SEQ HANDOFF: a lane back on holds the clips it made quiet, keeps other clips and plays its steps")
        check(lane.keys(regions: regions) == .updateOrNew && BeatGrid.heldQuiet(clip.id, lane: lane, windowOpen: true)
              && !BeatGrid.heldQuiet(other.id, lane: lane, windowOpen: true) && !BeatGrid.heldQuiet(clip.id, lane: lane, windowOpen: false),
              "R SEQ HANDOFF: a lane back on with a clip out shows UPDATE and NEW; only its own clip is quiet, only while the window is open")
        check(lane.keys(regions: [other]) == .roll && lane.newestClip(in: [other]) == nil,
              "R SEQ HANDOFF: once its clips are deleted a lane shows ROLL again")
        let fresh = BeatLane(pad: nil, sound: "S", pattern: [], soundOff: false, clipIDs: [])
        check(BeatGrid.lanePlays(regions: [], lane: fresh, windowOpen: true) { audition } == [audition],
              "R SEQ HANDOFF: a new lane plays its steps while the window is open")

        // UPDATE: same clip, same place; the steps and swing now; never into the next clip.
        var long = BeatSequencer(steps: 64)
        long.swingOn = true
        let up = BeatGrid.updated(clip, notes: lane.pattern ?? [], settings: long, nextStart: 24)
        check(up.id == clip.id && up.startBeats == 16 && up.notes.count == 2 && up.lengthBeats == 8 && up.swing == long.activeSwing,
              "R SEQ HANDOFF: UPDATE rewrites the clip in place from the steps and stops at the next clip")
        check(BeatGrid.updated(clip, notes: lane.pattern ?? [], settings: long, nextStart: nil).lengthBeats == 16,
              "R SEQ HANDOFF: UPDATE makes the clip the pattern's length")
        clip.looped = true
        clip.lengthBeats = 32
        clip.loopLengthBeats = 4
        let looped = BeatGrid.updated(clip, notes: lane.pattern ?? [], settings: long, nextStart: nil)
        check(looped.lengthBeats == 32 && looped.loopLengthBeats == 16, "R SEQ HANDOFF: UPDATE keeps a looped clip's length and loops the new pattern")

        let saved = (try? JSONEncoder().encode(lane)).flatMap { try? JSONDecoder().decode(BeatLane.self, from: $0) }
        check(saved == lane, "R SEQ HANDOFF: the lamp and the lane's clips survive save and open")
    }
}
