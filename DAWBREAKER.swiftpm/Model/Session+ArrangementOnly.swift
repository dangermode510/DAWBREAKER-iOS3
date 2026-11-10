// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Session: Shift-V, nothing but the arrangement (Model/ArrangementOnly.swift)

extension Session {
    /// What shows over or beside the arrangement now. `settingsOpen`: the Settings window
    /// (its flag lives in the root view).
    func arrangementOnlyNow(settingsOpen: Bool = false) -> ArrangementOnlyView {
        var v = ArrangementOnlyView()
        v.editor = editorOpen
        v.plugins = pluginAreaOpen
        v.mixer = mixerPaneOpen
        v.fullScreenDock = fullScreenDock.flatMap { Dock.allCases.firstIndex(of: $0) }
        v.playSurface = playSurfaceOpen
        v.library = browserOpen
        v.inspector = inspectorOpen
        v.fader = faderDockOpen
        if let r = openRackChannelID, project.track(r) != nil {
            v.rack = r
            v.rackOpenedPlugins = rackOpenedPluginArea
        }
        v.sequencer = floatingSequencerID
        if hasPluginWindows {
            v.pluginWindows = !pluginWindowsTucked
            v.pluginTabs = pluginWindowsTucked && !pluginTabsHidden
            v.pluginFullScreen = pluginWindowFullScreen
        }
        v.exportMix = exportWindowOpen
        v.immersive = immersiveWindowOpen
        v.settings = settingsOpen
        v.transient = toolBubble != nil || expressionOpen
        return v
    }

    /// Shift-V cleared the screen and nothing has been opened since: only the arrangement shows.
    var arrangementOnlyShowing: Bool { arrangementOnlySaved != nil && !arrangementOnlyNow().anythingShowing }

    /// Shift-V. `closeSettings` shuts the Settings window (the root view's flag).
    func arrangementOnlyPress(settingsOpen: Bool = false, closeSettings: () -> Void = {}) {
        switch ArrangementOnly.press(now: arrangementOnlyNow(settingsOpen: settingsOpen), saved: arrangementOnlySaved) {
        case .clear(let save):
            arrangementOnlySaved = save
            if settingsOpen { closeSettings() }
            clearToArrangement()
            flash("ARRANGEMENT ONLY · SHIFT-V BRINGS THE WINDOWS BACK")
        case .restore(let v):
            arrangementOnlySaved = nil
            restoreFromArrangementOnly(v)
        case .nothing:
            // Windows tucked some other way (and their tabs hidden by an earlier Shift-V) come back.
            if hasPluginWindows && pluginWindowsTucked { showPluginWindows(); return }
            flash("ONLY THE ARRANGEMENT IS SHOWING")
        }
    }

    /// Everything over or beside the arrangement closes (the plug-in windows and the rack stay
    /// loaded: they are only hidden).
    func clearToArrangement() {
        NotificationCenter.default.post(name: ArrangementOnly.cleared, object: nil)
        toolBubble = nil
        if expressionOpen { cancelExpression() }
        maximizedDock = nil
        // Put away even with none showing, so another track focused meanwhile shows none either.
        pluginWindowFullScreen = false
        if !pluginWindowsTucked { pluginWindowsTucked = true }
        pluginTabsHidden = true
        openRackChannelID = nil
        rackOpenedPluginArea = false
        closeSequencerWindow()
        editorOpen = false
        pluginAreaOpen = false
        mixerPaneOpen = false
        playSurfaceOpen = false
        browserOpen = false
        inspectorOpen = false
        faderDockOpen = false
        exportWindowOpen = false
        immersiveWindowOpen = false
    }

    /// The second Shift-V: what the first one cleared comes back as it was.
    func restoreFromArrangementOnly(_ v: ArrangementOnlyView) {
        if v.library { browserOpen = true } else if v.inspector { inspectorOpen = true }
        if v.fader { faderDockOpen = true }
        if v.editor { editorOpen = true }
        if v.plugins { pluginAreaOpen = true }
        if v.mixer { mixerPaneOpen = true }
        if v.playSurface { playSurfaceOpen = true }
        if rackFloating {
            // A floating rack is its track's window: the focused track's comes back.
            if let f = windowTrackID { showTrackWindows(of: f) }
        } else if let r = v.rack, project.track(r) != nil {
            openRackChannelID = r
            rackOpenedPluginArea = v.rackOpenedPlugins
        }
        if let m = v.sequencer, project.track(m)?.sequencer != nil { trackWindows.sequencers.insert(m) }
        // The focused track's plug-in windows come back as they were left: as tabs if only tabs
        // showed, else on screen (another track focused meanwhile shows its own).
        if v.pluginTabs { pluginTabsHidden = false }
        else {
            showPluginWindows()
            if v.pluginWindows && hasPluginWindows { pluginWindowFullScreen = v.pluginFullScreen }
        }
        if v.exportMix { exportWindowOpen = true }
        if v.immersive { immersiveWindowOpen = true }
        // Last: opening a dock ends full screen, so the full-screen dock is set after them.
        if let i = v.fullScreenDock, Dock.allCases.indices.contains(i) { maximizedDock = Dock.allCases[i] }
    }
}
