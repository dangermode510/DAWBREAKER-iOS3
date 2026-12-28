// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Shift-V: hide and show the pop-up windows
//
// Shift-V is a quick way to see what is under the pop-up windows: it hides every pop-up window
// (plug-in and instrument windows or their edge tabs, the floating FX rack, the Step Sequencer
// window, Strum & Expression) with their closing animation, and Shift-V again brings them back
// without closing them. A full-screen plug-in returns to its floating window. Nothing else
// changes: the Editor (piano roll / audio editor), the Mixer,
// the Plug-ins dock, Library, Inspector, Fader, Play Surfaces and Settings stay as they are.
// Hidden windows stay open and loaded (Strum & Expression keeps its changes); opening a pop-up
// window while they are hidden brings them all back. Opening the piano roll or audio editor (E)
// hides them the same way, so the editor is in full view; Shift-V brings them back over it as
// ordinary floating windows (moved and resized as usual). Pure (no Session) so
// tools/windowisolation/check.sh runs it on Linux; Model/Session+PopUpWindows.swift applies it.

enum PopUpWindows {
    /// Posted when Shift-V hides the pop-up windows: an open DAW menu closes (UI/DAWMenu.swift).
    static let hidden = Notification.Name("DAWBREAKER.PopUpWindows.hidden")

    enum Step: Equatable { case hide, show, nothing }

    /// One press of Shift-V: `hidden` (the pop-up windows are hidden now), `anyOpen` (any
    /// pop-up window is open, hidden or not).
    static func press(hidden: Bool, anyOpen: Bool) -> Step {
        if hidden { return .show }
        return anyOpen ? .hide : .nothing
    }
}
