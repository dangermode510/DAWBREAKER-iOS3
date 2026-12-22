// R NATIVE, amps (Native/Amps.cpp): the tube heads' 2x engine (TubeAmpCore), SVT CLASSIC's and
// PRE AMP's, against the Swift they replaced, frozen here as it was (TriodeStage.process,
// ToneStack.process, Tube's stereo-pair curves, the three cores' sample loops). Both sides take
// their coefficients from the app's own `set` code; every output sample and the states the next
// block starts from must match bit for bit, with the knobs moving between uneven blocks.
import Foundation

// MARK: The Swift reference (as it was before the move)

private enum RefTube {
    static func triode(_ x: SIMD2<Float>) -> SIMD2<Float> {
        Shaper.tanhFast(pointwiseMax(x, .zero)) + cutoff(pointwiseMin(x, .zero))
    }
    static func cutoff(_ x: SIMD2<Float>) -> SIMD2<Float> {
        1.4 * (Shaper.expNegative(pointwiseMax(x, SIMD2(repeating: -12)) * (1 / 1.4)) - 1)
    }
}

private struct RefTriode {
    var hpPole: Float = 0, lpPole: Float = 0, gain: Float = 10, dcPole: Float = DCBlocker.pole
    var hp = SIMD2<Float>.zero, lp = SIMD2<Float>.zero, dcIn = SIMD2<Float>.zero, dcOut = SIMD2<Float>.zero
    var bias = SIMD2<Float>.zero, operatingPoint = SIMD2<Float>.zero, biasCurve = SIMD2<Float>.zero
    var exactIn = 0
    /// Takes the coefficients `set` gave the native stage (the state stays the reference's own).
    mutating func copy(_ s: DAWTriode) {
        hpPole = s.hpPole; lpPole = s.lpPole; gain = s.gain; dcPole = s.dcPole
        if operatingPoint != s.operatingPoint { operatingPoint = s.operatingPoint; exactIn = 0 }
    }
    mutating func process(_ x: SIMD2<Float>) -> SIMD2<Float> {
        hp = x + hpPole * (hp - x)
        let v = (x - hp) * gain
        let was = bias
        let over: SIMD2<Float> = v + bias + operatingPoint - SIMD2(repeating: 0.6)
        let charged: SIMD2<Float> = bias - over * Float(0.00004)
        bias = (bias * Float(0.99995)).replacing(with: charged, where: over .> 0)
        let at = bias + operatingPoint
        if exactIn > 0 {
            exactIn -= 1
            let cutoffSlope: SIMD2<Float> = biasCurve * Float(1 / 1.4) + SIMD2(repeating: 1)
            let slope = cutoffSlope.replacing(with: SIMD2(repeating: 1) - biasCurve * biasCurve, where: at .> 0)
            biasCurve += slope * (bias - was)
        } else { exactIn = 63; biasCurve = RefTube.triode(at) }
        let y = RefTube.triode(v + at) - biasCurve
        lp = y + lpPole * (lp - y)
        let out = lp - dcIn + dcPole * dcOut
        dcIn = lp; dcOut = out
        return out
    }
    func same(_ s: DAWTriode) -> Bool {
        hp == s.hp && lp == s.lp && dcIn == s.dcIn && dcOut == s.dcOut && bias == s.bias && biasCurve == s.biasCurve && exactIn == s.exactIn
    }
}

private struct RefStack {
    var b0 = 1.0, b1 = 0.0, b2 = 0.0, b3 = 0.0, a1 = 0.0, a2 = 0.0, a3 = 0.0
    var z1 = SIMD2<Double>.zero, z2 = SIMD2<Double>.zero, z3 = SIMD2<Double>.zero
    mutating func copy(_ s: DAWToneStack) { b0 = s.b0; b1 = s.b1; b2 = s.b2; b3 = s.b3; a1 = s.a1; a2 = s.a2; a3 = s.a3 }
    mutating func process(_ xf: SIMD2<Float>) -> SIMD2<Float> {
        let x = SIMD2<Double>(xf)
        let y = b0 * x + z1
        z1 = b1 * x - a1 * y + z2
        z2 = b2 * x - a2 * y + z3
        z3 = b3 * x - a3 * y
        return SIMD2<Float>(y)
    }
    func same(_ s: DAWToneStack) -> Bool { z1 == s.z1 && z2 == s.z2 && z3 == s.z3 }
}

