// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - FORMANT: vocal pitch and formant shifter (stock Audio FX)
//
// A voice is a buzz (the pitch and its harmonics) shaped by the throat and mouth: the spectral
// envelope, whose peaks are the formants. FORMANT lifts that envelope off the sound, moves it,
// and lays it back on the pitched or original voice. PITCH changes the notes separately from
// SHIFT, which changes the vowel shape.
//
//   SHIFT   −12 … +12 st   the whole envelope up (smaller, younger) or down (bigger, deeper).
//   PITCH   −24 … +24 st   pitch-synchronous note movement, independent of SHIFT.
//   LINK                    moves the formant envelope with PITCH for natural transposition.
//   ROBOT                   snaps the tracked voice to the nearest chromatic note.
//   TILT    −100 … +100 %  the envelope's balance: up brightens the upper formants and air,
//                          down warms the chest; ±7.2 dB at ±3 octaves from 1 kHz, ±12 dB at most.
//   DRIVE   0 … 100 %      warm saturation on the shifted voice, up to 20 dB into the curve.
//   MIX                    dry / wet on MixLaw; OUTPUT trims the result.
// SHIFT and TILT are the face's XY pad.
//
// How it runs (audio thread): a short-time Fourier transform, N = 1024 at 44.1 / 48 kHz (2048 at
// 88.2 / 96, 4096 above), Hann windows in and out, hops of N / 4; L and R ride one complex FFT.
// Every hop:
//   1. The envelope (every second hop, ~11 ms): the mono spectrum's log magnitude, its cepstrum (one inverse FFT), liftered
//      to the first 1.4 ms of quefrency with a cosine edge (a voice's pitch period is longer, so
//      the harmonics drop out and the formants stay), and back (one forward FFT).
//   2. The moved envelope: each bin reads the envelope at its frequency ÷ 2^(SHIFT / 12),
//      optionally adding the smoothed pitch movement when LINK is on.
//   3. Each bin's gain is moved envelope − envelope + TILT (in log), held within −30 … +24 dB,
//      and the same gain goes on L and R, preserving the stereo image.
// Then one inverse FFT and overlap-add. Latency = N + the pitch shifter's resting delay;
// the dry input and pitched reference are delayed to match for MIX and stage crossfades.
//
// With SHIFT and TILT at 0 and LINK off no FFT runs: the spectral stage is the pitched input.
// With PITCH, ROBOT and DRIVE also off the output is the input, delayed, bit for bit. Turning the
// stage on warms its frames for one window before fading in over 20 ms, so it never clicks.
// Allocation happens in `prepare` (main thread). Nothing in `process` allocates.

enum VocalFormant {
    static let params: [KitParam] = [
        .knob("formant.shift", "SHIFT", -12, 12, 0),
        .knob("formant.tilt", "TILT", -100, 100, 0, .percent),
        .knob("formant.drive", "DRIVE", 0, 100, 0, .percent),
        .knob("formant.mix", "MIX", 0, 100, 100, .percent),
        .knob("formant.output", "OUTPUT", -12, 12, 0, .decibels),
        // Appended to keep older saved value arrays aligned with SHIFT/TILT/DRIVE/MIX/OUTPUT.
        .knob("formant.pitch", "PITCH", -24, 24, 0),
        .toggle("formant.link", "LINK"),
        .toggle("formant.robot", "ROBOT")
    ]
    static let ix = KitIndex(params)
    static let shift = ix["formant.shift"], tilt = ix["formant.tilt"], drive = ix["formant.drive"]
    static let pitch = ix["formant.pitch"], link = ix["formant.link"], robot = ix["formant.robot"]
    static let mix = ix["formant.mix"], output = ix["formant.output"]

    static func fftSize(sampleRate: Double) -> Int { sampleRate <= 50_000 ? 1024 : sampleRate <= 100_000 ? 2048 : 4096 }
    static func latency(sampleRate: Double) -> Int {
        fftSize(sampleRate: sampleRate) + PitchLineShifter.baseDelay(sampleRate) - 1
    }
    static let overlap = 4
    /// The lifter: quefrencies kept for the envelope (seconds).
    static let lifterSeconds = 0.0014
    /// TILT at ±100 %: dB per octave from the 1 kHz pivot, and the most it gives or takes.
    static let tiltSlopeDB = 2.4, tiltLimitDB = 12.0, tiltPivotHz = 1000.0
    /// How far a bin's gain may go (dB).
    static let gainFloorDB = -30.0, gainCeilingDB = 24.0
    /// DRIVE at 100 %: the gain into the curve (dB).
    static let driveMaxDB: Float = 20
    /// The level that keeps its loudness through the drive curve (a −10 dBFS peak).
    static let driveReference: Float = 0.316

