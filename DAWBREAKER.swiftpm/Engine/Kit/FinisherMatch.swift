// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - FINISHER: matching a reference's tone and dynamics
//
// With LOUDNESS TARGET on REFERENCE and a reference loaded (IMPORT REFERENCE or a sound dropped on
// the face), LISTEN's end sets the six EQ bands toward the reference's tone, and GLUE and LOUDNESS
// GAIN so the master moves like the reference: the same integrated loudness, and as near as GLUE
// can bring them the same MOMENTARY SPREAD (how far the 400 ms loudness swings, 10th to 90th
// percentile: punchy and open is wide, dense and squeezed is narrow) and LOUDNESS RANGE (the same
// over 3 s, the standard's LRA). Every setting stays editable; nothing changes until LISTEN ends.
//
// The mix and the reference are both measured as 10 ms steps (the loudest sample, the K-weighted
// power), and FINISHER's own chain (GLUE's curve and timing, the gain, the limiter at CEILING) is
// run over the mix's steps for each GLUE setting, so the choice is made on what FINISHER will do,
// not on a rule of thumb. tools/finishmatch checks the prediction against the real chain.

extension Finisher {
    static let stepSeconds = 0.01
    /// The longest LISTEN kept for matching (10 minutes of 10 ms steps).
    static let maxSteps = 60_000

    /// GLUE's compressor for an amount 0…1: threshold (dB) and ratio (FinisherDSP uses the same).
    @inline(__always) static func glueCurve(_ amount: Float) -> (threshold: Float, ratio: Float) {
        (-8 - amount * 16, 1.5 + amount * 2.5)
    }
    static let glueKneeDB: Float = 10
    static let glueAttackMs = 30.0, glueReleaseMs = 250.0, limiterReleaseMs = 80.0

    /// 10 ms steps of a sound: the loudest sample of either side, the K-weighted power of both
    /// sides summed (BS.1770 channel sum), and GLUE's detector (its 30 ms / 250 ms envelope of the
    /// louder side, averaged over the step: it hangs on the sound only, not on GLUE's setting).
    struct Envelope: Equatable {
        var peak: [Float] = []
        var power: [Float] = []
        var level: [Float] = []
        var count: Int { min(peak.count, power.count, level.count) }
    }

    /// GLUE's detector, sample by sample (FinisherDSP's KitCompressor runs the same).
    struct Detector {
        private var env: Float = 0
        private var att: Float = 0, rel: Float = 0
        mutating func set(sampleRate: Double) {
            att = Float(exp(-1 / (glueAttackMs * 0.001 * sampleRate))); rel = Float(exp(-1 / (glueReleaseMs * 0.001 * sampleRate)))
        }
        mutating func reset() { env = 0 }
        @inline(__always) mutating func next(_ a: Float) -> Float {
            env = a > env ? a + att * (env - a) : a + rel * (env - a)
            return env
        }
    }

    /// How a piece of music moves, measured the same way for the mix and the reference.
    struct Dynamics: Equatable {
        var lufs: Double
        /// Momentary (400 ms) loudness, 90th minus 10th percentile of the gated blocks (LU).
        var spread: Double
        /// Short-term (3 s) loudness range, 95th minus 10th percentile (LU, EBU Tech 3342 gating).
        var lra: Double
        var peakDB: Double
        var numbers: [Double] { [lufs, spread, lra, peakDB] }
        init(lufs: Double, spread: Double, lra: Double, peakDB: Double) {
            self.lufs = lufs; self.spread = spread; self.lra = lra; self.peakDB = peakDB
        }
        init?(_ n: [Double]?) {
            guard let n, n.count == 4 else { return nil }
            self.init(lufs: n[0], spread: n[1], lra: n[2], peakDB: n[3])
        }
    }

    /// The steps of a decoded sound (main thread or a worker).
    static func envelope(left: UnsafePointer<Float>, right: UnsafePointer<Float>, frames: Int, sampleRate: Double) -> Envelope {
        var kl = KitKWeight(), kr = KitKWeight(), detector = Detector()
        kl.set(sampleRate: sampleRate); kr.set(sampleRate: sampleRate); detector.set(sampleRate: sampleRate)
        let step = max(1, Int((stepSeconds * sampleRate).rounded()))
        var e = Envelope()
        e.peak.reserveCapacity(frames / step + 1); e.power.reserveCapacity(frames / step + 1); e.level.reserveCapacity(frames / step + 1)
        var peak: Float = 0, sum = 0.0, levels = 0.0, n = 0
        for i in 0..<frames {
            let l = left[i], r = right[i]
            let p = max(abs(l), abs(r))
            peak = max(peak, p)
            levels += Double(detector.next(p))
            let a = Double(kl.process(l)), b = Double(kr.process(r))
            sum += a * a + b * b; n += 1
            if n == step {
                e.peak.append(peak); e.power.append(Float(sum / Double(n))); e.level.append(Float(levels / Double(n)))
                peak = 0; sum = 0; levels = 0; n = 0
            }
        }
        return e
    }

