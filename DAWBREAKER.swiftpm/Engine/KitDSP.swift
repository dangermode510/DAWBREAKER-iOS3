// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
#if canImport(Atomics)
import Atomics
#else
import Synchronization
#endif

// MARK: - Building blocks for the kit instruments and effects
//
// Pure Swift (no Accelerate), so the same code runs on the iPad and in the Linux checks
// (tools/kit/check.sh). Everything that allocates does it in `init` / `prepare` on the main
// thread; every `process` / `next` is allocation-free and safe on the audio thread.

// MARK: Audio-thread storage

/// A fixed row of values (voices, filters, envelopes) edited in place: no copy, uniqueness or
/// exclusivity checks per access on the audio thread, which a Swift array stored in a class
/// costs on every element touched. The owner makes it in `init` and calls `free()` in `deinit`.
struct KitStore<V> {
    let base: UnsafeMutablePointer<V>
    let count: Int
    init(_ make: () -> V, count: Int) {
        base = .allocate(capacity: count)
        for i in 0..<count { (base + i).initialize(to: make()) }
        self.count = count
    }
    init(repeating v: V, count: Int) { self.init({ v }, count: count) }
    var indices: Range<Int> { 0..<count }
    subscript(_ i: Int) -> V {
        unsafeAddress { UnsafePointer(base + i) }
        nonmutating unsafeMutableAddress { base + i }
    }
    func free() { base.deinitialize(count: count); base.deallocate() }
}

/// Watches a few knobs and says when any of them moved since the last look, without building
/// an array each block (the audio thread never allocates). The first look always reports a
/// change; `forget()` makes the next one report again.
struct KitWatch {
    private let indices: [Int]
    private let last: KitStore<Double>
    init(_ indices: [Int]) {
        self.indices = indices
        last = KitStore(repeating: .nan, count: indices.count)
    }
    func forget() { for i in last.indices { last[i] = .nan } }
    func changed(_ v: KitValues) -> Bool {
        var moved = false
        indices.withUnsafeBufferPointer { ix in
            for k in 0..<ix.count where v[ix[k]] != last[k] || last[k].isNaN {
                last[k] = v[ix[k]]; moved = true
            }
        }
        return moved
    }
    func free() { last.free() }
}

// MARK: Complex FFT (radix 2, in place)

/// A complex FFT of a fixed power-of-two size with its twiddles and bit-reversal table made once.
final class KitFFT {
    let n: Int
    private let cosT: [Float]
    private let sinT: [Float]
    private let rev: [Int]

    init(size: Int) {
        var s = 2
        while s < size { s <<= 1 }
        n = s
        cosT = (0..<(s / 2)).map { Float(cos(2 * Double.pi * Double($0) / Double(s))) }
        sinT = (0..<(s / 2)).map { Float(-sin(2 * Double.pi * Double($0) / Double(s))) }
        var r = [Int](repeating: 0, count: s)
        var bits = 0
        while (1 << bits) < s { bits += 1 }
        for i in 0..<s {
            var x = i, y = 0
            for _ in 0..<bits { y = (y << 1) | (x & 1); x >>= 1 }
            r[i] = y
        }
        rev = r
    }

    /// In place. `inverse` = true runs the conjugate transform and divides by n.
    func transform(_ re: UnsafeMutablePointer<Float>, _ im: UnsafeMutablePointer<Float>, inverse: Bool) {
        rev.withUnsafeBufferPointer { rv in
            for i in 0..<n {
                let j = rv[i]
                if j > i {
                    let tr = re[i]; re[i] = re[j]; re[j] = tr
                    let ti = im[i]; im[i] = im[j]; im[j] = ti
                }
            }
        }
        let sign: Float = inverse ? -1 : 1
        cosT.withUnsafeBufferPointer { ct in
            sinT.withUnsafeBufferPointer { st in
                var len = 2
                while len <= n {
                    let half = len / 2
                    let step = n / len
                    var start = 0
                    while start < n {
                        var k = 0
                        for j in 0..<half {
                            let wr = ct[k], wi = st[k] * sign
                            let a = start + j, b = a + half
                            let xr = re[b] * wr - im[b] * wi
                            let xi = re[b] * wi + im[b] * wr
                            re[b] = re[a] - xr; im[b] = im[a] - xi
                            re[a] += xr; im[a] += xi
                            k += step
                        }
                        start += len
                    }
                    len <<= 1
                }
            }
        }
        if inverse {
            let s = 1 / Float(n)
            for i in 0..<n { re[i] *= s; im[i] *= s }
        }
    }

    /// Main thread helper: the magnitude spectrum (bins 0...n/2) of a real signal.
    func magnitudes(_ x: [Float]) -> [Float] {
        var re = [Float](repeating: 0, count: n), im = [Float](repeating: 0, count: n)
        for i in 0..<min(n, x.count) { re[i] = x[i] }
        re.withUnsafeMutableBufferPointer { r in im.withUnsafeMutableBufferPointer { i in transform(r.baseAddress!, i.baseAddress!, inverse: false) } }
        return (0...(n / 2)).map { sqrtf(re[$0] * re[$0] + im[$0] * im[$0]) }
    }
}

// MARK: FIR kernels and the partitioned convolver

/// An impulse response cut into partitions of `block` samples, each stored as its spectrum
/// (FFT size 2 × block). Made on the main thread, read-only afterwards.
final class KitKernel {
    let block: Int
    let partitions: Int
    let re: [[Float]]
    let im: [[Float]]
    /// The response itself (displays, checks).
    let taps: [Float]
    /// What the FIR really does minus what was asked of it, dB, on `KitEQGrid`'s 512-point
    /// 20 Hz – 20 kHz grid (empty when not worked out). A face adds it to its drawn curve so
    /// the picture is the sound, including where 8,191 taps can't follow a steep low cut.
    var deviation: [Double] = []

    init(impulse: [Float], block: Int) {
        self.block = block
        taps = impulse
        let fft = KitFFT(size: block * 2)
        let p = max(1, (impulse.count + block - 1) / block)
        partitions = p
        var allRe: [[Float]] = [], allIm: [[Float]] = []
        for k in 0..<p {
            var r = [Float](repeating: 0, count: 2 * block), i = [Float](repeating: 0, count: 2 * block)
            for t in 0..<block where k * block + t < impulse.count { r[t] = impulse[k * block + t] }
            r.withUnsafeMutableBufferPointer { rp in i.withUnsafeMutableBufferPointer { ip in fft.transform(rp.baseAddress!, ip.baseAddress!, inverse: false) } }
            allRe.append(r); allIm.append(i)
        }
        re = allRe; im = allIm
    }
}

