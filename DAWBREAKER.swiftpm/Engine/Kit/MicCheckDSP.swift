// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - MIC CHECK: microphone modeller (stock Audio FX, CHANNEL STRIP)
//
// A recording made on one microphone, played back as if one of 74 others had been there
// (Engine/Kit/MicCheckModels.swift). The chain, in order, all on one set of biquads (direct form
// I, so a moving knob never clicks) worked out again only when a setting moves:
//   SOURCE    undoes the microphone the take was made on: FLAT MIC (nothing to undo), STAGE
//             DYNAMIC (its presence peak and thin lows), BUILT-IN MIC (a device's own thin, edgy mic);
//   MIC       the model's capsule curve (up to six filters);
//   PATTERN   multi-pattern models only: CARDIOID, OMNI (no proximity, a little more top on axis)
//             or FIGURE 8 (the most proximity, a slightly softer top); MIC'S OWN keeps its own;
//   DISTANCE  2–60 cm. Proximity: a pressure-gradient capsule's bass rises as the source comes
//             near, |1 + g·c / (jω r)| with g the pattern's gradient share (omni 0, cardioid ½,
//             figure 8 1). Played as a low shelf: its gain at 100 Hz is that rise against the
//             same at 15 cm (the distance the curves describe), held within the model's range
//             (+6 … +18 dB up close, at most −8 dB far away), held softly so every step moves it;
//   AXIS      0–90° off axis: the top falls from the model's corner (large capsules lower and
//             further than small ones), in step with the angle;
//   LOW CUT   the mic's own bass switch: OFF, 75 Hz or 150 Hz (12 dB / oct);
//   DRIVE     the model's electronics pushed, at twice the rate: a soft cubic curve (anti-aliased
//             again with its integral),
//             biased per body (tube most: even harmonics), the lows pushed harder by its iron
//             (transformer, ribbon, moving coil). Only what the curve adds is mixed back, scaled
//             back down, so quiet passages keep their level and DRIVE 0 is fully clean;
//   MIX       against the dry on the shared early-in mix curve; OUTPUT.
// Latency: the 2x filters' 23 samples, the dry held back the same for MIX. No allocation in `process`. Meters: 0 input peak, 1 output peak (dBFS), 2 colour
// (what DRIVE adds against the signal, %).

extension MicCheck {
    static let params: [KitParam] = [
        .steps("miccheck.mic", "MIC", names, 0),
        .steps("miccheck.source", "SOURCE", sources, 0),
        .steps("miccheck.pattern", "PATTERN", patterns, 0),
        .knob("miccheck.distance", "DISTANCE", 2, 60, referenceCM, log: true),
        .knob("miccheck.axis", "AXIS", 0, 90, 0),
        .steps("miccheck.lowcut", "LOW CUT", lowCuts, 0),
        .knob("miccheck.drive", "DRIVE", 0, 100, 10, .percent),
        .knob("miccheck.mix", "MIX", 0, 100, 100, .percent),
        .knob("miccheck.output", "OUTPUT", -18, 18, 0, .decibels),
    ]
    static let ix = KitIndex(params)
    static let mic = ix["miccheck.mic"], source = ix["miccheck.source"], pattern = ix["miccheck.pattern"]
    static let distance = ix["miccheck.distance"], axis = ix["miccheck.axis"], lowCut = ix["miccheck.lowcut"]
    static let drive = ix["miccheck.drive"], mix = ix["miccheck.mix"], output = ix["miccheck.output"]
    enum Meter { static let input = 0, output = 1, colour = 2 }

    /// The settings a plan is made from.
    struct Setting: Equatable {
        var mic = 0, source = 0, pattern = 0, lowCut = 0
        var distanceCM = MicCheck.referenceCM, axisDegrees = 0.0
    }

    /// The pattern that plays: a multi-pattern model takes PATTERN, the rest keep their own.
    static func playingPattern(_ m: MicModel, _ choice: Int) -> MicPattern {
        guard m.multi else { return m.pattern }
        switch choice {
        case 1: return .cardioid
        case 2: return .omni
        case 3: return .figure8
        default: return m.pattern
        }
    }

