// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Track ↔ region selection (Settings › App › General)
//
//   Select Regions on Track Selection  (on)  tapping a track header selects every region on it.
//                                      (off) the header selects the track only; a region picked
//                                            on another track is let go.
//   Select Track on Region Selection   (on)  picking a region selects its track too.
//                                      (off) the track selection stays; the Editors pane still
//                                            follows the picked region (`editorTrackID`).

extension Session {
    /// A tap on a track header in the Tracks area.
    func selectTrackFromHeader(_ id: UUID) {
        select(id)
        guard let t = project.track(id) else { return }
        guard AppSettings.shared.selectRegionsOnTrackSelection else {
            if let rid = selectedRegionID, t.region(rid) == nil { selectedRegionID = nil }
            return
        }
        let ids = t.sortedRegions.map(\.id)
        guard let first = ids.first else { selectedRegionID = nil; return }
        if ids.count > 1 { selectedRegionIDs = Set(ids) }      // the set first: picking one keeps a set that holds it
        selectedRegionID = first
    }

    /// A region on `trackID` was picked (tap, drag, rubber band).
    func selectTrackForRegion(_ trackID: UUID) {
        guard AppSettings.shared.selectTrackOnRegionSelection, selectedChannelID != trackID else { return }
        select(trackID)
    }

    /// The track the Editors pane shows: the picked region's track, else the selected track.
    var editorTrackID: UUID? {
        if let rid = selectedRegionID, let t = project.tracks.first(where: { $0.region(rid) != nil }) { return t.id }
        return selectedChannelID
    }
}
