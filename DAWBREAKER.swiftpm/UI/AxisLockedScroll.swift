// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - One axis at a time for a two-way ScrollView
//
// The mixer scrolls both ways (sideways through the strips, up and down when the dock is shorter
// than a strip). A drag there scrolls up / down OR left / right, never diagonally: the axis the
// finger (or trackpad) starts moving along is the only one that moves until the scroll, and its
// coast, are over. UIKit's own isDirectionalLockEnabled is switched on too, but it lets a drag
// that starts diagonally go diagonal, so the other axis is also held where the drag found it.
// Nothing is drawn: the probe is a zero-size, touch-free view inside the content that finds the
// UIScrollView SwiftUI made and watches its offset.

/// Which way a scroll goes. Decided once per drag, from how far it has travelled each way
/// (a tie is up / down). Pure, checked by the self-test.
enum ScrollAxisLock {
    enum Axis: Equatable { case vertical, horizontal }

    /// Travel (pt) before the axis is decided; until then the content stays where it was.
    static let decideAfter: CGFloat = 3

    static func axis(for travel: CGPoint) -> Axis? {
        guard hypot(travel.x, travel.y) >= decideAfter else { return nil }
        return abs(travel.y) >= abs(travel.x) ? .vertical : .horizontal
    }

    /// The offset the scroll view may have: the locked axis moves, the other stays at `start`;
    /// undecided, both stay at `start`.
    static func locked(_ offset: CGPoint, start: CGPoint, axis: Axis?) -> CGPoint {
        switch axis {
        case .vertical: return CGPoint(x: start.x, y: offset.y)
        case .horizontal: return CGPoint(x: offset.x, y: start.y)
        case nil: return start
        }
    }
}

extension View {
    /// Put on the content of a `ScrollView([.horizontal, .vertical])`: each scroll moves on one axis only.
    func scrollLockedToOneAxis() -> some View {
        background(AxisLockProbe().frame(width: 0, height: 0).allowsHitTesting(false))
    }
}

private struct AxisLockProbe: UIViewRepresentable {
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> ProbeView {
        let v = ProbeView()
        v.isUserInteractionEnabled = false
        v.backgroundColor = .clear
        v.coordinator = context.coordinator
        return v
    }

    func updateUIView(_ v: ProbeView, context: Context) {}

    static func dismantleUIView(_ v: ProbeView, coordinator: Coordinator) { coordinator.detach() }

    final class ProbeView: UIView {
        weak var coordinator: Coordinator?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let co = coordinator else { return }
            guard window != nil else { co.detach(); return }
            // The nearest scroll view above the content is the one SwiftUI made for this ScrollView.
            var v = superview
            while let s = v, !(s is UIScrollView) { v = s.superview }
            if let scroll = v as? UIScrollView { co.attach(scroll) }
        }
    }

    final class Coordinator: NSObject {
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
                self?.offsetChanged(s)
            }
        }

        func detach() {
            observation?.invalidate(); observation = nil
            scroll?.panGestureRecognizer.removeTarget(self, action: #selector(panned(_:)))
            scroll = nil
            tracking = false; axis = nil
        }

        @objc private func panned(_ g: UIPanGestureRecognizer) {
            guard let s = scroll else { return }
            switch g.state {
            case .began:
                // A new drag: start from where the content is now, axis open. The pan has already
                // travelled a little; the offset still reads where the drag picked it up from.
                tracking = true
                axis = nil
                start = s.contentOffset
                decide(g.translation(in: s), s)
            case .changed:
                if axis == nil { decide(g.translation(in: s), s) }
            default:
                // Lifted: the coast keeps the axis; it ends in offsetChanged.
                if !s.isDecelerating { tracking = false; axis = nil }
            }
        }

        private func decide(_ travel: CGPoint, _ s: UIScrollView) {
            guard axis == nil, let a = ScrollAxisLock.axis(for: travel) else { return }
            axis = a
            hold(s)
        }

        private func offsetChanged(_ s: UIScrollView) {
            guard tracking, !clamping else { return }
            if !s.isDragging && !s.isDecelerating && !s.isTracking {
                tracking = false; axis = nil
                return
            }
            hold(s)
        }

        /// Puts the other axis back where the drag found it.
        private func hold(_ s: UIScrollView) {
            let want = ScrollAxisLock.locked(s.contentOffset, start: start, axis: axis)
            guard want != s.contentOffset else { return }
            clamping = true
            s.contentOffset = want
            clamping = false
        }
    }
}
