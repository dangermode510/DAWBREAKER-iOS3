// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Mixer strip context menu (Tyrone, 2026-11-03: Logic for iPad's channel-strip menu)
//
// Right-click or touch-and-hold a mixer strip's name plate (top) or its level window (bottom):
//   Rename
//   Copy Channel Strip Setting · Paste Channel Strip Setting · Save Patch · Load Patch ›
//   Switch Off (On) All Effect Plug-ins · Remove Inactive Plug-ins · Remove All Effect
//   Plug-ins · Remove All Sends
//   Reset Channel Strip · Delete (red)
// Every item is one undo step (Session.edit). Effect plug-ins = Audio FX (Quick Track and
// the Efx Rack) and MIDI FX; the instrument is never an "effect" and stays put.

/// What a channel strip setting / patch holds: the plug-ins and the channel's settings,
/// not its regions, automation, fader, pan, mute or solo (those belong to the mix).
struct ChannelStripSetting: Codable, Equatable {
    var formatVersion: Int = 1
    var name: String
    var instrument: InstrumentSlot?
    var midiRack: MidiRack
    var rack: Rack
    var console: ParameterValues
    var inputTrimDecibels: Double

    init(name: String, track t: Track) {
        self.name = name
        instrument = t.instrument
        midiRack = t.midiRack
        rack = t.rack
        console = t.console
        inputTrimDecibels = t.inputTrimDecibels
    }

    /// Writes this setting onto `t` with fresh instance IDs, so the two strips never share a
    /// plug-in. Instruments and MIDI FX only land on tracks that take them.
    func apply(to t: inout Track) {
        var r = rack
        for i in r.slots.indices { r.slots[i]?.instanceID = UUID() }
        r.chainPresetName = rack.chainPresetName
        t.rack = r
        t.console = console
        t.inputTrimDecibels = inputTrimDecibels
        if t.supportsInstrument {
            var m = midiRack
            for i in m.slots.indices { m.slots[i]?.instanceID = UUID() }
            t.midiRack = m
            if var inst = instrument, t.kind == .midi || t.instrument != nil {
                inst.instanceID = UUID()
                t.instrument = inst
            }
        }
    }
}

extension Track {
    /// Every effect plug-in on the strip: Audio FX (both zones) and MIDI FX.
    var effectPluginCount: Int { rack.loaded.count + midiRack.loadedCount }
    /// True when at least one effect plug-in is switched on.
    var hasActiveEffectPlugins: Bool {
        rack.loaded.contains { !$0.bypassed } || midiRack.loaded.contains { !$0.bypassed }
    }
    var hasInactiveEffectPlugins: Bool {
        rack.loaded.contains { $0.bypassed } || midiRack.loaded.contains { $0.bypassed }
    }
    var hasSends: Bool { !sendSlots.isEmpty || sendLevels.contains { $0 > 0 } }
}

extension Session {
    /// The project with each running plug-in's current state written in (AUv3 full state).
    private func stripProjectWithLiveStates() -> Project {
        var p = project
        engine.collectPluginStates(into: &p)
        return p
    }

    // MARK: Copy / paste / patches

    func copyChannelStrip(_ channelID: UUID) {
        guard let t = stripProjectWithLiveStates().track(channelID) else { return }
        stripClipboard = ChannelStripSetting(name: t.name, track: t)
        flash("COPIED \(t.name) CHANNEL STRIP")
    }

    var canPasteChannelStrip: Bool { stripClipboard != nil }

    func pasteChannelStrip(_ channelID: UUID) {
        guard let setting = stripClipboard else { flash("NOTHING TO PASTE: COPY A CHANNEL STRIP FIRST"); return }
        applyChannelStrip(setting, to: channelID, label: "Paste channel strip")
        flash("PASTED CHANNEL STRIP")
    }

    func saveChannelPatch(_ channelID: UUID, name: String) {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, let t = stripProjectWithLiveStates().track(channelID) else { return }
        do {
            try store.savePatch(ChannelStripSetting(name: n, track: t))
            patchListVersion += 1
            flash("SAVED PATCH \(n.uppercased())")
        } catch {
            flash("PATCH NOT SAVED: \(error.localizedDescription.uppercased())")
        }
    }

    var savedPatches: [ChannelStripSetting] { _ = patchListVersion; return store.listPatches() }

    func loadChannelPatch(_ patch: ChannelStripSetting, onto channelID: UUID) {
        applyChannelStrip(patch, to: channelID, label: "Load patch \(patch.name)")
        flash("LOADED PATCH \(patch.name.uppercased())")
    }

    func deleteChannelPatch(_ patch: ChannelStripSetting) {
        store.deletePatch(named: patch.name)
        patchListVersion += 1
        flash("DELETED PATCH \(patch.name.uppercased())")
    }

    private func applyChannelStrip(_ setting: ChannelStripSetting, to channelID: UUID, label: String) {
        guard project.track(channelID) != nil else { return }
        edit(label) { p in p.update(channelID) { setting.apply(to: &$0) } }
    }

    // MARK: Plug-ins and sends

    /// Switch Off All Effect Plug-ins (or On, when every one is already off).
    func setAllEffectPlugins(_ channelID: UUID, on: Bool) {
        edit(on ? "Switch on all effect plug-ins" : "Switch off all effect plug-ins") { p in
            p.update(channelID) { t in
                for i in t.rack.slots.indices where t.rack.slots[i] != nil { t.rack.slots[i]?.bypassed = !on }
                for i in t.midiRack.slots.indices where t.midiRack.slots[i] != nil { t.midiRack.slots[i]?.bypassed = !on }
            }
        }
        flash(on ? "ALL EFFECT PLUG-INS ON" : "ALL EFFECT PLUG-INS OFF")
    }

    func removeInactivePlugins(_ channelID: UUID) {
        guard project.track(channelID)?.hasInactiveEffectPlugins == true else { flash("NO INACTIVE PLUG-INS"); return }
        edit("Remove inactive plug-ins") { p in
            p.update(channelID) { t in
                for i in t.rack.slots.indices where t.rack.slots[i]?.bypassed == true { t.rack.slots[i] = nil }
                for i in t.midiRack.slots.indices where t.midiRack.slots[i]?.bypassed == true { t.midiRack.slots[i] = nil }
            }
        }
        flash("REMOVED INACTIVE PLUG-INS")
    }

    func removeAllEffectPlugins(_ channelID: UUID) {
        guard (project.track(channelID)?.effectPluginCount ?? 0) > 0 else { flash("NO EFFECT PLUG-INS"); return }
        edit("Remove all effect plug-ins") { p in
            p.update(channelID) { t in
                t.rack.slots = Array(repeating: nil, count: Rack.totalSlots)
                t.midiRack.slots = Array(repeating: nil, count: MidiRack.slotCount)
            }
        }
        if openRackChannelID == channelID { openRackChannelID = nil }
        flash("REMOVED ALL EFFECT PLUG-INS")
    }

    func removeAllSends(_ channelID: UUID) {
        guard project.track(channelID)?.hasSends == true else { flash("NO SENDS"); return }
        edit("Remove all sends") { p in
            p.update(channelID) { t in
                t.sendSlots = []
                t.sendLevels = t.sendLevels.map { _ in 0 }
                t.sendPre = t.sendPre.map { _ in false }
            }
        }
        flash("REMOVED ALL SENDS")
    }

    /// Reset Channel Strip: no effect plug-ins, no sends, console neutral, trim / pan / fader
    /// at 0, mute and solo off. The instrument, regions, name, colour and automation stay.
    func resetChannelStrip(_ channelID: UUID) {
        edit("Reset channel strip") { p in
            p.update(channelID) { t in
                t.rack = Rack()
                t.midiRack = MidiRack()
                t.sendSlots = []
                t.sendLevels = t.sendLevels.map { _ in 0 }
                t.sendPre = t.sendPre.map { _ in false }
                t.console = [:]
                t.inputTrimDecibels = 0
                t.pan = 0
                t.faderDecibels = 0
                t.mute = false
                t.solo = false
            }
        }
        if openRackChannelID == channelID { openRackChannelID = nil }
        flash("CHANNEL STRIP RESET")
    }

    /// Delete: a track or an aux. The master can't be deleted.
    func deleteChannel(_ channelID: UUID) {
        if project.tracks.contains(where: { $0.id == channelID }) { removeTrack(channelID) }
        else if project.buses.contains(where: { $0.id == channelID }) { removeSendBus(channelID) }
    }

    func canDeleteChannel(_ channelID: UUID) -> Bool { project.master.id != channelID && project.track(channelID) != nil }
}
