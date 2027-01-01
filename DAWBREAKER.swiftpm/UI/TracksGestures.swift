// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Two-finger scroll and pinch (UIKit recognizers; single touches pass through)

struct TracksGestures: UIViewRepresentable {
    /// Scroll the view by (dx, dy) (not while a touch steps the focus).
    var pan: (CGFloat, CGFloat) -> Void = { _, _ in }
    /// Zoom by `scale`: time (true) or track height (false), around `anchorX` (points from the lanes' left).
    let pinch: (CGFloat, Bool, CGFloat) -> Void
    /// The pinch is over (fingers lifted, or one ⌥-scroll step done): the next zoom takes a new anchor.
    var pinchEnded: (() -> Void)? = nil
    /// Two fingers held still: the touch tool bubble (global point).
    var touchHold: ((CGPoint) -> Void)? = nil
    /// A finger pinch started / ended (the trackpad zoom stands aside meanwhile).
    var touchPinch: ((Bool) -> Void)? = nil
    /// A two-finger scroll started / ended (a one-finger drag-select stands aside meanwhile).
    var touchScroll: ((Bool) -> Void)? = nil
    /// A trackpad scroll with ⌥ held (⌥-scroll zoom): the ⌥ tool pie stays shut.
    var optionScroll: (() -> Void)? = nil
    /// The track headers while the rows are shrunk (TracksAreaFit.headersStepFocus): two-finger
    /// swipes up / down move the focus one track per touch (`focusStep`; Model/TrackFocus.swift ›
    /// HeaderFocusScroll; + down the list) instead of calling `pan`, and nothing glides on after
    /// the fingers lift. Read when a touch starts and kept to its end, so a step that changes how
    /// the rows fit never turns the rest of the scroll into something else. Pinches and ⌥-scroll
    /// zoom as before.
    var stepsFocus = false
    var focusStep: ((Int) -> Void)? = nil
    /// Asked first about every trackpad / mouse scroll: true = it took the scroll (a mouse wheel
    /// setting clip gain, UI/ClipGainSliderView.swift › ClipGainWheel) and the view stays put.
    var wheel: ((UIPanGestureRecognizer) -> Bool)? = nil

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

        override func layoutSubviews() {
            super.layoutSubviews()
            if attachedTo !== window { attach() }
        }

