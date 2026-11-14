// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

// MARK: - The pointer takes the tool's shape (trackpad / mouse)
//
// The ⌥ pie's pick is the ⌘ tool: while ⌘ is held over that window the iPadOS pointer turns
// into the tool (the two-finger touch pie's pick stays on as the pointer, Session.setTool): crosshair for
// the Marquee, a pencil, scissors, a stacked chord for Stamp, a fade ramp, a loop arrow, a stretch arrow, a plus for Copy.
// The Pointer tool keeps the system pointer.
//
// How: one UIPointerInteraction on the app's window (not a view drawn over the screen, so no
// overlay and nothing that takes a touch). It asks the session which editing window the pointer
// is over (Session.pointerWindow, set by each window's hover) and that window's active tool
// (⌘ held flips to the alternate, so the shape follows ⌘ too). Session / AudioEditorModel call
// ToolCursor.refresh() whenever any of that changes, and the pointer re-reads its shape.

final class ToolCursor: NSObject, UIPointerInteractionDelegate {
    static let shared = ToolCursor()

    private weak var session: Session?
    private weak var interaction: UIPointerInteraction?
    private weak var window: UIWindow?
    private weak var pressWatcher: PressWatcher?
    private weak var pressDown: PressDownTracker?

    /// Put the interaction on `window` (once per window).
    func attach(to window: UIWindow, session: Session) {
        self.session = session
        guard self.window !== window else { return }
        if let old = interaction, let v = old.view { v.removeInteraction(old) }
        if let old = pressWatcher, let v = old.view { v.removeGestureRecognizer(old) }
        let watcher = PressWatcher(target: nil, action: nil)
        watcher.onPress = { [weak self] in self?.session?.pointerPressed() }
        window.addGestureRecognizer(watcher)
        pressWatcher = watcher
        if let old = pressDown, let v = old.view { v.removeGestureRecognizer(old) }
        let down = PressDownTracker(target: nil, action: nil)
        window.addGestureRecognizer(down)
        pressDown = down
        let i = UIPointerInteraction(delegate: self)
        window.addInteraction(i)
        interaction = i
        self.window = window
    }

    /// The pointer is over a loop point (a cycle end, a punch locator) or dragging one, or over a
    /// piano roll note's trim area: it shows the resize pointer (|↔|), whatever the tool.
    private(set) static var resizePointer = false
    static func setResizePointer(_ on: Bool) {
        guard on != resizePointer else { return }
        resizePointer = on
        refresh()
    }
    private static let resizePointerID = "resizePointer" as NSString

    /// The tool, the window or ⌘ changed: the pointer re-reads its shape.
    static func refresh() {
        if Thread.isMainThread { shared.interaction?.invalidate() }
        else { DispatchQueue.main.async { shared.interaction?.invalidate() } }
    }


    /// The tool the pointer shows now (nil = the system pointer): only over an editing window,
    /// never while the pie is open (picking in the pie uses the normal pointer).
    var shownTool: EditTool? {
        guard let s = session, s.toolBubble == nil, let w = s.pointerWindow else { return nil }
        let t = s.activeTool(w)
        return t == .pointer ? nil : t
    }

    func pointerInteraction(_ interaction: UIPointerInteraction, regionFor request: UIPointerRegionRequest,
                            defaultRegion: UIPointerRegion) -> UIPointerRegion? {
        if ToolCursor.resizePointer { return UIPointerRegion(rect: defaultRegion.rect, identifier: ToolCursor.resizePointerID) }
        guard let t = shownTool else { return nil }
        // The identifier changes with the tool, so a change of tool asks for a new style.
        return UIPointerRegion(rect: defaultRegion.rect, identifier: t.rawValue as NSString)
    }

    func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? {
        if (region.identifier as? NSString) == ToolCursor.resizePointerID {
            return UIPointerStyle(shape: .path(ToolCursorShape.resizePath()), constrainedAxes: [])
        }
        guard let t = shownTool, let path = ToolCursorShape.path(t) else { return nil }
        return UIPointerStyle(shape: .path(path), constrainedAxes: [])
    }
}

