// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// MARK: - The Tracks area's one beat ↔ x mapping
//
// The ruler, the grid, every region, the playhead, the cycle and punch bands and every drag
// read the same `BeatMap`, so at every zoom they all put a beat at the same x. Lines are made
// from whole multiples of their step (never by adding the step up), so a bar line can never
// creep off its bar however far along the song or however fine the zoom. Pure: the self-test
// (R TIMELINE) and tools/timeline/check.sh drive it on made-up numbers.

struct BeatMap: Equatable {
    /// The beat at the lanes' left edge. Never below 0: bar 1 is always at or left of the
    /// lanes' left edge (no empty space before it).
    var startBeat: Double
    /// Horizontal zoom.
    var pointsPerBeat: Double

    /// Points from the lanes' left edge to `beat`.
    func x(_ beat: Double) -> CGFloat { CGFloat((beat - startBeat) * pointsPerBeat) }
    /// The beat at `x` points from the lanes' left edge.
    func beat(at x: CGFloat) -> Double { startBeat + Double(x) / max(pointsPerBeat, 1e-9) }
    /// How wide `beats` beats are.
    func width(_ beats: Double) -> CGFloat { CGFloat(beats * pointsPerBeat) }
    /// How many beats fit in `width` points.
    func visibleBeats(width: CGFloat) -> Double { Double(width) / max(pointsPerBeat, 1e-9) }

    /// The beats of every line `step` beats apart that falls on screen (`width` points wide),
    /// from the song start on: k × step for whole k, so each line sits exactly on its beat.
    func lines(step: Double, width: CGFloat) -> [Double] {
        guard step > 0, pointsPerBeat > 0 else { return [] }
        let lo = max(0, startBeat), hi = startBeat + visibleBeats(width: width)
        guard hi >= lo else { return [] }
        let first = Int((lo / step - 1e-9).rounded(.up)), last = Int((hi / step + 1e-9).rounded(.down))
        guard last >= first, last - first < 20_000 else { return [] }
        return (first...last).map { Double($0) * step }
    }

    /// True when `beat` is a whole multiple of `unit` (a bar line, a beat line).
    static func lands(_ beat: Double, on unit: Double) -> Bool {
        guard unit > 0 else { return false }
        let q = beat / unit
        return abs(q - q.rounded()) < 1e-6
    }

    /// The scroll after a hand scroll of `beats` (positive: the content moves right, the view
    /// goes back in time). Never further back than the song start.
    static func scrollAfterPan(start: Double, by beats: Double) -> Double {
        max(0, start - beats)
    }
}

/// Zoom that keeps the beat under the fingers (or pointer, or zoom-key anchor) under them for the
/// whole pinch. The beat is taken when the pinch begins; every step after puts it back under the
/// fingers' current midpoint at the new zoom, so the clips move with the fingers and never slide
/// against them or against the grid and ruler. The view never shows space before bar 1: near
/// the song start, zooming out keeps bar 1 on the left edge (the grid is never pulled right).
struct ZoomLock {
    static let minPointsPerBeat = 2.0
    static let maxPointsPerBeat = 2000.0
    /// The beat held under the fingers while a pinch runs (nil between pinches).
    private(set) var anchorBeat: Double? = nil

    var active: Bool { anchorBeat != nil }

    /// The pinch is over: the next step takes a new anchor.
    mutating func end() { anchorBeat = nil }

    /// One zoom step by `scale` around `x` points from the lanes' left edge (`width` wide).
    mutating func step(_ map: BeatMap, scale: Double, at x: Double, width: Double,
                       minPPB: Double = ZoomLock.minPointsPerBeat, maxPPB: Double = ZoomLock.maxPointsPerBeat) -> BeatMap {
        let anchor = anchorBeat ?? map.beat(at: CGFloat(x))
        anchorBeat = anchor
        let ppb = min(max(map.pointsPerBeat * scale, minPPB), maxPPB)
        return BeatMap(startBeat: ZoomLock.start(keeping: anchor, at: x, pointsPerBeat: ppb, width: width), pointsPerBeat: ppb)
    }

    /// A single zoom step (a zoom key, one ⌥-scroll notch): the beat under `x` stays put.
    static func once(_ map: BeatMap, scale: Double, at x: Double, width: Double,
                     minPPB: Double = ZoomLock.minPointsPerBeat, maxPPB: Double = ZoomLock.maxPointsPerBeat) -> BeatMap {
        var lock = ZoomLock()
        return lock.step(map, scale: scale, at: x, width: width, minPPB: minPPB, maxPPB: maxPPB)
    }

    /// The left-edge beat that puts `beat` at `x` at this zoom.
    static func start(keeping beat: Double, at x: Double, pointsPerBeat ppb: Double, width: Double) -> Double {
        max(0, beat - x / ppb)
    }
}

/// Dragging the playhead (its head, its line, or the ruler's bar-number row): it is drawn exactly
/// where the finger / pointer is on every frame, never waiting for the engine, and after the
/// release it stays there until the engine's position has caught up (the display clock idles
/// at 10 Hz while stopped, which made the playhead jump back and then forwards).
enum ScrubRule {
    /// How long a released playhead waits for the engine before showing the engine's position.
    static let holdSeconds: TimeInterval = 0.6
    /// How close (beats) the engine has to be to count as caught up.
    static let tolerance = 1.0 / 240

    /// The beat the playhead is drawn at.
    static func shown(dragging: Double?, released: Double?, releasedAt: TimeInterval, now: TimeInterval, engine: Double) -> Double {
        if let d = dragging { return d }
        if let r = released, now - releasedAt < holdSeconds, abs(engine - r) > tolerance { return r }
        return engine
    }

    /// The beat a drag puts the playhead at: the finger's x, less where on the playhead it was
    /// grabbed (so grabbing the side of the head doesn't make it jump), never before the start.
    static func beat(fingerX: CGFloat, grabOffset: CGFloat, map: BeatMap) -> Double {
        max(0, map.beat(at: fingerX - grabOffset))
    }
}

/// A clip edit (move, copy, trim, stretch, loop, fade, cut, box) only stands while the view
/// stays where it was when the drag began. iPadOS hands a trackpad or mouse two-finger scroll
/// to the clips' drags as well as to the scroll: if the view was scrolled or zoomed by hand
/// during the drag, the drag was that scroll and nothing it did is kept. (Follow Playhead
/// paging doesn't count: only hand scrolls and zooms are counted.)
enum ScrollEditRule {
    static func editStands(handMovesAtStart: Int, now: Int) -> Bool { handMovesAtStart == now }
}
