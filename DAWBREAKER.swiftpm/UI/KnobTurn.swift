// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - Virtual knob gestures (one gesture language for every knob)
//
// Every knob is a Virtual Knob: a range control whose values are shown on a circle (or a
// fragment of a circle). Every knob in the app maps
// its value onto the same 270° arc (-135° … +135° from straight up) and turns with this one
// engine, whatever it looks like:
//
//   • Vertical drag (the only way): touch or click the
//     knob and slide up to turn it up, down to turn it down. Only up / down counts, so sideways
//     wobble on a trackpad or mouse never moves it. `travel` points of drag cover the whole range.
//   • EVERY knob turns this way and no other (2026-11-06: click / touch and
//     drag up and down only): no circular drag, no sideways, no
//     swipe or scroll. The old Circular setting is gone; `Mode.circular` is kept only so the
//     maths stays checked, nothing in the app uses it.
//   • Fine adjust: hold Shift (hardware keyboard) and the knob moves at a fifth of the rate.
//     The rate is otherwise always the same, however fast or slow the drag (the old slow-drag
//     fine rate made trackpad drags crawl and the speed jump about).
//   • Double-tap: the default value (or the knob's own double-tap action).
//   • Weight (`weighted`): every knob has Console E's / Red Clip's heavy, damped drag: a 6 pt
//     break-away before it moves, at least 450 pt of drag for a full sweep.
//   • Vintage feel (`Feel.vintage`, UI/KnobWeight.swift): the vintage compressor faces' knobs
//     are heavier still, a greased pot: 10 pt break-away, 700 pt for a full sweep, and a fast
//     flick only gets part of its distance.
//   • The finger is read on the SCREEN, not in the knob's own space, so a knob whose art turns
//     with its value, or a mixer strip that scrolls under the finger, can never flip the
//     direction (2026-11-05). Up is always up, on touch, trackpad and mouse. While a knob turns, the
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

    /// How heavy the knob is under the finger: the app's standard weight, or the vintage
    /// hardware faces' greased pot (KnobWeight).
    enum Feel { case standard, vintage }

    /// Every knob in the app: vertical (click / touch and slide up / down). The old Settings ›
    /// Knobs › Knob Drag choice is gone (2026-11-06).
    static var mode: Mode { .vertical }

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

    /// The weight every knob turns with (2026-11-05: every knob has the drag of Console E's and
    /// Red Clip's knobs). A full sweep takes at least `heavyTravel` points at full rate, Console
    /// E's own knobs' rate (0.6 °/pt over 270°), and never less than 1.5 × the knob's own travel;
    /// knobs already that heavy (Red Clip's 900) keep theirs.
    static let heavyTravel = 450.0
    static func weighted(_ travel: Double) -> Double {
        travel >= heavyTravel ? travel : max(travel * 1.5, min(travel * 2.25, heavyTravel))
    }
    // Vertical mode is up / down only (2026-11-06; sideways used to count as well, and a slanted
    // trackpad stroke could lock sideways). Sideways movement never turns a knob.
    /// Shift held on a hardware keyboard: fine adjustment for as long as it is held (trackpad,
    /// mouse and wheel turns, and touch). Set by the app's key handling (UI/KeyHost.swift).
    static var fineKeyDown = false
    /// Inside this radius round the centre a circular drag waits (the angle is unreliable there).
    static let circularDeadRadius: CGFloat = 6
    /// Two taps within this window are a double-tap.
    static let doubleTapWindow = 0.35

    let mode: Mode
    let feel: Feel
    private(set) var travel: Double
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
    /// The vintage feel's damping grease: fast flicks get only part of their distance.
    private var grease = KnobWeight()
    /// Where the turn began (past the dead zone).
    private var turnStart: CGPoint = .zero

    init(value: Double, at location: CGPoint, center: CGPoint, travel: Double = KnobTurn.standardTravel,
         sweep: Double = KnobTurn.sweepDegrees, mode: Mode = KnobTurn.mode, feel: Feel = .standard, time: Date = Date()) {
        self.value = min(max(value, 0), 1)
        self.origin = location
        self.last = location
        self.feel = feel
        self.center = center
        self.travel = max(travel, 1)
        self.sweep = max(sweep, 1)
        self.mode = mode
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
            let slack = feel == .vintage ? KnobWeight.slack : KnobTurn.slack
            guard hypot(Double(p.x - origin.x), Double(p.y - origin.y)) > Double(slack) else { return nil }
            turning = true
            turnStart = p
            // Start counting from here, so leaving the dead zone isn't a jump.
            last = p
            grease.start(at: time)
            return value
        }
        defer { last = p }
        switch mode {
        case .circular:
            let r0 = hypot(Double(last.x - center.x), Double(last.y - center.y))
            let r1 = hypot(Double(p.x - center.x), Double(p.y - center.y))
            guard r0 > Double(KnobTurn.circularDeadRadius), r1 > Double(KnobTurn.circularDeadRadius) else { return value }
            let d = KnobTurn.angleDelta(from: KnobTurn.bearing(of: last, around: center), to: KnobTurn.bearing(of: p, around: center))
            fine = false
            value = min(max(value + d / sweep, 0), 1)
        case .vertical:
            let dy = Double(p.y - last.y)
            // One rate always; Shift held = fine.
            let g = KnobTurn.fineKeyDown ? KnobTurn.fineGain : 1
            fine = g < 0.5
            // Up turns it up, down turns it down; sideways counts for nothing. Vintage feel: a
            // flick faster than the grease lets through gets only part of its distance.
            let step = -dy / travel * (feel == .vintage ? grease.give(dy, at: time) : 1)
            value = min(max(value + step * g, 0), 1)
        }
        return value
    }

    /// The same touch, re-expressed after the view was measured again (see `KnobScreenMap`):
    /// where it landed, where it is now and the knob's centre, in the new units. The value and
    /// the turn so far are kept, so nothing jumps.
    /// The travel changed with the view's scale on screen (`screenTravel` knobs): the value and
    /// the turn so far are kept.
    mutating func retravel(_ t: Double) { travel = max(t, 1) }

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

