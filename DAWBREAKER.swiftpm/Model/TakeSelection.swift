// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - The clips a recording made come up selected
//
//   When a take ends (Stop, Space, the Record key again) every clip it wrote is selected in the
//   Tracks area, in place of what was picked before: the MIDI clip it recorded into (a new one,
//   or the one it merged into), and the audio clip on every armed audio track. Several tracks
//   recorded at once: all their new clips. A take that wrote nothing leaves the selection alone.
//   The picked (focused) clip is the newest one on the focused track, so the editor shows it.

enum TakeSelection {
    /// Notes a clip the take wrote into, once, in the order it was written.
    static func noting(_ id: UUID, in made: inout [UUID]) {
        if !made.contains(id) { made.append(id) }
    }

    /// What to select when the take ends. `made`: the clips the take wrote, oldest first, gone
    /// ones (undone) already taken out; `focusTrack`: the ids of those on the focused track.
    /// Nil when nothing was made: the selection stays as it was.
    static func pick(_ made: [UUID], focusTrack: Set<UUID>) -> (focus: UUID, all: Set<UUID>)? {
        guard let newest = made.last else { return nil }
        let focus = made.last { focusTrack.contains($0) } ?? newest
        return (focus, Set(made))
    }
}

extension Session {
    /// Selects the clips this take wrote (`takeRegionIDs`), replacing the selection.
    func selectTakeRegions() {
        let live = takeRegionIDs.filter { id in project.tracks.contains { $0.region(id) != nil } }
        let focusTrack = selectedChannelID.flatMap { project.track($0) }
        let onFocus = Set(live.filter { focusTrack?.region($0) != nil })
        guard let pick = TakeSelection.pick(live, focusTrack: onFocus) else { return }
        tracksMarquee = nil
        selectedRegionIDs = pick.all.count > 1 ? pick.all : []   // the set first: picking one keeps a set that holds it
        selectedRegionID = pick.focus
    }
}
