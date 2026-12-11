// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Track header hit zones: where the keys end and selecting the track begins
//
// A track header is two kinds of target: its keys (M, S, I, R, ❄) and the row itself, which
// selects the track. Pure rules, used by UI/TracksHeaderRow.swift; checked in the app by
// R HEADER HIT and on Linux by tools/headerhit/check.sh.
//
// - A key's touch reaches 44 pt tall where the row has room, but always stays inside its own
//   row with a band of plain header kept above and below it, so a tap near a row's top or
//   bottom edge selects that track. (The reach used to be a fixed 44 pt: on rows under 44 pt
//   it spilled into the rows above and below, and a tap at the edge of one track hit the
//   next track's Mute or Solo.)
// - On short rows the drawn key shrinks to keep that band, never below `minKey`.
// - A key never acts on a press that had two fingers down (a pinch to resize the tracks, a
//   two-finger scroll), nor in the moment after one: the pinch is the gesture, the key is not.

enum HeaderHit {
    /// The tallest a key's touch reaches (DESIGN_RULES: 44 pt targets).
    static let reach = 44.0
    /// The plain header kept above and below the keys on every row, at most and at least.
    static let bandMax = 8.0
    static let bandMin = 4.0
    /// The smallest a key is drawn.
    static let minKey = 18.0
    /// After a two-finger press lifts, a key's tap is still refused this long (its lift can
    /// reach the key just after the press tracker saw the fingers go).
    static let multiTouchGrace = 0.3

    /// The plain header above and below the keys in a row `row` pt tall.
    static func band(row: Double) -> Double {
        min(bandMax, max(bandMin, (row - reach) / 2))
    }

    /// The height left for keys in a row (row less the band at both edges).
    static func keyRoom(row: Double) -> Double { max(0, row - 2 * band(row: row)) }

    /// A key's drawn size in a row: its own size, smaller only where the row is short.
    static func keySize(_ size: Double, row: Double) -> Double {
        max(min(minKey, size), min(size, keyRoom(row: row)))
    }

    /// A key's touch height: up to 44 pt, never into the band, never smaller than the key.
    static func touchHeight(key: Double, row: Double) -> Double {
        max(key, min(reach, keyRoom(row: row)))
    }

    /// May a header key act on this press? Never during or just after a two-finger press.
    static func keyMayAct(multiTouched: Bool, sinceMultiTouchLift: Double) -> Bool {
        !multiTouched && sinceMultiTouchLift >= multiTouchGrace
    }
}
