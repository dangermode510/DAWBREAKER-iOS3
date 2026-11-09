// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Copy / Paste a plug-in or a send (Logic for iPad's Quick Track Copy · Paste)
//
// Copy takes the whole slot: the plug-in, every parameter, bypass, Dry/Wet, A/B and, for an
// AUv3 or a stock plug-in, its full saved state read from the running unit at that moment.
// Paste makes a NEW instance (a fresh instance ID) with that state, so the two tracks never
// share a plug-in. The kinds never cross: Audio FX paste only into Audio FX, MIDI FX only into
// MIDI FX, a send only onto a send. An AUv3 lands in Quick Track Audio FX and a Danger Audio
// module in the Efx Rack, whichever slot was pasted on.

enum FXClipboard: Equatable {
    case audio(RackSlot)
    case midi(MidiSlot)
    /// A send: which aux, its level (0…1) and its mode (Post Pan / Post Fader / Pre Fader).
    case send(bus: Int, level: Double, mode: SendMode)

    var kind: PluginKind? {
        switch self {
        case .audio: return .audioEffect
        case .midi: return .midiEffect
        case .send: return nil
        }
    }

    var displayName: String {
        switch self {
        case .audio(let s): return s.displayName
        case .midi(let m): return m.displayName
        case .send: return "Send"
        }
    }
}

extension Session {
    /// True when the clipboard holds something of `kind` (Audio FX or MIDI FX).
    func canPaste(_ kind: PluginKind) -> Bool { fxClipboard?.kind == kind }
    var canPasteSend: Bool { if case .send = fxClipboard { return true }; return false }

    /// The project with every running plug-in's current state written in (what Copy reads;
    /// also Copy Channel Strip and Save Patch, Model/ChannelStripActions.swift).
    func projectWithLiveStates() -> Project {
        var p = project
        engine.collectPluginStates(into: &p)
        return p
    }

    // MARK: Copy

    func copyAudioEffect(channelID: UUID, at index: Int) {
        guard let t = projectWithLiveStates().track(channelID), t.rack.slots.indices.contains(index),
              let slot = t.rack.slots[index] else { return }
        fxClipboard = .audio(slot)
        lastCopySource = .plugin
        flash("COPIED \(slot.displayName.uppercased())")
    }

    func copyMidiEffect(channelID: UUID, at index: Int) {
        guard let t = projectWithLiveStates().track(channelID), t.midiRack.slots.indices.contains(index),
              let slot = t.midiRack.slots[index] else { return }
        fxClipboard = .midi(slot)
        lastCopySource = .plugin
        flash("COPIED \(slot.displayName.uppercased())")
    }

    func copySend(channelID: UUID, slot: Int) {
        guard let t = project.track(channelID), t.sendSlots.indices.contains(slot) else { return }
        let bus = t.sendSlots[slot]
        fxClipboard = .send(bus: bus,
                            level: t.sendLevels.indices.contains(bus) ? t.sendLevels[bus] : 0,
                            mode: t.sendMode(bus))
        flash("COPIED SEND → \(project.buses.indices.contains(bus) ? project.buses[bus].name : "BUS \(bus + 1)")")
    }

    // MARK: Shift-drag in the rack (⌥-drag too): a copy of a plug-in on another slot

    /// A copy of slot `from` (with its running state, a fresh instance) onto slot `to` of the
    /// same rack, replacing what is there. Never across zones (Efx Rack / Quick Track Audio FX).
    func copyEffectSlot(channelID: UUID, from: Int, to: Int, midi: Bool) {
        guard from != to, let live = projectWithLiveStates().track(channelID) else { return }
        if midi {
            guard live.midiRack.slots.indices.contains(from), live.midiRack.slots.indices.contains(to),
                  var slot = live.midiRack.slots[from] else { return }
            slot.instanceID = UUID()
            edit("Copy \(slot.displayName)") { p in p.update(channelID) { $0.midiRack.slots[to] = slot } }
            flash("COPIED \(slot.displayName.uppercased()) TO SLOT \(to + 1)")
        } else {
            guard live.rack.slots.indices.contains(from), live.rack.slots.indices.contains(to),
                  var slot = live.rack.slots[from] else { return }
            guard Rack.zone(ofIndex: from) == Rack.zone(ofIndex: to) else { flash("A PLUG-IN STAYS IN ITS OWN RACK"); return }
            slot.instanceID = UUID()
            edit("Copy \(slot.displayName)") { p in p.update(channelID) { $0.rack.slots[to] = slot } }
            flash("COPIED \(slot.displayName.uppercased()) TO SLOT \(to + 1)")
        }
    }