/// Uniformly partitioned overlap-save convolution of a stereo pair through one kernel. Output
/// is exactly `block` samples late. Both channels ride one complex FFT (left = real part,
/// right = imaginary part): the kernel is real, so its spectrum keeps the two apart and the
/// inverse gives left back in the real part and right in the imaginary part. That halves the
/// FFTs and the spectrum multiplies of two mono convolvers. A new kernel (same block, at most
/// `maxPartitions`) is taken at the next hop and crossfaded in over that hop, so swapping
/// kernels never clicks. Every buffer is a raw pointer made in `init` (no copy, uniqueness or
/// exclusivity checks per sample on the audio thread).
final class KitConvolver {
    let block: Int
    let maxPartitions: Int
    private let fft: KitFFT
    /// The input spectra, newest at `fdlIndex`: `maxPartitions` rows of 2 × block.
    private let fdlRe: UnsafeMutablePointer<Float>
    private let fdlIm: UnsafeMutablePointer<Float>
    private var fdlIndex = 0
    /// The last two blocks in (left, right), the block coming in, the block going out.
    private let histL: UnsafeMutablePointer<Float>, histR: UnsafeMutablePointer<Float>
    private let inL: UnsafeMutablePointer<Float>, inR: UnsafeMutablePointer<Float>
    private let outL: UnsafeMutablePointer<Float>, outR: UnsafeMutablePointer<Float>
    private var pos = 0
    /// Work spectra: the new kernel's sum, and the old one's while crossfading.
    private let aRe: UnsafeMutablePointer<Float>, aIm: UnsafeMutablePointer<Float>
    private let bRe: UnsafeMutablePointer<Float>, bIm: UnsafeMutablePointer<Float>
    private let buffers: [UnsafeMutablePointer<Float>]
    private(set) var kernel: KitKernel?
    private var pending: KitKernel?
    private var hasPending = false

    var latency: Int { block }

    init(block: Int, maxPartitions: Int) {
        self.block = block
        self.maxPartitions = max(1, maxPartitions)
        fft = KitFFT(size: block * 2)
        let n = block * 2
        func make(_ count: Int) -> UnsafeMutablePointer<Float> {
            let p = UnsafeMutablePointer<Float>.allocate(capacity: count)
            p.initialize(repeating: 0, count: count)
            return p
        }
        fdlRe = make(n * self.maxPartitions); fdlIm = make(n * self.maxPartitions)
        histL = make(n); histR = make(n)
        inL = make(block); inR = make(block); outL = make(block); outR = make(block)
        aRe = make(n); aIm = make(n); bRe = make(n); bIm = make(n)
        buffers = [fdlRe, fdlIm, histL, histR, inL, inR, outL, outR, aRe, aIm, bRe, bIm]
    }

    deinit { for b in buffers { b.deallocate() } }

    /// Audio thread (or main before playing). Takes effect at the next hop.
    func setKernel(_ k: KitKernel?) {
        pending = k
        hasPending = true
    }

    func reset() {
        let n = 2 * block
        fdlRe.update(repeating: 0, count: n * maxPartitions); fdlIm.update(repeating: 0, count: n * maxPartitions)
        histL.update(repeating: 0, count: n); histR.update(repeating: 0, count: n)
        for p in [inL, inR, outL, outR] { p.update(repeating: 0, count: block) }
        pos = 0
        if hasPending { kernel = pending; hasPending = false }
    }

    /// One stereo sample in, one out (`block` samples late).
    @inline(__always) func process(_ l: Float, _ r: Float) -> (Float, Float) {
        let y = (outL[pos], outR[pos])
        inL[pos] = l; inR[pos] = r
        pos += 1
        if pos == block { pos = 0; hop() }
        return y
    }

    /// The kernel's partitions times the input spectra, summed, back to time (real = left,
    /// imaginary = right).
    private func accumulate(_ k: KitKernel, _ outRe: UnsafeMutablePointer<Float>, _ outIm: UnsafeMutablePointer<Float>) {
        let n = 2 * block
        outRe.update(repeating: 0, count: n); outIm.update(repeating: 0, count: n)
        let parts = min(k.partitions, maxPartitions)
        for p in 0..<parts {
            var j = fdlIndex - p
            if j < 0 { j += maxPartitions }
            let xr = fdlRe + j * n, xi = fdlIm + j * n
            k.re[p].withUnsafeBufferPointer { hrb in k.im[p].withUnsafeBufferPointer { hib in
                let hr = hrb.baseAddress!, hi = hib.baseAddress!
                for i in 0..<n {
                    outRe[i] += hr[i] * xr[i] - hi[i] * xi[i]
                    outIm[i] += hr[i] * xi[i] + hi[i] * xr[i]
                }
            } }
        }
        fft.transform(outRe, outIm, inverse: true)
    }

    private func hop() {
        let b = block, n = 2 * block
        histL.update(from: histL + b, count: b); (histL + b).update(from: inL, count: b)
        histR.update(from: histR + b, count: b); (histR + b).update(from: inR, count: b)
        fdlIndex += 1
        if fdlIndex >= maxPartitions { fdlIndex = 0 }
        let xr = fdlRe + fdlIndex * n, xi = fdlIm + fdlIndex * n
        xr.update(from: histL, count: n); xi.update(from: histR, count: n)
        fft.transform(xr, xi, inverse: false)
        let old = kernel
        if hasPending { kernel = pending; hasPending = false }
        guard let k = kernel else {
            outL.update(repeating: 0, count: b); outR.update(repeating: 0, count: b)
            return
        }
        accumulate(k, aRe, aIm)
        if let old, old !== k {
            accumulate(old, bRe, bIm)
            for i in 0..<b {
                let t = Float(i) / Float(b)
                outL[i] = aRe[b + i] * t + bRe[b + i] * (1 - t)
                outR[i] = aIm[b + i] * t + bIm[b + i] * (1 - t)
            }
        } else {
            outL.update(from: aRe + b, count: b); outR.update(from: aIm + b, count: b)
        }
    }
}

// MARK: Linear-phase FIR design

