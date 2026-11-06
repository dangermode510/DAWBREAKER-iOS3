// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - Scroll views keep still while a knob turns
//
// Tyrone, 2026-11-05 (mixer, trackpad): "pulling down goes up and pulling up goes down and then it
// switches, it doesn't really know up or down". A knob in the mixer sits in a two-way ScrollView:
// an up / down drag on the knob also scrolled the strips, so the knob slid under the finger while
// it turned. The knob now reads the finger on the screen (UI/KnobTurn.swift), and this guard stops
// the scroll from moving at all while any knob turns: its pan is switched off when the turn starts
// (which also cancels a pan that had just begun) and back on when the finger lifts.
//
// Nothing is drawn: like the mixer's axis lock (UI/AxisLockedScroll.swift), a zero-size, touch-free
// probe inside the scroll view's content finds the UIScrollView SwiftUI made for it.

extension View {
    /// Put on the content of a ScrollView that holds knobs: it keeps still while a knob turns.
    func stillWhileKnobsTurn() -> some View {
        background(KnobScrollGuardProbe().frame(width: 0, height: 0).allowsHitTesting(false))
    }
}

/// The rule, apart from UIKit (checked by the self-test): the scroll's pan is on unless a knob turns
/// or a track is held to be moved (a mixer strip's name plate or foot, UI/TrackReorderGesture.swift).
enum KnobScrollGuard {
    static func panEnabled(knobTurning: Bool, trackHeld: Bool = false) -> Bool { !knobTurning && !trackHeld }
}

private struct KnobScrollGuardProbe: UIViewRepresentable {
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
            var v = superview
            while let s = v, !(s is UIScrollView) { v = s.superview }
            if let scroll = v as? UIScrollView { co.attach(scroll) }
        }
    }

    final class Coordinator: NSObject {
        private weak var scroll: UIScrollView?
        private var tokens: [NSObjectProtocol] = []

        func attach(_ s: UIScrollView) {
            guard s !== scroll else { return }
            detach()
            scroll = s
            let center = NotificationCenter.default
            tokens = [
                center.addObserver(forName: KnobTurnActivity.began, object: nil, queue: .main) { [weak self] _ in self?.apply() },
                center.addObserver(forName: KnobTurnActivity.ended, object: nil, queue: .main) { [weak self] _ in self?.apply() },
                center.addObserver(forName: TrackReorderHold.began, object: nil, queue: .main) { [weak self] _ in self?.apply() },
                center.addObserver(forName: TrackReorderHold.ended, object: nil, queue: .main) { [weak self] _ in self?.apply() }
            ]
            apply()
        }

        func detach() {
            tokens.forEach { NotificationCenter.default.removeObserver($0) }
            tokens = []
            scroll?.panGestureRecognizer.isEnabled = true
            scroll = nil
        }

        private func apply() {
            guard let s = scroll else { return }
            let on = KnobScrollGuard.panEnabled(knobTurning: KnobTurnActivity.isTurning, trackHeld: TrackReorderHold.isHeld)
            if s.panGestureRecognizer.isEnabled != on { s.panGestureRecognizer.isEnabled = on }
        }
    }
}
