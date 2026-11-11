// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// MARK: - Drag-select past the edge scrolls the view (Logic)
//
// A drag-select (the Pointer's box, the Marquee) in the Tracks area or the piano roll that runs
// to an edge of the view scrolls the view that way, sideways and up / down, while the box keeps
// growing under the finger. The further past the edge, the faster. A finger can't go past the
// edge of the screen, so scrolling starts a little inside each edge (`zone`) and builds up
// from there. An edge only scrolls when the drag is heading towards it, so a box started next
// to an edge and dragged away from it never runs off the other way.
//
// Only a drag that is pressed (one finger, a Pencil, a click) scrolls like this: a trackpad
// two-finger scroll, or a second finger landing, never starts it and stops it at once
// (UI/EdgeScroller.swift).

enum EdgeScroll {
    /// How far inside an edge (points) the scroll starts.
    static let zone = 28.0
    /// Speed (points a second) just inside the zone, and at full depth.
    static let slowest = 90.0
    static let fastest = 2600.0
    /// How far past the edge (points) the speed reaches `fastest`.
    static let reach = 220.0

    /// The scroll speed along one axis (points a second; negative = towards `lo`) with the finger
    /// at `p` in a view running from `lo` to `hi`, heading `heading` (the finger's way from where
    /// the drag began: only an edge it is heading towards scrolls).
    static func speed(_ p: Double, heading: Double, lo: Double, hi: Double) -> Double {
        guard hi > lo else { return 0 }
        let z = min(zone, (hi - lo) / 4)          // a small view keeps most of itself free
        if heading < 0, p < lo + z { return -ramp(lo + z - p, zone: z) }
        if heading > 0, p > hi - z { return ramp(p - (hi - z), zone: z) }
        return 0
    }

    /// Speed for a finger `depth` points into an edge's zone (past the edge: depth > zone).
    /// Squared, so the speed is easy to hold low near the edge and builds quickly further out.
    static func ramp(_ depth: Double, zone z: Double) -> Double {
        let t = min(1, max(0, depth) / (z + reach))
        return slowest + (fastest - slowest) * t * t
    }

    /// How far to scroll (points, x right / y down) in `dt` seconds with the finger at `finger`
    /// in `view`, heading `heading`. Zero on both axes = the finger is clear of the edges.
    static func step(finger: CGPoint, heading: CGSize, view: CGRect, dt: Double) -> CGSize {
        let vx = speed(Double(finger.x), heading: Double(heading.width), lo: Double(view.minX), hi: Double(view.maxX))
        let vy = speed(Double(finger.y), heading: Double(heading.height), lo: Double(view.minY), hi: Double(view.maxY))
        return CGSize(width: vx * dt, height: vy * dt)
    }

    /// True when the finger is at an edge it is heading towards (the scroll should run).
    static func atEdge(finger: CGPoint, heading: CGSize, view: CGRect) -> Bool {
        step(finger: finger, heading: heading, view: view, dt: 1) != .zero
    }
}

/// A drag-select on the Tracks area's lanes (the Pointer's box or the Marquee), kept so the
/// lanes can scroll under a finger that holds still: where it began in song terms (beats, points
/// from the first lane's top) and where the finger is on screen (points from the lanes' visible
/// top-left corner, past the edges too). The box runs from the start to the song point under
/// the finger at the current scroll.
struct LaneSelect: Equatable {
    enum Kind: Equatable { case box, marquee }
    var kind: Kind
    /// The lane the drag began on (kept drawn while it scrolls off screen); nil = the empty
    /// space under the last track.
    var lane: UUID?
    var startBeat: Double
    var startY: Double
    var finger: CGPoint
    /// When the press that drives it went down (UI/ToolCursor.swift › PressDown.downAt): a drag
    /// whose end never arrived (its view went away) is never carried into the next one.
    var pressAt: TimeInterval

    /// The song point under the finger (beats, content y) at the scroll `beats`, `y`.
    func end(beats: Double, y: Double, pointsPerBeat: Double) -> (beat: Double, y: Double) {
        (max(0, max(0, beats) + Double(finger.x) / max(pointsPerBeat, 1e-9)), y + Double(finger.y))
    }

    /// Which way the finger has gone from where the drag began, on screen at the current scroll.
    func heading(beats: Double, y: Double, pointsPerBeat: Double) -> CGSize {
        let sx = (startBeat - max(0, beats)) * pointsPerBeat, sy = startY - y
        return CGSize(width: Double(finger.x) - sx, height: Double(finger.y) - sy)
    }
}
