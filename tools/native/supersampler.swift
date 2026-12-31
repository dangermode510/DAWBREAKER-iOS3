// R NATIVE, SUPER SAMPLER (Native/SuperSampler.cpp): the Swift engine as it was before the move,
// frozen here (names prefixed Ref) as the reference the native core must match bit for bit.
// Intentional correction: the 32-frame control cadence persists across callback boundaries;
// the old reference restarted its clock each callback and produced buffer-dependent output.
//
// superSamplerChecks() renders the frozen engine and the app's (Native/SuperSampler.cpp behind
// Engine/Kit/SuperSamplerDSP.swift) side by side: defaults and 240 seeded random settings (every
// stage, ORDER, QUALITY, interpolation, clock, dither, drive curve, filter and noise colour), each
// changing to a second setting halfway (QUALITY dips, stage crossfades, glides), at 44.1, 48 and
// 96 kHz in uneven blocks. Every output sample and every meter value must match bit for bit.
import Foundation


// MARK: - SUPER SAMPLER: resampler, bitcrusher, filters and drive (stock Audio FX)
//
// Foundation only (tools/supersampler/check.sh compiles and measures it on Linux).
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

enum RefSuperSampler {
    static let typeID = "danger.supersampler"
    static let orders = ["RATE › BITS › DRIVE", "RATE › DRIVE › BITS", "BITS › RATE › DRIVE",
                         "BITS › DRIVE › RATE", "DRIVE › RATE › BITS", "DRIVE › BITS › RATE"]
    /// The stage order each ORDER step runs: 0 RATE, 1 BITS, 2 DRIVE.
    static let orderStages: [[Int]] = [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]]
    /// `orderStages[order][slot]` without touching an array on the audio thread.
    @inline(__always) static func stage(_ order: Int, _ slot: Int) -> Int {
        switch order {
        case 1: return slot == 0 ? 0 : slot == 1 ? 2 : 1
        case 2: return slot == 0 ? 1 : slot == 1 ? 0 : 2
        case 3: return slot == 0 ? 1 : slot == 1 ? 2 : 0
        case 4: return slot == 0 ? 2 : slot == 1 ? 0 : 1
        case 5: return slot == 0 ? 2 : slot == 1 ? 1 : 0
        default: return slot
        }
    }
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

/// One TPT state-variable section (low, band and high outputs from one update).
struct RefSVFSection {
    private var ic1: Float = 0, ic2: Float = 0
    private var a1: Float = 1, a2: Float = 0, a3: Float = 0, k: Float = 1.414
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
struct RefSVFCascade {
    static let maxSections = 16
    private var s = (RefSVFSection(), RefSVFSection(), RefSVFSection(), RefSVFSection(), RefSVFSection(), RefSVFSection(), RefSVFSection(), RefSVFSection(),
                     RefSVFSection(), RefSVFSection(), RefSVFSection(), RefSVFSection(), RefSVFSection(), RefSVFSection(), RefSVFSection(), RefSVFSection())
    private(set) var count = 0
    private(set) var highCount = 0          // the first `highCount` sections are high passes
    private(set) var band = false           // one band-pass section

    @inline(__always) private mutating func with<R>(_ i: Int, _ body: (inout RefSVFSection) -> R) -> R {
        withUnsafeMutableBytes(of: &s) { raw in
            let p = raw.baseAddress!.assumingMemoryBound(to: RefSVFSection.self)
            return body(&p[i])
        }
    }

