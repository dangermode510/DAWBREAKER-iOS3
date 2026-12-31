// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
#if canImport(DAWNative)
import DAWNative
#endif

// MARK: - SUPER SAMPLER: resampler, bitcrusher, filters and drive (stock Audio FX)
//
// The knobs, the filter maths and each block's settings are Swift; the sample loop and its 32-frame
// control rate are the native core's (Native/SuperSampler.cpp). tools/supersampler/check.sh measures
// it on Linux; tools/native/check.sh holds it to the frozen Swift engine bit for bit.
//
// The signal, per channel:
//   INPUT gain → PRE FILTER → three creative stages in the ORDER picked (RATE, BITS, DRIVE)
//   → POST FILTER → NOISE → GAIN MATCH → MIX with the time-aligned dry → OUTPUT gain
// PRE and POST run at the host rate (they make no harmonics); the three stages run in the core.
//
// RATE is real sample-rate conversion, not a low-pass: the sound is band-limited by the
// anti-alias filter, sampled by a clock at the effective rate (with optional jitter, linked or
// independent per side, sampling at the exact fractional instant), and rebuilt at the core
// rate by hold, linear or windowed-sinc interpolation, then the reconstruction filter. Those
// three always run in that order whatever ORDER says; ORDER only moves the whole RATE block
// against BITS and DRIVE.
//
// The core runs at twice the host rate in HIGH and ULTRA (the shared half-band Oversampler2x),
// so drive harmonics and rates above the host rate are handled properly; ECO runs at the host
// rate. Latency is the same 23 samples in every mode (ECO and an idle core use a plain delay),
// so the reported latency never changes. The dry path for MIX is delayed by that and by the
// resampler's own group delay, so MIX never comb-filters.
//
// Every stage switch crossfades (no clicks) and an off stage costs nothing. Filters are TPT
// state-variable sections (stable at any cutoff, smooth under modulation).

enum SuperSampler {
    static let typeID = "danger.supersampler"
    static let orders = ["RATE › BITS › DRIVE", "RATE › DRIVE › BITS", "BITS › RATE › DRIVE",
                         "BITS › DRIVE › RATE", "DRIVE › RATE › BITS", "DRIVE › BITS › RATE"]
    static let filterModes = ["LOW PASS", "HIGH PASS", "BAND PASS"]
    static let slopes = ["12", "24", "36", "48", "60", "72", "84", "96"]
    static let driveModes = ["SOFT", "HARD", "TUBE", "TAPE", "FOLD", "DIGITAL", "FUZZ"]
    static let interpolations = ["HOLD", "LINEAR", "SINC"]
    static let qualities = ["ECO", "HIGH", "ULTRA"]
    static let minRate = 250.0, maxRate = 96_000.0

