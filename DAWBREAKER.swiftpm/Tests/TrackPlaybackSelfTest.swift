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
        chordFollow(check)
    }

    /// Follow Chords (Model/ChordFollow.swift): notes moved as they play to fit the Chord Track.
    private static func chordFollow(_ check: (Bool, String) -> Void) {
        // C major from beat 0, A minor from beat 4, G7 from beat 8.
        let chords: [(beat: Double, root: Int, classes: [Int])] = [(4, 9, [0, 3, 7]), (0, 0, [0, 4, 7]), (8, 7, [0, 4, 7, 10])]
        check(ChordFollowMap(mode: .off, chords: chords) == nil && ChordFollowMap(mode: .chordTones, chords: []) == nil,
              "R CHORD FOLLOW: Off, or no chords, leaves the plan alone")
        guard let tones = ChordFollowMap(mode: .chordTones, chords: chords),
              let roots = ChordFollowMap(mode: .roots, chords: chords) else { check(false, "R CHORD FOLLOW: map refused"); return }
        check(tones.pitch(62, at: 1) == 60 && tones.pitch(65, at: 1) == 64 && tones.pitch(66, at: 1) == 67 && tones.pitch(64, at: 1) == 64,
              "R CHORD FOLLOW: Chord Tones moves to the nearest C major tone, a tie goes down, a fit stays")
        check(tones.pitch(62, at: 5) == 60 && tones.pitch(66, at: 5) == 64 && tones.pitch(70, at: 9) == 71 && tones.pitch(74, at: 9) == 74 && tones.pitch(66, at: 9) == 65,
              "R CHORD FOLLOW: the chord at the note's start counts (A minor at 4, G7 at 8)")
        check(roots.pitch(40, at: 1) == 36 && roots.pitch(40, at: 5) == 45 && roots.pitch(40, at: 9) == 43,
              "R CHORD FOLLOW: Roots moves a bass note to the nearest root")
        check(ChordFollowMap(mode: .chordTones, chords: [(2, 0, [0, 4, 7])])?.pitch(61, at: 1) == 61 && tones.pitch(127, at: 1) == 127 && tones.pitch(0, at: 1) == 0,
              "R CHORD FOLLOW: notes before the first chord play as written; pitches stay in 0 … 127")
        var r = Region(kind: .midi, name: "FOLLOW", startBeats: 0, lengthBeats: 12)
        for b in [1.0, 5.0, 9.0] { r.notes.append(MidiNote(pitch: 62, startBeats: b, lengthBeats: 0.5, velocity: 100)) }
        r.notes.append(MidiNote(pitch: 62, startBeats: 3.5, lengthBeats: 1.0, velocity: 100))   // starts in C, rings into A minor
        var pb = TrackPlayback(); pb.transpose = 12
        let plan = MidiPlan.build(regions: [r], shape: pb.shape(songTranspose: 0, ignoresSong: false, tempo: 120), follow: tones)
        let ons = plan.events.filter { $0.velocity > 0 }.map { Int($0.pitch) }
        let offs = plan.events.filter { $0.velocity == 0 }.map { Int($0.pitch) }
        check(ons == [72, 72, 72, 74] && offs.sorted() == ons.sorted(),
              "R CHORD FOLLOW: the plan follows after Transpose, judged at each note's start, its note-off on the same pitch (got \(ons))")
        check(r.notes.allSatisfy { $0.pitch == 62 }, "R CHORD FOLLOW: the region's notes never change")
        var saved = TrackPlayback(); saved.chordFollow = .roots
        let back = (try? JSONEncoder().encode(saved)).flatMap { try? JSONDecoder().decode(TrackPlayback.self, from: $0) }
        check(back?.chordFollow == .roots && (try? JSONDecoder().decode(TrackPlayback.self, from: Data("{}".utf8)))?.chordFollow == .off,
              "R CHORD FOLLOW: saved with the song; an older song opens with Off")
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

        // Per-note probability, ratchet expansion and conditional passes are authored on the
        // note but consumed by the immutable plan/player boundary. Keep this source regression
        // beside the other plan-shaping checks so a future renderer cannot silently drop them.
        var variations = Region(kind: .midi, name: "Variations", startBeats: 0, lengthBeats: 4)
        var chance = MidiNote(pitch: 60, startBeats: 0, lengthBeats: 0.25, velocity: 100)
        chance.chance = 0
        var conditional = MidiNote(pitch: 62, startBeats: 1, lengthBeats: 0.25, velocity: 100)
        conditional.repeatEvery = 2
        conditional.repeatPass = 2
        var ratchet = MidiNote(pitch: 64, startBeats: 2, lengthBeats: 0.25, velocity: 100)
        ratchet.ratchetBeats = 1.0 / 16
        ratchet.ratchetEndLevel = 0.25
        variations.notes = [chance, conditional, ratchet]
        let variationPlan = MidiPlan.build(regions: [variations])
        let ons = variationPlan.events.filter { $0.velocity > 0 }
        check(ons.contains { $0.pitch == 60 && $0.chance == 0 },
              "R MIDI VARIATIONS: zero-probability notes remain explicit in the immutable plan")
        check(ons.contains { $0.pitch == 62 && $0.every == 2 && $0.phase == 1 },
              "R MIDI VARIATIONS: conditional pass is encoded on the note event")
        check(ons.filter { $0.pitch == 64 }.count == 4 && ons.filter { $0.pitch == 64 }.allSatisfy { $0.chance == 100 },
              "R MIDI VARIATIONS: ratchet expands one note into four planned hits")
    }

    private static func player(_ check: (Bool, String) -> Void) {
        let inbox = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 8)
        let out = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 256)
        defer { inbox.deallocate(); out.deallocate() }
        func host(_ beat: Double, _ frame: Int64, playing: Bool = true) -> HostTiming {
            HostTiming(tempo: 120, beat: beat, playing: playing, recording: false, sampleRate: 48000, valid: true, frame: frame)
        }
        // Full chord voicings must survive even the strictest single-note scale lock.
        let chordPlayer = MidiTrackPlayer()
        chordPlayer.scaleMask = UInt16(1) << 0
        chordPlayer.mapToWhites = true
        chordPlayer.rejectOut = true
        let pitches: [UInt8] = [60, 64, 67, 71]
        for (i, pitch) in pitches.enumerated() {
            inbox[i] = AUv3Unit.MIDIEventBytes(sampleOffset: 0, length: 3, b0: 0x90, b1: pitch, b2: 100, port: MIDIPortIDs.chordSurface)
        }
        let chordCount = chordPlayer.playLive(frames: 256, host: host(0, 0, playing: false), incoming: inbox,
                                              incomingCount: pitches.count, out: out, capacity: 256, fromTrack: false, record: false)
        check(chordCount == pitches.count && (0..<chordCount).map { out[$0].b1 } == pitches
              && (0..<chordCount).allSatisfy { out[$0].b0 == 0x90 && out[$0].sampleOffset == 0 },
              "R CHORD SURFACE: a full major seventh reaches the instrument at one sample offset, even with Scale Lock")
        for (i, pitch) in pitches.enumerated() {
            inbox[i] = AUv3Unit.MIDIEventBytes(sampleOffset: 0, length: 3, b0: 0x80, b1: pitch, b2: 0, port: MIDIPortIDs.chordSurface)
        }
        let releaseCount = chordPlayer.playLive(frames: 256, host: host(0, 256, playing: false), incoming: inbox,
                                                incomingCount: pitches.count, out: out, capacity: 256, fromTrack: false, record: false)
        check(releaseCount == pitches.count && (0..<releaseCount).map { out[$0].b1 } == pitches
              && (0..<releaseCount).allSatisfy { out[$0].b0 == 0x80 },
              "R CHORD SURFACE: releasing a chord releases every pitch")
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

        // An inactive/blocked player can see the attack and release in one later block.
        // Sorting releases first must never replay a chord that already ended.
        let quiet = MidiTrackPlayer()
        for pitch in [60, 64, 67] {
            quiet.audition.push(pitch: pitch, velocity: 100)
            quiet.audition.push(pitch: pitch, velocity: 0)
        }
        n = quiet.process(frames: 256, host: host(0, 768, playing: false), plan: .empty, incoming: inbox,
                          incomingCount: 0, out: out, capacity: 256, record: false)
        check(n == 0, "R ROLL FOCUS: expired audition chord must not replay in a later render")
        for pitch in [60, 64, 67] { quiet.audition.push(pitch: pitch, velocity: 100) }
        n = quiet.process(frames: 256, host: host(0, 1024, playing: false), plan: .empty, incoming: inbox,
                          incomingCount: 0, out: out, capacity: 256, record: false)
        check(n == 3 && (0..<n).allSatisfy { out[$0].b0 == 0x90 }, "R ROLL FOCUS: a real audition still sounds every chord note")
        quiet.audition.cancel()
        n = quiet.process(frames: 256, host: host(0, 1280, playing: false), plan: .empty, incoming: inbox,
                          incomingCount: 0, out: out, capacity: 256, record: false)
        check(n == 3 && (0..<n).allSatisfy { out[$0].b0 == 0x80 }, "R ROLL FOCUS: focus loss releases the sounding chord")
        n = quiet.process(frames: 256, host: host(0, 1536, playing: false), plan: .empty, incoming: inbox,
                          incomingCount: 0, out: out, capacity: 256, record: false)
        check(n == 0, "R ROLL FOCUS: reselecting the track plays nothing")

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