    /// Low pass `n` sections at `cutoff` (Butterworth, resonance on the last).
    mutating func lowPass(_ n: Int, cutoff: Double, resonance: Double, sampleRate: Double) {
        count = min(n, RefSVFCascade.maxSections); highCount = 0; band = false
        for k in 0..<count {
            let q = RefSuperSampler.sectionQ(k, of: count, resonance: resonance)
            with(k) { $0.set(cutoff: cutoff, q: q, sampleRate: sampleRate) }
        }
    }
    mutating func configure(mode: Int, sections n: Int, cutoff: Double, resonance: Double, sampleRate: Double, limit: Double) {
        let fc = min(cutoff, limit)
        band = false
        switch mode {
        case 1:
            count = min(n, RefSVFCascade.maxSections); highCount = count
            for k in 0..<count {
                let q = RefSuperSampler.sectionQ(k, of: count, resonance: resonance)
                with(k) { $0.set(cutoff: fc, q: q, sampleRate: sampleRate) }
            }
        case 2:
            let (hp, lp) = RefSuperSampler.bandSplit(min(n, RefSVFCascade.maxSections))
            if hp == 0 {
                count = 1; highCount = 0; band = true
                with(0) { $0.set(cutoff: fc, q: RefSuperSampler.bandQ(resonance), sampleRate: sampleRate) }
                return
            }
            count = hp + lp; highCount = hp
            for k in 0..<hp {
                let q = RefSuperSampler.sectionQ(k, of: hp, resonance: resonance)
                with(k) { $0.set(cutoff: fc / RefSuperSampler.bandSpread, q: q, sampleRate: sampleRate) }
            }
            for k in 0..<lp {
                let q = RefSuperSampler.sectionQ(k, of: lp, resonance: resonance)
                with(hp + k) { $0.set(cutoff: min(fc * RefSuperSampler.bandSpread, limit), q: q, sampleRate: sampleRate) }
            }
        default:
            lowPass(n, cutoff: fc, resonance: resonance, sampleRate: sampleRate)
        }
    }
    mutating func reset() { for k in 0..<RefSVFCascade.maxSections { with(k) { $0.reset() } } }
    @inline(__always) mutating func process(_ x: Float) -> Float {
        var y = x
        let n = count, h = highCount, bp = band
        withUnsafeMutableBytes(of: &s) { raw in
            let p = raw.baseAddress!.assumingMemoryBound(to: RefSVFSection.self)
            if bp { y = p[0].band(y); return }
            var k = 0
            while k < h { y = p[k].high(y); k += 1 }
            while k < n { y = p[k].low(y); k += 1 }
        }
        return y
    }
}

/// A one-pole smoother toward a target (per-sample).
struct RefGlide1 {
    var value: Float = 0
    var target: Float = 0
    var coef: Float = 0.01
    @inline(__always) mutating func next() -> Float { value += (target - value) * coef; return value }
    mutating func snap() { value = target }
    var resting: Bool { abs(target - value) < 1e-6 }
}

/// RATE for one channel: anti-alias → clocked sampling → interpolation → reconstruction.
struct RefSampleRateReducer {
    var aa = RefSVFCascade(), rec = RefSVFCascade()
    /// The last six samples the clock took (h5 newest).
    var h0: Float = 0, h1: Float = 0, h2: Float = 0, h3: Float = 0, h4: Float = 0, h5: Float = 0
    var phase: Double = 0
    var previousInput: Float = 0
    var rng = AudioRandom(seed: 0x51A7)
    var jitterStep: Double = 0
    mutating func reset() {
        aa.reset(); rec.reset()
        h0 = 0; h1 = 0; h2 = 0; h3 = 0; h4 = 0; h5 = 0
        previousInput = 0
    }

    /// Advances the clock by `step` periods for one core sample; takes a new sample at the exact
    /// fractional crossing (linear between the last two inputs). Returns the position in the
    /// newest period (0…1).
    @inline(__always) mutating func clock(_ x: Float, step: Double, jitter: Double) -> Double {
        var inc = step
        if jitter > 0 { inc *= 1 + jitter * jitterStep }
        phase += inc
        while phase >= 1 {
            phase -= 1
            let past = min(1, max(0, phase / max(inc, 1e-9)))       // how far the crossing is behind now
            let taken = x + (previousInput - x) * Float(past)
            h0 = h1; h1 = h2; h2 = h3; h3 = h4; h4 = h5; h5 = taken
            // A new random period length after each tick (jitter is per period, not per sample).
            if jitter > 0 { jitterStep = Double(rng.bipolar()) * 0.5 }
        }
        previousInput = x
        return phase
    }

