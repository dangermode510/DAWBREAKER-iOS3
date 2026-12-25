// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: Step Sequencer rows, edit modes and playback (Model/StepSequencerRows.swift)
//
// R SEQ MODES (every edit mode reads back what it wrote), R SEQ RATES, R SEQ DIRECTIONS (all
// seven), R SEQ SKIP (shortens the cycle; an unlit step doesn't), R SEQ LOOP, R SEQ POLYMETER,
// R SEQ CONDITIONS, R SEQ TIE, R SEQ REPEATS (1–16, ramp, timing), R SEQ PITCH (octave, key
// follow, scale quantize, chord degrees, drums untouched), R SEQ LEGATO, R SEQ SWING 8THS,
// R SEQ CHANNEL, R SEQ ROTATE, R SEQ EXPAND, R SEQ CLIPBOARD, R SEQ RANDOM, R SEQ AUTOMATION,
// R SEQ CONVERT (MIDI → pattern), R SEQ LIVE REC, R SEQ SAVE (round trip), R SEQ LENGTHS.
// Foundation only: tools/beatseq/check.sh runs it on Linux.

enum StepSequencerRowsSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        let step = BeatSequencer.stepBeats
        func note(_ i: Double, pitch: Int = 48, vel: Int = 100, len: Double = 0.25) -> MidiNote {
            MidiNote(pitch: pitch, startBeats: i * step, lengthBeats: len, velocity: vel)
        }
        let plain = StepPatternSettings(steps: 16, rate: .sixteenth, direction: .forward, swing: 0, swingStep: 0.25, transpose: 0,
                                        noTranspose: false, legato: false, channel: 1, scaleQuantize: false, keyShift: 0)
        let none = BeatRowSettings()
        func stepsPlayed(_ row: BeatRowSettings = BeatRowSettings(), meta: [Int: BeatStepMeta] = [:], pattern: StepPatternSettings = plain,
                         rowSteps: Int = 8, length: Double = 4, seed: UInt64 = 7) -> [Int] {
            StepRender.ticks(rowSteps: rowSteps, row: row, meta: meta, pattern: pattern, length: length, seed: seed).map(\.step)
        }

        // R SEQ LENGTHS: any 1…64 steps; lighting past the end still grows 16 → 32 → 64.
        check(BeatSequencer.fitSteps(12) == 12 && BeatSequencer.fitSteps(0) == 1 && BeatSequencer.fitSteps(99) == 64
              && BeatSequencer.grownSteps(20) == 32 && BeatGrid.stepsToFit(step: 20, current: 12) == 32,
              "R SEQ LENGTHS: any length 1–64; growing past the end still goes 16 → 32 → 64")
        check(BeatSequencer.lengthFamilies.map(\.title) == ["3", "4", "5", "7"]
              && BeatSequencer.lengthFamilies.allSatisfy { f in f.steps.allSatisfy { $0 % Int(f.title)! == 0 && $0 <= 64 } },
              "R SEQ LENGTHS: the length menu lists the 3-, 4-, 5- and 7-step families")

        // R SEQ RATES: every straight, dotted and triplet value 1/1 … 1/64.
        check(StepRate.all.count == 21 && StepRate(division: 16).beats == 0.25 && StepRate(division: 8, feel: .dotted).beats == 0.75
              && abs(StepRate(division: 8, feel: .triplet).beats - 1.0 / 3) < 1e-12 && StepRate(division: 1).beats == 4
              && StepRate(division: 64).beats == 1.0 / 16, "R SEQ RATES: 1/1 … 1/64, straight, dotted and triplet")
        var eighths = plain; eighths.rate = .eighth
        check(StepRender.ticks(rowSteps: 4, row: none, meta: [:], pattern: eighths, length: 2, seed: 1).map(\.beat) == [0, 0.5, 1, 1.5],
              "R SEQ RATES: a 1/8 pattern plays a step every half beat")
        var rowRate = BeatRowSettings(); rowRate.rate = StepRate(division: 16, feel: .triplet)
        check(StepRender.ticks(rowSteps: 4, row: rowRate, meta: [:], pattern: plain, length: 1, seed: 1).count == 6
              && StepRender.ticks(rowSteps: 4, row: none, meta: [:], pattern: plain, length: 1, seed: 1).count == 4,
              "R SEQ RATES: a row's own rate changes that row only (6 triplet steps vs 4 in a beat)")
        var stepRate: [Int: BeatStepMeta] = [:]; stepRate[1] = BeatStepMeta(rate: .eighth)
        check(StepRender.ticks(rowSteps: 4, row: none, meta: stepRate, pattern: plain, length: 1.25, seed: 1).map(\.beat) == [0, 0.25, 0.75, 1],
              "R SEQ RATES: a step's own rate lengthens that step alone")

        // R SEQ DIRECTIONS: all seven.
        func dir(_ d: StepDirection, length: Double = 4) -> [Int] { var r = BeatRowSettings(); r.direction = d; r.length = 4; return stepsPlayed(r, length: length) }
        check(dir(.forward, length: 2) == [0, 1, 2, 3, 0, 1, 2, 3], "R SEQ DIRECTIONS: forward")
        check(dir(.backward, length: 2) == [3, 2, 1, 0, 3, 2, 1, 0], "R SEQ DIRECTIONS: backward")
        check(dir(.pingPong, length: 2) == [0, 1, 2, 3, 3, 2, 1, 0], "R SEQ DIRECTIONS: ping-pong plays each end twice")
        check(dir(.pendulum, length: 3) == [0, 1, 2, 3, 2, 1, 0, 1, 2, 3, 2, 1], "R SEQ DIRECTIONS: pendulum plays each end once")
        let shuffled = dir(.shuffle, length: 4)
        check(stride(from: 0, to: 16, by: 4).allSatisfy { Set(shuffled[$0..<$0 + 4]) == [0, 1, 2, 3] },
              "R SEQ DIRECTIONS: shuffle plays every step once per cycle")
        check(dir(.shuffle, length: 4) == shuffled, "R SEQ DIRECTIONS: shuffle is repeatable (seeded)")
        let wander = dir(.wander, length: 4)
        check(zip(wander, wander.dropFirst()).allSatisfy { abs($0 - $1) <= 1 }, "R SEQ DIRECTIONS: wander moves at most one step")
        let random = dir(.random, length: 4)
        check(random.count == 16 && random.allSatisfy { (0...3).contains($0) } && Set(random).count > 1, "R SEQ DIRECTIONS: random picks any step")
        var patternBack = plain; patternBack.direction = .backward
        var r4 = BeatRowSettings(); r4.length = 4
        check(stepsPlayed(r4, pattern: patternBack, length: 1) == [3, 2, 1, 0], "R SEQ DIRECTIONS: a row inherits the pattern's direction")

        // R SEQ SKIP: a skipped step leaves the cycle; an unlit step still takes its time.
        var skip: [Int: BeatStepMeta] = [:]; skip[1] = BeatStepMeta(skip: true)
        check(stepsPlayed(r4, meta: skip, length: 1.5) == [0, 2, 3, 0, 2, 3], "R SEQ SKIP: skip shortens the row's cycle to 3 steps")
        check(stepsPlayed(r4, length: 1.5) == [0, 1, 2, 3, 0, 1], "R SEQ SKIP: without skip the unlit step still takes its time")

        // R SEQ LOOP: loop start / end bound the cycle; the start offset starts late.
        var loop = BeatRowSettings(); loop.length = 8; loop.loopStart = 2; loop.loopEnd = 4
        check(stepsPlayed(loop, length: 1.5) == [2, 3, 4, 2, 3, 4], "R SEQ LOOP: the row loops between its loop start and end")
        var late = r4; late.startOffset = 2
        check(StepRender.ticks(rowSteps: 4, row: late, meta: [:], pattern: plain, length: 1, seed: 1).first?.beat == 0.5,
              "R SEQ LOOP: a start offset of 2 steps starts the row half a beat late")

        // R SEQ POLYMETER: rows of 3 and 4 steps realign every 12.
        var r3 = BeatRowSettings(); r3.length = 3
        let a = stepsPlayed(r3, length: 3), b = stepsPlayed(r4, length: 3)
        check(a.count == 12 && b.count == 12 && a[3] == 0 && b[4] == 0 && a[0..<3] == [0, 1, 2],
              "R SEQ POLYMETER: a 3-step row and a 4-step row run side by side")

        // R SEQ CONDITIONS.
        check(StepCondition.cycle(every: 4, pass: 2).plays(pass: 1, passes: 8) && !StepCondition.cycle(every: 4, pass: 2).plays(pass: 2, passes: 8)
              && StepCondition.first.plays(pass: 0, passes: 3) && !StepCondition.first.plays(pass: 1, passes: 3)
              && StepCondition.last.plays(pass: 2, passes: 3) && StepCondition.notLast.plays(pass: 1, passes: 3) && !StepCondition.notFirst.plays(pass: 0, passes: 3),
              "R SEQ CONDITIONS: k:n, first, not first, last, not last")
        var cond: [Int: BeatStepMeta] = [:]; cond[0] = BeatStepMeta(condition: .cycle(every: 2, pass: 2))
        let condNotes = StepRender.render(notes: [note(0)], meta: cond, row: r4, rowSteps: 4, pattern: plain, harmony: nil, length: 4, seed: 1)
        check(condNotes.map(\.startBeats) == [1, 3], "R SEQ CONDITIONS: 2:2 plays the second of every two cycles")
        // The independent row's rendered notes and its jumping keys use the same tick/condition
        // timing, including skipped steps, backward order, note rates, repeats and swing.
        var jumpRow = none; jumpRow.length = 4; jumpRow.direction = .backward; jumpRow.rate = .eighth
        var jumpPattern = plain; jumpPattern.swing = 0.35
        let source = BeatGrid.withRepeats([note(0, pitch: 48), note(1, pitch: 49), note(2, pitch: 50), note(3, pitch: 51)],
                                          3, repeats: 2, count: 4)
        let jumpMeta = [1: BeatStepMeta(skip: true), 2: BeatStepMeta(condition: .first)]
        let jumpTicks = StepRender.ticks(rowSteps: 4, row: jumpRow, meta: jumpMeta, pattern: jumpPattern, length: 4, seed: 7)
        let rendered = StepRender.render(notes: source, meta: jumpMeta, row: jumpRow, rowSteps: 4, pattern: jumpPattern,
                                         harmony: nil, length: 4, seed: 7)
        let jumpStarts = BeatHop.Starts(notes: source, count: 4)
        for n in rendered where n.startBeats + 0.02 < 4 {
            let jumping = BeatHop.scheduled(at: n.startBeats + 0.02, length: 4, ticks: jumpTicks, meta: jumpMeta,
                                            pattern: jumpPattern, tempo: 120, starts: jumpStarts)
            check(jumping.contains(where: { $0.step == n.pitch - 48 }) && jumping.allSatisfy { $0.step != 1 },
                  "R SEQ JUMP: the advanced row jumps its actual rendered step, never its skipped step")
        }
        check(!BeatHop.scheduled(at: 2.6, length: 4, ticks: jumpTicks, meta: jumpMeta, pattern: jumpPattern,
                                 tempo: 120, starts: jumpStarts).contains(where: { $0.step == 2 }),
              "R SEQ JUMP: condition-ineligible later cycles do not jump")

        // R SEQ MODES: every mode reads back what it wrote.
        var notes = [note(0), note(2)]
        var meta: [Int: BeatStepMeta] = [:]
        var row = BeatRowSettings()
        func setMode(_ m: StepEditMode, _ i: Int, _ v: Int) {
            let r = StepEdit.set(m, step: i, value: v, notes: notes, meta: meta, row: row, count: 16, pitch: 48, velocity: 100)
            notes = r.notes; meta = r.meta; row = r.row
        }
        func read(_ m: StepEditMode, _ i: Int) -> Int? {
            StepEdit.value(m, step: i, cells: BeatGrid.cells(notes, count: 16), notes: notes, meta: meta, row: row, patternSteps: 16)
        }
        for (m, v) in [(StepEditMode.velocity, 64), (.gate, 50), (.note, 55), (.octave, -2), (.repeats, 3), (.chance, 40), (.offset, -30),
                       (.skip, 1), (.rate, 5), (.condition, 7), (.channel, 10)] {
            setMode(m, 2, v)
            check(read(m, 2) == v, "R SEQ MODES: \(m.title) reads back \(v) (got \(read(m, 2).map(String.init) ?? "none"))")
        }
        check(read(.velocity, 5) == nil && read(.onOff, 5) == 0, "R SEQ MODES: an unlit step has no velocity to show")
        setMode(.velocity, 5, 33)
        check(read(.onOff, 5) == 0 && meta[5]?.pendingVelocity == 33, "R SEQ MODES: velocity on an unlit step is kept for when it lights, without lighting it")
        setMode(.onOff, 5, 1)
        check(read(.velocity, 5) == 33 && meta[5]?.pendingVelocity == nil, "R SEQ MODES: the step lights at the velocity set while unlit")
        setMode(.loopStart, 3, 1); setMode(.loopEnd, 9, 1)
        check(row.loopStart == 3 && row.loopEnd == 9 && read(.loopStart, 3) == 1 && read(.loopEnd, 9) == 1, "R SEQ MODES: loop start and end")
        check(StepEditMode.allCases.allSatisfy { !$0.title.isEmpty && !$0.icon.isEmpty } && StepEditMode.subrowModes.count == StepEditMode.allCases.count - 1,
              "R SEQ MODES: every mode has a title and an icon; every mode but On/Off can be a subrow")

        // Discrete tap reset is only for one matching cell and within the tap window.
        let pending = StepValueTap(step: 2, value: 30, time: 10)
        check(pending.matches(step: 2, time: 10.2) && !pending.matches(step: 3, time: 10.2)
              && !pending.matches(step: 2, time: 10.4) && !pending.matches(step: 2, time: 9),
              "R SEQ RESET: a double tap only resets the same cell within the window")
        check(StepEditMode.note.tapResetValue(home: 60) == 60 && StepEditMode.chance.tapResetValue(home: 60) == 0
              && StepEditMode.offset.tapResetValue(home: 60) == 0 && StepEditMode.octave.tapResetValue(home: 60) == 0
              && StepEditMode.onOff.tapResetValue(home: 60) == nil,
              "R SEQ RESET: pitch at its home, chance, offset and octave at zero; never on/off")
        let firstResetNote = note(0, pitch: 64, vel: 81, len: 0.125)
        var secondResetNote = note(2, pitch: 67, vel: 95, len: 0.125)
        secondResetNote.startBeats += 0.05
        secondResetNote.chance = 0.45
        var resetNotes = [firstResetNote, secondResetNote]
        var resetMeta: [Int: BeatStepMeta] = [:]
        var resetStepMeta = BeatStepMeta(); resetStepMeta.octave = 2
        resetMeta[2] = resetStepMeta
        for mode in [StepEditMode.offset, .note, .chance, .octave] {
            let r = StepEdit.set(mode, step: 2, value: mode.tapResetValue(home: 60)!, notes: resetNotes,
                                 meta: resetMeta, row: BeatRowSettings(), count: 16, pitch: 60, velocity: 100)
            resetNotes = r.notes; resetMeta = r.meta
        }
        check(resetNotes.count == 2 && resetNotes.contains(firstResetNote)
              && resetNotes.contains { $0.id == secondResetNote.id && $0.pitch == 60 && $0.chance == 0
                  && abs($0.startBeats - 0.5) < 1e-9 && $0.velocity == 95 && abs($0.lengthBeats - 0.125) < 1e-9 }
              && resetMeta[2]?.octave == nil,
              "R SEQ RESET: target keeps identity and gate/velocity; other step is untouched")
        let emptyReset = StepEdit.set(.chance, step: 6, value: 0, notes: resetNotes, meta: resetMeta,
                                      row: BeatRowSettings(), count: 16, pitch: 60, velocity: 100)
        check(emptyReset.notes == resetNotes, "R SEQ RESET: an empty step never lights from a reset")

        // R SEQ TIE: a tie holds the previous note through the step; untie cuts it back.
        var tieNotes = [note(0)]
        tieNotes = StepEdit.tied(tieNotes, cells: BeatGrid.cells(tieNotes, count: 16), step: 1, on: true)
        tieNotes = StepEdit.tied(tieNotes, cells: BeatGrid.cells(tieNotes, count: 16), step: 2, on: true)
        check(abs(tieNotes[0].lengthBeats - 0.75) < 1e-9 && StepEdit.isTied(BeatGrid.cells(tieNotes, count: 16), notes: tieNotes, 2),
              "R SEQ TIE: tying steps 2 and 3 holds step 1's note for three steps")
        tieNotes = StepEdit.tied(tieNotes, cells: BeatGrid.cells(tieNotes, count: 16), step: 2, on: false)
        check(abs(tieNotes[0].lengthBeats - 0.5) < 1e-9, "R SEQ TIE: untying step 3 ends the note where step 3 starts")

        // R SEQ REPEATS: 1–16, with a velocity ramp and accelerating timing.
        let roll = BeatGrid.withRepeats([note(0, vel: 100)], 0, repeats: 16, count: 16)
        check(roll.count == 16 && BeatGrid.cells(roll, count: 16)[0].step.repeats == 16, "R SEQ REPEATS: up to 16 repeats in one step")
        let ramp = BeatGrid.withRepeats([note(0, vel: 100)], 0, repeats: 4, count: 16, shape: BeatStepMeta(repeatEnd: 0.4))
        let vels = ramp.sorted { $0.startBeats < $1.startBeats }.map(\.velocity)
        check(vels.first == 100 && vels.last == 40 && zip(vels, vels.dropFirst()).allSatisfy { $0 >= $1 }, "R SEQ REPEATS: the ramp dies away to 40 %")
        let accel = BeatGrid.withRepeats([note(0)], 0, repeats: 4, count: 16, shape: BeatStepMeta(repeatTiming: 1)).map(\.startBeats).sorted()
        let gaps = zip(accel.dropFirst(), accel).map { $0 - $1 }
        check(gaps.count == 3 && gaps[0] > gaps[2], "R SEQ REPEATS: speeding up, the gaps between hits shrink")
        let rampVel = BeatGrid.withVelocities(ramp, [0: 50], count: 16).sorted { $0.startBeats < $1.startBeats }.map(\.velocity)
        check(rampVel.first == 50 && rampVel.last == 20, "R SEQ REPEATS: a new velocity keeps the step's ramp")

        // R SEQ PITCH: octave, transpose, key follow, scale quantize, chord degrees; drums never move.
        var melodic = BeatRowSettings(); melodic.kind = .melodic
        var shifted = plain; shifted.transpose = 2; shifted.keyShift = 3
        check(StepRender.pitch(48, row: melodic, meta: BeatStepMeta(octave: 1), pattern: shifted, harmony: nil, at: 0) == 65,
              "R SEQ PITCH: octave +1, transpose +2 and key shift +3 move a melodic row 17 semitones")
        check(StepRender.pitch(48, row: none, meta: nil, pattern: shifted, harmony: nil, at: 0) == 48,
              "R SEQ PITCH: a drum row never follows key or transposition")
        var noT = shifted; noT.noTranspose = true
        check(StepRender.pitch(48, row: melodic, meta: nil, pattern: noT, harmony: nil, at: 0) == 48, "R SEQ PITCH: No Transpose leaves a melodic row")
        var quant = plain; quant.scaleQuantize = true
        let cMajor = StepHarmony(chords: [], keyRoot: 0, scaleMask: StepHarmony.major)
        check(StepRender.pitch(49, row: melodic, meta: nil, pattern: quant, harmony: cMajor, at: 0) == 48, "R SEQ PITCH: scale quantize snaps C# into C major")
        let chords = StepHarmony(chords: [.init(beat: 0, root: 0, classes: [0, 4, 7]), .init(beat: 4, root: 9, classes: [0, 3, 7, 10])],
                                 keyRoot: 0, scaleMask: StepHarmony.major)
        var third = BeatRowSettings(); third.kind = .chordDegree; third.degree = 1
        var seventh = third; seventh.degree = 3
        check(StepRender.pitch(48, row: third, meta: nil, pattern: plain, harmony: chords, at: 0) == 52
              && StepRender.pitch(48, row: third, meta: nil, pattern: plain, harmony: chords, at: 5) == 48
              && StepRender.pitch(48, row: seventh, meta: nil, pattern: plain, harmony: chords, at: 5) == 55,
              "R SEQ PITCH: the 3rd row plays E over C, C over Am; the 7th row plays G over Am7")
        check(StepRender.pitch(48, row: seventh, meta: nil, pattern: plain, harmony: chords, at: 1) == 59,
              "R SEQ PITCH: a triad with no 7th takes the key's 7th (B over C)")
        let chordRow = StepRender.render(notes: [note(0)], meta: [:], row: { var r = third; r.length = 16; return r }(), rowSteps: 16,
                                         pattern: plain, harmony: chords, length: 8, seed: 1).map(\.pitch)
        check(chordRow == [52, 48], "R SEQ PITCH: a chord change at playback time gives the new chord's tone")

        // R SEQ LEGATO and R SEQ SWING 8THS.
        var leg = plain; leg.legato = true
        let legNotes = StepRender.render(notes: [note(0), note(2)], meta: [:], row: r4, rowSteps: 4, pattern: leg, harmony: nil, length: 1, seed: 1)
        check(legNotes.count == 2 && abs(legNotes[0].lengthBeats - 0.5) < 1e-9 && abs(legNotes[1].lengthBeats - 0.5) < 1e-9,
              "R SEQ LEGATO: each note holds to the next")
        var sw8 = plain; sw8.swing = 0.5; sw8.swingStep = 0.5
        let swung = StepRender.render(notes: [note(0), note(2)], meta: [:], row: r4, rowSteps: 4, pattern: sw8, harmony: nil, length: 1, seed: 1)
        check(swung.count == 2 && abs(swung[1].startBeats - 0.75) < 1e-9, "R SEQ SWING 8THS: the off 8th plays late, the 16ths stay")

        // R SEQ CHANNEL: step, row, pattern.
        var chMeta: [Int: BeatStepMeta] = [:]; chMeta[1] = BeatStepMeta(channel: 10)
        var chRow = r4; chRow.channel = 3
        let chNotes = StepRender.render(notes: [note(0), note(1)], meta: chMeta, row: chRow, rowSteps: 4, pattern: plain, harmony: nil, length: 1, seed: 1)
        check(chNotes.map { $0.channel } == [3, 10], "R SEQ CHANNEL: a step's channel beats its row's")

        // R SEQ ROTATE: the row rotates both ways; a subrow rotates values only.
        let rot = StepEdit.rotated([note(0), note(3)], meta: [0: BeatStepMeta(skip: true)], by: 1, count: 4)
        check(Set(rot.notes.map { Int(($0.startBeats / step).rounded()) }) == [1, 0] && rot.meta[1]?.skip == true,
              "R SEQ ROTATE: rotating right moves steps and their settings, wrapping")
        let left = StepEdit.rotated([note(0)], meta: [:], by: -1, count: 4)
        check(Int((left.notes[0].startBeats / step).rounded()) == 3, "R SEQ ROTATE: rotating left wraps step 1 to the end")
        let valRot = StepEdit.rotatedValues(.velocity, by: 1, notes: [note(0, vel: 10), note(2, vel: 20), note(3, vel: 30)], meta: [:], row: none, count: 4)
        let vr = BeatGrid.cells(valRot.notes, count: 4)
        let rotatedVels: [Int] = [vr[0].step.velocity, vr[2].step.velocity, vr[3].step.velocity]
        check(vr.map(\.step.on) == [true, false, true, true] && rotatedVels == [30, 10, 20],
              "R SEQ ROTATE: a velocity subrow rotates its values; the rhythm stays")

        // R SEQ EXPAND: a longer length repeats what plays.
        let grown = StepEdit.expanded([note(0), note(2)], meta: [1: BeatStepMeta(skip: true)], from: 4, to: 12)
        check(Set(grown.notes.map { Int(($0.startBeats / step).rounded()) }) == [0, 2, 4, 6, 8, 10] && grown.meta[5]?.skip == true,
              "R SEQ EXPAND: 4 → 12 steps repeats the 4 three times, settings too")

        // R SEQ CLIPBOARD: copy, paste, clear a page.
        let clip = StepEdit.copy([note(0), note(1), note(5)], meta: [1: BeatStepMeta(octave: 1)], steps: 0...3, count: 16)
        let pasted = StepEdit.paste(clip, at: 8, notes: [note(9)], meta: [:], count: 16)
        check(Set(pasted.notes.map { Int(($0.startBeats / step).rounded()) }) == [8, 9] && pasted.notes.count == 2 && pasted.meta[9]?.octave == 1,
              "R SEQ CLIPBOARD: pasting 4 steps replaces what was there")
        let cleared = StepEdit.cleared([note(0), note(17)], meta: [17: BeatStepMeta(skip: true)], steps: 16...31, count: 32)
        check(cleared.notes.count == 1 && cleared.meta.isEmpty, "R SEQ CLIPBOARD: clearing page 2 leaves page 1")

        // R SEQ RANDOM: seeded, inside the range, note values only on lit steps.
        let rnd1 = StepEdit.randomized(.velocity, steps: Array(0..<16), probability: 1, range: 60...80, relative: nil,
                                       notes: [note(0), note(4)], meta: [:], row: none, count: 16, pitch: 48, velocity: 100, seed: 9)
        let rnd2 = StepEdit.randomized(.velocity, steps: Array(0..<16), probability: 1, range: 60...80, relative: nil,
                                       notes: [note(0), note(4)], meta: [:], row: none, count: 16, pitch: 48, velocity: 100, seed: 9)
        check(rnd1.notes.count == 2 && rnd1.notes.allSatisfy { (60...80).contains($0.velocity) } && rnd1.notes.map(\.velocity) == rnd2.notes.map(\.velocity),
              "R SEQ RANDOM: velocity randomizes lit steps only, inside the range, repeatably")
        let rndOn = StepEdit.randomized(.onOff, steps: Array(0..<16), probability: 0.5, range: nil, relative: nil,
                                        notes: [], meta: [:], row: none, count: 16, pitch: 48, velocity: 100, seed: 3)
        check(!rndOn.notes.isEmpty && rndOn.notes.count < 16, "R SEQ RANDOM: on/off with probability 50 % lights some steps")
        // Shared editor: display capacity is not the pattern length, and randomizing loop
        // markers always chooses a valid single boundary without moving the opposite marker.
        let defaultStarts = StepEdit.values(.loopStart, notes: [], meta: [:], row: none, count: 64, patternSteps: 16)
        let defaultEnds = StepEdit.values(.loopEnd, notes: [], meta: [:], row: none, count: 64, patternSteps: 16)
        check(defaultStarts.enumerated().filter { $0.element == 1 }.map(\.offset) == [0] &&
              defaultEnds.enumerated().filter { $0.element == 1 }.map(\.offset) == [15],
              "R SEQ SHARED: default loop bounds show actual pattern length even on a 64-step display")
        var bounded = BeatRowSettings(); bounded.length = 16; bounded.loopStart = 3; bounded.loopEnd = 10
        let loopNotes = [note(0), note(5)]
        for seed: UInt64 in [1, 2, 3, 17, 99] {
            let start = StepEdit.randomized(.loopStart, steps: Array(0..<16), probability: 1, range: nil, relative: nil,
                                            notes: loopNotes, meta: [:], row: bounded, count: 16, pitch: 48, velocity: 100, seed: seed)
            check(start.notes == loopNotes && start.row.loopEnd == 10 && start.row.loopStart != 3 &&
                  (start.row.loopStart.map { (0...10).contains($0) } ?? false),
                  "R SEQ SHARED: randomized Loop Start preserves notes and Loop End")
            let end = StepEdit.randomized(.loopEnd, steps: Array(0..<16), probability: 1, range: nil, relative: nil,
                                          notes: loopNotes, meta: [:], row: bounded, count: 16, pitch: 48, velocity: 100, seed: seed)
            check(end.notes == loopNotes && end.row.loopStart == 3 && end.row.loopEnd != 10 &&
                  (end.row.loopEnd.map { (3...15).contains($0) } ?? false),
                  "R SEQ SHARED: randomized Loop End preserves notes and Loop Start")
        }

        // R SEQ AUTOMATION: held and sliding values; controllers only on the bound lane's region.
        var auto = BeatAutoRow(name: "CUTOFF", trackID: UUID(), target: .controller(74))
        auto.values = [0: 0, 1: 1]; auto.slides = [0]; auto.row.length = 2
        let pts = StepRender.automation(auto, rowSteps: 2, pattern: plain, length: 0.5, seed: 1)
        check(pts.first?.value == 0 && pts.last?.value == 1 && pts.count == 9 && pts.map(\.value) == pts.map(\.value).sorted(),
              "R SEQ AUTOMATION: a slide moves smoothly to the next step's value")
        auto.slides = []
        check(StepRender.automation(auto, rowSteps: 2, pattern: plain, length: 0.5, seed: 1).count == 2, "R SEQ AUTOMATION: held values: one point a step")
        check(BeatAutoRow.midiValue(1, controller: 74) == 127 && BeatAutoRow.midiValue(0.5, controller: 128) == 8192,
              "R SEQ AUTOMATION: 0…1 to CC 0–127 and pitch bend 0–16383")

        // R SEQ CONVERT: MIDI → pattern keeps offsets and lengths, reports what it can't hold.
        let src = [MidiNote(pitch: 60, startBeats: 0.3, lengthBeats: 0.5, velocity: 90), MidiNote(pitch: 62, startBeats: 20, lengthBeats: 0.25, velocity: 90)]
        let conv = StepRender.pattern(fromNotes: src, stepBeats: 0.25, controllers: 2)
        let convCells = BeatGrid.cells(conv.notes, count: 64)
        check(conv.notes.count == 1 && convCells[1].step.on && abs(conv.notes[0].lengthBeats - 0.5) < 1e-9 && conv.report.count == 2,
              "R SEQ CONVERT: offset and length kept; notes past 64 steps and controllers reported, not lost silently")

        // R SEQ LIVE REC: a played note lands on the nearest step.
        let rec = StepRender.recordedStep(beat: 1.3, held: 0.1, stepBeats: 0.25, steps: 16, quantize: true)
        let recFree = StepRender.recordedStep(beat: 1.3, held: 0.1, stepBeats: 0.25, steps: 16, quantize: false)
        check(rec.step == 5 && rec.offset == 0 && recFree.step == 5 && abs(recFree.offset - 0.2) < 1e-9 && StepRender.recordedStep(beat: 4.1, held: 0.2, stepBeats: 0.25, steps: 16, quantize: true).step == 0,
              "R SEQ LIVE REC: notes land on the nearest step (offset kept with quantize off), wrapping round the pattern")

        // R SEQ SAVE: a lane and a sequencer with every new setting survive save and reopen.
        var lane = BeatLane(pad: .kick, sound: "K", pattern: [note(0)])
        lane.meta = [3: BeatStepMeta(skip: true, rate: .eighth, condition: .cycle(every: 3, pass: 2), channel: 4, octave: -1)]
        var rs = BeatRowSettings(); rs.kind = .chordDegree; rs.degree = 2; rs.length = 7; rs.direction = .pendulum; rs.loopStart = 1
        lane.row = rs; lane.subrows = [.velocity, .gate]; lane.expanded = true
        var seq = BeatSequencer(steps: 12)
        seq.rate = StepRate(division: 8, feel: .triplet); seq.direction = .shuffle; seq.legato = true; seq.chordSource = .chordTrack
        seq.autoRows = [auto]
        let enc = JSONEncoder()
        let laneBack = (try? enc.encode(lane)).flatMap { try? JSONDecoder().decode(BeatLane.self, from: $0) }
        let seqBack = (try? enc.encode(seq)).flatMap { try? JSONDecoder().decode(BeatSequencer.self, from: $0) }
        check(laneBack == lane, "R SEQ SAVE: a lane's step settings, row and subrows survive save and reopen")
        check(seqBack == seq && seqBack?.steps == 12, "R SEQ SAVE: the pattern's settings and automation rows survive save and reopen")
        let oldSeq = (try? enc.encode(BeatSequencer())).flatMap { String(data: $0, encoding: .utf8) } ?? ""
        check(!oldSeq.contains("direction") && !oldSeq.contains("autoRows"), "R SEQ SAVE: an untouched sequencer saves nothing new")
        check(!BeatGrid.needsRender(BeatLane(pattern: [note(0)]), settings: BeatSequencer()) && BeatGrid.needsRender(lane, settings: BeatSequencer())
              && BeatGrid.needsRender(nil, settings: seq), "R SEQ SAVE: plain patterns keep the looping region; new settings play through the renderer")
    }
}