        /// On the WINDOW, as the piano roll's (Editors/PianoRollView.swift, RollGestures):
        /// SwiftUI delivers touches to its hosting view, never to the small wrapper around this
        /// view, so recognizers on the superview could miss them on the iPad. The delegate keeps
        /// them to touches and trackpad scrolls over the lanes (`RollGestures.covers`).
        private func attach() {
            guard let co = coordinator else { return }
            if attachedTo === window, window != nil, !recognizers.isEmpty { return }
            if let old = attachedTo { for r in recognizers { old.removeGestureRecognizer(r) } }
            recognizers.removeAll(); attachedTo = nil
            guard let host = window else { return }
            co.area = self
            // Every finger on the lanes, from the first contact, never claimed and never stopped
            // by a region's or note's own drag (the piano roll's tracker): this is what lets two
            // fingers scroll from anywhere, over regions too. The pan and the pinch below report
            // the same fingers; TwoFingerSession counts each finger move once.
            let fingers = TwoFingerTracker(target: nil, action: nil)
            fingers.delegate = co
            fingers.onChange = { [weak co, weak fingers] in if let co, let fingers { co.fingersChanged(fingers) } }
            let pan = UIPanGestureRecognizer(target: co, action: #selector(Coordinator.panned(_:)))
            pan.minimumNumberOfTouches = 2
            pan.maximumNumberOfTouches = 2
            pan.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
            pan.cancelsTouchesInView = false
            pan.delaysTouchesBegan = false
            pan.delaysTouchesEnded = false
            pan.delegate = co
            let pinch = UIPinchGestureRecognizer(target: co, action: #selector(Coordinator.pinched(_:)))
            pinch.cancelsTouchesInView = false
            pinch.delaysTouchesEnded = false
            pinch.delegate = co
            // Trackpad / mouse (UI/Trackpad.swift): two-finger scroll moves the view on one axis,
            // ⌘ swaps the axes, ⌥ zooms (Shift: time and track height). Pinch arrives as `pinch`.
            // A mouse wheel has its own recognizer (Trackpad.scrollRecognizers): its notches each
            // move the view, and over shrunk headers each notch is one track.
            let scrolls = Trackpad.scrollRecognizers(target: co, action: #selector(Coordinator.scrolled(_:)))
            for g in scrolls { g.delegate = co }
            let hold = UILongPressGestureRecognizer(target: co, action: #selector(Coordinator.held(_:)))
            hold.numberOfTouchesRequired = 2
            hold.minimumPressDuration = 0.45
            hold.allowableMovement = 12
            hold.cancelsTouchesInView = false
            hold.delegate = co
            host.addGestureRecognizer(fingers)
            host.addGestureRecognizer(pan)
            host.addGestureRecognizer(pinch)
            for g in scrolls { host.addGestureRecognizer(g) }
            host.addGestureRecognizer(hold)
            recognizers = [fingers, pan, pinch, hold] + scrolls
            attachedTo = host
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: TracksGestures
        weak var area: UIView?
        var touchPinchActive: ((Bool) -> Void)? { parent.touchPinch }

        init(_ parent: TracksGestures) { self.parent = parent }

        func gestureRecognizer(_ a: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith b: UIGestureRecognizer) -> Bool { true }

        /// On the window these see every touch: only fingers that land on the lanes count.
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let area, area.window != nil else { return false }
            return RollGestures.covers(area, touch.location(in: area))
        }

        /// A trackpad scroll or pinch (no touches) counts only with the pointer over the lanes.
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let area, area.window != nil else { return false }
            return RollGestures.covers(area, g.location(in: area))
        }

        @objc func held(_ g: UILongPressGestureRecognizer) {
            guard g.state == .began, let area, area.bounds.contains(g.location(in: area)) else { return }
            parent.touchHold?(g.location(in: nil))
        }

        // MARK: Fingers on the screen (the piano roll's TwoFingerSession: scroll on one axis,
        // never diagonal, or zoom, decided once per touch; one finger move scrolls once however
        // many recognizers see it)

        private var session = TwoFingerSession()
        /// The glide after a two-finger flick or a trackpad swipe (Editors/ScrollMomentum.swift).
        private let momentum = ScrollMomentum()
        /// Header scrolls in whole tracks (`focusStep`).
        private var focusScroll = HeaderFocusScroll()
        /// This touch steps the focus (`stepsFocus` when it started).
        private var stepping = false

        /// A single direct touch interrupts a preceding glide before it becomes a selection.
        private var lastFingerCount = 0

        /// Fingers down or a trackpad scroll begun: a glide stops and the touch takes its kind.
        /// A mouse wheel notch (`wheel`) steps the focus on any travel.
        private func began(wheel: Bool = false) {
            momentum.touched(); focusScroll.reset(wheel: wheel)
            stepping = parent.stepsFocus && parent.focusStep != nil
        }

        /// A scroll step: the focus moves by whole tracks (shrunk headers) or the view pans and
        /// the glide learns the move.
        private func scroll(_ d: CGPoint) {
            if stepping, let step = parent.focusStep {
                let n = focusScroll.moved(Double(d.y))
                if n != 0 { step(n) }
            } else {
                parent.pan(d.x, d.y); momentum.moved(d)
            }
        }

        /// Fingers lifted or a trackpad scroll over: after a flick or a swipe (`glide`) the view
        /// glides on, never when the touch stepped the focus.
        private func release(glide: Bool = true) {
            focusScroll.reset()
            defer { stepping = false }
            guard glide, !stepping else { return }
            momentum.released { [weak self] d in
                guard let self else { return }
                // A mouse/trackpad click is not in TwoFingerTracker (direct touches only).
                // Stop before delivering even one more pan step when a clip is pressed.
                guard !PressDown.isDown else { self.momentum.touched(); return }
                self.parent.pan(d.x, d.y)
            }
        }

        func fingersChanged(_ g: TwoFingerTracker) {
            guard let area else { return }
            let f = g.fingers
            if lastFingerCount == 0 && !f.isEmpty { momentum.touched() }
            lastFingerCount = f.count
            let points = f.count >= 2 ? [f[0].location(in: area), f[1].location(in: area)] : []
            perform(session.report(.tracker, count: f.count, points: points))
        }

        @objc func panned(_ g: UIPanGestureRecognizer) {
            guard let area else { return }
            let live = g.state == .began || g.state == .changed
            let points = live && g.numberOfTouches >= 2 ? [g.location(ofTouch: 0, in: area), g.location(ofTouch: 1, in: area)] : []
            perform(session.report(.pan, count: live ? g.numberOfTouches : 0, points: points,
                                   travelSoFar: g.state == .began ? g.translation(in: area) : .zero))
        }

        private func perform(_ events: [TwoFingerSession.Event]) {
            for e in events {
                switch e {
                case .fingers(let on):
                    // Fingers down stop a glide; fingers up after a flick glide on.
                    if on { began() } else { release() }
                    // One-finger region drags, drag-select and the trackpad zoom stand aside.
                    parent.touchScroll?(on)
                    touchPinchActive?(on)
                    parent.pinchEnded?()   // a new touch takes a new zoom anchor
                case .pan(let d): scroll(d)
                case .zoom(let scale, let horizontal, let at): parent.pinch(CGFloat(scale), horizontal, at.x)
                case .zoomEnded: parent.pinchEnded?()
                }
            }
        }

        private var lastScroll: CGPoint = .zero
        private var scrollLock = TrackpadScrollLock()
        /// Trackpad, mouse and mouse-wheel scrolls. Every state that carries travel moves the view
        /// (began, changed, ended): a wheel notch often arrives as began + ended alone.
        @objc func scrolled(_ g: UIPanGestureRecognizer) {
            guard let area else { return }
            if parent.wheel?(g) == true {
                // Clip drags still stand aside while the wheel turns, as for any scroll.
                parent.touchScroll?(g.state == .began || g.state == .changed)
                return
            }
            let p = g.translation(in: area)
            let wheel = Trackpad.isWheel(g)
            switch g.state {
            case .began:
                lastScroll = .zero; scrollLock.begin(wheel: wheel); began(wheel: wheel)
                // iPadOS also feeds a trackpad / mouse two-finger scroll to SwiftUI drags: the clip
                // under the pointer took it as a move and slid along with the scroll. While the
                // scroll runs, clip drags, drag-select and automation drags stand aside (and a clip
                // drag it already started is taken back), exactly as for two fingers on the glass.
                parent.touchScroll?(true)
                scrollStep(g, p, ending: false)
            case .changed:
                parent.touchScroll?(true)
                scrollStep(g, p, ending: false)
            case .ended:
                scrollStep(g, p, ending: true)
                parent.touchScroll?(false)
                // A swipe on the trackpad glides on like the fingers on the glass; a wheel stops
                // where its notches put it.
                release(glide: !wheel)
            default:
                parent.touchScroll?(false)
                release(glide: false)
            }
        }

        /// One scroll event's travel: ⌥ zooms (Shift: time and height), else the view moves on
        /// the locked axis.
        private func scrollStep(_ g: UIPanGestureRecognizer, _ p: CGPoint, ending: Bool) {
            guard let area else { return }
            let mods = g.modifierFlags
            if mods.contains(.alternate) { parent.optionScroll?() }
            if Trackpad.scrollZooms(mods) {
                let dy = p.y - lastScroll.y
                lastScroll = p
                guard dy != 0 else { return }
                let f = CGFloat(Trackpad.scrollZoomFactor(dy: dy))
                let axes = Trackpad.pinchAxes(shift: mods.contains(.shift))
                let x = g.location(in: area).x
                if axes.horizontal { parent.pinch(f, true, x); parent.pinchEnded?() }
                if axes.vertical { parent.pinch(f, false, x) }
            } else {
                lastScroll = p
                let command = mods.contains(.command)
                let d = ending ? scrollLock.end(translation: p, command: command)
                               : scrollLock.step(translation: p, velocity: g.velocity(in: area), command: command)
                if d != .zero { scroll(d) }
            }
        }

        @objc func pinched(_ g: UIPinchGestureRecognizer) {
            // A trackpad pinch has no touches: the SwiftUI MagnificationGesture on the lanes takes
            // it (around the pointer; Shift adds track height). A finger pinch is one more view of
            // the fingers: fingers side by side zoom time, one above the other track height.
            guard let area, let events = session.pinch(touches: g.numberOfTouches, began: g.state == .began,
                                                       live: g.state == .began || g.state == .changed, scale: g.scale,
                                                       points: { [g.location(ofTouch: 0, in: area), g.location(ofTouch: 1, in: area)] })
            else { return }
            perform(events)
        }
    }
}
