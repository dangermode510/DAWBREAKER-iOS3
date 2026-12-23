// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - PLATINUM SYNTH: what a source plays from (made off the audio thread)
//
// A source's sound is a decoded sample (sampler, granular) plus, in Full analysis, the data
// the resynthesis elements read: a pitch line, harmonic partial amplitudes and a magnitude
// spectrogram with its smoothed envelope. Everything here runs on the design queue
// (Stock/Kit/PlatinumSynthStock.swift) and is handed to the audio thread finished and
// read-only. Built-in sources ("gen:…") are synthesised here, so no audio file ships.

/// One source's analysed sound. Immutable once made.
final class PlatinumSourceData {
    enum Mode: String { case full, sample }
    let sample: KitSampleData
    let mode: Mode
    /// Pitch the sample sits at (Hz) as analysis found it, 0 when none (noise, drums, Sample mode).
    let detectedHz: Float
    /// Harmonic amplitudes: `harmFrames` frames of `harmonics` partials, one frame every
    /// `harmHop` samples (0 frames in Sample mode).
    let harm: UnsafeMutablePointer<Float>
    let harmFrames: Int
    static let harmonics = 96
    let harmHop: Int
    /// The analysed pitch per harmonic frame, in semitones from `detectedHz` (0 unvoiced).
    let contour: UnsafeMutablePointer<Float>
    /// Magnitudes of `specBins` bins (FFT `specSize`) per frame, one frame every `specHop` samples.
    let spec: UnsafeMutablePointer<Float>
    let specFrames: Int
    static let specSize = 512
    static let specBins = specSize / 2 + 1
    let specHop: Int
    /// The smoothed spectral envelope per spectrogram frame: `envBands` log-spaced bands from
    /// 40 Hz to Nyquist (formant shaping).
    let env: UnsafeMutablePointer<Float>
    static let envBands = 32
    let sampleRate: Float

    // The face's pictures (main thread reads; small).
    let overview: [Float]
    let partialPicture: [Float]
    let pitchPicture: [Float]
    let spectroPicture: [Float]   // 64 columns × 24 rows, 0…1
    let voicedShare: Float

    var analysed: Bool { mode == .full && harmFrames > 0 }
    var name: String { sample.name }

    init(sample: KitSampleData, mode: Mode, detectedHz: Float, harm: [Float], harmFrames: Int, harmHop: Int, contour: [Float],
         spec: [Float], specFrames: Int, specHop: Int, env: [Float], sampleRate: Float,
         overview: [Float], partialPicture: [Float], pitchPicture: [Float], spectroPicture: [Float], voicedShare: Float) {
        self.sample = sample
        self.mode = mode
        self.detectedHz = detectedHz
        func copy(_ a: [Float]) -> UnsafeMutablePointer<Float> {
            let p = UnsafeMutablePointer<Float>.allocate(capacity: max(a.count, 1))
            p.initialize(repeating: 0, count: max(a.count, 1))
            for i in a.indices { p[i] = a[i] }
            return p
        }
        self.harm = copy(harm); self.harmFrames = harmFrames; self.harmHop = max(harmHop, 1)
        self.contour = copy(contour)
        self.spec = copy(spec); self.specFrames = specFrames; self.specHop = max(specHop, 1)
        self.env = copy(env)
        self.sampleRate = sampleRate
        self.overview = overview; self.partialPicture = partialPicture; self.pitchPicture = pitchPicture
        self.spectroPicture = spectroPicture; self.voicedShare = voicedShare
    }

    deinit { harm.deallocate(); contour.deallocate(); spec.deallocate(); env.deallocate() }

    /// Envelope (linear) at frequency `hz` for spectrogram frame position `f` (fractional).
    @inline(__always) func envelope(_ hz: Float, frame f: Float) -> Float {
        guard specFrames > 0 else { return 1 }
        let b = PlatinumSourceData.band(hz, sampleRate: sampleRate)
        let fi = min(max(Int(f), 0), specFrames - 1)
        let bi = min(max(Int(b), 0), PlatinumSourceData.envBands - 1), bj = min(bi + 1, PlatinumSourceData.envBands - 1)
        let t = min(max(b - Float(bi), 0), 1)
        let row = env + fi * PlatinumSourceData.envBands
        return row[bi] + (row[bj] - row[bi]) * t
    }