/// While any knob turns (or a slider is pressed, `SliderDrag`), scroll views that hold knobs keep
/// still (UI/KnobScrollGuard.swift listens), so the content never slides under the finger mid-turn,
/// and a track header never lifts its track to move it (HoldDragRule, UI/TrackReorderGesture.swift).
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
    /// Every touch is up (PressDownTracker): no knob can still be held. A turn whose drag the
    /// system cancelled without an end left the mixer's scroll switched off for good (the
    /// "frozen" mixer); this lets every scroll view go.
    static func releaseAll() {
        guard count > 0 else { return }
        count = 0
        NotificationCenter.default.post(name: ended, object: nil)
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
    /// `.vintage`: the greased pot of the vintage hardware faces; `travel` is then KnobWeight's.
    var feel: KnobTurn.Feel = .standard
    /// `travel` is counted in screen points, not the view's own units: a face drawn at its art's
    /// pixel size and scaled to its window keeps the same weight under the finger at any size.
    var screenTravel = false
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
    /// The pointer shape a trackpad / mouse turn holds (rotary, or pan for pan knobs).
    var cursor: CursorKind = .rotary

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
            turn?.retravel(turnTravel)
        }
    }

    /// The travel in the view's own units for the map in force.
    private var turnTravel: Double {
        let t = feel == .vintage ? KnobWeight.travel : KnobTurn.weighted(travel)
        return screenTravel ? t / Double(map.scale) : t
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: minimumDistance, coordinateSpace: .global)
            .onChanged { g in
                // A new touch (or one after a drag the system cancelled without an end): start over,
                // closing a turn that never got its end.
                if turn != nil, touchStart != g.startLocation { close() }
                // Nothing pressed = a trackpad / mouse two-finger scroll passing over the knob
                // (PressDown): it scrolls the page, never turns the knob or holds the scroll still.
                guard PressDown.grabMayStart(started: turn != nil) else { return }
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
                    ToolCursor.shared.controlGrabbed(cursor)
                    turn = KnobTurn(value: value, at: map.local(g.startLocation), center: localCenter,
                                    travel: turnTravel, sweep: sweep, feel: feel, time: g.time)
                }
                lastTouch = g.location
                let wasTurning = turn?.turning ?? false
                guard let v = turn?.move(to: map.local(g.location), time: g.time) else { return }
                if !wasTurning { onBegin() }
                onChange(v)
            }
            .onEnded { g in
                // A scroll that passed over the knob never started a turn: not a tap either.
                guard turn != nil else { return }
                let wasTurning = turn?.turning ?? false
                close()
                if wasTurning { return }
                // ⌥-click: straight back to the default, like a double-tap (UI/OptionClickReset.swift).
                if let onDoubleTap, OptionClick.claim() {
                    lastTap = .distantPast
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    onDoubleTap()
                    return
                }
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
        // The knob's size comes from its own layout (KnobSizeReader: runs only when the knob is
        // laid out, never while a scroll view moves it). Its place on screen is read only when a
        // touch lands: the GeometryReader below exists just for that one measurement. (A
        // GeometryReader behind every knob was re-run for every knob on every scroll step.)
        let sized = KnobSizeReader(known: size, onSize: { size = $0 }) {
            content.background {
                if measureNow {
                    GeometryReader { geo in
                        Color.clear.onAppear { measured(geo.frame(in: .global)) }
                    }
                    .allowsHitTesting(false)
                }
            }
        }
        // Turning off / folding Console E can remove a knob without an onEnded.
        // Finish the control transaction as well as releasing the scroll lock:
        // otherwise the next unrelated knob inherits its pending undo gesture.
        .onDisappear {
            close()
            measureNow = false
        }
        if highPriority {
            sized.highPriorityGesture(drag)
        } else {
            sized.gesture(drag)
        }
    }
}

