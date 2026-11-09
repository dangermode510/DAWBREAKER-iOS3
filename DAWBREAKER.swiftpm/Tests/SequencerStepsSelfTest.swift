// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: the drum step sequencer's lanes and steps (pure, Model/SequencerSteps.swift)
//
// Uses only SequencerSteps, Region and MidiNote, so tools/sequencer/check.sh runs it on Linux.

enum SequencerStepsSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        let s = SequencerSettings()                    // 4 bars × 16 steps from bar 1
        check(s.steps == 64 && s.patternLengthBeats == 16, "R SEQ STEPS: the pattern must be 4 bars of 16 steps")

        // A new lane region: at the pattern, looping it.
        let r0 = SequencerSteps.newRegion(name: "KICK", settings: s, beatsPerBar: 4, nextRegionStart: nil)
        check(r0.startBeats == 0 && r0.lengthBeats == 16 && r0.looped && r0.loopLengthBeats == 16,
              "R SEQ STEPS: a new lane region must loop the 4-bar pattern")
        let short = SequencerSteps.newRegion(name: "KICK", settings: s, beatsPerBar: 4, nextRegionStart: 6)
        check(short.lengthBeats == 6, "R SEQ STEPS: a new lane region must stop at the lane's next region")

        // Steps → notes.
        var lane = DrumLane(pad: .kick)
        lane.steps[0] = DrumStep(on: true, velocity: 120)
        lane.steps[4] = DrumStep(on: true, velocity: 90, pitch: 5)
        lane.steps[63] = DrumStep(on: true)
        var notes = SequencerSteps.notes(lane: lane, rowPitch: 24, settings: s)
        check(notes.map(\.startBeats) == [0, 1, 15.75] && notes.map(\.pitch) == [24, 29, 24] && notes[0].velocity == 120,
              "R SEQ STEPS: lit steps must play at their 16ths, on the lane's note + their pitch")
        check(notes.allSatisfy { $0.chance == nil && abs($0.lengthBeats - 0.25) < 1e-9 }, "R SEQ STEPS: a plain step is one 1/16 note that always plays")

        // Repeats split a step; offset and chance carry over; swing pushes the off 16ths.
        lane.steps[0].repeats = 4
        lane.steps[4].offset = 0.2
        lane.steps[4].chance = 0.5
        notes = SequencerSteps.notes(lane: lane, rowPitch: 24, settings: s)
        check(notes.prefix(4).map(\.startBeats) == [0, 0.0625, 0.125, 0.1875] && notes.prefix(4).allSatisfy { abs($0.lengthBeats - 0.0625) < 1e-9 },
              "R SEQ STEPS: 4 repeats must split the step into four 1/64 notes")
        check(abs(notes[4].startBeats - 1.05) < 1e-9 && notes[4].chance == 0.5, "R SEQ STEPS: offset must move the step late, chance must reach the note")
        var swung = s
        swung.swingOn = true
        swung.swing = 0.5
        var odd = DrumLane()
        odd.steps[1] = DrumStep(on: true)
        odd.steps[2] = DrumStep(on: true)
        let swNotes = SequencerSteps.notes(lane: odd, rowPitch: 24, settings: swung)
        check(abs(swNotes[0].startBeats - 0.375) < 1e-9 && abs(swNotes[1].startBeats - 0.5) < 1e-9, "R SEQ STEPS: swing must push only the off 16ths late")
        swung.swingOn = false
        check(SequencerSteps.notes(lane: odd, rowPitch: 24, settings: swung)[0].startBeats == 0.25, "R SEQ STEPS: SWING off must play straight")
        var early = DrumLane()
        early.steps[0] = DrumStep(on: true, offset: -0.5)
        check(SequencerSteps.notes(lane: early, rowPitch: 24, settings: s)[0].startBeats == 0, "R SEQ STEPS: nothing may start before the pattern")

        // Shorter patterns ignore steps past their end.
        let one = SequencerSettings(bars: 1)
        check(SequencerSteps.notes(lane: lane, rowPitch: 24, settings: one).count == 5, "R SEQ STEPS: a 1-bar pattern must play only its 16 steps")

        // Rendering into the region keeps it looping the pattern.
        let rendered = SequencerSteps.rendered(r0, lane: lane, rowPitch: 24, settings: one, nextRegionStart: nil)
        check(rendered.loopLengthBeats == 4 && rendered.lengthBeats == 16 && rendered.notes.count == 5,
              "R SEQ STEPS: a lane must render into its region, looping the pattern's length")

        // Old projects: a lane read from notes.
        let read = SequencerSteps.lane(fromNotes: SequencerSteps.rendered(r0, lane: lane, rowPitch: 24, settings: s, nextRegionStart: nil), rowPitch: 24, settings: s)
        check(read.steps[0].on && read.steps[0].repeats == 4 && read.steps[4].on && read.steps[4].pitch == 5 && read.steps[4].chance == 0.5 && read.litCount == 3,
              "R SEQ STEPS: a lane must read back from its notes (repeats, pitch, chance)")

        // Fill every step / 2 / 4.
        let every4 = SequencerSteps.filled(DrumLane(), every: 4, steps: 64, velocity: 100)
        check(every4.litCount == 16 && every4.steps[0].on && every4.steps[4].on && !every4.steps[2].on, "R SEQ STEPS: Fill Every 4 Steps must light 16 of 64")
        check(SequencerSteps.filled(DrumLane(), every: 2, steps: 64, velocity: 100).litCount == 32
              && SequencerSteps.filled(DrumLane(), every: 1, steps: 32, velocity: 100).litCount == 32,
              "R SEQ STEPS: Fill Every 2 Steps / Every Step must light every other / every step of the pattern")
        check(SequencerSteps.filled(lane, every: 4, steps: 64, velocity: 100).steps[4].pitch == 5, "R SEQ STEPS: a fill must keep a lit step's values")

        // Repeats from a pull.
        check(SequencerSteps.repeats(startingAt: 1, pull: 30) == 3 && SequencerSteps.repeats(startingAt: 4, pull: -100) == 1
              && SequencerSteps.repeats(startingAt: 1, pull: 999) == DrumStep.maxRepeats, "R SEQ STEPS: pulling down must add repeats (1 … 8)")

        // Humanize moves only lit steps, within range; quantize puts them back.
        let human = SequencerSteps.humanized(lane, amount: 1, steps: 64, seed: 7)
        check(human.steps.indices.allSatisfy { human.steps[$0].on == lane.steps[$0].on } && human != lane
              && human.steps.allSatisfy { (1...127).contains($0.velocity) && abs($0.offset) <= 0.5 },
              "R SEQ STEPS: HUMANIZE must nudge lit steps within range")
        check(SequencerSteps.humanized(lane, amount: 1, steps: 64, seed: 7) == human, "R SEQ STEPS: HUMANIZE must be repeatable from its seed")
        check(SequencerSteps.quantized(human).steps.allSatisfy { $0.offset == 0 }, "R SEQ STEPS: QUANTIZE must put every step on the grid")

        // Drop-down values.
        let st = DrumStep(on: true)
        check(SequencerSteps.setting(st, .velocity, level: 1, keyRoot: 0, degrees: [], snap: false).velocity == 127
              && SequencerSteps.setting(st, .velocity, level: 0, keyRoot: 0, degrees: [], snap: false).velocity == 1,
              "R SEQ STEPS: the VELOCITY lane must run 1 … 127")
        check(SequencerSteps.setting(st, .offset, level: 0.75, keyRoot: 0, degrees: [], snap: false).offset == 0.25
              && SequencerSteps.setting(st, .chance, level: 0.4, keyRoot: 0, degrees: [], snap: false).chance == 0.4,
              "R SEQ STEPS: OFFSET and CHANCE must follow the height")
        let minor = [0, 2, 3, 5, 7, 8, 10]
        check(SequencerSteps.setting(st, .pitch, level: SequencerSteps.level(DrumStep(on: true, pitch: 1), .pitch), keyRoot: 0, degrees: minor, snap: true).pitch == 0,
              "R SEQ STEPS: a snapped pitch must land in the key (C minor has no C#)")
        check(SequencerSteps.snapped(4, keyRoot: 0, degrees: minor) == 3 && SequencerSteps.snapped(4, keyRoot: 4, degrees: minor) == 4,
              "R SEQ STEPS: snap must follow the key's root")
        var off = DrumLane()
        off.steps[0] = DrumStep(on: true, pitch: 6)
        check(SequencerSteps.fitted(off, keyRoot: 0, degrees: minor).steps[0].pitch == 5, "R SEQ STEPS: FIT must move pitches into the key (ties go down)")
        let dice = SequencerSteps.randomized(lane, param: .velocity, steps: 64, keyRoot: 0, degrees: minor, seed: 3)
        check(dice.litCount == lane.litCount && dice.steps.allSatisfy { (1...127).contains($0.velocity) }, "R SEQ STEPS: the dice must change only lit steps' values")

        // Patterns.
        let pattern = DrumPattern(style: "Trap", name: "TEST", bpm: 140, swing: 62,
                                  lanes: ["k": "X...x...........", "h": "xgrq", "b": "0---5---"],
                                  shift: ["k": -3], swingLanes: nil, ghostChance: ["h": 0.5])
        check(abs(SequencerSteps.swingFraction(mpcPercent: 62) - 0.24) < 1e-9 && SequencerSteps.swingFraction(mpcPercent: 50) == 0,
              "R SEQ STEPS: MPC swing must become a fraction of a step")
        let kick = SequencerSteps.lane(fromPattern: pattern.lanes["k"]!, key: "k", pattern: pattern, steps: 64)
        check(kick.pad == .kick && kick.litCount == 8 && kick.steps[0].velocity == 127 && kick.steps[4].velocity == 104
              && kick.steps[16].on && abs(kick.steps[0].offset + 0.125) < 1e-9,
              "R SEQ STEPS: a pattern lane must tile to 4 bars with accents and its push")
        let hat = SequencerSteps.lane(fromPattern: pattern.lanes["h"]!, key: "h", pattern: pattern, steps: 64)
        check(hat.litCount == 64 && hat.steps[1].chance == 0.5 && hat.steps[2].repeats == 2 && hat.steps[3].repeats == 4,
              "R SEQ STEPS: ghosts must get their chance, r / q must be note repeats")
        let bass = SequencerSteps.lane(fromPattern: pattern.lanes["b"]!, key: "b", pattern: pattern, steps: 64)
        check(bass.pad == .bass808 && bass.litCount == 16 && bass.steps[4].pitch == 5 && !bass.steps[1].on,
              "R SEQ STEPS: the 808 lane must be notes with pitches, held notes not retriggered")
        check(DrumPad.laneKeys.count == DrumPad.allCases.count, "R SEQ STEPS: every pad must have a pattern lane key")

        // Export: one pass, not looped, on C1.
        let export = SequencerSteps.exportRegion(lane: lane, name: "KICK", settings: s)
        check(!export.looped && export.lengthBeats == 16 && export.startBeats == 0 && export.notes.count == 6 && export.notes.contains { $0.pitch == 29 },
              "R SEQ STEPS: an export must be one pass of the lane on C1 + pitch")

        // The ruler's line.
        check(SequencerSteps.position(songBeat: 1.5, settings: s, region: r0) == 6 && SequencerSteps.position(songBeat: 17, settings: s, region: r0) == nil,
              "R SEQ STEPS: the ruler must follow the song inside the pattern")
        check(SequencerSteps.barStart(13.5, beatsPerBar: 4) == 12 && SequencerSteps.noteName(24) == "C1" && SequencerSteps.noteName(60) == "C4",
              "R SEQ STEPS: bar lines and note names")

        // Save / open, and the first stacks' settings.
        var saved = s
        saved.swingOn = true
        saved.kitID = "trap-a"
        saved.patternName = "TEST"
        if let data = try? JSONEncoder().encode(saved), let back = try? JSONDecoder().decode(SequencerSettings.self, from: data) {
            check(back == saved, "R SEQ STEPS: settings must survive save and open")
        } else { check(false, "R SEQ STEPS: settings must encode") }
        let old = Data(#"{"steps":32,"rate":"1/16","patternStartBeat":4,"swing":0.2}"#.utf8)
        if let back = try? JSONDecoder().decode(SequencerSettings.self, from: old) {
            check(back.bars == 2 && back.patternStartBeat == 4 && back.swingOn && back.swing == 0.2, "R SEQ STEPS: the first stacks' settings must open")
        } else { check(false, "R SEQ STEPS: old settings must decode") }
        if let data = try? JSONEncoder().encode(lane), let back = try? JSONDecoder().decode(DrumLane.self, from: data) {
            check(back == lane, "R SEQ STEPS: a lane must survive save and open")
        } else { check(false, "R SEQ STEPS: a lane must encode") }
        // The Step Sequencer window: bars past the pattern, growing it, copying bars 1–2 forward.
        var two = DrumLane(pad: .snare)
        two.steps[4] = DrumStep(on: true, velocity: 90)
        two.steps[20] = DrumStep(on: true, velocity: 80, pitch: 3)
        two.steps[40] = DrumStep(on: true)              // stale, past a 2-bar pattern
        let shownTwo = SequencerSteps.shown(two, patternSteps: 32, first: 0, count: 64)
        check(shownTwo.count == 64 && shownTwo[4].on && shownTwo[20].on && !shownTwo[40].on,
              "R SEQ WINDOW: bars 3–4 of a 2-bar pattern must show empty")
        check(SequencerSteps.shown(two, patternSteps: 64, first: 32, count: 32)[8].on, "R SEQ WINDOW: a 4-bar pattern's bars 3–4 must show its notes")
        check(SequencerSteps.barsToFit(step: 3) == 1 && SequencerSteps.barsToFit(step: 17) == 2 && SequencerSteps.barsToFit(step: 33) == 4 && SequencerSteps.barsToFit(step: 63) == 4,
              "R SEQ WINDOW: a step in bar 2 makes 2 bars, in bar 3 or 4 makes 4 bars")
        let grownTwo = SequencerSteps.grown(two, from: 32, to: 64)
        check(grownTwo.steps[4].on && grownTwo.steps[20].on && !grownTwo.steps[40].on, "R SEQ WINDOW: growing the pattern must clear what was past it")
        let copied = SequencerSteps.copiedForward(two, patternSteps: 32)
        check(copied.steps[36] == two.steps[4] && copied.steps[52] == two.steps[20] && !copied.steps[40].on && copied.steps[4] == two.steps[4],
              "R SEQ WINDOW: COPY must put bars 1–2 on bars 3–4 exactly")
        var oneBar = DrumLane()
        oneBar.steps[0] = DrumStep(on: true)
        oneBar.steps[20] = DrumStep(on: true)                // stale, past a 1-bar pattern
        let copiedOne = SequencerSteps.copiedForward(oneBar, patternSteps: 16)
        check(copiedOne.steps[16].on && copiedOne.steps[32].on && copiedOne.steps[48].on && copiedOne.litCount == 4,
              "R SEQ WINDOW: COPY on a 1-bar pattern must repeat its bar through bars 2–4")
        // The window's sideways view: keys keep their size; the view scrolls through the bars.
        let two2 = SequencerViewport(available: 32 * SequencerViewport.keyWidth, scroll: 0)
        check(two2.visibleSteps == 0..<32 && two2.barsText == "BARS 1–2" && two2.step(at: 23) == 1 && two2.x(ofStep: 2) == 44,
              "R SEQ WINDOW: a 2-bar wide grid must show steps 1–32 at the key size")
        let far = two2.scrolled(by: -10_000)
        check(far.scroll == 32 * SequencerViewport.keyWidth && far.visibleSteps == 32..<64 && far.barsText == "BARS 3–4" && far.step(at: 0) == 32,
              "R SEQ WINDOW: scrolling must stop with step 64 at the right edge")
        check(far.scrolled(by: 10_000).scroll == 0, "R SEQ WINDOW: scrolling back must stop at step 1")
        let wide = SequencerViewport(available: 5000, scroll: 300)
        check(wide.width == SequencerViewport.contentWidth && wide.scroll == 0 && wide.visibleSteps == 0..<64,
              "R SEQ WINDOW: a window wider than 4 bars must show all of them at the same key size, unscrolled")
        let narrow = SequencerViewport(available: 10 * SequencerViewport.keyWidth, scroll: 0)
        check(narrow.visibleSteps.count == 10 && narrow.step(at: narrow.width) == nil, "R SEQ WINDOW: a narrow window must show fewer keys, not smaller ones")
        check(SequencerSteps.previewsAddedStep(playing: false) && !SequencerSteps.previewsAddedStep(playing: true),
              "R SEQ PREVIEW: lighting a step must be heard when stopped and silent while playing")
        let partial = Data(#"{"steps":[{"on":true,"velocity":300}],"pad":6}"#.utf8)
        let pl = try? JSONDecoder().decode(DrumLane.self, from: partial)
        check(pl?.steps.count == 64 && pl?.steps[0].velocity == 127 && pl?.pad == .bass808, "R SEQ STEPS: a short or out-of-range lane must open padded and clamped")
    }
}
