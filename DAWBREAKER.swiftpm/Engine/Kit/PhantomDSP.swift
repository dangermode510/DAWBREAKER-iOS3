// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - PHANTOM: spectral manipulation (stock Audio FX)
//
// The sound is taken apart into its spectrum, worked on bin by bin, and put back together:
//   FREEZE      holds the spectrum of the moment it was pressed and plays it on as a drone (each
//               bin keeps turning at the frequency it was heard at); FREEZE FADE crossfades in
//               and out of it.
//   SMEAR       spreads each bin's energy over its neighbours (a window that widens with
//               frequency, up to about a third of an octave each side) and lets that spread part
//               turn at its own bins' frequencies, a little unsteadily: tones blur into bands.
//   DECAY       each bin holds its loudest level and lets it fall 60 dB over this time (0 =
//               off): the sound leaves a spectral trail that keeps the pitches it played.
//   HARMONICS   the balance of the partials (peaks standing 8 dB over the bins around them,
//               with their main lobes) and the noise between them: +100 % plays only the
//               partials, −100 % only the noise.
//   PITCH       moves the sound by up to two octaves, in time: each partial's whole lobe moves
//               together (so a moved tone keeps its level and shape).
//   ATMOSPHERE  lets the bins' phases drift at random: the sound turns diffuse and airy, wider
//               (each side drifts its own way). With FREEZE it turns a held moment into a cloud.
//   RESOLUTION  FAST · FINE · ULTRA: 1024, 2048 or 4096-point frames at 44.1 / 48 kHz (doubled at
//               88.2 / 96, four times above), hops of a quarter frame. Finer = sharper pitches,
//               softer attacks. The delay is one frame (21, 43 or 85 ms at 48 kHz) and the app
//               compensates it; RESOLUTION is not automatable, so the delay never moves under a
//               playing song.
//   MIX         wet against the dry spectrum (MixLaw); OUTPUT ±dB on the wet.
// With every control at rest the frames put back exactly what came in, a frame later.
//
// Phases: each bin's true frequency comes from its phase step between hops. When no control
// moves a frequency (no FREEZE, DECAY, PITCH) the analysis phase is played as it is (the bins are
// only scaled), plus a drift that ATMOSPHERE grows and that falls back to nothing (smoothly) when
// it is turned down. When a control does move them, each partial's phase runs on at its
// frequency and the bins of its lobe keep their phases relative to it (phase locking: no
// smearing, no level loss); the drift that builds is kept, so coming back to the analysis
// phases is smooth too. The phase of a bin is found only on hops that need it.
// Allocation happens in `prepare` (main thread), for the largest frame. Nothing in `process`
// allocates. Meters 0 ..< 56: the frozen moment's level per log band (dB); 56: FREEZE's amount.

enum Phantom {
    static let typeID = "danger.phantom"
    static let resolutions = ["FAST", "FINE", "ULTRA"]
    static let params: [KitParam] = [
        .toggle("ph.freeze", "FREEZE"),
        .time("ph.fade", "FREEZE FADE", 2000, 120),
        .knob("ph.smear", "SMEAR", 0, 100, 0, .percent),
        .time("ph.decay", "DECAY", 20_000, 0),
        .knob("ph.harm", "HARMONICS", -100, 100, 0, .percent),
        .knob("ph.pitch", "PITCH", -24, 24, 0),
        .knob("ph.atmos", "ATMOSPHERE", 0, 100, 0, .percent),
        .steps("ph.res", "RESOLUTION", resolutions, 1, auto: false),
        .knob("ph.mix", "MIX", 0, 100, 100, .percent),
        .knob("ph.output", "OUTPUT", -24, 12, 0, .decibels),
    ]
    static let ix = KitIndex(params)
    static let freeze = ix["ph.freeze"], fade = ix["ph.fade"], smear = ix["ph.smear"], decay = ix["ph.decay"]
    static let harmonics = ix["ph.harm"], pitch = ix["ph.pitch"], atmosphere = ix["ph.atmos"]
    static let resolution = ix["ph.res"], mix = ix["ph.mix"], output = ix["ph.output"]

