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


// 9. Read a hand-authored standard SMF2CLIP file, not one produced by our exporter.
// Deliberately use low velocity/controller bits that a MIDI 1 round trip destroys,
// two UMP addresses sharing one note number and a natural release on the loop edge.
let nativeAttackA: UInt32 = 0x43953C03, nativeAttackB: UInt32 = 0x49923C03
let nativeOffA: UInt32 = 0x43853C03, nativeOffB: UInt32 = 0x49823C03
let nativeAttackC: UInt32 = 0x43954303, nativeOffC: UInt32 = 0x43854303
let nativeSustain: UInt32 = 0x43B54000, nativeBend: UInt32 = 0x43E50000
let nativePerNote: UInt32 = 0x43653C00, nativePoly: UInt32 = 0x49A23C00
let nativeProgram: UInt32 = 0x43C50000
let aOn: UInt32 = 0x93217880, aOff: UInt32 = 0x456778A0
let bOn: UInt32 = 0xC3D47800, bOff: UInt32 = 0x12347800
let cOn: UInt32 = 0xABCD8640, cOff: UInt32 = 0x24688640
let sustainValue: UInt32 = 0x9ABCDEF1, bendValue: UInt32 = 0x81ABCDEF
let perNoteValue: UInt32 = 0x7F123456, polyValue: UInt32 = 0x12345678

func smf2Fixture() -> Data {
    var bytes = Data("SMF2CLIP".utf8)
    func word(_ w: UInt32) {
        bytes.append(UInt8(truncatingIfNeeded: w >> 24))
        bytes.append(UInt8(truncatingIfNeeded: w >> 16))
        bytes.append(UInt8(truncatingIfNeeded: w >> 8))
        bytes.append(UInt8(truncatingIfNeeded: w))
    }
    func packet(_ delta: UInt32, _ words: [UInt32]) {
        word(0x00400000 | delta)
        for w in words { word(w) }
    }
    packet(0, [0x003001E0])                       // DCTPQ = 480
    packet(0, [0xF0200000, 0, 0, 0])              // Start of Clip
    packet(0, [nativeSustain, sustainValue])
    packet(0, [nativeAttackA, aOn])
    packet(0, [nativeProgram, 0x07000000])        // file audition never changes the patch
    packet(120, [nativeAttackB, bOn])             // beat 0.25
    packet(120, [nativeBend, bendValue])          // beat 0.5
    packet(0, [nativePerNote, perNoteValue])
    packet(0, [nativePoly, polyValue])
    packet(240, [nativeOffA, aOff])               // beat 1
    packet(240, [nativeOffB, bOff])               // beat 1.5
    packet(960, [nativeAttackC, cOn])             // beat 3.5
    packet(240, [nativeOffC, cOff])               // beat 4 — recorded release value, not synthetic
    packet(0, [0xF0210000, 0, 0, 0])
    return bytes
}

struct NativeHeard: Equatable {
    let frame: Int64
    let w0: UInt32
    let w1: UInt32
    let port: UInt8
}

/// Collect precisely the events from the real track player, including native-only
/// statuses, through uneven callback partitions and a final partial block.
func nativeRun(_ p: MidiTrackPlayer, count: Int, block: Int, playing: Bool = false,
               start: Int64 = 0, run: UInt32 = 0, shapeAt: ((Int64) -> Void)? = nil) -> [NativeHeard] {
    var heard: [NativeHeard] = []
    var at = start
    let end = start + Int64(count)
    while at < end {
        let nFrames = min(block, Int(end - at))
        shapeAt?(at)
        let h = HostTiming(tempo: tempo, beat: playing ? Double(at) / fpb : 0,
                           playing: playing, recording: true, sampleRate: sr, valid: true,
                           frame: playing ? at : 0, clock: at, run: run)
        let n = p.process(frames: nFrames, host: h, plan: .empty, incoming: none,
                          incomingCount: 0, out: out, capacity: capacity)
        for i in 0..<n {
            let e = out[i]
            check(e.sampleOffset >= 0 && Int(e.sampleOffset) < nFrames, "native: event outside render block")
            heard.append(NativeHeard(frame: at + Int64(e.sampleOffset), w0: e.umpWord0, w1: e.umpWord1, port: e.port))
        }
        at += Int64(nFrames)
    }
    return heard
}

func nativeOrder(_ events: [NativeHeard]) -> [NativeHeard] {
    events.sorted {
        if $0.frame != $1.frame { return $0.frame < $1.frame }
        if $0.w0 != $1.w0 { return $0.w0 < $1.w0 }
        return $0.w1 < $1.w1
    }
}

