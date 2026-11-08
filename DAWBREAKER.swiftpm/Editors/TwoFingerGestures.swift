// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

// MARK: - Two-finger scroll / pinch zoom (UIKit, attached to the hosting view so SwiftUI's
// single-finger drags stay free — the same pattern as the Tracks Area)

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

    func holds(_ source: Source) -> Bool { counts[source, default: 0] >= 2 }
    /// Below this many points apart on the zoom's axis the straight-line spread is used instead.
    static let minimumSpan: CGFloat = 24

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

/// Reads every finger on the roll without ever claiming a touch: SwiftUI's one-finger drags
/// keep working underneath, and two fingers become a scroll or a zoom.
final class TwoFingerTracker: UIGestureRecognizer {
    /// Fingers currently on the area, in the order they came down.
    private(set) var fingers: [UITouch] = []

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
    }

    var onChange: (() -> Void)?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        for t in touches where !fingers.contains(t) { fingers.append(t) }
        onChange?()
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) { onChange?() }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { lift(touches) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { lift(touches) }

    private func lift(_ touches: Set<UITouch>) {
        fingers.removeAll { touches.contains($0) }
        onChange?()
        // Never recognises: once every finger is up it fails, and UIKit resets it for the next touch.
        if fingers.isEmpty { state = .failed }
    }
    override func reset() {
        super.reset()
        if !fingers.isEmpty { fingers.removeAll(); onChange?() }
    }
    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }
}

/// One pinch, one zoom. A trackpad pinch can reach both the UIKit recognizer and SwiftUI's
/// MagnificationGesture (iPadOS feeds it to SwiftUI, as in the Tracks area); whichever moves
/// first owns the pinch until it ends or goes quiet, so a pinch never zooms twice.
final class PinchOwner {
    enum Source { case uikit, swiftUI }
    private var owner: Source? = nil
    private var lastAt: TimeInterval = 0
    /// True when `source` may zoom now.
    func claim(_ source: Source, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        if let o = owner, o != source, now - lastAt < 0.25 { return false }
        owner = source; lastAt = now
        return true
    }
    func release(_ source: Source) { if owner == source { owner = nil } }
}

struct RollGestures: UIViewRepresentable {
    /// Zoom by `scale`: time (true) or rows / waveform height (false), around `anchor` (the
    /// fingers' midpoint or the pointer, in this overlay's own points) so what is under the
    /// fingers stays under them, as in the Tracks area.
    let onPinch: (Double, Bool, CGPoint) -> Void
    let onPan: (CGFloat, CGFloat) -> Void
    /// Two fingers held still: the touch tool bubble (global point).
    var onTouchHold: ((CGPoint) -> Void)? = nil
    /// Two or more fingers came down (true) / every finger lifted (false).
    var onTwoFingers: ((Bool) -> Void)? = nil
    /// Shared with the view's trackpad MagnificationGesture so a pinch zooms once.
    var pinchOwner: PinchOwner? = nil
    /// A trackpad scroll with ⌥ held (⌥-scroll zoom): the ⌥ tool pie stays shut.
    var onOptionScroll: (() -> Void)? = nil
    /// The shield of the floating window these lanes are drawn in (the Step Sequencer window):
    /// it doesn't block them; any other window over them still does.
    var shieldID: UUID? = nil

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> HostView {
        let v = HostView()
        v.backgroundColor = .clear
        v.isUserInteractionEnabled = false
        v.coordinator = context.coordinator
        return v
    }

    func updateUIView(_ v: HostView, context: Context) { context.coordinator.parent = self }

    final class HostView: UIView {
        weak var coordinator: Coordinator?
        private weak var attachedTo: UIView?
        private var recognizers: [UIGestureRecognizer] = []

        override func didMoveToWindow() {
            super.didMoveToWindow()
            attach()
        }

        // SwiftUI can put this view in the window before its hierarchy is complete; attaching
        // again on layout means the recognizers are never left out (as the app's menus do).
        override func layoutSubviews() {
            super.layoutSubviews()
            if attachedTo !== window { attach() }
        }

