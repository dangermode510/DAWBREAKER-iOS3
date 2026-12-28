// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - PLATINUM SYNTH: one voice
//
// A voice plays its four sources (each: the elements that are on, then its three filters),
// sends each source to the main filters or straight to an FX rack, runs the main filters and
// the amp envelope, and adds into the synth's five rack buses. Modulators (envelopes, LFOs,
// MSEG, sequencer) are per voice and read once per control tick (at most 64 frames); the amp
// envelope runs per sample. All memory is made in `init` (main thread).

/// One state-variable filter stage for left and right at once (the same law as `KitSVF`:
/// trapezoidal, `resonance` 0…1).
struct PlatinumSVF2 {
    var ic1 = SIMD2<Float>(), ic2 = SIMD2<Float>()
    var k: Float = 1.4, a1: Float = 0, a2: Float = 0, a3: Float = 0

    mutating func reset() { ic1 = .zero; ic2 = .zero }
    @inline(__always) mutating func settle() {
        if !(ic1[0] + ic1[1] + ic2[0] + ic2[1]).isFinite { ic1 = .zero; ic2 = .zero }
    }
    @inline(__always) mutating func set(cutoff: Float, resonance: Float, sampleRate: Float) {
        let fc = max(16, min(cutoff, sampleRate * 0.49))
        let g = KitMath.tanApprox(Float.pi * fc / sampleRate)
        k = 2 - 1.98 * max(0, min(resonance, 1))
        a1 = 1 / (1 + g * (g + k))
        a2 = g * a1
        a3 = g * a2
    }
    @inline(__always) mutating func tick(_ x: SIMD2<Float>, _ mode: KitSVF.Mode) -> SIMD2<Float> {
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

/// Shapes the additive element draws without a sample, and the sine table the spectral element
/// uses. Made once, read-only.
final class PlatinumTables {
    static let shared = PlatinumTables()
    static let partials = PlatinumSourceData.harmonics
    /// Shape s (1…6), partial k: amplitude and frequency ratio.
    let amp: UnsafeMutablePointer<Float>
    let ratio: UnsafeMutablePointer<Float>
    static let tableSize = 1024
    let cosT: UnsafeMutablePointer<Float>
    let sinT: UnsafeMutablePointer<Float>
    /// The spectral element's synthesis window (Hann at 50 % overlap: the frames sum to 1).
    let hann: UnsafeMutablePointer<Float>
    /// log2(k) for partial k (index k - 1): tilt becomes one exp2 instead of a pow.
    let log2k: UnsafeMutablePointer<Float>

    private init() {
        let K = PlatinumTables.partials
        amp = .allocate(capacity: 7 * K); amp.initialize(repeating: 0, count: 7 * K)
        ratio = .allocate(capacity: 7 * K); ratio.initialize(repeating: 1, count: 7 * K)
        let organ: [Int: Float] = [1: 1, 2: 0.75, 3: 0.55, 4: 0.6, 6: 0.4, 8: 0.45, 10: 0.15, 12: 0.22, 16: 0.25]
        for k in 1...K {
            let f = Float(k)
            for s in 0..<7 { ratio[s * K + k - 1] = f }
            amp[1 * K + k - 1] = 0.63 / f                                         // saw
            amp[2 * K + k - 1] = k % 2 == 1 ? 0.8 / f : 0                          // square
            amp[3 * K + k - 1] = k % 2 == 1 ? 0.8 / (f * f) : 0                    // triangle
            amp[4 * K + k - 1] = (organ[k] ?? 0) * 0.3                              // organ
            amp[5 * K + k - 1] = 0.5 / powf(f, 0.9) * (k % 3 == 0 ? 0.5 : 1)       // bell
            ratio[5 * K + k - 1] = 0.56 * powf(f + 0.8, 1.42)
            amp[6 * K + k - 1] = 0.45 / powf(f, 0.75)                               // glass
            ratio[6 * K + k - 1] = f * (1 + 0.0035 * f * f / 10)
        }
        cosT = .allocate(capacity: PlatinumTables.tableSize); sinT = .allocate(capacity: PlatinumTables.tableSize)
        for i in 0..<PlatinumTables.tableSize {
            let a = 2 * Double.pi * Double(i) / Double(PlatinumTables.tableSize)
            cosT[i] = Float(cos(a)); sinT[i] = Float(sin(a))
        }
        let N = PlatinumSourceData.specSize
        log2k = .allocate(capacity: K)
        for k in 1...K { log2k[k - 1] = log2f(Float(k)) }
        hann = .allocate(capacity: N)
        for i in 0..<N { hann[i] = Float(0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(N))) }
    }
}

/// What every voice reads in one control tick (owned by the synth).
final class PlatinumShared {
    static let tick = 64
    var rate: Float = 48_000
    var bend: Float = 0
    /// Matrix source values for the global sources (indices > lastVoiceSource); the per-voice
    /// ones are filled by each voice.
    let sources: UnsafeMutablePointer<Float>
    /// The global destinations' sums (only those after `lastVoiceDest` are used by the synth).
    var assets: PlatinumAssets?
    /// How many partials each additive element may draw this block (the CPU cap).
    var additiveCap = 96
    var beat: Double = 0
    var perFrame: Double = 0
    /// Seconds the instrument has run: the free-running LFO phase a note joins with RETRIGGER off.
    var seconds: Double = 0
    let tables = PlatinumTables.shared
    let fft = PlatinumFFT(size: PlatinumSourceData.specSize)
    // Work buffers (tick frames each).
    let srcL, srcR, f1L, f1R, f2L, f2R, amp, tmpL, tmpR: UnsafeMutablePointer<Float>
    /// This tick's matrix rows that act inside the voices (source, destination, amount), and
    /// which per-voice sources they read (bit per source): filled once per tick by the synth.
    let rowSrc = UnsafeMutablePointer<Int>.allocate(capacity: Platinum.matrixSlots)
    let rowDst = UnsafeMutablePointer<Int>.allocate(capacity: Platinum.matrixSlots)
    let rowAmt = UnsafeMutablePointer<Float>.allocate(capacity: Platinum.matrixSlots)
    var rowCount = 0
    var readsSource: UInt32 = 0
    /// Additive lane sums (tick frames of eight lanes, left and right).
    let laneL, laneR: UnsafeMutablePointer<SIMD8<Float>>
    /// The rack buses, at the tick's offset: set by the synth before each tick.
    var busL = [UnsafeMutablePointer<Float>](), busR = [UnsafeMutablePointer<Float>]()
    var busBaseL: [UnsafeMutablePointer<Float>] = [], busBaseR: [UnsafeMutablePointer<Float>] = []

    init() {
        sources = .allocate(capacity: Platinum.modSources.count); sources.initialize(repeating: 0, count: Platinum.modSources.count)
        func buf() -> UnsafeMutablePointer<Float> {
            let p = UnsafeMutablePointer<Float>.allocate(capacity: PlatinumShared.tick)
            p.initialize(repeating: 0, count: PlatinumShared.tick)
            return p
        }
        srcL = buf(); srcR = buf(); f1L = buf(); f1R = buf(); f2L = buf(); f2R = buf(); amp = buf(); tmpL = buf(); tmpR = buf()
        laneL = .allocate(capacity: PlatinumShared.tick); laneL.initialize(repeating: .zero, count: PlatinumShared.tick)
        laneR = .allocate(capacity: PlatinumShared.tick); laneR.initialize(repeating: .zero, count: PlatinumShared.tick)
    }
    deinit {
        sources.deallocate(); laneL.deallocate(); laneR.deallocate()
        rowSrc.deallocate(); rowDst.deallocate(); rowAmt.deallocate()
        for p in [srcL, srcR, f1L, f1R, f2L, f2R, amp, tmpL, tmpR] { p.deallocate() }
    }
}

/// xorshift noise, −1…1.
struct PlatinumNoise {
    var s: UInt32 = 0x1234_5678
    @inline(__always) mutating func next() -> Float {
        s ^= s << 13; s ^= s >> 17; s ^= s << 5
        return Float(Int32(bitPattern: s)) * (1 / 2_147_483_648)
    }
    @inline(__always) mutating func bits() -> UInt32 { s ^= s << 13; s ^= s >> 17; s ^= s << 5; return s }
}

struct PlatinumGrain {
    var pos: Double = 0
    var inc: Double = 1
    var age: Int = 0
    var len: Int = 1
    var gl: Float = 0
    var gr: Float = 0
    var active = false
}

/// One source inside one voice.
final class PlatinumSourceVoice {
    static let groups = PlatinumTables.partials / 8
    static let maxGrains = 8
    static let windowSize = 256
    let index: Int
    // smoothed element gains (additive, spectral, granular, sampler, VA) and the source's weight
    var gAdd: Float = 0, gSpec: Float = 0, gGran: Float = 0, gSmp: Float = 0, gVA: Float = 0
    var live = false
    // source filters: filter f (0…2), stage (0, 1), channel (0, 1)
    let filters: UnsafeMutablePointer<PlatinumSVF2>
    // additive
    let phase: UnsafeMutablePointer<SIMD8<Int32>>
    let aL: UnsafeMutablePointer<SIMD8<Float>>
    let aR: UnsafeMutablePointer<SIMD8<Float>>
    let tL: UnsafeMutablePointer<Float>
    let tR: UnsafeMutablePointer<Float>
    let rnd: UnsafeMutablePointer<Float>
    var panPhase: Float = 0
    /// Seconds into the analysed sound (additive + spectral playback), and the pitch correction.
    var aTime: Double = 0
    var correction: Float = 0
    // spectral
    let re: UnsafeMutablePointer<Float>
    let im: UnsafeMutablePointer<Float>
    let ringL: UnsafeMutablePointer<Float>
    let ringR: UnsafeMutablePointer<Float>
    let binPhase: UnsafeMutablePointer<UInt32>
    let blur1: UnsafeMutablePointer<Float>
    let blur2: UnsafeMutablePointer<Float>
    var ringPos = 0
    var hopLeft = 0
    var lastPeak: Float = 0
    // granular
    let grains: UnsafeMutablePointer<PlatinumGrain>
    /// The grain window (`windowSize` + 2 points) and the shape it was drawn for.
    let shapeTable: UnsafeMutablePointer<Float>
    var shapeDrawn: (mode: Int, amount: Float) = (-1, -1)
    var nextGrain = 0
    var scan: Double = 0
    var alternate = false
    // sampler
    var pos: Double = 0
    var dir: Double = 1
    var sampleDone = false
    // VA
    let osc: UnsafeMutablePointer<KitOsc>
    var master: SIMD4<Float> = .zero
    var thick: SIMD4<Float> = .zero
    var noise = PlatinumNoise()

