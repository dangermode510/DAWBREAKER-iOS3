// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Toolbar sections in the order they were left (hold a section's header, drag it sideways)
//
// The Tracks area's and the piano roll's function rows are made of folding sections
// (UI/EditorToolbarSection.swift). Holding a section's header and dragging it sideways moves the
// whole section; the others slide over to make room, and the new order is kept for that row
// across launches. The arithmetic is the FX rack's (`RackUnitReorder`, by edge: sections differ
// a lot in width). Pure (Foundation only): tools/toolbarorder/check.sh runs it on Linux.

/// The rows whose sections can be reordered; each keeps its own order.
enum ToolbarRow: String, CaseIterable {
    case tracks, pianoRoll

    /// The sections as they come out of the box, left to right.
    var defaultSections: [String] {
        switch self {
        case .tracks: return ["View", "Tools", "Snap", "Navigate", "Scale"]
        case .pianoRoll: return ["Tools", "Velocity", "Grid", "Scale", "View", "Playback"]
        }
    }

    var storageKey: String { "DAWBREAKER.ToolbarSectionOrder." + rawValue }
}

enum ToolbarSectionOrder {
    /// A saved order made fit for the sections there are now: names no longer used are dropped,
    /// repeats keep their first place, and a section the saved order lacks goes back in right
    /// after the section that comes before it out of the box (first, when none does).
    static func merged(saved: [String], defaults: [String]) -> [String] {
        var out: [String] = []
        for s in saved where defaults.contains(s) && !out.contains(s) { out.append(s) }
        for (i, s) in defaults.enumerated() where !out.contains(s) {
            let before = defaults[..<i].last(where: { out.contains($0) })
            let at = before.flatMap { out.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
            out.insert(s, at: at)
        }
        return out
    }

    /// `order` with `id` taken out and put back at `landing`, its place among the others.
    static func moved(_ order: [String], id: String, landing: Int) -> [String] {
        guard let from = order.firstIndex(of: id) else { return order }
        var out = order
        out.remove(at: from)
        out.insert(id, at: min(max(landing, 0), out.count))
        return out
    }

    /// A fixed stand-in id per place in the row (the plan works on UUIDs).
    static func slotID(_ index: Int) -> UUID { RackUnitReorder.emptyID(index) }

    /// The plan for dragging `id`: each section's room along the row (its width plus the gap).
    /// nil when `id` isn't in the row or a width is missing.
    static func plan(order: [String], lengths: [String: Double], moving id: String) -> TrackReorderPlan? {
        guard let i = order.firstIndex(of: id) else { return nil }
        var widths: [Double] = []
        for s in order { guard let w = lengths[s], w > 0 else { return nil }; widths.append(w) }
        return RackUnitReorder.plan(ids: order.indices.map(slotID), widths: widths, moving: i)
    }

    /// How far each section is shifted while `delta` points of drag are under way.
    static func offsets(_ plan: TrackReorderPlan, order: [String], delta: Double) -> [String: Double] {
        let byID = plan.offsets(delta)
        var out: [String: Double] = [:]
        for (i, s) in order.enumerated() { if let o = byID[slotID(i)], o != 0 { out[s] = o } }
        return out
    }

    /// Past either end the dragged section gives a little (a fifth of the extra), never stops dead.
    static func rubberBand(_ plan: TrackReorderPlan, delta: Double) -> Double {
        let c = plan.clamped(delta)
        return c + (delta - c) * 0.2
    }

    /// Where a drag let go at `delta` leaves the order, and how far the dragged section still is
    /// from its new place (it glides the rest of the way in).
    static func drop(_ plan: TrackReorderPlan, order: [String], delta: Double) -> (order: [String], remainder: Double) {
        let id = order[plan.movingIndex]
        let landing = RackUnitReorder.landing(plan, delta: delta)
        let next = moved(order, id: id, landing: landing)
        let lengths = plan.units.map(\.length)
        let oldStart = plan.units[plan.movingIndex].start
        // Its new start: the room of every section now in front of it.
        let newStart = next.prefix(while: { $0 != id }).reduce(0.0) { sum, s in
            guard let k = order.firstIndex(of: s) else { return sum }
            return sum + lengths[k]
        }
        return (next, oldStart + rubberBand(plan, delta: delta) - newStart)
    }
}
