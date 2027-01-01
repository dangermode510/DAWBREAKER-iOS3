// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// MARK: - Drags past the edge scroll the view
//
// A drag-select (the Pointer's box, the Marquee) in the Tracks area or the piano roll, or a clip
// moved or copied in the Tracks area (ClipEdgeDrag), that runs to an edge of the view scrolls
// the view that way, sideways and up / down, while the box keeps growing (or the clip stays)
// under the finger. The further past the edge, the faster. A finger can't go past the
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
    /// Physical start in the visible lanes, independent of page and scroll changes.
    let startFinger: CGPoint
    /// When the press that drives it went down (UI/ToolCursor.swift › PressDown.downAt): a drag
    /// whose end never arrived (its view went away) is never carried into the next one.
    var pressAt: TimeInterval

    init(kind: Kind, lane: UUID?, start: CGPoint, finger: CGPoint, beats: Double, y: Double,
         pointsPerBeat: Double, pressAt: TimeInterval) {
        self.kind = kind; self.lane = lane
        let anchor = SongFinger.point(start, beats: beats, y: y, pointsPerBeat: pointsPerBeat)
        startBeat = anchor.beat; startY = anchor.y
        startFinger = start; self.finger = finger; self.pressAt = pressAt
    }

    /// The song point under the finger (beats, content y) at the scroll `beats`, `y`.
    func end(beats: Double, y: Double, pointsPerBeat: Double) -> (beat: Double, y: Double) {
        SongFinger.point(finger, beats: beats, y: y, pointsPerBeat: pointsPerBeat)
    }

    /// Only real finger travel can start edge-scrolling a selection; a changed viewport
    /// must not turn a stationary finger into movement towards an edge.
    var heading: CGSize { CGSize(width: finger.x - startFinger.x, height: finger.y - startFinger.y) }
}

/// A finger on the Tracks area's lanes (points from the lanes' visible top-left corner, past the
/// edges too) turned into song terms at a scroll, and back. Shared by the drag-select and the
/// clip drag, so both follow the same point while the lanes scroll under them.
enum SongFinger {
    /// The song point under `finger` (beats, never before bar 1; points from the first lane's top).
    static func point(_ finger: CGPoint, beats: Double, y: Double, pointsPerBeat: Double) -> (beat: Double, y: Double) {
        (max(0, max(0, beats) + Double(finger.x) / max(pointsPerBeat, 1e-9)), y + Double(finger.y))
    }

    /// Which way `finger` has gone on screen from the song point (`startBeat`, `startY`) it began on.
    static func heading(_ finger: CGPoint, startBeat: Double, startY: Double, beats: Double, y: Double, pointsPerBeat: Double) -> CGSize {
        let sx = (startBeat - max(0, beats)) * pointsPerBeat, sy = startY - y
        return CGSize(width: Double(finger.x) - sx, height: Double(finger.y) - sy)
    }
}

/// A clip being moved or copied in the Tracks area, kept in song terms so the lanes can scroll
/// under a finger that holds still at an edge (past the track headers, the ruler, or any edge of
/// the lanes) and the clip stays under it: where the grab began (beats, points from the first
/// lane's top) and where the finger is now on screen.
struct ClipEdgeDrag: Equatable {
    var startBeat: Double
    var startY: Double
    var finger: CGPoint

    /// A grab at `finger` with the lanes scrolled to `beats`, `y`.
    init(finger: CGPoint, beats: Double, y: Double, pointsPerBeat: Double) {
        startBeat = max(0, beats) + Double(finger.x) / max(pointsPerBeat, 1e-9)
        startY = y + Double(finger.y)
        self.finger = finger
    }

    /// How far (beats, points down) the song point under the finger is from where the grab began:
    /// the clip moves by exactly this, the lanes' scroll included.
    func moved(beats: Double, y: Double, pointsPerBeat: Double) -> (beats: Double, y: Double) {
        let ppb = max(pointsPerBeat, 1e-9)
        return (max(0, beats) + Double(finger.x) / ppb - startBeat, y + Double(finger.y) - startY)
    }

    func heading(beats: Double, y: Double, pointsPerBeat: Double) -> CGSize {
        SongFinger.heading(finger, startBeat: startBeat, startY: startY, beats: beats, y: y, pointsPerBeat: pointsPerBeat)
    }
}

/// Notes dragged in the piano roll while the roll scrolls under the finger (held at an edge):
/// how far the drag has gone in grid points, measured in song terms. `drag` is the finger's
/// travel on screen; `scrolledBeats` / `scrolledRows` how far the roll has scrolled since the
/// drag began (rows count up the keyboard, so a roll scrolled up carries the notes higher).
enum NoteMoveScroll {
    static func translation(drag: CGSize, scrolledBeats: Double, scrolledRows: Double,
                            pointsPerBeat: Double, rowHeight: Double) -> CGSize {
        CGSize(width: Double(drag.width) + scrolledBeats * pointsPerBeat,
               height: Double(drag.height) - scrolledRows * rowHeight)
    }
}