    /// The bass a capsule with gradient share `g` gains at 100 Hz at `cm` against 15 cm, in dB.
    static func proximityDB(gradient g: Double, cm: Double) -> Double {
        func rise(_ r: Double) -> Double {
            let x = g * 343 / (2 * Double.pi * max(r, 0.005) * 100)
            return 10 * log10(1 + x * x)
        }
        return rise(cm / 100) - rise(referenceCM / 100)
    }

    /// The whole chain's filters for one setting, for the face (main thread). The audio thread
    /// runs the same steps through `MicTable.plan`.
    static func plan(_ s: Setting, model m: MicModel, _ body: (MicStage) -> Void) {
        m.curve.withUnsafeBufferPointer { c in
            MicTablePlan.run(s, pattern: m.pattern, multi: m.multi, prox: m.proximityMax, axisHz: m.offAxisHz,
                             axisDB: m.offAxisDB, curve: c.baseAddress!, curveCount: c.count, body)
        }
    }

    /// One filter as the biquad it plays.
    static func biquad(_ st: MicStage, sampleRate: Double) -> DAWBiquad {
        var b = DAWBiquad()
        b.set(kind(st.kind), frequency: Double(st.hz), q: Double(st.q), gainDB: Double(st.db), sampleRate: sampleRate)
        return b
    }

    /// The chain's response in dB at each frequency (the face's curve). Main thread.
    static func response(_ s: Setting, frequencies: [Double], sampleRate: Double = 48_000) -> [Double] {
        var filters: [DAWBiquad] = []
        plan(s, model: model(s.mic)) { filters.append(biquad($0, sampleRate: sampleRate)) }
        return frequencies.map { f in
            let w = 2 * Double.pi * f / sampleRate
            var db = 0.0
            for b in filters { db += magnitudeDB(b, w) }
            return db
        }
    }

    static func magnitudeDB(_ b: DAWBiquad, _ w: Double) -> Double {
        let c1 = cos(w), s1 = sin(w), c2 = cos(2 * w), s2 = sin(2 * w)
        let nr = Double(b.b0) + Double(b.b1) * c1 + Double(b.b2) * c2, ni = -(Double(b.b1) * s1 + Double(b.b2) * s2)
        let dr = 1 + Double(b.a1) * c1 + Double(b.a2) * c2, di = -(Double(b.a1) * s1 + Double(b.a2) * s2)
        return 10 * log10(max((nr * nr + ni * ni) / max(dr * dr + di * di, 1e-30), 1e-30))
    }

    // MARK: The drive curve

    /// f(u) = u − u³/3 inside ±1, ±⅔ outside (slope 1 at 0, smooth at the knee).
    @inline(__always) static func curve(_ u: Float) -> Float {
        u >= 1 ? 2 / 3 : (u <= -1 ? -2 / 3 : u - u * u * u / 3)
    }
    /// Its integral, F(0) = 0.
    @inline(__always) static func integral(_ u: Float) -> Float {
        let a = abs(u)
        if a >= 1 { return 2 / 3 * a - 0.25 }
        let u2 = u * u
        return u2 / 2 - u2 * u2 / 12
    }
}

/// The models as the audio thread reads them: flat raw storage, made once on the main thread.
final class MicTable {
    let count: Int
    private let curves: KitStore<MicStage>
    private let curveCount: KitStore<Int32>
    /// Per model: pattern, multi, body, proximity max, off-axis corner and depth.
    private let info: KitStore<(pattern: Int32, multi: Bool, body: Int32, prox: Float, axisHz: Float, axisDB: Float)>

    init() {
        let models = MicCheck.models
        count = models.count
        curves = KitStore(repeating: .none, count: count * MicCheck.curveSlots)
        curveCount = KitStore(repeating: 0, count: count)
        info = KitStore(repeating: (0, false, 0, 0, 0, 0), count: count)
        for (i, m) in models.enumerated() {
            for (k, st) in m.curve.enumerated() { curves[i * MicCheck.curveSlots + k] = st }
            curveCount[i] = Int32(m.curve.count)
            info[i] = (Int32(m.pattern.rawValue), m.multi, Int32(m.body.rawValue), Float(m.proximityMax),
                       Float(m.offAxisHz), Float(m.offAxisDB))
        }
    }
    deinit { curves.free(); curveCount.free(); info.free() }