    /// TILT (%) at `hz`: the gain in dB.
    static func tiltDB(_ tilt: Double, hz: Double) -> Double {
        let o = log2(max(hz, 1) / tiltPivotHz)
        return min(max(tilt / 100 * tiltSlopeDB * o, -tiltLimitDB), tiltLimitDB)
    }

    enum Meter {
        static let inPeak = 0, outPeak = 1, shift = 2, tilt = 3, active = 4
    }
}

final class VocalFormantDSP: KitEffectDSP {
    private var sampleRate = 48_000.0
    private var n = 1024, hop = 256, bins = 513
    private var fft = KitFFT(size: 1024)
    private var prepared = false
    private var window: UnsafeMutablePointer<Float>!
    private var frameL: UnsafeMutablePointer<Float>!, frameR: UnsafeMutablePointer<Float>!
    private var inL: UnsafeMutablePointer<Float>!, inR: UnsafeMutablePointer<Float>!
    private var outL: UnsafeMutablePointer<Float>!, outR: UnsafeMutablePointer<Float>!
    private var accL: UnsafeMutablePointer<Float>!, accR: UnsafeMutablePointer<Float>!
    private var zRe: UnsafeMutablePointer<Float>!, zIm: UnsafeMutablePointer<Float>!
    private var cRe: UnsafeMutablePointer<Float>!, cIm: UnsafeMutablePointer<Float>!
    private var aR: UnsafeMutablePointer<Float>!, aI: UnsafeMutablePointer<Float>!
    private var bR: UnsafeMutablePointer<Float>!, bI: UnsafeMutablePointer<Float>!
    /// Per bin: the envelope (natural log) and TILT's gain (natural log) for `madeTilt`.
    private var env: UnsafeMutablePointer<Float>!, tiltLog: UnsafeMutablePointer<Float>!
    /// Per bin: octaves from the tilt pivot. Per quefrency: the lifter's weight.
    private var octaves: UnsafeMutablePointer<Float>!, lifter: UnsafeMutablePointer<Float>!
    private var lifterLength = 0
    /// The original input delayed by the reported latency: the dry path.
    private var dryL: UnsafeMutablePointer<Float>!, dryR: UnsafeMutablePointer<Float>!
    private var dryAt = 0
    /// The pitched path's dry reference, N samples behind the pitch shifter.
    private var pitchedL: UnsafeMutablePointer<Float>!, pitchedR: UnsafeMutablePointer<Float>!
    private var pitchedAt = 0
    private var tracker = PitchLineTracker()
    private var shifter = PitchLineShifter()
    private var pitchRatio: Float = 1
    private var linkedPitch: Float = 0
    private var tracking = false
    private var lastRobotHz: Float = -1
    private var robotCorrection: Float = 0
    private var robotRatio: Float = 1
    private var fill = 0
    private var madeTilt = Float.nan

    // Hop-rate state.
    private var shift: Float = 0, tilt: Float = 0
    private var hopCoef: Float = 0.2
    /// The spectral stage: running, how many hops it has warmed, and how much of it is heard.
    private var running = false, warmed = 0
    /// Hops since the envelope was last measured (it is measured every second hop).
    private var envelopeAge = 0
    private var stage: Float = 0, stageTarget: Float = 0
    // Sample-rate state.
    private var glide: Float = 0.01, stageGlide: Float = 0.001
    private var wet: Float = 1, drive: Float = 0, gain: Float = 1
    private var peakIn: Float = 0, peakOut: Float = 0
    /// The first block after a reset starts at the settings (no glide from the defaults).
    private var fresh = true

    var latencySamples: Int { VocalFormant.latency(sampleRate: sampleRate) }

    deinit { free() }

