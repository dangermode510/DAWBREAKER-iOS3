// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

// MARK: - Self-test: the piano roll's ⌘S expression window (Model/NoteExpression.swift)
//
// Pure rules only, so it also runs on Linux (tools/expression/check.sh).

enum NoteExpressionSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        func chord(at beat: Double, _ pitches: [Int], length: Double = 2, velocity: Int = 100) -> [MidiNote] {
            pitches.map { MidiNote(pitch: $0, startBeats: beat, lengthBeats: length, velocity: velocity) }
        }
        let a = chord(at: 0, [60, 64, 67, 72]), b = chord(at: 4, [60, 64, 67, 72])
        let notes = a + b
        let all = Set(notes.map(\.id))
        func go(_ s: NoteExpressionSettings, _ ns: [MidiNote] = notes, targets: Set<UUID>? = nil, grid: Double = 0.25) -> [MidiNote] {
            NoteExpression.apply(s, to: ns, targets: targets ?? Set(ns.map(\.id)), beatsPerSecond: 2, swingGrid: grid, songOffset: 0)
        }
        func byID(_ ns: [MidiNote]) -> [UUID: MidiNote] { Dictionary(ns.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }) }
        // A note the edit lost reads as this one, which fails every check instead of stopping the run.
        let missing = MidiNote(pitch: 0, startBeats: -999, lengthBeats: 0, velocity: 0)

        check(go(.neutral) == notes, "R EXPRESSION: neutral settings must leave the notes alone")
        check(NoteExpression.chords(notes).map(\.count) == [4, 4], "R EXPRESSION: notes starting together must make one chord")

        // START Time: a downstroke, lowest first, spread over strength × 1 beat.
        var s = NoteExpressionSettings.neutral
        s.startTimeStrength = 0.5
        let strum = byID(go(s))
        let starts = a.map { strum[$0.id, default: missing].startBeats }
        check(starts == starts.sorted() && abs(starts[0]) < 1e-9 && abs(starts[3] - 0.5) < 1e-9,
              "R EXPRESSION: START Time must strum lowest to highest over half a beat (got \(starts))")
        check(abs(strum[a[3].id, default: missing].lengthBeats - 2) < 1e-9, "R EXPRESSION: without Preserve End the strummed note keeps its length")
        check(go(s).count == notes.count && Set(go(s).map(\.id)) == all, "R EXPRESSION: the window must keep every note and its ID")

        // Tension bends the ramp; Preserve End keeps the end.
        s.startTimeTension = 1
        let bent = byID(go(s))
        check(bent[a[1].id, default: missing].startBeats < strum[a[1].id, default: missing].startBeats, "R EXPRESSION: positive tension must bunch the strum early")
        s.startTimeTension = 0
        s.preserveEnd = true
        let kept = byID(go(s))
        check(abs(kept[a[3].id, default: missing].endBeats - 2) < 1e-9 && kept[a[3].id, default: missing].lengthBeats < 2, "R EXPRESSION: Preserve End must keep each note's end")
        s.preserveEnd = false

        // Trigger Ahead: the last note lands on the beat (the rest move earlier; never before 0).
        s.triggerAhead = true
        let ahead = byID(go(s))
        check(abs(ahead[b[3].id, default: missing].startBeats - 4) < 1e-9 && abs(ahead[b[0].id, default: missing].startBeats - 3.5) < 1e-9,
              "R EXPRESSION: Trigger Ahead must land the last note on the beat")
        check(ahead[a[0].id, default: missing].startBeats >= 0, "R EXPRESSION: no note may start before the region")
        s.triggerAhead = false

        // Alternate Direction: the second chord strums high to low.
        s.alternateDirection = true
        let alt = byID(go(s))
        check(alt[b[3].id, default: missing].startBeats < alt[b[0].id, default: missing].startBeats && alt[a[0].id, default: missing].startBeats < alt[a[3].id, default: missing].startBeats,
              "R EXPRESSION: Alternate Direction must strum every second chord upwards")
        s.alternateDirection = false

        // Velocity ramp: later notes softer, the first untouched.
        s.velocityStrength = 1
        let vel = byID(go(s))
        check(vel[a[0].id, default: missing].velocity == 100 && vel[a[3].id, default: missing].velocity == 20 && vel[a[1].id, default: missing].velocity < 100,
              "R EXPRESSION: the velocity ramp must soften later notes (got \(vel[a[3].id, default: missing].velocity))")
        s.startOn = false
        let off = byID(go(s))
        check(off[a[3].id, default: missing].velocity == 100 && abs(off[a[3].id, default: missing].startBeats) < 1e-9, "R EXPRESSION: START off must stop its time and velocity")
        s = .neutral

        // END Time: the first-struck note rings longest.
        s.endOn = true; s.endTimeStrength = 0.5
        let end = byID(go(s))
        check(abs(end[a[0].id, default: missing].endBeats - 2) < 1e-9 && abs(end[a[3].id, default: missing].endBeats - 1.5) < 1e-9, "R EXPRESSION: END Time must let the notes go in turn")
        s = .neutral

        // Strum / Flam in ms: 2 beats a second, so 100 ms = 0.2 beat.
        s.strumMs = 100
        check(abs(byID(go(s))[a[3].id, default: missing].startBeats - 0.2) < 1e-9, "R EXPRESSION: Strum in ms must follow the tempo")
        s = .neutral; s.flamMs = 50
        let flam = byID(go(s))
        check(abs(flam[a[0].id, default: missing].startBeats) < 1e-9 && abs(flam[a[1].id, default: missing].startBeats - 0.1) < 1e-9 && abs(flam[a[3].id, default: missing].startBeats - 0.1) < 1e-9,
              "R EXPRESSION: Flam must land every note after the first a fixed time behind it")
        check(go(s).count == notes.count, "R EXPRESSION: Flam on chords must not add notes")
        // A lone note is left alone by Flam: no grace note, nothing added.
        let hits = [MidiNote(pitch: 36, startBeats: 1, lengthBeats: 0.5, velocity: 100),
                    MidiNote(pitch: 38, startBeats: 2, lengthBeats: 0.5, velocity: 80)]
        check(go(s, hits) == hits, "R EXPRESSION: Flam must not add a note to (or move) a lone note (got \(go(s, hits).count) notes)")
        // Flam Velocity: changes the trailed notes' own velocity, never adds a copy.
        s.flamVelocity = 0.5
        let fv = go(s), fvb = byID(fv)
        check(fv.count == notes.count && Set(fv.map(\.id)) == all && fvb[a[0].id, default: missing].velocity == 100
              && fvb[a[1].id, default: missing].velocity == 50 && fvb[a[3].id, default: missing].velocity == 50,
              "R EXPRESSION: Flam Velocity must soften the flammed notes themselves, first note untouched, no copies")
        check(go(s, hits) == hits, "R EXPRESSION: Flam Velocity must leave a lone note alone and add nothing")
        s.flamMs = 0
        check(go(s) == notes, "R EXPRESSION: Flam Velocity does nothing while Flam is 0")
        s.flamMs = 50; s.flamVelocity = 1
        check(byID(go(s))[a[2].id, default: missing].velocity == 100, "R EXPRESSION: Flam Velocity 100 % keeps the velocity")
        // Every whole percent 1…100 does something: 127 velocity, each step a different (never lower-clamped) result.
        let loud = chord(at: 0, [60, 64], velocity: 127)
        let steps = (1...100).map { pct -> Int in
            s.flamVelocity = Double(pct) / 100
            return byID(go(s, loud))[loud[1].id, default: missing].velocity
        }
        check(NoteExpressionSettings.flamVelocityRange.lowerBound == 0.01 && steps.first == 1 && steps.last == 127
              && zip(steps, steps.dropFirst()).allSatisfy { $0 < $1 },
              "R EXPRESSION: Flam Velocity must work at every value from 1 % to 100 % (got \(steps.first ?? -1)…\(steps.last ?? -1))")
        s.flamVelocity = 1
        s = .neutral

        // Humanize: within ± the amount, the same every time.
        s.humanizeMs = 20
        let h1 = go(s), h2 = go(s)
        check(h1 == h2, "R EXPRESSION: Humanize must give a note the same nudge on every preview")
        check(zip(notes, h1).allSatisfy { abs($1.startBeats - $0.startBeats) <= 0.04 + 1e-9 || $0.startBeats == 0 },
              "R EXPRESSION: Humanize must stay within its ms")
        check(zip(notes, h1).contains { $1.startBeats != $0.startBeats }, "R EXPRESSION: Humanize must move notes")
        s = .neutral

        // Swing: the off-step moves late, the on-step stays.
        check(abs(NoteExpression.swing(0.25, grid: 0.25, percent: 66) - 0.33) < 1e-9 && NoteExpression.swing(0.5, grid: 0.25, percent: 66) == 0.5
              && NoteExpression.swing(0.25, grid: 0.25, percent: 50) == 0.25, "R EXPRESSION: Swing must push every second step late")
        let line = (0..<4).map { MidiNote(pitch: 60, startBeats: Double($0) * 0.25, lengthBeats: 0.2) }
        s.swingPercent = 75
        let sw = go(s, line)
        check(abs(sw[1].startBeats - 0.375) < 1e-9 && abs(sw[2].startBeats - 0.5) < 1e-9, "R EXPRESSION: Swing must move the notes of a line")
        s = .neutral

        // Chop Chords: a long chord ends where the next begins.
        let long = chord(at: 0, [60, 64], length: 8) + chord(at: 4, [62, 65], length: 1)
        s.chopChords = true
        let chop = go(s, long)
        check(chop.prefix(2).allSatisfy { abs($0.endBeats - 4) < 1e-9 }, "R EXPRESSION: Chop Chords must end a chord at the next")
        s = .neutral

        // Only the targets move.
        s.startTimeStrength = 1
        let partial = byID(go(s, notes, targets: Set(a.map(\.id))))
        check(b.allSatisfy { partial[$0.id] == $0 }, "R EXPRESSION: notes outside the selection must stay put")
        check(NoteExpression.curve(0.5, tension: 0) == 0.5 && NoteExpression.curve(1, tension: 1) == 1, "R EXPRESSION: the ramp must run 0 to 1")

        // Every control, at every setting, moved again and again: the notes are only changed in
        // place. Same count, same IDs, same pitches, never a new or doubled note; unselected notes untouched.
        let mixed = notes + hits + line + [MidiNote(pitch: 50, startBeats: 9, lengthBeats: 1, velocity: 90)]
        let picked = Set(mixed.prefix(9).map(\.id))
        let controls: [(String, (inout NoteExpressionSettings, Double) -> Void)] = [
            ("START Time", { $0.startTimeStrength = $1 }), ("START Tension", { $0.startTimeStrength = 0.5; $0.startTimeTension = $1 * 2 - 1 }),
            ("Velocity", { $0.velocityStrength = $1 }), ("Velocity Tension", { $0.velocityStrength = 0.5; $0.velocityTension = $1 * 2 - 1 }),
            ("START switch", { $0.startTimeStrength = 0.5; $0.startOn = $1 < 0.5 }),
            ("END Time", { $0.endOn = true; $0.endTimeStrength = $1 }), ("END Tension", { $0.endOn = true; $0.endTimeStrength = 0.5; $0.endTimeTension = $1 * 2 - 1 }),
            ("Preserve End", { $0.startTimeStrength = 0.5; $0.preserveEnd = $1 > 0.5 }), ("Trigger Ahead", { $0.startTimeStrength = 0.5; $0.triggerAhead = $1 > 0.5 }),
            ("Chop Chords", { $0.chopChords = $1 > 0.5 }), ("Alternate Direction", { $0.startTimeStrength = 0.5; $0.alternateDirection = $1 > 0.5 }),
            ("Humanize", { $0.humanizeMs = $1 * NoteExpressionSettings.humanizeRange.upperBound }),
            ("Strum", { $0.strumMs = $1 * NoteExpressionSettings.strumRange.upperBound }),
            ("Flam", { $0.flamMs = $1 * NoteExpressionSettings.flamRange.upperBound }),
            ("Flam Velocity", { $0.flamMs = 30; $0.flamVelocity = 0.01 + $1 * 0.99 }),
            ("Swing", { $0.swingPercent = 50 + $1 * 25 }),
            ("Everything", { $0.startTimeStrength = $1; $0.velocityStrength = $1; $0.endOn = true; $0.endTimeStrength = $1; $0.chopChords = true
                             $0.humanizeMs = $1 * 50; $0.strumMs = $1 * 200; $0.flamMs = $1 * 60; $0.flamVelocity = 1 - $1 * 0.99; $0.swingPercent = 50 + $1 * 25 }),
        ]
        func same(_ out: [MidiNote], _ base: [MidiNote]) -> Bool {
            out.count == base.count && out.map(\.id) == base.map(\.id) && out.map(\.pitch) == base.map(\.pitch)
                && zip(out, base).allSatisfy { picked.contains($1.id) || $0 == $1 }
        }
        for (name, set) in controls {
            var live = mixed, ok = true, sweeps = 0
            for step in [0.1, 0.4, 1.0, 0.0, 0.7, 0.7, 1.0, 0.25] {      // knob dragged up, down, back, held
                var c = NoteExpressionSettings.neutral
                set(&c, step)
                let out = NoteExpression.apply(c, to: mixed, targets: picked, beatsPerSecond: 2, swingGrid: 0.25, songOffset: 0)
                live = NoteExpression.inPlace(out, onto: live)
                ok = ok && same(out, mixed) && same(live, mixed)
                sweeps += 1
            }
            check(ok && sweeps == 8, "R EXPRESSION: \(name) must only change the selected notes in place, never add one (got \(live.count) of \(mixed.count))")
        }
        // Accept, then open the window again on the result and move the controls again: still no new notes.
        var again = mixed
        for _ in 0..<5 {
            var c = NoteExpressionSettings.neutral
            c.flamMs = 40; c.humanizeMs = 20; c.strumMs = 60
            again = NoteExpression.inPlace(NoteExpression.apply(c, to: again, targets: picked, beatsPerSecond: 2, swingGrid: 0.25, songOffset: 0), onto: again)
        }
        check(again.count == mixed.count && Set(again.map(\.id)) == Set(mixed.map(\.id)), "R EXPRESSION: reopening and shaping again must never stack notes")
        // A note drawn or deleted in the roll while the window is open stays drawn / deleted on the next move.
        let drawn = MidiNote(pitch: 80, startBeats: 3, lengthBeats: 1)
        var s2 = NoteExpressionSettings.neutral; s2.startTimeStrength = 0.3
        let shaped = NoteExpression.apply(s2, to: mixed, targets: picked, beatsPerSecond: 2, swingGrid: 0.25, songOffset: 0)
        let roll = NoteExpression.inPlace(shaped, onto: Array(mixed.dropFirst()) + [drawn])
        check(roll.count == mixed.count && roll.last == drawn && !roll.contains { $0.id == mixed[0].id },
              "R EXPRESSION: a control move must not bring back a deleted note or wipe a newly drawn one")

        // The window: moves, resizes, stays in the workspace, reflows to its width.
        typealias G = ExpressionWindowGeometry
        let ws = CGSize(width: 1180, height: 640)
        let df = G.defaultFrame(in: ws)
        check(CGRect(origin: .zero, size: ws).contains(df) && G.flow(for: df.width - 2 * G.edge) == .wide,
              "R EXPRESSION WINDOW: it must open inside the workspace, wide enough for Start | End | Expression")
        let small = G.defaultFrame(in: CGSize(width: 500, height: 200))
        check(small.width <= 500 && small.height <= 200, "R EXPRESSION WINDOW: on a small workspace it must open no bigger than it")
        let moved = G.dragged(df, handle: .move, by: CGSize(width: 5000, height: -5000), in: ws)
        check(moved.size == df.size && moved.maxX == ws.width && moved.minY == 0, "R EXPRESSION WINDOW: a move must keep its size and stay inside")
        let tiny = G.dragged(df, handle: .corner, by: CGSize(width: -3000, height: -3000), in: ws)
        check(tiny.size == G.minimumSize && tiny.origin == df.origin, "R EXPRESSION WINDOW: a resize must stop at the minimum size")
        let leftDragged = G.dragged(df, handle: .left, by: CGSize(width: -40, height: 0), in: ws)
        check(leftDragged.maxX == df.maxX && leftDragged.width == df.width + 40, "R EXPRESSION WINDOW: the left edge must resize with the right edge kept")
        let taller = G.dragged(df, handle: .bottom, by: CGSize(width: 0, height: 100), in: ws)
        check(taller.height == min(df.height + 100, ws.height - df.minY) && taller.width == df.width, "R EXPRESSION WINDOW: the bottom edge must resize down")
        let three = 2 * G.sideColumn + G.expressionColumn + 2 * G.gap
        check(G.flow(for: three) == .wide && G.flow(for: three - 1) == .two && G.flow(for: 2 * G.sideColumn + G.gap) == .two
              && G.flow(for: 2 * G.sideColumn + G.gap - 1) == .one && G.flow(for: G.minimumSize.width - 2 * G.edge) == .one,
              "R EXPRESSION WINDOW: the controls must reflow wide → two columns → one as it narrows")
        let cols = G.wideColumns(three + 100)
        check(abs(2 * cols.side + cols.expression + 2 * G.gap - (three + 100)) < 1e-6 && cols.side > G.sideColumn,
              "R EXPRESSION WINDOW: wide columns must grow to fill the window")
        check(G.minimumSize.width - 2 * G.edge >= G.sideColumn, "R EXPRESSION WINDOW: the narrowest window must still fit a knob row")
    }
}
