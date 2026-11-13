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
            let n = UInt8(36 + (sixteenth % 4 == 0 ? 0 : sixteenth % 4 == 2 ? 2 : 6))
            engine.hostMIDI(offset: b % frames, status: 0x90, data1: n, data2: 100)
            if sixteenth % 8 == 0 { engine.hostMIDI(offset: 0, status: 0x90, data1: UInt8(48 + sixteenth % 12), data2: 110) }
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
        let local = lib.allSounds.filter { $0.url.lastPathComponent.hasPrefix("bke_") }
        check(local.count == 1277 && local.allSatisfy { FileManager.default.fileExists(atPath: $0.url.path) },
              "R BREAKING SOUNDS: the 1277 BK one-shots are in Resources/BreakBoss/StockSamples")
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

let allFX: [KParam] = [.punch, .grit, .shine, .boost, .analogEQ, .tighten, .noise, .drive, .textureDelay, .gatedReverb, .resample, .instability, .warp, .glitch]
if CommandLine.arguments.contains("--each") { for m: Float in [0, 1, 2] { _ = bench("mode \(Int(m)) none", fx: true, only: [], mode: m); for p in allFX { _ = bench("mode \(Int(m)) \(p)", fx: true, only: [p], mode: m) } }; exit(0) }
let dry = bench("MODERN, FX off", fx: false)
let wet = bench("MODERN, every FX on", fx: true)
let vintage = bench("VINTAGE, every FX on", fx: true, mode: 1)
let texture = bench("TEXTURE, every FX on", fx: true, mode: 2)
check([dry, wet, vintage, texture].allSatisfy { $0.avg < 2 }, "R BREAKING CPU: under 2 % of one core on average in every mode")
print(failures == 0 ? "breaking: all checks passed" : "breaking: \(failures) FAILED")
exit(failures == 0 ? 0 : 1)
