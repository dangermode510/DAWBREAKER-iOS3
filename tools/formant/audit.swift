// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

var failures = 0, passes = 0
func check(_ ok: Bool, _ message: String) {
    print("\(ok ? "PASS" : "FAIL") \(message)")
    if ok { passes += 1 } else { failures += 1 }
}

// Keep all original shape, drive, link, robot, latency and sample-rate tests.
KitSelfTest.vocalFormant(check)

struct StereoSamples { var l: [Float]; var r: [Float] }
func render(_ s: StereoSamples, at rate: Double, block: Int, parameters: [String: Double]) -> StereoSamples {
    let dsp = VocalFormantDSP()
    dsp.prepare(sampleRate: rate, maximumFrames: block)
    var values = VocalFormant.ix.defaults
    for (id, value) in parameters { values[VocalFormant.ix[id]] = value }
    let mailbox = KitMailbox(values: values)
    var outL = s.l, outR = s.r
    outL.withUnsafeMutableBufferPointer { l in
        outR.withUnsafeMutableBufferPointer { r in
            guard let lp = l.baseAddress, let rp = r.baseAddress else { return }
            for i in stride(from: 0, to: l.count, by: block) {
                let frames = min(block, l.count - i)
                let v = mailbox.pull { dsp.take($0) }
                dsp.process(StereoBlock(left: lp + i, right: rp + i, frames: frames), v)
            }
        }
    }
    return StereoSamples(l: outL, r: outR)
}

func vowel(rate: Double, f0: Double, seconds: Double, level: Double, phase: Double = 1,
           onset: Double = 0, end: Double? = nil) -> StereoSamples {
    // An isolated synthetic vowel-like harmonic stack. No music or external data.
    let count = Int(seconds * rate)
    let wave = (1...Int(min(9_000, rate * 0.42) / f0)).map { h -> (Double, Double) in
        let frequency = Double(h) * f0
        let a = 0.025 + exp(-pow((frequency - 750) / 230, 2)) + 0.72 * exp(-pow((frequency - 1850) / 340, 2))
        return (2 * Double.pi * frequency / rate, a)
    }
    var l = [Float](repeating: 0, count: count), r = l
    for i in l.indices {
        let t = Double(i) / rate
        guard t >= onset && t < (end ?? seconds) else { continue }
        let fade = min(1, min((t - onset) / 0.003, ((end ?? seconds) - t) / 0.003))
        var value = 0.0
        for (w, a) in wave { value += a * sin(w * Double(i)) }
        l[i] = Float(value * level * fade)
        r[i] = Float(Double(l[i]) * phase)
    }
    return StereoSamples(l: l, r: r)
}

func harmonicLevels(_ x: ArraySlice<Float>, rate: Double, root: Double, upper: Double = 4_500) -> [Double] {
    (1...max(1, Int(upper / root))).map { h in
        let w = 2 * Double.pi * root * Double(h) / rate
        var re = 0.0, im = 0.0
        for (i, v) in x.enumerated() {
            let win = 0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(max(1, x.count - 1)))
            re += Double(v) * win * cos(w * Double(i)); im -= Double(v) * win * sin(w * Double(i))
        }
        return hypot(re, im)
    }
}
func centroid(_ h: [Double], root: Double) -> Double {
    h.enumerated().reduce(0.0) { $0 + Double($1.offset + 1) * root * $1.element } / max(h.reduce(0, +), 1e-15)
}
func rms(_ x: ArraySlice<Float>) -> Double {
    sqrt(x.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(max(1, x.count)))
}
func db(_ a: Double, _ b: Double) -> Double { 20 * log10(max(a, 1e-15) / max(b, 1e-15)) }
func relError(_ a: [Float], _ b: [Float]) -> Double {
    let e = zip(a, b).reduce(0.0) { $0 + pow(Double($1.0) - Double($1.1), 2) }
    return sqrt(e / max(a.reduce(0.0) { $0 + Double($1) * Double($1) }, 1e-15))
}
func correlationAtPeriod(_ x: ArraySlice<Float>, period: Int) -> Double {
    let a = x.dropLast(period), b = x.dropFirst(period)
    var cross = 0.0, aa = 0.0, bb = 0.0
    for (l, r) in zip(a, b) { cross += Double(l) * Double(r); aa += Double(l) * Double(l); bb += Double(r) * Double(r) }
    return cross / max(sqrt(aa * bb), 1e-15)
}

