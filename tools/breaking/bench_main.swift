// BreaKing's engine CPU on Linux (tools/breaking/check.sh): the built-in BreaKing's KnockEngine
// with a factory kit (synthesized pads, as the engine plays them), driven like DAWBREAKER drives
// it: MIDI with sample offsets in 256-frame blocks at 48 kHz, the DAW's clock running.
import Foundation

let rate = 48_000.0, frames = 256, seconds = 20.0
var failures = 0
func check(_ ok: Bool, _ what: String) { print((ok ? "ok   " : "FAIL ") + what); if !ok { failures += 1 } }

func bench(_ name: String, fx: Bool, only: [KParam]? = nil, mode: Float = 0) -> (avg: Double, peak: Double) {
    let engine = KnockEngine()
    engine.prepare(sampleRate: rate, maxFrames: frames)
    let def = KitLibrary.factory[0]
    let samples = (0..<Pad.count).map { DrumSynth.render(def.pads[$0], sampleRate: rate, seed: UInt32($0 + 1)) }
    engine.kitHandoff.publish(KitBuffers(name: def.name, samples: samples, settings: Array(repeating: PadSettings(), count: Pad.count),
                                         bassHz: def.bassHz, renderSampleRate: rate))
    engine.setParam(.soundMode, mode)
    if fx {
        for p in only ?? allFX {
            engine.setParam(p, 0.7)
        }
    }
    let l = UnsafeMutablePointer<Float>.allocate(capacity: frames), r = UnsafeMutablePointer<Float>.allocate(capacity: frames)
    let blocks = Int(seconds * rate) / frames
    var times: [Double] = []
    times.reserveCapacity(blocks)
    var beat = 0.0, peakOut: Float = 0, sum = 0.0
    let beatsPerBlock = Double(frames) / rate * 140 / 60
    for b in 0..<blocks {
        // Every 16th at 140 BPM: kick, snare, hat, and an 808 note, 8 voices at once at most.
        let sixteenth = Int(beat * 4)
        let next = Int((beat + beatsPerBlock) * 4)
        let t0 = DispatchTime.now().uptimeNanoseconds
        if next > sixteenth {
            let n = UInt8(Pad.firstNote + (sixteenth % 4 == 0 ? 0 : sixteenth % 4 == 2 ? 2 : 6))
            engine.hostMIDI(offset: b % frames, status: 0x90, data1: n, data2: 100)
            if sixteenth % 8 == 0 { engine.hostMIDI(offset: 0, status: 0x90, data1: UInt8(Pad.bassNoteRange.lowerBound + sixteenth % 12), data2: 110) }
        }
        var host = BBHostTiming()
        host.tempo = 140; host.beat = beat; host.playing = true
        engine.render(frames: frames, left: l, right: r, host: host)
        times.append(Double(DispatchTime.now().uptimeNanoseconds - t0))
        for i in 0..<frames { peakOut = max(peakOut, abs(l[i])); sum += Double(l[i]) * Double(i % 7 + 1) + Double(r[i]) }
        beat += beatsPerBlock
    }
    let blockNs = Double(frames) / rate * 1e9
    let avg = times.reduce(0, +) / Double(times.count) / blockNs * 100
    let peak = times.sorted()[Int(Double(times.count) * 0.99)] / blockNs * 100
    print(String(format: "%-28@ %6.3f %%   PEAK %6.2f %%   (out peak %.2f, sum %.6f)", name as NSString, avg, peak, peakOut, sum))
    check(peakOut > 0.01 && peakOut.isFinite, "R BREAKING CPU: \(name) makes sound")
    return (avg, peak)
}

