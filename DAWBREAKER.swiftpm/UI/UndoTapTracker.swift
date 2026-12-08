// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

// MARK: - Three-finger undo / redo taps, everywhere (rules: Editors/TwoFingerTapEligibility.swift)
//
// One tracker on the window reads every finger without ever claiming a touch, so it works over
// the Tracks area, the piano roll, the audio and spectral editors, the mixer, the Step Sequencer
// and the plug-in windows alike, and nothing under the fingers notices it.

/// Counts the fingers of each press on the window; reports a press that was an undo tap.
final class UndoTapTracker: UIGestureRecognizer {
    var onTap: ((TimeInterval) -> Void)?
    private var down: [ObjectIdentifier: CGPoint] = [:]
    private var startedAt: TimeInterval = 0
    private var count = 0
    private var peak = 0
    private var travel: CGFloat = 0
    private var cancelled = false

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        for t in touches {
            if down.isEmpty { startedAt = t.timestamp; count = 0; peak = 0; travel = 0; cancelled = false }
            down[ObjectIdentifier(t)] = t.location(in: nil)
            count += 1
        }
        peak = max(peak, down.count)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) { measure(touches) }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { lift(touches, cancelled: false) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { lift(touches, cancelled: true) }

    private func measure(_ touches: Set<UITouch>) {
        for t in touches {
            guard let start = down[ObjectIdentifier(t)] else { continue }
            let p = t.location(in: nil)
            travel = max(travel, hypot(p.x - start.x, p.y - start.y))
        }
    }

    private func lift(_ touches: Set<UITouch>, cancelled lostToSystem: Bool) {
        measure(touches)
        cancelled = cancelled || lostToSystem
        let last = touches.map(\.timestamp).max() ?? startedAt
        for t in touches { down[ObjectIdentifier(t)] = nil }
        guard down.isEmpty else { return }
        if UndoTapRule.isTap(touchCount: count, peakTouchCount: peak, duration: last - startedAt,
                             travel: Double(travel), cancelled: cancelled) {
            onTap?(last)
        }
        // Never recognises: once every finger is up it fails, and UIKit resets it.
        state = .failed
    }

    override func reset() {
        super.reset()
        down.removeAll()
    }
    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }
}

/// Put once behind the app's root view: attaches the tracker to its window.
struct UndoTapLayer: UIViewRepresentable {
    let undo: () -> Void
    let redo: () -> Void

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
        private var tracker: UndoTapTracker?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let old = attachedTo, let tracker { old.removeGestureRecognizer(tracker) }
            attachedTo = nil
            tracker = nil
            guard let window, let co = coordinator else { return }
            let t = UndoTapTracker(target: nil, action: nil)
            t.delegate = co
            t.onTap = { [weak co] at in co?.tapped(at: at) }
            window.addGestureRecognizer(t)
            attachedTo = window
            tracker = t
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: UndoTapLayer
        private var sequence = UndoTapSequence()
        private var pending: DispatchWorkItem?

        init(_ parent: UndoTapLayer) { self.parent = parent }

        func tapped(at time: TimeInterval) {
            switch sequence.tap(at: time) {
            case .redo:
                pending?.cancel()
                pending = nil
                parent.redo()
            case .undoUnlessAnotherTap:
                pending?.cancel()
                let work = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    self.pending = nil
                    if self.sequence.windowEnded(for: time) { self.parent.undo() }
                }
                pending = work
                DispatchQueue.main.asyncAfter(deadline: .now() + UndoTapRule.doubleTapWindow, execute: work)
            }
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}
