// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
#if canImport(DAWNative)
import DAWNative
#endif

// MARK: - Three independent STOCK Audio FX (never 500-series modules)
//
// All DSP state is per instance. No heap allocation, locks, SwiftUI, or file access
// occurs in process(). Display telemetry goes through the stock KitMailbox.

enum LevelMeter {
    static let params: [KitParam] = [
        .steps("levelmeter.mode", "METER MODE", ["PEAK + RMS", "TRUE PEAK + RMS"], 1),
        .steps("levelmeter.range", "DISPLAY RANGE", ["−60 to +12", "−72 to +12"], 0),
        // The face marks each side's highest peak and reads it out while this is on.
        .toggle("levelmeter.hold", "HOLD")
    ]
    static let ix = KitIndex(params)
    static let mode = ix["levelmeter.mode"]
    static let range = ix["levelmeter.range"]
    final class Reset {}
    // Values sent to the dedicated Level Meter face (all in dBFS):
    // 0/1 displayed L/R peak, 2/3 L/R RMS, 4/5 held L/R max peak,
    // 6/7 latched L/R clip flags (0 or 1).
    enum Meter {
        static let peakL = 0, peakR = 1, rmsL = 2, rmsR = 3
        static let holdL = 4, holdR = 5, clipL = 6, clipR = 7
    }
    static let floor: Float = -120
    @inline(__always) static func db(_ amplitude: Float) -> Float {
        amplitude > 1.0e-6 ? 20 * log10f(amplitude) : floor
    }
}

// A 4x, twelve-tap-per-phase polyphase interpolation filter provides genuine
// intersample peak readings. FIR coefficients are designed ONCE, off the audio
// thread, using the same windowed-sinc interpolator as the DAW loudness meter.
final class LevelMeterDSP: KitEffectDSP {
    private static let taps = 12, phases = 4
    private static let interpolator: [Float] = {
        var h = [Float](repeating: 0, count: LevelMeterDSP.taps * LevelMeterDSP.phases)
        ImmersiveLoudnessMeter.designOversampler(&h)
        return h
    }()

    // KitStore never copy-on-writes during the render callback.
    private let historyL = KitStore(repeating: Float(0), count: 12)
    private let historyR = KitStore(repeating: Float(0), count: 12)
    private var head = 0
    private var sampleRate: Float = 48000
    private var powerL: Float = 0, powerR: Float = 0
    private var displayedL: Float = 0, displayedR: Float = 0
    private var peakHoldL: Float = 0, peakHoldR: Float = 0
    private var clippedL: Float = 0, clippedR: Float = 0

    var latencySamples: Int { 0 }
    deinit { historyL.free(); historyR.free() }
    func prepare(sampleRate: Double, maximumFrames: Int) {
        _ = Self.interpolator       // prewarm FIR coefficients on main, never audio thread
        self.sampleRate = Float(max(sampleRate, 8000))
        reset()
    }
    func reset() {
        for i in 0..<Self.taps { historyL[i] = 0; historyR[i] = 0 }
        head = 0
        powerL = 0; powerR = 0
        displayedL = 0; displayedR = 0
        peakHoldL = 0; peakHoldR = 0
        clippedL = 0; clippedR = 0
    }
    func take(_ object: AnyObject) {
        if object is LevelMeter.Reset { reset() }
    }

