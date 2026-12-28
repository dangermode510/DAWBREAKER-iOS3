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
            for spec in d.parameters where !ModuleReverbReturn.isExtra(spec) { p.setParameter(spec.id, value: SoundLock.value(spec, setting.travel)) }
            p.reset()
            return SoundLock.effect(sig) { l,r,n in p.process(StereoBlock(left:l,right:r,frames:n)) }
        }
        SoundLock.line("module/\(d.displayName) [\(d.typeID)]",setting.name,entries)
    }
}
exit(failures == 0 ? 0 : 1)
