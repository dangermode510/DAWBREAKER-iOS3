// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - A track stack opening and closing in the Tracks area
//
//   The fold key on a stack main's header (UI/StackFoldViews.swift) opens and closes its
//   subtracks. While they move they are one block that drops down from behind the main and
//   slides back up behind it: every row of the block moves by the same amount, only the part
//   below the main's bottom edge is drawn, and the rows under the stack glide with the block's
//   bottom edge. A second press while it moves turns it round from where it is.
//
//   The model (`Track.stackCollapsed`, `Project.arrangeTracks`) changes at once, so hit testing,
//   scrolling and selection never wait for the motion. Only the drawing lags: the rows of a
//   stack that is moving stay drawn (`foldRows`) until the move has settled, each with its
//   place in the block (`foldPlaces`).

/// Where a moving row sits in its stack's block, in points measured from the main's bottom edge.
struct StackFoldPlace: Equatable {
    /// Where the row is heading: shown (the stack opening) or hidden (closing).
    var open: Bool
    /// The block's rows above this one (each row's lane, automation lane and gaps).
    var before: Double
    /// The whole block.
    var block: Double

    /// The row's offset from its laid-out slot at `shown` (0 closed … 1 open): the block moves
    /// as one piece, its bottom edge on the main's bottom edge when closed.
    func offset(shown s: Double) -> Double { (before - block) * (1 - s) }

    /// The part of the row that may be drawn at `shown`, from the row's slot top: everything at or
    /// below the main's bottom edge and above the block's bottom edge.
    func window(shown s: Double) -> (top: Double, bottom: Double) { (-before * s, (block - before) * s) }
}

/// The stacks moving now (Session.stackFold). Read by the Tracks area's rows only; not
/// published: `Session.foldStack` sends one change when a move starts and one when it settles.
final class StackFoldBox {
    /// The mains whose subtracks are moving.
    var moving: Set<UUID> = []
    /// Bumped on every press, so only the last press's settle ends the move.
    var serial: [UUID: Int] = [:]
    /// When the last stack started moving (system uptime), for the Tracks area's transaction
    /// filter (`Motion.isStackFold`).
    static var pressedAt: TimeInterval = -1
    static var moving: Bool { pressedAt >= 0 && ProcessInfo.processInfo.systemUptime - pressedAt < MotionSpec.stackFoldSettle }
}

/// What the stacks above one track say about it while stacks move.
struct StackFoldLineage {
    /// A closed stack above it (moving or not): it is heading for hidden.
    var closed = false
    /// A closed stack above it that is not moving: it is not drawn at all.
    var closedStill = false
    /// The outermost moving stack above it: the block it moves with.
    var block: UUID? = nil
}

extension Project {
    /// Every track's lineage, from one pass: a track's lineage is its main's plus its main.
    /// (`stackAncestorIDs` per track searched the list at every step: 1 ms on 1,000 tracks.)
    func foldLineage(moving: Set<UUID>) -> [UUID: StackFoldLineage] {
        var at: [UUID: Int] = [:]
        at.reserveCapacity(tracks.count)
        for (i, t) in tracks.enumerated() { at[t.id] = i }
        var out: [UUID: StackFoldLineage] = [:]
        out.reserveCapacity(tracks.count)
        func lineage(_ id: UUID, _ depth: Int) -> StackFoldLineage {
            if let known = out[id] { return known }
            var l = StackFoldLineage()
            // Depth stops a broken (looping) stack chain; normalizeStacks never leaves one.
            if depth < 64, let i = at[id], let pid = tracks[i].stackParentID, pid != id, let j = at[pid], tracks[j].isStackMain {
                let main = tracks[j]
                let above = lineage(pid, depth + 1)
                l.closed = above.closed || main.stackCollapsed
                l.closedStill = above.closedStill || (main.stackCollapsed && !moving.contains(pid))
                l.block = above.block ?? (moving.contains(pid) ? pid : nil)
            }
            out[id] = l
            return l
        }
        for t in tracks { _ = lineage(t.id, 0) }
        return out
    }

    /// The tracks the Tracks area draws while the stacks in `moving` open or close: every track it
    /// shows, plus the subtracks hidden only by a stack that is moving (still sliding). In track
    /// order. With nothing moving this is `arrangeTracks`.
    func foldRows(moving: Set<UUID>, lineage known: [UUID: StackFoldLineage]? = nil) -> [Track] {
        guard !moving.isEmpty else { return arrangeTracks }
        let lineage = known ?? foldLineage(moving: moving)
        return tracks.filter { !(lineage[$0.id]?.closedStill ?? false) }
    }

