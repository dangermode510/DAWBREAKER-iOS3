// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Session: the mixer strips' plug-in slots (Model/PluginSlotRules.swift, UI/MixerPluginSlots.swift)
//
// The strips list the loaded Audio FX (Quick Track's zone, 9…16) and MIDI FX in chain order.
// A slot's place there is its position among the loaded ones; a move packs the chain so the
// slots, Quick Track's cards and the sound all agree. One undo step per move.

extension Rack {
    /// Slot indices of the loaded plug-ins in `zone`, in chain order.
    func loadedIndices(in zone: Zone) -> [Int] {
        range(zone).filter { slots[$0] != nil }
    }

    /// Moves the loaded plug-in at chain position `from` to chain position `to` in `zone`.
    mutating func moveLoaded(in zone: Zone, from: Int, to: Int) throws {
        guard let out = PluginChainOrder.moved(slots, range: range(zone), from: from, to: to) else { throw RackError.badIndex }
        slots = out
    }
}

extension MidiRack {
    func loadedIndices() -> [Int] { slots.indices.filter { slots[$0] != nil } }

    mutating func moveLoaded(from: Int, to: Int) throws {
        guard let out = PluginChainOrder.moved(slots, range: 0..<slots.count, from: from, to: to) else { throw Rack.RackError.badIndex }
        slots = out
    }
}

extension Session {
    /// The rows every strip of a mixer showing `channelIDs` gets (Model/PluginSlotRules.swift).
    func pluginSlotRows(for channelIDs: [UUID]) -> PluginSlotRows {
        PluginSlotRows.uniform(channelIDs.compactMap { project.track($0) }.map(mixerStrip).filter(\.canHostPlugins).map(MixerModel.slotNeeds))
    }

    /// A strip's Audio FX slot dragged from chain position `from` to `to`.
    func moveAudioFX(channelID: UUID, from: Int, to: Int) {
        guard from != to else { return }
        edit("Reorder Audio FX") { p in p.update(channelID) { try? $0.rack.moveLoaded(in: .quick, from: from, to: to) } }
    }

    /// A strip's MIDI FX slot dragged from chain position `from` to `to`.
    func moveMidiFX(channelID: UUID, from: Int, to: Int) {
        guard from != to else { return }
        edit("Reorder MIDI FX") { p in p.update(channelID) { try? $0.midiRack.moveLoaded(from: from, to: to) } }
    }

    /// Replace… (Quick Track card, mixer slot): `source` swaps in for the plug-in in Audio FX
    /// slot `index`, in the same place, bypass kept; a Commit Through point on the old one
    /// moves to the new one. One undo step, saved with the song.
    func replaceAudioFX(channelID: UUID, at index: Int, with source: PluginSource) {
        guard Rack.zone(for: source) == .quick else {
            // A 500-series module goes to the Efx Rack instead; this slot keeps its plug-in.
            quickAdd(source, kind: .audioEffect, channelID: channelID)
            return
        }
        if refusePlugins(on: channelID) { return }
        var added: UUID?
        edit("Replace with \(source.displayName)") { p in
            p.update(channelID) { t in
                let old = t.rack.slots.indices.contains(index) ? t.rack.slots[index]?.instanceID : nil
                guard let slot = try? t.rack.replace(at: index, with: source) else { return }
                added = slot.instanceID
                if let old, t.freezeThrough == old { t.freezeThrough = slot.instanceID }
            }
        }
        guard let added else { return }
        noteRecent(source, kind: .audioEffect)
        if Session.opensWindowOnLoad(source) { openPluginWindow(added) }
    }

    /// Replace… on a MIDI FX: `source` swaps in at slot `index`, bypass and record point kept.
    func replaceMidiFX(channelID: UUID, at index: Int, with source: PluginSource) {
        if refuseMidiFX(on: channelID) { return }
        var done = false
        edit("Replace with \(source.displayName)") { p in
            p.update(channelID) { t in done = (try? t.midiRack.replace(at: index, with: source)) != nil }
        }
        if done { noteRecent(source, kind: .midiEffect) }
    }

    /// Replace… on the instrument: `source` takes its place, power key and output level kept.
    /// With no instrument loaded it simply loads (the + tile's pick).
    func replaceInstrument(channelID: UUID, with source: PluginSource) {
        guard let t = project.track(channelID), t.supportsInstrument else { return }
        guard let old = t.instrument else { quickAdd(source, kind: .instrument, channelID: channelID); return }
        edit("Replace with \(source.displayName)") { p in p.update(channelID) { $0.instrument = old.replaced(with: source) } }
        noteRecent(source, kind: .instrument)
    }
}
