// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: a MIDI region's Quantize and playback rows (Model/RegionQuantize.swift), R REGION QUANTIZE
//
// Every grid's step, swing, Q-Strength, Q-Range, Q-Flam, Q-Velocity, Q-Length, Classic and Smart,
// Transpose / Velocity / Dynamics / Gate Time / Delay, the plan built through them, old songs,
// and that the stored notes never change. Pure enough to run on Linux: tools/regionquantize/check.sh.

enum RegionQuantizeSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        grids(check)
        quantize(check)
        values(check)
        playback(check)
        plan(check)
        saved(check)
    }

    private static func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-6 }

    private static func region(_ notes: [MidiNote], start: Double = 0) -> Region {
        var r = Region(kind: .midi, name: "Q", startBeats: start, lengthBeats: 16)
        r.notes = notes
        return r
    }

    private static func grids(_ check: (Bool, String) -> Void) {
        let all = QuantizeGrid.allCases
        check(all.count == 31 && QuantizeGrid.groups.flatMap { $0 } == all,
              "R REGION QUANTIZE: the menu lists Off, 7 notes, 7 triplets, 6 + 6 swings and 4 tuplets, in order")
        check(Set(all.map(\.label)).count == all.count && QuantizeGrid.off.stepBeats == nil
              && all.dropFirst().allSatisfy { ($0.stepBeats ?? 0) > 0 },
              "R REGION QUANTIZE: every grid has its own name and a step (Off has none)")
        check(near(QuantizeGrid.note16.stepBeats!, 0.25) && near(QuantizeGrid.triplet8.stepBeats!, 1.0 / 3)
              && near(QuantizeGrid.triplet128.stepBeats!, 1.0 / 48) && near(QuantizeGrid.tuplet5of4.stepBeats!, 0.8)
              && near(QuantizeGrid.tuplet5of8.stepBeats!, 0.4) && near(QuantizeGrid.tuplet7.stepBeats!, 1.0 / 7)
              && near(QuantizeGrid.tuplet9.stepBeats!, 1.0 / 9) && near(QuantizeGrid.note1.stepBeats!, 4),
              "R REGION QUANTIZE: steps — 1/16 = a quarter beat, 1/8 triplet = a third, 5-Tuplet/4 = 4/5, 7- and 9-Tuplet per beat")
        let swings: [QuantizeGrid] = [.swing16A, .swing16B, .swing16C, .swing16D, .swing16E, .swing16F]
        check(swings.map(\.baseSwing) == [50, 54, 58, 62, 66, 71] && QuantizeGrid.swing8F.baseSwing == 71
              && QuantizeGrid.note16.baseSwing == 50,
              "R REGION QUANTIZE: Swing A is straight and B–F swing later and later")
    }

    private static func quantize(_ check: (Bool, String) -> Void) {
        let loose = [MidiNote(pitch: 60, startBeats: 0.07, lengthBeats: 0.2, velocity: 100),
                     MidiNote(pitch: 62, startBeats: 0.31, lengthBeats: 0.2, velocity: 80),
                     MidiNote(pitch: 64, startBeats: 0.46, lengthBeats: 0.2, velocity: 60)]
        var p = RegionParameters()
        check(RegionQuantize.apply(loose, base: 0, p) == loose, "R REGION QUANTIZE: Off plays the notes exactly as stored")
        p.quantize = .note16
        let q = RegionQuantize.apply(loose, base: 0, p)
        check(near(q[0].startBeats, 0) && near(q[1].startBeats, 0.25) && near(q[2].startBeats, 0.5)
              && q.map(\.id) == loose.map(\.id) && near(q[1].lengthBeats, 0.2),
              "R REGION QUANTIZE: 1/16 puts every start on its nearest 1/16 and keeps lengths and IDs")
        // The grid is the song's: a region starting at beat 3.1 lines its notes up with the song's 1/4s.
        let shifted = RegionQuantize.apply([MidiNote(pitch: 60, startBeats: 0.6, lengthBeats: 1)], base: 3.1, { var x = RegionParameters(); x.quantize = .note4; return x }())
        check(near(shifted[0].startBeats + 3.1, 4), "R REGION QUANTIZE: the grid is the song's grid, wherever the region starts")
        p.qStrength = 50
        check(near(RegionQuantize.apply(loose, base: 0, p)[0].startBeats, 0.035), "R REGION QUANTIZE: Q-Strength 50 % moves a note half way")
        p.qStrength = 100
        p.qRange = 60          // ticks: only notes within 60 ticks (1/16 beat) of a line move
        let ranged = RegionQuantize.apply(loose, base: 0, p)
        check(near(ranged[0].startBeats, 0.07) && near(ranged[1].startBeats, 0.25) && near(ranged[2].startBeats, 0.5),
              "R REGION QUANTIZE: a positive Q-Range moves only notes already near the grid")
        p.qRange = -60
        let far = RegionQuantize.apply(loose, base: 0, p)
        check(near(far[0].startBeats, 0) && near(far[1].startBeats, 0.31) && near(far[2].startBeats, 0.46),
              "R REGION QUANTIZE: a negative Q-Range moves only notes far from the grid")
        p.qRange = 0
        // Swing: 1/16 Swing F puts the off 16th 42 % of a step late; Q-Swing adds to it.
        let off = [MidiNote(pitch: 60, startBeats: 0.26, lengthBeats: 0.1)]
        p.quantize = .swing16F
        check(near(RegionQuantize.apply(off, base: 0, p)[0].startBeats, 0.25 + 0.42 * 0.25),
              "R REGION QUANTIZE: 1/16 Swing F lands the off 16th late")
        p.quantize = .note16; p.qSwing = 75
        check(near(RegionQuantize.apply(off, base: 0, p)[0].startBeats, 0.375), "R REGION QUANTIZE: Q-Swing 75 % on 1/16 swings by half a step")
        p.qSwing = 50
        // Triplets and tuplets.
        p.quantize = .triplet8
        check(near(RegionQuantize.apply([MidiNote(pitch: 60, startBeats: 0.30, lengthBeats: 0.1)], base: 0, p)[0].startBeats, 1.0 / 3),
              "R REGION QUANTIZE: 1/8 Triplet lands on the third of a beat")
        p.quantize = .tuplet5of4
        check(near(RegionQuantize.apply([MidiNote(pitch: 60, startBeats: 1.7, lengthBeats: 0.1)], base: 0, p)[0].startBeats, 1.6),
              "R REGION QUANTIZE: 5-Tuplet/4 lands on fifths of a bar")
        // Smart: a strummed chord moves together (its spread kept); a note within a tenth of a step stays.
        let strum = [MidiNote(pitch: 60, startBeats: 1.10, lengthBeats: 1), MidiNote(pitch: 64, startBeats: 1.115, lengthBeats: 1),
                     MidiNote(pitch: 67, startBeats: 1.13, lengthBeats: 1), MidiNote(pitch: 72, startBeats: 2.01, lengthBeats: 1)]
        p.quantize = .note4; p.qAlgorithm = .smart
        let smart = RegionQuantize.apply(strum, base: 0, p)
        check(near(smart[0].startBeats, 1) && near(smart[1].startBeats, 1.015) && near(smart[2].startBeats, 1.03) && near(smart[3].startBeats, 2.01),
              "R REGION QUANTIZE: Smart moves a strum as one and leaves near-grid notes as played")
        p.qAlgorithm = .classic
        let classic = RegionQuantize.apply(strum, base: 0, p)
        check(classic.allSatisfy { near($0.startBeats, 1) || near($0.startBeats, 2) }, "R REGION QUANTIZE: Classic puts every note on its line")
        // Flam: a chord on one line spreads low to high (positive) or high to low (negative).
        p.qFlam = 96
        let flam = RegionQuantize.apply(strum, base: 0, p)
        check(near(flam[0].startBeats, 1) && near(flam[1].startBeats, 1.1) && near(flam[2].startBeats, 1.2) && near(flam[3].startBeats, 2),
              "R REGION QUANTIZE: Q-Flam spreads a chord upwards by its ticks")
        p.qFlam = -96
        let down = RegionQuantize.apply(strum, base: 0, p)
        check(near(down[2].startBeats, 1) && near(down[0].startBeats, 1.2), "R REGION QUANTIZE: a negative Q-Flam spreads it downwards")
        p.qFlam = 0
        // Q-Velocity and Q-Length.
        p.quantize = .note16; p.qVelocity = 100
        let even = RegionQuantize.apply(loose, base: 0, p)
        check(even.allSatisfy { $0.velocity == 80 }, "R REGION QUANTIZE: Q-Velocity 100 % evens every velocity to the average")
        p.qVelocity = -50
        let wide = RegionQuantize.apply(loose, base: 0, p)
        check(wide[0].velocity == 110 && wide[2].velocity == 50, "R REGION QUANTIZE: a negative Q-Velocity spreads the velocities")
        p.qVelocity = 0; p.qLength = 100
        let long = RegionQuantize.apply(loose, base: 0, p)
        check(near(long[0].lengthBeats, 0.25) && near(long[1].lengthBeats, 0.25), "R REGION QUANTIZE: Q-Length 100 % ends every note on the grid")
    }

    private static func values(_ check: (Bool, String) -> Void) {
        // Every Q-value is heard somewhere across its range (each one changes the result).
        let notes = (0..<16).map { i in MidiNote(pitch: 60 + (i % 3) * 4, startBeats: Double(i / 3) * 0.5 + Double(i % 5) * 0.013, lengthBeats: 0.3, velocity: 40 + i * 5) }
        var base = RegionParameters(); base.quantize = .note8
        let plain = RegionQuantize.apply(notes, base: 0, base)
        let changes: [(String, (inout RegionParameters) -> Void)] = [
            ("Q-Swing", { $0.qSwing = 70 }), ("Q-Strength", { $0.qStrength = 40 }), ("Q-Range", { $0.qRange = 10 }),
            ("Q-Flam", { $0.qFlam = 60 }), ("Q-Velocity", { $0.qVelocity = 60 }), ("Q-Length", { $0.qLength = 80 }),
            ("Q-Algorithm", { $0.qAlgorithm = .smart }),
        ]
        for (name, change) in changes {
            var p = base
            change(&p)
            check(RegionQuantize.apply(notes, base: 0, p) != plain, "R REGION QUANTIZE: \(name) changes how the region plays")
        }
        var p = base
        p.qSwing = 70; p.qFlam = 60
        p.resetQuantizeDetails()
        check(p == base, "R REGION QUANTIZE: Reset Q-Values keeps the grid and resets every Q-value")
    }

    private static func playback(_ check: (Bool, String) -> Void) {
        let notes = [MidiNote(pitch: 60, startBeats: 0, lengthBeats: 1, velocity: 100), MidiNote(pitch: 126, startBeats: 1, lengthBeats: 1, velocity: 30)]
        var p = RegionParameters()
        p.transpose = 2
        let t = RegionQuantize.apply(notes, base: 0, p)
        check(t.count == 1 && t[0].pitch == 62, "R REGION QUANTIZE: Transpose moves the pitch; a note pushed past 127 does not play")
        p = RegionParameters(); p.dynamics = 200; p.velocity = -10
        let d = RegionQuantize.apply(notes, base: 0, p)
        check(d[0].velocity == 126 && d[1].velocity == 1, "R REGION QUANTIZE: Dynamics scales from 64, then Velocity adds; kept in 1 … 127")
        p = RegionParameters(); p.gateTime = 50
        check(near(RegionQuantize.apply(notes, base: 0, p)[0].lengthBeats, 0.5), "R REGION QUANTIZE: Gate Time 50 % halves the lengths")
        var r = region(notes)
        r.params.delayTicks = 480
        check(near(r.playedNotes()[0].startBeats, 0.5) && r.notes == notes, "R REGION QUANTIZE: Delay plays the region later; the stored notes never change")
    }

    private static func plan(_ check: (Bool, String) -> Void) {
        var r = region([MidiNote(pitch: 60, startBeats: 0.1, lengthBeats: 0.5, velocity: 90)], start: 4)
        r.params.quantize = .note4
        r.params.transpose = 12
        r.params.delayTicks = 240
        let plan = MidiPlan.build(regions: [r])
        let on = plan.events.first { $0.velocity > 0 }
        check(on.map { near($0.beat, 4.25) && $0.pitch == 72 } == true,
              "R REGION QUANTIZE: playback hears the quantized, transposed, delayed note")
        let joined = r.playedNotes()
        check(joined.count == 1 && near(joined[0].startBeats, 4.25) && joined[0].pitch == 72,
              "R REGION QUANTIZE: Join hears the same as playback")
        var looped = r
        looped.looped = true; looped.loopLengthBeats = 2; looped.lengthBeats = 8
        let ons = MidiPlan.build(regions: [looped]).events.filter { $0.velocity > 0 }.map(\.beat)
        check(ons.count == 4 && near(ons[1], 6.25), "R REGION QUANTIZE: every loop repeat plays quantized")
    }

    private static func saved(_ check: (Bool, String) -> Void) {
        var r = region([MidiNote(pitch: 60, startBeats: 0.1, lengthBeats: 0.5)])
        r.params.quantize = .swing8C; r.params.qFlam = -30; r.params.qAlgorithm = .smart; r.params.gateTime = 80
        let back = (try? JSONEncoder().encode(r)).flatMap { try? JSONDecoder().decode(Region.self, from: $0) }
        check(back == r, "R REGION QUANTIZE: a region's Quantize and playback rows save and load")
        let old = #"{"kind":"midi","name":"Old","startBeats":0,"lengthBeats":4}"#.data(using: .utf8)!
        check((try? JSONDecoder().decode(Region.self, from: old))?.params.isNeutral == true,
              "R REGION QUANTIZE: an old song's regions open with Quantize Off and every row neutral")
        let wild = #"{"quantize":"nonsense","qSwing":900,"dynamics":1}"#.data(using: .utf8)!
        let w = try? JSONDecoder().decode(RegionParameters.self, from: wild)
        check(w?.quantize == .off && w?.qSwing == 100 && w?.dynamics == 25, "R REGION QUANTIZE: unknown or out-of-range values load safely")
    }
}
