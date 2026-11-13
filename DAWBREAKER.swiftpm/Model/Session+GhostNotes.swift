// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Session: which tracks the piano roll shows as ghost notes (Model/GhostNotes.swift)
//
// A view choice saved with the song: it is not an undo step and never touches the engine, it
// only redraws the roll and schedules an autosave. Showing a track turns ghost notes on.
//
// `project` is not published, so a pick has to say it changed: `gesture.touched()` redraws the
// piano roll and the Ghost menu (both watch `session.gesture`) at once, and nothing else. Before
// this the menu's boxes and the roll's ghosts only caught up when something else in the app
// redrew, so a tick looked lost or late.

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
        changeViewState(\.ghostHiddenTrackIDs, p.ghostHiddenTrackIDs)
        gesture.touched()
    }

    /// A view choice saved with the song (the ghost notes pick, the open windows): changed
    /// without an undo step or touching the engine, then autosaved.
    func changeViewState<V: Equatable>(_ field: WritableKeyPath<Project, V>, _ value: V) {
        guard project[keyPath: field] != value else { return }
        project[keyPath: field] = value
        // A drag or knob gesture in progress compares against its starting copy: carry the choice
        // into it so finishing the gesture does not put the old one back.
        liveEditBase?[keyPath: field] = value
        gestureBefore?[keyPath: field] = value
    }
}