    // MARK: Paste

    /// Paste the copied Audio FX onto `index` (replacing what is there), or into the first
    /// empty slot when `index` is nil or in the other zone. Returns false when refused.
    @discardableResult
    func pasteAudioEffect(channelID: UUID, at index: Int?) -> Bool {
        guard case .audio(let copied) = fxClipboard else { flash("NOTHING TO PASTE: COPY AN AUDIO FX FIRST"); return false }
        guard project.track(channelID) != nil else { return false }
        let zone = Rack.zone(for: copied.source)
        var placed = false
        edit("Paste \(copied.displayName)") { p in
            p.update(channelID) { t in
                var slot = copied
                slot.instanceID = UUID()
                if let index, t.rack.slots.indices.contains(index), Rack.zone(ofIndex: index) == zone {
                    t.rack.slots[index] = slot
                    placed = true
                } else if let added = try? t.rack.add(slot.source), let pos = t.rack.slot(withInstance: added.instanceID)?.index {
                    // `add` picks the position (Red Clip stays last); the copy takes it over.
                    slot.instanceID = added.instanceID
                    t.rack.slots[pos] = slot
                    placed = true
                }
            }
        }
        if placed { flash("PASTED \(copied.displayName.uppercased())") }
        else { flash(zone == .quick ? "AUDIO FX IS FULL (8/8)" : "EFX RACK IS FULL (8/8)") }
        return placed
    }

    /// Paste the copied MIDI FX onto `index`, or into the first empty MIDI FX slot.
    @discardableResult
    func pasteMidiEffect(channelID: UUID, at index: Int?) -> Bool {
        guard case .midi(let copied) = fxClipboard else { flash("NOTHING TO PASTE: COPY A MIDI FX FIRST"); return false }
        guard let target = project.track(channelID), target.supportsInstrument else {
            flash("MIDI FX GO ON MIDI TRACKS"); return false
        }
        var placed = false
        edit("Paste \(copied.displayName)") { p in
            p.update(channelID) { t in
                var slot = copied
                slot.instanceID = UUID()
                if let i = index.flatMap({ t.midiRack.slots.indices.contains($0) ? $0 : nil }) ?? t.midiRack.firstEmptyIndex {
                    t.midiRack.slots[i] = slot
                    placed = true
                }
            }
        }
        flash(placed ? "PASTED \(copied.displayName.uppercased())" : "MIDI FX IS FULL (8/8)")
        return placed
    }

    /// Paste the copied send onto send `slot` (nil = a new send at the end): same aux, same
    /// level, same pre/post. If this track already sends to that aux, that send takes the level.
    @discardableResult
    func pasteSend(channelID: UUID, slot: Int?) -> Bool {
        guard case .send(let bus, let level, let mode) = fxClipboard else { flash("NOTHING TO PASTE: COPY A SEND FIRST"); return false }
        guard bus >= 0, bus < project.buses.count, bus < ChannelNode.maxSends, project.track(channelID) != nil else {
            flash("THAT AUX IS GONE"); return false
        }
        guard project.buses[bus].id != channelID else { flash("AN AUX CAN'T SEND TO ITSELF"); return false }
        edit("Paste send to \(project.buses[bus].name)") { p in
            p.update(channelID) { t in
                while t.sendLevels.count <= bus { t.sendLevels.append(0) }
                if let existing = t.sendSlots.firstIndex(of: bus) {
                    // Already feeding that aux: keep one send to it. Pasting onto another
                    // slot drops that slot's old send.
                    if let slot, slot != existing, t.sendSlots.indices.contains(slot) {
                        let old = t.sendSlots[slot]
                        if t.sendLevels.indices.contains(old) { t.sendLevels[old] = 0 }
                        t.sendSlots.remove(at: slot)
                    }
                } else if let slot, t.sendSlots.indices.contains(slot) {
                    let old = t.sendSlots[slot]
                    if old != bus, t.sendLevels.indices.contains(old) { t.sendLevels[old] = 0 }
                    t.sendSlots[slot] = bus
                } else {
                    t.sendSlots.append(bus)
                }
                t.sendLevels[bus] = level
                t.setSendMode(bus, mode)
            }
        }
        if let after = project.track(channelID) { live(channelID).update(from: after) }
        flash("PASTED SEND → \(project.buses[bus].name)")
        return true
    }
}
