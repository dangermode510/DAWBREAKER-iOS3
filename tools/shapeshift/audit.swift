// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// SHAPESHIFT audit: every line prints what it measured and the limit; any miss fails the check.

var failures = 0
func line(_ ok: Bool, _ text: String) {
    print((ok ? "  ok    " : "  FAIL  ") + text)
    if !ok { failures += 1 }
}
typealias SH = Shapeshift
setvbuf(stdout, nil, _IOLBF, 0)
AudioRandom.fixedSeed = 0x5EED

func db(_ x: Double) -> Double { 20 * log10(max(x, 1e-12)) }
func cents(_ a: Double, _ b: Double) -> Double { 1200 * log2(a / b) }

/// A sung vowel: harmonics of `f0` (Hz, may move with time) under two formants (700 Hz and
/// 1.9 kHz unless given), a little vibrato.
struct Vowel {
    var f0: (Double) -> Double
    var formants: (Double, Double) = (700, 1220)
    var rate = 48_000.0
    var amp = 0.3
    var phase = 0.0
    mutating func next(_ i: Int) -> Float {
        let t = Double(i) / rate
        let f = f0(t)
        phase += f / rate
        if phase > 1e6 { phase -= 1e6 }
        var x = 0.0
        var h = 1
        while Double(h) * f < rate * 0.45 {
            let fh = Double(h) * f
            // The glottal source falls about 6 dB an octave; the vocal tract adds two formants.
            x += sin(2 * Double.pi * phase * Double(h)) * envelope(fh, formants) / Double(h)
            h += 1
        }
        return Float(x * amp)
    }
}

/// The vocal tract as three resonances (all-pole, as a tract is): F1 and F2 as given, F3 at
/// 2.6 kHz, bandwidths 90, 110 and 150 Hz. Magnitude at `f`.
func envelope(_ f: Double, _ formants: (Double, Double) = (700, 1220)) -> Double {
    var g = 1.0
    for (fc, bw) in [(formants.0, 90.0), (formants.1, 110.0), (2600.0, 150.0)] {
        let r = exp(-Double.pi * bw / 48_000), th = 2 * Double.pi * fc / 48_000, w = 2 * Double.pi * f / 48_000
        // |1 − 2r cos θ e^{-jw} + r² e^{-2jw}|
        let re = 1 - 2 * r * cos(th) * cos(w) + r * r * cos(2 * w)
        let im = 2 * r * cos(th) * sin(w) - r * r * sin(2 * w)
        g *= (1 - r) * (1 + r) / sqrt(re * re + im * im)
    }
    return g
}

/// Level (peak amplitude) of `hz` in `x[from..<from+n]` (Goertzel, Hann window).
func level(_ x: [Float], _ hz: Double, from: Int, n: Int = 8192, rate: Double = 48_000) -> Double {
    let c = 2 * cos(2 * Double.pi * hz / rate)
    var s1 = 0.0, s2 = 0.0
    for i in 0..<n {
        let win = 0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(n - 1))
        let s = Double(x[from + i]) * win + c * s1 - s2
        s2 = s1; s1 = s
    }
    return 2 * sqrt(max(s1 * s1 + s2 * s2 - c * s1 * s2, 0)) / (Double(n) * 0.5)
}

/// How far (rms dB, level offset taken out) the harmonics of `f0` in `y` sit from `model`'s
/// shape, over the harmonics the model has within 30 dB of its peak, under 3 kHz.
func envelopeError(_ y: [Float], f0: Double, from: Int, model: (Double) -> Double) -> Double {
    var got: [Double] = [], want: [Double] = []
    var k = 1
    while Double(k) * f0 < 3000 {
        let f = Double(k) * f0
        got.append(db(level(y, f, from: from))); want.append(db(model(f)))
        k += 1
    }
    let top = want.max()!
    let keep = want.indices.filter { want[$0] > top - 30 }
    let offset = keep.map { got[$0] - want[$0] }.reduce(0, +) / Double(keep.count)
    return sqrt(keep.map { pow(got[$0] - want[$0] - offset, 2) }.reduce(0, +) / Double(keep.count))
}