    /// The frame for a RESOLUTION at a rate (the same bin width in Hz at every rate).
    static func frameSize(resolution: Int, sampleRate: Double) -> Int {
        let base = 1024 << min(max(resolution, 0), resolutions.count - 1)
        return base * (sampleRate <= 50_000 ? 1 : sampleRate <= 100_000 ? 2 : 4)
    }
    static func latency(resolution: Int, sampleRate: Double) -> Int { frameSize(resolution: resolution, sampleRate: sampleRate) }
    static let overlap = 4

    /// SMEAR: the half-width of the spreading window, in bins, at bin `k` (0 % = none).
    static func smearBins(_ amount: Double, bin k: Int) -> Int {
        let a = min(max(amount, 0), 1)
        return 1 + Int((a * (1 + Double(k) * 0.26)).rounded())
    }
    /// A partial stands this far (power ratio, 8 dB) over the mean of the bins 3…8 away.
    static let partialRatio: Float = 6.3

    /// atan2 within 1e-5 radians (a polynomial; the library call costs several times more).
    @inline(__always) static func atan2(_ y: Float, _ x: Float) -> Float {
        let ax = abs(x), ay = abs(y)
        let mx = max(ax, ay)
        if mx == 0 { return 0 }
        let a = min(ax, ay) / mx, s = a * a
        var r = ((((((-0.004_054_058 * s + 0.021_865_816) * s - 0.055_909_886) * s + 0.096_420_045) * s
                   - 0.139_085_33) * s + 0.199_465_36) * s - 0.333_298_9) * s * a + a
        if ay > ax { r = 1.570_796_3 - r }
        if x < 0 { r = 3.141_592_7 - r }
        return y < 0 ? -r : r
    }
    /// sin and cos of a phase in −π … π within 1e-6 (polynomials after folding to ±π/2).
    @inline(__always) static func sincos(_ p: Float) -> (Float, Float) {
        @inline(__always) func sinHalf(_ x: Float) -> Float {        // |x| ≤ π/2
            let x2 = x * x
            return x * (1 + x2 * (-0.166_666_67 + x2 * (0.008_333_333 + x2 * (-0.000_198_412_7 + x2 * (2.755_731_9e-6 - x2 * 2.505_210_8e-8)))))
        }
        let halfPi: Float = 1.570_796_3, pi: Float = 3.141_592_7
        let sx = p > halfPi ? pi - p : (p < -halfPi ? -pi - p : p)
        var c = p + halfPi
        if c > pi { c -= 2 * pi }
        let cx = c > halfPi ? pi - c : (c < -halfPi ? -pi - c : c)
        return (sinHalf(sx), sinHalf(cx))
    }

    // Eight bins at a time: the same maths as `atan2`, `sincos` and the wrap, on SIMD lanes (the
    // per-bin phase work is most of PHANTOM's cost; lanes run it about three times faster).
    typealias Lanes = SIMD8<Float>
    @inline(__always) static func load(_ p: UnsafeMutablePointer<Float>, _ k: Int) -> Lanes { UnsafeRawPointer(p + k).loadUnaligned(as: Lanes.self) }
    @inline(__always) static func store(_ x: Lanes, _ p: UnsafeMutablePointer<Float>, _ k: Int) { UnsafeMutableRawPointer(p + k).storeBytes(of: x, as: Lanes.self) }
    /// The bin numbers k … k + 7.
    @inline(__always) static func index(_ k: Int) -> Lanes { Lanes(0, 1, 2, 3, 4, 5, 6, 7) + Float(k) }
    /// Into −π … π: rounding by the 1.5 × 2²³ trick (plain adds, no per-lane call).
    @inline(__always) static func wrap(_ x: Lanes) -> Lanes {
        let magic = Lanes(repeating: 12_582_912)
        let turns = x * 0.159_154_94
        let whole = (turns + magic) - magic
        return x - whole * 6.283_185_3
    }
    @inline(__always) static func atan2(_ y: Lanes, _ x: Lanes) -> Lanes {
        // Masks against whole lanes only: comparing a lane with a single number takes a slow
        // generic path, as do the library's lane-wise max and min.
        let zero = Lanes(repeating: 0), one = Lanes(repeating: 1)
        let halfPi = Lanes(repeating: 1.570_796_3), pi = Lanes(repeating: 3.141_592_7)
        let xNeg = x .< zero, yNeg = y .< zero
        let ax = x.replacing(with: -x, where: xNeg), ay = y.replacing(with: -y, where: yNeg)
        let swap = ay .> ax
        var mx = ax.replacing(with: ay, where: swap)
        let mn = ay.replacing(with: ax, where: swap)
        mx.replace(with: one, where: mx .== zero)
        let a = mn / mx, s = a * a
        var t = Lanes(repeating: -0.004_054_058)
        t = t * s + 0.021_865_816
        t = t * s - 0.055_909_886
        t = t * s + 0.096_420_045
        t = t * s - 0.139_085_33
        t = t * s + 0.199_465_36
        t = t * s - 0.333_298_9
        var r = t * s * a + a
        r.replace(with: halfPi - r, where: swap)
        r.replace(with: pi - r, where: xNeg)
        r.replace(with: -r, where: yNeg)
        return r
    }
    @inline(__always) static func sincos(_ p: Lanes) -> (Lanes, Lanes) {
        let halfPi = Lanes(repeating: 1.570_796_3), pi = Lanes(repeating: 3.141_592_7)
        @inline(__always) func fold(_ x: Lanes) -> Lanes {
            var r = x
            r.replace(with: pi - x, where: x .> halfPi)
            r.replace(with: -pi - x, where: x .< -halfPi)
            return r
        }
        @inline(__always) func sinHalf(_ x: Lanes) -> Lanes {
            let x2 = x * x
            var t = Lanes(repeating: -2.505_210_8e-8)
            t = t * x2 + 2.755_731_9e-6
            t = t * x2 - 0.000_198_412_7
            t = t * x2 + 0.008_333_333
            t = t * x2 - 0.166_666_67
            return x * (t * x2 + 1)
        }
        var c = p + halfPi
        c.replace(with: c - 2 * pi, where: c .> pi)
        return (sinHalf(fold(p)), sinHalf(fold(c)))
    }