    /// The sound's own dynamics (nothing applied).
    static func dynamics(of e: Envelope) -> Dynamics { measure(e, glue: 0, gainDB: 0, ceilingDB: 200) }

    /// FINISHER's chain run over the steps (GLUE 0…100, LOUDNESS GAIN, CEILING; `eqLoudnessDB`: how
    /// much the EQ moves the loudness), then measured.
    static func measure(_ e: Envelope, glue: Double, gainDB: Double, ceilingDB: Double, eqLoudnessDB: Double = 0) -> Dynamics {
        let n = e.count
        guard n > 0 else { return Dynamics(lufs: -120, spread: 0, lra: 0, peakDB: -120) }
        let ms = stepSeconds * 1000
        let limRel = Float(exp(-ms / limiterReleaseMs))
        let amount = Float(glue / 100), curve = glueCurve(amount), knee = glueKneeDB
        let drive = Float(pow(10, gainDB / 20)), ceiling = Float(pow(10, ceilingDB / 20))
        let eqPower = Float(pow(10, eqLoudnessDB / 10)), eqAmp = eqPower.squareRoot()
        var outPower = [Double](repeating: 0, count: n)
        var lim: Float = 1, top: Float = 0
        for j in 0..<n {
            let p = e.peak[j] * eqAmp, m = e.power[j] * eqPower
            var g: Float = 1
            if amount > 0 {
                let env = e.level[j] * eqAmp
                let db = 20 * log10f(max(env, 1e-6)), over = db - curve.threshold, r = curve.ratio
                var out = db
                if over > knee / 2 { out = curve.threshold + over / r } else if over > -knee / 2 {
                    let x = over + knee / 2
                    out = db + (1 / r - 1) * x * x / (2 * knee)
                }
                g = powf(10, (out - db) / 20)
            }
            let q = p * g * drive
            let want: Float = q > ceiling ? ceiling / q : 1
            lim = want < lim ? want : want + limRel * (lim - want)
            let k = g * drive * lim
            outPower[j] = Double(m * k * k)
            top = max(top, min(ceiling, q * lim))
        }
        // Momentary (400 ms) and short-term (3 s) blocks, both every 100 ms.
        func blocks(_ length: Int) -> [Double] {
            guard n >= length else { return n > 0 ? [outPower.reduce(0, +) / Double(n)] : [] }
            var out: [Double] = [], sum = outPower[0..<length].reduce(0, +)
            var start = 0
            out.append(sum / Double(length))
            while start + 10 + length <= n {
                for k in 0..<10 { sum += outPower[start + length + k] - outPower[start + k] }
                start += 10
                out.append(max(0, sum) / Double(length))
            }
            return out
        }
        func lu(_ x: Double) -> Double { -0.691 + 10 * log10(max(x, 1e-12)) }
        func percentile(_ v: [Double], _ p: Double) -> Double {
            guard !v.isEmpty else { return 0 }
            let s = v.sorted()
            return s[min(s.count - 1, max(0, Int((p * Double(s.count - 1)).rounded())))]
        }
        let momentary = blocks(40)
        let lufs = integrated(momentary)
        let gatedM = momentary.map(lu).filter { $0 > -70 && $0 > lufs - 20 }
        let spread = gatedM.count >= 2 ? percentile(gatedM, 0.9) - percentile(gatedM, 0.1) : 0
        // LRA: short-term blocks above −70, then above (their power mean − 20 LU).
        let short = blocks(300).filter { lu($0) > -70 }
        var lra = 0.0
        if n >= 300, !short.isEmpty {
            let gate = lu(short.reduce(0, +) / Double(short.count)) - 20
            let kept = short.map(lu).filter { $0 > gate }
            lra = kept.count >= 2 ? percentile(kept, 0.95) - percentile(kept, 0.1) : 0
        }
        return Dynamics(lufs: lufs, spread: spread, lra: lra, peakDB: 20 * log10(max(Double(top), 1e-6)))
    }

    /// The six EQ bands that move `heard` toward `reference` (MIRROR EQ's band powers), the way
    /// `settings` moves it toward a CHARACTER: octave-averaged, ±6 dB, half-dB steps.
    static func eqToward(heard: [Double], reference: [Double]) -> [Double] {
        guard heard.count == MirrorEQ.bands, reference.count == MirrorEQ.bands else { return [0, 0, 0, 0, 0, 0] }
        let h = heard.map { 10 * log10(max($0, 1e-20)) }, r = reference.map { 10 * log10(max($0, 1e-20)) }
        // Only bands both hold (above 90 dB under the loudest band): silence says nothing of tone.
        let floor = max(h.max() ?? 0, r.max() ?? 0) - 90
        var diffs: [Double?] = []
        for b in 0..<MirrorEQ.bands { diffs.append(h[b] > floor && r[b] > floor ? h[b] - r[b] : nil) }
        let used = diffs.compactMap { $0 }
        guard !used.isEmpty else { return [0, 0, 0, 0, 0, 0] }
        let mean = used.reduce(0, +) / Double(used.count)
        return eqHz.map { f -> Double in
            var s = 0.0, n = 0.0
            for b in 0..<MirrorEQ.bands {
                if let d = diffs[b], abs(log2(MirrorEQ.bandHz(b) / f)) <= 0.5 { s += d - mean; n += 1 }
            }
            return n > 0 ? max(-6, min(6, (-s / n * 2).rounded() / 2)) : 0
        }
    }

