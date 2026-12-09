// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - One axis at a time for a two-way ScrollView
//
// The mixer scrolls both ways (sideways through the strips, up and down when the dock is shorter
// than a strip). A drag there scrolls up / down OR left / right, never diagonally: the axis the
// finger (or trackpad) starts moving along is the only one that moves until the scroll, and its
// coast, are over. With ⌘ held a trackpad scroll swaps its axes (Command-swipe, UI/Trackpad.swift).
// UIKit's own isDirectionalLockEnabled is switched on too, but it lets a drag
// that starts diagonally go diagonal, so the other axis is also held where the drag found it.
// Nothing is drawn: the probe is a zero-size, touch-free view inside the content that finds the
// UIScrollView SwiftUI made and watches its offset.

/// Which way a scroll goes. Decided once per drag, from how far it has travelled each way
/// (a tie is up / down). Pure, checked by the self-test.
enum ScrollAxisLock {
    enum Axis: Equatable { case vertical, horizontal }

    /// Travel (pt) before the axis is decided; until then the content stays where it was.
    static let decideAfter: CGFloat = 3

    /// Speed (pt/s) that decides the axis before the travel does.
    static let decideSpeed: CGFloat = 20

    /// The axis of a scroll that has travelled `travel`, moving at `velocity`. A trackpad scroll
    /// starts with steps far smaller than `decideAfter`: its first step's speed decides at once,
    /// so the content never waits (held still) for the axis.
    ///
    /// `pointer`: a trackpad / mouse / wheel scroll (no finger on the glass). It never waits:
    /// any travel decides. A mouse wheel notch is a scroll that begins and ends at once; held
    /// "undecided" at its start, every short notch was put back where it began.
    static func axis(for travel: CGPoint, velocity: CGPoint = .zero, pointer: Bool = false) -> Axis? {
        if hypot(travel.x, travel.y) >= decideAfter || (pointer && travel != .zero) {
            return abs(travel.y) >= abs(travel.x) ? .vertical : .horizontal
        }
        guard hypot(velocity.x, velocity.y) >= decideSpeed else { return nil }
        return abs(velocity.y) >= abs(velocity.x) ? .vertical : .horizontal
    }

    /// ⌘ held (Command-swipe): the offset for a scroll whose fingers travelled `travel` along
    /// `axis`, moved along the OTHER axis instead, kept inside the content.
    static func swapped(start: CGPoint, travel: CGPoint, axis: Axis?, minOffset: CGPoint, maxOffset: CGPoint) -> CGPoint {
        var o = start
        switch axis {
        case .vertical: o.x = start.x - travel.y
        case .horizontal: o.y = start.y - travel.x
        case nil: break
        }
        o.x = min(max(o.x, minOffset.x), max(minOffset.x, maxOffset.x))
        o.y = min(max(o.y, minOffset.y), max(minOffset.y, maxOffset.y))
        return o
    }

    /// An indirect two-finger trackpad pan may be active while UIKit reports no glass
    /// touches, isDragging or isTracking. Do not discard its axis during that gesture:
    /// reacquiring it during every offset callback makes the strips jump.
    static func keepsTracking(gestureActive: Bool, dragging: Bool, decelerating: Bool, touching: Bool) -> Bool {
        gestureActive || dragging || decelerating || touching
    }

    static func inverted(start: CGPoint, travel: CGPoint, axis: Axis?, in s: UIScrollView) -> CGPoint {
        let inset = s.adjustedContentInset
        let minO = CGPoint(x: -inset.left, y: -inset.top)
        let maxO = CGPoint(x: s.contentSize.width - s.bounds.width + inset.right, y: s.contentSize.height - s.bounds.height + inset.bottom)
        return swapped(start: start, travel: travel, axis: axis, minOffset: minO, maxOffset: maxO)
    }

    /// The offset the scroll view may have: the locked axis moves, the other stays at `start`;
    /// undecided, both stay at `start`, except a pointer scroll (`pointer`), which is never held
    /// back before it has an axis.
    static func locked(_ offset: CGPoint, start: CGPoint, axis: Axis?, pointer: Bool = false) -> CGPoint {
        switch axis {
        case .vertical: return CGPoint(x: start.x, y: offset.y)
        case .horizontal: return CGPoint(x: offset.x, y: start.y)
        case nil: return pointer ? offset : start
        }
    }
}

extension View {
    /// Put on the content of a one-way ScrollView: while it scrolls the meters are redrawn at
    /// the scrolling pace (MeterPace) and its frames count against `area` (Settings › Smoothness).
    func reportsScrollMotion(_ area: FrameArea = .mixer) -> some View {
        background(ScrollMotionProbe(area: area).frame(width: 0, height: 0).allowsHitTesting(false))
    }

