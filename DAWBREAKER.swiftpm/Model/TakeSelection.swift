// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - The clips a recording made come up selected
//
//   When a take ends (Stop, Space, Record again) the newest clip on the focused track
//   is selected, or the newest clip overall if that track had no new clip. Other clips
//   produced by the same pass (including stacked cycle takes) remain INDEPENDENT:
//   they are not implicitly grouped for moving, copying or deletion. A user can explicitly
//   marquee-select or Shift-click several clips to move them together. A take writing
//   nothing keeps the previous selection intact.

enum TakeSelection {
    /// Notes a clip the take wrote into, once, in the order it was written.
    static func noting(_ id: UUID, in made: inout [UUID]) {
        if !made.contains(id) { made.append(id) }
    }

    /// Select only one new clip by default, even when cycle recording produced stacked
    /// clips. `made` is oldest-first; `focusTrack` identifies clips on the focused track.
    /// Nil when no clip was made; the previous selection stays.
    static func pick(_ made: [UUID], focusTrack: Set<UUID>) -> (focus: UUID, selected: Set<UUID>)? {
        guard let newest = made.last else { return nil }
        let focus = made.last { focusTrack.contains($0) } ?? newest
        return (focus, [focus])
    }
}

extension Session {
    /// Focus the newest recorded clip; recording does not create an automatic group.
    func selectTakeRegions() {
        let live = takeRegionIDs.filter { id in project.tracks.contains { $0.region(id) != nil } }
        let focusTrack = selectedChannelID.flatMap { project.track($0) }
        let onFocus = Set(live.filter { focusTrack?.region($0) != nil })
        guard let pick = TakeSelection.pick(live, focusTrack: onFocus) else { return }
        tracksMarquee = nil
        selectedRegionIDs = []          // only an explicit selection box/Shift-click creates a group
        selectedRegionID = pick.focus
    }
}
