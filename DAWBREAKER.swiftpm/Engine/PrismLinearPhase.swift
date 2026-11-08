// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
#if canImport(Accelerate)
import Accelerate
#endif

// MARK: - PRISM EQ: LINEAR PHASE
//
// In LINEAR PHASE the bands still draw and measure exactly as in ZERO LATENCY, but the audio
// goes through one symmetric FIR filter built from their combined magnitude, so every frequency
// is delayed by the same amount (no phase shift, no smearing of transients around a boost or cut).
//
// How the FIR is made (`PrismLinearDesigner`, off the audio thread):
//   1. Every band's magnitude (the same SVF sections the face draws) is sampled at N/2 + 1 bins.
//   2. Placements are combined as 2 × 2 matrices per bin (LL, LR, RL, RR), in band order: a
//      Stereo band scales both sides, Left / Right one row, Mid / Side act on (L ± R) / 2. With
//      no Mid / Side bands the off-diagonal terms stay zero and are never convolved.
//   3. Each term becomes a zero-phase impulse (inverse FFT), moved to the middle of N taps and
//      Hann-windowed: delay N / 2, exactly symmetric.
//   4. The taps are cut into 256-sample partitions and stored as spectra.
//
// How it plays (`PrismLinearEngine.process`, audio thread): uniformly partitioned overlap-save
// convolution, 256-sample hops. Left and right ride one complex FFT (L real, R imaginary) and
// are split apart again; the output is put back together the same way, so a hop is one forward
// FFT, the frequency-domain multiply-adds and one inverse FFT. A new filter (a knob moved, a
// dynamic band moved, automation) is crossfaded in over one hop, so changes never click.
//
// Latency = 256 (the hop) + N / 2. N (taps) is the RESOLUTION: LOW 2048, MEDIUM 4096, HIGH 8192,
// MAX 16384 at 44.1 / 48 kHz, doubled at 88.2 / 96 kHz and doubled again above, so the low-end
// accuracy is the same at every rate. Longer = sharper low bands, more latency.
//
// Threads: the audio thread posts what it is running (bands with automation laid over them, the
// gain scale and every dynamic band's live movement) with `tryLock`. A design timer (every 10 ms)
// designs into a free filter slot and marks it ready; the audio thread adopts it at its next
// block. Three slots: the one playing, the one fading out, the one being written. Offline renders
// (`RenderContext.offline`) design inline instead, so a bounce hears every change on time.

enum PrismLinear {
    /// Samples per hop (the FFT is twice this).
    static let partition = 256
    static let resolutions = ["LOW", "MEDIUM", "HIGH", "MAX"]
    private static let baseTaps = [2048, 4096, 8192, 16_384]

    /// 1 at 44.1 / 48 kHz, 2 at 88.2 / 96 kHz, 4 above: the same time span (low-end accuracy) at every rate.
    static func rateMultiplier(_ sampleRate: Double) -> Int { sampleRate <= 50_000 ? 1 : sampleRate <= 100_000 ? 2 : 4 }

    static func taps(resolution: Int, sampleRate: Double) -> Int {
        baseTaps[min(max(resolution, 0), baseTaps.count - 1)] * rateMultiplier(sampleRate)
    }

    /// Samples between the input and the output in LINEAR PHASE.
    static func latency(resolution: Int, sampleRate: Double) -> Int {
        partition + taps(resolution: resolution, sampleRate: sampleRate) / 2
    }

    static func latencyText(resolution: Int, sampleRate: Double) -> String {
        let n = latency(resolution: resolution, sampleRate: sampleRate)
        return String(format: "%d SAMPLES · %.0f MS", n, Double(n) / max(sampleRate, 1) * 1000)
    }
}

// MARK: - Complex FFT on raw pointers

