// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

/// The piano roll's Paint tool rules (a brush, beside the Pencil): drag across the roll and a
/// note is painted on every snap step the finger passes, at the pitch under the finger. (The
/// Tracks area's slot for it holds Clip Gain.) Pure, so it runs on Linux (tools/paint/check.sh).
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
}
