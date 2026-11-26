// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Pattern Mode and Song Mode, one source per track (2026-11-14)
//
// The transport has two playback states (`Project.playbackMode`, saved with the song, an undo step):
//
//   SONG      the arrangement plays. A step sequencer lane's track plays from ONE source, never
//             both, so nothing is ever triggered twice (`BeatGrid.laneSource`):
//               · no clips in the arrangement: its steps (lamp on) or nothing (lamp off);
//               · clips in the arrangement: the arrangement has the track. The lane is bypassed:
//                 its lamp is drawn dimmed and its name bar says why. Tapping that lamp plays the
//                 lane's pattern over the arrangement (`BeatLane.overrides`; every clip on the
//                 track held quiet, drawn dimmed) until Back to Arrangement. So one track can jam
//                 a loop while the others play the arrangement.
//             A clip put on an overriding lane's track (PIANO ROLL / UPDATE, a drag, a paste, the
//             pencil) hands that track back to the arrangement (`yieldLanesGainingClips`, run by
//             every edit). A take recorded while the lane overrides does not: the jam keeps
//             playing, the take waits quiet in the arrangement.
//   PATTERN   only the step sequencers sound: every lane with its lamp on plays its steps, every
//             clip in the arrangement is held quiet (MIDI clips drawn dimmed; audio clips and
//             frozen renders closed by the track's region gate, faded so the switch never
//             clicks). Live inputs, the metronome and the lanes' own plug-ins still run.
//
// AUTOMATIC (2026-11-14): while a Step Sequencer's window shows, THAT sequencer's lanes are in
// Pattern Mode by themselves (`Project.patternFocusID`, `laneMode`): every lit lane plays its
// steps, its clips held quiet; the rest of the song keeps playing its clips. When the window
// closes or hides (✕, E, Shift-V, another track focused, ROLL / PIANO ROLL opening the piano
// roll) those lanes go back to Song Mode on their own (`Session.followSequencerWindow`). The
// PAT / SONG key still switches the whole song by hand.
//
// ON / OFF (2026-11-26, the Step Sequencer window's toolbar, `BeatSequencer.stepsOff`): off, no
// lane of that sequencer plays its steps anywhere (window open or closed, Song or Pattern Mode);
// each lane's track plays its clips in the arrangement (`Project.playingLane`), so the pattern can
// change while the arrangement plays, never doubled. The toolbar's PIANO ROLL turns it off as it
// hands the steps over as clips; ON puts the steps back (the window open: its lanes' clips quiet).
//
// Back to Arrangement (control bar, lit while any lane overrides, a sequencer window shows or
// Pattern Mode is on; Shift-B) closes the sequencer window, hands every track back to the
// arrangement and goes to Song Mode. Pattern / Song: the control
// bar's PAT / SONG key, or Shift-P.
//
// Copy, not reference: a clip made from the steps is an independent copy. Editing the steps never
// changes a clip already in the arrangement (only UPDATE rewrites the newest one, when pressed).
//
// Switching is click-free: a MIDI clip that stops playing releases its notes through the player
// (`MidiTrackPlayer.releaseDropped`; one-shot sounds ring out), and audio fades through the
// channel's region gate (`ChannelNode.regionGate`, a few milliseconds). Nothing allocates on the
// audio thread: the switch is a new snapshot plus a gate message, like any edit.

extension Project {
    /// Any lane playing its pattern over clips in the arrangement (Song Mode).
    var anyLaneOverriding: Bool {
        tracks.contains { t in
            guard t.seqLane != nil, isSequencerRow(t.id), let lane = playingLane(t) else { return false }
            return BeatGrid.laneSource(lane, hasClips: BeatGrid.hasClips(t.regions), mode: .song) == .override
        }
    }

    /// Back to Arrangement is lit: a lane overrides the arrangement, or Pattern Mode is on.
    var arrangementBypassed: Bool {
        playbackMode == .pattern || (patternFocusID != nil && sequencerOn(patternFocusID)) || anyLaneOverriding
    }

    /// The mode a sequencer's lanes play in (`mainID`: the sequencer's main): Pattern while the
    /// whole song is, or while that sequencer's window shows with its ON / OFF key on; else Song.
    func laneMode(_ mainID: UUID?) -> PlaybackMode {
        playbackMode == .pattern || (mainID != nil && mainID == patternFocusID && sequencerOn(mainID)) ? .pattern : .song
    }

    /// The sequencer's ON / OFF key (`BeatSequencer.stepsOff`); true for a track with no sequencer.
    func sequencerOn(_ mainID: UUID?) -> Bool {
        !(mainID.flatMap { track($0)?.sequencer }?.stepsOff ?? false)
    }

