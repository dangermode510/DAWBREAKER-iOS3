import Foundation
// Measurement primitives for R EMULATION: each renders test signals through a fresh module (its
// output only, no rack Dry/Wet) and reads one number a bench engineer would read off the real
// unit: gain at a frequency, harmonic levels, a static curve, attack and release times, noise,
// DC, group delay, modulation rate and depth, notch count, decay time.

enum M {
    static let rate = 48_000.0, block = 256
    typealias Values = [String: Double]

    /// Renders `input` (mono, fed to both sides) through `d` with defaults overridden by `values`.
    static func run(_ d: ProcessorDescriptor, _ values: Values, _ input: [Float], right: [Float]? = nil) -> (l: [Float], r: [Float]) {
        let p = d.make()
        p.prepare(sampleRate: rate, maximumFrames: block)
        for s in d.parameters { p.setParameter(s.id, value: values[s.id.rawValue] ?? s.defaultValue) }
        p.reset()
        var l = input, r = right ?? input
        let fl = UnsafeMutablePointer<Float>.allocate(capacity: block), fr = UnsafeMutablePointer<Float>.allocate(capacity: block)
        defer { fl.deallocate(); fr.deallocate() }
        var i = 0
        while i < l.count {
            let n = min(block, l.count - i)
            for k in 0..<n { fl[k] = l[i + k]; fr[k] = r[i + k] }
            p.process(StereoBlock(left: fl, right: fr, frames: n))
            for k in 0..<n { l[i + k] = fl[k]; r[i + k] = fr[k] }
            i += n
        }
        return (l, r)
    }

    static func samples(_ seconds: Double) -> Int { Int(seconds * rate) }
    static func db(_ x: Double) -> Double { 20 * log10(max(x, 1e-12)) }
    static func lin(_ db: Double) -> Double { pow(10, db / 20) }

    static func sine(_ f: Double, _ levelDB: Double, _ seconds: Double) -> [Float] {
        let a = lin(levelDB), w = 2 * Double.pi * f / rate
        return (0..<samples(seconds)).map { Float(a * sin(w * Double($0))) }
    }

    /// Complex amplitude of `f` in x[from..<to] (Hann window, amplitude-corrected).
    static func tone(_ x: [Float], _ f: Double, from: Int, to: Int) -> (amp: Double, phase: Double) {
        let n = to - from
        var re = 0.0, im = 0.0, wsum = 0.0
        let w = 2 * Double.pi * f / rate
        for k in 0..<n {
            let win = 0.5 - 0.5 * cos(2 * Double.pi * Double(k) / Double(n))
            let v = Double(x[from + k]) * win
            let ph = w * Double(from + k)
            re += v * cos(ph); im -= v * sin(ph)
            wsum += win
        }
        return (2 * sqrt(re * re + im * im) / wsum, atan2(im, re))
    }

    /// Steady-state gain (dB) of a sine at `f`, `levelDB` (dBFS peak). Left channel.
    static func gain(_ d: ProcessorDescriptor, _ v: Values, _ f: Double, level: Double = -30, settle: Double = 0.4) -> Double {
        let len = settle + 0.25
        let x = sine(f, level, len)
        let y = run(d, v, x).l
        let from = samples(settle)
        return db(tone(y, f, from: from, to: x.count).amp) - level
    }

    static func response(_ d: ProcessorDescriptor, _ v: Values, _ freqs: [Double], level: Double = -30) -> [Double] {
        freqs.map { gain(d, v, $0, level: level) }
    }

    /// Harmonic levels relative to the fundamental (percent): [h2, h3, h4, h5], and THD (%).
    static func harmonics(_ d: ProcessorDescriptor, _ v: Values, f: Double = 1000, level: Double, settle: Double = 0.6) -> (h2: Double, h3: Double, thd: Double, gainDB: Double) {
        let x = sine(f, level, settle + 0.4)
        let y = run(d, v, x).l
        let from = samples(settle)
        let h1 = tone(y, f, from: from, to: x.count).amp
        var hs: [Double] = []
        for k in 2...7 where f * Double(k) < rate / 2 { hs.append(tone(y, f * Double(k), from: from, to: x.count).amp / max(h1, 1e-12) * 100) }
        let thd = sqrt(hs.reduce(0) { $0 + $1 * $1 })
        return (hs.count > 0 ? hs[0] : 0, hs.count > 1 ? hs[1] : 0, thd, db(h1) - level)
    }

