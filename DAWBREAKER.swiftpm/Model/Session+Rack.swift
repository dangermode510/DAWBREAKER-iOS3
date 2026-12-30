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

    /// RACK / EFX RACK / FX: the track's FX rack docks in the Plug-ins window at the bottom
    /// (no overlays). It sits in that window's place, sized and resized like any dock;
    /// a plug-in window opened from it floats over the workspace (Session+PluginWindows).
    /// The FX rack is for Audio FX only (2026-11-06): MIDI FX and the instrument are
    /// in Quick Track (`showMidiFX`).
    /// The Audio FX add menu is the explicit installation path. No module is allocated here.
    func installSeries500Rack(_ channelID: UUID) {
        _ = loadEffect(typeID: Series500Stock.typeID, channelID: channelID, into: nil)
    }

    func removeSeries500Rack(_ channelID: UUID) {
        guard project.track(channelID)?.rack.hasSeries500 == true else { return }
        edit("Remove 500 RACK") { p in p.update(channelID) { t in
            for i in Rack.efxRange { t.rack.slots[i] = nil }
            t.rack.series500Installed = false
            t.rack.chainBypassed = true
            t.rack.chainPresetName = "DEFAULT"
        } }
        if project.track(channelID)?.rack.hasSeries500 == false && openRackChannelID == channelID { closeRack() }
    }

    func openRack(_ channelID: UUID) {
        select(channelID)
        if refusePlugins(on: channelID) { return }          // a Folder Stack's main has no rack
        if let native = project.track(channelID)?.rack.quickLoaded.first(where: { $0.source.internalTypeID == Series500Stock.typeID }) {
            openPluginWindow(native.instanceID); return
        }
        guard project.track(channelID)?.rack.hasSeries500 == true else { showMidiFX(channelID); return }
        if rackFloating {
            // Its own floating window (UI/FloatingRackWindow.swift): the docks stay as they are.
            popUpsHidden = false
            openRackChannelID = channelID
            pluginWindowFullScreen = false
            raiseFloatingWindow(.rack)
            return
        }
        if openRackChannelID == nil { rackOpenedPluginArea = !pluginAreaOpen }
        pluginAreaOpen = true
        if compactDockLayoutActive { selectCompactDock(.plugins) }
        openRackChannelID = channelID
        pluginWindowFullScreen = false
    }

    /// MIDI FX key on a strip: the track's MIDI FX (and its instrument) in Quick Track, the
    /// Plug-ins window's Track page, never in the FX rack. A docked FX rack steps aside so
    /// Quick Track shows; a floating one stays where it is.
    func showMidiFX(_ channelID: UUID) {
        select(channelID)
        if refusePlugins(on: channelID) { return }
        if !rackFloating && openRackChannelID != nil { closeRack() }
        quickAuxID = nil
        pluginTab = 0
        pluginAreaOpen = true
        if compactDockLayoutActive { selectCompactDock(.plugins) }
    }

    /// Tapped again: the Plug-ins window closes.
    func toggleMidiFX(_ channelID: UUID) {
        if midiFXShowing(channelID) && (!compactDockLayoutActive || visibleCompactDock == .plugins) {
            pluginAreaOpen = false
        } else { showMidiFX(channelID) }
    }

    /// Quick Track is showing this track's chain (its MIDI FX) right now.
    func midiFXShowing(_ channelID: UUID) -> Bool {
        pluginAreaOpen && pluginDockContent == .quickTrack && quickAuxID == nil && pluginTab == 0 && selectedChannelID == channelID
    }

    func closeRack() {
        // Closing never unloads anything: the snapshot is untouched.
        if rackFloating {
            if let r = openRackChannelID { trackWindows.racks.remove(r) }   // this track's rack window closes
            openRackChannelID = nil
            rackOpenedPluginArea = false
            return
        }
        if rackFullScreen { maximizedDock = nil }
        let hideDock = rackOpenedPluginArea
        openRackChannelID = nil
        rackOpenedPluginArea = false
        // Opened with the Plug-ins window closed: ✕ closes the window again instead of
        // leaving Quick Track there; opened over Quick Track, Quick Track comes back.
        if hideDock { pluginAreaOpen = false }
    }

    /// What the Plug-ins dock at the bottom shows.
    /// (Plug-in windows float over the workspace, never in this dock.)
    enum PluginDockContent: Equatable { case quickTrack, rack(UUID) }

    var pluginDockContent: PluginDockContent {
        if !rackFloating, let r = openRackChannelID, project.track(r) != nil { return .rack(r) }
        return .quickTrack
    }

    /// The track whose rack is docked in the Plug-ins window right now (nil = not showing).
    var dockedRackID: UUID? {
        if case .rack(let id) = pluginDockContent { return id }
        return nil
    }

    var pluginDockShowsRack: Bool { dockedRackID != nil }

    // MARK: The floating FX rack (2026-11-04)

    static let rackFloatingKey = "DAWBREAKER.RackFloating.v1"

    static let rackFrameKey = "DAWBREAKER.RackWindowFrame.v1"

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
            let hideDock = rackOpenedPluginArea
            if rackFullScreen { maximizedDock = nil }
            rackFloating = true
            popUpsHidden = false
            rackOpenedPluginArea = false
            if let open { trackWindows.racks.insert(open) }
            if open != nil && hideDock { pluginAreaOpen = false }
            raiseFloatingWindow(.rack)
        } else {
            // Docked, the rack is the Plug-ins dock's, showing the focused track's: no track keeps
            // a rack window of its own.
            trackWindows.racks = []
            rackFloating = false
            if let open {
                rackOpenedPluginArea = !pluginAreaOpen
                pluginAreaOpen = true
                if compactDockLayoutActive { selectCompactDock(.plugins) }
                openRackChannelID = open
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
        // A direct legacy module pick creates a real modular insert.
        if Rack.zone(for: source) == .efx, index == nil {
            guard let module = Series500InsertState.newModule(source) else { return .unknownEffect }
            var state = Series500InsertState(); state.bays[0] = module
            return addNative500(state, channelID: channelID)
        }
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
        // as a newly inserted plug-in should; Red Clip shows in the bay.
        if error == nil, let added, Session.opensWindowOnLoad(source) { openPluginWindow(added) }
        return error
    }

    /// A 500 RACK unit's header menu: `source` (a 500-series module) swaps in at bay `index`,
    /// one undo step. The other bays stay where they are; the unit keeps its IN and Dry / Wet
    /// (Rack.swapModule, Model/PluginReplace.swift) and Commit Through follows the swap.
    func replaceModule(channelID: UUID, at index: Int, with source: PluginSource) {
        guard Rack.zone(for: source) == .efx, Rack.efxRange.contains(index) else { return }
        if refusePlugins(on: channelID) { return }
        var swapped = false
        edit("Replace with \(source.displayName)") { p in
            p.update(channelID) { t in
                let old = t.rack.slots.indices.contains(index) ? t.rack.slots[index]?.instanceID : nil
                guard let slot = try? t.rack.swapModule(at: index, with: source) else { return }
                swapped = true
                if let old, t.freezeThrough == old { t.freezeThrough = slot.instanceID }
            }
        }
        if swapped { noteRecent(source, kind: .audioEffect) }
    }

    /// Stock audio effects drawn in a plug-in window rather than in the rack bay.
    static func opensWindowOnLoad(_ source: PluginSource) -> Bool {
        guard let id = source.internalTypeID, let d = StockCatalog.descriptor(for: id), d.kind == .audioEffect else { return false }
        return true
    }

    @discardableResult
    func addNative500(_ state: Series500InsertState, channelID: UUID) -> Rack.RackError? {
        if refusePlugins(on: channelID) { return nil }
        let insert = state.insertSlot()
        edit("Add 500 RACK") { p in
            p.update(channelID) { t in
                t.rack.makeQuickRoom()
                if let i = t.rack.firstEmptyIndex(in: .quick) { t.rack.slots[i] = insert }
            }
        }
        if project.track(channelID)?.rack.slot(withInstance: insert.instanceID) != nil { openPluginWindow(insert.instanceID) }
        return nil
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
            loadMidiEffect(source, channelID: id, into: nil)
            return "\(source.displayName) → \(t.name) MIDI FX"
        case .audioEffect:
            let quick = Rack.zone(for: source) == .quick
            if loadEffect(source, channelID: id, into: nil) == .full { return "\(t.name) EFX RACK is full (8/8)" }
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

    // MARK: Sidechain (Engine/Sidechain.swift)

    /// Header selectors appear only for a processor that consumes a real external signal.
    /// Stock effects and module wrappers can explicitly decline; AUv3s must have negotiated a
    /// second audio input, not merely announce themselves as an audio effect.
    func hasSidechainBarKey(_ instance: UUID) -> Bool {
        if project.allChannels.contains(where: { $0.instrument?.instanceID == instance }) {
            return engine.unit(for: instance)?.acceptsExternalInstrumentKey == true
        }
        guard project.allChannels.contains(where: { $0.rack.slot(withInstance: instance) != nil }) else { return false }
        if let unit = engine.unit(for: instance) { return unit.acceptsExternalEffectKey }
        if let p = engine.stockInstance(for: instance)?.audioProcessor as? SidechainReceiver { return p.acceptsSidechain }
        return (engine.moduleNode(instance)?.processor as? SidechainReceiver)?.acceptsSidechain == true
    }

    /// The channel a slot keys from (nil = none, or a source that no longer exists).
    func sidechainSource(instance: UUID) -> UUID? {
        guard let src = project.allChannels.lazy.compactMap({ c in
            c.instrument?.instanceID == instance ? c.instrument?.sidechainSource : c.rack.slot(withInstance: instance)?.slot.sidechainSource
        }).first else { return nil }
        return (project.tracks + project.buses).contains { $0.id == src } ? src : nil
    }

    /// The tracks and auxes a slot may key from (every one but its own channel).
    func sidechainChoices(instance: UUID) -> [Track] {
        guard let c = project.allChannels.first(where: { $0.instrument?.instanceID == instance || $0.rack.slot(withInstance: instance) != nil }) else { return [] }
        return (project.tracks + project.buses).filter { $0.id != c.id && $0.canHostPlugins }
    }

    /// The device input a slot keys from (nil = none, or a channel's key).
    func sidechainInput(instance: UUID) -> InputChannels? {
        project.allChannels.lazy.compactMap { c in
            c.instrument?.instanceID == instance ? c.instrument?.sidechainInput : c.rack.slot(withInstance: instance)?.slot.sidechainInput
        }.first
    }

    /// Picks the channel a slot keys from (nil = none). One undo step.
    func setSidechainSource(instance: UUID, _ source: UUID?) {
        guard source == nil || sidechainChoices(instance: instance).contains(where: { $0.id == source }) else { return }
        let name = source.flatMap { id in (project.tracks + project.buses).first { $0.id == id }?.name }
        setSidechain(instance: instance, source: source, input: nil, name: name)
    }

    /// Picks the device input a slot keys from (Input 1-2, 1 or 2). One undo step; the commit
    /// turns the input on (asking for the microphone the first time, Session+Monitoring).
    func setSidechainInput(instance: UUID, _ input: InputChannels) {
        setSidechain(instance: instance, source: nil, input: input, name: input.title)
    }

    private func setSidechain(instance: UUID, source: UUID?, input: InputChannels?, name: String?) {
        if waitsForExport("SIDECHAIN") || frozenRefuses(instance: instance) { return }
        if let c = project.allChannels.first(where: { $0.instrument?.instanceID == instance }), let inst = c.instrument {
            guard source != c.id, source != inst.sidechainSource || input != inst.sidechainInput,
                  hasSidechainBarKey(instance) || (source == nil && input == nil) else { return }
            edit(name.map { "Sidechain from \($0)" } ?? "Sidechain off") { p in
                p.update(c.id) { $0.instrument?.sidechainSource = source; $0.instrument?.sidechainInput = input }
            }
            showReadout(c.id, "Sidechain", name?.uppercased() ?? "NONE")
            return
        }
        guard let c = project.allChannels.first(where: { $0.rack.slot(withInstance: instance) != nil }),
              let found = c.rack.slot(withInstance: instance), source != c.id,
              found.slot.sidechainSource != source || found.slot.sidechainInput != input else { return }
        let index = found.index
        edit(name.map { "Sidechain from \($0)" } ?? "Sidechain off") { p in
            p.update(c.id) { $0.rack.slots[index]?.sidechainSource = source; $0.rack.slots[index]?.sidechainInput = input }
        }
        showReadout(c.id, "Sidechain", name?.uppercased() ?? "NONE")
    }

    func setChainBypass(channelID: UUID, _ bypassed: Bool) {
        edit(bypassed ? "Bypass rack" : "Enable rack") { p in p.update(channelID) { $0.rack.chainBypassed = bypassed } }
        showReadout(channelID, "Efx Rack", bypassed ? "OFF" : "ON")
    }

    func clearRack(channelID: UUID) {
        edit("Clear rack") { p in p.update(channelID) { t in
            t.rack.series500Installed = t.rack.hasSeries500
            for i in Rack.efxRange { t.rack.slots[i] = nil }
        } }   // the Efx Rack only
    }

    func saveChain(channelID: UUID, name: String) {
        guard let t = projectWithLiveStates().track(channelID) else { return }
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
        var state = Series500InsertState()
        state.name = chain.name
        for (i, old) in chain.slots.prefix(8).enumerated() {
            if var s = old { s.instanceID = UUID(); state.bays[i] = s }
        }
        _ = addNative500(state, channelID: channelID)
    }

    // MARK: MIDI FX (green slots) and the instrument

    @discardableResult
    func loadMidiEffect(_ source: PluginSource, channelID: UUID, into index: Int?) -> Rack.RackError? {
        if refuseMidiFX(on: channelID) { return nil }      // a Folder Stack's main, an audio track
        var error: Rack.RackError?
        edit("Load MIDI FX \(source.displayName)") { p in
            p.update(channelID) { t in
                do {
                    if let index { try t.midiRack.load(source, into: index) }
                    else { try t.midiRack.add(source) }
                } catch let e as Rack.RackError { error = e } catch {}
            }
        }
        return error
    }

    func removeMidiEffect(channelID: UUID, at index: Int) {
        edit("Remove MIDI FX") { p in p.update(channelID) { try? $0.midiRack.remove(at: index) } }
    }

    func setMidiBypass(channelID: UUID, at index: Int, _ bypassed: Bool) {
        edit(bypassed ? "Bypass MIDI FX" : "Enable MIDI FX") { p in p.update(channelID) { $0.midiRack.slots[index]?.bypassed = bypassed } }
    }

    /// The instrument's power key: off keeps it loaded but silent (one undo step).
    func setInstrumentBypass(channelID: UUID, _ bypassed: Bool) {
        guard project.track(channelID)?.instrument != nil else { return }
        edit(bypassed ? "Turn Off Instrument" : "Turn On Instrument") { p in p.update(channelID) { $0.instrument?.bypassed = bypassed } }
    }

    /// Built-in instruments are `.internalModule(typeID)`; AUv3 instruments are `.auv3`.
    func setInstrument(_ source: PluginSource?, channelID: UUID) {
        edit(source == nil ? "Remove instrument" : "Load \(source!.displayName)") { p in
            p.update(channelID) { t in
                guard t.supportsInstrument else { return }
                if let source { t.instrument = InstrumentSlot(source: source) } else { t.instrument = nil }
            }
        }
    }
}
