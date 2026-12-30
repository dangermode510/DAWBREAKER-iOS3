// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - OPTO, FET, VCA, BUS COMP and RED COMP: the vintage compressors (DSP)
//
// Five stock Audio FX (Dynamics), each a model of a classic analog circuit, measured against the
// published hardware figures by tools/vintagecomp/check.sh. Shared parts (meter movement, colour
// stage, filters, knee) in VintageCompParts.swift, the printed meter dials in
// VintageCompDials.swift, faces in UI/VintageCompFaces.swift, definitions in Stock/Kit/VintageCompressors.swift.
// Every unit is stereo-linked (one detector for both sides, so the image never moves).
//
// Meter slots, the same for all five: 0 the main needle's angle (degrees from straight up),
// 1 the second needle (RED COMP's gain reduction), 2 the deepest gain reduction this block (dB),
// 3 and 4 lamps (VCA BELOW / ABOVE, RED COMP AUTO RELEASE / LIMIT), 5 the output peak (dBFS),
// 6 the unit's power (1 lit, 0 dark), 7 a side-chain key arriving (VCA with PULL/SC).

enum CompMeterSlot {
    static let needle = 0, needle2 = 1, reduction = 2, lampA = 3, lampB = 4, peak = 5, power = 6, key = 7
}

// MARK: OPTO: optical leveling amplifier

enum CompOpto {
    static let params: [KitParam] = [
        .knob("opto.gain", "GAIN", 0, 100, 50),
        .knob("opto.peak", "PEAK REDUCTION", 0, 100, 40),
        .knob("opto.emphasis", "EMPHASIS", 0, 100, 0, .percent),
        .steps("opto.mode", "MODE", ["COMPRESS", "LIMIT"], 0),
        .steps("opto.meter", "METER", ["OUTPUT +10", "GAIN REDUCTION", "OUTPUT +4"], 1, auto: false),
        .toggle("opto.power", "POWER", on: true, auto: false),
        .toggle("opto.in", "IN", on: true)
    ]
    static let ix = KitIndex(params)
    static let gain = ix["opto.gain"], peak = ix["opto.peak"], emphasis = ix["opto.emphasis"], mode = ix["opto.mode"]
    static let meter = ix["opto.meter"], power = ix["opto.power"], active = ix["opto.in"]

    /// An audio-taper pot (10 % at half travel): the share of the signal it passes, 0 … 1.
    static func audioTaper(_ v: Double) -> Double { v <= 0 ? 0 : (pow(10, 2 * min(v, 100) / 100) - 1) / 99 }
    /// GAIN: the output pot after the light cell (it never changes the compression) into the
    /// 40 dB two-stage amplifier, with the fixed input pad the manual calls for in front of the
    /// unit, "normal output at approximately 50 % setting of the gain control": 50 = unity,
    /// 100 = +20.8 dB (the amplifier's 40 dB less the pad), 0 = silent.
    static let padDB = 40 + 20 * log10(audioTaper(50))
    static func gainDB(_ v: Double) -> Double { v <= 0 ? -120 : 40 + 20 * log10(audioTaper(v)) - padDB }
    /// PEAK REDUCTION: the side chain's gain into the light panel, 0 (none) … +40 dB.
    static func sideChainDB(_ v: Double) -> Double { v <= 0 ? -120 : 20 * log10(100 * audioTaper(v)) }

    /// The light cell's gain law: attenuation 1 / (1 + c), c = (drive)^p. In a feedback loop
    /// that gives about (p + 1):1 at depth with a wide soft knee: COMPRESS p = 2 (≈ 3:1),
    /// LIMIT p = 4.5 (≈ 5.5:1) with the side chain 4 dB hotter.
    static func exponent(limit: Bool) -> Float { limit ? 4.5 : 2 }
    static let limitBoostDB: Float = 4
    /// The drive's scale: the cell starts to conduct (c = 1, 6 dB) at this side-chain level.
    static let cellReference: Float = 0.9

    /// The cell: 10 ms attack; release in two parts, a fast half (60 ms to half the reduction)
    /// and a slow part that holds the rest for 0.5 s after a short burst up to ~12 s after long,
    /// deep compression (the cell's memory).
    static let attackSeconds = 0.040
    static let fastReleaseSeconds = 0.030
    static let slowShare: Float = 0.36
    static let slowReleaseShortest = 0.30, slowReleaseLongest = 3.8
    static let memoryChargeSeconds = 3.0, memoryDrainSeconds = 9.0
}

final class CompOptoDSP: KitEffectDSP, KitSidechainDSP {
    private var externalKey = ExternalDetectorKey()
    func setSidechain(left: UnsafePointer<Float>?, right: UnsafePointer<Float>?, frames: Int) {
        externalKey.set(left: left, right: right, frames: frames)
    }
    private var rate = 48_000.0
    private var emphL = CompBiquad(), emphR = CompBiquad()
    private var emphSetting = -1.0
    private var panel: Float = 0
    private var fast: Float = 0, slow: Float = 0, memory: Float = 0
    private var gain: Float = 1
    private var outRamp = GainRamp(1)
    private var color = CompColor(even: 0.035, odd: 0.012, core: 0.03)
    private var meterGR = CompMeter(rest: 1, low: 0, high: CompVU.pin)
    private var deepest: Float = 0, peak: Float = 0, lit: Float = 1
    private var aAtt: Float = 0, aFast: Float = 0, aPanelUp: Float = 0, aPanelDown: Float = 0, aCharge: Float = 0, aDrain: Float = 0
    private var aSlowShort = 0.0, aSlowLong = 0.0
    // The opto cell continues to recover for up to 15 seconds after deep compression.
    // Let the rack clock that recovery rather than freeze it after its default 2 s.
    var silentTailSeconds: Double { 15 }
    private var mix: Float = 1, mixStep: Float = 0
    private var started = false, wasPowered = true

