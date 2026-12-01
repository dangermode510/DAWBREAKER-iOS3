// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// FRACTURE audit: every line prints what it measured and the limit; any miss fails the check.

var failures = 0
func line(_ ok: Bool, _ text: String) {
    print((ok ? "  ok    " : "  FAIL  ") + text)
    if !ok { failures += 1 }
}
setvbuf(stdout, nil, _IOLBF, 0)
AudioRandom.fixedSeed = 0xF2AC
typealias F = Fracture
typealias M = Fracture.Move
func db(_ x: Double) -> Double { 20 * log10(max(x, 1e-12)) }

/// Level of `hz` in `x[from..<from+n]` (Goertzel, Hann window).
func level(_ x: [Float], _ hz: Double, from: Int, n: Int, rate: Double = 48_000) -> Double {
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

/// A pattern with `list` = (step, move, chance %, ratchet), the rest empty.
func pattern(_ list: [(Int, M, Double, Int)]) -> [F.Step] {
    var s = [F.Step](repeating: F.Step(), count: F.maxSteps)
    for (i, m, c, r) in list { s[i] = F.Step(move: m.rawValue, chance: c, ratchet: r) }
    return s
}
let empty = [F.Step](repeating: F.Step(), count: F.maxSteps)

let clock = HostClockBox()
/// Runs FRACTURE over `input` for `seconds` with pattern A = `steps` (B–D empty unless `all`),
/// at 120 BPM, playing from beat 0 unless `playing` is false.
func run(_ set: [String: Double], _ steps: [F.Step], all: [[F.Step]]? = nil, seconds: Double, rate: Double = 48_000,
         block: Int = 256, playing: Bool = true, tempo: Double = 120, input: (Int) -> (Float, Float)) -> ([Float], [Float]) {
    let dsp = FractureDSP()
    dsp.prepare(sampleRate: rate, maximumFrames: block)
    dsp.take(FractureProgram(all ?? [steps, empty, empty, empty]))
    clock.tempo = tempo; clock.playing = playing; clock.beat = 0
    ModuleClock.host = clock
    defer { ModuleClock.host = nil }
    var values = F.ix.defaults
    for (k, v) in set { values[F.ix[k]] = v }
    let total = Int(seconds * rate)
    var outL = [Float](repeating: 0, count: total), outR = outL
    let l = UnsafeMutablePointer<Float>.allocate(capacity: block), r = UnsafeMutablePointer<Float>.allocate(capacity: block)
    defer { l.deallocate(); r.deallocate() }
    var at = 0
    while at < total {
        let n = min(block, total - at)
        if playing { clock.beat = Double(at) / rate * tempo / 60 }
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
/// A slow rising ramp, so the order the past is read in shows in the output.
let ramp: (Int) -> (Float, Float) = { i in let x = Float(i % 96_000) / 96_000 * 0.8 - 0.4; return (x, x) }
/// Frames that differ from the input.
func changed(_ out: [Float], _ input: (Int) -> (Float, Float)) -> [Int] {
    out.indices.filter { out[$0] != input($0).0 }
}
let step16 = 6000   // one 1/16 at 120 BPM, 48 kHz

print("FRACTURE")
// Latency and MIX 0.
do {
    line(FractureDSP().latencySamples == 0, "no latency: every move reads the past")
    let noise: (Int) -> (Float, Float) = { i in let x = Float(sin(Double(i) * 12.9898) * 0.4); return (x, -x * 0.5) }
    let busy = pattern((0..<16).map { ($0, M(rawValue: 1 + $0 % 8)!, 100, 1 + $0 % 4) })
    let (l, r) = run(["fr.mix": 0, "fr.variation": 100], busy, seconds: 1, input: noise)
    var same = true
    for i in 0..<l.count where l[i] != noise(i).0 || r[i] != noise(i).1 { same = false; break }
    line(same, "MIX 0 is the input bit for bit")
    let (e, _) = run([:], empty, seconds: 1, input: noise)
    line(changed(e, noise).isEmpty, "an empty pattern is the input bit for bit")
}
// Steps on the grid.
do {
    let (l, _) = run([:], pattern([(4, .reverse, 100, 1)]), seconds: 1.9, input: ramp)
    let c = changed(l, ramp)
    let first = c.first ?? -1, last = c.last ?? -1
    line(first >= 4 * step16 && first < 4 * step16 + 4 && last < 5 * step16 && last > 5 * step16 - 300,
         "step 5 at 1/16, 120 BPM changes the sound only from frame \(first) to \(last) (its step: \(4 * step16)–\(5 * step16))")
    for (g, name) in F.grids.enumerated() {
        let frames = Int((F.gridBeats[g] * 0.5 * 48_000).rounded())
        let (x, _) = run(["fr.grid": Double(g)], pattern([(2, .reverse, 100, 1)]), seconds: 2.2, input: ramp)
        let s = changed(x, ramp).first ?? -1
        line(abs(s - 2 * frames) <= 2, "GRID \(name): step 3 starts at frame \(s) (\(2 * frames))")
    }
    for rate in [44_100.0, 88_200, 96_000, 192_000] {
        let (x, _) = run([:], pattern([(4, .reverse, 100, 1)]), seconds: 1, rate: rate, input: ramp)
        let s = changed(x, ramp).first ?? -1
        let want = Int(rate * 0.5)
        line(abs(s - want) <= 2, "\(Int(rate)) Hz: step 5 starts at frame \(s) (\(want))")
    }
    let (sl, _) = run(["fr.steps": 4], pattern([(1, .reverse, 100, 1)]), seconds: 1.9, input: ramp)
    let starts = changed(sl, ramp).enumerated().filter { $0.offset == 0 || true }.map { $0.element }
    var fires: [Int] = []
    for f in starts where fires.last.map({ f - $0 > step16 }) ?? true { fires.append(f) }
    line(fires.count == 4 && abs(fires[1] - fires[0] - 4 * step16) <= 2,
         "STEPS 4 loops the first four: step 2 plays at \(fires.map { $0 / step16 }) sixteenths")
}
// The moves.
do {
    let at = 4 * step16
    // REVERSE: the ramp reads backwards.
    let (rv, _) = run([:], pattern([(4, .reverse, 100, 1)]), seconds: 0.7, input: ramp)
    var down = 0
    for i in (at + 500)..<(at + step16 - 500) where rv[i + 1] < rv[i] { down += 1 }
    line(down == step16 - 1000, "REVERSE plays the time before the step backwards (\(down) of \(step16 - 1000) frames fall)")
    // REPEAT 1/32 over a 1/16 step: the slice plays twice.
    let (rp, _) = run(["fr.repeat": 3], pattern([(4, .repeatSlice, 100, 1)]), seconds: 0.7, input: ramp)
    var worst: Float = 0
    for i in (at + 300)..<(at + 2700) { worst = max(worst, abs(rp[i] - rp[i + 3000])) }
    line(worst < 1e-4, String(format: "REPEAT 1/32 loops the slice before the step (two passes differ by %.6f)", worst))
    // STUTTER: gated, with silent gaps.
    let (st, _) = run([:], pattern([(4, .stutter, 100, 1)]), seconds: 0.7, input: { _ in (0.5, 0.5) })
    let quiet = (at..<(at + step16)).filter { abs(st[$0]) < 0.01 }.count
    line(quiet > step16 / 4, "STUTTER gates the repeats: \(quiet) of \(step16) frames silent (> \(step16 / 4))")
    // SCRATCH: back and forth.
    let (sc, _) = run([:], pattern([(4, .scratch, 100, 1)]), seconds: 0.7, input: ramp)
    var turns = 0, lastSign = 0
    for i in stride(from: at + 200, to: at + step16 - 200, by: 40) {
        let d = sc[i + 40] - sc[i]
        let s = d > 1e-5 ? 1 : (d < -1e-5 ? -1 : 0)
        if s != 0 && lastSign != 0 && s != lastSign { turns += 1 }
        if s != 0 { lastSign = s }
    }
    line(turns >= 3, "SCRATCH moves back and forth over the past: \(turns) turns in a step (≥ 3)")
    // TAPE STOP: slows down (fewer crossings late in the step).
    let (ts, _) = run(["fr.grid": 0], pattern([(2, .tapeStop, 100, 1)]), seconds: 0.9, input: sine(1000))
    func crossings(_ x: [Float], _ a: Int, _ b: Int) -> Int { (a..<b).filter { x[$0] < 0 && x[$0 + 1] >= 0 }.count }
    let s0 = 2 * 12_000
    let early = crossings(ts, s0 + 300, s0 + 3300), late = crossings(ts, s0 + 6000, s0 + 9000)
    line(early >= 50 && late < early * 2 / 3, "TAPE STOP slows: \(early) cycles early in the step, \(late) later (< 2/3)")
    // PITCH: an octave up and down.
    for (mv, name, target) in [(M.pitchUp, "UP", 662.0), (.pitchDown, "DOWN", 165.5)] {
        let (p, _) = run(["fr.grid": 0], pattern([(2, mv, 100, 1)]), seconds: 0.9, input: sine(331))
        // A delay-line shifter puts its sound in a band around the new pitch (sidebands at the
        // window rate), so both sides are measured as the strongest line within ±40 Hz.
        func near(_ hz: Double) -> Double { stride(from: hz - 40, through: hz + 40, by: 5).map { level(p, $0, from: s0 + 1500, n: 8192) }.max()! }
        let shifted = near(target), dry = near(331)
        line(db(shifted) - db(dry) > 15 && db(shifted) > -20, String(format: "PITCH \(name) 12: %.0f Hz %.1f dB over the dry 331 Hz (a pitch that does not fit the window), at %.1f dB (input −10.5)", target, db(shifted) - db(dry), db(shifted)))
    }
    // FILTER: the highs close down to FILTER.
    let two: (Int) -> (Float, Float) = { i in
        let x = 0.2 * Float(sin(2 * Double.pi * 200 * Double(i) / 48_000)) + 0.2 * Float(sin(2 * Double.pi * 5000 * Double(i) / 48_000))
        return (x, x)
    }
    let (fl, _) = run(["fr.grid": 0, "fr.filter": 400], pattern([(2, .filter, 100, 1)]), seconds: 0.9, input: two)
    let hi = level(fl, 5000, from: s0 + 9600, n: 2048), lo = level(fl, 200, from: s0 + 9600, n: 2048)
    let hiDry = level(fl, 5000, from: s0 - 6000, n: 2048)
    line(db(hiDry) - db(hi) > 30 && db(lo) > db(0.2) - 6,
         String(format: "FILTER closes to 400 Hz: 5 kHz down %.1f dB late in the step, 200 Hz at %.1f dB", db(hiDry) - db(hi), db(lo) - db(0.2)))
}
// CHANCE, RATCHET, VARIATION, PATTERN, free clock.
do {
    let all = pattern((0..<16).map { ($0, M.reverse, 0, 1) })
    let (z, _) = run([:], all, seconds: 2, input: ramp)
    line(changed(z, ramp).isEmpty, "CHANCE 0 never plays")
    let half = pattern((0..<16).map { ($0, M.stutter, 50, 1) })
    let (h, _) = run([:], half, seconds: 8, input: { _ in (0.5, 0.5) })
    var played = 0
    for s in 0..<64 where (s * step16..<(s + 1) * step16).contains(where: { h[$0] != 0.5 }) { played += 1 }
    line(played > 20 && played < 44, "CHANCE 50 plays \(played) of 64 steps")
    // RATCHET 2 on REVERSE: the backwards read restarts halfway.
    let (rt, _) = run([:], pattern([(4, .reverse, 100, 2)]), seconds: 0.7, input: ramp)
    let at = 4 * step16
    line(rt[at + 3000 + 400] > rt[at + 3000 - 400] + 0.01, "RATCHET 2 restarts the move halfway through the step")
    let (v0, _) = run(["fr.variation": 0], empty, seconds: 2, input: ramp)
    let (v1, _) = run(["fr.variation": 100], empty, seconds: 2, input: ramp)
    line(changed(v0, ramp).isEmpty && changed(v1, ramp).count > 48_000, "VARIATION 100 plays moves on unwritten steps (\(changed(v1, ramp).count) frames changed), 0 leaves them alone")
    let b = pattern([(6, .reverse, 100, 1)])
    let (pb, _) = run(["fr.pattern": 1], empty, all: [empty, b, empty, empty], seconds: 1, input: ramp)
    let pc = changed(pb, ramp).first ?? -1
    line(abs(pc - 6 * step16) <= 2, "PATTERN B plays its own steps (first move at step \(pc / step16 + 1))")
    let (free, _) = run([:], pattern([(4, .reverse, 100, 1)]), seconds: 1, playing: false, input: ramp)
    line(!changed(free, ramp).isEmpty, "stopped: steps run on a free clock at the tempo")
}
// Clicks and extremes.
do {
    let busy = pattern((0..<16).map { ($0, M(rawValue: 1 + $0 % 8)!, 100, 1 + $0 % 3) })
    let (l, _) = run([:], busy, seconds: 4, input: sine(110))
    var jump: Float = 0
    for i in 1..<l.count { jump = max(jump, abs(l[i] - l[i - 1])) }
    line(jump < 0.05, String(format: "no clicks over a busy pattern at SMOOTH 3 ms: largest step %.4f (< 0.05; the sine's own is 0.004)", jump))
    var bounded = true, finite = true
    for p in F.params.indices {
        for end in [F.params[p].spec.minimum, F.params[p].spec.maximum] {
            var set = ["fr.variation": 50.0]
            set[F.params[p].spec.id.rawValue] = end
            let (x, y) = run(set, busy, seconds: 0.6, input: sine(220, 0.9))
            for i in x.indices { if !x[i].isFinite || !y[i].isFinite { finite = false }; if abs(x[i]) > 4 || abs(y[i]) > 4 { bounded = false } }
        }
    }
    line(finite && bounded, "every setting at both ends stays finite and under 4")
    let (t, _) = run(["fr.output": -24], busy, seconds: 0.5, input: sine(220))
    line(rms(t, from: 0, to: 24_000) < 0.3 * 0.1, "OUTPUT −24 dB turns it down")
}
// Saved patterns.
do {
    let p = pattern([(0, .tapeStop, 35, 3), (9, .filter, 100, 4)])
    line(F.steps(F.numbers(p), pattern: 0) == p, "a pattern saves and loads exactly")
    line(F.steps([1, 2, 3], pattern: 2) == F.factory[2], "a damaged saved pattern falls back to the factory one")
    line(F.steps([Double](repeating: 999, count: 48), pattern: 0).allSatisfy { $0.move == 8 && $0.chance == 100 && $0.ratchet == 4 },
         "saved values out of range are clamped")
}
// CPU.
do {
    let worst = pattern((0..<16).map { ($0, $0 % 2 == 0 ? M.pitchUp : M.filter, 100, 4) })
    let busy = pattern((0..<16).map { ($0, M(rawValue: 1 + $0 % 8)!, 100, 1 + $0 % 4) })
    func cpu(_ p: [F.Step], _ set: [String: Double]) -> Double {
        _ = run(set, p, seconds: 1, input: sine(220))
        let t0 = DispatchTime.now().uptimeNanoseconds
        _ = run(set, p, seconds: 10, input: sine(220))
        return Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e9 / 10 * 100
    }
    let typical = cpu(F.factory[0], [:]), heavy = cpu(worst, [:]), all = cpu(busy, ["fr.variation": 100])
    line(typical < 0.5, String(format: "CPU, pattern A: %.2f %% of one core (< 0.5)", typical))
    line(heavy < 2, String(format: "CPU, pitch and filter on every step: %.2f %% of one core (< 2)", heavy))
    line(all < 2, String(format: "CPU, every move with VARIATION 100: %.2f %% of one core (< 2)", all))
}
print(failures == 0 ? "FRACTURE: all lines pass" : "FRACTURE: \(failures) line(s) fail")
exit(failures == 0 ? 0 : 1)
