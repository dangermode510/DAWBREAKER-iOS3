// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - Virtual knob gestures (one gesture language for every knob)
//
// Tyrone: "all knobs must be (Virtual Knob): a type of range control in which the available
// values are displayed on a circle (or a fragment of a circle)". Every knob in the app maps
// its value onto the same 270° arc (-135° … +135° from straight up) and turns with this one
// engine, whatever it looks like:
//
//   • Vertical drag (Settings › Knobs › Knob Drag: VERTICAL, the default): up or right turns it
//     up, down or left turns it down. `travel` points of drag cover the whole range.
//   • Circular drag (Knob Drag: CIRCULAR): the knob follows the finger round its centre. Move
//     further out from the knob for finer control (the same angle takes a longer path).
//   • Fine adjust: drag slowly and the knob moves at a quarter of the rate, so a value can be
//     set exactly; speed up again and it goes back to full rate.
//   • Double-tap: the default value (or the knob's own double-tap action).
//   • A 3 pt dead zone, so a tap never nudges the value.
//
// This file has no DAWBREAKER dependencies, so the stock apps (BreakBoss, MS26, Red Clip,
// Console E) carry the same file in their own repos; see docs/STATUS.md.

/// The maths of one turn: feed it finger positions, it gives back the knob's 0…1 value.
struct KnobTurn {
    enum Mode: String, CaseIterable {
        case vertical, circular
        var title: String { self == .vertical ? "Vertical" : "Circular" }
    }

    /// Settings › Knobs › Knob Drag (stored per iPad).
    static let modeKey = "DAWBREAKER.KnobDragMode.v1"
    static var mode: Mode { Mode(rawValue: UserDefaults.standard.string(forKey: modeKey) ?? "") ?? .vertical }

    /// The arc every knob's values sit on: 270°, from -135° (minimum) to +135° (maximum).
    static let sweepDegrees = 270.0
    static let startDegrees = -135.0
    /// Pointer angle (degrees clockwise from straight up) for a 0…1 value.
    static func angle(_ normalized: Double) -> Double { startDegrees + min(max(normalized, 0), 1) * sweepDegrees }

    /// Points of vertical drag for the whole range at full rate.
    static let standardTravel = 200.0
    /// Movement before a touch counts as a turn (so taps never move the knob).
    static let slack: CGFloat = 3
    /// Fine adjust: the rate when the finger moves slowly.
    static let fineGain = 0.25
    /// Finger speeds (points per second) between which the rate goes from fine to full.
    static let slowSpeed = 40.0
    static let fastSpeed = 160.0
    /// How much a horizontal move counts in vertical mode (right = up).
    static let horizontalShare = 0.6
    /// Inside this radius round the centre a circular drag waits (the angle is unreliable there).
    static let circularDeadRadius: CGFloat = 6
    /// Two taps within this window are a double-tap.
    static let doubleTapWindow = 0.35

    let mode: Mode
    let travel: Double
    /// Degrees of the knob's printed arc (270 unless its art says otherwise); a circular drag
    /// moves the value by the finger's angle over this.
    let sweep: Double
    let center: CGPoint
    private(set) var value: Double
    /// True once the finger has moved past the slack: the touch is a turn, not a tap.
    private(set) var turning = false
    /// True while the slow-drag fine rate is in force.
    private(set) var fine = false
    /// Where the finger landed.
    let origin: CGPoint
    private var last: CGPoint
    private var lastTime: Date
    private var speed: Double

    init(value: Double, at location: CGPoint, center: CGPoint, travel: Double = KnobTurn.standardTravel,
         sweep: Double = KnobTurn.sweepDegrees, mode: Mode = KnobTurn.mode, time: Date = Date()) {
        self.value = min(max(value, 0), 1)
        self.origin = location
        self.last = location
        self.lastTime = time
        self.center = center
        self.travel = max(travel, 1)
        self.sweep = max(sweep, 1)
        self.mode = mode
        self.speed = KnobTurn.fastSpeed
    }

    /// The rate for a smoothed finger speed: `fineGain` when slow, 1 when fast.
    static func gain(forSpeed s: Double) -> Double {
        let t = min(max((s - slowSpeed) / (fastSpeed - slowSpeed), 0), 1)
        let smooth = t * t * (3 - 2 * t)
        return fineGain + (1 - fineGain) * smooth
    }

    /// Signed angle change (degrees) from `a` to `b`, the short way round.
    static func angleDelta(from a: Double, to b: Double) -> Double {
        var d = (b - a).truncatingRemainder(dividingBy: 360)
        if d > 180 { d -= 360 }
        if d <= -180 { d += 360 }
        return d
    }

    /// Degrees clockwise from straight up of `p` round `c`.
    static func bearing(of p: CGPoint, around c: CGPoint) -> Double {
        atan2(Double(p.x - c.x), Double(c.y - p.y)) * 180 / .pi
    }