enum KitFIRDesign {
    /// A linear-phase FIR of `taps` (odd) samples whose magnitude follows `gain(hz)` (linear),
    /// by frequency sampling on a fine grid and a Blackman window. Delay = (taps − 1) / 2.
    static func linearPhase(taps: Int, sampleRate: Double, gain: (Double) -> Double) -> [Float] {
        let n = taps | 1
        let size = KitFFT(size: n * 4).n
        let fft = KitFFT(size: size)
        var re = [Float](repeating: 0, count: size), im = [Float](repeating: 0, count: size)
        for k in 0...(size / 2) {
            let hz = Double(k) * sampleRate / Double(size)
            let g = Float(gain(hz))
            re[k] = g
            if k > 0 && k < size / 2 { re[size - k] = g }
        }
        re.withUnsafeMutableBufferPointer { r in im.withUnsafeMutableBufferPointer { i in fft.transform(r.baseAddress!, i.baseAddress!, inverse: true) } }
        // Zero-phase response centred at 0 → shift by (n-1)/2 and window.
        let half = (n - 1) / 2
        var h = [Float](repeating: 0, count: n)
        for t in 0..<n {
            let idx = (t - half + size) % size
            let w = 0.42 - 0.5 * cos(2 * Double.pi * Double(t) / Double(n - 1)) + 0.08 * cos(4 * Double.pi * Double(t) / Double(n - 1))
            h[t] = re[idx] * Float(w)
        }
        return h
    }

    /// The FIR's magnitude in dB on a log grid of `points` from 20 Hz to 20 kHz (one zero-padded
    /// FFT, read between bins), for drawing what a linear-phase kernel really does.
    static func responseDB(_ h: [Float], sampleRate: Double, points: Int = 512) -> [Double] {
        let fft = KitFFT(size: max(h.count * 4, 4096))
        let n = fft.n
        let mags = fft.magnitudes(h)
        return (0..<points).map { i in
            let hz = 20 * pow(1000, Double(i) / Double(max(points - 1, 1)))
            let k = min(hz / sampleRate * Double(n), Double(n / 2) - 1)
            let k0 = Int(k), f = Float(k - Double(k0))
            let m = mags[k0] + (mags[k0 + 1] - mags[k0]) * f
            return 20 * log10(max(Double(m), 1e-9))
        }
    }

    /// The magnitude of an FIR at `hz` (plots, checks).
    static func response(_ h: [Float], hz: Double, sampleRate: Double) -> Double {
        let w = 2 * Double.pi * hz / sampleRate
        var r = 0.0, i = 0.0
        for (t, c) in h.enumerated() { r += Double(c) * cos(w * Double(t)); i -= Double(c) * sin(w * Double(t)) }
        return sqrt(r * r + i * i)
    }
}

// MARK: Biquad response (displays)

enum KitCurve {
    /// |H| in dB of an RBJ biquad at `hz` (the same formulas as DAWBiquad).
    static func biquadDB(_ kind: DAWBiquad.Kind, frequency: Double, q: Double, gainDB: Double, hz: Double, sampleRate: Double) -> Double {
        let f = max(10, min(frequency, sampleRate * 0.45))
        let w0 = 2 * Double.pi * f / sampleRate
        let cw = cos(w0), sw = sin(w0)
        let alpha = sw / (2 * max(q, 0.05))
        let A = pow(10, gainDB / 40)
        var b0 = 1.0, b1 = 0.0, b2 = 0.0, a0 = 1.0, a1 = 0.0, a2 = 0.0
        switch kind {
        case .lowpass: b0 = (1 - cw) / 2; b1 = 1 - cw; b2 = b0; a0 = 1 + alpha; a1 = -2 * cw; a2 = 1 - alpha
        case .highpass: b0 = (1 + cw) / 2; b1 = -(1 + cw); b2 = b0; a0 = 1 + alpha; a1 = -2 * cw; a2 = 1 - alpha
        case .bandpass: b0 = alpha; b1 = 0; b2 = -alpha; a0 = 1 + alpha; a1 = -2 * cw; a2 = 1 - alpha
        case .notch: b0 = 1; b1 = -2 * cw; b2 = 1; a0 = 1 + alpha; a1 = -2 * cw; a2 = 1 - alpha
        case .allpass: return 0
        case .peak: b0 = 1 + alpha * A; b1 = -2 * cw; b2 = 1 - alpha * A; a0 = 1 + alpha / A; a1 = -2 * cw; a2 = 1 - alpha / A
        case .lowShelf:
            let s = 2 * sqrt(A) * alpha
            b0 = A * ((A + 1) - (A - 1) * cw + s); b1 = 2 * A * ((A - 1) - (A + 1) * cw); b2 = A * ((A + 1) - (A - 1) * cw - s)
            a0 = (A + 1) + (A - 1) * cw + s; a1 = -2 * ((A - 1) + (A + 1) * cw); a2 = (A + 1) + (A - 1) * cw - s
        case .highShelf:
            let s = 2 * sqrt(A) * alpha
            b0 = A * ((A + 1) + (A - 1) * cw + s); b1 = -2 * A * ((A - 1) + (A + 1) * cw); b2 = A * ((A + 1) + (A - 1) * cw - s)
            a0 = (A + 1) - (A - 1) * cw + s; a1 = 2 * ((A - 1) - (A + 1) * cw); a2 = (A + 1) - (A - 1) * cw - s
        }
        let w = 2 * Double.pi * hz / sampleRate
        let c1 = cos(w), s1 = sin(w), c2 = cos(2 * w), s2 = sin(2 * w)
        let nr = b0 + b1 * c1 + b2 * c2, ni = -(b1 * s1 + b2 * s2)
        let dr = a0 + a1 * c1 + a2 * c2, di = -(a1 * s1 + a2 * s2)
        let mag = sqrt((nr * nr + ni * ni) / max(dr * dr + di * di, 1e-30))
        return 20 * log10(max(mag, 1e-9))
    }

    /// Log-spaced frequencies from 20 Hz to 20 kHz.
    static func logHz(_ i: Int, of count: Int) -> Double {
        20 * pow(1000, Double(i) / Double(max(count - 1, 1)))
    }
}

// MARK: State variable filter (TPT / zero-delay feedback)

struct KitSVF {
    enum Mode: Int { case lowpass = 0, bandpass, highpass, notch, peak }
    /// A step parameter's mode (0 LOW, 1 BAND, 2 HIGH, 3 NOTCH, 4 PEAK), clamped; no allocation.
    @inline(__always) static func mode(_ step: Int) -> Mode { Mode(rawValue: min(max(step, 0), 4)) ?? .lowpass }
    private var ic1: Float = 0, ic2: Float = 0
    private var g: Float = 0.1, k: Float = 1.4, a1: Float = 0, a2: Float = 0, a3: Float = 0

    mutating func reset() { ic1 = 0; ic2 = 0 }
    /// Clears a blown-up state (after a block of `processFast`).
    @inline(__always) mutating func settle() { if !(ic1 + ic2).isFinite { ic1 = 0; ic2 = 0 } }

    /// `resonance` 0…1 (self-oscillation near 1).
    @inline(__always) mutating func set(cutoff: Float, resonance: Float, sampleRate: Float) {
        let fc = max(16, min(cutoff, sampleRate * 0.49))
        g = KitMath.tanApprox(Float.pi * fc / sampleRate)
        k = 2 - 1.98 * max(0, min(resonance, 1))
        a1 = 1 / (1 + g * (g + k))
        a2 = g * a1
        a3 = g * a2
    }

    @inline(__always) mutating func process(_ x: Float, _ mode: Mode) -> Float {
        let y = processFast(x, mode)
        if !(ic1 + ic2).isFinite { ic1 = 0; ic2 = 0 }
        return y
    }
    /// `process` without the per-sample blow-up check: call `settle()` once per block after.
    @inline(__always) mutating func processFast(_ x: Float, _ mode: Mode) -> Float {
        let v3 = x - ic2
        let v1 = a1 * ic1 + a2 * v3
        let v2 = ic2 + a2 * ic1 + a3 * v3
        ic1 = 2 * v1 - ic1
        ic2 = 2 * v2 - ic2
        switch mode {
        case .lowpass: return v2
        case .bandpass: return v1
        case .highpass: return x - k * v1 - v2
        case .notch: return x - k * v1
        case .peak: return v2 - (x - k * v1 - v2)
        }
    }
}

enum KitMath {
    /// One of up to five constants by index, clamped (audio thread: no array literal).
    @inline(__always) static func pick(_ i: Int, _ a: Float, _ b: Float, _ c: Float, _ d: Float, _ e: Float) -> Float {
        switch i {
        case ...0: return a
        case 1: return b
        case 2: return c
        case 3: return d
        default: return e
        }
    }
    /// tan(x) for 0…π/2 (filters).
    @inline(__always) static func tanApprox(_ x: Float) -> Float { tanf(min(max(x, 0), 1.5706)) }
    /// sin(2π·p) for p in 0…1, a parabola fit (error < 0.1 %), for additive partials.
    @inline(__always) static func fastSin(_ p: Float) -> Float {
        let x = (p < 0.5 ? p : p - 1) * 2          // −1…1 ↔ −π…π
        let y = 4 * x * (1 - abs(x))
        return y * (0.775 + 0.225 * abs(y))
    }
    @inline(__always) static func midiHz(_ note: Float) -> Float { 440 * powf(2, (note - 69) / 12) }
    @inline(__always) static func dbGain(_ db: Float) -> Float { powf(10, db / 20) }
    @inline(__always) static func clamp(_ x: Float, _ lo: Float, _ hi: Float) -> Float { max(lo, min(hi, x)) }
    /// Equal-power pan (−1…1) gains.
    @inline(__always) static func pan(_ p: Float) -> (Float, Float) {
        let a = (max(-1, min(1, p)) + 1) * Float.pi / 4
        return (cosf(a), sinf(a))
    }
}

// MARK: ADSR

struct KitADSR {
    enum Stage { case idle, attack, decay, sustain, release }
    private(set) var stage: Stage = .idle
    private(set) var value: Float = 0
    private var attackStep: Float = 1
    private var decayCoef: Float = 0
    private var releaseCoef: Float = 0
    private var sustain: Float = 1

    mutating func set(attack: Double, decay: Double, sustain s: Double, release: Double, sampleRate: Double) {
        attackStep = Float(1 / max(attack * sampleRate, 1))
        decayCoef = Float(exp(-4.6 / max(decay * sampleRate, 1)))
        releaseCoef = Float(exp(-4.6 / max(release * sampleRate, 1)))
        sustain = Float(min(max(s, 0), 1))
    }

    mutating func gate(_ on: Bool) {
        if on { stage = .attack } else if stage != .idle { stage = .release }
    }

    /// Restart from zero (a fresh voice).
    mutating func start() { value = 0; stage = .attack }
    mutating func kill() { value = 0; stage = .idle }

    var active: Bool { stage != .idle }

    @inline(__always) mutating func next() -> Float {
        switch stage {
        case .idle: return 0
        case .attack:
            value += attackStep
            if value >= 1 { value = 1; stage = .decay }
        case .decay:
            value = sustain + (value - sustain) * decayCoef
            if abs(value - sustain) < 1e-4 { value = sustain; stage = .sustain }
        case .sustain:
            value = sustain
        case .release:
            value *= releaseCoef
            if value < 1e-5 { value = 0; stage = .idle }
        }
        return value
    }
}

// MARK: Oscillators

/// Band-limited (PolyBLEP) classic shapes with hard sync.
struct KitOsc {
    enum Shape: Int { case saw = 0, square, triangle, sine, pulse }
    private(set) var phase: Float = 0
    private var tri: Float = 0
    /// True on the sample the phase wrapped (for syncing a slave).
    private(set) var wrapped = false

    mutating func reset(phase p: Float = 0) { phase = p; tri = 0 }

    @inline(__always) static func blep(_ t: Float, _ dt: Float) -> Float {
        if t < dt { let x = t / dt; return x + x - x * x - 1 }
        if t > 1 - dt { let x = (t - 1) / dt; return x * x + x + x + 1 }
        return 0
    }

    /// `inc` = hz / sampleRate. `width` for pulse 0.05…0.95.
    @inline(__always) mutating func next(_ shape: Shape, inc: Float, width: Float = 0.5) -> Float {
        let dt = max(1e-6, min(inc, 0.49))
        var y: Float
        switch shape {
        case .sine:
            y = sinf(phase * 2 * .pi)
        case .saw:
            y = 2 * phase - 1 - KitOsc.blep(phase, dt)
        case .square, .pulse:
            let w = shape == .square ? 0.5 : max(0.05, min(width, 0.95))
            y = phase < w ? 1 : -1
            y += KitOsc.blep(phase, dt)
            var p2 = phase - w
            if p2 < 0 { p2 += 1 }
            y -= KitOsc.blep(p2, dt)
        case .triangle:
            var sq: Float = phase < 0.5 ? 1 : -1
            sq += KitOsc.blep(phase, dt)
            var p2 = phase + 0.5
            if p2 >= 1 { p2 -= 1 }
            sq -= KitOsc.blep(p2, dt)
            tri = dt * 4 * sq + (1 - dt * 0.5) * tri
            y = tri
        }
        phase += dt
        wrapped = false
        if phase >= 1 { phase -= 1; wrapped = true }
        return y
    }

    /// Hard sync: restart the cycle (the master wrapped).
    @inline(__always) mutating func sync() { phase = 0 }
}

/// Eight band-limited saws side by side (PolyBLEP, one SIMD lane each): ensembles.
struct KitSawBank8 {
    var phase = SIMD8<Float>(repeating: 0)

