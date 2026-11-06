// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AVFoundation
import Combine
import CoreGraphics
import Foundation
import UIKit

// MARK: - Session: rack edits, the floating FX rack, MIDI FX, the instrument and chain presets

extension Session {
    // MARK: Rack drawer

    func rackCount(_ channelID: UUID) -> Int { project.track(channelID)?.rack.loadedCount ?? 0 }

    /// RACK / EFX RACK / MIDI FX: the track's rack docks in the Plug-ins window at the bottom
    /// (Tyrone: no overlays). It sits in that window's place, sized and resized like any dock;
    /// a plug-in window opened from it goes in front, and closing that brings the rack back.
    func openRack(_ channelID: UUID, section: PluginKind = .audioEffect) {
        select(channelID)
        if refusePlugins(on: channelID) { return }          // a Folder Stack's main has no rack
        if rackFloating {
            // Its own floating window (UI/FloatingRackWindow.swift): the docks stay as they are.
            openRackChannelID = channelID
            rackSection = section
            rackBank = 0
            rackInFront = true
            pluginWindowFullScreen = false
            return
        }
        if openRackChannelID == nil { rackOpenedPluginArea = !pluginAreaOpen }
        pluginAreaOpen = true
        openRackChannelID = channelID
        rackSection = section
        rackBank = 0
        rackInFront = true
        pluginWindowFullScreen = false
    }

    func toggleRack(_ channelID: UUID, section: PluginKind) {
        if openRackChannelID == channelID && rackSection == section { closeRack() }
        else { openRack(channelID, section: section) }
    }

    func closeRack() {
        // Closing never unloads anything: the snapshot is untouched.
        if rackFloating {
            openRackChannelID = nil
            rackOpenedPluginArea = false
            return
        }
        if rackFullScreen { maximizedDock = nil }
        let hideDock = rackOpenedPluginArea && openPluginWindows.isEmpty
        openRackChannelID = nil
        rackOpenedPluginArea = false
        // Opened with the Plug-ins window closed: ✕ closes the window again instead of
        // leaving Quick Track there; opened over Quick Track, Quick Track comes back.
        if hideDock { pluginAreaOpen = false }
    }

    /// What the Plug-ins dock at the bottom shows.
    enum PluginDockContent: Equatable { case quickTrack, rack(UUID), window(UUID) }

    var pluginDockContent: PluginDockContent {
        if !rackFloating, let r = openRackChannelID, project.track(r) != nil, rackInFront || openPluginWindows.isEmpty { return .rack(r) }
        if let w = openPluginWindows.last { return .window(w) }
        return .quickTrack
    }

    /// The track whose rack is docked in the Plug-ins window right now (nil = not showing).
    var dockedRackID: UUID? {
        if case .rack(let id) = pluginDockContent { return id }
        return nil
    }

    var pluginDockShowsRack: Bool { dockedRackID != nil }

    // MARK: The floating FX rack (Tyrone, 2026-11-04)

    static let rackFloatingKey = "DAWBREAKER.RackFloating.v1"

    static let rackFrameKey = "DAWBREAKER.RackWindowFrame.v1"

    static func loadRackFrame() -> CGRect? {
        guard let s = UserDefaults.standard.string(forKey: rackFrameKey) else { return nil }
        let r = NSCoder.cgRect(for: s)
        return r.width > 0 && r.height > 0 ? r : nil
    }

    /// The track whose rack is in the floating window right now (nil = no window).
    var floatingRackID: UUID? {
        guard rackFloating, let r = openRackChannelID, project.track(r) != nil else { return nil }
        return r
    }

    /// Float ⇄ Dock, keeping the rack open on the same track and section.
    func setRackFloating(_ on: Bool) {
        guard on != rackFloating else { return }
        let open = openRackChannelID
        if on {
            // Out of the dock: a Plug-ins window the rack opened closes again, full screen ends.
            let hideDock = rackOpenedPluginArea && openPluginWindows.isEmpty
            if rackFullScreen { maximizedDock = nil }
            rackFloating = true
            rackOpenedPluginArea = false
            if open != nil && hideDock { pluginAreaOpen = false }
        } else {
            rackFloating = false
            if let open {
                rackOpenedPluginArea = !pluginAreaOpen
                pluginAreaOpen = true
                openRackChannelID = open
                rackInFront = true
            }
        }
    }

    /// ≡ on the rack's dock bar: the Plug-ins dock (holding the rack) fills the screen; tap
    /// again to put every window back as it was.
    var rackFullScreen: Bool { pluginDockShowsRack && fullScreenDock == .plugins }

