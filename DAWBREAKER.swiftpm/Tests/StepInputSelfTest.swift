// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: Step Input (Step Recording), R STEP INPUT
//
// Pure: no Session, no SwiftUI. Also run on Linux by tools/stepinput/check.sh.
//   • Step sizes, and how many sequencer steps each moves (1/16 grid and HALF TIME's 1/8 grid).
//   • The cursor: a press enters where it is and moves on; keys pressed while one is held make a
//     chord at the same step; REST / BACK move without entering; the sequencer wraps.
//   • The clip a roll entry lands in: under the cursor, the one just before (it grows), or a new one.
//   • Clip growth in whole bars (loop length too for a looped clip), content beats, readouts.
//   • MIDI events: notes, the pedal as rest, entry only while stopped, a hand-moved playhead.
//   • The sequencer's step entry (BeatGrid.withEnteredStep): replaces a lit step, chords add.

enum StepInputSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        let near = { (a: Double, b: Double) in abs(a - b) < 1e-9 }

        // Sizes.
        check(near(StepSize.sixteenth.beats, 0.25) && near(StepSize.whole.beats, 4) && near(StepSize.eighthTriplet.beats * 3, 1),
              "R STEP INPUT: step sizes in beats (1/16 = 0.25, 1/1 = 4, three 1/8T = 1 beat)")
        check(StepSize.sixteenth.sequencerSteps(stepBeats: 0.25) == 1 && StepSize.quarter.sequencerSteps(stepBeats: 0.25) == 4
              && StepSize.thirtySecond.sequencerSteps(stepBeats: 0.25) == 1 && StepSize.eighth.sequencerSteps(stepBeats: 0.5) == 1
              && StepSize.whole.sequencerSteps(stepBeats: 0.25) == 16,
              "R STEP INPUT: the sequencer moves whole steps, never less than one (HALF TIME's 1/8 grid too)")
        check(StepSize.allCases.count == 9 && Set(StepSize.allCases.map(\.label)).count == 9, "R STEP INPUT: nine step sizes, each named once")
        check(StepSize.standard == .sixteenth, "R STEP INPUT: 1/16 out of the box")

        // The cursor.
        var c = StepCursor()
        c.jump(to: 4)
        let a = c.press(60, advance: 0.25, wrap: nil)
        check(near(a, 4) && near(c.position, 4.25), "R STEP INPUT: a key enters at the cursor and moves it one step on")
        let b = c.press(64, advance: 0.25, wrap: nil)
        check(near(b, 4) && near(c.position, 4.25) && c.inChord, "R STEP INPUT: a key pressed while one is held joins its chord, cursor stays")
        c.release(60); c.release(64)
        let d = c.press(62, advance: 0.25, wrap: nil)
        check(near(d, 4.25) && near(c.position, 4.5) && !c.inChord, "R STEP INPUT: after the chord is let go, the next key takes the next step")
        c.release(62)
        c.move(by: 0.25, wrap: nil)
        check(near(c.position, 4.75), "R STEP INPUT: REST skips a step without entering")
        c.move(by: -10, wrap: nil)
        check(near(c.position, 0), "R STEP INPUT: BACK stops at the song's start")
        var held = StepCursor(); _ = held.press(60, advance: 1, wrap: nil); held.move(by: 1, wrap: nil)
        let e = held.press(61, advance: 1, wrap: nil)
        check(near(e, 2), "R STEP INPUT: REST ends a held chord (the next key is a new step)")
        var seq = StepCursor(); seq.jump(to: 15)
        let s15 = seq.press(36, advance: 1, wrap: 16)
        check(near(s15, 15) && near(seq.position, 0), "R STEP INPUT: the sequencer's cursor wraps at the pattern's end")
        seq.release(36); seq.move(by: -1, wrap: 16)
        check(near(seq.position, 15), "R STEP INPUT: BACK from step 1 goes to the pattern's last step")
        check(near(StepInput.moved(30, by: 4, wrap: 32), 2), "R STEP INPUT: a 1/4 move wraps by the remainder")

        // Snapping a hand-set playhead.
        check(near(StepInput.snapped(1.3, size: .sixteenth), 1.25) && near(StepInput.snapped(1.9, size: .quarter), 2)
              && near(StepInput.snapped(-1, size: .eighth), 0), "R STEP INPUT: a playhead set by hand lands on the step grid")

        // Which clip.
        let r1 = UUID(), r2 = UUID()
        let clips = [(id: r1, start: 0.0, end: 8.0), (id: r2, start: 16.0, end: 20.0)]
        check(StepInput.regionPick(clips, at: 3, beatsPerBar: 4, preferred: nil) == .existing(r1), "R STEP INPUT: a note under a clip goes into it")
        check(StepInput.regionPick(clips, at: 8, beatsPerBar: 4, preferred: nil) == .grow(r1)
              && StepInput.regionPick(clips, at: 11.75, beatsPerBar: 4, preferred: nil) == .grow(r1),
              "R STEP INPUT: writing on past a clip's end grows it (within a bar)")
        check(StepInput.regionPick(clips, at: 12, beatsPerBar: 4, preferred: nil) == .new(start: 12)
              && StepInput.regionPick(clips, at: 25, beatsPerBar: 4, preferred: nil) == .new(start: 24)
              && StepInput.regionPick([], at: 0, beatsPerBar: 4, preferred: nil) == .new(start: 0),
              "R STEP INPUT: with no clip near, a new one starts at the cursor's bar")
        let over = UUID()
        let overlapping = clips + [(id: over, start: 2.0, end: 6.0)]
        check(StepInput.regionPick(overlapping, at: 3, beatsPerBar: 4, preferred: r1) == .existing(r1)
              && StepInput.regionPick(overlapping, at: 3, beatsPerBar: 4, preferred: nil) == .existing(over),
              "R STEP INPUT: the clip the roll shows wins where clips overlap, else the latest")

        // Growth.
        let g = StepInput.grown(start: 0, length: 8, offset: 0, loopLength: 0, looped: true, noteEnd: 8.25, beatsPerBar: 4)
        check(near(g.length, 12) && near(g.loopLength, 0), "R STEP INPUT: a clip grows in whole bars to hold the note")
        let same = StepInput.grown(start: 0, length: 8, offset: 0, loopLength: 0, looped: false, noteEnd: 8, beatsPerBar: 4)
        check(near(same.length, 8), "R STEP INPUT: a note ending on the clip's end leaves it alone")
        let loop = StepInput.grown(start: 0, length: 16, offset: 0, loopLength: 4, looped: true, noteEnd: 5, beatsPerBar: 4)
        check(near(loop.length, 16) && near(loop.loopLength, 8), "R STEP INPUT: a looped clip's loop grows so the note plays")
        check(near(StepInput.contentBeat(10, regionStart: 8, offset: 1), 3), "R STEP INPUT: song beats become the clip's content beats (trim kept)")

        // Readouts.
        check(StepInput.positionText(0, beatsPerBar: 4) == "1.1.1" && StepInput.positionText(5.75, beatsPerBar: 4) == "2.2.4"
              && StepInput.positionText(3, beatsPerBar: 3) == "2.1.1", "R STEP INPUT: the roll's cursor reads bar.beat.sixteenth")
        check(StepInput.stepText(4, steps: 32) == "STEP 5 / 32", "R STEP INPUT: the sequencer's cursor reads STEP n / length")

        // Events.
        check(StepInput.event(status: 0x91, data1: 60, data2: 90) == .noteOn(60, velocity: 90)
              && StepInput.event(status: 0x90, data1: 60, data2: 0) == .noteOff(60)
              && StepInput.event(status: 0x80, data1: 60, data2: 40) == .noteOff(60)
              && StepInput.event(status: 0xB0, data1: 64, data2: 127) == .pedal(down: true)
              && StepInput.event(status: 0xB0, data1: 64, data2: 0) == .pedal(down: false)
              && StepInput.event(status: 0xB0, data1: 1, data2: 64) == .other
              && StepInput.event(status: 0xE0, data1: 0, data2: 64) == .other,
              "R STEP INPUT: notes on any channel, velocity 0 is a release, CC64 is the rest pedal, nothing else")
        check(StepInput.listens(status: 0x90, data1: 1) && StepInput.listens(status: 0xB3, data1: 64) && !StepInput.listens(status: 0xB0, data1: 7),
              "R STEP INPUT: only notes and the pedal reach Step Input")
        check(StepInput.entryOpen(playing: false, recording: false) && !StepInput.entryOpen(playing: true, recording: false)
              && !StepInput.entryOpen(playing: false, recording: true), "R STEP INPUT: entering only while stopped")
        check(!StepInput.playheadMovedByHand(now: 4, seen: 4, located: 4.25)
              && !StepInput.playheadMovedByHand(now: 4.25, seen: 4, located: 4.25)
              && StepInput.playheadMovedByHand(now: 9, seen: 4, located: 4.25)
              && !StepInput.playheadMovedByHand(now: 9, seen: nil, located: nil),
              "R STEP INPUT: a playhead moved by hand takes the cursor; its own moves never do")

        // Targets.
        let t1 = UUID(), t2 = UUID(), m = UUID()
        check(StepTarget.roll(trackID: t1).sharesCursor(with: .roll(trackID: t1)) && !StepTarget.roll(trackID: t1).sharesCursor(with: .roll(trackID: t2))
              && StepTarget.sequencer(mainID: m, rowID: t1).sharesCursor(with: .sequencer(mainID: m, rowID: t2))
              && !StepTarget.sequencer(mainID: m, rowID: t1).sharesCursor(with: .roll(trackID: t1))
              && !StepTarget.roll(trackID: t1).sharesCursor(with: nil),
              "R STEP INPUT: another lane of the same sequencer keeps the cursor; another editor starts again")

        // The sequencer's step.
        let lit = [MidiNote(pitch: 48, startBeats: 1, lengthBeats: 0.25, velocity: 100)]
        let replaced = BeatGrid.withEnteredStep(lit, 4, pitch: 50, velocity: 70, adding: false, count: 16)
        check(replaced.notes.count == 1 && replaced.notes[0].pitch == 50 && replaced.notes[0].velocity == 70
              && near(replaced.notes[0].startBeats, 1) && near(replaced.notes[0].lengthBeats, 0.25) && replaced.id == replaced.notes[0].id,
              "R STEP INPUT: a key on a lit step replaces it with the played pitch and velocity")
        let chord = BeatGrid.withEnteredStep(replaced.notes, 4, pitch: 53, velocity: 90, adding: true, count: 16)
        check(chord.notes.count == 2 && BeatGrid.cells(chord.notes, count: 16)[4].noteIDs.count == 2,
              "R STEP INPUT: a chord on a lane puts both notes on the one step")
        let twice = BeatGrid.withEnteredStep(chord.notes, 4, pitch: 53, velocity: 90, adding: true, count: 16)
        check(twice.notes.count == 2 && twice.id == nil, "R STEP INPUT: the same pitch never goes in a step twice")
        let empty = BeatGrid.withEnteredStep([], 2, pitch: 200, velocity: 0, adding: false, count: 16)
        check(empty.notes.count == 1 && empty.notes[0].pitch == 127 && empty.notes[0].velocity == 1 && near(empty.notes[0].startBeats, 0.5),
              "R STEP INPUT: an empty step lights, pitch and velocity kept in range")
        check(BeatGrid.withEnteredStep(lit, 16, pitch: 60, velocity: 100, adding: false, count: 16).id == nil,
              "R STEP INPUT: nothing goes past the pattern's length")
    }
}