// The stock sounds and kits: the manifest loads, every factory kit's pads are a sound or EMPTY, every
// sound has its own name and file on disk, and the BK one-shot kits (bk-*-a / -b) fill their pads.
if let folder = ProcessInfo.processInfo.environment["BREAKING_STOCK"] {
    let url = URL(fileURLWithPath: folder).appendingPathComponent("manifest.json")
    do {
        let lib = try StockSampleLibrary.load(manifestURL: url, knownKitIDs: Set(KitLibrary.factory.map { $0.id }), padCount: Pad.count)
        let names = lib.allSounds.map(\.displayName)
        check(lib.allSounds.count == 2048 && Set(names).count == 2048, "R BREAKING SOUNDS: 2048 stock sounds, each with its own name (\(lib.allSounds.count))")
        let covered = KitLibrary.factory.allSatisfy { kit in (0..<Pad.count).allSatisfy { lib.sample(kitID: kit.id, pad: $0) != nil || lib.isEmpty(kitID: kit.id, pad: $0) } }
        check(KitLibrary.factory.count == 466 && covered, "R BREAKING SOUNDS: 466 factory kits, every pad a sound or EMPTY")
        let mine = KitLibrary.factory.filter { $0.id.hasPrefix("bk-") && ($0.id.hasSuffix("-a") || $0.id.hasSuffix("-b")) }
        check(mine.count == 28 && mine.allSatisfy { kit in (0..<7).allSatisfy { lib.sample(kitID: kit.id, pad: $0) != nil } },
              "R BREAKING SOUNDS: the 28 BK one-shot kits play their kick, snare, clap, rim, hats and 808")
        // The one-shots are bundled once, as Apple Lossless, with the Step Sequencer's samples.
        let oneShots = URL(fileURLWithPath: folder).appendingPathComponent("../../DrumKits/Samples").standardizedFileURL
        let local = lib.allSounds.filter { $0.url.lastPathComponent.hasPrefix("bke_") }
        check(local.count == 1277 && local.allSatisfy { s in
                  let caf = (s.url.lastPathComponent as NSString).deletingPathExtension + ".caf"
                  return FileManager.default.fileExists(atPath: oneShots.appendingPathComponent(caf).path)
              },
              "R BREAKING SOUNDS: the 1277 BK one-shots are in Resources/DrumKits/Samples")
        check(!names.contains { $0.uppercased().contains("@") || $0.uppercased().contains("[") }, "R BREAKING SOUNDS: no maker's tag in any sound name")
        // Every stock sound is on disk: beside the manifest or in the Step Sequencer's shared samples, as its
        // "<name>.wav" or as the Apple Lossless "<name>.caf" the app stores (SampleLoader.stockFile).
        let shared = URL(fileURLWithPath: folder).appendingPathComponent("../../DrumKits/Samples").standardizedFileURL
        let onDisk = lib.allSounds.allSatisfy { s in
            let name = s.url.lastPathComponent, caf = (name as NSString).deletingPathExtension + ".caf"
            return [URL(fileURLWithPath: folder), shared].contains { dir in
                FileManager.default.fileExists(atPath: dir.appendingPathComponent(name).path) || FileManager.default.fileExists(atPath: dir.appendingPathComponent(caf).path)
            }
        }
        check(onDisk, "R BREAKING SOUNDS: every stock sound is on disk (.wav or its Apple Lossless .caf)")
    } catch { check(false, "R BREAKING SOUNDS: the manifest loads (\(error))") }
}

