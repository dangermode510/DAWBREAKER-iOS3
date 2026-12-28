import Foundation

var failures = 0
func check(_ ok: Bool, _ label: String) { print((ok ? "ok " : "FAIL ") + label); if !ok { failures += 1 } }
let clock = HostClockBox()
ModuleClock.host = clock
AudioRandom.fixedSeed = 0xBB0
let rate = 48_000.0, n = 192_000
let frames = 256
func render(_ d: ProcessorDescriptor, _ values: [ParameterID:Double], tempo: Double, input: (Int) -> Float) -> [Float] {
    clock.tempo = tempo
    let p = d.make()
    p.prepare(sampleRate: rate, maximumFrames: frames)
    for (id, v) in values { p.setParameter(id, value: v) }
    p.reset()
    let l = UnsafeMutablePointer<Float>.allocate(capacity: frames), r = UnsafeMutablePointer<Float>.allocate(capacity: frames)
    defer { l.deallocate(); r.deallocate() }
    var result = [Float](repeating: 0, count: n)
    for at in stride(from: 0, to: n, by: frames) {
        let count = min(frames, n-at)
        for i in 0..<count { l[i] = input(at+i); r[i] = input(at+i) }
        p.process(StereoBlock(left: l, right: r, frames: count))
        for i in 0..<count { result[at+i] = l[i] }
    }
    return result
}
func firstWet(_ y: [Float], from: Int = 1) -> Int { y.indices.dropFirst(from).first { abs(y[$0]) > 1e-7 } ?? y.count }
func maxDifference(_ a: [Float], _ b: [Float], from: Int = 0) -> Float { zip(a.dropFirst(from), b.dropFirst(from)).reduce(0) { max($0, abs($1.0-$1.1)) } }

// The new memory path is also tested against an ordinary fully-resident delay,
// not just against first-onset timing in the effect. The short and extended
// branches must produce exactly the same float samples for a cold active tap,
// including interpolation, wrap and a long-to-short crossfade.
for sampleRate in [44_100.0, 48_000.0, 96_000.0, 192_000.0] {
    let room = ReverbPreDelay(), full = DelayLine()
    room.prepare(freeSeconds: 0.25, sampleRate: sampleRate)
    full.prepare(maxSeconds: ReverbTiming.maxSeconds + 0.01, sampleRate: sampleRate)
    var a = CrossfadeTap(), b = CrossfadeTap()
    let long = Float(ReverbTiming.maxSeconds * sampleRate) + 1
    a.set(long, sampleRate: sampleRate); b.set(long, sampleRate: sampleRate)
    room.use(a)
    let end = Int(sampleRate * 2.5), move = Int(sampleRate * 2.3)
    var identical = true, impulseAt = -1
    for i in 0..<end {
        if i == move {
            a.set(Float(sampleRate * 0.12345) + 1, sampleRate: sampleRate)
            b.set(Float(sampleRate * 0.12345) + 1, sampleRate: sampleRate)
        }
        if i % 127 == 0 || i == move { room.use(a) }
        let v: Float = i == 0 ? 1 : (i < Int(long) ? 0 : sinf(Float(i) * 0.13))
        room.push(v); full.push(v)
        let x = a.read(room, sampleRate: sampleRate), y = b.read(full, sampleRate: sampleRate)
        identical = identical && x.bitPattern == y.bitPattern
        if impulseAt == -1 && abs(x) > 0.99 { impulseAt = i }
    }
    check(identical && impulseAt == Int(long) - 1,
          "predelay \(Int(sampleRate)) Hz: 2.25 s sync, cold history and long-to-short fade bit identical")
    // After returning to a settled Free time, a later long activation starts
    // with invalid older samples. During the first 5 ms the short tap still
    // fades naturally; after that, no earlier long history may leak.
    a.set(long, sampleRate: sampleRate); room.use(a)
    var noOldTail = true
    for i in 0..<Int(long) {
        room.push(0)
        let x = a.read(room, sampleRate: sampleRate)
        if i >= Int(sampleRate * 0.01) { noOldTail = noOldTail && x == 0 }
    }
    check(noOldTail, "predelay \(Int(sampleRate)) Hz: FREE→sync cannot replay older long history")
    room.reset()
    a = CrossfadeTap(); a.set(long, sampleRate: sampleRate); room.use(a)
    var clean = true
    for _ in 0..<Int(long) {
        room.push(0); clean = clean && a.read(room, sampleRate: sampleRate) == 0
    }
    check(clean, "predelay \(Int(sampleRate)) Hz: reset never reads stale extended history")
}