    var latencySamples: Int { 0 }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        rate = sampleRate
        aAtt = CompLevel.coefficient(CompOpto.attackSeconds, rate)
        aFast = CompLevel.coefficient(CompOpto.fastReleaseSeconds, rate)
        aPanelUp = CompLevel.coefficient(0.0003, rate)
        aPanelDown = CompLevel.coefficient(0.004, rate)
        aCharge = CompLevel.coefficient(CompOpto.memoryChargeSeconds, rate)
        aDrain = CompLevel.coefficient(CompOpto.memoryDrainSeconds, rate)
        mixStep = Float(1 / (0.010 * rate))
        color.prepare(sampleRate: rate)
        meterGR.prepare(sampleRate: rate)
        emphSetting = -1
        reset()
    }

    private func resetCircuit() {
        emphL.reset(); emphR.reset(); panel = 0; fast = 0; slow = 0; memory = 0; gain = 1
        color.reset()
    }

    func reset() {
        resetCircuit(); deepest = 0; peak = -120
        meterGR.reset(to: 1); outRamp.snap(); started = false
    }

    func process(_ block: StereoBlock, _ v: KitValues) {
        defer { externalKey.clear() }
        let n = block.frames
        let on = v.on(CompOpto.power), active = v.on(CompOpto.active)
        lit = on ? 1 : 0
        // A power cycle starts cold, even if the old cell was deeply compressed.
        if on && !wasPowered { resetCircuit() }
        wasPowered = on
        let mixTarget: Float = on && active ? 1 : 0
        if !started { mix = mixTarget; started = true }
        let limit = v.int(CompOpto.mode) == 1
        let p = CompOpto.exponent(limit: limit)
        let sc: Float = v[CompOpto.peak] <= 0 ? 0 : CompLevel.lin(Float(CompOpto.sideChainDB(v[CompOpto.peak])) + (limit ? CompOpto.limitBoostDB : 0))
            / CompOpto.cellReference
        if v[CompOpto.emphasis] != emphSetting {
            emphSetting = v[CompOpto.emphasis]
            // EMPHASIS: the side chain's high shelf, flat at 0 up to +12 dB over ~2.5 kHz at 100,
            // so highs pull the level down harder (sibilance, cymbals).
            let db = 12 * emphSetting / 100
            if db <= 0.01 { emphL.flat(); emphR.flat() } else {
                emphL.highShelf(2500, gainDB: db, rate); emphR.highShelf(2500, gainDB: db, rate)
            }
        }
        outRamp.set(CompLevel.lin(Float(CompOpto.gainDB(v[CompOpto.gain]))))
        outRamp.begin(frames: n)
        let meterMode = v.int(CompOpto.meter)
        let readOutput = meterMode != 1
        let outputReference = meterMode == 0 ? CompLevel.zeroVU + 6 : CompLevel.zeroVU
        // Rectified voltage is averaged before the nonlinear printed-scale mapping.
        let vuDenominator = 0.900_316 * CompLevel.lin(outputReference)
        // The slow part's release this block: shortest after a short burst, longest after long,
        // deep compression.
        let slowSeconds = CompOpto.slowReleaseShortest + (CompOpto.slowReleaseLongest - CompOpto.slowReleaseShortest) * Double(memory)
        let aSlow = CompLevel.coefficient(slowSeconds, rate)
        var blockDeepest: Float = 0, blockPeak: Float = 0
        let L = block.left, R = block.right
        for i in 0..<n {
            // Bad input must not enter a feedback detector or the colour stage's history.
            let xl = L[i].isFinite ? L[i] : 0, xr = R[i].isFinite ? R[i] : 0
            let makeup = outRamp.next()
            if !on && mix <= 0 {
                L[i] = xl; R[i] = xr; meterGR.add(0)
                blockPeak = max(blockPeak, max(abs(xl), abs(xr)))
                continue
            }
            // The cell's output (before the gain pot) feeds the side chain: a feedback leveler.
            let yl = xl * gain, yr = xr * gain
            // A keyed detector retains the feedback cell's response without adding key sound.
            let key = externalKey.pair(i, xl, xr)
            // Huge but finite floating-point values must not overflow the feedback cell.
            let el = emphL.run(max(-64, min(64, key.0)) * gain)
            let er = emphR.run(max(-64, min(64, key.1)) * gain)
            let rect = max(abs(el), abs(er))
            panel += (rect > panel ? aPanelUp : aPanelDown) * (rect - panel)
            let target = powf(panel * sc, p)
            fast += (target > fast ? aAtt : aFast) * (target - fast)
            slow += (target > slow ? aAtt : aSlow) * (target - slow)
            let c = (1 - CompOpto.slowShare) * fast + CompOpto.slowShare * slow
            memory += (min(c, 1) > memory ? aCharge : aDrain) * (min(c, 1) - memory)
            gain = 1 / (1 + c)
            // Bound the voltage entering the colour polynomial at the amplifier's swing.
            // Past its output rails the old unbounded cubic folded back and inverted peaks.
            // Keeping its input within the rails' region retains the original small-signal colour.
            let (wl, wr) = color.run(max(-2, min(2, yl * makeup)), max(-2, min(2, yr * makeup)), drive: 1)
            // The input relay does not stop the powered optical circuit tracking the program.
            // The 10 ms transition prevents discontinuities; fully OUT still passes exact dry.
            if mix != mixTarget { mix = mixTarget > mix ? min(mixTarget, mix + mixStep) : max(mixTarget, mix - mixStep) }
            let ol = mix == 1 ? wl : (mix == 0 ? xl : xl + mix * (wl - xl))
            let or = mix == 1 ? wr : (mix == 0 ? xr : xr + mix * (wr - xr))
            let applied = mix == 1 ? gain : 1 - mix * (1 - gain)
            let gr = mix == 1 ? 20 * log10f(1 + c) : -20 * log10f(max(applied, 1e-9))
            blockDeepest = max(blockDeepest, gr)
            L[i] = ol; R[i] = or
            blockPeak = max(blockPeak, max(abs(ol), abs(or)))
            if !on { meterGR.add(0) }
            else if readOutput {
                meterGR.add(0.5 * (abs(ol) + abs(or)) / vuDenominator)
            } else {
                meterGR.add(applied)
            }
        }
        deepest = blockDeepest
        peak = CompLevel.db(blockPeak)
    }

    func meter(_ out: UnsafeMutablePointer<Float>) {
        out[CompMeterSlot.needle] = CompDials.optoOutput.angle(for: meterGR.reading)
        out[CompMeterSlot.reduction] = deepest
        out[CompMeterSlot.peak] = peak
        out[CompMeterSlot.power] = lit
    }
    var gainReductionDB: Float { -deepest }
}

