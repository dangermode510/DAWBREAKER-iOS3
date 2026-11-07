// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Mixer plug-in slots: the pure rules (UI/MixerPluginSlots.swift draws them)
//
// Every mixer strip (Classic and Alternate) lists its chain as Logic's channel strip does:
//   MIDI FX   green slots, then "+ MIDI FX"            (tracks that take an instrument)
//   Instrument one amber slot, or "+ Instrument"
//   Audio FX  blue slots, then "+ Audio FX"            (the regular Audio FX inserts)
// then the EFX RACK key (the 500-series bays, which play after the Audio FX). Slots are the
// loaded plug-ins in chain order with no gaps; hold one and drag it up or down to move it in
// its chain. Every strip in a mixer gets the same number of rows per section (the most any
// strip there needs, plus the + row), so the faders and keys under them stay lined up.
// Foundation only: tools/pluginslots/check.sh runs these on Linux.

enum PluginChainOrder {
    /// `slots` with the loaded entries inside `range` re-ordered: the loaded one at position
    /// `from` (counting loaded entries only, in order) moves to position `to` among them, and
    /// the loaded entries are packed to the front of `range` (empty positions after them, so
    /// the chain plays exactly in the order the slots show). Positions outside `range` are
    /// untouched. nil: `from` or `to` is out of range, or `range` is not inside `slots`.
    static func moved<T>(_ slots: [T?], range: Range<Int>, from: Int, to: Int) -> [T?]? {
        guard range.lowerBound >= 0, range.upperBound <= slots.count else { return nil }
        var items = range.compactMap { slots[$0] }
        guard items.indices.contains(from), to >= 0, to < items.count else { return nil }
        let m = items.remove(at: from)
        items.insert(m, at: to)
        var out = slots
        for (k, i) in range.enumerated() { out[i] = k < items.count ? items[k] : nil }
        return out
    }
}

/// How many rows each section of the strips in one mixer has. A row is a slot or the + row.
struct PluginSlotRows: Equatable {
    /// MIDI FX rows; nil = no strip in this mixer takes MIDI FX (no MIDI FX or instrument
    /// section at all).
    var midi: Int?
    var audio: Int

    /// One channel's needs: its loaded MIDI FX (nil when it takes no instrument) and Audio FX.
    struct Channel: Equatable {
        var midiLoaded: Int?
        var audioLoaded: Int
    }

    /// The rows every strip gets: the most loaded slots of any strip in the section, plus the
    /// + row (which says FULL once all eight are loaded).
    static func uniform(_ channels: [Channel]) -> PluginSlotRows {
        let midiCounts = channels.compactMap(\.midiLoaded)
        let midi: Int? = midiCounts.isEmpty ? nil : (midiCounts.max() ?? 0) + 1
        let audio = (channels.map(\.audioLoaded).max() ?? 0) + 1
        return PluginSlotRows(midi: midi, audio: audio)
    }
}

/// Sizes of the slot stack in one theme (points, before the Classic mixer's scale).
struct PluginSlotMetrics: Equatable {
    var row: Double
    var gap: Double
    var pad: Double
    var sectionGap: Double

    static let classic = PluginSlotMetrics(row: 20, gap: 2, pad: 3, sectionGap: 4)
    static let alternate = PluginSlotMetrics(row: 30, gap: 4, pad: 5, sectionGap: 8)

    /// One section's box: its rows, the gaps between them and its padding.
    func sectionHeight(rows: Int) -> Double {
        let n = max(1, rows)
        return Double(n) * row + Double(n - 1) * gap + 2 * pad
    }

    /// The whole stack: MIDI FX box, the instrument row, the Audio FX box.
    func totalHeight(_ rows: PluginSlotRows) -> Double {
        var h = sectionHeight(rows: rows.audio)
        if let m = rows.midi { h += sectionHeight(rows: m) + sectionGap + (row + 2 * pad) + sectionGap }
        return h
    }

    /// How far one slot travels per place while it is dragged (a row and its gap).
    var pitch: Double { row + gap }
}