// R BREAKING FX AT ZERO (2026-11-13): CLIP DRIVE and the bottom row start at 0 and come back to 0 on
// every kit and factory pattern preset (mode and ONE-SHOT / LOOP in KnockController.set); 0 is a true
// bypass in every mode and the readouts say 0.
do {
    let expected: [KParam] = [.clipDrive, .boost, .punch, .analogEQ, .grit, .shine, .tighten, .noise,
                              .drive, .resample, .instability, .textureDelay, .gatedReverb]
    check(Set(KParam.startAtZero) == Set(expected) && KParam.startAtZero.count == expected.count,
          "R BREAKING FX AT ZERO: CLIP DRIVE + every bottom-row knob of every mode (\(KParam.startAtZero.map(\.id)))")
    check(KParam.startAtZero.allSatisfy { $0.defaultValue == 0 }, "R BREAKING FX AT ZERO: a new instance starts them at 0")
    check(KParam.startAtZero.allSatisfy { $0.text(0) == ($0 == .clipDrive ? "0 dB" : "0%") },
          "R BREAKING FX AT ZERO: every readout shows 0 (\(KParam.startAtZero.map { $0.text(0) }))")
    var turned = KnockState()
    for p in KParam.allCases { turned.values[p.id] = p.defaultValue }
    for p in KParam.startAtZero { turned.values[p.id] = 0.7 }
    turned.values[KParam.pitch.id] = 0.6
    let allKits = KitLibrary.factory
    let kitsZero = allKits.allSatisfy { kit in
        let v = turned.selectingKit(kit).values
        return KParam.startAtZero.allSatisfy { v[$0.id] == 0 } && v[KParam.pitch.id] == 0.6
    }
    check(!allKits.isEmpty && kitsZero, "R BREAKING FX AT ZERO: every factory kit (\(allKits.count)) loads with them at 0, top knobs kept")
    // PatternBank.all looks through every bundle (not on Linux): read the same file straight from Resources.
    struct BankFile: Decodable { let patterns: [PatternPreset] }
    let bankURL = ProcessInfo.processInfo.environment["BREAKING_STOCK"].map { URL(fileURLWithPath: $0).appendingPathComponent("../PatternBank.json") }
    let presets = bankURL.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(BankFile.self, from: $0) }?.patterns ?? []
    let presetsZero = presets.allSatisfy { preset in
        let v = preset.applying(to: turned).values
        return KParam.startAtZero.allSatisfy { v[$0.id] == 0 } && v[KParam.pitch.id] == 0.6
    }
    check(!presets.isEmpty && presetsZero, "R BREAKING FX AT ZERO: every factory pattern preset (\(presets.count)) loads with them at 0")
    let saved = try? JSONDecoder().decode(KnockState.self, from: JSONEncoder().encode(turned))
    check(saved.map { s in KParam.startAtZero.allSatisfy { abs((s.normalized().values[$0.id] ?? 0) - 0.7) < 1e-6 } } == true,
          "R BREAKING FX AT ZERO: a saved song brings back what was set")

    // True bypass: every mode's section at 0 hands a test signal (45 Hz sub + a click + noise) back untouched.
    let n = 48_000
    func signal(_ i: Int) -> Float { 0.6 * sinf(2 * .pi * 45 * Float(i) / 48_000) + (i % 12_000 < 40 ? 0.3 : 0) + 0.01 * sinf(Float(i) * 1.7) }
    func run(_ mode: SoundMode, insert: Bool, turn: ((inout BusProcessor.Settings) -> Void)? = nil) -> Float {
        let bus = BusProcessor(compact: insert)
        bus.prepare(sampleRate: 48_000)
        let l = UnsafeMutablePointer<Float>.allocate(capacity: 256), r = UnsafeMutablePointer<Float>.allocate(capacity: 256)
        defer { l.deallocate(); r.deallocate() }
        var worst: Float = 0
        var at = 0
        while at < n {
            for i in 0..<256 { l[i] = signal(at + i); r[i] = signal(at + i) * 0.8 }
            var s = BusProcessor.Settings(); s.mode = mode; s.insert = insert; s.tempo = 120
            if at < n / 2, let turn { turn(&s) }         // turned up for the first half, back to 0 after
            s.keepSection()
            bus.process(l, r, count: 256, s)
            if turn == nil || at >= n * 3 / 4 {
                for i in 0..<256 { worst = max(worst, abs(l[i] - signal(at + i)), abs(r[i] - signal(at + i) * 0.8)) }
            }
            at += 256
        }
        return worst
    }
    for mode in SoundMode.allCases {
        for insert in [false, true] {
            let d = run(mode, insert: insert)
            check(d < 1e-5, "R BREAKING FX AT ZERO: \(mode.title)\(insert ? " track insert" : "") at 0 is a true bypass (max difference \(d))")
        }
        let back = run(mode, insert: false) { s in s.boost = 0.6; s.punch = 0.6; s.analogEQ = 0.6; s.grit = 0.6; s.shine = 0.6; s.noise = 0.6; s.drive = 0.6 }
        check(back < 1e-5, "R BREAKING FX AT ZERO: \(mode.title) turned up then back to 0 is a bypass again (max difference \(back))")
    }
    // CLIP DRIVE at 0 adds no gain: with the CLIPPER off, FILTER open and OUTPUT at the top the master hands the sound back.
    let master = MasterBus()
    master.prepare(sampleRate: 48_000)
    let ml = UnsafeMutablePointer<Float>.allocate(capacity: 256), mr = UnsafeMutablePointer<Float>.allocate(capacity: 256)
    var mworst: Float = 0
    for b in 0..<40 {
        for i in 0..<256 { ml[i] = signal(b * 256 + i); mr[i] = ml[i] }
        var ms = MasterBus.Settings(); ms.filter = 1; ms.clipDrive = 0; ms.output = 1; ms.clipperOn = false
        master.process(ml, mr, count: 256, ms)
        for i in 0..<256 { mworst = max(mworst, abs(ml[i] - signal(b * 256 + i))) }
    }
    ml.deallocate(); mr.deallocate()
    check(mworst < 1e-6 && KnockMath.clipDriveDB(0) == 0, "R BREAKING FX AT ZERO: CLIP DRIVE at 0 adds no gain (max difference \(mworst))")
}

