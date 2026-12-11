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

        func midi(_ evs: [FlashbackMIDIEvent], after: Int64 = 0, playhead: Double = 0, cycle: FlashbackCapture.CycleSpan? = nil,
                  timing: Bool = true) -> FlashbackCapture.MIDICapture? {
            FlashbackCapture.midi(evs, after: after, sampleRate: sr, tempo: tempo, beatsPerBar: 4, playhead: playhead, cycle: cycle,
                                  stopModeTiming: timing)
        }

        // Played while playing: notes where they were heard.
        let played = [ev(4.0, 0, run: 1, playing: true, 0x90, 60, 100), ev(5.0, 24000, run: 1, playing: true, 0x80, 60, 0),
                      ev(5.0, 24000, run: 1, playing: true, 0x90, 64, 90), ev(6.5, 60000, run: 1, playing: true, 0x80, 64, 0)]
        let take = midi(played)
        check(take?.takes.count == 1 && take?.noteCount == 2, "R FLASHBACK: two notes played while playing are captured")
        check(take?.takes.first?.notes.first == FlashbackCapture.Note(pitch: 60, start: 4, length: 1, velocity: 100), "R FLASHBACK: a note keeps its beat and length")
        check(take?.takes.first?.notes.last?.length == 1.5 && take?.takes.first?.notes.last?.velocity == 90, "R FLASHBACK: second note's length and velocity")
        check(midi(played, after: take?.throughSeq ?? 0) == nil, "R FLASHBACK: what was captured is not captured again")

        // Stopped afterwards (a new run with no notes): the performance played while playing is still found.
        let thenStopped = played + [ev(0, 200000, run: 2, playing: false, 0xB0, 123, 0)]
        check(midi(thenStopped)?.noteCount == 2, "R FLASHBACK: stopping after playing still captures what was played")

        // Played while stopped: a pause of 20 s between events discards what came before it.
        let early = ev(0, 0, run: 3, playing: false, 0x90, 50, 80)
        let earlyOff = ev(0, 10000, run: 3, playing: false, 0x80, 50, 0)
        let t0: Int64 = 10000 + 21 * 48000
        let phrase = [early, earlyOff,
                      ev(0, t0, run: 3, playing: false, 0x90, 62, 110),
                      ev(0, t0 + 24000, run: 3, playing: false, 0x80, 62, 0),
                      ev(0, t0 + 48000, run: 3, playing: false, 0x90, 65, 70),
                      ev(0, t0 + 60000, run: 3, playing: false, 0x80, 65, 0)]
        let stopped = midi(phrase, playhead: 8)
        check(stopped?.noteCount == 2, "R FLASHBACK: stopped, a pause of 20 s+ discards the notes before it")
        check(stopped?.takes.first?.notes.first?.start == 8 && stopped?.takes.first?.notes.first?.length == 1, "R FLASHBACK: stopped, the first note lands on the playhead")
        check(abs((stopped?.takes.first?.notes.last?.start ?? 0) - 10) < 1e-9 && abs((stopped?.takes.first?.notes.last?.length ?? 0) - 0.5) < 1e-9,
              "R FLASHBACK: stopped, later notes keep their timing at the project tempo")
        check(stopped?.visibleFrom == nil, "R FLASHBACK: stopped, no long pause = every note visible")
        // A pause under 20 s keeps the earlier notes; 1.5 bars (3 s at 120 BPM in 4/4) or more hides them.
        let t1: Int64 = 10000 + 10 * 48000
        let pause = [early, earlyOff, ev(0, t1, run: 6, playing: false, 0x90, 62, 110), ev(0, t1 + 24000, run: 6, playing: false, 0x80, 62, 0)]
            .map { e -> FlashbackMIDIEvent in var x = e; x.run = 6; return x }
        let hid = midi(pause, playhead: 8)
        check(hid?.noteCount == 2, "R FLASHBACK: stopped, a pause under 20 s keeps the earlier notes")
        check(hid?.visibleFrom == 8 && hid?.takes.first?.notes.last?.start == 8, "R FLASHBACK: stopped, the note after a 1.5 bar pause lands on the playhead")
        check(abs((hid?.takes.first?.notes.first?.start ?? 0) - (8 - Double(t1) / 24000)) < 1e-9,
              "R FLASHBACK: stopped, notes before a 1.5 bar pause are kept before the visible start")
        let shortPause = [early, earlyOff, ev(0, 10000 + 48000, run: 7, playing: false, 0x90, 62, 110)]
            .map { e -> FlashbackMIDIEvent in var x = e; x.run = 7; return x }
        check(midi(shortPause, playhead: 0)?.visibleFrom == nil, "R FLASHBACK: stopped, a pause under 1.5 bars hides nothing")
        // Stop-mode timing off: every note on the playhead, one tick long.
        let flat = midi(pause, playhead: 8, timing: false)
        check(flat?.noteCount == 2 && flat?.takes.first?.notes.allSatisfy({ $0.start == 8 && $0.length == FlashbackCapture.tickBeats }) == true,
              "R FLASHBACK: stop-mode timing off puts every note on the playhead, one tick long")

        // Cycle (bars 1-4, beats 0-16): each pass with notes is its own take; a held note ends at the cycle end.
        let cyc16 = FlashbackCapture.CycleSpan(start: 0, end: 16)
        func cev(_ beat: Double, _ clock: Int64, lap: UInt32, _ status: UInt8, _ pitch: UInt8, _ vel: UInt8) -> FlashbackMIDIEvent {
            var e = ev(beat, clock, run: 4, playing: true, status, pitch, vel); e.lap = lap; return e
        }
        let laps = [cev(2, 0, lap: 0, 0x90, 60, 100), cev(3, 24000, lap: 0, 0x80, 60, 0),
                    cev(15.5, 300000, lap: 0, 0x90, 67, 100), cev(0.25, 400000, lap: 1, 0x80, 67, 0),
                    cev(2, 450000, lap: 1, 0x90, 62, 100), cev(3, 474000, lap: 1, 0x80, 62, 0),
                    // lap 2: nothing played; lap 3: one note
                    cev(4, 1300000, lap: 3, 0x90, 64, 90), cev(5, 1324000, lap: 3, 0x80, 64, 0)]
        let cyc = midi(laps, cycle: cyc16)
        check(cyc?.takes.count == 3, "R FLASHBACK: Cycle on, each pass with notes is its own take (a silent pass makes none)")
        check(cyc?.takes[0].notes.map(\.pitch) == [60, 67] && cyc?.takes[1].notes.map(\.pitch) == [62] && cyc?.takes[2].notes.map(\.pitch) == [64],
              "R FLASHBACK: Cycle on, notes are never stacked from different passes")
        check(cyc?.takes[0].notes.last?.length == 0.5, "R FLASHBACK: a note held over the cycle wrap ends at the cycle end")
        check(cyc?.takes[1].notes.first?.start == 2 && cyc?.takes[2].notes.first?.start == 4, "R FLASHBACK: every take keeps the beats it was played at")
        // Timed a hair past the wrap (plug-in delay or a block that wrapped part way): the right pass.
        let edge = [cev(1, 0, lap: 0, 0x90, 60, 100), cev(2, 24000, lap: 0, 0x80, 60, 0),
                    cev(16.1, 340000, lap: 0, 0x90, 61, 100), cev(17, 360000, lap: 0, 0x80, 61, 0),
                    cev(-0.05, 700000, lap: 2, 0x90, 63, 100), cev(1, 720000, lap: 2, 0x80, 63, 0)]
        let e2 = midi(edge, cycle: cyc16)
        check(e2?.takes.count == 2 && abs((e2?.takes[1].notes.first?.start ?? 0) - 0.1) < 1e-9 && abs((e2?.takes[1].notes.first?.length ?? 0) - 0.9) < 1e-9,
              "R FLASHBACK: a note timed just past the cycle end belongs to the next pass")
        check(abs((e2?.takes[1].notes.last?.start ?? 0) - 15.95) < 1e-9 && e2?.takes[1].notes.last?.pitch == 63,
              "R FLASHBACK: a note timed just before the cycle start belongs to the pass before")
        // Cycle off: everything played in the run is one take.
        check(midi(laps)?.takes.count == 1, "R FLASHBACK: Cycle off, the whole play is one take")
        // Controller moves are kept with the notes.
        let pedal = [cev(1, 0, lap: 0, 0xB0, 64, 127), cev(1, 0, lap: 0, 0x90, 60, 100), cev(3, 48000, lap: 0, 0x80, 60, 0), cev(3, 48000, lap: 0, 0xB0, 64, 0)]
        let ped = midi(pedal)
        check(ped?.takes.first?.controls.count == 2 && ped?.takes.first?.controls.first == FlashbackCapture.Control(beat: 1, status: 0xB0, data1: 64, data2: 127),
              "R FLASHBACK: the sustain pedal is captured with the notes")
        check(ped?.noteCount == 1 && ped?.takes.first?.notes.first?.length == 2, "R FLASHBACK: a controller is not an All Notes Off")

        // Still held when captured: closed, at least a 16th.
        let held = [ev(3, 0, run: 5, playing: true, 0x90, 72, 100)]
        check((midi(held)?.takes.first?.notes.first?.length ?? 0) >= 0.25, "R FLASHBACK: a key still held is captured with a length")
        check(midi([]) == nil, "R FLASHBACK: nothing played, nothing captured")

        // Smart Tempo › Adapt: the tempo a phrase was played at, from its note starts.
        func onsets(bpm: Double, count: Int, swing: Double = 0) -> [(seconds: Double, weight: Double)] {
            var out: [(seconds: Double, weight: Double)] = []
            for k in 0..<count {
                let late: Double = k % 2 == 1 ? swing : 0
                let w: Double = k % 4 == 0 ? 1.0 : 0.7
                out.append((seconds: Double(k) * 60 / bpm + late, weight: w))
            }
            return out
        }
        let t96 = FlashbackCapture.midiTempo(onsets: onsets(bpm: 96, count: 16), around: 120)
        check(t96.map { abs($0 - 96) < 0.6 } == true, "R FLASHBACK: Adapt finds 96 BPM from quarter notes (got \(t96 ?? 0))")
        let t140 = FlashbackCapture.midiTempo(onsets: onsets(bpm: 140, count: 24, swing: 0.008), around: 120)
        check(t140.map { abs($0 - 140) < 1.5 } == true, "R FLASHBACK: Adapt finds 140 BPM played a little loose (got \(t140 ?? 0))")
        let eighths = FlashbackCapture.midiTempo(onsets: onsets(bpm: 200, count: 24), around: 100)
        check(eighths.map { abs($0 - 100) < 1 } == true, "R FLASHBACK: Adapt picks the tempo nearest the project's when eighths could be quarters (got \(eighths ?? 0))")
        check(FlashbackCapture.midiTempo(onsets: onsets(bpm: 96, count: 3), around: 120) == nil, "R FLASHBACK: Adapt needs more than three notes")
        // Retimed: each note keeps its moment in seconds at the new tempo.
        let n1 = FlashbackCapture.Note(pitch: 60, start: 8, length: 1, velocity: 90)
        let n2 = FlashbackCapture.Note(pitch: 62, start: 9.25, length: 0.5, velocity: 90)
        let free = FlashbackCapture.MIDICapture(takes: [FlashbackCapture.MIDITake(notes: [n1, n2])], throughSeq: 1, playing: false, lastClock: 0, visibleFrom: 8)
        let re = FlashbackCapture.retimed(free, factor: 96.0 / 120, anchor: 8)
        check(re.takes[0].notes[0].start == 8 && abs(re.takes[0].notes[1].start - 9) < 1e-9 && abs(re.takes[0].notes[1].length - 0.4) < 1e-9 && re.visibleFrom == 8,
              "R FLASHBACK: Adapt retimes the capture around the playhead")

        // Record Automation with MIDI Regions: the moves made with the captured MIDI.
        var mh = FlashbackMoveHistory<String>(capacity: 16)
        let trk = UUID(), other = UUID()
        mh.record(track: trk, target: "VOL", value: -6, beat: 1, run: 4, lap: 0)
        mh.record(track: trk, target: "VOL", value: -5, beat: 1.001, run: 4, lap: 0)
        mh.record(track: trk, target: "PAN", value: 0.5, beat: 2, run: 4, lap: 1)
        mh.record(track: other, target: "VOL", value: 0, beat: 2, run: 4, lap: 1)
        mh.record(track: trk, target: "VOL", value: -12, beat: 3, run: 3, lap: 0)
        check(mh.moves(track: trk, run: 4).count == 3 && mh.moves(track: trk, run: 4, lap: 1).map(\.target) == ["PAN"],
              "R FLASHBACK: moves are kept per track, play and cycle pass")
        let pts = FlashbackCapture.automationPoints(mh.moves(track: trk, run: 4))
        check(pts["VOL"]?.count == 1 && pts["VOL"]?.first?.value == -5 && pts["PAN"]?.first?.beat == 2,
              "R FLASHBACK: moves become automation points, one per 64th (the last wins)")
        mh.markCaptured(track: trk)
        check(mh.moves(track: trk, run: 4).isEmpty && mh.moves(track: other, run: 4).count == 1, "R FLASHBACK: captured moves are not captured again")
        for k in 0..<20 { mh.record(track: trk, target: "VOL", value: Double(k), beat: Double(k), run: 5, lap: 0) }
        check(mh.moves(track: trk, run: 5).count == 16 && mh.moves(track: trk, run: 5).first?.value == 4, "R FLASHBACK: the move history keeps the newest moves")

        // Capture Recording writes to the selected tracks only.
        let roles: [String: FlashbackCapture.TrackRole] = ["keys": .midi, "bass": .midi, "vox": .audio, "gtr": .audio, "bus": .other]
        let role = { (id: String) in roles[id] ?? .other }
        let one = FlashbackCapture.targets(selected: ["keys"], role: role)
        check(one == .init(midi: ["keys"], audio: []), "R FLASHBACK: one MIDI track selected, only it is captured (bass with notes is left alone)")
        let mixed = FlashbackCapture.targets(selected: ["keys", "vox", "bus"], role: role)
        check(mixed == .init(midi: ["keys"], audio: ["vox"]), "R FLASHBACK: several selected tracks, each MIDI and audio one among them is captured, no others")
        check(FlashbackCapture.targets(selected: ["vox"], role: role).midi.isEmpty, "R FLASHBACK: an audio track selected takes no MIDI from other tracks")
        check(FlashbackCapture.targets(selected: [String](), role: role).isEmpty, "R FLASHBACK: nothing selected, nothing captured")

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

        // Which audio (audio rules): only playback, at least 4 s of it, at most the last minute,
        // each play its own pass, each cycle pass its own lap.
        typealias Seg = FlashbackAudioRing.Segment
        let f4 = Int64(4 * 48000)
        let segs = [Seg(start: 0, songFrame: 0, playing: false, run: 1), Seg(start: 1000, songFrame: 0, playing: true, run: 2)]
        var written: Int64 = 1000 + f4 + 1000
        var passes = FlashbackCapture.audioPasses(segments: segs, written: written, oldest: 0, captured: 0, sampleRate: sr)
        check(passes.count == 1 && passes[0].laps.count == 1 && passes[0].laps[0].from == 1000 && passes[0].laps[0].to == written,
              "R FLASHBACK: audio heard while playing is captured, never what was heard while stopped")
        check(FlashbackCapture.audioPasses(segments: segs, written: written, oldest: 0, captured: written, sampleRate: sr).isEmpty,
              "R FLASHBACK: captured audio is not captured again")
        let short = [Seg(start: 0, songFrame: 0, playing: true, run: 1)]
        check(FlashbackCapture.audioPasses(segments: short, written: Int64(3.9 * 48000), oldest: 0, captured: 0, sampleRate: sr).isEmpty,
              "R FLASHBACK: under 4 s of playback captures no audio")
        let long = FlashbackCapture.audioPasses(segments: short, written: 90 * 48000, oldest: 0, captured: 0, sampleRate: sr)
        check(long.first?.laps.first?.from == 30 * 48000 && long.first?.laps.first?.to == 90 * 48000 && long.first?.laps.first?.songFrame == 30 * 48000,
              "R FLASHBACK: audio keeps at most the last minute")
        // Stop, move the playhead, play again: two plays, two regions.
        let twoPlays = [Seg(start: 0, songFrame: 0, playing: true, run: 1), Seg(start: 5 * 48000, songFrame: 96000, playing: true, run: 3)]
        written = 10 * 48000
        passes = FlashbackCapture.audioPasses(segments: twoPlays, written: written, oldest: 0, captured: 0, sampleRate: sr)
        check(passes.count == 2 && passes[0].laps[0].songFrame == 0 && passes[1].laps[0].songFrame == 96000,
              "R FLASHBACK: each play (stop, move, play) is its own region")
        // Cycle of 2 s (1 bar at 120 BPM): five passes; each is a lap (shorter than 4 s, but a full pass).
        let lapF: Int64 = 96000
        var cycSegs = [Seg(start: 0, songFrame: 0, playing: true, run: 9, lap: 0)]
        for k in 1..<5 { cycSegs.append(Seg(start: Int64(k) * lapF, songFrame: 0, playing: true, run: 9, lap: UInt32(k))) }
        written = 4 * lapF + 30000             // the last pass only just begun (0.6 s)
        passes = FlashbackCapture.audioPasses(segments: cycSegs, written: written, oldest: 0, captured: 0, sampleRate: sr, lapFrames: lapF)
        check(passes.count == 1 && passes[0].laps.count == 4, "R FLASHBACK: Cycle on, each full pass is its own take; a pass just begun is left out")
        check(passes[0].laps.map(\.from) == [0, lapF, 2 * lapF, 3 * lapF] && passes[0].laps.allSatisfy { $0.songFrame == 0 && $0.frames == lapF },
              "R FLASHBACK: Cycle on, every take lines up with the cycle start")
        written = 4 * lapF + 60000             // past half a pass: kept
        check(FlashbackCapture.audioPasses(segments: cycSegs, written: written, oldest: 0, captured: 0, sampleRate: sr, lapFrames: lapF).first?.laps.count == 5,
              "R FLASHBACK: Cycle on, a pass more than half played is a take too")
        check(FlashbackCapture.audioPasses(segments: Array(cycSegs.prefix(2)), written: lapF + 50000, oldest: 0, captured: 0, sampleRate: sr, lapFrames: lapF).isEmpty,
              "R FLASHBACK: Cycle on, under 4 s of playback captures nothing")
        // A minute cap with Cycle on: only the newest passes inside the last minute.
        var many: [Seg] = []
        for k in 0..<40 { many.append(Seg(start: Int64(k) * lapF, songFrame: 0, playing: true, run: 11, lap: UInt32(k))) }
        written = 40 * lapF
        passes = FlashbackCapture.audioPasses(segments: many, written: written, oldest: 0, captured: 0, sampleRate: sr, lapFrames: lapF)
        check(passes.first?.laps.count == 30 && passes.first?.laps.first?.from == 10 * lapF, "R FLASHBACK: Cycle on, at most the last minute of passes")
        // The ring tells a pass from the next by its lap, even with the song frames running on.
        let lring = FlashbackAudioRing()
        lring.prepare(frames: 1000)
        ones.withUnsafeBufferPointer { o in
            lring.push(o.baseAddress!, o.baseAddress!, count: 10, songFrame: 0, playing: true, clock: 0, run: 1, lap: 0)
            lring.push(o.baseAddress!, o.baseAddress!, count: 10, songFrame: 10, playing: true, clock: 10, run: 1, lap: 1)
            lring.push(o.baseAddress!, o.baseAddress!, count: 10, songFrame: 20, playing: true, clock: 20, run: 2, lap: 1)
        }
        check(lring.layout().segments.map(\.lap) == [0, 1, 1] && lring.layout().segments.map(\.run) == [1, 1, 2],
              "R FLASHBACK: a new cycle pass or a new play starts a new stretch")
        // Signal: the Capture key only lights for input with signal in it.
        let quiet = FlashbackAudioRing()
        quiet.prepare(frames: 1000)
        let zeros = [Float](repeating: 0, count: 100)
        zeros.withUnsafeBufferPointer { z in quiet.push(z.baseAddress!, z.baseAddress!, count: 100, songFrame: 0, playing: true, clock: 0) }
        check(!quiet.hasSignal(after: 0), "R FLASHBACK: silence does not light the Capture key")
        var blip = zeros; blip[40] = 0.3
        blip.withUnsafeBufferPointer { z in quiet.push(z.baseAddress!, z.baseAddress!, count: 100, songFrame: 100, playing: true, clock: 100) }
        check(quiet.hasSignal(after: 0) && quiet.hasSignal(after: 140) && !quiet.hasSignal(after: 141), "R FLASHBACK: the history knows where the last signal was")

        // Signal: silence (or noise under −54 dBFS) is not a performance.
        var l = [Float](repeating: 0, count: 48000)
        check(!FlashbackCapture.hasSignal(left: l, right: [Float](repeating: 0.0001, count: 48000)), "R FLASHBACK: silence is not captured")
        l[30000] = 0.2
        check(FlashbackCapture.hasSignal(left: l, right: l), "R FLASHBACK: a signal is found")
        l[30500] = -0.1
        check(FlashbackCapture.signalSpan(left: l, right: l, lead: 4800, tail: 12000) == 25200..<42501,
              "R FLASHBACK: the region starts just before the first signal and ends just after the last")
        check(FlashbackCapture.signalSpan(left: l, right: l, lead: 40000, tail: 40000) == 0..<48000, "R FLASHBACK: the lead and tail stay inside the audio")
    }
}