// MARK: FET: FET limiting amplifier

enum CompFet {
    /// The ratio buttons as a set: bit 0 = 4, 1 = 8, 2 = 12, 3 = 20; the step index is the set − 1.
    static let ratios: [Float] = [4, 8, 12, 20]
    static let ratioNames: [String] = (1...15).map { mask in
        mask == 15 ? "ALL" : (0..<4).filter { mask & (1 << $0) != 0 }.map { String(Int(ratios[$0])) }.joined(separator: "+")
    }
    static let params: [KitParam] = [
        .knob("fet.input", "INPUT", -12, 48, 24),
        .knob("fet.output", "OUTPUT", -12, 48, 24),
        .knob("fet.attack", "ATTACK", 0, 7, 3),
        .knob("fet.release", "RELEASE", 1, 7, 4),
        .steps("fet.ratio", "RATIO", ratioNames, 0),
        .steps("fet.meter", "METER", ["GR", "+8", "+4", "OFF"], 0, auto: false)
    ]
    static let ix = KitIndex(params)
    static let input = ix["fet.input"], output = ix["fet.output"], attack = ix["fet.attack"], release = ix["fet.release"]
    static let ratio = ix["fet.ratio"], meter = ix["fet.meter"]

    /// The hardware legends show attenuation relative to full clockwise, not
    /// calibrated stage gain. Keep the existing 0...48 stored values and the
    /// unity point at 24; extend below the printed 48 dB mark to true silence.
    static func attenuationDB(_ v: Double) -> Double {
        if v <= -12 { return -.infinity }
        if v < 0 { return -48 + 20 * log10((v + 12) / 12) }
        return min(v, 48) - 48
    }
    static func inputDB(_ v: Double) -> Double { attenuationDB(v) + 24 }
    static func outputDB(_ v: Double) -> Double { attenuationDB(v) + 24 }
    /// ATTACK below 1 on the scale clicks OFF (no gain reduction, the amplifier still colours).
    /// OFF is a detent at the end of the travel: the face snaps between OFF and 1, there are no
    /// values in between (`attackDetent`).
    static func attackOff(_ v: Double) -> Bool { v < 0.5 }
    /// The face's snap for ATTACK: below 1 it is OFF (0) or 1, nothing between.
    static func attackDetent(_ v: Double) -> Double { v < 1 ? (v < 0.5 ? 0 : 1) : v }
    /// ATTACK 1 … 7: 800 µs … 20 µs (clockwise is faster), log between.
    static func attackSeconds(_ v: Double) -> Double { 0.000_8 * pow(0.020 / 0.8, (min(max(v, 1), 7) - 1) / 6) }
    /// RELEASE 1 … 7: 1.1 s … 50 ms, the time the unit takes to come back from reduction (63 %).
    static func releaseSeconds(_ v: Double) -> Double { 1.1 * pow(0.05 / 1.1, (min(max(v, 1), 7) - 1) / 6) }
    /// The feedback loop gives gain back faster than its release network alone (the detector
    /// sees the output rise as the FET opens): the network is this much slower, so the unit's
    /// recovery lands on the published times.
    static let releaseLoop = 1.6
    /// The threshold each ratio button sets (dBFS peak at the gain stage): higher ratios start later.
    static let thresholds: [Float] = [-20, -19, -18.2, -17]
    /// Knee width per button (dB): 4 soft, 20 nearly hard.
    static let knees: [Float] = [6, 4, 3, 2]

    /// Three or more pressed buttons with both outer buttons held also engage the inner
    /// buttons on the reference unit; these positions are electrically the same as ALL.
    static func effectiveMask(_ mask: Int) -> Int {
        let m = min(max(mask, 1), 15)
        return m.nonzeroBitCount >= 3 && (m & 9) == 9 ? 15 : m
    }

    /// The loop for a set of pressed buttons: each button's network in parallel adds its loop
    /// gain (ratio − 1), the threshold is their weighted mean, the knee the softest pressed.
    static func loop(mask: Int) -> (gain: Float, threshold: Float, knee: Float) {
        let mask = effectiveMask(mask)
        var k: Float = 0, t: Float = 0, knee: Float = 0
        for b in 0..<4 where mask & (1 << b) != 0 {
            let kb = ratios[b] - 1
            k += kb; t += kb * thresholds[b]; knee = max(knee, knees[b])
        }
        if k <= 0 { return (3, thresholds[0], knees[0]) }
        return (k, t / k, knee)
    }
    /// All four in: the bias shifts, so past the knee the input also pushes the reduction
    /// straight (feed-forward), and the output falls as the input rises.
    static let allButtonsPush: Float = 1.2
    static let allButtonsOffset: Float = 2
    /// Where the push starts, above the loop's threshold (dB).
    static let allButtonsPushStart: Float = 8
}

final class CompFetDSP: KitEffectDSP, KitSidechainDSP {
    private var externalKey = ExternalDetectorKey()
    func setSidechain(left: UnsafePointer<Float>?, right: UnsafePointer<Float>?, frames: Int) {
        externalKey.set(left: left, right: right, frames: frames)
    }
    private var rate = 48_000.0
    private var env: Float = 0, push: Float = 0, gain: Float = 1
    private var inRamp = GainRamp(1), outRamp = GainRamp(1)
    private var color = CompColor(even: 0.06, odd: 0.008, core: 0.012)
    /// The movement swings in voltage (1 = 0 VU), read off the printed dial.
    private var needle = CompMeter(rest: 0, low: 0, high: CompVU.pin)
    private var deepest: Float = 0, peak: Float = -120, lit: Float = 1

