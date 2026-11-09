// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Track stacks as folders in the mixer (Logic Pro for iPad)
//
// Every track stack in the Tracks area (Folder Stack, Summing Stack, a sequencer stack, the
// Drum Buss) is a folder in the mixer too. The main's strip comes first with a disclosure arrow
// on its name plate; its subtracks' strips follow it. A band in the main's colour runs over the
// top of the folder's strips, one band per level for stacks inside stacks, so where a folder
// starts and ends reads at a glance. Closing the arrow hides the subtracks' strips and opening
// it brings them back; it is the same open / closed state as the chevron on the main's track
// header, so the Tracks area and the mixer always agree (one undo step, "Collapse stack").
//
// The rules here are pure (checked by tools/mixerfolders/check.sh); the strips draw them in
// UI/MixerFolderRail.swift for the Classic mixer and the Alternate / Glass mixer.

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
        return rows.filter { r in !map.ancestors(of: r.id).contains { map.closed.contains($0) } }.map(\.id)
    }

    /// The folders a strip is drawn in, outermost first: every stack it sits in, then its own
    /// folder when it is a main.
    static func chain(of id: UUID, in rows: [MixerFolderRow]) -> [UUID] {
        Lookup(rows).chain(of: id)
    }

    /// The band levels over every strip on show (index 0 = the outermost folder).
    static func bands(_ rows: [MixerFolderRow]) -> [UUID: [MixerFolderBand]] { layout(rows).bands }

    /// Everything a mixer redraw needs in one pass: the bands over every strip on show and the
    /// rail depth they all share.
    static func layout(_ rows: [MixerFolderRow]) -> (bands: [UUID: [MixerFolderBand]], depth: Int) {
        let map = Lookup(rows)
        var ids: [UUID] = [], chains: [[UUID]] = []
        ids.reserveCapacity(rows.count); chains.reserveCapacity(rows.count)
        for r in rows {
            let above = map.ancestors(of: r.id)
            if above.contains(where: { map.closed.contains($0) }) { continue }
            ids.append(r.id)
            var c = Array(above.reversed())
            if map.mains.contains(r.id) { c.append(r.id) }
            chains.append(c)
        }
        var out: [UUID: [MixerFolderBand]] = [:]
        out.reserveCapacity(ids.count)
        var deepest = 0
        for (k, id) in ids.enumerated() {
            let c = chains[k]
            deepest = max(deepest, c.count)
            if c.isEmpty { out[id] = []; continue }
            out[id] = c.enumerated().map { level, main in
                let before = k > 0 && chains[k - 1].count > level && chains[k - 1][level] == main
                let after = k + 1 < chains.count && chains[k + 1].count > level && chains[k + 1][level] == main
                return MixerFolderBand(main: main, starts: !before, ends: !after)
            }
        }
        return (out, deepest)
    }

    /// How many band levels the mixer shows: every strip gets the same rail height, so the
    /// strips (and the master beside them) stay lined up. 0 = no folders, no rail.
    static func depth(_ rows: [MixerFolderRow]) -> Int {
        let map = Lookup(rows)
        var deepest = 0
        for r in rows {
            let above = map.ancestors(of: r.id)
            if above.contains(where: { map.closed.contains($0) }) { continue }
            deepest = max(deepest, above.count + (map.mains.contains(r.id) ? 1 : 0))
        }
        return deepest
    }

    /// The rail's height for `depth` levels of `level` points with `gap` between and under them.
    static func railHeight(depth: Int, level: Double, gap: Double) -> Double {
        depth == 0 ? 0 : Double(depth) * (level + gap)
    }

    /// The rows looked up by id once (a redraw of a 200-track mixer stays well under 1 % of a core).
    private struct Lookup {
        var parentOf: [UUID: UUID] = [:]
        var known: Set<UUID> = []
        var mains: Set<UUID> = []
        var closed: Set<UUID> = []

        init(_ rows: [MixerFolderRow]) {
            parentOf.reserveCapacity(rows.count)
            for r in rows where !known.contains(r.id) {
                known.insert(r.id)
                if let p = r.parent { parentOf[r.id] = p }
                if r.isMain { mains.insert(r.id); if r.collapsed { closed.insert(r.id) } }
            }
        }

        /// The mains above a track, nearest first (loops and missing mains are cut).
        func ancestors(of id: UUID) -> [UUID] {
            var out: [UUID] = []
            var current = parentOf[id]
            while let p = current, p != id, known.contains(p), !out.contains(p) {
                out.append(p)
                current = parentOf[p]
            }
            return out
        }

        func chain(of id: UUID) -> [UUID] {
            var out = Array(ancestors(of: id).reversed())
            if mains.contains(id) { out.append(id) }
            return out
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
    var mixerTracks: [Track] {
        let shown = Set(MixerFolders.shown(mixerFolderRows))
        return tracks.filter { shown.contains($0.id) }
    }
}