let rate = 48_000.0
for f0 in [100.0, 200.0, 400.0] {
    let input = vowel(rate: rate, f0: f0, seconds: 0.55, level: 0.08)
    let base = render(input, at: rate, block: 128, parameters: [:])
    let baseTail = base.l.suffix(Int(rate * 0.18))
    let c0 = centroid(harmonicLevels(baseTail, rate: rate, root: f0), root: f0)
    for shift in [-12.0, -6, 6, 12] {
        let processed = render(input, at: rate, block: 257, parameters: ["formant.shift": shift])
        let tail = processed.l.suffix(Int(rate * 0.18))
        let c = centroid(harmonicLevels(tail, rate: rate, root: f0), root: f0)
        let movement = log2(c / c0)
        check(shift > 0 ? movement > 0.08 : movement < -0.08,
              String(format: "%.0f Hz SHIFT %+.0f: spectral centroid %.0f → %.0f Hz", f0, shift, c0, c))
        let delta = db(rms(tail), rms(baseTail))
        check(abs(delta) < 4, String(format: "%.0f Hz SHIFT %+.0f: calibrated level %+.2f dB", f0, shift, delta))
        let corr = correlationAtPeriod(tail, period: Int(rate / f0))
        check(corr > 0.97, String(format: "%.0f Hz SHIFT %+.0f: independent root correlation %.4f", f0, shift, corr))
        check(processed.l.allSatisfy { $0.isFinite && abs($0) < 4 }, "finite bounded audio")
    }
}

// A stereo signal with a strong opposite-polarity voice used to vanish in (L+R)/2.
let mono = vowel(rate: rate, f0: 200, seconds: 0.55, level: 0.08)
let anti = StereoSamples(l: mono.l, r: mono.l.map { -$0 })
let pan = StereoSamples(l: mono.l, r: mono.l.map { _ in 0 })
let monoBase = render(mono, at: rate, block: 128, parameters: [:])
let monoOut = render(mono, at: rate, block: 128, parameters: ["formant.shift": 12])
let antiOut = render(anti, at: rate, block: 128, parameters: ["formant.shift": 12])
let panOut = render(pan, at: rate, block: 128, parameters: ["formant.shift": 12])
let tailCount = 7200
let baseC = centroid(harmonicLevels(monoBase.l.suffix(tailCount), rate: rate, root: 200), root: 200)
let monoC = centroid(harmonicLevels(monoOut.l.suffix(tailCount), rate: rate, root: 200), root: 200)
let antiC = centroid(harmonicLevels(antiOut.l.suffix(tailCount), rate: rate, root: 200), root: 200)
let panC = centroid(harmonicLevels(panOut.l.suffix(tailCount), rate: rate, root: 200), root: 200)
check(antiC > baseC * 1.12 && abs(log2(antiC / monoC)) < 0.08,
      String(format: "antiphase voice actually shifts: %.0f → %.0f Hz (mono %.0f)", baseC, antiC, monoC))
check(panC > baseC * 1.12 && abs(log2(panC / monoC)) < 0.08, "hard-panned voice shifts equivalently")
check(relError(Array(antiOut.l.suffix(tailCount)), antiOut.r.suffix(tailCount).map { -$0 }) < 0.001,
      "stereo polarity relation preserved")
check(rms(panOut.r.suffix(tailCount)) < 1e-6, "hard-panned voice does not leak to unused channel")

// Low-level and short voiced material must not silently bypass SHIFT while the tracker acquires.
let quiet = vowel(rate: rate, f0: 160, seconds: 0.4, level: 0.00025)
let quietBase = render(quiet, at: rate, block: 128, parameters: [:])
let quietOut = render(quiet, at: rate, block: 128, parameters: ["formant.shift": 12])
let qc0 = centroid(harmonicLevels(quietBase.l.suffix(7200), rate: rate, root: 160), root: 160)
let qc = centroid(harmonicLevels(quietOut.l.suffix(7200), rate: rate, root: 160), root: 160)
check(qc > qc0 * 1.12, String(format: "quiet pitch-uncertain voice shifts %.0f → %.0f Hz", qc0, qc))
let brief = vowel(rate: rate, f0: 200, seconds: 0.16, level: 0.08, end: 0.05)
let briefBase = render(brief, at: rate, block: 128, parameters: [:])
let briefOut = render(brief, at: rate, block: 128, parameters: ["formant.shift": 12])
let delay = VocalFormant.latency(sampleRate: rate)
let early = (delay + 480)..<(delay + 1_920)
let bc0 = centroid(harmonicLevels(briefBase.l[early], rate: rate, root: 200), root: 200)
let bc = centroid(harmonicLevels(briefOut.l[early], rate: rate, root: 200), root: 200)
check(bc > bc0 * 1.12, String(format: "short initial vowel shifts before mature pitch lock: %.0f → %.0f Hz", bc0, bc))