    /// One sample of every lane at `inc` cycles per sample (0 < inc < 0.5; `inv` = 1 / inc).
    @inline(__always) mutating func next(_ inc: SIMD8<Float>, _ inv: SIMD8<Float>) -> SIMD8<Float> {
        let p = phase
        let one = SIMD8<Float>(repeating: 1)
        // PolyBLEP at the wrap: just after (p < inc) and just before (p > 1 − inc).
        let x1 = p * inv
        let x2 = (p - one) * inv
        let b1 = x1 * (2 - x1) - one              // x1 + x1 − x1² − 1
        let b2 = x2 * (x2 + 2) + one              // x2² + 2 x2 + 1
        let zero = SIMD8<Float>(repeating: 0)
        let blep = zero.replacing(with: b1, where: p .< inc).replacing(with: b2, where: p .> one - inc)
        var q = p + inc
        q.replace(with: q - one, where: q .>= one)
        phase = q
        return p * 2 - one - blep
    }
}

/// Sine with phase modulation (FM operators).
struct KitOperator {
    private(set) var phase: Float = 0
    mutating func reset() { phase = 0 }
    @inline(__always) mutating func next(inc: Float, pm: Float) -> Float {
        let y = sinf((phase + pm) * 2 * .pi)
        phase += inc
        if phase >= 1 { phase -= floorf(phase) }
        return y
    }
}

/// Bank of single-cycle tables (each with octave mip levels: band-limited by removing the
/// harmonics above Nyquist). Built on the main thread from harmonic amplitudes.
final class KitWavetable {
    static let size = 2048
    static let levels = 11
    /// Every table in one block: (frame × levels + level) × (size + 1) + sample (one guard
    /// sample at the end of each table), so the audio thread reads plain memory.
    let data: UnsafeMutablePointer<Float>
    let frameCount: Int
    let names: [String]
    static let stride = size + 1

    deinit { data.deallocate() }

    init(spectra: [(name: String, amps: [Float], phases: [Float]?)]) {
        // Each level by one inverse FFT: harmonic h at bin h (sine phase), cut at the level's limit.
        let n = KitWavetable.size
        let fft = KitFFT(size: n)
        var re = [Float](repeating: 0, count: n), im = [Float](repeating: 0, count: n)
        var all: [[[Float]]] = []
        for s in spectra {
            var lv: [[Float]] = []
            for level in 0..<KitWavetable.levels {
                let maxH = max(1, (n / 2 - 1) >> level)
                for i in 0..<n { re[i] = 0; im[i] = 0 }
                for h in 0..<min(s.amps.count, maxH) where s.amps[h] != 0 {
                    let a = s.amps[h], ph = s.phases?[h] ?? 0
                    let k = h + 1
                    // sin(2πkt/n + ph): bins k and n−k.
                    let cr = a * 0.5 * sinf(ph), ci = -a * 0.5 * cosf(ph)
                    re[k] += cr; im[k] += ci
                    re[n - k] += cr; im[n - k] -= ci
                }
                re.withUnsafeMutableBufferPointer { r in im.withUnsafeMutableBufferPointer { i in fft.transform(r.baseAddress!, i.baseAddress!, inverse: true) } }
                var t = [Float](repeating: 0, count: n + 1)
                var peak: Float = 1e-9
                for i in 0..<n { t[i] = re[i] * Float(n); peak = max(peak, abs(t[i])) }
                for i in 0..<n { t[i] /= peak }
                t[n] = t[0]
                lv.append(t)
            }
            all.append(lv)
        }
        frameCount = all.count
        data = .allocate(capacity: max(1, all.count) * KitWavetable.levels * KitWavetable.stride)
        for (f, lv) in all.enumerated() {
            for (level, t) in lv.enumerated() {
                let base = (f * KitWavetable.levels + level) * KitWavetable.stride
                for i in 0..<KitWavetable.stride { data[base + i] = t[i] }
            }
        }
        names = spectra.map(\.name)
    }

    /// The mip level for a phase increment (cycles per sample).
    @inline(__always) static func level(_ inc: Float) -> Int {
        let harmonics = 0.5 / max(inc, 1e-7)   // harmonics that fit below Nyquist
        var l = 0
        var h = Float(size / 2)
        while l < levels - 1 && h > harmonics { h *= 0.5; l += 1 }
        return l
    }

    /// Reads frame position `pos` (0…frames−1, fractional: morphs) at `phase`.
    @inline(__always) func read(pos: Float, phase: Float, level: Int) -> Float {
        let fc = frameCount
        let p = max(0, min(pos, Float(fc - 1)))
        let f0 = Int(p), f1 = min(f0 + 1, fc - 1)
        let mix = p - Float(f0)
        let x = phase * Float(KitWavetable.size)
        let xi = Int(x)
        let i = xi & (KitWavetable.size - 1)
        let fr = x - Float(xi)
        let a = data + (f0 * KitWavetable.levels + level) * KitWavetable.stride
        let b = data + (f1 * KitWavetable.levels + level) * KitWavetable.stride
        let va = a[i] + (a[i + 1] - a[i]) * fr
        if mix <= 0 { return va }
        let vb = b[i] + (b[i + 1] - b[i]) * fr
        return va + (vb - va) * mix
    }

    // MARK: Factory banks (built once)

    /// Harmonic amplitudes for named shapes.
    static func harmonics(_ name: String, _ count: Int = 512) -> [Float] {
        (1...count).map { h -> Float in
            let n = Float(h)
            switch name {
            case "SINE": return h == 1 ? 1 : 0
            case "SAW": return 1 / n
            case "SQUARE": return h % 2 == 1 ? 1 / n : 0
            case "TRIANGLE": return h % 2 == 1 ? ((h / 2) % 2 == 0 ? 1 : -1) / (n * n) : 0
            case "ORGAN": return [1, 2, 3, 4, 6, 8].contains(h) ? 1 / sqrtf(n) : 0
            case "GLASS": return [1, 3, 7, 12, 19].contains(h) ? 1 / n : 0
            case "VOX": let f1 = expf(-powf((n - 3) / 1.5, 2)), f2 = expf(-powf((n - 11) / 3, 2)); return (f1 + 0.6 * f2) / sqrtf(n)
            case "BELL": return [1, 2, 5, 9, 14].contains(h) ? 1 / sqrtf(n) : 0
            case "HOLLOW": return h % 2 == 1 ? 1 / (n * sqrtf(n)) : 0.15 / n
            case "BRIGHT": return 1 / sqrtf(n)
            case "PULSE25": return sinf(Float.pi * n * 0.25) / n
            case "PULSE10": return sinf(Float.pi * n * 0.1) / n
            case "FORMANT": let c = expf(-powf((n - 6) / 2, 2)); return c + (h == 1 ? 0.5 : 0)
            case "METAL": return (h % 5 == 0 || h % 7 == 0) ? 1 / sqrtf(n) : 0.05 / n
            case "SUB": return h == 1 ? 1 : (h == 2 ? 0.3 : 0)
            default: return h == 1 ? 1 : 0
            }
        }
    }

