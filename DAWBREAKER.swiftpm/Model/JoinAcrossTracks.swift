// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - ⌘J Join: the rules (Model/Session+JoinRegions.swift does the work)
//
// ⌘J in the Tracks area joins the selected regions into one. On one track it is the region
// menu's Join (Model/Session+Arrangement.swift › joinRegions). Picked on several tracks, the
// joined region lands on the top one of them: MIDI regions merge their notes as heard; audio
// regions are rendered track by track (each before its plug-ins) and mixed into one file, mono
// or stereo as asked. Pure (no UIKit) so tools/joinregions/check.sh runs it on Linux.

enum JoinAcrossTracks {
    /// One track's part of the join: its index in the song and its picked regions.
    struct Group: Equatable {
        var trackID: UUID
        var trackIndex: Int
        var regionIDs: [UUID]
    }

    /// What ⌘J does with what is picked.
    enum Plan: Equatable {
        /// Nothing (or one region with nothing stacked on it): say what to pick.
        case nothing
        /// Every region on one track: the region menu's Join.
        case oneTrack(UUID)
        /// MIDI from several tracks: one region on `target` with every note.
        case midi(target: UUID)
        /// Audio from several tracks: ask mono or stereo, then render onto `target`.
        case audio(target: UUID)
        /// MIDI and audio picked together: can't be one region.
        case mixedKinds
    }

    /// The picked regions grouped by track, tracks in song order, regions in time order.
    /// `picked`: every (track index, track ID, region ID, region start) that is picked.
    static func groups(_ picked: [(trackIndex: Int, trackID: UUID, regionID: UUID, start: Double)]) -> [Group] {
        var byTrack: [UUID: Group] = [:]
        for p in picked.sorted(by: { ($0.trackIndex, $0.start) < ($1.trackIndex, $1.start) }) {
            byTrack[p.trackID, default: Group(trackID: p.trackID, trackIndex: p.trackIndex, regionIDs: [])].regionIDs.append(p.regionID)
        }
        return byTrack.values.sorted { $0.trackIndex < $1.trackIndex }
    }

    static func plan(_ groups: [Group], kinds: Set<RegionKind>) -> Plan {
        guard let top = groups.first else { return .nothing }
        if groups.count == 1 { return .oneTrack(top.trackID) }
        guard kinds.count == 1, let kind = kinds.first else { return .mixedKinds }
        return kind == .midi ? .midi(target: top.trackID) : .audio(target: top.trackID)
    }

    /// The mixdown of every track's render, `frames` long (shorter renders are padded with
    /// silence). Stereo: lefts summed, rights summed. Mono: each track's (L + R) / 2, summed, on
    /// both sides (written as one channel).
    static func mixdown(_ renders: [(left: [Float], right: [Float])], frames: Int, mono: Bool) -> (left: [Float], right: [Float]) {
        var l = [Float](repeating: 0, count: max(0, frames)), r = l
        for t in renders {
            let n = min(frames, t.left.count, t.right.count)
            for i in 0..<n {
                if mono {
                    let m = (t.left[i] + t.right[i]) * 0.5
                    l[i] += m
                } else {
                    l[i] += t.left[i]
                    r[i] += t.right[i]
                }
            }
        }
        return mono ? (l, l) : (l, r)
    }
}