    static let params: [KitParam] = [
        .knob("ss.input", "INPUT", -24, 24, 0),
        .knob("ss.output", "OUTPUT", -24, 24, 0),
        .knob("ss.mix", "MIX", 0, 100, 100, .percent),
        .steps("ss.order", "ORDER", orders, 0),
        .steps("ss.quality", "QUALITY", qualities, 1),
        .toggle("ss.match", "GAIN MATCH"),
        // RATE
        .toggle("ss.rs.on", "RATE", on: true),
        .knob("ss.rate", "RATE", minRate, maxRate, 16_000, .hertz, log: true),
        .knob("ss.jitter", "JITTER", 0, 100, 0, .percent),
        .toggle("ss.aa", "ANTI-ALIAS", on: true),
        .knob("ss.aastr", "AA STRENGTH", 0, 100, 100, .percent),
        .toggle("ss.recon", "RECONSTRUCT", on: true),
        .steps("ss.interp", "INTERPOLATION", interpolations, 2),
        .steps("ss.clock", "CLOCKS", ["LINKED", "INDEPENDENT"], 0),
        // BITS
        .toggle("ss.bc.on", "BITS"),
        .knob("ss.bits", "BIT DEPTH", 3, 24, 8),
        .steps("ss.quant", "QUANTIZE", ["ROUND", "TRUNCATE"], 0),
        .steps("ss.dither", "DITHER", ["OFF", "RECT", "TRI"], 0),
        .knob("ss.shape", "NOISE SHAPING", 0, 100, 0, .percent),
        .steps("ss.bclink", "BIT STEREO", ["LINKED", "INDEPENDENT"], 0),
        // PRE / POST FILTER
        .toggle("ss.pre.on", "PRE FILTER"),
        .steps("ss.pre.mode", "PRE TYPE", filterModes, 0),
        .knob("ss.pre.freq", "PRE FREQ", 20, 20_000, 8_000, .hertz, log: true),
        .knob("ss.pre.res", "PRE RES", 0, 100, 0, .percent),
        .steps("ss.pre.slope", "PRE SLOPE", slopes, 1),
        .toggle("ss.post.on", "POST FILTER"),
        .steps("ss.post.mode", "POST TYPE", filterModes, 0),
        .knob("ss.post.freq", "POST FREQ", 20, 20_000, 6_000, .hertz, log: true),
        .knob("ss.post.res", "POST RES", 0, 100, 0, .percent),
        .steps("ss.post.slope", "POST SLOPE", slopes, 1),
        // DRIVE
        .toggle("ss.drv.on", "DRIVE"),
        .steps("ss.drv.mode", "DRIVE TYPE", driveModes, 0),
        .knob("ss.drv.drive", "DRIVE", 0, 36, 6),
        .knob("ss.drv.tone", "TONE", -100, 100, 0, .percent),
        .knob("ss.drv.bias", "BIAS", -100, 100, 0, .percent),
        .toggle("ss.drv.comp", "COMPENSATE", on: true),
        // NOISE
        .toggle("ss.noise.on", "NOISE"),
        .knob("ss.noise", "NOISE LEVEL", -90, -20, -60),
        .steps("ss.noise.color", "NOISE COLOR", ["WHITE", "PINK", "HISS"], 1),
    ]
    static let ix = KitIndex(params)
    static let input = ix["ss.input"], output = ix["ss.output"], mix = ix["ss.mix"], order = ix["ss.order"]
    static let quality = ix["ss.quality"], match = ix["ss.match"]
    static let rsOn = ix["ss.rs.on"], rate = ix["ss.rate"], jitter = ix["ss.jitter"], aa = ix["ss.aa"], aaStrength = ix["ss.aastr"]
    static let recon = ix["ss.recon"], interp = ix["ss.interp"], clock = ix["ss.clock"]
    static let bcOn = ix["ss.bc.on"], bits = ix["ss.bits"], quant = ix["ss.quant"], dither = ix["ss.dither"]
    static let shape = ix["ss.shape"], bcLink = ix["ss.bclink"]
    static let preOn = ix["ss.pre.on"], preMode = ix["ss.pre.mode"], preFreq = ix["ss.pre.freq"], preRes = ix["ss.pre.res"], preSlope = ix["ss.pre.slope"]
    static let postOn = ix["ss.post.on"], postMode = ix["ss.post.mode"], postFreq = ix["ss.post.freq"], postRes = ix["ss.post.res"], postSlope = ix["ss.post.slope"]
    static let drvOn = ix["ss.drv.on"], drvMode = ix["ss.drv.mode"], drvDrive = ix["ss.drv.drive"], drvTone = ix["ss.drv.tone"]
    static let drvBias = ix["ss.drv.bias"], drvComp = ix["ss.drv.comp"]
    static let noiseOn = ix["ss.noise.on"], noise = ix["ss.noise"], noiseColor = ix["ss.noise.color"]

    /// The fixed latency (the half-band oversampler's; ECO and an idle core delay by the same).
    static let latency = Oversampler2x.latency

    /// Resampler group delay in effective-rate periods, by interpolation (hold, linear, sinc).
    static func interpolationDelay(_ mode: Int) -> Double { mode == 0 ? 0.5 : mode == 1 ? 1 : 3 }

    /// Anti-alias corner for an effective rate: 0.45 × rate at full strength, 0.8 × rate at 0
    /// (the folding comes back as the strength goes down).
    static func antiAliasHz(rate: Double, strength: Double) -> Double { rate * 0.5 * (1.6 - 0.7 * min(1, max(0, strength))) }

    /// Low-frequency group delay (seconds) of a Butterworth cascade of `n` sections at `hz`:
    /// Σ 1 / (Q·ω) per section. MIX delays the dry by it so the blend never comb-filters.
    static func cascadeDelay(sections n: Int, hz: Double) -> Double {
        guard n > 0, hz > 0 else { return 0 }
        var d = 0.0
        for k in 0..<n { d += 1 / (sectionQ(k, of: n, resonance: 0) * 2 * Double.pi * hz) }
        return d
    }
    /// The anti-alias and reconstruction filters' delay at a rate (seconds).
    static func resamplerFilterDelay(rate: Double, aaOn: Bool, strength: Double, reconOn: Bool, quality: Int, coreRate: Double) -> Double {
        let sec = sections(quality: quality), limit = 0.45 * coreRate
        return (aaOn ? cascadeDelay(sections: sec.aa, hz: min(antiAliasHz(rate: rate, strength: strength), limit)) : 0)
            + (reconOn ? cascadeDelay(sections: sec.recon, hz: min(0.45 * rate, limit)) : 0)
    }

    /// SVF sections for each quality: anti-alias, reconstruction.
    static func sections(quality: Int) -> (aa: Int, recon: Int) { quality == 0 ? (2, 1) : quality == 1 ? (4, 2) : (6, 3) }