    /// A morphing bank: each named shape is one frame, in order.
    static func bank(_ names: [String]) -> KitWavetable {
        KitWavetable(spectra: names.map { ($0, harmonics($0), nil) })
    }
}

// MARK: Delay line with cubic read (fixed capacity)

extension DAWDelay {
    /// A ring the size KitDelay makes for `capacity` (at least 4 samples), silent (main thread):
    /// the kit effects that run in the native core keep their lines as these.
    init(kit capacity: Int) { self.init(); prepare(capacity: max(4, capacity)) }
}

final class KitDelay {
    private let buf: UnsafeMutablePointer<Float>
    private var w = 0
    let capacity: Int

    init(capacity: Int) {
        self.capacity = max(4, capacity)
        buf = .allocate(capacity: self.capacity)
        buf.initialize(repeating: 0, count: self.capacity)
    }

    deinit { buf.deallocate() }

    func reset() { for i in 0..<capacity { buf[i] = 0 }; w = 0 }

    @inline(__always) func push(_ x: Float) {
        buf[w] = x
        w += 1
        if w >= capacity { w = 0 }
    }

    /// `d` samples back from the newest pushed sample + 1 (d ≥ 1), cubic (Hermite).
    @inline(__always) func read(_ d: Float) -> Float {
        let dd = max(1, min(d, Float(capacity - 4)))
        let i = Int(dd)
        let f = dd - Float(i)
        @inline(__always) func at(_ k: Int) -> Float {
            var j = w - k
            while j < 0 { j += capacity }
            return buf[j]
        }
        let xm1 = at(i - 1 < 1 ? 1 : i - 1), x0 = at(i), x1 = at(i + 1), x2 = at(i + 2)
        let c0 = x0, c1 = 0.5 * (x1 - xm1)
        let c2 = xm1 - 2.5 * x0 + 2 * x1 - 0.5 * x2
        let c3 = 0.5 * (x2 - xm1) + 1.5 * (x0 - x1)
        return ((c3 * f + c2) * f + c1) * f + c0
    }

    @inline(__always) func readInt(_ d: Int) -> Float {
        var j = w - max(1, min(d, capacity - 1))
        if j < 0 { j += capacity }
        return buf[j]
    }
}

// MARK: Two-pole resonators (modal synthesis)

/// Four two-pole resonators side by side (one SIMD lane each): the modal banks of the
/// modelled instruments (no per-resonator array access).
struct KitResonatorBank4 {
    var b1 = SIMD4<Float>(repeating: 0), b2 = SIMD4<Float>(repeating: 0)
    var y1 = SIMD4<Float>(repeating: 0), y2 = SIMD4<Float>(repeating: 0)

    /// Lane `k`: rings at `hz`, falls 60 dB in `decaySeconds` (0 Hz or past 0.45 sr = silent lane).
    mutating func set(_ k: Int, hz: Float, decaySeconds: Float, sampleRate: Float) {
        guard hz > 0, hz < sampleRate * 0.45 else { silence(k); return }
        let w = 2 * Float.pi * hz / sampleRate
        let r = expf(-1 / max(decaySeconds * sampleRate, 1) * 6.9)
        b1[k] = 2 * r * cosf(w)
        b2[k] = -r * r
    }
    mutating func silence(_ k: Int) { b1[k] = 0; b2[k] = 0; y1[k] = 0; y2[k] = 0 }
    mutating func reset() { y1 = .zero; y2 = .zero }
    /// An impulse in (the next sample rings with it).
    mutating func strike(_ x: SIMD4<Float>) { y1 += x }
    /// Still ringing above −120 dB.
    var ringing: Bool { ((y1 * y1 + y2 * y2).max()) > 1e-12 }

    /// One sample with input `x` (every lane).
    @inline(__always) mutating func processIn(_ x: SIMD4<Float>) -> SIMD4<Float> {
        let y = b1 * y1 + b2 * y2 + x
        y2 = y1; y1 = y
        return y
    }
}

// MARK: Noise

struct KitNoise {
    private var rng = AudioRandom()
    @inline(__always) mutating func white() -> Float { Float.random(in: -1...1, using: &rng) }
    @inline(__always) mutating func unit() -> Float { Float.random(in: 0...1, using: &rng) }
    /// Cheap white noise −1…1 for per-sample use in voices (a 32-bit LCG).
    private var lcg: UInt32 = 0x9E37_79B9
    @inline(__always) mutating func fast() -> Float {
        lcg = lcg &* 1_664_525 &+ 1_013_904_223
        return Float(Int32(bitPattern: lcg)) * (1 / 2_147_483_648)
    }
}

/// Four-lane helpers for block-rate voice code.
enum KitSIMD {
    /// sin and cos of four angles in 0…π (half-angle Taylor series, error below 1e-5).
    @inline(__always) static func sinCos4(_ w: SIMD4<Float>) -> (sin: SIMD4<Float>, cos: SIMD4<Float>) {
        let one = SIMD4<Float>(repeating: 1)
        let t: SIMD4<Float> = w * 0.5
        let t2: SIMD4<Float> = t * t
        var sp: SIMD4<Float> = one - t2 * (1 / 110)
        sp = one - t2 * (1 / 72) * sp
        sp = one - t2 * (1 / 42) * sp
        sp = one - t2 * (1 / 20) * sp
        sp = one - t2 * (1 / 6) * sp
        let st: SIMD4<Float> = t * sp
        var cp: SIMD4<Float> = one - t2 * (1 / 90)
        cp = one - t2 * (1 / 56) * cp
        cp = one - t2 * (1 / 30) * cp
        cp = one - t2 * (1 / 12) * cp
        let ct: SIMD4<Float> = one - t2 * 0.5 * cp
        let sinW: SIMD4<Float> = 2 * st * ct
        let cosW: SIMD4<Float> = ct * ct - st * st
        return (sinW, cosW)
    }
}

/// Fixed work memory for a voice (a voice struct holds one; freed with it).
final class KitVoiceMemory {
    let p4: UnsafeMutablePointer<SIMD4<Float>>
    let count4: Int
    init(simd4 n: Int) {
        count4 = n
        p4 = .allocate(capacity: max(n, 1))
        p4.initialize(repeating: .zero, count: max(n, 1))
    }
    deinit { p4.deallocate() }
}

// MARK: Voice allocation and MIDI