    var latencySamples: Int { 0 }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        rate = sampleRate
        color.prepare(sampleRate: rate)
        needle.prepare(sampleRate: rate)
        reset()
    }
    func reset() { env = 0; push = 0; gain = 1; color.reset(); deepest = 0; peak = -120; needle.reset(to: 0) }

    func process(_ block: StereoBlock, _ v: KitValues) {
        defer { externalKey.clear() }
        let n = block.frames
        let meterMode = v.int(CompFet.meter)
        // METER OFF darkens the meter (lamp out, needle on its pin); the unit keeps working, so no
        // meter button ever changes the sound.
        lit = meterMode == 3 ? 0 : 1
        inRamp.set(CompLevel.lin(Float(CompFet.inputDB(v[CompFet.input]))))
        outRamp.set(CompLevel.lin(Float(CompFet.outputDB(v[CompFet.output]))))
        inRamp.begin(frames: n); outRamp.begin(frames: n)
        let off = CompFet.attackOff(v[CompFet.attack])
        let aA = CompLevel.coefficient(CompFet.attackSeconds(v[CompFet.attack]), rate)
        let releaseS = CompFet.releaseSeconds(v[CompFet.release])
        let mask = CompFet.effectiveMask(min(max(v.int(CompFet.ratio), 0), 14) + 1)
        let loop = CompFet.loop(mask: mask)
        let all = mask == 15
        let k = loop.gain, T = loop.threshold - (all ? CompFet.allButtonsOffset : 0), W = loop.knee
        let pushK: Float = all ? CompFet.allButtonsPush : 0
        if !all || off { push = 0 }  // no stale ALL-button detector charge on re-entry
        let reference: Float = meterMode == 1 ? -14 : CompLevel.zeroVU
        var blockDeepest: Float = 0, blockPeak: Float = 0
        // The release grows a little with the depth of reduction (the gate's charge).
        let aRbase = CompLevel.coefficient(releaseS * CompFet.releaseLoop, rate)
        let aRdeep = CompLevel.coefficient(releaseS * CompFet.releaseLoop * 1.6, rate)
        let L = block.left, R = block.right
        let ln10over20: Float = 0.115_129_25
        for i in 0..<n {
            let g0 = inRamp.next()
            let xl = L[i] * g0, xr = R[i] * g0
            let key = externalKey.pair(i, L[i], R[i])
            let x = max(abs(key.0 * g0), abs(key.1 * g0))
            var gr: Float = 0
            if !off {
                // All-buttons push: a feed-forward follower on the input past its own knee.
                if pushK > 0 {
                    push += (x > push ? aA : aRbase) * (x - push)
                }
                let pushGR = pushK > 0 ? pushK * max(0, CompLevel.db(push) - T - CompFet.allButtonsPushStart) : 0
                // The detector sits after the FET (feedback). In attack the loop is solved for
                // this sample (Newton on the detector level u in dB), so the 20 µs attack never
                // rings; in release the previous gain drives it.
                if x * gain > env {
                    let A = (1 - aA) * env, B = aA * x
                    var u = CompLevel.db(max(A + B * gain, 1e-9))
                    for _ in 0..<3 {
                        let grU = compKnee(u - T, slope: k, width: W) + pushGR
                        let gU = powf(10, -grU / 20)
                        let eU = powf(10, u / 20)
                        let f = eU - A - B * gU
                        let slope = k * (u - T >= W / 2 ? 1 : max(0, (u - T + W / 2) / W))
                        let df = ln10over20 * eU + B * gU * ln10over20 * slope
                        u -= f / max(df, 1e-9)
                    }
                    env = powf(10, u / 20)
                } else {
                    let aR = gain < 0.5 ? aRdeep : aRbase
                    env += aR * (x * gain - env)
                }
                gr = compKnee(CompLevel.db(env) - T, slope: k, width: W) + pushGR
                gain = powf(10, -gr / 20)
            } else {
                gain = 1; env = 0
            }
            blockDeepest = max(blockDeepest, gr)
            // The FET's own distortion rises with the reduction it is doing; all-buttons drives it harder.
            let drive: Float = (0.25 + (1 - gain) * 1.4) * (all ? 3 : 1)
            let (cl, cr) = color.run(xl * gain, xr * gain, drive: drive)
            let g1 = outRamp.next()
            let ol = cl * g1, or = cr * g1
            L[i] = ol; R[i] = or
            blockPeak = max(blockPeak, max(abs(ol), abs(or)))
            needle.add(meterMode == 3 ? 0 : meterMode == 0 ? gain : CompVU.drive(0.5 * (abs(ol) + abs(or)), referenceDBFS: reference))
        }
        deepest = blockDeepest
        peak = CompLevel.db(blockPeak)
    }

    func meter(_ out: UnsafeMutablePointer<Float>) {
        out[CompMeterSlot.needle] = CompDials.fetVU.angle(for: needle.reading)
        out[CompMeterSlot.reduction] = deepest
        out[CompMeterSlot.peak] = peak
        out[CompMeterSlot.power] = lit
    }
    var gainReductionDB: Float { -deepest }
}

// MARK: VCA: VCA compressor / limiter with true-RMS detection

enum CompVca {
    /// COMPRESSION's printed ratios, one per mark on the dial (position 0 … 8).
    static let ratioMarks: [Double] = [1, 1.5, 2, 3, 4, 6, 10, 20, .infinity]
    static let params: [KitParam] = [
        .knob("vca.threshold", "THRESHOLD", 10, 3000, 100, log: true),
        .knob("vca.ratio", "COMPRESSION", 0, 8, 4),
        .knob("vca.output", "OUTPUT GAIN", -20, 20, 0, .decibels),
        .steps("vca.meter", "METER", ["INPUT", "OUTPUT", "GAIN CHANGE"], 2, auto: false),
        .toggle("vca.power", "POWER", on: true, auto: false),
        .toggle("vca.sc", "PULL/SC", auto: false)
    ]
    static let ix = KitIndex(params)
    static let threshold = ix["vca.threshold"], ratio = ix["vca.ratio"], output = ix["vca.output"]
    static let meter = ix["vca.meter"], power = ix["vca.power"], sidechain = ix["vca.sc"]