    func process(_ block: StereoBlock, _ v: KitValues) {
        // True Peak is calculated only when the corresponding display mode
        // is enabled. No signal samples are changed by this meter.
        let truePeak = v.int(LevelMeter.mode) == 1
        let rmsK = 1 - expf(-1 / (0.3 * sampleRate)) // 300 ms RMS power
        var pL: Float = 0, pR: Float = 0
        for i in 0..<block.frames {
            let l = block.left[i], r = block.right[i]
            guard l.isFinite && r.isFinite else { continue }
            powerL += (l * l - powerL) * rmsK
            powerR += (r * r - powerR) * rmsK
            pL = max(pL, abs(l)); pR = max(pR, abs(r))
            // Keep the FIR history ready even if the user changes mode during
            // playback; only the expensive interpolator is skipped in PEAK mode.
            historyL[head] = l; historyR[head] = r
            if truePeak {
                for phase in 0..<Self.phases {
                    var sL: Float = 0, sR: Float = 0
                    var at = head
                    for k in 0..<Self.taps {
                        let h = Self.interpolator[phase + Self.phases * k]
                        sL += h * historyL[at]; sR += h * historyR[at]
                        at = at == 0 ? Self.taps - 1 : at - 1
                    }
                    pL = max(pL, abs(sL)); pR = max(pR, abs(sR))
                }
            }
            head = head + 1 == Self.taps ? 0 : head + 1
        }
        let fall = expf(-Float(block.frames) / (0.28 * sampleRate))
        displayedL = max(pL, displayedL * fall)
        displayedR = max(pR, displayedR * fall)
        peakHoldL = max(peakHoldL, pL)
        peakHoldR = max(peakHoldR, pR)
        if pL >= 1 { clippedL = 1 }
        if pR >= 1 { clippedR = 1 }
    }

    func meter(_ out: UnsafeMutablePointer<Float>) {
        out[LevelMeter.Meter.peakL] = LevelMeter.db(displayedL)
        out[LevelMeter.Meter.peakR] = LevelMeter.db(displayedR)
        out[LevelMeter.Meter.rmsL] = LevelMeter.db(sqrtf(max(0, powerL)))
        out[LevelMeter.Meter.rmsR] = LevelMeter.db(sqrtf(max(0, powerR)))
        out[LevelMeter.Meter.holdL] = LevelMeter.db(peakHoldL)
        out[LevelMeter.Meter.holdR] = LevelMeter.db(peakHoldR)
        out[LevelMeter.Meter.clipL] = clippedL
        out[LevelMeter.Meter.clipR] = clippedR
    }
}

enum StockExciter {
    static let params: [KitParam] = [
        .knob("exciter.frequency", "FREQUENCY", 800, 14000, 5000, .hertz, log: true),
        .knob("exciter.drive", "DRIVE", 0, 100, 35, .percent),
        .knob("exciter.harmonics", "HARMONICS", 0, 100, 30, .percent),
        .steps("exciter.color", "COLOR", ["WARM", "AIR"], 1),
        .knob("exciter.mix", "MIX", 0, 100, 70, .percent),
        .knob("exciter.output", "OUTPUT", -18, 12, 0, .decibels)
    ]
    static let ix = KitIndex(params)
    static let frequency = ix["exciter.frequency"], drive = ix["exciter.drive"]
    static let harmonics = ix["exciter.harmonics"], color = ix["exciter.color"]
    static let mix = ix["exciter.mix"], output = ix["exciter.output"]
    enum Meter { static let amount = 0, left = 1, right = 2 }
}

