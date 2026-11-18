// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Intelligent Cursor for the built-in apps' own faces
//
// MS26 and BreaKing work out their own pointer shapes with their own rules (Stock/MS26/
// MSPointerRule.swift, Stock/BreakBoss/BBPointerRule.swift) and know nothing of the DAW. Each
// face reports its shape through its own environment sink; this bridge, put round the face by
// its host file (MS26Stock / BreaKingStock), turns the shape into a claim on the one pointer
// (CursorEngine), in the floating window the face is drawn in. A claim sits on the control
// level above the knobs' own zones (order 1), as the faces' jacks and pads sit above them.

enum StockPointerMap {
    static func kind(_ s: MS26PointerShape) -> CursorKind {
        switch s {
        case .knob: return .rotary
        case .toggle: return .toggle
        case .jack: return .jack
        case .cord: return .hand
        }
    }

    static func kind(_ s: BBPointerShape) -> CursorKind {
        switch s {
        case .pad: return .pad
        case .knob: return .rotary
        case .tempo: return .resizeV
        }
    }
}

private struct StockPointerBridge: ViewModifier {
    @Environment(\.gestureShieldLayer) private var layer

    func body(content: Content) -> some View {
        // One face per floating window: the window names the claim (nothing kept per redraw).
        let layer = layer
        let source = "stock." + (layer?.uuidString ?? "workspace")
        func tell(_ kind: CursorKind?) {
            if let kind {
                CursorEngine.shared.claim(source, CursorClaim(kind: kind, level: CursorLevel.control, order: 1, layer: layer))
            } else {
                CursorEngine.shared.leave(source)
            }
        }
        return content
            .environment(\.ms26PointerSink, { (shape: MS26PointerShape?) in tell(shape.map { StockPointerMap.kind($0) }) })
            .environment(\.bbPointerSink, { (shape: BBPointerShape?) in tell(shape.map { StockPointerMap.kind($0) }) })
            .onDisappear { CursorEngine.shared.leave(source) }
    }
}

extension View {
    /// Lets a built-in app's face (MS26, BreaKing) show its own pointer shapes (Intelligent Cursor).
    func stockPointer() -> some View { modifier(StockPointerBridge()) }
}
