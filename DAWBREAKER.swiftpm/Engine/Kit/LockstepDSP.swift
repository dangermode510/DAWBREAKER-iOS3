// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
#if canImport(Atomics)
import Atomics
#else
import Synchronization
#endif

// MARK: - LOCKSTEP: phase and time alignment (stock Audio FX, UTILITY)
//
// Lines this track up with another one that hears the same sound (two microphones on a drum, a
// bass's DI and its amp, a close and a room microphone). Pick that track as the KEY (the face's
// menu), play a few seconds where both sound, press ANALYZE. LOCKSTEP finds the lag with the
// phase-weighted cross-correlation (a sharp peak, sure under other sounds, within ±10 ms), then,
// within 1 ms of it, the lag and the phase turn that make the two SUM best (the peak of the plain
// cross-correlation's envelope, to a fraction of a sample, and its phase there), and sets
//   DELAY    −10…+10 ms: this track later (+) or earlier (−) (it can go earlier because LOCKSTEP
//            always holds the sound back 10 ms plus the turner's half-length, 31 ms in all at
//            48 kHz, and reports that delay, so the song lines everything up around it);
//   INVERT   flips this track upside down (a turn past ±90° is read as INVERT and the rest);
//   ROTATE   −90…+90°: turns the phase of every frequency by the same angle (the sound and its 90°
//            twin, a 2047-tap Kaiser-windowed filter good from about 50 Hz up, mixed by cos and
//            sin), for what a plain delay can't match (a bass's DI against its amp).
// All three stay editable after ANALYZE (one undo step); ANALYZE never runs by itself. The face
// shows the correlation found (and where its peak is) and, live, how well the two sum now.
// Fractional delays are read with 4-point Lagrange interpolation. Nothing allocates in `process`.
// Meters: 0 the correlation of this track's output with the key now (−1…+1, ~300 ms), 1 the key
// is sounding (0/1), 2 latency in samples, 3 the sample rate (ANALYZE reads it).

enum Lockstep {
    static let typeID = "danger.lockstep"
    static let maxMs = 10.0
    static let params: [KitParam] = [
        .knob("ls.delay", "DELAY", -maxMs, maxMs, 0, .milliseconds),
        .toggle("ls.invert", "INVERT"),
        .knob("ls.rotate", "ROTATE", -90, 90, 0),
    ]
    static let ix = KitIndex(params)
    static let delay = ix["ls.delay"], invert = ix["ls.invert"], rotate = ix["ls.rotate"]
    enum Meter { static let correlation = 0, keyLive = 1, latency = 2, rate = 3 }

    /// The 90° twin's half-length in samples (odd; only odd taps are not zero): 1023 at 44.1 and
    /// 48 kHz, doubled at 88.2 / 96 kHz and again above, so it turns the phase down to the same
    /// low notes at every rate (within 1° from about 50 Hz to 20 kHz).
    static func hilbertHalf(_ rate: Double) -> Int { 1024 * (rate <= 50_000 ? 1 : rate <= 100_000 ? 2 : 4) - 1 }
    /// The 90° twin's taps for odd m = 1, 3 … half (2 / πm, Kaiser-windowed, β = 6), index (m − 1) / 2.
    static func hilbert(half: Int) -> [Float] {
        func i0(_ x: Double) -> Double {
            var sum = 1.0, term = 1.0, k = 1.0
            while term > 1e-12 * sum { term *= (x / (2 * k)) * (x / (2 * k)); sum += term; k += 1 }
            return sum
        }
        let beta = 6.0, norm = i0(beta)
        return stride(from: 1, through: half, by: 2).map { m -> Float in
            let x = Double(m) / Double(half + 1)
            return Float(2 / (Double.pi * Double(m)) * i0(beta * (1 - x * x).squareRoot()) / norm)
        }
    }
    static func maxDelaySamples(_ rate: Double) -> Int { Int((maxMs * 0.001 * rate).rounded(.up)) }
    static func latency(_ rate: Double) -> Int { maxDelaySamples(rate) + hilbertHalf(rate) }

    /// What ANALYZE found.
    struct Found: Equatable {
        var delayMs: Double
        var invert: Bool
        var rotateDegrees: Double
        /// The phase-weighted correlation across lags (−10…+10 ms, 201 points), peak at 1.
        var curve: [Float]
        /// How alike the two are once lined up (0…1).
        var match: Double
    }