    /// Lanczos (a = 3) weights for 64 fractional positions (65 rows, 6 weights each, normalised
    /// to sum 1), built once per DSP; between rows the weights are interpolated.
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
    @inline(__always) func sincTable(_ u: Float, _ table: UnsafeMutablePointer<Float>) -> Float {
        let p = min(63.999, max(0, u * 64))
        let r = Int(p), f = p - Float(r)
        let a = table + r * 6, b = a + 6
        let y0 = (a[0] + (b[0] - a[0]) * f) * h0 + (a[1] + (b[1] - a[1]) * f) * h1 + (a[2] + (b[2] - a[2]) * f) * h2
        let y1 = (a[3] + (b[3] - a[3]) * f) * h3 + (a[4] + (b[4] - a[4]) * f) * h4 + (a[5] + (b[5] - a[5]) * f) * h5
        return y0 + y1
    }
    @inline(__always) func hold() -> Float { h5 }
    @inline(__always) func linear(_ u: Float) -> Float { h4 + (h5 - h4) * u }
}

/// BITS for one channel: quantiser with dither and first-order error feedback.
struct RefBitReducer {
    var error: Float = 0
    var rng = AudioRandom(seed: 0xB175)
    mutating func reset() { error = 0 }
    @inline(__always) mutating func process(_ x: Float, step q: Float, truncate: Bool, dither: Int, shaping: Float,
                                            shared: (Float, Float)?) -> Float {
        let v = x - shaping * error
        var d: Float = 0
        if dither > 0 {
            let (r1, r2) = shared ?? (rng.unit(), rng.unit())
            d = dither == 1 ? (r1 - 0.5) * q : (r1 + r2 - 1) * q
        }
        let w = (v + d) / q
        let y = (truncate ? floorf(w) : w.rounded()) * q
        error = y - v
        return y
    }
}

// MARK: - The DSP

/// Everything the audio thread changes, as one value: `RefSuperSamplerDSP` copies it into a local
/// for each block, so no per-sample access to it pays a dynamic exclusivity check.
struct RefSuperSamplerEngine {
    private typealias P = RefSuperSampler
    private var hostRate: Double = 48_000
    private let osL = Oversampler2x(), osR = Oversampler2x()
    private let wetDelayL = DelayLine(), wetDelayR = DelayLine()      // ECO / idle core: the same 23 samples
    private let dryL = DelayLine(), dryR = DelayLine()                // MIX's dry, time-aligned
    private var preL = RefSVFCascade(), preR = RefSVFCascade(), postL = RefSVFCascade(), postR = RefSVFCascade()
    private var rsL = RefSampleRateReducer(), rsR = RefSampleRateReducer()
    private var bcL = RefBitReducer(), bcR = RefBitReducer()
    private var dcL = DCBlocker(), dcR = DCBlocker()
    private var toneL = DAWOnePole(), toneR = DAWOnePole()
    private var tapeL = DAWOnePole(), tapeR = DAWOnePole()
    private var noiseRng = AudioRandom(seed: 0x0151)
    private var pinkL = (Float(0), Float(0), Float(0)), pinkR = (Float(0), Float(0), Float(0))
    private var hissL = DAWOnePole(), hissR = DAWOnePole()
    private var linkRng = AudioRandom(seed: 0xD17E)

    // Smoothed controls.
    private var inGain = RefGlide1(), outGain = RefGlide1(), mixAmt = RefGlide1()
    private var rsWet = RefGlide1(), bcWet = RefGlide1(), drvWet = RefGlide1(), preWet = RefGlide1(), postWet = RefGlide1(), noiseWet = RefGlide1()
    private var logRate = RefGlide1(), bitsGlide = RefGlide1(), driveDB = RefGlide1(), biasGlide = RefGlide1(), toneGlide = RefGlide1()
    private var dryLag = RefGlide1()
    private var noiseGain: Float = 0
    // Gain tracking (drive compensation and GAIN MATCH): mean squares.
    private var drvInMS: Float = 1e-6, drvOutMS: Float = 1e-6, drvComp: Float = 1
    private var matchInMS: Float = 1e-6, matchOutMS: Float = 1e-6, matchGain: Float = 1
    private var drvMSCoef: Float = 0.001, matchMSCoef: Float = 0.0001
    private var drvWant: Float = 1, matchWant: Float = 1

    // Settings held between blocks.
    private var quality = 1
    private var fade: Float = 1, fadeTarget: Float = 1, fadeStep: Float = 0.004
    private var pendingQuality = -1
    private struct FilterKey: Equatable { var mode = -1, freq = 0.0, res = 0.0, slope = 0, rate = 0.0 }
    private var lastPreKey = FilterKey(), lastPostKey = FilterKey()
    private var toneRate = 0.0
    private var peakIn: Float = 0, peakOut: Float = 0, rateShown: Float = 16_000, bitsShown: Float = 12, compShown: Float = 0
    private var idle = true
    private var controlFramesRemaining = 0

    private let lanczos: UnsafeMutablePointer<Float>

    init(lanczos: UnsafeMutablePointer<Float>) {
        self.lanczos = lanczos
        rsR.rng = AudioRandom(seed: 0x7E3B)
        bcR.rng = AudioRandom(seed: 0x2C91)
    }

    mutating func prepare(sampleRate: Double, maximumFrames: Int) {
        hostRate = sampleRate
        wetDelayL.prepare(maxSeconds: Double(P.latency + 8) / sampleRate, sampleRate: sampleRate)
        wetDelayR.prepare(maxSeconds: Double(P.latency + 8) / sampleRate, sampleRate: sampleRate)
        // Dry: the fixed latency plus up to three periods of the slowest rate.
        let maxLag = Double(P.latency + 16) / sampleRate + 3.5 / P.minRate
        dryL.prepare(maxSeconds: maxLag, sampleRate: sampleRate)
        dryR.prepare(maxSeconds: maxLag, sampleRate: sampleRate)
        let c = Float(1 - exp(-1 / (0.008 * sampleRate)))
        inGain.coef = c; outGain.coef = c; mixAmt.coef = c; rsWet.coef = c; bcWet.coef = c; drvWet.coef = c; preWet.coef = c
        postWet.coef = c; noiseWet.coef = c; logRate.coef = c; bitsGlide.coef = c; driveDB.coef = c; biasGlide.coef = c
        toneGlide.coef = c; dryLag.coef = c
        drvMSCoef = Float(1 - exp(-1 / (0.05 * sampleRate)))
        matchMSCoef = Float(1 - exp(-1 / (0.3 * sampleRate)))
        fadeStep = Float(1 / (0.005 * sampleRate))
        dcL.set(cornerHz: 8, sampleRate: sampleRate); dcR.set(cornerHz: 8, sampleRate: sampleRate)
        hissL.setLowpass(frequency: 4000, sampleRate: sampleRate); hissR.setLowpass(frequency: 4000, sampleRate: sampleRate)
        reset()
    }