    init(index: Int) {
        self.index = index
        filters = .allocate(capacity: 6); filters.initialize(repeating: PlatinumSVF2(), count: 6)
        let g = PlatinumSourceVoice.groups
        phase = .allocate(capacity: g); phase.initialize(repeating: .zero, count: g)
        aL = .allocate(capacity: g); aL.initialize(repeating: .zero, count: g)
        aR = .allocate(capacity: g); aR.initialize(repeating: .zero, count: g)
        dL = .allocate(capacity: g); dL.initialize(repeating: .zero, count: g)
        dR = .allocate(capacity: g); dR.initialize(repeating: .zero, count: g)
        ratios = .allocate(capacity: g); ratios.initialize(repeating: .zero, count: g)
        let K = PlatinumTables.partials
        tL = .allocate(capacity: K); tL.initialize(repeating: 0, count: K)
        tR = .allocate(capacity: K); tR.initialize(repeating: 0, count: K)
        rnd = .allocate(capacity: K * 2); rnd.initialize(repeating: 0, count: K * 2)
        let N = PlatinumSourceData.specSize, B = PlatinumSourceData.specBins
        re = .allocate(capacity: N); re.initialize(repeating: 0, count: N)
        im = .allocate(capacity: N); im.initialize(repeating: 0, count: N)
        ringL = .allocate(capacity: N); ringL.initialize(repeating: 0, count: N)
        ringR = .allocate(capacity: N); ringR.initialize(repeating: 0, count: N)
        binPhase = .allocate(capacity: N); binPhase.initialize(repeating: 0, count: N)
        blur1 = .allocate(capacity: B); blur1.initialize(repeating: 0, count: B)
        blur2 = .allocate(capacity: B); blur2.initialize(repeating: 0, count: B)
        grains = .allocate(capacity: PlatinumSourceVoice.maxGrains)
        shapeTable = .allocate(capacity: PlatinumSourceVoice.windowSize + 2)
        shapeTable.initialize(repeating: 0, count: PlatinumSourceVoice.windowSize + 2)
        grains.initialize(repeating: PlatinumGrain(), count: PlatinumSourceVoice.maxGrains)
        osc = .allocate(capacity: 4); osc.initialize(repeating: KitOsc(), count: 4)
        noise.s = 0x2545_F491 &+ UInt32(index) &* 977
    }

    deinit {
        filters.deallocate(); phase.deallocate(); aL.deallocate(); aR.deallocate()
        dL.deallocate(); dR.deallocate(); ratios.deallocate()
        tL.deallocate(); tR.deallocate(); rnd.deallocate(); re.deallocate(); im.deallocate()
        ringL.deallocate(); ringR.deallocate(); binPhase.deallocate(); blur1.deallocate(); blur2.deallocate()
        grains.deallocate(); osc.deallocate(); shapeTable.deallocate()
    }

    /// A new note on this source.
    func start(_ v: KitValues, rate: Float, voiceSeed: UInt32, frames sampleFrames: Int) {
        let x = Platinum.src[index]
        self.sampleFrames = sampleFrames
        noise.s = voiceSeed &* 2_654_435_761 &+ UInt32(index + 1) &* 40_503
        if noise.s == 0 { noise.s = 1 }
        for i in 0..<6 { filters[i].reset() }
        for g in 0..<PlatinumSourceVoice.groups { phase[g] = .zero; aL[g] = .zero; aR[g] = .zero }
        for k in 0..<(PlatinumTables.partials * 2) { rnd[k] = noise.next() }
        drawn = PlatinumTables.partials; addLeft = 0; addGroups = 0
        // Partials start at random phases (no click of 96 sines in step).
        for g in 0..<PlatinumSourceVoice.groups {
            var p = SIMD8<Int32>.zero
            for l in 0..<8 { p[l] = Int32(bitPattern: noise.bits()) }
            phase[g] = p
        }
        panPhase = 0; aTime = 0; correction = 0
        let N = PlatinumSourceData.specSize
        for i in 0..<N { ringL[i] = 0; ringR[i] = 0; binPhase[i] = noise.bits() }
        for i in 0..<PlatinumSourceData.specBins { blur1[i] = 0; blur2[i] = 0 }
        ringPos = 0; hopLeft = 0; lastPeak = 0
        for i in 0..<PlatinumSourceVoice.maxGrains { grains[i].active = false }
        nextGrain = 0
        scan = v[x.granPos] / 100
        alternate = false
        // Sampler starts at its region's start (or end, reversed).
        let a = v[x.smpStart] / 100, b = v[x.smpEnd] / 100
        let frames = Double(sampleFrames)
        dir = v.int(x.playMode) == 1 ? -1 : 1
        pos = (dir > 0 ? min(a, b) : max(a, b)) * max(frames - 1, 0)
        sampleDone = false
        // VA unison phases
        let thickMode = v.int(x.uniMode) == 1
        let ph = Float(v[x.phase] / 360)
        for u in 0..<4 {
            let r: Float = thickMode ? abs(noise.next()) : 0
            var p = ph + r + Float(u) * (thickMode ? 0 : 0.0)
            p -= floorf(p)
            osc[u].reset(phase: p)
            master[u] = p
            thick[u] = thickMode ? noise.next() : 0
        }
        // element gains start where they are aimed (a new note fades nothing in)
        gAdd = v.on(x.addOn) ? 1 : 0; gSpec = v.on(x.specOn) ? 1 : 0; gGran = v.on(x.granOn) ? 1 : 0
        gSmp = v.on(x.smpOn) ? 1 : 0; gVA = v.on(x.vaOn) ? 1 : 0
        live = true
    }

    /// Frames in this source's sample (0 when none).
    var sampleFrames = 0

    // MARK: Render

    /// Renders this source for `n` frames into `outL/outR` (cleared here). `pitch` = the voice's
    /// note in semitones with bend, glide, unison and pitch modulation; `mods` the voice's
    /// destination sums. Returns false when the source made no sound this tick.
    func render(_ v: KitValues, _ sh: PlatinumShared, data: PlatinumSourceData?, n: Int, note: Float, pitch: Float,
                velocity: Float, held: Bool, mods: UnsafeMutablePointer<Float>, outL: UnsafeMutablePointer<Float>,
                outR: UnsafeMutablePointer<Float>) -> Bool {
        let x = Platinum.src[index]
        for i in 0..<n { outL[i] = 0; outR[i] = 0 }
        let rate = sh.rate
        sampleFrames = data?.sample.frames ?? 0
        let step = Float(n) / (0.006 * rate)        // element fades: 6 ms
        @inline(__always) func glide(_ g: inout Float, _ on: Bool) { g = on ? min(1, g + step) : max(0, g - step) }
        let hasSample = data != nil
        let analysed = data?.analysed ?? false
        let addShape = v.int(x.addShape)
        let addAvailable = addShape != 0 || analysed
        glide(&gAdd, v.on(x.addOn) && addAvailable)
        glide(&gSpec, v.on(x.specOn) && analysed)
        glide(&gGran, v.on(x.granOn) && hasSample)
        glide(&gSmp, v.on(x.smpOn) && hasSample && !sampleDone)
        glide(&gVA, v.on(x.vaOn))
        var sounded = false
        let tune = Float(v[x.tune]) + Float(v[x.fine]) / 100
        // The analysed pitch line (semitones off the detected pitch) and the pitch element's
        // correction of it. Additive rebuilds the pitch from the line, so it gets both; spectral
        // frames already carry the line, so they get only the correction.
        var raw: Float = 0
        if let data, analysed {
            let hf = Float(aTime * Double(rate) / Double(data.harmHop))
            raw = data.contour[min(max(Int(hf), 0), data.harmFrames - 1)]
        }
        var target = raw
        if analysed && v.on(x.pitchOn) {
            let amount = Float(v[x.pitchAmount]) / 100
            var nearest = raw.rounded()
            if v.int(x.pitchMode) == 1 {
                // Nearest lit note of the scale (absolute pitch classes).
                let mask = v.int(x.pitchMask)
                let absolute = note + tune + raw
                var best: Float = 99
                for o in -6...6 {
                    let p = (absolute.rounded() + Float(o))
                    let pc = ((Int(p) % 12) + 12) % 12
                    if mask & (1 << pc) != 0 && abs(p - absolute) < abs(best) { best = p - absolute }
                }
                nearest = best == 99 ? raw : raw + best
            }
            target = raw + (nearest - raw) * amount
        }
        // Speed only matters while correcting; switching the element off lets go in 50 ms.
        let speed = v.on(x.pitchOn) ? Float(v[x.pitchSpeed]) / 100 : 0.8
        let coef = speed >= 0.999 ? 1 : 1 - expf(-Float(n) / (rate * (0.002 + (1 - speed) * 0.25)))
        correction += ((target - raw) - correction) * coef
        let contour = raw + correction
        let formOn = v.on(x.formOn) && (gAdd > 0 || gSpec > 0)
        if gAdd > 0 { additive(v, sh, data: data, n: n, note: note, pitch: pitch + tune, contour: contour, formOn: formOn, outL: outL, outR: outR); sounded = true }
        if gSpec > 0, let data { spectral(v, sh, data: data, n: n, pitch: pitch + tune, contour: correction, formOn: formOn, outL: outL, outR: outR); sounded = true }
        if gGran > 0, let data { granular(v, sh, data: data, n: n, pitch: pitch + tune, mods: mods, outL: outL, outR: outR); sounded = true }
        if gSmp > 0, let data { sampler(v, sh, data: data, n: n, pitch: pitch + tune, velocity: velocity, held: held, outL: outL, outR: outR); sounded = true }
        if gVA > 0 { va(v, sh, n: n, pitch: pitch + tune, mods: mods, outL: outL, outR: outR); sounded = true }
        aTime += Double(n) / Double(rate)
        guard sounded else { return false }
        filter(v, sh, n: n, cutMod: mods[Platinum.Dest.srcCutoff], outL: outL, outR: outR)
        return true
    }

    // MARK: Source filters