    // MARK: Filter maths (shared by the DSP and the face's curve)

    /// The Q of each section of a Butterworth cascade of `n` second-order sections, resonance on
    /// the last (sharpest) one.
    static func sectionQ(_ k: Int, of n: Int, resonance: Double) -> Double {
        let q = 1 / (2 * cos(Double(2 * (n - 1 - k) + 1) * Double.pi / Double(4 * n)))
        return k == n - 1 ? q * (1 + 11 * resonance * resonance) : q
    }

    /// Band-pass skirts: the low pass sits this far above the centre, the high pass below.
    static let bandSpread = 1.19
    /// A band pass of `n` two-pole sections (named like any filter by its total order: "12" is
    /// one band-pass section, 6 dB/oct each side; "96" is four high-pass sections into four
    /// low-pass sections, 48 dB/oct each side). Returns the high-pass and low-pass counts.
    static func bandSplit(_ n: Int) -> (hp: Int, lp: Int) { n <= 1 ? (0, 1) : (n / 2, n - n / 2) }
    /// The single band-pass section's Q: 0.7 to about 8 with the resonance.
    static func bandQ(_ resonance: Double) -> Double { 0.7 * (1 + 11 * resonance * resonance) }

    /// Magnitude in dB of a PRE / POST filter at `hz` (exact for the TPT sections: bilinear with
    /// pre-warping), constrained to the host rate the same way the DSP is.
    static func filterResponseDB(mode: Int, cutoff: Double, resonance: Double, slope: Int, at hz: Double, sampleRate: Double) -> Double {
        let n = slope + 1
        let fs = sampleRate
        let fc = min(cutoff, 0.45 * fs)
        func section(_ f0: Double, _ q: Double, high: Bool) -> Double {
            let w = tan(Double.pi * min(hz, 0.4999 * fs) / fs) / tan(Double.pi * f0 / fs)
            let re = 1 - w * w, im = w / q
            let num = high ? w * w : 1
            return num / sqrt(re * re + im * im)
        }
        var mag = 1.0
        switch mode {
        case 1:
            for k in 0..<n { mag *= section(fc, sectionQ(k, of: n, resonance: resonance), high: true) }
        case 2:
            let (hp, lp) = bandSplit(n)
            if hp == 0 {
                // One two-pole band pass (6 dB/oct skirts), Q from the resonance.
                let w = tan(Double.pi * min(hz, 0.4999 * fs) / fs) / tan(Double.pi * fc / fs)
                let q = bandQ(resonance)
                let re = 1 - w * w, im = w / q
                mag = (w / q) / sqrt(re * re + im * im)
            } else {
                let hi = min(fc * bandSpread, 0.45 * fs), lo = fc / bandSpread
                for k in 0..<hp { mag *= section(lo, sectionQ(k, of: hp, resonance: resonance), high: true) }
                for k in 0..<lp { mag *= section(hi, sectionQ(k, of: lp, resonance: resonance), high: false) }
            }
        default:
            for k in 0..<n { mag *= section(fc, sectionQ(k, of: n, resonance: resonance), high: false) }
        }
        return 20 * log10(max(mag, 1e-12))
    }

    // MARK: Drive curves

    /// tanh by a clamped Padé approximant: within 0.03 of the true curve, ±1 exactly from |x| ≥ 3,
    /// a fraction of the cost of `tanhf` (this runs twice per sample per side at the 2× core).
    @inline(__always) static func fastTanh(_ x: Float) -> Float {
        if x >= 3 { return 1 }
        if x <= -3 { return -1 }
        let x2 = x * x
        return x * (27 + x2) / (27 + 9 * x2)
    }

    @inline(__always) static func shape(_ x: Float, mode: Int) -> Float {
        switch mode {
        case 1: return min(1, max(-1, x))
        case 2:                                       // TUBE: asymmetric, even harmonics
            let t = fastTanh(x)
            return t + 0.18 * t * t
        case 3: return 0.6366198 * atanf(1.5707964 * x)   // TAPE: gentle, rounded
        case 4: return sinf(1.5707964 * x)            // FOLD: folds back past full scale
        case 5:                                       // DIGITAL: two's-complement wrap
            let w = x + 1
            return w - 2 * floorf(w * 0.5) - 1
        case 6:                                       // FUZZ: hard, asymmetric, gated
            let a = abs(x)
            if a < 0.02 { return 0 }
            let y = 1 - expf(-3 * a)
            return x > 0 ? min(0.92, y) : -min(0.8, y)
        default: return fastTanh(x)
        }
    }
}

// MARK: - Parts
//
// The filter section, the cascade and the glide are the native core's structs (DAWNative.h), so
// SUPER SAMPLER's sample loop (Native/SuperSampler.cpp) runs on them directly; MEMORY, PULSE and
// IMPACT use the same types from Swift.

/// One TPT state-variable section (low, band and high outputs from one update).
typealias SVFSection = DAWSVFSection

extension DAWSVFSection {
    init() { self.init(ic1: 0, ic2: 0, a1: 1, a2: 0, a3: 0, k: 1.414) }
    mutating func set(cutoff: Double, q: Double, sampleRate: Double) {
        let g = tan(Double.pi * min(cutoff, 0.49 * sampleRate) / sampleRate)
        let kk = 1 / max(q, 0.05)
        let aa1 = 1 / (1 + g * (g + kk))
        a1 = Float(aa1); a2 = Float(g * aa1); a3 = Float(g * g * aa1); k = Float(kk)
    }
    mutating func reset() { ic1 = 0; ic2 = 0 }
    @inline(__always) mutating func low(_ x: Float) -> Float {
        let v3 = x - ic2
        let v1 = a1 * ic1 + a2 * v3
        let v2 = ic2 + a2 * ic1 + a3 * v3
        ic1 = 2 * v1 - ic1; ic2 = 2 * v2 - ic2
        return v2
    }
    /// Band-pass output normalised to unity at the centre (k·v1).
    @inline(__always) mutating func band(_ x: Float) -> Float {
        let v3 = x - ic2
        let v1 = a1 * ic1 + a2 * v3
        let v2 = ic2 + a2 * ic1 + a3 * v3
        ic1 = 2 * v1 - ic1; ic2 = 2 * v2 - ic2
        return k * v1
    }
    @inline(__always) mutating func high(_ x: Float) -> Float {
        let v3 = x - ic2
        let v1 = a1 * ic1 + a2 * v3
        let v2 = ic2 + a2 * ic1 + a3 * v3
        ic1 = 2 * v1 - ic1; ic2 = 2 * v2 - ic2
        return x - k * v1 - v2
    }
}

/// A cascade of up to 16 SVF sections for one channel (low pass, high pass, or band pass as a
/// high-pass cascade into a low-pass cascade).
typealias SVFCascade = DAWSVFCascade

extension DAWSVFCascade {
    static let maxSections = 16

    init() {
        let z = SVFSection()
        self.init(s: (z, z, z, z, z, z, z, z, z, z, z, z, z, z, z, z), count: 0, highCount: 0, band: false)
    }

    @inline(__always) private mutating func with<R>(_ i: Int, _ body: (inout SVFSection) -> R) -> R {
        withUnsafeMutableBytes(of: &s) { raw in
            let p = raw.baseAddress!.assumingMemoryBound(to: SVFSection.self)
            return body(&p[i])
        }
    }

    /// Low pass `n` sections at `cutoff` (Butterworth, resonance on the last).
    mutating func lowPass(_ n: Int, cutoff: Double, resonance: Double, sampleRate: Double) {
        count = min(n, SVFCascade.maxSections); highCount = 0; band = false
        for k in 0..<count {
            let q = SuperSampler.sectionQ(k, of: count, resonance: resonance)
            with(k) { $0.set(cutoff: cutoff, q: q, sampleRate: sampleRate) }
        }
    }
    mutating func configure(mode: Int, sections n: Int, cutoff: Double, resonance: Double, sampleRate: Double, limit: Double) {
        let fc = min(cutoff, limit)
        band = false
        switch mode {
        case 1:
            count = min(n, SVFCascade.maxSections); highCount = count
            for k in 0..<count {
                let q = SuperSampler.sectionQ(k, of: count, resonance: resonance)
                with(k) { $0.set(cutoff: fc, q: q, sampleRate: sampleRate) }
            }
        case 2:
            let (hp, lp) = SuperSampler.bandSplit(min(n, SVFCascade.maxSections))
            if hp == 0 {
                count = 1; highCount = 0; band = true
                with(0) { $0.set(cutoff: fc, q: SuperSampler.bandQ(resonance), sampleRate: sampleRate) }
                return
            }
            count = hp + lp; highCount = hp
            for k in 0..<hp {
                let q = SuperSampler.sectionQ(k, of: hp, resonance: resonance)
                with(k) { $0.set(cutoff: fc / SuperSampler.bandSpread, q: q, sampleRate: sampleRate) }
            }
            for k in 0..<lp {
                let q = SuperSampler.sectionQ(k, of: lp, resonance: resonance)
                with(hp + k) { $0.set(cutoff: min(fc * SuperSampler.bandSpread, limit), q: q, sampleRate: sampleRate) }
            }
        default:
            lowPass(n, cutoff: fc, resonance: resonance, sampleRate: sampleRate)
        }
    }
    mutating func reset() { for k in 0..<SVFCascade.maxSections { with(k) { $0.reset() } } }
    @inline(__always) mutating func process(_ x: Float) -> Float {
        var y = x
        let n = count, h = highCount, bp = band
        withUnsafeMutableBytes(of: &s) { raw in
            let p = raw.baseAddress!.assumingMemoryBound(to: SVFSection.self)
            if bp { y = p[0].band(y); return }
            var k = 0
            while k < h { y = p[k].high(y); k += 1 }
            while k < n { y = p[k].low(y); k += 1 }
        }
        return y
    }
}

