// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Reordering tracks (hold a track header or a mixer strip's name, then drag)
//
// Touch and hold a track, drag it up / down in the Tracks area (or sideways
// in the mixer) and the other tracks make room; let go and the track sits there, in both views.
// A track moves among its own siblings: a top-level track or stack among the top level (a stack
// takes its subtracks with it), a subtrack inside its own stack. One undo step per move.

/// One drag, worked out from the rows as they are on screen. Pure; checked by the self-test.
struct TrackReorderPlan: Equatable {
    struct Row: Equatable {
        let id: UUID
        let parent: UUID?
        /// The row's size along the drag (height in the Tracks area, width in the mixer),
        /// spacing included.
        let length: Double
    }

    /// A sibling and everything under it on screen: it moves, and makes room, as one.
    struct Unit: Equatable {
        let head: UUID
        var ids: [UUID]
        let start: Double
        var length: Double
        var center: Double { start + length / 2 }
    }

    let moving: UUID
    let units: [Unit]
    let movingIndex: Int
    /// Units of very different sizes (the FX rack's faces): the place is decided by the moving
    /// unit's leading edge (or trailing edge, dragged right) passing a neighbour's middle, so a
    /// wide unit can still reach either end. Off (tracks, mixer strips): by its own middle.
    var byEdge = false

    /// nil when `moving` isn't on screen.
    init?(rows: [Row], moving: UUID) {
        guard let row = rows.first(where: { $0.id == moving }) else { return nil }
        let parentOf = Dictionary(rows.map { ($0.id, $0.parent) }, uniquingKeysWith: { a, _ in a })
        let siblingsParent = row.parent
        var units: [Unit] = []
        var pos = 0.0
        for r in rows {
            // The sibling this row belongs to: itself, or the ancestor that is a sibling.
            var head: UUID? = nil
            var current: UUID? = r.id
            var guardSteps = 0
            while let c = current, guardSteps < 64 {
                if parentOf[c] ?? nil == siblingsParent, parentOf.keys.contains(c) { head = c; break }
                current = parentOf[c] ?? nil
                guardSteps += 1
            }
            if let head {
                if let last = units.last, last.head == head {
                    units[units.count - 1].ids.append(r.id)
                    units[units.count - 1].length += r.length
                } else {
                    units.append(Unit(head: head, ids: [r.id], start: pos, length: r.length))
                }
            }
            pos += r.length
        }
        guard let i = units.firstIndex(where: { $0.head == moving }) else { return nil }
        self.moving = moving
        self.units = units
        self.movingIndex = i
    }

    private var movingUnit: Unit { units[movingIndex] }
    private var others: [Unit] { units.enumerated().filter { $0.offset != movingIndex }.map(\.element) }

    /// The drag, kept inside the siblings' span (a subtrack never leaves its stack).
    func clamped(_ delta: Double) -> Double {
        guard let first = units.first, let last = units.last else { return 0 }
        let lo = first.start - movingUnit.start
        let hi = (last.start + last.length) - (movingUnit.start + movingUnit.length)
        return min(max(delta, lo), hi)
    }

    /// Where it would land: its index among the other siblings.
    func targetIndex(_ delta: Double) -> Int {
        if byEdge {
            let d = clamped(delta)
            let edge = d >= 0 ? movingUnit.start + movingUnit.length + d : movingUnit.start + d
            return others.filter { $0.center < edge }.count
        }
        let center = movingUnit.center + clamped(delta)
        // At the clamped far edge the moving row's center can equal a sibling's center.
        // Resolve a midpoint tie in the drag's direction: down/right has passed it,
        // up/left has not. This also lets the first row land after the last one.
        return others.filter { delta > 0 ? $0.center <= center : $0.center < center }.count
    }

    /// The sibling it goes in front of (nil: after the last sibling).
    func before(_ delta: Double) -> UUID? {
        let j = targetIndex(delta), o = others
        return j < o.count ? o[j].head : nil
    }

    /// How far each row on screen is shifted right now: the dragged rows follow the finger, the
    /// siblings it passed slide over by its size to make room.
    func offsets(_ delta: Double) -> [UUID: Double] {
        var out: [UUID: Double] = [:]
        let d = clamped(delta)
        for id in movingUnit.ids { out[id] = d }
        let j = targetIndex(delta)
        for (k, u) in units.enumerated() where k != movingIndex {
            let otherIndex = k < movingIndex ? k : k - 1
            var shift = 0.0
            if j > movingIndex, otherIndex >= movingIndex, otherIndex < j { shift = -movingUnit.length }
            if j < movingIndex, otherIndex >= j, otherIndex < movingIndex { shift = movingUnit.length }
            if shift != 0 { for id in u.ids { out[id] = shift } }
        }
        return out
    }

