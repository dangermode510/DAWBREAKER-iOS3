// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MIC CHECK audit: every line prints what it measured and the limit; any miss fails the check.
// `--art` prints each model's picture name (check.sh looks for the files).

if CommandLine.arguments.contains("--art") {
    for m in MicCheck.models { print(m.art) }
    exit(0)
}

var failures = 0
func line(_ ok: Bool, _ text: String) {
    print((ok ? "  ok    " : "  FAIL  ") + text)
    if !ok { failures += 1 }
}
setvbuf(stdout, nil, _IOLBF, 0)
typealias P = MicCheck
let rate = 48_000.0
func f1(_ x: Double) -> String { String(format: "%.1f", x) }
func f2(_ x: Double) -> String { String(format: "%.2f", x) }

func run(_ set: [String: Double], _ x: [Float], dsp given: MicCheckDSP? = nil, block: Int = 256,
         during: ((Int, inout [Double]) -> Void)? = nil) -> [Float] {
    let dsp = given ?? MicCheckDSP()
    if given == nil { dsp.prepare(sampleRate: rate, maximumFrames: block) }
    var values = P.ix.defaults
    for (k, v) in set { values[P.ix[k]] = v }
    var out = [Float](repeating: 0, count: x.count)
    let l = UnsafeMutablePointer<Float>.allocate(capacity: block), r = UnsafeMutablePointer<Float>.allocate(capacity: block)
    defer { l.deallocate(); r.deallocate() }
    var at = 0
    while at < x.count {
        let n = min(block, x.count - at)
        during?(at, &values)
        for i in 0..<n { l[i] = x[at + i]; r[i] = x[at + i] }
        values.withUnsafeBufferPointer { dsp.process(StereoBlock(left: l, right: r, frames: n), KitValues(base: $0.baseAddress!)) }
        for i in 0..<n { out[at + i] = l[i] }
        at += n
    }
    return out
}
func sine(_ hz: Double, _ seconds: Double, _ amp: Float = 0.1) -> [Float] {
    (0..<Int(seconds * rate)).map { amp * Float(sin(2 * Double.pi * hz * Double($0) / rate)) }
}
/// Amplitude of `hz` in `x[from...]` (one-bin DFT over whole cycles).
func amplitude(_ x: [Float], _ hz: Double, from: Int) -> Double {
    let cycles = floor(Double(x.count - from) * hz / rate)
    let n = max(1, Int(cycles * rate / hz))
    var re = 0.0, im = 0.0
    for i in 0..<n {
        let w = 2 * Double.pi * hz * Double(i) / rate
        re += Double(x[from + i]) * cos(w); im += Double(x[from + i]) * sin(w)
    }
    return 2 * sqrt(re * re + im * im) / Double(n)
}
func db(_ a: Double) -> Double { 20 * log10(max(a, 1e-12)) }

// MARK: The table

let models = P.models
let large = models.filter(\.large).count, small = models.count - large
line(models.count == 74 && large == 38 && small == 36, "74 models: \(large) large-diaphragm, \(small) small (38 / 36)")
let expected: [String: Int] = ["TUBE CLASSICS": 13, "BROADCAST HOUSE": 12, "STUDIO ROW": 5, "FET STANDARDS": 3, "CITY ROOM": 5,
                               "INSTRUMENT CLASSICS": 19, "BROADCAST INSTRUMENTS": 8, "DRUM PACK": 9]
var counts: [String: Int] = [:]
for m in models { counts[m.collection, default: 0] += 1 }
line(counts == expected, "collections hold 13 / 12 / 5 / 3 / 5 large and 19 / 8 / 9 small models")
line(Set(models.map(\.name)).count == models.count && Set(models.map(\.art)).count == models.count, "every name and picture is its own")
line(models.allSatisfy { m in P.largeCollections.contains(m.collection) == m.large }, "large models sit in large collections, small in small")
line(models.allSatisfy { !$0.sound.isEmpty && $0.sound.count <= 110 }, "every model describes its sound (at most 110 characters)")
line(P.params[P.mic].spec.maximum == Double(models.count - 1), "MIC offers every model")