    /// Lines `track` up with `key` (the same length, the same moments). Main thread.
    static func analyse(track: [Float], key: [Float], rate: Double) -> Found? {
        let n = min(track.count, key.count)
        guard n >= 2048 else { return nil }
        let maxLag = maxDelaySamples(rate)
        var size = 1
        while size < 2 * n { size <<= 1 }
        let fft = KitFFT(size: size)
        var xr = [Float](repeating: 0, count: size), xi = xr, kr = xr, ki = xr
        // Hann over the stretch, so its ends don't count.
        for i in 0..<n {
            let w = Float(0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(n - 1)))
            xr[i] = track[i] * w; kr[i] = key[i] * w
        }
        xr.withUnsafeMutableBufferPointer { r in xi.withUnsafeMutableBufferPointer { i in fft.transform(r.baseAddress!, i.baseAddress!, inverse: false) } }
        kr.withUnsafeMutableBufferPointer { r in ki.withUnsafeMutableBufferPointer { i in fft.transform(r.baseAddress!, i.baseAddress!, inverse: false) } }
        // Cross spectrum X·conj(K), positive frequencies only, so both correlations come out
        // analytic: their envelope peaks at the lag whatever phase turn lies between the two.
        //   weighted: every frequency counts the same (a sharp peak: finds the lag under noise);
        //   plain:    as loud as the sound is (the lag and turn that make the two SUM best).
        var wr = [Float](repeating: 0, count: size), wi = wr, pr = wr, pim = wr
        var exx = 0.0, ekk = 0.0
        for f in 1..<(size / 2) {
            let a = xr[f] * kr[f] + xi[f] * ki[f], b = xi[f] * kr[f] - xr[f] * ki[f]
            let m = (a * a + b * b).squareRoot()
            if m > 1e-12 { wr[f] = 2 * a / m; wi[f] = 2 * b / m }
            pr[f] = 2 * a; pim[f] = 2 * b
            exx += 2 * Double(xr[f] * xr[f] + xi[f] * xi[f]); ekk += 2 * Double(kr[f] * kr[f] + ki[f] * ki[f])
        }
        wr.withUnsafeMutableBufferPointer { r in wi.withUnsafeMutableBufferPointer { i in fft.transform(r.baseAddress!, i.baseAddress!, inverse: true) } }
        pr.withUnsafeMutableBufferPointer { r in pim.withUnsafeMutableBufferPointer { i in fft.transform(r.baseAddress!, i.baseAddress!, inverse: true) } }
        // c(τ) peaks where track[i] ≈ key[i − τ] (negative lags wrap to the end).
        func env(_ tau: Int) -> Float { let j = (tau + size) % size; return (wr[j] * wr[j] + wi[j] * wi[j]).squareRoot() }
        func plain(_ tau: Int) -> Float { let j = (tau + size) % size; return (pr[j] * pr[j] + pim[j] * pim[j]).squareRoot() }
        var found = 0, top: Float = 0
        for tau in -maxLag...maxLag where env(tau) > top { top = env(tau); found = tau }
        guard top > 0 else { return nil }
        // Refined where the two sum best, within 1 ms of that peak.
        let near = Int((0.001 * rate).rounded())
        var lag = found, best: Float = 0
        for tau in max(-maxLag, found - near)...min(maxLag, found + near) where plain(tau) > best { best = plain(tau); lag = tau }
        guard best > 0 else { return nil }
        // A fraction of a sample from the peak's neighbours (a parabola).
        let y0 = plain(lag - 1), y2 = plain(lag + 1)
        let bend = y0 - 2 * best + y2
        let frac = bend < -1e-9 ? Double(max(-0.5, min(0.5, 0.5 * (y0 - y2) / bend))) : 0
        let lagExact = Double(lag) + frac
        // The turn: c's phase there (read between samples). ROTATE θ multiplies every positive
        // frequency by e^(−jθ), so the sum Re(e^(−jθ)·c) is largest at θ = arg c.
        func at(_ v: [Float]) -> Double {
            let o = Double(lag) + frac, i0 = Int(o.rounded(.down)), f = o - Double(i0)
            let x: (Int) -> Double = { Double(v[($0 + size) % size]) }
            let c0 = -f * (f - 1) * (f - 2) / 6, c1 = (f + 1) * (f - 1) * (f - 2) / 2
            let c2 = -(f + 1) * f * (f - 2) / 2, c3 = (f + 1) * f * (f - 1) / 6
            return c0 * x(i0 - 1) + c1 * x(i0) + c2 * x(i0 + 1) + c3 * x(i0 + 2)
        }
        let cRe = at(pr), cIm = at(pim)
        var theta = atan2(cIm, cRe) * 180 / Double.pi
        let flip = abs(theta) > 90
        if flip { theta = theta > 0 ? theta - 180 : theta + 180 }
        // Inverse FFT divides by `size`; Parseval puts the energies on the same footing.
        let match = exx > 0 && ekk > 0 ? min(1, (cRe * cRe + cIm * cIm).squareRoot() * Double(size) / (exx * ekk).squareRoot()) : 0
        // The curve for the face: 201 points across ±10 ms of DELAY (the correction, so its peak
        // sits where DELAY lands).
        var curve = [Float](repeating: 0, count: 201)
        for p in 0..<201 {
            let tau = Int((Double(p - 100) / 100 * Double(maxLag)).rounded())
            curve[p] = env(-tau) / top
        }
        // To line up, this track moves by −lag (it was `lag` samples late).
        let ms = max(-maxMs, min(maxMs, -lagExact / rate * 1000))
        return Found(delayMs: ms, invert: flip, rotateDegrees: theta, curve: curve, match: match)
    }
}