/// A one-pole smoother toward a target (per-sample).
typealias Glide1 = DAWGlide1

extension DAWGlide1 {
    init() { self.init(value: 0, target: 0, coef: 0.01) }
    @inline(__always) mutating func next() -> Float { value += (target - value) * coef; return value }
    mutating func snap() { value = target }
}

extension SuperSampler {
    /// Lanczos (a = 3) weights for 64 fractional positions (65 rows, 6 weights each, normalised
    /// to sum 1), built once per DSP (main thread); between rows the weights are interpolated.
    static func lanczosTable() -> UnsafeMutablePointer<Float> {
        let rows = 65
        let t = UnsafeMutablePointer<Float>.allocate(capacity: rows * 6)
        for r in 0..<rows {
            let u = Double(r) / 64
            var w = [Double](repeating: 0, count: 6), sum = 0.0
            for k in 0..<6 {
                let x = u + Double(2 - k)
                w[k] = abs(x) < 1e-9 ? 1 : 3 * sin(Double.pi * x) * sin(Double.pi * x / 3) / (Double.pi * Double.pi * x * x)
                sum += w[k]
            }
            for k in 0..<6 { t[r * 6 + k] = Float(w[k] / sum) }
        }
        return t
    }
}

// MARK: - The DSP

/// The audio thread's state lives in one native struct (`DAWSuperSampler`); this engine works out
/// each block's settings and filters from the knobs, then hands the block to the native core.
/// The struct's delay rings are owned here; the oversamplers lend theirs for each block.
struct SuperSamplerEngine {
    private typealias P = SuperSampler
    private(set) var s = DAWSuperSampler()
    private let osL = Oversampler2x(), osR = Oversampler2x()
    private struct FilterKey: Equatable { var mode = -1, freq = 0.0, res = 0.0, slope = 0, rate = 0.0 }
    private var lastPreKey = FilterKey(), lastPostKey = FilterKey()
    private var toneRate = 0.0
    private var rateShown: Float = 16_000, bitsShown: Float = 12, compShown: Float = 0
    private var firstBlock = true

    init(lanczos: UnsafeMutablePointer<Float>) {
        s.lanczos = UnsafePointer(lanczos)
        s.hostRate = 48_000
        s.b.interp = 2; s.b.aaOn = true; s.b.aaStrength = 1; s.b.reconOn = true; s.b.noiseColor = 1; s.b.coreRate = 48_000
        s.wetL = DAWDelay(); s.wetR = DAWDelay(); s.dryL = DAWDelay(); s.dryR = DAWDelay()
        s.preL = SVFCascade(); s.preR = SVFCascade(); s.postL = SVFCascade(); s.postR = SVFCascade()
        s.rsL = Self.resampler(seed: 0x51A7); s.rsR = Self.resampler(seed: 0x7E3B)
        s.bcL = DAWSSBits(error: 0, rng: AudioRandom(seed: 0xB175).state)
        s.bcR = DAWSSBits(error: 0, rng: AudioRandom(seed: 0x2C91).state)
        s.dcL = DCBlocker().native; s.dcR = s.dcL
        s.noiseRng = AudioRandom(seed: 0x0151).state; s.linkRng = AudioRandom(seed: 0xD17E).state
        let g = Glide1()
        s.inGain = g; s.outGain = g; s.mixAmt = g; s.rsWet = g; s.bcWet = g; s.drvWet = g; s.preWet = g; s.postWet = g; s.noiseWet = g
        s.logRate = g; s.bitsGlide = g; s.driveDB = g; s.biasGlide = g; s.toneGlide = g; s.dryLag = g
        s.drvInMS = 1e-6; s.drvOutMS = 1e-6; s.drvComp = 1; s.matchInMS = 1e-6; s.matchOutMS = 1e-6; s.matchGain = 1
        s.drvMSCoef = 0.001; s.matchMSCoef = 0.0001; s.drvWant = 1; s.matchWant = 1
        s.quality = 1; s.pendingQuality = -1; s.fade = 1; s.fadeTarget = 1; s.fadeStep = 0.004
        s.lastRate = 0; s.lastStrength = -1; s.lastQuality = -1
        s.rateNow = 16_000; s.bitsStep = 1.0 / 2048; s.driveGain = 2
        s.idle = true
    }

    private static func resampler(seed: UInt64) -> DAWSSResampler {
        DAWSSResampler(aa: SVFCascade(), rec: SVFCascade(), h0: 0, h1: 0, h2: 0, h3: 0, h4: 0, h5: 0,
                       phase: 0, previousInput: 0, rng: AudioRandom(seed: seed).state, jitterStep: 0)
    }