    private func filter(_ v: KitValues, _ sh: PlatinumShared, n: Int, cutMod: Float, outL: UnsafeMutablePointer<Float>, outR: UnsafeMutablePointer<Float>) {
        let x = Platinum.src[index]
        guard v.on(x.sfOn) else { return }
        let parallel = v.int(x.sfRouting) == 1
        var count = 0
        for f in 0..<3 where v.on(x.filter(f).on) { count += 1 }
        guard count > 0 else { return }
        let rate = sh.rate
        if parallel {
            for i in 0..<n { sh.tmpL[i] = 0; sh.tmpR[i] = 0 }
        }
        let g = 1 / Float(count)
        for f in 0..<3 {
            let fx = x.filter(f)
            guard v.on(fx.on) else { continue }
            let cut = Float(v[fx.cut]) * exp2f(cutMod * 5)
            let res = Float(v[fx.res]) / 100
            let base = filters + f * 2
            if parallel {
                for i in 0..<n { sh.f1L[i] = outL[i]; sh.f1R[i] = outR[i] }
                PlatinumVoice.runFilter(base, type: v.int(fx.type), cut: cut, res: res, rate: rate, sh.f1L, sh.f1R, n)
                for i in 0..<n { sh.tmpL[i] += sh.f1L[i] * g; sh.tmpR[i] += sh.f1R[i] * g }
            } else {
                PlatinumVoice.runFilter(base, type: v.int(fx.type), cut: cut, res: res, rate: rate, outL, outR, n)
            }
        }
        if parallel { for i in 0..<n { outL[i] = sh.tmpL[i]; outR[i] = sh.tmpR[i] } }
    }

    // MARK: Additive

    private func additive(_ v: KitValues, _ sh: PlatinumShared, data: PlatinumSourceData?, n: Int, note: Float, pitch: Float, contour: Float,
                          formOn: Bool, outL: UnsafeMutablePointer<Float>, outR: UnsafeMutablePointer<Float>) {
        let x = Platinum.src[index]
        let rate = sh.rate
        let shape = v.int(x.addShape)
        let K = PlatinumTables.partials
        let tables = sh.tables
        // Fundamental: analysed sounds keep their own pitch at the root key; drawn shapes play the key.
        var f0: Float
        var frame: Float = 0
        let analysedShape = shape == 0
        if analysedShape, let data, data.analysed {
            let root = Float(v[x.root])
            let hz = data.detectedHz > 0 ? data.detectedHz : KitMath.midiHz(root)
            f0 = hz * exp2f((pitch - root + contour) / 12)
            frame = Float(aTime * Double(rate) / Double(data.harmHop))
        } else {
            f0 = KitMath.midiHz(pitch)
        }
        // How many partials (the CPU cap and Nyquist).
        var count = min(v.int(x.partials), sh.additiveCap, K)
        count = max(1, count)
        let nyq = rate * 0.45
        // Amplitude shaping knobs.
        let ampOn = v.on(x.ampOn), comb = v.int(x.ampMode) == 1
        let fund = Float(v[x.fund]) / 50, oct = Float(v[x.oct]) / 100, oe = Float(v[x.oddEven]) / 100, fifths = Float(v[x.fifths]) / 100
        let tilt = max(-1, min(1, Float(v[x.sym]) / 100 + modsTilt))
        let pvar = Float(v[x.pvar]) / 100
        let complex = v.int(x.addWave) == 1
        let pitchOn = v.on(x.addPitchOn), pMode = v.int(x.addPitchMode), pAmt = Float(v[x.pAmount]) / 100
        let pFrom = v.int(x.pPartial), tuned = v.on(x.pTuned)
        let panOn = v.on(x.panOn), panMode = v.int(x.panMode), panAmt = Float(v[x.panAmount]) / 100
        let ramp = Float(v[x.ramp]) / 100, cycles = Float(v[x.cycles])
        panPhase += Float(v[x.panRate]) * Float(n) / rate
        if panPhase >= 1 { panPhase -= floorf(panPhase) }
        let gain = gAdd * KitMath.dbGain(Float(v[x.addVol]))
        // Formant
        let formMode = v.int(x.formMode)
        let formRatio = exp2f(Float(v[x.formShift]) / 12) * Float(v[x.formCenter]) / 940
        let formSize = Float(v[x.formSize]) / 100, vowel = Float(v[x.formSelect])
        let specFrame: Float = data.map { Float(aTime * Double(rate) / Double($0.specHop)) } ?? 0
        let useAnalysed = analysedShape && (data?.analysed ?? false)
        var fi = 0, ft: Float = 0
        if useAnalysed, let data {
            fi = min(max(Int(frame), 0), data.harmFrames - 1)
            ft = fi + 1 < data.harmFrames ? min(max(frame - Float(fi), 0), 1) : 0
        }
        let origF0: Float = {
            guard useAnalysed, let data, data.detectedHz > 0 else { return f0 }
            return data.detectedHz * exp2f(data.contour[fi] / 12)
        }()
        func partialTargets(_ count: Int) {
            let s = max(0, min(6, shape))
            // Partials past `count` only need silencing once (their groups then stop drawing).
            let last = min(K, max(count, drawn))
            drawn = count
            for k in 1...last {
                var a: Float = 0
                var ratio = Float(k)
                if k <= count {
                    if useAnalysed, let data {
                        let row = data.harm + fi * K
                        let next = ft > 0 ? data.harm + (fi + 1) * K : row
                        a = row[k - 1] + (next[k - 1] - row[k - 1]) * ft
                    } else {
                        a = tables.amp[s * K + k - 1]
                        ratio = tables.ratio[s * K + k - 1]
                    }
                    if ampOn {
                        let kf = Float(k)
                        if comb {
                            let spacing = 2 + (oct + 1) * 4
                            let c = 0.5 + 0.5 * cosf(2 * .pi * (kf / spacing + fifths * 0.5))
                            a *= 1 - min(1, fund * 0.5) * (1 - c)
                        } else {
                            if k == 1 { a *= fund }
                            if k > 1 && k & (k - 1) == 0 { a *= max(0, 1 + oct) }
                            if k % 2 == 0 { a *= 1 - max(0, oe) } else if k > 1 { a *= 1 + min(0, oe) }
                            if k % 3 == 0 { a *= max(0, 1 + fifths) }
                        }
                    }
                    if tilt != 0 && k > 1 { a *= exp2f(tilt * tables.log2k[k - 1]) }
                    if pvar > 0 { a *= max(0, 1 + pvar * rnd[k - 1]) }
                    if pitchOn && k >= pFrom && !(tuned && k == 1) {
                        switch pMode {
                        case 0: ratio *= exp2f((k % 2 == 0 ? 1 : -1) * pAmt * 0.3 / 12)
                        case 1: ratio *= powf(Float(k), pAmt * 0.06)
                        default: ratio += pAmt * 0.5
                        }
                    }
                    if complex { ratio *= exp2f(rnd[K + k - 1] * 0.04 / 12) }
                }
                let hz = f0 * ratio
                if hz > nyq || a <= 0 { a = 0 }
                else if hz > nyq * 0.85 { a *= (nyq - hz) / (nyq * 0.15) }
                if formOn && a > 0 {
                    if formMode == 1, let data, data.analysed {
                        // Keep the analysed sound's envelope where it was, shifted by the knobs.
                        let src = data.envelope(useAnalysed ? origF0 * Float(k) : hz, frame: specFrame)
                        let dst = data.envelope(hz / formRatio, frame: specFrame)
                        a *= min(8, dst / max(src, 1e-6))
                    } else if formMode == 0 {
                        a *= 1 - formSize + formSize * PlatinumVoice.vowel(hz / formRatio, select: vowel) * 1.6
                    }
                }
                a *= gain
                var l = a * 0.7071, r = a * 0.7071
                if panOn {
                    let kf = Float(k) / Float(max(count, 1))
                    let reach = 1 - ramp + ramp * kf
                    var p: Float
                    switch panMode {
                    case 0: p = KitMath.fastSin((kf * cycles + panPhase).truncatingRemainder(dividingBy: 1))
                    case 1: p = k % 2 == 0 ? 1 : -1
                    default: p = KitMath.fastSin((panPhase + kf * cycles * 0.25).truncatingRemainder(dividingBy: 1))
                    }
                    p *= panAmt * reach
                    let g = PlatinumVoice.pan(p)
                    l = a * g.0; r = a * g.1
                }
                tL[k - 1] = l; tR[k - 1] = r
                // frequency against the fundamental, for the per-tick phase increments
                let g = (k - 1) >> 3, lane = (k - 1) & 7
                ratios[g][lane] = a > 0 ? hz / f0 : 0
            }
        }
        // Phase increments follow the pitch every tick; partial levels are recomputed once per
        // control frame (`addFrame` samples) and ramp across it.
        let toInc = SIMD8<Float>(repeating: min(f0, nyq) > 0 ? f0 / rate * 4_294_967_296 : 0)
        let incTop = SIMD8<Float>(repeating: nyq / rate * 4_294_967_296)
        let scale = SIMD8<Float>(repeating: 1 / 2_147_483_648)
        let c1 = SIMD8<Float>(repeating: 0.775), c2 = SIMD8<Float>(repeating: 0.225), four = SIMD8<Float>(repeating: 4), one = SIMD8<Float>(repeating: 1)
        let accL = sh.laneL, accR = sh.laneR
        for i in 0..<n { accL[i] = .zero; accR[i] = .zero }
        var done = 0
        while done < n {
            if addLeft <= 0 {
                partialTargets(count)
                addLeft = PlatinumSourceVoice.addFrame
                let inv = 1 / Float(addLeft)
                addGroups = 0
                for g in 0..<PlatinumSourceVoice.groups {
                    var targetL = SIMD8<Float>.zero, targetR = SIMD8<Float>.zero
                    for l in 0..<8 { targetL[l] = tL[g * 8 + l]; targetR[l] = tR[g * 8 + l] }
                    dL[g] = (targetL - aL[g]) * inv; dR[g] = (targetR - aR[g]) * inv
                    if targetL != .zero || targetR != .zero || aL[g] != .zero || aR[g] != .zero { addGroups = g + 1 }
                }
            }
            let m = min(n - done, addLeft)
            for g in 0..<addGroups {
                let incF = pointwiseMinFloat(ratios[g] * toInc, incTop)
                var dp = SIMD8<Int32>()
                for l in 0..<8 { dp[l] = Int32(truncatingIfNeeded: Int64(incF[l])) }   // (the generic SIMD conversion isn't inlined)
                var ph = phase[g]
                var al = aL[g], ar = aR[g]
                let dl = dL[g], dr = dR[g]
                for i in done..<(done + m) {
                    ph &+= dp
                    let xx = SIMD8<Float>(ph) * scale
                    let y = four * xx * (one - PlatinumSourceVoice.magnitude(xx))
                    let sv = y * (c1 + c2 * PlatinumSourceVoice.magnitude(y))
                    accL[i] += sv * al
                    accR[i] += sv * ar
                    al += dl; ar += dr
                }
                phase[g] = ph; aL[g] = al; aR[g] = ar
            }
            addLeft -= m
            if addLeft == 0 {
                // land exactly on the targets (no drift from the ramps)
                for g in 0..<PlatinumSourceVoice.groups {
                    for l in 0..<8 { aL[g][l] = tL[g * 8 + l]; aR[g][l] = tR[g * 8 + l] }
                }
            }
            done += m
        }
        if addGroups > 0 { for i in 0..<n { outL[i] += accL[i].sum(); outR[i] += accR[i].sum() } }
    }

