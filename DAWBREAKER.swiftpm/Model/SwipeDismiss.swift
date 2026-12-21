// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - A panel swiped away along one axis (Quick Track's header, swiped down to hide it)
//
// While the finger is down the panel IS the finger: it follows 1:1 toward the dismiss side and
// gives a fifth of the distance the other way (resistance, never a dead stop). When the finger
// lifts, the panel goes if it passed `share` of its travel OR was flicked faster than `flick`
// toward the dismiss side, and springs back otherwise; either way the spring starts at the
// finger's own speed. Pure (Foundation only): tools/swipedismiss/check.sh runs it on Linux.

enum SwipeDismiss {
    /// Past this share of the panel's travel, letting go dismisses it.
    static let share = 0.4
    /// A flick faster than this (points per second) dismisses it from any distance.
    static let flick = 500.0
    /// The share of the finger's move the panel makes against the dismiss side.
    static let elastic = 0.2

    /// Where the panel sits for a finger `translation` (positive = toward dismiss).
    static func offset(_ translation: Double) -> Double {
        translation >= 0 ? translation : translation * elastic
    }

    /// Whether letting go at `offset`, moving at `velocity` (points per second, positive =
    /// toward dismiss), hides a panel that travels `travel` points to leave. A flick back
    /// keeps it, however far it was pulled.
    static func dismisses(offset: Double, velocity: Double, travel: Double) -> Bool {
        if velocity < -flick { return false }
        return offset > max(travel, 1) * share || velocity > flick
    }

    /// The spring's starting speed in the unit SwiftUI wants: the whole move per second.
    static func springVelocity(_ velocity: Double, distance: Double) -> Double {
        abs(distance) < 0.5 ? 0 : velocity / distance
    }
}

/// The finger's speed along one axis, from its last moves. Only the moves inside `window`
/// before the release count, so a finger that stopped before lifting lets go at rest.
struct SwipeVelocity {
    static let window = 0.05
    private var samples: [(time: Double, position: Double)] = []

    mutating func reset() { samples.removeAll(keepingCapacity: true) }

    mutating func add(time: Double, position: Double) {
        samples.append((time, position))
        if let last = samples.last, let cut = samples.firstIndex(where: { last.time - $0.time <= Self.window }), cut > 1 {
            // Keep one sample older than the window so a slow, even move still has a span.
            samples.removeFirst(cut - 1)
        }
    }

    /// Points per second at `time` (the release).
    func velocity(at time: Double) -> Double {
        let recent = samples.filter { time - $0.time <= Self.window }
        guard let first = recent.first, let last = recent.last, last.time - first.time > 0.004 else { return 0 }
        return (last.position - first.position) / (last.time - first.time)
    }
}

enum SwipeDismissSelfTest {
    static func failures() -> [String] {
        var f: [String] = []
        func check(_ ok: Bool, _ what: String) { if !ok { f.append(what) } }

        // Track phase.
        check(SwipeDismiss.offset(120) == 120, "R SWIPE: toward dismiss the panel follows the finger 1:1")
        check(SwipeDismiss.offset(-100) == -20, "R SWIPE: the other way it gives a fifth, never stops dead")
        check(SwipeDismiss.offset(0) == 0, "R SWIPE: no move, no offset")

        // Release phase: distance OR velocity.
        check(SwipeDismiss.dismisses(offset: 130, velocity: 0, travel: 300), "R SWIPE: past 40 % of the travel, letting go dismisses")
        check(!SwipeDismiss.dismisses(offset: 110, velocity: 0, travel: 300), "R SWIPE: short of 40 % at rest, it springs back")
        check(SwipeDismiss.dismisses(offset: 20, velocity: 900, travel: 300), "R SWIPE: a quick flick dismisses from a short pull")
        check(!SwipeDismiss.dismisses(offset: 200, velocity: -900, travel: 300), "R SWIPE: a flick back keeps it, however far it was pulled")
        check(!SwipeDismiss.dismisses(offset: -20, velocity: 0, travel: 300), "R SWIPE: pulled the wrong way, it stays")
        check(!SwipeDismiss.dismisses(offset: 0, velocity: 0, travel: 0), "R SWIPE: a panel with no height never leaves on a tap")

        // Spring seeded with the finger's speed, in whole moves per second.
        check(SwipeDismiss.springVelocity(600, distance: 300) == 2, "R SWIPE: 600 pt/s over 300 pt is two whole moves a second")
        check(SwipeDismiss.springVelocity(600, distance: 0.1) == 0, "R SWIPE: nothing left to move starts at rest")

        // The finger's speed.
        var v = SwipeVelocity()
        for i in 0...20 { v.add(time: Double(i) / 120, position: Double(i) * 5) }   // 600 pt/s at 120 Hz
        check(abs(v.velocity(at: 20.0 / 120) - 600) < 1, "R SWIPE: an even move reads its speed")
        check(v.velocity(at: 20.0 / 120 + 0.2) == 0, "R SWIPE: a finger held still before lifting lets go at rest")
        var fast = SwipeVelocity()
        for i in 0...10 { fast.add(time: Double(i) / 120, position: 0) }
        for i in 11...14 { fast.add(time: Double(i) / 120, position: Double(i - 10) * 15) }  // late flick
        check(fast.velocity(at: 14.0 / 120) > 1000, "R SWIPE: a late flick counts, the slow start before it does not")
        var one = SwipeVelocity()
        one.add(time: 0, position: 50)
        check(one.velocity(at: 0) == 0, "R SWIPE: one move has no speed")
        var long = SwipeVelocity()
        for i in 0...600 { long.add(time: Double(i) / 120, position: Double(i)) }
        check(long.sampleCount <= 12, "R SWIPE: only the last moves are kept, however long the drag")
        return f
    }
}

extension SwipeVelocity {
    var sampleCount: Int { samples.count }
}
