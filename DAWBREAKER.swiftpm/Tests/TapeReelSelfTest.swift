// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: the Alternate deck's reel animation (UI/AltTapeDeck.swift)
//
// The packs trade tape (the supply shrinks as the take-up grows, the wound area kept), the tape
// meets each pack on a true tangent, the reels run up and coast down instead of jumping, the
// near-empty reel turns faster, and a jump to the top shuttles the reels backwards and settles.
// Pure numbers only, so it also runs on Linux (tools/reels/check.sh).

enum TapeReelSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        let hub = TapeReelMath.hub, full = TapeReelMath.full
        check(abs(TapeReelMath.packRadius(0) - hub) < 1e-9 && abs(TapeReelMath.packRadius(1) - full) < 1e-9,
              "R REELS: an empty reel must show its hub, a full one the full pack")
        var grows = true, area = true
        var previous = TapeReelMath.packRadius(0)
        for i in 1...20 {
            let f = Double(i) / 20, r = TapeReelMath.packRadius(f)
            if r <= previous { grows = false }
            previous = r
            let total = r * r + pow(TapeReelMath.packRadius(1 - f), 2)
            if abs(total - (hub * hub + full * full)) > 1e-9 { area = false }
        }
        check(grows, "R REELS: the take-up pack must grow as the tape winds on")
        check(area, "R REELS: the tape must only move between the reels (wound area kept)")

        let c = CGPoint(x: 100, y: 100), p = CGPoint(x: 60, y: 300)
        let t = TapeReelMath.tangent(from: p, circle: c, radius: 80, leftSide: true)
        let onCircle = abs(hypot(Double(t.x - c.x), Double(t.y - c.y)) - 80) < 1e-6
        let square = abs(Double((t.x - c.x) * (p.x - t.x) + (t.y - c.y) * (p.y - t.y))) < 1e-6
        check(onCircle && square && t.x < c.x, "R REELS: the tape must leave the pack on a true tangent, on the asked side")

        // Start playing at the top of the tape.
        let m = ReelMotion()
        var now = Date(timeIntervalSince1970: 1_000)
        let frame = 1.0 / 60
        m.step(now, .init(running: false, target: 0, duration: 120))
        now += frame
        m.step(now, .init(running: true, target: 0, duration: 120))
        check(m.speed > 0 && m.speed < 0.2, "R REELS: the reels must run up to speed, not jump to it")
        var l0 = m.leftAngle, r0 = m.rightAngle
        for i in 0..<90 {
            now += frame
            m.step(now, .init(running: true, target: Double(i) * frame / 120, duration: 120))
        }
        check(m.speed > 0.95, "R REELS: after a second and a half the tape must run at play speed")
        now += frame
        l0 = m.leftAngle; r0 = m.rightAngle
        m.step(now, .init(running: true, target: 91 * frame / 120, duration: 120))
        func turned(_ a: Double, _ b: Double) -> Double {
            var d = b - a
            while d > .pi { d -= 2 * .pi }
            while d < -.pi { d += 2 * .pi }
            return d
        }
        let dl = turned(l0, m.leftAngle), dr = turned(r0, m.rightAngle)
        check(dl < 0 && dr < 0, "R REELS: playing, both reels must turn anticlockwise")
        check(abs(dr) > abs(dl) * 1.5, "R REELS: the near-empty take-up reel must turn faster than the full supply reel")

        // Stop: the reels coast, then rest.
        let at = 92 * frame / 120
        now += frame
        m.step(now, .init(running: false, target: at, duration: 120))
        check(m.speed > 0.5, "R REELS: stopping must coast the reels down, not stop them dead")
        for _ in 0..<180 { now += frame; m.step(now, .init(running: false, target: at, duration: 120)) }
        check(m.isSettled(at: at), "R REELS: the reels must come to rest after stopping")

        // Back to the top: a shuttle backwards that slows into place.
        let s = ReelMotion()
        now += frame
        s.step(now, .init(running: false, target: 0.6, duration: 240))
        var backwards = false
        for _ in 0..<240 {
            now += frame
            s.step(now, .init(running: false, target: 0, duration: 240))
            if s.speed < -1 { backwards = true }
        }
        check(backwards, "R REELS: going back to the top must spin the reels backwards fast")
        check(s.isSettled(at: 0) && s.shown == 0, "R REELS: the shuttle must settle exactly at the top of the tape")

        // Reduce Motion: the packs follow the tape, nothing turns.
        let still = ReelMotion()
        still.step(now, .init(running: true, target: 0.3, duration: 60), snap: true)
        now += frame
        still.step(now, .init(running: true, target: 0.4, duration: 60), snap: true)
        check(still.shown == 0.4 && still.speed == 0, "R REELS: with Reduce Motion the packs must show the place without spinning")
    }
}