/// Complex FFT in place on split real / imaginary arrays, unscaled both ways (forward e^-i,
/// inverse e^+i). Accelerate on the iPad, a radix-2 Swift FFT elsewhere (Linux checks). Nothing
/// is allocated after `init`.
final class PrismFFT {
    let size: Int
    #if canImport(Accelerate)
    private let log2n: vDSP_Length
    private let setup: FFTSetup
    init(size: Int) {
        self.size = size
        log2n = vDSP_Length(log2(Double(size)).rounded())
        setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))!
    }
    deinit { vDSP_destroy_fftsetup(setup) }
    @inline(__always) func forward(_ re: UnsafeMutablePointer<Float>, _ im: UnsafeMutablePointer<Float>) {
        var split = DSPSplitComplex(realp: re, imagp: im)
        vDSP_fft_zip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
    }
    @inline(__always) func inverse(_ re: UnsafeMutablePointer<Float>, _ im: UnsafeMutablePointer<Float>) {
        var split = DSPSplitComplex(realp: re, imagp: im)
        vDSP_fft_zip(setup, &split, 1, log2n, FFTDirection(FFT_INVERSE))
    }
    #else
    private let cosT: UnsafeMutablePointer<Float>
    private let sinT: UnsafeMutablePointer<Float>
    private let rev: UnsafeMutablePointer<Int>
    init(size: Int) {
        self.size = size
        cosT = .allocate(capacity: max(size / 2, 1)); sinT = .allocate(capacity: max(size / 2, 1))
        for k in 0..<(size / 2) {
            cosT[k] = Float(cos(2 * Double.pi * Double(k) / Double(size)))
            sinT[k] = Float(sin(2 * Double.pi * Double(k) / Double(size)))
        }
        rev = .allocate(capacity: size)
        let bits = Int(log2(Double(size)).rounded())
        for i in 0..<size {
            var r = 0, x = i
            for _ in 0..<bits { r = (r << 1) | (x & 1); x >>= 1 }
            rev[i] = r
        }
    }
    deinit { cosT.deallocate(); sinT.deallocate(); rev.deallocate() }
    @inline(__always) func forward(_ re: UnsafeMutablePointer<Float>, _ im: UnsafeMutablePointer<Float>) { run(re, im, -1) }
    @inline(__always) func inverse(_ re: UnsafeMutablePointer<Float>, _ im: UnsafeMutablePointer<Float>) { run(re, im, 1) }
    private func run(_ r: UnsafeMutablePointer<Float>, _ m: UnsafeMutablePointer<Float>, _ sign: Float) {
        let n = size
        for i in 0..<n {
            let j = rev[i]
            if j > i { let a = r[i]; r[i] = r[j]; r[j] = a; let b = m[i]; m[i] = m[j]; m[j] = b }
        }
        var len = 2
        while len <= n {
            let half = len / 2, step = n / len
            var start = 0
            while start < n {
                for k in 0..<half {
                    let wr = cosT[k * step], wi = sign * sinT[k * step]
                    let a = start + k, b = a + half
                    let xr = r[b] * wr - m[b] * wi, xi = r[b] * wi + m[b] * wr
                    r[b] = r[a] - xr; m[b] = m[a] - xi
                    r[a] += xr; m[a] += xi
                }
                start += len
            }
            len <<= 1
        }
    }
    #endif
}

// MARK: - The filter designer (never the realtime audio thread)

/// What the audio thread is running, as the designer needs it.
struct PrismLinearRequest {
    var scale: Double = 100
    var resolution = 1
}

final class PrismLinearDesigner {
    let sampleRate: Double
    private let P = PrismLinear.partition
    private let fftHop: PrismFFT
    private var fftN: PrismFFT?
    private var n = 0
    // Scratch, sized for the largest N used so far (allocated here, off the audio thread).
    private var tanTable: [Double] = []
    private var window: [Float] = []
    private var mat: [[Double]] = [[], [], [], []]
    private var re: [Float] = [], im: [Float] = []
    private var segRe: [Float], segIm: [Float]
    private var sections = [PrismSection](repeating: .identity, count: PrismEQMath.maxSections)

    init(sampleRate: Double) {
        self.sampleRate = sampleRate
        fftHop = PrismFFT(size: 2 * PrismLinear.partition)
        segRe = [Float](repeating: 0, count: 2 * PrismLinear.partition)
        segIm = segRe
    }

