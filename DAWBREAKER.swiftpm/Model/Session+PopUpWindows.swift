// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Session: Shift-V hides and shows the pop-up windows (Model/PopUpWindows.swift)

extension Session {
    /// Any pop-up window open (shown or hidden): plug-in windows (tabs included), the floating FX
    /// rack, the Step Sequencer window, Strum & Expression, Quick Quantize, LOCKSMITH, Strip Silence, Bounce In Place.
    var hasPopUpWindows: Bool {
        hasPluginWindows || floatingRackID != nil || floatingSequencerID != nil || expressionOpen || quickQuantizeOpen || chordGeneratorOpen || stripSilenceOpen || bounceInPlaceOpen
    }

    /// Shift-V: hides the pop-up windows, or brings them back. Of the docks only Quick Track goes
    /// with them; the Editor, Mixer, Library, Inspector and Play Surface are never touched.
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
        popUpsHidden = true
        // Quick Track goes with them (slides down; the other docks take its room). A docked
        // FX rack is a dock of its own choosing and stays.
        if pluginAreaOpen && pluginDockContent == .quickTrack {
            pluginAreaOpen = false
            quickTrackHiddenWithPopUps = true
        }
        flash("POP-UP WINDOWS HIDDEN · SHIFT-V BRINGS THEM BACK")
    }

    /// Shift-V the second time: the pop-ups come back, and Quick Track if hiding them closed it.
    func showPopUpWindows() {
        let reopenQuickTrack = quickTrackHiddenWithPopUps
        popUpsHidden = false
        if reopenQuickTrack && !pluginAreaOpen { pluginAreaOpen = true }
    }
}