// Harmonics-only parallel exciter. The saturation is sampled at 2x and the
// original path is aligned to the FIR's exact latency; zero harmonics is pure delayed dry.
final class StockExciterDSP: KitEffectDSP {
    private var sampleRate: Float = 48000
    private var lowL: Float = 0, lowR: Float = 0
    private var evenL: Float = 0, evenR: Float = 0, evenK: Float = 0
    private let osL = Oversampler2x(), osR = Oversampler2x(), lanes = ChunkLanes(2)
    private let dryL = DelayLine(), dryR = DelayLine()
    private var dcL = DCBlocker(), dcR = DCBlocker()
    private var gain = GainRamp(), amount = GainRamp()
    private var lastL: Float = 0, lastR: Float = 0
    var latencySamples: Int { Oversampler2x.latency }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        self.sampleRate = Float(max(sampleRate, 8000))
        evenK = Float(1 - exp(-1 / (0.01 * 2 * Double(self.sampleRate))))
        dryL.prepare(maxSeconds: 0.01, sampleRate: Double(self.sampleRate))
        dryR.prepare(maxSeconds: 0.01, sampleRate: Double(self.sampleRate))
        dcL.set(cornerHz: 10, sampleRate: sampleRate)
        dcR.set(cornerHz: 10, sampleRate: sampleRate)
        reset()
    }
    func reset() {
        lowL = 0; lowR = 0; evenL = 0; evenR = 0
        osL.reset(); osR.reset(); dryL.reset(); dryR.reset(); dcL.reset(); dcR.reset()
        gain.snap(); amount.snap()
        lastL = 0; lastR = 0
    }
    func process(_ block: StereoBlock, _ v: KitValues) {
        let hz = min(v.f(StockExciter.frequency), 0.45 * sampleRate)
        let lp = 1 - expf(-2 * Float.pi * hz / sampleRate)
        let drive = 1 + v.f(StockExciter.drive) / 100 * 5
        let warm = v.int(StockExciter.color) == 0
        let intensity = v.f(StockExciter.harmonics) / 100 * v.f(StockExciter.mix) / 100
        amount.set(intensity); amount.begin(frames: block.frames)
        gain.set(KitMath.dbGain(v.f(StockExciter.output))); gain.begin(frames: block.frames)
        var meterL: Float = 0, meterR: Float = 0, done = 0
        let delay = Oversampler2x.latency + 1 // readInt after push
        while done < block.frames {
            let n = min(Oversampler2x.chunk, block.frames - done)
            let l = block.left + done, r = block.right + done, dl = lanes[0], dr = lanes[1]
            for i in 0..<n {
                let x = l[i], y = r[i]
                dryL.push(x); dryR.push(y); dl[i] = dryL.readInt(delay); dr[i] = dryR.readInt(delay)
                lowL += lp * (x - lowL); lowR += lp * (y - lowR)
                l[i] = (x - lowL) * drive; r[i] = (y - lowR) * drive
            }
            Oversampler2x.oversampled(osL, l, osR, r, n) { wl, wr, _ in
                daw_exciter_2x(&evenL, evenK, warm ? 1 : 0, wl, n)
                daw_exciter_2x(&evenR, evenK, warm ? 1 : 0, wr, n)
            }
            for i in 0..<n {
                let harmL = dcL.process(l[i]) * 0.28, harmR = dcR.process(r[i]) * 0.28
                let wet = amount.next(), out = gain.next()
                l[i] = (dl[i] + harmL * wet) * out
                r[i] = (dr[i] + harmR * wet) * out
                meterL = max(meterL, abs(harmL * wet)); meterR = max(meterR, abs(harmR * wet))
            }
            done += n
        }
        lastL = meterL; lastR = meterR
    }
    func meter(_ out: UnsafeMutablePointer<Float>) {
        out[StockExciter.Meter.amount] = max(lastL, lastR)
        out[StockExciter.Meter.left] = lastL
        out[StockExciter.Meter.right] = lastR
    }
}

enum StockChorus {
    static let params: [KitParam] = [
        .knob("chorus.rate", "RATE", 0.05, 8, 0.55, .hertz, log: true),
        .knob("chorus.depth", "DEPTH", 0, 100, 45, .percent),
        .knob("chorus.feedback", "FEEDBACK", 0, 55, 8, .percent),
        .knob("chorus.width", "STEREO WIDTH", 0, 100, 85, .percent),
        .steps("chorus.mode", "MODE", ["CLASSIC", "D-MODE"], 0),
        .knob("chorus.mix", "MIX", 0, 100, 35, .percent)
    ]
    static let ix = KitIndex(params)
    static let rate = ix["chorus.rate"], depth = ix["chorus.depth"]
    static let feedback = ix["chorus.feedback"], width = ix["chorus.width"]
    static let mode = ix["chorus.mode"], mix = ix["chorus.mix"]
    enum Meter { static let phaseL = 0, phaseR = 1, levelL = 2, levelR = 3 }
}

