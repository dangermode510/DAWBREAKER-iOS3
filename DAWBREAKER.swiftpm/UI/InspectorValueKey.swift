// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

/// The Inspector's number value (drag field): ‹ value ›. Tap an arrow for one step,
/// drag the value up or down for many (one undo step for the drag), double-tap it for the
/// default. Lit when away from the default.
struct InspectorValueKey: View {
    /// A two-finger trackpad / mouse scroll passing over never takes this drag (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    let value: Int
    let range: ClosedRange<Int>
    let defaultValue: Int
    /// The readout for a value.
    let text: (Int) -> String
    /// A new value; `live` while a drag is still moving.
    let set: (Int, _ live: Bool) -> Void
    /// Points of drag per step.
    var pointsPerStep: CGFloat = 8
    var minWidth: CGFloat = 64

    @State private var dragStart: Int? = nil

    var body: some View {
        HStack(spacing: 4) {
            arrow("chevron.left", "Down") { step(-1) }
            Text(text(value))
                .font(.system(size: 15)).monospacedDigit().lineLimit(1)
                .foregroundStyle(value != defaultValue ? Hardware.onAccent : Hardware.textPrimary)
                .padding(.horizontal, 8)
                .frame(minWidth: minWidth, minHeight: 30)
                .neuKey(on: value != defaultValue, fill: Hardware.panel, onFill: Hardware.accent, corner: 6, depth: 2)
                .contentShape(RoundedRectangle(cornerRadius: 6))
                .onTapGesture(count: 2) { if value != defaultValue { set(defaultValue, false) } }
                .optionClickReset { if value != defaultValue { set(defaultValue, false) } }
                .gesture(DragGesture(minimumDistance: 4)
                    .onChanged { g in
                        guard pressGate.admit(g.startLocation) else { return }
                        let start = dragStart ?? value
                        if dragStart == nil { dragStart = value }
                        let v = clamp(start - Int((g.translation.height / pointsPerStep).rounded()))
                        if v != value { set(v, true) }
                    }
                    .onEnded { g in
                        guard pressGate.end(g.startLocation) else { return }
                        let start = dragStart ?? value
                        dragStart = nil
                        set(clamp(start - Int((g.translation.height / pointsPerStep).rounded())), false)
                    })
                .accessibilityValue(text(value))
                .accessibilityAdjustableAction { d in step(d == .increment ? 1 : -1) }
            arrow("chevron.right", "Up") { step(1) }
        }
    }

    private func clamp(_ v: Int) -> Int { max(range.lowerBound, min(range.upperBound, v)) }

    private func step(_ d: Int) {
        let v = clamp(value + d)
        if v != value { set(v, false) }
    }

    private func arrow(_ symbol: String, _ name: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 10, weight: .heavy))
                .foregroundStyle(Hardware.textPrimary)
                .frame(width: 26, height: 30)
                .neuKey(on: false, fill: Hardware.panel, onFill: Hardware.accent, corner: 6, depth: 2)
                .contentShape(Rectangle())
        }
        .shellKeyPress()
        .accessibilityLabel(name)
    }
}

/// A low – high pair of `InspectorValueKey`s (Key Limit, Velocity Limit).
struct InspectorRangeKeys: View {
    let low: Int
    let high: Int
    let range: ClosedRange<Int>
    let text: (Int) -> String
    let setLow: (Int, Bool) -> Void
    let setHigh: (Int, Bool) -> Void

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            InspectorValueKey(value: low, range: range, defaultValue: range.lowerBound, text: text, set: setLow, pointsPerStep: 6, minWidth: 54)
            InspectorValueKey(value: high, range: range, defaultValue: range.upperBound, text: text, set: setHigh, pointsPerStep: 6, minWidth: 54)
        }
        .padding(.vertical, 6)
    }
}