// R BREAKING PADS (2026-11-17): pad 1 on C3 (48), the other pads a semitone apart up to B3 (59), the
// 808 chromatic right above (C4 to C7, its own tuning on C5); Z X C V, A S D F, Q W E R play pads 1 to 12.
do {
    check(Pad.firstNote == 48 && Array(Pad.notes) == Array(48...59) && Pad.allCases.map(\.midiNote) == Array(48...59)
          && MIDIPadMap.standardNotes == Array(48...59), "R BREAKING PADS: pad 1 on C3 (48), pad 2 on C#3 (49) … pad 12 on B3 (59)")
    check(Pad.bassNoteRange == 60...96 && Pad.bassRootNote == 72 && Pad.notes.allSatisfy { !Pad.bassNoteRange.contains($0) },
          "R BREAKING PADS: the 808 plays C4 to C7 (its own tuning on C5), never on a pad's note")
    let e = KnockEngine()
    e.prepare(sampleRate: 48_000, maxFrames: 256)
    e.setParam(.playMode, 0); e.setParam(.followDAW, 0)
    let def = KitLibrary.factory[0]
    e.kitHandoff.publish(KitBuffers(name: def.name, samples: (0..<Pad.count).map { DrumSynth.render(def.pads[$0], sampleRate: 48_000, seed: UInt32($0 + 1)) },
                                    settings: Array(repeating: PadSettings(), count: Pad.count), bassHz: def.bassHz, renderSampleRate: 48_000))
    let l = UnsafeMutablePointer<Float>.allocate(capacity: 256), r = UnsafeMutablePointer<Float>.allocate(capacity: 256)
    func block() { var h = BBHostTiming(); h.tempo = 120; e.render(frames: 256, left: l, right: r, host: h) }
    block()
    func hits(_ note: Int) -> [UInt32] {
        let before = (0..<Pad.count).map { e.padHits[$0] }
        e.hostMIDI(offset: 0, status: 0x90, data1: UInt8(note), data2: 100); block()
        e.hostMIDI(offset: 0, status: 0x80, data1: UInt8(note), data2: 0); for _ in 0..<12 { block() }
        return (0..<Pad.count).map { e.padHits[$0] - before[$0] }
    }
    func only(_ d: [UInt32], _ pad: Int) -> Bool { d.enumerated().allSatisfy { $0.offset == pad ? $0.element > 0 : $0.element == 0 } }
    let padsPlay = (0..<Pad.count).allSatisfy { only(hits(48 + $0), $0) }
    check(padsPlay, "R BREAKING PADS: the DAW's notes C3 to B3 play pads 1 to 12, each its own pad only")
    check(only(hits(60), Pad.bass808.rawValue) && only(hits(84), Pad.bass808.rawValue), "R BREAKING PADS: C4 and C6 play the 808")
    check(hits(36).allSatisfy { $0 == 0 } && hits(47).allSatisfy { $0 == 0 }, "R BREAKING PADS: the old C1 notes (36 to 47) play nothing")
    l.deallocate(); r.deallocate()
    // The keys, by where they sit (HID usage): Z X C V = 29 27 6 25, A S D F = 4 22 7 9, Q W E R = 20 26 8 21.
    let keyNotes = [29, 27, 6, 25, 4, 22, 7, 9, 20, 26, 8, 21].map { BreaKingPadKeys.note(forKeyCode: $0) }
    check(keyNotes == (48...59).map { Optional($0) } && BreaKingPadKeys.note(forKeyCode: 10) == nil,
          "R BREAKING PADS: Z = pad 1 (C3), X C V pads 2 to 4, A S D F 5 to 8, Q W E R 9 to 12; G plays nothing")
    check(String(BreaKingPadKeys.letters) == "zxcvasdfqwer" && BreaKingPadKeys.owns("Z") && !BreaKingPadKeys.owns("g"),
          "R BREAKING PADS: the shortcut letters that stand aside are exactly Z X C V A S D F Q W E R")
    let visibleRows = BreaKingPadKeys.graphRows.map { row in String(row.map { BreaKingPadKeys.letters[$0] }) }
    check(visibleRows == ["qwer", "asdf", "zxcv"] && BreaKingPadKeys.graphRows.flatMap { $0 }.sorted() == Array(0..<Pad.count),
          "R BREAKING GRAPH FACE: 4 × 3 rows are QWER / ASDF / ZXCV; every engine pad appears exactly once")

}