    /// Output fundamental level (dBFS) for each input level at 1 kHz (steady state).
    static func curve(_ d: ProcessorDescriptor, _ v: Values, _ levels: [Double], f: Double = 1000, settle: Double = 1.5) -> [Double] {
        levels.map { lv in
            let x = sine(f, lv, settle + 0.3)
            let y = run(d, v, x).l
            return db(tone(y, f, from: samples(settle), to: x.count).amp)
        }
    }

    /// Slope ratio between two input levels: Δin / Δout.
    static func ratio(_ d: ProcessorDescriptor, _ v: Values, from a: Double, to b: Double) -> Double {
        let c = curve(d, v, [a, b])
        let dOut = c[1] - c[0]
        return dOut <= 0.01 ? 99 : (b - a) / dOut
    }

    /// Gain (dB) every 0.25 ms of a 4 kHz carrier that steps from `low` to `high` dBFS at 1 s,
    /// holds for `hold` seconds, and steps back to `low` for `after` seconds. Gain = output RMS
    /// over input RMS in one carrier cycle (12 samples).
    static func gainTrack(_ d: ProcessorDescriptor, _ v: Values, low: Double, high: Double, hold: Double, after: Double, carrier: Double = 4000) -> (track: [Double], stepAt: Int, backAt: Int) {
        let pre = samples(1), on = samples(hold), post = samples(after)
        let total = pre + on + post
        let w = 2 * Double.pi * carrier / rate
        let lo = lin(low), hi = lin(high)
        var x: [Float] = (0..<total).map { i in Float((i >= pre && i < pre + on ? hi : lo) * sin(w * Double(i))) }
        var y = run(d, v, x).l
        // Only the carrier is gain: the same 1 kHz one-pole high-pass on both sides takes off the
        // slow content a module's even-order colour leaves when the level steps (real, not gain).
        let pole = Float(exp(-2 * Double.pi * 1000 / rate))
        func highpass(_ s: inout [Float]) { var z: Float = 0; for k in s.indices { z = s[k] + pole * (z - s[k]); s[k] -= z } }
        highpass(&x); highpass(&y)
        let win = Int(rate / carrier)
        var track: [Double] = []
        var i = 0
        while i + win <= total {
            var a = 0.0, b = 0.0
            for k in i..<(i + win) { a += Double(x[k] * x[k]); b += Double(y[k] * y[k]) }
            track.append(10 * log10(max(b, 1e-24) / max(a, 1e-24)))
            i += win
        }
        return (track, pre / win, (pre + on) / win)
    }

    /// Attack time (ms) to 63 % of the gain-reduction change (in dB), release time (ms) until
    /// only `remaining` of it is left (0.368 = the 63 % time constant), and the reduction reached.
    /// Release is measured from the end of the loud part.
    static func attackRelease(_ d: ProcessorDescriptor, _ v: Values, low: Double = -40, high: Double = -10, hold: Double = 1, after: Double = 4, remaining: Double = 0.368) -> (attackMS: Double, releaseMS: Double, grDB: Double) {
        let g = gainTrack(d, v, low: low, high: high, hold: hold, after: after)
        let tickMS = 1000 / 4000.0
        let base = g.track[g.stepAt - 40..<g.stepAt - 2].reduce(0, +) / 38
        let end = g.track[g.backAt - 6..<g.backAt - 1].reduce(0, +) / 5
        let gr = base - end
        guard gr > 0.5 else { return (.nan, .nan, gr) }
        var atk = Double.nan
        for k in g.stepAt..<g.backAt where base - g.track[k] >= 0.632 * gr { atk = Double(k - g.stepAt) * tickMS; break }
        let startGR = base - g.track[g.backAt - 1]
        var rel = Double.nan
        for k in g.backAt..<g.track.count where base - g.track[k] <= remaining * startGR { rel = Double(k - g.backAt) * tickMS; break }
        return (atk, rel, gr)
    }

    /// Output RMS (dBFS) with silence in, after `settle` seconds.
    static func noise(_ d: ProcessorDescriptor, _ v: Values, seconds: Double = 2, settle: Double = 0.5) -> Double {
        let y = run(d, v, [Float](repeating: 0, count: samples(seconds)))
        let from = samples(settle)
        var a = 0.0
        for k in from..<y.l.count { a += Double(y.l[k] * y.l[k] + y.r[k] * y.r[k]) / 2 }
        return 10 * log10(max(a / Double(y.l.count - from), 1e-24))
    }

