// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: a drawn note and a played key at the same velocity sound the same, R VELOCITY
//
// Every way a note reaches a MIDI track's instrument: the regions (notes drawn, painted, stamped,
// set in the velocity lane), live keys (Play Surface, typing keys, MIDI keyboards) and the piano
// roll's auditions. At every velocity 1 … 127, with and without the track's Inspector Velocity,
// all three hand the instrument the same note-on: same status, pitch and velocity byte. Plus the
// hard default for new notes (Model/NoteVelocity.swift). Linux: tools/velocity/check.sh.

enum VelocityParitySelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        defaults(check)
        parity(check)
    }

    private static func defaults(_ check: (Bool, String) -> Void) {
        check(NoteVelocity.newNotes == 127 && NoteVelocity.menu.first == NoteVelocity.newNotes
              && NoteVelocity.menu.contains(121) && NoteVelocity.menu.allSatisfy { (1...127).contains($0) },
              "R VELOCITY: new notes start at 127; the New notes menu leads with it and offers 121")
        check(NoteVelocity.restored(legacy: 100) == 127 && NoteVelocity.restored(legacy: 80) == 80 && NoteVelocity.restored(legacy: 400) == 127,
              "R VELOCITY: an older song's untouched 100 opens at the new default; a picked velocity stays")
        check(NoteVelocity.auditionSeconds >= 0.3, "R VELOCITY: a drawn or tapped note sounds long enough to hear its attack")
    }

    /// The note-on one route hands the instrument for `pitch` at `velocity`.
    private enum Route { case drawn, played, audition }

    private static func noteOn(_ path: Route, pitch: Int, velocity: Int, shape: MidiShape) -> (UInt8, UInt8, UInt8)? {
        let out = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 64)
        let key = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 1)
        defer { out.deallocate(); key.deallocate() }
        let player = MidiTrackPlayer()
        player.shape = shape
        let playing = path == .drawn
        let host = HostTiming(tempo: 120, beat: 0, playing: playing, recording: false, sampleRate: 48000, valid: true, frame: 0)
        var plan = MidiPlan.empty
        var count = 0
        switch path {
        case .drawn:
            var r = Region(kind: .midi, name: "Drawn", startBeats: 0, lengthBeats: 4)
            r.notes = [MidiNote(pitch: pitch, startBeats: 0, lengthBeats: 1, velocity: velocity)]
            plan = MidiPlan.build(regions: [r], shape: shape)
        case .played:
            key[0] = AUv3Unit.MIDIEventBytes(sampleOffset: 0, length: 3, b0: 0x90, b1: UInt8(pitch), b2: UInt8(velocity), port: 0)
            count = 1
        case .audition:
            player.audition.push(pitch: pitch, velocity: velocity)
        }
        let n = player.process(frames: 256, host: host, plan: plan, incoming: key, incomingCount: count, out: out, capacity: 64)
        guard let on = (0..<n).first(where: { out[$0].b0 & 0xF0 == 0x90 && out[$0].b2 > 0 }) else { return nil }
        return (out[on].b0, out[on].b1, out[on].b2)
    }

    private static func parity(_ check: (Bool, String) -> Void) {
        var offset = TrackPlayback(); offset.velocity = -20
        for (name, shape) in [("as played", MidiShape.neutral),
                              ("with the Inspector's Velocity", offset.shape(songTranspose: 0, ignoresSong: false, tempo: 120))] {
            var mismatch: Int? = nil
            for v in 1...127 {
                let drawn = noteOn(.drawn, pitch: 60, velocity: v, shape: shape)
                let played = noteOn(.played, pitch: 60, velocity: v, shape: shape)
                let heard = noteOn(.audition, pitch: 60, velocity: v, shape: shape)
                guard let d = drawn, let p = played, let a = heard, d == p, d == a else { mismatch = v; break }
            }
            check(mismatch == nil, "R VELOCITY: drawn notes, played keys and auditions reach the instrument with the same velocity byte \(name)"
                  + (mismatch.map { " (differs at \($0))" } ?? ""))
        }
        let top = noteOn(.drawn, pitch: 48, velocity: 127, shape: .neutral)
        check(top.map { $0.0 == 0x90 && $0.2 == 127 } == true, "R VELOCITY: a note at 127 in the velocity lane plays at 127")
    }
}
