// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Session: pads on the typing keyboard, and Q-Sampler's Hot Cue pads
//
// Which Q-Sampler has the pad keys (rules in Model/PadKeys.swift, the presses in UI/KeyHost.swift):
// the front plug-in window's, with HOT CUES on or in SLICE with Map to Keys, on the track the MIDI
// goes to (so the pads record, like any keyboard). HOT CUES wins over the slice keys.
//
// A Hot Cue pad (a key or a tap on the face) that is set plays its cue as a note on the pad's key
// (Engine/QuickSamplerDSP.swift, `QSHotCues`): into the MIDI input when the sampler's track is
// where the MIDI goes, so it records, else straight into the sampler. An empty pad drops its cue
// at the playhead while the sample plays, and plays nothing, so the sound carries on.

/// A pad key held down: the note it plays, and whether it went straight into the sampler.
struct PadPress {
    let note: Int
    var direct = false
}

extension Session {
    /// Only the front Q-Sampler with HOT CUES on or an explicitly enabled keyboard map takes plain keys.
    var quickSamplerWithKeys: QuickSamplerInstance? {
        guard pluginWindowsInFront, let front = shownPluginWindows.last, let track = windowTrackID,
              padKeysRecord(track),
              stockDescriptor(for: front)?.typeID == QuickSamplerStock.typeID,
              let sampler = engine.stockInstance(for: front) as? QuickSamplerInstance,
              sampler.patch.hotCuesOn || (sampler.patch.mode == .slice && sampler.patch.mapToKeys) else { return nil }
        return sampler
    }

    /// Pad keys go through the MIDI input (and record) when the sampler's track is where the MIDI goes.
    private func padKeysRecord(_ track: UUID) -> Bool {
        let armed = project.tracks.first { $0.recordArmed && $0.instrument != nil }?.id
        return (armed ?? selectedChannelID) == track
    }

    /// Hot Cue pad `pad` pressed: the note it plays (release it with `hotCueRelease`), or nil
    /// when it was empty (a cue dropped at the playhead, or nothing playing to drop one on).
    func hotCuePress(_ sampler: QuickSamplerInstance, pad: Int) -> PadPress? {
        let p = sampler.patch
        guard pad >= 0, pad < QSHotCues.count else { return nil }
        guard QSHotCues.isSet(p.hotCues[pad]) else {
            if !sampler.dropCue(pad: pad) {
                flash(sampler.sample == nil ? "LOAD A SAMPLE FIRST" : "PRESS LIVE OR PLAY A PAD, THEN TAP AN EMPTY PAD TO DROP A CUE")
            }
            return nil
        }
        let note = p.cueStartKey + pad
        sampler.deckPlaying(pad)
        if let track = track(holding: sampler), padKeysRecord(track) {
            liveNoteOn(note, velocity: noteVelocity)
            return PadPress(note: note)
        }
        sampler.engine.direct(QSDirect.noteEvent(note, velocity: noteVelocity, on: true))
        return PadPress(note: note, direct: true)
    }

    /// The pad's finger or key came up (the cue plays on; this only closes its note).
    func hotCueRelease(_ sampler: QuickSamplerInstance, _ press: PadPress) {
        if press.direct { sampler.engine.direct(QSDirect.noteEvent(press.note, velocity: 0, on: false)) } else { liveNoteOff(press.note) }
    }
}
