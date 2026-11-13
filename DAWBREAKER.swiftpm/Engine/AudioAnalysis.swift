// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import Accelerate

// MARK: - Pitch, tempo and key detection
//
// Pure functions over mono float samples. Nothing here runs on the audio thread: the live
// input analyzer (`LiveInputAnalyzer`) and the clip actions (`Session+ClipAnalysis`) call
// them on a background queue. Each allocates what it needs per call.
//
//   Pitch  YIN (de Cheveigné & Kawahara): cumulative-mean-normalised difference, first dip
//          under the threshold, parabolic refinement. Monophonic sources (voice, bass, guitar).
//   Tempo  Spectral-flux onset envelope (FFT 1024, hop 128 at ~22 kHz), autocorrelation,
//          a comb over the first four beat multiples on a 0.02-frame grid, a gentle prior
//          around 120 BPM. Half / double tempo can win on sparse material (the tempo panel's
//          ½× / 2× fix that).
//   Key    Chroma (FFT 8192, 65 Hz – 2.1 kHz, each frame normalised) correlated with the
//          Krumhansl–Kessler major / minor profiles in all 24 keys.

enum AudioAnalysis {

    // MARK: Results

    struct Pitch: Equatable {
        var hz: Double
        /// Nearest MIDI note.
        var midi: Int
        /// How far from that note, -50 … +50.
        var cents: Double
        /// 0 … 1, how periodic the window was (1 - the YIN dip).
        var clarity: Double
        var noteName: String { AudioAnalysis.noteName(midi) }
    }

    struct Key: Equatable {
        var root: Int
        var minor: Bool
        /// Correlation of the winner, and its lead over the runner-up.
        var correlation: Double
        var margin: Double
        /// The scale found from the root (Engine/ScaleDetect.swift): a mode, pentatonic or blues;
        /// nil = plain Major / Natural Minor.
        var scaleID: String? = nil
        var label: String {
            "\(MusicalKey.noteNames[root]) \(scaleID.map { MusicScale.named($0).shortName } ?? (minor ? "MIN" : "MAJ"))"
        }
    }

    struct Tempo: Equatable {
        var bpm: Double
        /// 0 … 1, the autocorrelation at the beat period over the envelope's energy.
        var confidence: Double
    }

    static func noteName(_ midi: Int) -> String {
        "\(MusicalKey.noteNames[((midi % 12) + 12) % 12])\(Int(floor(Double(midi) / 12)) - 1)"
    }

    /// The analysis rate: tempo and key work at about 22 kHz (48 k → 24 k, 44.1 k → 22.05 k).
    static func decimation(for sampleRate: Double) -> Int { max(1, Int((sampleRate / 22050).rounded())) }

    /// Stereo → mono, averaged in blocks of `factor` (a box filter, enough for analysis).
    /// `maxSeconds` caps how much is read (at the source rate).
    static func monoDecimated(left: UnsafePointer<Float>, right: UnsafePointer<Float>, frames: Int,
                              sampleRate: Double, maxSeconds: Double = .infinity) -> (samples: [Float], rate: Double) {
        let factor = decimation(for: sampleRate)
        let limit = maxSeconds.isFinite ? min(frames, Int(maxSeconds * sampleRate)) : frames
        let count = limit / factor
        var out = [Float](repeating: 0, count: count)
        let scale = 0.5 / Float(factor)
        for i in 0..<count {
            var s: Float = 0
            let base = i * factor
            for k in 0..<factor { s += left[base + k] + right[base + k] }
            out[i] = s * scale
        }
        return (out, sampleRate / Double(factor))
    }

    // MARK: Pitch (YIN)

    static let yinThreshold: Float = 0.15

