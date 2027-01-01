import Foundation
// R QS VOICES: Q-Sampler's voice engine (Engine/QuickSamplerDSP.swift) on every audio path the
// voices take: filters (all six types, drive, the LUSH soft clip), loops (forward with plain and
// equal-power crossfades, alternate, reverse, Freeze), region fades, steal fades, glide, pitch
// envelope, bend, LFOs and the Mod Matrix, slices with Arrangement-quality time-stretch, Hot Cue pads with their
// own filter. Each case renders at uneven block sizes and its output bits are hashed; the hashes
// must match the ones recorded below (the sound the voices made before their sample loop moved to
// the native core, Linux libm). Then times each case: % of one core at 48 kHz, 256-frame blocks.
setbuf(stdout, nil)
let rate = 48_000.0
let maxBlock = 1024

func source(_ n: Int, seed: UInt32) -> ClipBuffer {
    let l = UnsafeMutablePointer<Float>.allocate(capacity: n), r = UnsafeMutablePointer<Float>.allocate(capacity: n)
    var s = seed
    for i in 0..<n {
        s = s &* 1_664_525 &+ 1_013_904_223
        let noise = Float(Int32(bitPattern: s)) / Float(Int32.max)
        let t = Float(i) / Float(rate)
        // A tone with harmonics, some noise and a hit every 0.25 s: transients, steady partials, hiss.
        let hit = expf(-Float(i % 12_000) / 900)
        let x = 0.45 * sinf(2 * .pi * 220 * t) + 0.2 * sinf(2 * .pi * 661 * t) + 0.08 * noise + 0.5 * hit * noise
        l[i] = x; r[i] = x * 0.7 + 0.1 * sinf(2 * .pi * 330 * t)
    }
    return ClipBuffer(frames: n, left: l, right: r)
}
let buffer = source(Int(rate * 2), seed: 7)

struct Case {
    let name: String
    var patch: QSPatch
    var notes: [Int]
    var seconds = 2.5
    var releaseAt = 1.8
    var bendAt: Double? = nil
}

func cases() -> [Case] {
    var out: [Case] = []
    let chord = [48, 52, 55, 59, 62, 67]
    var p = QSPatch(); p.loop = .forward; p.loopStart = 0.2; p.loopEnd = 0.9
    p.filterOn = true; p.filterType = .lp24; p.cutoff = 1500; p.resonance = 0.7; p.drive = 0.6
    out.append(Case(name: "LP24 RESO DRIVE", patch: p, notes: chord))
    p = QSPatch(); p.lfo2.on = false
    out.append(Case(name: "PLAIN", patch: p, notes: chord))
    p = QSPatch(); p.filterOn = true; p.filterType = .lp12Lush; p.cutoff = 3000; p.resonance = 0.3
    p.loop = .forward; p.loopStart = 0.3; p.loopEnd = 0.8; p.loopCrossfade = 0.6; p.equalPowerCrossfade = true
    p.fadeIn = 0.05; p.lfo1 = QSLFO(on: true, wave: .triangle, rateHz: 3, target: .pan); p.lfo1.poly = true
    p.mods[0] = QSModSlot(); p.mods[0].source = .velocity; p.mods[0].target = .volume; p.mods[0].amount = -0.4
    out.append(Case(name: "LUSH XFADE PAN", patch: p, notes: chord))
    p = QSPatch(); p.filterOn = true; p.filterType = .hp24; p.cutoff = 400; p.drive = 0.3; p.reverse = true
    p.loop = .alternate; p.loopStart = 0.25; p.loopEnd = 0.75; p.loopCrossfade = 0.3; p.glide = 0.08
    p.pitchEnvDepth = 12; p.pitchEnvTime = 0.3; p.fadeOut = 0.1
    out.append(Case(name: "HP24 REVERSE ALT", patch: p, notes: [60, 64, 67], bendAt: 0.6))
    p = QSPatch(); p.filterOn = true; p.filterType = .notch; p.cutoff = 900; p.resonance = 0.5; p.filterEnvDepth = 0.5
    p.lfo1 = QSLFO(on: true, wave: .sampleHold, rateHz: 6, target: .pitch); p.voices = 4
    p.mods[1] = QSModSlot(); p.mods[1].source = .random; p.mods[1].target = .resonance; p.mods[1].amount = 0.3
    out.append(Case(name: "NOTCH STEAL", patch: p, notes: chord))
    p = QSPatch(); p.filterOn = true; p.filterType = .bp12; p.cutoff = 2000; p.fadeIn = 0.1; p.fadeOut = 0.2
    p.mode = .oneShot
    out.append(Case(name: "BP12 ONE SHOT", patch: p, notes: [48, 60]))
    p = QSPatch(); p.mode = .slice; p.sliceStartKey = 36
    p.slicePads = (0..<4).map { i in var s = QSSlicePadSettings(start: Double(i) * 0.25); s.pitch = Double(i * 3); s.time.mode = i % 2 == 0 ? .tonal : .drums; s.time.speed = 1.3; return s }
    out.append(Case(name: "SLICE HQ STRETCH", patch: p, notes: [36, 37, 38, 39]))
    p = QSPatch(); p.hotCuesOn = true; p.hotCues = QSHotCues.none
    p.hotCues[0] = 0.1; p.hotCues[1] = 0.5
    p.cuePads[0].filter = -0.5; p.cuePads[1].filter = 0.4; p.cuePads[1].hold = true; p.cuePads[1].pitch = 5
    out.append(Case(name: "HOT CUE PADS", patch: p, notes: [p.cueStartKey, p.cueStartKey + 1]))
    p = QSPatch(); p.loop = .freeze; p.loopStart = 0.4; p.loopEnd = 0.6; p.filterOn = true; p.filterType = .lp24; p.drive = 0.4
    out.append(Case(name: "FREEZE LP24", patch: p, notes: [48, 55], seconds: 3, releaseAt: 2.5))
    return out
}