/// The envelope a sung voice shows: its own harmonics' levels, joined in dB (straight lines
/// between neighbouring harmonics). What any formant keeper can know of the singer's formants.
func sungEnvelope(_ x: [Float], f0: Double, from: Int) -> (Double) -> Double {
    var levels: [Double] = [0]
    var k = 1
    while Double(k) * f0 < 4000 { levels.append(db(level(x, Double(k) * f0, from: from))); k += 1 }
    levels[0] = levels[1]
    return { f in
        let at = min(max(f / f0, 1), Double(levels.count - 1))
        let i = min(Int(at), levels.count - 2), t = at - Double(i)
        return pow(10, (levels[i] + (levels[i + 1] - levels[i]) * t) / 20)
    }
}

/// Runs SHAPESHIFT over `frames` in 256-frame blocks; returns both sides.
func run(_ set: [String: Double], mode: Int = 0, rate r: Double = 48_000, frames: Int, block: Int = 256,
         songMask: UInt16 = 0, dsp given: ShapeshiftDSP? = nil, change: ((Int, inout [Double]) -> Void)? = nil,
         _ input: (Int) -> (Float, Float)) -> ([Float], [Float]) {
    let dsp = given ?? ShapeshiftDSP.inMode(mode)
    if given == nil { dsp.prepare(sampleRate: r, maximumFrames: block) }
    dsp.songMask = songMask
    var values = SH.ix.defaults
    for (k, v) in set { values[SH.ix[k]] = SH.ix.params[SH.ix[k]].spec.clamped(v) }
    var outL = [Float](repeating: 0, count: frames), outR = outL
    var l = [Float](repeating: 0, count: block), rr = l
    var done = 0, b = 0
    while done < frames {
        let n = min(block, frames - done)
        change?(b, &values)
        for i in 0..<n { (l[i], rr[i]) = input(done + i) }
        l.withUnsafeMutableBufferPointer { lp in rr.withUnsafeMutableBufferPointer { rp in
            values.withUnsafeBufferPointer { vp in
                dsp.process(StereoBlock(left: lp.baseAddress!, right: rp.baseAddress!, frames: n), KitValues(base: vp.baseAddress!))
            }
        } }
        for i in 0..<n { outL[done + i] = l[i]; outR[done + i] = rr[i] }
        done += n; b += 1
    }
    return (outL, outR)
}

func vowel(_ hz: Double, rate: Double = 48_000, formants: (Double, Double) = (700, 1220), frames: Int) -> [Float] {
    var v = Vowel(f0: { _ in hz }, formants: formants, rate: rate)
    return (0..<frames).map { v.next($0) }
}

/// Fundamental of `x[from..<from+n]` by normalised autocorrelation (YIN's difference) with a
/// parabola through the dip: accurate to a fraction of a cent on a steady voice.
func pitch(_ x: [Float], from: Int, n: Int = 4096, rate: Double = 48_000, low: Double = 60, high: Double = 1200) -> (hz: Double, clarity: Double) {
    let minLag = Int(rate / high), maxLag = Int(rate / low)
    var d = [Double](repeating: 0, count: maxLag + 2)
    for lag in 1...maxLag + 1 {
        var s = 0.0
        for i in from..<(from + n) { let e = Double(x[i]) - Double(x[i + lag]); s += e * e }
        d[lag] = s
    }
    var cm = [Double](repeating: 1, count: maxLag + 2)
    var run = 0.0
    for lag in 1...maxLag + 1 { run += d[lag]; cm[lag] = d[lag] * Double(lag) / max(run, 1e-12) }
    var best = minLag
    for lag in minLag...maxLag where cm[lag] < 0.2 { best = lag; break }
    if cm[best] >= 0.2 { for lag in minLag...maxLag where cm[lag] < cm[best] { best = lag } }
    while best < maxLag && cm[best + 1] < cm[best] { best += 1 }
    let a = cm[best - 1], b = cm[best], c = cm[best + 1]
    let shift = (a - c) / (2 * (a - 2 * b + c))
    return (rate / (Double(best) + (shift.isFinite ? shift : 0)), 1 - cm[best])
}