/// What the audio thread keeps of this track and the key for ANALYZE: the last 1.4 s at 48 kHz of
/// each (mono), written in step. Made on the main thread, handed to the processor.
/// One producer / one reader. Each packed pair and the publication cursor are atomic; a
/// late reader detects overwrite and drops the snapshot rather than displaying mixed epochs.
final class LockstepCapture: @unchecked Sendable {
    static let size = 65_536
    /// Aim for one second, but never wait for more samples than the bounded capture can deliver.
    static func minimumAnalysisSamples(at rate: Double) -> Int {
        guard rate.isFinite, rate > 0 else { return 2_048 }
        return max(2_048, Int(min(rate, Double(size - 1024))))
    }
    #if canImport(Atomics)
    private let pairs = UnsafeMutablePointer<UnsafeAtomic<UInt64>.Storage>.allocate(capacity: LockstepCapture.size)
    private let cursor = ManagedAtomic<Int>(0)
    private let active = ManagedAtomic<Bool>(true)
    #else
    private let pairs = UnsafeMutablePointer<Atomic<UInt64>>.allocate(capacity: LockstepCapture.size)
    private let cursor = Atomic<Int>(0)
    private let active = Atomic<Bool>(true)
    #endif
    init() {
        for i in 0..<Self.size {
            #if canImport(Atomics)
            (pairs+i).initialize(to: .init(0))
            #else
            (pairs+i).initialize(to: Atomic(0))
            #endif
        }
    }
    deinit { pairs.deinitialize(count: Self.size); pairs.deallocate() }
    func stop() { active.store(false, ordering: .releasing) }
    @inline(__always) func write(_ t: Float, _ k: Float) {
        guard active.load(ordering: .relaxed) else { return }
        let end=cursor.load(ordering: .relaxed)
        let at=end & (Self.size-1), pair=UInt64(t.bitPattern)<<32 | UInt64(k.bitPattern)
        #if canImport(Atomics)
        UnsafeAtomic<UInt64>(at: pairs+at).store(pair,ordering: .relaxed)
        #else
        (pairs+at).pointee.store(pair,ordering: .relaxed)
        #endif
        cursor.store(end &+ 1,ordering: .releasing)
    }
    func read(_ count: Int) -> (track: [Float], key: [Float]) {
        let end=cursor.load(ordering: .acquiring)
        let c=max(0,min(count,Self.size-1024,end))
        var t=[Float](repeating:0,count:c), k=t
        for i in 0..<c {
            let at=(end-c+i) & (Self.size-1)
            #if canImport(Atomics)
            let pair=UnsafeAtomic<UInt64>(at:pairs+at).load(ordering:.relaxed)
            #else
            let pair=(pairs+at).pointee.load(ordering:.relaxed)
            #endif
            t[i]=Float(bitPattern:UInt32(truncatingIfNeeded:pair>>32))
            k[i]=Float(bitPattern:UInt32(truncatingIfNeeded:pair))
        }
        guard cursor.load(ordering: .acquiring)-end < Self.size-c else { return ([],[]) }
        return (t,k)
    }
}

