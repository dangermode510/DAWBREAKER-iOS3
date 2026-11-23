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
        check(ClipAuroraMotion.speed(.zero) == 0 &&
              ClipAuroraMotion.speed(CGSize(width: 460, height: 0)) == 1,
              "R CLIP AURORA: cursor speed controls smoke displacement")
        check(ClipAuroraMotion.influence(distance: 0, radius: 50) == 1 &&
              ClipAuroraMotion.influence(distance: 50, radius: 50) == 0 &&
              ClipAuroraMotion.influence(distance: -50, radius: 50) == 0,
              "R CLIP AURORA: cursor push is strongest at the pointer and fades away")
        check(ClipAuroraMotion.life(age: 0) == 1 &&
              ClipAuroraMotion.life(age: ClipAuroraMotion.trailSeconds) == 0,
              "R CLIP AURORA: smoke settles after a short cursor wake")
        check(ClipAuroraMotion.revealRadius == 13 && ClipAuroraMotion.pushRadius == 24,
              "R CLIP AURORA: MIDI aperture is pointer-sized and fluid disturbance stays local")
        check(ClipAuroraMotion.displacement(dx: 0, dy: 0, radius: 24, speed: 1) == 8 &&
              ClipAuroraMotion.displacement(dx: 24, dy: 0, radius: 24, speed: 1) == 0 &&
              ClipAuroraMotion.displacement(dx: 0, dy: 24, radius: 24, speed: 1) == 0,
              "R CLIP AURORA: cursor pushes mist only within a local two-dimensional radius")
        check(ClipAuroraMotion.displacement(dx: 0, dy: 0, radius: 24, speed: 0) == 2.5,
              "R CLIP AURORA: slower cursor makes a gentler wake")
        let sweep = ClipAuroraSweep(point: CGPoint(x: 42, y: 14), time: 10,
                                   velocity: CGSize(width: 420, height: -30))
        check(sweep.point.x == 42 && sweep.velocity.width == 420,
              "R CLIP AURORA: pointer position and movement direction are retained")
    }
}