// R BREAKING LOOP NOTES (2026-11-19): in LOOP mode the hits the loop plays come out as notes the track
// records (pad 1 = C3 … pad 12 = B3, the 808 at its pitch from C5), each with its note-off, at the
// hit's own sample; a muted pad none. A clip's note in LOOP mode plays that one hit, never a loop.
do {
    let e = KnockEngine()
    e.prepare(sampleRate: 48_000, maxFrames: 256)
    e.setParam(.playMode, 1); e.setParam(.followDAW, 1)
    let def = KitLibrary.factory[0]
    e.kitHandoff.publish(KitBuffers(name: def.name, samples: (0..<Pad.count).map { DrumSynth.render(def.pads[$0], sampleRate: 48_000, seed: UInt32($0 + 1)) },
                                    settings: Array(repeating: PadSettings(), count: Pad.count), bassHz: def.bassHz, renderSampleRate: 48_000))
    let q = PatternData.ppq
    // one bar: kick on every beat, snare (pad 2) on 2 and 4, the 808 two semitones up on beat 1
    var ev: [GrooveEvent] = (0..<4).map { GrooveEvent(tick: Int32($0) * q, pad: 0, velocity: 1) }
    ev += [GrooveEvent(tick: q, pad: 1, velocity: 0.5), GrooveEvent(tick: 3 * q, pad: 1, velocity: 0.5),
           GrooveEvent(tick: 0, pad: Int8(Pad.bass808.rawValue), velocity: 0.8, semis: 2)]
    var loops = Array(repeating: PatternData(name: "EMPTY", lengthTicks: q * 4, events: []), count: Pad.count)
    loops[0] = PatternData(name: "TEST", lengthTicks: q * 4, events: ev.sorted { $0.tick < $1.tick })
    e.patternHandoff.publish(PatternSet(loops))
    let l = UnsafeMutablePointer<Float>.allocate(capacity: 256), r = UnsafeMutablePointer<Float>.allocate(capacity: 256)
    var clock = 0
    var ons: [(at: Int, note: Int, velocity: Int)] = [], offs: [Int] = []
    var beat = 0.0
    func run(_ blocks: Int, playing: Bool = true) {
        for _ in 0..<blocks {
            var h = BBHostTiming(); h.tempo = 120; h.beat = beat; h.playing = playing
            e.render(frames: 256, left: l, right: r, host: h)
            for i in 0..<e.loopNoteCount {
                let n = e.loopNotes[i]
                if n.velocity > 0 { ons.append((clock + Int(n.frame), Int(n.note), Int(n.velocity))) } else { offs.append(Int(n.note)) }
            }
            clock += 256
            if playing { beat += 256.0 / 48_000 * 2 }
        }
    }
    check(e.loopPlaysHits, "R BREAKING LOOP NOTES: LOOP mode plays its own notes")
    run(370)                                   // just under 2 s at 120 BPM: one bar
    let kicks = ons.filter { $0.note == 48 }.map(\.at), snares = ons.filter { $0.note == 49 }, bass = ons.filter { $0.note == Pad.bassRootNote + 2 }
    check(kicks.count == 4 && zip(kicks, [0, 24_000, 48_000, 72_000]).allSatisfy { abs($0 - $1) <= 1 },
          "R BREAKING LOOP NOTES: the loop's kicks are notes on C3 at the hit's own sample (\(kicks))")
    check(snares.count == 2 && snares.allSatisfy { $0.velocity == 64 } && bass.count == 1 && bass[0].velocity == 102,
          "R BREAKING LOOP NOTES: snare on C#3 and the 808 at its pitch (D5), velocities kept (\(snares.map(\.velocity)), \(bass.map(\.velocity)))")
    check(ons.count == 7, "R BREAKING LOOP NOTES: nothing else comes out (\(ons.count) notes)")
    run(80, playing: false)
    check(offs.count == ons.count && Set(offs) == Set(ons.map(\.note)), "R BREAKING LOOP NOTES: every note gets its note-off (\(offs.count) of \(ons.count))")
    // a muted pad (drum roll mute) gives no note
    e.send(KEvent(kind: .padMask, a: Int32(0xFFFF & ~1)))
    ons.removeAll(); beat = 0
    run(370)
    check(!ons.contains { $0.note == 48 } && ons.contains { $0.note == 49 }, "R BREAKING LOOP NOTES: a muted pad's hits give no note")
    e.send(KEvent(kind: .padMask, a: 0xFFFF))
    // a clip's note in LOOP mode, transport stopped: one snare hit, no loop starts
    run(40, playing: false)
    ons.removeAll()
    let before = e.padHits[1]
    e.hostMIDI(offset: 0, status: 0x90, data1: 49, data2: 100, fromTrack: true)
    run(1, playing: false)
    e.hostMIDI(offset: 0, status: 0x80, data1: 49, data2: 0, fromTrack: true)
    run(200, playing: false)
    check(e.padHits[1] - before == 1 && ons.isEmpty, "R BREAKING LOOP NOTES: a clip's C#3 in LOOP mode plays one snare hit and starts no loop (\(e.padHits[1] - before) hits, \(ons.count) loop notes)")
    // ONE-SHOT: no loop notes, a clip's note plays as before
    e.setParam(.playMode, 0)
    run(2, playing: false)
    check(!e.loopPlaysHits, "R BREAKING LOOP NOTES: ONE-SHOT plays no notes of its own")
    l.deallocate(); r.deallocate()
}

