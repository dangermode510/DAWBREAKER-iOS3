// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AVFoundation
import Combine
import CoreGraphics
import Foundation
import UIKit

// MARK: - Session: plug-in windows

extension Session {
    // MARK: Plug-in windows

    /// The stock descriptor behind a slot or instrument instance, if it is a built-in.
    func stockDescriptor(for instanceID: UUID) -> StockDescriptor? {
        for c in project.allChannels {
            if let found = c.rack.slot(withInstance: instanceID) { return found.slot.stockDescriptor }
            if let inst = c.instrument, inst.instanceID == instanceID, let t = inst.source.internalTypeID { return StockCatalog.descriptor(for: t) }
        }
        return nil
    }

    /// Opens a plug-in's own window in the Plug-ins dock (like Logic for iPad: the plug-in
    /// takes over that pane, the other docks make room, the Play Surface stays at the bottom).
    func openPluginWindow(_ instanceID: UUID) {
        // The window shows the running instance: if its track's plug-ins were left unloaded
        // (Only Load Plug-ins Needed for Playback, or a frozen track), load them now, or a
        // built-in like PRISM EQ would open on "NOT LOADED".
        if let owner = project.allChannels.first(where: { c in
            c.rack.slot(withInstance: instanceID) != nil || c.instrument?.instanceID == instanceID
        })?.id, engine.deferredPluginTracks.contains(owner) {
            engine.deferredPluginTracks.remove(owner)
            engine.apply(project)
            structureVersion += 1
        }
        // A window taking over the Plug-ins dock (from Quick Track or the docked rack) fits the
        // room it has there instead of crushing the Tracks area (Session.pluginWindowFitHeight).
        if case .window = pluginDockContent {} else { pluginWindowFits = true }
        openPluginWindows.removeAll { $0 == instanceID }
        openPluginWindows.append(instanceID)
        pluginAreaOpen = true
        rackInFront = false
        // The docked rack's full screen belongs to the rack; a plug-in window has its own ⤢.
        // Any other dock filling the screen (the mixer, the editor) would hide the window it
        // was asked to open, so the layout comes back, as Logic does for a new window.
        if maximizedDock != nil { maximizedDock = nil }
    }

    func closePluginWindow(_ instanceID: UUID) {
        openPluginWindows.removeAll { $0 == instanceID }
        if openPluginWindows.isEmpty { pluginWindowFullScreen = false }
        // A plug-in window opened from the docked rack: closing it goes back to the rack.
        if openRackChannelID != nil { rackInFront = true }
    }

    /// ‹ on a plug-in window's bar: back to what the Plug-ins dock showed before it (Quick
    /// Track's Track · Sends · Output, or the docked Efx Rack). The plug-ins stay loaded and
    /// playing; tap a card to open one again.
    func backFromPluginWindows() {
        openPluginWindows.removeAll()
        pluginWindowFullScreen = false
        if openRackChannelID != nil && !rackFloating { rackInFront = true }
    }

    /// Where ‹ goes back to.
    var pluginWindowBackTitle: String { openRackChannelID != nil && !rackFloating ? "Efx Rack" : "Quick Track" }

    func hideAllPluginWindows() { openPluginWindows.removeAll(); pluginWindowFullScreen = false }

    func togglePluginWindowFullScreen() {
        guard !openPluginWindows.isEmpty else { pluginWindowFullScreen = false; return }
        pluginWindowFullScreen.toggle()
    }
}
