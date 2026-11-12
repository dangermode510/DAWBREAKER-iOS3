// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Session: Shift-V hides and shows the pop-up windows (Model/PopUpWindows.swift)

extension Session {
    /// Any pop-up window open (shown or hidden): plug-in windows (tabs included), the floating FX
    /// rack, the Step Sequencer window, Strum & Expression.
    var hasPopUpWindows: Bool {
        hasPluginWindows || floatingRackID != nil || floatingSequencerID != nil || expressionOpen
    }

    /// Shift-V: hides the pop-up windows, or brings them back. Never touches the docks or panels.
    func togglePopUpWindows() {
        switch PopUpWindows.press(hidden: popUpsHidden, anyOpen: hasPopUpWindows) {
        case .hide:
            NotificationCenter.default.post(name: PopUpWindows.hidden, object: nil)
            popUpsHidden = true
            flash("POP-UP WINDOWS HIDDEN · SHIFT-V BRINGS THEM BACK")
        case .show:
            popUpsHidden = false
        case .nothing:
            flash("NO POP-UP WINDOWS OPEN")
        }
    }
}