/// Lays out its one view exactly as it would be on its own, and reports the size it was given
/// when that changes. Layout runs when the view is sized, not when a scroll view moves it.
struct KnobSizeReader: Layout {
    /// The size last reported (nothing is reported while it still matches).
    let known: CGSize
    let onSize: (CGSize) -> Void

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.first?.sizeThatFits(proposal) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size))
        let s = bounds.size
        guard s != known else { return }
        let report = onSize
        DispatchQueue.main.async { report(s) }
    }
}

extension View {
    /// Turns this view into a virtual knob's touch area (see `KnobTurn`).
    func knobTurn(value: Double, travel: Double = KnobTurn.standardTravel, feel: KnobTurn.Feel = .standard, screenTravel: Bool = false,
                  sweep: Double = KnobTurn.sweepDegrees, center: CGPoint? = nil, highPriority: Bool = false, minimumDistance: CGFloat = 0, onBegin: @escaping () -> Void = {},
                  onChange: @escaping (Double) -> Void, onEnd: @escaping () -> Void = {},
                  onDoubleTap: (() -> Void)? = nil, cursor: CursorKind = .rotary) -> some View {
        modifier(KnobTurnModifier(value: value, travel: travel, sweep: sweep, center: center, feel: feel, screenTravel: screenTravel, highPriority: highPriority,
                                  minimumDistance: minimumDistance,
                                  onBegin: onBegin, onChange: onChange, onEnd: onEnd, onDoubleTap: onDoubleTap, cursor: cursor))
            // Trackpad / mouse over the knob: the rotary (or pan) pointer (Intelligent Cursor).
            .cursorZone(cursor)
    }
}

/// The drag of a short straight slider (track header volume, sends, velocity): `position` 0…1 is
/// moved by the finger's travel over `run` points; double-tap sets `defaultPosition`. Like a knob,
/// it holds the finger from the moment it lands (KnobTurnActivity), so the track header around it
/// never lifts the track and a scroll around it keeps still.
struct SliderDrag: ViewModifier {
    let position: Double
    let run: CGFloat
    var defaultPosition: Double
    var onBegin: () -> Void
    let onChange: (Double) -> Void
    var onEnd: () -> Void
    @State private var start: Double? = nil
    @State private var holding = false
    @GestureState private var down = false

    func body(content: Content) -> some View {
        content
            // Trackpad / mouse over the slider: the parameter pointer (Intelligent Cursor).
            .cursorZone(.parameter)
            .gesture(DragGesture(minimumDistance: 1)
                .onChanged { g in
                    guard PressDown.grabMayStart(started: start != nil) else { return }
                    if start == nil { start = position; ToolCursor.shared.controlGrabbed(.parameter); onBegin() }
                    onChange(min(1, max(0, (start ?? 0) + Double(g.translation.width / max(run, 1)))))
                }
                .onEnded { _ in if start != nil { start = nil; onEnd() } })
            .onTapGesture(count: 2) { onBegin(); onChange(defaultPosition); onEnd() }
            .optionClickReset { onBegin(); onChange(defaultPosition); onEnd() }
            .simultaneousGesture(DragGesture(minimumDistance: 0).updating($down) { _, state, _ in state = PressDown.isDown })
            .onChange(of: down) { on in hold(on) }
            .onDisappear { hold(false) }
    }

    private func hold(_ on: Bool) {
        guard on != holding else { return }
        holding = on
        if on { KnobTurnActivity.begin() } else { KnobTurnActivity.end() }
    }
}

extension View {
    func sliderDrag(position: Double, run: CGFloat, defaultPosition: Double, onBegin: @escaping () -> Void = {},
                    onChange: @escaping (Double) -> Void, onEnd: @escaping () -> Void = {}) -> some View {
        modifier(SliderDrag(position: position, run: run, defaultPosition: defaultPosition,
                            onBegin: onBegin, onChange: onChange, onEnd: onEnd))
    }
}

/// A trackpad, mouse or Pencil pointer resting over a control: its face shows the value it
/// shows while turning, so a value can be read without touching it (custom stock face knobs;
/// VirtualKnob has its own). Sets the flag only when it changes.
struct KnobHover: ViewModifier {
    @Binding var on: Bool

    func body(content: Content) -> some View {
        content
            .onContinuousHover { phase in
                let over: Bool
                switch phase {
                case .active: over = true
                case .ended: over = false
                }
                if on != over { on = over }
            }
            .onDisappear { if on { on = false } }
    }
}

extension View {
    /// Sets `on` while a pointer rests over this view.
    func knobHover(_ on: Binding<Bool>) -> some View { modifier(KnobHover(on: on)) }
}