    /// Fractional envelope band of a frequency.
    @inline(__always) static func band(_ hz: Float, sampleRate: Float) -> Float {
        let lo: Float = 40, hi = max(sampleRate * 0.5, 100)
        let x = log2f(max(hz, lo) / lo) / log2f(hi / lo)
        return x * Float(envBands - 1)
    }
}

/// Everything the audio thread is handed at once: the four sources' data and the FX slots'
/// memory. Unchanged parts are the same objects as in the last hand-over, so the audio thread
/// keeps their state (a reverb tail, a playing sample) across a swap.
final class PlatinumAssets {
    let sources: [PlatinumSourceData?]
    let fxMemory: [PlatinumFXMemory?]
    let sampleRate: Double
    /// Per source, why it has no data (nil: fine or empty), for the face.
    let errors: [String?]
    init(sources: [PlatinumSourceData?], fxMemory: [PlatinumFXMemory?], sampleRate: Double, errors: [String?] = []) {
        self.sources = sources
        self.fxMemory = fxMemory
        self.sampleRate = sampleRate
        self.errors = errors
    }
}

/// An FX slot's delay memory (zeroed), sized for its type at one sample rate.
final class PlatinumFXMemory {
    let type: Int
    let frames: Int
    let base: UnsafeMutablePointer<Float>
    let sampleRate: Double
    init(type: Int, sampleRate: Double) {
        self.type = type
        self.sampleRate = sampleRate
        frames = PlatinumFXMemory.frames(type: type, sampleRate: sampleRate)
        base = .allocate(capacity: max(frames, 1))
        base.initialize(repeating: 0, count: max(frames, 1))
    }
    deinit { base.deallocate() }

    /// Samples of memory a type needs (0: none).
    static func frames(type: Int, sampleRate: Double) -> Int {
        switch type {
        case 1: return Int(0.05 * sampleRate) * 2 + 8                  // chorus: two 50 ms lines
        case 2: return Int(1.6 * sampleRate) * 2 + 8                   // tape delay: two 1.6 s lines
        case 3: return PlatinumPlateLines.memory(sampleRate: sampleRate)    // plate
        default: return 0
        }
    }
}

// MARK: - Analysis

enum PlatinumAnalyzer {
    /// Longest stretch analysed for resynthesis (the sampler plays the whole sound).
    static let maxSeconds = 12.0