    private func configure(taps: Int) {
        guard taps != n else { return }
        n = taps
        fftN = PrismFFT(size: taps)
        let half = taps / 2
        tanTable = (0...half).map { k in tan(Double.pi * min(Double(k) / Double(taps), 0.4999)) }
        window = (0..<taps).map { 0.5 - 0.5 * Float(cos(2 * Double.pi * Double($0) / Double(taps))) }
        mat = (0..<4).map { _ in [Double](repeating: 0, count: half + 1) }
        re = [Float](repeating: 0, count: taps)
        im = re
    }

    /// The matrix terms (LL, LR, RL, RR) of the bands' combined magnitude at every bin, and
    /// which terms are not zero. Exposed for the self-test.
    func magnitudes(bands: UnsafePointer<PrismBand>, dynamic: UnsafePointer<Float>, request: PrismLinearRequest) -> (terms: [[Double]], uses: [Bool]) {
        let taps = PrismLinear.taps(resolution: request.resolution, sampleRate: sampleRate)
        configure(taps: taps)
        let half = taps / 2
        for k in 0...half { mat[0][k] = 1; mat[1][k] = 0; mat[2][k] = 0; mat[3][k] = 1 }
        var cross = false
        sections.withUnsafeMutableBufferPointer { secBuf in
            let secs = secBuf.baseAddress!
            for b in 0..<PrismPatch.bandCount {
                let band = bands[b]
                guard band.used else { continue }
                var gain = 0.0
                if band.shape.hasGain {
                    gain = PrismEQMath.staticGain(band, scale: request.scale)
                    if band.dynamic && band.enabled { gain += Double(dynamic[b]) }
                    if gain == 0 { continue }
                } else if !band.enabled {
                    continue
                }
                let count = PrismEQMath.design(shape: band.shape, frequency: band.frequency, gainDB: gain, q: band.q, slope: band.slope,
                                               sampleRate: sampleRate, into: secs)
                if band.placement == .mid || band.placement == .side { cross = true }
                for k in 0...half {
                    let t = tanTable[k]
                    var p = 1.0
                    for s in 0..<count { p *= secs[s].magnitudeSquared(tanW: t) }
                    let h = p.squareRoot()
                    switch band.placement {
                    case .stereo:
                        mat[0][k] *= h; mat[1][k] *= h; mat[2][k] *= h; mat[3][k] *= h
                    case .left:
                        mat[0][k] *= h; mat[1][k] *= h
                    case .right:
                        mat[2][k] *= h; mat[3][k] *= h
                    case .mid, .side:
                        // (L ± R) / 2 scaled by h, the other half untouched, as a matrix on the left.
                        let pp = band.placement == .mid ? (h + 1) / 2 : (1 + h) / 2
                        let qq = band.placement == .mid ? (h - 1) / 2 : (1 - h) / 2
                        let a = mat[0][k], bb = mat[1][k], c = mat[2][k], d = mat[3][k]
                        mat[0][k] = pp * a + qq * c; mat[1][k] = pp * bb + qq * d
                        mat[2][k] = qq * a + pp * c; mat[3][k] = qq * bb + pp * d
                    }
                }
            }
        }
        var uses = [true, false, false, true]
        if cross {
            for e in [1, 2] { uses[e] = mat[e].contains { abs($0) > 1e-7 } }
        }
        return (mat, uses)
    }