final class LockstepDSP: KitEffectDSP, KitSidechainDSP {
    private var rate = 48_000.0
    private var maxD = 480, ringSize = 2048, ringMask = 2047
    private var ringL: UnsafeMutablePointer<Float> = .allocate(capacity: 1), ringR: UnsafeMutablePointer<Float> = .allocate(capacity: 1)
    /// The key (mono), held back by the latency, for the live correlation.
    private var ringK: UnsafeMutablePointer<Float> = .allocate(capacity: 1)
    private var w = 0
    /// After the delay, the turner's input, split by parity (sample s goes to run s & 1, slot
    /// (s >> 1) mod q), each slot written twice (slot and slot + q) so the samples the 90° twin
    /// needs around any centre are one run: per side, runs [L even, L odd, R even, R odd] × 2q.
    private var runs: UnsafeMutablePointer<Float> = .allocate(capacity: 1)
    private var kernel: UnsafeMutablePointer<Float> = .allocate(capacity: 1)
    private var half = 1023, taps = 512, q = 1024
    private var s = 0
    private var key: (UnsafePointer<Float>?, UnsafePointer<Float>?, Int) = (nil, nil, 0)
    private var capture: LockstepCapture?
    private var delayNow = 0.0, delayCoef = 0.0
    private var cosRamp = GainRamp(), sinRamp = GainRamp(), signRamp = GainRamp()
    private var cxy = 0.0, cxx = 0.0, cyy = 0.0
    private var keyLive: Float = 0
    private var prepared = false

    var latencySamples: Int { Lockstep.latency(rate) }

