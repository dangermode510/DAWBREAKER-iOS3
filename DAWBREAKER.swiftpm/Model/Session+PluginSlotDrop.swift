// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Session: plug-in slots dragged between mixer strips, and ⌘C / ⌘V on a picked slot
//
// The rules are pure (PluginSlotDrop, PluginChainOrder in Model/PluginSlotRules.swift); the drag
// itself is UI/MixerSlotDrag.swift. A slot dragged onto another strip goes in at the place it was
// let go, with the settings it has right now (read from the running plug-in, AUv3 state too),
// as a fresh instance. A move takes it off the strip it came from in the same undo step; a copy
// leaves it there. ⌘C copies the slot last tapped or held in the mixer; ⌘V puts the copy on the
// selected track, after that track's picked slot or at the end of its chain.

extension Track {
    /// A fresh instance of `payload` (an Audio FX for Audio FX, a MIDI FX for MIDI FX) at chain
    /// position `position` (nil = after the last) of its section. False when the section is
    /// full, the kinds don't match, or it is a 500-series module (those live in the Efx Rack).
    mutating func insertEffect(_ payload: FXClipboard, at position: Int?) -> Bool {
        switch payload {
        case .audio(var slot):
            guard canHostPlugins, Rack.zone(for: slot.source) == .quick else { return false }
            slot.instanceID = UUID()
            guard let out = PluginChainOrder.inserted(rack.slots, range: Rack.quickRange, item: slot, at: position ?? Int.max) else { return false }
            rack.slots = out
            return true
        case .midi(var slot):
            guard supportsInstrument else { return false }
            slot.instanceID = UUID()
            guard let out = PluginChainOrder.inserted(midiRack.slots, range: 0..<midiRack.slots.count, item: slot, at: position ?? Int.max) else { return false }
            midiRack.slots = out
            return true
        case .send:
            return false
        }
    }

    /// Takes the slot at chain position `position` of `section` out (the chain packed behind it).
    mutating func removeEffect(_ section: PluginSlotDrop.Section, at position: Int) -> Bool {
        switch section {
        case .audioFX:
            guard let r = PluginChainOrder.removed(rack.slots, range: Rack.quickRange, at: position) else { return false }
            rack.slots = r.slots
        case .midiFX:
            guard let r = PluginChainOrder.removed(midiRack.slots, range: 0..<midiRack.slots.count, at: position) else { return false }
            midiRack.slots = r.slots
        }
        return true
    }

    /// The slot at chain position `position` of `section`, as a copy payload.
    func effectPayload(_ section: PluginSlotDrop.Section, at position: Int) -> FXClipboard? {
        switch section {
        case .audioFX: return rack.quickLoaded.indices.contains(position) ? .audio(rack.quickLoaded[position]) : nil
        case .midiFX: return midiRack.loaded.indices.contains(position) ? .midi(midiRack.loaded[position]) : nil
        }
    }

    /// How many slots `section` holds, and what a slot held over it is told.
    func slotDropVerdict(_ section: PluginSlotDrop.Section, sameTrack: Bool, copy: Bool) -> PluginSlotDrop.Verdict {
        PluginSlotDrop.verdict(section: section, sameTrack: sameTrack, copy: copy, takesPlugins: canHostPlugins,
                               takesMidi: supportsInstrument,
                               loaded: section == .audioFX ? rack.quickLoaded.count : midiRack.loadedCount,
                               capacity: section == .audioFX ? Rack.quickCount : MidiRack.slotCount)
    }

    /// The section and chain position of the loaded plug-in `instanceID`, if this track has it.
    func slotSpot(of instanceID: UUID) -> (section: PluginSlotDrop.Section, position: Int)? {
        if let k = rack.quickLoaded.firstIndex(where: { $0.instanceID == instanceID }) { return (.audioFX, k) }
        if let k = midiRack.loaded.firstIndex(where: { $0.instanceID == instanceID }) { return (.midiFX, k) }
        return nil
    }
}

extension Session {
    /// Slot `position` of `section` on `from` let go at `spot` (the place between slots it was
    /// dropped on). `copy` = Shift / ⌥ held at release. One undo step. False when refused.
    @discardableResult
    func dropPluginSlot(_ section: PluginSlotDrop.Section, from: UUID, position: Int, at spot: PluginSlotDrop.Spot, copy: Bool) -> Bool {
        guard spot.section == section, let dest = project.track(spot.track) else { return false }
        let same = from == spot.track
        if same, !copy {
            guard let to = PluginSlotDrop.movedPosition(from: position, insertAt: spot.position) else { return false }
            if section == .midiFX { moveMidiFX(channelID: from, from: position, to: to) }
            else { moveAudioFX(channelID: from, from: position, to: to) }
            return true
        }
        if case .refuses(let why) = dest.slotDropVerdict(section, sameTrack: same, copy: copy) {
            flash("\(dest.name.uppercased()): \(why)")
            return false
        }
        // The settings it has right now, AUv3 state included.
        guard let payload = projectWithLiveStates().track(from)?.effectPayload(section, at: position) else { return false }
        let name = payload.displayName
        var placed = false
        edit("\(copy ? "Copy" : "Move") \(name) to \(dest.name)") { p in
            p.update(spot.track) { placed = $0.insertEffect(payload, at: spot.position) }
            if placed, !copy { p.update(from) { _ = $0.removeEffect(section, at: position) } }
        }
        guard placed else { return false }
        if !copy, case .audio(let s) = payload { closePluginWindow(s.instanceID) }
        if !copy, case .midi(let s) = payload { closePluginWindow(s.instanceID) }
        flash("\(copy ? "COPIED" : "MOVED") \(name.uppercased()) → \(dest.name.uppercased())")
        return true
    }

    // MARK: ⌘C / ⌘V on a mixer slot

    /// The slot last tapped or held in the mixer (⌘C copies it; ⌘V pastes after it).
    func focusPluginSlot(_ instanceID: UUID, channelID: UUID) {
        pluginSlotFocus = instanceID
        if selectedChannelID != channelID { select(channelID) }
    }

    /// The picked slot's track and place, while that plug-in is still loaded.
    var focusedPluginSlot: (track: UUID, section: PluginSlotDrop.Section, position: Int)? {
        guard let id = pluginSlotFocus else { return nil }
        for t in project.allChannels { if let s = t.slotSpot(of: id) { return (t.id, s.section, s.position) } }
        return nil
    }

    /// ⌘C in the mixer: copies the picked slot. False when no slot is picked.
    @discardableResult
    func copyFocusedPluginSlot() -> Bool {
        guard let f = focusedPluginSlot, let t = project.track(f.track) else { return false }
        switch f.section {
        case .audioFX: copyAudioEffect(channelID: f.track, at: t.rack.loadedIndices(in: .quick)[f.position])
        case .midiFX: copyMidiEffect(channelID: f.track, at: t.midiRack.loadedIndices()[f.position])
        }
        return true
    }

    /// ⌘V after a plug-in copy: a fresh instance on the selected track, after its picked slot
    /// (same kind) or at the end of its chain. 500-series modules go to the Efx Rack.
    @discardableResult
    func pastePluginOnSelectedTrack() -> Bool {
        guard let payload = fxClipboard, payload.kind != nil else { flash("NOTHING TO PASTE"); return false }
        guard let id = selectedChannelID, let dest = project.track(id) else { flash("PICK A TRACK TO PASTE ONTO"); return false }
        if case .audio(let s) = payload, Rack.zone(for: s.source) == .efx { return pasteAudioEffect(channelID: id, at: nil) }
        let section: PluginSlotDrop.Section = payload.kind == .midiEffect ? .midiFX : .audioFX
        if case .refuses(let why) = dest.slotDropVerdict(section, sameTrack: false, copy: true) {
            flash("\(dest.name.uppercased()): \(why)"); return false
        }
        let after = focusedPluginSlot.flatMap { $0.track == id && $0.section == section ? $0.position + 1 : nil }
        var placed = false
        edit("Paste \(payload.displayName)") { p in p.update(id) { placed = $0.insertEffect(payload, at: after) } }
        flash(placed ? "PASTED \(payload.displayName.uppercased()) → \(dest.name.uppercased())" : "NOTHING TO PASTE")
        return placed
    }
}
