// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

/// Adds vertical mouse-wheel travel to a horizontal SwiftUI ScrollView. Trackpad pans,
/// horizontal wheel travel and direct touch keep UIKit's native scrolling path.
enum HorizontalMouseWheel {
    static func offset(_ current: CGFloat, travel: CGFloat, minimum: CGFloat, maximum: CGFloat) -> CGFloat {
        min(max(current - travel, minimum), max(minimum, maximum))
    }
}

extension View {
    func horizontalMouseWheel() -> some View {
        background(HorizontalWheelProbe().frame(width: 0, height: 0).allowsHitTesting(false))
    }
}

private struct HorizontalWheelProbe: UIViewRepresentable {
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> EnclosingScrollProbe { EnclosingScrollProbe(follower: context.coordinator) }
    func updateUIView(_ view: EnclosingScrollProbe, context: Context) {}
    static func dismantleUIView(_ view: EnclosingScrollProbe, coordinator: Coordinator) { coordinator.detach() }

    final class Coordinator: NSObject, EnclosingScrollFollower, UIGestureRecognizerDelegate {
        private weak var scroll: UIScrollView?
        private var wheel: UIPanGestureRecognizer?
        private var previous: CGFloat = 0

        func attach(_ view: UIScrollView) {
            guard scroll !== view else { return }
            detach()
            scroll = view
            let recognizer = UIPanGestureRecognizer(target: self, action: #selector(scrolled(_:)))
            recognizer.allowedTouchTypes = []
            recognizer.allowedScrollTypesMask = .discrete
            recognizer.cancelsTouchesInView = false
            recognizer.delegate = self
            view.addGestureRecognizer(recognizer)
            wheel = recognizer
        }

        func detach() {
            if let wheel { scroll?.removeGestureRecognizer(wheel) }
            wheel = nil
            scroll = nil
            previous = 0
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool { true }

        @objc private func scrolled(_ recognizer: UIPanGestureRecognizer) {
            guard let scroll else { return }
            if recognizer.state == .began { previous = 0 }
            guard recognizer.state == .began || recognizer.state == .changed || recognizer.state == .ended else {
                previous = 0
                return
            }
            let travel = recognizer.translation(in: scroll).y
            let delta = travel - previous
            previous = travel
            guard delta != 0 else { return }
            let inset = scroll.adjustedContentInset
            let minimum = -inset.left
            let maximum = scroll.contentSize.width - scroll.bounds.width + inset.right
            scroll.setContentOffset(CGPoint(x: HorizontalMouseWheel.offset(scroll.contentOffset.x, travel: delta,
                                                                         minimum: minimum, maximum: maximum),
                                            y: scroll.contentOffset.y), animated: false)
        }
    }
}