/// Where the spectral envelope peaks (the first formant), from linear prediction of `x[from...]`.
func formantPeak(_ x: [Float], from: Int, rate: Double = 48_000) -> Double {
    let lpc = LPCPredictor()
    lpc.prepare(sampleRate: rate, fastestSpeed: 1)
    for i in from..<min(x.count, from + Int(rate * 0.02) + 10) { lpc.push(x[i]) }
    let taps = UnsafeMutablePointer<Float>.allocate(capacity: lpc.order)
    defer { taps.deallocate() }
    guard lpc.predict(speed: 1, into: taps) != nil else { return 0 }
    var bestHz = 0.0, bestG = 0.0
    var hz = 200.0
    while hz < 3000 {
        let w = 2 * Double.pi * hz / rate
        var re = 1.0, im = 0.0
        for k in 0..<lpc.order { re += Double(taps[k]) * cos(w * Double(k + 1)); im -= Double(taps[k]) * sin(w * Double(k + 1)) }
        let g = 1 / (re * re + im * im)
        if g > bestG { bestG = g; bestHz = hz }
        hz *= 1.005
    }
    return bestHz
}
func rms(_ x: [Float], _ from: Int, _ to: Int) -> Double {
    var s = 0.0
    for i in from..<to { s += Double(x[i]) * Double(x[i]) }
    return sqrt(s / Double(max(1, to - from)))
}
func median(_ v: [Double]) -> Double { let s = v.sorted(); return s[s.count / 2] }
/// Median pitch over several windows after `from` (a held note).
func heldPitch(_ x: [Float], from: Int, rate: Double = 48_000) -> Double {
    median(stride(from: from, to: x.count - 4096 - Int(rate / 60) - 2, by: Int(rate / 20)).map { pitch(x, from: $0, rate: rate).hz })
}

let fs = 48_000.0
let N = 48_000
let leadOff: [String: Double] = ["shape.lead": -60]

// 1. Latency and the plain voice.
do {
    line(ShapeshiftDSP.inMode(0).latencySamples == 24 || { let d = ShapeshiftDSP.inMode(0); d.prepare(sampleRate: fs, maximumFrames: 256); return d.latencySamples == PeriodHead.baseDelay(fs) - 1 }(),
         "LIVE reports \(Shapeshift.latency(mode: 0, sampleRate: fs)) samples (\(String(format: "%.2f", Double(Shapeshift.latency(mode: 0, sampleRate: fs)) / 48)) ms)")
    line(Shapeshift.latency(mode: 1, sampleRate: fs) == 1200 + PeriodHead.baseDelay(fs) - 1, "MIX reports \(Shapeshift.latency(mode: 1, sampleRate: fs)) samples (25 ms look-ahead)")
    let x = vowel(220, frames: N)
    for mode in 0...1 {
        let lat = Shapeshift.latency(mode: mode, sampleRate: fs)
        let (y, _) = run([:], mode: mode, frames: N) { (x[$0], x[$0]) }
        var dot = 0.0, a = 0.0, b = 0.0
        for i in 24_000..<(N - lat) { dot += Double(y[i + lat]) * Double(x[i]); a += Double(y[i + lat] * y[i + lat]); b += Double(x[i] * x[i]) }
        let corr = dot / sqrt(a * b)
        let gain = db(sqrt(a / b))
        line(corr > 0.97 && abs(gain) < 1, String(format: "%@ defaults: the voice comes out aligned at the reported delay (correlation %.3f, level %+.2f dB)",
                                                   SH.modes[mode], corr, gain))
    }
    let (s, _) = run([:], frames: 9600) { _ in (0, 0) }
    line(s.allSatisfy { $0 == 0 }, "silence in, silence out")
    let (m, _) = run(["shape.mix": 0, "shape.pitch": 7, "shape.h1.on": 1], frames: 9600) { (x[$0], x[$0] * 0.5) }
    let lat = Shapeshift.latency(mode: 0, sampleRate: fs)
    line((lat..<9600).allSatisfy { m[$0] == x[$0 - lat] }, "MIX 0: the input, delayed by the reported latency, bit for bit")
}