    /// Off the audio thread: the data for one source.
    static func analyse(_ s: KitSampleData, mode: PlatinumSourceData.Mode, sampleRate: Double) -> PlatinumSourceData {
        let rate = Float(sampleRate)
        let overview = overviewOf(s)
        guard mode == .full, s.frames > 2048 else {
            return PlatinumSourceData(sample: s, mode: mode == .full && s.frames <= 2048 ? .sample : mode, detectedHz: 0,
                                      harm: [], harmFrames: 0, harmHop: 512, contour: [], spec: [], specFrames: 0, specHop: 256,
                                      env: [], sampleRate: rate, overview: overview, partialPicture: [], pitchPicture: [],
                                      spectroPicture: [], voicedShare: 0)
        }
        let n = min(s.frames, Int(maxSeconds * sampleRate))
        var mono = [Float](repeating: 0, count: n)
        for i in 0..<n { mono[i] = 0.5 * (s.left[i] + s.right[i]) }

        // 1. Pitch line (autocorrelation, normalised difference: the YIN rule).
        let hop = 512
        var w = 1024
        while Double(w) < 2.2 * sampleRate / 50 { w <<= 1 }
        let frames = max(1, (n - w) / hop + 1)
        let corrFFT = KitFFT(size: w * 2)
        var f0 = [Float](repeating: 0, count: frames)
        var voiced = [Bool](repeating: false, count: frames)
        var re = [Float](repeating: 0, count: w * 2), im = [Float](repeating: 0, count: w * 2)
        let tauMin = max(2, Int(sampleRate / 1500)), tauMax = min(w - 1, Int(sampleRate / 50))
        var d = [Float](repeating: 0, count: tauMax + 2)
        for f in 0..<frames {
            let at = f * hop
            var energy: Float = 0
            for i in 0..<(w * 2) { re[i] = 0; im[i] = 0 }
            for i in 0..<w where at + i < n { re[i] = mono[at + i]; energy += mono[at + i] * mono[at + i] }
            guard energy / Float(w) > 1e-6 else { continue }
            re.withUnsafeMutableBufferPointer { r in im.withUnsafeMutableBufferPointer { m in corrFFT.transform(r.baseAddress!, m.baseAddress!, inverse: false) } }
            for i in 0..<(w * 2) { re[i] = re[i] * re[i] + im[i] * im[i]; im[i] = 0 }
            re.withUnsafeMutableBufferPointer { r in im.withUnsafeMutableBufferPointer { m in corrFFT.transform(r.baseAddress!, m.baseAddress!, inverse: true) } }
            let r0 = re[0]
            var running: Float = 0
            d[0] = 1
            for tau in 1...tauMax {
                let diff = max(0, 2 * (r0 - re[tau]))
                running += diff
                d[tau] = running > 0 ? diff * Float(tau) / running : 1
            }
            var best = -1
            var tau = tauMin
            while tau < tauMax {
                if d[tau] < 0.15 {
                    while tau + 1 < tauMax && d[tau + 1] < d[tau] { tau += 1 }
                    best = tau
                    break
                }
                tau += 1
            }
            if best < 0 {
                var m = Float.greatestFiniteMagnitude
                for t in tauMin..<tauMax where d[t] < m { m = d[t]; best = t }
                if m > 0.35 { best = -1 }
            }
            guard best > tauMin, best < tauMax else { continue }
            let a = d[best - 1], b = d[best], c = d[best + 1]
            let den = a - 2 * b + c
            let shift = abs(den) > 1e-9 ? 0.5 * (a - c) / den : 0
            f0[f] = rate / (Float(best) + max(-1, min(1, shift)))
            voiced[f] = true
        }
        let voicedCount = voiced.filter { $0 }.count
        let voicedShare = Float(voicedCount) / Float(frames)
        var detected: Float = 0
        if voicedCount >= max(3, frames / 10) {
            let semis = (0..<frames).filter { voiced[$0] }.map { 12 * log2f(f0[$0] / 440) }.sorted()
            detected = 440 * powf(2, semis[semis.count / 2] / 12)
        }
        // Unvoiced frames hold the nearest voiced pitch (no jumps in the line).
        var contour = [Float](repeating: 0, count: frames)
        if detected > 0 {
            var last: Float = 0
            for f in 0..<frames {
                if voiced[f] { last = 12 * log2f(f0[f] / detected) }
                contour[f] = max(-24, min(24, last))
            }
        }

        // 2. Harmonic amplitudes per frame (Hann window, peak near each harmonic).
        let hN = w
        let hFFT = KitFFT(size: hN)
        let hBins = hN / 2
        let H = PlatinumSourceData.harmonics
        var harm = [Float](repeating: 0, count: frames * H)
        var hre = [Float](repeating: 0, count: hN), him = [Float](repeating: 0, count: hN)
        let hann = (0..<hN).map { 0.5 - 0.5 * cosf(2 * Float.pi * Float($0) / Float(hN)) }
        let binHz = rate / Float(hN)
        for f in 0..<frames {
            let at = f * hop
            for i in 0..<hN { hre[i] = at + i < n ? mono[at + i] * hann[i] : 0; him[i] = 0 }
            hre.withUnsafeMutableBufferPointer { r in him.withUnsafeMutableBufferPointer { m in hFFT.transform(r.baseAddress!, m.baseAddress!, inverse: false) } }
            let fund = detected > 0 ? detected * powf(2, contour[f] / 12) : 130.81
            for k in 1...H {
                let hz = fund * Float(k)
                guard hz < rate * 0.45 else { break }
                let c = Int((hz / binHz).rounded())
                var m: Float = 0
                for b in max(1, c - 1)...min(hBins - 1, c + 1) { m = max(m, sqrtf(hre[b] * hre[b] + him[b] * him[b])) }
                harm[f * H + k - 1] = 4 * m / Float(hN)
            }
        }
        // Loudest frame's partials sum to about 0.5 (a saw's level in this synth).
        var loudest: Float = 0
        for f in 0..<frames {
            var sum: Float = 0
            for k in 0..<H { sum += harm[f * H + k] }
            loudest = max(loudest, sum)
        }
        if loudest > 1e-6 { let g = 0.9 / loudest; for i in harm.indices { harm[i] *= g } }

        // 3. Spectrogram and its envelope.
        let sN = PlatinumSourceData.specSize, sBins = PlatinumSourceData.specBins, sHop = 256
        let sFrames = max(1, (n - sN) / sHop + 1)
        let sFFT = KitFFT(size: sN)
        var spec = [Float](repeating: 0, count: sFrames * sBins)
        var env = [Float](repeating: 0, count: sFrames * PlatinumSourceData.envBands)
        var sre = [Float](repeating: 0, count: sN), sim = [Float](repeating: 0, count: sN)
        let shann = (0..<sN).map { 0.5 - 0.5 * cosf(2 * Float.pi * Float($0) / Float(sN)) }
        var peak: Float = 0
        let bands = PlatinumSourceData.envBands
        for f in 0..<sFrames {
            let at = f * sHop
            for i in 0..<sN { sre[i] = at + i < n ? mono[at + i] * shann[i] : 0; sim[i] = 0 }
            sre.withUnsafeMutableBufferPointer { r in sim.withUnsafeMutableBufferPointer { m in sFFT.transform(r.baseAddress!, m.baseAddress!, inverse: false) } }
            for b in 0..<sBins {
                let m = 4 * sqrtf(sre[b] * sre[b] + sim[b] * sim[b]) / Float(sN)
                spec[f * sBins + b] = m
                peak = max(peak, m)
            }
            // Envelope: the loudest bin within each band, then smoothed across bands.
            var e = [Float](repeating: 0, count: bands)
            var count = [Int](repeating: 0, count: bands)
            for b in 1..<sBins {
                let hz = Float(b) * rate / Float(sN)
                let k = Int(PlatinumSourceData.band(hz, sampleRate: rate).rounded())
                guard k >= 0 && k < bands else { continue }
                e[k] = max(e[k], spec[f * sBins + b]); count[k] += 1
            }
            for k in 0..<bands where count[k] == 0 { e[k] = k > 0 ? e[k - 1] : 0 }
            for k in 0..<bands {
                let a = e[max(k - 1, 0)], b = e[k], c = e[min(k + 1, bands - 1)]
                env[f * bands + k] = 0.25 * a + 0.5 * b + 0.25 * c + 1e-6
            }
        }
        if peak > 1e-6 { let g = 0.25 / peak; for i in spec.indices { spec[i] *= g } }

        // Pictures for the face.
        let mid = frames / 3
        let partialPicture = (0..<64).map { harm[mid * H + $0] }
        let pitchPicture = (0..<200).map { i -> Float in
            let f = min(frames - 1, i * frames / 200)
            return voiced[f] ? contour[f] : .nan
        }
        var spectro = [Float](repeating: 0, count: 64 * 24)
        for c in 0..<64 {
            let f = min(sFrames - 1, c * sFrames / 64)
            for r in 0..<24 {
                let lo = Int(powf(Float(sBins - 1), Float(r) / 24)), hi = max(lo + 1, Int(powf(Float(sBins - 1), Float(r + 1) / 24)))
                var m: Float = 0
                for b in lo..<min(hi, sBins) { m = max(m, spec[f * sBins + b]) }
                spectro[c * 24 + r] = max(0, min(1, 1 + 20 * log10f(max(m / 0.25, 1e-5)) / 60))
            }
        }
        return PlatinumSourceData(sample: s, mode: .full, detectedHz: detected, harm: harm, harmFrames: frames, harmHop: hop,
                                  contour: contour, spec: spec, specFrames: sFrames, specHop: sHop, env: env, sampleRate: rate,
                                  overview: overview, partialPicture: partialPicture, pitchPicture: pitchPicture,
                                  spectroPicture: spectro, voicedShare: voicedShare)
    }