    /// Designs the filter into `slot` of `store`. Returns the term flags and the partition count.
    func design(bands: UnsafePointer<PrismBand>, dynamic: UnsafePointer<Float>, request: PrismLinearRequest,
                into store: PrismLinearEngine.FilterSlot) {
        let (terms, uses) = magnitudes(bands: bands, dynamic: dynamic, request: request)
        let taps = n, half = taps / 2
        let F = 2 * P, B = P + 1
        let K = taps / P
        let scale = 1 / Float(F)
        guard let fftN else { return }
        for e in 0..<4 where uses[e] {
            // Zero-phase impulse: a real, even spectrum → real, even taps.
            let m = terms[e]
            re.withUnsafeMutableBufferPointer { r in
                im.withUnsafeMutableBufferPointer { i in
                    let rp = r.baseAddress!, ip = i.baseAddress!
                    for k in 0...half { rp[k] = Float(m[k]); ip[k] = 0 }
                    for k in 1..<half { rp[taps - k] = Float(m[k]); ip[taps - k] = 0 }
                    fftN.inverse(rp, ip)
                }
            }
            // Centre it (delay N / 2), window it and cut it into partitions.
            let inv = 1 / Float(taps)
            for p in 0..<K {
                for j in 0..<P {
                    let tap = p * P + j
                    let src = (tap + half) % taps          // tap N/2 holds the impulse's centre
                    segRe[j] = re[src] * inv * window[tap]
                    segIm[j] = 0
                }
                for j in P..<F { segRe[j] = 0; segIm[j] = 0 }
                segRe.withUnsafeMutableBufferPointer { r in segIm.withUnsafeMutableBufferPointer { i in fftHop.forward(r.baseAddress!, i.baseAddress!) } }
                let base = (e * store.maxPartitions + p) * B
                for k in 0..<B {
                    store.re[base + k] = segRe[k] * scale
                    store.im[base + k] = segIm[k] * scale
                }
            }
        }
        store.uses = uses
        store.partitions = K
        store.resolution = request.resolution
    }
}

// MARK: - The convolver and its slots

final class PrismLinearEngine {
    /// One designed filter: 4 terms × partitions × (hop + 1) bins.
    final class FilterSlot {
        let maxPartitions: Int
        let re: UnsafeMutablePointer<Float>
        let im: UnsafeMutablePointer<Float>
        var uses = [true, false, false, true]
        var partitions = 0
        var resolution = -1
        init(maxPartitions: Int) {
            self.maxPartitions = maxPartitions
            let count = 4 * maxPartitions * (PrismLinear.partition + 1)
            re = .allocate(capacity: count); re.initialize(repeating: 0, count: count)
            im = .allocate(capacity: count); im.initialize(repeating: 0, count: count)
        }
        deinit { re.deallocate(); im.deallocate() }
    }

    private enum SlotState: Int { case free, writing, ready, active, fading }

    let sampleRate: Double
    let maxPartitions: Int
    private let P = PrismLinear.partition
    private let slots: [FilterSlot]
    private let lock = RealtimeLock()
    private var state: [SlotState] = [.free, .free, .free]   // under `lock`

    // Request (audio thread → designer), under `lock`.
    private let reqBands: UnsafeMutablePointer<PrismBand>
    private let reqDynamic: UnsafeMutablePointer<Float>
    private var request = PrismLinearRequest()
    private var requestVersion: UInt64 = 0
    private var designedVersion: UInt64 = 0

    // Designer side.
    private let designer: PrismLinearDesigner
    private let designLock = NSLock()
    private let designBands: UnsafeMutablePointer<PrismBand>
    private let designDynamic: UnsafeMutablePointer<Float>
    private var timer: DispatchSourceTimer?
    private static let designQueue = DispatchQueue(label: "DAWBREAKER.prism-linear", qos: .userInitiated)

    // Audio thread only.
    private let fft: PrismFFT
    private let prevL: UnsafeMutablePointer<Float>, prevR: UnsafeMutablePointer<Float>
    private let inL: UnsafeMutablePointer<Float>, inR: UnsafeMutablePointer<Float>
    private let outL: UnsafeMutablePointer<Float>, outR: UnsafeMutablePointer<Float>
    private let zRe: UnsafeMutablePointer<Float>, zIm: UnsafeMutablePointer<Float>
    private let wRe: UnsafeMutablePointer<Float>, wIm: UnsafeMutablePointer<Float>
    private let yRe: UnsafeMutablePointer<Float>, yIm: UnsafeMutablePointer<Float>     // Y_L then Y_R
    private let xlRe: UnsafeMutablePointer<Float>, xlIm: UnsafeMutablePointer<Float>   // frequency-domain delay line
    private let xrRe: UnsafeMutablePointer<Float>, xrIm: UnsafeMutablePointer<Float>
    private var fdlPos = 0
    private var fill = 0
    /// The filter playing (-1 = the identity: a plain delay of the latency) and the one fading out.
    private var active = -1
    private var fading = -2            // -2 = none
    private var pendingRelease = [-1, -1, -1]
    private var resolution = 1
    private var lastDynamic: UnsafeMutablePointer<Float>
    private var requestPending = false