    func toggleRackFullScreen() {
        if rackFullScreen { maximizedDock = nil; return }
        guard pluginDockShowsRack else { return }
        maximizedDock = .plugins
    }

    // MARK: Audio FX slots

    @discardableResult
    func loadEffect(_ source: PluginSource, channelID: UUID, into index: Int?) -> Rack.RackError? {
        if refusePlugins(on: channelID) { return nil }     // a Folder Stack's main
        var error: Rack.RackError?
        var added: UUID?
        edit("Load \(source.displayName)") { p in
            p.update(channelID) { t in
                do {
                    if let index { added = try t.rack.load(source, into: index).instanceID }
                    else { added = try t.rack.add(source).instanceID }
                } catch let e as Rack.RackError { error = e } catch {}
            }
        }
        // A built-in plug-in whose face lives in its own window (PRISM EQ) opens straight away,
        // as a newly inserted plug-in does in Logic; Console E and Red Clip show in the bay.
        if error == nil, let added, Session.opensWindowOnLoad(source) { openPluginWindow(added) }
        return error
    }

    /// Stock audio effects drawn in a plug-in window rather than in the rack bay.
    static func opensWindowOnLoad(_ source: PluginSource) -> Bool {
        guard let id = source.internalTypeID, let d = StockCatalog.descriptor(for: id), d.kind == .audioEffect else { return false }
        return id != RedClipStock.descriptor.typeID && id != ConsoleEStock.descriptor.typeID
    }

    @discardableResult
    func loadEffect(typeID: String, channelID: UUID, into index: Int?) -> Rack.RackError? {
        loadEffect(.internalModule(typeID: typeID), channelID: channelID, into: index)
    }

    /// Adds `source` to the selected track in the section that fits its kind (browser taps).
    @discardableResult
    func addToSelectedTrack(_ source: PluginSource, kind: PluginKind) -> String {
        guard let id = selectedChannelID ?? project.tracks.first?.id, let t = project.track(id) else { return "No track selected" }
        guard t.canHostPlugins else { return "Select a track which can host plug-ins." }
        switch kind {
        case .instrument:
            guard t.supportsInstrument else { return "\(t.name) cannot hold an instrument" }
            setInstrument(source, channelID: id)
            return "\(source.displayName) → \(t.name) INSTRUMENT"
        case .midiEffect:
            guard t.supportsInstrument else { return "\(t.name) cannot hold MIDI FX" }
            if loadMidiEffect(source, channelID: id, into: nil) == .full { return "\(t.name) MIDI FX is full (8/8)" }
            return "\(source.displayName) → \(t.name) MIDI FX"
        case .audioEffect:
            let quick = Rack.zone(for: source) == .quick
            if loadEffect(source, channelID: id, into: nil) == .full { return quick ? "\(t.name) QUICK TRACK AUDIO FX is full (8/8)" : "\(t.name) EFX RACK is full (8/8)" }
            return "\(source.displayName) → \(t.name) " + (quick ? "AUDIO FX" : "EFX RACK")
        }
    }

    func removeEffect(channelID: UUID, at index: Int) {
        edit("Remove effect") { p in p.update(channelID) { try? $0.rack.remove(at: index) } }
    }

    func moveEffect(channelID: UUID, from: Int, to: Int) {
        edit("Reorder rack") { p in p.update(channelID) { try? $0.rack.move(from: from, to: to) } }
    }

    func setBypass(channelID: UUID, at index: Int, _ bypassed: Bool) {
        edit(bypassed ? "Bypass" : "Enable") { p in p.update(channelID) { try? $0.rack.setBypassed(bypassed, at: index) } }
        let name = project.track(channelID).flatMap { $0.rack.slots.indices.contains(index) ? $0.rack.slots[index]?.displayName : nil }
        showReadout(channelID, (name ?? "Slot \(index + 1)") + " · Bypass", bypassed ? "ON" : "OFF")
    }

    func setChainBypass(channelID: UUID, _ bypassed: Bool) {
        edit(bypassed ? "Bypass rack" : "Enable rack") { p in p.update(channelID) { $0.rack.chainBypassed = bypassed } }
        showReadout(channelID, "Rack Bypass", bypassed ? "ON" : "OFF")
    }

    func clearRack(channelID: UUID) {
        edit("Clear rack") { p in p.update(channelID) { t in for i in Rack.efxRange { t.rack.slots[i] = nil } } }   // the Efx Rack only
    }