    /// Elementwise minimum without the generic (uninlined) path.
    @inline(__always) private func pointwiseMinFloat(_ a: SIMD8<Float>, _ b: SIMD8<Float>) -> SIMD8<Float> {
        a.replacing(with: b, where: a .> b)
    }

    /// |x| per lane by clearing the sign bits (the generic `pointwiseMax` isn't inlined).
    @inline(__always) static func magnitude(_ x: SIMD8<Float>) -> SIMD8<Float> {
        unsafeBitCast(unsafeBitCast(x, to: SIMD8<UInt32>.self) & SIMD8<UInt32>(repeating: 0x7FFF_FFFF), to: SIMD8<Float>.self)
    }

    /// Additive tilt modulation for this tick (set by the voice before render).
    var modsTilt: Float = 0
    /// Partials the additive element computed last frame.
    var drawn = PlatinumTables.partials
    /// Additive control frames: samples left in this one, its level ramps, the groups it draws.
    static let addFrame = 128
    var addLeft = 0
    var addGroups = 0
    let dL: UnsafeMutablePointer<SIMD8<Float>>
    let dR: UnsafeMutablePointer<SIMD8<Float>>
    /// Each partial's frequency against the fundamental (0 = silent), set once per frame.
    let ratios: UnsafeMutablePointer<SIMD8<Float>>

    // MARK: Spectral

    private func spectral(_ v: KitValues, _ sh: PlatinumShared, data: PlatinumSourceData, n: Int, pitch: Float, contour: Float,
                          formOn: Bool, outL: UnsafeMutablePointer<Float>, outR: UnsafeMutablePointer<Float>) {
        let x = Platinum.src[index]
        let N = PlatinumSourceData.specSize, half = N / 2, hop = N / 2
        let gain = gSpec * KitMath.dbGain(Float(v[x.specVol]))
        var done = 0
        while done < n {
            if hopLeft == 0 {
                spectralFrame(v, sh, data: data, pitch: pitch, contour: contour, formOn: formOn)
                hopLeft = hop
            }
            let m = min(n - done, hopLeft)
            for i in 0..<m {
                let p = (ringPos + i) & (N - 1)
                outL[done + i] += ringL[p] * gain; outR[done + i] += ringR[p] * gain
                ringL[p] = 0; ringR[p] = 0
            }
            ringPos = (ringPos + m) & (N - 1)
            hopLeft -= m
            done += m
        }
        _ = half
    }

    private func spectralFrame(_ v: KitValues, _ sh: PlatinumShared, data: PlatinumSourceData, pitch: Float, contour: Float, formOn: Bool) {
        let x = Platinum.src[index]
        let N = PlatinumSourceData.specSize, half = N / 2, B = PlatinumSourceData.specBins
        let rate = sh.rate
        let noiseMode = v.int(x.specMode) == 1
        let root = Float(v[x.root])
        let r = noiseMode ? 1 : exp2f((pitch - root + contour) / 12)
        let binHz = rate / Float(N)
        let lowBin = Float(v[x.lowCut]) / binHz, highBin = Float(v[x.highCut]) / binHz
        let pos = Float(aTime * Double(rate) / Double(data.specHop))
        let fi = min(max(Int(pos), 0), data.specFrames - 1)
        let ft = fi + 1 < data.specFrames ? min(max(pos - Float(fi), 0), 1) : 0
        let rowA = data.spec + fi * B, rowB = ft > 0 ? data.spec + (fi + 1) * B : rowA
        let formMode = v.int(x.formMode)
        let formRatio = exp2f(Float(v[x.formShift]) / 12) * Float(v[x.formCenter]) / 940
        let formSize = Float(v[x.formSize]) / 100, vowel = Float(v[x.formSelect])
        // Spectral FX: two slots, each a type with mix, length, variance and gate.
        let hopSec = Float(N / 2) / rate
        var peak: Float = 0
        let gate1 = Float(v[Platinum.specFX[index].gate1]) / 100, gate2 = Float(v[Platinum.specFX[index].gate2]) / 100
        let fx = Platinum.specFX[index]
        let t1 = v.on(fx.on1) ? v.int(fx.type1) : 0, t2 = v.on(fx.on2) ? v.int(fx.type2) : 0
        let mix1 = Float(v[fx.mix1]) / 100, mix2 = Float(v[fx.mix2]) / 100
        let len1 = Float(v[fx.len1]) / 1000, len2 = Float(v[fx.len2]) / 1000
        let var1 = Float(v[fx.var1]) / 100, var2 = Float(v[fx.var2]) / 100
        let k1 = 1 - expf(-hopSec / max(len1, 0.001)), k2 = 1 - expf(-hopSec / max(len2, 0.001))
        let frozen1 = Float(aTime) > len1, frozen2 = Float(aTime) > len2
        let gateLevel = lastPeak
        let tc = sh.tables.cosT, ts = sh.tables.sinT
        let shift = UInt32(32 - 10)
        for j in 0..<N { re[j] = 0; im[j] = 0 }
        var rng = noise
        defer { noise = rng }
        for j in 1..<half {
            let fj = Float(j)
            if fj < lowBin || fj > highBin { continue }
            let src = fj / r
            guard src < Float(half - 1) else { continue }
            let b0 = Int(src), bt = src - Float(b0)
            let a0 = rowA[b0] + (rowA[b0 + 1] - rowA[b0]) * bt
            let a1 = rowB[b0] + (rowB[b0 + 1] - rowB[b0]) * bt
            var m = a0 + (a1 - a0) * ft
            if formOn {
                let hz = fj * binHz
                if formMode == 1 {
                    let e0 = data.envelope(src * binHz, frame: pos), e1 = data.envelope(hz / formRatio, frame: pos)
                    m *= min(8, e1 / max(e0, 1e-6))
                } else {
                    m *= 1 - formSize + formSize * PlatinumVoice.vowel(hz / formRatio, select: vowel) * 1.6
                }
            }
            m = PlatinumSourceVoice.specFX(t1, m, &blur1[j], mix: mix1, k: k1, frozen: frozen1, variance: var1, noise: &rng)
            m = PlatinumSourceVoice.specFX(t2, m, &blur2[j], mix: mix2, k: k2, frozen: frozen2, variance: var2, noise: &rng)
            if (gate1 > 0 && t1 != 0 && m < gate1 * gateLevel) || (gate2 > 0 && t2 != 0 && m < gate2 * gateLevel) { m = 0 }
            peak = max(peak, m)
            if noiseMode {
                let a = m * Float(N) * 0.7071 * 0.5774   // random phases: overlapping frames add in power (Σw² = 0.75)
                let p1 = Int(rng.bits() >> shift), p2 = Int(rng.bits() >> shift)
                re[j] = a * tc[p1]; im[j] = a * ts[p1]
                re[N - j] = a * tc[p2]; im[N - j] = a * ts[p2]
            } else {
                binPhase[j] &+= UInt32(j & 1) << 31   // j × π per half-frame hop
                let p = Int(binPhase[j] >> shift)
                let a = m * Float(N) * 0.5
                re[j] = a * tc[p]; im[j] = a * ts[p]
            }
        }
        lastPeak = peak
        sh.fft.transform(re, im, inverse: true)
        // Hann window, 50 % overlap (sums to 1).
        let w = sh.tables.hann
        for i in 0..<N {
            let p = (ringPos + i) & (N - 1)
            ringL[p] += re[i] * w[i]; ringR[p] += im[i] * w[i]
        }
    }

    @inline(__always) static func specFX(_ type: Int, _ m: Float, _ state: inout Float, mix: Float, k: Float, frozen: Bool,
                                         variance: Float, noise: inout PlatinumNoise) -> Float {
        switch type {
        case 1: // Blur: magnitudes smeared over Length
            state += (m - state) * k
            return (m + (state - m) * mix) * (1 + variance * noise.next())
        case 2: // Freeze: hold what played up to Length
            if !frozen { state = m }
            return (m + (state - m) * mix) * (1 + variance * noise.next())
        case 3: // Scatter: random magnitudes, Length sets how fast they move
            state += (abs(noise.next()) * 2 - state) * k
            return m * (1 - mix + mix * state) * (1 + variance * noise.next())
        default:
            return m
        }
    }

    // MARK: Granular

