// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Track stacks as folders in the mixer
//
// Every track stack in the Tracks area (Folder Stack, Summing Stack, a sequencer stack, the
// Drum Buss) is a folder in the mixer too. The main's strip comes first with a disclosure arrow
// on its name plate; its subtracks' strips follow it. A band in the main's colour runs over the
// top of the folder's strips, one band per level for stacks inside stacks, so where a folder
// starts and ends reads at a glance. Closing the folder hides the subtracks' strips and opening
// it brings them back; it is the same open / closed state as the fold key on the main's track
// header, so the Tracks area and the mixer always agree (one undo step, "Collapse stack").
//
// The rules here are pure (checked by tools/mixerfolders/check.sh); the strips draw them in
// UI/MixerFolderRail.swift over the mixer's strips.

/// One track as the mixer's folder rules see it.
struct MixerFolderRow: Equatable {
    let id: UUID
    /// The stack it sits in (its main), nil at the top level.
    let parent: UUID?
    /// It is a stack's main (a folder).
    let isMain: Bool
    /// On a main: its folder is closed.
    let collapsed: Bool
}

/// One level of the band over a strip: the folder (by its main) and whether the strip opens or
/// closes it, so separate folders side by side never run together.
struct MixerFolderBand: Equatable {
    let main: UUID
    /// The folder's first strip (its main).
    let starts: Bool
    /// The folder's last strip on show.
    let ends: Bool
}

enum MixerFolders {
    /// The strips on show, left to right: a closed folder hides everything inside it.
    static func shown(_ rows: [MixerFolderRow]) -> [UUID] {
        let map = Lookup(rows)
        var out: [UUID] = []
        out.reserveCapacity(rows.count)
        for k in rows.indices where !map.hidden(k) { out.append(rows[k].id) }
        return out
    }

    /// The folders a strip is drawn in, outermost first: every stack it sits in, then its own
    /// folder when it is a main.
    static func chain(of id: UUID, in rows: [MixerFolderRow]) -> [UUID] {
        let map = Lookup(rows)
        guard let i = map.first[id] else { return [] }
        var out = map.ancestors(i).reversed().map { rows[$0].id }
        if map.isMain[i] { out.append(id) }
        return out
    }

    /// The band levels over every strip on show (index 0 = the outermost folder).
    static func bands(_ rows: [MixerFolderRow]) -> [UUID: [MixerFolderBand]] { layout(rows).bands }

    /// Everything a mixer redraw needs in one pass: the bands over every strip on show and the
    /// rail depth they all share.
    static func layout(_ rows: [MixerFolderRow]) -> (bands: [UUID: [MixerFolderBand]], depth: Int) {
        let map = Lookup(rows)
        // Each shown row's chain (row indices of its folders' mains, outermost first), flat:
        // chain k is `flat[starts[k] ..< starts[k + 1]]`.
        var shown: [Int] = [], starts: [Int] = [0], flat: [Int] = []
        shown.reserveCapacity(rows.count); starts.reserveCapacity(rows.count + 1)
        for k in rows.indices {
            let i = map.head[k], s0 = flat.count
            map.appendAncestors(i, to: &flat)
            if flat[s0...].contains(where: { map.closed[$0] }) { flat.removeSubrange(s0...); continue }
            flat[s0...].reverse()
            if map.isMain[i] { flat.append(i) }
            shown.append(k)
            starts.append(flat.count)
        }
        func level(_ k: Int, _ l: Int) -> Int? {
            guard k >= 0, k < shown.count, starts[k] + l < starts[k + 1] else { return nil }
            return flat[starts[k] + l]
        }
        var out: [UUID: [MixerFolderBand]] = [:]
        out.reserveCapacity(shown.count)
        var deepest = 0
        for (k, row) in shown.enumerated() {
            let n = starts[k + 1] - starts[k]
            deepest = max(deepest, n)
            var bands: [MixerFolderBand] = []
            bands.reserveCapacity(n)
            for l in 0..<n {
                let main = flat[starts[k] + l]
                bands.append(MixerFolderBand(main: rows[main].id, starts: level(k - 1, l) != main, ends: level(k + 1, l) != main))
            }
            out[rows[row].id] = bands
        }
        return (out, deepest)
    }