    /// Put on a ScrollView: it rubber-bands only along an axis its content overflows. A trackpad
    /// swipe is never perfectly straight, so a two-way scroll whose strips fit top to bottom
    /// would bounce up and down on every step of a sideways swipe (and the axis lock pull it
    /// back), which a finger on the glass never does.
    @ViewBuilder func bouncesOnlyWhereItScrolls() -> some View {
        if #available(iOS 16.4, *) { scrollBounceBehavior(.basedOnSize, axes: [.horizontal, .vertical]) } else { self }
    }

    /// Put on a scroll view's content full of keys: no pointer hover inside, and none at all while a
    /// trackpad or mouse scrolls it. The pointer stays put while two fingers scroll, so every key,
    /// switch, knob and fader that slides under it was hit-tested for hover, claimed and dropped a
    /// cursor shape and lit up, one after another, on every frame of the scroll and its coast (a
    /// finger on the glass has no pointer, so touch scrolls never paid for this). While such a
    /// scroll moves, the content takes no hit tests (the scroll view's own pan is UIKit's and keeps
    /// going); once it has settled, the control under the pointer is found once.
    func noPointerHover() -> some View { modifier(PointerScrollRest()) }

    /// Put on the content of a `ScrollView([.horizontal, .vertical])`: each scroll moves on one axis only.
    /// `viewport`: told which part of the content is on screen as it scrolls (the mixer's meters).
    func scrollLockedToOneAxis(viewport: MixerViewportBox? = nil) -> some View {
        background(AxisLockProbe(viewport: viewport).frame(width: 0, height: 0).allowsHitTesting(false))
            // The mixer is full of knobs: it keeps still while one turns (UI/KnobScrollGuard.swift).
            .stillWhileKnobsTurn()
    }
}

private struct AxisLockProbe: UIViewRepresentable {
    let viewport: MixerViewportBox?
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> EnclosingScrollProbe {
        context.coordinator.viewport = viewport
        return EnclosingScrollProbe(follower: context.coordinator)
    }

    func updateUIView(_ v: EnclosingScrollProbe, context: Context) { context.coordinator.viewport = viewport }

    static func dismantleUIView(_ v: EnclosingScrollProbe, coordinator: Coordinator) { coordinator.detach() }

    final class Coordinator: NSObject, EnclosingScrollFollower {
        weak var viewport: MixerViewportBox?
        private weak var scroll: UIScrollView?
        private var observation: NSKeyValueObservation?
        private var start: CGPoint = .zero
        private var axis: ScrollAxisLock.Axis? = nil
        /// A drag (or its coast) is under way; programmatic scrolls are left alone.
        private var tracking = false
        private var clamping = false

