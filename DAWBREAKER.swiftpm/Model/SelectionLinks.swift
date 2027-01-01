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
        retireRollFocus()
        tracksMarquee = nil
        inspectorPage = .track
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

    /// A region on `trackID` was picked (tap, drag, rubber band). `bringWindows` false when the
    /// pick is part of clips picked together across tracks: the focus moves and every pop-up
    /// window is put away. A later plain pick on one track brings its windows back.
    func selectTrackForRegion(_ trackID: UUID, bringWindows: Bool = true, preserveArrangeViewport: Bool = false) {
        arrangeScroll.preservesSelectionViewport = preserveArrangeViewport
        if preserveArrangeViewport { arrangeFollowPause.scrolled() }
        inspectorPage = .region
        if !bringWindows { putTrackWindowsAway() }
        guard AppSettings.shared.selectTrackOnRegionSelection else { return }
        if selectedChannelID == trackID, !bringWindows || windowTrackID == trackID { return }
        select(trackID, bringWindows: bringWindows, preserveArrangeViewport: preserveArrangeViewport)
    }

    /// Whether picking `regionID` brings its track's windows: only when the clips selected once
    /// the pick lands sit on one track. `adding`: a Shift-click / Select-mode tap that adds the
    /// clip to what is already picked.
    func regionPickBringsWindows(_ regionID: UUID, adding: Bool) -> Bool {
        var picked = groupSelection(containing: regionID) ?? [regionID]
        if adding {
            picked.formUnion(selectedRegionIDs)
            if let one = selectedRegionID { picked.insert(one) }
        }
        return regionPickShowsWindows(picked)
    }

    /// The selected clips `picked` sit on one track (or none): a pick may bring that track's windows.
    func regionPickShowsWindows(_ picked: Set<UUID>) -> Bool {
        guard picked.count > 1 else { return true }
        var owner: [UUID: UUID] = [:]
        for t in project.tracks { for r in t.regions where picked.contains(r.id) { owner[r.id] = t.id } }
        return TrackWindows.regionPickShowsWindows(picked: picked) { owner[$0] }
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
