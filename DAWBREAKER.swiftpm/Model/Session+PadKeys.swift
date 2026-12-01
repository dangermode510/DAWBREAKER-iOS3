// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Session: pads on the typing keyboard
//
// Which Q-Sampler has the pad keys (rules in Model/PadKeys.swift, the presses in UI/KeyHost.swift):
// the front plug-in window's, in SLICE with Map to Keys, on the track the MIDI goes to (so the
// pads record, like any keyboard).

/// A pad key held down: the note it plays into the MIDI input.
struct PadPress {
    let note: Int
}

extension Session {
    /// Only the front Q-Sampler with an explicitly enabled keyboard map takes plain keys.
    var quickSamplerWithKeys: QuickSamplerInstance? {
        guard pluginWindowsInFront, let front = shownPluginWindows.last, let track = windowTrackID,
              padKeysRecord(track),
              stockDescriptor(for: front)?.typeID == QuickSamplerStock.typeID,
              let sampler = engine.stockInstance(for: front) as? QuickSamplerInstance,
              sampler.patch.mode == .slice, sampler.patch.mapToKeys else { return nil }
        return sampler
    }

    /// Pad keys go through the MIDI input (and record) when the sampler's track is where the MIDI goes.
    private func padKeysRecord(_ track: UUID) -> Bool {
        let armed = project.tracks.first { $0.recordArmed && $0.instrument != nil }?.id
        return (armed ?? selectedChannelID) == track
    }
}