    private func free() {
        guard prepared else { return }
        for p in [window, frameL, frameR, inL, inR, outL, outR, accL, accR, zRe, zIm, cRe, cIm,
                  aR, aI, bR, bI, env, tiltLog, octaves, lifter, dryL, dryR, pitchedL, pitchedR] { p?.deallocate() }
        prepared = false
    }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        free()
        self.sampleRate = sampleRate
        n = VocalFormant.fftSize(sampleRate: sampleRate)
        hop = n / VocalFormant.overlap
        bins = n / 2 + 1
        fft = KitFFT(size: n)
        func buf(_ c: Int) -> UnsafeMutablePointer<Float> { let p = UnsafeMutablePointer<Float>.allocate(capacity: c); p.initialize(repeating: 0, count: c); return p }
        window = buf(n)
        for j in 0..<n { window[j] = 0.5 - 0.5 * Float(cos(2 * Double.pi * Double(j) / Double(n))) }
        frameL = buf(n); frameR = buf(n); accL = buf(n); accR = buf(n)
        zRe = buf(n); zIm = buf(n); cRe = buf(n); cIm = buf(n)
        inL = buf(hop); inR = buf(hop); outL = buf(hop); outR = buf(hop)
        aR = buf(bins); aI = buf(bins); bR = buf(bins); bI = buf(bins)
        env = buf(bins); tiltLog = buf(bins); octaves = buf(bins)
        for k in 0..<bins {
            let hz = max(Double(k) * sampleRate / Double(n), 1)
            octaves[k] = Float(log2(hz / VocalFormant.tiltPivotHz))
        }
        lifterLength = max(8, Int((VocalFormant.lifterSeconds * sampleRate).rounded()))
        lifter = buf(lifterLength)
        // Flat for the first 60 %, then a cosine down to nothing (no ringing from a hard cut).
        let flat = Double(lifterLength) * 0.6
        for q in 0..<lifterLength {
            let t = Double(q) <= flat ? 0 : (Double(q) - flat) / (Double(lifterLength) - flat)
            lifter[q] = Float(0.5 + 0.5 * cos(Double.pi * min(t, 1)))
        }
        dryL = buf(latencySamples); dryR = buf(latencySamples)
        pitchedL = buf(n); pitchedR = buf(n)
        tracker.prepare(sampleRate: sampleRate)
        shifter.prepare(sampleRate: sampleRate)
        hopCoef = Float(1 - exp(-Double(hop) / (0.02 * sampleRate)))
        glide = Float(1 - exp(-1 / (ControlGlide.seconds * sampleRate)))
        stageGlide = Float(1 - exp(-1 / (0.02 * sampleRate)))
        prepared = true
        reset()
    }

    func reset() {
        guard prepared else { return }
        for p in [frameL, frameR, accL, accR, pitchedL, pitchedR] { p!.update(repeating: 0, count: n) }
        dryL.update(repeating: 0, count: latencySamples); dryR.update(repeating: 0, count: latencySamples)
        for p in [inL, inR, outL, outR] { p!.update(repeating: 0, count: hop) }
        dryAt = 0; pitchedAt = 0; fill = 0
        tracker.reset(); shifter.reset(); tracking = false; pitchRatio = 1; linkedPitch = 0
        lastRobotHz = -1; robotCorrection = 0; robotRatio = 1
        running = false; warmed = 0; envelopeAge = 0; stage = 0; stageTarget = 0
        shift = 0; tilt = 0; madeTilt = .nan
        wet = 1; drive = 0; gain = 1
        peakIn = 0; peakOut = 0
        fresh = true
    }

    func meter(_ out: UnsafeMutablePointer<Float>) {
        out[VocalFormant.Meter.inPeak] = peakIn
        out[VocalFormant.Meter.outPeak] = peakOut
        out[VocalFormant.Meter.shift] = shift
        out[VocalFormant.Meter.tilt] = tilt
        out[VocalFormant.Meter.active] = stage
    }

    func process(_ block: StereoBlock, _ v: KitValues) {
        guard prepared, block.frames > 0 else { return }
        let targetShift = min(max(v.f(VocalFormant.shift), -12), 12)
        let targetPitch = min(max(v.f(VocalFormant.pitch), -24), 24)
        let linked = v.on(VocalFormant.link), robot = v.on(VocalFormant.robot)
        let baseRatio = powf(2, targetPitch / 12)
        let needsTracking = abs(targetPitch) > 0.0005 || robot
        let targetTilt = min(max(v.f(VocalFormant.tilt), -100), 100)
        let targetWet = MixLaw.wet(v.f(VocalFormant.mix) / 100)
        let targetDrive = min(max(v.f(VocalFormant.drive) / 100, 0), 1)
        let targetGain = powf(10, min(max(v.f(VocalFormant.output), -12), 12) / 20)
        if fresh { wet = targetWet; drive = targetDrive; gain = targetGain; fresh = false }
        let wantsStage = abs(targetShift) > 0.0005 || abs(targetTilt) > 0.005 || (linked && (abs(targetPitch) > 0.0005 || robot))
        if wantsStage && !running {
            // Start from where the settings are; the stage fades in once its frames are full.
            running = true; warmed = 0
            shift = targetShift + (linked ? targetPitch : 0); tilt = targetTilt
        }
        stageTarget = wantsStage && warmed >= VocalFormant.overlap ? 1 : 0
        var inPeak: Float = 0, outPeak: Float = 0
        var i = 0
        let frames = block.frames
        while i < frames {
            let m = min(hop - fill, frames - i)
            for k in 0..<m {
                let x = block.left[i + k], y = block.right[i + k]
                if needsTracking {
                    if !tracking { tracker.reset(); tracking = true }
                    tracker.push((x + y) * 0.5)
                } else { tracking = false }
                let hz = tracking ? tracker.hz : 0
                if hz != lastRobotHz {
                    lastRobotHz = hz
                    if hz > 0 {
                        let note = 69 + 12 * log2f(hz / 440)
                        robotCorrection = note.rounded() - note
                        robotRatio = powf(2, robotCorrection / 12)
                    } else { robotCorrection = 0; robotRatio = 1 }
                }
                let desiredPitch = targetPitch + (robot ? robotCorrection : 0)
                let desiredRatio = baseRatio * (robot ? robotRatio : 1)
                pitchRatio += (desiredRatio - pitchRatio) * glide
                linkedPitch += (desiredPitch - linkedPitch) * glide
                shifter.ratio = pitchRatio
                let period = hz > 0 ? Float(sampleRate) / hz : 0
                let (px, py) = shifter.process(x, y, period: period)
                inL[fill + k] = px; inR[fill + k] = py
                inPeak = max(inPeak, max(abs(x), abs(y)))
                // Dry stays at the original pitch; both paths report the same total latency.
                let dl = dryL[dryAt], dr = dryR[dryAt]
                dryL[dryAt] = x; dryR[dryAt] = y
                dryAt = dryAt + 1 == latencySamples ? 0 : dryAt + 1
                let pl = pitchedL[pitchedAt], pr = pitchedR[pitchedAt]
                pitchedL[pitchedAt] = px; pitchedR[pitchedAt] = py
                pitchedAt = pitchedAt + 1 == n ? 0 : pitchedAt + 1
                stage += (stageTarget - stage) * stageGlide
                if abs(stageTarget - stage) < 1e-6 { stage = stageTarget }
                wet += (targetWet - wet) * glide
                drive += (targetDrive - drive) * glide
                gain += (targetGain - gain) * glide
                if abs(targetWet - wet) < 1e-7 { wet = targetWet }
                if abs(targetDrive - drive) < 1e-7 { drive = targetDrive }
                if abs(targetGain - gain) < 1e-7 { gain = targetGain }
                var sl = pl, sr = pr
                if stage > 0 { sl += (outL[fill + k] - pl) * stage; sr += (outR[fill + k] - pr) * stage }
                if drive > 0 { (sl, sr) = saturate(sl, sr) }
                var yl = dl, yr = dr
                if wet != 0 { yl += (sl - dl) * wet; yr += (sr - dr) * wet }
                if gain != 1 { yl *= gain; yr *= gain }
                yl = yl.isFinite ? yl : 0; yr = yr.isFinite ? yr : 0
                block.left[i + k] = yl; block.right[i + k] = yr
                outPeak = max(outPeak, max(abs(yl), abs(yr)))
            }
            fill += m
            i += m
            if fill == hop {
                fill = 0
                runHop(targetShift: targetShift + (linked ? linkedPitch : 0), targetTilt: targetTilt, wantsStage: wantsStage)
            }
        }
        peakIn = inPeak; peakOut = outPeak
    }

    /// DRIVE: a tanh curve with a little lean (second harmonic), level-matched at −10 dBFS.
    @inline(__always) private func saturate(_ l: Float, _ r: Float) -> (Float, Float) {
        let g = powf(10, drive * VocalFormant.driveMaxDB / 20)
        let bias = 0.12 * drive
        let ref = VocalFormant.driveReference
        let norm = ref / max(Shaper.tube(g * ref, bias: bias), 1e-6)
        let wl = Shaper.tube(g * l, bias: bias) * norm, wr = Shaper.tube(g * r, bias: bias) * norm
        // Fade the curve in from DRIVE 0, so the first percent is not a jump.
        let a = min(drive * 10, 1)
        return (l + (wl - l) * a, r + (wr - r) * a)
    }

    // MARK: Hop

    private func runHop(targetShift: Float, targetTilt: Float, wantsStage: Bool) {
        let keep = n - hop
        frameL.update(from: frameL + hop, count: keep); (frameL + keep).update(from: inL, count: hop)
        frameR.update(from: frameR + hop, count: keep); (frameR + keep).update(from: inR, count: hop)
        guard running else { return }
        if !wantsStage && stage == 0 {
            // At rest: stop the FFTs; the next start warms its overlap-add again.
            running = false
            accL.update(repeating: 0, count: n); accR.update(repeating: 0, count: n)
            outL.update(repeating: 0, count: hop); outR.update(repeating: 0, count: hop)
            return
        }
        if warmed < VocalFormant.overlap { warmed += 1 }
        shift += (targetShift - shift) * hopCoef
        tilt += (targetTilt - tilt) * hopCoef
        if abs(targetShift - shift) < 1e-4 { shift = targetShift }
        if abs(targetTilt - tilt) < 1e-3 { tilt = targetTilt }

        for j in 0..<n { zRe[j] = frameL[j] * window[j]; zIm[j] = frameR[j] * window[j] }
        fft.transform(zRe, zIm, inverse: false)
        let half = n / 2
        for k in 0..<bins {
            let j = (n - k) & (n - 1)
            let xr = zRe[k], xi = zIm[k], yr = zRe[j], yi = -zIm[j]
            aR[k] = 0.5 * (xr + yr); aI[k] = 0.5 * (xi + yi)
            bR[k] = 0.5 * (xi - yi); bI[k] = -0.5 * (xr - yr)
        }
        // The envelope every second hop (~11 ms at 48 kHz: faster than a vowel changes), and
        // always on a stage's first hop.
        if warmed == 1 || envelopeAge >= 1 { envelope(); envelopeAge = 0 } else { envelopeAge += 1 }
        if tilt != madeTilt { makeTilt() }

        // The moved envelope over the envelope, plus TILT, as a gain on each bin.
        let ratio = powf(2, -shift / 12)
        let lo = Float(VocalFormant.gainFloorDB * 0.115_129_25), hi = Float(VocalFormant.gainCeilingDB * 0.115_129_25)
        let last = bins - 1
        for k in 0..<bins {
            let src = Float(k) * ratio
            let s = Int(src)
            let moved: Float
            if s >= last { moved = env[last] } else { let f = src - Float(s); moved = env[s] + (env[s + 1] - env[s]) * f }
            let g = expf(min(max(moved - env[k] + tiltLog[k], lo), hi))
            aR[k] *= g; aI[k] *= g; bR[k] *= g; bI[k] *= g
        }

        // Back to one complex spectrum (W = L + i·R and its mirror), one inverse FFT.
        for k in 0..<bins { zRe[k] = aR[k] - bI[k]; zIm[k] = aI[k] + bR[k] }
        for k in 1..<half { zRe[n - k] = aR[k] + bI[k]; zIm[n - k] = -aI[k] + bR[k] }
        fft.transform(zRe, zIm, inverse: true)
        // Hann in and out at 4× overlap sums to 1.5 (the inverse already divides by N).
        let norm: Float = 1 / 1.5
        for j in 0..<n {
            let w = window[j] * norm
            accL[j] += zRe[j] * w
            accR[j] += zIm[j] * w
        }
        outL.update(from: accL, count: hop); outR.update(from: accR, count: hop)
        accL.update(from: accL + hop, count: keep); accR.update(from: accR + hop, count: keep)
        (accL + keep).update(repeating: 0, count: hop); (accR + keep).update(repeating: 0, count: hop)
    }

    /// The mono spectrum's smooth log-magnitude envelope into `env` (cepstral lifter).
    private func envelope() {
        let half = n / 2
        for k in 0..<bins {
            let mr = aR[k] + bR[k], mi = aI[k] + bI[k]
            cRe[k] = 0.5 * logf(mr * mr + mi * mi + 1e-12)     // ln |M|, M = L + R
            cIm[k] = 0
        }
        for k in 1..<half { cRe[n - k] = cRe[k]; cIm[n - k] = 0 }
        fft.transform(cRe, cIm, inverse: true)
        // Keep the low quefrencies (both ends of the even cepstrum), drop the rest.
        let q = min(lifterLength, half)
        cRe[0] *= lifter[0]; cIm[0] = 0
        for t in 1..<q {
            cRe[t] *= lifter[t]; cRe[n - t] *= lifter[t]
            cIm[t] = 0; cIm[n - t] = 0
        }
        if q <= n - q { for t in q...(n - q) { cRe[t] = 0; cIm[t] = 0 } }
        fft.transform(cRe, cIm, inverse: false)
        for k in 0..<bins { env[k] = cRe[k] }
    }

    private func makeTilt() {
        madeTilt = tilt
        let perOctave = tilt / 100 * Float(VocalFormant.tiltSlopeDB)
        let limit = Float(VocalFormant.tiltLimitDB)
        for k in 0..<bins {
            tiltLog[k] = min(max(perOctave * octaves[k], -limit), limit) * 0.115_129_25
        }
    }
}
