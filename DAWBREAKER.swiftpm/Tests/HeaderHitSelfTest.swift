// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: track header keys and selecting the track never overlap
//
// Pure (Model/HeaderHitZones.swift): run in the app by R HEADER HIT and on Linux by
// tools/headerhit/check.sh.

enum HeaderHitSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        // Every row height a track can take, in half-point steps, for both key sizes.
        var inside = true, banded = true, reached = true, keyFits = true, neverTiny = true
        var row = LaneHeights.minHeight
        while row <= LaneHeights.maxHeight {
            for size in [24.0, 26.0] {
                let key = HeaderHit.keySize(size, row: row)
                let touch = HeaderHit.touchHeight(key: key, row: row)
                let band = HeaderHit.band(row: row)
                if touch > row { inside = false }
                if (row - touch) / 2 < HeaderHit.bandMin - 1e-9 { banded = false }
                if row - 2 * HeaderHit.bandMax >= HeaderHit.reach && touch < HeaderHit.reach { reached = false }
                if key > size || touch < key || band < HeaderHit.bandMin { keyFits = false }
                if key < HeaderHit.minKey { neverTiny = false }
            }
            row += 0.5
        }
        check(inside, "R HEADER HIT: a key's touch never spills out of its row into the next track's")
        check(banded, "R HEADER HIT: plain header is kept above and below the keys on every row height")
        check(reached, "R HEADER HIT: rows with room still give the keys a full 44 pt touch")
        check(keyFits, "R HEADER HIT: keys are never drawn bigger than asked and their touch covers the key")
        check(neverTiny, "R HEADER HIT: keys are never drawn smaller than \(Int(HeaderHit.minKey)) pt")
        // The shortest row (32 pt): the old fixed 44 pt reach overflowed it by 6 pt each way.
        let shortKey = HeaderHit.keySize(26, row: 32)
        check(shortKey == 24 && HeaderHit.touchHeight(key: shortKey, row: 32) == 24,
              "R HEADER HIT: a 32 pt row draws 24 pt keys touching only the key, 4 pt to select above and below")
        // The standard row (104 pt): keys unchanged, 44 pt touch, 30 pt to select above and below.
        check(HeaderHit.keySize(26, row: LaneHeights.standard) == 26
              && HeaderHit.touchHeight(key: 26, row: LaneHeights.standard) == 44,
              "R HEADER HIT: the standard row keeps 26 pt keys and their 44 pt touch")
        // Pinch to resize the tracks, two-finger scrolls: never a key press.
        check(HeaderHit.keyMayAct(multiTouched: false, sinceMultiTouchLift: 10),
              "R HEADER HIT: a one-finger tap on a key acts")
        check(!HeaderHit.keyMayAct(multiTouched: true, sinceMultiTouchLift: 10),
              "R HEADER HIT: a key under a pinch or two-finger scroll does not act")
        check(!HeaderHit.keyMayAct(multiTouched: false, sinceMultiTouchLift: 0.1),
              "R HEADER HIT: a key lifting just after a pinch does not act")
        check(HeaderHit.keyMayAct(multiTouched: false, sinceMultiTouchLift: HeaderHit.multiTouchGrace),
              "R HEADER HIT: a tap right after the grace acts again")
    }
}
