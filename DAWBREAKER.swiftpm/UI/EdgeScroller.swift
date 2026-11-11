// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import UIKit

// MARK: - Frame loops for drags that scroll by themselves

/// Runs `tick(dt)` once per display frame between `start` and `stop` (dt in seconds, 0 on the
/// first frame, at most 0.05). Only runs while a drag needs it: nothing ticks otherwise. Shared
/// by every edge auto-scroll (track reorder, mixer drags, drag-select).
final class FrameLink {
    private var link: CADisplayLink? = nil
    private var lastTick: CFTimeInterval = 0
    private var tick: (Double) -> Void = { _ in }
    var running: Bool { link != nil }

    func start(_ tick: @escaping (Double) -> Void) {
        self.tick = tick
        guard link == nil else { return }
        let l = CADisplayLink(target: Target(self), selector: #selector(Target.tick(_:)))
        l.add(to: .main, forMode: .common)
        link = l; lastTick = 0
    }

    func stop() {
        link?.invalidate(); link = nil
        tick = { _ in }
    }

    fileprivate func fire(_ l: CADisplayLink) {
        let dt = lastTick == 0 ? 0 : min(0.05, l.timestamp - lastTick)
        lastTick = l.timestamp
        tick(dt)
    }

    /// CADisplayLink keeps its target strongly; this keeps the owner out of that cycle.
    private final class Target: NSObject {
        weak var owner: FrameLink?
        init(_ owner: FrameLink) { self.owner = owner }
        @objc func tick(_ l: CADisplayLink) { if let owner { owner.fire(l) } else { l.invalidate() } }
    }
}

/// Drag-select past the edge of the Tracks area or the piano roll scrolls it
/// (Model/EdgeScroll.swift). The drag reports the finger on every step; while it is at an edge
/// it is heading towards, `scroll(dx, dy)` runs every frame (points, x right / y down) and the
/// drag's owner moves its view and grows its box. Stops by itself when the finger leaves the
/// edge, when nothing is pressed any more (a trackpad scroll never drives it) or when a second
/// finger lands (two fingers are a scroll: the drag-select is taken back by its owner).
final class EdgeScroller {
    static let shared = EdgeScroller()
    private let link = FrameLink()
    private var finger: CGPoint = .zero
    private var heading: CGSize = .zero
    private var view: CGRect = .zero
    private var scroll: (Double, Double) -> Void = { _, _ in }

    /// One drag step: the finger (view points, past the edges too), which way it has gone from
    /// where the drag began, the view's visible rectangle, and how to scroll it.
    func follow(finger: CGPoint, heading: CGSize, view: CGRect, scroll: @escaping (Double, Double) -> Void) {
        self.finger = finger; self.heading = heading; self.view = view; self.scroll = scroll
        guard EdgeScroller.mayRun, EdgeScroll.atEdge(finger: finger, heading: heading, view: view) else { stop(); return }
        link.start { [weak self] dt in self?.frame(dt) }
    }

    func stop() {
        link.stop()
        scroll = { _, _ in }
    }

    /// Pressed with one finger (or a Pencil, or a click): the only drags that edge-scroll.
    private static var mayRun: Bool { PressDown.isDown && PressDown.count < 2 && !PressDown.multiTouched }

    private func frame(_ dt: Double) {
        guard EdgeScroller.mayRun else { stop(); return }
        let d = EdgeScroll.step(finger: finger, heading: heading, view: view, dt: dt)
        if d == .zero { if dt > 0 { stop() }; return }
        scroll(Double(d.width), Double(d.height))
    }
}
