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

    // MARK: The Editors pane follows the selected track

    /// A region picked on another track would keep the Editors pane on that track
    /// (`editorTrackID`). Selecting a track lets it go, so the editor shows the new track;
    /// when a multi-selection already holds a region on the new track, that one is picked
    /// instead and the set is kept.
    func followEditor(to channelID: UUID) {
        guard let rid = selectedRegionID, let t = project.track(channelID), t.region(rid) == nil else { return }
        if let keep = t.sortedRegions.first(where: { selectedRegionIDs.contains($0.id) }) {
            selectedRegionID = keep.id
        } else {
            selectedRegionID = nil
        }
    }

    /// Where a plug-in lives on its channel.
    enum PluginPlace: Equatable { case instrument, midiFX(Int), audioFX(Int) }

    /// The channel and place of a plug-in instance, or nil if no channel holds it.
    func pluginPlace(_ instanceID: UUID) -> (channelID: UUID, place: PluginPlace)? {
        for c in project.allChannels {
            if c.instrument?.instanceID == instanceID { return (c.id, .instrument) }
            if let s = c.midiRack.slot(withInstance: instanceID) { return (c.id, .midiFX(s.index)) }
            if let s = c.rack.slot(withInstance: instanceID) { return (c.id, .audioFX(s.index)) }
        }
        return nil
    }
}
