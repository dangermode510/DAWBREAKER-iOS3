// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Session: which tracks the piano roll shows as ghost notes (Model/GhostNotes.swift)
//
// A view choice saved with the song: it is not an undo step and never touches the engine, it
// only redraws the roll and schedules an autosave. Showing a track turns ghost notes on.

extension Session {
    func setGhostTrack(_ trackID: UUID, shown: Bool) {
        changeGhosts { $0.setGhost(trackID, shown: shown) }
        if shown { ghostNotesOn = true }
        let name = project.track(trackID)?.name ?? "Track"
        showReadout(nil, "Ghost · \(name)", shown ? "SHOWN" : "HIDDEN")
    }

    func setAllGhostTracks(shown: Bool) {
        changeGhosts { $0.setAllGhosts(shown: shown) }
        if shown { ghostNotesOn = true }
        showReadout(nil, "Ghost Notes", shown ? "ALL TRACKS" : "NO TRACKS")
    }

    private func changeGhosts(_ change: (inout Project) -> Void) {
        var p = project
        change(&p)
        guard p.ghostHiddenTrackIDs != project.ghostHiddenTrackIDs else { return }
        let ids = p.ghostHiddenTrackIDs
        project.ghostHiddenTrackIDs = ids
        // A drag or knob gesture in progress compares against its starting copy: carry the pick
        // into it so finishing the gesture does not put the old pick back.
        if liveEditBase != nil { liveEditBase?.ghostHiddenTrackIDs = ids }
        if gestureBefore != nil { gestureBefore?.ghostHiddenTrackIDs = ids }
        store.scheduleAutosave(project)
    }
}