/// DAWBiquadPair.process with the lanes' coefficients.
private struct RefPair {
    var b0: Float = 1, b1: Float = 0, b2: Float = 0, a1: Float = 0, a2: Float = 0
    var x1 = SIMD2<Float>.zero, x2 = SIMD2<Float>.zero, y1 = SIMD2<Float>.zero, y2 = SIMD2<Float>.zero
    mutating func copy(_ s: DAWBiquadLanes) { b0 = s.b0; b1 = s.b1; b2 = s.b2; a1 = s.a1; a2 = s.a2 }
    mutating func process(_ x: SIMD2<Float>) -> SIMD2<Float> {
        let y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        x2 = x1; x1 = x; y2 = y1; y1 = y
        return y
    }
    func same(_ s: DAWBiquadLanes) -> Bool { x1 == s.x1 && x2 == s.x2 && y1 == s.y1 && y2 == s.y2 }
}

/// TubeAmpCore.run as it was (stage at a time over the block, through `pairs`).
private struct RefTubeAmp {
    typealias Pair = SIMD2<Float>
    var s1 = RefTriode(), s2 = RefTriode(), s3 = RefTriode(), s4 = RefTriode()
    var stack = RefStack(), xLP = RefPair(), sagEnv = Pair.zero
    var stages = 2, gainPot: Float = 0.5, top: Float = 1.5, sagDepth: Float = 0, sagAttack: Float = 0, sagRelease: Float = 0
    var gainNow: Float = -1, topNow: Float = -1
    mutating func copy(_ a: DAWTubeAmp) {
        s1.copy(a.s1); s2.copy(a.s2); s3.copy(a.s3); s4.copy(a.s4); stack.copy(a.stack); xLP.copy(a.xLP)
        stages = a.stages; gainPot = a.gainPot; top = a.topTarget; sagDepth = a.sagDepth; sagAttack = a.sagAttack; sagRelease = a.sagRelease
    }
    mutating func run(_ wl: UnsafeMutablePointer<Float>, _ wr: UnsafeMutablePointer<Float>, _ n: Int, pairs: UnsafeMutablePointer<Pair>) {
        var first = s1
        let gTarget = gainPot, k = TubeAmpCore.potGlide
        var g = gainNow < 0 ? gTarget : gainNow
        for i in 0..<n { g += (gTarget - g) * k; pairs[i] = first.process(Pair(wl[i], wr[i])) * g }
        s1 = first; gainNow = g
        if stages > 1 { for i in 0..<n { pairs[i] = s2.process(pairs[i]) } }
        if stages > 2 { for i in 0..<n { pairs[i] = s3.process(pairs[i]) } }
        if stages > 3 { for i in 0..<n { pairs[i] = s4.process(pairs[i]) } }
        var tone = stack, lp = xLP, env = sagEnv
        let topTarget = top, attack = sagAttack, release = Pair(repeating: sagRelease)
        var t = topNow < 0 ? topTarget : topNow
        for i in 0..<n {
            t += (topTarget - t) * k
            let v = tone.process(pairs[i]) * 3
            let sagged: Pair = 1 - sagDepth * pointwiseMin(env, Pair(repeating: 1))
            let y = Shaper.tanhFast(v * (t * sagged))
            let load = pointwiseMax(y, -y)
            let rate = release.replacing(with: attack, where: load .> env)
            env += (load - env) * rate
            let out = lp.process(y)
            wl[i] = out.x; wr[i] = out.y
        }
        stack = tone; xLP = lp; sagEnv = env; topNow = t
    }
    func same(_ a: DAWTubeAmp) -> Bool {
        s1.same(a.s1) && s2.same(a.s2) && s3.same(a.s3) && s4.same(a.s4) && stack.same(a.stack) && xLP.same(a.xLP)
            && sagEnv == a.sagEnv && gainNow == a.gainNow && topNow == a.topNow
    }
}

