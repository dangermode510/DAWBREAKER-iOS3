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
//   LINK                    lets the formants ride with PITCH (higher notes, a smaller voice; the
//                          classic transposed sound). Off, PITCH keeps the singer's formants.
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
//   1. The envelope (every second hop, ~11 ms), measured on the voice as sung (before the pitch
//      shifter, where the harmonics are as close together as the singer made them): stereo-energy
//      log magnitude (no L/R phase cancellation), each bin raised to the loudest within half a
//      harmonic spacing and the bins under the fundamental held at its level. The cepstrum
//      (one inverse FFT) is liftered to 60 % of the sung period (up to 3 ms, 2.2 ms without a
//      detected pitch) with a cosine edge, and back (one forward FFT).
//   2. Where the formants should be and where they are: the envelope read at f ÷ 2^(SHIFT / 12)
//      (plus PITCH when LINK is on) and at f ÷ 2^(PITCH moved / 12), as the shifter carried the
//      formants with the notes. Neither read goes under the sung fundamental. The core vowel
//      range still shifts while tracking acquires; upper air is protected through consonants
//      and breaths, rather than turning SHIFT off on the whole signal.
//   3. Each bin's gain is wanted envelope − present envelope + TILT (in log), held within
//      −30 … +30 dB. A bounded stereo-energy match keeps the vowel from collapsing or surging
//      just because the envelope moved; TILT deliberately retains its level change. The same
//      gain goes on L and R, preserving the stereo image.
// Then one inverse FFT and overlap-add. The spectral latency is N + the pitch shifter's resting
// delay; a fixed 23-sample 2x half-band drive stage follows it. Both the shifted voice and the
// unshifted dry branch are aligned to that stage even when DRIVE is zero.
//
// With SHIFT and TILT at 0 and PITCH and ROBOT off (or LINK on) no FFT runs: the spectral stage is
// the pitched input. With DRIVE also off the output is the input, delayed, bit for bit. Turning the
// stage on during playback warms its frames then fades in smoothly. On a fresh insert/reset
// the overlap-add begins immediately; the first audible sample already takes the wet path.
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
    static func spectralLatency(sampleRate: Double) -> Int {
        fftSize(sampleRate: sampleRate) + PitchLineShifter.baseDelay(sampleRate) - 1
    }
    static func latency(sampleRate: Double) -> Int {
        spectralLatency(sampleRate: sampleRate) + Oversampler2x.latency
    }
    static let overlap = 4
    /// The lifter: quefrencies kept for the envelope (seconds) without a pitch, and the most with one.
    static let lifterSeconds = 0.0022, longestLifterSeconds = 0.003
    /// TILT at ±100 %: dB per octave from the 1 kHz pivot, and the most it gives or takes.
    static let tiltSlopeDB = 2.4, tiltLimitDB = 12.0, tiltPivotHz = 1000.0
    /// The envelope's floor while no pitch is heard (a breath, a consonant).
    static let unpitchedFloorHz = 90.0
    /// How far a bin's gain may go (dB).
    static let gainFloorDB = -30.0, gainCeilingDB = 30.0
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

/// Half-band oversampling only for the nonlinear DRIVE stage; no FFT or pitch tracking work
/// is added. At zero DRIVE the oversamplers sleep and the aligned processed voice is exact.
/// A constant host latency also keeps automation from changing compensation or dropping a voice.
final class FormantDriveAA {
    private let osL = Oversampler2x(), osR = Oversampler2x()
    // Fixed integer-delay ring for the undriven shifted voice. The parent already holds
    // the unshifted original in its latency ring; no duplicate per-sample dry delay.
    private let wetDelayL = UnsafeMutablePointer<Float>.allocate(capacity: Oversampler2x.latency)
    private let wetDelayR = UnsafeMutablePointer<Float>.allocate(capacity: Oversampler2x.latency)
    private var delayAt = 0
    private var lastDrive: Float = -1, gain: Float = 1, bias: Float = 0, norm: Float = 1, amount: Float = 0
    private var wasActive = false

