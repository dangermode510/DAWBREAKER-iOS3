// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import CoreGraphics
import Foundation

// MARK: - Session: every track keeps its own windows (Model/TrackWindows.swift)
//
// Plug-in windows, the floating FX rack and the Step Sequencer window belong to their track.
// Focusing a track (`select`) shows that track's windows where they were last left and puts the
// others away; they are only hidden (nothing unloads) and come back when their track is focused
// again. Opening a plug-in on another track's strip focuses that track first. The open windows
// and their places are saved with the song, never as undo steps.

extension Session {
    // MARK: Saved with the song

    /// Every open window on every track, back to front (the focused track's show).
    var openPluginWindows: [UUID] {
        get { trackWindows.plugins }
        set { trackWindows.plugins = newValue }
    }

    /// Plug-in windows moved or resized by hand, every track's (the rest sit in the grid).
    var pluginWindowFrames: [UUID: CGRect] {
        get { trackWindows.pluginFrames }
        set { trackWindows.pluginFrames = newValue }
    }

    /// A window opened, closed, moved or put away: the song keeps it (no undo step), autosaved.
    func trackWindowsChanged() {
        changeViewState(\.windows, trackWindows)
        watchExternalPluginWindows()
        followSequencerWindow()            // its lanes switch to Pattern Mode while it shows (Model/PlaybackModes.swift)
    }

    /// A project opened, recovered or started: its own windows, each where it was left. Nothing
    /// shows until a track is focused (`select`).
    func takeTrackWindows(of p: Project) {
        pluginWindowFullScreen = false
        pluginWindowsTucked = false
        pluginWindowsHiddenByQuickTrack = false
        pluginWindowOpenOrder = [:]
        openRackChannelID = nil
        windowTrackID = nil
        trackWindows = p.windows.pruned(pluginExists: { pluginPlace($0) != nil }, trackExists: { p.track($0) != nil })
        for (i, id) in trackWindows.plugins.enumerated() { pluginWindowOpenOrder[id] = i + 1 }
        pluginWindowOpenCounter = trackWindows.plugins.count
    }

    // MARK: The focused track's windows

    /// The plug-in windows that show: the focused track's, back to front. Only the focused
    /// track's slots are searched (read on every redraw of the windows).
    var shownPluginWindows: [UUID] {
        guard let f = windowTrackID, let t = project.track(f) else { return [] }
        return trackWindows.shownPlugins(focus: f) { id in
            t.instrument?.instanceID == id || t.midiRack.slot(withInstance: id) != nil || t.rack.slot(withInstance: id) != nil ? f : nil
        }
    }

    /// BreaKing's window is the front pop-up window (shown, not tucked or hidden by Shift-V, and
    /// no rack / sequencer window pressed in front of it): its pads own Z X C V,
    /// A S D F, Q W E R and play into the focused track (Stock/BreaKingPadKeys.swift).
    var breaKingPadsOwnKeys: Bool {
        guard pluginWindowsInFront, let front = shownPluginWindows.last else { return false }
        return stockDescriptor(for: front)?.typeID == BreaKingStock.typeID
    }

    /// The focus moved to `channelID` (already the selected track): its windows show, the
    /// previous track's go away. A floating FX rack is per track; a rack docked in the Plug-ins
    /// window is a dock, so it shows the focused track's rack.
    func showTrackWindows(of channelID: UUID) {
        if pluginWindowFullScreen && shownPluginWindows.isEmpty { pluginWindowFullScreen = false }
        if rackFloating {
            let rack = trackWindows.shownRack(focus: channelID)
            if openRackChannelID != rack { openRackChannelID = rack }
        } else if openRackChannelID != nil, openRackChannelID != channelID, project.track(channelID) != nil {
            openRackChannelID = channelID
        }
    }

    /// Clips or tracks picked together across tracks: the selection comes first, so every pop-up
    /// window (plug-ins, the floating FX rack, the Step Sequencer) is put away. Only hidden:
    /// they stay open on their tracks and come back when one track is focused again.
    func putTrackWindowsAway() {
        if windowTrackID != nil { windowTrackID = nil }
        if rackFloating, openRackChannelID != nil { openRackChannelID = nil }
    }

    /// Opening a plug-in that sits on another track (a mixer strip's slot): that track takes
    /// the focus first, so its window opens among its own.
    func focusOwner(ofPlugin instanceID: UUID) {
        guard let owner = pluginPlace(instanceID)?.channelID, owner != windowTrackID else { return }
        focusForWindow(owner)
    }

    /// A window opened on `id` by hand: that track takes the focus and its windows show, even
    /// while several tracks are picked (a window asked for is never put away).
    func focusForWindow(_ id: UUID) {
        select(id)
        if windowTrackID != id { windowTrackID = id; showTrackWindows(of: id) }
    }

    // MARK: The floating FX rack, per track

    /// The racks of `ids` close (tracks deleted, strips reset): they never come back on focus.
    func forgetRacks(_ ids: Set<UUID>) {
        trackWindows.racks.subtract(ids)
        if let r = openRackChannelID, ids.contains(r) { openRackChannelID = nil }
    }

    /// Where `channelID`'s floating rack sits (nil = never placed: where the last rack was left).
    func rackWindowFrame(_ channelID: UUID) -> CGRect? { trackWindows.rackFrames[channelID] ?? rackDefaultFrame }

    /// `channelID`'s rack moved or resized; the next rack never placed opens there too.
    func setRackWindowFrame(_ channelID: UUID, _ frame: CGRect) {
        trackWindows.rackFrames[channelID] = frame
        rackDefaultFrame = frame
    }

    // MARK: The Step Sequencer window, per sequencer

    /// Where `mainID`'s Step Sequencer window sits (nil = never placed: where the last one was left).
    func sequencerWindowFrame(_ mainID: UUID) -> CGRect? { trackWindows.sequencerFrames[mainID] ?? sequencerDefaultFrame }

    /// `mainID`'s window moved or resized; the next one never placed opens there too.
    func setSequencerWindowFrame(_ mainID: UUID, _ frame: CGRect) {
        trackWindows.sequencerFrames[mainID] = frame
        sequencerDefaultFrame = frame
    }
}
