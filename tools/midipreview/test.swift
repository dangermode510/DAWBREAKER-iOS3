import Foundation

// Library › MIDI Files › Play: the player's preview, block by block, against exact frames.

var passed = 0, failed: [String] = []
func check(_ ok: Bool, _ msg: @autoclosure () -> String) { if ok { passed += 1 } else { failed.append(msg()) } }

let sr = 48000.0, tempo = 120.0, fpb = sr * 60 / tempo           // 24,000 frames a beat
let capacity = 1024
let out = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: capacity)
let none = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 1)

struct Heard: Equatable { let frame: Int64; let on: Bool; let pitch: Int; let velocity: Int }

/// Runs `blocks` blocks of `size` frames from song frame `from` (playing) or stopped, returning
/// every note event with its absolute frame (the stopped clock counts blocks from 0).
func run(_ p: MidiTrackPlayer, blocks: Int, size: Int = 256, playing: Bool, from: Int64 = 0, clockStart: Int64 = 0,
         plan: MidiPlan = .empty, each: ((Int) -> Void)? = nil) -> [Heard] {
    var heard: [Heard] = []
    var frame = from
    var clock = clockStart
    for k in 0..<blocks {
        each?(k)
        let h = HostTiming(tempo: tempo, beat: Double(frame) / fpb, playing: playing, recording: false, sampleRate: sr, valid: true, frame: frame)
        let n = p.process(frames: size, host: h, plan: plan, incoming: none, incomingCount: 0, out: out, capacity: capacity)
        let base = playing ? frame : clock
        for i in 0..<n {
            let e = out[i]
            let kind = e.b0 & 0xF0
            guard kind == 0x80 || kind == 0x90 else { continue }
            heard.append(Heard(frame: base + Int64(e.sampleOffset), on: kind == 0x90 && e.b2 > 0, pitch: Int(e.b1), velocity: Int(e.b2)))
        }
        if playing { frame += Int64(size) }
        clock += Int64(size)
    }
    return heard
}

/// Every note-on is ended by a note-off of its pitch before the next on of that pitch, or is the last.
func balanced(_ h: [Heard]) -> Bool {
    var held = Set<Int>()
    for e in h {
        if e.on { if held.contains(e.pitch) { return false }; held.insert(e.pitch) } else { held.remove(e.pitch) }
    }
    return true
}

// 1. Build: sorted, note-offs before note-ons on a beat, a note past the end cut there and its
//    note-off on beat 0, notes outside the loop dropped.
do {
    let c = MIDIPreviewClip(notes: [(60, 0, 1, 100), (64, 1, 1, 90), (67, 3.5, 2, 80), (72, 4.5, 1, 80), (48, 1, 0, 80)], lengthBeats: 4)
    check(c.lengthBeats == 4, "build: length \(c.lengthBeats)")
    check(c.events.count == 6, "build: \(c.events.count) events, expected 6 (a note past the loop and a zero-length note dropped)")
    check(c.events.first == MIDIPreviewClip.Event(beat: 0, pitch: 67, velocity: 0), "build: the note past the loop end must end on beat 0, first: \(String(describing: c.events.first))")
    let one = c.events.filter { $0.beat == 1 }
    check(one.count == 2 && one[0].velocity == 0 && one[1].velocity > 0, "build: on beat 1 the note-off must come before the note-on")
    check(zip(c.events, c.events.dropFirst()).allSatisfy { $0.beat <= $1.beat }, "build: events out of order")
}

