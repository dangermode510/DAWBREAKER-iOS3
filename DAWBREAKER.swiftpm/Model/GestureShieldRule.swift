// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

// MARK: - Windows keep their own touches (UI/GestureShield.swift, UI/DAWMenu.swift)
//
// Every window drawn over the workspace (the floating FX rack, plug-in windows, the Step
// Sequencer window, Settings, modal cards, an open menu) marks its frame. A press, hold, drag,
// right-click or scroll inside one belongs to that window alone: nothing in the arrangement or
// the docks behind it may open a menu, select an item, scroll or zoom. Pure (no UIKit) so
// tools/windowisolation/check.sh runs it on Linux.

/// The rule, apart from UIKit (checked by the self-test).
enum GestureShieldRule {
    /// A point (window coordinates) is shielded when any marked window covers it.
    static func blocks(_ p: CGPoint, shields: [CGRect]) -> Bool {
        shields.contains { $0.contains(p) }
    }

    /// The windows over `p`: the ids of every marked frame that contains it.
    static func covering(_ p: CGPoint, shields: [UUID: CGRect]) -> Set<UUID> {
        Set(shields.filter { $0.value.contains(p) }.map(\.key))
    }

    /// Something drawn in layer `layer` (nil = the workspace itself: the arrangement, the docked
    /// windows) may answer a press at a point covered by the windows `covering`. Nothing covers
    /// it: everything answers. A window covers it: only what is drawn inside one of those
    /// windows answers, never what sits behind them.
    static func answers(layer: UUID?, covering: Set<UUID>) -> Bool {
        covering.isEmpty || (layer.map(covering.contains) ?? false)
    }
}