    static let displayBands = 56
    static func displayHz(_ b: Int) -> Double { 20 * pow(1000, (Double(b) + 0.5) / Double(displayBands)) }
    enum Meter { static let frozen = 56 }
}


final class PhantomDSP: KitEffectDSP, KitLatencyModes {
    // RESOLUTION sets the delay: the engine writes the saved value before it reads the latency.
    let latencyParameters = ["ph.res"]
    private(set) var latencyResolution = 1
    func setLatencyValues(_ values: [Double]) {
        if let r = values.first { latencyResolution = min(max(Int(r.rounded()), 0), Phantom.resolutions.count - 1) }
    }
    var latencySamples: Int { Phantom.latency(resolution: latencyResolution, sampleRate: sampleRate) }
    var silentTailSeconds: Double { tailSeconds }

    static func at(resolution: Int) -> PhantomDSP { let d = PhantomDSP(); d.setLatencyValues([Double(resolution)]); return d }

    private var sampleRate = 48_000.0
    private var maxN = 4096, maxBins = 2049
    private var n = 2048, hop = 512, bins = 1025
    private var playingResolution = -1
    private var fft = KitFFT(size: 2)
    /// One transform and one window per RESOLUTION, made in `prepare` (a switch never allocates).
    private var ffts: [KitFFT] = []
    private var windows: [UnsafeMutablePointer<Float>] = []
    private var window: UnsafeMutablePointer<Float> = .allocate(capacity: 1)
    private var prepared = false
    private var tailSeconds = 0.0