/// What a kit instrument's voices need from MIDI: note on / off with stealing, the sustain
/// pedal, pitch bend and mod wheel. The instrument owns its voice array; this only decides.
struct KitVoiceAllocator {
    struct Slot { var note = -1; var age = 0; var held = false; var sustained = false; var active = false }
    private(set) var slots: [Slot]
    private var clock = 0
    private(set) var sustainPedal = false
    private(set) var bend: Float = 0         // −1…1
    private(set) var modWheel: Float = 0     // 0…1
    private(set) var expression: Float = 1   // CC11
    /// Notes held down in order (mono / legato).
    private(set) var stack: [Int] = []

    init(voices: Int) {
        slots = [Slot](repeating: Slot(), count: voices)
        stack.reserveCapacity(128)
    }

    /// The voice to use for a new note: a free one, else the same note, else the oldest released, else the oldest.
    mutating func allocate(_ note: Int, voiceLimit: Int) -> Int {
        clock &+= 1
        let limit = max(1, min(voiceLimit, slots.count))
        if let same = (0..<limit).first(where: { slots[$0].active && slots[$0].note == note }) { return claim(same, note) }
        if let free = (0..<limit).first(where: { !slots[$0].active }) { return claim(free, note) }
        var best = 0, bestScore = Int.max
        for i in 0..<limit {
            let s = slots[i]
            let score = (s.held ? 1_000_000_000 : 0) + s.age
            if score < bestScore { bestScore = score; best = i }
        }
        return claim(best, note)
    }

    private mutating func claim(_ i: Int, _ note: Int) -> Int {
        slots[i] = Slot(note: note, age: clock, held: true, sustained: false, active: true)
        if !stack.contains(note) && stack.count < 128 { stack.append(note) }
        return i
    }

    /// The voices to release for a note off (none while the pedal holds them).
    mutating func release(_ note: Int, into out: inout [Int]) {
        out.removeAll(keepingCapacity: true)
        if let at = stack.firstIndex(of: note) { stack.remove(at: at) }
        for i in slots.indices where slots[i].active && slots[i].note == note && slots[i].held {
            slots[i].held = false
            if sustainPedal { slots[i].sustained = true } else { out.append(i) }
        }
    }

    /// The voice finished its release.
    mutating func free(_ i: Int) { slots[i].active = false; slots[i].note = -1 }

    /// CC 64. Returns voices to release when the pedal comes up.
    mutating func pedal(_ down: Bool, into out: inout [Int]) {
        out.removeAll(keepingCapacity: true)
        sustainPedal = down
        guard !down else { return }
        for i in slots.indices where slots[i].active && slots[i].sustained {
            slots[i].sustained = false
            out.append(i)
        }
    }

    mutating func setMod(_ m: Float) { modWheel = max(0, min(1, m)) }
    mutating func setExpression(_ e: Float) { expression = max(0, min(1, e)) }
    mutating func clear() {
        for i in slots.indices { slots[i] = Slot() }
        stack.removeAll(keepingCapacity: true)
        sustainPedal = false
    }
}

/// A MIDI message decoded.
enum KitMIDI {
    case noteOn(note: Int, velocity: Int)
    case noteOff(note: Int)
    case controller(cc: Int, value: Int)
    case bend(Float)
    case pressure(Float)
    case other

    static func decode(status: UInt8, _ d1: UInt8, _ d2: UInt8) -> KitMIDI {
        switch status & 0xF0 {
        case 0x90: return d2 == 0 ? .noteOff(note: Int(d1)) : .noteOn(note: Int(d1), velocity: Int(d2))
        case 0x80: return .noteOff(note: Int(d1))
        case 0xB0: return .controller(cc: Int(d1), value: Int(d2))
        case 0xE0: return .bend((Float(Int(d2) << 7 | Int(d1)) - 8192) / 8192)
        case 0xD0: return .pressure(Float(d1) / 127)
        default: return .other
        }
    }
}

// MARK: Simple compressor gain computer (shared by QUADPRESS, MANGLE, FINISHER)

struct KitCompressor {
    private var env: Float = 0
    private var att: Float = 0, rel: Float = 0
    private(set) var reductionDB: Float = 0

    mutating func set(attackMs: Double, releaseMs: Double, sampleRate: Double) {
        att = Float(exp(-1 / (max(attackMs, 0.05) * 0.001 * sampleRate)))
        rel = Float(exp(-1 / (max(releaseMs, 1) * 0.001 * sampleRate)))
    }
    mutating func reset() { env = 0; reductionDB = 0 }

    /// Gain (linear) for a detector level, downward compression above threshold (soft knee),
    /// upward expansion below `expandBelow` dB with `expandRatio` (0 = off).
    @inline(__always) mutating func gain(level: Float, thresholdDB: Float, ratio: Float, kneeDB: Float = 6,
                                         expandBelowDB: Float = -200, expandRatio: Float = 1) -> Float {
        let a = abs(level)
        env = a > env ? a + att * (env - a) : a + rel * (env - a)
        let db = 20 * log10f(max(env, 1e-6))
        var out = db
        let over = db - thresholdDB
        let r = max(ratio, 1)
        if over > kneeDB / 2 {
            out = thresholdDB + over / r
        } else if over > -kneeDB / 2 && kneeDB > 0 {
            let x = over + kneeDB / 2
            out = db + (1 / r - 1) * x * x / (2 * kneeDB)
        }
        if db < expandBelowDB && expandRatio > 1 {
            out -= (expandBelowDB - db) * (expandRatio - 1)
        }
        reductionDB = min(0, out - db)
        return powf(10, (out - db) / 20)
    }
}

// MARK: Linkwitz-Riley crossover (24 dB/oct, sums flat in magnitude)

struct KitCrossover {
    private var lp1 = DAWBiquad(), lp2 = DAWBiquad(), hp1 = DAWBiquad(), hp2 = DAWBiquad()
    mutating func set(hz: Double, sampleRate: Double) {
        let q = 1 / sqrt(2.0)
        lp1.set(.lowpass, frequency: hz, q: q, sampleRate: sampleRate); lp2.set(.lowpass, frequency: hz, q: q, sampleRate: sampleRate)
        hp1.set(.highpass, frequency: hz, q: q, sampleRate: sampleRate); hp2.set(.highpass, frequency: hz, q: q, sampleRate: sampleRate)
    }
    mutating func reset() { lp1.reset(); lp2.reset(); hp1.reset(); hp2.reset() }
    @inline(__always) mutating func split(_ x: Float) -> (low: Float, high: Float) {
        (lp2.process(lp1.process(x)), hp2.process(hp1.process(x)))
    }
}

