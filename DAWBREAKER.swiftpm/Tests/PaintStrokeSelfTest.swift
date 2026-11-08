// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: the Paint tool's pure rules (Model/PaintStroke.swift), R PAINT
//
// Pure: no Session, no views. Also run on Linux by tools/paint/check.sh. The session checks
// (toolbar keys, pie slices, painted regions as one undo step, Scale Lock on painted notes) are
// in paintRegressions (Tests/PaintSessionSelfTest.swift).

enum PaintStrokeSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        typealias C = PaintStroke.Cell
        // Steps the finger crosses.
        check(PaintStroke.cells(fromBeat: 0.1, pitch: 60, toBeat: 0.2, pitch: 60, step: 0.25) == [C(beat: 0, pitch: 60)],
              "R PAINT: a finger inside one step must give that one step")
        check(PaintStroke.cells(fromBeat: 0, pitch: 60, toBeat: 1.0, pitch: 60, step: 0.25).map(\.beat) == [0, 0.25, 0.5, 0.75, 1.0],
              "R PAINT: a fast drag must paint every step it crossed, none skipped")
        check(PaintStroke.cells(fromBeat: 1.0, pitch: 60, toBeat: 0.3, pitch: 60, step: 0.25).map(\.beat) == [1.0, 0.75, 0.5, 0.25],
              "R PAINT: a drag to the left must paint the steps in the order crossed")
        check(PaintStroke.cells(fromBeat: 0, pitch: 60, toBeat: 1.0, pitch: 64, step: 0.25).map(\.pitch) == [60, 61, 62, 63, 64],
              "R PAINT: the pitch must follow the line between the two finger points")
        check(PaintStroke.cells(fromBeat: 0, pitch: 60, toBeat: 1, pitch: 60, step: 0).isEmpty, "R PAINT: no step size must paint nothing")
        check(PaintStroke.cells(fromBeat: 0, pitch: 60, toBeat: 1e7, pitch: 60, step: 0.25).count == 1,
              "R PAINT: a huge jump must not flood the region (last step only)")
        check(PaintStroke.column(0.75, step: 0.25) == 3 && PaintStroke.column(0.7499999999, step: 0.25) == 3,
              "R PAINT: a beat a hair under a step line (float error) must count as that step")

        // Notes: one per step, inside the region, never on a note already there.
        var p = PaintStroke.NotePainter(step: 0.25, length: 0.25, regionStart: 4, regionEnd: 8)
        let none: (Int, Double, Double) -> Bool = { _, _, _ in false }
        check(p.paint(C(beat: 4, pitch: 60), taken: none) == .add(column: 16, beat: 4, pitch: 60), "R PAINT: the first step must add a note")
        check(p.paint(C(beat: 4, pitch: 60), taken: none) == .none, "R PAINT: the same step again must add nothing")
        check(p.paint(C(beat: 4, pitch: 62), taken: none) == .repitch(column: 16, pitch: 62),
              "R PAINT: up or down inside one step must move that step's note, not stack a second")
        check(p.paint(C(beat: 4.25, pitch: 62), taken: none) == .add(column: 17, beat: 4.25, pitch: 62), "R PAINT: the next step must add the next note")
        check(p.paint(C(beat: 3.75, pitch: 60), taken: none) == .none && p.paint(C(beat: 8, pitch: 60), taken: none) == .none,
              "R PAINT: steps outside the region must paint nothing")
        check(p.paint(C(beat: 5, pitch: 128), taken: none) == .none && p.paint(C(beat: 5, pitch: -1), taken: none) == .none,
              "R PAINT: pitches outside 0…127 must paint nothing")
        let hasC5 = { (pitch: Int, s: Double, e: Double) in pitch == 72 && s < 5.5 && e > 5 }
        check(p.paint(C(beat: 5, pitch: 72), taken: hasC5) == .none, "R PAINT: a step where that pitch already sounds must be left alone")
        check(p.paint(C(beat: 5, pitch: 71), taken: hasC5) == .add(column: 20, beat: 5, pitch: 71), "R PAINT: another pitch in that step must paint")
        check(p.paint(C(beat: 5, pitch: 72), taken: hasC5) == .none, "R PAINT: a step's note must not be moved onto a note already there")
        check(p.painted.count == 3, "R PAINT: the stroke must remember one pitch per painted step")

        // Regions: one snap step each, skipping where a region already is.
        var r = PaintStroke.RegionPainter(step: 4, existing: [(start: 8, end: 12)])
        r.paint(from: 0.5, to: 17)
        check(r.starts == [0, 4, 12, 16], "R PAINT: regions must be painted on every bar crossed except where one already is")
        r.paint(from: 17, to: 2)
        check(r.starts == [0, 4, 12, 16], "R PAINT: going back over painted steps must not paint them twice")
        var half = PaintStroke.RegionPainter(step: 4, existing: [(start: 2, end: 3)])
        check(!half.paint(beat: 1) && half.paint(beat: 5), "R PAINT: a step with any region in it must be skipped")
        var neg = PaintStroke.RegionPainter(step: 1, existing: [])
        check(!neg.paint(beat: -0.5) && neg.paint(beat: 0), "R PAINT: nothing must be painted before the song start")
    }
}