    mutating func reset() {
        osL.reset(); osR.reset(); wetDelayL.reset(); wetDelayR.reset(); dryL.reset(); dryR.reset()
        preL.reset(); preR.reset(); postL.reset(); postR.reset(); rsL.reset(); rsR.reset(); rsR.phase = 0
        bcL.reset(); bcR.reset(); dcL.reset(); dcR.reset(); toneL.reset(); toneR.reset(); tapeL.reset(); tapeR.reset()
        hissL.reset(); hissR.reset()
        pinkL = (0, 0, 0); pinkR = (0, 0, 0)
        drvInMS = 1e-6; drvOutMS = 1e-6; drvComp = 1; matchInMS = 1e-6; matchOutMS = 1e-6; matchGain = 1
        drvWant = 1; matchWant = 1
        fade = 1; fadeTarget = 1; pendingQuality = -1
        lastPreKey = FilterKey(); lastPostKey = FilterKey(); toneRate = 0; lastResamplerKey.1 = -1
        rsL.phase = 0; rsR.phase = 0.5
        controlFramesRemaining = 0
        firstBlock = true
    }
    private var firstBlock = true

    // MARK: Per-block setup

    private struct Block {
        var order = 0
        var rsOn = false, bcOn = false, drvOn = false, preOn = false, postOn = false, noiseOn = false
        var interp = 2, independentClock = false, aaOn = true, aaStrength = 1.0, reconOn = true, jitter = 0.0
        var truncate = false, dither = 0, shaping: Float = 0, bitsIndependent = false
        var drvMode = 0, comp = true
        var noiseColor = 1
        var matchOn = false
        var coreRate = 48_000.0
    }
    private var b = Block()