#if os(Linux)
func anonymousBytes() -> Int {
    guard let status = try? String(contentsOfFile: "/proc/self/status", encoding: .utf8),
          let line = status.split(separator: "\n").first(where: { $0.hasPrefix("RssAnon:") }),
          let kb = Int(line.split(separator: " ").dropFirst().first ?? "") else { return 0 }
    return kb * 1024
}
// Long-running FREE cannot grow into the reserved musical history. Then really
// write every long ring at 20 BPM: resident pages must increase by the actual
// amount of sample storage, not disappear from the benchmark's accounting.
do {
    let count = 64
    let before = anonymousBytes()
    let rings = (0..<count).map { _ in ReverbPreDelay() }
    var taps = [CrossfadeTap](repeating: CrossfadeTap(), count: count)
    for ring in rings { ring.prepare(freeSeconds: 0, sampleRate: rate) }
    for i in rings.indices { taps[i].set(1, sampleRate: rate); rings[i].use(taps[i]) }
    var sum: Float = 0
    for f in 0..<Int(rate * 3) {
        let v = sinf(Float(f) * 0.13)
        for i in rings.indices { rings[i].push(v); sum += taps[i].read(rings[i], sampleRate: rate) }
    }
    let free = max(0, anonymousBytes() - before)
    let long = Float(ReverbTiming.maxSeconds * rate) + 1
    for i in rings.indices { taps[i].set(long, sampleRate: rate); rings[i].use(taps[i]) }
    for f in 0..<Int(rate * 3) {
        let v = sinf(Float(f) * 0.13)
        for i in rings.indices { rings[i].push(v); sum += taps[i].read(rings[i], sampleRate: rate) }
    }
    let active = max(0, anonymousBytes() - before)
    let expected = count * Int(ReverbTiming.maxSeconds * rate) * MemoryLayout<Float>.stride
    check(before > 0 && free < count * 64 * 1024 && sum.isFinite,
          "64 FREE predelay rings after 3 s: resident \(free / 1024) KiB")
    check(active - free >= expected * 8 / 10 && active <= expected + count * 64 * 1024,
          "64 active 2.25 s predelay rings: resident \(active / 1024) KiB, audio bytes \(expected / 1024) KiB")
    withExtendedLifetime(rings) {}
}
#endif

// An independent physical-unit check of the exact detector and wet gain used
// by every module: all 101 settled dB values, at four supported sample rates,
// with the detector driven from the right channel only. Then automate the
// gain and verify a continuous waveform reaches unity exactly when disabled.
for sampleRate in [44_100.0, 48_000.0, 96_000.0, 192_000.0] {
    var duck = ReverbDucking()
    duck.configure(depthDB: 0, thresholdDB: -36, releaseMS: 250, sampleRate: sampleRate, smoothControls: true)
    for _ in 0..<Int(0.05 * sampleRate) { _ = duck.gain(0, 0.5) }
    var worstDB = 0.0
    for percent in 0...100 {
        let db = Double(percent) * 0.24
        duck.configure(depthDB: Float(db), thresholdDB: -36, releaseMS: 250, sampleRate: sampleRate, smoothControls: true)
        var g: Float = 1
        for _ in 0..<Int(0.02 * sampleRate) { g = duck.gain(0, 0.5) }
        worstDB = max(worstDB, abs(20 * log10(Double(g)) + db))
    }
    check(worstDB < 0.001, "duck \(Int(sampleRate)) Hz: 101 exact dB settings, worst \(worstDB) dB")
    duck.configure(depthDB: 0, thresholdDB: -36, releaseMS: 250, sampleRate: sampleRate, smoothControls: true)
    var last = Float(pow(10.0, -24.0 / 20)), biggest: Float = 0
    let goal = last + 0.9 * (1 - last)
    var arrival = -1
    for i in 0..<Int(0.02 * sampleRate) {
        let g = duck.gain(0, 0.5)
        biggest = max(biggest, abs(g - last)); last = g
        if arrival < 0 && g >= goal { arrival = i }
    }
    check(last == 1 && biggest < 0.026 && arrival >= 0 && arrival < Int(0.004 * sampleRate), "duck \(Int(sampleRate)) Hz: continuous return to exact neutral, largest sample step \(biggest)")
}