    func body(_ i: Int) -> MicBody { MicBody(rawValue: Int(info[i].body)) ?? .clean }

    /// Audio thread: the plan for a setting, without allocating.
    func plan(_ s: MicCheck.Setting, _ out: (MicStage) -> Void) {
        let i = min(max(s.mic, 0), count - 1)
        let inf = info[i]
        MicTablePlan.run(s, pattern: MicPattern(rawValue: Int(inf.pattern)) ?? .cardioid, multi: inf.multi,
                         prox: Double(inf.prox), axisHz: Double(inf.axisHz), axisDB: Double(inf.axisDB),
                         curve: curves.base + i * MicCheck.curveSlots, curveCount: Int(curveCount[i]), out)
    }
}

/// The plan's steps, written once over raw inputs: the face (`MicCheck.plan`, through a model) and
/// the audio thread (`MicTable.plan`, through the flat table) both run them.
enum MicTablePlan {
    static func run(_ s: MicCheck.Setting, pattern own: MicPattern, multi: Bool, prox: Double, axisHz: Double, axisDB: Double,
                    curve: UnsafePointer<MicStage>, curveCount: Int, _ body: (MicStage) -> Void) {
        switch s.source {
        case 1:
            body(.pk(5_000, -4.5, 1.2)); body(.ls(150, 3)); body(.hs(11_000, 2))
        case 2:
            body(.ls(250, 5)); body(.pk(3_000, -2.5, 1)); body(.hs(9_000, -1.5))
        default: break
        }
        for k in 0..<curveCount { body(curve[k]) }
        var pat = own
        if multi {
            switch s.pattern {
            case 1: pat = .cardioid
            case 2: pat = .omni
            case 3: pat = .figure8
            default: break
            }
            if pat != own {
                if pat == .omni { body(.hs(8_000, 1.5)) }
                if pat == .figure8 { body(.hs(7_000, -1)) }
            }
        }
        let g = pat.gradient
        if g > 0 {
            // Held softly within the model's range, so every centimetre still moves it.
            let raw = MicCheck.proximityDB(gradient: g, cm: s.distanceCM)
            let db = raw > 0 ? prox * tanh(raw / prox) : 8 * tanh(raw / 8)
            if abs(db) > 0.001 {
                let corner = min(max(g * 343 / (2 * Double.pi * min(s.distanceCM, MicCheck.referenceCM) / 100) * 0.6, 80), 1_200)
                body(.ls(Float(corner), Float(db)))
            }
        }
        if s.axisDegrees > 0.1 {
            body(.hs(Float(axisHz), Float(-axisDB * min(s.axisDegrees, 90) / 90)))
        }
        if s.lowCut > 0 {
            body(MicStage(kind: 0, hz: s.lowCut == 1 ? 75 : 150, q: 0.7071, db: 0))
        }
    }
}

