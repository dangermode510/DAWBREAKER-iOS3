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
//     up, down or left turns it down. Each turn locks to the axis it starts along (up / down or
//     sideways), so wobble on a trackpad or mouse never reverses it. `travel` points of drag cover the whole range.
//   • Circular drag (Knob Drag: CIRCULAR): the knob follows the finger round its centre. Move
//     further out from the knob for finer control (the same angle takes a longer path).
//   • Fine adjust: drag slowly and the knob moves at a fifth of the rate, so a value can be
//     set exactly; speed up again and it goes back to full rate. Trackpad / mouse click-drags
//     keep the full rate (the pointer's acceleration already does that job); Shift is fine.
//   • Trackpad two-finger scroll or mouse wheel over a knob turns it (KnobWheel, below).
//   • Double-tap: the default value (or the knob's own double-tap action).
//   • Weight (`weighted`): every knob has Console E's / Red Clip's heavy, damped drag: a 6 pt
//     break-away before it moves, at least 450 pt of drag for a full sweep, a fifth of the rate
//     when the finger creeps.
//   • The finger is read on the SCREEN, not in the knob's own space, so a knob whose art turns
//     with its value, or a mixer strip that scrolls under the finger, can never flip the
//     direction (Tyrone, 2026-11-05: "pulling down goes up and pulling up goes down and then
//     it switches"). Up is always up, on touch, trackpad and mouse. While a knob turns, the
//     scroll view holding it keeps still (KnobTurnActivity, UI/KnobScrollGuard.swift).
//
// This file has no DAWBREAKER dependencies, so the stock apps (MS26, Red Clip,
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

    /// Points of vertical drag for the whole range at full rate (before `weighted`).
    static let standardTravel = 200.0
    /// Movement before a touch counts as a turn: a real pot's static friction, so a resting or
    /// tapping finger never nudges it (Console E's break-away, 6 pt).
    static let slack: CGFloat = 6
    /// Fine adjust: the rate when the finger moves slowly (Console E: 0.12 of 0.6 °/pt).
    static let fineGain = 0.2

    /// The weight every knob turns with (Tyrone, 2026-11-05: "i want the knobs to behave the same
    /// way they do in console e and redclip ... i want every single knob on this app to have a
    /// little more drag"). A full sweep takes at least `heavyTravel` points at full rate, Console
    /// E's own knobs' rate (0.6 °/pt over 270°), and never less than 1.5 × the knob's own travel;
    /// knobs already that heavy (Red Clip's 900) keep theirs.
    static let heavyTravel = 450.0
    static func weighted(_ travel: Double) -> Double {
        travel >= heavyTravel ? travel : max(travel * 1.5, min(travel * 2.25, heavyTravel))
    }
    /// Finger speeds (points per second) between which the rate goes from fine to full.
    static let slowSpeed = 40.0
    static let fastSpeed = 160.0
    /// How much a horizontal move counts in vertical mode (right = up).
    static let horizontalShare = 0.6
    /// Vertical mode: travel (pt) after the dead zone before the turn picks its axis. From then on
    /// only that axis counts, so sideways wobble (a trackpad or mouse never moves dead straight)
    /// can never pull an upward drag down. Until then only up / down counts.
    static let axisDecideAfter = 8.0
    /// A turn locks sideways only when it is clearly sideways: this many times more across than
    /// up / down. Anything less is an up / down turn (Tyrone, 2026-11-06, trackpad: "up and down
    /// left and right it goes all over the place"; a slanted trackpad stroke locked sideways and
    /// then followed the wobble).
    static let sidewaysDominance = 1.6
    /// How quickly the finger-speed reading follows the finger (seconds). Read over time, not per
    /// event, so the uneven, coalesced events of a trackpad never flick the rate between fine and
    /// full mid-turn.
    static let speedSmoothing = 0.07
    /// Shift held on a hardware keyboard: fine adjustment for as long as it is held (trackpad,
    /// mouse and wheel turns, and touch). Set by the app's key handling (UI/KeyHost.swift).
    static var fineKeyDown = false
    /// Inside this radius round the centre a circular drag waits (the angle is unreliable there).
    static let circularDeadRadius: CGFloat = 6
    /// Two taps within this window are a double-tap.
    static let doubleTapWindow = 0.35

    let mode: Mode
    let travel: Double
    /// A trackpad / mouse click-drag or a scroll over the knob (not a finger): the pointer's own
    /// acceleration already makes slow moves small, so the speed-based fine rate is off (it made
    /// the knob crawl) and Shift gives fine instead.
    let pointer: Bool
    /// Degrees of the knob's printed arc (270 unless its art says otherwise); a circular drag
    /// moves the value by the finger's angle over this.
    let sweep: Double
    private(set) var center: CGPoint
    private(set) var value: Double
    /// True once the finger has moved past the slack: the touch is a turn, not a tap.
    private(set) var turning = false
    /// True while the slow-drag fine rate is in force.
    private(set) var fine = false
    /// Where the finger landed.
    private(set) var origin: CGPoint
    private var last: CGPoint
    private var lastTime: Date
    private var speed: Double
    /// Vertical mode: where the turn began (past the dead zone) and the axis it locked to
    /// (nil until `axisDecideAfter` of travel; up / down counts until then).
    private var turnStart: CGPoint = .zero
    private var horizontal: Bool?

    init(value: Double, at location: CGPoint, center: CGPoint, travel: Double = KnobTurn.standardTravel,
         sweep: Double = KnobTurn.sweepDegrees, mode: Mode = KnobTurn.mode, pointer: Bool = false, time: Date = Date()) {
        self.value = min(max(value, 0), 1)
        self.origin = location
        self.last = location
        self.lastTime = time
        self.center = center
        self.travel = max(travel, 1)
        self.sweep = max(sweep, 1)
        self.mode = mode
        self.pointer = pointer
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
            turnStart = p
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
            let follow = 1 - exp(-dt / KnobTurn.speedSmoothing)
            speed += (hypot(dx, dy) / dt - speed) * follow
            let g: Double
            if KnobTurn.fineKeyDown { g = KnobTurn.fineGain }
            else if pointer { g = 1 }
            else { g = KnobTurn.gain(forSpeed: speed) }
            fine = g < 0.5
            if horizontal == nil {
                let tx = Double(p.x - turnStart.x), ty = Double(p.y - turnStart.y)
                if hypot(tx, ty) >= KnobTurn.axisDecideAfter { horizontal = abs(tx) > abs(ty) * KnobTurn.sidewaysDominance }
            }
            let step = (horizontal == true ? dx * KnobTurn.horizontalShare : -dy) / travel
            value = min(max(value + step * g, 0), 1)
        }
        return value
    }

    /// The same touch, re-expressed after the view was measured again (see `KnobScreenMap`):
    /// where it landed, where it is now and the knob's centre, in the new units. The value and
    /// the turn so far are kept, so nothing jumps.
    mutating func rebase(origin o: CGPoint, last l: CGPoint, center c: CGPoint) {
        turnStart = CGPoint(x: turnStart.x - origin.x + o.x, y: turnStart.y - origin.y + o.y)
        origin = o
        last = l
        center = c
    }

    /// A 0…1 value snapped to one of `count` steps (stepped knobs: selectors, ratios).
    static func step(_ normalized: Double, count: Int) -> Int {
        guard count > 1 else { return 0 }
        return min(count - 1, max(0, Int((min(max(normalized, 0), 1) * Double(count - 1)).rounded())))
    }
}