/// SVTClassicModule.Core.run as it was.
private struct RefBassAmp {
    typealias Pair = SIMD2<Float>
    var inHP = RefPair(), s1 = RefTriode(), s2 = RefTriode()
    var eq = [RefPair](repeating: RefPair(), count: 6), xLP = RefPair(), sag = Pair.zero
    var gainPot: Float = 0.5, drive: Float = 1, gainNow: Float = -1, driveNow: Float = -1
    mutating func copy(_ a: DAWBassAmp) {
        inHP.copy(a.inHP); s1.copy(a.s1); s2.copy(a.s2); xLP.copy(a.xLP)
        eq[0].copy(a.eq.0); eq[1].copy(a.eq.1); eq[2].copy(a.eq.2); eq[3].copy(a.eq.3); eq[4].copy(a.eq.4); eq[5].copy(a.eq.5)
        gainPot = a.gainPot; drive = a.drive
    }
    mutating func run(_ wl: UnsafeMutablePointer<Float>, _ wr: UnsafeMutablePointer<Float>, _ n: Int, pairs: UnsafeMutablePointer<Pair>) {
        let gTarget = gainPot, k = TubeAmpCore.potGlide
        var g = gainNow < 0 ? gTarget : gainNow
        for i in 0..<n { g += (gTarget - g) * k; pairs[i] = s1.process(inHP.process(Pair(wl[i], wr[i]))) * g }
        gainNow = g
        for i in 0..<n { pairs[i] = s2.process(pairs[i]) }
        let dTarget = drive
        var d = driveNow < 0 ? dTarget : driveNow
        for i in 0..<n {
            d += (dTarget - d) * k
            var v = pairs[i]
            for s in 0..<6 { v = eq[s].process(v) }
            let sagged: Pair = 1 - 0.25 * pointwiseMin(sag, Pair(repeating: 1))
            let y = Shaper.tanhFast(v * d * sagged)
            sag += (pointwiseMax(y, -y) - sag) * 0.0005
            let out = xLP.process(y)
            wl[i] = out.x; wr[i] = out.y
        }
        driveNow = d
    }
    func same(_ a: DAWBassAmp) -> Bool {
        inHP.same(a.inHP) && s1.same(a.s1) && s2.same(a.s2) && xLP.same(a.xLP) && eq[0].same(a.eq.0) && eq[5].same(a.eq.5)
            && sag == a.sag && gainNow == a.gainNow && driveNow == a.driveNow
    }
}

/// PreAmpModule.Core.run and its drive glide as they were.
private struct RefPreAmp {
    typealias Pair = SIMD2<Float>
    var hp1 = RefPair(), hp2 = RefPair(), imp = RefPair(), impLow = RefPair(), src = RefPair(), xfmrLow = RefPair()
    var stage = RefTriode()
    var xfmrAmount: Float = 0, hpOn = false, drive: Float = 1, driveNow: Float = -1
    mutating func copy(_ a: DAWPreAmp) {
        hp1.copy(a.hp1); hp2.copy(a.hp2); imp.copy(a.imp); impLow.copy(a.impLow); src.copy(a.src); xfmrLow.copy(a.xfmrLow)
        stage.copy(a.stage); xfmrAmount = a.xfmrAmount; hpOn = a.hpOn; drive = a.drive
    }
    mutating func one(_ x: Pair, drive: Float) -> Pair {
        var v = x
        if hpOn { v = hp2.process(hp1.process(v)) }
        v = src.process(impLow.process(imp.process(v)))
        let lo = xfmrLow.process(v)
        v += (Shaper.tanhFast(lo * 1.5) / 1.5 - lo) * xfmrAmount
        return stage.process(v * drive) / (drive * 0.85 * PreAmpModule.idleSlope)
    }
    mutating func run(_ wl: UnsafeMutablePointer<Float>, _ wr: UnsafeMutablePointer<Float>, _ n: Int) {
        let dTarget = drive, k = TubeAmpCore.potGlide
        var d = driveNow < 0 ? dTarget : driveNow
        for i in 0..<n { d += (dTarget - d) * k; let y = one(Pair(wl[i], wr[i]), drive: d); wl[i] = y.x; wr[i] = y.y }
        driveNow = d
    }
    func same(_ a: DAWPreAmp) -> Bool { stage.same(a.stage) && xfmrLow.same(a.xfmrLow) && hp1.same(a.hp1) && driveNow == a.driveNow }
}

