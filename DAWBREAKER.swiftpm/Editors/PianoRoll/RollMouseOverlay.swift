// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Ported from CPTP (Can't Play The Piano), Danger Audio's piano roll, with the DAW's transport as the host.
import SwiftUI
import UIKit

// MARK: - Mouse and trackpad on the grid (Tyrone, Oct 25)
//
// A clear UIKit layer over the roll that takes only secondary-button (right-click) touches and
// scroll-wheel events; fingers and the primary button fall straight through to the SwiftUI
// grid. Right-click a note to delete it, right-drag a note for its velocity, hold right-click
// on empty grid and roll the wheel to swap tools, roll the wheel alone to scroll the roll.

struct MouseOverlay: UIViewRepresentable {
    var noteAt: (CGPoint) -> Note?
    var rightClick: (Note?) -> Void
    var rightDrag: (Note, CGFloat, Bool) -> Void          // note, vertical travel in points, finished
    var wheel: (CGPoint, Bool, Bool) -> Void              // delta, right button held, finished
    var wantsHover: () -> Bool = { false }                // true while a chord stamp is armed
    var hover: (CGPoint?) -> Void = { _ in }              // the pointer over the grid (nil = left)

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> OverlayView {
        let v = OverlayView()
        v.backgroundColor = .clear
        let co = context.coordinator

        let tap = UITapGestureRecognizer(target: co, action: #selector(Coordinator.tapped(_:)))
        tap.buttonMaskRequired = .secondary
        tap.delegate = co
        v.addGestureRecognizer(tap)

        // The hold and drag recognizers only ever see secondary-button touches: OverlayView's hit
        // test lets every other touch through to the grid underneath.
        let hold = UILongPressGestureRecognizer(target: co, action: #selector(Coordinator.held(_:)))
        hold.minimumPressDuration = 0
        hold.allowableMovement = .greatestFiniteMagnitude
        hold.delegate = co
        v.addGestureRecognizer(hold)

        let drag = UIPanGestureRecognizer(target: co, action: #selector(Coordinator.dragged(_:)))
        drag.maximumNumberOfTouches = 1
        drag.delegate = co
        v.addGestureRecognizer(drag)

        let hoverRecognizer = UIHoverGestureRecognizer(target: co, action: #selector(Coordinator.hovered(_:)))
        hoverRecognizer.delegate = co
        v.addGestureRecognizer(hoverRecognizer)

        let scroll = UIPanGestureRecognizer(target: co, action: #selector(Coordinator.scrolled(_:)))
        scroll.allowedScrollTypesMask = .all
        scroll.allowedTouchTypes = []            // the wheel only, never a finger or a button
        scroll.delegate = co
        v.addGestureRecognizer(scroll)

        co.view = v
        return v
    }

    func updateUIView(_ uiView: OverlayView, context: Context) {
        context.coordinator.parent = self
        uiView.wantsHover = wantsHover
    }

    /// Takes a touch only when it comes from the secondary button, or a scroll event; everything
    /// else goes to the SwiftUI grid underneath.
    final class OverlayView: UIView {
        var wantsHover: () -> Bool = { false }
        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            guard bounds.contains(point), let event else { return nil }
            if event.type == .scroll { return self }
            if event.type == .hover { return wantsHover() ? self : nil }
            if event.buttonMask.contains(.secondary) { return self }
            return nil
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: MouseOverlay
        weak var view: UIView?
        private var rightHeld = false
        private var dragNote: Note?
        private var wheelSteps: CGFloat = 0

        init(_ parent: MouseOverlay) { self.parent = parent }

        func gestureRecognizer(_ a: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith b: UIGestureRecognizer) -> Bool { true }

        @objc func tapped(_ g: UITapGestureRecognizer) {
            guard g.state == .ended, let v = view else { return }
            parent.rightClick(parent.noteAt(g.location(in: v)))
        }

        @objc func held(_ g: UILongPressGestureRecognizer) {
            switch g.state {
            case .began: rightHeld = true; wheelSteps = 0
            case .ended, .cancelled, .failed: rightHeld = false
            default: break
            }
        }

        @objc func dragged(_ g: UIPanGestureRecognizer) {
            guard let v = view else { return }
            switch g.state {
            case .began:
                dragNote = parent.noteAt(g.location(in: v).applying(CGAffineTransform(translationX: -g.translation(in: v).x, y: -g.translation(in: v).y)))
            case .changed:
                if let n = dragNote { parent.rightDrag(n, g.translation(in: v).y, false) }
            case .ended, .cancelled, .failed:
                if let n = dragNote { parent.rightDrag(n, g.translation(in: v).y, true) }
                dragNote = nil
            default: break
            }
        }

        @objc func hovered(_ g: UIHoverGestureRecognizer) {
            guard let v = view else { return }
            switch g.state {
            case .began, .changed: parent.hover(g.location(in: v))
            default: parent.hover(nil)
            }
        }

        @objc func scrolled(_ g: UIPanGestureRecognizer) {
            guard let v = view else { return }
            let t = g.translation(in: v)
            g.setTranslation(.zero, in: v)
            let done = g.state == .ended || g.state == .cancelled || g.state == .failed
            parent.wheel(t, rightHeld, done)
        }
    }
}