    /// THRESHOLD in millivolts RMS (10 mV … 3 V = −37.8 … +11.8 dBu) → dBFS RMS.
    static func thresholdDBFS(_ mv: Double) -> Double { CompLevel.dbu(volts: mv / 1000) + Double(CompLevel.dbuToDBFS) }
    /// The compression slope (1 − 1/ratio) for a dial position, linear in slope between marks.
    static func slope(_ position: Double) -> Double {
        let last = ratioMarks.count - 1
        let p = min(max(position, 0), Double(last))
        let i = min(Int(p), last - 1), f = p - Double(i)
        func s(_ r: Double) -> Double { r.isInfinite ? 1 : 1 - 1 / r }
        return s(ratioMarks[i]) + (s(ratioMarks[i + 1]) - s(ratioMarks[i])) * f
    }
    static func ratio(_ position: Double) -> Double { let s = slope(position); return s >= 0.9995 ? .infinity : 1 / (1 - s) }
    /// The true-RMS detector's time constant: one pole on the signal's square. Its rise
    /// reproduces the published attack (15 ms for 10 dB over, 5 ms for 20, 3 ms for 30) and its
    /// fall is the constant release rate (120 dB/s), since an exponential decay of power is a
    /// straight line in dB.
    static let releaseDBPerSecond = 120.0
    static let rmsSeconds = 10 / log(10.0) / releaseDBPerSecond
}

/// PULL/SC (THRESHOLD pulled out): the detector listens to the side-chain key instead of the
/// unit's own input, as when the rear SIDE CHAIN jack is patched; with nothing patched it hears
/// its own input as a host convenience. The key arrives through `setSidechain` (the rack
/// slot's key source, set from the face).
final class CompVcaDSP: KitEffectDSP, KitSidechainDSP {
    private var rate = 48_000.0
    private var keyL: UnsafePointer<Float>?, keyR: UnsafePointer<Float>?
    private var keyFrames = 0
    private var keyLive: Float = 0

    func setSidechain(left: UnsafePointer<Float>?, right: UnsafePointer<Float>?, frames: Int) {
        keyL = left; keyR = right; keyFrames = (left == nil && right == nil) ? 0 : max(0, frames)
    }
    private var ms: Float = 0, meterMS: Float = 0
    private var outRamp = GainRamp(1)
    private var color = CompColor(even: 0.008, odd: 0.012, core: 0)
    private var needle = CompMeter(rest: CompDials.vca.restAngle, low: CompDials.vca.lowAngle, high: CompDials.vca.pinAngle)
    private var aRMS: Float = 0, aMeter: Float = 0
    private var deepest: Float = 0, peak: Float = -120, lit: Float = 1, below: Float = 0, above: Float = 0

    var latencySamples: Int { 0 }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        rate = sampleRate
        aRMS = CompLevel.coefficient(CompVca.rmsSeconds, rate)
        aMeter = CompLevel.coefficient(0.03, rate)
        color.prepare(sampleRate: rate)
        needle.prepare(sampleRate: rate)
        reset()
    }
    func reset() {
        ms = 0; meterMS = 0; color.reset(); deepest = 0; peak = -120
        keyL = nil; keyR = nil; keyFrames = 0; keyLive = 0; below = 0; above = 0
        needle.reset(to: CompDials.vca.restAngle)
    }

    func process(_ block: StereoBlock, _ v: KitValues) {
        let n = block.frames
        let on = v.on(CompVca.power)
        lit = on ? 1 : 0
        let T = Float(CompVca.thresholdDBFS(v[CompVca.threshold]))
        let s = Float(CompVca.slope(v[CompVca.ratio]))
        outRamp.set(CompLevel.lin(v.f(CompVca.output)))
        outRamp.begin(frames: n)
        let mode = v.int(CompVca.meter)
        let dial = CompDials.vca
        let external = v.on(CompVca.sidechain)
        let kl = external ? keyL : nil, kr = external ? keyR : nil
        let keyN = external ? keyFrames : 0
        keyLive = external && (kl != nil || kr != nil) && keyN > 0 ? 1 : 0
        defer { keyL = nil; keyR = nil; keyFrames = 0 }
        var blockDeepest: Float = 0, blockPeak: Float = 0, level: Float = -120
        let L = block.left, R = block.right
        for i in 0..<n {
            let xl = L[i], xr = R[i]
            let makeup = outRamp.next()
            guard on else {
                needle.add(dial.restAngle)
                blockPeak = max(blockPeak, max(abs(xl), abs(xr)))
                continue
            }
            // The detector's feed: the input, or with PULL/SC the key. Pulled with nothing patched it
            // keeps listening to its own input, so pulling the knob never leaves the unit dead.
            var dl = xl, dr = xr
            if external, let mono = kl ?? kr {
                if i < keyN { dl = (kl ?? mono)[i]; dr = (kr ?? mono)[i] }
                else { dl = 0; dr = 0 }
            }
            ms += aRMS * (0.5 * (dl * dl + dr * dr) - ms)
            level = 10 * log10f(max(ms, 1e-12))
            let gr = level > T ? (level - T) * s : 0
            let g = powf(10, -gr / 20)
            blockDeepest = max(blockDeepest, gr)
            let (cl, cr) = color.run(xl * g, xr * g, drive: min(1, gr / 20))
            let ol = cl * makeup, or = cr * makeup
            L[i] = ol; R[i] = or
            blockPeak = max(blockPeak, max(abs(ol), abs(or)))
            // The meter: a log movement, INPUT / OUTPUT in dB re 0 VU, GAIN CHANGE in dB.
            switch mode {
            case 0:
                meterMS += aMeter * (0.5 * (xl * xl + xr * xr) - meterMS)
                needle.add(dial.angle(for: 10 * log10f(max(meterMS, 1e-12)) - CompLevel.zeroVU))
            case 1:
                meterMS += aMeter * (0.5 * (ol * ol + or * or) - meterMS)
                needle.add(dial.angle(for: 10 * log10f(max(meterMS, 1e-12)) - CompLevel.zeroVU))
            default:
                needle.add(dial.angle(for: -gr))
            }
        }
        deepest = blockDeepest
        peak = CompLevel.db(blockPeak)
        // The threshold lamps: BELOW while the detector is under threshold, ABOVE over it.
        below = on && level <= T ? 1 : 0
        above = on && level > T ? 1 : 0
    }

    func meter(_ out: UnsafeMutablePointer<Float>) {
        out[CompMeterSlot.needle] = needle.reading
        out[CompMeterSlot.reduction] = deepest
        out[CompMeterSlot.lampA] = below
        out[CompMeterSlot.lampB] = above
        out[CompMeterSlot.peak] = peak
        out[CompMeterSlot.power] = lit
        out[CompMeterSlot.key] = keyLive
    }
    var gainReductionDB: Float { -deepest }
}