    /// Mean of the output (DC, dBFS) on a loud 1 kHz sine (a whole second: the tone itself
    /// leaves under −80 dB).
    static func dc(_ d: ProcessorDescriptor, _ v: Values, level: Double = -6) -> Double {
        let x = sine(1000, level, 2)
        let y = run(d, v, x).l
        let from = samples(1)
        let m = y[from...].reduce(0.0) { $0 + Double($1) } / Double(y.count - from)
        return db(abs(m))
    }

    /// Group delay (ms) at `f`: phase slope between f·0.97 and f·1.03.
    static func groupDelay(_ d: ProcessorDescriptor, _ v: Values, _ f: Double, level: Double = -30) -> Double {
        func phase(_ ff: Double) -> Double {
            let x = sine(ff, level, 0.6)
            let y = run(d, v, x).l
            let from = samples(0.4)
            let px = tone(x, ff, from: from, to: x.count).phase, py = tone(y, ff, from: from, to: x.count).phase
            return py - px
        }
        let f1 = f * 0.97, f2 = f * 1.03
        var dp = phase(f2) - phase(f1)
        while dp > Double.pi { dp -= 2 * Double.pi }
        while dp < -Double.pi { dp += 2 * Double.pi }
        return -dp / (2 * Double.pi * (f2 - f1)) * 1000
    }

    /// Level and pitch modulation on a steady tone: amplitude swing (dB peak to peak), its rate
    /// (Hz), and pitch swing (cents peak to peak). `tone` Hz at −18 dBFS for `seconds`.
    static func modulation(_ d: ProcessorDescriptor, _ v: Values, tone f: Double = 1000, seconds: Double = 6, channel: Int = 0, level: Double = -18) -> (amDB: Double, amHz: Double, fmCents: Double, fmHz: Double, fmPeakHz: Double) {
        let x = sine(f, level, seconds)
        let out = run(d, v, x)
        let y = channel == 0 ? out.l : out.r
        let from = samples(1)
        // Envelope: RMS per carrier cycle × 4.
        let win = max(8, Int(rate / f) * 4)
        var env: [Double] = []
        var i = from
        while i + win <= y.count { var a = 0.0; for k in i..<(i + win) { a += Double(y[k] * y[k]) }; env.append(sqrt(a / Double(win))); i += win }
        let envDB = env.map { db($0) }
        let am = (envDB.max() ?? 0) - (envDB.min() ?? 0)
        let amHz = crossings(env) * rate / Double(win) / 2
        // Pitch: rising zero crossings, interpolated, period → cents.
        var zc: [Double] = []
        for k in (from + 1)..<y.count where y[k - 1] < 0 && y[k] >= 0 {
            zc.append(Double(k - 1) + Double(-y[k - 1] / (y[k] - y[k - 1])))
        }
        var cents: [Double] = []
        for k in 1..<max(1, zc.count) { let per = zc[k] - zc[k - 1]; if per > 0 { cents.append(1200 * log2(rate / per / f)) } }
        // Smooth over 8 periods so the reading is the wobble, not the waveform's jitter.
        var sm: [Double] = []
        if cents.count > 16 { for k in 8..<cents.count { sm.append(cents[(k - 8)..<k].reduce(0, +) / 8) } }
        let fm = (sm.max() ?? 0) - (sm.min() ?? 0)
        let fmHz = sm.isEmpty ? 0 : crossings(sm) * f / 2
        // The strongest wobble rate in the pitch track (2 … 15 Hz, 0.05 Hz steps). Mean crossings
        // read a blend when two LFOs share the track (a slow sweep under a fast vibrato).
        var best = (hz: 0.0, mag: 0.0)
        let mean = sm.reduce(0, +) / Double(max(1, sm.count))
        for k in 0...260 {
            let hz = 2 + Double(k) * 0.05, w = 2 * Double.pi * hz / f
            var re = 0.0, im = 0.0
            for (t, c) in sm.enumerated() { re += (c - mean) * cos(w * Double(t)); im += (c - mean) * sin(w * Double(t)) }
            let mag = re * re + im * im
            if mag > best.mag { best = (hz, mag) }
        }
        return (am, amHz, fm, fmHz, best.hz)
    }

    /// Mean-crossings per sample of a series.
    static func crossings(_ s: [Double]) -> Double {
        guard s.count > 2 else { return 0 }
        let m = s.reduce(0, +) / Double(s.count)
        var c = 0
        for k in 1..<s.count where (s[k - 1] - m) * (s[k] - m) < 0 { c += 1 }
        return Double(c) / Double(s.count)
    }