// Fixed setting is block-size invariant, including the first 20 ms and its reported delay.
let small = render(mono, at: rate, block: 64, parameters: ["formant.shift": 9])
let large = render(mono, at: rate, block: 1024, parameters: ["formant.shift": 9])
check(relError(small.l, large.l) < 1e-5, "cold onset and overlap-add invariant across 64/1024 frames")

// The separate PITCH control shifts the harmonic grid; LINK changes the envelope, not pitch.
let voiced = vowel(rate: rate, f0: 160, seconds: 0.65, level: 0.06)
let ratio = pow(2.0, 7.0 / 12)
let newRoot = 160 * ratio
let linked = render(voiced, at: rate, block: 128, parameters: ["formant.pitch": 7, "formant.link": 1])
let independent = render(voiced, at: rate, block: 128, parameters: ["formant.pitch": 7])
let lc = centroid(harmonicLevels(linked.l.suffix(9600), rate: rate, root: newRoot), root: newRoot)
let ic = centroid(harmonicLevels(independent.l.suffix(9600), rate: rate, root: newRoot), root: newRoot)
check(lc > ic * 1.10, String(format: "LINK moves envelope with pitch (%.0f → %.0f Hz)", ic, lc))
let pitchPeriod = Int((rate / newRoot).rounded())
check(correlationAtPeriod(independent.l.suffix(9600), period: pitchPeriod) > 0.90, "independent PITCH follows the requested +7 semitones")

// Returning PITCH to zero after a shift must eventually recover the exact aligned dry
// waveform, not strand the shifter at an arbitrary delay within the previous period.
let resetSource = vowel(rate: rate, f0: 200, seconds: 0.8, level: 0.08)
let resetOut = KitSelfTest.runEffect(VocalFormantDSP(), VocalFormant.ix, ["formant.pitch": -7], seconds: 0.8,
                                    change: (0.20, ["formant.pitch": 0])) { i in
    (resetSource.l[i], resetSource.r[i])
}.0
let resetStart = Int(0.60 * rate)
check((resetStart..<resetOut.count).allSatisfy { resetOut[$0] == resetSource.l[$0 - delay] },
      "PITCH reset recovers exact aligned neutral audio")

// Silent insert must not emit invented sound at extreme settings.
let zeros = StereoSamples(l: [Float](repeating: 0, count: 8192), r: [Float](repeating: 0, count: 8192))
let silent = render(zeros, at: rate, block: 511, parameters: ["formant.shift": 12, "formant.pitch": -24, "formant.tilt": 100])
check(silent.l.allSatisfy { $0 == 0 } && silent.r.allSatisfy { $0 == 0 }, "silence remains silence")
// 13/17 kHz can produce an out-of-band 47 kHz product (13 + 2×17),
// which folds to 1 kHz at 48 kHz. The direct low-order baseband products
// do not contain 1 kHz. This reproduces the measured saturation regression.
let toneCount = Int(rate * 2)
let shaped = (0..<toneCount).map { i -> Float in
    let t = Double(i) / rate
    return Float((sin(2 * .pi * 13_000 * t) + sin(2 * .pi * 17_000 * t)) * 0.251)
}
let tones = StereoSamples(l: shaped, r: shaped)
func amplitudeAt(_ signal: ArraySlice<Float>, frequency: Double) -> Double {
    let w = 2 * Double.pi * frequency / rate
    var re = 0.0, im = 0.0
    for (i, x) in signal.enumerated() {
        re += Double(x) * cos(w * Double(i))
        im -= Double(x) * sin(w * Double(i))
    }
    return 2 * hypot(re, im) / Double(signal.count)
}
for shift in [0.0, 2.0] {
    let settings = ["formant.drive": 25.0, "formant.shift": shift]
    let a = render(tones, at: rate, block: 64, parameters: settings)
    let b = render(tones, at: rate, block: 1024, parameters: settings)
    let fold = db(amplitudeAt(a.l[31_200..<79_200], frequency: 1_000), 1)
    check(fold < -75, String(format: "DRIVE 25 SHIFT %+.0f: observed 1 kHz fold %.2f dBFS", shift, fold))
    check(a.l == b.l && a.r == b.r, "DRIVE 25 is partition invariant")
}
print("FORMANT: \(passes) passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)