// 2. Pitch: every move lands where it should, the formants stay (NATURAL).
// Formants are judged two ways on the harmonics' own levels:
//   where they are: the power-weighted mean frequency of the harmonics from 200 Hz to 3 kHz
//     (the formant centre), which a kept voice holds and a resampled one moves by the ratio;
//   their shape: each output harmonic against the envelope the sung harmonics show (kept)
//     and against that envelope moved with the pitch (what resampling would do).
func centre(_ x: [Float], f0: Double, from: Int) -> Double { centre(f0: f0) { level(x, $0, from: from) } }
/// The same centre for an envelope sampled at the harmonics of `f0` (what a voice at that pitch
/// with those formants measures, harmonic spacing and all).
func centre(f0: Double, _ amplitude: (Double) -> Double) -> Double {
    var num = 0.0, den = 0.0
    var k = Int((200 / f0).rounded(.up))
    while Double(k) * f0 < 3000 { let f = Double(k) * f0, p = pow(amplitude(f), 2); num += f * p; den += p; k += 1 }
    return num / den
}
do {
    let x = vowel(220, frames: N)
    let sung = sungEnvelope(x, f0: 220, from: 30_000)
    for semis in [-12, -5, 3, 7, 12] {
        let r = pow(2, Double(semis) / 12)
        let (y, _) = run(["shape.pitch": Double(semis)], frames: N) { (x[$0], x[$0]) }
        let got = heldPitch(y, from: 12_000)
        // The centre against the sung formants and the moved ones, both sampled at the new pitch.
        let out = centre(y, f0: got, from: 30_000)
        let keptC = cents(out, centre(f0: got, sung)), movedC = cents(out, centre(f0: got) { sung($0 / r) })
        let stay = envelopeError(y, f0: got, from: 30_000, model: sung)
        let ride = envelopeError(y, f0: got, from: 30_000, model: { sung($0 / r) })
        // A centre needs enough harmonics under 3 kHz to mean anything (eight); above that pitch
        // the shape alone decides.
        let dense = got * 8 < 3000
        line(abs(cents(got, 220 * r)) < 5 && (!dense || (abs(keptC) < 150 && abs(keptC) < abs(movedC))) && stay < ride - (abs(semis) > 5 ? 2 : 0),
             String(format: "PITCH %+d: %+.1f cents (limit 5); formant centre %+.0f cents from the sung formants' (limit ±150 below 375 Hz), %+.0f from moved ones; shape %.1f dB from the sung envelope, %.1f from it moved",
                    semis, cents(got, 220 * r), keptC, movedC, stay, ride))
    }
    let (f, _) = run(["shape.fine": 50], frames: N) { (x[$0], x[$0]) }
    let gotFine = heldPitch(f, from: 12_000)
    line(abs(cents(gotFine, 220) - 50) < 3, String(format: "FINE +50: %+.1f cents", cents(gotFine, 220)))
    // LINKED: the formants ride with the pitch.
    let r5 = pow(2, 5.0 / 12)
    let (lk, _) = run(["shape.pitch": 5, "shape.transform": 1], frames: N) { (x[$0], x[$0]) }
    let lkPitch = heldPitch(lk, from: 12_000)
    let lkCentre = cents(centre(lk, f0: lkPitch, from: 30_000), centre(f0: lkPitch) { sung($0 / r5) })
    let lkRide = envelopeError(lk, f0: lkPitch, from: 30_000, model: { sung($0 / r5) })
    line(abs(cents(lkPitch, 220 * r5)) < 5 && abs(lkCentre) < 100 && lkRide < 2,
         String(format: "LINKED +5: formants ride with the pitch (centre %+.0f cents from the moved formants', shape %.1f dB from the sung envelope moved)", lkCentre, lkRide))
}

