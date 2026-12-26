// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: the cycle's pure rules (Model/CycleRuler.swift), R CYCLE RULER
//
// Pure: no Session, no engine. Also run on Linux by tools/cycle/check.sh, together with the
// record ring's pass counting (Engine/AudioInput.swift › InputRing) for cycle laps.

enum CycleSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        // A 20-points-per-beat map from beat 0: x = beat × 20.
        let ppb = 20.0
        let beatAt: (Double) -> Double = { $0 / ppb }
        let quarter: (Double) -> Double = { max(0, ($0 / 1).rounded() * 1) }        // snap 1/4 (one beat)
        let bar: (Double) -> Double = { max(0, ($0 / 4).rounded() * 4) }            // snap bar
        // The cycle: bars 3–5 (beats 8–16), on screen x 160–320.

        // What a press grabs.
        check(CycleRange.grab(x: 165, x0: 160, x1: 320, beatAt: beatAt, start: 8, end: 16) == .start(offset: 0.25),
              "R CYCLE RULER: a press near the cycle's start must grab the start locator, keeping where it was grabbed")
        check(CycleRange.grab(x: 310, x0: 160, x1: 320, beatAt: beatAt, start: 8, end: 16) == .end(offset: -0.5),
              "R CYCLE RULER: a press near the cycle's end must grab the end locator")
        check(CycleRange.grab(x: 240, x0: 160, x1: 320, beatAt: beatAt, start: 8, end: 16) == .body(offset: 4),
              "R CYCLE RULER: a press inside the band must grab the whole cycle")
        check(CycleRange.grab(x: 500, x0: 160, x1: 320, beatAt: beatAt, start: 8, end: 16) == .empty(anchor: 25),
              "R CYCLE RULER: a press on an empty stretch must start a new cycle there")
        // A narrow band (10 pt): the edges resize and the middle still moves the whole range.
        if case .start(let off) = CycleRange.grab(x: 161, x0: 160, x1: 170, beatAt: beatAt, start: 8, end: 8.5) {
            check(abs(off - 0.05) < 1e-9, "R CYCLE RULER: the grab point on a narrow band must be kept (got \(off))")
        } else {
            check(false, "R CYCLE RULER: on a narrow band the nearer end must be grabbed (start)")
        }
        if case .end = CycleRange.grab(x: 169, x0: 160, x1: 170, beatAt: beatAt, start: 8, end: 8.5) {
            check(true, "")
        } else {
            check(false, "R CYCLE RULER: on a narrow band the nearer end must be grabbed (end)")
        }

        check(CycleRange.grab(x: 165, x0: 160, x1: 170, beatAt: beatAt, start: 8, end: 8.5) == .body(offset: 0.25),
              "R CYCLE RULER: the middle of a short band remains movable even at low zoom")

        // Easier to grab: the ends reach 50 % further, grips 50 % wider, lines 40 % thicker.
        check(CycleRange.grabSlop >= 21 && CycleRange.gripWidth >= 15 && abs(CycleRange.lineWidth - 1.4) < 1e-9,
              "R CYCLE RULER: the cycle's ends must be easy to grab (21 pt reach, 15 pt grips, 1.4 pt lines)")
        if case .start = CycleRange.grab(x: 140, x0: 160, x1: 320, beatAt: beatAt, start: 8, end: 16) {
            check(true, "")
        } else {
            check(false, "R CYCLE RULER: a press 20 pt outside the start must still grab the start")
        }

        // Dragging: move.
        var r = CycleRange.dragged(.body(offset: 4), beat: 13.3, start: 8, end: 16, minLength: 1, snap: quarter)
        check(r.start == 9 && r.end == 17, "R CYCLE RULER: dragging the band must move both locators on the snap, length kept (got \(r))")
        r = CycleRange.dragged(.body(offset: 4), beat: 1, start: 8, end: 16, minLength: 1, snap: quarter)
        check(r.start == 0 && r.end == 8, "R CYCLE RULER: the cycle must never move before the song start, length kept (got \(r))")
        r = CycleRange.dragged(.body(offset: 4), beat: 22.6, start: 8, end: 16, minLength: 4, snap: bar)
        check(r.start == 20 && r.end == 28, "R CYCLE RULER: with Bar snap the band must move in whole bars (got \(r))")

        // Dragging: the start locator.
        r = CycleRange.dragged(.start(offset: 0), beat: 10.2, start: 8, end: 16, minLength: 1, snap: quarter)
        check(r.start == 10 && r.end == 16, "R CYCLE RULER: dragging the start must move only the start, on the snap (got \(r))")
        r = CycleRange.dragged(.start(offset: 0), beat: 30, start: 8, end: 16, minLength: 1, snap: quarter)
        check(r.start == 15 && r.end == 16, "R CYCLE RULER: the start must stop one snap step before the end (got \(r))")
        r = CycleRange.dragged(.start(offset: 0.25), beat: 6.25, start: 8, end: 16, minLength: 1, snap: quarter)
        check(r.start == 6, "R CYCLE RULER: the grab point must be kept (no jump to the finger) (got \(r))")
        r = CycleRange.dragged(.start(offset: 0), beat: -5, start: 8, end: 16, minLength: 1, snap: quarter)
        check(r.start == 0, "R CYCLE RULER: the start must never go before the song start (got \(r))")

        // Dragging: the end locator.
        r = CycleRange.dragged(.end(offset: 0), beat: 21.4, start: 8, end: 16, minLength: 1, snap: quarter)
        check(r.start == 8 && r.end == 21, "R CYCLE RULER: dragging the end must move only the end, on the snap (got \(r))")
        r = CycleRange.dragged(.end(offset: 0), beat: 2, start: 8, end: 16, minLength: 1, snap: quarter)
        check(r.start == 8 && r.end == 9, "R CYCLE RULER: the end must stop one snap step after the start (got \(r))")

        // Drawing a new cycle, either way.
        r = CycleRange.dragged(.empty(anchor: 24), beat: 30.2, start: 8, end: 16, minLength: 1, snap: quarter)
        check(r.start == 24 && r.end == 30, "R CYCLE RULER: dragging right on an empty stretch must draw a new cycle (got \(r))")
        r = CycleRange.dragged(.empty(anchor: 24), beat: 19.9, start: 8, end: 16, minLength: 1, snap: quarter)
        check(r.start == 20 && r.end == 24, "R CYCLE RULER: dragging left on an empty stretch must draw a new cycle too (got \(r))")
        r = CycleRange.dragged(.empty(anchor: 24), beat: 24.1, start: 8, end: 16, minLength: 1, snap: quarter)
        check(r.end - r.start == 1, "R CYCLE RULER: a drawn cycle must be at least one snap step (got \(r))")

        // Minimum length, tap, lines.
        check(CycleRange.minimumLength(snapBeats: 4) == 4 && CycleRange.minimumLength(snapBeats: 0.0625) == 0.25,
              "R CYCLE RULER: the shortest cycle is one snap step, never under a sixteenth")
        check(CycleRange.isTap(distance: 2) && !CycleRange.isTap(distance: 6), "R CYCLE RULER: a press that barely moves is a tap (toggles Cycle)")
        check(CycleRange.linesShown(dragging: true, cycleOn: true) && !CycleRange.linesShown(dragging: false, cycleOn: true),
              "R CYCLE RULER: the locator lines run through the lanes only while the band is dragged")

        // Tape: the band follows the finger exactly while the range lands on the snap.
        var g = CycleRange.glided(.body(offset: 4), beat: 13.3, start: 8, end: 16, minLength: 1)
        check(abs(g.start - 9.3) < 1e-9 && abs(g.end - 17.3) < 1e-9,
              "R CYCLE RULER: a dragged band must glide under the finger (no hop to the grid) (got \(g))")
        g = CycleRange.glided(.end(offset: 0), beat: 8.2, start: 8, end: 16, minLength: 1)
        check(g.start == 8 && g.end == 9, "R CYCLE RULER: a gliding end must still stop at the shortest length (got \(g))")
        g = CycleRange.glided(.body(offset: 4), beat: 1, start: 8, end: 16, minLength: 1)
        check(g.start == 0 && g.end == 8, "R CYCLE RULER: a gliding band must never go before the song start (got \(g))")

        // One press for both bands (cycle row and punch ruler).
        var lp = LocatorPress(x: 240, x0: 160, x1: 320, beatAt: beatAt, span: LocatorSpan(start: 8, end: 16),
                              handMoves: 3, kind: .finger, scrollSeen: false)
        check(lp.grab == .body(offset: 4) && !lp.holdsEnd, "R CYCLE RULER: the shared press must grab like the cycle row")
        check(!lp.track(distance: 2, pressed: .finger, multiTouched: false, scrollActive: false, handMoves: 3) && !lp.moved,
              "R CYCLE RULER: a press inside the tap slop is not a drag yet")
        check(!lp.track(distance: 30, pressed: .finger, multiTouched: false, scrollActive: false, handMoves: 3) && lp.moved && !lp.scroll,
              "R CYCLE RULER: a finger drag is an edit")
        let sp = lp.spans(beat: 13.3, minLength: 1, snap: quarter)
        check(sp.snapped == LocatorSpan(start: 9, end: 17) && abs(sp.shown.start - 9.3) < 1e-9 && abs(sp.shown.end - 17.3) < 1e-9,
              "R CYCLE RULER: a step must give the landed (snapped) range and the shown (finger) range (got \(sp))")
        check(lp.track(distance: 40, pressed: .finger, multiTouched: false, scrollActive: false, handMoves: 4) && lp.scroll,
              "R CYCLE RULER: a press while the view is scrolled by hand turns into a scroll (taken back)")
        check(!lp.track(distance: 50, pressed: .finger, multiTouched: true, scrollActive: true, handMoves: 5),
              "R CYCLE RULER: a press is taken back once only")
        var lpEnd = LocatorPress(x: 318, x0: 160, x1: 320, beatAt: beatAt, span: LocatorSpan(start: 8, end: 16),
                                 handMoves: 0, kind: nil, scrollSeen: false)
        check(lpEnd.holdsEnd, "R CYCLE RULER: a press at an end holds that end")
        check(!lpEnd.track(distance: 10, pressed: .pointer, multiTouched: false, scrollActive: true, handMoves: 9) && lpEnd.kind == .pointer,
              "R CYCLE RULER: a click-and-drag on an end stays an edit")
        var lpScroll = LocatorPress(x: 240, x0: 160, x1: 320, beatAt: beatAt, span: LocatorSpan(start: 8, end: 16),
                                    handMoves: 0, kind: nil, scrollSeen: true)
        check(lpScroll.track(distance: 1, pressed: nil, multiTouched: false, scrollActive: true, handMoves: 0, watchBeforeMove: true),
              "R CYCLE RULER: the bar-number row must see a trackpad scroll before the press moves")

        // A trackpad scroll reaching the ruler is never an edit.
        check(RulerPress.isScroll(pressed: nil, multiTouched: false, scrollSeen: true, viewMoved: true),
              "R CYCLE RULER: a trackpad / mouse-wheel scroll (nothing pressed) must not edit the cycle")
        check(!RulerPress.isScroll(pressed: .pointer, multiTouched: false, scrollSeen: false, viewMoved: false),
              "R CYCLE RULER: a trackpad or mouse click-and-drag on a loop point is an edit")
        check(!RulerPress.isScroll(pressed: .pointer, multiTouched: false, scrollSeen: true, viewMoved: true),
              "R CYCLE RULER: a click-and-drag stays an edit even while a glide or a resting finger moves the view")
        check(!RulerPress.isScroll(pressed: nil, multiTouched: false, scrollSeen: false, viewMoved: false),
              "R CYCLE RULER: a press the tracker missed (no scroll running) still drags")
        check(RulerPress.isScroll(pressed: .finger, multiTouched: true, scrollSeen: false, viewMoved: false),
              "R CYCLE RULER: two fingers on the ruler are a scroll")
        check(RulerPress.isScroll(pressed: .finger, multiTouched: false, scrollSeen: false, viewMoved: true),
              "R CYCLE RULER: a finger press while the view is scrolled by hand is a scroll")
        check(!RulerPress.isScroll(pressed: .finger, multiTouched: false, scrollSeen: false, viewMoved: false),
              "R CYCLE RULER: a finger drag on the ruler is an edit")

        // Laps: one pass per lap, cut on the lap's exact frame.
        let cs: Int64 = 96_000, ce: Int64 = 192_000
        check(CycleLaps.framesInLap(next: 100_000, count: 512, cycleStart: cs, cycleEnd: ce) == 512,
              "R CYCLE RULER: a buffer inside the lap is written whole")
        check(CycleLaps.framesInLap(next: 191_800, count: 512, cycleStart: cs, cycleEnd: ce) == 200,
              "R CYCLE RULER: the buffer that crosses the cycle end must stop on its exact frame")
        let p = CycleLaps.pieces(next: 191_800, count: 512, cycleStart: cs, cycleEnd: ce)
        check(p.count == 2 && p[0].at == 191_800 && p[0].frames == 200 && !p[0].newLap
              && p[1].at == 96_000 && p[1].frames == 312 && p[1].newLap,
              "R CYCLE RULER: the rest of the buffer must start the next lap on the cycle start (got \(p))")
        let total = CycleLaps.pieces(next: 191_800, count: 512, cycleStart: cs, cycleEnd: ce).reduce(0) { $0 + $1.frames }
        check(total == 512, "R CYCLE RULER: no input frame may be lost or doubled at a lap boundary")
        let atEnd = CycleLaps.pieces(next: 192_000, count: 256, cycleStart: cs, cycleEnd: ce)
        check(atEnd.count == 1 && atEnd[0].at == 96_000 && atEnd[0].newLap,
              "R CYCLE RULER: a lap that ended exactly on a buffer edge must start the next lap with the next buffer")
        // Tiny cycle shorter than one buffer: several laps inside one buffer, all frames kept.
        let tiny = CycleLaps.pieces(next: 1_000, count: 1_024, cycleStart: 1_000, cycleEnd: 1_300)
        check(tiny.map(\.frames) == [300, 300, 300, 124] && tiny.filter(\.newLap).count == 3,
              "R CYCLE RULER: a cycle shorter than a buffer must give one pass per lap (got \(tiny.map(\.frames)))")
        // Whole laps of a long take add up to the take.
        var next = cs, laps = 1, frames = 0
        for _ in 0..<2_000 {
            for piece in CycleLaps.pieces(next: next, count: 512, cycleStart: cs, cycleEnd: ce) {
                if piece.newLap { laps += 1 }
                frames += piece.frames
                next = piece.at + Int64(piece.frames)
            }
        }
        check(frames == 2_000 * 512 && laps == 1 + (2_000 * 512) / Int(ce - cs),
              "R CYCLE RULER: a long cycle take must have one pass per lap (got \(laps) laps)")
        check(CycleLaps.framesInLap(next: 0, count: 512, cycleStart: 100, cycleEnd: 100) == 512,
              "R CYCLE RULER: an empty cycle never cuts the take")

        // The record ring's pass bookkeeping across a lap cut (what the session drains per take).
        let ring = InputRing(capacity: 4096)
        var l = [Float](repeating: 1, count: 512), rr = [Float](repeating: 1, count: 512)
        ring.push(&l, &rr, count: 200)
        let lapStartTotal = ring.pushedTotal
        ring.push(&l, &rr, count: 312)
        check(lapStartTotal == 200 && ring.pushedTotal == 512,
              "R CYCLE RULER: the next lap's take must begin exactly after the last lap's frames in the record ring")
    }
}