final class MicCheckDSP: KitEffectDSP {
    private let table = MicTable()
    private var rate = 48_000.0
    /// Two banks of the chain's filters (`planSlots` each): the one playing and, while a switch
    /// cross-fades, the one it fades to.
    private let banks = KitStore(repeating: DAWBiquadPair(), count: 2 * MicCheck.planSlots)
    private var used = (0, 0), cur = 0
    /// The setting the playing bank holds; a switch waiting for the running fade to end.
    private var playing = MicCheck.Setting(), pending: MicCheck.Setting?
    private var fadeLeft = 0, fadeLength = 960
    /// The last `warmLength` input frames: a bank faded in first plays them, so its filters are
    /// already ringing with the take when it is heard (a filter started from silence would jump).
    private static let warmLength = 1024
    private let history = KitStore(repeating: SIMD2<Float>.zero, count: MicCheckDSP.warmLength)
    private var historyAt = 0
    /// A plan has been loaded since `prepare` (the first one goes straight in, no fade).
    private var primed = false
    private let watch = KitWatch([MicCheck.mic, MicCheck.source, MicCheck.pattern, MicCheck.distance, MicCheck.axis, MicCheck.lowCut])
    // The drive stage, per side: last input to the curve and its integral, the iron's low-pass,
    // the colour's DC blocker.
    // DRIVE runs at twice the rate (`Oversampler2x`, linear phase), the dry held back to match.
    private let overL = Oversampler2x(), overR = Oversampler2x()
    private let dryRing = KitStore(repeating: SIMD2<Float>.zero, count: 32)
    private var dryAt = 0
    private var lastU = SIMD2<Float>.zero, lastF = SIMD2<Float>.zero
    private var ironZ = SIMD2<Float>.zero, ironA: Float = 0
    private var dcIn = SIMD2<Float>.zero, dcOut = SIMD2<Float>.zero, dcR: Float = 0.9987
    private var bias: Float = 0, biasF: Float = 0, biasF0: Float = 0, biasSlope: Float = 1, iron: Float = 0, heat: Float = 0
    /// A new body's bias and iron, glided to over ~5 ms (a jump would step the colour).
    private var bodyBias: Float = 0, bodyIron: Float = 0, bodyGlide: Float = 0.01
    private var driveRamp = GainRamp(0), mixRamp = GainRamp(), outRamp = GainRamp()
    private var inPeak: Float = 0, outPeak: Float = 0, colourPower: Float = 0, signal: Float = 0
    var latencySamples: Int { Oversampler2x.latency }