/// While any knob turns, scroll views that hold knobs keep still (UI/KnobScrollGuard.swift
/// listens), so the content never slides under the finger mid-turn.
enum KnobTurnActivity {
    static let began = Notification.Name("DAWBREAKER.KnobTurn.began")
    static let ended = Notification.Name("DAWBREAKER.KnobTurn.ended")
    /// Knobs turning right now (main thread).
    private(set) static var count = 0
    static var isTurning: Bool { count > 0 }
    static func begin() {
        count += 1
        if count == 1 { NotificationCenter.default.post(name: began, object: nil) }
    }
    static func end() {
        guard count > 0 else { return }
        count -= 1
        if count == 0 { NotificationCenter.default.post(name: ended, object: nil) }
    }
}

/// Screen points → the knob view's own units. The drag is read in SCREEN space (.global), never
/// in the knob's local space: a knob whose art rotates with its value (Console E's caps, the
/// 500-series faces) or that sits in a scroll view that moves (the mixer) has a local space that
/// turns or slides under the finger, which read as "up goes down, then it flips". The finger's
/// screen movement is turned back into the view's own units with the view's scale on screen, so
/// every knob's `travel` keeps its feel inside a zoomed face.
struct KnobScreenMap: Equatable {
    /// The view's top-left on screen, and screen points per local unit.
    var origin: CGPoint = .zero
    var scale: CGFloat = 1

