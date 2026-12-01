// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: the Track Inspector's playback parameters (Model/TrackPlayback.swift), R TRACK PLAYBACK
//
// Transpose, Velocity, Key / Velocity Limit, Delay, No Transpose (Song Transpose) and No Reset:
// the shape, the plan built through it, and the player's live keys, auditions and stop.
// Pure enough to run on Linux: tools/trackplayback/check.sh.

enum TrackPlaybackSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        shape(check)
        plan(check)
        player(check)
    }

    private static func shape(_ check: (Bool, String) -> Void) {
        var pb = TrackPlayback()
        check(pb.isNeutral && pb.shape(songTranspose: 0, ignoresSong: false, tempo: 120) == .neutral,
              "R TRACK PLAYBACK: a new track plays its notes as they are")
        pb.transpose = 12; pb.velocity = 20
        let s = pb.shape(songTranspose: -2, ignoresSong: false, tempo: 120)
        check(s.semitones == 10 && s.note(pitch: 60, velocity: 100).map { $0 == (70, 120) } == true && s.note(pitch: 60, velocity: 120)?.velocity == 127,
              "R TRACK PLAYBACK: Transpose adds to the Song Transpose; Velocity is added and kept in 1 … 127")
        pb.noTranspose = true
        check(pb.shape(songTranspose: -2, ignoresSong: false, tempo: 120).semitones == 12
              && TrackPlayback().shape(songTranspose: 5, ignoresSong: true, tempo: 120).semitones == 0,
              "R TRACK PLAYBACK: No Transpose (and a Step Sequencer row) ignores the Song Transpose, not the track's own")
        var lim = TrackPlayback()
        lim.setKeyLimit(low: 48); lim.setKeyLimit(high: 72); lim.setVelocityLimit(low: 30)
        let l = lim.shape(songTranspose: 0, ignoresSong: false, tempo: 120)
        check(l.note(pitch: 47, velocity: 100) == nil && l.note(pitch: 73, velocity: 100) == nil && l.note(pitch: 60, velocity: 29) == nil
              && l.note(pitch: 48, velocity: 30) != nil && l.note(pitch: 72, velocity: 127) != nil,
              "R TRACK PLAYBACK: Key Limit and Velocity Limit keep notes outside their range from playing")
        lim.setKeyLimit(low: 80)
        check(lim.keyLow == 80 && lim.keyHigh == 80, "R TRACK PLAYBACK: a low limit above the high one takes the high one with it")
        var up = TrackPlayback(); up.transpose = 96
        check(up.shape(songTranspose: 0, ignoresSong: false, tempo: 120).note(pitch: 40, velocity: 90) == nil,
              "R TRACK PLAYBACK: a note transposed past 0 … 127 doesn't play")
        var d = TrackPlayback(); d.delayMs = 250
        check(abs(d.shape(songTranspose: 0, ignoresSong: false, tempo: 120).delayBeats - 0.5) < 1e-12,
              "R TRACK PLAYBACK: Delay 250 ms at 120 BPM is half a beat")
        if let data = try? JSONEncoder().encode(lim), let back = try? JSONDecoder().decode(TrackPlayback.self, from: data) {
            check(back == lim, "R TRACK PLAYBACK: saved and read back unchanged")
        } else { check(false, "R TRACK PLAYBACK: encodes") }
        let old = try? JSONDecoder().decode(TrackPlayback.self, from: Data("{\"transpose\": 300}".utf8))
        check(old?.transpose == 96 && old?.keyHigh == 127, "R TRACK PLAYBACK: missing or wild saved values fall back safely")
    }

    private static func plan(_ check: (Bool, String) -> Void) {
        var r = Region(kind: .midi, name: "P", startBeats: 0, lengthBeats: 8)
        r.notes = [MidiNote(pitch: 60, startBeats: 1, lengthBeats: 1, velocity: 100),
                   MidiNote(pitch: 30, startBeats: 2, lengthBeats: 1, velocity: 100)]
        var pb = TrackPlayback(); pb.transpose = 2; pb.velocity = -10; pb.setKeyLimit(low: 36); pb.delayMs = 250
        let plan = MidiPlan.build(regions: [r], shape: pb.shape(songTranspose: 0, ignoresSong: false, tempo: 120))
        check(plan.events.count == 2 && plan.events[0].pitch == 62 && plan.events[0].velocity == 90
              && abs(plan.events[0].beat - 1.5) < 1e-9 && abs(plan.events[1].beat - 2.5) < 1e-9,
              "R TRACK PLAYBACK: regions play transposed, offset and delayed; the note under Key Limit is left out")
        check(r.notes[0].pitch == 60, "R TRACK PLAYBACK: the region's notes themselves never change")
        var early = TrackPlayback(); early.delayMs = -500
        let e = MidiPlan.build(regions: [r], shape: early.shape(songTranspose: 0, ignoresSong: false, tempo: 120))
        check(e.events.first.map { abs($0.beat - 0) < 1e-9 } == true, "R TRACK PLAYBACK: a negative Delay plays early, never before the song start")
    }

    private static func player(_ check: (Bool, String) -> Void) {
        let inbox = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 8)
        let out = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 256)
        defer { inbox.deallocate(); out.deallocate() }
        func host(_ beat: Double, _ frame: Int64, playing: Bool = true) -> HostTiming {
            HostTiming(tempo: 120, beat: beat, playing: playing, recording: false, sampleRate: 48000, valid: true, frame: frame)
        }
        let p = MidiTrackPlayer()
        var pb = TrackPlayback(); pb.transpose = 5; pb.velocity = 7; pb.setVelocityLimit(low: 20)
        p.shape = pb.shape(songTranspose: 0, ignoresSong: false, tempo: 120)
        inbox[0] = AUv3Unit.MIDIEventBytes(sampleOffset: 0, length: 3, b0: 0x90, b1: 60, b2: 100, port: 0)
        inbox[1] = AUv3Unit.MIDIEventBytes(sampleOffset: 0, length: 3, b0: 0x90, b1: 62, b2: 10, port: 0)
        var n = p.playLive(frames: 256, host: host(0, 0, playing: false), incoming: inbox, incomingCount: 2, out: out, capacity: 256,
                           fromTrack: false, record: false)
        check(n == 1 && out[0].b1 == 65 && out[0].b2 == 107, "R TRACK PLAYBACK: a live key plays transposed and offset; one under Velocity Limit is silent")
        inbox[0] = AUv3Unit.MIDIEventBytes(sampleOffset: 0, length: 3, b0: 0x80, b1: 60, b2: 0, port: 0)
        inbox[1] = AUv3Unit.MIDIEventBytes(sampleOffset: 0, length: 3, b0: 0x80, b1: 62, b2: 0, port: 0)
        n = p.playLive(frames: 256, host: host(0, 256, playing: false), incoming: inbox, incomingCount: 2, out: out, capacity: 256,
                       fromTrack: false, record: false)
        check(n == 1 && out[0].b0 & 0xF0 == 0x80 && out[0].b1 == 65, "R TRACK PLAYBACK: a released key stops the pitch it sounded")
        p.audition.push(pitch: 50, velocity: 90)
        n = p.playPlan(frames: 256, host: host(0, 512, playing: false), plan: .empty, out: out, from: 0, capacity: 256)
        check(n == 1 && out[0].b1 == 55, "R TRACK PLAYBACK: a piano roll audition sounds as the note plays")

        // HALF TIME sequencer lanes: the region's swing step (a 1/8) is what the engine swings.
        var half = Region(kind: .midi, name: "Half", startBeats: 0, lengthBeats: 2)
        half.notes = [MidiNote(pitch: 36, startBeats: 0.5, lengthBeats: 0.5)]
        half.swing = 0.5
        half.swingStep = 0.5
        let halfOn = MidiPlan.build(regions: [half]).events.first { $0.velocity > 0 }?.beat ?? -1
        half.swingStep = 0.25
        let sixteenthOn = MidiPlan.build(regions: [half]).events.first { $0.velocity > 0 }?.beat ?? -1
        check(abs(halfOn - 0.75) < 1e-9 && abs(sixteenthOn - 0.5) < 1e-9,
              "R TRACK PLAYBACK: a half-time lane swings its off 1/8s; a 1/16 swing leaves the 8ths alone")

        // No Reset: stop leaves a pedal the regions pressed down.
        var r = Region(kind: .midi, name: "Pedal", startBeats: 0, lengthBeats: 8)
        r.controls = [MidiControl(beat: 0, controller: 64, value: 127)]
        let plan = MidiPlan.build(regions: [r])
        for noReset in [false, true] {
            let q = MidiTrackPlayer()
            q.shape.noReset = noReset
            _ = q.playPlan(frames: 256, host: host(0, 0), plan: plan, out: out, from: 0, capacity: 256)
            n = q.playPlan(frames: 256, host: host(0.01, 256, playing: false), plan: plan, out: out, from: 0, capacity: 256)
            let pedalUp = (0..<n).contains { out[$0].b0 == 0xB0 && out[$0].b1 == 64 && out[$0].b2 == 0 }
            check(pedalUp == !noReset, noReset ? "R TRACK PLAYBACK: No Reset leaves the pedal down at stop" : "R TRACK PLAYBACK: stop lifts the pedal")
        }
    }
}
