// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// DUST audit: every line prints what it measured and the limit; any miss fails the check.

var failures = 0
func line(_ ok: Bool, _ text: String) {
    print((ok ? "  ok    " : "  FAIL  ") + text)
    if !ok { failures += 1 }
}
setvbuf(stdout, nil, _IOLBF, 0)
AudioRandom.fixedSeed = 0xD057
typealias D = Dust
func db(_ x: Double) -> Double { 20 * log10(max(x, 1e-12)) }

/// Level of `hz` in `x[from..<from+n]` (Goertzel, Hann window).
func level(_ x: [Float], _ hz: Double, from: Int, n: Int = 16384, rate: Double = 48_000) -> Double {
    let c = 2 * cos(2 * Double.pi * hz / rate)
    var s1 = 0.0, s2 = 0.0
    let m = min(n, x.count - from)
    guard m > 16 else { return 0 }
    for i in 0..<m {
        let w = 0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(m - 1))
        let s0 = Double(x[from + i]) * w + c * s1 - s2
        s2 = s1; s1 = s0
    }
    return sqrt(max(0, s1 * s1 + s2 * s2 - c * s1 * s2)) / Double(m) * 4
}
/// The strongest level within ±15 Hz of `hz` (a grain cloud's lines sit on its repeat rate).
func band(_ x: [Float], _ hz: Double, from: Int, n: Int = 16384, rate: Double = 48_000) -> Double {
    stride(from: hz - 15, through: hz + 15, by: 3).map { level(x, $0, from: from, n: n, rate: rate) }.max() ?? 0
}
func rms(_ x: [Float], from: Int, to: Int) -> Double {
    let a = max(0, from), b = min(x.count, to)
    guard b > a else { return 0 }
    var s = 0.0
    for i in a..<b { s += Double(x[i]) * Double(x[i]) }
    return sqrt(s / Double(b - a))
}

/// Runs DUST over `input` (a function of the frame) for `seconds`, with `set` on top of the
/// defaults; `during` may change settings at a frame. Returns left and right.
func run(_ set: [String: Double], seconds: Double, rate: Double = 48_000, block: Int = 256, dsp given: DustDSP? = nil,
         clock: HostClockBox? = nil, input: (Int) -> (Float, Float), during: ((Int, inout [Double]) -> Void)? = nil) -> ([Float], [Float]) {
    let dsp = given ?? DustDSP()
    if given == nil { dsp.prepare(sampleRate: rate, maximumFrames: block) }
    var values = D.ix.defaults
    for (k, v) in set { values[D.ix[k]] = v }
    let total = Int(seconds * rate)
    var outL = [Float](repeating: 0, count: total), outR = outL
    let l = UnsafeMutablePointer<Float>.allocate(capacity: block), r = UnsafeMutablePointer<Float>.allocate(capacity: block)
    defer { l.deallocate(); r.deallocate() }
    var at = 0
    while at < total {
        let n = min(block, total - at)
        during?(at, &values)
        if let clock, clock.playing { clock.beat = Double(at) / rate * clock.tempo / 60 }
        for i in 0..<n { (l[i], r[i]) = input(at + i) }
        values.withUnsafeBufferPointer { dsp.process(StereoBlock(left: l, right: r, frames: n), KitValues(base: $0.baseAddress!)) }
        for i in 0..<n { outL[at + i] = l[i]; outR[at + i] = r[i] }
        at += n
    }
    return (outL, outR)
}
func sine(_ hz: Double, _ amp: Float = 0.3, rate: Double = 48_000) -> (Int) -> (Float, Float) {
    { i in let x = amp * Float(sin(2 * Double.pi * hz * Double(i) / rate)); return (x, x) }
}
let wet: [String: Double] = ["dust.mix": 100, "dust.position": 0, "dust.spread": 0, "dust.size": 120, "dust.density": 30]

