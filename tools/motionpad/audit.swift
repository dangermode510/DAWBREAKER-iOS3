// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MOTION PAD audit: every line prints what it measured and the limit; any miss fails the check.

var failures = 0
func line(_ ok: Bool, _ text: String) {
    print((ok ? "  ok    " : "  FAIL  ") + text)
    if !ok { failures += 1 }
}
setvbuf(stdout, nil, _IOLBF, 0)
AudioRandom.fixedSeed = 0x3D0A
typealias P = MotionPad
func db(_ x: Double) -> Double { 20 * log10(max(x, 1e-12)) }

/// Level of `hz` in `x[from..<from+n]` (Goertzel, Hann window).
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

let clock = HostClockBox()
/// Runs MOTION PAD over `input` for `seconds` with `set` on top of the defaults, at 120 BPM;
/// `during` may change settings at a frame (the pad's touch, X, Y).
func run(_ set: [String: Double], seconds: Double, rate: Double = 48_000, block: Int = 256, playing: Bool = true,
         dsp given: MotionPadDSP? = nil, input: (Int) -> (Float, Float),
         during: ((Int, inout [Double]) -> Void)? = nil) -> ([Float], [Float]) {
    let dsp = given ?? MotionPadDSP()
    if given == nil { dsp.prepare(sampleRate: rate, maximumFrames: block) }
    clock.tempo = 120; clock.playing = playing; clock.beat = 0
    ModuleClock.host = clock
    defer { ModuleClock.host = nil }
    var values = P.ix.defaults
    for (k, v) in set { values[P.ix[k]] = v }
    let total = Int(seconds * rate)
    var outL = [Float](repeating: 0, count: total), outR = outL
    let l = UnsafeMutablePointer<Float>.allocate(capacity: block), r = UnsafeMutablePointer<Float>.allocate(capacity: block)
    defer { l.deallocate(); r.deallocate() }
    var at = 0
    while at < total {
        let n = min(block, total - at)
        during?(at, &values)
        if playing { clock.beat = Double(at) / rate * 2 }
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
let ramp: (Int) -> (Float, Float) = { i in let x = Float(i % 96_000) / 96_000 * 0.8 - 0.4; return (x, x) }
func mode(_ m: P.Mode) -> Double { Double(m.rawValue) }
let touched: [String: Double] = ["mp.touch": 1]

print("MOTION PAD")
do {
    line(MotionPadDSP().latencySamples == 0, "no latency")
    let noise: (Int) -> (Float, Float) = { i in let x = Float(sin(Double(i) * 12.9898) * 0.4); return (x, -x * 0.5) }
    let (l, r) = run(["mp.mix": 0, "mp.touch": 1, "mp.mode": mode(.dub), "mp.x": 10], seconds: 1, input: noise)
    var same = true
    for i in 0..<l.count where l[i] != noise(i).0 || r[i] != noise(i).1 { same = false; break }
    line(same, "MIX 0 is the input bit for bit, even touched")
    var untouched = true
    for m in 0..<P.modes.count {
        let (u, _) = run(["mp.mode": Double(m), "mp.x": 5, "mp.y": 95], seconds: 0.5, input: noise)
        for i in u.indices where u[i] != noise(i).0 { untouched = false; break }
    }
    line(untouched, "untouched, every MODE is the input bit for bit")
}
// FILTER.
do {
    let two: (Int) -> (Float, Float) = { i in
        let x = 0.2 * Float(sin(2 * Double.pi * 100 * Double(i) / 48_000)) + 0.2 * Float(sin(2 * Double.pi * 5000 * Double(i) / 48_000))
        return (x, x)
    }
    let (lo, _) = run(touched.merging(["mp.x": 8]) { $1 }, seconds: 0.6, input: two)
    let (hi, _) = run(touched.merging(["mp.x": 92]) { $1 }, seconds: 0.6, input: two)
    let (mid, _) = run(touched.merging(["mp.x": 50]) { $1 }, seconds: 0.6, input: two)
    let from = 12_000
    line(db(0.2) - db(level(lo, 5000, from: from)) > 30 && db(level(lo, 100, from: from)) > db(0.2) - 3,
         String(format: "X left: low-pass, 5 kHz down %.1f dB, 100 Hz kept", db(0.2) - db(level(lo, 5000, from: from))))
    line(db(0.2) - db(level(hi, 100, from: from)) > 30 && db(level(hi, 5000, from: from)) > db(0.2) - 3,
         String(format: "X right: high-pass, 100 Hz down %.1f dB, 5 kHz kept", db(0.2) - db(level(hi, 100, from: from))))
    line(abs(db(level(mid, 5000, from: from)) - db(0.2)) < 0.5 && abs(db(level(mid, 100, from: from)) - db(0.2)) < 0.5,
         "X centre: open")
    // Resonance (Y) lifts the cutoff.
    let sweep: (Int) -> (Float, Float) = { i in let x = Float(sin(Double(i) * 12.9898) * 0.3); return (x, x) }
    let (q0, _) = run(touched.merging(["mp.x": 30, "mp.y": 0]) { $1 }, seconds: 0.6, input: sweep)
    let (q1, _) = run(touched.merging(["mp.x": 30, "mp.y": 100]) { $1 }, seconds: 0.6, input: sweep)
    line(rms(q1, from: 12_000, to: 28_000) > rms(q0, from: 12_000, to: 28_000) * 1.5, "Y: RESONANCE rings at the cutoff")
    // Let go: back to the dry sound after RELEASE.
    let (rel, _) = run(["mp.x": 8, "mp.release": 100], seconds: 1, input: two) { at, v in v[P.touch] = at < 24_000 ? 1 : 0 }
    let back = (Int(24_000 + 0.1 * 48_000 + 512)..<48_000).allSatisfy { rel[$0] == two($0).0 }
    line(back, "let go: back to the input bit for bit once RELEASE (100 ms) has passed")
    let (held, _) = run(["mp.x": 8, "mp.hold": 1], seconds: 0.6, input: two)
    line(db(0.2) - db(level(held, 5000, from: 12_000)) > 30, "HOLD keeps it playing without a touch")
}
// ECHO.
do {
    let click: (Int) -> (Float, Float) = { i in i == 100 ? (1, 1) : (0, 0) }
    let set: [String: Double] = ["mp.mode": mode(.echo), "mp.x": 55, "mp.y": 50, "mp.echo": 100]
    let (e, _) = run(set, seconds: 2, input: click) { at, v in v[P.touch] = at < 4800 ? 1 : 0 }
    let first = (2000..<40_000).max { abs(e[$0]) < abs(e[$1]) } ?? 0
    let want = 100 + Int(P.pick(P.echoBeats, 0.55) * 24_000)
    line(abs(first - want) < 64, "ECHO X 55: first repeat at frame \(first) (a 3/16 note: \(want))")
    let tail = (20_000..<48_000).map { abs(e[$0]) }.max() ?? 0
    // A one-sample click loses about three quarters a pass (FEEDBACK 50 % and the 5.5 kHz tone).
    line(tail > 0.01, String(format: "the tail rings on after the finger lifts (0.1 s): repeats up to %.3f from 0.4 s to 1 s", tail))
    let (lowFb, _) = run(set.merging(["mp.y": 5]) { $1 }, seconds: 2, input: click) { at, v in v[P.touch] = at < 4800 ? 1 : 0 }
    line(rms(e, from: 40_000, to: 96_000) > rms(lowFb, from: 40_000, to: 96_000) * 3, "Y: FEEDBACK makes more repeats")
    let loud: (Int) -> (Float, Float) = { i in let x = Float(sin(Double(i) * 12.9898)); return (x, -x) }
    let (wild, _) = run(set.merging(["mp.y": 100, "mp.touch": 1]) { $1 }, seconds: 12, input: loud)
    line(wild.allSatisfy { $0.isFinite && abs($0) < 4 }, "full FEEDBACK on loud noise for 12 s stays bounded")
    let (free, _) = run(set.merging(["mp.sync": 0]) { $1 }, seconds: 2, input: click) { at, v in v[P.touch] = at < 4800 ? 1 : 0 }
    let f1 = (2000..<70_000).max { abs(free[$0]) < abs(free[$1]) } ?? 0
    let wantFree = 100 + Int((0.03 + 1.2 * pow(0.45, 2)) * 48_000)
    line(abs(f1 - wantFree) < 64, "SYNC off: ECHO time free in milliseconds (repeat at \(f1), \(wantFree))")
    for rate in [44_100.0, 96_000, 192_000] {
        let c: (Int) -> (Float, Float) = { i in i == 100 ? (1, 1) : (0, 0) }
        let (x, _) = run(set, seconds: 1, rate: rate, input: c) { at, v in v[P.touch] = Double(at) < 0.1 * rate ? 1 : 0 }
        let p = (Int(0.05 * rate)..<x.count).max { abs(x[$0]) < abs(x[$1]) } ?? 0
        let w = 100 + Int(P.pick(P.echoBeats, 0.55) * 0.5 * rate)
        line(abs(p - w) < Int(rate / 700), "\(Int(rate)) Hz: first repeat at frame \(p) (\(w))")
    }
}
// REPEAT.
do {
    let set: [String: Double] = ["mp.mode": mode(.repeatLoop), "mp.x": 40, "mp.y": 50, "mp.touch": 1]
    let (rp, _) = run(set, seconds: 1, input: ramp)
    let len = Int(P.pick(P.repeatBeats, 0.4) * 24_000)
    var worst: Float = 0
    for i in 10_000..<(10_000 + 6000) { worst = max(worst, abs(rp[i] - rp[i + len])) }
    line(worst < 1e-3, String(format: "REPEAT X 40 loops a 1/3-beat slice (%d frames; passes differ by %.5f)", len, worst))
    let (up, _) = run(set.merging(["mp.y": 100]) { $1 }, seconds: 1, input: ramp)
    var worst2: Float = 0
    for i in 10_000..<(10_000 + 3000) { worst2 = max(worst2, abs(up[i] - up[i + len / 2])) }
    line(worst2 < 1e-3, String(format: "Y top: the slice plays an octave up (repeats every %d frames; %.5f)", len / 2, worst2))
}
// STUTTER.
do {
    let (st, _) = run(["mp.mode": mode(.stutter), "mp.x": 45, "mp.y": 50, "mp.touch": 1], seconds: 1, input: { _ in (0.5, 0.5) })
    let gate = Int(P.pick(P.gateBeats, 0.45) * 24_000)
    let width = 0.1 + 0.8 * 0.5
    var openRight = true
    for k in 2..<10 {
        let s = k * gate
        if st[s + gate / 4] < 0.45 || abs(st[s + Int(Double(gate) * (width + 0.15))]) > 0.02 { openRight = false }
    }
    line(openRight, "STUTTER X 45: open the first half of every 1/6 beat (\(gate) frames) on the song's grid, shut after")
}
// TAPE STOP.
do {
    let (ts, _) = run(["mp.mode": mode(.tapeStop), "mp.x": 50, "mp.touch": 1], seconds: 1, input: sine(1000))
    func crossings(_ a: Int, _ b: Int) -> Int { (a..<b).filter { ts[$0] < 0 && ts[$0 + 1] >= 0 }.count }
    let early = crossings(1000, 5800), late = crossings(14_000, 18_800)
    line(early > 80 && late < early / 2, "TAPE STOP slows: \(early) cycles in the first 0.1 s, \(late) after 0.3 s")
    line(rms(ts, from: 26_000, to: 40_000) < 0.01, "and stops within its beat (X 50)")
}
// DUB, BREAKDOWN, CUSTOM.
do {
    let click: (Int) -> (Float, Float) = { i in i == 100 ? (1, 1) : (0, 0) }
    let (dub, _) = run(["mp.mode": mode(.dub), "mp.x": 50, "mp.y": 50, "mp.touch": 1], seconds: 1, input: click)
    line(rms(dub, from: 8000, to: 48_000) > 1e-4, "DUB throws into the ECHO with the filter on X")
    let (c, _) = run(["mp.mode": mode(.custom), "mp.xtarget": Double(P.Target.gateRate.rawValue), "mp.ytarget": 0, "mp.x": 45, "mp.touch": 1],
                     seconds: 0.5, input: { _ in (0.5, 0.5) })
    let quiet = c.filter { abs($0) < 0.02 }.count
    line(quiet > c.count / 4, "CUSTOM with X on GATE RATE stutters (\(quiet) of \(c.count) frames shut)")
    let (bd, _) = run(["mp.mode": mode(.breakdown), "mp.x": 40, "mp.y": 10, "mp.touch": 1], seconds: 1, input: sine(2000))
    line(rms(bd, from: 20_000, to: 40_000) < 0.3 / 2.0.squareRoot() * 0.1, "BREAKDOWN loops with the filter closing on Y")
}
// GESTURE.
do {
    let dsp = MotionPadDSP()
    dsp.prepare(sampleRate: 48_000, maximumFrames: 256)
    // Record 1 bar (2 s at 120): X rises 0 → 100, touched only in the second half.
    _ = run(["mp.gesture": 1, "mp.gestureLen": 0], seconds: 2.1, dsp: dsp, input: sine(220)) { at, v in
        v[P.x] = min(100, Double(at) / 96_000 * 100)
        v[P.touch] = at >= 48_000 ? 1 : 0
    }
    let saved = dsp.recordedGesture()
    line(saved?.count == 3 * P.gesturePoints, "RECORD keeps a whole loop of X, Y and touch (\(saved?.count ?? 0) points)")
    let fresh = MotionPadDSP()
    fresh.prepare(sampleRate: 48_000, maximumFrames: 256)
    fresh.take(MotionPadGesture(saved))
    var xs: [Float] = [], ts: [Float] = []
    let meter = UnsafeMutablePointer<Float>.allocate(capacity: 64)
    defer { meter.deallocate() }
    _ = run(["mp.gesture": 2, "mp.gestureLen": 0, "mp.x": 50, "mp.mode": mode(.filter)], seconds: 2, dsp: fresh, input: sine(220)) { at, _ in
        if at > 0 && at % 24_000 < 256 { fresh.meter(meter); xs.append(meter[P.Meter.x]); ts.append(meter[P.Meter.touch]) }
    }
    let rising = xs.count >= 3 && zip(xs, xs.dropFirst()).allSatisfy { $0.1 > $0.0 }
    line(rising && ts.first == 0 && ts.last == 1, "PLAY plays the X and the touch back in time: X \(xs.map { String(format: "%.2f", $0) }), touch \(ts)")
    line(MotionPadGesture([1, 2, 3]).points == nil, "a damaged saved gesture is ignored")
}
// Extremes and CPU.
do {
    var ok = true
    for p in P.params.indices {
        for end in [P.params[p].spec.minimum, P.params[p].spec.maximum] {
            var set = ["mp.touch": 1.0, "mp.mode": mode(.dub)]
            set[P.params[p].spec.id.rawValue] = end
            let (x, y) = run(set, seconds: 0.5, input: sine(220, 0.9))
            // OUTPUT +12 dB is four times the level by design: the bound grows with it.
            let bound: Float = P.params[p].spec.id.rawValue == "mp.output" && end > 0 ? 16 : 4
            if !(x + y).allSatisfy({ $0.isFinite && abs($0) < bound }) {
                ok = false
                print("        out of bounds: \(P.params[p].spec.id.rawValue) = \(end), peak \((x + y).map { abs($0) }.max() ?? 0)")
            }
        }
    }
    line(ok, "every setting at both ends stays finite and under 4 (16 at OUTPUT +12 dB)")
    var worst = 0.0, name = ""
    for m in 0..<P.modes.count {
        let set: [String: Double] = ["mp.mode": Double(m), "mp.touch": 1, "mp.x": 30, "mp.y": 70, "mp.xtarget": 5, "mp.ytarget": 3]
        _ = run(set, seconds: 1, input: sine(220))
        let t0 = DispatchTime.now().uptimeNanoseconds
        _ = run(set, seconds: 10, input: sine(220))
        let pct = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e9 / 10 * 100
        if pct > worst { worst = pct; name = P.modes[m] }
    }
    line(worst < 2, String(format: "CPU, busiest mode (%@) held: %.2f %% of one core (< 2)", name, worst))
}
print(failures == 0 ? "MOTION PAD: all lines pass" : "MOTION PAD: \(failures) line(s) fail")
exit(failures == 0 ? 0 : 1)