    /// Nothing would change.
    func isNoMove(_ delta: Double) -> Bool { targetIndex(delta) == movingIndex }
}

// MARK: - Plug-ins side by side: the FX rack's units and Quick Track's cards
//
// Units of different widths dragged sideways along their chain (UI/RackDrawerView.swift's
// ChainUnitGrip). Pure, like the plan itself.

enum RackUnitReorder {
    /// A fixed id for an empty bay (so it can slide like a loaded one).
    static func emptyID(_ index: Int) -> UUID {
        UUID(uuidString: String(format: "DA0B0000-0000-4000-8000-%012d", index)) ?? UUID()
    }

    /// The plan for dragging bay `moving`, from each bay's id and on-screen width. nil: no such bay.
    static func plan(ids: [UUID], widths: [Double], moving: Int) -> TrackReorderPlan? {
        guard ids.indices.contains(moving), ids.count == widths.count else { return nil }
        let rows = zip(ids, widths).map { TrackReorderPlan.Row(id: $0.0, parent: nil, length: $0.1) }
        var plan = TrackReorderPlan(rows: rows, moving: ids[moving])
        plan?.byEdge = true
        return plan
    }

    /// The slot a drag of `delta` points lands in (the rack's own move inserts it there).
    static func landing(_ plan: TrackReorderPlan, delta: Double) -> Int { plan.targetIndex(delta) }

    /// The same place from a finished drag's `before` (the unit it goes in front of; nil = last):
    /// its index among the other units.
    static func landing(_ plan: TrackReorderPlan, before: UUID?) -> Int {
        let others = plan.units.map(\.head).filter { $0 != plan.moving }
        return before.flatMap { others.firstIndex(of: $0) } ?? others.count
    }
}

extension Project {
    /// Moves a track (a stack with its subtracks) in front of `before`, one of its siblings, or
    /// after its last sibling when `before` is nil. False when nothing moved.
    @discardableResult
    mutating func moveTrack(_ id: UUID, before: UUID?) -> Bool {
        guard let from = tracks.firstIndex(where: { $0.id == id }), before != id else { return false }
        let parent = tracks[from].stackParentID
        if let b = before, tracks.first(where: { $0.id == b })?.stackParentID != parent { return false }
        let old = tracks.map(\.id)
        let t = tracks.remove(at: from)
        if let b = before, let at = tracks.firstIndex(where: { $0.id == b }) {
            tracks.insert(t, at: at)
        } else if let lastSibling = tracks.lastIndex(where: { $0.stackParentID == parent && $0.id != id }) {
            // After the last sibling and everything under it.
            var end = lastSibling + 1
            let under = Set(stackDescendantIDs(of: tracks[lastSibling].id))
            while end < tracks.count, under.contains(tracks[end].id) { end += 1 }
            tracks.insert(t, at: end)
        } else {
            tracks.insert(t, at: from)
        }
        // The subtracks follow their main (and keep their own order).
        normalizeStacks()
        return tracks.map(\.id) != old
    }
}

extension Session {
    /// Hold-and-drag reorder (Tracks area or mixer): one undo step, "Move Track".
    func moveTrack(_ id: UUID, before: UUID?) {
        var copy = project
        guard copy.moveTrack(id, before: before) else { return }
        edit("Move Track") { p in _ = p.moveTrack(id, before: before) }
    }

    /// The Tracks area's rows as they are on screen (header + automation lane), for a drag.
    func arrangeReorderRows(automationLaneHeight: Double) -> [TrackReorderPlan.Row] {
        drawnArrangeTracks().map { t in
            TrackReorderPlan.Row(id: t.id, parent: t.stackParentID,
                                 length: t.laneHeight + 2 + (automationView ? automationLaneHeight + 2 : 0))
        }
    }

    /// The mixer's track strips, left to right, each `stripLength` wide (spacing included).
    func mixerReorderRows(stripLength: Double) -> [TrackReorderPlan.Row] {
        project.mixerTracks.map { TrackReorderPlan.Row(id: $0.id, parent: $0.stackParentID, length: stripLength) }
    }
}