// 3. Formant alone: the pitch stays, the envelope moves (not pitch shifting).
do {
    let x = vowel(180, frames: N)
    let sung = sungEnvelope(x, f0: 180, from: 30_000)
    for semis in [-12.0, -9.0, -5.0, 5.0, 9.0, 12.0] {
        let r = pow(2, semis / 12)
        let (y, _) = run(["shape.formant": semis], frames: N) { (x[$0], x[$0]) }
        let got = heldPitch(y, from: 12_000)
        let out = centre(y, f0: got, from: 30_000)
        let movedC = cents(out, centre(f0: got) { sung($0 / r) }), keptC = cents(out, centre(f0: got, sung))
        let moved = envelopeError(y, f0: got, from: 30_000, model: { sung($0 / r) })
        let stay = envelopeError(y, f0: got, from: 30_000, model: sung)
        line(abs(cents(got, 180)) < 3 && abs(movedC) < 200 && abs(movedC) < abs(keptC) && moved < stay,
             String(format: "FORMANT %+.0f: pitch %+.1f cents (limit 3); formant centre %+.0f cents from the moved formants' (limit ±200), %+.0f from the sung; shape %.1f dB from the envelope moved, %.1f from it kept",
                    semis, cents(got, 180), movedC, keptC, moved, stay))
    }
}

// 4. Harmonies follow the key.
do {
    func harmony(_ inHz: Double, _ set: [String: Double], songMask: UInt16 = 0) -> Double {
        let x = vowel(inHz, frames: N)
        var s = leadOff; s["shape.h1.on"] = 1; s["shape.h1.level"] = 0; s["shape.humanize"] = 0
        for (k, v) in set { s[k] = v }
        let (y, _) = run(s, frames: N, songMask: songMask) { (x[$0], x[$0]) }
        return heldPitch(y, from: 12_000)
    }
    func hz(_ midi: Double) -> Double { 440 * pow(2, (midi - 69) / 12) }
    // C major: E4 a third up is G4 (3 semitones), F4 a third up is A4 (4).
    let e = harmony(hz(64), ["shape.h1.int": 2]), f = harmony(hz(65), ["shape.h1.int": 2])
    line(abs(cents(e, hz(67))) < 6 && abs(cents(f, hz(69))) < 6,
         String(format: "SCALE, C major, a third up: E4 → %.1f Hz (G4 %.1f), F4 → %.1f Hz (A4 %.1f)", e, hz(67), f, hz(69)))
    let down = harmony(hz(64), ["shape.h1.int": -3])
    line(abs(cents(down, hz(59))) < 6, String(format: "SCALE, a fourth down: E4 → %.1f Hz (B3 %.1f)", down, hz(59)))
    let semi = harmony(hz(64), ["shape.h1.int": 5, "shape.hmode": 1])
    line(abs(cents(semi, hz(69))) < 6, String(format: "SEMITONES +5: E4 → %.1f Hz (A4 %.1f)", semi, hz(69)))
    // Following the song's key: in A major, A4 a third up is C#5; in C major it is C5.
    let aMajor = MusicScale.all[0].mask(root: 9)
    let a1 = harmony(hz(69), ["shape.h1.int": 2], songMask: aMajor), a2 = harmony(hz(69), ["shape.h1.int": 2, "shape.songkey": 0])
    line(abs(cents(a1, hz(73))) < 6 && abs(cents(a2, hz(72))) < 6,
         String(format: "FOLLOW PROJECT KEY: A4 a third up is C#5 in the song's A major (%.1f Hz), C5 in its own C major (%.1f Hz)", a1, a2))
    // A sung note between scale notes: counted from the nearest one, held until clearly past half way.
    let slightly = harmony(hz(64.3), ["shape.h1.int": 2])
    line(abs(cents(slightly, hz(67.3))) < 8, String(format: "a voice 30 cents sharp keeps its inflection on the harmony (%.1f Hz, want %.1f)", slightly, hz(67.3)))
}