// MARK: The face's plan = the audio thread's plan

let table = MicTable()
var planMismatch = 0
var rng: UInt64 = 0x51C
func rnd(_ n: Int) -> Int { rng = rng &* 6364136223846793005 &+ 1442695040888963407; return Int((rng >> 33) % UInt64(n)) }
for t in 0..<2_000 {
    let s = P.Setting(mic: t % models.count, source: rnd(3), pattern: rnd(4), lowCut: rnd(3),
                      distanceCM: [2, 3, 5, 15, 30, 60][rnd(6)], axisDegrees: Double(rnd(91)))
    var a: [MicStage] = [], b: [MicStage] = []
    P.plan(s, model: P.model(s.mic)) { a.append($0) }
    table.plan(s) { b.append($0) }
    if a != b || a.count > P.planSlots { planMismatch += 1 }
}
line(planMismatch == 0, "the face's curve and the sound use the same filters (2,000 settings, \(planMismatch) differ, all within \(P.planSlots) slots)")

// MARK: Every model sounds as its curve says

let probes: [Double] = [40, 80, 150, 300, 600, 1_200, 2_500, 4_000, 6_000, 8_000, 11_000, 15_000]
var worstErr = 0.0, worstName = ""
let probeSignals = probes.map { sine($0, 0.25) }
let skip = Int(0.12 * rate)
for (i, m) in models.enumerated() {
    let want = P.response(P.Setting(mic: i), frequencies: probes)
    for (k, hz) in probes.enumerated() {
        let y = run(["miccheck.mic": Double(i), "miccheck.drive": 0], probeSignals[k])
        let got = db(amplitude(y, hz, from: skip) / 0.1)
        let err = abs(got - want[k])
        if err > worstErr { worstErr = err; worstName = "\(m.name) at \(Int(hz)) Hz" }
    }
}
line(worstErr < 0.1, "every model's measured response = its drawn curve (worst \(f2(worstErr)) dB, \(worstName); limit 0.1)")

// Every model differs from every other.
let grid = (0..<48).map { 30 * pow(16_000.0 / 30, Double($0) / 47) }
let curves = models.indices.map { P.response(P.Setting(mic: $0), frequencies: grid) }
var closest = Double.infinity, pair = ""
for a in 0..<curves.count { for b in (a + 1)..<curves.count where models[a].body == models[b].body && models[a].pattern == models[b].pattern && models[a].multi == models[b].multi {
    var sum = 0.0
    for k in grid.indices { let e = curves[a][k] - curves[b][k]; sum += e * e }
    let d = sqrt(sum / Double(grid.count))
    if d < closest { closest = d; pair = "\(models[a].name) / \(models[b].name)" }
} }
// Two units of one design differ by a few tenths of a dB, as the real ones do; no two are the same.
line(closest > 0.3, "no two models with the same body and pattern sound alike (closest pair \(pair): \(f2(closest)) dB rms apart; limit 0.3)")
let span = curves.map { c in (c.max() ?? 0) - (c.min() ?? 0) }
line(span.allSatisfy { $0 > 0.8 && $0 < 45 }, "every curve has a shape, the flattest included (\(f1(span.min() ?? 0))–\(f1(span.max() ?? 0)) dB from top to bottom)")

// MARK: Proximity, pattern, axis, low cut, source

