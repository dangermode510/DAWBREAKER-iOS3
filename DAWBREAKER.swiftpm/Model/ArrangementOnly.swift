// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Shift-V: nothing but the arrangement (2026-11-09)
//
// Shift-V clears the screen down to the arrangement: the floating FX rack is hidden, plug-in
// windows slide away (no edge tabs left either), the Step Sequencer window, the Editor, Plug-ins
// and Mixer docks, Play Surfaces, Library / Inspector / Fader panels, Export Mix and the
// Immersive panner close, and Settings, an open menu, the tool pie and Strum & Expression go
// too. Shift-V again brings back exactly what it cleared (the transient ones, Settings, menus,
// the pie and Strum & Expression, stay closed). Opening anything in between and pressing Shift-V
// clears that instead. With only the arrangement on screen and nothing cleared to bring back,
// Shift-V still shows tucked plug-in windows again. Pure (no Session) so
// tools/windowisolation/check.sh runs it on Linux; Model/Session+ArrangementOnly.swift applies it.

/// What shows over or beside the arrangement.
struct ArrangementOnlyView: Equatable {
    var editor = false
    var plugins = false
    var mixer = false
    /// The full-screen dock, as an index into Session.Dock.allCases.
    var fullScreenDock: Int? = nil
    var playSurface = false
    var library = false
    var inspector = false
    var fader = false
    /// The track whose FX rack is open (floating or docked) and whether opening it opened the
    /// Plug-ins dock.
    var rack: UUID? = nil
    var rackOpenedPlugins = false
    /// The sequencer stack whose Step Sequencer window is open.
    var sequencer: UUID? = nil
    /// Plug-in windows on screen (not tucked), and ⤢ full screen.
    var pluginWindows = false
    /// Plug-in windows tucked with their edge tabs showing.
    var pluginTabs = false
    var pluginFullScreen = false
    var exportMix = false
    var immersive = false
    /// Not brought back by a second Shift-V: they close for good.
    var settings = false
    var transient = false

    /// Nothing but the arrangement.
    static let arrangement = ArrangementOnlyView()

    /// Anything at all over or beside the arrangement.
    var anythingShowing: Bool { self != .arrangement }

    /// The part a second Shift-V brings back.
    var restorable: ArrangementOnlyView {
        var r = self
        r.settings = false
        r.transient = false
        return r
    }

    var anythingRestorable: Bool { restorable != .arrangement }
}

enum ArrangementOnly {
    /// Posted when Shift-V clears the screen: open DAW menus close (UI/DAWMenu.swift).
    static let cleared = Notification.Name("DAWBREAKER.ArrangementOnly.cleared")

    enum Step: Equatable {
        /// Close everything; remember `save` for the next press.
        case clear(save: ArrangementOnlyView)
        /// Bring these back.
        case restore(ArrangementOnlyView)
        /// Only the arrangement was showing and nothing to bring back.
        case nothing
    }

    /// One press of Shift-V with `now` on screen and `saved` cleared by the last press.
    static func press(now: ArrangementOnlyView, saved: ArrangementOnlyView?) -> Step {
        if now.anythingShowing { return .clear(save: now.restorable) }
        if let saved, saved.anythingRestorable { return .restore(saved) }
        return .nothing
    }
}