    /// The delay rings (main thread, when the DSP goes away).
    mutating func free() { s.wetL.free(); s.wetR.free(); s.dryL.free(); s.dryR.free() }

    mutating func prepare(sampleRate: Double, maximumFrames: Int) {
        s.hostRate = sampleRate
        s.wetL.prepare(maxSeconds: Double(P.latency + 8) / sampleRate, sampleRate: sampleRate)
        s.wetR.prepare(maxSeconds: Double(P.latency + 8) / sampleRate, sampleRate: sampleRate)
        // Dry: the fixed latency plus up to three periods of the slowest rate.
        let maxLag = Double(P.latency + 16) / sampleRate + 3.5 / P.minRate
        s.dryL.prepare(maxSeconds: maxLag, sampleRate: sampleRate)
        s.dryR.prepare(maxSeconds: maxLag, sampleRate: sampleRate)
        let c = Float(1 - exp(-1 / (0.008 * sampleRate)))
        s.inGain.coef = c; s.outGain.coef = c; s.mixAmt.coef = c; s.rsWet.coef = c; s.bcWet.coef = c; s.drvWet.coef = c; s.preWet.coef = c
        s.postWet.coef = c; s.noiseWet.coef = c; s.logRate.coef = c; s.bitsGlide.coef = c; s.driveDB.coef = c; s.biasGlide.coef = c
        s.toneGlide.coef = c; s.dryLag.coef = c
        s.drvMSCoef = Float(1 - exp(-1 / (0.05 * sampleRate)))
        s.matchMSCoef = Float(1 - exp(-1 / (0.3 * sampleRate)))
        s.fadeStep = Float(1 / (0.005 * sampleRate))
        s.dcL.r = DCBlocker.pole(hz: 8, sampleRate: sampleRate); s.dcR.r = s.dcL.r
        s.hissL.a = DAWOnePole.coefficient(frequency: 4000, sampleRate: sampleRate); s.hissR.a = s.hissL.a
        reset()
    }

    mutating func reset() {
        osL.reset(); osR.reset(); s.wetL.reset(); s.wetR.reset(); s.dryL.reset(); s.dryR.reset()
        s.preL.reset(); s.preR.reset(); s.postL.reset(); s.postR.reset()
        Self.reset(&s.rsL); Self.reset(&s.rsR)
        s.bcL.error = 0; s.bcR.error = 0
        s.dcL.x1 = 0; s.dcL.y1 = 0; s.dcR.x1 = 0; s.dcR.y1 = 0
        s.toneL.z = 0; s.toneR.z = 0; s.tapeL.z = 0; s.tapeR.z = 0; s.hissL.z = 0; s.hissR.z = 0
        s.pinkL = (0, 0, 0); s.pinkR = (0, 0, 0)
        s.drvInMS = 1e-6; s.drvOutMS = 1e-6; s.drvComp = 1; s.matchInMS = 1e-6; s.matchOutMS = 1e-6; s.matchGain = 1
        s.drvWant = 1; s.matchWant = 1
        s.fade = 1; s.fadeTarget = 1; s.pendingQuality = -1
        lastPreKey = FilterKey(); lastPostKey = FilterKey(); toneRate = 0; s.lastStrength = -1
        s.rsL.phase = 0; s.rsR.phase = 0.5
        s.controlFramesRemaining = 0
        firstBlock = true
    }

    /// The resampler's filters and taken samples back to silence (the clock keeps its phase).
    private static func reset(_ r: inout DAWSSResampler) {
        r.aa.reset(); r.rec.reset()
        r.h0 = 0; r.h1 = 0; r.h2 = 0; r.h3 = 0; r.h4 = 0; r.h5 = 0
        r.previousInput = 0
    }

    // MARK: Per-block setup