// MARK: BUS COMP: console bus compressor

enum CompBus {
    static let attackMs: [Double] = [0.1, 0.3, 1, 3, 10, 30]
    static let releaseSeconds: [Double] = [0.1, 0.3, 0.6, 1.2]
    static let ratios: [Float] = [2, 4, 10]
    static let params: [KitParam] = [
        .knob("buscomp.threshold", "THRESHOLD", -15, 15, 0, .decibels),
        .knob("buscomp.makeup", "MAKE-UP", 0, 15, 0, .decibels),
        .steps("buscomp.attack", "ATTACK", ["0.1 ms", "0.3 ms", "1 ms", "3 ms", "10 ms", "30 ms"], 2),
        .steps("buscomp.release", "RELEASE", ["0.1 s", "0.3 s", "0.6 s", "1.2 s", "AUTO"], 4),
        .steps("buscomp.ratio", "RATIO", ["2:1", "4:1", "10:1"], 1),
        .toggle("buscomp.in", "IN", on: true),
        .knob("buscomp.hpf", "SC FILTER", 20, 500, 20, .hertz, log: true),
        .knob("buscomp.mix", "MIX", 0, 100, 100, .percent),
        .toggle("buscomp.fade", "AUTO FADE"),
        .knob("buscomp.rate", "RATE", 1, 60, 10, log: true)
    ]
    static let ix = KitIndex(params)
    static let threshold = ix["buscomp.threshold"], makeup = ix["buscomp.makeup"], attack = ix["buscomp.attack"]
    static let release = ix["buscomp.release"], ratio = ix["buscomp.ratio"], active = ix["buscomp.in"]
    static let hpf = ix["buscomp.hpf"], mix = ix["buscomp.mix"], fade = ix["buscomp.fade"], rate = ix["buscomp.rate"]

    /// THRESHOLD's 0 sits at −10 dBFS peak; a lower ratio lowers the threshold the circuit acts at.
    static func thresholdDBFS(_ knob: Double, ratio: Int) -> Float {
        let shift: [Float] = [-4, -1.5, 0]
        return Float(knob) - 10 + shift[min(max(ratio, 0), 2)]
    }
    static let knees: [Float] = [6, 4, 2]
    /// SC FILTER at its lowest is OFF.
    static func filterOff(_ hz: Double) -> Bool { hz < 20.5 }
    /// AUTO has a 100 ms fast stage and a published 12 s long recovery stage.
    /// Interpret long recovery as 97% settled, not as a 12-second one-pole constant.
    /// The duration-dependent charge retains quick recovery after isolated transients.
    static let autoFast = 0.1, autoLongRecovery = 12.0, autoCharge = 0.5
    static let autoSlow = autoLongRecovery / -log(0.03)
    /// AUTO FADE: from unity down to −80 dB (then silence) over RATE seconds, straight in dB (an
    /// exponential gain curve); pressed again it fades back up at the same rate.
    static let fadeFloorDB: Float = -80
}

final class CompBusDSP: KitEffectDSP, KitSidechainDSP {
    private var externalKey = ExternalDetectorKey()
    func setSidechain(left: UnsafePointer<Float>?, right: UnsafePointer<Float>?, frames: Int) {
        externalKey.set(left: left, right: right, frames: frames)
    }
    private var rate = 48_000.0
    private var hpL = CompBiquad(), hpR = CompBiquad()
    private var hpSetting = -1.0
    private var grFast: Float = 0, grSlow: Float = 0
    private var fadeDB: Float = 0
    private var makeupRamp = GainRamp(1), mixRamp = GainRamp(1)
    private var color = CompColor(even: 0.004, odd: 0.006, core: 0)
    private var needle = CompMeter(rest: CompDials.busGR.restAngle, low: CompDials.busGR.lowAngle, high: CompDials.busGR.pinAngle)
    private var deepest: Float = 0, peak: Float = -120

