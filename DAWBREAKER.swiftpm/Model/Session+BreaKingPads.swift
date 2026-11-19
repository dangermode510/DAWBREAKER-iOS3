// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Session: BreaKing's face pads record
//
// A pad tapped on BreaKing's face is a note into the MIDI input (pad 1 = C3 … pad 12 = B3), like
// its keys and a pad controller, when BreaKing's own track is where the MIDI goes (the armed
// track, else the selected one): it plays through the track and lands in the take while
// recording. On any other track's BreaKing the pad plays straight, as before. ONE-SHOT pads only;
// NOTE REPEAT and LOOP pads always play straight (Stock/BreakBoss/BBScopeAndPads.swift).
//
// LOOP mode records too: every hit the playing loop fires is a note in the take, on the pad's own
// note (the 808 at its pitch), as if the pad had been tapped (`KnockEngine.loopNotes`, recorded by
// `ChannelNode.renderSource` through `StockInstrument.forEachOwnNote`); the keys that start and
// stop the loop are not. Played back in LOOP mode, a clip's note is that one hit, never a loop
// start (`KnockEngine.hostMIDI(fromTrack:)`). Checks: R BREAKING LOOP NOTES (tools/breaking,
// tools/midikeys).

extension Session {
    /// Hooked up once, when the session starts (`KnockController.dawPadNote`).
    func installBreaKingPadNotes() {
        KnockController.dawPadNote = { [weak self] controller, note, velocity in
            guard let self else { return false }
            // A note off always goes the way its note on went (the pad only asks after a taken press).
            if velocity == 0 { self.liveNoteOff(note); return true }
            guard self.breaKingTakesPads(controller) else { return false }
            self.liveNoteOn(note, velocity: velocity)
            return true
        }
    }

    /// Is `controller`'s BreaKing the instrument on the track the MIDI goes to?
    private func breaKingTakesPads(_ controller: KnockController) -> Bool {
        let armed = project.tracks.first { $0.recordArmed && $0.instrument != nil }?.id
        guard let target = armed ?? selectedChannelID, let slot = project.track(target)?.instrument,
              let inst = engine.stockInstance(for: slot.instanceID) as? BreaKingInstance else { return false }
        return inst.controller === controller
    }
}