// MARK: Settings the checks move through

/// The amp voices: FLEXI AMP's three, BRITISH TUBE LEAD's, a four-stage voice at full drive.
private func voices() -> [AmpVoice] {
    var out: [AmpVoice] = []
    var v = AmpVoice(); v.stages = 1; v.stageGain = (8, 1, 1, 1); v.stack = ToneStack.american; v.powerDrive = 1.6; v.sag = 0.3; out.append(v)
    v = AmpVoice(); v.stages = 2; v.stageGain = (14, 24, 1, 1); v.stack = ToneStack.british; v.powerDrive = 2.2; v.sag = 0.35; out.append(v)
    out.append(BritishTubeLeadModule.voice)
    v = AmpVoice(); v.stages = 4; v.stageGain = (16, 30, 12, 5); v.stack = ToneStack.modern; v.powerDrive = 2.4; v.sag = 0.2; out.append(v)
    return out
}

/// A knob position for block `k` (0…1), different per knob.
private func knob(_ k: Int, _ which: Int) -> Float { Float((k * 7 + which * 13) % 11) / 10 }

private func ampAgrees(_ left: [Float], _ right: [Float], voice: AmpVoice) -> (Bool, Int) {
    var core = TubeAmpCore(), ref = RefTubeAmp()
    var l = left, r = right, rl = left, rr = right
    let pairs = UnsafeMutablePointer<SIMD2<Float>>.allocate(capacity: 4_096)
    defer { pairs.deallocate() }
    var at = 0, k = 0, firstDiff = -1
    while at < left.count {
        let n = min(blockSizes[k % blockSizes.count], left.count - at)
        core.set(voice, gain: knob(k, 0), bass: knob(k, 1), mid: knob(k, 2), treble: knob(k, 3), presenceKnob: 0.5, master: knob(k, 4), sampleRate: 48_000)
        ref.copy(core.amp)
        l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
            daw_tube_amp_run(&core.amp, lp.baseAddress! + at, rp.baseAddress! + at, n)
        } }
        rl.withUnsafeMutableBufferPointer { lp in rr.withUnsafeMutableBufferPointer { rp in
            ref.run(lp.baseAddress! + at, rp.baseAddress! + at, n, pairs: pairs)
        } }
        for i in at..<(at + n) where firstDiff < 0 && (l[i].bitPattern != rl[i].bitPattern || r[i].bitPattern != rr[i].bitPattern) { firstDiff = i }
        if firstDiff < 0 && !ref.same(core.amp) { firstDiff = at + n }
        at += n; k += 1
    }
    return (firstDiff < 0, firstDiff)
}