var preparedByCase: [String: [QSRegionStretchKey: ClipBuffer]] = [:]
func engine(for c: Case, block: Int) -> QuickSamplerEngine {
    let q = QuickSamplerEngine()
    q.prepare(sampleRate: rate, maximumFrames: block, clock: HostClockBox())
    let params = QSParams(c.patch, frames: buffer.frames)
    let slices = c.patch.mode == .slice ? c.patch.slicePads.map { Int($0.start * Double(buffer.frames)) } : [0]
    let freeze = params.loop == .freeze ? QSFreezeKey(params, rate: rate).voices(buffer) : nil
    let pads = QSHotCues.plays(c.patch, frames: buffer.frames)
    let prepared: [QSRegionStretchKey: ClipBuffer]
    if let cached = preparedByCase[c.name] { prepared = cached }
    else {
        let keys = QSRegionStretch.requests(patch: c.patch, params: params, slices: slices,
                                            slicePads: c.patch.slicePads, pads: pads, frames: buffer.frames)
        var rendered: [QSRegionStretchKey: ClipBuffer] = [:]
        for key in keys { rendered[key] = QSRegionStretch.render(key, source: buffer, sampleRate: rate) }
        preparedByCase[c.name] = rendered
        prepared = rendered
    }
    q.publish(params, runtime: QSRuntime(buffer: buffer, sliceFrames: slices, slicePads: c.patch.slicePads,
                                         pads: pads, freeze: freeze, prepared: prepared))
    return q
}

/// This thread's CPU time (a busy machine's other work doesn't count against the voices).
func threadNanos() -> UInt64 {
    var t = timespec()
    clock_gettime(CLOCK_THREAD_CPUTIME_ID, &t)
    return UInt64(t.tv_sec) * 1_000_000_000 + UInt64(t.tv_nsec)
}

/// Renders `c` in blocks taken in turn from `sizes`; returns the FNV-1a hash of every output bit.
func render(_ c: Case, sizes: [Int], hash: Bool = true, timing: UnsafeMutablePointer<Double>? = nil) -> UInt64 {
    let q = engine(for: c, block: sizes.max()!)
    let l = UnsafeMutablePointer<Float>.allocate(capacity: maxBlock), r = UnsafeMutablePointer<Float>.allocate(capacity: maxBlock)
    defer { l.deallocate(); r.deallocate() }
    var h: UInt64 = 0xcbf2_9ce4_8422_2325
    let total = Int(c.seconds * rate), offAt = Int(c.releaseAt * rate), bendAt = c.bendAt.map { Int($0 * rate) } ?? -1
    var done = 0, k = 0, played = false, released = false, bent = false
    var ev = [AUv3Unit.MIDIEventBytes](repeating: .init(), count: 16)
    var elapsed = 0.0
    while done < total {
        let n = min(sizes[k % sizes.count], total - done); k += 1
        var count = 0
        if !played { for (j, note) in c.notes.enumerated() { ev[count] = .init(sampleOffset: Int32(min(j * 7, n - 1)), length: 3, b0: 0x90, b1: UInt8(note), b2: UInt8(70 + j * 9)); count += 1 }; played = true }
        if !bent && bendAt >= 0 && done + n > bendAt { ev[count] = .init(sampleOffset: Int32(bendAt - done), length: 3, b0: 0xE0, b1: 0, b2: 96); count += 1; bent = true }
        if !released && done + n > offAt { for note in c.notes { ev[count] = .init(sampleOffset: Int32(offAt - done), length: 3, b0: 0x80, b1: UInt8(note), b2: 0); count += 1 }; released = true }
        let t0 = threadNanos()
        ev.withUnsafeBufferPointer { q.render(StereoBlock(left: l, right: r, frames: n), midi: $0.baseAddress!, midiCount: count) }
        elapsed += Double(threadNanos() - t0)
        if hash {
            for i in 0..<n {
                h = (h ^ UInt64(l[i].bitPattern)) &* 0x100_0000_01b3
                h = (h ^ UInt64(r[i].bitPattern)) &* 0x100_0000_01b3
            }
        }
        done += n
    }
    timing?.pointee = elapsed / 1e9 / c.seconds * 100
    return h
}

