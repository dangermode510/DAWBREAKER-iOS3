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
        zone.range.filter { slots.indices.contains($0) && slots[$0] != nil }
    }

    /// Moves the loaded plug-in at chain position `from` to chain position `to` in `zone`.
    mutating func moveLoaded(in zone: Zone, from: Int, to: Int) throws {
        guard let out = PluginChainOrder.moved(slots, range: zone.range, from: from, to: to) else { throw RackError.badIndex }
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
        PluginSlotRows.uniform(channelIDs.compactMap { id in
            guard let t = project.track(id), t.canHostPlugins else { return nil }
            return PluginSlotRows.Channel(midiLoaded: t.supportsInstrument ? t.midiRack.loadedCount : nil,
                                          audioLoaded: t.rack.quickLoaded.count)
        })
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

    /// Replace the plug-in in Audio FX slot `index` with `source`, in the same place.
    func replaceAudioFX(channelID: UUID, at index: Int, with source: PluginSource) {
        guard Rack.zone(for: source) == .quick else {
            // A 500-series module goes to the Efx Rack instead; this slot keeps its plug-in.
            quickAdd(source, kind: .audioEffect, channelID: channelID)
            return
        }
        if loadEffect(source, channelID: channelID, into: index) == nil { noteRecent(source, kind: .audioEffect) }
    }

    /// Replace the plug-in in MIDI FX slot `index` with `source`, in the same place.
    func replaceMidiFX(channelID: UUID, at index: Int, with source: PluginSource) {
        if loadMidiEffect(source, channelID: channelID, into: index) == nil { noteRecent(source, kind: .midiEffect) }
    }
}