    /// How many band levels the mixer shows: every strip gets the same rail height, so the
    /// strips (and the master beside them) stay lined up. 0 = no folders, no rail.
    static func depth(_ rows: [MixerFolderRow]) -> Int {
        let map = Lookup(rows)
        var deepest = 0
        for k in rows.indices where !map.hidden(k) {
            let i = map.head[k]
            deepest = max(deepest, map.ancestors(i).count + (map.isMain[i] ? 1 : 0))
        }
        return deepest
    }

    /// The rail's height for `depth` levels of `level` points with `gap` between and under them.
    static func railHeight(depth: Int, level: Double, gap: Double) -> Double {
        depth == 0 ? 0 : Double(depth) * (level + gap)
    }

    /// The rows looked up by id once, then walked by index (no hashing or set per row: a redraw
    /// of a 200-track mixer stays well under 0.5 % of a core). A repeated id counts as its first
    /// row; a parent that is not a row, or a loop, ends the walk up.
    private struct Lookup {
        /// Each id's first row.
        let first: [UUID: Int]
        /// Each row's first row of its id (itself unless the id repeats).
        let head: [Int]
        /// Row index of each row's parent (by the first row of its id), -1 at the top level.
        let parent: [Int]
        let isMain: [Bool]
        let closed: [Bool]

        init(_ rows: [MixerFolderRow]) {
            var first: [UUID: Int] = [:]
            first.reserveCapacity(rows.count)
            for (k, r) in rows.enumerated() where first[r.id] == nil { first[r.id] = k }
            self.first = first
            head = rows.indices.map { first[rows[$0].id] ?? $0 }
            parent = rows.map { r in r.parent.flatMap { first[$0] } ?? -1 }
            isMain = rows.map(\.isMain)
            closed = rows.map { $0.isMain && $0.collapsed }
        }

        /// The mains above row `i`, nearest first (loops and missing mains are cut).
        func ancestors(_ i: Int) -> [Int] {
            var out: [Int] = []
            appendAncestors(i, to: &out)
            return out
        }

        /// `ancestors(i)` added to the end of `out` (no array of its own).
        func appendAncestors(_ i: Int, to out: inout [Int]) {
            let s0 = out.count
            var p = parent[i]
            while p >= 0, p != i, !out[s0...].contains(p) {
                out.append(p)
                p = parent[p]
            }
        }

        /// Row `k` sits inside a closed folder (any main above it, by the first row of its id).
        func hidden(_ k: Int) -> Bool {
            let i = head[k]
            var p = parent[i], steps = 0
            // `steps` ends a loop above the row: the walk has then seen every main above it.
            while p >= 0, p != i, steps < parent.count {
                if closed[p] { return true }
                p = parent[p]; steps += 1
            }
            return false
        }
    }
}

extension Project {
    /// The tracks as the mixer's folder rules see them.
    var mixerFolderRows: [MixerFolderRow] {
        tracks.map { MixerFolderRow(id: $0.id, parent: $0.stackParentID, isMain: $0.isStackMain, collapsed: $0.stackCollapsed) }
    }

    /// The mixer's track strips, left to right: the same tracks the Tracks area shows (a closed
    /// folder hides its subtracks in both).
    var mixerTracks: [Track] { mixerTracks(mixerFolderRows) }

    /// `mixerTracks` from rows already made (`mixerFolderRows`).
    func mixerTracks(_ rows: [MixerFolderRow]) -> [Track] {
        let shown = Set(MixerFolders.shown(rows))
        return tracks.filter { shown.contains($0.id) }
    }
}