    init() {
        wetDelayL.initialize(repeating: 0, count: Oversampler2x.latency)
        wetDelayR.initialize(repeating: 0, count: Oversampler2x.latency)
    }
    deinit { wetDelayL.deallocate(); wetDelayR.deallocate() }
    func reset() {
        osL.reset(); osR.reset(); delayAt = 0
        wetDelayL.update(repeating: 0, count: Oversampler2x.latency)
        wetDelayR.update(repeating: 0, count: Oversampler2x.latency)
        lastDrive = -1; wasActive = false
    }
    @inline(__always) func process(_ l: Float, _ r: Float, drive: Float) -> (Float, Float) {
        let wl = wetDelayL[delayAt], wr = wetDelayR[delayAt]
        wetDelayL[delayAt] = l; wetDelayR[delayAt] = r
        delayAt += 1
        if delayAt == Oversampler2x.latency { delayAt = 0 }
        if drive <= 0 {
            if wasActive { osL.reset(); osR.reset(); wasActive = false }
            return (wl, wr)
        }
        // The control glides already happen at sample rate; avoid recomputing their transcendental
        // and level reference when the knob is held. The exact original tube curve is retained.
        if drive != lastDrive {
            lastDrive = drive
            gain = powf(10, drive * VocalFormant.driveMaxDB / 20); bias = 0.12 * drive
            let ref = VocalFormant.driveReference
            norm = ref / max(Shaper.tube(gain * ref, bias: bias), 1e-6)
            amount = min(drive * 10, 1)
        }
        wasActive = true
        let (l0, l1) = osL.upsample(l), (r0, r1) = osR.upsample(r)
        let bl = Shaper.tanhFast(bias)
        @inline(__always) func tube(_ x: Float) -> Float { (Shaper.tanhFast(gain * x + bias) - bl) * norm }
        let yl = osL.downsample(tube(l0), tube(l1)), yr = osR.downsample(tube(r0), tube(r1))
        return (wl + (yl - wl) * amount, wr + (yr - wr) * amount)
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
    /// The unshifted stereo voice: envelope estimates use energy, not a phase-cancelling sum.
    private var frameDryL: UnsafeMutablePointer<Float>!, frameDryR: UnsafeMutablePointer<Float>!
    private var inDryL: UnsafeMutablePointer<Float>!, inDryR: UnsafeMutablePointer<Float>!
    private var outL: UnsafeMutablePointer<Float>!, outR: UnsafeMutablePointer<Float>!
    private var accL: UnsafeMutablePointer<Float>!, accR: UnsafeMutablePointer<Float>!
    private var zRe: UnsafeMutablePointer<Float>!, zIm: UnsafeMutablePointer<Float>!
    private var cRe: UnsafeMutablePointer<Float>!, cIm: UnsafeMutablePointer<Float>!
    private var aR: UnsafeMutablePointer<Float>!, aI: UnsafeMutablePointer<Float>!
    private var bR: UnsafeMutablePointer<Float>!, bI: UnsafeMutablePointer<Float>!
    /// Per bin: the envelope (natural log) and TILT's gain (natural log) for `madeTilt`.
    private var env: UnsafeMutablePointer<Float>!, tiltLog: UnsafeMutablePointer<Float>!, binGain: UnsafeMutablePointer<Float>!
    /// Per bin: octaves from the tilt pivot.
    private var octaves: UnsafeMutablePointer<Float>!
    private var lifterLength = 0, longestLifter = 0
    /// The original input delayed by the reported latency: the dry path.
    private var dryL: UnsafeMutablePointer<Float>!, dryR: UnsafeMutablePointer<Float>!
    private var dryAt = 0
    /// The pitched path's dry reference, N samples behind the pitch shifter.
    private var pitchedL: UnsafeMutablePointer<Float>!, pitchedR: UnsafeMutablePointer<Float>!
    private var pitchedAt = 0
    private var tracker = PitchLineTracker()
    private var shifter = PitchLineShifter()
    private var pitchRatio: Float = 1, pitchPath: Float = 0
    private var previousManualPitch: Float = 0, movingManualPitch = false
    private var voiceInput = PitchVoiceInput()
    private var tracking = false
    private var heldHz: Float = 0, holdLeft = 0
    private var holdFrames = 1920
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
    private var warmFromSilence = false
    /// Hops since the envelope was last measured (it is measured every second hop).
    private var envelopeAge = 0
    /// The bin under which the envelope is held (the sung fundamental).
    private var envelopeFloor: Float = 1
    /// 1 while a pitch is heard, gliding to 0 through consonants and breaths (per hop).
    /// Used only to protect upper air, never to disable a manual formant shift.
    private var voicing: Float = 0, voicingCoef: Float = 0.4
    private var stage: Float = 0, stageTarget: Float = 0
    // Sample-rate state.
    private var glide: Float = 0.01, stageGlide: Float = 0.001, pitchGlide: Float = 0.002
    private var wet: Float = 1, drive: Float = 0, gain: Float = 1
    private var peakIn: Float = 0, peakOut: Float = 0
    /// The first block after a reset starts at the settings (no glide from the defaults).
    private var fresh = true
    private let driveAA = FormantDriveAA()
    // The dry ring spans total latency; shorter pitch-analysis reads still use their original offsets.

    var latencySamples: Int { VocalFormant.latency(sampleRate: sampleRate) }

    deinit { free() }

    private func free() {
        guard prepared else { return }
        for p in [window, frameL, frameR, frameDryL, frameDryR, inL, inR, inDryL, inDryR, outL, outR, accL, accR, zRe, zIm, cRe, cIm,
                  aR, aI, bR, bI, env, tiltLog, binGain, octaves, dryL, dryR, pitchedL, pitchedR] { p?.deallocate() }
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
        frameL = buf(n); frameR = buf(n); frameDryL = buf(n); frameDryR = buf(n); accL = buf(n); accR = buf(n)
        zRe = buf(n); zIm = buf(n); cRe = buf(n); cIm = buf(n)
        inL = buf(hop); inR = buf(hop); inDryL = buf(hop); inDryR = buf(hop); outL = buf(hop); outR = buf(hop)
        aR = buf(bins); aI = buf(bins); bR = buf(bins); bI = buf(bins)
        env = buf(bins); tiltLog = buf(bins); binGain = buf(bins); octaves = buf(bins)
        for k in 0..<bins {
            let hz = max(Double(k) * sampleRate / Double(n), 1)
            octaves[k] = Float(log2(hz / VocalFormant.tiltPivotHz))
        }
        lifterLength = max(8, Int((VocalFormant.lifterSeconds * sampleRate).rounded()))
        longestLifter = max(8, Int((VocalFormant.longestLifterSeconds * sampleRate).rounded()))
        dryL = buf(latencySamples); dryR = buf(latencySamples)
        pitchedL = buf(n); pitchedR = buf(n)
        tracker.prepare(sampleRate: sampleRate)
        tracker.fastAcquire = true
        tracker.minimumMeanSquare = 1e-7
        voiceInput.prepare(sampleRate: sampleRate)
        holdFrames = Int(0.04 * sampleRate)
        shifter.prepare(sampleRate: sampleRate)
        hopCoef = Float(1 - exp(-Double(hop) / (0.02 * sampleRate)))
        voicingCoef = Float(1 - exp(-Double(hop) / (0.01 * sampleRate)))
        glide = Float(1 - exp(-1 / (ControlGlide.seconds * sampleRate)))
        stageGlide = Float(1 - exp(-1 / (0.02 * sampleRate)))
        // A continuously moving read head must not step into unwritten samples even
        // during a large manual pitch change. Other controls keep their normal glide.
        pitchGlide = Float(1 - exp(-1 / (0.012 * sampleRate)))
        prepared = true
        reset()
    }

    func reset() {
        guard prepared else { return }
        for p in [frameL, frameR, frameDryL, frameDryR, accL, accR, pitchedL, pitchedR] { p!.update(repeating: 0, count: n) }
        dryL.update(repeating: 0, count: latencySamples); dryR.update(repeating: 0, count: latencySamples)
        driveAA.reset()
        for p in [inL, inR, inDryL, inDryR, outL, outR] { p!.update(repeating: 0, count: hop) }
        dryAt = 0; pitchedAt = 0; fill = 0
        tracker.reset(); shifter.reset(); voiceInput.reset(); tracking = false; pitchRatio = 1; pitchPath = 0
        shifter.smoothMovingPitch = false; previousManualPitch = 0; movingManualPitch = false
        heldHz = 0; holdLeft = 0
        lastRobotHz = -1; robotCorrection = 0; robotRatio = 1
        running = false; warmed = 0; warmFromSilence = false; envelopeAge = 0; stage = 0; stageTarget = 0; voicing = 0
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
        let pitchTarget: Float = abs(targetPitch) > 0.0005 || robot ? 1 : 0
        let needsTracking = pitchTarget > 0 || abs(pitchRatio - 1) > 0.00003 || pitchPath > 0
        let targetTilt = min(max(v.f(VocalFormant.tilt), -100), 100)
        let targetWet = MixLaw.wet(v.f(VocalFormant.mix) / 100)
        let targetDrive = min(max(v.f(VocalFormant.drive) / 100, 0), 1)
        let targetGain = powf(10, min(max(v.f(VocalFormant.output), -12), 12) / 20)
        let firstBlock = fresh
        // Retain the established render of a saved fixed pitch. Use the bounded,
        // warm shifter after a real manual pitch move (including automation), and
        // keep that path until reset so its read head is never abruptly switched.
        if !firstBlock && targetPitch != previousManualPitch { movingManualPitch = true }
        previousManualPitch = targetPitch
        shifter.smoothMovingPitch = movingManualPitch
        let pitchSlew = movingManualPitch ? pitchGlide : glide
        if fresh { wet = targetWet; drive = targetDrive; gain = targetGain; pitchPath = pitchTarget; fresh = false }
        // The shifter reads the voice faster or slower, which moves its formants with the notes.
        // Unless LINK is on, the spectral stage moves them back by the same amount, so PITCH
        // changes the notes and leaves the voice's size and vowels as sung.
        let keepFormants = !linked && needsTracking
        let wantsStage = abs(targetShift) > 0.0005 || abs(targetTilt) > 0.005 || keepFormants
        shifter.bandLimited = needsTracking
        if wantsStage && !running {
            // Start from where the settings are; the stage fades in once its frames are full.
            running = true; warmed = 0; warmFromSilence = firstBlock
            shift = targetShift; tilt = targetTilt
            if firstBlock { stage = 1 }
        }
        stageTarget = wantsStage && (warmFromSilence || warmed >= VocalFormant.overlap) ? 1 : 0
        var inPeak: Float = 0, outPeak: Float = 0
        var i = 0
        let frames = block.frames
        let refDelay = shifter.baseDelay - 1
        let dryFrames = latencySamples
        while i < frames {
            let m = min(hop - fill, frames - i)
            for k in 0..<m {
                let x = block.left[i + k], y = block.right[i + k]
                if needsTracking || running {
                    if !tracking { tracker.reset(); voiceInput.reset(); tracking = true }
                    tracker.push(voiceInput.sample(x, y))
                } else { tracking = false; heldHz = 0; holdLeft = 0 }
                let hz = tracking ? tracker.hz : 0
                // Keep the last real period through brief, breathy tracker drop-outs.
                if hz > 0 { heldHz = hz; holdLeft = holdFrames }
                else if holdLeft > 0 { holdLeft -= 1 }
                else { heldHz = 0 }
                if heldHz != lastRobotHz {
                    lastRobotHz = heldHz
                    if heldHz > 0 {
                        let note = 69 + 12 * log2f(heldHz / 440)
                        robotCorrection = note.rounded() - note
                        robotRatio = powf(2, robotCorrection / 12)
                    } else { robotCorrection = 0; robotRatio = 1 }
                }
                let desiredRatio = baseRatio * (robot ? robotRatio : 1)
                pitchRatio += (desiredRatio - pitchRatio) * pitchSlew
                if abs(pitchRatio - desiredRatio) < 1e-5 { pitchRatio = desiredRatio }
                shifter.ratio = pitchRatio
                let period = heldHz > 0 ? Float(sampleRate) / heldHz : 0
                let (sx, sy) = shifter.process(x, y, period: period)
                // Align the unpitched analysis frame to the shifter's resting delay (not
                // its moving read head, which would transpose the analysis spectrum itself).
                let refAt = dryAt >= refDelay ? dryAt - refDelay : dryAt + dryFrames - refDelay
                let rx = refDelay > 0 ? dryL[refAt] : x, ry = refDelay > 0 ? dryR[refAt] : y
                inDryL[fill + k] = rx; inDryR[fill + k] = ry
                // When PITCH/ROBOT returns to neutral, a drifting head otherwise rests at an
                // arbitrary delay within a period. Fade back to the fixed, aligned original
                // before the FFT; a neutral/SHIFT-only insert is always one untransposed voice.
                pitchPath += (pitchTarget - pitchPath) * glide
                if abs(pitchPath - pitchTarget) < 1e-5 { pitchPath = pitchTarget }
                let px = pitchPath == 1 ? sx : (pitchPath == 0 ? rx : rx + (sx - rx) * pitchPath)
                let py = pitchPath == 1 ? sy : (pitchPath == 0 ? ry : ry + (sy - ry) * pitchPath)
                inL[fill + k] = px; inR[fill + k] = py
                inPeak = max(inPeak, max(abs(x), abs(y)))
                // Dry stays at the original pitch; both paths report the same total latency.
                let dl = dryL[dryAt], dr = dryR[dryAt]
                dryL[dryAt] = x; dryR[dryAt] = y
                dryAt = dryAt + 1 == dryFrames ? 0 : dryAt + 1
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
                (sl, sr) = driveAA.process(sl, sr, drive: drive)
                var yl = dl, yr = dr
                // Full wet must be the processed voice only; no unshifted voice is added.
                if wet == 1 { yl = sl; yr = sr }
                else if wet != 0 { yl += (sl - yl) * wet; yr += (sr - yr) * wet }
                if gain != 1 { yl *= gain; yr *= gain }
                yl = yl.isFinite ? yl : 0; yr = yr.isFinite ? yr : 0
                block.left[i + k] = yl; block.right[i + k] = yr
                outPeak = max(outPeak, max(abs(yl), abs(yr)))
            }
            fill += m
            i += m
            if fill == hop {
                fill = 0
                // The ratio is the actual read speed, including glides, not the knob's
                // destination; using the latter briefly strips the wrong envelope.
                let moved = 12 * log2f(max(pitchRatio, 0.001))
                runHop(targetShift: targetShift, moved: moved, linkedTarget: linked,
                       targetTilt: targetTilt, wantsStage: wantsStage)
                stageTarget = wantsStage && (warmFromSilence || warmed >= VocalFormant.overlap) ? 1 : 0
            }
        }
        peakIn = inPeak; peakOut = outPeak
    }

    // MARK: Hop

    /// One hop. `targetShift` is the independent manual SHIFT in semitones; `moved` is
    /// the actual shifter read speed in semitones. LINK adds exactly that pitch movement.
    private func runHop(targetShift: Float, moved: Float, linkedTarget: Bool, targetTilt: Float, wantsStage: Bool) {
        let keep = n - hop
        frameL.update(from: frameL + hop, count: keep); (frameL + keep).update(from: inL, count: hop)
        frameR.update(from: frameR + hop, count: keep); (frameR + keep).update(from: inR, count: hop)
        frameDryL.update(from: frameDryL + hop, count: keep); (frameDryL + keep).update(from: inDryL, count: hop)
        frameDryR.update(from: frameDryR + hop, count: keep); (frameDryR + keep).update(from: inDryR, count: hop)
        guard running else { return }
        if !wantsStage && stage == 0 {
            // At rest: stop the FFTs; the next start warms its overlap-add again.
            running = false; warmFromSilence = false
            accL.update(repeating: 0, count: n); accR.update(repeating: 0, count: n)
            outL.update(repeating: 0, count: hop); outR.update(repeating: 0, count: hop)
            return
        }
        if warmed < VocalFormant.overlap { warmed += 1 }
        if warmed >= VocalFormant.overlap { warmFromSilence = false }
        shift += (targetShift - shift) * hopCoef
        tilt += (targetTilt - tilt) * hopCoef
        if abs(targetShift - shift) < 1e-4 { shift = targetShift }
        if abs(targetTilt - tilt) < 1e-3 { tilt = targetTilt }

        // The envelope every second hop (~11 ms at 48 kHz: faster than a vowel changes), and
        // always on a stage's first hop. It is measured on the voice as sung, where the
        // harmonics are as close as the singer made them: an octave up, they are twice as far
        // apart and the envelope between them can no longer be told from the harmonics.
        if warmed == 1 || envelopeAge >= 1 { envelope(); envelopeAge = 0 } else { envelopeAge += 1 }
        if tilt != madeTilt { makeTilt() }

        for j in 0..<n { zRe[j] = frameL[j] * window[j]; zIm[j] = frameR[j] * window[j] }
        fft.transform(zRe, zIm, inverse: false)
        let half = n / 2
        for k in 0..<bins {
            let j = (n - k) & (n - 1)
            let xr = zRe[k], xi = zIm[k], yr = zRe[j], yi = -zIm[j]
            aR[k] = 0.5 * (xr + yr); aI[k] = 0.5 * (xi + yi)
            bR[k] = 0.5 * (xi - yi); bI[k] = -0.5 * (xr - yr)
        }

        // Each bin: where the formants should be over where they are now, plus TILT. The sung
        // envelope read at f ÷ 2^(shift / 12) is the wanted one; read at f ÷ 2^(moved / 12) it is
        // the one the shifter left. Below the sung fundamental the envelope is only a guess
        // (nothing was sung there), so neither read goes under it: a shift up or a note down
        // keeps the voice's chest instead of thinning it.
        // A manual formant shift is not pitch correction: it must still move the vowel
        // envelope when the tracker hasn't locked onto a fundamental. Preserve the upper
        // sibilant/air region of unvoiced sounds without muting the main formant movement.
        voicing += ((tracker.hz > 0 ? 1 : 0) - voicing) * voicingCoef
        let formantShift = shift + (linkedTarget ? moved : 0)
        let want = powf(2, -formantShift / 12), now = powf(2, -moved / 12)
        let floorBin = max(envelopeFloor, 1)
        let lo = Float(VocalFormant.gainFloorDB * 0.115_129_25), hi = Float(VocalFormant.gainCeilingDB * 0.115_129_25)
        var powerBefore: Float = 0, powerAfter: Float = 0
        let binHz = Float(sampleRate) / Float(n)
        for k in 0..<bins {
            let logGain = envelope(at: max(Float(k) * want, floorBin)) - envelope(at: max(Float(k) * now, floorBin))
            let air = min(max((Float(k) * binHz - 3500) / 4000, 0), 1)
            let protected = logGain * (1 - 0.85 * (1 - voicing) * air)
            let g = min(max(protected, lo), hi)
            binGain[k] = g
            let p = aR[k] * aR[k] + aI[k] * aI[k] + bR[k] * bR[k] + bI[k] * bI[k]
            let weight: Float = k == 0 || k == half ? 1 : 2
            powerBefore += p * weight
            powerAfter += p * weight * expf(2 * g)
        }
        // Match the frame's stereo energy after moving the envelope (before TILT/DRIVE,
        // which deliberately change tone/level). Limit the global match to ±12 dB and
        // retain the total per-bin safety bound: a notch or silence cannot explode.
        let match = powerBefore > 1e-12 && powerAfter > 1e-12
            ? min(max(0.5 * logf(powerBefore / powerAfter), -1.381_551), 1.381_551) : 0
        for k in 0..<bins {
            let g = expf(min(max(binGain[k] + match + tiltLog[k], lo), hi))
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

    /// The envelope at a fractional bin (natural log), held at the top bin.
    @inline(__always) private func envelope(at position: Float) -> Float {
        let last = bins - 1
        let s = Int(position)
        if s >= last { return env[last] }
        return env[s] + (env[s + 1] - env[s]) * (position - Float(s))
    }

    /// The sung voice's smooth log-magnitude envelope into `env` (cepstral lifter), and the bin
    /// of its fundamental into `envelopeFloor`.
    private func envelope() {
        let half = n / 2
        for j in 0..<n { cRe[j] = frameDryL[j] * window[j]; cIm[j] = frameDryR[j] * window[j] }
        fft.transform(cRe, cIm, inverse: false)
        // One packed stereo FFT. Estimate the envelope from L/R energy independently,
        // not (L+R)/2: wide or polarity-inverted audio otherwise disappears in analysis.
        for k in 0..<bins {
            let j = (n - k) & (n - 1)
            let xr = cRe[k], xi = cIm[k], yr = cRe[j], yi = -cIm[j]
            let lr = 0.5 * (xr + yr), li = 0.5 * (xi + yi)
            let rr = 0.5 * (xi - yi), ri = -0.5 * (xr - yr)
            cIm[k] = 0.5 * logf(0.5 * (lr * lr + li * li + rr * rr + ri * ri) + 1e-12)
        }
        // A cepstrum of the bare log spectrum averages the harmonics with the gaps between them,
        // so the envelope sags wherever the harmonics are far apart and under the fundamental.
        // With a pitch heard, each bin first takes the loudest within half a harmonic spacing (the
        // envelope rides the harmonic peaks) and the bins under the fundamental take its level.
        let hz = heldHz
        let spacing = hz > 0 ? hz * Float(n) / Float(sampleRate) : 0
        let reach = Int(spacing * 0.5)
        if reach >= 1 {
            let fundamental = min(Int(spacing.rounded()), bins - 1)
            for k in 0..<bins {
                var top = cIm[k]
                for j in max(0, k - reach)...min(bins - 1, k + reach) where cIm[j] > top { top = cIm[j] }
                cRe[k] = top
            }
            for k in 0..<fundamental { cRe[k] = cRe[fundamental] }
        } else {
            for k in 0..<bins { cRe[k] = cIm[k] }
        }
        for k in 0..<bins { cIm[k] = 0 }
        for k in 1..<half { cRe[n - k] = cRe[k]; cIm[n - k] = 0 }
        fft.transform(cRe, cIm, inverse: true)
        // Keep the low quefrencies (both ends of the even cepstrum), drop the rest. The lifter
        // reaches 60 % of the sung period, up to 3 ms: as sharp as the harmonics allow (a 1.4 ms
        // lifter blurs the envelope over about 700 Hz, so a moved formant comes out smeared and
        // a deep gap between two formants barely moves), never long enough for the harmonics to
        // ride on the envelope as a comb. Without a pitch it keeps 2.2 ms, which still lets the manual shift move vowel peaks.
        let q = min(half, hz > 0 ? min(max(8, Int(Float(sampleRate) / hz * 0.6)), longestLifter) : lifterLength)
        let flat = Float(q) * 0.6
        cIm[0] = 0
        for t in 1..<q {
            let x = Float(t) <= flat ? 0 : (Float(t) - flat) / (Float(q) - flat)
            let w = 0.5 + 0.5 * cosf(.pi * min(x, 1))
            cRe[t] *= w; cRe[n - t] *= w
            cIm[t] = 0; cIm[n - t] = 0
        }
        if q <= n - q { for t in q...(n - q) { cRe[t] = 0; cIm[t] = 0 } }
        fft.transform(cRe, cIm, inverse: false)
        for k in 0..<bins { env[k] = cRe[k] }
        envelopeFloor = hz > 0 ? hz * Float(n) / Float(sampleRate) : Float(VocalFormant.unpitchedFloorHz * Double(n) / sampleRate)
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