    private func granular(_ v: KitValues, _ sh: PlatinumShared, data: PlatinumSourceData, n: Int, pitch: Float,
                          mods: UnsafeMutablePointer<Float>, outL: UnsafeMutablePointer<Float>, outR: UnsafeMutablePointer<Float>) {
        let x = Platinum.src[index]
        let s = data.sample
        guard s.frames > 64 else { return }
        let rate = Double(sh.rate)
        let frames = Double(s.frames)
        let size = max(0.005, min(1, v[x.granSize] / 1000 * exp2(Double(mods[Platinum.Dest.grainSize]) * 3)))
        let density = max(0.25, min(8, v[x.granDensity] * exp2(Double(mods[Platinum.Dest.grainDensity]) * 3)))
        let lenFrames = max(16, Int(size * rate))
        let interval = max(1, Int(Double(lenFrames) / density))
        let timeOn = v.on(x.timeOn), mode = timeOn ? v.int(x.timeMode) : 0
        let jitter = timeOn ? v[x.jitter] / 100 : 0
        let center = max(0, min(1, v[x.granPos] / 100 + Double(mods[Platinum.Dest.grainPos])))
        if mode == 1 {
            scan += v[x.stretch] / 100 * Double(n) / frames
            scan -= floor(scan)
        }
        let root = Float(v[x.root])
        let keyFixed = v.on(x.keyOn) && v.int(x.keyMode) == 1
        let ratio = Double(exp2f(((keyFixed ? 0 : pitch - root)) / 12))
        let shapeOn = v.on(x.shapeOn), shapeMode = shapeOn ? v.int(x.shapeMode) : 0
        let shapeAmt = shapeOn ? Float(v[x.shape]) / 100 : 0.5
        let random = shapeOn ? Float(v[x.random]) / 100 : 0
        let stereoOn = v.on(x.stereoOn)
        let pan = stereoOn ? Float(v[x.granPan]) : 0, spread = stereoOn ? Float(v[x.granSpread]) / 100 : 0
        let alt = v.int(x.stereoMode) == 1
        let gain = gGran * KitMath.dbGain(Float(v[x.granVol])) / Float(max(1, min(density, 4))).squareRoot()
        // The grain window as a table, redrawn only when its shape changes.
        if shapeMode != shapeDrawn.mode || shapeAmt != shapeDrawn.amount {
            shapeDrawn = (shapeMode, shapeAmt)
            let size = PlatinumSourceVoice.windowSize
            for k in 0...size { shapeTable[k] = PlatinumSourceVoice.window(Float(k) / Float(size), mode: shapeMode, amount: shapeAmt) }
            shapeTable[size + 1] = 0
        }
        var i = 0
        while i < n {
            if nextGrain <= 0 {
                nextGrain = interval
                // start a grain in a free slot
                for g in 0..<PlatinumSourceVoice.maxGrains where !grains[g].active {
                    var c: Double
                    switch mode {
                    case 1: c = scan
                    case 2: c = Double(abs(noise.next()))
                    default: c = center
                    }
                    c += Double(noise.next()) * jitter * 0.2
                    c = max(0, min(1, c))
                    let semis = random * random * 12 * noise.next()
                    let inc = ratio * Double(exp2f(semis / 12))
                    // Every read of the grain stays inside frames 1 … frames − 3 (the unchecked cubic read).
                    var start = max(1, c * (frames - 1))
                    if start + Double(lenFrames) * inc >= frames - 3 { start = max(1, frames - 3 - Double(lenFrames) * inc) }
                    var p = pan + (alt ? (alternate ? spread : -spread) : spread * noise.next())
                    alternate.toggle()
                    p = max(-1, min(1, p))
                    let pg = PlatinumVoice.pan(p)
                    grains[g] = PlatinumGrain(pos: start, inc: inc, age: 0, len: lenFrames, gl: pg.0 * gain, gr: pg.1 * gain, active: true)
                    break
                }
            }
            let m = min(n - i, max(1, nextGrain))
            for g in 0..<PlatinumSourceVoice.maxGrains where grains[g].active {
                var gr = grains[g]
                let step = Float(PlatinumSourceVoice.windowSize) / Float(gr.len)
                let run = min(m, gr.len - gr.age)
                var t = Float(gr.age) * step
                var pos = gr.pos
                let gl = gr.gl, grr = gr.gr, inc = gr.inc
                let table = shapeTable
                let sl = s.left, sr = s.right
                let safe = pos >= 1 && pos + Double(run) * inc < frames - 3
                for k in 0..<run {
                    let wi = Int(t), wf = t - Float(wi)
                    let w = table[wi] + (table[wi + 1] - table[wi]) * wf
                    let l: Float, r: Float
                    if safe {
                        let j = Int(pos)
                        let f = Float(pos - Double(j))
                        let y = PlatinumSourceVoice.cubic2(sl + j, sr + j, f)
                        l = y[0]; r = y[1]
                    } else {
                        (l, r) = s.read(pos)
                    }
                    outL[i + k] += l * (w * gl); outR[i + k] += r * (w * grr)
                    pos += inc
                    t += step
                }
                gr.pos = pos
                gr.age += run
                if gr.age >= gr.len { gr.active = false }
                grains[g] = gr
            }
            nextGrain -= m
            i += m
        }
    }

    /// Cubic (Catmull-Rom) read between [0] and [1] of both channels at once; [-1] … [2] must exist.
    @inline(__always) static func cubic2(_ l: UnsafePointer<Float>, _ r: UnsafePointer<Float>, _ f: Float) -> SIMD2<Float> {
        let xm1 = SIMD2(l[-1], r[-1]), x0 = SIMD2(l[0], r[0]), x1 = SIMD2(l[1], r[1]), x2 = SIMD2(l[2], r[2])
        let c1 = 0.5 * (x1 - xm1), c2 = xm1 - 2.5 * x0 + 2 * x1 - 0.5 * x2, c3 = 0.5 * (x2 - xm1) + 1.5 * (x0 - x1)
        return ((c3 * f + c2) * f + c1) * f + x0
    }

    @inline(__always) static func window(_ t: Float, mode: Int, amount: Float) -> Float {
        switch mode {
        case 1: // flat top: `amount` of the grain at full level
            let edge = max(0.02, (1 - amount) * 0.5)
            if t < edge { let h = KitMath.fastSin(t / edge * 0.25); return h * h }
            if t > 1 - edge { let h = KitMath.fastSin((1 - t) / edge * 0.25); return h * h }
            return 1
        case 2: // ramp: attack takes `amount` of the grain
            let a = max(0.02, min(0.98, amount))
            return t < a ? t / a : (1 - t) / (1 - a)
        default: // smooth bell; `amount` narrows it
            let h = KitMath.fastSin(t * 0.5)
            let w = h * h
            return amount > 0.5 ? powf(w, 1 + (amount - 0.5) * 4) : w
        }
    }

    // MARK: Sampler

    private func sampler(_ v: KitValues, _ sh: PlatinumShared, data: PlatinumSourceData, n: Int, pitch: Float, velocity: Float, held: Bool,
                         outL: UnsafeMutablePointer<Float>, outR: UnsafeMutablePointer<Float>) {
        let x = Platinum.src[index]
        let s = data.sample
        let frames = Double(s.frames)
        guard frames > 4, v.on(x.playOn) else { return }
        let root = Float(v[x.root])
        let keyed = !(v.on(x.keyOn) && v.int(x.keyMode) == 1)
        let semis = (keyed ? pitch - root : 0) + Float(v[x.smpTune]) + Float(v[x.smpFine]) / 100
        let inc = Double(exp2f(semis / 12)) * v[x.speed] / 100
        var a = v[x.smpStart] / 100 * (frames - 2), b = v[x.smpEnd] / 100 * (frames - 2)
        if a > b { swap(&a, &b) }
        b = max(b, a + 2)
        let loopOn = v.on(x.loopOn)
        let loopActive = loopOn && (v.int(x.loopMode) == 1 || held)
        var la = v[x.loopStart] / 100 * (frames - 2), lb = v[x.loopEnd] / 100 * (frames - 2)
        if la > lb { swap(&la, &lb) }
        la = max(a, la); lb = min(b, max(lb, la + 64))
        let loopLen = lb - la
        let xf = min(loopLen * 0.5, v[x.xfade] / 1000 * Double(sh.rate))
        let mode = v.int(x.playMode)
        let gain = gSmp * KitMath.dbGain(Float(v[x.smpVol])) * kitVelocity(velocity, Float(v[x.smpVel]) / 100)
        for i in 0..<n {
            if sampleDone { break }
            var (l, r) = s.read(pos)
            if loopActive && dir > 0 && xf > 1 && pos > lb - xf {
                // crossfade the loop's end into the stretch before its start
                let t = Float((pos - (lb - xf)) / xf)
                let (l2, r2) = s.read(pos - loopLen)
                l += (l2 - l) * t; r += (r2 - r) * t
            }
            outL[i] += l * gain; outR[i] += r * gain
            pos += inc * dir
            if loopActive {
                if mode == 2 {
                    if pos >= lb { pos = lb - (pos - lb); dir = -1 } else if pos <= la && dir < 0 { pos = la + (la - pos); dir = 1 }
                } else if dir > 0 && pos >= lb { pos -= loopLen } else if dir < 0 && pos <= la { pos += loopLen }
            } else if mode == 2 {
                if pos >= b { pos = b - (pos - b); dir = -1 } else if pos <= a && dir < 0 { sampleDone = true }
            } else if pos >= b || pos <= a && dir < 0 {
                sampleDone = true
            }
        }
    }

    // MARK: VA

