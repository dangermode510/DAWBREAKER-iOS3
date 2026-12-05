// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

// MARK: - Two-finger scroll / pinch zoom (UIKit, attached to the hosting view so SwiftUI's
// single-finger drags stay free — the same pattern as the Tracks Area)

/// Reads every finger on the roll without ever claiming a touch: SwiftUI's one-finger drags
/// keep working underneath, and two fingers become a scroll or a zoom.
final class TwoFingerTracker: UIGestureRecognizer {
    /// Fingers currently on the area, in the order they came down.
    private(set) var fingers: [UITouch] = []
    var onTap: (() -> Void)?
    var onRedoTap: (() -> Void)?
    private var tapStartedAt: TimeInterval = 0
    private var tapStartPoints: [ObjectIdentifier: CGPoint] = [:]
    private var tapMaxTravel: CGFloat = 0
    private var tapFingerCount = 0
    private var tapPeakFingers = 0
    private var tapCancelled = false

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
    }

    var onChange: (() -> Void)?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        for t in touches where !fingers.contains(t) {
            if fingers.isEmpty {
                tapStartedAt = t.timestamp
                tapStartPoints.removeAll(keepingCapacity: true)
                tapMaxTravel = 0
                tapFingerCount = 0
                tapPeakFingers = 0
                tapCancelled = false
            }
            fingers.append(t)
            tapFingerCount += 1
            tapStartPoints[ObjectIdentifier(t)] = t.location(in: t.window)
        }
        tapPeakFingers = max(tapPeakFingers, fingers.count)
        if fingers.count > 3 { tapMaxTravel = .greatestFiniteMagnitude }
        onChange?()
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        for t in touches {
            guard let start = tapStartPoints[ObjectIdentifier(t)] else { continue }
            let p = t.location(in: t.window)
            tapMaxTravel = max(tapMaxTravel, hypot(p.x - start.x, p.y - start.y))
        }
        onChange?()
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { lift(touches, cancelled: false) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { lift(touches, cancelled: true) }

    private func lift(_ touches: Set<UITouch>, cancelled: Bool) {
        tapCancelled = tapCancelled || cancelled
        for t in touches {
            guard let start = tapStartPoints[ObjectIdentifier(t)] else { continue }
            let p = t.location(in: t.window)
            tapMaxTravel = max(tapMaxTravel, hypot(p.x - start.x, p.y - start.y))
        }
        let duration = touches.map(\.timestamp).max().map { $0 - tapStartedAt } ?? .greatestFiniteMagnitude
        fingers.removeAll { touches.contains($0) }
        onChange?()
        if fingers.isEmpty {
            switch TwoFingerTapEligibility.action(touchCount: tapFingerCount, peakTouchCount: tapPeakFingers,
                                                   duration: duration,
                                                   travel: Double(tapMaxTravel), cancelled: tapCancelled,
                                                   redoEnabled: onRedoTap != nil) {
            case .undo: onTap?()
            case .redo: onRedoTap?()
            case nil: break
            }
            tapStartPoints.removeAll(keepingCapacity: true)
        }
        // Never recognises: once every finger is up it fails, and UIKit resets it for the next touch.
        if fingers.isEmpty { state = .failed }
    }
    override func reset() {
        super.reset()
        tapCancelled = false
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
    /// A short, stationary two-finger tap, used for undo in the piano roll.
    var onTwoFingerTap: (() -> Void)? = nil
    /// Optional short three-finger tap. The tracker never claims touches, so the system may
    /// cancel its own gesture without the app also firing redo.
    var onThreeFingerTap: (() -> Void)? = nil
    /// Shared with the view's trackpad MagnificationGesture so a pinch zooms once.
    var pinchOwner: PinchOwner? = nil
    /// A trackpad scroll with ⌥ held (⌥-scroll zoom): the ⌥ tool pie stays shut.
    var onOptionScroll: (() -> Void)? = nil
    /// The shield of the floating window these lanes are drawn in (the Step Sequencer window):
    /// it doesn't block them; any other window over them still does.
    var shieldID: UUID? = nil
    /// An area that only scrolls sideways (the audio editor): a mouse wheel, which only turns up
    /// and down, scrolls it through time instead of doing nothing.
    var wheelScrollsSideways = false
    /// A wheel turn `onWheel` took makes drags stand aside, as for any scroll. The piano roll
    /// says no: its wheel sets note / Stamp lengths, and the Stamp outline under the pointer must
    /// stay (a held press keeps the wheel a scroll there anyway).
    var wheelStandsDragsAside = true
    /// Asked first about every trackpad / mouse scroll: true = it took the scroll (a mouse wheel
    /// setting clip gain in the audio editor, UI/ClipGainSliderView.swift › ClipGainWheel; note and
    /// Stamp lengths in the piano roll, Editors/RollWheelTake.swift).
    var onWheel: ((UIPanGestureRecognizer) -> Bool)? = nil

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
            fingers.onTap = { [weak co] in co?.parent.onTwoFingerTap?() }
            fingers.onRedoTap = { [weak co] in co?.parent.onThreeFingerTap?() }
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
            // A mouse wheel has its own recognizer (Trackpad.scrollRecognizers): every notch moves.
            let scrolls = Trackpad.scrollRecognizers(target: co, action: #selector(Coordinator.scroll(_:)))
            for g in scrolls { g.delegate = co }
            let hold = UILongPressGestureRecognizer(target: co, action: #selector(Coordinator.held(_:)))
            hold.numberOfTouchesRequired = 2
            hold.minimumPressDuration = 0.45
            hold.allowableMovement = 12
            hold.delegate = co
            host.addGestureRecognizer(fingers); host.addGestureRecognizer(pan); host.addGestureRecognizer(pinch)
            for g in scrolls { host.addGestureRecognizer(g) }
            host.addGestureRecognizer(hold)
            recognizers = [fingers, pan, pinch, hold] + scrolls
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
            // A finger pinch: one more view of the same fingers.
            guard let area else { return }
            if let events = session.pinch(touches: g.numberOfTouches, began: g.state == .began,
                                          live: g.state == .began || g.state == .changed, scale: g.scale,
                                          points: { [g.location(ofTouch: 0, in: area), g.location(ofTouch: 1, in: area)] }) {
                perform(events)
            } else {
                trackpadPinch(g)
            }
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
        /// This scroll is a wheel turned over an area that only scrolls sideways.
        private var wheelSideways = false
        /// Trackpad / mouse scroll (UI/Trackpad.swift): up / down or sideways, never diagonal;
        /// ⌘ swaps the axes (Command-swipe); ⌥ zooms time (Shift: time and rows / height).
        /// Every state that carries travel moves the roll (began, changed, ended): a mouse
        /// wheel notch often arrives as began + ended alone.
        @objc func scroll(_ g: UIPanGestureRecognizer) {
            guard let v = g.view else { return }
            if parent.onWheel?(g) == true {
                // Region drags still stand aside while the wheel turns, as for any scroll.
                if parent.wheelStandsDragsAside { parent.onTwoFingers?(g.state == .began || g.state == .changed) }
                return
            }
            let t = g.translation(in: v)
            let wheel = Trackpad.isWheel(g)
            // A trackpad / mouse scroll reaches SwiftUI's drags too (iPadOS): while it runs, note
            // and region drags stand aside and take back anything they started, as for two fingers.
            // A mouse wheel turned with nothing pressed has no edit to take back: in the piano roll
            // (wheelStandsDragsAside false) it never touches the grid's drag, so it can't put an
            // earlier selection back or leave the grid refusing clicks (RollPlacement).
            let standsAside = !(wheel && !parent.wheelStandsDragsAside && !PressDown.isDown)
            if g.state == .began {
                lastScroll = .zero; scrollLock.begin(wheel: wheel); momentum.touched(); if standsAside { parent.onTwoFingers?(true) }
                wheelSideways = wheel && parent.wheelScrollsSideways
            }
            switch g.state {
            case .began, .changed: scrollStep(g, t, in: v, ending: false)
            case .ended: scrollStep(g, t, in: v, ending: true)
            default: break
            }
            if g.state == .ended || g.state == .cancelled || g.state == .failed { parent.onTwoFingers?(false) }
            // A swipe on the trackpad glides on like the fingers on the glass; a wheel stops
            // where its notches put it.
            if g.state == .ended, !wheel { momentum.released { [weak self] d in self?.parent.onPan(d.x, d.y) } }
        }

        private func scrollStep(_ g: UIPanGestureRecognizer, _ t: CGPoint, in v: UIView, ending: Bool) {
            let mods = g.modifierFlags
            if mods.contains(.alternate) { parent.onOptionScroll?() }
            if Trackpad.scrollZooms(mods) {
                let dy = t.y - lastScroll.y
                lastScroll = t
                guard dy != 0 else { return }
                let at = area.map { g.location(in: $0) } ?? t
                let axes = Trackpad.pinchAxes(shift: mods.contains(.shift))
                let f = Trackpad.scrollZoomFactor(dy: dy)
                if axes.horizontal { parent.onPinch(f, true, at) }
                if axes.vertical { parent.onPinch(f, false, at) }
                return
            }
            lastScroll = t
            let command = wheelSideways || mods.contains(.command)
            let d = ending ? scrollLock.end(translation: t, command: command)
                           : scrollLock.step(translation: t, velocity: g.velocity(in: v), command: command)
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
        return window.bounds.contains(inWindow) && !LaneFences.fences(inWindow)
            && !GestureShields.blocks(inWindow, in: window, except: except, area: area)
    }
}