// 5. Doubling, placement, levels.
do {
    let x = vowel(220, frames: N)
    var s = leadOff; s["shape.double"] = 100; s["shape.humanize"] = 0; s["shape.dbl.width"] = 100
    let (l, r) = run(s, frames: N) { (x[$0], x[$0]) }
    let pl = heldPitch(l, from: 12_000), pr = heldPitch(r, from: 12_000)
    line(abs(cents(pl, 220) + 8) < 3 && abs(cents(pr, 220) - 8) < 3,
         String(format: "DOUBLE: two voices, DETUNE 8 apart (left %+.1f, right %+.1f cents)", cents(pl, 220), cents(pr, 220)))
    var lateness = 0
    for i in 0..<N where abs(l[i]) > 0.01 { lateness = i; break }
    line(lateness > Int(0.017 * fs), String(format: "SPREAD 18 ms: the left double starts %.1f ms late", Double(lateness) / 48))
    var p = leadOff; p["shape.h1.on"] = 1; p["shape.h1.pan"] = -100; p["shape.h1.level"] = 0
    let (hl, hr) = run(p, frames: N) { (x[$0], x[$0]) }
    line(db(rms(hr, 24_000, N) / rms(hl, 24_000, N)) < -60, String(format: "PAN −100: right side %.0f dB under the left", db(rms(hr, 24_000, N) / max(rms(hl, 24_000, N), 1e-12))))
    p["shape.h1.pan"] = 0; p["shape.h1.level"] = -12
    let (ql, _) = run(p, frames: N) { (x[$0], x[$0]) }
    p["shape.h1.level"] = 0
    let (ll, _) = run(p, frames: N) { (x[$0], x[$0]) }
    let step = db(rms(ll, 24_000, N) / rms(ql, 24_000, N))
    line(abs(step - 12) < 1, String(format: "LEVEL −12 dB against 0 dB: %.2f dB apart", step))
}

// 6. ROBOT, WHISPER.
do {
    let x = vowel(223, frames: N)       // A3 + 23 cents
    let (rb, _) = run(["shape.transform": 2], frames: N) { (x[$0], x[$0]) }
    let robot = heldPitch(rb, from: 12_000)
    line(abs(cents(robot, 220)) < 4, String(format: "ROBOT: a voice 23 cents sharp of A3 comes out on A3 (%+.1f cents)", cents(robot, 220)))
    let (w, _) = run(["shape.transform": 3], frames: N) { (x[$0], x[$0]) }
    let sungX = sungEnvelope(x, f0: 223, from: 30_000)
    let clarity = pitch(w, from: 30_000).clarity
    // The breath's spectrum (averaged over 20 windows) against the singer's envelope and a flat one.
    var got: [Double] = [], want: [Double] = []
    for f in stride(from: 300.0, through: 2800, by: 100) {
        var p = 0.0
        for k in 0..<20 { p += pow(level(w, f, from: 9600 + k * 1800, n: 2048), 2) }
        got.append(10 * log10(p / 20)); want.append(db(sungX(f)))
    }
    func fit(_ m: [Double]) -> Double {
        var o = 0.0
        for i in m.indices { o += got[i] - m[i] }
        o /= Double(m.count)
        var e = 0.0
        for i in m.indices { let d = got[i] - m[i] - o; e += d * d }
        return (e / Double(m.count)).squareRoot()
    }
    let formantFit = fit(want), flatFit = fit(want.map { _ in 0 })
    line(clarity < 0.5 && formantFit < 5 && formantFit + 5 < flatFit && rms(w, 24_000, N) > 0.3 * rms(x, 24_000, N),
         String(format: "WHISPER: no pitch left (clarity %.2f); breath %.1f dB from the sung envelope (limit 5), %.1f from flat", clarity, formantFit, flatFit))
}