        func attach(_ s: UIScrollView) {
            guard s !== scroll else { return }
            detach()
            scroll = s
            s.isDirectionalLockEnabled = true
            s.panGestureRecognizer.addTarget(self, action: #selector(panned(_:)))
            observation = s.observe(\.contentOffset, options: [.new]) { [weak self] s, _ in
                // The lock putting the other axis back: the move itself was already reported.
                guard let self, !self.clamping else { return }
                self.offsetChanged(s)
                self.report(s)
            }
            viewport?.scrolled(minX: Double(s.contentOffset.x), width: Double(s.bounds.width))
        }

        func detach() {
            observation?.invalidate(); observation = nil
            scroll?.panGestureRecognizer.removeTarget(self, action: #selector(panned(_:)))
            scroll = nil
            tracking = false; axis = nil
        }

        /// A trackpad scroll with ⌘ held (Command-swipe, UI/Trackpad.swift): the axes swap, so an
        /// up / down swipe moves the strips sideways and a sideways swipe moves them up / down.
        private var inverted = false
        private var invertedWant: CGPoint? = nil

        /// This scroll comes from a trackpad, a mouse or a wheel (no finger on the glass).
        private var pointer = false

        @objc private func panned(_ g: UIPanGestureRecognizer) {
            guard let s = scroll else { return }
            if g.state == .began {
                pointer = g.numberOfTouches == 0
                inverted = pointer && g.modifierFlags.contains(.command)
                invertedWant = nil
            }
            // Ordinary indirect scrolling must use the same UIKit content-offset
            // path as the scrollbar. UIKit already has directional locking enabled.
            // Never write contentOffset back during a two-finger pan or its coast.
            // Only Command-swipe needs synthetic motion.
            if pointer && !inverted {
                tracking = false
                axis = nil
                return
            }
            if inverted {
                switch g.state {
                case .began, .changed:
                    if g.state == .began { tracking = true; axis = nil; start = s.contentOffset }
                    let t = g.translation(in: s)
                    if axis == nil { axis = ScrollAxisLock.axis(for: t, velocity: g.velocity(in: s), pointer: true) }
                    invertedWant = ScrollAxisLock.inverted(start: start, travel: t, axis: axis, in: s)
                    hold(s)
                    report(s)
                default:
                    // No coast for a swapped scroll: it stops where the fingers lifted.
                    if let want = invertedWant { clamping = true; s.setContentOffset(want, animated: false); clamping = false; report(s) }
                    inverted = false; invertedWant = nil
                    tracking = false; axis = nil
                }
                return
            }
            switch g.state {
            case .began:
                // A new drag: start from where the content is now, axis open. The pan has already
                // travelled a little; the offset still reads where the drag picked it up from.
                tracking = true
                axis = nil
                start = s.contentOffset
                decide(g, s)
            case .changed:
                if axis == nil { decide(g, s) }
            default:
                // Lifted: the coast keeps the axis; it ends in offsetChanged.
                if !s.isDecelerating { tracking = false; axis = nil }
            }
        }

        private func decide(_ g: UIPanGestureRecognizer, _ s: UIScrollView) {
            guard axis == nil, let a = ScrollAxisLock.axis(for: g.translation(in: s), velocity: g.velocity(in: s), pointer: pointer) else { return }
            axis = a
            hold(s)
        }

        private func offsetChanged(_ s: UIScrollView) {
            guard tracking, !clamping, !pointer || inverted else { return }
            // UIScrollView's touch flags can all be false for an active indirect
            // trackpad pan. The recognizer, not those flags alone, owns its lifetime.
            let gesture = s.panGestureRecognizer.state
            let panActive = gesture == .began || gesture == .changed
            if !ScrollAxisLock.keepsTracking(gestureActive: panActive, dragging: s.isDragging,
                                            decelerating: s.isDecelerating, touching: s.isTracking) {
                tracking = false; axis = nil
                return
            }
            hold(s)
        }

        /// Puts the other axis back where the drag found it (the KVO it causes is skipped).
        private func hold(_ s: UIScrollView) {
            let want = invertedWant ?? ScrollAxisLock.locked(s.contentOffset, start: start, axis: axis, pointer: pointer)
            guard want != s.contentOffset else { return }
            clamping = true
            s.contentOffset = want
            clamping = false
        }

        /// Where the content is now: its frames count in Settings › Smoothness, and the mixer's
        /// strips at the screen's edges go live or rest (MixerViewportBox).
        private func report(_ s: UIScrollView) {
            ScrollMotion.moved(.mixer)
            viewport?.scrolled(minX: Double(s.contentOffset.x), width: Double(s.bounds.width))
        }
    }
}

// MARK: - Hover rests while a pointer scroll moves

/// When a trackpad / mouse scroll of a scroll view has settled. Pure, checked by tools/mixer.
enum PointerScrollRestRule {
    /// How often a lifted scroll is looked at again until its coast has ended (s).
    static let recheck: Double = 0.08

    /// The content may take hit tests (hover) again: no pan under way and no coast.
    static func settled(panActive: Bool, decelerating: Bool) -> Bool { !panActive && !decelerating }

    /// Whether a pan that starts is a pointer scroll (no finger on the glass).
    static func isPointer(touches: Int) -> Bool { touches == 0 }
}

/// On while a pointer scroll moves the content (published twice a scroll: start and settle).
final class PointerScrollBox: ObservableObject {
    @Published private(set) var sliding = false
    func set(_ on: Bool) { if sliding != on { sliding = on } }
}

private struct PointerScrollRest: ViewModifier {
    @StateObject private var box = PointerScrollBox()

    func body(content: Content) -> some View {
        content
            .modifier(HoverEffectsOff())
            .background(PointerScrollRestProbe(box: box).frame(width: 0, height: 0).allowsHitTesting(false))
            .modifier(PointerScrollHitGate(box: box))
    }
}

/// Only this wrapper watches the box: the content inside is passed through, never rebuilt.
private struct PointerScrollHitGate: ViewModifier {
    @ObservedObject var box: PointerScrollBox
    func body(content: Content) -> some View { content.allowsHitTesting(!box.sliding) }
}

private struct HoverEffectsOff: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 17.0, *) { content.hoverEffectDisabled() } else { content }
    }
}