    init(sampleRate: Double, startTimer: Bool = true) {
        self.sampleRate = sampleRate
        let maxTaps = PrismLinear.taps(resolution: PrismLinear.resolutions.count - 1, sampleRate: sampleRate)
        maxPartitions = maxTaps / PrismLinear.partition
        slots = (0..<3).map { _ in FilterSlot(maxPartitions: maxTaps / PrismLinear.partition) }
        designer = PrismLinearDesigner(sampleRate: sampleRate)
        let n = PrismPatch.bandCount
        reqBands = .allocate(capacity: n); reqBands.initialize(repeating: PrismBand(), count: n)
        reqDynamic = .allocate(capacity: n); reqDynamic.initialize(repeating: 0, count: n)
        designBands = .allocate(capacity: n); designBands.initialize(repeating: PrismBand(), count: n)
        designDynamic = .allocate(capacity: n); designDynamic.initialize(repeating: 0, count: n)
        lastDynamic = .allocate(capacity: n); lastDynamic.initialize(repeating: 0, count: n)
        let P = PrismLinear.partition, F = 2 * P, B = P + 1
        fft = PrismFFT(size: F)
        func buf(_ c: Int) -> UnsafeMutablePointer<Float> { let p = UnsafeMutablePointer<Float>.allocate(capacity: c); p.initialize(repeating: 0, count: c); return p }
        prevL = buf(P); prevR = buf(P); inL = buf(P); inR = buf(P); outL = buf(P); outR = buf(P)
        zRe = buf(F); zIm = buf(F); wRe = buf(F); wIm = buf(F); yRe = buf(2 * B); yIm = buf(2 * B)
        xlRe = buf(maxPartitions * B); xlIm = buf(maxPartitions * B); xrRe = buf(maxPartitions * B); xrIm = buf(maxPartitions * B)
        if startTimer {
            let t = DispatchSource.makeTimerSource(queue: Self.designQueue)
            t.schedule(deadline: .now() + .milliseconds(10), repeating: .milliseconds(10), leeway: .milliseconds(3))
            t.setEventHandler { [weak self] in self?.designIfNeeded() }
            t.resume()
            timer = t
        }
    }

    deinit {
        timer?.cancel()
        reqBands.deallocate(); reqDynamic.deallocate(); designBands.deallocate(); designDynamic.deallocate(); lastDynamic.deallocate()
        for p in [prevL, prevR, inL, inR, outL, outR, zRe, zIm, wRe, wIm, yRe, yIm, xlRe, xlIm, xrRe, xrIm] { p.deallocate() }
    }

    var latency: Int { PrismLinear.latency(resolution: resolution, sampleRate: sampleRate) }

    // MARK: Designer side (design queue, or the offline render thread)

    /// Designs the latest request into a free slot, if there is a new one and a free slot.
    func designIfNeeded() {
        designLock.lock()
        defer { designLock.unlock() }
        var slot = -1
        var req = PrismLinearRequest()
        var version: UInt64 = 0
        lock.withLock {
            guard requestVersion != designedVersion, let free = state.firstIndex(of: .free) else { return }
            slot = free
            state[free] = .writing
            designBands.update(from: reqBands, count: PrismPatch.bandCount)
            designDynamic.update(from: reqDynamic, count: PrismPatch.bandCount)
            req = request
            version = requestVersion
        }
        guard slot >= 0 else { return }
        designer.design(bands: designBands, dynamic: designDynamic, request: req, into: slots[slot])
        lock.withLock {
            // An older design nobody adopted yet is replaced by this one.
            for i in state.indices where state[i] == .ready { state[i] = .free }
            state[slot] = .ready
            designedVersion = version
        }
    }

