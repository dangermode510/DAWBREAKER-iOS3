// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// MARK: - Two fingers on the glass: scroll or zoom, decided once per touch
//
// Pure rules for the Tracks area's, the editors' and the Quick Sampler's recognizers
// (UI/TracksGestures.swift, Editors/TwoFingerGestures.swift). Also checked on Linux by
// tools/timeline/check.sh.

/// What two fingers on the roll are doing. Decided once per touch, from how far the fingers'
/// midpoint has travelled against how much their spread has changed, so a scroll never zooms
/// and a zoom never scrolls. Every scroll locks to the axis it starts on (up / down or sideways,
/// never diagonal), so scrolling through the pitches never drifts in time. Checked by the self-test.
enum TwoFingerIntent: Equatable {
    enum Axis: Equatable { case vertical, horizontal }
    case undecided
    case scroll(Axis)
    case zoom

    /// Midpoint travel (pt) that makes it a scroll; spread change (pt) that makes it a zoom.
    static let scrollTravel: CGFloat = 10
    static let zoomSpread: CGFloat = 18

    static func decide(travel: CGPoint, spreadChange: CGFloat) -> TwoFingerIntent {
        let moved = hypot(travel.x, travel.y), spread = abs(spreadChange)
        if spread >= zoomSpread && spread > moved { return .zoom }
        if moved >= scrollTravel && moved >= spread { return .scroll(axis(for: travel)) }
        return .undecided
    }

    /// The axis a scroll locks to: whichever way the fingers went further (a tie is up / down,
    /// the roll's main scroll). There is no diagonal scroll.
    static func axis(for travel: CGPoint) -> Axis {
        abs(travel.y) >= abs(travel.x) ? .vertical : .horizontal
    }

    /// The part of a move the scroll uses on this axis.
    static func filtered(_ d: CGPoint, _ axis: Axis) -> CGPoint {
        switch axis {
        case .vertical: return CGPoint(x: 0, y: d.y)
        case .horizontal: return CGPoint(x: d.x, y: 0)
        }
    }
}

/// One two-finger touch on the roll, as three recognizers report it (the finger tracker, a
/// two-finger pan, the pinch). Each report says how many fingers that recognizer holds and, with
/// two or more, where the first two are. The touch is decided once (scroll on one axis, or zoom);
/// a report with the same positions as the last moves nothing, so several recognizers seeing
/// the same fingers never scroll twice. Pure: the self-test drives it with made-up fingers.
struct TwoFingerSession {
    enum Source: Hashable { case tracker, pan, pinch }
    enum Event: Equatable {
        /// Two or more fingers came down (true) / every finger is up (false).
        case fingers(Bool)
        /// Scroll by this much (already locked to the touch's axis).
        case pan(CGPoint)
        /// Zoom by `scale`: time (true) or rows (false), around `at`.
        case zoom(Double, Bool, CGPoint)
        case zoomEnded
    }

    private var counts: [Source: Int] = [:]
    private(set) var twoDown = false
    private var active = false
    private(set) var intent: TwoFingerIntent = .undecided
    private var startMid: CGPoint = .zero, lastMid: CGPoint = .zero
    private var startSpread: CGFloat = 0, lastSpread: CGFloat = 0
    /// How far apart the fingers are along the zoom's own axis (sideways for time, up / down for
    /// rows): a time zoom scales by this, so the beat under each finger stays under that finger
    /// even when the fingers aren't level (the straight-line spread made clips creep).
    private var lastSpan: CGFloat = 0
    /// The first zoom step of this touch has been sent.
    private var zoomStarted = false
    /// Fingers side by side zoom time; one above the other zoom the rows.
    private var horizontalSpread = true

    /// Below this many points apart on the zoom's axis the straight-line spread is used instead.
    static let minimumSpan: CGFloat = 24