/// An allpass with the same phase as a crossover at `hz` (keeps the bands of a 3+ way split aligned).
struct KitCrossoverAllpass {
    private var a = DAWBiquad()
    mutating func set(hz: Double, sampleRate: Double) {
        // LR4's phase = a 2nd-order allpass at the crossover with Q = 1/√2; applied once.
        a.set(.allpass, frequency: hz, q: 1 / sqrt(2.0), sampleRate: sampleRate)
    }
    mutating func reset() { a.reset() }
    @inline(__always) mutating func process(_ x: Float) -> Float { a.process(x) }
}

// MARK: Sound capture for faces (spectrum, scope)

/// The last `size` samples (mono sum) the audio thread wrote, for a face's spectrum. One writer
/// (audio thread), readers on the main thread take a copy; a torn read only shows as one odd
/// frame on screen, never in the sound.
final class KitScopeRing {
    static let size = 4096
    private let buf: UnsafeMutablePointer<Float>
    private var w = 0
    /// Samples written since the ring was made (audio thread writes, faces read: one word).
    /// A face that remembers it reads only what is new (`readNew`).
    private(set) var written = 0

    init() {
        buf = .allocate(capacity: KitScopeRing.size)
        buf.initialize(repeating: 0, count: KitScopeRing.size)
    }
    deinit { buf.deallocate() }

    @inline(__always) func write(_ l: UnsafePointer<Float>, _ r: UnsafePointer<Float>, frames: Int) {
        var j = w
        for i in 0..<frames {
            buf[j] = (l[i] + r[i]) * 0.5
            j += 1
            if j >= KitScopeRing.size { j = 0 }
        }
        w = j
        written &+= frames
    }

    /// Main thread: the samples written since `mark` (at most the ring's size, the newest
    /// when more came), oldest first; moves `mark` to now. A first call (`mark` < 0) returns
    /// nothing and only sets the mark.
    func readNew(since mark: inout Int) -> [Float] {
        let now = written
        defer { mark = now }
        guard mark >= 0 else { return [] }
        let n = min(max(now &- mark, 0), KitScopeRing.size)
        guard n > 0 else { return [] }
        // The newest n end at the write position (a block written in between only shifts
        // the window by that block: a face never waits for the audio thread).
        let end = w
        return (0..<n).map { i in
            var j = end - n + i
            while j < 0 { j += KitScopeRing.size }
            return buf[j % KitScopeRing.size]
        }
    }

    /// Main thread: the newest `count` samples, oldest first.
    func read(_ count: Int) -> [Float] {
        let n = min(count, KitScopeRing.size)
        let end = w
        return (0..<n).map { i in
            var j = end - n + i
            if j < 0 { j += KitScopeRing.size }
            return buf[j]
        }
    }

    /// Main thread: a log-frequency magnitude picture (dB) of the newest 2048 samples.
    func spectrum(bins: Int, sampleRate: Double, fft: KitFFT) -> [Float] {
        let x = read(fft.n)
        var win = x
        for i in 0..<win.count { win[i] *= Float(0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(win.count - 1))) }
        let mags = fft.magnitudes(win)
        return (0..<bins).map { b in
            let hz = KitCurve.logHz(b, of: bins)
            let k = min(mags.count - 1, max(1, Int(hz / sampleRate * Double(fft.n))))
            let v = mags[k] / Float(fft.n) * 4
            return 20 * log10f(max(v, 1e-6))
        }
    }
}

/// Post-slot samples shared by the render thread and the scope. Each stereo pair is
/// published as one atomic word, and the write cursor is released once per block.
final class StereoFieldRing: @unchecked Sendable {
    static let capacity = 8192
    private static let mask = capacity - 1
    #if canImport(Atomics)
    private let pairs = UnsafeMutablePointer<UnsafeAtomic<UInt64>.Storage>.allocate(capacity: capacity)
    private let cursor = ManagedAtomic<Int>(0)
    private let watchers = ManagedAtomic<Int>(0)
    #else
    // Standalone Linux check runners use the standard library's atomics.
    private let pairs = UnsafeMutablePointer<Atomic<UInt64>>.allocate(capacity: capacity)
    private let cursor = Atomic<Int>(0)
    private let watchers = Atomic<Int>(0)
    #endif

    var written: Int { cursor.load(ordering: .acquiring) }

    init() {
        for i in 0..<Self.capacity {
            #if canImport(Atomics)
            (pairs + i).initialize(to: .init(0))
            #else
            (pairs + i).initialize(to: Atomic(0))
            #endif
        }
    }

    deinit {
        pairs.deinitialize(count: Self.capacity)
        pairs.deallocate()
    }

    func startWatching() {
        #if canImport(Atomics)
        watchers.wrappingIncrement(ordering: .releasing)
        #else
        _ = watchers.wrappingAdd(1, ordering: .releasing)
        #endif
    }

    func stopWatching() {
        #if canImport(Atomics)
        watchers.wrappingDecrement(ordering: .releasing)
        #else
        _ = watchers.wrappingSubtract(1, ordering: .releasing)
        #endif
    }

    @inline(__always) func write(_ l: UnsafePointer<Float>, _ r: UnsafePointer<Float>, frames: Int) {
        guard watchers.load(ordering: .acquiring) > 0 else { return }
        let start = cursor.load(ordering: .relaxed)
        for i in 0..<frames {
            let index = (start &+ i) & Self.mask
            let pair = UInt64(l[i].bitPattern) << 32 | UInt64(r[i].bitPattern)
            #if canImport(Atomics)
            UnsafeAtomic<UInt64>(at: pairs + index).store(pair, ordering: .relaxed)
            #else
            (pairs + index).pointee.store(pair, ordering: .relaxed)
            #endif
        }
        cursor.store(start &+ frames, ordering: .releasing)
    }

    /// Copies the newest pairs in chronological order. A negative mark attaches at the
    /// current cursor so reopening a face never replays old audio.
    func copyNew(since mark: inout Int, into out: UnsafeMutablePointer<Float>, maxPairs: Int) -> Int {
        let now = written
        defer { mark = now }
        guard mark >= 0 else { return 0 }
        let count = min(max(now &- mark, 0), min(maxPairs, Self.capacity))
        guard count > 0 else { return 0 }
        for i in 0..<count {
            let index = (now &- count &+ i) & Self.mask
            #if canImport(Atomics)
            let pair = UnsafeAtomic<UInt64>(at: pairs + index).load(ordering: .relaxed)
            #else
            let pair = (pairs + index).pointee.load(ordering: .relaxed)
            #endif
            out[2 * i] = Float(bitPattern: UInt32(pair >> 32))
            out[2 * i + 1] = Float(bitPattern: UInt32(truncatingIfNeeded: pair))
        }
        return count
    }
}