func at(_ hz: Double, _ set: [String: Double]) -> Double {
    var s = set; s["miccheck.drive"] = 0
    return db(amplitude(run(s, sine(hz, 0.4)), hz, from: Int(0.2 * rate)) / 0.1)
}
let idx = { (n: String) -> Double in Double(models.firstIndex { $0.name == n }!) }
let card = idx("RADIO DYNAMIC"), omni = idx("NEWSROOM"), fig8 = idx("TWIN RIBBON"), multi = idx("FET STANDARD")
let cardNear = at(100, ["miccheck.mic": card, "miccheck.distance": 2]) - at(100, ["miccheck.mic": card])
let fig8Near = at(100, ["miccheck.mic": fig8, "miccheck.distance": 2]) - at(100, ["miccheck.mic": fig8])
let omniNear = at(100, ["miccheck.mic": omni, "miccheck.distance": 2]) - at(100, ["miccheck.mic": omni])
let cardFar = at(100, ["miccheck.mic": card, "miccheck.distance": 60]) - at(100, ["miccheck.mic": card])
let cardTop = at(4_000, ["miccheck.mic": card, "miccheck.distance": 2]) - at(4_000, ["miccheck.mic": card])
line(cardNear > 8 && fig8Near > cardNear && abs(omniNear) < 0.05,
     "proximity at 2 cm, 100 Hz: cardioid +\(f1(cardNear)) dB, figure 8 +\(f1(fig8Near)), omni \(f2(omniNear)) (>8, more, none)")
line(cardFar < -2 && cardFar > -8.5 && abs(cardTop) < 1, "far away (60 cm) the cardioid's bass falls \(f1(cardFar)) dB; 4 kHz moves \(f2(cardTop)) dB up close")
let multiOmni = at(100, ["miccheck.mic": multi, "miccheck.distance": 2, "miccheck.pattern": 2]) - at(100, ["miccheck.mic": multi, "miccheck.pattern": 2])
let multiFig8 = at(100, ["miccheck.mic": multi, "miccheck.distance": 2, "miccheck.pattern": 3]) - at(100, ["miccheck.mic": multi, "miccheck.pattern": 3])
let fixedA = run(["miccheck.mic": card, "miccheck.pattern": 2], sine(300, 0.2)), fixedB = run(["miccheck.mic": card], sine(300, 0.2))
line(abs(multiOmni) < 0.05 && multiFig8 > 10 && fixedA == fixedB,
     "PATTERN on a multi-pattern model: OMNI \(f2(multiOmni)) dB proximity, FIGURE 8 +\(f1(multiFig8)); fixed models ignore it")
let lg = idx("BIG BOTTLE"), sm = idx("TRUE PENCIL")
let lgAxis = at(10_000, ["miccheck.mic": lg, "miccheck.axis": 90]) - at(10_000, ["miccheck.mic": lg])
let smAxis = at(10_000, ["miccheck.mic": sm, "miccheck.axis": 90]) - at(10_000, ["miccheck.mic": sm])
let lgLow = at(200, ["miccheck.mic": lg, "miccheck.axis": 90]) - at(200, ["miccheck.mic": lg])
line(lgAxis < -6 && smAxis < -2 && lgAxis < smAxis - 3 && abs(lgLow) < 0.3,
     "90° off axis at 10 kHz: large \(f1(lgAxis)) dB, small \(f1(smAxis)) dB; 200 Hz \(f2(lgLow)) dB")
let cut50 = at(50, ["miccheck.lowcut": 2]) - at(50, [:]), cut1k = at(1_000, ["miccheck.lowcut": 2]) - at(1_000, [:])
line(cut50 < -8 && abs(cut1k) < 0.2, "LOW CUT 150 Hz: 50 Hz \(f1(cut50)) dB, 1 kHz \(f2(cut1k)) dB")
let src5k = at(5_000, ["miccheck.source": 1]) - at(5_000, [:]), srcLow = at(100, ["miccheck.source": 2]) - at(100, [:])
line(src5k < -3 && srcLow > 3, "SOURCE: STAGE DYNAMIC takes \(f1(src5k)) dB off 5 kHz, BUILT-IN MIC gives 100 Hz +\(f1(srcLow)) dB")

// MARK: Drive