    private mutating func setUp(_ v: KitValues) {
        let wantQuality = min(2, max(0, v.int(P.quality)))
        if wantQuality != quality && pendingQuality < 0 { pendingQuality = wantQuality; fadeTarget = 0 }
        b.order = min(5, max(0, v.int(P.order)))
        b.rsOn = v.on(P.rsOn); b.bcOn = v.on(P.bcOn); b.drvOn = v.on(P.drvOn)
        b.preOn = v.on(P.preOn); b.postOn = v.on(P.postOn); b.noiseOn = v.on(P.noiseOn)
        b.interp = min(2, max(0, v.int(P.interp))); b.independentClock = v.int(P.clock) == 1
        b.aaOn = v.on(P.aa); b.aaStrength = v[P.aaStrength] / 100; b.reconOn = v.on(P.recon)
        b.jitter = min(1, max(0, v[P.jitter] / 100))
        b.truncate = v.int(P.quant) == 1; b.dither = min(2, max(0, v.int(P.dither)))
        b.shaping = Float(min(1, max(0, v[P.shape] / 100))) * 0.95
        b.bitsIndependent = v.int(P.bcLink) == 1
        b.drvMode = min(6, max(0, v.int(P.drvMode))); b.comp = v.on(P.drvComp)
        b.noiseColor = min(2, max(0, v.int(P.noiseColor)))
        b.matchOn = v.on(P.match)
        b.coreRate = quality == 0 ? hostRate : 2 * hostRate

        inGain.target = powf(10, v.f(P.input) / 20)
        outGain.target = powf(10, v.f(P.output) / 20)
        mixAmt.target = MixLaw.wet(v.f(P.mix) / 100)      // the shared early-in MIX curve
        rsWet.target = b.rsOn ? 1 : 0; bcWet.target = b.bcOn ? 1 : 0; drvWet.target = b.drvOn ? 1 : 0
        preWet.target = b.preOn ? 1 : 0; postWet.target = b.postOn ? 1 : 0; noiseWet.target = b.noiseOn ? 1 : 0
        let maxRate = min(P.maxRate, b.coreRate)
        logRate.target = Float(log2(min(maxRate, max(P.minRate, v[P.rate]))))
        bitsGlide.target = min(24, max(3, v.f(P.bits)))
        driveDB.target = min(36, max(0, v.f(P.drvDrive)))
        biasGlide.target = min(1, max(-1, v.f(P.drvBias) / 100)) * 0.5
        toneGlide.target = min(1, max(-1, v.f(P.drvTone) / 100))
        noiseGain = powf(10, min(-20, max(-90, v.f(P.noise))) / 20)
        // The dry waits for the fixed latency plus the resampler's group delay (in host samples).
        let target = Double(powf(2, logRate.target))
        let lag = b.rsOn ? (P.interpolationDelay(b.interp) / target + P.resamplerFilterDelay(rate: target, aaOn: b.aaOn, strength: b.aaStrength,
                                                                                               reconOn: b.reconOn, quality: quality, coreRate: b.coreRate)) * hostRate : 0
        dryLag.target = Float(P.latency) + Float(lag)
        if firstBlock {
            inGain.snap(); outGain.snap(); mixAmt.snap(); rsWet.snap(); bcWet.snap(); drvWet.snap(); preWet.snap()
            postWet.snap(); noiseWet.snap(); logRate.snap(); bitsGlide.snap(); driveDB.snap(); biasGlide.snap()
            toneGlide.snap(); dryLag.snap()
            firstBlock = false
        }

        // Filters: rebuilt only when their settings change (and while the rate glides).
        let limit = 0.45 * hostRate
        let preKey = FilterKey(mode: v.int(P.preMode), freq: v[P.preFreq], res: v[P.preRes], slope: v.int(P.preSlope), rate: hostRate)
        if preKey != lastPreKey {
            lastPreKey = preKey
            preL.configure(mode: preKey.mode, sections: preKey.slope + 1, cutoff: preKey.freq, resonance: preKey.res / 100, sampleRate: hostRate, limit: limit)
            preR.configure(mode: preKey.mode, sections: preKey.slope + 1, cutoff: preKey.freq, resonance: preKey.res / 100, sampleRate: hostRate, limit: limit)
        }
        let postKey = FilterKey(mode: v.int(P.postMode), freq: v[P.postFreq], res: v[P.postRes], slope: v.int(P.postSlope), rate: hostRate)
        if postKey != lastPostKey {
            lastPostKey = postKey
            postL.configure(mode: postKey.mode, sections: postKey.slope + 1, cutoff: postKey.freq, resonance: postKey.res / 100, sampleRate: hostRate, limit: limit)
            postR.configure(mode: postKey.mode, sections: postKey.slope + 1, cutoff: postKey.freq, resonance: postKey.res / 100, sampleRate: hostRate, limit: limit)
        }
        if b.coreRate != toneRate {
            toneRate = b.coreRate
            toneL.setLowpass(frequency: 1500, sampleRate: toneRate); toneR.setLowpass(frequency: 1500, sampleRate: toneRate)
            tapeL.setLowpass(frequency: 14_000, sampleRate: toneRate); tapeR.setLowpass(frequency: 14_000, sampleRate: toneRate)
        }
    }

    /// Anti-alias and reconstruction for the current (gliding) rate.
    private var lastResamplerKey = (0.0, -1.0, -1, false, false)
    private mutating func setUpResampler(rate: Double) {
        let key = (rate, b.aaStrength, quality, b.aaOn, b.reconOn)
        if abs(key.0 - lastResamplerKey.0) < 0.5 && key.1 == lastResamplerKey.1 && key.2 == lastResamplerKey.2
            && key.3 == lastResamplerKey.3 && key.4 == lastResamplerKey.4 { return }
        lastResamplerKey = key
        let sec = P.sections(quality: quality)
        let limit = 0.45 * b.coreRate
        let aaHz = min(P.antiAliasHz(rate: rate, strength: b.aaStrength), limit)
        rsL.aa.lowPass(b.aaOn ? sec.aa : 0, cutoff: aaHz, resonance: 0, sampleRate: b.coreRate)
        rsR.aa.lowPass(b.aaOn ? sec.aa : 0, cutoff: aaHz, resonance: 0, sampleRate: b.coreRate)
        let recHz = min(0.45 * rate, limit)
        rsL.rec.lowPass(b.reconOn ? sec.recon : 0, cutoff: recHz, resonance: 0, sampleRate: b.coreRate)
        rsR.rec.lowPass(b.reconOn ? sec.recon : 0, cutoff: recHz, resonance: 0, sampleRate: b.coreRate)
    }

    // MARK: The core (one stereo sample at the core rate)

    private var rateNow: Double = 16_000
    private var bitsStep: Float = 1.0 / 2048
    private var driveGain: Float = 2

    @inline(__always) private mutating func coreSample(_ inL: Float, _ inR: Float) -> (Float, Float) {
        var l = inL, r = inR
        for slot in 0..<3 {
            switch P.stage(b.order, slot) {
            case 0:
                let w = rsWet.next()
                if w > 1e-5 { let (yl, yr) = rate(l, r); l += (yl - l) * w; r += (yr - r) * w }
            case 1:
                let w = bcWet.next()
                if w > 1e-5 { let (yl, yr) = crush(l, r); l += (yl - l) * w; r += (yr - r) * w }
            default:
                let w = drvWet.next()
                if w > 1e-5 { let (yl, yr) = drive(l, r); l += (yl - l) * w; r += (yr - r) * w }
            }
        }
        return (l, r)
    }

