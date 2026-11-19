// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Piano roll note trims: what a drag on a note's start or end does
//
// The grid (Editors/RollNoteGrid.swift) asks these rules on every step of a trim drag. Pure (no
// Session, no SwiftUI), so tools/rollkeys/check.sh runs them on Linux.
//
//   • A press is not a trim. Until the pointer or finger has moved `deadZone` points sideways the
//     note stays exactly as it was: a click on a note's end never moves or resizes it.
//   • The dragged edge lands on the nearest grid line (song beats, so a clip that starts off the
//     grid still trims onto the bar lines you see), never on a line behind the way it is dragged.
//   • A note never grows or jumps because it is already short. The shortest a trim leaves is one
//     grid step, or the note's own length when it is already shorter (after \ or ⇧\ a note can
//     end anywhere). Before this, pressing the end of such a note stretched it to a whole step,
//     and pressing its start pulled the start a step earlier.
//   • ⌥⇧ drag on an end (Align Ends): every selected note ends on the same grid line, the one the
//     dragged end is on, so a chord ends as one. A selected note that starts on or after that
//     line keeps its length.

enum NoteTrim {
    /// A drag this short (points, sideways) is still a press: nothing is trimmed yet.
    static let deadZone = 4.0

    /// Has the drag moved far enough to trim? (`started`: a step of this drag already trimmed.)
    static func live(dragX: Double, started: Bool) -> Bool { started || abs(dragX) > deadZone }

    /// The shortest note a trim leaves: one grid step, or the note's own length when shorter.
    static func floor(grid: Double, length: Double) -> Double {
        min(grid > 0 ? grid : 1.0 / 960, max(length, 1.0 / 960))
    }

    /// End trim: the note's new length when its end (song beats) is dragged to `end`. The end
    /// lands on the nearest grid line; never shorter than `floor(grid:length:)` of the note.
    static func length(start: Double, end: Double, grid: Double, original: Double) -> Double {
        let snapped = toward(end, from: start + original, grid: grid)
        return max(floor(grid: grid, length: original), snapped - start)
    }

    /// `to` on the nearest grid line, but never on the far side of `from` from where the drag is
    /// heading: an end that sits off the grid (after \ or ⇧\) stays put until the drag reaches a
    /// line in its own direction, instead of jumping back to the line behind it.
    static func toward(_ to: Double, from: Double, grid: Double) -> Double {
        guard grid > 0 else { return to }
        let snapped = (to / grid).rounded() * grid
        return (to - from) * (snapped - from) > 0 ? snapped : from
    }

    /// Start trim: the note's new start (song beats) when its start is dragged to `wanted`, end
    /// kept. Lands on the nearest grid line, never past the shortest length before the end, never
    /// before beat 0.
    static func start(wanted: Double, end: Double, grid: Double, original: Double) -> Double {
        let snapped = toward(wanted, from: end - original, grid: grid)
        return max(0, min(snapped, end - floor(grid: grid, length: original)))
    }

    /// ⌥⇧ drag (Align Ends): the grid line every selected note ends on, from where the dragged
    /// note's end is now (song beats): always the nearest grid line, so even notes that ended
    /// off the grid line up on it. Never closer to the dragged note's start than its floor.
    static func alignLine(start: Double, end: Double, grid: Double, original: Double) -> Double {
        let snapped = grid > 0 ? (end / grid).rounded() * grid : end
        return max(start + floor(grid: grid, length: original), snapped)
    }

    /// ⌥⇧ drag: each note's new length so that it ends on `line` (content beats). A note that
    /// starts on or after the line keeps its original length.
    static func alignedLengths(_ originals: [MidiNote], line: Double) -> [UUID: Double] {
        var out: [UUID: Double] = [:]
        for n in originals { out[n.id] = n.startBeats < line - 1e-9 ? line - n.startBeats : n.lengthBeats }
        return out
    }
}
