// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - MS26 pointer: the hover side (MSPointerRule.swift has the rule)
//
// One continuous hover over the whole faceplate (not one per control), worked out by
// `MS26PointerRule` and handed to whoever hosts MS26 through `\.ms26PointerSink`, only when the
// shape changes. Nothing here is published, so a pointer move never redraws the panel. No
// dependency outside MS26: with no sink set (MS26 on its own) the hover does nothing at all.

private struct MS26PointerSinkKey: EnvironmentKey {
    static let defaultValue: ((MS26PointerShape?) -> Void)? = nil
}

extension EnvironmentValues {
    /// Set by the host: MS26's faceplate tells it the pointer shape under a trackpad / mouse
    /// pointer (nil: none of MS26's, or the pointer left).
    var ms26PointerSink: ((MS26PointerShape?) -> Void)? {
        get { self[MS26PointerSinkKey.self] }
        set { self[MS26PointerSinkKey.self] = newValue }
    }
}

/// The last shape told, kept out of view state so telling it never redraws anything.
final class MS26PointerMemo {
    var shown: MS26PointerShape?? = .none
    func tell(_ shape: MS26PointerShape?, _ sink: (MS26PointerShape?) -> Void) {
        if case .some(let s) = shown, s == shape { return }
        shown = .some(shape)
        sink(shape)
    }
}

private struct MS26PointerHover: ViewModifier {
    let shape: (CGPoint) -> MS26PointerShape?
    @Environment(\.ms26PointerSink) private var sink
    @State private var memo = MS26PointerMemo()

    @ViewBuilder func body(content: Content) -> some View {
        if let sink {
            content
                .onContinuousHover(coordinateSpace: .local) { phase in
                    switch phase {
                    case .active(let p): memo.tell(shape(p), sink)
                    case .ended: memo.tell(nil, sink)
                    }
                }
                .onDisappear { memo.tell(nil, sink) }
        } else {
            content
        }
    }
}

extension View {
    /// With a trackpad or mouse over this view, `shape` (points in this view's own space) picks
    /// MS26's pointer shape; the host shows it.
    func ms26Pointer(_ shape: @escaping (CGPoint) -> MS26PointerShape?) -> some View {
        modifier(MS26PointerHover(shape: shape))
    }
}