/// Whether a finger, pencil or click is down on the screen right now (main thread). A trackpad or
/// mouse two-finger SCROLL puts nothing down, but iPadOS still hands it to SwiftUI drags under the
/// pointer, which moved clips and notes along with the scroll. Every drag that edits (clips,
/// notes, audio regions) checks this when it starts: no press down = a scroll, never an edit.
enum PressDown {
    static private(set) var count = 0
    static var isDown: Bool { count > 0 }
    /// Pure rule for a drag's first step: an edit only when something is pressed (R PRESS DOWN).
    static func dragIsEdit(pressed: Bool) -> Bool { pressed }
    /// May a knob, slider or fader drag take this step? One already under way carries on; a new
    /// one needs something pressed. A two-finger trackpad scroll over the mixer reached every knob
    /// and fader under the pointer: knobs turned, faders moved, and each knob switched the
    /// mixer's scroll off while it "turned" (R PRESS GRAB).
    static func grabMayStart(started: Bool, pressed: Bool = PressDown.isDown) -> Bool { started || pressed }
    fileprivate static func set(_ n: Int) {
        if n <= 0 && count > 0 { liftedAt = ProcessInfo.processInfo.systemUptime }
        count = max(0, n); if n >= 2 { multiTouched = true }
    }
    /// When the last touch lifted (uptime seconds).
    static private(set) var liftedAt: TimeInterval = -1_000
    /// Something is down, or the last touch lifted a moment ago (a drag's end can come just
    /// after the tracker saw the lift). A trackpad scroll ends long after any press.
    static var pressedLately: Bool { isDown || ProcessInfo.processInfo.systemUptime - liftedAt < 0.25 }
    /// A second touch has been down at some point since the first went down (cleared only when
    /// every touch is up): a two-finger scroll whose first finger lifts first is still a scroll.
    static private(set) var multiTouched = false

    /// What the first press of the current touch sequence is (nil: nothing down), when it went
    /// down, and whether a finger slid off before holding (a swipe).
    static private(set) var kind: EditDragRule.Kind? = nil
    static private(set) var downAt: TimeInterval = 0
    static private(set) var swiped = false
    fileprivate static func begin(_ k: EditDragRule.Kind) { kind = k; downAt = ProcessInfo.processInfo.systemUptime; swiped = false }
    fileprivate static func markSwiped() { swiped = true }
    fileprivate static func clear() { kind = nil; swiped = false; multiTouched = false }
    static var heldFor: Double { ProcessInfo.processInfo.systemUptime - downAt }

    /// May a clip drag start now? Click and drag (trackpad / mouse), Pencil press and drag, or a
    /// finger that was held a moment first (EditDragRule, Model/Timeline.swift).
    /// `sinceHandScroll`: seconds since the view under the drag was last scrolled or zoomed by hand.
    static func clipDragMayStart(sinceHandScroll: Double) -> Bool {
        isDown && EditDragRule.mayStart(kind: kind, heldFor: heldFor, swiped: swiped,
                                        multiTouched: multiTouched, sinceHandScroll: sinceHandScroll)
    }

    /// What is pressed now, for the rulers' scroll rule (Model/CycleRuler.swift › RulerPress):
    /// a trackpad / mouse click or Pencil is `.pointer`, a finger `.finger`, nil = nothing seen.
    static var rulerKind: RulerPress.Kind? {
        guard isDown, let k = kind else { return nil }
        return k == .finger ? .finger : .pointer
    }

    static func kind(of t: UITouch) -> EditDragRule.Kind {
        switch t.type {
        case .pencil: return .pencil
        case .indirectPointer, .indirect: return .pointer
        default: return .finger
        }
    }
}

/// One drag's press latch, for every SwiftUI drag in the app that is not a knob / fader (those use
/// `PressDown.grabMayStart`) or a hold-then-drag (a LongPressGesture first needs a press). A
/// trackpad / mouse two-finger scroll puts nothing down, yet iPadOS hands it to the drag under
/// the pointer: step keys painted, keyboards played, faders and window edges moved, and the edit
/// was taken back a moment later, each step redrawing the whole screen (the lag in the
/// sequencer). The drag's first step decides: something pressed = a real drag (finger, Pencil,
/// click), nothing pressed = a scroll passing over, which the control never takes, to its end.
/// A step from a new start point is a new drag (one the system cancelled without an end).
/// A class held in `@State`, so a drag step never redraws the view that owns it (R PRESS GATE).
///
///     @State private var gate = PressGate()
///     .onChanged { g in guard gate.admit(g.startLocation) else { return } … }
///     .onEnded { g in guard gate.end(g.startLocation) else { return } … }
final class PressGate {
    private var start: CGPoint? = nil
    private var pressed = false