// Native voice signatures, per case: seven pitched-up paths updated after the band-limited read
// change (two identical independent hosted renders); unaffected slice/hot-cue paths remain identical.
// Slice/Hot Cue intentionally use the new Arrangement render (verified separately by qsregionstretch).
let recorded: [String: (uneven: UInt64, even: UInt64)] = [
    "LP24 RESO DRIVE": (0x986fa78b9ca9d8ba, 0x986fa78b9ca9d8ba),
    "PLAIN": (0xf048722c3858cd9c, 0xf048722c3858cd9c),
    "LUSH XFADE PAN": (0x86b171bb4cdbb3ac, 0x86b171bb4cdbb3ac),
    "HP24 REVERSE ALT": (0x3b652e36f3314571, 0x8ce606415678bd92),
    "NOTCH STEAL": (0xc9950bcdbcf1a6a0, 0xdce24597a0ec16bf),   // steal fade ends silent mid-stretch
    "BP12 ONE SHOT": (0xe1e2438fe17231bf, 0xe1e2438fe17231bf),
    "SLICE HQ STRETCH": (0xc1fcf5c0476ce8a7, 0xc1fcf5c0476ce8a7),
    "HOT CUE PADS": (0x2adcf262f33f7334, 0x2adcf262f33f7334),
    "FREEZE LP24": (0xb1ffd345716c5550, 0xb1ffd345716c5550),
]
let uneven = [256, 37, 128, 1, 511, 64, 3, 1024]
var failures = 0
for c in cases() {
    let h = render(c, sizes: uneven)
    let h256 = render(c, sizes: [256])
    var best = Double.infinity
    let t = UnsafeMutablePointer<Double>.allocate(capacity: 1); defer { t.deallocate() }
    for _ in 0..<9 { _ = render(c, sizes: [256], hash: false, timing: t); best = min(best, t.pointee) }
    let want = recorded[c.name]
    let ok = want != nil && want!.uneven == h && want!.even == h256
    if !ok { failures += 1 }
    print((ok ? "ok   " : "FAIL ") + c.name.padding(toLength: 18, withPad: " ", startingAt: 0)
          + String(format: "%7.3f %% of one core   hashes %016llx %016llx", best, h, h256))
}
// A stolen voice fades out over the 4 ms steal fade and then stays silent, wherever in a 16-frame
// stretch its fade ends. The stolen note's own part of the mix (two renders' difference) over the
// same note left unstolen gives its gain; once that gain has reached zero it must never come back.
func renderEvents(_ patch: QSPatch, _ events: [(frame: Int, status: UInt8, note: Int)], frames: Int) -> [Float] {
    let q = engine(for: Case(name: "", patch: patch, notes: []), block: 256)
    let l = UnsafeMutablePointer<Float>.allocate(capacity: 256), r = UnsafeMutablePointer<Float>.allocate(capacity: 256)
    defer { l.deallocate(); r.deallocate() }
    var out: [Float] = [], ev = [AUv3Unit.MIDIEventBytes](repeating: .init(), count: 8)
    for start in stride(from: 0, to: frames, by: 256) {
        var count = 0
        for e in events where e.frame >= start && e.frame < start + 256 {
            ev[count] = .init(sampleOffset: Int32(e.frame - start), length: 3, b0: e.status, b1: UInt8(e.note), b2: 100); count += 1
        }
        ev.withUnsafeBufferPointer { q.render(StereoBlock(left: l, right: r, frames: 256), midi: $0.baseAddress!, midiCount: count) }
        out.append(contentsOf: UnsafeBufferPointer(start: l, count: 256))
    }
    return out
}
var stealP = QSPatch(); stealP.lfo2.on = false; stealP.voices = 2
var worstBurst: Float = 0
for offset in 0..<16 {
    let at = 28_800 + offset, frames = 28_800 + 2_048
    let both = renderEvents(stealP, [(0, 0x90, 48), (0, 0x90, 60)], frames: frames)
    let other = renderEvents(stealP, [(0, 0x90, 60)], frames: frames)
    let stolen = renderEvents(stealP, [(0, 0x90, 48), (0, 0x90, 60), (at, 0x90, 67)], frames: frames)
    let newOnly = renderEvents(stealP, [(0, 0x90, 60), (at, 0x90, 67)], frames: frames)
    var faded = false
    for i in at..<frames {
        let full = both[i] - other[i]
        guard abs(full) > 1e-3 else { continue }
        let gain = abs((stolen[i] - newOnly[i]) / full)
        if gain < 0.02 { faded = true } else if faded { worstBurst = max(worstBurst, gain) }
    }
}
let stealOK = worstBurst < 0.02
if !stealOK { failures += 1 }
print((stealOK ? "ok   " : "FAIL ") + "STEAL FADE".padding(toLength: 18, withPad: " ", startingAt: 0)
      + String(format: "loudest return after the fade ends: %.3f of full level (16 stretch offsets)", worstBurst))