    /// Magnitude response (dB) on a log grid from an impulse response of `seconds`, taken after
    /// a `preroll` of silence (so slow LFOs sit still for the measurement).
    static func impulseSpectrum(_ d: ProcessorDescriptor, _ v: Values, preroll: Double = 0.5, seconds: Double = 0.1, points: Int = 400, lo: Double = 40, hi: Double = 18000) -> (freqs: [Double], db: [Double]) {
        let pre = samples(preroll), n = samples(seconds)
        var x = [Float](repeating: 0, count: pre + n)
        x[pre] = 0.1
        let y = run(d, v, x).l
        let h = Array(y[pre..<(pre + n)])
        var fs: [Double] = [], out: [Double] = []
        for k in 0..<points {
            let f = lo * pow(hi / lo, Double(k) / Double(points - 1))
            var re = 0.0, im = 0.0
            let w = 2 * Double.pi * f / rate
            for t in 0..<h.count { re += Double(h[t]) * cos(w * Double(t)); im -= Double(h[t]) * sin(w * Double(t)) }
            fs.append(f); out.append(db(sqrt(re * re + im * im) / 0.1))
        }
        return (fs, out)
    }

    /// Notches deeper than `depth` dB under the local maximum (40 Hz – 18 kHz).
    static func notchCount(_ s: (freqs: [Double], db: [Double]), depth: Double = 10) -> Int {
        var count = 0
        let v = s.db
        for k in 2..<(v.count - 2) where v[k] < v[k - 1] && v[k] <= v[k + 1] {
            let left = v[max(0, k - 60)..<k].max() ?? v[k], right = v[(k + 1)..<min(v.count, k + 60)].max() ?? v[k]
            if min(left, right) - v[k] >= depth { count += 1 }
        }
        return count
    }

    /// Decay time (s): Schroeder integral of the output after a 5 ms noise burst, T20 (−5 … −25 dB)
    /// extrapolated to 60 dB. Both channels summed.
    static func rt60(_ d: ProcessorDescriptor, _ v: Values, seconds: Double = 8) -> Double {
        var x = [Float](repeating: 0, count: samples(seconds))
        var seed: UInt32 = 99
        for k in 0..<samples(0.005) { seed = seed &* 1_664_525 &+ 1_013_904_223; x[k] = Float(Int32(bitPattern: seed)) / Float(Int32.max) * 0.5 }
        let y = run(d, v, x)
        var e = [Double](repeating: 0, count: x.count)
        var acc = 0.0
        for k in stride(from: x.count - 1, through: 0, by: -1) { acc += Double(y.l[k] * y.l[k] + y.r[k] * y.r[k]); e[k] = acc }
        let top = e[samples(0.005)]
        guard top > 0 else { return 0 }
        var t5 = -1, t25 = -1
        for k in samples(0.005)..<x.count {
            let lv = 10 * log10(max(e[k] / top, 1e-30))
            if t5 < 0 && lv <= -5 { t5 = k }
            if t25 < 0 && lv <= -25 { t25 = k; break }
        }
        guard t5 >= 0, t25 > t5 else { return .nan }
        return Double(t25 - t5) / rate * 3
    }

    /// Slope (dB per octave) of the response between f1 and f2 = 2·f1.
    static func slope(_ d: ProcessorDescriptor, _ v: Values, _ f1: Double, level: Double = -30) -> Double {
        gain(d, v, f1 * 2, level: level) - gain(d, v, f1, level: level)
    }

    /// The frequency (on a 1/24-octave grid) with the highest gain between lo and hi.
    static func peakFrequency(_ d: ProcessorDescriptor, _ v: Values, lo: Double, hi: Double, level: Double = -30) -> (hz: Double, db: Double) {
        var best = (lo, -999.0)
        var f = lo
        while f <= hi { let g = gain(d, v, f, level: level, settle: 0.25); if g > best.1 { best = (f, g) }; f *= pow(2, 1.0 / 24) }
        return best
    }

    /// Q of a resonant peak at f0 with gain g0: f0 over the −3 dB bandwidth (1/48-octave search).
    static func qAround(_ d: ProcessorDescriptor, _ v: Values, f0: Double, g0: Double, level: Double = -30) -> Double {
        let half = g0 - 3
        var lo = f0, hi = f0
        while lo > 20 && gain(d, v, lo, level: level, settle: 0.25) > half { lo /= pow(2, 1.0 / 48) }
        while hi < 20000 && gain(d, v, hi, level: level, settle: 0.25) > half { hi *= pow(2, 1.0 / 48) }
        return f0 / max(hi - lo, 1e-3)
    }
}
