// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - ⌥-click reset
//
// With a keyboard, a click (or tap) with ⌥ held puts a control back to its default, the same
// reset its double-tap gives: knobs (KnobTurnModifier), faders, header sliders, inspector value
// keys, clip gain. A plain click still does what it always did. The ⌥ press used here never
// opens the tool pie (Session.optionUsedForOther).

enum OptionClick {
    /// ⌥ is held on the keyboard now (main thread). Marks the press as used, so letting go of ⌥
    /// does not open the tool pie.
    static func claim() -> Bool {
        guard let s = ToolCursor.shared.watchedSession, s.optionHeld else { return false }
        s.optionUsedForOther = true
        return true
    }
}

extension View {
    /// A tap with ⌥ held runs `reset` (beside the control's own double-tap reset).
    func optionClickReset(_ reset: @escaping () -> Void) -> some View {
        simultaneousGesture(TapGesture().onEnded {
            guard OptionClick.claim() else { return }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            reset()
        })
    }
}