// 2. Loop length from a file: whole bars of the opening meter, a hair past a bar line adds nothing.
check(MIDIPreviewBuild.loopLength(endBeats: 16, meter: nil) == 16, "length: 16 beats in 4/4")
check(MIDIPreviewBuild.loopLength(endBeats: 16.0004, meter: nil) == 16, "length: a rounding past the bar line must not add a bar")
check(MIDIPreviewBuild.loopLength(endBeats: 13, meter: nil) == 16, "length: 13 beats rounds up to 4 bars")
check(MIDIPreviewBuild.loopLength(endBeats: 11, meter: MIDIFile.MeterChange(beat: 0, numerator: 3, denominator: 4)) == 12, "length: 3/4 bars")
check(MIDIPreviewBuild.loopLength(endBeats: 0.5, meter: nil) == 4, "length: at least a bar")
check(MIDIPreviewBuild.loopLength(endBeats: 7, meter: MIDIFile.MeterChange(beat: 0, numerator: 6, denominator: 8)) == 9, "length: 6/8 bars are 3 beats")

// 3. A real factory pattern through the reader, the build and the player.
do {
    let app = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("Resources/MIDIPatterns")
    let files = ((try? FileManager.default.contentsOfDirectory(atPath: app.path)) ?? []).filter { $0.hasSuffix(".mid") }.sorted()
    check(files.count > 1000, "patterns: only \(files.count) files found in \(app.path)")
    var built = 0, notes = 0
    for name in files.prefix(200) {
        guard let data = try? Data(contentsOf: app.appendingPathComponent(name)), let f = try? MIDIFile.parse(data),
              let clip = MIDIPreviewBuild.clip(f) else { failed.append("patterns: \(name) did not build"); continue }
        built += 1
        notes += clip.events.filter { $0.velocity > 0 }.count
        let fileNotes = f.parts.flatMap(\.notes).filter { $0.startBeats < clip.lengthBeats }.count
        if clip.events.filter({ $0.velocity > 0 }).count != fileNotes { failed.append("patterns: \(name) lost notes") }
        if clip.lengthBeats.truncatingRemainder(dividingBy: 1) != 0 { failed.append("patterns: \(name) loop of \(clip.lengthBeats) beats") }
    }
    check(built == min(200, files.count), "patterns: \(built) built")
    print("midipreview: \(built) factory patterns built, \(notes) notes")
}

// 4. Stopped: every event on its exact frame, looping, and every note released.
let clip = MIDIPreviewClip(notes: [(60, 0, 1, 100), (64, 1.5, 0.5, 90), (67, 3.75, 0.5, 80)], lengthBeats: 4)
do {
    let p = MidiTrackPlayer()
    p.preview.set(clip)
    let h = run(p, blocks: Int(fpb * 8 / 256) + 1, playing: false)    // two passes and a block
    let ons = h.filter(\.on).map(\.frame)
    let expected: [Int64] = [0, 36000, 90000, 96000, 132000, 186000, 192000]
    check(ons == expected, "stopped: note-ons at \(ons), expected \(expected)")
    let offs = h.filter { !$0.on }.map(\.frame)
    check(offs.prefix(3) == [24000, 48000, 96000], "stopped: note-offs at \(offs.prefix(4)) (the note across the loop end must stop at the loop)")
    check(balanced(h), "stopped: a note was played again while held")
    // Stop: what is held is released in the next block, nothing after.
    p.preview.set(clip)
    let start = run(p, blocks: 2, playing: false)
    check(start.filter(\.on).count == 1, "stop: the restart must play beat 0")
    p.preview.set(nil)
    let after = run(p, blocks: 400, playing: false)
    check(after.count == 1 && !after[0].on && after[0].pitch == 60, "stop: expected one note-off for the held note, got \(after)")
}

// 5. Playing: locked to the bars (clip beat = song beat mod length), on exact frames, a song
//    locate picks up where the song is.
do {
    let p = MidiTrackPlayer()
    p.preview.set(clip)
    let from = Int64(fpb * 5)                                        // bar 2, beat 2 (clip beat 1)
    let h = run(p, blocks: Int(fpb * 4 / 256) + 1, playing: true, from: from)
    let ons = h.filter(\.on).map(\.frame)
    let expected: [Int64] = [Int64(fpb * 5.5), Int64(fpb * 7.75), Int64(fpb * 8)]
    check(ons == expected, "playing: note-ons at \(ons), expected \(expected) (bar-locked)")
    // A locate to song beat 10 (clip beat 2): what sounds stops, the next note is the one at 3.75.
    let jump = run(p, blocks: Int(fpb * 2 / 256), playing: true, from: Int64(fpb * 10))
    check(jump.filter(\.on).map(\.frame) == [Int64(fpb * 11.75)], "locate: note-ons \(jump.filter(\.on).map(\.frame))")
    check(balanced(h + jump), "playing: a note was played again while held")
    // Play → stop: the song's notes stop and the preview runs from its own top again.
    let stopped = run(p, blocks: 2, playing: false)
    check(stopped.contains { $0.on && $0.pitch == 60 && $0.frame == 0 }, "play → stop: the preview must start from its top, got \(stopped)")
}

