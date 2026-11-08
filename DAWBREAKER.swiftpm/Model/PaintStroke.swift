// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

/// The Paint tool's rules (a brush, beside the Pencil): drag across the piano roll and a note is
/// painted on every snap step the finger passes, at the pitch under the finger; drag along a
/// Tracks lane and a region is painted on every snap step. Pure, so it runs on Linux
/// (tools/paint/check.sh).
enum PaintStroke {
    /// One grid step the finger passed: the step's start (song beats) and the pitch there.
    struct Cell: Hashable { var beat: Double; var pitch: Int }

    /// The most steps one finger move may cover (a jump across a huge zoomed-out span keeps
    /// only its last step rather than flooding the region).
    static let maxStepsPerMove = 4096

    /// Which step a beat falls in (`step` > 0).
    static func column(_ beat: Double, step: Double) -> Int { Int((beat / step + 1e-9).rounded(.down)) }

    /// Every step from finger point A to B, in the order the finger crossed them, the pitch
    /// following the straight line between the two, so a fast drag skips no step.
    static func cells(fromBeat a: Double, pitch pa: Int, toBeat b: Double, pitch pb: Int, step: Double) -> [Cell] {
        guard step > 0, a.isFinite, b.isFinite else { return [] }
        let ia = column(a, step: step), ib = column(b, step: step)
        let n = abs(ib - ia)
        if n == 0 { return [Cell(beat: Double(ia) * step, pitch: pb)] }
        if n > maxStepsPerMove { return [Cell(beat: Double(ib) * step, pitch: pb)] }
        let dir = ib > ia ? 1 : -1
        return (0...n).map { k in
            let t = Double(k) / Double(n)
            let p = Int((Double(pa) + Double(pb - pa) * t).rounded())
            return Cell(beat: Double(ia + k * dir) * step, pitch: p)
        }
    }

    /// What one step of a piano roll stroke does.
    enum NoteAction: Equatable {
        case none
        /// A new note at `beat` (song beats) and `pitch`.
        case add(column: Int, beat: Double, pitch: Int)
        /// The note this stroke painted in `column` moves to `pitch` (the finger went up or down
        /// inside the same step): one note per step, never a stack from a wobbly drag.
        case repitch(column: Int, pitch: Int)
    }

    /// One piano roll stroke: one note per snap step, inside the region, never on top of a note
    /// already sounding at that pitch and step.
    struct NotePainter {
        let step: Double
        let length: Double
        /// The region's span, song beats: steps outside it paint nothing.
        let regionStart: Double, regionEnd: Double
        /// Step → the pitch this stroke painted there.
        private(set) var painted: [Int: Int] = [:]

        init(step: Double, length: Double, regionStart: Double, regionEnd: Double) {
            self.step = step; self.length = length; self.regionStart = regionStart; self.regionEnd = regionEnd
        }

        /// `taken(pitch, start, end)`: a note that was there before the stroke sounds at that
        /// pitch within that span (song beats).
        mutating func paint(_ c: Cell, taken: (Int, Double, Double) -> Bool) -> NoteAction {
            guard step > 0, (0...127).contains(c.pitch), c.beat >= regionStart - 1e-9, c.beat < regionEnd - 1e-9 else { return .none }
            let col = PaintStroke.column(c.beat, step: step)
            if let had = painted[col] {
                guard had != c.pitch, !taken(c.pitch, c.beat, c.beat + length) else { return .none }
                painted[col] = c.pitch
                return .repitch(column: col, pitch: c.pitch)
            }
            guard !taken(c.pitch, c.beat, c.beat + length) else { return .none }
            painted[col] = c.pitch
            return .add(column: col, beat: c.beat, pitch: c.pitch)
        }
    }

    /// One Tracks lane stroke: a region one snap step long on every step the finger passes,
    /// skipping steps where a region already is.
    struct RegionPainter {
        let step: Double
        /// Region spans already on the lane (song beats).
        let existing: [(start: Double, end: Double)]
        /// Starts of the regions this stroke paints, in the order painted.
        private(set) var starts: [Double] = []

        init(step: Double, existing: [(start: Double, end: Double)]) { self.step = step; self.existing = existing }

        /// Paints the step at `beat` (song beats); true when it added one.
        @discardableResult
        mutating func paint(beat: Double) -> Bool {
            guard step > 0, beat >= -1e-9 else { return false }
            let s = Double(PaintStroke.column(max(0, beat), step: step)) * step, e = s + step
            let overlaps: (Double, Double) -> Bool = { a, b in a < e - 1e-9 && b > s + 1e-9 }
            guard !existing.contains(where: { overlaps($0.start, $0.end) }),
                  !starts.contains(where: { overlaps($0, $0 + step) }) else { return false }
            starts.append(s)
            return true
        }

        /// Paints every step from beat `a` to `b`.
        mutating func paint(from a: Double, to b: Double) {
            for c in PaintStroke.cells(fromBeat: a, pitch: 0, toBeat: b, pitch: 0, step: step) { paint(beat: c.beat) }
        }
    }
}
