// R NATIVE, kit time effects (Native/KitTime.cpp): OFFSET's, TAPGRID's and HALO's sample loops
// against the Swift loops they replaced, frozen below as they were (OffsetDSP, TapGridDSP and
// HaloDSP's process before the move, on KitDelay, KitMath.pan, DCBlocker, DAWOnePole,
// DAWStereoBiquad and GainRamp). Both sides get the same settings, changing between uneven blocks;
// every output sample must match bit for bit.
import Foundation

// MARK: The Swift reference (as it was before the move)

private final class RefKitDelay {
    private let buf: UnsafeMutablePointer<Float>
    private var w = 0
    let capacity: Int
    init(capacity: Int) {
        self.capacity = max(4, capacity)
        buf = .allocate(capacity: self.capacity)
        buf.initialize(repeating: 0, count: self.capacity)
    }
    deinit { buf.deallocate() }
    @inline(__always) func push(_ x: Float) {
        buf[w] = x
        w += 1
        if w >= capacity { w = 0 }
    }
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

@inline(__always) private func refPan(_ p: Float) -> (Float, Float) {
    let a = (max(-1, min(1, p)) + 1) * Float.pi / 4
    return (cosf(a), sinf(a))
}

private final class RefOffset {
    let l = RefKitDelay(capacity: 9608), r = RefKitDelay(capacity: 9608)
    var level = GainRamp()
    var dl = 0, dr = 0, gain: Float = 1, signL: Float = 1, signR: Float = 1, swap = false
    func render(_ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, _ n: Int) {
        level.set(gain); level.begin(frames: n)
        for i in 0..<n {
            let g = level.next(), gl = signL * g, gr = signR * g
            let inL = swap ? right[i] : left[i]
            let inR = swap ? left[i] : right[i]
            l.push(inL); r.push(inR)
            left[i] = (dl == 0 ? inL : l.readInt(dl + 1)) * gl
            right[i] = (dr == 0 ? inR : r.readInt(dr + 1)) * gr
        }
    }
}

/// One tap's settings: delay (samples), gain, pan (−1 … 1), tone cut (Hz), ratio.
private struct TapSetting { var delay: Float, gain: Float, pan: Float, cut: Float, ratio: Float }

private final class RefTapGrid {
    let line: RefKitDelay
    var phase = [Float](repeating: 0, count: 26), tone = [DAWOnePole](repeating: DAWOnePole(), count: 26), levels = [Float](repeating: 0, count: 26)
    var low = DAWStereoBiquad(), high = DAWStereoBiquad()
    var fbSample: Float = 0
    var dcL = DCBlocker()
    var fb: Float = 0, mix: Float = 0, fbIndex = 0
    var taps: [TapSetting] = []
    let sr: Float
    init(sampleRate: Double) { sr = Float(sampleRate); line = RefKitDelay(capacity: Int((8 + 0.2) * sampleRate)) }
    func render(_ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, _ n: Int) {
        let count = taps.count
        let window = 0.06 * sr
        for i in 0..<n {
            let dryL = left[i], dryR = right[i]
            var input = (dryL + dryR) * 0.5
            input = dcL.process(input + fbSample * fb)
            line.push(Shaper.tanhFast(input))
            var wetL: Float = 0, wetR: Float = 0
            var fbNext: Float = 0
            for t in 0..<count {
                let d = taps[t].delay, g = taps[t].gain
                let ratio = taps[t].ratio
                var s: Float
                if abs(ratio - 1) < 0.0005 {
                    s = line.read(d)
                } else {
                    var ph = phase[t] + (1 - ratio) / window
                    if ph >= 1 { ph -= 1 }
                    if ph < 0 { ph += 1 }
                    phase[t] = ph
                    var ph2 = ph + 0.5
                    if ph2 >= 1 { ph2 -= 1 }
                    let a = line.read(d + ph * window), bb = line.read(d + ph2 * window)
                    let wa = 1 - abs(2 * ph - 1), wb = 1 - abs(2 * ph2 - 1)
                    s = a * wa + bb * wb
                }
                s = tone[t].process(s)
                if t == fbIndex { fbNext = s }
                let (pl, pr) = refPan(taps[t].pan)
                wetL += s * g * pl
                wetR += s * g * pr
                levels[t] = max(levels[t] * 0.9995, abs(s * g))
            }
            fbSample = fbNext
            wetL = high.l.process(low.l.process(wetL))
            wetR = high.r.process(low.r.process(wetR))
            left[i] = dryL * (1 - mix) + wetL * mix * 1.41
            right[i] = dryR * (1 - mix) + wetR * mix * 1.41
        }
    }
}

private final class RefHalo {
    static let lines = 8
    var delays: [RefKitDelay], diffusers: [RefKitDelay]
    var lineLen = [Float](repeating: 1, count: 8), lineAim = [Float](repeating: 1, count: 8)
    var diffAim = [Float](repeating: 1, count: 4), diffLen = [Float](repeating: 1, count: 4)
    var preNow: Float = -1, preNext: Float = -1, preFade: Float = 1
    var mixRamp = GainRamp(), widthRamp = GainRamp(), earlyRamp = GainRamp()
    var lp = [DAWOnePole](repeating: DAWOnePole(), count: 8), hp = [DAWOnePole](repeating: DAWOnePole(), count: 8)
    var gLow = [Float](repeating: 0, count: 8), gMid = [Float](repeating: 0, count: 8), gHigh = [Float](repeating: 0, count: 8)
    var state = [Float](repeating: 0, count: 8)
    let pre: RefKitDelay
    var lfoPhase: Float = 0
    var outLow = DAWStereoBiquad(), outHigh = DAWStereoBiquad()
    var attackEnv: Float = 0
    // The block's settings.
    var preAim: Float = 1, density: Float = 0, early: Float = 0, attack: Float = 0, modDepth: Float = 0, modRate: Float = 0
    var width: Float = 1, mix: Float = 0, freeze = false, room = 0
    let rate: Double
    init(sampleRate: Double) {
        rate = sampleRate
        delays = (0..<8).map { _ in RefKitDelay(capacity: Int(0.25 * sampleRate)) }
        diffusers = (0..<4).map { _ in RefKitDelay(capacity: Int(0.05 * sampleRate)) }
        pre = RefKitDelay(capacity: Int(0.3 * sampleRate))
    }
    func render(_ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, _ frames: Int) {
        let sr = Float(rate)
        let preAim = max(1, self.preAim * 0.001 * sr)
        if preNow < 0 { preNow = preAim; preNext = preAim }
        let fadeStep: Float = 1 / (0.005 * sr)
        let diffG = 0.35 + density * 0.4
        earlyRamp.set(early); earlyRamp.begin(frames: frames)
        let attackCoef = expf(-1 / max(0.002 + attack * attack * 0.6, 0.001) / sr)
        let depth = modDepth * 0.0025 * sr
        let lfoInc = modRate / sr
        widthRamp.set(width); widthRamp.begin(frames: frames)
        mixRamp.set(mix); mixRamp.begin(frames: frames)
        let n = RefHalo.lines
        for i in 0..<frames {
            let dryL = left[i], dryR = right[i]
            let early = earlyRamp.next(), width = widthRamp.next(), mix = mixRamp.next()
            if preFade >= 1 && abs(preAim - preNow) > 0.5 { preNext = preAim; preFade = 0 }
            for k in 0..<n { lineLen[k] += max(-0.25, min(0.25, lineAim[k] - lineLen[k])) }
            for d in 0..<4 { diffLen[d] += max(-0.25, min(0.25, diffAim[d] - diffLen[d])) }
            pre.push(freeze ? 0 : (dryL + dryR) * 0.5)
            func tap(_ at: Float) -> Float {
                preFade >= 1 ? pre.read(preNow + at) : pre.read(preNow + at) * (1 - preFade) + pre.read(preNext + at) * preFade
            }
            var x = tap(0)
            let e1 = tap(0.007 * sr), e2 = tap(0.013 * sr), e3 = tap(0.019 * sr), e4 = tap(0.029 * sr)
            if preFade < 1 { preFade += fadeStep; if preFade >= 1 { preFade = 1; preNow = preNext } }
            let earlyL = (e1 * 0.6 + e3 * 0.4) * early, earlyR = (e2 * 0.6 + e4 * 0.4) * early
            for d in 0..<4 {
                let delayed = diffusers[d].read(diffLen[d])
                let v0 = x + diffG * delayed
                diffusers[d].push(v0)
                x = delayed - diffG * v0
            }
            attackEnv = abs(x) + attackCoef * (attackEnv - abs(x))
            let fed = attack > 0.01 ? x * min(1, attackEnv * 4 + (1 - attack)) : x
            lfoPhase += lfoInc
            if lfoPhase >= 1 { lfoPhase -= 1 }
            let mod = sinf(lfoPhase * 2 * .pi) * depth
            var sum: Float = 0
            for k in 0..<n {
                let m: Float = k == 0 ? mod : (k == 3 ? -mod : (k == 5 ? mod * 0.7 : 0))
                state[k] = delays[k].read(lineLen[k] + m)
                sum += state[k]
            }
            let h = sum * (2 / Float(n))
            var outL: Float = 0, outR: Float = 0
            for k in 0..<n {
                let y = state[k] - h
                let low = lp[k].process(y)
                let notHigh = hp[k].process(y)
                let high = y - notHigh
                let mid = notHigh - low
                var fbv = low * gLow[k] + mid * gMid[k] + high * gHigh[k]
                if room == 7 { fbv = lp[k].process(fbv) * 0.15 + fbv * 0.85 }
                delays[k].push(fbv + (freeze ? 0 : fed * (k % 2 == 0 ? 0.5 : -0.5)))
                if k % 2 == 0 { outL += state[k] } else { outR += state[k] }
            }
            outL *= 0.5; outR *= 0.5
            let midW = (outL + outR) * 0.5, side = (outL - outR) * 0.5 * width
            var wl = midW + side + earlyL, wr = midW - side + earlyR
            wl = outHigh.l.process(outLow.l.process(wl))
            wr = outHigh.r.process(outLow.r.process(wr))
            left[i] = dryL * (1 - mix) + wl * mix
            right[i] = dryR * (1 - mix) + wr * mix
        }
    }
}

// MARK: The native side

private func kitRing(_ capacity: Int) -> DAWDelay { var d = DAWDelay(); d.prepare(capacity: max(4, capacity)); return d }

/// The native HALO's memory: lines, diffusers and the per-line arrays.
private final class HaloMemory {
    let lines = UnsafeMutablePointer<DAWDelay>.allocate(capacity: 8), diffusers = UnsafeMutablePointer<DAWDelay>.allocate(capacity: 4)
    let floats = UnsafeMutablePointer<Float>.allocate(capacity: 8 * 6 + 4 * 2)
    let poles = UnsafeMutablePointer<daw_onepole>.allocate(capacity: 16)
    var h: DAWHalo
    init(sampleRate fs: Double) {
        for i in 0..<8 { (lines + i).initialize(to: kitRing(Int(0.25 * fs))) }
        for i in 0..<4 { (diffusers + i).initialize(to: kitRing(Int(0.05 * fs))) }
        floats.initialize(repeating: 1, count: 8 * 6 + 4 * 2)
        poles.initialize(repeating: daw_onepole(), count: 16)
        let f = floats
        h = DAWHalo(lines: lines, diffusers: diffusers, pre: kitRing(Int(0.3 * fs)), lineLen: f, lineAim: f + 8, diffLen: f + 48, diffAim: f + 52,
                    gLow: f + 16, gMid: f + 24, gHigh: f + 32, state: f + 40, lp: poles, hp: poles + 8,
                    outLow: daw_stereo_biquad(), outHigh: daw_stereo_biquad(), early: GainRamp(), width: GainRamp(), mix: GainRamp(),
                    preNow: -1, preNext: -1, preFade: 1, preAim: 1, fadeStep: 0, diffGain: 0, attack: 0, attackCoef: 0, attackEnv: 0,
                    depth: 0, lfoPhase: 0, lfoStep: 0, sampleRate: Float(fs), freeze: false, dark: false, duckEnvelope: 0, duckDepth: 0, duckThreshold: 1, duckAttack: 0, duckRelease: 0)
        for i in 40..<48 { f[i] = 0 }
    }
    deinit {
        for i in 0..<8 { lines[i].free() }
        for i in 0..<4 { diffusers[i].free() }
        h.pre.free(); lines.deallocate(); diffusers.deallocate(); floats.deallocate(); poles.deallocate()
    }
    /// HaloDSP.process's block settings, as the reference works them out.
    func run(_ ref: RefHalo, _ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, _ n: Int) {
        let sr = Float(ref.rate)
        h.sampleRate = sr
        h.preAim = max(1, ref.preAim * 0.001 * sr)
        if h.preNow < 0 { h.preNow = h.preAim; h.preNext = h.preAim }
        h.fadeStep = 1 / (0.005 * sr)
        h.diffGain = 0.35 + ref.density * 0.4
        h.early.set(ref.early); h.early.begin(frames: n)
        h.attack = ref.attack
        h.attackCoef = expf(-1 / max(0.002 + ref.attack * ref.attack * 0.6, 0.001) / sr)
        h.depth = ref.modDepth * 0.0025 * sr
        h.lfoStep = ref.modRate / sr
        h.width.set(ref.width); h.width.begin(frames: n)
        h.mix.set(ref.mix); h.mix.begin(frames: n)
        h.freeze = ref.freeze
        h.dark = ref.room == 7
        daw_halo_run(&h, left, right, n)
    }
}

/// HALO's configure for block `k` on both sides: room size, decays, damping, cuts.
private func settleHalo(_ k: Int, _ mem: HaloMemory, _ ref: RefHalo, first: Bool) {
    let sr = ref.rate
    ref.room = [3, 7, 0][(k / 4) % 3]
    ref.freeze = (k / 9) % 2 == 1
    ref.preAim = Float([20, 120, 0][(k / 3) % 3])
    ref.density = Float([0.5, 1, 0][k % 3]); ref.early = Float([0.3, 1, 0][(k / 2) % 3])
    ref.attack = Float([0, 0.6, 1][(k / 5) % 3]); ref.modDepth = Float([0.3, 1, 0][k % 3]); ref.modRate = Float([0.5, 3, 0.1][(k / 2) % 3])
    ref.width = Float([1, 0, 0.5][k % 3]); ref.mix = MixLaw.wet(Float([0.3, 1, 0.6][(k / 3) % 3]))
    guard first || k % 6 == 0 else { return }
    let size = 0.35 + [50.0, 100, 0][(k / 6) % 3] / 100 * 1.3
    let ms: [Double] = [29.7, 37.1, 41.1, 43.7, 53.3, 61.9, 71.3, 79.1]
    let decay = [2.5, 0.3, 12][(k / 6) % 3]
    for i in 0..<8 {
        let len = ms[i] * size * 0.001 * sr
        let aim = Float(min(len, Double(mem.lines[i].capacity - 8)))
        mem.h.lineAim[i] = aim; ref.lineAim[i] = aim
        func g(_ t: Double) -> Float { ref.freeze ? 1 : Float(pow(10, -3 * len / (max(t, 0.05) * sr))) }
        mem.h.gMid[i] = g(decay); ref.gMid[i] = g(decay)
        mem.h.gLow[i] = g(decay * 1.4); ref.gLow[i] = g(decay * 1.4)
        mem.h.gHigh[i] = g(decay * 0.5); ref.gHigh[i] = g(decay * 0.5)
        mem.h.lp[i].setLowpass(frequency: 300, sampleRate: sr); ref.lp[i].setLowpass(frequency: 300, sampleRate: sr)
        mem.h.hp[i].setLowpass(frequency: 4000, sampleRate: sr); ref.hp[i].setLowpass(frequency: 4000, sampleRate: sr)
    }
    for (i, m) in [4.77, 3.59, 12.73, 9.31].enumerated() { let a = Float(m * (0.5 + size * 0.5) * 0.001 * sr); mem.h.diffAim[i] = a; ref.diffAim[i] = a }
    if first {
        for i in 0..<8 { mem.h.lineLen[i] = mem.h.lineAim[i]; ref.lineLen[i] = ref.lineAim[i] }
        for i in 0..<4 { mem.h.diffLen[i] = mem.h.diffAim[i]; ref.diffLen[i] = ref.diffAim[i] }
    }
    let lc = [20.0, 400][(k / 6) % 2], hc = [12_000.0, 3000][(k / 12) % 2]
    mem.h.outLow.set(.highpass, frequency: lc, q: 0.71, sampleRate: sr); ref.outLow.set(.highpass, frequency: lc, q: 0.71, sampleRate: sr)
    mem.h.outHigh.set(.lowpass, frequency: hc, q: 0.71, sampleRate: sr); ref.outHigh.set(.lowpass, frequency: hc, q: 0.71, sampleRate: sr)
}

/// TAPGRID's taps for block `k`: count, times, gains, pans, tones, pitches.
private func tapSettings(_ k: Int, sampleRate: Double) -> [TapSetting] {
    let count = [4, 26, 1, 9][(k / 3) % 4]
    let sr = Float(sampleRate)
    return (0..<count).map { t in
        let ms = Float(60 + ((t * 137 + k * 11) % 1900))
        let muted = (t + k) % 11 == 5
        return TapSetting(delay: ms / 1000 * sr, gain: muted ? 0 : powf(10, Float(-((t * 3) % 18)) / 20),
                          pan: Float((t * 5 + k) % 21 - 10) / 10, cut: Float(800 + (t * 911) % 15000),
                          ratio: powf(2, Float([0, 0, 7, -12, 0.03, 12][(t + k / 2) % 6]) / 12))
    }
}

// MARK: Checks

func kitTimeChecks() {
    for (name, left, right) in signals() {
        for fs in [44_100.0, 48_000, 96_000] {
            // OFFSET
            var o = DAWOffset(left: kitRing(9608), right: kitRing(9608), level: GainRamp(), delayLeft: 0, delayRight: 0,
                              signLeft: 1, signRight: 1, swap: false)
            let ro = RefOffset()
            let at = agreeStereo(left, right, settle: { k in
                let dl = [0, 1, 9600, 480][k % 4], dr = [37, 0, 9600, 1][(k / 2) % 4]
                o.delayLeft = dl; o.delayRight = dr; ro.dl = dl; ro.dr = dr
                let g = powf(10, Float([0, -24, 12][k % 3]) / 20); ro.gain = g
                o.level.set(g)
                let sl: Float = k % 5 == 1 ? -1 : 1, sr: Float = k % 3 == 2 ? -1 : 1
                o.signLeft = sl; o.signRight = sr; ro.signL = sl; ro.signR = sr
                let sw = (k / 4) % 2 == 1; o.swap = sw; ro.swap = sw
            }, native: { l, r, n in o.level.begin(frames: n); daw_offset_run(&o, l, r, n) }, reference: { l, r, n in ro.render(l, r, n) })
            check(at < 0, "OFFSET \(name) at \(Int(fs)) Hz, delays, flips, swap and output moving: C++ bit-identical to the Swift" + (at < 0 ? "" : " (first difference at frame \(at))"))
            o.left.free(); o.right.free()

            // TAPGRID
            let tone = UnsafeMutablePointer<daw_onepole>.allocate(capacity: 26), phase = UnsafeMutablePointer<Float>.allocate(capacity: 52)
            tone.initialize(repeating: daw_onepole(), count: 26); phase.initialize(repeating: 0, count: 52)
            let taps = UnsafeMutablePointer<daw_tap>.allocate(capacity: 26)
            var g = DAWTapGrid(line: kitRing(Int((8 + 0.2) * fs)), tone: tone, phase: phase, level: phase + 26,
                               low: daw_stereo_biquad(), high: daw_stereo_biquad(), dc: daw_dcblock(x1: 0, y1: 0, r: DCBlocker.pole),
                               feedbackSample: 0, feedback: 0, mix: 0, window: 0.06 * Float(fs), count: 0, feedbackTap: 0)
            let rg = RefTapGrid(sampleRate: fs)
            var levelsAgree = true
            let at2 = agreeStereo(left, right, settle: { k in
                let s = tapSettings(k, sampleRate: fs)
                rg.taps = s
                g.count = s.count
                for (t, v) in s.enumerated() {
                    let (pl, pr) = KitMathPan(v.pan)
                    taps[t] = daw_tap(delay: v.delay, gain: v.gain, panL: pl, panR: pr, ratio: v.ratio)
                    if k % 3 == 0 { tone[t].setLowpass(frequency: Double(v.cut), sampleRate: fs); rg.tone[t].setLowpass(frequency: Double(v.cut), sampleRate: fs) }
                }
                let fb = Float([0.3, 0.95, 0][k % 3]), mix = MixLaw.wet(Float([0.4, 1, 0.1][(k / 2) % 3]))
                g.feedback = fb; rg.fb = fb; g.mix = mix; rg.mix = mix
                let fi = min(max([1, 3, 26][k % 3], 1), s.count) - 1
                g.feedbackTap = fi; rg.fbIndex = fi
                if k % 4 == 0 {
                    let lc = [20.0, 300][(k / 4) % 2], hc = [16_000.0, 2500][(k / 8) % 2]
                    g.low.set(.highpass, frequency: lc, q: 0.71, sampleRate: fs); rg.low.set(.highpass, frequency: lc, q: 0.71, sampleRate: fs)
                    g.high.set(.lowpass, frequency: hc, q: 0.71, sampleRate: fs); rg.high.set(.lowpass, frequency: hc, q: 0.71, sampleRate: fs)
                }
            }, native: { l, r, n in daw_tapgrid_run(&g, taps, l, r, n) },
               reference: { l, r, n in
                   rg.render(l, r, n)
                   for t in 0..<rg.taps.count where (phase + 26)[t].bitPattern != rg.levels[t].bitPattern { levelsAgree = false }
               })
            check(at2 < 0 && levelsAgree, "TAPGRID \(name) at \(Int(fs)) Hz, 1 to 26 taps, times, pitches, pans, tones, feedback and cuts moving: C++ bit-identical to the Swift, meters too" + (at2 < 0 ? "" : " (first difference at frame \(at2))"))
            g.line.free(); tone.deallocate(); phase.deallocate(); taps.deallocate()

            // HALO
            let mem = HaloMemory(sampleRate: fs)
            let rh = RefHalo(sampleRate: fs)
            let at3 = agreeStereo(left, right, settle: { k in settleHalo(k, mem, rh, first: k == 0) },
                                  native: { l, r, n in mem.run(rh, l, r, n) }, reference: { l, r, n in rh.render(l, r, n) })
            check(at3 < 0, "HALO \(name) at \(Int(fs)) Hz, rooms (DARK too), size, decay, pre-delay, attack, modulation, width and freeze moving: C++ bit-identical to the Swift" + (at3 < 0 ? "" : " (first difference at frame \(at3))"))
        }
    }

    // Timings at 48 kHz.
    var o = DAWOffset(left: kitRing(9608), right: kitRing(9608), level: GainRamp(), delayLeft: 480, delayRight: 37,
                      signLeft: 1, signRight: -1, swap: false)
    let ro = RefOffset(); ro.dl = 480; ro.dr = 37; ro.signR = -1
    let (os, on) = raceStereo({ l, r, n in ro.render(l, r, n) }, { l, r, n in o.level.set(1); o.level.begin(frames: n); daw_offset_run(&o, l, r, n) })
    print(String(format: "OFFSET, %% of one core at 48 kHz: Swift %.3f %%, C++ %.3f %%", os, on))
    check(on <= os * 1.02, "OFFSET: C++ no slower than the Swift it replaces")
    let tone = UnsafeMutablePointer<daw_onepole>.allocate(capacity: 26), phase = UnsafeMutablePointer<Float>.allocate(capacity: 52)
    tone.initialize(repeating: daw_onepole(), count: 26); phase.initialize(repeating: 0, count: 52)
    let taps = UnsafeMutablePointer<daw_tap>.allocate(capacity: 26)
    var g = DAWTapGrid(line: kitRing(Int(8.2 * 48_000)), tone: tone, phase: phase, level: phase + 26,
                       low: daw_stereo_biquad(), high: daw_stereo_biquad(), dc: daw_dcblock(x1: 0, y1: 0, r: DCBlocker.pole),
                       feedbackSample: 0, feedback: 0.3, mix: 0.5, window: 0.06 * 48_000, count: 8, feedbackTap: 0)
    let rg = RefTapGrid(sampleRate: 48_000)
    rg.taps = (0..<8).map { t -> TapSetting in
        let delay: Float = Float(60 + t * 200) / 1000 * 48_000
        let pan: Float = Float(t % 3) - 1
        let ratio: Float = t % 4 == 1 ? powf(2, Float(7) / 12) : 1
        return TapSetting(delay: delay, gain: 0.7, pan: pan, cut: 6000, ratio: ratio)
    }
    rg.fb = 0.3; rg.mix = 0.5
    for (t, v) in rg.taps.enumerated() {
        let (pl, pr) = KitMathPan(v.pan)
        taps[t] = daw_tap(delay: v.delay, gain: v.gain, panL: pl, panR: pr, ratio: v.ratio)
        tone[t].setLowpass(frequency: 6000, sampleRate: 48_000); rg.tone[t].setLowpass(frequency: 6000, sampleRate: 48_000)
    }
    // The Swift worked the pans out per sample; the native side gets them per block (the same
    // numbers), so the race counts that work where it now happens: once per block in Swift.
    let (ts, tn) = raceStereo({ l, r, n in rg.render(l, r, n) },
                              { l, r, n in
                                  for (t, v) in rg.taps.enumerated() { let (pl, pr) = KitMathPan(v.pan); taps[t].panL = pl; taps[t].panR = pr }
                                  daw_tapgrid_run(&g, taps, l, r, n)
                              })
    print(String(format: "TAPGRID, 8 taps (2 pitched), %% of one core at 48 kHz: Swift %.3f %%, C++ %.3f %%", ts, tn))
    check(tn <= ts * 1.02, "TAPGRID: C++ no slower than the Swift it replaces")
    let mem = HaloMemory(sampleRate: 48_000)
    let rh = RefHalo(sampleRate: 48_000)
    settleHalo(0, mem, rh, first: true)
    let (hs, hn) = raceStereo({ l, r, n in rh.render(l, r, n) }, { l, r, n in mem.run(rh, l, r, n) })
    print(String(format: "HALO, %% of one core at 48 kHz: Swift %.3f %%, C++ %.3f %%", hs, hn))
    check(hn <= hs * 1.02, "HALO: C++ no slower than the Swift it replaces")
}

/// KitMath.pan as TapGridDSP now works it out once per block (Engine/KitDSP.swift).
private func KitMathPan(_ p: Float) -> (Float, Float) { refPan(p) }