func harmonics(_ set: [String: Double], amp: Float, hz: Double = 500) -> (h1: Double, h2: Double, h3: Double) {
    let y = run(set, sine(hz, 0.5, amp))
    let from = Int(0.2 * rate)
    return (amplitude(y, hz, from: from), amplitude(y, 2 * hz, from: from), amplitude(y, 3 * hz, from: from))
}
let tube = idx("BIG BOTTLE"), clean0 = idx("TRUE PENCIL")
let off = harmonics(["miccheck.mic": tube, "miccheck.drive": 0], amp: 0.5)
line(db(off.h2 / off.h1) < -100 && db(off.h3 / off.h1) < -100, "DRIVE 0 is clean (2nd \(f1(db(off.h2 / off.h1))) dB, 3rd \(f1(db(off.h3 / off.h1))) dB)")
let tubeHot = harmonics(["miccheck.mic": tube, "miccheck.drive": 100], amp: 0.5)
let cleanHot = harmonics(["miccheck.mic": clean0, "miccheck.drive": 100], amp: 0.5)
let tube2 = db(tubeHot.h2 / tubeHot.h1), clean2 = db(cleanHot.h2 / cleanHot.h1)
line(tube2 > -40 && tube2 > clean2 + 6, "DRIVE 100 on a −6 dBFS tone: tube 2nd harmonic \(f1(tube2)) dB, transformerless \(f1(clean2)) dB (tube richer)")
let quietOn = harmonics(["miccheck.mic": tube, "miccheck.drive": 100], amp: 0.01).h1
let quietOff = harmonics(["miccheck.mic": tube, "miccheck.drive": 0], amp: 0.01).h1
line(abs(db(quietOn / quietOff)) < 0.5, "a quiet passage (−40 dBFS) keeps its level at DRIVE 100 (\(f2(db(quietOn / quietOff))) dB)")
let tubeDefault = harmonics(["miccheck.mic": tube], amp: 0.125)
line(db(tubeDefault.h2 / tubeDefault.h1) < -30, "at the default DRIVE a −18 dBFS vocal level is only lightly coloured (2nd \(f1(db(tubeDefault.h2 / tubeDefault.h1))) dB)")
// Aliasing: a 4.1 kHz tone at −6 dBFS driven hard; its 7th and 9th harmonics (28.7, 36.9 kHz) are
// above the top and would fold back to 19.3 and 11.1 kHz.
func aliasDB(_ name: String, drive: Double, amp: Float) -> Double {
    let y = run(["miccheck.mic": idx(name), "miccheck.drive": drive], sine(4_100, 0.5, amp))
    let from = Int(0.2 * rate), fund = amplitude(y, 4_100, from: from)
    return db(max(amplitude(y, 48_000 - 7 * 4_100, from: from), amplitude(y, 48_000 - 9 * 4_100, from: from)) / max(fund, 1e-9))
}
for (name, drive, amp, limit) in [("BIG BOTTLE", 30.0, Float(0.25), -70.0), ("BIG BOTTLE", 100, 0.5, -50), ("CRYSTAL", 100, 0.5, -50)] {
    let a = aliasDB(name, drive: drive, amp: amp)
    line(a < limit, "aliasing: \(name) at DRIVE \(Int(drive)), \(f1(db(Double(amp)))) dBFS, 4.1 kHz: folded harmonics \(f1(a)) dB (limit \(Int(limit)))")
}

// MARK: Mix, silence, ends, switches

let lat = MicCheckDSP().latencySamples
var impulse = [Float](repeating: 0, count: 4_800); impulse[100] = 1
let flatOut = run(["miccheck.mic": idx("TRUE PENCIL"), "miccheck.drive": 0], impulse)
let peakAt = flatOut.indices.max { abs(flatOut[$0]) < abs(flatOut[$1]) }!
line(lat == Oversampler2x.latency && peakAt - 100 == lat, "latency \(lat) samples reported = the delay measured (\(peakAt - 100)), the 2x drive's filters")
let src = sine(700, 0.2, 0.3)
let mixed = run(["miccheck.mix": 0, "miccheck.mic": 30, "miccheck.drive": 100], src)
line(Array(mixed[lat...]) == Array(src[..<(src.count - lat)]) && mixed[..<lat].allSatisfy { $0 == 0 },
     "MIX 0 is the input, sample for sample, held back by the latency")