    private mutating func setUp(_ v: KitValues) {
        let hostRate = s.hostRate
        let wantQuality = min(2, max(0, v.int(P.quality)))
        if wantQuality != s.quality && s.pendingQuality < 0 { s.pendingQuality = wantQuality; s.fadeTarget = 0 }
        s.b.order = min(5, max(0, v.int(P.order)))
        s.b.rsOn = v.on(P.rsOn); s.b.bcOn = v.on(P.bcOn); s.b.drvOn = v.on(P.drvOn)
        s.b.preOn = v.on(P.preOn); s.b.postOn = v.on(P.postOn); s.b.noiseOn = v.on(P.noiseOn)
        s.b.interp = min(2, max(0, v.int(P.interp))); s.b.independentClock = v.int(P.clock) == 1
        s.b.aaOn = v.on(P.aa); s.b.aaStrength = v[P.aaStrength] / 100; s.b.reconOn = v.on(P.recon)
        s.b.jitter = min(1, max(0, v[P.jitter] / 100))
        s.b.truncate = v.int(P.quant) == 1; s.b.dither = min(2, max(0, v.int(P.dither)))
        s.b.shaping = Float(min(1, max(0, v[P.shape] / 100))) * 0.95
        s.b.bitsIndependent = v.int(P.bcLink) == 1
        s.b.drvMode = min(6, max(0, v.int(P.drvMode))); s.b.comp = v.on(P.drvComp)
        s.b.noiseColor = min(2, max(0, v.int(P.noiseColor)))
        s.b.matchOn = v.on(P.match)
        s.b.coreRate = s.quality == 0 ? hostRate : 2 * hostRate

        s.inGain.target = powf(10, v.f(P.input) / 20)
        s.outGain.target = powf(10, v.f(P.output) / 20)
        s.mixAmt.target = MixLaw.wet(v.f(P.mix) / 100)      // the shared early-in MIX curve
        s.rsWet.target = s.b.rsOn ? 1 : 0; s.bcWet.target = s.b.bcOn ? 1 : 0; s.drvWet.target = s.b.drvOn ? 1 : 0
        s.preWet.target = s.b.preOn ? 1 : 0; s.postWet.target = s.b.postOn ? 1 : 0; s.noiseWet.target = s.b.noiseOn ? 1 : 0
        let maxRate = min(P.maxRate, s.b.coreRate)
        s.logRate.target = Float(log2(min(maxRate, max(P.minRate, v[P.rate]))))
        s.bitsGlide.target = min(24, max(3, v.f(P.bits)))
        s.driveDB.target = min(36, max(0, v.f(P.drvDrive)))
        s.biasGlide.target = min(1, max(-1, v.f(P.drvBias) / 100)) * 0.5
        s.toneGlide.target = min(1, max(-1, v.f(P.drvTone) / 100))
        s.noiseGain = powf(10, min(-20, max(-90, v.f(P.noise))) / 20)
        // The dry waits for the fixed latency plus the resampler's group delay (in host samples).
        let target = Double(powf(2, s.logRate.target))
        let lag = s.b.rsOn ? (P.interpolationDelay(s.b.interp) / target
                              + P.resamplerFilterDelay(rate: target, aaOn: s.b.aaOn, strength: s.b.aaStrength, reconOn: s.b.reconOn,
                                                       quality: s.quality, coreRate: s.b.coreRate)) * hostRate : 0
        s.dryLag.target = Float(P.latency) + Float(lag)
        if firstBlock {
            s.inGain.snap(); s.outGain.snap(); s.mixAmt.snap(); s.rsWet.snap(); s.bcWet.snap(); s.drvWet.snap(); s.preWet.snap()
            s.postWet.snap(); s.noiseWet.snap(); s.logRate.snap(); s.bitsGlide.snap(); s.driveDB.snap(); s.biasGlide.snap()
            s.toneGlide.snap(); s.dryLag.snap()
            firstBlock = false
        }

        // Filters: rebuilt only when their settings change.
        let limit = 0.45 * hostRate
        let preKey = FilterKey(mode: v.int(P.preMode), freq: v[P.preFreq], res: v[P.preRes], slope: v.int(P.preSlope), rate: hostRate)
        if preKey != lastPreKey {
            lastPreKey = preKey
            s.preL.configure(mode: preKey.mode, sections: preKey.slope + 1, cutoff: preKey.freq, resonance: preKey.res / 100, sampleRate: hostRate, limit: limit)
            s.preR.configure(mode: preKey.mode, sections: preKey.slope + 1, cutoff: preKey.freq, resonance: preKey.res / 100, sampleRate: hostRate, limit: limit)
        }
        let postKey = FilterKey(mode: v.int(P.postMode), freq: v[P.postFreq], res: v[P.postRes], slope: v.int(P.postSlope), rate: hostRate)
        if postKey != lastPostKey {
            lastPostKey = postKey
            s.postL.configure(mode: postKey.mode, sections: postKey.slope + 1, cutoff: postKey.freq, resonance: postKey.res / 100, sampleRate: hostRate, limit: limit)
            s.postR.configure(mode: postKey.mode, sections: postKey.slope + 1, cutoff: postKey.freq, resonance: postKey.res / 100, sampleRate: hostRate, limit: limit)
        }
        if s.b.coreRate != toneRate {
            toneRate = s.b.coreRate
            s.toneL.a = DAWOnePole.coefficient(frequency: 1500, sampleRate: toneRate); s.toneR.a = s.toneL.a
            s.tapeL.a = DAWOnePole.coefficient(frequency: 14_000, sampleRate: toneRate); s.tapeR.a = s.tapeL.a
        }
    }

    // MARK: Block

