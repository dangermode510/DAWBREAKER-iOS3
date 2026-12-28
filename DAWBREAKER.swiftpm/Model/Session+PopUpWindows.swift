// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Session: Shift-V hides and shows the pop-up windows (Model/PopUpWindows.swift)

extension Session {
    /// Any pop-up window open (shown or hidden): plug-in windows (tabs included), the floating FX
    /// rack, the Step Sequencer window, Strum & Expression, Quick Quantize, Strip Silence, Bounce In Place.
    var hasPopUpWindows: Bool {
        hasPluginWindows || floatingRackID != nil || floatingSequencerID != nil || expressionOpen || quickQuantizeOpen || stripSilenceOpen || bounceInPlaceOpen || modulationOpen
    }

    /// Shift-V: hides the pop-up windows, or brings them back. Docks, side panels and Play
    /// Surfaces retain their open state.
    func togglePopUpWindows() {
        switch PopUpWindows.press(hidden: popUpsHidden, anyOpen: hasPopUpWindows) {
        case .hide:
            hidePopUpWindows()
        case .show:
            showPopUpWindows()
        case .nothing:
            flash("NO POP-UP WINDOWS OPEN")
        }
    }

    /// The pop-up windows slide off to the screen's edges (still open, still floating windows):
    /// Shift-V, and the piano roll or audio editor opening (E) so it is in full view.
    func hidePopUpWindows() {
        guard hasPopUpWindows, !popUpsHidden else { return }
        NotificationCenter.default.post(name: PopUpWindows.hidden, object: nil)
        // Dismiss a full-screen plug-in cover too. Showing the pop-ups again returns the
        // plug-in to its saved floating frame, never to a modal that could hold the keyboard.
        pluginWindowFullScreen = false
        popUpsHidden = true
        flash("POP-UP WINDOWS HIDDEN · SHIFT-V BRINGS THEM BACK")
    }

    /// Shift-V the second time: the same pop-up windows come back.
    func showPopUpWindows() {
        popUpsHidden = false
    }
}