// 7. Consonants and attacks.
do {
    // Harmonies sit lower on breath (unvoiced) than on a held vowel.
    var rng = AudioRandom(seed: 7)
    let noise = (0..<N).map { _ in rng.bipolar() * 0.1 }
    let vow = vowel(220, frames: N)
    var s = leadOff; s["shape.h1.on"] = 1; s["shape.h1.level"] = 0; s["shape.humanize"] = 0
    let (hn, _) = run(s, frames: N) { (noise[$0], noise[$0]) }
    let (hv, _) = run(s, frames: N) { (vow[$0], vow[$0]) }
    let duck = db(rms(hn, 24_000, N) / rms(noise, 24_000, N)) - db(rms(hv, 24_000, N) / rms(vow, 24_000, N))
    line(duck < -6, String(format: "harmonies on breath: %.1f dB under their level on a vowel (limit −6)", duck))
    // An attack after a held note, shifted up a fifth: it lands at the reported delay, not smeared.
    let lat = Shapeshift.latency(mode: 0, sampleRate: fs)
    let hit = 30_000
    var r2 = AudioRandom(seed: 9)
    let clicks: [Float] = (0..<N).map { i in
        let held = Float(0.05 * sin(2 * Double.pi * 150 * Double(i) / fs))
        guard i >= hit else { return held }
        return held + r2.bipolar() * Float(0.8 * exp(-Double(i - hit) / 400))
    }
    let (y, _) = run(["shape.pitch": 7], frames: N) { (clicks[$0], clicks[$0]) }
    let before = rms(y, hit + lat - 480, hit + lat - 48)
    let after = rms(y, hit + lat, hit + lat + 480)
    var onset = 0
    for i in (hit - 2000)..<N where abs(y[i]) > 0.2 { onset = i - hit; break }
    line(onset >= 0 && onset <= lat + 48, "an attack comes out \(onset) samples after it went in (reported delay \(lat), limit +1 ms)")
    line(db(after / max(before, 1e-9)) > 18, String(format: "nothing of the attack before it (%.1f dB jump from the 10 ms before to the 10 ms after)", db(after / max(before, 1e-9))))
}

// 8. Smooth: switching voices, moving intervals and pitch while singing never clicks.
do {
    var v = Vowel(f0: { 200 * pow(2, 0.3 * sin(2 * Double.pi * 0.5 * $0) / 12) })
    let x = (0..<(2 * N)).map { v.next($0) }
    let (y, _) = run(["shape.humanize": 100, "shape.double": 60], frames: 2 * N, change: { b, values in
        let h = SH.harmony(1)
        values[h] = b % 40 < 20 ? 1 : 0
        values[h + 1] = Double(b % 60 < 30 ? 2 : 4)
        values[SH.pitch] = b % 50 < 25 ? 0 : 5
        values[SH.harmony(2)] = b % 70 < 35 ? 1 : 0
    }) { (x[$0], x[$0]) }
    var worst: Float = 0
    for i in 1..<y.count { worst = max(worst, abs(y[i] - y[i - 1])) }
    var inWorst: Float = 0
    for i in 1..<x.count { inWorst = max(inWorst, abs(x[i] - x[i - 1])) }
    line(worst < inWorst * 2.5 && y.allSatisfy(\.isFinite),
         String(format: "voices on and off, intervals and PITCH moving while singing: largest step %.3f (the voice's own %.3f, limit 2.5×)", worst, inWorst))
}

// 9. HUMANIZE.
do {
    let x = vowel(220, frames: 2 * N)
    var s = leadOff; s["shape.h1.on"] = 1; s["shape.h1.int"] = 0; s["shape.h1.level"] = 0
    func spread(_ amount: Double) -> Double {
        s["shape.humanize"] = amount
        let (y, _) = run(s, frames: 2 * N) { (x[$0], x[$0]) }
        let p = stride(from: 12_000, to: 2 * N - 6000, by: 2400).map { cents(pitch(y, from: $0).hz, 220) }
        return p.max()! - p.min()!
    }
    let none = spread(0), full = spread(100)
    line(none < 2 && full > 6, String(format: "HUMANIZE: 0 holds the pitch (%.1f cents of movement), 100 drifts it (%.1f cents)", none, full))
}