    private func va(_ v: KitValues, _ sh: PlatinumShared, n: Int, pitch: Float, mods: UnsafeMutablePointer<Float>,
                    outL: UnsafeMutablePointer<Float>, outR: UnsafeMutablePointer<Float>) {
        let x = Platinum.src[index]
        guard v.on(x.oscOn) else { return }
        let rate = sh.rate
        let wave = v.int(x.wave)
        let sym = max(0.02, min(0.98, Float(v[x.vaSym]) / 100 + mods[Platinum.Dest.vaSym] * 0.5))
        let syncAmt = Float(v[x.sync]) / 100
        let base = pitch + Float(v[x.coarse]) + Float(v[x.vaFine]) / 100
        let uni = v.on(x.uniOn) ? max(1, min(4, v.int(x.uniVoices))) : 1
        let detune = Float(v[x.uniDetune]) / 100
        let uSpread = v.on(x.uniOn) ? Float(v[x.uniSpread]) / 100 : 0
        let outOn = v.on(x.outOn)
        let mono = outOn && v.int(x.outMode) == 1
        let pan = outOn ? Float(v[x.vaPan]) : 0, width = outOn ? Float(v[x.width]) / 100 : 1
        let gain = gVA * KitMath.dbGain(Float(v[x.vaVol])) / Float(uni).squareRoot()
        let shape: KitOsc.Shape = wave == 0 ? .saw : wave == 1 ? .square : wave == 2 ? .pulse : wave == 3 ? .triangle : .sine
        let asym = (sym - 0.5) * 2
        for u in 0..<uni {
            let spreadPos: Float = uni == 1 ? 0 : Float(u) / Float(uni - 1) * 2 - 1
            let cents = spreadPos * detune * 0.5 + thick[u] * detune * 0.5
            let hz = KitMath.midiHz(base + cents)
            let incMaster = min(hz / rate, 0.45)
            let incSlave = min(incMaster * (1 + syncAmt * 3), 0.45)
            var p = pan + (mono ? 0 : spreadPos * uSpread * width)
            p = max(-1, min(1, p))
            let pg = PlatinumVoice.pan(p)
            let gl = gain * pg.0, gr = gain * pg.1
            if wave == 5 {
                var rng = noise
                for i in 0..<n { let y = rng.next() * 0.6; outL[i] += y * gl; outR[i] += y * gr }
                noise = rng
                continue
            }
            // One loop per shape, so each inlines its own oscillator with no per-sample switch.
            let bend: Float = shape != .pulse ? asym * 0.6 : 0
            var m = master[u]
            switch shape {
            case .saw: osc[u].fill(.saw, n, incMaster, incSlave, sym, syncAmt > 0, bend, &m, gl, gr, outL, outR)
            case .square: osc[u].fill(.square, n, incMaster, incSlave, sym, syncAmt > 0, bend, &m, gl, gr, outL, outR)
            case .pulse: osc[u].fill(.pulse, n, incMaster, incSlave, sym, syncAmt > 0, bend, &m, gl, gr, outL, outR)
            case .triangle: osc[u].fill(.triangle, n, incMaster, incSlave, sym, syncAmt > 0, bend, &m, gl, gr, outL, outR)
            case .sine: osc[u].fill(.sine, n, incMaster, incSlave, sym, syncAmt > 0, bend, &m, gl, gr, outL, outR)
            }
            master[u] = m
        }
    }
}

extension KitOsc {
    /// `n` samples of `shape` added into the outputs at `gl` / `gr`, hard-synced to a master
    /// phase `m` when `synced`, with the symmetry bend (`bend` × (y² − ½)). Called with a
    /// constant shape so each copy inlines without a per-sample switch.
    @inline(__always) mutating func fill(_ shape: Shape, _ n: Int, _ incMaster: Float, _ incSlave: Float, _ width: Float,
                                         _ synced: Bool, _ bend: Float, _ m: inout Float, _ gl: Float, _ gr: Float,
                                         _ outL: UnsafeMutablePointer<Float>, _ outR: UnsafeMutablePointer<Float>) {
        for i in 0..<n {
            if synced {
                m += incMaster
                if m >= 1 { m -= 1; sync() }
            }
            var y = next(shape, inc: incSlave, width: width)
            if bend != 0 { y += bend * (y * y - 0.5) }
            outL[i] += y * gl; outR[i] += y * gr
        }
    }
}

/// A voice: one note (one of its unison copies).
final class PlatinumVoice {
    var active = false
    var note = 60
    var midiKey = 60
    var pitchAttribute: Float = 0
    var perNoteBend: Float = 0
    var perNotePressure: Float? = nil
    var noteID = 0
    var held = false
    var sustained = false
    var releasing = false
    var stopping = false
    var age = 0
    var velocity: Float = 1
    var random: Float = 0
    var uniCents: Float = 0
    var uniPan: Float = 0
    var pitch: Float = 60
    var pitchTarget: Float = 60
    var glidePerFrame: Float = 0
    var amp = KitADSR(), env2 = KitADSR(), env3 = KitADSR()
    var level: Float = 0
    /// Frames since anything fed main filter 1 / 2 (they sit out after half a second).
    var unfed1 = 0, unfed2 = 0
    var stopGain: Float = 1
    var lfo1: Float = 0, lfo2: Float = 0, sh1: Float = 0, sh2: Float = 0
    var msegTime: Float = 0
    var seqStart: Double = 0
    var seqValue: Float = 0
    var noise = PlatinumNoise()
    let sources: [PlatinumSourceVoice]
    /// Main filters: filter (0, 1), stage (0, 1), channel (0, 1).
    let mainF: UnsafeMutablePointer<PlatinumSVF2>
    /// Destination sums for this tick.
    let mods: UnsafeMutablePointer<Float>
    let seed: UInt32
    /// The newest loudness (for the face's source activity).
    var sourceLevel = SIMD4<Float>.zero

    init(seed: UInt32) {
        self.seed = seed
        sources = (0..<4).map { PlatinumSourceVoice(index: $0) }
        mainF = .allocate(capacity: 4); mainF.initialize(repeating: PlatinumSVF2(), count: 4)
        mods = .allocate(capacity: Platinum.Dest.count); mods.initialize(repeating: 0, count: Platinum.Dest.count)
        noise.s = seed | 1
    }
    deinit { mainF.deallocate(); mods.deallocate() }

    /// A new note. `from`: the pitch it glides from (nil: none).
    func start(note: Int, velocity: Float, id: Int, cents: Float, pan: Float, from: Float?, _ v: KitValues, _ sh: PlatinumShared, beat: Double) {
        self.note = note
        noteID = id
        held = true; sustained = false; releasing = false; stopping = false
        stopGain = 1
        unfed1 = 0; unfed2 = 0
        self.velocity = velocity
        random = noise.next()
        uniCents = cents; uniPan = pan
        pitchTarget = Float(note)
        let glide = Float(v[Platinum.glide]) / 1000
        if let from, glide > 0.0005 {
            pitch = from
            glidePerFrame = abs(pitchTarget - from) / (glide * sh.rate)
        } else {
            pitch = pitchTarget; glidePerFrame = 0
        }
        setEnvelopes(v, sh)
        amp.start(); env2.start(); env3.start()
        // RETRIGGER on: the LFO starts at its top with the note; off: it joins one free-running
        // cycle that every note shares.
        func free(_ l: Platinum.LFOIx) -> Float {
            let p = sh.seconds * Double(lfoHz(v, sh, l))
            return Float(p - p.rounded(.down))
        }
        lfo1 = v.on(Platinum.lfo1Retrig) ? 0 : free(Platinum.lfo1)
        lfo2 = v.on(Platinum.lfo2Retrig) ? 0 : free(Platinum.lfo2)
        msegTime = 0
        seqStart = beat
        for (i, s) in sources.enumerated() {
            // The region's START needs the sound's length before the first render.
            let frames = sh.assets.map { i < $0.sources.count ? $0.sources[i]?.sample.frames ?? 0 : 0 } ?? 0
            s.start(v, rate: sh.rate, voiceSeed: seed &+ UInt32(truncatingIfNeeded: id) &* 31 &+ UInt32(i), frames: frames)
        }
        for i in 0..<4 { mainF[i].reset() }
        active = true
        age = 0
    }

    /// Legato: the held voice moves to a new pitch (envelopes keep going).
    func retarget(note: Int, _ v: KitValues, _ sh: PlatinumShared) {
        self.note = note
        pitchTarget = Float(note)
        held = true; releasing = false
        let glide = Float(v[Platinum.glide]) / 1000
        glidePerFrame = glide > 0.0005 ? abs(pitchTarget - pitch) / (glide * sh.rate) : 0
        if glidePerFrame == 0 { pitch = pitchTarget }
    }

    private func setEnvelopes(_ v: KitValues, _ sh: PlatinumShared) {
        let rate = Double(sh.rate)
        // Amp attack / release follow their matrix rows (macros, global sources) at the note's start.
        let am = exp2(Double(globalDest(v, sh, Platinum.Dest.ampAttack)) * 4)
        let rm = exp2(Double(globalDest(v, sh, Platinum.Dest.ampRelease)) * 4)
        // A lengthening move starts from at least 10 ms attack / 30 ms release, so it is heard on
        // a patch with none; no move (factor 1) keeps the knobs exactly.
        let a = v[Platinum.env1.a] / 1000, r = v[Platinum.env1.r] / 1000
        amp.set(attack: max(0.0015, (am > 1 ? max(a, 0.01) : a) * am), decay: max(0.002, v[Platinum.env1.d] / 1000),
                sustain: v[Platinum.env1.s] / 100, release: max(0.004, (rm > 1 ? max(r, 0.03) : r) * rm), sampleRate: rate)
        env2.set(attack: v[Platinum.env2.a] / 1000, decay: v[Platinum.env2.d] / 1000, sustain: v[Platinum.env2.s] / 100,
                 release: v[Platinum.env2.r] / 1000, sampleRate: rate)
        env3.set(attack: v[Platinum.env3.a] / 1000, decay: v[Platinum.env3.d] / 1000, sustain: v[Platinum.env3.s] / 100,
                 release: v[Platinum.env3.r] / 1000, sampleRate: rate)
    }

    /// The sum of matrix rows from global sources into `dest` (used at note start and release).
    private func globalDest(_ v: KitValues, _ sh: PlatinumShared, _ dest: Int) -> Float {
        var sum: Float = 0
        for k in 0..<Platinum.matrixSlots where v.int(Platinum.mxDst[k]) == dest {
            let s = v.int(Platinum.mxSrc[k])
            guard s > Platinum.lastVoiceSource, s < Platinum.modSources.count else { continue }
            sum += sh.sources[s] * Float(v[Platinum.mxAmt[k]]) / 100
        }
        return sum
    }

    func release(_ v: KitValues, _ sh: PlatinumShared) {
        guard !releasing else { return }
        releasing = true; held = false; sustained = false
        setEnvelopes(v, sh)
        amp.gate(false); env2.gate(false); env3.gate(false)
    }

    /// Fade out in about 4 ms (stolen, panic): no click.
    func stop() { stopping = true; held = false; sustained = false }

    func kill() {
        active = false; stopping = false; held = false; sustained = false; releasing = false
        amp.kill(); env2.kill(); env3.kill()
    }

    // MARK: Modulation for one tick