    var latencySamples: Int { 0 }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        rate = sampleRate
        color.prepare(sampleRate: rate)
        needle.prepare(sampleRate: rate)
        hpSetting = -1
        reset()
    }
    func reset() {
        hpL.reset(); hpR.reset(); grFast = 0; grSlow = 0; color.reset(); deepest = 0; peak = -120
        needle.reset(to: CompDials.busGR.restAngle)
    }

    func process(_ block: StereoBlock, _ v: KitValues) {
        defer { externalKey.clear() }
        let n = block.frames
        let active = v.on(CompBus.active)
        let ratioIndex = min(max(v.int(CompBus.ratio), 0), 2)
        let slope = 1 - 1 / CompBus.ratios[ratioIndex]
        let T = CompBus.thresholdDBFS(v[CompBus.threshold], ratio: ratioIndex)
        let W = CompBus.knees[ratioIndex]
        let aA = CompLevel.coefficient(CompBus.attackMs[min(max(v.int(CompBus.attack), 0), 5)] / 1000, rate)
        let releaseIndex = min(max(v.int(CompBus.release), 0), 4)
        let auto = releaseIndex == 4
        let aR = CompLevel.coefficient(auto ? CompBus.autoFast : CompBus.releaseSeconds[releaseIndex], rate)
        let aSlowR = CompLevel.coefficient(CompBus.autoSlow, rate)
        let aCharge = CompLevel.coefficient(CompBus.autoCharge, rate)
        if v[CompBus.hpf] != hpSetting {
            hpSetting = v[CompBus.hpf]
            if CompBus.filterOff(hpSetting) { hpL.flat(); hpR.flat() } else { hpL.highPass(hpSetting, rate); hpR.highPass(hpSetting, rate) }
        }
        makeupRamp.set(CompLevel.lin(v.f(CompBus.makeup)))
        mixRamp.set(MixLaw.wet(v.f(CompBus.mix) / 100))
        makeupRamp.begin(frames: n); mixRamp.begin(frames: n)
        // AUTO FADE moves straight in dB at 80 dB per RATE seconds.
        let fadeStep = -CompBus.fadeFloorDB / Float(max(v[CompBus.rate], 1) * rate)
        let fading = v.on(CompBus.fade)
        let dial = CompDials.busGR
        var blockDeepest: Float = 0, blockPeak: Float = 0
        let L = block.left, R = block.right
        for i in 0..<n {
            let xl = L[i], xr = R[i]
            let mk = makeupRamp.next(), wet = mixRamp.next()
            fadeDB = fading ? max(CompBus.fadeFloorDB, fadeDB - fadeStep) : min(0, fadeDB + fadeStep)
            let fadeGain: Float = fadeDB <= CompBus.fadeFloorDB ? 0 : (fadeDB >= 0 ? 1 : powf(10, fadeDB / 20))
            var ol = xl, or = xr
            if active {
                // Each side rectified on its own; the louder one drives both (dominant side chain).
                let key = externalKey.pair(i, xl, xr)
                let sl = hpL.run(key.0), sr = hpR.run(key.1)
                let level = CompLevel.db(max(abs(sl), abs(sr)))
                let target = compKnee(level - T, slope: slope, width: W)
                grFast += (target > grFast ? aA : aR) * (target - grFast)
                if auto { grSlow += (grFast > grSlow ? aCharge : aSlowR) * (grFast - grSlow) } else { grSlow = 0 }
                let gr = max(grFast, grSlow)
                blockDeepest = max(blockDeepest, gr)
                let g = powf(10, -gr / 20) * mk
                let (cl, cr) = color.run(xl * g, xr * g, drive: 1)
                ol = xl + (cl - xl) * wet
                or = xr + (cr - xr) * wet
                needle.add(dial.angle(for: gr))
            } else {
                grFast = 0; grSlow = 0
                needle.add(dial.restAngle)
            }
            ol *= fadeGain; or *= fadeGain
            L[i] = ol; R[i] = or
            blockPeak = max(blockPeak, max(abs(ol), abs(or)))
        }
        deepest = blockDeepest
        peak = CompLevel.db(blockPeak)
    }

    func meter(_ out: UnsafeMutablePointer<Float>) {
        out[CompMeterSlot.needle] = needle.reading
        out[CompMeterSlot.reduction] = deepest
        out[CompMeterSlot.peak] = peak
        out[CompMeterSlot.lampA] = fadeDB < -0.05 ? 1 : 0
        out[CompMeterSlot.power] = 1
    }
    var gainReductionDB: Float { -deepest }
}

// MARK: RED COMP: stereo bus compressor (VCA, soft knee)

enum CompRed {
    /// RATIO: switched 1.5, 2, 3, 5, 7 and 10 to 1, as on the hardware.
    static let ratios: [Float] = [1.5, 2, 3, 5, 7, 10]
    static let params: [KitParam] = [
        .knob("redcomp.input", "INPUT", -18, 18, 0, .decibels),
        .steps("redcomp.ratio", "RATIO", ["1.5:1", "2:1", "3:1", "5:1", "7:1", "10:1"], 2),
        .knob("redcomp.threshold", "THRESHOLD", -24, 12, -6),
        .knob("redcomp.attack", "ATTACK", 0, 10, 3),
        .knob("redcomp.release", "RELEASE", 0.1, 4, 0.5, log: true),
        .toggle("redcomp.auto", "AUTO RELEASE"),
        .knob("redcomp.makeup", "MAKE-UP GAIN", 0, 20, 0, .decibels),
        .knob("redcomp.mix", "DRY/WET", 0, 100, 100, .percent),
        .steps("redcomp.meter", "METER SOURCE", ["INPUT", "OUTPUT"], 0, auto: false),
        .toggle("redcomp.comp", "COMPRESSOR", on: true),
        .toggle("redcomp.limit", "LIMITER"),
        .steps("redcomp.limthresh", "LIMIT THRESHOLD", limitNames, 12)
    ]
    static let ix = KitIndex(params)
    static let input = ix["redcomp.input"], ratio = ix["redcomp.ratio"], threshold = ix["redcomp.threshold"]
    static let attack = ix["redcomp.attack"], release = ix["redcomp.release"], auto = ix["redcomp.auto"]
    static let makeup = ix["redcomp.makeup"], mix = ix["redcomp.mix"], meter = ix["redcomp.meter"]
    static let limit = ix["redcomp.limit"], limitThreshold = ix["redcomp.limthresh"], compress = ix["redcomp.comp"]
    /// THRESHOLD: −24 … +12 dBu (0 VU = +4 dBu = −18 dBFS RMS), continuously variable.
    static func thresholdDBFS(_ dbu: Double) -> Float { Float(dbu) + CompLevel.dbuToDBFS }
    /// Both meter sources use the same +4 dBu / −18 dBFS RMS reference.
    static let meterReferenceDBFS = CompLevel.zeroVU
    /// The limiter: its own VCA after the compressor and make-up gain ("true compression
    /// followed by limiting"), an absolute ceiling in dBu (0 dBFS = +22 dBu), not relative to
    /// the compressor's threshold. Peak sensing, ∞:1, fast attack, short release; LIMIT lights
    /// while it works.
    /// LIMIT THRESHOLD: switched from −24 to +12 dBu in 3 dB steps, as published.
    static let limitNames: [String] = (0...12).map { String(format: "%+d dBu", -24 + 3 * $0).replacingOccurrences(of: "+0", with: "0") }
    static func limitDBU(step: Int) -> Float { Float(-24 + 3 * min(max(step, 0), 12)) }
    static func limitDBFS(step: Int) -> Float { limitDBU(step: step) + CompLevel.dbuToDBFS }
    static let limitAttackSeconds = 0.000_2, limitReleaseSeconds = 0.1

    /// ATTACK FAST … SLOW: continuously variable from 300 µs to 90 ms (the published range), log.
    static func attackMs(_ v: Double) -> Double { 0.3 * pow(300, min(max(v, 0), 10) / 10) }
    static let knee: Float = 8
    /// AUTO RELEASE: the further over threshold it was pushed, the longer the release: the
    /// RELEASE knob's time at the knee, doubling for every 6 dB of reduction it is giving back, at
    /// most 3 × the knob (the knob keeps setting the time with AUTO in, so it is never dead).
    static func autoReleaseSeconds(over: Float, base: Double) -> Double { base * min(3, pow(2, Double(max(over, 0)) / 6)) }
    /// The detector: RMS over 1 ms, short enough for the 300 µs attack to act on the level.
    static let rmsSeconds = 0.001
}