// Exercise the actual stock instrument host entry with the user's Loop and pitch
// controls at several rates/buffer sizes. A constant stereo source makes any
// premature retirement visible even when the short loop repeats rapidly.
func heldLoop(rate: Double, block: Int, loop: QSLoopMode, reverse: Bool, short: Bool) -> Bool {
    let n = 128
    let left = UnsafeMutablePointer<Float>.allocate(capacity: n)
    let right = UnsafeMutablePointer<Float>.allocate(capacity: n)
    left.initialize(repeating: 0.5, count: n); right.initialize(repeating: -0.25, count: n)
    let clip = ClipBuffer(frames: n, left: left, right: right)
    var p = QSPatch()
    p.loop = loop; p.reverse = reverse
    p.ampEnv.attack = 0; p.ampEnv.sustain = 1
    p.lfo1.on = false; p.lfo2.on = false
    if short {
        p.loopStart = 31.0 / Double(n); p.loopEnd = 33.0 / Double(n)
        p.coarse = 24 // the played note adds another octave, skipping several loop lengths
    }
    p.sanitize()
    let note = p.rootKey + (short ? 12 : 0)
    let q = QuickSamplerEngine()
    q.prepare(sampleRate: rate, maximumFrames: block, clock: HostClockBox())
    q.publish(QSParams(p, frames: n), runtime: QSRuntime(buffer: clip, sliceFrames: [0]))
    let l = UnsafeMutablePointer<Float>.allocate(capacity: block)
    let r = UnsafeMutablePointer<Float>.allocate(capacity: block)
    defer { l.deallocate(); r.deallocate() }
    let noteOn = AUv3Unit.MIDIEventBytes(sampleOffset: 0, length: 3, b0: 0x90, b1: UInt8(note), b2: 127)
    var event = noteOn
    var count = 1
    var done = 0
    while done < 1024 {
        let frames = min(block, 1024 - done)
        withUnsafePointer(to: &event) {
            q.render(StereoBlock(left: l, right: r, frames: frames), midi: $0, midiCount: count)
        }
        count = 0
        for i in 0..<frames {
            guard l[i].isFinite, r[i].isFinite, l[i] > 0.001, abs(r[i] + l[i] * 0.5) < 0.000001 else { return false }
        }
        let active = note < 64 ? q.activeLow : q.activeHigh
        guard active & (UInt64(1) << UInt64(note % 64)) != 0 else { return false }
        done += frames
    }
    return true
}
var loopTotal = 0, loopFailures = 0
for fs in [44_100.0, 48_000, 96_000, 192_000] {
    for block in [1, 17, 64, 256] {
        for loop in [QSLoopMode.forward, .alternate] {
            for reverse in [false, true] {
                for short in [false, true] {
                    loopTotal += 1
                    if !heldLoop(rate: fs, block: block, loop: loop, reverse: reverse, short: short) {
                        loopFailures += 1
                        print("FAIL HELD LOOP: \(fs) Hz / \(block) / \(loop) / reverse \(reverse) / short \(short)")
                    }
                }
            }
        }
    }
}
failures += loopFailures
print("QS HELD LOOP: \(loopTotal - loopFailures)/\(loopTotal) host cases passed")
print(failures == 0 ? "R QS VOICES: pass" : "R QS VOICES: \(failures) FAILED (the voices' sound changed)")
exit(failures == 0 ? 0 : 1)