    private func modulators(_ v: KitValues, _ sh: PlatinumShared, n: Int) {
        let s = sh.sources
        let rate = sh.rate
        // Only the modulators some matrix row reads run (their clocks still advance).
        let reads = sh.readsSource
        @inline(__always) func uses(_ k: Int) -> Bool { reads & (1 << UInt32(k)) != 0 }
        // envelopes 2 and 3 (tick rate)
        if uses(1) { var env = env2, e: Float = 0; for _ in 0..<n { e = env.next() }; env2 = env; s[1] = e }
        if uses(2) { var env = env3, e: Float = 0; for _ in 0..<n { e = env.next() }; env3 = env; s[2] = e }
        s[3] = PlatinumVoice.lfo(&lfo1, &sh1, shape: v.int(Platinum.lfo1.shape), hz: lfoHz(v, sh, Platinum.lfo1), n: n, rate: rate, noise: &noise)
        s[4] = PlatinumVoice.lfo(&lfo2, &sh2, shape: v.int(Platinum.lfo2.shape), hz: lfoHz(v, sh, Platinum.lfo2), n: n, rate: rate, noise: &noise)
        // MSEG
        msegTime += Float(n) / rate
        if uses(5) {
            let dur = Float(v[Platinum.msegTime])
            var t = msegTime / max(dur, 0.01)
            if v.on(Platinum.msegLoop) { t -= floorf(t) } else { t = min(t, 1) }
            s[5] = PlatinumVoice.mseg(v, t * 100)
        }
        // Sequencer (song tempo)
        if uses(6) {
            let steps = max(1, v.int(Platinum.seqSteps))
            let div = Platinum.divisionBeats[max(0, min(7, v.int(Platinum.seqDiv)))]
            let beats = max(0, sh.beat - seqStart)
            let k = Int(beats / div) % steps
            let target = Float(v[Platinum.seqStep[k]]) / 100
            let glide = Float(v[Platinum.seqGlide]) / 100
            seqValue = glide > 0 ? seqValue + (target - seqValue) * min(1, (1 - glide) * 0.5 + 0.02) : target
            s[6] = seqValue
        }
        s[7] = velocity
        s[8] = (Float(note) - 60) / 24
        s[9] = random
        // destination sums
        for d in 0...Platinum.lastVoiceDest { mods[d] = 0 }
        for k in 0..<sh.rowCount {
            let source = sh.rowSrc[k]
            let value = source == 12 ? (perNotePressure ?? s[source]) : s[source]
            mods[sh.rowDst[k]] += value * sh.rowAmt[k]
        }
    }

    private func lfoHz(_ v: KitValues, _ sh: PlatinumShared, _ l: Platinum.LFOIx) -> Float {
        guard v.on(l.sync) else { return Float(v[l.rate]) }
        let beats = Platinum.divisionBeats[max(0, min(7, v.int(l.div)))]
        let perSecond = Float(1 / max(sh.perFrame * Double(sh.rate), 1e-6))   // seconds per beat
        return 1 / (Float(beats) * perSecond)
    }

    @inline(__always) static func lfo(_ phase: inout Float, _ held: inout Float, shape: Int, hz: Float, n: Int, rate: Float,
                                      noise: inout PlatinumNoise) -> Float {
        phase += hz * Float(n) / rate
        if phase >= 1 { phase -= floorf(phase); held = noise.next() }
        switch shape {
        case 1: return phase < 0.5 ? phase * 4 - 1 : 3 - phase * 4
        case 2: return phase * 2 - 1
        case 3: return phase < 0.5 ? 1 : -1
        case 4: return held
        default: return KitMath.fastSin(phase)
        }
    }

    /// The MSEG's level (0…1) at `t` (0…100 % of its time).
    @inline(__always) static func mseg(_ v: KitValues, _ t: Float) -> Float {
        let count = max(2, min(8, v.int(Platinum.msegPoints)))
        // The first point holds its level until its own time.
        var prevT = Float(v[Platinum.msegT[0]]), prevV = Float(v[Platinum.msegV[0]]) / 100
        if t <= prevT { return prevV }
        for k in 1..<count {
            let pt = max(prevT, Float(v[Platinum.msegT[k]])), pv = Float(v[Platinum.msegV[k]]) / 100
            if t <= pt {
                let span = pt - prevT
                return span > 0 ? prevV + (pv - prevV) * (t - prevT) / span : pv
            }
            prevT = pt; prevV = pv
        }
        return prevV
    }

    // MARK: Render one tick

    /// Adds `n` frames (≤ `PlatinumShared.tick`) into the rack buses (already offset).
    func render(_ v: KitValues, _ sh: PlatinumShared, n: Int) {
        guard active else { return }
        age += n
        modulators(v, sh, n: n)
        let rate = sh.rate
        // pitch (glide per tick)
        if glidePerFrame > 0 {
            let step = glidePerFrame * Float(n)
            if pitch < pitchTarget { pitch = min(pitchTarget, pitch + step) } else { pitch = max(pitchTarget, pitch - step) }
            if pitch == pitchTarget { glidePerFrame = 0 }
        }
        let pitchNow = pitch + sh.bend + perNoteBend * Float(v[Platinum.bend]) + pitchAttribute + uniCents / 100 + mods[Platinum.Dest.pitch] * 12
        // amp envelope per sample, with velocity, level modulation and the stop fade
        let velGain = kitVelocity(velocity, Float(v[Platinum.env1Vel]) / 100)
        let levelMod = max(0, 1 + mods[Platinum.Dest.ampLevel])
        let stopStep = Float(1) / (0.004 * rate)
        var last: Float = 0
        // (local copies: a class's stored struct mutated per sample pays an access check each time)
        var env = amp, fade = stopGain
        let gain = velGain * levelMod
        if stopping {
            for i in 0..<n { fade = max(0, fade - stopStep); last = env.next() * fade; sh.amp[i] = last * gain }
        } else {
            for i in 0..<n { last = env.next(); sh.amp[i] = last * gain }
        }
        amp = env; stopGain = fade
        // morph weights
        var weights = SIMD4<Float>(repeating: 1)
        if v.on(Platinum.morphOn) {
            let mx = max(0, min(1, Float(v[Platinum.morphX]) / 100 + mods[Platinum.Dest.morphX]))
            let my = max(0, min(1, Float(v[Platinum.morphY]) / 100 + mods[Platinum.Dest.morphY]))
            var w = SIMD4<Float>((1 - mx) * (1 - my), mx * (1 - my), (1 - mx) * my, mx * my)
            var total: Float = 0
            for s in 0..<4 { if v.on(Platinum.morphInc[s]) { total += w[s] } }
            for s in 0..<4 where v.on(Platinum.morphInc[s]) {
                let lin = total > 0 ? w[s] / total : 0.25
                w[s] = v.int(Platinum.morphMode) == 0 ? lin.squareRoot() : lin
            }
            for s in 0..<4 where !v.on(Platinum.morphInc[s]) { w[s] = 1 }
            weights = w
        }
        // sources
        for i in 0..<n { sh.f1L[i] = 0; sh.f1R[i] = 0; sh.f2L[i] = 0; sh.f2R[i] = 0 }
        var anyMain = false, fed1 = false, fed2 = false
        let voicePan = max(-1, min(1, uniPan + mods[Platinum.Dest.pan]))
        let vp = PlatinumVoice.pan(voicePan)
        let vpl = vp.0 * 1.4142, vpr = vp.1 * 1.4142
        let assets = sh.assets
        for s in 0..<4 {
            let x = Platinum.src[s]
            let source = sources[s]
            guard v.on(x.on) else { sourceLevel[s] = 0; continue }
            let data = assets?.sources[s]
            source.modsTilt = mods[Platinum.Dest.addTilt]
            guard source.render(v, sh, data: data, n: n, note: Float(note), pitch: pitchNow, velocity: velocity, held: held || sustained,
                                mods: mods, outL: sh.srcL, outR: sh.srcR) else { sourceLevel[s] = 0; continue }
            let level = KitMath.dbGain(Float(v[x.vol])) * max(0, 1 + mods[Platinum.Dest.levelA + s]) * weights[s]
            let pg = PlatinumVoice.pan(Float(v[x.pan]))
            let gl = level * pg.0 * 1.4142, gr = level * pg.1 * 1.4142
            var peak: Float = 0
            let route = v.int(x.route)
            switch route {
            case 0, 1, 2:
                anyMain = true
                let toF1: Float = route == 0 ? 1 : route == 2 ? (v.int(Platinum.mfRouting) == 1 ? 1 : 0.7071) : 0
                let toF2: Float = route == 1 ? 1 : route == 2 && v.int(Platinum.mfRouting) == 0 ? 0.7071 : 0
                fed1 = fed1 || toF1 > 0; fed2 = fed2 || toF2 > 0
                // (a filter this source doesn't reach gets nothing added)
                // (the source's meter peak is read in the same pass as its first add)
                if toF1 > 0 {
                    peak = PlatinumVoice.addPeak(sh.srcL, sh.srcR, gl, gr, toF1, into: sh.f1L, sh.f1R, n)
                    if toF2 > 0 { PlatinumVoice.add(sh.srcL, sh.srcR, gl * toF2, gr * toF2, into: sh.f2L, sh.f2R, n) }
                } else {
                    peak = PlatinumVoice.addPeak(sh.srcL, sh.srcR, gl, gr, toF2, into: sh.f2L, sh.f2R, n)
                }
            default:
                // Straight to an FX rack, past the main filters.
                let rack = min(4, route - 3)
                peak = PlatinumVoice.addEnveloped(sh.srcL, sh.srcR, gl, gr, sh.amp, vpl, vpr, into: sh.busL[rack], sh.busR[rack], n)
            }
            sourceLevel[s] = max(peak, sourceLevel[s] * 0.9)
        }
        if anyMain {
            let series = v.int(Platinum.mfRouting) == 1
            let m1 = Platinum.mf[0], m2 = Platinum.mf[1]
            let c1 = Float(v[m1.cut]) * exp2f(mods[Platinum.Dest.mf1Cutoff] * 5), r1 = max(0, min(1, Float(v[m1.res]) / 100 + mods[Platinum.Dest.mf1Res]))
            let c2 = Float(v[m2.cut]) * exp2f(mods[Platinum.Dest.mf2Cutoff] * 5), r2 = max(0, min(1, Float(v[m2.res]) / 100 + mods[Platinum.Dest.mf2Res]))
            // A filter nothing feeds sits out once its ring has died away (half a second).
            if series { fed2 = fed2 || fed1 }
            unfed1 = fed1 ? 0 : unfed1 + n; unfed2 = fed2 ? 0 : unfed2 + n
            let run1 = unfed1 < Int(rate * 0.5), run2 = unfed2 < Int(rate * 0.5)
            if run1 && v.on(m1.on) { PlatinumVoice.runFilter(mainF, type: v.int(m1.type), cut: c1, res: r1, rate: rate, sh.f1L, sh.f1R, n) }
            if series {
                for i in 0..<n { sh.f2L[i] += sh.f1L[i]; sh.f2R[i] += sh.f1R[i]; sh.f1L[i] = 0; sh.f1R[i] = 0 }
            }
            if run2 && v.on(m2.on) { PlatinumVoice.runFilter(mainF + 2, type: v.int(m2.type), cut: c2, res: r2, rate: rate, sh.f2L, sh.f2R, n) }
            let send1 = max(0, min(4, v.int(m1.send))), send2 = max(0, min(4, v.int(m2.send)))
            if !series && run1 {
                let bl = sh.busL[send1], br = sh.busR[send1]
                for i in 0..<n { let a = sh.amp[i]; bl[i] += sh.f1L[i] * a * vpl; br[i] += sh.f1R[i] * a * vpr }
            }
            if run2 || series {
                let bl = sh.busL[send2], br = sh.busR[send2]
                for i in 0..<n { let a = sh.amp[i]; bl[i] += sh.f2L[i] * a * vpl; br[i] += sh.f2R[i] * a * vpr }
            }
        }
        level = last
        if !amp.active || (stopping && stopGain <= 0) { kill() }
    }

