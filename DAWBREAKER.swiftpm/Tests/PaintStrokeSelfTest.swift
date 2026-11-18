// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: the Paint tool's pure rules (Model/PaintStroke.swift), R PAINT
//
// Pure: no Session, no views. Also run on Linux by tools/paint/check.sh. The session checks
// (toolbar keys, pie slices, Scale Lock) are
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
    }
}