    @inline(__always) private mutating func rate(_ l: Float, _ r: Float) -> (Float, Float) {
        let step = rateNow / b.coreRate
        let al = rsL.aa.process(l), ar = rsR.aa.process(r)
        if !b.independentClock {
            // Linked: the right side samples on exactly the left side's clock.
            rsR.phase = rsL.phase; rsR.jitterStep = rsL.jitterStep
        }
        let uL = rsL.clock(al, step: step, jitter: b.jitter)
        let uR = rsR.clock(ar, step: step, jitter: b.jitter)
        let yl = interpolate(rsL, Float(uL)), yr = interpolate(rsR, Float(uR))
        return (rsL.rec.process(yl), rsR.rec.process(yr))
    }

    @inline(__always) private func interpolate(_ s: RefSampleRateReducer, _ u: Float) -> Float {
        switch b.interp {
        case 0: return s.hold()
        case 1: return s.linear(u)
        default: return s.sincTable(u, lanczos)
        }
    }

    @inline(__always) private mutating func crush(_ l: Float, _ r: Float) -> (Float, Float) {
        let shared: (Float, Float)? = b.bitsIndependent || b.dither == 0 ? nil : (linkRng.unit(), linkRng.unit())
        return (bcL.process(l, step: bitsStep, truncate: b.truncate, dither: b.dither, shaping: b.shaping, shared: shared),
                bcR.process(r, step: bitsStep, truncate: b.truncate, dither: b.dither, shaping: b.shaping, shared: shared))
    }

    @inline(__always) private mutating func drive(_ l: Float, _ r: Float) -> (Float, Float) {
        let bias = biasGlide.next(), tone = toneGlide.next()
        var yl = P.shape(l * driveGain + bias, mode: b.drvMode)
        var yr = P.shape(r * driveGain + bias, mode: b.drvMode)
        yl = dcL.process(yl); yr = dcR.process(yr)
        if b.drvMode == 3 { yl = tapeL.process(yl); yr = tapeR.process(yr) }
        if abs(tone) > 1e-4 {
            // TONE: ±6 dB tilt around 1.5 kHz.
            let lowL = toneL.process(yl), lowR = toneR.process(yr)
            let up = powf(2, tone), down = 1 / up
            yl = lowL * down + (yl - lowL) * up
            yr = lowR * down + (yr - lowR) * up
        }
        if b.comp {
            // Levels per sample; the correction itself is worked out at the control rate.
            drvInMS += ((l * l + r * r) * 0.5 - drvInMS) * drvMSCoef
            drvOutMS += ((yl * yl + yr * yr) * 0.5 - drvOutMS) * drvMSCoef
            drvComp += (drvWant - drvComp) * drvMSCoef
            yl *= drvComp; yr *= drvComp
        }
        return (yl, yr)
    }

    @inline(__always) private static func noise(_ w: Float, color: Int, _ pink: inout (Float, Float, Float), _ hiss: inout DAWOnePole) -> Float {
        switch color {
        case 0: return w * 1.7320508                 // RMS = NOISE LEVEL
        case 2: return hiss.highpass(w) * 2.59
        default:
            // Economy pink: three leaky integrators.
            pink.0 = 0.99765 * pink.0 + w * 0.0990460
            pink.1 = 0.96300 * pink.1 + w * 0.2965164
            pink.2 = 0.57000 * pink.2 + w * 1.0526913
            return (pink.0 + pink.1 + pink.2 + w * 0.1848) * 0.5825
        }
    }

    // MARK: Block

