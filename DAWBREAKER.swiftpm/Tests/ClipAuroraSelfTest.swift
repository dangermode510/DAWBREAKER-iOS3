// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

@MainActor extension SelfTest {
    static func clipAuroraRegressions(_ check: (Bool, String) -> Void) {
        var midi = Region(kind: .midi, name: "AURORA", startBeats: 0, lengthBeats: 8)
        midi.notes = [MidiNote(pitch: 60, startBeats: 0, lengthBeats: 1, velocity: 127)]
        let energy = ClipAuroraEnergy.make(region: midi, buffer: nil, tempo: 120, sampleRate: 48_000)
        check(energy.count == ClipAuroraEnergy.bins, "R CLIP AURORA: fixed small envelope")
        check(energy[0] > 0 && energy[energy.count - 1] == 0,
              "R CLIP AURORA: MIDI note activity stays within its own clip position")
        midi.notes[0].velocity = 0
        let silent = ClipAuroraEnergy.make(region: midi, buffer: nil, tempo: 120, sampleRate: 48_000)
        check(silent.allSatisfy { $0 == 0 }, "R CLIP AURORA: zero velocity does not light the ribbon")
        midi.notes[0].velocity = 127
        midi.notes[0].muted = true
        let muted = ClipAuroraEnergy.make(region: midi, buffer: nil, tempo: 120, sampleRate: 48_000)
        check(muted.allSatisfy { $0 == 0 }, "R CLIP AURORA: muted notes contribute no energy")
        check(ClipAuroraEnergy.at(energy, position: -10) == Double(energy[0]) &&
              ClipAuroraEnergy.at(energy, position: 10) == Double(energy[energy.count - 1]),
              "R CLIP AURORA: out-of-range cursor/playhead positions are clamped")
    }
}