    // MARK: Audio thread

    /// Clears the convolution history and goes back to the identity (entering LINEAR PHASE, a
    /// reset). Slots stay as they are; the next ready design is adopted at the next block.
    func reset(resolution r: Int) {
        resolution = r
        let B = P + 1
        for p in [prevL, prevR, inL, inR, outL, outR] { p.update(repeating: 0, count: P) }
        for p in [xlRe, xlIm, xrRe, xrIm] { p.update(repeating: 0, count: maxPartitions * B) }
        fdlPos = 0
        fill = 0
        if active >= 0 { release(active) }
        if fading >= 0 { release(fading) }
        active = -1
        fading = -2
    }

    private func release(_ slot: Int) {
        for k in 0..<3 where pendingRelease[k] == slot { return }
        for k in 0..<3 where pendingRelease[k] < 0 { pendingRelease[k] = slot; return }
    }

    /// Posts what the audio is running. `changed` = settings or automation moved; otherwise a
    /// new request only goes when a dynamic band moved by 0.1 dB or more.
    func submit(bands: UnsafePointer<PrismBand>, dynamic: UnsafePointer<Float>, scale: Double, changed: Bool) {
        var moved = changed || requestPending
        if !moved {
            for b in 0..<PrismPatch.bandCount where bands[b].used && bands[b].dynamic && abs(dynamic[b] - lastDynamic[b]) >= 0.1 {
                moved = true; break
            }
        }
        guard moved else { return }
        guard lock.tryLock() else { requestPending = true; return }
        reqBands.update(from: bands, count: PrismPatch.bandCount)
        reqDynamic.update(from: dynamic, count: PrismPatch.bandCount)
        request = PrismLinearRequest(scale: scale, resolution: resolution)
        requestVersion &+= 1
        lock.unlock()
        lastDynamic.update(from: dynamic, count: PrismPatch.bandCount)
        requestPending = false
    }

    /// Hands back finished slots and adopts a ready design (never waits).
    private func exchange() {
        guard lock.tryLock() else { return }
        for k in 0..<3 where pendingRelease[k] >= 0 {
            state[pendingRelease[k]] = .free
            pendingRelease[k] = -1
        }
        if fading == -2, let ready = state.firstIndex(of: .ready) {
            if slots[ready].resolution != resolution {
                state[ready] = .free
            } else {
                if active >= 0 { state[active] = .fading }
                fading = active          // -1 = fading out of the identity
                active = ready
                state[ready] = .active
            }
        }
        lock.unlock()
    }

    func process(_ L: UnsafeMutablePointer<Float>, _ R: UnsafeMutablePointer<Float>, frames: Int) {
        if RenderContext.offline { designIfNeeded() }
        exchange()
        var i = 0
        while i < frames {
            let n = min(P - fill, frames - i)
            (inL + fill).update(from: L + i, count: n)
            (inR + fill).update(from: R + i, count: n)
            (L + i).update(from: outL + fill, count: n)
            (R + i).update(from: outR + fill, count: n)
            fill += n
            i += n
            if fill == P {
                hop()
                fill = 0
            }
        }
    }

    private func hop() {
        let F = 2 * P, B = P + 1
        // Overlap-save input: the previous hop then this one; L real, R imaginary.
        zRe.update(from: prevL, count: P); (zRe + P).update(from: inL, count: P)
        zIm.update(from: prevR, count: P); (zIm + P).update(from: inR, count: P)
        prevL.update(from: inL, count: P); prevR.update(from: inR, count: P)
        fft.forward(zRe, zIm)
        // Split into the two real spectra and keep them in the delay line.
        let base = fdlPos * B
        for k in 0..<B {
            let j = (F - k) & (F - 1)
            let ar = zRe[k], ai = zIm[k], br = zRe[j], bi = -zIm[j]        // Z[k], conj Z[F − k]
            xlRe[base + k] = 0.5 * (ar + br); xlIm[base + k] = 0.5 * (ai + bi)
            let dr = ar - br, di = ai - bi
            xrRe[base + k] = 0.5 * di; xrIm[base + k] = -0.5 * dr
        }
        render(active, into: outL, outR)
        if fading != -2 {
            render(fading, into: zRe, zIm)        // z is free again: the old filter's hop
            let inv = 1 / Float(P)
            for n in 0..<P {
                let r = Float(n + 1) * inv
                let g = 0.5 - 0.5 * cosf(Float.pi * r)
                outL[n] = zRe[n] + (outL[n] - zRe[n]) * g
                outR[n] = zIm[n] + (outR[n] - zIm[n]) * g
            }
            if fading >= 0 { release(fading) }
            fading = -2
        }
        fdlPos = fdlPos + 1 == maxPartitions ? 0 : fdlPos + 1
    }