do {
    let file = try MIDIFile.parse(smf2Fixture())
    check(file.nativeClip && file.parts.count == 2 && file.endBeats == 4, "native: fixture parser must retain 2 independent group/channel parts and duration")
    guard let nativeClip = MIDIPreviewBuild.clip(file) else {
        throw MIDIFile.ReadError.noNotes
    }
    check(nativeClip.hasNative && nativeClip.lengthBeats == 4, "native: legacy audition downgrade in file builder")
    check(nativeClip.events.allSatisfy { $0.voice != nil }, "native: event lost its original UMP payload")
    check(nativeClip.events.count == 10, "native: 6 note events and 4 controllers (no patch changes)")
    check(!nativeClip.events.contains { $0.voice?.kind == 0xC0 }, "native: audition must not switch patches")
    check(nativeClip.events.contains { $0.beat == 0 && $0.voice?.word0 == nativeOffC && $0.voice?.word1 == cOff },
          "native: natural loop-edge release must preserve its velocity and attribute")
    check(MIDIPreviewPlayback(nativeClip).nativeHeld?.entries.count == MIDIActiveTable.liveCapacity &&
          MIDIPreviewPlayback(nativeClip).nativeResets?.entries.count == MIDIActiveTable.liveCapacity,
          "native: bounded preallocated realtime state")
    let legacy = MIDIPreviewPlayback(clip)
    check(legacy.nativeHeld == nil && legacy.nativeResets == nil, "legacy: don't allocate native audition tables for MIDI 1")

    // Independent absolute-sample oracle for exactly two full passes and one frame of pass 3.
    // Release and expression resets occur at each boundary before the new attacks.
    let loopFrames = Int64(96000)
    let port = MidiTrackPlayer.regionPort
    var expected: [NativeHeard] = []
    func add(_ frame: Int64, _ w0: UInt32, _ w1: UInt32) {
        expected.append(NativeHeard(frame: frame, w0: w0, w1: w1, port: port))
    }
    for lap in 0...2 {
        let f = Int64(lap) * loopFrames
        if lap > 0 {
            add(f, nativeOffC, cOff)
            add(f, nativeSustain, 0)
            add(f, nativeBend, 0x80000000)
            add(f, nativePerNote, 0x80000000)
            add(f, nativePoly, 0)
        }
        add(f, nativeSustain, sustainValue)
        add(f, nativeAttackA, aOn)
        if lap == 2 { break }
        add(f + 6000, nativeAttackB, bOn)
        add(f + 12000, nativeBend, bendValue)
        add(f + 12000, nativePerNote, perNoteValue)
        add(f + 12000, nativePoly, polyValue)
        add(f + 24000, nativeOffA, aOff)
        add(f + 36000, nativeOffB, bOff)
        add(f + 84000, nativeAttackC, cOn)
    }
    for size in [32, 127, 256, 1000, 1024] {
        let p = MidiTrackPlayer()
        p.preview.set(nativeClip)
        let actual = nativeRun(p, count: Int(loopFrames * 2 + 1), block: size)
        check(nativeOrder(actual) == nativeOrder(expected), "native: \(actual.count) events instead of \(expected.count), exact frames/words for block size \(size); actual=\(nativeOrder(actual))")
        var recorded = 0
        p.recordRing.drain { _ in recorded += 1 }
        check(recorded == 0, "native: preview events must never be recorded even with record enabled")
    }

    // Same immutable clip is safe on two players (separate held/reset state). Stop while
    // independent addresses for one pitch are held and all temporary expression controls set.
    let p = MidiTrackPlayer(), second = MidiTrackPlayer()
    p.preview.set(nativeClip); second.preview.set(nativeClip)
    let began = nativeRun(p, count: 12001, block: 127)
    let other = nativeRun(second, count: 12001, block: 127)
    check(began == other, "native: simultaneous preview state must not leak between players")
    p.preview.set(nil)
    let stopped = nativeRun(p, count: 32, block: 32, start: 12001)
    let stoppedWords = [
        NativeHeard(frame: 12001, w0: 0x43853C00, w1: 0, port: port),
        NativeHeard(frame: 12001, w0: 0x49823C00, w1: 0, port: port),
        NativeHeard(frame: 12001, w0: nativeSustain, w1: 0, port: port),
        NativeHeard(frame: 12001, w0: nativeBend, w1: 0x80000000, port: port),
        NativeHeard(frame: 12001, w0: nativePerNote, w1: 0x80000000, port: port),
        NativeHeard(frame: 12001, w0: nativePoly, w1: 0, port: port)
    ]
    check(nativeOrder(stopped) == nativeOrder(stoppedWords), "native stop: release both addresses and all temporary reset values")
    check(nativeRun(p, count: 256, block: 256, start: 12033).isEmpty, "native stop: events leaked after stop")
    let n = second.panic(out: out, capacity: capacity)
    let panic = (0..<n).map { i in NativeHeard(frame: 12001 + Int64(out[i].sampleOffset),
                                             w0: out[i].umpWord0, w1: out[i].umpWord1, port: out[i].port) }
    check(nativeOrder(panic) == nativeOrder(stoppedWords), "native panic: release both voices + all expression")

    // Track shape changes pitch and visible velocity without discarding captured low bits.
    // An already held note's release must follow its attack, not a later transpose.
    let shaped = MidiTrackPlayer()
    var trackShape = MidiShape.neutral
    trackShape.semitones = 12; trackShape.velocity = 3
    shaped.shape = trackShape
    shaped.preview.set(nativeClip)
    let head = nativeRun(shaped, count: 12001, block: 127)
    let mappedA = UMPVoice(word0: nativeAttackA, word1: aOn)!.withPitch(72).withVelocity(0x9921)
    check(head.contains { $0.frame == 0 && $0.w0 == mappedA.word0 && $0.w1 == mappedA.word1 },
          "native shape: transpose 7.9 pitch attribute and preserve full attack velocity")
    let mappedPerNote = UMPVoice(word0: nativePerNote, word1: perNoteValue)!.withPitch(72)
    check(head.contains { $0.frame == 12000 && $0.w0 == mappedPerNote.word0 && $0.w1 == perNoteValue },
          "native shape: per-note bend must follow mapped attack")
    trackShape.semitones = -12
    shaped.shape = trackShape
    let tail = nativeRun(shaped, count: 24000, block: 127, start: 12001)
    let mappedRelease = UMPVoice(word0: nativeOffA, word1: aOff)!.withPitch(72)
    check(tail.contains { $0.frame == 24000 && $0.w0 == mappedRelease.word0 && $0.w1 == mappedRelease.word1 },
          "native shape: held release must preserve exact recorded data on old mapped pitch")

    // Same-address overlap retriggers only that address. Its first release must
    // not kill the second attack early, and the last release keeps its native data.
    let attack = UMPVoice(word0: nativeAttackA, word1: aOn)!
    let release = UMPVoice(word0: nativeOffA, word1: aOff)!
    var first = MidiNote(pitch: 60, startBeats: 0, lengthBeats: 2, velocity: Int(attack.projection.2))
    first.setRecordedVoice(on: attack, off: release)
    var overlapping = MidiNote(pitch: 60, startBeats: 0.5, lengthBeats: 0.5, velocity: Int(attack.projection.2))
    overlapping.setRecordedVoice(on: attack, off: release)
    let overlapClip = MIDIPreviewClip(fileNotes: [first, overlapping], nativeControls: [], lengthBeats: 4)
    let overlapPlayer = MidiTrackPlayer()
    overlapPlayer.preview.set(overlapClip)
    let retriggers = nativeRun(overlapPlayer, count: 48001, block: 127)
    check(retriggers == [
        NativeHeard(frame: 0, w0: nativeAttackA, w1: aOn, port: port),
        NativeHeard(frame: 12000, w0: 0x43853C00, w1: 0, port: port),
        NativeHeard(frame: 12000, w0: nativeAttackA, w1: aOn, port: port),
        NativeHeard(frame: 48000, w0: nativeOffA, w1: aOff, port: port)
    ], "native overlap: retrigger only this address; keep sounding until the last matching release")
    let truncated = MIDIPreviewClip(fileNotes: [first], nativeControls: [], lengthBeats: 1)
    check(truncated.events.contains { $0.beat == 0 && $0.voice?.word0 == 0x43853C00 && $0.voice?.word1 == 0 },
          "native clipping: end early with synthetic release rather than a later recorded attribute")

    let rejected = MidiTrackPlayer()
    var limited = MidiShape.neutral; limited.keyHigh = 59; rejected.shape = limited
    rejected.preview.set(nativeClip)
    let quiet = nativeRun(rejected, count: 48001, block: 127)
    check(quiet.allSatisfy { event in
        UMPVoice(word0: event.w0, word1: event.w1)?.isNoteAddressed == false
    }, "native shape: rejected addresses must not emit notes or per-note expression")

    // Real transport location: a whole-period locate has the same modulo beat but a
    // different run; held notes must end and restart on the proper native address.
    let located = MidiTrackPlayer()
    located.preview.set(nativeClip)
    _ = nativeRun(located, count: 256, block: 256, playing: true, run: 1)
    let jump = nativeRun(located, count: 256, block: 256, playing: true, start: 96000, run: 2)
    check(jump.contains { $0.frame == 96000 && $0.w0 == 0x43853C00 && $0.w1 == 0 } &&
          jump.contains { $0.frame == 96000 && $0.w0 == nativeAttackA && $0.w1 == aOn },
          "native locate: same phase in a different run must release then restart")
} catch {
    check(false, "native fixture: \(error)")
}

print("midipreview: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }
