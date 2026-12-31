// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - AFTERLIFE: experimental spatial reverb (stock Audio FX)
//
// The signal: PRE-DELAY → DIFFUSION (four all-passes) → an eight-line feedback network (lengths
// set by SIZE, a Hadamard mix, each line with its own LOW CUT / HIGH CUT damping and a slow
// MODULATION of its length) → REVERSE → DECAY SHAPE → WIDTH → MIX.
//   SHIMMER    the first four lines' feedback pitched by SHIMMER PITCH (a two-tap rotating delay
//              per line: a smooth octave or fifth) for SHIMMER's share of it; the mix spreads the
//              pitched sound to every line, so each pass climbs (or falls) again.
//   FREEZE     the input stops feeding the network and its lines keep everything (feedback 1,
//              no damping) for as long as it is held; let go and it decays from there.
//   REVERSE    the reverb heard backwards: the wet is cut into overlapping pieces of REVERSE
//              LENGTH, each played back to front under a smooth window, so it swells.
//   DECAY SHAPE NATURAL (as it rings), GATED (open while the input plays, closed SHAPE TIME
//              after it stops), SWELL (each new phrase brings the wet up from nothing over SHAPE
//              TIME), DUCKED (the wet steps back up to 18 dB while the input plays and returns
//              over SHAPE TIME).
// Feedback stability: the network's loop gain never reaches 1 except in FREEZE (DECAY sets it per
// line from its length); SHIMMER's share of the feedback is taken out of the plain feedback, so
// the loop's total gain stays the same; a soft limiter on each line (inaudible under −6 dBFS)
// and a DC block keep any setting bounded. No latency. Allocation in `prepare` only.

enum Afterlife {
    static let typeID = "danger.afterlife"
    static let shimmerSteps = ["−12", "−5", "+5", "+7", "+12", "+19", "+24"]
    static let shimmerSemitones: [Double] = [-12, -5, 5, 7, 12, 19, 24]
    static let shapes = ["NATURAL", "GATED", "SWELL", "DUCKED"]
    static let lineMs: [Double] = [29.7, 37.1, 41.1, 43.7, 53.3, 59.9, 67.3, 71.9]
    static let diffuserMs: [Double] = [4.77, 3.59, 12.73, 9.31]
    static let maxPreDelay = 0.5, maxReverse = 2.0

    static let params: [KitParam] = [
        .knob("al.predelay", "PRE-DELAY", 0, 500, 20, .milliseconds),
        .knob("al.size", "SIZE", 0, 100, 60, .percent),
        .knob("al.decay", "DECAY", 0.3, 60, 4, log: true),
        .knob("al.diffusion", "DIFFUSION", 0, 100, 70, .percent),
        .knob("al.shimmer", "SHIMMER", 0, 100, 0, .percent),
        .steps("al.shimmerPitch", "SHIMMER PITCH", shimmerSteps, 4),
        .toggle("al.freeze", "FREEZE"),
        .knob("al.reverse", "REVERSE", 0, 100, 0, .percent),
        .knob("al.reverseLen", "REVERSE LENGTH", 100, 2000, 600, .milliseconds),
        .knob("al.mod", "MODULATION", 0, 100, 30, .percent),
        .knob("al.modRate", "MOD RATE", 0.05, 5, 0.5, .hertz, log: true),
        .knob("al.lowcut", "LOW CUT", 20, 1000, 80, .hertz, log: true),
        .knob("al.highcut", "HIGH CUT", 1000, 20_000, 7000, .hertz, log: true),
        .steps("al.shape", "DECAY SHAPE", shapes, 0),
        .knob("al.shapeTime", "SHAPE TIME", 30, 3000, 400, .milliseconds, log: true),
        .knob("al.width", "WIDTH", 0, 150, 100, .percent),
        .knob("al.mix", "MIX", 0, 100, 35, .percent),
        .knob("al.output", "OUTPUT", -24, 12, 0, .decibels),
        .steps("al.sync", "PRE-DELAY SYNC", ReverbTiming.names),
        .knob("al.duck", "DUCK", 0, 24, 0, .decibels),
        .knob("al.duckThreshold", "DUCK THRESHOLD", -60, 0, -24, .decibels),
        .knob("al.duckRelease", "DUCK RELEASE", 30, 1500, 250, .milliseconds, log: true),
        .knob("al.wetLow", "WET LOW CUT", 20, 1000, 20, .hertz, log: true),
        .knob("al.wetHigh", "WET HIGH CUT", 1000, 20000, 20000, .hertz, log: true),
    ]
    static let ix = KitIndex(params)
    static let preDelay = ix["al.predelay"], size = ix["al.size"], decay = ix["al.decay"], diffusion = ix["al.diffusion"]
    static let shimmer = ix["al.shimmer"], shimmerPitch = ix["al.shimmerPitch"], freeze = ix["al.freeze"]
    static let reverse = ix["al.reverse"], reverseLen = ix["al.reverseLen"], mod = ix["al.mod"], modRate = ix["al.modRate"]
    static let lowCut = ix["al.lowcut"], highCut = ix["al.highcut"], shape = ix["al.shape"], shapeTime = ix["al.shapeTime"]
    static let width = ix["al.width"], mix = ix["al.mix"], output = ix["al.output"]
    static let sync = ix["al.sync"], duck = ix["al.duck"], duckThreshold = ix["al.duckThreshold"], duckRelease = ix["al.duckRelease"], wetLow = ix["al.wetLow"], wetHigh = ix["al.wetHigh"]

    /// SIZE → how much the line lengths are scaled (0.3× … 1.7×).
    static func sizeScale(_ size: Double) -> Double { 0.3 + 1.4 * min(max(size, 0), 100) / 100 }
    /// The feedback gain for a line of `seconds` that falls 60 dB over DECAY.
    static func lineGain(seconds: Double, decay: Double) -> Double { pow(10, -3 * seconds / max(decay, 0.05)) }

    /// What the face reads: the wet's level (dB), FREEZE's amount, the shape's gain now.
    enum Meter { static let level = 0, frozen = 1, shape = 2 }
}

/// A delay line kept in raw storage (one per network line, diffuser and tap).
private struct RawLine {
    var buffer: UnsafeMutablePointer<Float>
    var size: Int
    var write = 0
    init(capacity: Int) { size = max(capacity, 4); buffer = .allocate(capacity: size); buffer.initialize(repeating: 0, count: size) }
    func free() { buffer.deallocate() }
    mutating func clear() { buffer.update(repeating: 0, count: size); write = 0 }
    @inline(__always) mutating func push(_ x: Float) { buffer[write] = x; write += 1; if write >= size { write = 0 } }
    /// `d` samples back before the next push (fractional, linear).
    @inline(__always) func read(_ d: Float) -> Float {
        let dd = min(max(d, 1), Float(size - 2))
        let i = Int(dd), f = dd - Float(i)
        var a = write - i; if a < 0 { a += size }
        var b = a - 1; if b < 0 { b += size }
        return buffer[a] + (buffer[b] - buffer[a]) * f
    }
}

final class AfterlifeDSP: KitEffectDSP, KitClockedEffect, KitSidechainDSP {
    private var externalKey = ExternalDetectorKey()
    func setSidechain(left: UnsafePointer<Float>?, right: UnsafePointer<Float>?, frames: Int) {
        externalKey.set(left: left, right: right, frames: frames)
    }
    var transportClock: HostClockBox?
    var latencySamples: Int { 0 }
    var silentTailSeconds: Double { max(tail, ReverbTiming.maxSeconds + Afterlife.maxReverse * 2 + 1.5) }

    private var sampleRate = 48_000.0
    private var tail = 8.0
    private var lines: UnsafeMutablePointer<RawLine> = .allocate(capacity: 8)
    private var diffusers: UnsafeMutablePointer<RawLine> = .allocate(capacity: 4)
    private var preL = RawLine(capacity: 4), preR = RawLine(capacity: 4)
    /// MODULATION's per-line phase offsets (k·0.785 rad), for angle addition.
    private static let lfoSin: [Float] = (0..<8).map { sinf(Float($0) * 0.785) }
    private static let lfoCos: [Float] = (0..<8).map { cosf(Float($0) * 0.785) }
    /// SHIMMER: one rotating-tap shifter on each of the first four lines (same taps' sweep).
    private var shifts: UnsafeMutablePointer<RawLine> = .allocate(capacity: 8)
    private var revL = RawLine(capacity: 4), revR = RawLine(capacity: 4)
    private var prepared = false
    // Per line: damping, state, length now (slews toward SIZE's), LFO phase.
    private let lowState = UnsafeMutablePointer<Float>.allocate(capacity: 8)
    private let highState = UnsafeMutablePointer<Float>.allocate(capacity: 8)
    private let dcState = UnsafeMutablePointer<Float>.allocate(capacity: 16)
    private let length = UnsafeMutablePointer<Float>.allocate(capacity: 8)
    private let feedback = UnsafeMutablePointer<Float>.allocate(capacity: 8)
    private let lineOut = UnsafeMutablePointer<Float>.allocate(capacity: 8)
    private var lfoPhase = 0.0
    private var diffLength: (Float, Float, Float, Float) = (1, 1, 1, 1)
    // SHIMMER's rotating taps.
    private var shiftPhase: Float = 0
    // REVERSE: where each of the two pieces started and how far in it is.
    private var revAt: (Int, Int) = (0, 0)
    private var revCount = 0
    // FREEZE, DECAY SHAPE.
    private var frozen: Float = 0
    private var envFast: Float = 0, envSlow: Float = 0, shapeGain: Float = 1, gateHold = 0
    private var level: Float = 0
    private var widthRamp = GainRamp(), mixRamp = GainRamp()
    private var duck = ReverbDucking(), wetEQ = ReverbWetEQ()
    private var preNow: Float = -1, preNext: Float = -1, preFade: Float = 1
    private var previousSync = 0, leavingSync = false

    deinit {
        free()
        lines.deallocate(); diffusers.deallocate(); shifts.deallocate()
        for p in [lowState, highState, dcState, length, feedback, lineOut] { p.deallocate() }
    }

    private func free() {
        guard prepared else { return }
        for k in 0..<8 { lines[k].free() }
        for k in 0..<4 { diffusers[k].free() }
        for k in 0..<8 { shifts[k].free() }
        preL.free(); preR.free(); revL.free(); revR.free()
        prepared = false
    }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        free()
        _ = AfterlifeDSP.lfoSin.count + AfterlifeDSP.lfoCos.count   // built here, never on the audio thread
        self.sampleRate = sampleRate
        transportClock = ModuleClock.host; _ = ReverbTiming.beats.count
        let maxScale = Afterlife.sizeScale(100)
        for k in 0..<8 {
            let n = Int(Afterlife.lineMs[k] * 0.001 * maxScale * sampleRate + 0.004 * sampleRate) + 8
            (lines + k).initialize(to: RawLine(capacity: n))
        }
        for k in 0..<4 { (diffusers + k).initialize(to: RawLine(capacity: Int(Afterlife.diffuserMs[k] * 0.001 * maxScale * sampleRate) + 8)) }
        preL = RawLine(capacity: Int(ReverbTiming.maxSeconds * sampleRate) + 8)
        preR = RawLine(capacity: Int(ReverbTiming.maxSeconds * sampleRate) + 8)
        for k in 0..<8 { (shifts + k).initialize(to: RawLine(capacity: Int(0.12 * sampleRate))) }
        revL = RawLine(capacity: Int(Afterlife.maxReverse * 2.2 * sampleRate) + 8)
        revR = RawLine(capacity: Int(Afterlife.maxReverse * 2.2 * sampleRate) + 8)
        prepared = true
        reset()
    }

    func reset() {
        externalKey.clear()
        guard prepared else { return }
        for k in 0..<8 { lines[k].clear(); lowState[k] = 0; highState[k] = 0; lineOut[k] = 0 }
        for k in 0..<16 { dcState[k] = 0 }
        for k in 0..<4 { diffusers[k].clear() }
        for k in 0..<8 { shifts[k].clear() }
        preL.clear(); preR.clear(); revL.clear(); revR.clear()
        for k in 0..<8 { length[k] = Float(Afterlife.lineMs[k] * 0.001 * Afterlife.sizeScale(60) * sampleRate) }
        diffLength = (1, 1, 1, 1)
        lfoPhase = 0; shiftPhase = 0; revAt = (0, 0); revCount = 0
        frozen = 0; envFast = 0; envSlow = 0; shapeGain = 1; gateHold = 0; level = 0
        widthRamp = GainRamp(); mixRamp = GainRamp()
        duck.reset(); wetEQ.reset()
        preNow = -1; preNext = -1; preFade = 1; previousSync = 0; leavingSync = false
    }

    func meter(_ out: UnsafeMutablePointer<Float>) {
        out[Afterlife.Meter.level] = 20 * log10f(max(level, 1e-6))
        out[Afterlife.Meter.frozen] = frozen
        out[Afterlife.Meter.shape] = shapeGain
    }

    @inline(__always) private static func soft(_ x: Float) -> Float {
        // Untouched under 0.5; bends to a ceiling of 1.5 above.
        let a = abs(x)
        if a <= 0.5 { return x }
        let y = 0.5 + SuperSampler.fastTanh((a - 0.5)) * 1.0
        return x < 0 ? -y : y
    }

    func process(_ block: StereoBlock, _ v: KitValues) {
        defer { externalKey.clear() }
        guard prepared else { return }
        let key = externalKey
        let frames = block.frames
        let scale = Afterlife.sizeScale(v[Afterlife.size])
        let decay = v[Afterlife.decay]
        let freezeOn = v.on(Afterlife.freeze)
        let frozenStep = Float(1 / (0.03 * sampleRate))
        let shimmerAmt = Float(v[Afterlife.shimmer] / 100)
        let semis = Afterlife.shimmerSemitones[min(max(v.int(Afterlife.shimmerPitch), 0), Afterlife.shimmerSemitones.count - 1)]
        let ratio = Float(pow(2, semis / 12))
        let shiftWindow = Float(0.05 * sampleRate)
        let shiftStep = (1 - ratio) / shiftWindow          // the taps' sweep per sample, in windows
        let diff = Float(0.72 * v[Afterlife.diffusion] / 100)
        let modDepth = Float(v[Afterlife.mod] / 100 * 0.0012 * sampleRate)
        let modStep = v[Afterlife.modRate] / sampleRate
        let lowCoef = DAWOnePole.coefficient(frequency: v[Afterlife.lowCut], sampleRate: sampleRate)
        let highCoef = DAWOnePole.coefficient(frequency: v[Afterlife.highCut], sampleRate: sampleRate)
        let sync = v.int(Afterlife.sync)
        let pre = Float(ReverbTiming.seconds(sync, tempo: transportClock?.tempo ?? ModuleClock.tempo, free: min(max(v[Afterlife.preDelay], 0), 500) * 0.001) * sampleRate)
        if sync == 0 && previousSync > 0 { leavingSync = true }
        if sync > 0 { leavingSync = false }
        previousSync = sync
        if preNow < 0 || (sync == 0 && !leavingSync) { preNow = pre; preNext = pre; preFade = 1 }
        if leavingSync && preFade >= 1 && abs(preNow - pre) < 0.5 { leavingSync = false }
        let fadeStep = Float(1 / (0.005 * sampleRate))
        duck.configure(depthDB: v.f(Afterlife.duck), thresholdDB: v.f(Afterlife.duckThreshold), releaseMS: v.f(Afterlife.duckRelease), sampleRate: sampleRate)
        wetEQ.configure(low: v[Afterlife.wetLow], high: v[Afterlife.wetHigh], rate: sampleRate)
        let reverseAmt = Float(v[Afterlife.reverse] / 100)
        let pieceLen = max(64, Int(v[Afterlife.reverseLen] * 0.001 * sampleRate))
        let shape = v.int(Afterlife.shape)
        let shapeSeconds = v[Afterlife.shapeTime] * 0.001
        let shapeCoef = Float(1 / (shapeSeconds * sampleRate))
        let envFastCoef = Float(1 - exp(-1 / (0.005 * sampleRate))), envSlowCoef = Float(1 - exp(-1 / (0.25 * sampleRate)))
        let holdFrames = Int(shapeSeconds * sampleRate)
        widthRamp.set(Float(v[Afterlife.width] / 100))
        mixRamp.set(MixLaw.wet(Float(v[Afterlife.mix] / 100)))
        widthRamp.begin(frames: frames); mixRamp.begin(frames: frames)
        let out = Float(pow(10, v[Afterlife.output] / 20))
        // Per line: where SIZE puts it and its feedback for DECAY.
        var aims = (Float(0), Float(0), Float(0), Float(0), Float(0), Float(0), Float(0), Float(0))
        withUnsafeMutableBytes(of: &aims) { raw in
            let a = raw.baseAddress!.assumingMemoryBound(to: Float.self)
            for k in 0..<8 {
                // Whole samples: a frozen network (no modulation) reads without interpolation loss.
                a[k] = Float((Afterlife.lineMs[k] * 0.001 * scale * sampleRate).rounded())
                feedback[k] = Float(Afterlife.lineGain(seconds: Double(length[k]) / sampleRate, decay: decay))
            }
        }
        let dAims = (Float(Afterlife.diffuserMs[0] * 0.001 * scale * sampleRate), Float(Afterlife.diffuserMs[1] * 0.001 * scale * sampleRate),
                     Float(Afterlife.diffuserMs[2] * 0.001 * scale * sampleRate), Float(Afterlife.diffuserMs[3] * 0.001 * scale * sampleRate))
        if diffLength.0 <= 1 { diffLength = dAims }
        tail = freezeOn ? 3600 : decay * 1.6 + Double(pre) / sampleRate + Double(pieceLen) * 2 / sampleRate
        var peak: Float = 0

        for i in 0..<frames {
            let inL = block.left[i], inR = block.right[i]
            frozen = freezeOn ? min(frozen + frozenStep, 1) : max(frozen - frozenStep, 0)
            // PRE-DELAY.
            preL.push(inL); preR.push(inR)
            if preFade >= 1 && abs(preNow - pre) >= 0.5 { preNext = pre; preFade = 0 }
            let preA = 0.5 * ((preNow < 1 ? inL : preL.read(preNow + 1)) + (preNow < 1 ? inR : preR.read(preNow + 1)))
            var x = preA
            if preFade < 1 {
                let b = 0.5 * ((preNext < 1 ? inL : preL.read(preNext + 1)) + (preNext < 1 ? inR : preR.read(preNext + 1)))
                x += (b - preA) * preFade; preFade = min(1, preFade + fadeStep)
                if preFade >= 1 { preNow = preNext }
            }
            x *= 1 - frozen
            // DIFFUSION: four all-passes, lengths following SIZE slowly.
            diffLength.0 += (dAims.0 - diffLength.0) * 0.0005; diffLength.1 += (dAims.1 - diffLength.1) * 0.0005
            diffLength.2 += (dAims.2 - diffLength.2) * 0.0005; diffLength.3 += (dAims.3 - diffLength.3) * 0.0005
            x = allpass(0, x, diffLength.0, diff); x = allpass(1, x, diffLength.1, diff)
            x = allpass(2, x, diffLength.2, diff); x = allpass(3, x, diffLength.3, diff)
            // The network: read each line (modulated), damp, mix.
            lfoPhase += modStep; if lfoPhase >= 1 { lfoPhase -= 1 }
            // One sine and cosine per sample; each line's phase (k·45°) by angle addition.
            let base = Float(2 * Double.pi * lfoPhase)
            let sinB = sinf(base) * modDepth * (1 - frozen), cosB = cosf(base) * modDepth * (1 - frozen)
            withUnsafeBytes(of: &aims) { raw in
                let a = raw.baseAddress!.assumingMemoryBound(to: Float.self)
                for k in 0..<8 {
                    length[k] += max(-0.25, min(0.25, a[k] - length[k]))
                    // MODULATION rests while frozen (a moving read would wear the held sound away).
                    let wobble = sinB * AfterlifeDSP.lfoCos[k] + cosB * AfterlifeDSP.lfoSin[k]
                    var y = lines[k].read(length[k] + wobble)
                    // Damping (off while frozen): high cut, then low cut.
                    let damp = 1 - frozen
                    let hs = y + highCoef * (highState[k] - y); highState[k] = hs
                    let ls = hs + lowCoef * (lowState[k] - hs); lowState[k] = ls
                    let damped = hs - ls
                    y += (damped - y) * damp
                    lineOut[k] = y
                }
            }
            // Hadamard 8 (unnormalised butterflies, then 1/√8).
            var h0 = lineOut[0] + lineOut[1], h1 = lineOut[0] - lineOut[1], h2 = lineOut[2] + lineOut[3], h3 = lineOut[2] - lineOut[3]
            var h4 = lineOut[4] + lineOut[5], h5 = lineOut[4] - lineOut[5], h6 = lineOut[6] + lineOut[7], h7 = lineOut[6] - lineOut[7]
            (h0, h2) = (h0 + h2, h0 - h2); (h1, h3) = (h1 + h3, h1 - h3); (h4, h6) = (h4 + h6, h4 - h6); (h5, h7) = (h5 + h7, h5 - h7)
            let m0 = h0 + h4, m4 = h0 - h4, m1 = h1 + h5, m5 = h1 - h5, m2 = h2 + h6, m6 = h2 - h6, m3 = h3 + h7, m7 = h3 - h7
            let norm: Float = 0.353_553_4
            // SHIMMER's taps: two read points sweeping through each line's shifter half a window
            // apart, each under a sin² window (the two windows always add to one).
            let sh = shimmerAmt * (1 - frozen)
            shiftPhase += shiftStep; if shiftPhase >= 1 { shiftPhase -= 1 } else if shiftPhase < 0 { shiftPhase += 1 }
            let p2 = shiftPhase + 0.5 >= 1 ? shiftPhase - 0.5 : shiftPhase + 0.5
            let w1 = sinf(Float.pi * shiftPhase)
            let tap1 = 2 + shiftPhase * shiftWindow, tap2 = 2 + p2 * shiftWindow, g1 = w1 * w1, g2 = 1 - g1   // sin² + cos² = 1
            let mixed = (m0, m1, m2, m3, m4, m5, m6, m7)
            withUnsafeBytes(of: mixed) { raw in
                let m = raw.baseAddress!.assumingMemoryBound(to: Float.self)
                for k in 0..<8 {
                    let g = feedback[k] + (1 - feedback[k]) * frozen
                    // SHIMMER: each line's mixed feedback through its own shifter, its share taken
                    // out of the plain feedback, so every line's loop gain stays at most g.
                    let z = m[k] * norm
                    var fb = g * z
                    // (always fed, so turning SHIMMER up finds a full shifter: no dip)
                    if k < 4 { shifts[k].push(z) }
                    if sh > 0 && k < 4 {
                        let pitched = shifts[k].read(tap1) * g1 + shifts[k].read(tap2) * g2
                        fb = g * ((1 - sh) * z + sh * pitched)
                    }
                    // DC block (a pole at 0.9995) and the soft limit.
                    let dc = fb - dcState[k] + 0.9995 * dcState[k + 8]
                    dcState[k] = fb; dcState[k + 8] = dc
                    fb = AfterlifeDSP.soft(dc)
                    lines[k].push(fb + x * (k < 4 ? 0.5 : -0.5))
                }
            }
            // The wet: even lines left, odd lines right.
            var wl = (lineOut[0] - lineOut[2] + lineOut[4] - lineOut[6]) * 0.5
            var wr = (lineOut[1] - lineOut[3] + lineOut[5] - lineOut[7]) * 0.5
            // REVERSE: two pieces half a length apart, each read back to front under a window.
            revL.push(wl); revR.push(wr)
            if reverseAmt > 0 {
                revCount += 1
                if revCount >= pieceLen / 2 { revCount = 0; revAt = (revAt.1, 0) }
                revAt.0 += 1; revAt.1 += 1
                var rl: Float = 0, rr: Float = 0
                for piece in 0..<2 {
                    let k = piece == 0 ? revAt.0 : revAt.1
                    guard k < pieceLen else { continue }
                    let t = Float(k) / Float(pieceLen)
                    let w = sinf(Float.pi * t); let ww = w * w
                    // k samples into the piece reads 2k back: the piece started k ago and runs backwards.
                    let d = Float(2 * k + 1)
                    rl += revL.read(d) * ww; rr += revR.read(d) * ww
                }
                wl += (rl - wl) * reverseAmt; wr += (rr - wr) * reverseAmt
            } else { revCount = 0; revAt = (pieceLen / 2, 0) }
            // DECAY SHAPE from the input's level.
            let a = max(abs(inL), abs(inR))
            envFast += (a - envFast) * envFastCoef
            envSlow += (a - envSlow) * envSlowCoef
            switch shape {
            case 1:                                           // GATED
                if envFast > 0.003 { gateHold = holdFrames } else if gateHold > 0 { gateHold -= 1 }
                let target: Float = gateHold > 0 ? 1 : 0
                shapeGain += (target - shapeGain) * (target > shapeGain ? 0.01 : 0.0015)
            case 2:                                           // SWELL
                if envFast > 0.003 && envFast > envSlow * 2.5 { shapeGain = max(0, shapeGain - 0.004) } else { shapeGain = min(1, shapeGain + shapeCoef) }
            case 3:                                           // DUCKED
                let target = 1 / (1 + 7 * min(envFast * 8, 1))
                shapeGain += (target - shapeGain) * (target < shapeGain ? 0.004 : shapeCoef * 4)
            default:
                shapeGain += (1 - shapeGain) * 0.004
            }
            wl *= shapeGain; wr *= shapeGain
            // WIDTH.
            let width = widthRamp.next()
            let mid = 0.5 * (wl + wr), side = 0.5 * (wl - wr) * width
            wl = mid + side; wr = mid - side
            (wl, wr) = wetEQ.wet(wl, wr)
            let (keyL, keyR) = key.pair(i, inL, inR)
            let dg = duck.gain(keyL, keyR)
            if v.f(Afterlife.duck) > 0 { wl *= dg; wr *= dg }
            peak = max(peak, abs(wl), abs(wr))
            let wet = mixRamp.next()
            block.left[i] = (inL * (1 - wet) + wl * wet) * out
            block.right[i] = (inR * (1 - wet) + wr * wet) * out
        }
        level = max(peak, level * 0.8)
    }

    /// One Schroeder all-pass on diffuser `k`.
    @inline(__always) private func allpass(_ k: Int, _ x: Float, _ len: Float, _ g: Float) -> Float {
        let d = diffusers[k].read(len)
        let w = x + g * d
        diffusers[k].push(w)
        return d - g * w
    }
}
