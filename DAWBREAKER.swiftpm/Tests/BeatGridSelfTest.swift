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
        // R SEQ KIT LANES: after a kit loads the lanes are exactly its sounds; nothing else stays.
        let fivePads: Set<DrumPad> = [.kick, .snare, .hat, .openHat, .bass808]
        check(BeatGrid.laneStaysForKit(BeatLane(pad: .kick), kitPads: fivePads),
              "R SEQ KIT LANES: a lane the kit has a sound for stays")
        check(!BeatGrid.laneStaysForKit(BeatLane(pad: .tomLow), kitPads: fivePads),
              "R SEQ KIT LANES: a lane the new kit has no sound for leaves (no empty lanes)")
        check(!BeatGrid.laneStaysForKit(BeatLane(pad: nil), kitPads: fivePads),
              "R SEQ KIT LANES: a lane of another sound leaves too: you add extra lanes yourself")
        check(!BeatGrid.laneStaysForKit(nil, kitPads: fivePads), "R SEQ KIT LANES: a lane with no lane data leaves")
        // R SEQ 808 KEY: the 808 lane starts on the project key's root in octave 3.
        check(BeatGrid.bassHome(keyRoot: 5) == 53 && BeatGrid.bassHome(keyRoot: 0) == 48 && BeatGrid.bassHome(keyRoot: 11) == 59
              && BeatGrid.bassHome(keyRoot: 14) == 50, "R SEQ 808 KEY: F → F3 (53), C → C3, B → B3, any root folds into octave 3")
        let all = DrumPad.allCases.map { BeatLane(pad: $0) }
        check(all.filter { BeatGrid.laneStaysForKit($0, kitPads: fivePads) }.count == 5,
              "R SEQ KIT LANES: 12 lanes then a 5-sound kit leaves 5 lanes")
        // R SEQ PATTERN LANES: a pattern gets lanes only for the kit sounds it plays.
        let kickKey = DrumPad.kick.laneKey ?? ""
        let hatKey = DrumPad.hat.laneKey ?? ""
        let tomKey = DrumPad.tomLow.laneKey ?? ""
        let snareKey = DrumPad.snare.laneKey ?? ""
        let pat = DrumPattern(style: "T", name: "T", bpm: 90, swing: 50,
                              lanes: [kickKey: "x...x...", hatKey: "xxxxxxxx", tomKey: "..x.....", snareKey: "........"])
        check(BeatGrid.patternPads(pat) == [.kick, .hat, .tomLow], "R SEQ PATTERN LANES: a part of rests plays nothing")
        check(BeatGrid.lanePads(kitPads: fivePads, patternPads: BeatGrid.patternPads(pat)) == [.kick, .hat],
              "R SEQ PATTERN LANES: a part the kit has no sound for adds no lane")
        check(BeatGrid.lanePads(kitPads: fivePads, patternPads: nil) == fivePads, "R SEQ PATTERN LANES: no pattern: every kit sound")
        check(!BeatGrid.laneStaysForKit(BeatLane(pad: .snare), kitPads: fivePads, patternPads: [.kick, .hat]),
              "R SEQ PATTERN LANES: a kit sound the pattern doesn't play has no lane")
        check(BeatGrid.laneStaysForKit(BeatLane(pad: .snare), kitPads: fivePads, patternPads: [.kick, .hat], hasSteps: true),
              "R SEQ PATTERN LANES: a lane with steps of its own stays")
        check(!BeatGrid.laneStaysForKit(BeatLane(pad: .tomLow), kitPads: fivePads, patternPads: [.tomLow], hasSteps: true),
              "R SEQ PATTERN LANES: a sound the kit doesn't have never stays")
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
        for height: CGFloat in [15, 26, 36, 78] {
            for count in 1...BeatGrid.maxRepeats {
                let layout = BeatGrid.repeatSlices(height: height, count: count)
                check(layout.gap > 0 && layout.height > 0 && abs(layout.height * CGFloat(count) + layout.gap * CGFloat(count - 1) - height) < 1e-6,
                      "R SEQ LIVE VIEW: all \(count) repeat divisions fit the \(height)-point cell without disappearing")
            }
        }

        // Fill, trim, copy, grow.
        let fill = BeatGrid.filled([], every: 4, count: 16, velocity: 100, pitch: 24)
        check(lit(fill, 16) == [0, 4, 8, 12], "R SEQ GRID: Fill Every 4 Steps lights steps 1, 5, 9, 13")
        check(lit(BeatGrid.trimmed([note(2), note(20)], count: 16), 64) == [2], "R SEQ GRID: a shorter length drops the steps past its end")
        let copied = BeatGrid.copiedForward([note(1), note(17)], patternSteps: 32)
        check(lit(copied, 64) == [1, 17, 33, 49], "R SEQ GRID: COPY plays bars 1–2 again in bars 3–4")
        check(lit(BeatGrid.copiedForward([note(5)], patternSteps: 16), 64) == [5, 21, 37, 53], "R SEQ GRID: COPY on one bar fills bars 2–4")
        check(BeatGrid.stepsToFit(step: 20, current: 16) == 32 && BeatGrid.stepsToFit(step: 40, current: 32) == 64
              && BeatGrid.stepsToFit(step: 3, current: 32) == 32, "R SEQ GRID: lighting a step past the end grows the pattern 16 → 32 → 64")
        check(BeatSequencer.grownSteps(20) == 32 && BeatSequencer.grownSteps(64) == 64 && BeatSequencer.grownSteps(1) == 16
              && BeatSequencer().steps == 32, "R SEQ GRID: growing past the end lands on 16, 32 or 64 steps; a new sequencer is 2 bars")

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
        // The printed clip, not the window's old zoom or the last lit note, determines the fit.
        var complete = true
        for rate in StepRate.all {
            for count in [1, 12, 16, 24, 32, 48, 64] {
                var pattern = BeatSequencer(steps: count)
                pattern.rate = rate
                let printed = BeatGrid.clip(name: "PATTERN", notes: [note(0)], settings: pattern, at: 21)
                for gridWidth in [180.0, 320, 640, 960, 1200] {
                    guard let fit = SequencerRollFit.viewport(start: printed.startBeats, length: printed.lengthBeats,
                        gridWidth: gridWidth, rightInset: 14, maxPointsPerBeat: 2400) else {
                        complete = false; continue
                    }
                    let tail = (printed.endBeats - fit.scrollBeats) * fit.pointsPerBeat
                    complete = complete && fit.scrollBeats == 21
                        && abs(printed.lengthBeats - Double(count) * rate.beats) < 1e-9
                        && tail <= gridWidth - 14 + 1e-8 && fit.pointsPerBeat > 0 && fit.pointsPerBeat <= 2400
                        && (fit.pointsPerBeat == 2400 || abs(tail - (gridWidth - 14)) < 1e-8)
                }
            }
        }
        check(complete, "R SEQ ROLL FIT: every supported rate and common/odd pattern length fits across five widths, including silent tails")
        var longPattern = BeatSequencer(steps: 64)
        longPattern.halfTime = true
        let longClip = BeatGrid.clip(name: "HALF TIME", notes: [note(0), note(63)], settings: longPattern, at: 28)
        let fit = SequencerRollFit.viewport(start: longClip.startBeats, length: longClip.lengthBeats,
                                    gridWidth: 640, rightInset: 14, maxPointsPerBeat: 2400)
        check(longClip.lengthBeats == 32 && longClip.notes.count == 2 && longClip.notes.last?.startBeats == 31.5
              && fit?.scrollBeats == 28 && fit?.pointsPerBeat == 626.0 / 32.0,
              "R SEQ ROLL FIT: 64-step Half Time print retains the last-step note and all 8 bars")
        check(SequencerRollFit.viewport(start: 0, length: 8, gridWidth: 14, rightInset: 14, maxPointsPerBeat: 2400) == nil
              && SequencerRollFit.viewport(start: 0, length: 0, gridWidth: 640, rightInset: 14, maxPointsPerBeat: 2400) == nil
              && SequencerRollFit.viewport(start: .nan, length: 8, gridWidth: 640, rightInset: 14, maxPointsPerBeat: 2400) == nil,
              "R SEQ ROLL FIT: invalid geometry cannot consume a pending fit")
        check(SequencerRollFit.manualZoom(0.5, factor: 1.25, minimum: 2, maximum: 2400) == 0.625
              && SequencerRollFit.manualZoom(0.625, factor: 0.8, minimum: 0.5, maximum: 2400) == 0.5
              && SequencerRollFit.manualZoom(0.5, factor: 0.8, minimum: 2, maximum: 2400) == 0.5
              && SequencerRollFit.manualZoom(2, factor: 0.8, minimum: 2, maximum: 2400) == 2
              && SequencerRollFit.manualZoom(48, factor: 1.25, minimum: 2, maximum: 2400) == 60,
              "R SEQ ROLL FIT: manual zoom steps smoothly from an exceptionally wide fit, normal zoom unchanged")
        func placed(_ start: Double, _ clips: [(Double, Double)]) -> Double {
            BeatGrid.lanePlaceBeat(cycleStart: start, length: 8, beatsPerBar: 4,
                                   laneClips: clips.map { Region(kind: .midi, name: "C", startBeats: $0.0, lengthBeats: $0.1) })
        }
        check(placed(16, []) == 16 && placed(16, [(16, 8)]) == 24 && placed(16, [(16, 8), (24, 8)]) == 32 && placed(64, [(16, 8), (24, 8)]) == 64,
              "R SEQ PLACE: a lane's clip lands at the cycle's first bar, or after that lane's own clips there")
        check(placed(16, [(0, 8), (40, 8)]) == 16,
              "R SEQ PLACE: a lane's clips elsewhere in the song never move its new clip off the cycle's first bar")
        let audioThere = Region(kind: .audio, name: "A", startBeats: 16, lengthBeats: 8)
        check(BeatGrid.lanePlaceBeat(cycleStart: 16, length: 8, beatsPerBar: 4, laneClips: [audioThere]) == 16,
              "R SEQ PLACE: only the lane's MIDI clips count")
        check(BeatGrid.freePlaceBeat(16, length: 8, beatsPerBar: 4, taken: []) == 16
              && BeatGrid.freePlaceBeat(16, length: 8, beatsPerBar: 4, taken: [(16, 24), (24, 32)]) == 32
              && BeatGrid.freePlaceBeat(0, length: 8, beatsPerBar: 4, taken: [(0, 13), (40, 48)]) == 16
              && BeatGrid.freePlaceBeat(0, length: 8, beatsPerBar: 4, taken: [(8, 16)]) == 0,
              "R SEQ PLACE: PIANO ROLL clips never land on top of a lane's clips; they move on to the next free bar")
        // R SEQ RECORD: Cycle remains exact, no Cycle uses the current bar; one shared
        // destination clears overlaps from all participating lanes.
        let cycleRecord = BeatGrid.recordSpan(cycleOn: true, cycleStart: 16.5, cycleEnd: 23,
                                             playhead: 40, patternLength: 8, beatsPerBar: 4, limit: 128)
        check(cycleRecord == BeatGrid.RecordSpan(start: 16.5, end: 23),
              "R SEQ RECORD: active cycle locators must supply the full exact range")
        let offCycle = BeatGrid.recordSpan(cycleOn: false, cycleStart: 0, cycleEnd: 16, playhead: 22.75,
                                          patternLength: 8, beatsPerBar: 4, limit: 128)
        check(offCycle == BeatGrid.RecordSpan(start: 20, end: 28),
              "R SEQ RECORD: disabled cycle must use the bar containing the playhead")
        check(BeatGrid.recordSpan(cycleOn: false, cycleStart: 0, cycleEnd: 4, playhead: 9.5,
                                  patternLength: 3, beatsPerBar: 3, limit: 128) == BeatGrid.RecordSpan(start: 9, end: 12),
              "R SEQ RECORD: bar alignment must follow the project's meter")
        check(BeatGrid.recordSpan(cycleOn: true, cycleStart: 12, cycleEnd: 12, playhead: 0,
                                  patternLength: 4, beatsPerBar: 4, limit: 128) == nil
              && BeatGrid.recordSpan(cycleOn: false, cycleStart: 0, cycleEnd: 4, playhead: .nan,
                                     patternLength: 4, beatsPerBar: 4, limit: 128) == nil
              && BeatGrid.recordSpan(cycleOn: false, cycleStart: 0, cycleEnd: 4, playhead: 124,
                                     patternLength: 8, beatsPerBar: 4, limit: 128) == nil,
              "R SEQ RECORD: invalid or out-of-bounds spans cannot make clips")
        let requested = BeatGrid.RecordSpan(start: 8, end: 16)
        check(!requested.overlaps(start: 0, end: 8) && !requested.overlaps(start: 16, end: 20)
              && requested.overlaps(start: 7, end: 8.001) && requested.overlaps(start: 15.999, end: 20),
              "R SEQ RECORD: touching endpoints are free and actual overlaps are not")
        check(BeatGrid.nextRecordSpan(requested, beatsPerBar: 4, limit: 128,
                                      taken: [(0, 12), (16, 21), (60, 80)]) == BeatGrid.RecordSpan(start: 24, end: 32),
              "R SEQ RECORD: Next Free must move the entire take past occupied ranges on every lane")
        check(BeatGrid.nextRecordSpan(requested, beatsPerBar: 4, limit: 128,
                                      taken: [(8, 12.00001)]) == BeatGrid.RecordSpan(start: 16, end: 24),
              "R SEQ RECORD: a near-grid endpoint may never be rounded to an overlap")
        check(BeatGrid.nextRecordSpan(requested, beatsPerBar: 4, limit: 16,
                                      taken: [(8, 12)]) == nil,
              "R SEQ RECORD: a full timeline must have no Next Free result")

        // R SEQ HALF TIME: the pattern plays at half speed (each step an 1/8, twice the bars, same
        // tempo); the steps never change; the loop, the ruler and the clips follow; SWING moves off 1/8s.
        var half = settings
        half.halfTime = true
        let slow = BeatGrid.auditionRegion(id: laneID, name: "KICK", notes: [note(0), note(5), note(40)], settings: half, start: 0, end: 64)
        check(half.patternLengthBeats == 16 && slow.loopLengthBeats == 16 && slow.notes.map(\.startBeats) == [0, 2.5]
              && slow.notes.allSatisfy { abs($0.lengthBeats - 2 * step) < 1e-9 } && slow.swing == half.swing && slow.swingStep == 0.5,
              "R SEQ HALF TIME: the loop is twice as long, each step plays twice as long and twice as late, swing on the 1/8")
        check(BeatGrid.position(songBeat: 9, start: 0, end: 64, steps: 32, stepBeats: half.playedStepBeats) == 18
              && BeatGrid.position(songBeat: 17, start: 0, end: 64, steps: 32, stepBeats: half.playedStepBeats) == 2,
              "R SEQ HALF TIME: the ruler moves at half speed and loops after twice the bars")
        // R SEQ HOP: a lit step hops when the playhead plays it, in time with the sound.
        check(BeatHop.lift(-0.01) == 0 && BeatHop.lift(0) == 0 && abs(BeatHop.lift(BeatHop.duration * BeatHop.rise) - 1) < 1e-9
              && BeatHop.lift(BeatHop.duration) == 0 && BeatHop.lift(0.04) > 0.5 && BeatHop.lift(0.2) < 0.4,
              "R SEQ HOP: a hop rises fast, settles back, and is over in \(BeatHop.duration) s")
        let litAll: (Int) -> Bool = { _ in true }
        let at120 = BeatHop.hops(at: 4.5, sinceStart: 100, steps: 16, stepBeats: step, swing: 0, tempo: 120, lit: litAll)
        check(at120.map(\.step) == [4, 3] && abs(at120[0].ago - 0.0625) < 1e-9 && abs(at120[1].ago - 0.1875) < 1e-9,
              "R SEQ HOP: at 120 BPM the step just played and the one before hop, each its own time ago")
        check(BeatHop.hops(at: 4.5, sinceStart: 100, steps: 16, stepBeats: step, swing: 0, tempo: 120, lit: { $0 == 3 }).map(\.step) == [3],
              "R SEQ HOP: only lit steps hop")
        check(BeatHop.hops(at: 0.2, sinceStart: 100, steps: 16, stepBeats: step, swing: 0, tempo: 120, lit: litAll).map(\.step) == [0, 15],
              "R SEQ HOP: the pattern's last step still finishes its hop after the loop comes round")
        check(BeatHop.hops(at: 0.2, sinceStart: 0.05, steps: 16, stepBeats: step, swing: 0, tempo: 120, lit: litAll).map(\.step) == [0],
              "R SEQ HOP: a step from before play started never hops")
        let swungHop = BeatHop.hops(at: 1.2, sinceStart: 100, steps: 16, stepBeats: step, swing: 0.5, tempo: 120, lit: { $0 == 1 })
        check(swungHop.isEmpty && BeatHop.hops(at: 1.6, sinceStart: 100, steps: 16, stepBeats: step, swing: 0.5, tempo: 120, lit: { $0 == 1 }).map(\.step) == [1],
              "R SEQ HOP: a swung step hops when it sounds, late, not on the grid")
        check(BeatHop.hops(at: 9, sinceStart: 100, steps: 16, stepBeats: step, swing: 0, tempo: 400, lit: litAll).count == 7
              && BeatHop.hops(at: 9, sinceStart: 100, steps: 16, stepBeats: step, swing: 0, tempo: 400, lit: litAll).allSatisfy { $0.ago < BeatHop.duration },
              "R SEQ HOP: at fast tempos only the hops still in the air are drawn")
        // Real scheduled onsets: repeats, swing phase, muted and chance-ineligible notes.
        let hopNotes = BeatGrid.withRepeats([note(1)], 1, repeats: 2, count: 16)
        let starts = BeatHop.Starts(notes: hopNotes, count: 16)
        check(starts.byStep[1] == [0, 0.5], "R SEQ JUMP: repeat notes keep their true within-step onsets")
        let nextHit = BeatHop.scheduled(at: 0.40, steps: 16, stepBeats: step, swing: 0, tempo: 120, starts: starts)
        check(nextHit.map(\.step) == [1] && nextHit.allSatisfy { $0.ago < BeatHop.duration },
              "R SEQ JUMP: each repeat belongs to the same jumping note")
        let shifted = BeatHop.Starts(notes: [note(0)], count: 16)
        check(BeatHop.scheduled(at: 0.05, steps: 16, stepBeats: step, swing: 0.5, tempo: 120,
                                spanStart: step, starts: shifted).isEmpty &&
              !BeatHop.scheduled(at: 0.15, steps: 16, stepBeats: step, swing: 0.5, tempo: 120,
                                 spanStart: step, starts: shifted).isEmpty,
              "R SEQ JUMP: a cycle starting on an off-step uses the engine's absolute swing phase")
        var never = note(0); never.chance = 0
        var uncertain = note(1); uncertain.chance = 0.5
        var muted = note(2); muted.muted = true
        let silence = BeatHop.Starts(notes: [never, uncertain, muted], count: 16)
        check(silence.byStep.allSatisfy { $0.isEmpty },
              "R SEQ JUMP: no false confirmed hits from silent, muted or stochastic notes")
        check(BeatHop.scheduled(at: 2.5, steps: 16, stepBeats: step, swing: 0, tempo: 120, starts: shifted).isEmpty,
              "R SEQ JUMP: no perpetual hop while the rest of a sparse lane is playing")
        let slowClip = BeatGrid.clip(name: "KICK", notes: [note(0), note(12)], settings: half, at: 16)
        check(slowClip.lengthBeats == 16 && slowClip.notes.map(\.startBeats) == [0, 6] && slowClip.swingStep == 0.5,
              "R SEQ HALF TIME: PIANO ROLL makes the clip as it plays: twice the bars, notes on 1/8s")
        let backUp = BeatGrid.updated(slowClip, notes: [note(4)], settings: settings, nextStart: nil)
        check(backUp.lengthBeats == 8 && backUp.notes.map(\.startBeats) == [1] && backUp.swingStep == step,
              "R SEQ HALF TIME: UPDATE with half time off puts the clip back to full speed")
        let w8 = { (b: Double) in GrooveSwing.warp(b, amount: 0.5, step: 0.5) }
        check(w8(0) == 0 && abs(w8(0.5) - 0.75) < 1e-9 && abs(w8(1) - 1) < 1e-9,
              "R SEQ HALF TIME: SWING plays every off 1/8 late, the beats stay put")
        if let data = try? JSONEncoder().encode(half), let back = try? JSONDecoder().decode(BeatSequencer.self, from: data),
           let plain = try? JSONEncoder().encode(settings), let plainBack = try? JSONDecoder().decode(BeatSequencer.self, from: plain),
           let old = try? JSONDecoder().decode(BeatSequencer.self, from: Data(#"{"steps":32}"#.utf8)) {
            check(back.halfTime && !plainBack.halfTime && !old.halfTime, "R SEQ HALF TIME: saved with the song (older songs open at full speed)")
            var offSeq = settings
            offSeq.stepsOff = true
            let offBack = (try? JSONEncoder().encode(offSeq)).flatMap { try? JSONDecoder().decode(BeatSequencer.self, from: $0) }
            check(offBack?.stepsOff == true && !plainBack.stepsOff && !old.stepsOff,
                  "R SEQ POWER: OFF saved with the song (older songs open with the sequencer on)")
        } else {
            check(false, "R SEQ HALF TIME: saved with the song (older songs open at full speed)")
        }
        let oldRegion = Region(kind: .midi, name: "KICK", startBeats: 8, lengthBeats: 16, looped: true, loopLengthBeats: 8)
        check(BeatGrid.patternRegion(in: [oldRegion], at: 8)?.id == oldRegion.id && BeatGrid.patternRegion(in: [oldRegion], at: 30) == nil,
              "R SEQ GRID: an old lane's steps are read from its region at the old pattern start")

        // The window's view: 2 bars to start, 4 bars once stretched,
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
        let litNotes = [note(0), note(4), note(8), note(12)]
        let randomA = BeatGrid.randomVelocities(litNotes, count: 16, seed: 7), randomB = BeatGrid.randomVelocities(litNotes, count: 16, seed: 7)
        let range = BeatGrid.randomVelocityRange
        check(randomA == randomB && randomA.allSatisfy { range.contains($0.velocity) } && Set(randomA.map(\.velocity)).count > 1
              && lit(randomA, 16) == [0, 4, 8, 12] && randomA.map(\.startBeats) == litNotes.map(\.startBeats),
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

    /// R SEQ PRIORITY, the pure part (Model/PlaybackModes.swift): one source per lane track in Song
    /// Mode, only the steps in Pattern Mode, the lamp's four looks, a new clip hands back.
    private static func priority(_ check: (Bool, String) -> Void, lane overriding: BeatLane, clip: Region, other: Region, audition: Region) {
        let regions = [clip, other]
        var off = overriding
        off.soundOff = true
        var bypassed = overriding
        bypassed.overrides = false
        // Song Mode: the four sources.
        check(BeatGrid.laneSource(overriding, hasClips: true, mode: .song) == .override
              && BeatGrid.laneSource(bypassed, hasClips: true, mode: .song) == .arrangement
              && BeatGrid.laneSource(off, hasClips: true, mode: .song) == .arrangement
              && BeatGrid.laneSource(bypassed, hasClips: false, mode: .song) == .pattern
              && BeatGrid.laneSource(off, hasClips: false, mode: .song) == .off,
              "R SEQ PRIORITY: Song Mode, a track with clips plays them unless its lit lane overrides; without clips the lamp decides")
        check(BeatGrid.laneSource(nil, hasClips: true, mode: .song) == .arrangement && BeatGrid.laneSource(BeatLane(), hasClips: false, mode: .song) == .pattern,
              "R SEQ PRIORITY: an undecided lane (old song) never overrides the arrangement")
        // No double triggering: never a playing clip and the steps together, in any state.
        for lane in [overriding, bypassed, off] {
            for mode in PlaybackMode.allCases {
                let played = BeatGrid.lanePlays(regions: regions, lane: lane, mode: mode) { audition }
                let steps = played.contains(audition)
                let clips = played.contains { $0.id != audition.id && !$0.muted }
                if steps && clips { check(false, "R SEQ PRIORITY: \(mode) plays a lane's steps and its clips together") }
            }
        }
        // ON / OFF (BeatSequencer.stepsOff): off, no lane plays its steps; Song Mode, its clips play.
        for lane in [overriding, bypassed, off] {
            let still = BeatGrid.playingLane(lane, sequencerOn: false)
            let song = BeatGrid.lanePlays(regions: regions, lane: still, mode: .song) { audition }
            let pattern = BeatGrid.lanePlays(regions: regions, lane: still, mode: .pattern) { audition }
            check(song == regions && !pattern.contains(audition) && BeatGrid.lanePlays(regions: [], lane: still, mode: .song) { audition }.isEmpty
                  && BeatGrid.playingLane(lane, sequencerOn: true) == lane,
                  "R SEQ POWER: a sequencer turned off plays no steps (Song Mode: the lane's clips play)")
        }
        // Pattern Mode: the lamp alone; every clip quiet.
        let pat = BeatGrid.lanePlays(regions: regions, lane: bypassed, mode: .pattern) { audition }
        check(pat.count == 3 && pat[0].muted && pat[1].muted && pat[2] == audition
              && BeatGrid.lanePlays(regions: regions, lane: off, mode: .pattern) { audition }.allSatisfy { $0.muted },
              "R SEQ PRIORITY: Pattern Mode plays every lit lane's steps (bypassed or not) and holds every clip quiet")
        check(BeatGrid.heldQuiet(clip.id, lane: bypassed, regions: regions, mode: .pattern) && bypassed.keys(regions: regions, mode: .pattern) == .updateOrNew,
              "R SEQ PRIORITY: Pattern Mode draws the lane's clips dimmed and offers UPDATE / NEW")
        check(BeatGrid.lanePlaysSteps(overriding, regions: regions, mode: .song) && !BeatGrid.lanePlaysSteps(bypassed, regions: regions, mode: .song)
              && BeatGrid.lanePlaysSteps(bypassed, regions: regions, mode: .pattern),
              "R SEQ PRIORITY: the toolbar's PIANO ROLL takes the lanes whose steps play")
        check(BeatGrid.quieted(regions).allSatisfy(\.muted) && BeatGrid.quieted([Region(kind: .audio, name: "A", startBeats: 0, lengthBeats: 4)]).allSatisfy { !$0.muted },
              "R SEQ PRIORITY: holding clips quiet touches MIDI clips only (audio fades through the region gate)")
        // A new clip on an overriding lane's track hands it back; edits to its old clips don't.
        let a = UUID(), b = UUID(), c = UUID(), lane2 = UUID()
        check(BeatGrid.lanesGainingClips(before: [a: [b], lane2: []], after: [a: [b, c], lane2: []]) == [a]
              && BeatGrid.lanesGainingClips(before: [a: [b, c]], after: [a: [b]]).isEmpty
              && BeatGrid.lanesGainingClips(before: [a: [b]], after: [a: [b]]).isEmpty,
              "R SEQ PRIORITY: a clip dropped on an overriding lane's track gives the track back to the arrangement")
        // Saved with the song: the override and the mode.
        let back = (try? JSONEncoder().encode(overriding)).flatMap { try? JSONDecoder().decode(BeatLane.self, from: $0) }
        let mode = (try? JSONEncoder().encode([PlaybackMode.pattern])).flatMap { try? JSONDecoder().decode([PlaybackMode].self, from: $0) }
        check(back?.overrides == true && mode == [.pattern], "R SEQ PRIORITY: the lane's override and the playback mode survive save and open")
        check(LaneSource.arrangement.reason != nil && LaneSource.override.reason != nil && LaneSource.pattern.reason == nil,
              "R SEQ PRIORITY: a bypassed lane says why in its name bar")
    }

    /// R SEQ HANDOFF, the pure part: what a lane plays, which keys it shows, UPDATE.
    private static func handOff(_ check: (Bool, String) -> Void, note: (Double, Double, Int, Int) -> MidiNote) {
        let s = BeatSequencer(steps: 16)
        var clip = BeatGrid.clip(name: "KICK", notes: [note(0, 0.25, 48, 100)], settings: s, at: 16)
        let other = Region(kind: .midi, name: "PLAYED IN", startBeats: 40, lengthBeats: 4)
        var lane = BeatLane(pad: .kick, sound: "K", pattern: [note(0, 0.25, 48, 100), note(8, 0.25, 48, 90)], soundOff: false, clipIDs: [clip.id],
                            overrides: false)
        let audition = Region(kind: .midi, name: "LOOP", startBeats: 0, lengthBeats: 64, looped: true, loopLengthBeats: 4)
        let regions = [clip, other]
        check(BeatGrid.lanePlays(regions: regions, lane: lane) { audition } == regions
              && BeatGrid.laneSource(lane, hasClips: true, mode: .song) == .arrangement,
              "R SEQ HANDOFF: a lane whose track has clips gives it to the arrangement: its clips play, not its steps")
        check(lane.keys(regions: regions) == .roll && !BeatGrid.heldQuiet(clip.id, lane: lane, regions: regions),
              "R SEQ HANDOFF: a bypassed lane shows ROLL and its clip is not held quiet")
        lane.overrides = true
        let on = BeatGrid.lanePlays(regions: regions, lane: lane) { audition }
        check(on.count == 3 && on[0].id == clip.id && on[0].muted && on[1].muted && on[2] == audition,
              "R SEQ PRIORITY: a lane playing over the arrangement holds EVERY clip on its track quiet and plays its steps (never both)")
        check(lane.keys(regions: regions) == .updateOrNew && BeatGrid.heldQuiet(clip.id, lane: lane, regions: regions)
              && BeatGrid.heldQuiet(other.id, lane: lane, regions: regions),
              "R SEQ HANDOFF: a lane playing over its clip shows UPDATE and NEW; every clip on its track is quiet")
        check(lane.keys(regions: [other]) == .roll && lane.newestClip(in: [other]) == nil && lane.keys(regions: []) == .roll,
              "R SEQ HANDOFF: once its own clips are deleted a lane shows ROLL again")
        let fresh = BeatLane(pad: nil, sound: "S", pattern: [], soundOff: false, clipIDs: [], overrides: false)
        check(BeatGrid.lanePlays(regions: [], lane: fresh) { audition } == [audition],
              "R SEQ HANDOFF: a lane that is on plays its steps, window open or closed")
        priority(check, lane: lane, clip: clip, other: other, audition: audition)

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