    /// From the view's layout size and its frame on screen (scale 1 when unmeasured).
    init(localSize: CGSize = .zero, screenFrame: CGRect = .zero) {
        origin = screenFrame.origin
        let s = localSize.width > 0.5 ? screenFrame.width / localSize.width : 1
        scale = s.isFinite && s > 0.01 ? s : 1
    }

    /// A screen point in the view's own units (unrotated, unscrolled).
    func local(_ p: CGPoint) -> CGPoint {
        CGPoint(x: (p.x - origin.x) / scale, y: (p.y - origin.y) / scale)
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
    /// Where this touch landed on screen, and the screen map taken when it landed.
    @State private var touchStart: CGPoint?
    @State private var map = KnobScreenMap()
    @State private var lastTouch: CGPoint?
    /// This touch is holding the scroll views still (from the moment it lands on the knob).
    @State private var holding = false
    @State private var size: CGSize = .zero
    @State private var screenFrame: CGRect = .zero
    /// Set when a touch lands: the view's place on screen is read once, then (no per-scroll cost).
    @State private var measureNow = false
    @State private var lastTap = Date.distantPast
    /// This knob as the trackpad scroll sees it (KnobWheel): kept up to date on every redraw, so
    /// a scroll always starts from the knob's value now.
    @State private var wheel = KnobWheelTarget()

    private func close() {
        let wasTurning = turn?.turning ?? false
        turn = nil
        touchStart = nil
        lastTouch = nil
        if holding { holding = false; KnobTurnActivity.end() }
        if wasTurning { onEnd() }
    }

    private var localCenter: CGPoint { center ?? CGPoint(x: size.width / 2, y: size.height / 2) }

    /// The fresh measurement arrived: carry the touch over to it.
    private func measured(_ frame: CGRect) {
        screenFrame = frame
        measureNow = false
        let fresh = KnobScreenMap(localSize: size, screenFrame: frame)
        guard fresh != map else { return }
        map = fresh
        if let start = touchStart {
            turn?.rebase(origin: fresh.local(start), last: fresh.local(lastTouch ?? start), center: localCenter)
        }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: minimumDistance, coordinateSpace: .global)
            .onChanged { g in
                // A new touch (or one after a drag the system cancelled without an end): start over,
                // closing a turn that never got its end.
                if turn != nil, touchStart != g.startLocation { close() }
                if turn == nil {
                    // Start from the last measurement, and take a fresh one (the view may have
                    // scrolled since); `measured` carries the touch over when it arrives.
                    map = KnobScreenMap(localSize: size, screenFrame: screenFrame)
                    touchStart = g.startLocation
                    measureNow = true
                    // A drag that lands on a knob turns the knob, never the page: the scroll views
                    // keep still from touch-down (a trackpad click-drag could otherwise start the
                    // scroll before the knob's 3 pt dead zone was crossed).
                    if !holding { holding = true; KnobTurnActivity.begin() }
                    turn = KnobTurn(value: value, at: map.local(g.startLocation), center: localCenter,
                                    travel: KnobTurn.weighted(travel), sweep: sweep,
                                    pointer: wheel.pointerRecently(at: Date()), time: g.time)
                }
                lastTouch = g.location
                let wasTurning = turn?.turning ?? false
                guard let v = turn?.move(to: map.local(g.location), time: g.time) else { return }
                if !wasTurning { onBegin() }
                onChange(v)
            }
            .onEnded { g in
                let wasTurning = turn?.turning ?? false
                close()
                if wasTurning { return }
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
        let _ = wheel.update(value: value, travel: travel, onBegin: onBegin, onChange: onChange, onEnd: onEnd)
        let sized = content.background(
            GeometryReader { geo in
                ZStack {
                    Color.clear
                        .onAppear { size = geo.size; screenFrame = geo.frame(in: .global) }
                        .onChange(of: geo.size) { size = $0 }
                    // Measured only when a touch lands, so scrolling a page of knobs costs nothing.
                    if measureNow {
                        Color.clear.onAppear { measured(geo.frame(in: .global)) }
                    }
                }
            }
            .allowsHitTesting(false)
        )
        // The pointer over the knob: a trackpad scroll here turns it (KnobWheel), and a click-drag
        // that starts here is a pointer drag (no speed-based fine rate; Shift is fine).
        .onContinuousHover(coordinateSpace: .global) { phase in
            switch phase {
            case .active: KnobWheel.hover(wheel)
            case .ended: KnobWheel.unhover(wheel)
            }
        }
        // A knob that goes away mid-turn (strip closed, window shut) still lets scroll views go.
        .onDisappear {
            if holding { holding = false; KnobTurnActivity.end() }
            turn = nil; touchStart = nil; lastTouch = nil
            KnobWheel.unhover(wheel)
        }
        if highPriority {
            sized.highPriorityGesture(drag)
        } else {
            sized.gesture(drag)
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

// MARK: - Trackpad scroll / mouse wheel turns the knob under the pointer
//
// Tyrone, 2026-11-06 (mixer, Console E knobs, trackpad): "up and down left and right it goes all
// over the place". A two-finger swipe over a knob scrolled the mixer round under the pointer
// instead of turning the knob. Now a scroll that STARTS with the pointer on a knob turns that knob
// (swipe up / right = up, the same as a drag), with the knob's weight and break-away, Shift for
// fine, and the mixer keeps still for the whole swipe. A scroll that starts between knobs still
// scrolls the mixer, and keeps scrolling it when it passes over knobs. Settings › Knobs ›
// Trackpad Scroll turns this off.
//
// One recognizer per window (scroll events only, never touches) does it for every knob: the knob
// under the pointer is known from SwiftUI's hover, so there is no per-knob UIKit view.

/// One knob as the scroll sees it. A class held in the knob's @State and refreshed on every redraw.
final class KnobWheelTarget {
    private(set) var value = 0.0
    private(set) var travel = KnobTurn.standardTravel
    private(set) var onBegin: () -> Void = {}
    private(set) var onChange: (Double) -> Void = { _ in }
    private(set) var onEnd: () -> Void = {}
    /// The last time the pointer was seen over this knob.
    var lastHover = Date.distantPast

    func update(value: Double, travel: Double, onBegin: @escaping () -> Void,
                onChange: @escaping (Double) -> Void, onEnd: @escaping () -> Void) {
        self.value = value; self.travel = travel
        self.onBegin = onBegin; self.onChange = onChange; self.onEnd = onEnd
    }

    /// A touch that lands just after the pointer was over the knob is the pointer's click, not a finger.
    func pointerRecently(at now: Date) -> Bool {
        KnobWheel.hovered === self || now.timeIntervalSince(lastHover) < KnobWheel.pointerWindow
    }
}

enum KnobWheel {
    /// Settings › Knobs › Trackpad Scroll (stored per iPad; on unless switched off).
    static let enabledKey = "DAWBREAKER.KnobScrollTurns.v1"
    static var enabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
    /// A touch this soon after the pointer left the knob still counts as the pointer (seconds).
    static let pointerWindow = 0.6

    /// The knob under the pointer now (main thread).
    private(set) static weak var hovered: KnobWheelTarget?

    static func hover(_ t: KnobWheelTarget) {
        t.lastHover = Date()
        guard hovered !== t else { return }
        hovered = t
        installIfNeeded()
    }

    static func unhover(_ t: KnobWheelTarget) {
        if hovered === t { hovered = nil }
    }

    /// The vertical turn a scroll gives: a swipe's travel, read like a drag (up / right = up).
    /// Pure, checked by the self-test.
    static func turn(from value: Double, travel: Double, translations: [CGPoint], fine: Bool = false) -> Double {
        let was = KnobTurn.fineKeyDown
        KnobTurn.fineKeyDown = fine
        defer { KnobTurn.fineKeyDown = was }
        let t0 = Date(timeIntervalSinceReferenceDate: 0)
        var turn = KnobTurn(value: value, at: .zero, center: .zero, travel: KnobTurn.weighted(travel), mode: .vertical, pointer: true, time: t0)
        for (i, p) in translations.enumerated() { _ = turn.move(to: p, time: t0.addingTimeInterval(Double(i + 1) / 120)) }
        return turn.value
    }

    private static let delegate = WheelDelegate()

    /// Puts the scroll recognizer on every window of the app that doesn't have one yet.
    private static func installIfNeeded() {
        for scene in UIApplication.shared.connectedScenes {
            guard let ws = scene as? UIWindowScene else { continue }
            for w in ws.windows where !(w.gestureRecognizers ?? []).contains(where: { $0 is WheelRecognizer }) {
                let r = WheelRecognizer(target: delegate, action: #selector(WheelDelegate.scrolled(_:)))
                r.allowedScrollTypesMask = .all
                r.allowedTouchTypes = []
                r.cancelsTouchesInView = false
                r.delaysTouchesBegan = false
                r.delaysTouchesEnded = false
                r.delegate = delegate
                w.addGestureRecognizer(r)
            }
        }
    }

    private final class WheelRecognizer: UIPanGestureRecognizer {}

    private final class WheelDelegate: NSObject, UIGestureRecognizerDelegate {
        private weak var target: KnobWheelTarget?
        private var turn: KnobTurn?
        private var holding = false

        /// Only a scroll that starts on a knob, while no finger is turning one.
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            KnobWheel.enabled && KnobWheel.hovered != nil && !KnobTurnActivity.isTurning
        }

        /// It starts alongside the scroll view's own pan, then holds that pan still (KnobTurnActivity).
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        @objc func scrolled(_ g: UIPanGestureRecognizer) {
            switch g.state {
            case .began:
                guard let t = KnobWheel.hovered else { return }
                target = t
                if !holding { holding = true; KnobTurnActivity.begin() }
                turn = KnobTurn(value: t.value, at: .zero, center: .zero, travel: KnobTurn.weighted(t.travel),
                                mode: .vertical, pointer: true, time: Date())
                move(g)
            case .changed:
                move(g)
            default:
                if turn?.turning == true { target?.onEnd() }
                turn = nil; target = nil
                if holding { holding = false; KnobTurnActivity.end() }
            }
        }

        private func move(_ g: UIPanGestureRecognizer) {
            guard let t = target, turn != nil else { return }
            let was = KnobTurn.fineKeyDown
            if g.modifierFlags.contains(.shift) { KnobTurn.fineKeyDown = true }
            defer { KnobTurn.fineKeyDown = was }
            let wasTurning = turn?.turning ?? false
            guard let v = turn?.move(to: g.translation(in: nil), time: Date()) else { return }
            if !wasTurning { t.onBegin() }
            t.onChange(v)
        }
    }
}