    /// May this step act? Not until something is seen pressed; from then on, to the drag's end.
    /// (Each step looks again until then: the window's press tracker and SwiftUI's drag see a
    /// touch in no fixed order, so a real press can show up a step late, as the rulers allow.)
    func admit(_ startLocation: CGPoint, pressed now: Bool = PressDown.isDown) -> Bool {
        if start != startLocation { start = startLocation; pressed = false }
        if !pressed && now { pressed = true }
        return pressed
    }

    /// The drag ended: was it a real one (act on the end)? A tap whose press the tracker saw only
    /// as it lifted still counts. The gate is ready for the next drag.
    func end(_ startLocation: CGPoint, pressedLately: Bool = PressDown.pressedLately) -> Bool {
        defer { start = nil; pressed = false }
        return (start == startLocation && pressed) || pressedLately
    }
}

/// Counts the touches (fingers, Pencil, trackpad / mouse clicks) down on the window. Never claims
/// a touch and never stops another gesture; it stays possible while anything is down, so it sees
/// every touch end, then fails and resets.
final class PressDownTracker: UIGestureRecognizer {
    private var touches: Set<UITouch> = []
    /// The first touch of the sequence and where it went down (window points).
    private weak var first: UITouch?
    private var firstAt: CGPoint = .zero

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        allowedTouchTypes = [UITouch.TouchType.direct, .indirect, .pencil, .indirectPointer].map { NSNumber(value: $0.rawValue) }
    }
    override func touchesBegan(_ t: Set<UITouch>, with event: UIEvent) {
        if touches.isEmpty, let f = t.first {
            first = f
            firstAt = f.location(in: nil)
            PressDown.begin(PressDown.kind(of: f))
        }
        touches.formUnion(t)
        PressDown.set(touches.count)
    }
    override func touchesMoved(_ t: Set<UITouch>, with event: UIEvent) {
        // A finger that slides off before holding is a swipe: it never drags a clip.
        guard let f = first, t.contains(f), PressDown.kind == .finger, !PressDown.swiped else { return }
        let p = f.location(in: nil)
        if EditDragRule.isSwipe(heldFor: PressDown.heldFor, moved: Double(hypot(p.x - firstAt.x, p.y - firstAt.y))) {
            PressDown.markSwiped()
        }
    }
    override func touchesEnded(_ t: Set<UITouch>, with event: UIEvent) { lift(t) }
    override func touchesCancelled(_ t: Set<UITouch>, with event: UIEvent) { lift(t) }
    private func lift(_ t: Set<UITouch>) {
        touches.subtract(t)
        PressDown.set(touches.count)
        if touches.isEmpty { state = .failed; PressDown.clear(); first = nil; KnobTurnActivity.releaseAll(); TrackReorderHold.end() }
    }
    override func reset() {
        super.reset()
        touches.removeAll()
        PressDown.set(0)
        PressDown.clear()
        first = nil
    }
    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }
}

/// Sees every click and touch go down on the window without claiming any (it fails at once, so
/// every view underneath keeps its gestures): with ⌥ held the press is an ⌥-click / ⌥-drag
/// (copy), so the ⌥ tool pie stays shut (Session.pointerPressed).
final class PressWatcher: UIGestureRecognizer {
    var onPress: (() -> Void)?

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        onPress?()
        state = .failed
    }
    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }
}

/// Puts ToolCursor on the window this view lands in. A zero-size background view that takes no
/// touches (RootView's background), not an overlay.
struct ToolCursorHost: UIViewRepresentable {
    let session: Session

    func makeUIView(context: Context) -> HostView {
        let v = HostView()
        v.isUserInteractionEnabled = false
        v.backgroundColor = .clear
        v.session = session
        return v
    }
    func updateUIView(_ v: HostView, context: Context) { v.session = session }

    final class HostView: UIView {
        weak var session: Session?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let w = window, let s = session { ToolCursor.shared.attach(to: w, session: s) }
        }
    }
}

