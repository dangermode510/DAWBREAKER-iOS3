// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Session: the Track Inspector's playback parameters (Model/TrackPlayback.swift)
//
// Transpose, Velocity, Key Limit, Velocity Limit, Delay, No Transpose and No Reset on a MIDI
// track, and the project's Song Transpose. Each change is an undo step; a drag on a value is
// one step (live while the finger moves, kept on release).

extension Session {
    /// Changes `trackID`'s playback parameters. `live`: a drag step (screen only, no undo step);
    /// the drag's last step comes with `live: false` and makes the one undo step.
    func setTrackPlayback(_ trackID: UUID, _ label: String, live: Bool = false, _ change: (inout TrackPlayback) -> Void) {
        guard let t = project.track(trackID), t.kind == .midi else { return }
        var pb = t.playback
        change(&pb)
        if live {
            liveEdit { $0.update(trackID) { $0.playback = pb } }
        } else {
            edit(label) { $0.update(trackID) { $0.playback = pb } }
        }
    }

    /// The project's Song Transpose, −48 … +48 semitones (an undo step).
    func setSongTranspose(_ semitones: Int, live: Bool = false) {
        let v = max(-48, min(48, semitones))
        if live {
            liveEdit(wide: true) { $0.songTranspose = v }
        } else {
            edit("Song Transpose") { $0.songTranspose = v }
            flash("SONG TRANSPOSE \(TrackPlayback.signed(v))")
        }
    }

    /// A Step Sequencer lane or a BreaKing track plays pads: the song's transposition never reaches it.
    func ignoresSongTranspose(_ trackID: UUID) -> Bool { project.isPadTrack(trackID) }
}