    deinit { banks.free(); watch.free(); dryRing.free(); history.free() }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        rate = sampleRate
        fadeLength = max(1, Int(0.02 * sampleRate))
        ironA = DAWOnePole.coefficient(frequency: 120, sampleRate: 2 * sampleRate)
        dcR = Float(exp(-2 * Double.pi * 10 / (2 * sampleRate)))
        bodyGlide = Float(1 - exp(-1 / (0.005 * 2 * sampleRate)))
        watch.forget()
        primed = false
        fadeLeft = 0; pending = nil
        reset()
    }

    func reset() {
        // A fade or a waiting switch lands at once.
        if fadeLeft > 0 { fadeLeft = 0; cur = 1 - cur }
        if let p = pending { pending = nil; load(cur, p, fresh: true); playing = p; setBody(p.mic) }
        for i in banks.indices { banks[i].reset() }
        overL.reset(); overR.reset()
        for i in dryRing.indices { dryRing[i] = .zero }
        for i in history.indices { history[i] = .zero }
        dryAt = 0; historyAt = 0
        lastU = .zero; ironZ = .zero; dcIn = .zero; dcOut = .zero
        bias = bodyBias; iron = bodyIron; shaped()
        driveRamp.snap(); mixRamp.snap(); outRamp.snap()
        inPeak = 0; outPeak = 0; colourPower = 0; signal = 0
    }

    /// Fills bank `b` with the plan for `s`. `fresh`: every filter starts from silence (a bank
    /// faded in); otherwise filters keep their history (a knob moving within the same chain).
    private func load(_ b: Int, _ s: MicCheck.Setting, fresh: Bool) {
        var n = 0
        let f = banks, r = rate, base = b * MicCheck.planSlots
        table.plan(s) { st in
            guard n < MicCheck.planSlots else { return }
            f[base + n].set(MicCheck.kind(st.kind), frequency: Double(st.hz), q: Double(st.q), gainDB: Double(st.db), sampleRate: r)
            n += 1
        }
        let before = b == 0 ? used.0 : used.1
        for k in (fresh ? 0 : before)..<max(fresh ? n : before, n) { banks[base + k].reset() }
        if b == 0 { used.0 = n } else { used.1 = n }
        if fresh {
            for k in 0..<MicCheckDSP.warmLength { _ = chain(b, history[(historyAt + k) % MicCheckDSP.warmLength]) }
        }
    }

    /// The model's body: its heat at once (DRIVE's gain glides over the block), its bias and
    /// iron glided to (`glideBody`); straight in before anything has played.
    private func setBody(_ mic: Int, at once: Bool = false) {
        let b = table.body(min(max(mic, 0), table.count - 1))
        bodyBias = b.bias; bodyIron = b.iron; heat = b.heatDB
        if once { bias = bodyBias; iron = bodyIron; shaped() }
    }

    /// The curve's numbers for the bias now; the integral at the last input follows it.
    private func shaped() {
        biasF0 = MicCheck.curve(bias); biasF = MicCheck.integral(bias); biasSlope = 1 - bias * bias
        lastF = SIMD2(biasedIntegral(lastU.x), biasedIntegral(lastU.y))
    }

    @inline(__always) private func glideBody() {
        let db = bodyBias - bias, di = bodyIron - iron
        if abs(db) < 1e-5 && abs(di) < 1e-5 { bias = bodyBias; iron = bodyIron } else {
            bias += bodyGlide * db; iron += bodyGlide * di
        }
        shaped()
    }

    /// A new setting: a knob within the same chain (DISTANCE, AXIS) retunes the playing bank;
    /// a switch (MIC, SOURCE, PATTERN, LOW CUT) cross-fades to a fresh bank over 20 ms; a switch
    /// during a fade waits for it to end.
    private func apply(_ s: MicCheck.Setting, first: Bool) {
        if first {
            load(cur, s, fresh: true); playing = s; setBody(s.mic, at: true); return
        }
        if fadeLeft > 0 { pending = s; return }
        if s.mic == playing.mic && s.source == playing.source && s.pattern == playing.pattern && s.lowCut == playing.lowCut {
            load(cur, s, fresh: false)
        } else {
            load(1 - cur, s, fresh: true)
            fadeLeft = fadeLength
            setBody(s.mic)
        }
        playing = s
    }

    /// The fade ended: the new bank plays; a switch that waited starts now.
    private func endFade() {
        cur = 1 - cur
        if let p = pending { pending = nil; apply(p, first: false) }
    }

    /// The biased curve's integral: (F(u + b) − F(b) − f(b)·u) / f′(b).
    @inline(__always) private func biasedIntegral(_ u: Float) -> Float {
        (MicCheck.integral(u + bias) - biasF - biasF0 * u) / biasSlope
    }
    @inline(__always) private func biasedCurve(_ u: Float) -> Float {
        (MicCheck.curve(u + bias) - biasF0) / biasSlope
    }

    /// One side's colour: what the curve adds to `u`, half a sample back.
    @inline(__always) private func bend(_ u: Float, _ prevU: Float, _ prevF: Float) -> (Float, Float) {
        let fu = biasedIntegral(u), d = u - prevU, mid = 0.5 * (u + prevU)
        let y = abs(d) > 1e-5 ? (fu - prevF) / d : biasedCurve(mid)
        return (y - mid, fu)
    }

    @inline(__always) private func chain(_ b: Int, _ x: SIMD2<Float>) -> SIMD2<Float> {
        var y = x
        let base = b * MicCheck.planSlots, n = b == 0 ? used.0 : used.1
        for k in 0..<n { y = banks[base + k].process(y) }
        return y
    }

    /// One 2x-rate sample through DRIVE: the curve's colour (its integral differenced, so what
    /// would fold back over the top is held down), scaled back by the gain into it, without DC.
    @inline(__always) private func colour(_ x: SIMD2<Float>, _ gd: Float, _ sumC: inout Float, _ sumS: inout Float) -> SIMD2<Float> {
        guard gd > 0 else {
            if lastU != .zero || dcOut != .zero { lastU = .zero; lastF = .zero; dcIn = .zero; dcOut = .zero; ironZ = .zero }
            return x
        }
        if bias != bodyBias || iron != bodyIron { glideBody() }
        ironZ = x + ironA * (ironZ - x)
        let u = gd * (x + iron * ironZ)
        let (cl, fl) = bend(u.x, lastU.x, lastF.x), (cr, fr) = bend(u.y, lastU.y, lastF.y)
        lastU = u; lastF = SIMD2(fl, fr)
        let c = SIMD2(cl, cr) / gd
        let y = c - dcIn + dcR * dcOut
        dcIn = c; dcOut = y
        sumC += y.x * y.x + y.y * y.y; sumS += x.x * x.x + x.y * x.y
        return x + y
    }

    func process(_ block: StereoBlock, _ v: KitValues) {
        let n = block.frames
        if watch.changed(v) {
            apply(MicCheck.Setting(mic: v.int(MicCheck.mic), source: v.int(MicCheck.source), pattern: v.int(MicCheck.pattern),
                                   lowCut: v.int(MicCheck.lowCut), distanceCM: v[MicCheck.distance], axisDegrees: v[MicCheck.axis]),
                  first: !primed)
            primed = true
        }
        let amount = v.f(MicCheck.drive) / 100
        // DRIVE 0 is clean; above, the gain into the curve grows as √DRIVE up to +10 dB (plus the
        // body's heat): what the curve adds grows as the gain squared, so evenly along the knob.
        let g: Float = amount <= 0 ? 0 : KitMath.dbGain(10 + heat) * sqrtf(amount)
        driveRamp.set(g); driveRamp.begin(frames: n)
        mixRamp.set(MixLaw.wet(v.f(MicCheck.mix) / 100)); mixRamp.begin(frames: n)
        outRamp.set(KitMath.dbGain(v.f(MicCheck.output))); outRamp.begin(frames: n)
        var pin: Float = 0, pout: Float = 0, sumC: Float = 0, sumS: Float = 0
        for i in 0..<n {
            let dry = SIMD2(block.left[i], block.right[i])
            history[historyAt] = dry
            historyAt = historyAt + 1 == MicCheckDSP.warmLength ? 0 : historyAt + 1
            var x = chain(cur, dry)
            if fadeLeft > 0 {
                // Equal-gain cross-fade: the two banks hear the same take.
                let t = Float(fadeLength - fadeLeft) / Float(fadeLength)
                x += t * (chain(1 - cur, dry) - x)
                fadeLeft -= 1
                if fadeLeft == 0 { endFade() }
            }
            let gd = driveRamp.next()
            let (l0, l1) = overL.upsample(x.x), (r0, r1) = overR.upsample(x.y)
            let y0 = colour(SIMD2(l0, r0), gd, &sumC, &sumS), y1 = colour(SIMD2(l1, r1), gd, &sumC, &sumS)
            x = SIMD2(overL.downsample(y0.x, y1.x), overR.downsample(y0.y, y1.y))
            // The dry, as late as the wet.
            dryRing[dryAt] = dry
            let back = dryRing[(dryAt - Oversampler2x.latency + 32) & 31]
            dryAt = (dryAt + 1) & 31
            let m = mixRamp.next(), o = outRamp.next()
            let out = (back + m * (x - back)) * o
            block.left[i] = out.x; block.right[i] = out.y
            pin = max(pin, max(abs(back.x), abs(back.y)))
            pout = max(pout, max(abs(out.x), abs(out.y)))
        }
        let k = 1 - expf(-Float(n) / (0.3 * Float(rate)))
        inPeak = max(pin, inPeak * (1 - k)); outPeak = max(pout, outPeak * (1 - k))
        colourPower += k * (sumC - colourPower); signal += k * (sumS - signal)
    }

    func meter(_ out: UnsafeMutablePointer<Float>) {
        out[MicCheck.Meter.input] = inPeak > 1e-6 ? 20 * log10f(inPeak) : -120
        out[MicCheck.Meter.output] = outPeak > 1e-6 ? 20 * log10f(outPeak) : -120
        out[MicCheck.Meter.colour] = signal > 1e-12 ? min(100, 100 * sqrtf(colourPower / signal)) : 0
    }
}

extension MicCheck {
    @inline(__always) static func kind(_ k: Int32) -> DAWBiquad.Kind {
        switch k {
        case 0: return .highpass
        case 1: return .lowpass
        case 2: return .lowShelf
        case 3: return .highShelf
        default: return .peak
        }
    }
}