let silent = run(["miccheck.drive": 100, "miccheck.distance": 1, "miccheck.source": 2], [Float](repeating: 0, count: 48_000))
line(silent.allSatisfy { $0 == 0 }, "silence in, silence out")
var bad = 0
let noise: [Float] = (0..<4_800).map { _ in Float(rnd(2_000)) / 1_000 - 1 }
for m in [0, 37, 62, 73] { for s in 0..<3 { for p in 0..<4 { for d in [2.0, 60] { for a in [0.0, 90] { for c in 0..<3 { for dr in [0.0, 100] {
    let y = run(["miccheck.mic": Double(m), "miccheck.source": Double(s), "miccheck.pattern": Double(p), "miccheck.distance": d,
                 "miccheck.axis": a, "miccheck.lowcut": Double(c), "miccheck.drive": dr, "miccheck.output": 18], noise)
    if !y.allSatisfy({ $0.isFinite && abs($0) < 100 }) { bad += 1 }
} } } } } } }
line(bad == 0, "every setting at its ends stays finite (\(bad) of 1,152 runs went wrong)")
// Switching the model on every block while a tone plays: no step bigger than the largest step
// any one model makes on that tone held steady (a click would stand out above every one).
let tone = sine(220, 1.0, 0.3)
func largestStep(_ y: [Float], from: Int) -> Float {
    var j: Float = 0
    for i in max(1, from)..<y.count { j = max(j, abs(y[i] - y[i - 1])) }
    return j
}
var steady: Float = 0
for m in models.indices { steady = max(steady, largestStep(run(["miccheck.mic": Double(m), "miccheck.drive": 30], tone), from: 24_000)) }
let switched = run(["miccheck.drive": 30], tone) { at, v in v[P.mic] = Double((at / 256) % models.count) }
let jump = largestStep(switched, from: 4_800)
line(jump <= steady * 1.05, "switching mics every block never clicks (largest step \(String(format: "%.4f", jump)); the loudest model's own on the steady tone \(String(format: "%.4f", steady)))")

// MARK: CPU

do {
    let dsp = MicCheckDSP()
    let block = 256
    dsp.prepare(sampleRate: rate, maximumFrames: block)
    var values = P.ix.defaults
    // The longest chain: a six-filter curve, SOURCE, proximity, off axis, LOW CUT and DRIVE.
    values[P.ix["miccheck.mic"]] = idx("WORKHORSE VINTAGE")
    values[P.ix["miccheck.source"]] = 1; values[P.ix["miccheck.distance"]] = 3
    values[P.ix["miccheck.axis"]] = 40; values[P.ix["miccheck.lowcut"]] = 1; values[P.ix["miccheck.drive"]] = 60
    let l = UnsafeMutablePointer<Float>.allocate(capacity: block), r = UnsafeMutablePointer<Float>.allocate(capacity: block)
    for i in 0..<block { l[i] = Float(sin(Double(i) * 0.05)) * 0.3; r[i] = l[i] }
    let blocks = Int(20 * rate) / block
    var best = Double.infinity
    for _ in 0..<3 {
        let t0 = Date()
        for _ in 0..<blocks {
            values.withUnsafeBufferPointer { dsp.process(StereoBlock(left: l, right: r, frames: block), KitValues(base: $0.baseAddress!)) }
            for i in 0..<block { l[i] = l[i] * 0.5 + Float(sin(Double(i) * 0.05)) * 0.15; r[i] = l[i] }
        }
        best = min(best, Date().timeIntervalSince(t0) / 20 * 100)
    }
    line(best < 2, "CPU: the longest chain with DRIVE \(f2(best)) % of one core (48 kHz, 256-frame blocks; limit 2 %)")
}

print(failures == 0 ? "MIC CHECK: all good" : "MIC CHECK: \(failures) failed")
exit(failures == 0 ? 0 : 1)