    /// The fundamental of a monophonic window, or nil when it is too quiet or not periodic.
    /// The window should hold at least two periods of `minHz` (2048 samples at 48 kHz covers 50 Hz).
    static func pitch(_ x: [Float], sampleRate: Double, minHz: Double = 50, maxHz: Double = 1500, gateRMS: Float = 0.003) -> Pitch? {
        let n = x.count
        let w = n / 2
        guard w > 8, sampleRate > 0 else { return nil }
        var rms: Float = 0
        x.withUnsafeBufferPointer { vDSP_rmsqv($0.baseAddress!, 1, &rms, vDSP_Length(n)) }
        guard rms >= gateRMS else { return nil }
        let tauMin = max(2, Int(sampleRate / maxHz))
        let tauMax = min(w - 1, Int(sampleRate / minHz))
        guard tauMax > tauMin + 2 else { return nil }

        // Difference function d(τ) = Σ (x[j] − x[j+τ])², then the cumulative-mean normalisation.
        var d = [Float](repeating: 0, count: tauMax + 2)
        var diff = [Float](repeating: 0, count: w)
        x.withUnsafeBufferPointer { xp in
            let base = xp.baseAddress!
            for tau in 1...(tauMax + 1) {
                vDSP_vsub(base + tau, 1, base, 1, &diff, 1, vDSP_Length(w))   // x[j] − x[j+τ]
                var s: Float = 0
                vDSP_svesq(diff, 1, &s, vDSP_Length(w))
                d[tau] = s
            }
        }
        var cmnd = [Float](repeating: 1, count: tauMax + 2)
        var running: Float = 0
        for tau in 1...(tauMax + 1) {
            running += d[tau]
            cmnd[tau] = running > 0 ? d[tau] * Float(tau) / running : 1
        }

        // First dip under the threshold (then down to its floor); else the deepest dip if it is clear enough.
        var best = -1
        var tau = tauMin
        while tau <= tauMax {
            if cmnd[tau] < yinThreshold {
                while tau + 1 <= tauMax && cmnd[tau + 1] < cmnd[tau] { tau += 1 }
                best = tau
                break
            }
            tau += 1
        }
        if best < 0 {
            var m: Float = .greatestFiniteMagnitude
            for t in tauMin...tauMax where cmnd[t] < m { m = cmnd[t]; best = t }
            guard m < 0.35 else { return nil }
        }

        // Parabolic interpolation on the normalised curve.
        var period = Double(best)
        if best > 1 && best < tauMax + 1 {
            let a = Double(cmnd[best - 1]), b = Double(cmnd[best]), c = Double(cmnd[best + 1])
            let den = a - 2 * b + c
            if abs(den) > 1e-12 { period += max(-0.5, min(0.5, 0.5 * (a - c) / den)) }
        }
        let hz = sampleRate / period
        guard hz.isFinite, hz >= minHz * 0.9, hz <= maxHz * 1.1 else { return nil }
        let exact = 69 + 12 * log2(hz / 440)
        let nearest = Int(exact.rounded())
        return Pitch(hz: hz, midi: nearest, cents: (exact - Double(nearest)) * 100, clarity: Double(max(0, 1 - cmnd[best])))
    }

    /// Pitch Detection on a whole clip: YIN over 2048-sample windows (hop 1024), the voiced,
    /// clear windows vote for their nearest note, the winner's median cents give its tuning.
    /// Nil when too little of the clip is pitched (a drum loop, noise, silence).
    static func dominantPitch(_ x: [Float], sampleRate: Double, window: Int = 2048, hop: Int = 1024,
                              minClarity: Double = 0.8, progress: ((Double) -> Void)? = nil) -> Pitch? {
        guard x.count >= window else { return nil }
        let total = max(1, (x.count - window) / hop + 1)
        var votes: [Int: [Double]] = [:]
        var windows = 0, voiced = 0
        var start = 0
        while start + window <= x.count {
            windows += 1
            if let p = pitch(Array(x[start..<(start + window)]), sampleRate: sampleRate), p.clarity >= minClarity {
                voiced += 1
                votes[p.midi, default: []].append(p.cents)
            }
            start += hop
            if windows % 64 == 0 { progress?(Double(windows) / Double(total)) }
        }
        guard voiced >= 3, Double(voiced) / Double(max(windows, 1)) >= 0.15,
              let best = votes.max(by: { $0.value.count != $1.value.count ? $0.value.count < $1.value.count : $0.key > $1.key }) else { return nil }
        let cents = best.value.sorted()[best.value.count / 2]
        let hz = 440 * pow(2, (Double(best.key) + cents / 100 - 69) / 12)
        return Pitch(hz: hz, midi: best.key, cents: cents, clarity: Double(best.value.count) / Double(voiced))
    }

    // MARK: Tempo

    static let onsetFFT = 1024
    static let onsetHop = 128

