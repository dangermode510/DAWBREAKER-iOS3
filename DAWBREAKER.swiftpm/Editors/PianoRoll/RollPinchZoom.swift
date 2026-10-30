// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Ported from CPTP (Can't Play The Piano), Danger Audio's piano roll, with the DAW's transport as the host.
import SwiftUI
import UIKit

// MARK: - Pinch to zoom (Tyrone, Oct 27)
//
// Two fingers on the screen, or a pinch on the Magic Keyboard's trackpad: spread to zoom in,
// pinch to zoom out, around the point under the fingers. The recognizer sits on the view
// above the grid so it sees both fingers; the view itself takes no touches.

struct PinchZoom: UIViewRepresentable {
    var began: () -> Void
    var changed: (CGFloat, CGPoint) -> Void          // scale since the pinch began, centre in the grid
    var ended: () -> Void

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
        private var pinch: UIPinchGestureRecognizer?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let co = coordinator else { return }
            if let p = pinch, let old = attachedTo { old.removeGestureRecognizer(p) }
            guard window != nil, let host = superview else { return }
            let p = UIPinchGestureRecognizer(target: co, action: #selector(Coordinator.pinched(_:)))
            p.delegate = co
            host.addGestureRecognizer(p)
            pinch = p
            attachedTo = host
            co.gridView = self
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: PinchZoom
        weak var gridView: UIView?
        init(_ parent: PinchZoom) { self.parent = parent }

        func gestureRecognizer(_ a: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith b: UIGestureRecognizer) -> Bool { true }

        @objc func pinched(_ g: UIPinchGestureRecognizer) {
            guard let grid = gridView else { return }
            switch g.state {
            case .began:
                parent.began()
                parent.changed(g.scale, g.location(in: grid))
            case .changed:
                parent.changed(g.scale, g.location(in: grid))
            case .ended, .cancelled, .failed:
                parent.ended()
            default:
                break
            }
        }
    }
}