// 10. Sample rates, extremes.
do {
    for r in [44_100.0, 96_000.0, 192_000.0] {
        let x = vowel(220, rate: r, frames: Int(r))
        let (y, _) = run(["shape.pitch": 7], rate: r, frames: Int(r)) { (x[$0], x[$0]) }
        let got = heldPitch(y, from: Int(r / 4), rate: r)
        line(abs(cents(got, 220 * pow(2, 7.0 / 12))) < 6, String(format: "%.1f kHz: PITCH +7 at %+.1f cents", r / 1000, cents(got, 220 * pow(2, 7.0 / 12))))
    }
    var all: [String: Double] = ["shape.transform": 1, "shape.pitch": 24, "shape.formant": 12, "shape.double": 100]
    for n in 1...4 { all["shape.h\(n).on"] = 1; all["shape.h\(n).formant"] = n % 2 == 0 ? 12 : -12; all["shape.h\(n).level"] = 6 }
    var rng = AudioRandom(seed: 3)
    let (y, z) = run(all, mode: 1, frames: N) { i in let a = Float(0.9 * sin(Double(i) * 0.05)) + rng.bipolar() * 0.1; return (a, 0.7 * a) }   // same polarity: the effect sums to one voice, so opposite sides would cancel
    let peak = max(y.map { abs($0) }.max()!, z.map { abs($0) }.max()!)
    line(y.allSatisfy(\.isFinite) && z.allSatisfy(\.isFinite) && peak > 0.05 && peak < 8, String(format: "everything at its extreme in MIX: finite, peak %.2f", peak))
}

// 11. CPU.
do {
    func cost(_ set: [String: Double], mode: Int) -> Double {
        let dsp = ShapeshiftDSP.inMode(mode)
        dsp.prepare(sampleRate: fs, maximumFrames: 256)
        var v = Vowel(f0: { 200 * pow(2, 0.5 * sin(2 * Double.pi * 5 * $0) / 12) })
        let x = (0..<N).map { v.next($0) }
        var best = Double.infinity
        // The quickest of eight runs: the code's own cost, without whatever else the box was doing.
        for _ in 0..<8 {
            let t0 = DispatchTime.now().uptimeNanoseconds
            _ = run(set, mode: mode, frames: N, dsp: dsp) { (x[$0], x[$0]) }
            let t1 = DispatchTime.now().uptimeNanoseconds
            // The harness alone (the same loop with nothing to do) is taken off.
            let t2 = DispatchTime.now().uptimeNanoseconds
            var sink: Float = 0
            var l = [Float](repeating: 0, count: 256)
            for b in 0..<(N / 256) { for i in 0..<256 { l[i] = x[b * 256 + i]; sink += l[i] } }
            let t3 = DispatchTime.now().uptimeNanoseconds
            if sink == .infinity { print("") }
            best = min(best, Double(t1 - t0 - (t3 - t2)) / 1e9 * 100)
        }
        return best
    }
    var all: [String: Double] = ["shape.double": 100, "shape.transform": 1]
    for n in 1...4 { all["shape.h\(n).on"] = 1 }
    let plain = cost([:], mode: 0), full = cost(all, mode: 1)
    let harm: [String: Double] = ["shape.h1.on": 1, "shape.h2.on": 1]
    let two = cost(harm, mode: 0)
    line(plain < 2 && full < 2 && two < 2,
         String(format: "under 2 %% of one core: lead only %.2f %%, two harmonies %.2f %%, everything on (LINKED, MIX) %.2f %%", plain, two, full))
}

print(failures == 0 ? "shapeshift: pass" : "shapeshift: \(failures) FAILED")
exit(failures == 0 ? 0 : 1)