    /// One filter (two stereo SVF stages at `base`) of `type` (`Platinum.filterTypes`) in place.
    /// Left and right run side by side in one SIMD pair, so stereo costs what mono would.
    static func runFilter(_ base: UnsafeMutablePointer<PlatinumSVF2>, type: Int, cut: Float, res: Float, rate: Float,
                          _ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int) {
        let c = max(20, min(cut, rate * 0.45))
        let q = max(0, min(0.97, res))
        let two = type == 0 || type == 4
        base[0].set(cutoff: c, resonance: type == 5 ? 0.5 : q, sampleRate: rate)
        if two { base[1].set(cutoff: c, resonance: q * 0.5, sampleRate: rate) }
        switch type {
        case 0: PlatinumVoice.pass2(base, l, r, n, .lowpass)
        case 4: PlatinumVoice.pass2(base, l, r, n, .highpass)
        case 1: PlatinumVoice.pass1(&base[0], l, r, n, .lowpass)
        case 2: PlatinumVoice.pass1(&base[0], l, r, n, .bandpass)
        case 3: PlatinumVoice.pass1(&base[0], l, r, n, .highpass)
        case 6: PlatinumVoice.pass1(&base[0], l, r, n, .notch)
        default:
            // peak: the band boosted by RES (up to about +12 dB)
            var f = base[0]
            let g = q * 3
            for i in 0..<n {
                let x = SIMD2(l[i], r[i])
                let y = x + f.tick(x, .bandpass) * g
                l[i] = y[0]; r[i] = y[1]
            }
            base[0] = f
        }
        base[0].settle()
        if two { base[1].settle() }
    }

    /// One stage over the buffers, the mode chosen once outside the loop.
    @inline(__always) private static func pass1(_ f: inout PlatinumSVF2, _ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>,
                                                _ n: Int, _ mode: KitSVF.Mode) {
        var s = f
        for i in 0..<n {
            let y = s.tick(SIMD2(l[i], r[i]), mode)
            l[i] = y[0]; r[i] = y[1]
        }
        f = s
    }

    /// Two stages in series (the 24 dB types).
    @inline(__always) private static func pass2(_ base: UnsafeMutablePointer<PlatinumSVF2>, _ l: UnsafeMutablePointer<Float>,
                                                _ r: UnsafeMutablePointer<Float>, _ n: Int, _ mode: KitSVF.Mode) {
        var s1 = base[0], s2 = base[1]
        for i in 0..<n {
            let y = s2.tick(s1.tick(SIMD2(l[i], r[i]), mode), mode)
            l[i] = y[0]; r[i] = y[1]
        }
        base[0] = s1; base[1] = s2
    }

    // `add` and `addPeak` run eight samples at a time by hand: the compiler can't tell the
    // buffers apart, so the plain loops stayed one sample at a time (and the peak's max kept
    // them scalar too). Same products and sums per sample, so the same output.
    @inline(__always) static func add(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ gl: Float, _ gr: Float,
                                      into dl: UnsafeMutablePointer<Float>, _ dr: UnsafeMutablePointer<Float>, _ n: Int) {
        let rl = UnsafeRawPointer(l), rr = UnsafeRawPointer(r), wl = UnsafeMutableRawPointer(dl), wr = UnsafeMutableRawPointer(dr)
        var i = 0
        while i + 8 <= n {
            let o = i * 4
            let yl = wl.loadUnaligned(fromByteOffset: o, as: SIMD8<Float>.self) + rl.loadUnaligned(fromByteOffset: o, as: SIMD8<Float>.self) * gl
            let yr = wr.loadUnaligned(fromByteOffset: o, as: SIMD8<Float>.self) + rr.loadUnaligned(fromByteOffset: o, as: SIMD8<Float>.self) * gr
            wl.storeBytes(of: yl, toByteOffset: o, as: SIMD8<Float>.self)
            wr.storeBytes(of: yr, toByteOffset: o, as: SIMD8<Float>.self)
            i += 8
        }
        while i < n { dl[i] += l[i] * gl; dr[i] += r[i] * gr; i += 1 }
    }

    /// `add` at gains × `share`, returning the loudest |sample × gain| on the way.
    @inline(__always) static func addPeak(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ gl: Float, _ gr: Float,
                                          _ share: Float, into dl: UnsafeMutablePointer<Float>, _ dr: UnsafeMutablePointer<Float>,
                                          _ n: Int) -> Float {
        let sl = gl * share, sr = gr * share
        let rl = UnsafeRawPointer(l), rr = UnsafeRawPointer(r), wl = UnsafeMutableRawPointer(dl), wr = UnsafeMutableRawPointer(dr)
        // max |x·g| = |g| · max |x| (rounding keeps the order), so the peak is the same number.
        var mostL = SIMD8<Float>.zero, mostR = SIMD8<Float>.zero
        var i = 0
        while i + 8 <= n {
            let o = i * 4
            let x = rl.loadUnaligned(fromByteOffset: o, as: SIMD8<Float>.self), y = rr.loadUnaligned(fromByteOffset: o, as: SIMD8<Float>.self)
            wl.storeBytes(of: wl.loadUnaligned(fromByteOffset: o, as: SIMD8<Float>.self) + x * sl, toByteOffset: o, as: SIMD8<Float>.self)
            wr.storeBytes(of: wr.loadUnaligned(fromByteOffset: o, as: SIMD8<Float>.self) + y * sr, toByteOffset: o, as: SIMD8<Float>.self)
            let ax = PlatinumSourceVoice.magnitude(x), ay = PlatinumSourceVoice.magnitude(y)
            mostL = mostL.replacing(with: ax, where: ax .> mostL)
            mostR = mostR.replacing(with: ay, where: ay .> mostR)
            i += 8
        }
        var peak = max(mostL.max() * abs(gl), mostR.max() * abs(gr))
        while i < n {
            let x = l[i], y = r[i]
            dl[i] += x * sl; dr[i] += y * sr
            peak = max(peak, abs(x * gl), abs(y * gr))
            i += 1
        }
        return peak
    }

    /// Adds `l · gl · amp · pl` (and the right side) into a bus, eight samples at a time,
    /// returning the loudest |sample| added.
    @inline(__always) static func addEnveloped(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ gl: Float, _ gr: Float,
                                               _ amp: UnsafeMutablePointer<Float>, _ pl: Float, _ pr: Float,
                                               into dl: UnsafeMutablePointer<Float>, _ dr: UnsafeMutablePointer<Float>, _ n: Int) -> Float {
        let rl = UnsafeRawPointer(l), rr = UnsafeRawPointer(r), ra = UnsafeRawPointer(amp)
        let wl = UnsafeMutableRawPointer(dl), wr = UnsafeMutableRawPointer(dr)
        var most = SIMD8<Float>.zero
        var i = 0
        while i + 8 <= n {
            let o = i * 4
            let a = ra.loadUnaligned(fromByteOffset: o, as: SIMD8<Float>.self)
            let x = rl.loadUnaligned(fromByteOffset: o, as: SIMD8<Float>.self) * gl * a * pl
            let y = rr.loadUnaligned(fromByteOffset: o, as: SIMD8<Float>.self) * gr * a * pr
            wl.storeBytes(of: wl.loadUnaligned(fromByteOffset: o, as: SIMD8<Float>.self) + x, toByteOffset: o, as: SIMD8<Float>.self)
            wr.storeBytes(of: wr.loadUnaligned(fromByteOffset: o, as: SIMD8<Float>.self) + y, toByteOffset: o, as: SIMD8<Float>.self)
            let ax = PlatinumSourceVoice.magnitude(x), ay = PlatinumSourceVoice.magnitude(y)
            most = most.replacing(with: ax, where: ax .> most)
            most = most.replacing(with: ay, where: ay .> most)
            i += 8
        }
        var peak = most.max()
        while i < n {
            let a = amp[i]
            let x = l[i] * gl * a * pl, y = r[i] * gr * a * pr
            dl[i] += x; dr[i] += y
            peak = max(peak, abs(x), abs(y))
            i += 1
        }
        return peak
    }

    /// Equal-power pan whose centre gives both sides exactly the same gain, so a centred mono
    /// voice stays bit-identical left and right (and its filters can run once).
    @inline(__always) static func pan(_ p: Float) -> (Float, Float) {
        p == 0 ? (0.70710677, 0.70710677) : KitMath.pan(p)
    }

    /// Vowel response (about 0…1) at `hz` for `select` 1…4 (A, E, I, O).
    @inline(__always) static func vowel(_ hz: Float, select: Float) -> Float {
        let s = max(0, min(3, select - 1))
        let i = min(Int(s), 2), t = s - Float(i)
        @inline(__always) func f(_ v: Int, _ k: Int) -> Float {
            switch (v, k) {
            case (0, 0): return 730
            case (0, 1): return 1090
            case (0, 2): return 2440
            case (1, 0): return 530
            case (1, 1): return 1840
            case (1, 2): return 2480
            case (2, 0): return 270
            case (2, 1): return 2290
            case (2, 2): return 3010
            case (3, 0): return 570
            case (3, 1): return 840
            default: return 2410
            }
        }
        var sum: Float = 0
        for k in 0..<3 {
            let fc = f(i, k) + (f(i + 1, k) - f(i, k)) * t
            let bw: Float = k == 0 ? 90 : k == 1 ? 120 : 160
            let d = (hz - fc) / bw
            sum += (k == 0 ? 1 : k == 1 ? 0.6 : 0.35) / (1 + d * d)
        }
        return sum
    }
}
