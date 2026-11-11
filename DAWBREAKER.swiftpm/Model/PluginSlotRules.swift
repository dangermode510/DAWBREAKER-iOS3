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
        return packed(slots, range: range, items)
    }

    /// `slots` with `item` put in at position `at` among the loaded entries in `range` (clamped:
    /// past the end = last), packed as in `moved`. A range that runs to the end of `slots` (Audio
    /// FX, MIDI FX: no limit) grows by one when it is full. nil: a full range with an end (the
    /// Efx Rack's bays), or a range not inside `slots`.
    static func inserted<T>(_ slots: [T?], range: Range<Int>, item: T, at: Int) -> [T?]? {
        guard range.lowerBound >= 0, range.upperBound <= slots.count else { return nil }
        var items = range.compactMap { slots[$0] }
        var out = slots, room = range
        if items.count >= range.count {
            guard range.upperBound == slots.count else { return nil }
            out.append(nil)
            room = range.lowerBound..<out.count
        }
        items.insert(item, at: min(max(0, at), items.count))
        return packed(out, range: room, items)
    }

    /// `slots` without the loaded entry at position `at` in `range`, packed, and that entry.
    static func removed<T>(_ slots: [T?], range: Range<Int>, at: Int) -> (slots: [T?], item: T)? {
        guard range.lowerBound >= 0, range.upperBound <= slots.count else { return nil }
        var items = range.compactMap { slots[$0] }
        guard items.indices.contains(at) else { return nil }
        let item = items.remove(at: at)
        return (packed(slots, range: range, items), item)
    }

    /// `items` written into `range` from its start, the rest of `range` empty.
    private static func packed<T>(_ slots: [T?], range: Range<Int>, _ items: [T]) -> [T?] {
        var out = slots
        for (k, i) in range.enumerated() { out[i] = k < items.count ? items[k] : nil }
        return out
    }
}

// MARK: - Dragging a slot onto another strip (Logic's channel strip drag)
//
// Hold a slot, then drag it: inside its own box it slides up or down (the move above); over the
// same kind of box on another strip it goes in there, between the slots nearest the finger.
// Letting go MOVES it (it leaves the strip it came from); with Shift or ⌥ held at release it
// COPIES (a fresh instance with the same settings; the original stays). Shift-letting-go inside
// its own box copies it there too. Audio FX only onto Audio FX, MIDI FX only onto MIDI FX.

enum PluginSlotDrop {
    enum Section: Equatable { case midiFX, audioFX }

    /// The landing place under the finger: `position` = how many loaded slots go before it.
    struct Spot: Equatable {
        var track: UUID
        var section: Section
        var position: Int
    }

    /// What a box under the finger says to the slot held over it.
    enum Verdict: Equatable {
        case accepts
        case refuses(String)
    }

    /// The place between slots nearest `y` (content points from the top of the box) in a box
    /// holding `loaded` slots: 0 = above the first, `loaded` = after the last.
    static func position(y: Double, metrics: PluginSlotMetrics, loaded: Int) -> Int {
        guard metrics.pitch > 0 else { return 0 }
        let k = ((y - metrics.pad + metrics.gap / 2) / metrics.pitch).rounded()
        guard k.isFinite else { return 0 }
        return min(max(0, Int(k)), max(0, loaded))
    }

    /// Whether a box takes the slot. Audio FX and MIDI FX have no limit, so only the kind of
    /// channel can refuse it.
    static func verdict(section: Section, takesPlugins: Bool, takesMidi: Bool) -> Verdict {
        guard takesPlugins else { return .refuses("NO PLUG-INS") }
        if section == .midiFX, !takesMidi { return .refuses("MIDI TRACKS ONLY") }
        return .accepts
    }

    /// A move inside its own chain from position `from` to the place `insertAt` (counted with
    /// the moving slot still in): the chain position it ends at, nil when it stays put.
    static func movedPosition(from: Int, insertAt: Int) -> Int? {
        let to = insertAt > from ? insertAt - 1 : insertAt
        return to == from ? nil : to
    }

    /// The other way round: a slot from chain position `from` that lands at `landing` among the
    /// other slots (a Quick Track card's drag) goes in at this place, counted with it still in.
    static func insertAt(from: Int, landing: Int) -> Int { landing < from ? landing : landing + 1 }
}

// MARK: - Quick Track cards: their widths along the row (UI/QuickTrackView.swift)
//
// A card is as wide as its controls need; the drag that reorders cards by their header plans
// with these same widths, so the cards it passes slide over by exactly the dragged card's room.