private func bassAgrees(_ left: [Float], _ right: [Float]) -> (Bool, Int) {
    var core = DAWBassAmp(inHP: DAWBiquadLanes(), s1: TriodeStage(), s2: TriodeStage(),
                          eq: (DAWBiquadLanes(), DAWBiquadLanes(), DAWBiquadLanes(), DAWBiquadLanes(), DAWBiquadLanes(), DAWBiquadLanes()),
                          xLP: DAWBiquadLanes(), sag: .zero, gainPot: 0.5, drive: 1, glide: TubeAmpCore.potGlide, gainNow: -1, driveNow: -1)
    var ref = RefBassAmp()
    var l = left, r = right, rl = left, rr = right
    let pairs = UnsafeMutablePointer<SIMD2<Float>>.allocate(capacity: 4_096)
    defer { pairs.deallocate() }
    var at = 0, k = 0, firstDiff = -1
    let fs = 96_000.0
    while at < left.count {
        let n = min(blockSizes[k % blockSizes.count], left.count - at)
        core.inHP.set(.highpass, frequency: 20, q: 0.7, sampleRate: fs)
        core.s1.set(gain: 10, couplingHz: 15, millerHz: 12000, sampleRate: fs)
        core.s2.set(gain: 6, couplingHz: 20, millerHz: 9000, sampleRate: fs)
        core.eq.0.set(.lowShelf, frequency: 40, q: 0.6, gainDB: Double(knob(k, 0) * 30 - 15), sampleRate: fs)
        core.eq.1.set(.peak, frequency: [220, 450, 800, 1600, 3000][k % 5], q: 0.8, gainDB: Double(knob(k, 1) * 20 - 10), sampleRate: fs)
        core.eq.2.set(.highShelf, frequency: 5000, q: 0.6, gainDB: Double(knob(k, 2) * 30 - 15), sampleRate: fs)
        core.eq.3.set(.peak, frequency: 40, q: 0.7, gainDB: k % 2 == 0 ? 2 : 0, sampleRate: fs)
        core.eq.4.set(.peak, frequency: 500, q: 0.9, gainDB: k % 2 == 0 ? -10 : 0, sampleRate: fs)
        core.eq.5.set(.highShelf, frequency: 3500, q: 0.7, gainDB: k % 3 == 0 ? 9 : 0, sampleRate: fs)
        core.xLP.set(.lowpass, frequency: 9000, q: 0.6, sampleRate: fs)
        core.gainPot = Float(DialLaw.svtGainPot(Double(knob(k, 3))))
        core.drive = Float(DialLaw.svtDrive(Double(knob(k, 4))))
        ref.copy(core)
        l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
            daw_bass_amp_run(&core, lp.baseAddress! + at, rp.baseAddress! + at, n)
        } }
        rl.withUnsafeMutableBufferPointer { lp in rr.withUnsafeMutableBufferPointer { rp in
            ref.run(lp.baseAddress! + at, rp.baseAddress! + at, n, pairs: pairs)
        } }
        for i in at..<(at + n) where firstDiff < 0 && (l[i].bitPattern != rl[i].bitPattern || r[i].bitPattern != rr[i].bitPattern) { firstDiff = i }
        if firstDiff < 0 && !ref.same(core) { firstDiff = at + n }
        at += n; k += 1
    }
    return (firstDiff < 0, firstDiff)
}

private func preAgrees(_ left: [Float], _ right: [Float], source: Int) -> (Bool, Int) {
    var core = DAWPreAmp(hp1: DAWBiquadLanes(), hp2: DAWBiquadLanes(), imp: DAWBiquadLanes(), impLow: DAWBiquadLanes(),
                         src: DAWBiquadLanes(), xfmrLow: DAWBiquadLanes(), stage: TriodeStage(), xfmrAmount: 0,
                         idleSlope: PreAmpModule.idleSlope, drive: 1, glide: TubeAmpCore.potGlide, driveNow: -1, hpOn: false)
    var ref = RefPreAmp()
    var l = left, r = right, rl = left, rr = right
    var at = 0, k = 0, firstDiff = -1
    let fs = 96_000.0
    while at < left.count {
        let n = min(blockSizes[k % blockSizes.count], left.count - at)
        let hp = k % 5
        core.hpOn = hp > 0
        core.hp1.set(.highpass, frequency: [20, 40, 80, 160, 250][hp], q: 0.707, sampleRate: fs)
        core.hp2.set(.highpass, frequency: 15, q: 0.5, sampleRate: fs)
        let ip: [(Double, Double)] = [(9000, -1.5), (16000, -0.5), (26000, 0), (32000, 0.5), (40000, 1)]
        core.imp.set(.lowpass, frequency: ip[k % 5].0, q: 0.707, sampleRate: fs)
        core.impLow.set(.lowShelf, frequency: 120, q: 0.7, gainDB: ip[k % 5].1, sampleRate: fs)
        switch source {
        case 0: core.src.set(.lowShelf, frequency: 90, q: 0.7, gainDB: 1.5, sampleRate: fs); core.xfmrAmount = 1
        case 1: core.src.set(.peak, frequency: 1000, q: 0.5, gainDB: 0, sampleRate: fs); core.xfmrAmount = 0.4
        default: core.src.set(.highShelf, frequency: 3500, q: 0.7, gainDB: 2.5, sampleRate: fs); core.xfmrAmount = 0.2
        }
        core.xfmrLow.set(.lowpass, frequency: 200, q: 0.7, sampleRate: fs)
        core.stage.set(gain: 1, couplingHz: 8, millerHz: 40000, sampleRate: fs, operatingPoint: PreAmpModule.operatingPoint)
        core.drive = 0.054 * powf(80, knob(k, 0))
        ref.copy(core)
        l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
            daw_pre_amp_run(&core, lp.baseAddress! + at, rp.baseAddress! + at, n)
        } }
        rl.withUnsafeMutableBufferPointer { lp in rr.withUnsafeMutableBufferPointer { rp in
            ref.run(lp.baseAddress! + at, rp.baseAddress! + at, n)
        } }
        for i in at..<(at + n) where firstDiff < 0 && (l[i].bitPattern != rl[i].bitPattern || r[i].bitPattern != rr[i].bitPattern) { firstDiff = i }
        if firstDiff < 0 && !ref.same(core) { firstDiff = at + n }
        at += n; k += 1
    }
    return (firstDiff < 0, firstDiff)
}