    /// The place of every drawn row inside a moving stack (`rows` from `foldRows`, at their drawn
    /// heights). `unit` is a row's full height: lane, automation lane and the gaps under them.
    /// A row belongs to the outermost moving stack it sits in. Pass `lineage` from `foldRows`'s
    /// call to work it out once.
    func foldPlaces(rows: [Track], moving: Set<UUID>, lineage known: [UUID: StackFoldLineage]? = nil,
                    unit: (Track) -> Double) -> [UUID: StackFoldPlace] {
        guard !moving.isEmpty else { return [:] }
        let lineage = known ?? foldLineage(moving: moving)
        var blocks: [UUID: Double] = [:]
        for t in rows { if let m = lineage[t.id]?.block { blocks[m, default: 0] += unit(t) } }
        var out: [UUID: StackFoldPlace] = [:]
        var above: [UUID: Double] = [:]
        for t in rows {
            guard let l = lineage[t.id], let m = l.block else { continue }
            let before = above[m, default: 0]
            out[t.id] = StackFoldPlace(open: !l.closed, before: before, block: blocks[m] ?? 0)
            above[m] = before + unit(t)
        }
        return out
    }
}

/// R STACK FOLD (Settings › General › Self-Test, and tools/trackstack on Linux): the block's
/// arithmetic and which rows stay drawn while a stack moves.
enum StackFoldSelfTest {
    static func failures() -> [String] {
        var f: [String] = []
        func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-9 }

        // A block of three 40 pt rows (with a 2 pt gap each).
        let rows = [0.0, 42, 84].map { StackFoldPlace(open: true, before: $0, block: 126) }
        for s in [0.0, 0.25, 0.5, 0.8, 1] {
            // One piece: each row's drawn top is its slot top plus its offset, and the slots of a
            // VStack sit at before × shown (their heights scale with shown).
            let tops = rows.map { $0.before * s + $0.offset(shown: s) }
            for (i, r) in rows.enumerated() where !near(tops[i] - tops[0], r.before) {
                f.append("R STACK FOLD: rows must move as one block (row \(i) at \(s))")
            }
            // The block's bottom edge is the bottom of what is laid out.
            if !near(tops[2] + 42, 126 * s) { f.append("R STACK FOLD: the block's bottom must ride the laid-out bottom at \(s)") }
            // Every row's window starts at the main's bottom edge and ends at the block's bottom.
            for r in rows {
                let w = r.window(shown: s)
                if !near(r.before * s + w.top, 0) || !near(r.before * s + w.bottom, 126 * s) {
                    f.append("R STACK FOLD: only the part under the main may be drawn (\(s))")
                }
            }
        }
        if !near(rows[0].offset(shown: 1), 0) || !near(rows[2].offset(shown: 1), 0) { f.append("R STACK FOLD: open rows sit in their slots") }

        // Which rows stay drawn: MAIN › A, INNER › B (INNER collapsed), C; OTHER after.
        var p = Project()
        func track(_ name: String, main: TrackStackKind? = nil, parent: UUID? = nil) -> Track {
            var t = Track(name: name, kind: main == nil ? .midi : .bus)
            t.stackKind = main
            t.stackParentID = parent
            return t
        }
        let main = track("MAIN", main: .summing)
        let a = track("A", parent: main.id)
        var inner = track("INNER", main: .folder, parent: main.id)
        inner.stackCollapsed = true
        let b = track("B", parent: inner.id)
        let c = track("C", parent: main.id)
        let other = track("OTHER")
        p.tracks = [main, a, inner, b, c, other]
        var closed = p
        closed.tracks[0].stackCollapsed = true
        let ids = { (ts: [Track]) in ts.map(\.name) }
        if ids(closed.foldRows(moving: [])) != ["MAIN", "OTHER"] { f.append("R STACK FOLD: at rest a closed stack draws only its main") }
        if ids(closed.foldRows(moving: [main.id])) != ["MAIN", "A", "INNER", "C", "OTHER"] {
            f.append("R STACK FOLD: a moving stack keeps its rows drawn, not a closed stack inside it (\(ids(closed.foldRows(moving: [main.id]))))")
        }
        let rowsNow = closed.foldRows(moving: [main.id])
        let places = closed.foldPlaces(rows: rowsNow, moving: [main.id]) { _ in 50 }
        if places[main.id] != nil || places[other.id] != nil { f.append("R STACK FOLD: the main and the tracks under the stack are not in the block") }
        if places[a.id] != StackFoldPlace(open: false, before: 0, block: 150)
            || places[inner.id] != StackFoldPlace(open: false, before: 50, block: 150)
            || places[c.id] != StackFoldPlace(open: false, before: 100, block: 150) {
            f.append("R STACK FOLD: block places wrong (\(places))")
        }
        let opening = p.foldPlaces(rows: p.foldRows(moving: [main.id]), moving: [main.id]) { _ in 50 }
        if opening[a.id]?.open != true { f.append("R STACK FOLD: an opening stack's rows head for shown") }
        return f
    }
}