// MARK: - The shapes

/// Each tool's pointer outline, in points, with the click point (hot spot) at (0, 0): the
/// crosshair's centre, the pencil's tip, the scissors' blade crossing, the arrows' middle.
/// Every piece is a polygon wound the same way, so overlapping pieces fill as one shape.
enum ToolCursorShape {
    /// The loop-point pointer: a bar with an arrow out to each side (|↔|).
    static func resizePath() -> UIBezierPath {
        let p = UIBezierPath()
        add([pt(-12, 0), pt(-6.5, -5.5), pt(-6.5, -1.6), pt(6.5, -1.6), pt(6.5, -5.5), pt(12, 0),
             pt(6.5, 5.5), pt(6.5, 1.6), pt(-6.5, 1.6), pt(-6.5, 5.5)], to: p)
        add([pt(-1.2, -9), pt(1.2, -9), pt(1.2, 9), pt(-1.2, 9)], to: p)
        p.usesEvenOddFillRule = false
        return p
    }

    static func path(_ t: EditTool) -> UIBezierPath? {
        let pieces = polygons(t)
        guard !pieces.isEmpty else { return nil }
        let p = UIBezierPath()
        for poly in pieces { add(poly, to: p) }
        p.usesEvenOddFillRule = false
        return p
    }

    /// The pieces of the outline (nil / empty for the Pointer: the system pointer).
    static func polygons(_ t: EditTool) -> [[CGPoint]] {
        switch t {
        case .pointer:
            return []
        case .marquee:
            // A thin crosshair.
            let a: CGFloat = 11, w: CGFloat = 1.2
            return [[pt(-w, -a), pt(w, -a), pt(w, -w), pt(a, -w), pt(a, w), pt(w, w), pt(w, a), pt(-w, a),
                     pt(-w, w), pt(-a, w), pt(-a, -w), pt(-w, -w)]]
        case .pencil:
            // Tip at the hot spot, the body running up and to the right.
            let d = CGPoint(x: 0.7071, y: -0.7071), n = CGPoint(x: 0.7071, y: 0.7071)
            func along(_ u: CGFloat, _ v: CGFloat) -> CGPoint { CGPoint(x: u * d.x + v * n.x, y: u * d.y + v * n.y) }
            return [[along(0, 0), along(6, 3.2), along(20, 3.2), along(22, 2), along(22, -2), along(20, -3.2), along(6, -3.2)],
                    [along(23, 3.2), along(26, 3.2), along(26, -3.2), along(23, -3.2)]]
        case .paint:
            // A brush: the bristles' tip at the hot spot, a ferrule band, the handle running up
            // and to the right (the Pencil's angle, so the two read as a pair).
            let d = CGPoint(x: 0.7071, y: -0.7071), n = CGPoint(x: 0.7071, y: 0.7071)
            func along(_ u: CGFloat, _ v: CGFloat) -> CGPoint { CGPoint(x: u * d.x + v * n.x, y: u * d.y + v * n.y) }
            return [[along(0, 0), along(3, 2.6), along(8, 4), along(10, 4), along(10, -4), along(8, -4), along(3, -2.6)],
                    [along(11, 3.4), along(14, 3.4), along(14, -3.4), along(11, -3.4)],
                    [along(15, 2), along(27, 1.4), along(28, 0), along(27, -1.4), along(15, -2)]]
        case .scissors:
            // Two blades crossing at the hot spot, tips up, handles below.
            func blade(from base: CGPoint, to tip: CGPoint, width: CGFloat) -> [CGPoint] {
                let dx = tip.x - base.x, dy = tip.y - base.y
                let len = max((dx * dx + dy * dy).squareRoot(), 0.001)
                let nx = -dy / len * width / 2, ny = dx / len * width / 2
                return [CGPoint(x: base.x + nx, y: base.y + ny), CGPoint(x: tip.x + nx * 0.25, y: tip.y + ny * 0.25),
                        CGPoint(x: tip.x - nx * 0.25, y: tip.y - ny * 0.25), CGPoint(x: base.x - nx, y: base.y - ny)]
            }
            return [blade(from: pt(-4.5, 7.5), to: pt(4.5, -13), width: 3),
                    blade(from: pt(4.5, 7.5), to: pt(-4.5, -13), width: 3),
                    circle(centre: pt(-6, 10.5), radius: 4),
                    circle(centre: pt(6, 10.5), radius: 4)]
        case .stamp:
            // A stacked chord: three note heads, the lowest (the root) on the hot spot, and a stem.
            return [circle(centre: pt(0, 0), radius: 3), circle(centre: pt(0, -6.5), radius: 3),
                    circle(centre: pt(0, -13), radius: 3), [pt(1.8, -13), pt(3.2, -13), pt(3.2, -24), pt(1.8, -24)]]
        case .fade:
            // A falling ramp (the fade glyph) with a short stem marking the hot spot.
            return [[pt(-10, -9), pt(10, 7), pt(-10, 7)],
                    [pt(-1, -12), pt(1, -12), pt(1, 0), pt(-1, 0)]]
        case .loop:
            // A thick circular arrow.
            let ro: CGFloat = 9, ri: CGFloat = 5.8
            let a0 = -Double.pi * 0.15, a1 = Double.pi * 1.45
            var ring: [CGPoint] = []
            let steps = 20
            for i in 0...steps {
                let a = a0 + (a1 - a0) * Double(i) / Double(steps)
                ring.append(CGPoint(x: ro * CGFloat(cos(a)), y: ro * CGFloat(sin(a))))
            }
            for i in stride(from: steps, through: 0, by: -1) {
                let a = a0 + (a1 - a0) * Double(i) / Double(steps)
                ring.append(CGPoint(x: ri * CGFloat(cos(a)), y: ri * CGFloat(sin(a))))
            }
            // Arrowhead at the start of the arc, pointing back along it.
            let rm = (ro + ri) / 2, ca = CGFloat(cos(a0)), sa = CGFloat(sin(a0))
            let head = [CGPoint(x: (rm + 5) * ca, y: (rm + 5) * sa),
                        CGPoint(x: (rm - 5) * ca, y: (rm - 5) * sa),
                        CGPoint(x: rm * ca + 5 * sa, y: rm * sa - 5 * ca)]
            return [ring, head]
        case .stretch:
            // A double arrow with end bars.
            return [[pt(-11, 0), pt(-6, -5.5), pt(-6, -1.3), pt(6, -1.3), pt(6, -5.5), pt(11, 0),
                     pt(6, 5.5), pt(6, 1.3), pt(-6, 1.3), pt(-6, 5.5)],
                    [pt(-13.5, -7), pt(-12, -7), pt(-12, 7), pt(-13.5, 7)],
                    [pt(12, -7), pt(13.5, -7), pt(13.5, 7), pt(12, 7)]]
        case .copy:
            // A bold plus.
            let a: CGFloat = 9, w: CGFloat = 2.4
            return [[pt(-w, -a), pt(w, -a), pt(w, -w), pt(a, -w), pt(a, w), pt(w, w), pt(w, a), pt(-w, a),
                     pt(-w, w), pt(-a, w), pt(-a, -w), pt(-w, -w)]]
        }
    }

    /// Twice the polygon's signed area, y down: positive = clockwise on screen.
    static func signedArea(_ poly: [CGPoint]) -> CGFloat {
        guard poly.count > 2 else { return 0 }
        var s: CGFloat = 0
        for i in poly.indices {
            let a = poly[i], b = poly[(i + 1) % poly.count]
            s += a.x * b.y - b.x * a.y
        }
        return s
    }

    /// Every piece clockwise, so overlaps add up under the non-zero fill rule.
    static func clockwise(_ poly: [CGPoint]) -> [CGPoint] { signedArea(poly) < 0 ? Array(poly.reversed()) : poly }

    private static func add(_ poly: [CGPoint], to path: UIBezierPath) {
        let c = clockwise(poly)
        guard let first = c.first else { return }
        path.move(to: first)
        for p in c.dropFirst() { path.addLine(to: p) }
        path.close()
    }

    private static func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

    private static func circle(centre c: CGPoint, radius r: CGFloat) -> [CGPoint] {
        (0..<20).map { i in
            let a = Double(i) / 20 * 2 * .pi
            return CGPoint(x: c.x + r * CGFloat(cos(a)), y: c.y + r * CGFloat(sin(a)))
        }
    }
}
