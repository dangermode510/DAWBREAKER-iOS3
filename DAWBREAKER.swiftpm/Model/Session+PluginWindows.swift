// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AVFoundation
import Combine
import CoreGraphics
import Foundation
import UIKit

// MARK: - Session: plug-in windows (floating, tiling, tucked to the sides)
//
// Every plug-in (MIDI FX, instrument, Audio FX, AUv3 or built in) opens in its own floating
// window over the workspace, the same kind of window as the Efx Rack and the Step Sequencer
// windows (UI/FloatingPluginWindows.swift). Opening one never changes the docks: Quick Track (B)
// stays where it is, so tapping a MIDI FX card and then an Audio FX card opens two windows side
// by side. Windows not moved by hand share a grid (Model/PluginWindowLayout.swift); a window
// dragged or resized keeps its own frame until ▦ (Tile) puts every window back in the grid.
//
// Tucked: HIDE (⇤⇥ on any window's bar) slides every window to a tab on the screen's
// edge (MIDI FX and instruments left, Audio FX right) so the arrangement shows; a tab
// (or Shift-V) brings them back where they were. A tucked
// window draws only its tab: its face is not drawn and costs nothing while it is away.
//
// Every window belongs to its plug-in's track: only the focused track's windows show, and
// everything here (the grid, tuck, Tile, Close Window, full screen) works on those
// (Model/Session+TrackWindows.swift).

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

    /// Opens a plug-in's own window as a floating window (or brings it to the front). Its track
    /// takes the focus, so it opens among that track's windows. Tucked windows come back with
    /// it, so the new one never opens alone among hidden ones.
    func openPluginWindow(_ instanceID: UUID) {
        popUpsHidden = false                 // hidden pop-up windows (Shift-V) come back with it
        focusOwner(ofPlugin: instanceID)
        // Explicit open overrides B, even with the dock closed.
        if pluginWindowsHiddenByQuickTrack { pluginWindowsHiddenByQuickTrack = false }
        // The window shows the running instance: if its track's plug-ins were left unloaded
        // (Only Load Plug-ins Needed for Playback, or a frozen track), load them now, or a
        // built-in like PRISM EQ would open on "NOT LOADED". MIDI FX, instrument or Audio FX alike.
        if let owner = pluginPlace(instanceID)?.channelID, engine.deferredPluginTracks.contains(owner) {
            engine.deferredPluginTracks.remove(owner)
            engine.apply(project)
            structureVersion += 1
        }
        if openPluginWindows.last != instanceID {
            openPluginWindows.removeAll { $0 == instanceID }
            openPluginWindows.append(instanceID)
        }
        if pluginWindowOpenOrder[instanceID] == nil {
            // A new PITCHLINE window always starts on the real-time effect controls.
            if isPitchLine(instanceID) { tuneNotesPages.remove(instanceID) }
            notePluginOpened(instanceID)        // Compare with Opened starts from here
            pluginWindowOpenCounter += 1
            pluginWindowOpenOrder[instanceID] = pluginWindowOpenCounter
        }
        if pluginWindowsTucked { pluginWindowsTucked = false }
        raiseFloatingWindow(.plugins)
    }

    /// The entire plug-in layer is temporarily hidden, including its edge tabs.
    /// B and Shift-V are independent reasons; neither erases the saved open windows.
    var pluginPopUpsHidden: Bool { pluginWindowsHiddenByQuickTrack || popUpsHidden }

    /// The plug-in's window is on screen: open among the focused track's windows, not tucked to
    /// an edge tab and not temporarily hidden (B or Shift-V).
    func pluginWindowShowing(_ instanceID: UUID) -> Bool {
        !pluginWindowsTucked && !pluginPopUpsHidden && shownPluginWindows.contains(instanceID)
    }

    /// A tap on a Quick Track card: the first opens the plug-in's window, a tap while it shows
    /// closes it. A window that is open but away (tucked, hidden, or on another track) opens.
    func togglePluginWindow(_ instanceID: UUID) {
        if pluginWindowShowing(instanceID) {
            closePluginWindow(instanceID)
        } else {
            openPluginWindow(instanceID)
        }
    }

    func closePluginWindow(_ instanceID: UUID) {
        if pluginWindowFullScreen && fullScreenPluginWindow == instanceID { pluginWindowFullScreen = false }
        openPluginWindows.removeAll { $0 == instanceID }
        pluginWindowFrames[instanceID] = nil
        pluginWindowOpenOrder[instanceID] = nil
        forgetPluginOpened(instanceID)
        if shownPluginWindows.isEmpty { pluginWindowFullScreen = false; pluginWindowsTucked = false }
    }

    /// Close Window with plug-in windows open: every window of the focused track closes (other
    /// tracks keep theirs). Nothing is unloaded.
    func closeAllPluginWindows() {
        let shown = Set(shownPluginWindows)
        openPluginWindows.removeAll { shown.contains($0) }
        for id in shown {
            pluginWindowFrames[id] = nil
            pluginWindowOpenOrder[id] = nil
            forgetPluginOpened(id)
        }
        pluginWindowFullScreen = false
        pluginWindowsTucked = false
    }

    /// A tap on a window: it draws in front of the others.
    func bringPluginWindowToFront(_ instanceID: UUID) {
        guard openPluginWindows.last != instanceID, openPluginWindows.contains(instanceID) else { return }
        openPluginWindows.removeAll { $0 == instanceID }
        openPluginWindows.append(instanceID)
    }

    /// The focused track has a plug-in window open (a removed plug-in's window goes).
    var hasPluginWindows: Bool { !shownPluginWindows.isEmpty }

    /// MIDI FX, instrument or Audio FX (nil = no channel holds it any more).
    func pluginWindowKind(_ instanceID: UUID) -> PluginWindowKind? {
        guard let p = pluginPlace(instanceID) else { return nil }
        switch p.place {
        case .midiFX: return .midiFX
        case .instrument: return .instrument
        case .audioFX: return .audioFX
        }
    }

    /// The grid's order of the windows that show (MIDI FX, instruments, Audio FX; chain order
    /// within each). Windows put away with their track take no cell.
    func pluginWindowOrder() -> [UUID] {
        var channelIndex: [UUID: Int] = [:]
        for (i, c) in project.allChannels.enumerated() { channelIndex[c.id] = i }
        let keys: [PluginWindowKey] = shownPluginWindows.compactMap { id in
            guard let p = pluginPlace(id) else { return nil }
            let kind: PluginWindowKind, slot: Int
            switch p.place {
            case .midiFX(let i): kind = .midiFX; slot = i
            case .instrument: kind = .instrument; slot = 0
            case .audioFX(let i): kind = .audioFX; slot = i
            }
            return PluginWindowKey(id: id, kind: kind, channelOrder: channelIndex[p.channelID] ?? Int.max,
                                   slot: slot, openOrder: pluginWindowOpenOrder[id] ?? 0)
        }
        return PluginWindowLayout.ordered(keys)
    }

    /// Where every open window sits in a workspace of `bounds`.
    func pluginWindowLayout(in bounds: CGSize) -> (order: [UUID], frames: [UUID: CGRect]) {
        let order = pluginWindowOrder()
        var plates: [UUID: WindowPlate] = [:]
        for id in order { if let p = pluginPlate(id) { plates[id] = p } }
        return (order, PluginWindowLayout.frames(order: order, placed: pluginWindowFrames, in: bounds,
                                                 room: floatingRoom(in: bounds), plates: plates))
    }

    /// The faceplate a plug-in's face is drawn on (vintage EQs and compressors, CONSOLE E, and the
    /// drawn faces, which open at 5 : 3 and then take any shape): its window opens at the plate's
    /// shape. nil for the rest.
    func pluginPlate(_ instanceID: UUID) -> WindowPlate? {
        if let d = stockDescriptor(for: instanceID) {
            return PluginFaceDesigns.has(d) ? PluginFaceDesigns.plate : d.plate
        }
        for c in project.allChannels {
            if let d = c.midiRack.slot(withInstance: instanceID)?.slot.midiDescriptor {
                return PluginFaceDesigns.has(d) ? PluginFaceDesigns.plate : nil
            }
        }
        return nil
    }

    /// A window moved or resized by hand keeps that frame (until ▦ Tile). A printed-plate window
    /// keeps the plate's shape whatever nudged it (dock clearance, Quick Track).
    func setPluginWindowFrame(_ instanceID: UUID, _ frame: CGRect) {
        if let p = pluginPlate(instanceID), !p.anyShape {
            let w = min(frame.width, (frame.height - PluginWindowLayout.titleHeight) * p.aspect)
            let s = PluginWindowLayout.plateSize(width: w, p, room: CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude))
            pluginWindowFrames[instanceID] = CGRect(origin: frame.origin, size: s)
        } else {
            pluginWindowFrames[instanceID] = frame
        }
    }

    /// ▦: every window of the focused track back in the grid (and back on screen if tucked).
    func tilePluginWindows() {
        for id in shownPluginWindows { pluginWindowFrames[id] = nil }
        pluginWindowsTucked = false
    }

    /// ⇤⇥ (HIDE): every window to its edge (MIDI FX left, Audio FX right).
    func tuckPluginWindows() {
        guard hasPluginWindows, !pluginWindowsTucked else { return }
        pluginWindowFullScreen = false
        pluginWindowsTucked = true
    }

    /// A tab / Shift-V / opening a plug-in: the windows come back exactly where they were.
    func showPluginWindows() {
        guard pluginWindowsTucked else { return }
        pluginWindowsTucked = false
    }

    /// ⤢ on a window: that plug-in fills the screen; ⤡ puts it back in its window.
    func togglePluginWindowFullScreen(_ instanceID: UUID? = nil) {
        guard hasPluginWindows else { pluginWindowFullScreen = false; return }
        if let instanceID, !pluginWindowFullScreen { bringPluginWindowToFront(instanceID) }
        pluginWindowFullScreen.toggle()
    }

    /// The plug-in the full-screen copy shows (the front window).
    var fullScreenPluginWindow: UUID? { shownPluginWindows.last }

    /// On / off (the power key on a plug-in window's bar): nil when no channel holds it.
    func pluginIsOn(_ instanceID: UUID) -> Bool? {
        guard let p = pluginPlace(instanceID), let t = project.track(p.channelID) else { return nil }
        switch p.place {
        case .instrument: return t.instrument.map { !$0.bypassed }
        case .midiFX(let i): return t.midiRack.slots.indices.contains(i) ? t.midiRack.slots[i].map { !$0.bypassed } : nil
        case .audioFX(let i): return t.rack.slots.indices.contains(i) ? t.rack.slots[i].map { !$0.bypassed } : nil
        }
    }

    /// The power key: turns the plug-in off (kept loaded, out of the sound) or back on. One undo step.
    func togglePluginOn(_ instanceID: UUID) {
        guard let p = pluginPlace(instanceID), let on = pluginIsOn(instanceID) else { return }
        switch p.place {
        case .instrument: setInstrumentBypass(channelID: p.channelID, on)
        case .midiFX(let i): setMidiBypass(channelID: p.channelID, at: i, on)
        case .audioFX(let i): setBypass(channelID: p.channelID, at: i, on)
        }
    }

    /// "PRISM EQ · VOCALS": which plug-in, on which channel.
    func pluginWindowTitle(_ instanceID: UUID) -> String {
        for c in project.allChannels {
            if let s = c.rack.slot(withInstance: instanceID)?.slot { return "\(s.displayName.uppercased()) · \(c.name.uppercased())" }
            if let m = c.midiRack.slot(withInstance: instanceID)?.slot { return "\(m.displayName.uppercased()) · \(c.name.uppercased())" }
            if let i = c.instrument, i.instanceID == instanceID { return "\(i.displayName.uppercased()) · \(c.name.uppercased())" }
        }
        return "PLUG-IN"
    }
}