    mutating func process(_ block: StereoBlock, _ v: KitValues) {
        let n = block.frames
        guard n > 0 else { return }
        setUp(v)
        let anyStage = b.rsOn || b.bcOn || b.drvOn || rsWet.value > 1e-5 || bcWet.value > 1e-5 || drvWet.value > 1e-5
        var pin: Float = 0, pout: Float = 0
        var i = 0
        while i < n {
            // Carry the sample-clock phase through short/non-multiple callbacks.
            if controlFramesRemaining == 0 {
                logRate.value += (logRate.target - logRate.value) * min(1, logRate.coef * 32)
                rateNow = Double(powf(2, logRate.value))
                setUpResampler(rate: rateNow)
                bitsGlide.value += (bitsGlide.target - bitsGlide.value) * min(1, bitsGlide.coef * 32)
                bitsStep = powf(2, 1 - bitsGlide.value)
                driveDB.value += (driveDB.target - driveDB.value) * min(1, driveDB.coef * 32)
                driveGain = powf(10, driveDB.value / 20)
                drvWant = min(4, max(0.0625, sqrtf(max(drvInMS, 1e-10) / max(drvOutMS, 1e-10))))
                matchWant = min(4, max(0.0625, sqrtf(max(matchInMS, 1e-10) / max(matchOutMS, 1e-10))))
                controlFramesRemaining = 32
            }
            let len = min(controlFramesRemaining, n - i)
            for j in i..<(i + len) {
                let g = inGain.next()
                var xl = block.left[j] * g, xr = block.right[j] * g
                pin = max(pin, max(abs(block.left[j]), abs(block.right[j])))
                dryL.push(xl); dryR.push(xr)
                // PRE FILTER, at the host rate ahead of the core (crossfaded in and out).
                let pw = preWet.next()
                if pw > 1e-5 {
                    let fl = preL.process(xl), fr = preR.process(xr)
                    xl += (fl - xl) * pw; xr += (fr - xr) * pw
                }
                var wl: Float, wr: Float
                if !anyStage {
                    // Idle core: a plain 23-sample delay, nothing else runs.
                    wl = wetDelayL.read(Float(P.latency)); wr = wetDelayR.read(Float(P.latency))
                    wetDelayL.push(xl); wetDelayR.push(xr)
                    idle = true
                } else if quality == 0 {
                    let (cl, cr) = coreSample(xl, xr)
                    wl = wetDelayL.read(Float(P.latency)); wr = wetDelayR.read(Float(P.latency))
                    wetDelayL.push(cl); wetDelayR.push(cr)
                    idle = false
                } else {
                    let (al, bl) = osL.upsample(xl), (ar, br) = osR.upsample(xr)
                    let (c1l, c1r) = coreSample(al, ar)
                    let (c2l, c2r) = coreSample(bl, br)
                    wl = osL.downsample(c1l, c2l); wr = osR.downsample(c1r, c2r)
                    // Keep the delay path warm so an idle switch lines up.
                    wetDelayL.push(xl); wetDelayR.push(xr)
                    idle = false
                }
                // POST FILTER at the host rate after the core.
                let qw = postWet.next()
                if qw > 1e-5 {
                    let fl = postL.process(wl), fr = postR.process(wr)
                    wl += (fl - wl) * qw; wr += (fr - wr) * qw
                }
                // NOISE (crossfaded), at the host rate.
                let nw = noiseWet.next()
                if nw > 1e-5 {
                    let a = noiseRng.bipolar(), c = noiseRng.bipolar()
                    wl += Self.noise(a, color: b.noiseColor, &pinkL, &hissL) * noiseGain * nw
                    wr += Self.noise(c, color: b.noiseColor, &pinkR, &hissR) * noiseGain * nw
                }
                // GAIN MATCH: wet level follows the input level (slow, linked).
                if b.matchOn {
                    matchInMS += ((xl * xl + xr * xr) * 0.5 - matchInMS) * matchMSCoef
                    matchOutMS += ((wl * wl + wr * wr) * 0.5 - matchOutMS) * matchMSCoef
                    matchGain += (matchWant - matchGain) * matchMSCoef * 4
                } else {
                    matchGain += (1 - matchGain) * matchMSCoef * 4
                }
                wl *= matchGain; wr *= matchGain
                // MIX against the dry, delayed by exactly what the wet took.
                let lag = dryLag.next()
                let dl = dryL.read(lag + 1), dr = dryR.read(lag + 1)
                let m = mixAmt.next()
                var yl = dl + (wl - dl) * m, yr = dr + (wr - dr) * m
                // Quality change: a 5 ms dip so the core can change rate without a click.
                if fade != fadeTarget || pendingQuality >= 0 {
                    fade = fadeTarget > fade ? min(fadeTarget, fade + fadeStep) : max(fadeTarget, fade - fadeStep)
                    if fade == 0 && pendingQuality >= 0 {
                        quality = pendingQuality; pendingQuality = -1
                        osL.reset(); osR.reset(); rsL.reset(); rsR.reset(); preL.reset(); preR.reset(); postL.reset(); postR.reset()
                        lastPreKey = FilterKey(); lastPostKey = FilterKey(); toneRate = 0
                        lastResamplerKey.1 = -1
                        b.coreRate = quality == 0 ? hostRate : 2 * hostRate
                        fadeTarget = 1
                    }
                    yl *= fade; yr *= fade
                }
                let og = outGain.next()
                yl *= og; yr *= og
                block.left[j] = yl.isFinite ? yl : 0
                block.right[j] = yr.isFinite ? yr : 0
                pout = max(pout, max(abs(block.left[j]), abs(block.right[j])))
            }
            i += len
            controlFramesRemaining -= len
        }
        peakIn = pin; peakOut = pout
        rateShown = Float(rateNow); bitsShown = bitsGlide.value
        compShown = b.drvOn ? 20 * log10f(max(drvComp, 1e-6)) : 0
    }

