// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// PULSE audit: every line prints what it measured and the limit; any miss fails the check.

var failures = 0
func line(_ ok: Bool, _ text: String) {
    print((ok ? "  ok    " : "  FAIL  ") + text)
    if !ok { failures += 1 }
}
setvbuf(stdout, nil, _IOLBF, 0)
AudioRandom.fixedSeed = 0x7A11
typealias P = Pulse
func db(_ x: Double) -> Double { 20 * log10(max(x, 1e-12)) }

/// Level of `hz` in `x[from..<from+n]` (Goertzel, Hann window; a full-scale sine reads 1).
func level(_ x: [Float], _ hz: Double, from: Int, n: Int = 8192, rate: Double = 48_000) -> Double {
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
func rms(_ x: [Float], from: Int, to: Int) -> Double {
    let a = max(0, from), b = min(x.count, to)
    guard b > a else { return 0 }
    var s = 0.0
    for i in a..<b { s += Double(x[i]) * Double(x[i]) }
    return sqrt(s / Double(b - a))
}
/// Runs PULSE over `input`; `notes` gives note-on frames (MIDI trigger), `key` a sidechain key.
func run(_ set: [String: Double], seconds: Double, rate: Double = 48_000, block: Int = 256, dsp given: PulseDSP? = nil,
         clock: HostClockBox? = nil, beatOffset: Double = 0, notes: [Int] = [], key: ((Int) -> Float)? = nil,
         input: (Int) -> (Float, Float), during: ((Int, inout [Double]) -> Void)? = nil) -> ([Float], [Float]) {
    let dsp = given ?? PulseDSP()
    if given == nil { dsp.prepare(sampleRate: rate, maximumFrames: block) }
    var values = P.ix.defaults
    for (k, v) in set { values[P.ix[k]] = v }
    let total = Int(seconds * rate)
    var outL = [Float](repeating: 0, count: total), outR = outL
    let l = UnsafeMutablePointer<Float>.allocate(capacity: block), r = UnsafeMutablePointer<Float>.allocate(capacity: block)
    let k = UnsafeMutablePointer<Float>.allocate(capacity: block)
    defer { l.deallocate(); r.deallocate(); k.deallocate() }
    var at = 0
    while at < total {
        let n = min(block, total - at)
        during?(at, &values)
        if let clock, clock.playing { clock.beat = beatOffset + Double(at) / rate * clock.tempo / 60 }
        for i in 0..<n { (l[i], r[i]) = input(at + i) }
        for f in notes where f >= at && f < at + n { dsp.noteOn(sampleOffset: f - at, note: 60, velocity: 100) }
        if let key { for i in 0..<n { k[i] = key(at + i) }; dsp.setSidechain(left: UnsafePointer(k), right: nil, frames: n) }
        values.withUnsafeBufferPointer { dsp.process(StereoBlock(left: l, right: r, frames: n), KitValues(base: $0.baseAddress!)) }
        for i in 0..<n { outL[at + i] = l[i]; outR[at + i] = r[i] }
        at += n
    }
    return (outL, outR)
}
func sine(_ hz: Double, _ amp: Float = 0.3, rate: Double = 48_000) -> (Int) -> (Float, Float) {
    { i in let x = amp * Float(sin(2 * Double.pi * hz * Double(i) / rate)); return (x, x) }
}
func noise(_ amp: Float = 0.2) -> (Int) -> (Float, Float) {
    { i in
        let a = sin(Double(i) * 12.9898) * 43_758.5453, b = sin(Double(i) * 78.233) * 12_345.678
        return (amp * Float(a - a.rounded(.down) - 0.5) * 2, amp * Float(b - b.rounded(.down) - 0.5) * 2)
    }
}
let flat: (Int) -> (Float, Float) = { _ in (0.5, 0.5) }
/// Frames where the gain (output over a steady 0.5) falls through 0.25 (the start of each duck).
func dips(_ x: [Float], from: Int = 0) -> [Int] {
    var out: [Int] = []
    for i in max(1, from)..<x.count where x[i] < 0.25 && x[i - 1] >= 0.25 { out.append(i) }
    return out
}
let only: [String: Double] = ["pu.smooth": 0]   // the shapes as drawn, no glide, where a time is measured

print("PULSE")
do {
    line(PulseDSP().latencySamples == 0, "no latency")
    let set: [String: Double] = ["pu.mix": 0, "pu.panOn": 1, "pu.filterOn": 1, "pu.pitchOn": 1, "pu.trigger": 1]
    let n = noise(0.4)
    let (l, r) = run(set, seconds: 1, input: n)
    var worst: Float = 0
    for i in 0..<l.count { let (a, b) = n(i); worst = max(worst, abs(l[i] - a), abs(r[i] - b)) }
    line(worst < 1e-6, String(format: "MIX 0 is the input exactly, every lane on (worst %.1e)", worst))
    let (l2, r2) = run(["pu.volOn": 0], seconds: 1, input: n)
    var w2: Float = 0
    for i in 0..<l2.count { let (a, b) = n(i); w2 = max(w2, abs(l2[i] - a), abs(r2[i] - b)) }
    line(w2 < 1e-6, String(format: "every lane off is the input exactly (worst %.1e)", w2))
}
// Curves.
do {
    var worst = 0.0
    let sine = Pulse.shape(8)
    for k in 0...200 { let t = Double(k) / 200; worst = max(worst, abs(sine.value(t) - (0.5 + 0.5 * sin(2 * Double.pi * t)))) }
    line(worst < 0.01, String(format: "SINE's eight bent segments follow a sine within %.4f", worst))
    let gate = Pulse.shape(3)
    line(gate.value(0.49) == 1 && gate.value(0.51) == 0, "GATE jumps from open to shut at half the cycle")
    let duck = Pulse.shape(1)
    line(duck.value(0) < 1e-9 && duck.value(0.3) > 0.8 && abs(duck.value(0.7) - 1) < 1e-9,
         String(format: "DUCK: shut on the beat, %.2f a third in (curving up fast), open from 0.6", duck.value(0.3)))
    var c = Pulse.Curve([0.4, 0.2, 9, 9, 0.1, 0.9, 0, 0, 2, -1, 0, 0])
    line(c.x.first == 0 && c.x.last == 1 && c.x == c.x.sorted() && c.y.allSatisfy { (0...1).contains($0) } && c.cx[0] >= c.x[0] && c.cx[0] <= c.x[1],
         "a curve with points out of order or out of range is put in order, its ends at 0 and 1, controls inside their segments")
    c = Pulse.Curve(points: [(0, 0), (0.5, 1), (1, 0)]); c.cx[0] = 0.5; c.cy[0] = 0
    line(c.value(0.25) < 0.25, String(format: "a control point bends its segment (at a quarter: %.3f against 0.5 straight)", c.value(0.25)))
}
// The cycle: tempo, HZ, song position.
do {
    let clock = HostClockBox(); clock.tempo = 120; clock.playing = true
    ModuleClock.host = clock
    let (g, _) = run(only, seconds: 4, clock: clock, input: flat)
    let d = dips(g)
    let gaps = zip(d.dropFirst(), d).map { $0 - $1 }
    line(d.count >= 7 && gaps.allSatisfy { $0 == 24_000 } && d.first == 24_000 && g[0] == 0,
         "SONG, SYNC 1/4 at 120 BPM: a duck on every beat, to the sample (\(d.count), gaps \(Array(gaps.prefix(3))), first at \(d.first ?? -1))")
    // Following the song: started half a beat in, the duck still lands on the beat.
    let (h, _) = run(only, seconds: 2, clock: clock, beatOffset: 0.5, input: flat)
    let dh = dips(h, from: 10)
    line(dh.first == 12_000, "SONG follows the song's place: half a beat in, the next duck lands on the beat (frame \(dh.first ?? -1), 12000)")
    var bar = only; bar["pu.rate"] = 8
    let (b, _) = run(bar, seconds: 5, clock: clock, input: flat)
    let db2 = dips(b); let gb = zip(db2.dropFirst(), db2).map { $0 - $1 }
    line(gb.allSatisfy { abs($0 - 96_000) <= 2 } && db2.count >= 2, "RATE 1 BAR at 120 BPM: one duck every 96,000 samples (\(gb))")
    clock.playing = false
    ModuleClock.host = nil
    var free = only; free["pu.sync"] = 0; free["pu.hz"] = 4
    let (f, _) = run(free, seconds: 2, input: flat)
    let df = dips(f); let gf = zip(df.dropFirst(), df).map { $0 - $1 }
    line(gf.allSatisfy { abs($0 - 12_000) <= 2 } && df.count >= 6, "SYNC off, HZ 4: a duck every 12,000 samples (\(gf.prefix(3)))")
}
// Triggers.
do {
    // AUDIO: hits off the grid restart the cycle on each hit.
    let hitsAt = [10_000, 27_777, 51_234, 70_001]
    let hit: (Int) -> (Float, Float) = { i in
        let near = hitsAt.contains { i >= $0 && i < $0 + 480 }
        return near ? (0.8, 0.8) : (0.01, 0.01)
    }
    var audio = only; audio["pu.trigger"] = 1; audio["pu.mode"] = 1; audio["pu.threshold"] = -12
    let (a, _) = run(audio, seconds: 2.5, input: hit)
    // The gain right after each hit (output over input) is the duck's start: near 0.
    let starts = hitsAt.map { at -> Float in a[at + 30] / 0.8 }
    line(starts.allSatisfy { $0 < 0.05 }, String(format: "AUDIO: each hit off the grid starts the duck (gain 30 samples in: %@)", starts.map { String(format: "%.3f", $0) }.joined(separator: " ")))
    // THRESHOLD: hits under it start nothing.
    var high = audio; high["pu.threshold"] = -1
    let (q, _) = run(high, seconds: 2.5, input: hit)
    line(hitsAt.allSatisfy { q[$0 + 30] / 0.8 > 0.95 }, "AUDIO, THRESHOLD −1 dB: hits at −1.9 dB start no duck")
    // ONE SHOT: between hits, after one cycle, the level is back to full and stays.
    let held = a[70_001 + 24_000 + 2_000] / 0.01
    line(abs(held - 1) < 0.01, String(format: "ONE SHOT: one cycle after a hit the curve's end holds (gain %.3f)", held))
    // MIDI: note-ons restart the cycle at their sample.
    var midi = only; midi["pu.trigger"] = 2; midi["pu.mode"] = 1
    let noteFrames = [5_000, 19_123, 40_000]
    let (m, _) = run(midi, seconds: 1.2, notes: noteFrames, input: flat)
    let dm = dips(m)
    line(dm == noteFrames.map { $0 + 1 } || dm == noteFrames, "MIDI: a duck starts on each note's sample (\(dm), notes \(noteFrames))")
    // Through the engine's processor, with a control gliding (the block is cut into slices): each
    // note still lands on its own sample.
    do {
        var values = P.ix.defaults
        for (k, v) in midi { values[P.ix[k]] = v }
        let mailbox = KitMailbox(values: values)
        let proc = KitEffectProcessor(typeID: P.typeID, index: P.ix, dsp: PulseDSP(), mailbox: mailbox)
        proc.prepare(sampleRate: 48_000, maximumFrames: 256)
        let l = UnsafeMutablePointer<Float>.allocate(capacity: 256), r = UnsafeMutablePointer<Float>.allocate(capacity: 256)
        defer { l.deallocate(); r.deallocate() }
        var out: [Float] = []
        let blockNotes = [(10, 37), (20, 200), (30, 255)]          // (block, offset)
        for b in 0..<40 {
            if b % 5 == 0 { proc.setParameter("pu.output", value: b % 10 == 0 ? -0.5 : 0) }   // a glide: slices
            for (nb, off) in blockNotes where nb == b { proc.noteOn(sampleOffset: off, note: 60, velocity: 90) }
            for i in 0..<256 { l[i] = 0.5; r[i] = 0.5 }
            proc.process(StereoBlock(left: l, right: r, frames: 256))
            out += Array(UnsafeBufferPointer(start: l, count: 256))
        }
        let want = blockNotes.map { $0.0 * 256 + $0.1 }
        let got = dips(out)
        line(got == want && proc.noteTarget != nil && !proc.sleepsWhenSilent,
             "MIDI through the processor while a control glides: ducks at \(got) (notes at \(want)); it stays awake for notes")
    }
    let (none, _) = run(midi, seconds: 0.5, input: flat)
    line(dips(none).isEmpty, "MIDI with no notes: no duck")
    // SIDECHAIN: the key's hits restart it; the input itself does not.
    var side = only; side["pu.trigger"] = 3; side["pu.mode"] = 1; side["pu.threshold"] = -12
    let keyAt = [8_000, 33_000]
    let (s, _) = run(side, seconds: 1, key: { i in keyAt.contains { i >= $0 && i < $0 + 240 } ? 0.9 : 0 }, input: flat)
    let ds = dips(s)
    line(ds == keyAt, "SIDECHAIN: the key's hits start the duck (\(ds), key \(keyAt))")
}
// Lanes.
do {
    var pan = only; pan["pu.volOn"] = 0; pan["pu.panOn"] = 1; pan["pu.panDepth"] = 100; pan["pu.sync"] = 0; pan["pu.hz"] = 1
    let (l, r) = run(pan, seconds: 1, input: flat)
    // SINE: right at a quarter, left at three quarters, centre at 0 and ½.
    let q1 = (l[12_000], r[12_000]), q3 = (l[36_000], r[36_000]), c = (l[24_000], r[24_000])
    line(q1.0 < 0.01 && abs(q1.1 - 0.5) < 1e-4 && q3.1 < 0.01 && abs(q3.0 - 0.5) < 1e-4 && abs(c.0 - 0.5) < 0.01 && abs(c.1 - 0.5) < 0.01,
         String(format: "PAN SINE 100 %%: hard right at ¼ (L %.3f R %.3f), hard left at ¾ (L %.3f R %.3f), centre untouched at ½", q1.0, q1.1, q3.0, q3.1))
    var filt = only; filt["pu.volOn"] = 0; filt["pu.filterOn"] = 1; filt["pu.sync"] = 0; filt["pu.hz"] = 0.5
    let (f, _) = run(filt, seconds: 2, input: sine(4_000))
    let early = db(rms(f, from: 4_800, to: 9_600)), late = db(rms(f, from: 86_400, to: 91_200))
    line(late > early + 15, String(format: "FILTER LOW PASS, RAMP UP 300 Hz → 8 kHz: a 4 kHz tone %.0f dB early in the cycle, %.0f dB late", early, late))
    var bp = filt; bp["pu.filterType"] = 1
    let (h, _) = run(bp, seconds: 2, input: sine(1_000))
    let he = db(rms(h, from: 4_800, to: 9_600)), hl = db(rms(h, from: 86_400, to: 91_200))
    line(he > hl + 15, String(format: "FILTER HIGH PASS: a 1 kHz tone passes early (%.0f dB), cut late (%.0f dB)", he, hl))
    // PITCH: a drawn curve held at the top is DEPTH semitones up.
    let dsp = PulseDSP(); dsp.prepare(sampleRate: 48_000, maximumFrames: 256)
    let top = Pulse.Curve(points: [(0, 1), (1, 1)]), mid = Pulse.Curve(points: [(0, 0.5), (1, 0.5)])
    dsp.take(PulseCurves([mid, mid, mid, top]))
    var pitch = only; pitch["pu.volOn"] = 0; pitch["pu.pitchOn"] = 1; pitch["pu.pitchShape"] = 0; pitch["pu.pitchDepth"] = 12
    let (p, _) = run(pitch, seconds: 1, dsp: dsp, input: sine(440))
    let up = db(level(p, 880, from: 9_600, n: 16_384)), stay = db(level(p, 440, from: 9_600, n: 16_384))
    line(up > stay + 20, String(format: "PITCH, DRAWN curve at the top, DEPTH 12: the octave %.0f dB, the original %.0f dB", up, stay))
    let still = PulseDSP(); still.prepare(sampleRate: 48_000, maximumFrames: 256)
    still.take(PulseCurves([mid, mid, mid, mid]))
    let sIn = sine(440)
    let (z, _) = run(pitch, seconds: 0.5, dsp: still, input: sIn)
    var err: Float = 0
    for i in 2_400..<z.count { err = max(err, abs(z[i] - sIn(i).0)) }
    line(err < 1e-5, String(format: "PITCH at no change plays the direct sound, no delay (worst %.1e)", err))
    // SMOOTH: GATE's jump without a click.
    var gate = ["pu.volShape": 3.0, "pu.smooth": 3, "pu.sync": 0, "pu.hz": 2]
    let (gs, _) = run(gate, seconds: 1, input: flat)
    var jump: Float = 0
    for i in 1..<gs.count { jump = max(jump, abs(gs[i] - gs[i - 1])) }
    gate["pu.smooth"] = 0
    let (gr, _) = run(gate, seconds: 1, input: flat)
    var raw: Float = 0
    for i in 1..<gr.count { raw = max(raw, abs(gr[i] - gr[i - 1])) }
    line(jump < 0.01 && raw > 0.4, String(format: "SMOOTH 3 ms turns GATE's jump into a glide (largest step %.4f; off %.2f)", jump, raw))
    var depth = only; depth["pu.volDepth"] = 50
    let (dd, _) = run(depth, seconds: 0.6, input: flat)
    line(abs(dd[10] / 0.5 - 0.5) < 0.01, String(format: "VOLUME DEPTH 50 %%: the duck goes down to half (%.3f)", dd[10] / 0.5))
}
// Extremes, CPU.
do {
    var ok = true
    for p in P.params.indices {
        for end in [P.params[p].spec.minimum, P.params[p].spec.maximum] {
            var set: [String: Double] = ["pu.panOn": 1, "pu.filterOn": 1, "pu.pitchOn": 1]
            set[P.params[p].spec.id.rawValue] = end
            let (x, y) = run(set, seconds: 0.3, input: noise(0.5))
            if !(x + y).allSatisfy({ $0.isFinite && abs($0) < 16 }) { ok = false; print("    \(P.params[p].spec.id.rawValue) = \(end)") }
        }
    }
    line(ok, "every setting at both ends, every lane on, stays finite and under 16")
    let dsp = PulseDSP(); dsp.prepare(sampleRate: 48_000, maximumFrames: 256)
    let set: [String: Double] = ["pu.panOn": 1, "pu.filterOn": 1, "pu.pitchOn": 1, "pu.reso": 60, "pu.trigger": 1, "pu.mix": 80]
    _ = run(set, seconds: 1, dsp: dsp, input: noise())
    let t0 = DispatchTime.now().uptimeNanoseconds
    _ = run(set, seconds: 10, dsp: dsp, input: noise())
    let pct = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e9 / 10 * 100
    line(pct < 2, String(format: "CPU with all four lanes, resonance and AUDIO trigger working: %.2f %% of one core (< 2)", pct))
}
print(failures == 0 ? "PULSE: all lines pass" : "PULSE: \(failures) line(s) fail")
exit(failures == 0 ? 0 : 1)