final class CompRedDSP: KitEffectDSP, KitSidechainDSP {
    private var externalKey = ExternalDetectorKey()
    func setSidechain(left: UnsafePointer<Float>?, right: UnsafePointer<Float>?, frames: Int) {
        externalKey.set(left: left, right: right, frames: frames)
    }
    private var rate = 48_000.0
    private var ms: Float = 0, gr: Float = 0
    private var inRamp = GainRamp(1), makeupRamp = GainRamp(1), mixRamp = GainRamp(1)
    private var color = CompColor(even: 0.012, odd: 0.008, core: 0.02)
    private var levelNeedle = CompMeter(rest: 0, low: 0, high: CompVU.pin)
    private var grNeedle = CompMeter(rest: CompDials.redGR.restAngle, low: CompDials.redGR.lowAngle, high: CompDials.redGR.pinAngle)
    private var aRMS: Float = 0, aLimA: Float = 0, aLimR: Float = 0
    private var deepest: Float = 0, peak: Float = -120, autoLamp: Float = 0
    private var limGR: Float = 0, limitLamp: Float = 0

    var latencySamples: Int { 0 }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        rate = sampleRate
        aLimA = CompLevel.coefficient(CompRed.limitAttackSeconds, rate)
        aLimR = CompLevel.coefficient(CompRed.limitReleaseSeconds, rate)
        aRMS = CompLevel.coefficient(CompRed.rmsSeconds, rate)
        color.prepare(sampleRate: rate)
        levelNeedle.prepare(sampleRate: rate)
        grNeedle.prepare(sampleRate: rate)
        reset()
    }
    func reset() {
        ms = 0; gr = 0; color.reset(); deepest = 0; peak = -120; limGR = 0; limitLamp = 0; autoLamp = 0
        levelNeedle.reset(to: 0); grNeedle.reset(to: CompDials.redGR.restAngle)
    }

    func process(_ block: StereoBlock, _ v: KitValues) {
        defer { externalKey.clear() }
        let n = block.frames
        let ratio = CompRed.ratios[min(max(v.int(CompRed.ratio), 0), 5)]
        let slope: Float = 1 - 1 / ratio
        let T = CompRed.thresholdDBFS(v[CompRed.threshold])
        let compressing = v.on(CompRed.compress)
        let aA = CompLevel.coefficient(CompRed.attackMs(v[CompRed.attack]) / 1000, rate)
        let auto = v.on(CompRed.auto)
        autoLamp = auto ? 1 : 0
        let releaseS = v[CompRed.release]
        let manualR = CompLevel.coefficient(releaseS, rate)
        inRamp.set(CompLevel.lin(v.f(CompRed.input)))
        makeupRamp.set(CompLevel.lin(v.f(CompRed.makeup)))
        mixRamp.set(MixLaw.wet(v.f(CompRed.mix) / 100))
        inRamp.begin(frames: n); makeupRamp.begin(frames: n); mixRamp.begin(frames: n)
        let reference = CompRed.meterReferenceDBFS
        let meterOutput = v.int(CompRed.meter) == 1
        let limiting = v.on(CompRed.limit)
        let LT = CompRed.limitDBFS(step: v.int(CompRed.limitThreshold))
        var blockDeepest: Float = 0, blockPeak: Float = 0, blockLimit: Float = 0
        var aR = manualR
        let L = block.left, R = block.right
        for i in 0..<n {
            let gi = inRamp.next()
            let rawL = L[i], rawR = R[i]
            let xl = rawL * gi, xr = rawR * gi
            let key = externalKey.pair(i, rawL, rawR)
            let dl = key.0 * gi, dr = key.1 * gi
            ms += aRMS * (0.5 * (dl * dl + dr * dr) - ms)
            let level = 10 * log10f(max(ms, 1e-12))
            let target = compressing ? compKnee(level - T, slope: slope, width: CompRed.knee) : 0
            if auto && (i & 15) == 0 { aR = CompLevel.coefficient(CompRed.autoReleaseSeconds(over: gr, base: releaseS), rate) }
            gr += (target > gr ? aA : aR) * (target - gr)
            blockDeepest = max(blockDeepest, gr)
            let g = powf(10, -gr / 20) * makeupRamp.next()
            let wet = mixRamp.next()
            var (cl, cr) = color.run(xl * g, xr * g, drive: 1)
            if limiting {
                let over = max(0, CompLevel.db(max(abs(cl), abs(cr))) - LT)
                limGR += (over > limGR ? aLimA : aLimR) * (over - limGR)
                let lg = powf(10, -limGR / 20)
                cl *= lg; cr *= lg
                blockLimit = max(blockLimit, limGR)
            } else {
                limGR = 0
            }
            let ol = xl + (cl - xl) * wet, or = xr + (cr - xr) * wet
            L[i] = ol; R[i] = or
            blockPeak = max(blockPeak, max(abs(ol), abs(or)))
            // INPUT reads the plug-in inlet before trim; OUTPUT reads the final wet/dry output.
            // The switch is metering-only and never changes the audio or gain reduction.
            let levelSample = meterOutput ? 0.5 * (abs(ol) + abs(or)) : 0.5 * (abs(rawL) + abs(rawR))
            levelNeedle.add(CompVU.drive(levelSample, referenceDBFS: reference))
            grNeedle.add(CompDials.redGR.angle(for: -gr))
        }
        deepest = blockDeepest
        peak = CompLevel.db(blockPeak)
        limitLamp = blockLimit > 0.5 ? 1 : 0
    }

    func meter(_ out: UnsafeMutablePointer<Float>) {
        out[CompMeterSlot.needle] = CompDials.redLevel.angle(for: levelNeedle.reading)
        out[CompMeterSlot.needle2] = grNeedle.reading
        out[CompMeterSlot.reduction] = deepest
        out[CompMeterSlot.lampA] = autoLamp
        out[CompMeterSlot.lampB] = limitLamp
        out[CompMeterSlot.peak] = peak
        out[CompMeterSlot.power] = 1
    }
    var gainReductionDB: Float { -deepest }
}