// R BREAKING PAD OUTPUTS (2026-12-02): a pad whose Output is an aux plays into its own output
// (DAWBREAKER's multi-output) and not the main mix; the others stay in the mix; back on Main it
// returns to the mix and its own output goes quiet. With every pad on its own output the engine
// stays inside the CPU budget.
do {
    let e = KnockEngine()
    e.prepare(sampleRate: 48_000, maxFrames: 256)
    e.setParam(.playMode, 0); e.setParam(.followDAW, 0)
    let def = KitLibrary.factory[0]
    e.kitHandoff.publish(KitBuffers(name: def.name, samples: (0..<Pad.count).map { DrumSynth.render(def.pads[$0], sampleRate: 48_000, seed: UInt32($0 + 1)) },
                                    settings: Array(repeating: PadSettings(), count: Pad.count), bassHz: def.bassHz, renderSampleRate: 48_000))
    let l = UnsafeMutablePointer<Float>.allocate(capacity: 256), r = UnsafeMutablePointer<Float>.allocate(capacity: 256)
    var main: Float = 0, own = [Float](repeating: 0, count: Pad.count)
    func block() {
        var h = BBHostTiming(); h.tempo = 120
        e.render(frames: 256, left: l, right: r, host: h)
        for i in 0..<256 { main = max(main, abs(l[i]), abs(r[i])) }
        for p in 0..<Pad.count { let o = e.padOutput(p); for i in 0..<256 { own[p] = max(own[p], abs(o.left[i]), abs(o.right[i])) } }
    }
    func hit(_ note: Int) -> (main: Float, own: [Float]) {
        for _ in 0..<40 { block() }                              // the last hit dies away
        main = 0; own = [Float](repeating: 0, count: Pad.count)
        e.hostMIDI(offset: 0, status: 0x90, data1: UInt8(note), data2: 110); block()
        e.hostMIDI(offset: 0, status: 0x80, data1: UInt8(note), data2: 0); for _ in 0..<20 { block() }
        return (main, own)
    }
    block()
    let mixed = hit(49)
    check(mixed.main > 0.01 && mixed.own.allSatisfy { $0 == 0 }, "R BREAKING PAD OUTPUTS: on Main the snare plays in the mix only (mix \(mixed.main), own \(mixed.own[1]))")
    e.send(KEvent(kind: .padOutputs, a: 1 << 1))
    let direct = hit(49)
    check(direct.own[1] > 0.01 && direct.main < 0.001, "R BREAKING PAD OUTPUTS: routed to an aux the snare plays only into its own output (own \(direct.own[1]), mix \(direct.main))")
    check((0..<Pad.count).allSatisfy { $0 == 1 || direct.own[$0] == 0 }, "R BREAKING PAD OUTPUTS: no other pad's output carries it")
    let kick = hit(48)
    check(kick.main > 0.01 && kick.own[0] == 0, "R BREAKING PAD OUTPUTS: a pad left on Main still plays in the mix")
    e.send(KEvent(kind: .padOutputs, a: 0))
    let back = hit(49)
    check(back.main > 0.01 && back.own[1] == 0, "R BREAKING PAD OUTPUTS: back on Main it plays in the mix and its own output is silent")
    // CPU: a hit on every pad every 50 blocks, all in the mix, then every pad on its own output.
    // With every pad out of the mix the faceplate's bus and master run on silence; their filters'
    // tails fall into denormal numbers, slow on this Linux box (no flush-to-zero here), flushed to
    // zero on the iPad's audio thread (Engine/RealtimeCalls.swift). So this is the worst case.
    func cpu(_ mask: Int32) -> Double {
        e.send(KEvent(kind: .padOutputs, a: mask))
        var total = 0.0
        let blocks = 4_000
        for b in 0..<blocks {
            if b % 50 == 0 { for p in 0..<Pad.count { e.hostMIDI(offset: 0, status: 0x90, data1: UInt8(48 + p), data2: 100) } }
            if b % 50 == 10 { for p in 0..<Pad.count { e.hostMIDI(offset: 0, status: 0x80, data1: UInt8(48 + p), data2: 0) } }
            let t0 = DispatchTime.now().uptimeNanoseconds
            var h = BBHostTiming(); h.tempo = 120
            e.render(frames: 256, left: l, right: r, host: h)
            total += Double(DispatchTime.now().uptimeNanoseconds - t0)
        }
        return total / Double(blocks) / (256.0 / 48_000 * 1e9) * 100
    }
    let inMix = cpu(0), separate = cpu(0xFFF)
    check(separate < 2, "R BREAKING PAD OUTPUTS: every pad on its own output, \(String(format: "%.2f", separate)) % of one core (all in the mix \(String(format: "%.2f", inMix)) %; under 2 %)")
    l.deallocate(); r.deallocate()
}

let allFX: [KParam] = [.punch, .grit, .shine, .boost, .analogEQ, .tighten, .noise, .drive, .textureDelay, .gatedReverb, .resample, .instability, .warp, .glitch]
if CommandLine.arguments.contains("--each") { for m: Float in [0, 1, 2] { _ = bench("mode \(Int(m)) none", fx: true, only: [], mode: m); for p in allFX { _ = bench("mode \(Int(m)) \(p)", fx: true, only: [p], mode: m) } }; exit(0) }
let dry = bench("MODERN, FX off", fx: false)
let wet = bench("MODERN, every FX on", fx: true)
let vintage = bench("VINTAGE, every FX on", fx: true, mode: 1)
let texture = bench("TEXTURE, every FX on", fx: true, mode: 2)
check([dry, wet, vintage, texture].allSatisfy { $0.avg < 2 }, "R BREAKING CPU: under 2 % of one core on average in every mode")
print(failures == 0 ? "breaking: all checks passed" : "breaking: \(failures) FAILED")
exit(failures == 0 ? 0 : 1)
