// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Flashback Capture self-tests (Shift-R; Engine/Flashback.swift)
//
// Pure rules and the two rolling histories; no Session, so `tools/flashback/check.sh` runs
// the same lines on Linux.

enum FlashbackSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        let sr = 48000.0, tempo = 120.0            // 1 beat = 0.5 s = 24 000 frames
        var seq: Int64 = 0
        func ev(_ beat: Double, _ clock: Int64, run: UInt32, playing: Bool, _ status: UInt8, _ pitch: UInt8, _ vel: UInt8) -> FlashbackMIDIEvent {
            seq += 1
            return FlashbackMIDIEvent(seq: seq, beat: beat, clock: clock, run: run, playing: playing, status: status, pitch: pitch, velocity: vel)
        }

        // Played while playing: notes where they were heard.
        let played = [ev(4.0, 0, run: 1, playing: true, 0x90, 60, 100), ev(5.0, 24000, run: 1, playing: true, 0x80, 60, 0),
                      ev(5.0, 24000, run: 1, playing: true, 0x90, 64, 90), ev(6.5, 60000, run: 1, playing: true, 0x80, 64, 0)]
        let take = FlashbackCapture.midi(played, after: 0, sampleRate: sr, tempo: tempo, playhead: 0, cycleEnd: nil)
        check(take?.notes.count == 2, "R FLASHBACK: two notes played while playing are captured")
        check(take?.notes.first == FlashbackCapture.Note(pitch: 60, start: 4, length: 1, velocity: 100), "R FLASHBACK: a note keeps its beat and length")
        check(take?.notes.last?.length == 1.5 && take?.notes.last?.velocity == 90, "R FLASHBACK: second note's length and velocity")
        check(FlashbackCapture.midi(played, after: take?.throughSeq ?? 0, sampleRate: sr, tempo: tempo, playhead: 0, cycleEnd: nil) == nil,
              "R FLASHBACK: what was captured is not captured again")

        // Stopped afterwards (a new run with no notes): the performance played while playing is still found.
        let thenStopped = played + [ev(0, 200000, run: 2, playing: false, 0xB0, 0, 0)]
        check(FlashbackCapture.midi(thenStopped, after: 0, sampleRate: sr, tempo: tempo, playhead: 0, cycleEnd: nil)?.notes.count == 2,
              "R FLASHBACK: stopping after playing still captures what was played")

        // Played while stopped: the last phrase only, its first note at the playhead, own timing.
        let early = ev(0, 0, run: 3, playing: false, 0x90, 50, 80)
        let earlyOff = ev(0, 10000, run: 3, playing: false, 0x80, 50, 0)
        let phrase = [early, earlyOff,
                      ev(0, 10000 + 20 * 48000, run: 3, playing: false, 0x90, 62, 110),
                      ev(0, 10000 + 20 * 48000 + 24000, run: 3, playing: false, 0x80, 62, 0),
                      ev(0, 10000 + 20 * 48000 + 48000, run: 3, playing: false, 0x90, 65, 70),
                      ev(0, 10000 + 20 * 48000 + 60000, run: 3, playing: false, 0x80, 65, 0)]
        let stopped = FlashbackCapture.midi(phrase, after: 0, sampleRate: sr, tempo: tempo, playhead: 8, cycleEnd: nil)
        check(stopped?.notes.count == 2, "R FLASHBACK: stopped, a silence of 8 s+ starts a new phrase (only the last is kept)")
        check(stopped?.notes.first?.start == 8 && stopped?.notes.first?.length == 1, "R FLASHBACK: stopped, the first note lands on the playhead")
        check(abs((stopped?.notes.last?.start ?? 0) - 10) < 1e-9 && abs((stopped?.notes.last?.length ?? 0) - 0.5) < 1e-9,
              "R FLASHBACK: stopped, later notes keep their timing at the project tempo")

        // Cycle: a note held across the wrap ends at the cycle end; passes are merged.
        let cycle = [ev(15.5, 0, run: 4, playing: true, 0x90, 67, 100), ev(0.25, 48000, run: 4, playing: true, 0x80, 67, 0),
                     ev(1.0, 60000, run: 4, playing: true, 0x90, 69, 100), ev(2.0, 84000, run: 4, playing: true, 0x80, 69, 0)]
        let cyc = FlashbackCapture.midi(cycle, after: 0, sampleRate: sr, tempo: tempo, playhead: 0, cycleEnd: 16)
        check(cyc?.notes.count == 2 && cyc?.notes.last?.pitch == 67 && cyc?.notes.last?.length == 0.5,
              "R FLASHBACK: a note held over the cycle wrap ends at the cycle end")
        // Still held when captured: closed, at least a 16th.
        let held = [ev(3, 0, run: 5, playing: true, 0x90, 72, 100)]
        check((FlashbackCapture.midi(held, after: 0, sampleRate: sr, tempo: tempo, playhead: 0, cycleEnd: nil)?.notes.first?.length ?? 0) >= 0.25,
              "R FLASHBACK: a key still held is captured with a length")
        check(FlashbackCapture.midi([], after: 0, sampleRate: sr, tempo: tempo, playhead: 0, cycleEnd: nil) == nil,
              "R FLASHBACK: nothing played, nothing captured")

        // MIDI history: oldest overwritten, order kept.
        let mring = FlashbackMIDIRing(capacity: 16)
        for i in 0..<20 { mring.push(beat: Double(i), clock: Int64(i), run: 0, playing: true, status: 0x90, pitch: 60, velocity: 1) }
        let snap = mring.snapshot()
        check(snap.count == 16 && snap.first?.seq == 5 && snap.last?.seq == 20 && snap.first?.beat == 4,
              "R FLASHBACK: the MIDI history keeps the newest events in order")

        // The Capture key lights on a note played, and goes grey once it is captured.
        let lit = FlashbackMIDIRing(capacity: 16)
        check(!lit.hasNew, "R FLASHBACK: the Capture key is grey with nothing played")
        lit.push(beat: 0, clock: 0, run: 0, playing: true, status: 0x90, pitch: 60, velocity: 100)
        lit.push(beat: 1, clock: 1, run: 0, playing: true, status: 0x80, pitch: 60, velocity: 0)
        check(lit.hasNew, "R FLASHBACK: the Capture key turns red when a note is caught")
        lit.capturedThrough = 2
        check(!lit.hasNew, "R FLASHBACK: the Capture key goes grey again once captured")
        lit.push(beat: 2, clock: 2, run: 0, playing: true, status: 0x80, pitch: 61, velocity: 0)
        check(!lit.hasNew, "R FLASHBACK: a stray note-off does not light the Capture key")

        // Audio history: one stretch while playing straight on; a jump starts another.
        let aring = FlashbackAudioRing()
        aring.prepare(frames: 100)
        let ones = [Float](repeating: 1, count: 60), twos = [Float](repeating: 2, count: 60)
        ones.withUnsafeBufferPointer { o in aring.push(o.baseAddress!, o.baseAddress!, count: 60, songFrame: 1000, playing: true, clock: 0) }
        twos.withUnsafeBufferPointer { t in aring.push(t.baseAddress!, t.baseAddress!, count: 60, songFrame: 1060, playing: true, clock: 60) }
        var lay = aring.layout()
        check(lay.segments.count == 1 && lay.written == 120 && lay.oldest == 20, "R FLASHBACK: input heard straight on is one stretch; the history wraps")
        let got = aring.copy(from: 0, to: 120)
        check(got.start == 20 && got.left.count == 100 && got.left.first == 1 && got.left[39] == 1 && got.left[40] == 2 && got.right.last == 2,
              "R FLASHBACK: the audio copy starts at the oldest frame still held, in order")
        ones.withUnsafeBufferPointer { o in aring.push(o.baseAddress!, o.baseAddress!, count: 10, songFrame: 0, playing: true, clock: 120) }
        lay = aring.layout()
        check(lay.segments.count == 2 && lay.segments[1].songFrame == 0 && lay.segments[1].start == 120, "R FLASHBACK: a cycle wrap starts a new stretch")
        aring.markBreak()
        ones.withUnsafeBufferPointer { o in aring.push(o.baseAddress!, o.baseAddress!, count: 10, songFrame: 10, playing: true, clock: 130) }
        check(aring.layout().segments.count == 3, "R FLASHBACK: input skipped (a take recorded it) starts a new stretch")

        // Which stretch (Logic's audio rules): only playback, at least 4 s, at most the last minute;
        // a pass that only just began gives way to the full pass before it.
        typealias Seg = FlashbackAudioRing.Segment
        let segs = [Seg(start: 0, songFrame: 0, playing: false), Seg(start: 1000, songFrame: 0, playing: true),
                    Seg(start: 1000 + 4 * 48000, songFrame: 0, playing: true)]
        let written: Int64 = 1000 + 4 * 48000 + 1000
        let cands = FlashbackCapture.audioCandidates(segments: segs, written: written, oldest: 0, captured: 0, sampleRate: sr)
        check(cands.first?.from == 1000 && cands.first?.to == 1000 + 4 * 48000, "R FLASHBACK: a cycle pass just begun gives way to the 4 s pass before")
        check(cands.count == 1, "R FLASHBACK: audio heard while stopped is never captured")
        check(FlashbackCapture.audioCandidates(segments: segs, written: written, oldest: 0, captured: written, sampleRate: sr).isEmpty,
              "R FLASHBACK: captured audio is not captured again")
        let short = [Seg(start: 0, songFrame: 0, playing: true)]
        check(FlashbackCapture.audioCandidates(segments: short, written: Int64(3.9 * 48000), oldest: 0, captured: 0, sampleRate: sr).isEmpty,
              "R FLASHBACK: under 4 s of playback captures no audio")
        let long = FlashbackCapture.audioCandidates(segments: short, written: 90 * 48000, oldest: 0, captured: 0, sampleRate: sr)
        check(long.first?.from == 30 * 48000 && long.first?.to == 90 * 48000, "R FLASHBACK: audio keeps at most the last minute")

        // Signal: silence (or noise under −54 dBFS) is not a performance.
        var l = [Float](repeating: 0, count: 48000)
        check(!FlashbackCapture.hasSignal(left: l, right: [Float](repeating: 0.0001, count: 48000)), "R FLASHBACK: silence is not captured")
        l[30000] = 0.2
        check(FlashbackCapture.hasSignal(left: l, right: l), "R FLASHBACK: a signal is found")
    }
}
