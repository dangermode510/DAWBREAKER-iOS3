// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Clips onto other tracks: the pure rules
//
//   Lane under the finger   a Shift-drag (copy) or drag (move) of a clip lands on the lane the
//                           finger is over, counted with every lane's own height (tall and short
//                           lanes mixed, automation lanes in between), not the source lane's
//                           height times the rows.
//   Paste rows              Paste puts the first copied clip on the target track and every other
//                           one the same number of tracks below / above as when it was copied.
//                           A clip lands only on a track of its own kind (audio on audio, MIDI on
//                           MIDI); the others are left out and counted.
//
// Foundation only, generic over the track kind, so it checks on Linux (Tests/ClipPasteSelfTest.swift).

enum ClipPaste {

    /// How many lanes from lane `from` the point `y` is, where `y` is in points from the top of
    /// lane `from` (negative = above it). `pitches[i]` is lane i's height plus the gap (and the
    /// automation lane) under it. Past the last lane or above the first, the count keeps going,
    /// one more lane of the nearest lane's pitch each, so the caller can refuse it.
    static func rowOffset(from: Int, y: Double, pitches: [Double]) -> Int {
        guard pitches.indices.contains(from) else { return 0 }
        var i = from, top = 0.0
        if y >= 0 {
            while true {
                let p = max(1, pitches[min(i, pitches.count - 1)])
                if y < top + p { return i - from }
                top += p; i += 1
                if i - from > 10_000 { return i - from }
            }
        } else {
            while y < top {
                i -= 1
                top -= max(1, pitches[max(0, min(i, pitches.count - 1))])
                if from - i > 10_000 { break }
            }
            return i - from
        }
    }

    /// Where each copied clip goes for a paste on track `target`: `rows[k]` is clip k's track
    /// offset from the first clip (0 for the first). Returns the track index for each clip, or
    /// nil for one that would land outside the tracks or on a track of the other kind.
    static func placements<K: Equatable>(target: Int, clips: [(kind: K, rows: Int)], trackKinds: [K]) -> [Int?] {
        clips.map { c in
            let row = target + c.rows
            guard trackKinds.indices.contains(row), trackKinds[row] == c.kind else { return nil }
            return row
        }
    }

    /// The track a paste goes to: the one asked for (the menu's track), else the selected track;
    /// nil if neither is a track at all. With neither given, the first track of the first clip's
    /// kind, so a paste right after opening a project still lands somewhere sensible.
    static func targetRow<K: Equatable>(asked: Int?, selected: Int?, firstKind: K, trackKinds: [K]) -> Int? {
        if let a = asked, trackKinds.indices.contains(a) { return a }
        if let s = selected, trackKinds.indices.contains(s) { return s }
        return trackKinds.firstIndex(of: firstKind)
    }
}