// 6. Swapping clips mid-note releases the old one; panic releases the preview; the shape applies.
do {
    let p = MidiTrackPlayer()
    var shape = MidiShape.neutral
    shape.semitones = 12
    p.shape = shape
    p.preview.set(clip)
    let a = run(p, blocks: 3, playing: false)
    check(a.first == Heard(frame: 0, on: true, pitch: 72, velocity: 100), "shape: the preview must play through the track's transpose, got \(String(describing: a.first))")
    let other = MIDIPreviewClip(notes: [(50, 0, 4, 70)], lengthBeats: 4)
    p.preview.set(other)
    let b = run(p, blocks: 1, playing: false)
    check(b.prefix(2) == [Heard(frame: 0, on: false, pitch: 72, velocity: 0), Heard(frame: 0, on: true, pitch: 62, velocity: 70)],
          "swap: the old note must end before the new clip starts, got \(b)")
    let n = p.panic(out: out, capacity: capacity)
    check(n == 1 && out[0].b1 == 62 && out[0].b0 & 0xF0 == 0x80, "panic: the preview's held note must be released")
}

// 7. The preview and the track's own regions together: both play, nothing is recorded.
do {
    let p = MidiTrackPlayer()
    var r = Region(kind: .midi, name: "R", startBeats: 0, lengthBeats: 8)
    r.notes = [MidiNote(pitch: 40, startBeats: 0, lengthBeats: 1, velocity: 100)]
    let plan = MidiPlan.build(regions: [r])
    p.preview.set(clip)
    let h = run(p, blocks: Int(fpb / 256) + 1, playing: true, plan: plan)
    check(h.contains { $0.on && $0.pitch == 40 } && h.contains { $0.on && $0.pitch == 60 }, "with regions: both must play")
    var recorded = 0
    p.recordRing.drain { _ in recorded += 1 }
    check(recorded == 0, "the preview must never be recorded")
}

// 8. CPU: a dense two-bar clip (16 notes a beat) looping for a minute with the song playing.
do {
    var notes: [(pitch: Int, start: Double, length: Double, velocity: Int)] = []
    for s in 0..<128 { for k in 0..<4 { notes.append((48 + (s * 7 + k * 5) % 36, Double(s) / 16, 0.05 + Double(k) * 0.02, 60 + k * 10)) } }
    let dense = MIDIPreviewClip(notes: notes, lengthBeats: 8)
    let p = MidiTrackPlayer()
    p.preview.set(dense)
    let blocks = Int(sr * 60 / 256)
    var frame: Int64 = 0, emitted = 0
    let t0 = DispatchTime.now().uptimeNanoseconds
    for _ in 0..<blocks {
        let h = HostTiming(tempo: tempo, beat: Double(frame) / fpb, playing: true, recording: false, sampleRate: sr, valid: true, frame: frame)
        emitted += p.process(frames: 256, host: h, plan: .empty, incoming: none, incomingCount: 0, out: out, capacity: capacity)
        frame += 256
    }
    let pct = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e9 / 60 * 100
    print(String(format: "midipreview CPU: 512-note clip looping, %d events out: %.4f %% of one core", emitted, pct))
    check(pct < 0.25, String(format: "CPU %.3f %% of a core (aim 0.25 %%)", pct))
}

print("midipreview: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }
