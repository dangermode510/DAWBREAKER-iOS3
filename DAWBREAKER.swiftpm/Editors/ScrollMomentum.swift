// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import QuartzCore
import UIKit

// MARK: - Two-finger scroll that glides on (Tracks area, piano roll)
//
// The Tracks area and the piano roll scroll with their own two-finger recognizers (they need
// one-axis locking and live alongside clip and note drags), so they never had the glide a
// system scroll view has: the view stopped dead the instant the fingers left the glass, which
// read as a jolt at the end of every flick. `ScrollMomentum` keeps the speed of the last moves
// and, after the fingers lift, carries the view on at the screen's rate (120 Hz on ProMotion),
// slowing like a system scroll view. Fingers (or a trackpad scroll) coming down stop it at once.
//
// It only ever calls the same pan the fingers call, so it scrolls on the axis the touch locked
// to and never moves anything else.

/// The glide's maths (pure, checked by the self-test R SCROLL GLIDE).
enum ScrollGlide {
    /// UIScrollView's normal deceleration: the speed kept per millisecond.
    static let keepPerMillisecond = 0.998
    /// Slower than this (points per second) at release: no glide.
    static let startSpeed = 120.0
    /// Slower than this while gliding: stop.
    static let stopSpeed = 12.0
    /// Fastest glide start (points per second), so one wild flick can't fling the song away.
    static let maxSpeed = 9000.0
    /// A finger held still this long before lifting means no glide.
    static let staleSeconds = 0.06

    /// One frame of glide: how far to move and the speed after it.
    static func step(velocity v: CGPoint, dt: Double) -> (move: CGPoint, velocity: CGPoint) {
        let keep = pow(keepPerMillisecond, dt * 1000)
        // The distance travelled over the frame while slowing (the decay's integral).
        let k = log(keepPerMillisecond) * 1000            // per second (negative)
        let travel = abs(k) < 1e-12 ? dt : (keep - 1) / k
        return (CGPoint(x: Double(v.x) * travel, y: Double(v.y) * travel), CGPoint(x: Double(v.x) * keep, y: Double(v.y) * keep))
    }

    /// The speed to start gliding at, from the recent moves' speed; nil = no glide.
    static func launch(velocity v: CGPoint, sinceLastMove: Double) -> CGPoint? {
        guard sinceLastMove < staleSeconds else { return nil }
        let speed = Double(hypot(v.x, v.y))
        guard speed >= startSpeed else { return nil }
        let scale = speed > maxSpeed ? maxSpeed / speed : 1
        return CGPoint(x: Double(v.x) * scale, y: Double(v.y) * scale)
    }

    /// Blends one move into the running speed (recent moves count most).
    static func blend(_ old: CGPoint, move d: CGPoint, dt: Double) -> CGPoint {
        guard dt > 0.0005 else { return old }
        let nx = Double(d.x) / dt, ny = Double(d.y) / dt
        let w = min(1, dt / 0.03)               // about the last 30 ms
        return CGPoint(x: Double(old.x) + (nx - Double(old.x)) * w, y: Double(old.y) + (ny - Double(old.y)) * w)
    }
}

/// Main thread. One per scrolling view.
final class ScrollMomentum: NSObject {
    private var velocity: CGPoint = .zero
    private var lastMove: CFTimeInterval = 0
    private var link: CADisplayLink?
    private var lastFrame: CFTimeInterval = 0
    private var apply: ((CGPoint) -> Void)?

    var isGliding: Bool { link != nil }

    /// The fingers moved the view by `d` (the same delta the view was scrolled by).
    func moved(_ d: CGPoint) {
        let now = CACurrentMediaTime()
        let dt = lastMove == 0 ? 0 : now - lastMove
        velocity = lastMove == 0 || dt > 0.1 ? .zero : ScrollGlide.blend(velocity, move: d, dt: dt)
        lastMove = now
    }

    /// Fingers (or a trackpad scroll) came down: stop gliding and start measuring afresh.
    func touched() {
        stop()
        velocity = .zero
        lastMove = 0
    }

    /// The fingers lifted: glide on with `apply` (called with each frame's move).
    func released(_ apply: @escaping (CGPoint) -> Void) {
        let since = lastMove == 0 ? .infinity : CACurrentMediaTime() - lastMove
        let start = ScrollGlide.launch(velocity: velocity, sinceLastMove: since)
        velocity = .zero
        lastMove = 0
        guard let start else { return }
        stop()
        velocity = start
        self.apply = apply
        lastFrame = 0
        let l = CADisplayLink(target: self, selector: #selector(frame(_:)))
        let hz = Float(UIScreen.main.maximumFramesPerSecond >= 100 ? 120 : 60)
        l.preferredFrameRateRange = CAFrameRateRange(minimum: hz / 2, maximum: hz, preferred: hz)
        l.add(to: .main, forMode: .common)
        link = l
    }

    func stop() {
        link?.invalidate()
        link = nil
        apply = nil
    }

    @objc private func frame(_ l: CADisplayLink) {
        let now = l.timestamp
        let dt = lastFrame == 0 ? l.targetTimestamp - now : min(0.05, now - lastFrame)
        lastFrame = now
        let s = ScrollGlide.step(velocity: velocity, dt: max(0.001, dt))
        velocity = s.velocity
        apply?(s.move)
        if Double(hypot(velocity.x, velocity.y)) < ScrollGlide.stopSpeed { stop(); velocity = .zero }
    }
}