        /// The recognizers go on the WINDOW, not on this view's superview. SwiftUI hit-tests its
        /// own content, so a touch on the roll is delivered to the hosting view, never to the
        /// small UIKit wrapper SwiftUI puts around this view: recognizers there never saw a
        /// finger, which is why two-finger scrolling did nothing on the iPad. Every touch passes
        /// the window; the delegate keeps these to touches (and trackpad scrolls) on the roll.
        private func attach() {
            guard let co = coordinator else { return }
            if attachedTo === window, window != nil, !recognizers.isEmpty { return }
            if let old = attachedTo { for r in recognizers { old.removeGestureRecognizer(r) } }
            recognizers.removeAll(); attachedTo = nil
            guard let host = window else { return }
            co.area = self
            // Fingers on the screen: scroll and zoom both come from the fingers themselves.
            let fingers = TwoFingerTracker(target: nil, action: nil)
            fingers.delegate = co
            fingers.onChange = { [weak co, weak fingers] in if let co, let fingers { co.fingersChanged(fingers) } }
            // Two fingers on the screen, the Tracks area's way: a real two-finger pan. It takes
            // no touches away from SwiftUI (the first finger's edit is taken back instead).
            let pan = UIPanGestureRecognizer(target: co, action: #selector(Coordinator.fingersPanned(_:)))
            pan.minimumNumberOfTouches = 2
            pan.maximumNumberOfTouches = 2
            pan.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
            pan.cancelsTouchesInView = false
            pan.delaysTouchesBegan = false
            pan.delaysTouchesEnded = false
            pan.delegate = co
            // Finger pinch (read like the pan) and trackpad pinch (no fingers on the screen):
            // zoom time, ⇧ zooms the rows.
            let pinch = UIPinchGestureRecognizer(target: co, action: #selector(Coordinator.pinch(_:)))
            pinch.cancelsTouchesInView = false
            pinch.delaysTouchesEnded = false
            pinch.delegate = co
            // Trackpad / mouse: scroll moves the roll (⌘ swaps the axes); ⌥-scroll zooms time, ⇧ with it time and keys.
            let scroll = UIPanGestureRecognizer(target: co, action: #selector(Coordinator.scroll(_:)))
            scroll.allowedScrollTypesMask = .all
            scroll.allowedTouchTypes = []
            scroll.delegate = co
            let hold = UILongPressGestureRecognizer(target: co, action: #selector(Coordinator.held(_:)))
            hold.numberOfTouchesRequired = 2
            hold.minimumPressDuration = 0.45
            hold.allowableMovement = 12
            hold.delegate = co
            host.addGestureRecognizer(fingers); host.addGestureRecognizer(pan); host.addGestureRecognizer(pinch)
            host.addGestureRecognizer(scroll); host.addGestureRecognizer(hold)
            recognizers = [fingers, pan, pinch, scroll, hold]
            attachedTo = host
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: RollGestures
        weak var area: UIView?
        init(_ parent: RollGestures) { self.parent = parent }

        @objc func held(_ g: UILongPressGestureRecognizer) {
            guard g.state == .began, let area, area.bounds.contains(g.location(in: area)) else { return }
            parent.onTouchHold?(g.location(in: nil))
        }

        // MARK: Fingers on the screen
        //
        // Three recognizers see the same two fingers: the tracker (every touch, from the first
        // contact), a two-finger UIPanGestureRecognizer (the Tracks area's, which iPadOS always
        // delivers) and the pinch. Each reports where the fingers are; one state machine decides
        // scroll or zoom once per touch. A report with the same positions moves nothing, so the
        // roll never scrolls twice for one finger move, and the scroll still works when only the
        // pan sees the fingers.

        private var session = TwoFingerSession()
        private var twoDown: Bool { session.twoDown }
        /// The glide after a two-finger flick or a trackpad swipe (Editors/ScrollMomentum.swift).
        private let momentum = ScrollMomentum()

        func fingersChanged(_ g: TwoFingerTracker) {
            guard let area else { return }
            let f = g.fingers
            let points = f.count >= 2 ? [f[0].location(in: area), f[1].location(in: area)] : []
            perform(session.report(.tracker, count: f.count, points: points))
        }

        @objc func fingersPanned(_ g: UIPanGestureRecognizer) {
            guard let area else { return }
            let live = g.state == .began || g.state == .changed
            let points = live && g.numberOfTouches >= 2 ? [g.location(ofTouch: 0, in: area), g.location(ofTouch: 1, in: area)] : []
            // The pan begins after the fingers have already travelled: start from where they came down.
            perform(session.report(.pan, count: live ? g.numberOfTouches : 0, points: points,
                                   travelSoFar: g.state == .began ? g.translation(in: area) : .zero))
        }

        @objc func pinch(_ g: UIPinchGestureRecognizer) {
            if g.numberOfTouches >= 2 || session.holds(.pinch) {
                // A finger pinch: one more view of the same fingers.
                guard let area else { return }
                let live = g.state == .began || g.state == .changed
                let points = live && g.numberOfTouches >= 2 ? [g.location(ofTouch: 0, in: area), g.location(ofTouch: 1, in: area)] : []
                perform(session.report(.pinch, count: live ? g.numberOfTouches : 0, points: points,
                                       spreadScale: g.state == .began ? max(g.scale, 0.0001) : 1))
                return
            }
            trackpadPinch(g)
        }

        private func perform(_ events: [TwoFingerSession.Event]) {
            for e in events {
                switch e {
                case .fingers(let on):
                    // Fingers down stop a glide; fingers up after a flick glide on.
                    if on { momentum.touched() } else { momentum.released { [weak self] d in self?.parent.onPan(d.x, d.y) } }
                    parent.onTwoFingers?(on)
                case .pan(let d): parent.onPan(d.x, d.y); momentum.moved(d)
                case .zoom(let scale, let horizontal, let at):
                    if parent.pinchOwner?.claim(.uikit) ?? true { parent.onPinch(scale, horizontal, at) }
                case .zoomEnded: parent.pinchOwner?.release(.uikit)
                }
            }
        }

        // MARK: Trackpad

        private var lastScale: CGFloat = 1
        private var trackpadShift = false
        /// The trackpad's pinch, which puts no finger on the screen.
        private func trackpadPinch(_ g: UIPinchGestureRecognizer) {
            guard !twoDown else { return }
            switch g.state {
            case .began:
                lastScale = g.scale
                trackpadShift = g.modifierFlags.contains(.shift)
            case .changed:
                let step = Double(g.scale / max(lastScale, 0.0001))
                lastScale = g.scale
                guard parent.pinchOwner?.claim(.uikit) ?? true, let area else { return }
                // Pinch zooms time; Shift + pinch zooms time and rows / height together.
                let axes = Trackpad.pinchAxes(shift: trackpadShift || g.modifierFlags.contains(.shift))
                if axes.horizontal { parent.onPinch(step, true, g.location(in: area)) }
                if axes.vertical { parent.onPinch(step, false, g.location(in: area)) }
            default: parent.pinchOwner?.release(.uikit)
            }
        }

        private var lastScroll: CGPoint = .zero
        private var scrollLock = TrackpadScrollLock()
        /// Trackpad / mouse scroll (UI/Trackpad.swift): up / down or sideways, never diagonal;
        /// ⌘ swaps the axes (Command-swipe); ⌥ zooms time (Shift: time and rows / height).
        @objc func scroll(_ g: UIPanGestureRecognizer) {
            guard let v = g.view else { return }
            let t = g.translation(in: v)
            // A trackpad / mouse scroll reaches SwiftUI's drags too (iPadOS): while it runs, note
            // and region drags stand aside and take back anything they started, as for two fingers.
            if g.state == .began { lastScroll = .zero; scrollLock.begin(); momentum.touched(); parent.onTwoFingers?(true) }
            if g.state == .ended || g.state == .cancelled || g.state == .failed { parent.onTwoFingers?(false) }
            // A swipe on the trackpad glides on like the fingers on the glass.
            if g.state == .ended { momentum.released { [weak self] d in self?.parent.onPan(d.x, d.y) } }
            guard g.state == .changed else { return }
            let mods = g.modifierFlags
            if mods.contains(.alternate) { parent.onOptionScroll?() }
            if Trackpad.scrollZooms(mods) {
                let dy = t.y - lastScroll.y
                lastScroll = t
                let at = area.map { g.location(in: $0) } ?? t
                let axes = Trackpad.pinchAxes(shift: mods.contains(.shift))
                let f = Trackpad.scrollZoomFactor(dy: dy)
                if axes.horizontal { parent.onPinch(f, true, at) }
                if axes.vertical { parent.onPinch(f, false, at) }
                return
            }
            lastScroll = t
            let d = scrollLock.step(translation: t, command: mods.contains(.command))
            if d != .zero { parent.onPan(d.x, d.y); momentum.moved(d) }
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith o: UIGestureRecognizer) -> Bool { true }

        /// On the window these see every touch: only fingers that land on the roll count.
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let area, area.window != nil else { return false }
            return RollGestures.covers(area, touch.location(in: area), except: parent.shieldID)
        }

        /// A trackpad scroll or pinch (no touches) counts only with the pointer over the roll.
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let area, area.window != nil else { return false }
            return RollGestures.covers(area, g.location(in: area), except: parent.shieldID)
        }
    }

    /// The point is on the roll and the roll is on screen there (not clipped away by its window,
    /// and no window drawn or presented over it there: UI/GestureShield.swift).
    static func covers(_ area: UIView, _ p: CGPoint, except: UUID? = nil) -> Bool {
        guard !area.isHidden, area.alpha > 0.01, area.bounds.contains(p), let window = area.window else { return false }
        let inWindow = area.convert(p, to: window)
        var v: UIView? = area.superview
        while let s = v, s !== window {
            if s.clipsToBounds, !s.bounds.contains(s.convert(inWindow, from: window)) { return false }
            v = s.superview
        }
        return window.bounds.contains(inWindow) && !GestureShields.blocks(inWindow, in: window, except: except, area: area)
    }
}