    mutating func process(_ block: StereoBlock, _ v: KitValues) {
        guard block.frames > 0 else { return }
        setUp(v)
        let quality = s.quality
        s.osL = osL.native; s.osR = osR.native
        daw_ss_run(&s, block.left, block.right, block.frames)
        osL.native = s.osL; osR.native = s.osR
        if s.quality != quality {
            // The core changed rate inside the block: every filter is worked out again next block.
            lastPreKey = FilterKey(); lastPostKey = FilterKey(); toneRate = 0
        }
        rateShown = Float(s.rateNow); bitsShown = s.bitsGlide.value
        compShown = s.b.drvOn ? 20 * log10f(max(s.drvComp, 1e-6)) : 0
    }

    func meter(_ out: UnsafeMutablePointer<Float>) {
        out[0] = s.peakIn; out[1] = s.peakOut; out[2] = rateShown; out[3] = bitsShown; out[4] = compShown
        out[5] = 20 * log10f(max(s.matchGain, 1e-6)); out[6] = s.idle ? 0 : 1; out[7] = Float(s.quality)
    }
}

final class SuperSamplerDSP: KitEffectDSP {
    private let lanczos = SuperSampler.lanczosTable()
    private var engine: SuperSamplerEngine
    var latencySamples: Int { SuperSampler.latency }
    var silentTailSeconds: Double { 0.05 }

    init() { engine = SuperSamplerEngine(lanczos: lanczos) }
    deinit { engine.free(); lanczos.deallocate() }

    func prepare(sampleRate: Double, maximumFrames: Int) { engine.prepare(sampleRate: sampleRate, maximumFrames: maximumFrames) }
    func reset() { engine.reset() }
    func process(_ block: StereoBlock, _ v: KitValues) { engine.process(block, v) }
    func meter(_ out: UnsafeMutablePointer<Float>) { engine.meter(out) }
}

// MARK: - A separate, silent UI probe of the actual DSP

/// A bounded preview at the host sample rate. It has its own DSP state and cannot affect the
/// playing instance. Only matching parameter values are processed, with an explicit test wave;
/// unchanged redraws reuse the result. Called on the UI thread, never the audio callback.
final class SuperSamplerPreview {
    struct Wave {
        let input: [Float]
        let output: [Float]
    }
    private var key: [Double] = []
    private var rate = 0.0
    private var cached = Wave(input: [], output: [])

    func wave(values: [Double], sampleRate: Double) -> Wave {
        let fs = sampleRate.isFinite && sampleRate > 0 ? min(max(sampleRate, 8_000), 192_000) : 48_000
        let defaults = SuperSampler.ix.defaults
        let v = defaults.indices.map { i in
            let spec = SuperSampler.params[i].spec
            let value = i < values.count && values[i].isFinite ? values[i] : defaults[i]
            return spec.clamped(value)
        }
        if key == v, rate == fs { return cached }
        key = v; rate = fs

        // Three-ish periods of a harmonic-rich probe, after the resampler and filters settle.
        // Running in 256-frame blocks also exercises its normal quality-transition path.
        let dsp = SuperSamplerDSP()
        let block = 256
        dsp.prepare(sampleRate: fs, maximumFrames: block)
        let warm = Int(fs * 0.10), count = max(32, Int(fs * 0.025))
        let total = warm + count
        var input = [Float](), output = [Float]()
        input.reserveCapacity(count); output.reserveCapacity(count)
        var l = [Float](repeating: 0, count: block), r = l
        func tone(_ i: Int) -> Float {
            let phase = 2 * Double.pi * 110 * Double(i) / fs + 0.35
            return Float(0.62 * sin(phase) + 0.20 * sin(2 * phase + 0.9) + 0.09 * sin(3 * phase + 2.1))
        }
        var offset = 0
        while offset < total {
            let n = min(block, total - offset)
            for i in 0..<n {
                let sample = tone(offset + i)
                l[i] = sample; r[i] = sample
            }
            l.withUnsafeMutableBufferPointer { lp in
                r.withUnsafeMutableBufferPointer { rp in
                    v.withUnsafeBufferPointer { vp in
                        dsp.process(StereoBlock(left: lp.baseAddress!, right: rp.baseAddress!, frames: n),
                                    KitValues(base: vp.baseAddress!))
                    }
                }
            }
            // Account for the fixed host latency when drawing the dry reference.
            for i in 0..<n where offset + i >= warm {
                input.append(tone(offset + i - dsp.latencySamples))
                output.append(l[i].isFinite ? l[i] : 0)
            }
            offset += n
        }
        // The visible path is bounded even at high sample rates. Keep all raw samples where
        // practical; decimate only the preview (never the audio).
        let stride = max(1, count / 1200)
        let indices = Swift.stride(from: 0, to: input.count, by: stride)
        cached = Wave(input: indices.map { input[$0] }, output: indices.map { output[$0] })
        return cached
    }
}