    /// The pinch recognizer's report (`touches`: its number of touches; `began` / `live`: its
    /// state is .began / .began or .changed; `scale`: its scale). nil when it isn't the fingers'
    /// pinch: a trackpad pinch puts no finger on the screen, and the view zooms it itself. Once a
    /// finger pinch is under way every report goes in, the lift too: when one finger goes up
    /// first the pinch carries on with one touch and ends with none, and dropping that last
    /// report left the touch open for good, which switched the trackpad pinch off.
    mutating func pinch(touches: Int, began: Bool, live: Bool, scale: CGFloat,
                        points: () -> [CGPoint]) -> [Event]? {
        guard touches >= 2 || counts[.pinch, default: 0] > 0 else { return nil }
        return report(.pinch, count: live ? touches : 0, points: live && touches >= 2 ? points() : [],
                      spreadScale: began ? max(scale, 0.0001) : 1)
    }

    /// `travelSoFar`: how far the fingers had moved before this recognizer began (the pan's
    /// translation); `spreadScale`: how much the spread had changed (the pinch's scale).
    mutating func report(_ source: Source, count: Int, points: [CGPoint],
                         travelSoFar: CGPoint = .zero, spreadScale: CGFloat = 1) -> [Event] {
        counts[source] = count
        var out: [Event] = []
        let most = counts.values.max() ?? 0
        if points.count >= 2 {
            let pa = points[0], pb = points[1]
            let mid = CGPoint(x: (pa.x + pb.x) / 2, y: (pa.y + pb.y) / 2)
            let spread = hypot(pa.x - pb.x, pa.y - pb.y)
            if !twoDown { twoDown = true; out.append(.fingers(true)) }
            if !active {
                // A new pair: start over from where the fingers came down.
                active = true
                intent = .undecided
                startMid = CGPoint(x: mid.x - travelSoFar.x, y: mid.y - travelSoFar.y)
                startSpread = spread / max(spreadScale, 0.0001)
                lastMid = startMid; lastSpread = startSpread
                horizontalSpread = abs(pa.x - pb.x) >= abs(pa.y - pb.y)
                lastSpan = horizontalSpread ? abs(pa.x - pb.x) : abs(pa.y - pb.y)
                zoomStarted = false
            }
            if intent == .undecided {
                intent = TwoFingerIntent.decide(travel: CGPoint(x: mid.x - startMid.x, y: mid.y - startMid.y),
                                                spreadChange: spread - startSpread)
                if intent == .undecided { return out }
            }
            switch intent {
            case .undecided: break
            case .scroll(let axis):
                let d = TwoFingerIntent.filtered(CGPoint(x: mid.x - lastMid.x, y: mid.y - lastMid.y), axis)
                if d != .zero { out.append(.pan(d)) }
            case .zoom:
                // First step: a no-op zoom at where the fingers came down, so a zoom that keeps a
                // beat under the fingers (the Tracks area's ZoomLock) takes the beat that was under
                // them then, not where they have got to while the touch was being decided.
                if !zoomStarted { zoomStarted = true; out.append(.zoom(1, horizontalSpread, startMid)) }
                let axisSpan = horizontalSpread ? abs(pa.x - pb.x) : abs(pa.y - pb.y)
                if lastSpan >= TwoFingerSession.minimumSpan, axisSpan >= TwoFingerSession.minimumSpan {
                    if axisSpan != lastSpan { out.append(.zoom(Double(axisSpan / lastSpan), horizontalSpread, mid)) }
                } else if lastSpread > 1, spread > 1, spread != lastSpread {
                    out.append(.zoom(Double(spread / lastSpread), horizontalSpread, mid))
                }
            }
            lastMid = mid; lastSpread = spread; lastSpan = horizontalSpread ? abs(pa.x - pb.x) : abs(pa.y - pb.y)
            return out
        }
        guard most < 2 else { return out }
        // Down to one finger (or none) everywhere: the scroll / zoom is over. One-finger edits
        // stay off until every finger is up, so the finger left behind never edits.
        if active {
            if intent == .zoom { out.append(.zoomEnded) }
            active = false
            intent = .undecided
        }
        if most == 0, twoDown { twoDown = false; out.append(.fingers(false)) }
        return out
    }
}