    /// Spectral flux (log magnitude rises, summed), with a ±0.25 s moving mean taken off.
    static func onsetEnvelope(_ x: [Float], sampleRate: Double) -> (envelope: [Float], frameRate: Double) {
        let n = onsetFFT, hop = onsetHop, half = n / 2
        let frameRate = sampleRate / Double(hop)
        guard x.count >= n * 2 else { return ([], frameRate) }
        let fft = RealFFT(size: n)
        var window = [Float](repeating: 0, count: n)
        vDSP_hann_window(&window, vDSP_Length(n), Int32(vDSP_HANN_NORM))
        var frame = [Float](repeating: 0, count: n)
        var re = [Float](repeating: 0, count: half), im = [Float](repeating: 0, count: half)
        var mag = [Float](repeating: 0, count: half)
        var prev = [Float](repeating: 0, count: half)
        var raw: [Float] = []
        raw.reserveCapacity(x.count / hop + 1)
        var first = true
        var start = 0
        x.withUnsafeBufferPointer { xp in
            while start + n <= x.count {
                vDSP_vmul(xp.baseAddress! + start, 1, window, 1, &frame, 1, vDSP_Length(n))
                re.withUnsafeMutableBufferPointer { rp in
                    im.withUnsafeMutableBufferPointer { ip in
                        frame.withUnsafeBufferPointer { fp in fft.forward(fp.baseAddress!, realp: rp.baseAddress!, imagp: ip.baseAddress!) }
                    }
                }
                var flux: Float = 0
                for k in 1..<half {
                    let m = log1pf(500 * sqrtf(re[k] * re[k] + im[k] * im[k]))   // vDSP's forward is 2× the DFT
                    mag[k] = m
                    if !first { let r = m - prev[k]; if r > 0 { flux += r } }
                }
                swap(&mag, &prev)
                raw.append(first ? 0 : flux)
                first = false
                start += hop
            }
        }
        // Take off the local mean so steady noise and slow swells don't count as beats.
        let reach = max(1, Int(frameRate * 0.25))
        var sums = [Double](repeating: 0, count: raw.count + 1)
        for i in 0..<raw.count { sums[i + 1] = sums[i] + Double(raw[i]) }
        var env = [Float](repeating: 0, count: raw.count)
        for i in 0..<raw.count {
            let a = max(0, i - reach), b = min(raw.count, i + reach + 1)
            let mean = (sums[b] - sums[a]) / Double(b - a)
            env[i] = max(0, raw[i] - Float(mean))
        }
        return (env, frameRate)
    }

    /// The beat rate of an onset envelope, in `range`.
    static func tempo(envelope env: [Float], frameRate: Double, range: ClosedRange<Double> = 60...190) -> Tempo? {
        let n = env.count
        guard Double(n) > frameRate * 3 else { return nil }
        // A 3-tap smooth widens each onset so sub-frame beat periods still line up.
        var e = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let a = env[max(0, i - 1)], b = env[i], c = env[min(n - 1, i + 1)]
            e[i] = 0.25 * a + 0.5 * b + 0.25 * c
        }
        var mean: Float = 0
        vDSP_meanv(e, 1, &mean, vDSP_Length(n))
        for i in 0..<n { e[i] -= mean }

        let minLag = frameRate * 60 / range.upperBound
        let maxLag = frameRate * 60 / range.lowerBound
        let lagLimit = min(n - 1, Int(4 * maxLag) + 2)
        guard lagLimit > Int(minLag) + 2 else { return nil }
        var ac = [Double](repeating: 0, count: lagLimit + 1)
        e.withUnsafeBufferPointer { ep in
            let p = ep.baseAddress!
            for lag in 0...lagLimit {
                var s: Float = 0
                vDSP_dotpr(p, 1, p + lag, 1, &s, vDSP_Length(n - lag))
                ac[lag] = Double(s) / Double(n - lag)
            }
        }
        guard ac[0] > 0 else { return nil }