    /// A lane as it plays (`BeatGrid.playingLane`): as saved, or lamp off while its sequencer is off.
    func playingLane(_ t: Track) -> BeatLane? {
        BeatGrid.playingLane(t.seqLane, sequencerOn: sequencerOn(t.stackParentID))
    }

    /// The mode the window shows a sequencer's lanes in (lamps, ROLL / UPDATE / NEW, PIANO ROLL):
    /// as they play, or with the sequencer off, as if its steps played (Pattern), so the lamps
    /// still say which lanes PIANO ROLL hands over and a lane with a clip out offers NEW.
    func editLaneMode(_ mainID: UUID?) -> PlaybackMode {
        sequencerOn(mainID) ? laneMode(mainID) : .pattern
    }

    /// Whether a track's audio clips (and a frozen track's render) sound: closed for every track
    /// but the sequencer lanes in Pattern Mode. The engine fades it (`ChannelNode.regionGate`).
    func regionGateOpen(_ t: Track) -> Bool {
        playbackMode == .song || isSequencerRow(t.id)
    }

    /// Every overriding lane's track → its MIDI clip ids (what `yieldLanesGainingClips` compares).
    var overridingLaneClips: [UUID: Set<UUID>] {
        var out: [UUID: Set<UUID>] = [:]
        for t in tracks where t.seqLane?.overrides == true && isSequencerRow(t.id) {
            out[t.id] = Set(t.regions.filter { $0.kind == .midi }.map(\.id))
        }
        return out
    }

    /// A lane that overrode the arrangement and got a new clip on its track in this edit (a drag,
    /// paste, PIANO ROLL): the arrangement takes the track back. `before`: the
    /// overriding lanes' clips before the edit (`overridingLaneClips`).
    mutating func yieldLanesGainingClips(before: [UUID: Set<UUID>]) {
        guard !before.isEmpty else { return }
        var after: [UUID: Set<UUID>] = [:]
        for id in before.keys {
            guard let t = track(id), t.seqLane?.overrides == true else { continue }
            after[id] = Set(t.regions.filter { $0.kind == .midi }.map(\.id))
        }
        for id in BeatGrid.lanesGainingClips(before: before, after: after) {
            update(id) { $0.seqLane?.overrides = false }
        }
    }

    /// Back to Arrangement: every lane gives its track back to the arrangement, Song Mode.
    mutating func backToArrangement() {
        playbackMode = .song
        patternFocusID = nil
        for i in tracks.indices where tracks[i].seqLane?.overrides == true && isSequencerRow(tracks[i].id) {
            tracks[i].seqLane?.overrides = false
        }
    }
}

extension Session {
    /// Pattern Mode or Song Mode (control bar PAT / SONG, Shift-P). One undo step.
    func setPlaybackMode(_ mode: PlaybackMode) {
        guard mode != project.playbackMode else { return }
        learnTouched(.command(.playbackMode))
        edit(mode == .pattern ? "Pattern Mode" : "Song Mode") { $0.playbackMode = mode }
        flash(mode == .pattern ? "PATTERN MODE · ONLY THE STEP SEQUENCERS PLAY" : "SONG MODE · THE ARRANGEMENT PLAYS")
    }

    func togglePlaybackMode() { setPlaybackMode(project.playbackMode == .song ? .pattern : .song) }

    /// Back to Arrangement (control bar, Shift-B): every lane playing its pattern over the
    /// arrangement hands its track back, and Pattern Mode goes back to Song Mode. One undo step.
    func backToArrangement() {
        learnTouched(.command(.backToArrangement))
        guard project.arrangementBypassed else { flash("THE ARRANGEMENT ALREADY PLAYS EVERY TRACK"); return }
        if floatingSequencerID != nil { closeSequencerWindow() }      // its lanes leave Pattern Mode
        edit("Back to Arrangement") { $0.backToArrangement() }
        flash("BACK TO ARRANGEMENT · EVERY TRACK PLAYS ITS CLIPS")
    }

    /// The sequencer whose window shows now (nil while Shift-V hides the pop-ups): its lanes play
    /// in Pattern Mode, everything else in Song Mode. Runs whenever a window opens, closes, hides
    /// or the focus moves; the engine hears it only when the showing sequencer changes. Not an
    /// undo step.
    func followSequencerWindow() {
        let shown = popUpsHidden ? nil : floatingSequencerID
        guard project.patternFocusID != shown else { return }
        changeViewState(\.patternFocusID, shown)
        loadNeededDeferredPlugins()          // a lane whose steps now play loads its plug-ins
        engine.apply(project)
        structureVersion += 1
    }
}