    static func overviewOf(_ s: KitSampleData, bins: Int = 320) -> [Float] {
        guard s.frames > 0 else { return [] }
        var out = [Float](repeating: 0, count: bins)
        for b in 0..<bins {
            let a = b * s.frames / bins, e = max(a + 1, (b + 1) * s.frames / bins)
            var m: Float = 0
            var i = a
            while i < min(e, s.frames) { m = max(m, abs(s.left[i]), abs(s.right[i])); i += 1 }
            out[b] = m
        }
        return out
    }
}

// MARK: - Built-in sources (synthesised, nothing shipped)

enum PlatinumGenerated {
    /// The built-in sounds by file name ("gen:<key>") and their names.
    static let all: [(key: String, name: String)] = [("gen:voice", "Breath Voice"), ("gen:glass", "Glass Bells"),
                                                     ("gen:tape", "Tape Dust"), ("gen:string", "Plucked String"),
                                                     ("gen:choir", "Air Choir")]
    static func isGenerated(_ file: String) -> Bool { file.hasPrefix("gen:") }
    static func name(_ file: String) -> String { all.first { $0.key == file }?.name ?? file }

    /// A built-in sound at `rate` (deterministic: the same every time). C3 root, peaks at -3 dBFS
    /// like a well-cut sample, so every built-in sound plays at the same loudness range.
    static func make(_ file: String, rate: Double) -> KitSampleData? {
        guard let s = draw(file, rate: rate) else { return nil }
        var peak: Float = 0
        for i in 0..<s.frames { peak = max(peak, abs(s.left[i]), abs(s.right[i])) }
        guard peak > 1e-6 else { return s }
        let g = 0.708 / peak
        let n = s.frames
        return KitSampleData(left: (0..<n).map { s.left[$0] * g }, right: (0..<n).map { s.right[$0] * g }, name: s.name)
    }