    /// One hop's output through filter `slot` (-1 = the identity) into P samples per side.
    private func render(_ slot: Int, into oL: UnsafeMutablePointer<Float>, _ oR: UnsafeMutablePointer<Float>) {
        let F = 2 * P, B = P + 1
        let yl = yRe, ylI = yIm, yr = yRe + B, yrI = yIm + B
        for k in 0..<(2 * B) { yRe[k] = 0; yIm[k] = 0 }
        if slot < 0 {
            // The identity: the input delayed by N / 2 = a whole number of hops.
            let delay = PrismLinear.taps(resolution: resolution, sampleRate: sampleRate) / 2 / P
            let q = ((fdlPos - delay) % maxPartitions + maxPartitions) % maxPartitions
            let s = 1 / Float(F)
            for k in 0..<B {
                yl[k] = xlRe[q * B + k] * s; ylI[k] = xlIm[q * B + k] * s
                yr[k] = xrRe[q * B + k] * s; yrI[k] = xrIm[q * B + k] * s
            }
        } else {
            let f = slots[slot]
            let mp = f.maxPartitions
            let fr = f.re, fi = f.im
            let u0 = f.uses[0], u1 = f.uses[1], u2 = f.uses[2], u3 = f.uses[3]
            for p in 0..<min(f.partitions, maxPartitions) {
                let q = ((fdlPos - p) % maxPartitions + maxPartitions) % maxPartitions
                let xb = q * B
                let xlr = xlRe + xb, xli = xlIm + xb, xrr = xrRe + xb, xri = xrIm + xb
                if u0 {
                    let h = p * B
                    for k in 0..<B {
                        let hr = fr[h + k], hi = fi[h + k]
                        yl[k] += xlr[k] * hr - xli[k] * hi; ylI[k] += xlr[k] * hi + xli[k] * hr
                    }
                }
                if u1 {
                    let h = (mp + p) * B
                    for k in 0..<B {
                        let hr = fr[h + k], hi = fi[h + k]
                        yl[k] += xrr[k] * hr - xri[k] * hi; ylI[k] += xrr[k] * hi + xri[k] * hr
                    }
                }
                if u2 {
                    let h = (2 * mp + p) * B
                    for k in 0..<B {
                        let hr = fr[h + k], hi = fi[h + k]
                        yr[k] += xlr[k] * hr - xli[k] * hi; yrI[k] += xlr[k] * hi + xli[k] * hr
                    }
                }
                if u3 {
                    let h = (3 * mp + p) * B
                    for k in 0..<B {
                        let hr = fr[h + k], hi = fi[h + k]
                        yr[k] += xrr[k] * hr - xri[k] * hi; yrI[k] += xrr[k] * hi + xri[k] * hr
                    }
                }
            }
        }
        // Back to one complex spectrum: W = Y_L + i·Y_R (and its mirror), then one inverse FFT.
        for k in 0..<B {
            wRe[k] = yl[k] - yrI[k]; wIm[k] = ylI[k] + yr[k]
        }
        for k in 1..<P {
            wRe[F - k] = yl[k] + yrI[k]; wIm[F - k] = -ylI[k] + yr[k]
        }
        fft.inverse(wRe, wIm)
        oL.update(from: wRe + P, count: P)
        oR.update(from: wIm + P, count: P)
    }
}