// A dedicated delay-modulation CHORUS, distinct from SCANNER and the 500 RACK
// chorus modules. Two independent stereo delay paths, fractional-sample
// interpolation, optional 2-voice dimension mode. No added latency.
final class StockChorusDSP: KitEffectDSP {
    private var sampleRate = 48000.0
    private var lineL = KitDelay(capacity: 8192)
    private var lineR = KitDelay(capacity: 8192)
    private var phase: Double = 0
    private var feedbackL: Float = 0, feedbackR: Float = 0
    private var blend = GainRamp()
    // The host advances Depth every 16 frames. Keep the fractional delay read
    // continuous between those targets; a step would jump to unrelated samples.
    private var sweepRamp = GainRamp()
    private var posL: Float = 0, posR: Float = 0
    private var wetL: Float = 0, wetR: Float = 0
    var latencySamples: Int { 0 }
    var silentTailSeconds: Double { 0.6 }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        self.sampleRate = max(sampleRate, 8000)
        let capacity = Int(self.sampleRate * 0.09) + 16
        lineL = KitDelay(capacity: capacity)
        lineR = KitDelay(capacity: capacity)
        reset()
    }
    func reset() {
        lineL.reset(); lineR.reset()
        phase = 0; feedbackL = 0; feedbackR = 0
        blend.snap(); sweepRamp = GainRamp()
        posL = 0; posR = 0; wetL = 0; wetR = 0
    }

    func process(_ block: StereoBlock, _ v: KitValues) {
        let rate = v[StockChorus.rate] / sampleRate
        let spread = v[StockChorus.width] / 100 * 0.5
        let base = Float(sampleRate * 0.015)
        sweepRamp.set(Float(sampleRate * 0.009) * v.f(StockChorus.depth) / 100)
        sweepRamp.begin(frames: block.frames)
        let feedback = v.f(StockChorus.feedback) / 100
        let dimension = v.int(StockChorus.mode) == 1
        blend.set(v.f(StockChorus.mix) / 100); blend.begin(frames: block.frames)
        let twopi = 2 * Double.pi
        var peakL: Float = 0, peakR: Float = 0
        for i in 0..<block.frames {
            let l = block.left[i], r = block.right[i]
            lineL.push(l + feedbackL * feedback)
            lineR.push(r + feedbackR * feedback)
            let sweep = sweepRamp.next()
            let p = phase
            let lfoL = Float(sin(twopi * p)), lfoR = Float(sin(twopi * (p + spread)))
            let dl = base + sweep * (1 + lfoL)
            let dr = base + sweep * (1 + lfoR)
            var yL = lineL.read(dl), yR = lineR.read(dr)
            if dimension {
                // A second, opposed voice produces the wide, floating chorus
                // without artificially duplicating or panning the dry signal.
                yL = (yL + lineL.read(base + sweep * (1 - lfoL))) * 0.5
                yR = (yR + lineR.read(base + sweep * (1 - lfoR))) * 0.5
            }
            feedbackL = yL; feedbackR = yR
            let mix = blend.next()
            block.left[i] = l * (1 - mix) + yL * mix
            block.right[i] = r * (1 - mix) + yR * mix
            peakL = max(peakL, abs(yL)); peakR = max(peakR, abs(yR))
            phase += rate
            if phase >= 1 { phase -= 1 }
            posL = lfoL; posR = lfoR
        }
        wetL = peakL; wetR = peakR
    }
    func meter(_ out: UnsafeMutablePointer<Float>) {
        out[StockChorus.Meter.phaseL] = posL
        out[StockChorus.Meter.phaseR] = posR
        out[StockChorus.Meter.levelL] = wetL
        out[StockChorus.Meter.levelR] = wetR
    }
}