    private static func draw(_ file: String, rate: Double) -> KitSampleData? {
        let r = Float(rate)
        var seed: UInt32 = 0x9E37_79B9
        func noise() -> Float { seed ^= seed << 13; seed ^= seed >> 17; seed ^= seed << 5; return Float(seed) / 2_147_483_648 - 1 }
        let c3: Float = 130.8128
        switch file {
        case "gen:voice", "gen:choir":
            // A glottal pulse train with vibrato through three moving vowel resonances.
            let choir = file == "gen:choir"
            let n = Int(rate * (choir ? 4 : 3))
            var l = [Float](repeating: 0, count: n), rr = [Float](repeating: 0, count: n)
            var filters = [KitSVF](repeating: KitSVF(), count: 6)
            var phases: [Float] = choir ? [0, 0.3, 0.6] : [0]
            let detunes: [Float] = choir ? [0, 0.11, -0.13] : [0]
            for i in 0..<n {
                let t = Float(i) / r
                let vib = sinf(2 * .pi * 5.2 * t) * 0.25 * min(1, t * 2)
                var g: Float = 0
                for (k, d) in detunes.enumerated() {
                    phases[k] += c3 * powf(2, (vib + d) / 12) / r
                    if phases[k] >= 1 { phases[k] -= 1 }
                    let p = phases[k]
                    g += (p < 0.4 ? sinf(.pi * p / 0.4) : 0) - 0.3
                }
                g += noise() * (choir ? 0.25 : 0.08)
                // vowel moves from "ah" to "oh" to "ee"
                let m = t / Float(n) * r
                let f1 = 730 - 300 * m, f2 = 1090 + 900 * max(0, m - 0.5) * 2 - 300 * min(m, 0.5)
                let f3: Float = 2440
                for (j, f) in [f1, f2, f3].enumerated() {
                    filters[j].set(cutoff: f, resonance: 0.9, sampleRate: r)
                    filters[j + 3].set(cutoff: f * 1.01, resonance: 0.9, sampleRate: r)
                }
                var yl: Float = 0, yr: Float = 0
                for j in 0..<3 {
                    yl += filters[j].process(g, .bandpass) * (j == 0 ? 1 : 0.6)
                    yr += filters[j + 3].process(g, .bandpass) * (j == 0 ? 1 : 0.6)
                }
                let fade = min(1, t * 8) * min(1, (Float(n - i) / r) * 4)
                l[i] = yl * 0.35 * fade; rr[i] = yr * 0.35 * fade
            }
            return KitSampleData(left: l, right: rr, name: name(file))
        case "gen:glass":
            let n = Int(rate * 3)
            let ratios: [Float] = [1, 2.0, 2.76, 4.07, 5.4, 6.9, 8.93], decay: [Float] = [1.6, 1.2, 1.0, 0.8, 0.6, 0.45, 0.3]
            var l = [Float](repeating: 0, count: n), rr = [Float](repeating: 0, count: n)
            for (k, ratio) in ratios.enumerated() {
                let f = c3 * 2 * ratio, a = 0.3 / Float(k + 1).squareRoot()
                guard f < r * 0.45 else { continue }
                for i in 0..<n {
                    let t = Float(i) / r
                    let s = sinf(2 * .pi * f * t) * a * expf(-t / decay[k]) * min(1, t * 400)
                    l[i] += s * (k % 2 == 0 ? 1 : 0.7); rr[i] += s * (k % 2 == 0 ? 0.7 : 1)
                }
            }
            return KitSampleData(left: l, right: rr, name: name(file))
        case "gen:tape":
            // Filtered hiss, a 60-cycle hum and crackles: a dusty bed.
            let n = Int(rate * 4)
            var l = [Float](repeating: 0, count: n), rr = [Float](repeating: 0, count: n)
            var lp = KitSVF(), lp2 = KitSVF()
            lp.set(cutoff: 3500, resonance: 0.1, sampleRate: r); lp2.set(cutoff: 3200, resonance: 0.1, sampleRate: r)
            for i in 0..<n {
                let t = Float(i) / r
                var x = lp.process(noise() * 0.18, .lowpass) + sinf(2 * .pi * c3 * t) * 0.12 + sinf(2 * .pi * c3 * 2 * t) * 0.05
                var y = lp2.process(noise() * 0.18, .lowpass) + sinf(2 * .pi * c3 * t + 0.4) * 0.12
                if noise() > 0.9993 { x += noise() * 0.6; y += noise() * 0.6 }
                let fade = min(1, t * 20) * min(1, (Float(n - i) / r) * 4)
                l[i] = x * fade; rr[i] = y * fade
            }
            return KitSampleData(left: l, right: rr, name: name(file))
        case "gen:string":
            // A plucked string (delay line, averaging loss) at C3.
            let n = Int(rate * 2.5)
            let period = Int((r / c3).rounded())
            var line = (0..<period).map { _ in noise() }
            var out = [Float](repeating: 0, count: n)
            var w = 0
            for i in 0..<n {
                let a = line[w], b = line[(w + 1) % period]
                let y = 0.4985 * (a + b)
                line[w] = y
                w = (w + 1) % period
                out[i] = a * 0.5
            }
            return KitSampleData(left: out, right: out, name: name(file))
        default:
            return nil
        }
    }
}