    func meter(_ out: UnsafeMutablePointer<Float>) {
        out[0] = peakIn; out[1] = peakOut; out[2] = rateShown; out[3] = bitsShown; out[4] = compShown
        out[5] = 20 * log10f(max(matchGain, 1e-6)); out[6] = idle ? 0 : 1; out[7] = Float(quality)
    }
}

final class RefSuperSamplerDSP: KitEffectDSP {
    private let lanczos = RefSampleRateReducer.lanczosTable()
    private var engine: RefSuperSamplerEngine
    var latencySamples: Int { RefSuperSampler.latency }
    var silentTailSeconds: Double { 0.05 }

    init() { engine = RefSuperSamplerEngine(lanczos: lanczos) }
    deinit { lanczos.deallocate() }

    func prepare(sampleRate: Double, maximumFrames: Int) { engine.prepare(sampleRate: sampleRate, maximumFrames: maximumFrames) }
    func reset() { engine.reset() }
    func process(_ block: StereoBlock, _ v: KitValues) {
        var e = engine
        e.process(block, v)
        engine = e
    }
    func meter(_ out: UnsafeMutablePointer<Float>) { engine.meter(out) }
}

// MARK: - The comparison

private func randomValues(_ rng: inout AudioRandom) -> [Double] {
    SuperSampler.params.map { p in
        let s = p.spec
        let u = Double(rng.unit())
        if s.taper == .logarithmic, s.minimum > 0 { return s.minimum * pow(s.maximum / s.minimum, u) }
        return s.minimum + (s.maximum - s.minimum) * u
    }
}

private func render(_ dsp: KitEffectDSP, _ a: [Double], _ b: [Double], _ inL: [Float], _ inR: [Float], rate: Double) -> ([Float], [Float], [Float]) {
    dsp.prepare(sampleRate: rate, maximumFrames: 1_024)
    var l = inL, r = inR
    var meters: [Float] = []
    var done = 0, k = 0
    a.withUnsafeBufferPointer { av in
        b.withUnsafeBufferPointer { bv in
            while done < l.count {
                let n = min(blockSizes[k % blockSizes.count], l.count - done)
                let v = KitValues(base: (done < l.count / 2 ? av : bv).baseAddress!)
                l.withUnsafeMutableBufferPointer { lp in
                    r.withUnsafeMutableBufferPointer { rp in
                        dsp.process(StereoBlock(left: lp.baseAddress! + done, right: rp.baseAddress! + done, frames: n), v)
                    }
                }
                var m = [Float](repeating: 0, count: 8)
                m.withUnsafeMutableBufferPointer { dsp.meter($0.baseAddress!) }
                meters += m
                done += n; k += 1
            }
        }
    }
    return (l, r, meters)
}

private func same(_ x: [Float], _ y: [Float]) -> Bool {
    x.count == y.count && zip(x, y).allSatisfy { $0.bitPattern == $1.bitPattern }
}

func superSamplerChecks() {
    let sigs = signals().map { (name, l, r) in (name, Array(l.prefix(12_000)), Array(r.prefix(12_000))) }
    var rng = AudioRandom(seed: 0x55A3)
    let defaults = SuperSampler.params.map(\.spec.defaultValue)
    var cases: [(String, [Double], [Double])] = [("defaults", defaults, defaults)]
    for i in 0..<240 { cases.append(("random \(i)", randomValues(&rng), randomValues(&rng))) }
    var compared = 0, mismatches: [String] = []
    var refTime = 0.0, nativeTime = 0.0
    for rate in [44_100.0, 48_000, 96_000] {
        for (ci, c) in cases.enumerated() {
            // Every case on every signal at 48 kHz; a rotating signal at the other rates.
            let picked = rate == 48_000 ? sigs : [sigs[ci % sigs.count]]
            for (name, l, r) in picked {
                let t0 = Date()
                let want = render(RefSuperSamplerDSP(), c.1, c.2, l, r, rate: rate)
                let t1 = Date()
                let got = render(SuperSamplerDSP(), c.1, c.2, l, r, rate: rate)
                nativeTime += Date().timeIntervalSince(t1); refTime += t1.timeIntervalSince(t0)
                compared += 1
                if !(same(want.0, got.0) && same(want.1, got.1) && same(want.2, got.2)) {
                    mismatches.append("\(c.0) \(name) \(Int(rate)) Hz")
                }
            }
        }
    }
    for m in mismatches.prefix(8) { print("     SUPER SAMPLER differs:", m) }
    check(mismatches.isEmpty, "SUPER SAMPLER native loop bit-identical to the Swift engine (\(compared - mismatches.count)/\(compared) renders, outputs and meters)")
    print(String(format: "     SUPER SAMPLER render time: Swift %.2f s, native %.2f s", refTime, nativeTime))
}