    /// Every buffer, made in `prepare` from one list (frames: maxN; per channel: 2 × maxBins).
    private enum Buf: Int, CaseIterable {
        // Frames (maxN).
        case frameL, frameR, inL, inR, outL, outR, accL, accR, zRe, zIm
        // One channel's spectrum (maxBins).
        case aR, aI, bR, bI
        // Per channel (2 × maxBins).
        case mag, phase, lastPhase, omega, prevRe, prevIm
        case frozenMag, frozenOmega, frozenPhase, heldMag, heldOmega, heldRel
        case partA, partB, freq, rel, outA, outB, synthA, synthB, drift
        // Scratch (maxBins).
        case scratch
        var perChannel: Bool { rawValue >= Buf.mag.rawValue && rawValue < Buf.scratch.rawValue }
        var frame: Bool { rawValue < Buf.aR.rawValue }
    }
    private var buffers: [UnsafeMutablePointer<Float>] = []
    @inline(__always) private func b(_ k: Buf) -> UnsafeMutablePointer<Float> { buffers[k.rawValue] }
    private var sums: UnsafeMutablePointer<Double> = .allocate(capacity: 1)
    /// Per output bin while running free: the partial that owns it and the bin it came from.
    private var peakOut: UnsafeMutablePointer<Int32> = .allocate(capacity: 1)
    /// SMEAR's window half-width per bin, for the SMEAR it was made for.
    private var smearWidth: UnsafeMutablePointer<Int32> = .allocate(capacity: 1)
    private var madeSmear = -1.0
    private var source: UnsafeMutablePointer<Int32> = .allocate(capacity: 1)
    private var band: UnsafeMutablePointer<Int32> = .allocate(capacity: 1)
    private let shown: UnsafeMutablePointer<Float> = {
        let p = UnsafeMutablePointer<Float>.allocate(capacity: Phantom.displayBands)
        p.initialize(repeating: -120, count: Phantom.displayBands)
        return p
    }()
    private var fill = 0
    private var frozen: Float = 0
    private var wasFreeze = false
    /// Did the last hop let the phases run on (FREEZE, DECAY or PITCH)? Did it leave a drift?
    private var wasFree = false
    private var drifting = false
    private var random = AudioRandom()

    deinit { free(); shown.deallocate(); sums.deallocate(); band.deallocate(); peakOut.deallocate(); source.deallocate(); smearWidth.deallocate() }