// MARK: - The loader (design queue only)

/// Builds `PlatinumAssets` from the four sources' files and the FX slots' types, keeping what
/// it already made (same file, mode and rate; same slot type and rate) so unchanged parts stay
/// the same objects. Used on one queue only (the instance's design queue, or a test).
final class PlatinumLoader {
    struct Source: Equatable { let file: String; let name: String; let mode: PlatinumSourceData.Mode }
    /// Opens a file the app holds (main app: `KitSampleFiles.load`); nil when it can't be read.
    let open: (String, String, Double) -> KitSampleData?
    private var sources: [String: PlatinumSourceData] = [:]
    private var memory: [Int: PlatinumFXMemory] = [:]

    init(open: @escaping (String, String, Double) -> KitSampleData?) { self.open = open }

    /// The assets, and per source an error line (nil: fine or empty).
    func assets(_ files: [Source?], slotTypes: [Int], rate: Double) -> (PlatinumAssets, [String?]) {
        var out: [PlatinumSourceData?] = [], errors: [String?] = []
        var keep: [String: PlatinumSourceData] = [:]
        for f in files {
            guard let f, !f.file.isEmpty else { out.append(nil); errors.append(nil); continue }
            let key = "\(f.file)|\(f.mode.rawValue)|\(rate)"
            if let done = sources[key] { out.append(done); errors.append(nil); keep[key] = done; continue }
            let sample = PlatinumGenerated.isGenerated(f.file) ? PlatinumGenerated.make(f.file, rate: rate) : open(f.file, f.name, rate)
            guard let sample else { out.append(nil); errors.append("Couldn't read \(f.name)"); continue }
            guard sample.frames >= 64 else { out.append(nil); errors.append("\(f.name) is too short to play"); continue }
            let data = PlatinumAnalyzer.analyse(sample, mode: f.mode, sampleRate: rate)
            keep[key] = data
            out.append(data); errors.append(nil)
        }
        sources = keep
        var mem: [PlatinumFXMemory?] = []
        for (k, t) in slotTypes.enumerated() {
            guard PlatinumFXMemory.frames(type: t, sampleRate: rate) > 0 else { mem.append(nil); memory[k] = nil; continue }
            if let m = memory[k], m.type == t, m.sampleRate == rate { mem.append(m); continue }
            let m = PlatinumFXMemory(type: t, sampleRate: rate)
            memory[k] = m
            mem.append(m)
        }
        return (PlatinumAssets(sources: out, fxMemory: mem, sampleRate: rate, errors: errors), errors)
    }
}