    /// How far the six EQ bands move the K-weighted loudness of a sound with these band powers (dB).
    static func eqLoudnessDB(spectrum: [Double], eq: [Double]) -> Double {
        guard spectrum.count == MirrorEQ.bands, eq.count == eqHz.count else { return 0 }
        let k = ImmersiveLoudnessMeter.kWeighting(sampleRate: 48_000)
        func weight(_ hz: Double) -> Double {
            let w = 2 * Double.pi * hz / 48_000
            func mag2(_ c: [Double]) -> Double {
                // b0, b1, b2, a1, a2
                let nr = c[0] + c[1] * cos(w) + c[2] * cos(2 * w), ni = -c[1] * sin(w) - c[2] * sin(2 * w)
                let dr = 1 + c[3] * cos(w) + c[4] * cos(2 * w), di = -c[3] * sin(w) - c[4] * sin(2 * w)
                return (nr * nr + ni * ni) / max(dr * dr + di * di, 1e-30)
            }
            return mag2(k.shelf) * mag2(k.highPass)
        }
        // The EQ's gain at a frequency: the bands' gains joined in log frequency, held past the ends.
        func gain(_ hz: Double) -> Double {
            if hz <= eqHz[0] { return eq[0] }
            if hz >= eqHz[eqHz.count - 1] { return eq[eq.count - 1] }
            var i = 0
            while hz > eqHz[i + 1] { i += 1 }
            let t = log2(hz / eqHz[i]) / log2(eqHz[i + 1] / eqHz[i])
            return eq[i] + t * (eq[i + 1] - eq[i])
        }
        var before = 0.0, after = 0.0
        for b in 0..<MirrorEQ.bands {
            let hz = MirrorEQ.bandHz(b), p = spectrum[b] * weight(hz)
            before += p; after += p * pow(10, gain(hz) / 10)
        }
        return before > 0 ? 10 * log10(after / before) : 0
    }

    struct Match: Equatable {
        var eq: [Double]
        var glue: Double
        var gain: Double
        /// What the chain is worked out to give, and what the reference measures.
        var predicted: Dynamics
        var reference: Dynamics
    }

    /// The settings that make what LISTEN heard move like the reference. Main thread or a worker.
    static func match(heardSpectrum: [Double], heard: Envelope, referenceSpectrum: [Double], reference: Dynamics,
                      ceilingDB: Double, eqAmount: Double) -> Match? {
        guard heard.count >= 40, reference.lufs > -70 else { return nil }
        let eq = eqToward(heard: heardSpectrum, reference: referenceSpectrum)
        let eqDB = eqLoudnessDB(spectrum: heardSpectrum, eq: eq.map { $0 * eqAmount })
        // For a GLUE: the gain (0…24 dB) that lands on the reference's loudness, by halving.
        func landed(_ glue: Double) -> (gain: Double, d: Dynamics) {
            var lo = 0.0, hi = 24.0
            if measure(heard, glue: glue, gainDB: lo, ceilingDB: ceilingDB, eqLoudnessDB: eqDB).lufs >= reference.lufs {
                return (lo, measure(heard, glue: glue, gainDB: lo, ceilingDB: ceilingDB, eqLoudnessDB: eqDB))
            }
            for _ in 0..<12 {
                let mid = (lo + hi) / 2
                if measure(heard, glue: glue, gainDB: mid, ceilingDB: ceilingDB, eqLoudnessDB: eqDB).lufs < reference.lufs { lo = mid } else { hi = mid }
            }
            let g = ((lo + hi) / 2 * 2).rounded() / 2
            return (g, measure(heard, glue: glue, gainDB: g, ceilingDB: ceilingDB, eqLoudnessDB: eqDB))
        }
        // How far from the reference it moves. Falling short of its loudness counts (GLUE must
        // not cost the loudness the gain can't make up); ending up louder doesn't (a mix already
        // louder than the reference stays as loud, GAIN only goes up, and GLUE is never used to
        // bring the level down).
        func cost(_ d: Dynamics) -> Double {
            abs(d.spread - reference.spread) + 0.5 * abs(d.lra - reference.lra) + 4 * max(0, reference.lufs - d.lufs - 0.5)
        }
        var best = (glue: 0.0, gain: 0.0, d: landed(0).d, cost: Double.infinity)
        func tryGlue(_ glue: Double) {
            let r = landed(glue), c = cost(r.d)
            if c < best.cost - 1e-9 { best = (glue, r.gain, r.d, c) }
        }
        for glue in stride(from: 0.0, through: 100, by: 10) { tryGlue(glue) }
        let around = best.glue
        for glue in stride(from: max(0, around - 8), through: min(100, around + 8), by: 2) { tryGlue(glue) }
        return Match(eq: eq, glue: best.glue, gain: best.gain, predicted: best.d, reference: reference)
    }
}