/// Watches the enclosing UIScrollView's pan: a pointer scroll turns the box on at its first step;
/// after it lifts the box goes off once the coast has ended (checked every `recheck` seconds,
/// only while a coast runs; nothing runs per frame).
private struct PointerScrollRestProbe: UIViewRepresentable {
    let box: PointerScrollBox
    func makeCoordinator() -> Coordinator { Coordinator(box: box) }
    func makeUIView(context: Context) -> EnclosingScrollProbe { EnclosingScrollProbe(follower: context.coordinator) }
    func updateUIView(_ v: EnclosingScrollProbe, context: Context) {}
    static func dismantleUIView(_ v: EnclosingScrollProbe, coordinator: Coordinator) { coordinator.detach() }

    final class Coordinator: NSObject, EnclosingScrollFollower {
        private weak var box: PointerScrollBox?
        private weak var scroll: UIScrollView?
        private var pointer = false
        private var checkPending = false

        init(box: PointerScrollBox) { self.box = box }

        func attach(_ s: UIScrollView) {
            guard s !== scroll else { return }
            detach()
            scroll = s
            s.panGestureRecognizer.addTarget(self, action: #selector(panned(_:)))
        }

        func detach() {
            scroll?.panGestureRecognizer.removeTarget(self, action: #selector(panned(_:)))
            scroll = nil
            pointer = false
            box?.set(false)
        }

        @objc private func panned(_ g: UIPanGestureRecognizer) {
            if g.state == .began { pointer = PointerScrollRestRule.isPointer(touches: g.numberOfTouches) }
            guard pointer else {
                // A finger on the glass: hover was never the cost, and a coast it stopped is over.
                if g.state == .began { box?.set(false) }
                return
            }
            switch g.state {
            case .began, .changed: box?.set(true)
            default: settleLater()
            }
        }

        private func settleLater() {
            guard !checkPending else { return }
            checkPending = true
            DispatchQueue.main.asyncAfter(deadline: .now() + PointerScrollRestRule.recheck) { [weak self] in
                guard let self else { return }
                self.checkPending = false
                guard let s = self.scroll else { self.box?.set(false); return }
                let state = s.panGestureRecognizer.state
                let panActive = state == .began || state == .changed
                if PointerScrollRestRule.settled(panActive: panActive, decelerating: s.isDecelerating) {
                    self.box?.set(false)
                } else if !panActive {
                    self.settleLater()
                }
                // A new pan under way: its own lift looks again.
            }
        }
    }
}

/// Finds the UIScrollView SwiftUI made for the ScrollView around it and tells `ScrollMotion`
/// whenever it moves. Draws nothing, takes no touches.
private struct ScrollMotionProbe: UIViewRepresentable {
    let area: FrameArea
    func makeCoordinator() -> Coordinator {
        let c = Coordinator()
        c.area = area
        return c
    }

    func makeUIView(context: Context) -> EnclosingScrollProbe { EnclosingScrollProbe(follower: context.coordinator) }

    func updateUIView(_ v: EnclosingScrollProbe, context: Context) {}

    static func dismantleUIView(_ v: EnclosingScrollProbe, coordinator: Coordinator) { coordinator.detach() }

    final class Coordinator: EnclosingScrollFollower {
        private var observation: NSKeyValueObservation?
        private weak var watched: UIScrollView?
        var area = FrameArea.mixer

        func attach(_ scroll: UIScrollView) {
            guard scroll !== watched else { return }
            detach()
            watched = scroll
            observation = scroll.observe(\.contentOffset, options: [.new]) { [weak self] _, _ in ScrollMotion.moved(self?.area ?? .mixer) }
        }

        func detach() {
            observation?.invalidate(); observation = nil
            watched = nil
        }
    }
}

/// Follows the UIScrollView SwiftUI made for the ScrollView around an `EnclosingScrollProbe`.
protocol EnclosingScrollFollower: AnyObject {
    func attach(_ scroll: UIScrollView)
    func detach()
}

/// An invisible UIView inside a SwiftUI ScrollView (draws nothing, takes no touches): when it
/// joins a window it hands the nearest UIScrollView above it (the one SwiftUI made for that
/// ScrollView) to its follower; leaving the window detaches. Used by the axis lock, the scroll
/// motion watch and the knob scroll guard.
final class EnclosingScrollProbe: UIView {
    private weak var follower: (any EnclosingScrollFollower)?

    init(follower: any EnclosingScrollFollower) {
        self.follower = follower
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        backgroundColor = .clear
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard let f = follower else { return }
        guard window != nil else { f.detach(); return }
        var v = superview
        while let s = v, !(s is UIScrollView) { v = s.superview }
        if let scroll = v as? UIScrollView { f.attach(scroll) }
    }
}