let modules = EffectCatalog.loadable.filter { $0.category == .reverb }
check(modules.count == 14 && EffectCatalog.all.filter { $0.category == .reverb }.count == 10, "14 loadable, 10 offered stock 500-series reverbs")
for d in modules {
    func spec(_ suffix: String) -> ParameterSpec { d.parameters.first { $0.id.rawValue.hasSuffix("." + suffix) }! }
    let sync = spec("reverbSync"), duck = spec("reverbDuck"), threshold = spec("reverbThreshold")
    let eq1 = d.parameters.first { $0.id.rawValue.hasSuffix(".reverbLow") || $0.id.rawValue.lowercased().hasSuffix(".lowcut") }!
    let eq2 = d.parameters.first { $0.id.rawValue.hasSuffix(".reverbHigh") || $0.id.rawValue.lowercased().hasSuffix(".highcut") }!
    check(sync.defaultValue == 0 && duck.defaultValue == 0 && Set(d.parameters.map(\.id)).count == d.parameters.count, "\(d.displayName): stable IDs, neutral absent fields")
    // An isolated sample intentionally cannot open GATED REVERB's envelope detector.
    // Feed a burst above its default threshold; measure only after its dry portion.
    let gate = d.typeID == "danger.gatedreverb"
    let impulse: (Int) -> Float = { i in
        if gate { return i < 1200 ? 0.5 * cosf(Float(i) * 0.05) : 0 }
        return i == 0 ? 0.5 : 0
    }
    let base = render(d, [:], tempo: 120, input: impulse)
    let t0 = Date()
    let fast = render(d, [sync.id: 8], tempo: 120, input: impulse)
    let slow = render(d, [sync.id: 8], tempo: 60, input: impulse)
    let f = firstWet(fast, from: gate ? 1200 : 1), s = firstWet(slow, from: gate ? 1200 : 1)
    check(f < n && s < n && abs((s-f)-12000) <= 16, "\(d.displayName): sync first wet frames \(f), \(s), expected delta 12000")
    check(fast[0].bitPattern == slow[0].bitPattern && base[0].bitPattern == fast[0].bitPattern, "\(d.displayName): direct impulse unaltered")
    let fullSync = render(d, [sync.id: 9], tempo: 20, input: impulse)
    let refSync = render(d, [sync.id: 9], tempo: 60, input: impulse)
    let fullStart = firstWet(fullSync, from: gate ? 1200 : 1)
    let refStart = firstWet(refSync, from: gate ? 1200 : 1)
    check(fullStart < n && refStart < n && abs(fullStart - refStart - 72000) <= 16,
          "\(d.displayName): longest 20 BPM sync delay delta 72000, measured \(fullStart - refStart)")

    let phrase: (Int) -> Float = { i in i < 96000 ? 0.35 * sinf(2 * Float.pi * 180 * Float(i) / Float(rate)) + 0.15 * sinf(2 * Float.pi * 3700 * Float(i) / Float(rate)) : 0 }
    let dryWet = render(d, [:], tempo: 120, input: phrase)
    let ducked = render(d, [duck.id: 24, threshold.id: -36], tempo: 120, input: phrase)
    check(maxDifference(dryWet, ducked, from: 24000) > 1e-5 && ducked.allSatisfy(\.isFinite), "\(d.displayName): real independent duck, finite tail")
    let filtered = render(d, [eq1.id: eq1.maximum, eq2.id: eq2.minimum], tempo: 120, input: impulse)
    check(maxDifference(base, filtered, from: gate ? 1200 : 1) > 1e-7 && filtered[0].bitPattern == base[0].bitPattern, "\(d.displayName): wet EQ effective, direct impulse unchanged")
    // Recreate an untouched instance after testing the others: no leaked duck / EQ / timing.
    check(render(d, [:], tempo: 120, input: impulse) == base, "\(d.displayName): default/instance isolation (\(String(format: "%.2f", Date().timeIntervalSince(t0))) s test time)")
}

clock.tempo = 120
AudioRandom.fixedSeed = 0x50_0D
// Historical SoundLock fingerprint at old knob travel values. New controls remain at their
// defaults (as missing keys in old projects) and must reproduce the original two-channel bits.
for d in modules {
    for setting in SoundLock.settings {
        let entries = SoundLock.signals.map { sig -> String in
            let p = d.make()
            p.prepare(sampleRate: SoundLock.rate, maximumFrames: SoundLock.maxBlock)
            for spec in d.parameters { p.setParameter(spec.id, value: SoundLock.value(spec, setting.travel)) }
            p.reset()
            return SoundLock.effect(sig) { l,r,n in p.process(StereoBlock(left:l,right:r,frames:n)) }
        }
        SoundLock.line("module/\(d.displayName) [\(d.typeID)]",setting.name,entries)
    }
}
exit(failures == 0 ? 0 : 1)