    init() {}
    deinit { if prepared { free() } }
    private func free() { ringL.deallocate(); ringR.deallocate(); ringK.deallocate(); runs.deallocate(); kernel.deallocate() }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        if prepared { free() }
        rate = sampleRate
        maxD = Lockstep.maxDelaySamples(sampleRate)
        half = Lockstep.hilbertHalf(sampleRate)
        let h = Lockstep.hilbert(half: half)
        taps = h.count
        q = 1
        while q < 2 * taps + 2 { q <<= 1 }
        runs = .allocate(capacity: 8 * q); runs.initialize(repeating: 0, count: 8 * q)
        kernel = .allocate(capacity: 2 * taps)
        for j in 0..<taps { kernel[taps - 1 - j] = h[j]; kernel[taps + j] = -h[j] }
        ringSize = 1
        while ringSize < max(2 * maxD + 8, Lockstep.latency(sampleRate) + 8) { ringSize <<= 1 }
        ringMask = ringSize - 1
        ringL = .allocate(capacity: ringSize); ringL.initialize(repeating: 0, count: ringSize)
        ringR = .allocate(capacity: ringSize); ringR.initialize(repeating: 0, count: ringSize)
        ringK = .allocate(capacity: ringSize); ringK.initialize(repeating: 0, count: ringSize)
        delayCoef = 1 - exp(-1 / (0.02 * sampleRate))
        prepared = true
        reset()
    }

    func reset() {
        guard prepared else { return }
        ringL.update(repeating: 0, count: ringSize); ringR.update(repeating: 0, count: ringSize); ringK.update(repeating: 0, count: ringSize)
        runs.update(repeating: 0, count: 8 * q)
        w = 0; s = 0
        delayNow = -1
        cosRamp = GainRamp(); sinRamp = GainRamp(); signRamp = GainRamp()
        cxy = 0; cxx = 0; cyy = 0; keyLive = 0
    }

    func setSidechain(left: UnsafePointer<Float>?, right: UnsafePointer<Float>?, frames: Int) { key = (left, right, frames) }
    func take(_ object: AnyObject) { if let c = object as? LockstepCapture { capture = c } }

    func meter(_ out: UnsafeMutablePointer<Float>) {
        let d = (cxx * cyy).squareRoot()
        out[Lockstep.Meter.correlation] = d > 1e-12 ? Float(max(-1, min(1, cxy / d))) : 0
        out[Lockstep.Meter.keyLive] = keyLive
        out[Lockstep.Meter.latency] = Float(latencySamples)
        out[Lockstep.Meter.rate] = Float(rate)
    }

    /// 4-point Lagrange read `d` samples back (1 ≤ d ≤ ring − 3) from a ring; `w` is the next write.
    @inline(__always) private func read(_ ring: UnsafeMutablePointer<Float>, _ d: Double) -> Float {
        let i = Int(d), f = Float(d - Double(i))
        let p = w - 1 - i                     // the sample `i` back from the newest
        // Points 1 newer, i, 1 older, 2 older; f moves towards older.
        let x0 = ring[(p + 1) & ringMask], x1 = ring[p & ringMask], x2 = ring[(p - 1) & ringMask], x3 = ring[(p - 2) & ringMask]
        let c0 = -f * (f - 1) * (f - 2) / 6, c1 = (f + 1) * (f - 1) * (f - 2) / 2
        let c2 = -(f + 1) * f * (f - 2) / 2, c3 = (f + 1) * f * (f - 1) / 6
        return c0 * x0 + c1 * x1 + c2 * x2 + c3 * x3
    }

    func process(_ block: StereoBlock, _ v: KitValues) {
        guard prepared else { return }
        let n = block.frames
        let keyL = key.2 >= n ? key.0 : nil, keyR = key.2 >= n ? key.1 : nil
        // DELAY: maxD back is "no change"; + later, − earlier. Glides over ~20 ms.
        let target = min(max(Double(maxD) + v[Lockstep.delay] * 0.001 * rate, 1), Double(2 * maxD + 1))
        if delayNow < 0 { delayNow = target }
        let theta = v[Lockstep.rotate] * Double.pi / 180
        cosRamp.set(Float(cos(theta))); cosRamp.begin(frames: n)
        sinRamp.set(Float(sin(theta))); sinRamp.begin(frames: n)
        signRamp.set(v.on(Lockstep.invert) ? -1 : 1); signRamp.begin(frames: n)
        let turning = abs(v[Lockstep.rotate]) > 0.01 || sinRamp.value != 0
        let lat = latencySamples, qm = q - 1, twoQ = 2 * q
        var keyPeak: Float = 0
        let k = 1 - exp(-1 / (0.3 * rate))
        do {
            for i in 0..<n {
                let inL = block.left[i], inR = block.right[i]
                let kl = keyL?[i] ?? 0, kr = keyR?[i] ?? 0
                capture?.write(0.5 * (inL + inR), 0.5 * (kl + kr))
                keyPeak = max(keyPeak, abs(kl), abs(kr))
                ringL[w & ringMask] = inL; ringR[w & ringMask] = inR; ringK[w & ringMask] = kl + kr
                w &+= 1
                delayNow += delayCoef * (target - delayNow)
                let dl = read(ringL, delayNow), dr = read(ringR, delayNow)
                // The turner: the delayed sound, held back `half` more, and its 90° twin.
                let slot = (s >> 1) & qm, run = s & 1
                let el = runs + run * twoQ, er = runs + (2 + run) * twoQ
                el[slot] = dl; el[slot + q] = dl; er[slot] = dr; er[slot + q] = dr
                let centre = s - half
                let cl = runs + (centre & 1) * twoQ, cr = runs + (2 + (centre & 1)) * twoQ
                let cs = (centre >> 1) & qm
                var yl = cl[cs], yr = cr[cs]
                let c = cosRamp.next(), sn = sinRamp.next(), g = signRamp.next()
                if turning {
                    // x[centre ∓ 1], x[centre ∓ 3] … are the other parity's slots around (centre − 1) / 2.
                    let other = 1 - (centre & 1), start = (((centre - 1) >> 1) - taps + 1) & qm
                    let hl = VectorOps.dot(kernel, runs + other * twoQ + start, count: 2 * taps)
                    let hr = VectorOps.dot(kernel, runs + (2 + other) * twoQ + start, count: 2 * taps)
                    yl = c * yl + sn * hl; yr = c * yr + sn * hr
                }
                s &+= 1
                yl *= g; yr *= g
                block.left[i] = yl; block.right[i] = yr
                if keyL != nil {
                    // The key held back by the same latency, so the two are compared in step.
                    let y = Double(yl + yr), x = Double(ringK[(w - 1 - lat) & ringMask])
                    cxy += k * (y * x - cxy); cxx += k * (x * x - cxx); cyy += k * (y * y - cyy)
                }
            }
        }
        keyLive = keyPeak > 1e-4 ? 1 : 0
    }
}