print("DUST")
// Latency and MIX 0.
do {
    line(DustDSP().latencySamples == 0, "no latency: the grains read the past")
    let noise: (Int) -> (Float, Float) = { i in let x = Float(sin(Double(i) * 12.9898) * 0.4); return (x, -x * 0.5) }
    let (l, r) = run(["dust.mix": 0, "dust.pitch": 7, "dust.feedback": 60], seconds: 1, input: noise)
    var same = true
    for i in 0..<l.count where l[i] != noise(i).0 || r[i] != noise(i).1 { same = false; break }
    line(same, "MIX 0 is the input bit for bit")
}
// PITCH.
for (semis, hz) in [(0, 440.0), (12, 880.0), (-12, 220.0), (7, 440 * pow(2, 7.0 / 12))] {
    let (l, _) = run(wet.merging(["dust.pitch": Double(semis)]) { $1 }, seconds: 2, input: sine(440))
    let at = level(l, hz, from: 48_000), off = level(l, semis == 0 ? 880 : 440, from: 48_000)
    line(db(at) - db(off) > 15, String(format: "PITCH %+d: %.0f Hz %.1f dB over %.0f Hz (> 15)", semis, hz, db(at) - db(off), semis == 0 ? 880.0 : 440.0))
}
// CHORD.
do {
    let (l, _) = run(wet.merging(["dust.voices": 3, "dust.chord": 3]) { $1 }, seconds: 2, input: sine(440))
    let root = db(band(l, 440, from: 48_000)), third = db(band(l, 440 * pow(2, 4.0 / 12), from: 48_000))
    let fifth = db(band(l, 440 * pow(2, 7.0 / 12), from: 48_000)), off = db(band(l, 440 * pow(2, 2.0 / 12), from: 48_000))
    // The root's grains read the sound at its own speed, so overlapping ones add in phase; the moved
    // voices' grains don't. The root standing a few dB proud is that, not a missing voice.
    line(abs(root - third) < 8 && abs(root - fifth) < 8, String(format: "VOICES 3 MAJOR: root, third and fifth within 8 dB (%.1f, %.1f, %.1f)", root, third, fifth))
    line(min(root, third, fifth) - off > 12, String(format: "…and a whole tone up is %.1f dB under them (> 12)", min(root, third, fifth) - off))
}
// SNAP.
do {
    let (l, _) = run(wet.merging(["dust.pscatter": 24, "dust.pquant": 2, "dust.size": 200]) { $1 }, seconds: 3, input: sine(440))
    let octaves = [220.0, 440, 880, 1760].map { level(l, $0, from: 48_000, n: 65536) }.reduce(0, +)
    let between = [440 * pow(2, 5.0 / 12), 440 * pow(2, 7.0 / 12), 440 * pow(2, -5.0 / 12)].map { level(l, $0, from: 48_000, n: 65536) }.reduce(0, +)
    line(db(octaves) - db(between) > 15, String(format: "SNAP OCTAVES: octaves %.1f dB over the notes between (> 15)", db(octaves) - db(between)))
    let (f, _) = run(wet.merging(["dust.pscatter": 24, "dust.pquant": 0, "dust.size": 200]) { $1 }, seconds: 3, input: sine(440))
    let free = [440 * pow(2, 5.0 / 12), 440 * pow(2, 7.0 / 12), 440 * pow(2, -5.0 / 12)].map { level(f, $0, from: 48_000, n: 65536) }.reduce(0, +)
    line(db(free) - db(between) > 6, String(format: "…FREE scatter reaches the notes between (%.1f dB more there)", db(free) - db(between)))
    line(D.snap(6.4, 1) == 6 && D.snap(13, 2) == 12 && D.snap(6.2, 3) == 7 && D.snap(-4, 3) == -5, "SNAP rules: semitones, octaves, fifths")
}
// REVERSE: grains read a rising ramp backwards.
do {
    let ramp: (Int) -> (Float, Float) = { i in let x = Float(i % 48_000) / 48_000 * 0.6 + 0.2; return (x, x) }
    func slope(_ rev: Double) -> Double {
        let (l, _) = run(["dust.mix": 100, "dust.pscat": 0, "dust.spread": 0, "dust.size": 60, "dust.density": 4, "dust.shape": 4, "dust.reverse": rev],
                         seconds: 3, input: ramp)
        var s = 0.0
        for i in 48_000..<(l.count - 1) where abs(l[i]) > 0.05 && abs(l[i + 1]) > 0.05 && abs(l[i + 1] - l[i]) < 0.01 { s += Double(l[i + 1] - l[i]) }
        return s
    }
    let fwd = slope(0), back = slope(100)
    line(fwd > 0 && back < 0, String(format: "REVERSE 0 reads forwards (slope %+.3f), 100 backwards (%+.3f)", fwd, back))
}
// FREEZE and the cloud emptying.
do {
    let input: (Int) -> (Float, Float) = { i in i < 96_000 ? sine(440)(i) : (0, 0) }
    let (held, _) = run(wet, seconds: 6, input: input) { at, v in if at >= 90_000 { v[D.freeze] = 1 } }
    let (gone, _) = run(wet, seconds: 6, input: input)
    let h = db(band(held, 440, from: 4 * 48_000)), g = db(band(gone, 440, from: 4 * 48_000))
    line(h > -30, String(format: "FREEZE holds the sound 2 s after the input stops (%.1f dB at 440 Hz)", h))
    line(g < -80, String(format: "not frozen, the cloud empties once the input is gone (%.1f dB)", g))
    let (scanned, _) = run(wet.merging(["dust.scan": 100, "dust.position": 0]) { $1 }, seconds: 6, input: input) { at, v in if at >= 90_000 { v[D.freeze] = 1 } }
    line(rms(scanned, from: 3 * 48_000, to: 6 * 48_000) > 0.01, "SCAN plays on through a frozen ring")
}
// SAMPLE.
do {
    let n = 48_000
    let s = KitSampleData(left: (0..<n).map { Float(sin(2 * Double.pi * 330 * Double($0) / 48_000) * 0.4) },
                          right: (0..<n).map { Float(sin(2 * Double.pi * 330 * Double($0) / 48_000) * 0.4) }, name: "test")
    let dsp = DustDSP(); dsp.prepare(sampleRate: 48_000, maximumFrames: 256); dsp.take(DustSource(s))
    let (l, _) = run(wet.merging(["dust.source": 1, "dust.scan": 50]) { $1 }, seconds: 2, dsp: dsp, input: { _ in (0, 0) })
    line(db(band(l, 330, from: 24_000)) > -30, String(format: "SAMPLE plays the imported sound with silence in (%.1f dB at 330 Hz)", db(band(l, 330, from: 24_000))))
    let (none, _) = run(wet.merging(["dust.source": 1]) { $1 }, seconds: 1, input: sine(440))
    line(db(band(none, 440, from: 12_000)) > -30, "SAMPLE with no sound loaded falls back to the input")
}
// SYNC and JITTER: grains on the song's grid.
do {
    func onsets(_ x: [Float]) -> [Int] {
        var out: [Int] = []
        var quiet = 0
        for i in 0..<x.count {
            if abs(x[i]) < 1e-4 { quiet += 1 } else { if quiet > 200 { out.append(i) }; quiet = 0 }
        }
        return out
    }
    let clock = HostClockBox(); clock.tempo = 120; clock.playing = true
    ModuleClock.host = clock
    let set = wet.merging(["dust.sync": 1, "dust.rate": 0, "dust.size": 40, "dust.position": 0]) { $1 }
    let (l, _) = run(set, seconds: 4.2, clock: clock, input: { _ in (0.5, 0.5) })
    let on = onsets(l).filter { $0 > 1000 }
    let gaps = zip(on.dropFirst(), on).map { $0 - $1 }
    line(on.count >= 7 && on.count <= 9 && gaps.allSatisfy { abs($0 - 24_000) < 400 },
         "SYNC 1/4 at 120 BPM: a grain every 24,000 samples (\(on.count) grains, gaps \(gaps.prefix(4)))")
    let (j, _) = run(set.merging(["dust.jitter": 100]) { $1 }, seconds: 4.2, clock: clock, input: { _ in (0.5, 0.5) })
    let jon = onsets(j).filter { $0 > 1000 }
    let jg = zip(jon.dropFirst(), jon).map { $0 - $1 }
    line(jg.contains { abs($0 - 24_000) > 1000 } && jon.count >= 6, "JITTER moves grains off the grid (gaps \(jg.prefix(4)))")
    clock.playing = false
    ModuleClock.host = nil
}
// SPREAD.
do {
    let (l0, r0) = run(wet, seconds: 1, input: sine(440))
    line(l0 == r0, "SPREAD 0: left and right the same for a centred sound")
    let (l1, r1) = run(wet.merging(["dust.spread": 100]) { $1 }, seconds: 1, input: sine(440))
    var diff = 0.0
    for i in 0..<l1.count { diff += Double(abs(l1[i] - r1[i])) }
    line(diff / Double(l1.count) > 0.005, String(format: "SPREAD 100 places grains apart (mean |L−R| %.4f)", diff / Double(l1.count)))
}
// TONE.
do {
    let (bright, _) = run(wet, seconds: 2, input: sine(5000))
    let (dark, _) = run(wet.merging(["dust.tone": 500]) { $1 }, seconds: 2, input: sine(5000))
    let d = db(level(bright, 5000, from: 48_000)) - db(level(dark, 5000, from: 48_000))
    line(d > 15, String(format: "TONE 500 Hz takes %.1f dB off 5 kHz (> 15)", d))
}
// FEEDBACK.
do {
    let burst: (Int) -> (Float, Float) = { i in i < 24_000 ? (Float(sin(Double(i) * 0.37)) * 0.9, Float(cos(Double(i) * 0.29)) * 0.9) : (0, 0) }
    let (l, r) = run(wet.merging(["dust.feedback": 90, "dust.voices": 4, "dust.density": 200]) { $1 }, seconds: 8, input: burst)
    let peak = max(l.map(abs).max() ?? 0, r.map(abs).max() ?? 0)
    line(peak.isFinite && peak < 6, String(format: "FEEDBACK 90 with 4 voices stays bounded (peak %.2f)", peak))
    let tail = rms(l, from: 6 * 48_000, to: 8 * 48_000)
    line(tail > 1e-4, String(format: "…and keeps the cloud going after the input stops (%.4f RMS)", tail))
}
// MOTION.
do {
    let clock = HostClockBox(); clock.tempo = 120; clock.playing = true
    ModuleClock.host = clock
    let dsp = DustDSP(); dsp.prepare(sampleRate: 48_000, maximumFrames: 256)
    // RECORD a sweep 0 → 100 % over one bar (2 s at 120), then PLAY with the knob at 0.
    let rec = ["dust.motion": 1.0, "dust.motionLen": 0]
    _ = run(rec, seconds: 2.0, dsp: dsp, clock: clock, input: sine(440)) { at, v in v[D.position] = Double(at) / 96_000 * 100 }
    line(dsp.recordedMotion() != nil, "RECORD for a whole loop holds a motion")
    let m = dsp.recordedMotion() ?? []
    line(m.count == D.motionPoints && abs(Double(m[128]) - 0.5) < 0.03 && m[10] < m[200],
         String(format: "the loop is the sweep (point 128 = %.3f, rising)", m.count > 128 ? m[128] : -1))
    let meter = UnsafeMutablePointer<Float>.allocate(capacity: 64); defer { meter.deallocate() }
    var seen: [Double] = []
    let fresh = DustDSP(); fresh.prepare(sampleRate: 48_000, maximumFrames: 256); fresh.take(DustSource(nil, motion: m))
    _ = run(["dust.motion": 2, "dust.motionLen": 0, "dust.position": 0], seconds: 2, dsp: fresh, clock: clock, input: sine(440)) { at, _ in
        if (at >= 48_000 && seen.isEmpty) || (at >= 72_000 && seen.count == 1) { fresh.meter(meter); seen.append(Double(meter[2])) }
    }
    line(seen.count == 2 && abs(seen[0] - 0.5) < 0.05 && abs(seen[1] - 0.75) < 0.05,
         "PLAY follows the saved loop with the knob at 0 (\(seen.map { String(format: "%.2f", $0) }))")
    clock.playing = false
    ModuleClock.host = nil
}
// Every setting at its ends, every rate.
do {
    var ok = true
    for p in D.params {
        for v in [p.spec.minimum, p.spec.maximum] {
            var set = ["dust.mix": 100.0]; set[p.spec.id.rawValue] = v
            let (l, r) = run(set, seconds: 0.4, input: sine(440))
            if !(l + r).allSatisfy({ $0.isFinite && abs($0) < 8 }) { ok = false; print("    \(p.spec.id.rawValue) = \(v) misbehaves") }
        }
    }
    line(ok, "every setting at its ends: finite and bounded")
    for rate in [44_100.0, 96_000, 192_000] {
        let (l, _) = run(wet.merging(["dust.pitch": 12]) { $1 }, seconds: 1.5, rate: rate, input: sine(440, rate: rate))
        let up = db(band(l, 880, from: Int(rate * 0.5), n: Int(rate / 3), rate: rate)) - db(band(l, 440, from: Int(rate * 0.5), n: Int(rate / 3), rate: rate))
        line(up > 15, String(format: "%.1f kHz: PITCH +12 lands on 880 Hz (%.1f dB over 440)", rate / 1000, up))
    }
}
// CPU.
do {
    func cost(_ set: [String: Double]) -> Double {
        let dsp = DustDSP(); dsp.prepare(sampleRate: 48_000, maximumFrames: 256)
        _ = run(set, seconds: 1, dsp: dsp, input: sine(440))
        let t0 = DispatchTime.now().uptimeNanoseconds
        _ = run(set, seconds: 10, dsp: dsp, input: sine(440))
        return Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e9 / 10 * 100
    }
    let typical = cost([:]), worst = cost(["dust.density": 200, "dust.size": 1000, "dust.voices": 4, "dust.mix": 100, "dust.tone": 2000, "dust.feedback": 50])
    line(typical < 0.5, String(format: "CPU, default settings: %.2f %% of one core (< 0.5)", typical))
    line(worst < 2, String(format: "CPU, 32 grains at once with every stage on: %.2f %% of one core (< 2)", worst))
}
print(failures == 0 ? "dust: pass" : "dust: \(failures) FAILED")
exit(failures == 0 ? 0 : 1)