    func saveChain(channelID: UUID, name: String) {
        guard let t = project.track(channelID) else { return }
        let preset = ChainPreset(name: name, rack: t.rack)
        do {
            try store.saveChain(preset)
            edit("Name chain") { p in p.update(channelID) { $0.rack.chainPresetName = name } }
        } catch {
            lastSaveError = error.localizedDescription
        }
    }

    /// Recall with fresh instance IDs: the other track keeps its own modules.
    func recallChain(_ chain: ChainPreset, channelID: UUID) {
        edit("Recall chain \(chain.name)") { p in p.update(channelID) { t in
            var r = chain.makeRack()
            for i in Rack.quickRange where t.rack.slots.indices.contains(i) { r.slots[i] = t.rack.slots[i] }   // Quick Track FX stay
            t.rack = r
        } }
    }

    // MARK: MIDI FX (green slots) and the instrument

    @discardableResult
    func loadMidiEffect(_ source: PluginSource, channelID: UUID, into index: Int?) -> Rack.RackError? {
        if refusePlugins(on: channelID) { return nil }     // a Folder Stack's main
        var error: Rack.RackError?
        edit("Load MIDI FX \(source.displayName)") { p in
            p.update(channelID) { t in
                do {
                    if let index { try t.midiRack.load(source, into: index) }
                    else { try t.midiRack.add(source) }
                } catch let e as Rack.RackError { error = e } catch {}
            }
        }
        // The Step Sequencer opens on its track as soon as it is put in front of the instrument.
        if error == nil, source.internalTypeID == StepSequencerModule.typeID { openStepSequencer(channelID) }
        return error
    }

    func removeMidiEffect(channelID: UUID, at index: Int) {
        edit("Remove MIDI FX") { p in p.update(channelID) { try? $0.midiRack.remove(at: index) } }
    }

    func moveMidiEffect(channelID: UUID, from: Int, to: Int) {
        edit("Reorder MIDI FX") { p in p.update(channelID) { try? $0.midiRack.move(from: from, to: to) } }
    }

    func setMidiBypass(channelID: UUID, at index: Int, _ bypassed: Bool) {
        edit(bypassed ? "Bypass MIDI FX" : "Enable MIDI FX") { p in p.update(channelID) { $0.midiRack.slots[index]?.bypassed = bypassed } }
    }

    /// Built-in instruments are `.internalModule(typeID)`; AUv3 instruments are `.auv3`.
    func setInstrument(_ source: PluginSource?, channelID: UUID) {
        // STEP SEQUENCER picked from an instrument list: it is a MIDI FX in front of the instrument,
        // so it goes in the green slots and BreakBoss plays it when the track has no instrument yet.
        if source?.internalTypeID == StepSequencerModule.typeID { placeStepSequencer(channelID: channelID); return }
        edit(source == nil ? "Remove instrument" : "Load \(source!.displayName)") { p in
            p.update(channelID) { t in
                guard t.supportsInstrument else { return }
                if let source { t.instrument = InstrumentSlot(source: source) } else { t.instrument = nil }
            }
        }
        // Loading BreakBoss opens its own sequencer (Face 2) on its track. Only the clip plays it
        // (Tyrone, Nov 6): its own pattern doesn't also run with the song, and Face 2's edits write the clip.
        if source?.internalTypeID == BreakBossStock.descriptor.typeID, project.track(channelID)?.instrument != nil {
            handBreakBossToClip(channelID, quiet: true)
            openBreakBossSequencer(channelID)
        }
    }

    /// The Step Sequencer on a track: its MIDI FX (once) and, on an empty instrument slot, BreakBoss.
    func placeStepSequencer(channelID: UUID) {
        guard let t = project.track(channelID), t.supportsInstrument else { flash("THE STEP SEQUENCER GOES ON SOFTWARE INSTRUMENT TRACKS"); return }
        if t.instrument == nil { setInstrument(.internalModule(typeID: BreakBossStock.descriptor.typeID), channelID: channelID) }
        if project.track(channelID)?.midiRack.loaded.contains(where: { $0.source.internalTypeID == StepSequencerModule.typeID }) == true {
            openStepSequencer(channelID)
        } else if loadMidiEffect(.internalModule(typeID: StepSequencerModule.typeID), channelID: channelID, into: nil) == .full {
            flash("MIDI FX IS FULL (8/8)"); openStepSequencer(channelID)
        }
    }
}