        func acAt(_ p: Double) -> Double {
            let i = Int(p), f = p - Double(i)
            guard i + 1 <= lagLimit else { return 0 }
            return ac[i] * (1 - f) + ac[i + 1] * f
        }
        func score(_ period: Double) -> Double {
            let bpm = 60 * frameRate / period
            let octaves = log2(bpm / 120)
            let prior = exp(-0.5 * octaves * octaves)
            var s = 0.0, count = 0.0
            for k in 1...4 where Double(k) * period + 1 <= Double(lagLimit) { s += acAt(Double(k) * period); count += 1 }
            return count > 0 ? prior * s / count : 0
        }
        var bestPeriod = minLag, bestScore = -Double.greatestFiniteMagnitude
        var p = minLag
        while p <= maxLag {
            let s = score(p)
            if s > bestScore { bestScore = s; bestPeriod = p }
            p += 0.02
        }
        var bpm = 60 * frameRate / bestPeriod
        if abs(bpm - bpm.rounded()) < 0.3 { bpm = bpm.rounded() }   // most music sits on whole BPM
        let confidence = max(0, min(1, acAt(bestPeriod) / ac[0]))
        return Tempo(bpm: (bpm * 10).rounded() / 10, confidence: confidence)
    }

    static func tempo(_ x: [Float], sampleRate: Double) -> Tempo? {
        let (env, rate) = onsetEnvelope(x, sampleRate: sampleRate)
        return tempo(envelope: env, frameRate: rate)
    }

    /// A loop is usually a whole number of bars long: if the clip's length fits a whole
    /// number of bars at a tempo within 2.5 % of the estimate, that tempo is the exact one.
    static func loopCorrected(_ bpm: Double, seconds: Double, beatsPerBar: Int) -> Double {
        guard seconds > 1, seconds <= 32, bpm > 0 else { return bpm }
        let bar = Double(max(1, beatsPerBar))
        let bars = (seconds * bpm / 60 / bar).rounded()
        guard bars >= 1 else { return bpm }
        let exact = bars * bar * 60 / seconds
        return abs(exact - bpm) / bpm <= 0.025 ? (exact * 10).rounded() / 10 : bpm
    }

    // MARK: Key

    static let majorProfile: [Double] = [6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88]
    static let minorProfile: [Double] = [6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17]

    /// Twelve pitch-class weights over the whole signal (each loud frame counts once).
    static func chroma(_ x: [Float], sampleRate: Double) -> [Double] {
        let n = 8192, hop = 4096, half = n / 2
        var total = [Double](repeating: 0, count: 12)
        guard x.count >= n, sampleRate > 0 else { return total }
        var classOfBin = [Int](repeating: -1, count: half)
        for k in 1..<half {
            let f = Double(k) * sampleRate / Double(n)
            guard f >= 65, f <= 2100 else { continue }
            let midi = Int((12 * log2(f / 440) + 69).rounded())
            classOfBin[k] = ((midi % 12) + 12) % 12
        }
        let fft = RealFFT(size: n)
        var window = [Float](repeating: 0, count: n)
        vDSP_hann_window(&window, vDSP_Length(n), Int32(vDSP_HANN_NORM))
        var frame = [Float](repeating: 0, count: n)
        var re = [Float](repeating: 0, count: half), im = [Float](repeating: 0, count: half)
        var start = 0
        x.withUnsafeBufferPointer { xp in
            while start + n <= x.count {
                vDSP_vmul(xp.baseAddress! + start, 1, window, 1, &frame, 1, vDSP_Length(n))
                re.withUnsafeMutableBufferPointer { rp in
                    im.withUnsafeMutableBufferPointer { ip in
                        frame.withUnsafeBufferPointer { fp in fft.forward(fp.baseAddress!, realp: rp.baseAddress!, imagp: ip.baseAddress!) }
                    }
                }
                var c = [Double](repeating: 0, count: 12)
                for k in 1..<half where classOfBin[k] >= 0 {
                    c[classOfBin[k]] += Double(sqrtf(re[k] * re[k] + im[k] * im[k]))
                }
                let peak = c.max() ?? 0
                if peak > 1e-3 * Double(n) { for i in 0..<12 { total[i] += c[i] / peak } }
                start += hop
            }
        }
        return total
    }

    static func key(fromChroma c: [Double]) -> Key? {
        guard c.count == 12, c.reduce(0, +) > 0 else { return nil }
        func pearson(_ a: [Double], _ b: [Double]) -> Double {
            let ma = a.reduce(0, +) / 12, mb = b.reduce(0, +) / 12
            var num = 0.0, da = 0.0, db = 0.0
            for i in 0..<12 { let x = a[i] - ma, y = b[i] - mb; num += x * y; da += x * x; db += y * y }
            return da > 0 && db > 0 ? num / sqrt(da * db) : 0
        }
        var scored: [(Double, Int, Bool)] = []
        for minor in [false, true] {
            let profile = minor ? minorProfile : majorProfile
            for root in 0..<12 {
                let rotated = (0..<12).map { profile[(($0 - root) % 12 + 12) % 12] }
                scored.append((pearson(c, rotated), root, minor))
            }
        }
        scored.sort { $0.0 > $1.0 }
        let best = scored[0]
        return Key(root: best.1, minor: best.2, correlation: best.0, margin: best.0 - scored[1].0,
                   scaleID: ScaleDetect.scaleID(chroma: c, root: best.1, minor: best.2))
    }

    static func key(_ x: [Float], sampleRate: Double) -> Key? { key(fromChroma: chroma(x, sampleRate: sampleRate)) }
}
