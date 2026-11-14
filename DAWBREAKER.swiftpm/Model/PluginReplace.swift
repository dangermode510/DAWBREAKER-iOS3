// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Replace… (Quick Track cards, mixer slots)
//
// A plug-in swapped for another of its kind takes the old one's place: same chain position,
// so routing, sends and output stay as they were. The old one's bypass carries over (and the
// instrument's output level; a MIDI FX keeps the record point, Model/Plugins.swift). The
// Session side (one undo step, Commit Through follows) is in Model/Session+PluginSlots.swift.
// Linux check: tools/quickreplace/check.sh.

extension Rack {
    /// Replace…: `source` takes slot `index` (same place in the chain); the old plug-in's
    /// bypass carries over. Throws like `load` (empty slot, wrong zone, wrong kind).
    @discardableResult
    mutating func replace(at index: Int, with source: PluginSource) throws -> RackSlot {
        guard slots.indices.contains(index), let old = slots[index] else { throw RackError.badIndex }
        var slot = try load(source, into: index)
        slot.bypassed = old.bypassed
        slots[index] = slot
        return slot
    }

    /// The 500 RACK unit header's module menu: `source` takes bay `index` (the other bays never
    /// move), keeping the unit's IN (bypass) and Dry / Wet. Throws like `replace`.
    @discardableResult
    mutating func swapModule(at index: Int, with source: PluginSource) throws -> RackSlot {
        guard slots.indices.contains(index), let old = slots[index] else { throw RackError.badIndex }
        var slot = try replace(at: index, with: source)
        slot.dryWet = old.dryWet
        slots[index] = slot
        return slot
    }
}

extension MidiRack {
    /// Replace…: `source` takes slot `index`; the old one's bypass and record point carry over.
    @discardableResult
    mutating func replace(at index: Int, with source: PluginSource) throws -> MidiSlot {
        guard slots.indices.contains(index), let old = slots[index] else { throw Rack.RackError.badIndex }
        var slot = try load(source, into: index)
        slot.bypassed = old.bypassed
        slots[index] = slot
        return slot
    }
}

extension InstrumentSlot {
    /// Replace…: a new instrument in this one's place, keeping its power key and output level.
    func replaced(with source: PluginSource) -> InstrumentSlot {
        var slot = InstrumentSlot(source: source)
        slot.bypassed = bypassed
        slot.volumeDecibels = volumeDecibels
        return slot
    }
}