    /// Feeds one finger position. Returns the new 0…1 value, or nil while the touch is still
    /// inside the slack (not a turn yet).
    mutating func move(to p: CGPoint, time: Date = Date()) -> Double? {
        if !turning {
            guard hypot(Double(p.x - origin.x), Double(p.y - origin.y)) > Double(KnobTurn.slack) else { return nil }
            turning = true
            // Start counting from here, so leaving the dead zone isn't a jump.
            last = p
            lastTime = time
            return value
        }
        defer { last = p; lastTime = time }
        switch mode {
        case .circular:
            let r0 = hypot(Double(last.x - center.x), Double(last.y - center.y))
            let r1 = hypot(Double(p.x - center.x), Double(p.y - center.y))
            guard r0 > Double(KnobTurn.circularDeadRadius), r1 > Double(KnobTurn.circularDeadRadius) else { return value }
            let d = KnobTurn.angleDelta(from: KnobTurn.bearing(of: last, around: center), to: KnobTurn.bearing(of: p, around: center))
            fine = false
            value = min(max(value + d / sweep, 0), 1)
        case .vertical:
            let dx = Double(p.x - last.x), dy = Double(p.y - last.y)
            let dt = max(time.timeIntervalSince(lastTime), 1.0 / 240)
            speed = speed * 0.6 + (hypot(dx, dy) / dt) * 0.4
            let g = KnobTurn.gain(forSpeed: speed)
            fine = g < 0.5
            let step = (-dy + dx * KnobTurn.horizontalShare) / travel
            value = min(max(value + step * g, 0), 1)
        }
        return value
    }

    /// A 0…1 value snapped to one of `count` steps (stepped knobs: selectors, ratios).
    static func step(_ normalized: Double, count: Int) -> Int {
        guard count > 1 else { return 0 }
        return min(count - 1, max(0, Int((min(max(normalized, 0), 1) * Double(count - 1)).rounded())))
    }
}

/// The gesture side: attach to the knob's touch area. The knob's centre is the middle of the
/// view it's attached to, unless `center` says otherwise (in that view's own space).
struct KnobTurnModifier: ViewModifier {
    /// The knob's value now, 0…1.
    let value: Double
    var travel: Double = KnobTurn.standardTravel
    var sweep: Double = KnobTurn.sweepDegrees
    var center: CGPoint? = nil
    /// High priority: the knob turns instead of a scroll view behind it scrolling.
    var highPriority = false
    /// 0 takes the touch at once and counts taps here (double-tap). More than 0 lets taps go
    /// past to the knob's own tap gestures (then double-tap must be handled there).
    var minimumDistance: CGFloat = 0
    var onBegin: () -> Void = {}
    let onChange: (Double) -> Void
    var onEnd: () -> Void = {}
    /// Double-tap (usually: back to the default). Nil: double-tap does nothing.
    var onDoubleTap: (() -> Void)? = nil

    @State private var turn: KnobTurn?
    @State private var size: CGSize = .zero
    @State private var lastTap = Date.distantPast

    private var drag: some Gesture {
        DragGesture(minimumDistance: minimumDistance)
            .onChanged { g in
                // A new touch (or one after a drag the system cancelled without an end): start over,
                // closing a turn that never got its end.
                if let old = turn, old.origin != g.startLocation {
                    turn = nil
                    if old.turning { onEnd() }
                }
                if turn == nil {
                    let c = center ?? CGPoint(x: size.width / 2, y: size.height / 2)
                    turn = KnobTurn(value: value, at: g.startLocation, center: c, travel: travel, sweep: sweep, time: g.time)
                }
                let wasTurning = turn?.turning ?? false
                guard let v = turn?.move(to: g.location, time: g.time) else { return }
                if !wasTurning { onBegin() }
                onChange(v)
            }
            .onEnded { g in
                let wasTurning = turn?.turning ?? false
                turn = nil
                if wasTurning { onEnd(); return }
                // A tap: the second within the window is a double-tap.
                if let onDoubleTap, g.time.timeIntervalSince(lastTap) < KnobTurn.doubleTapWindow {
                    lastTap = .distantPast
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    onDoubleTap()
                } else {
                    lastTap = g.time
                }
            }
    }

    @ViewBuilder func body(content: Content) -> some View {
        let measured = content.background(
            GeometryReader { geo in
                Color.clear
                    .onAppear { size = geo.size }
                    .onChange(of: geo.size) { size = $0 }
            }
            .allowsHitTesting(false)
        )
        if highPriority {
            measured.highPriorityGesture(drag)
        } else {
            measured.gesture(drag)
        }
    }
}

extension View {
    /// Turns this view into a virtual knob's touch area (see `KnobTurn`).
    func knobTurn(value: Double, travel: Double = KnobTurn.standardTravel, sweep: Double = KnobTurn.sweepDegrees, center: CGPoint? = nil,
                  highPriority: Bool = false, minimumDistance: CGFloat = 0, onBegin: @escaping () -> Void = {},
                  onChange: @escaping (Double) -> Void, onEnd: @escaping () -> Void = {},
                  onDoubleTap: (() -> Void)? = nil) -> some View {
        modifier(KnobTurnModifier(value: value, travel: travel, sweep: sweep, center: center, highPriority: highPriority,
                                  minimumDistance: minimumDistance,
                                  onBegin: onBegin, onChange: onChange, onEnd: onEnd, onDoubleTap: onDoubleTap))
    }
}