enum QuickCardMetrics {
    /// Space between cards in the row.
    static let spacing: Double = 12
    /// The ▼ ▲ Record MIDI to Track Here mark after a MIDI FX card.
    static let recordMark: Double = 10

    /// A card's width with `controls` knobs on it.
    static func width(controls: Int) -> Double { Double(max(170, controls * 54 + 24)) }

    /// How much of the row the card takes (its gap after it, and the record mark with its gap).
    static func pitch(controls: Int, recordMark mark: Bool = false) -> Double {
        width(controls: controls) + spacing + (mark ? recordMark + spacing : 0)
    }

    // Logic's hold-and-drag: while a card is dragged, every card of its section (MIDI FX or
    // Audio FX) folds to a name tile, so the whole section fits under the finger.

    /// A folded card's width.
    static let tileWidth: Double = 120

    /// Seconds a card's header is held before it can be dragged (the card menu opens at 0.5).
    static let hold: Double = 0.3

    /// A folded card's room in the row (gap, and the record mark with its gap).
    static func tilePitch(recordMark mark: Bool = false) -> Double {
        tileWidth + spacing + (mark ? recordMark + spacing : 0)
    }

    /// Where the folded tiles sit while card `moving` is dragged. The section keeps its open
    /// width (the row never shrinks, so its scroll never jumps); the tiles are pushed in by
    /// `pad` so the dragged tile sits where its card was, as far as the section allows.
    /// `shift`: how far the dragged tile's middle is from the finger's start (added to the drag).
    struct Fold: Equatable {
        let pad: Double
        let width: Double
        let shift: Double
    }

    /// `controls` and `marks` per card in chain order (nil: no such card).
    static func fold(controls: [Int], marks: [Bool], moving k: Int) -> Fold? {
        guard controls.indices.contains(k), controls.count == marks.count else { return nil }
        let open = controls.indices.map { pitch(controls: controls[$0], recordMark: marks[$0]) }
        let tiles = marks.map { tilePitch(recordMark: $0) }
        let width = open.reduce(0, +) - spacing
        let tilesWidth = tiles.reduce(0, +) - spacing
        let openMiddle = open[..<k].reduce(0, +) + self.width(controls: controls[k]) / 2
        let tileMiddle = tiles[..<k].reduce(0, +) + tileWidth / 2
        let pad = min(max(openMiddle - tileMiddle, 0), max(width - tilesWidth, 0))
        return Fold(pad: pad, width: width, shift: openMiddle - (pad + tileMiddle))
    }
}

/// How many rows each section of the strips in one mixer has. A row is a slot or the + row.
struct PluginSlotRows: Equatable {
    /// MIDI FX rows; nil = no strip in this mixer takes MIDI FX (no MIDI FX section at all).
    var midi: Int?
    var audio: Int
    /// Some strip here is an audio track: its Input slot sits where a software instrument
    /// track's Instrument slot does (Logic's Input / Instrument slot), above the Audio FX.
    var input = false

    /// The Instrument / Input row: on every strip whenever a strip here has either.
    var sourceRow: Bool { midi != nil || input }

    /// One channel's needs: its loaded MIDI FX (nil when it takes no instrument), Audio FX, and
    /// whether it has an Input slot (audio tracks).
    struct Channel: Equatable {
        var midiLoaded: Int?
        var audioLoaded: Int
        var input = false
    }

    /// The rows every strip gets: the most loaded slots of any strip in the section, plus the
    /// + row (which says FULL once all eight are loaded).
    static func uniform(_ channels: [Channel]) -> PluginSlotRows {
        let midiCounts = channels.compactMap(\.midiLoaded)
        let midi: Int? = midiCounts.isEmpty ? nil : (midiCounts.max() ?? 0) + 1
        let audio = (channels.map(\.audioLoaded).max() ?? 0) + 1
        return PluginSlotRows(midi: midi, audio: audio, input: channels.contains { $0.input })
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

    /// The whole stack: MIDI FX box, the Instrument / Input row, the Audio FX box.
    func totalHeight(_ rows: PluginSlotRows) -> Double {
        var h = sectionHeight(rows: rows.audio)
        if let m = rows.midi { h += sectionHeight(rows: m) + sectionGap }
        if rows.sourceRow { h += sourceRowHeight + sectionGap }
        return h
    }

    /// The Instrument / Input row's box.
    var sourceRowHeight: Double { row + 2 * pad }

    /// How far one slot travels per place while it is dragged (a row and its gap).
    var pitch: Double { row + gap }
}
