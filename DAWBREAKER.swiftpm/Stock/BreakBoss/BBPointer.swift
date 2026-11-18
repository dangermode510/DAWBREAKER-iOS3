// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - BreaKing pointer: the hover side (BBPointerRule.swift has the rule)
//
// One continuous hover over the whole face (not one per pad or knob), worked out by
// `BBPointerRule` and handed to whoever hosts BreaKing through `\.bbPointerSink`, only when the
// shape changes. Nothing here is published, so a pointer move never redraws the face. No
// dependency outside BreaKing: with no sink set (BreaKing on its own) the hover does nothing.

private struct BBPointerSinkKey: EnvironmentKey {
    static let defaultValue: ((BBPointerShape?) -> Void)? = nil
}

extension EnvironmentValues {
    /// Set by the host: BreaKing's face tells it the pointer shape under a trackpad / mouse
    /// pointer (nil: none of BreaKing's, or the pointer left).
    var bbPointerSink: ((BBPointerShape?) -> Void)? {
        get { self[BBPointerSinkKey.self] }
        set { self[BBPointerSinkKey.self] = newValue }
    }
}

/// The last shape told, kept out of view state so telling it never redraws anything.
final class BBPointerMemo {
    var shown: BBPointerShape?? = .none
    func tell(_ shape: BBPointerShape?, _ sink: (BBPointerShape?) -> Void) {
        if case .some(let s) = shown, s == shape { return }
        shown = .some(shape)
        sink(shape)
    }
}

private struct BBPointerHover: ViewModifier {
    let shape: (CGPoint) -> BBPointerShape?
    @Environment(\.bbPointerSink) private var sink
    @State private var memo = BBPointerMemo()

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
    /// BreaKing's pointer shape; the host shows it.
    func bbPointer(_ shape: @escaping (CGPoint) -> BBPointerShape?) -> some View {
        modifier(BBPointerHover(shape: shape))
    }
}