/// % of one core at 48 kHz for `body` over 512-sample 2x blocks (256 base-rate frames) of noise
/// at amp-driving level; the two sides race in turns, best of seven each.
private func race(_ a: (UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>, Int) -> Void,
                  _ b: (UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>, Int) -> Void) -> (Double, Double) {
    let n = 512, reps = 4_000
    let l = UnsafeMutablePointer<Float>.allocate(capacity: n), r = UnsafeMutablePointer<Float>.allocate(capacity: n)
    defer { l.deallocate(); r.deallocate() }
    var best = (Double.infinity, Double.infinity)
    for round in 0..<14 {
        var rng = AudioRandom(seed: 23)
        let t0 = DispatchTime.now().uptimeNanoseconds
        for _ in 0..<reps {
            for i in 0..<n { l[i] = rng.bipolar() * 0.5; r[i] = rng.bipolar() * 0.5 }
            if round % 2 == 0 { a(l, r, n) } else { b(l, r, n) }
        }
        let t = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e9 / (Double(reps * n / 2) / 48_000) * 100
        if round % 2 == 0 { best.0 = min(best.0, t) } else { best.1 = min(best.1, t) }
    }
    return best
}

func ampChecks() {
    for (name, left, right) in signals() {
        // Hotter copies too, so the tubes reach cutoff, the clamps and the sag.
        for (gname, g) in [("", Float(1)), (" ×8", Float(8))] {
            let hl = left.map { $0 * g }, hr = right.map { $0 * g }
            for (i, v) in voices().enumerated() {
                let (ok, at) = ampAgrees(hl, hr, voice: v)
                check(ok, "tube amp \(name)\(gname), voice \(i + 1) (\(v.stages) stage(s)), knobs moving: C++ bit-identical to the Swift engine" + (ok ? "" : " (first difference at sample \(at))"))
            }
            let (okB, atB) = bassAgrees(hl, hr)
            check(okB, "SVT CLASSIC \(name)\(gname), knobs and switches moving: C++ bit-identical" + (okB ? "" : " (first difference at sample \(atB))"))
            for source in 0..<3 {
                let (okP, atP) = preAgrees(hl, hr, source: source)
                check(okP, "PRE AMP \(name)\(gname), source \(source), high pass, impedance and drive moving: C++ bit-identical" + (okP ? "" : " (first difference at sample \(atP))"))
            }
        }
    }

    // Timings: the replaced Swift loops against the native calls, same settings.
    let pairs = UnsafeMutablePointer<SIMD2<Float>>.allocate(capacity: 4_096)
    defer { pairs.deallocate() }
    for (i, v) in voices().enumerated() {
        var core = TubeAmpCore(), ref = RefTubeAmp()
        core.set(v, gain: 0.7, bass: 0.5, mid: 0.5, treble: 0.6, presenceKnob: 0.5, master: 0.6, sampleRate: 48_000)
        ref.copy(core.amp)
        let (swift, native) = race({ l, r, n in ref.run(l, r, n, pairs: pairs) }, { l, r, n in daw_tube_amp_run(&core.amp, l, r, n) })
        print(String(format: "Tube amp 2x engine, voice %d (%d stage(s)), %% of one core at 48 kHz: Swift %.3f %%, C++ %.3f %%", i + 1, v.stages, swift, native))
        check(native <= swift * 1.02, "tube amp voice \(i + 1): C++ no slower than the Swift it replaces")
    }
    do {
        var core = DAWBassAmp(inHP: DAWBiquadLanes(), s1: TriodeStage(), s2: TriodeStage(),
                              eq: (DAWBiquadLanes(), DAWBiquadLanes(), DAWBiquadLanes(), DAWBiquadLanes(), DAWBiquadLanes(), DAWBiquadLanes()),
                              xLP: DAWBiquadLanes(), sag: .zero, gainPot: 0.6, drive: 2, glide: TubeAmpCore.potGlide, gainNow: -1, driveNow: -1)
        let fs = 96_000.0
        core.inHP.set(.highpass, frequency: 20, q: 0.7, sampleRate: fs)
        core.s1.set(gain: 10, couplingHz: 15, millerHz: 12000, sampleRate: fs); core.s2.set(gain: 6, couplingHz: 20, millerHz: 9000, sampleRate: fs)
        core.eq.0.set(.lowShelf, frequency: 40, q: 0.6, gainDB: 3, sampleRate: fs); core.eq.1.set(.peak, frequency: 450, q: 0.8, gainDB: -2, sampleRate: fs)
        core.eq.2.set(.highShelf, frequency: 5000, q: 0.6, gainDB: 2, sampleRate: fs); core.eq.3.set(.peak, frequency: 40, q: 0.7, gainDB: 2, sampleRate: fs)
        core.eq.4.set(.peak, frequency: 500, q: 0.9, gainDB: -10, sampleRate: fs); core.eq.5.set(.highShelf, frequency: 3500, q: 0.7, gainDB: 0, sampleRate: fs)
        core.xLP.set(.lowpass, frequency: 9000, q: 0.6, sampleRate: fs)
        var ref = RefBassAmp(); ref.copy(core)
        let (swift, native) = race({ l, r, n in ref.run(l, r, n, pairs: pairs) }, { l, r, n in daw_bass_amp_run(&core, l, r, n) })
        print(String(format: "SVT CLASSIC 2x engine, %% of one core at 48 kHz: Swift %.3f %%, C++ %.3f %%", swift, native))
        check(native <= swift * 1.02, "SVT CLASSIC: C++ no slower than the Swift it replaces")
    }
    do {
        var core = DAWPreAmp(hp1: DAWBiquadLanes(), hp2: DAWBiquadLanes(), imp: DAWBiquadLanes(), impLow: DAWBiquadLanes(),
                             src: DAWBiquadLanes(), xfmrLow: DAWBiquadLanes(), stage: TriodeStage(), xfmrAmount: 1,
                             idleSlope: PreAmpModule.idleSlope, drive: 1.2, glide: TubeAmpCore.potGlide, driveNow: -1, hpOn: true)
        let fs = 96_000.0
        core.hp1.set(.highpass, frequency: 80, q: 0.707, sampleRate: fs); core.hp2.set(.highpass, frequency: 15, q: 0.5, sampleRate: fs)
        core.imp.set(.lowpass, frequency: 26000, q: 0.707, sampleRate: fs); core.impLow.set(.lowShelf, frequency: 120, q: 0.7, gainDB: 0, sampleRate: fs)
        core.src.set(.lowShelf, frequency: 90, q: 0.7, gainDB: 1.5, sampleRate: fs); core.xfmrLow.set(.lowpass, frequency: 200, q: 0.7, sampleRate: fs)
        core.stage.set(gain: 1, couplingHz: 8, millerHz: 40000, sampleRate: fs, operatingPoint: PreAmpModule.operatingPoint)
        var ref = RefPreAmp(); ref.copy(core)
        let (swift, native) = race({ l, r, n in ref.run(l, r, n) }, { l, r, n in daw_pre_amp_run(&core, l, r, n) })
        print(String(format: "PRE AMP 2x engine (MIC, high pass on), %% of one core at 48 kHz: Swift %.3f %%, C++ %.3f %%", swift, native))
        check(native <= swift * 1.02, "PRE AMP: C++ no slower than the Swift it replaces")
    }
}
