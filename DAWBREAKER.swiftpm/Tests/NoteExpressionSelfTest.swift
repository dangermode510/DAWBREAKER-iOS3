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
        func byID(_ ns: [MidiNote]) -> [UUID: MidiNote] { Dictionary(uniqueKeysWithValues: ns.map { ($0.id, $0) }) }

        check(go(.neutral) == notes, "R EXPRESSION: neutral settings must leave the notes alone")
        check(NoteExpression.chords(notes).map(\.count) == [4, 4], "R EXPRESSION: notes starting together must make one chord")

        // START Time: a downstroke, lowest first, spread over strength × 1 beat.
        var s = NoteExpressionSettings.neutral
        s.startTimeStrength = 0.5
        let strum = byID(go(s))
        let starts = a.map { strum[$0.id]!.startBeats }
        check(starts == starts.sorted() && abs(starts[0]) < 1e-9 && abs(starts[3] - 0.5) < 1e-9,
              "R EXPRESSION: START Time must strum lowest to highest over half a beat (got \(starts))")
        check(abs(strum[a[3].id]!.lengthBeats - 2) < 1e-9, "R EXPRESSION: without Preserve End the strummed note keeps its length")
        check(go(s).count == notes.count && Set(go(s).map(\.id)) == all, "R EXPRESSION: the window must keep every note and its ID")

        // Tension bends the ramp; Preserve End keeps the end.
        s.startTimeTension = 1
        let bent = byID(go(s))
        check(bent[a[1].id]!.startBeats < strum[a[1].id]!.startBeats, "R EXPRESSION: positive tension must bunch the strum early")
        s.startTimeTension = 0
        s.preserveEnd = true
        let kept = byID(go(s))
        check(abs(kept[a[3].id]!.endBeats - 2) < 1e-9 && kept[a[3].id]!.lengthBeats < 2, "R EXPRESSION: Preserve End must keep each note's end")
        s.preserveEnd = false

        // Trigger Ahead: the last note lands on the beat (the rest move earlier; never before 0).
        s.triggerAhead = true
        let ahead = byID(go(s))
        check(abs(ahead[b[3].id]!.startBeats - 4) < 1e-9 && abs(ahead[b[0].id]!.startBeats - 3.5) < 1e-9,
              "R EXPRESSION: Trigger Ahead must land the last note on the beat")
        check(ahead[a[0].id]!.startBeats >= 0, "R EXPRESSION: no note may start before the region")
        s.triggerAhead = false

        // Alternate Direction: the second chord strums high to low.
        s.alternateDirection = true
        let alt = byID(go(s))
        check(alt[b[3].id]!.startBeats < alt[b[0].id]!.startBeats && alt[a[0].id]!.startBeats < alt[a[3].id]!.startBeats,
              "R EXPRESSION: Alternate Direction must strum every second chord upwards")
        s.alternateDirection = false

        // Velocity ramp: later notes softer, the first untouched.
        s.velocityStrength = 1
        let vel = byID(go(s))
        check(vel[a[0].id]!.velocity == 100 && vel[a[3].id]!.velocity == 20 && vel[a[1].id]!.velocity < 100,
              "R EXPRESSION: the velocity ramp must soften later notes (got \(vel[a[3].id]!.velocity))")
        s.startOn = false
        let off = byID(go(s))
        check(off[a[3].id]!.velocity == 100 && abs(off[a[3].id]!.startBeats) < 1e-9, "R EXPRESSION: START off must stop its time and velocity")
        s = .neutral

        // END Time: the first-struck note rings longest.
        s.endOn = true; s.endTimeStrength = 0.5
        let end = byID(go(s))
        check(abs(end[a[0].id]!.endBeats - 2) < 1e-9 && abs(end[a[3].id]!.endBeats - 1.5) < 1e-9, "R EXPRESSION: END Time must let the notes go in turn")
        s = .neutral

        // Strum / Flam in ms: 2 beats a second, so 100 ms = 0.2 beat.
        s.strumMs = 100
        check(abs(byID(go(s))[a[3].id]!.startBeats - 0.2) < 1e-9, "R EXPRESSION: Strum in ms must follow the tempo")
        s = .neutral; s.flamMs = 50
        let flam = byID(go(s))
        check(abs(flam[a[0].id]!.startBeats) < 1e-9 && abs(flam[a[1].id]!.startBeats - 0.1) < 1e-9 && abs(flam[a[3].id]!.startBeats - 0.1) < 1e-9,
              "R EXPRESSION: Flam must land every note after the first a fixed time behind it")
        check(go(s).count == notes.count, "R EXPRESSION: Flam on chords must not add notes")
        // A lone note gets a flam stroke: a softer grace note of the same pitch 50 ms (0.1 beat) before it.
        let hits = [MidiNote(pitch: 36, startBeats: 1, lengthBeats: 0.5, velocity: 100),
                    MidiNote(pitch: 38, startBeats: 2, lengthBeats: 0.5, velocity: 80)]
        let flammed = go(s, hits)
        let grace1 = flammed.first { $0.id == NoteExpression.graceID(hits[0].id) }
        check(flammed.count == 4 && grace1 != nil, "R EXPRESSION: Flam must give a lone note a grace note (got \(flammed.count) notes)")
        if let g = grace1 {
            check(g.pitch == 36 && abs(g.startBeats - 0.9) < 1e-9 && abs(g.endBeats - 1) < 1e-9 && g.velocity == 60,
                  "R EXPRESSION: the grace note must be the same pitch, Flam ms before, ending on the hit, softer")
        }
        check(byID(flammed)[hits[0].id] == hits[0], "R EXPRESSION: Flam must leave a lone note itself where it was")
        check(flammed == go(s, hits), "R EXPRESSION: grace notes must keep the same ID on every preview")
        s.flamVelocity = 1
        check(go(s, hits).first { $0.id == NoteExpression.graceID(hits[1].id) }?.velocity == 80,
              "R EXPRESSION: Flam Velocity must set the grace note's velocity")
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
        let lefted = G.dragged(df, handle: .left, by: CGSize(width: -40, height: 0), in: ws)
        check(lefted.maxX == df.maxX && lefted.width == df.width + 40, "R EXPRESSION WINDOW: the left edge must resize with the right edge kept")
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
