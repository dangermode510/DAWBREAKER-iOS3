// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Quick swipe comping (audio take folders)
//
// An audio take folder plays one take at a time; comping makes different parts of the song play
// different takes. Open Comp Takes on a folder (its region menu): every take is a row, and the
// part of each row that plays is lit. Swipe across a row and that stretch plays that take: the
// folder is cut where the swipe starts and ends, the pieces inside take the swiped take, and
// neighbouring pieces that now play the same take join back into one. Every piece keeps all the
// takes (the folder family: pieces whose take lists are the same takes), lined up, so the comp
// can be changed again anywhere at any time. One undo step per swipe.
//
// Pure rules here (tools/swipecomp); the window is Editors/CompTakesView.swift.

enum SwipeComp {
    /// The pieces of `regionID`'s folder on `track` (it and every region holding the same takes),
    /// by start.
    static func family(of regionID: UUID, in track: Track) -> [Region] {
        guard let r = track.region(regionID), r.kind == .audio, r.isTakeFolder else { return [] }
        let ids = r.takes.map(\.id)
        return track.regions
            .filter { $0.kind == .audio && $0.takes.map(\.id) == ids }
            .sorted { $0.startBeats < $1.startBeats }
    }

    /// Which take plays at each stretch of the folder: (start, end, take index) by start.
    static func plays(of regionID: UUID, in track: Track) -> [(start: Double, end: Double, take: Int)] {
        family(of: regionID, in: track).map { ($0.startBeats, $0.endBeats, $0.activeTake) }
    }

    /// Take `k` plays from `a` to `b` (song beats, either order, clamped to the folder). Returns
    /// whether anything changed. Fades stay at the folder's outer edges; joins inside the comp get
    /// the short crossfade the track already gives touching clips.
    @discardableResult
    static func swipe(_ track: inout Track, folder regionID: UUID, take k: Int, from a: Double, to b: Double) -> Bool {
        let pieces = family(of: regionID, in: track)
        guard let first = pieces.first, let last = pieces.last, first.takes.indices.contains(k) else { return false }
        let lo = max(min(a, b), first.startBeats), hi = min(max(a, b), last.endBeats)
        guard hi - lo >= Region.minimumPieceBeats else { return false }
        // Nothing to do when every piece the swipe covers already plays take k.
        guard pieces.contains(where: { $0.activeTake != k && $0.endBeats > lo + 1e-9 && $0.startBeats < hi - 1e-9 }) else { return false }
        var changed = false
        // Cut the pieces the swipe starts and ends inside.
        for cut in [lo, hi] {
            if let i = track.regions.firstIndex(where: { sameFamily($0, first) && $0.startBeats < cut - 1e-9 && $0.endBeats > cut + 1e-9 }),
               splitPiece(&track, at: i, beat: cut) { changed = true }
        }
        // The pieces inside take the swiped take.
        for i in track.regions.indices where sameFamily(track.regions[i], first) {
            let r = track.regions[i]
            guard r.startBeats >= lo - 1e-9, r.endBeats <= hi + 1e-9, r.activeTake != k else { continue }
            track.regions[i].activate(take: k)
            changed = true
        }
        if joinNeighbours(&track, like: first) { changed = true }
        return changed
    }

    /// Whether `r` belongs to the same folder as `piece` (the same takes, in the same order).
    static func sameFamily(_ r: Region, _ piece: Region) -> Bool {
        r.kind == .audio && r.isTakeFolder && r.takes.map(\.id) == piece.takes.map(\.id)
    }

    /// Cuts `track.regions[i]` at song beat `beat` (both pieces keep every take, lined up).
    private static func splitPiece(_ track: inout Track, at i: Int, beat: Double) -> Bool {
        var left = track.regions[i]
        var right = left
        let cut = beat - left.startBeats
        guard cut >= Region.minimumPieceBeats - 1e-9, left.lengthBeats - cut >= Region.minimumPieceBeats - 1e-9 else { return false }
        left.lengthBeats = cut
        left.fadeOutBeats = 0
        right.fadeInBeats = 0
        right.id = UUID()
        right.startBeats = beat
        right.lengthBeats -= cut
        right.advanceContentOffset(by: cut)
        track.regions[i] = left
        track.regions.insert(right, at: i + 1)
        return true
    }

    /// Touching pieces of the folder that play the same take become one piece again.
    private static func joinNeighbours(_ track: inout Track, like piece: Region) -> Bool {
        var joined = false
        var again = true
        while again {
            again = false
            let members = track.regions.indices.filter { sameFamily(track.regions[$0], piece) }
                .sorted { track.regions[$0].startBeats < track.regions[$1].startBeats }
            for (x, y) in zip(members, members.dropFirst()) {
                let l = track.regions[x], r = track.regions[y]
                guard l.activeTake == r.activeTake, abs(l.endBeats - r.startBeats) < 1e-9,
                      abs((l.offsetBeats + l.lengthBeats) - r.offsetBeats) < 1e-9,
                      abs(l.gainDecibels - r.gainDecibels) < 1e-9, l.muted == r.muted else { continue }
                track.regions[x].lengthBeats += r.lengthBeats
                track.regions[x].fadeOutBeats = r.fadeOutBeats
                track.regions.remove(at: y)
                joined = true
                again = true
                break
            }
        }
        return joined
    }
}

extension Session {
    /// The Comp Takes window: which folder it shows.
    struct CompTakesRequest: Identifiable, Equatable {
        let trackID: UUID
        let regionID: UUID
        var id: UUID { regionID }
    }

    func openCompTakes(regionID: UUID, trackID: UUID) {
        guard let r = project.track(trackID)?.region(regionID), r.kind == .audio, r.isTakeFolder else {
            flash("COMP TAKES WORKS ON AN AUDIO TAKE FOLDER"); return
        }
        compTakesRequest = CompTakesRequest(trackID: trackID, regionID: regionID)
    }

    /// A swipe across take `k`'s row from song beat `a` to `b` (snapped to the grid unless `snap`
    /// is off, as for a tap that gives a whole piece to a take): one undo step.
    func swipeComp(trackID: UUID, regionID: UUID, take k: Int, from a: Double, to b: Double, snap: Bool = true) {
        guard var t = project.track(trackID), let piece = t.region(regionID) else { return }
        let lo = snap ? snapBeat(min(a, b)) : min(a, b), hi = snap ? snapBeat(max(a, b)) : max(a, b)
        guard SwipeComp.swipe(&t, folder: regionID, take: k, from: lo, to: hi) else { return }
        let regions = t.regions
        edit("Swipe comp") { $0.update(trackID) { $0.regions = regions } }
        // The window follows the folder even when the piece it was opened on was joined away.
        if t.region(regionID) == nil, let any = t.regions.first(where: { SwipeComp.sameFamily($0, piece) }) {
            compTakesRequest = CompTakesRequest(trackID: trackID, regionID: any.id)
        }
    }
}