    private func free() {
        guard prepared else { return }
        for p in buffers { p.deallocate() }
        buffers = []
        for w in windows { w.deallocate() }
        windows = []
        prepared = false
    }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        free()
        self.sampleRate = sampleRate
        maxN = Phantom.frameSize(resolution: Phantom.resolutions.count - 1, sampleRate: sampleRate)
        // Each channel's run of bins is padded to whole lanes of eight, with room to spare, so the
        // lane loops may run past the last bin without touching the other channel.
        maxBins = (maxN / 2 + 1 + 15) / 8 * 8
        buffers = Buf.allCases.map { k in
            let c = k.frame ? maxN : k.perChannel ? 2 * maxBins : maxBins
            let p = UnsafeMutablePointer<Float>.allocate(capacity: c)
            p.initialize(repeating: 0, count: c)
            return p
        }
        ffts = Phantom.resolutions.indices.map { KitFFT(size: Phantom.frameSize(resolution: $0, sampleRate: sampleRate)) }
        windows = ffts.map { f in
            let w = UnsafeMutablePointer<Float>.allocate(capacity: f.n)
            for j in 0..<f.n { w[j] = 0.5 - 0.5 * Float(cos(2 * Double.pi * Double(j) / Double(f.n))) }
            return w
        }
        sums.deallocate(); sums = .allocate(capacity: maxBins + 1); sums.initialize(repeating: 0, count: maxBins + 1)
        band.deallocate(); band = .allocate(capacity: maxBins); band.initialize(repeating: -1, count: maxBins)
        peakOut.deallocate(); peakOut = .allocate(capacity: maxBins); peakOut.initialize(repeating: -1, count: maxBins)
        source.deallocate(); source = .allocate(capacity: maxBins); source.initialize(repeating: -1, count: maxBins)
        smearWidth.deallocate(); smearWidth = .allocate(capacity: maxBins); smearWidth.initialize(repeating: 1, count: maxBins)
        madeSmear = -1
        prepared = true
        playingResolution = -1
        start(latencyResolution)
    }

    /// A RESOLUTION starts clean: new frame, new tables, nothing carried over.
    private func start(_ resolution: Int) {
        playingResolution = resolution
        n = Phantom.frameSize(resolution: resolution, sampleRate: sampleRate)
        hop = n / Phantom.overlap
        bins = n / 2 + 1
        fft = ffts[resolution]
        window = windows[resolution]
        madeSmear = -1
        for k in 0..<bins {
            let hz = Double(k) * sampleRate / Double(n)
            let d = hz < 20 ? -1 : Int((log(hz / 20) / log(1000) * Double(Phantom.displayBands)).rounded(.down))
            band[k] = Int32(d >= Phantom.displayBands ? -1 : d)
        }
        reset()
    }

    func reset() {
        guard prepared else { return }
        // A RESOLUTION change calls this on the audio thread: it only clears (no `allCases`, which
        // makes an array).
        for r in 0..<buffers.count {
            guard let k = Buf(rawValue: r) else { continue }
            buffers[r].update(repeating: 0, count: k.frame ? maxN : k.perChannel ? 2 * maxBins : maxBins)
        }
        shown.update(repeating: -120, count: Phantom.displayBands)
        fill = 0
        frozen = 0
        wasFreeze = false
        wasFree = false
        drifting = false
    }

    func meter(_ out: UnsafeMutablePointer<Float>) {
        out.update(from: shown, count: Phantom.displayBands)
        out[Phantom.Meter.frozen] = frozen
    }

    func process(_ block: StereoBlock, _ v: KitValues) {
        guard prepared else { return }
        // RESOLUTION is not automatable; a new one (the engine re-reads the delay first) starts clean.
        if latencyResolution != playingResolution { start(latencyResolution) }
        tailSeconds = v.on(Phantom.freeze) ? 3600 : 1.2 * v[Phantom.decay] * 0.001 + Double(n) / sampleRate
        let inL = b(.inL), inR = b(.inR), outL = b(.outL), outR = b(.outR)
        var i = 0
        let frames = block.frames
        while i < frames {
            let m = min(hop - fill, frames - i)
            (inL + fill).update(from: block.left + i, count: m)
            (inR + fill).update(from: block.right + i, count: m)
            (block.left + i).update(from: outL + fill, count: m)
            (block.right + i).update(from: outR + fill, count: m)
            fill += m
            i += m
            if fill == hop {
                runHop(v)
                fill = 0
            }
        }
    }

    // MARK: Hop

    /// Into −π … π (by a whole-number conversion: one instruction, where `rounded()` is a call).
    @inline(__always) private static func wrap(_ x: Float) -> Float {
        let turns = x * 0.159_154_94
        return x - 6.283_185_3 * Float(Int(turns + (turns >= 0 ? 0.5 : -0.5)))
    }

    private func runHop(_ v: KitValues) {
        // Class properties read in the loops are taken into locals once (no access checks per bin).
        let n = self.n, hop = self.hop, bins = self.bins, maxBins = self.maxBins
        // The lane loops' end: the bins rounded up to whole lanes (within each channel's padding).
        let lanes = (bins + 7) / 8 * 8
        let window = self.window, sums = self.sums
        var random = self.random
        defer { self.random = random }
        let frameL = b(.frameL), frameR = b(.frameR), zRe = b(.zRe), zIm = b(.zIm)
        let aR = b(.aR), aI = b(.aI), bR = b(.bR), bI = b(.bI)
        let keep = n - hop
        frameL.update(from: frameL + hop, count: keep); (frameL + keep).update(from: b(.inL), count: hop)
        frameR.update(from: frameR + hop, count: keep); (frameR + keep).update(from: b(.inR), count: hop)
        for j in 0..<n { zRe[j] = frameL[j] * window[j]; zIm[j] = frameR[j] * window[j] }
        fft.transform(zRe, zIm, inverse: false)
        for k in 0..<bins {
            let j = (n - k) & (n - 1)
            let xr = zRe[k], xi = zIm[k], yr = zRe[j], yi = -zIm[j]
            aR[k] = 0.5 * (xr + yr); aI[k] = 0.5 * (xi + yi)
            bR[k] = 0.5 * (xi - yi); bI[k] = -0.5 * (xr - yr)
        }

        // The settings for this hop.
        let hopSeconds = Double(hop) / sampleRate
        let freezeOn = v.on(Phantom.freeze)
        let fadeStep = Float(hopSeconds / max(v[Phantom.fade] * 0.001, hopSeconds))
        let captureNow = freezeOn && !wasFreeze
        wasFreeze = freezeOn
        frozen = freezeOn ? min(frozen + fadeStep, 1) : max(frozen - fadeStep, 0)
        let decayMs = v[Phantom.decay]
        // DECAY: 60 dB over the time set.
        let decayKeep: Float = decayMs < 1 ? 0 : Float(pow(10, -3 * hopSeconds / (decayMs * 0.001)))
        let smear = min(max(v[Phantom.smear] / 100, 0), 1)
        let harm = Float(min(max(v[Phantom.harmonics] / 100, -1), 1))
        let toneGain: Float = harm < 0 ? 1 + harm : 1, noiseGain: Float = harm > 0 ? 1 - harm : 1
        let semis = v[Phantom.pitch]
        let ratio = Float(pow(2, semis / 12))
        let shifting = abs(semis) > 0.005
        let atmosphere = Float(min(max(v[Phantom.atmosphere] / 100, 0), 1))
        // A drift step up to ±0.6π per hop at full ATMOSPHERE; with none, the drift falls back.
        let driftStep = atmosphere * atmosphere * Float.pi * 0.6
        let driftBack: Float = atmosphere > 0 ? 1 : 0.8
        let free = frozen > 0 || decayKeep > 0 || shifting
        let wet = MixLaw.wet(Float(v[Phantom.mix] / 100)), dry = 1 - wet
        let gain = Float(pow(10, v[Phantom.output] / 20)) * wet
        let expected = 2 * Float.pi * Float(hop) / Float(n)
        // Phases are found only when this hop needs them: running free, or turning free next.
        let needPhase = free || captureNow
        let enteringFree = free && !wasFree
        // SMEAR's spread part turns a little unsteadily, more as SMEAR grows.
        let smearJitter = Float(smear) * 0.5 * Float.pi
        // The drift turns the analysis phases while ATMOSPHERE is up or a drift is still falling back.
        let rotate = driftStep > 0 || drifting
        var anyDrift = false

        for c in 0..<2 {
            let o = c * maxBins
            let re = c == 0 ? aR : bR, im = c == 0 ? aI : bI
            let mg = b(.mag) + o, ph = b(.phase) + o, last = b(.lastPhase) + o, om = b(.omega) + o
            let pRe = b(.prevRe) + o, pIm = b(.prevIm) + o
            let A = b(.partA) + o, B = b(.partB) + o, W = b(.freq) + o, R = b(.rel) + o
            let sy = b(.synthA) + o, syB = b(.synthB) + o, dr = b(.drift) + o
            // 1. Levels; phases and true frequencies when needed. Turning free, the last hop's
            //    phases come from its kept spectrum (and the phase it was played at, from them
            //    and the drift).
            if enteringFree {
                for k in stride(from: 0, to: lanes, by: 8) {
                    let p = Phantom.atan2(Phantom.load(pIm, k), Phantom.load(pRe, k))
                    Phantom.store(p, last, k)
                    Phantom.store(Phantom.wrap(p + Phantom.load(dr, k)), sy, k)
                }
            }
            for k in stride(from: 0, to: lanes, by: 8) {
                let r = Phantom.load(re, k), i = Phantom.load(im, k)
                Phantom.store((r * r + i * i).squareRoot(), mg, k)
            }
            if needPhase {
                for k in stride(from: 0, to: lanes, by: 8) {
                    let p = Phantom.atan2(Phantom.load(im, k), Phantom.load(re, k))
                    Phantom.store(p, ph, k)
                    let base = Phantom.index(k) * expected
                    Phantom.store(base + Phantom.wrap(p - Phantom.load(last, k) - base), om, k)
                    Phantom.store(p, last, k)
                }
            }
            pRe.update(from: re, count: bins); pIm.update(from: im, count: bins)
            // 2. FREEZE.
            let fm = b(.frozenMag) + o, fo = b(.frozenOmega) + o, fp = b(.frozenPhase) + o
            if captureNow { fm.update(from: mg, count: bins); fo.update(from: om, count: bins); fp.update(from: ph, count: bins) }
            if frozen > 0 {
                let f = frozen, held = f >= 0.5
                for k in 0..<bins {
                    A[k] = (1 - f) * mg[k] + f * fm[k]
                    W[k] = held ? fo[k] : om[k]
                    R[k] = held ? fp[k] : ph[k]
                }
            } else {
                A.update(from: mg, count: bins)
                if free { W.update(from: om, count: bins); R.update(from: ph, count: bins) }
            }
            // 3. DECAY: each bin holds its peak, falling; a held bin keeps the frequency it peaked at.
            // (and the phase relation to its neighbours it had then, so a held lobe stays a lobe).
            let hm = b(.heldMag) + o, ho = b(.heldOmega) + o, hr = b(.heldRel) + o
            if decayKeep > 0 {
                for k in 0..<bins {
                    let falling = hm[k] * decayKeep
                    if A[k] >= falling { hm[k] = A[k]; ho[k] = W[k]; hr[k] = R[k] } else { hm[k] = falling; A[k] = falling; W[k] = ho[k]; R[k] = hr[k] }
                }
            } else {
                hm.update(from: A, count: bins)
                if free { ho.update(from: W, count: bins); hr.update(from: R, count: bins) }
            }
            // 4. SMEAR: part of each bin's power spread over a window that widens with frequency.
            if smear > 0 {
                var s = 0.0
                sums[0] = 0
                for k in 0..<bins { s += Double(A[k] * A[k]); sums[k + 1] = s }
                let t = Float(smear)
                if smear != madeSmear {
                    madeSmear = smear
                    for k in 0..<bins { smearWidth[k] = Int32(Phantom.smearBins(smear, bin: k)) }
                }
                let smearWidth = self.smearWidth
                for k in 0..<bins {
                    let w = Int(smearWidth[k])
                    let lo = max(k - w, 0), hi = min(k + w, bins - 1)
                    B[k] = t * Float(max(sums[hi + 1] - sums[lo], 0) / Double(hi - lo + 1)).squareRoot()
                    A[k] *= 1 - t
                }
            } else {
                B.update(repeating: 0, count: bins)
            }
            // 5. HARMONICS: a partial is a local peak standing 8 dB over the bins 3 to 8 away.
            if harm != 0 {
                let mark = b(.scratch)
                var s = 0.0
                sums[0] = 0
                for k in 0..<bins { let x = A[k] + B[k]; s += Double(x * x); sums[k + 1] = s; mark[k] = 0 }
                if bins > 18 {
                    for k in 8..<(bins - 8) {
                        let x = A[k] + B[k]
                        guard x > A[k - 1] + B[k - 1], x >= A[k + 1] + B[k + 1], x > A[k - 2] + B[k - 2], x >= A[k + 2] + B[k + 2] else { continue }
                        let around = (sums[k - 2] - sums[k - 8] + sums[k + 9] - sums[k + 3]) / 12
                        if Double(x * x) > Double(Phantom.partialRatio) * around {
                            for d in -2...2 { mark[k + d] = 1 }
                        }
                    }
                }
                for k in 0..<bins {
                    let g = mark[k] != 0 ? toneGain : noiseGain
                    A[k] *= g; B[k] *= g
                }
            }
            // 6 and 7. Where each bin goes, and the phase it is played at.
            let oA = b(.outA) + o, oB = b(.outB) + o
            let peakOut = self.peakOut, source = self.source
            if free {
                // Phase locking: each partial (a local peak) owns the bins down to the dips either
                // side; the whole region moves by the partial's own shift.
                oA.update(repeating: 0, count: bins); oB.update(repeating: 0, count: bins)
                for k in 0..<bins { peakOut[k] = -1; source[k] = -1 }
                var start = 0
                while start < bins {
                    // The region: from `start` up to the next dip after its peak.
                    var p = start
                    var k = start
                    while k + 1 < bins && A[k + 1] >= A[k] { k += 1 }
                    p = k
                    while k + 1 < bins && A[k + 1] < A[k] { k += 1 }
                    let end = k + 1 < bins ? k : bins - 1
                    // The shift in whole bins from the partial's true frequency (not its bin's centre).
                    let trueBin = W[p] / expected
                    let shift = shifting ? Int((trueBin * (ratio - 1)).rounded()) : 0
                    let q = p + shift
                    var j = start
                    while j <= end {
                        let to = j + shift
                        if to >= 0 && to < bins {
                            oA[to] += A[j]; oB[to] += B[j]
                            if source[to] < 0 || A[j] > A[Int(source[to])] { source[to] = Int32(j); peakOut[to] = Int32(q) }
                        }
                        j += 1
                    }
                    // The partial's own phase runs on at its frequency (moved by PITCH).
                    if q >= 0 && q < bins {
                        let step = driftStep > 0 ? driftStep * random.bipolar() : 0
                        sy[q] = PhantomDSP.wrap(sy[q] + W[p] * ratio + step)
                        source[q] = Int32(p); peakOut[q] = Int32(q)
                    }
                    start = end + 1
                }
                // The lobe around each partial keeps its phases relative to the partial.
                for j in 0..<bins {
                    let q = Int(peakOut[j]), s = Int(source[j])
                    // A lobe whose partial moved past the top (or below the bottom) runs on by itself.
                    guard q >= 0, q < bins, s >= 0 else { sy[j] = PhantomDSP.wrap(sy[j] + expected * Float(j)); continue }
                    if q != j { sy[j] = PhantomDSP.wrap(sy[q] + R[s] - R[Int(source[q])]) }
                }
                anyDrift = true
            } else {
                oA.update(from: A, count: bins); oB.update(from: B, count: bins)
                // Leaving free running: the drift is where the phases ran to against the analysis
                // (the last free hop's phases, still in `phase`).
                if wasFree { for j in 0..<bins { dr[j] = PhantomDSP.wrap(sy[j] - ph[j]) } }
                if rotate {
                    for k in 0..<bins {
                        let step = driftStep > 0 ? driftStep * random.bipolar() : 0
                        let d = PhantomDSP.wrap(dr[k] * driftBack + step)
                        dr[k] = abs(d) < 1e-4 && driftStep == 0 ? 0 : d
                        if dr[k] != 0 { anyDrift = true }
                    }
                }
            }
            // 8. Back to the spectrum, wet against dry (eight bins at a time).
            let tiny = Phantom.Lanes(repeating: 1e-20), zero = Phantom.Lanes(repeating: 0), one = Phantom.Lanes(repeating: 1)
            for k in stride(from: 0, to: lanes, by: 8) {
                let r0 = Phantom.load(re, k), i0 = Phantom.load(im, k), a = Phantom.load(oA, k)
                var xr: Phantom.Lanes, xi: Phantom.Lanes
                if free {
                    let (sn, cs) = Phantom.sincos(Phantom.load(sy, k))
                    xr = a * cs; xi = a * sn
                } else {
                    // The analysis phase as it is (scaled), turned by the drift if there is one.
                    let m = Phantom.load(mg, k)
                    let small = m .<= tiny
                    var scale = a / m.replacing(with: one, where: small)
                    scale.replace(with: zero, where: small)
                    xr = r0 * scale; xi = i0 * scale
                    if rotate {
                        let (sn, cs) = Phantom.sincos(Phantom.load(dr, k))
                        (xr, xi) = (xr * cs - xi * sn, xr * sn + xi * cs)
                    }
                }
                if smear > 0 {
                    // SMEAR's spread part: each bin turns at its own frequency, a little unsteadily.
                    var jitter = Phantom.Lanes()
                    for l in 0..<8 { jitter[l] = random.bipolar() }
                    let pB = Phantom.wrap(Phantom.load(syB, k) + Phantom.index(k) * expected + jitter * smearJitter)
                    Phantom.store(pB, syB, k)
                    let (sn, cs) = Phantom.sincos(pB)
                    let bb = Phantom.load(oB, k)
                    xr += bb * cs; xi += bb * sn
                }
                Phantom.store(xr * gain + r0 * dry, re, k)
                Phantom.store(xi * gain + i0 * dry, im, k)
            }
            if bins > 1 { im[0] = 0; im[bins - 1] = 0 }
        }
        wasFree = free
        drifting = anyDrift

        // The face: the frozen moment's spectrum per band (made once, when FREEZE is pressed).
        if captureNow {
            shown.update(repeating: -120, count: Phantom.displayBands)
            let scale = 4 / Float(n)
            let fm = b(.frozenMag)
            for k in 0..<bins {
                let d = Int(band[k])
                guard d >= 0 else { continue }
                let a = fm[k], z = fm[maxBins + k]
                let db = 10 * log10f((a * a + z * z) * 0.5 * scale * scale + 1e-14)
                if db > shown[d] { shown[d] = db }
            }
        }

        let half = n / 2
        for k in 0..<bins { zRe[k] = aR[k] - bI[k]; zIm[k] = aI[k] + bR[k] }
        for k in 1..<half { zRe[n - k] = aR[k] + bI[k]; zIm[n - k] = -aI[k] + bR[k] }
        fft.transform(zRe, zIm, inverse: true)
        let norm: Float = 1 / 1.5
        let accL = b(.accL), accR = b(.accR)
        for j in 0..<n {
            let w = window[j] * norm
            accL[j] += zRe[j] * w
            accR[j] += zIm[j] * w
        }
        b(.outL).update(from: accL, count: hop); b(.outR).update(from: accR, count: hop)
        accL.update(from: accL + hop, count: keep); accR.update(from: accR + hop, count: keep)
        (accL + keep).update(repeating: 0, count: hop); (accR + keep).update(repeating: 0, count: hop)
    }
}
