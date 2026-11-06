// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: a sequencer stack's steps (pure, Model/SequencerSteps.swift)
//
// Uses only SequencerSteps, Region and MidiNote, so tools/sequencer/check.sh runs it on Linux.

enum SequencerStepsSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        let s = SequencerSettings()                    // 16 × 1/16 from bar 1
        check(s.patternLengthBeats == 4, "R SEQ STEPS: 16 steps of 1/16 must be one bar of 4/4")

        // A new row region: at the pattern, four bars, looping the pattern.
        let r0 = SequencerSteps.newRegion(name: "KICK", settings: s, beatsPerBar: 4, nextRegionStart: nil)
        check(r0.startBeats == 0 && r0.lengthBeats == 16 && r0.looped && r0.loopLengthBeats == 4,
              "R SEQ STEPS: a new row region must loop the pattern over four bars")
        let short = SequencerSteps.newRegion(name: "KICK", settings: s, beatsPerBar: 4, nextRegionStart: 6)
        check(short.lengthBeats == 6, "R SEQ STEPS: a new row region must stop at the row's next region")

        // Lighting steps writes notes at the steps' beats on the row's pitch.
        var r = SequencerSteps.setting(true, steps: [0, 4, 8, 12], pitch: 24, velocity: 100, settings: s, region: r0)
        check(r.notes.count == 4 && Set(r.notes.map(\.startBeats)) == [0, 1, 2, 3] && r.notes.allSatisfy { $0.pitch == 24 && $0.lengthBeats == 0.25 },
              "R SEQ STEPS: four-on-the-floor must be notes on beats 1 to 4 at C1, a step long")
        let cells = SequencerSteps.cells(pitch: 24, settings: s, region: r)
        check(cells[0] == .on(velocity: 100) && cells[1] == .off && cells[12].isOn, "R SEQ STEPS: lit steps must read back as lit")
        check(SequencerSteps.cells(pitch: 26, settings: s, region: r).allSatisfy { $0 == .off }, "R SEQ STEPS: another row's pitch must read as empty")
        r = SequencerSteps.setting(true, steps: [0], pitch: 24, velocity: 50, settings: s, region: r)
        check(r.notes.count == 4, "R SEQ STEPS: lighting a lit step must not double its note")
        r = SequencerSteps.setting(false, steps: [4], pitch: 24, velocity: 1, settings: s, region: r)
        check(r.notes.count == 3 && !SequencerSteps.cells(pitch: 24, settings: s, region: r)[4].isOn, "R SEQ STEPS: clearing a step must remove its note")
        r = SequencerSteps.settingVelocity(40, step: 8, pitch: 24, settings: s, region: r)
        check(SequencerSteps.cells(pitch: 24, settings: s, region: r)[8] == .on(velocity: 40), "R SEQ STEPS: a step's velocity must change")
        // A note played a little off the grid (recorded, nudged) still lights its step.
        var loose = r0
        loose.notes = [MidiNote(pitch: 24, startBeats: 1.08, lengthBeats: 0.2)]
        check(SequencerSteps.cells(pitch: 24, settings: s, region: loose)[4].isOn, "R SEQ STEPS: a note near a step must light that step")
        check(SequencerSteps.clearing(pitch: 24, settings: s, region: r).notes.isEmpty, "R SEQ STEPS: Clear Row must remove every step")

        // The pattern on a later bar of a looping region edits the same loop.
        var at3 = s
        at3.patternStartBeat = 8
        check(SequencerSteps.contentBeat(step: 4, settings: at3, region: r0) == 1, "R SEQ STEPS: bar 3 of a one-bar loop must edit the loop itself")
        // A pattern longer than the loop: the steps past the loop are outside.
        var long = s
        long.steps = 32
        let longCells = SequencerSteps.cells(pitch: 24, settings: long, region: r0)
        check(longCells[15] != .outside && longCells[16] == .outside, "R SEQ STEPS: steps past a shorter loop must show as outside")
        // Past the region's end.
        var near = s
        near.patternStartBeat = 14
        let nearCells = SequencerSteps.cells(pitch: 24, settings: near, region: r0)
        check(nearCells[7] != .outside && nearCells[8] == .outside, "R SEQ STEPS: steps past the region's end must show as outside")
        check(SequencerSteps.patternRegion(in: [r0], at: 16) == nil && SequencerSteps.patternRegion(in: [r0], at: 15.9)?.id == r0.id,
              "R SEQ STEPS: the row's region is the one holding the pattern start")

        // Rate, swing and length: lit steps keep their step numbers.
        let four = SequencerSteps.setting(true, steps: [0, 4, 8, 12], pitch: 24, velocity: 100, settings: s, region: r0)
        var eighth = s
        eighth.rate = .eighth
        let resized = SequencerSteps.resized(four, settings: eighth, nextRegionStart: nil)
        check(resized.loopLengthBeats == 8 && resized.lengthBeats == 16, "R SEQ STEPS: 16 × 1/8 must loop two bars")
        let retimed = SequencerSteps.retimed(pitch: 24, from: s, to: eighth, original: four, resized: resized)
        check(Set(retimed.notes.map(\.startBeats)) == [0, 2, 4, 6], "R SEQ STEPS: a new rate must keep steps 1 5 9 13 on those steps")
        var swung = s
        swung.swing = 0.5
        let odd = SequencerSteps.setting(true, steps: [1, 2], pitch: 24, velocity: 100, settings: s, region: r0)
        let swungRegion = SequencerSteps.retimed(pitch: 24, from: s, to: swung, original: odd, resized: odd)
        check(Set(swungRegion.notes.map(\.startBeats)) == [0.375, 0.5], "R SEQ STEPS: swing must push only every second step late")
        check(SequencerSteps.cells(pitch: 24, settings: swung, region: swungRegion)[1].isOn, "R SEQ STEPS: a swung step must still read as lit")
        var eight = s
        eight.steps = 8
        let cut = SequencerSteps.retimed(pitch: 24, from: s, to: eight, original: four,
                                         resized: SequencerSteps.resized(four, settings: eight, nextRegionStart: nil))
        check(cut.loopLengthBeats == 2 && cut.notes.count == 4, "R SEQ STEPS: a shorter pattern must keep the notes past its end")

        // Step lights follow the song position through the loop.
        check(SequencerSteps.currentStep(songBeat: 0, settings: s, region: r0) == 0, "R SEQ STEPS: the first step must light at the pattern start")
        check(SequencerSteps.currentStep(songBeat: 5.3, settings: s, region: r0) == 5, "R SEQ STEPS: the light must follow the loop's repeats")
        check(SequencerSteps.currentStep(songBeat: 17, settings: s, region: r0) == nil, "R SEQ STEPS: no light after the region")
        check(SequencerSteps.barStart(13.5, beatsPerBar: 4) == 12 && SequencerSteps.noteName(24) == "C1" && SequencerSteps.noteName(60) == "C4",
              "R SEQ STEPS: bar lines and note names")

        // Old projects and odd values decode safely.
        let json = #"{"steps": 200, "swing": 3}"#.data(using: .utf8)!
        let back = try? JSONDecoder().decode(SequencerSettings.self, from: json)
        check(back?.steps == 64 && back?.swing == 0.5 && back?.rate == .sixteenth, "R SEQ STEPS: settings must decode clamped, missing keys at their defaults")
    }
}
