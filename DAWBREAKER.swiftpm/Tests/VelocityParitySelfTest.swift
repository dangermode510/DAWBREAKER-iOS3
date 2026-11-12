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
        chord(check)
        drawnLength(check)
    }

    /// A drawn chord reaches the instrument whole: every note-on on the same frame, nothing let go
    /// in between, and each note-off exactly where the note ends (the gate a held key would give).
    private static func chord(_ check: (Bool, String) -> Void) {
        let out = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 256)
        let none = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 1)
        defer { out.deallocate(); none.deallocate() }
        var r = Region(kind: .midi, name: "Chord", startBeats: 0, lengthBeats: 4)
        r.notes = [48, 55, 60, 64, 67].map { MidiNote(pitch: $0, startBeats: 0, lengthBeats: 1, velocity: 127) }
        let plan = MidiPlan.build(regions: [r])
        let player = MidiTrackPlayer()
        var ons: [(frame: Int32, pitch: UInt8)] = [], offs: [Int64] = []
        var frame: Int64 = 0
        for _ in 0..<200 {          // 200 × 256 frames at 120 BPM: past beat 2
            let h = HostTiming(tempo: 120, beat: Double(frame) / 24000, playing: true, recording: false, sampleRate: 48000, valid: true, frame: frame)
            let n = player.process(frames: 256, host: h, plan: plan, incoming: none, incomingCount: 0, out: out, capacity: 256)
            for i in 0..<n where out[i].b0 & 0xF0 == 0x90 && out[i].b2 > 0 { ons.append((Int32(frame) + out[i].sampleOffset, out[i].b1)) }
            for i in 0..<n where out[i].b0 & 0xF0 == 0x80 || (out[i].b0 & 0xF0 == 0x90 && out[i].b2 == 0) { offs.append(frame + Int64(out[i].sampleOffset)) }
            frame += 256
        }
        check(ons.count == 5 && Set(ons.map(\.frame)) == [0] && Set(ons.map(\.pitch)) == [48, 55, 60, 64, 67],
              "R VELOCITY: a drawn chord's notes all start on the same frame, none stolen")
        check(offs.count == 5 && Set(offs) == [24000], "R VELOCITY: each chord note is let go exactly where it ends (one beat = 24,000 frames at 120 BPM)")
    }

    private static func drawnLength(_ check: (Bool, String) -> Void) {
        let row = [MidiNote(pitch: 60, startBeats: 2, lengthBeats: 1)]
        check(NewNoteLength.length(remembered: nil, grid: 0.25, start: 0, pitch: 62, notes: row, contentEnd: 16) == 1,
              "R VELOCITY: the Pencil's first note is a beat long, not one 1/16 snap")
        check(NewNoteLength.length(remembered: nil, grid: 4, start: 0, pitch: 62, notes: row, contentEnd: 16) == 4,
              "R VELOCITY: with a snap longer than a beat, a new note is one snap long")
        check(NewNoteLength.length(remembered: 3, grid: 0.25, start: 0, pitch: 62, notes: row, contentEnd: 16) == 3,
              "R VELOCITY: a new note copies the last note drawn, trimmed or tapped")
        check(NewNoteLength.length(remembered: 3, grid: 0.25, start: 0, pitch: 60, notes: row, contentEnd: 16) == 2
              && NewNoteLength.length(remembered: 3, grid: 0.25, start: 15, pitch: 62, notes: row, contentEnd: 16) == 1,
              "R VELOCITY: a new note stops at the next note on its row and at the region's end")
        check(NewNoteLength.length(remembered: 2, grid: 0.25, start: 1.9, pitch: 60, notes: row, contentEnd: 16) == 0.25,
              "R VELOCITY: squeezed against the next note, a new note is still one snap long")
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
