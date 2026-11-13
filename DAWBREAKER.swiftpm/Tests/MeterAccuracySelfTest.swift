// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: meters read what the audio is (R METERS)
//
// Every check feeds known signals and compares the reading with the number worked out by hand:
// VU needles (IEC 60268-17 movement, AES17 calibration, the voltage-law scale), peak hold,
// the PRE clip light, the master's true peak, a plug-in slot's own output meter (no peak lost
// between screen frames), plug-in gain reduction and pitch readings, the master OUT ladder
// against its printed labels, the DSP load's time constants, and the tuner's pitch to a fraction
// of a cent from a bass's low E up. Linux: tools/meters/check.sh.

/// A stand-in Audio FX: multiplies the sound by `gain`.
private final class MeterTestGain: AudioProcessor {
    let typeID = "test.metergain"
    let gain: Float
    init(gain: Float) { self.gain = gain }
    func prepare(sampleRate: Double, maximumFrames: Int) {}
    func reset() {}
    func setParameter(_ id: ParameterID, value: Double) {}
    var latencySamples: Int { 0 }
    func process(_ block: StereoBlock) {
        for i in 0..<block.frames { block.left[i] *= gain; block.right[i] *= gain }
    }
    func publishTelemetry(into slot: inout ModuleTelemetry) {}
}

extension SelfTest {
    static func meterAccuracyRegressions(_ check: (Bool, String) -> Void) {
        vuRegressions(check)
        peakRegressions(check)
        slotMeterRegressions(check)
        moduleMeterRegressions(check)
        scaleRegressions(check)
        pitchRegressions(check)
    }

    /// A sine's telemetry for one display period: amplitude `a` on the left, `b` on the right.
    private static func sineTelemetry(_ a: Float, _ b: Float, frames: Int = 800) -> ChannelTelemetry {
        var t = ChannelTelemetry()
        for i in 0..<frames {
            let s = Float(sin(2 * Double.pi * 1000 * Double(i) / 48_000))
            t.accumulatePre(a * s, b * s)
            t.accumulate(a * s, b * s)
        }
        t.finishBlock()
        return t
    }

    private static func vuRegressions(_ check: (Bool, String) -> Void) {
        // The needle's movement: 99 % of a step in 300 ms (±10 %), 1 – 1.5 % overshoot, the same at
        // 120, 60 and 30 frames a second.
        var crossings: [Double] = []
        for hz in [120.0, 60.0, 30.0] {
            var v = VUBallistics()
            var t = 0.0, crossed: Double? = nil, top = 0.0
            while t < 1.5 {
                v.step(toward: 1, dt: 1 / hz); t += 1 / hz
                if crossed == nil && v.level >= 0.99 { crossed = t }
                top = max(top, v.level)
            }
            let c = crossed ?? 9
            crossings.append(c)
            check(c > 0.27 && c < 0.33 + 1 / hz && top > 1.005 && top < 1.02,
                  String(format: "R METERS: a VU needle reaches 99 %% of a step in 300 ms and overshoots 1 – 1.5 %% at %.0f Hz (%.3f s, peak %.4f)", hz, c, top))
        }
        check((crossings.max() ?? 0) - (crossings.min() ?? 0) < 0.035, "R METERS: the VU needle moves the same at any screen rate (\(crossings))")
        var back = VUBallistics()
        for _ in 0..<120 { back.step(toward: 1, dt: 1.0 / 60) }
        for _ in 0..<120 { back.step(toward: 0, dt: 1.0 / 60) }
        check(back.atRest, "R METERS: a VU needle comes back to rest on silence")

        // AES17: a sine reads its peak level on the VUs (half scale = -6.02), each side on its own.
        let m = ChannelMeter()
        let half = sineTelemetry(0.5, 0.25)
        for _ in 0..<90 { m.apply(half, dt: 1.0 / 60, fresh: true) }
        check(abs(m.vuLeftDecibels - (-6.02)) < 0.1 && abs(m.vuRightDecibels - (-12.04)) < 0.1,
              String(format: "R METERS: VU levels are AES17 (a -6.02 dBFS sine reads -6.02: %.2f, -12.04: %.2f)", m.vuLeftDecibels, m.vuRightDecibels))
        // The scale: deflection follows the voltage; 0 VU at 70.8 % of the swing.
        check(abs(VUScale.deflection(forVU: 0) - 0.7079) < 0.001 && abs(VUScale.deflection(forVU: -20) - 0.0708) < 0.001
              && VUScale.deflection(forVU: 3) == 1 && VUScale.deflection(forVU: 9) == 1 && VUScale.deflection(forVU: -.infinity) == 0
              && abs(VUScale.angle(forVU: 0) - 17.47) < 0.05 && VUScale.angle(forVU: -200) > -42.001,
              "R METERS: the VU scale is linear in level (0 VU at 70.8 %, -20 VU at 7.1 %, +3 at the stop)")
    }

    private static func peakRegressions(_ check: (Bool, String) -> Void) {
        let dt = 1.0 / 60
        // A -6 dB hit, then silence: the bar falls 20 dB/s, the hold mark waits 1.2 s, then falls
        // the same way (never jumping to the floor, never under the bar).
        let m = ChannelMeter()
        m.apply(sineTelemetry(0.5, 0.5), dt: dt, fresh: true)
        let hit = m.holdLeft
        var t = 0.0
        var heldAt1 = 0.0
        var underBar = false
        while t < 1.7 {
            m.apply(ChannelTelemetry(), dt: dt, fresh: true); t += dt
            if abs(t - 1.0) < dt / 2 { heldAt1 = m.holdLeft }
            if m.holdLeft < m.leftDecibels - 0.06 { underBar = true }
        }
        check(abs(hit - (-6.02)) < 0.05 && abs(heldAt1 - hit) < 0.06 && m.holdLeft < hit - 8 && m.holdLeft > hit - 14 && !underBar,
              String(format: "R METERS: the peak hold stays 1.2 s, then falls at 20 dB/s (%.1f → %.1f → %.1f)", hit, heldAt1, m.holdLeft))
        check(abs(m.leftDecibels - (hit - 20 * 1.7)) < 1.0, String(format: "R METERS: the bar falls at 20 dB/s (%.1f)", m.leftDecibels))

        // The clip light follows the meter point.
        var pre = ChannelTelemetry()
        pre.accumulatePre(1.2, 0); pre.accumulate(0.3, 0); pre.finishBlock()
        let was = MeterSettings.point
        MeterSettings.point = .pre
        let a = ChannelMeter(); a.apply(pre, dt: dt, fresh: true)
        MeterSettings.point = .post
        let b = ChannelMeter(); b.apply(pre, dt: dt, fresh: true)
        MeterSettings.point = was
        check(a.clipped && !b.clipped, "R METERS: PRE lights the clip light on a pre-fader over, POST on a post-fader one")

        // True peak: a 0.5 sine at fs / 4 with a 45° phase has samples of 0.354 but peaks at 0.5.
        let tp = TruePeakMeter()
        let n = 1024
        let l = UnsafeMutablePointer<Float>.allocate(capacity: n), r = UnsafeMutablePointer<Float>.allocate(capacity: n)
        defer { l.deallocate(); r.deallocate() }
        for i in 0..<n { l[i] = 0.5 * Float(sin(Double.pi / 2 * Double(i) + Double.pi / 4)); r[i] = 0 }
        let samplePeak = Float(0.5 * sin(Double.pi / 4))
        let truePeak = tp.process(l, r, frames: n, samplePeak: samplePeak)
        check(abs(truePeak - 0.5) < 0.02, String(format: "R METERS: true peak reads the peak between samples (0.354 samples, reads %.3f)", truePeak))
        var odd: Float = 0
        var done = 0
        let tp2 = TruePeakMeter()
        for size in [37, 300, 1, 686] { odd = max(odd, tp2.process(l + done, r + done, frames: size, samplePeak: samplePeak)); done += size }
        check(abs(odd - truePeak) < 1e-4, "R METERS: true peak is the same whatever the block sizes")
        for i in 0..<n { l[i] *= 0.1 }
        check(tp.process(l, r, frames: n, samplePeak: samplePeak * 0.1) == samplePeak * 0.1, "R METERS: a quiet master costs nothing (sample peak below -20 dBFS)")
        var master = ChannelTelemetry(); master.truePeak = 1.122
        let mm = ChannelMeter(); mm.apply(master, dt: dt, fresh: true)
        let shown = mm.truePeakHoldDecibels
        mm.resetClip()
        check(abs(shown - 1.0) < 0.05 && mm.truePeakHoldDecibels <= -90, String(format: "R METERS: the OUTPUT window holds the true peak (%.2f dBTP) until tapped", shown))
    }

    /// A slot meters its own output: a hit in one block is still there after more blocks, and the
    /// level is after Dry/Wet.
    private static func slotMeterRegressions(_ check: (Bool, String) -> Void) {
        let frames = 64
        let slot = SlotNode(instanceID: UUID(), processor: MeterTestGain(gain: 0.5), correlated: true, maximumFrames: frames)
        slot.configureSmoothing(sampleRate: 48_000)
        let l = UnsafeMutablePointer<Float>.allocate(capacity: frames), r = UnsafeMutablePointer<Float>.allocate(capacity: frames)
        defer { l.deallocate(); r.deallocate() }
        for pass in 0..<12 {
            for i in 0..<frames { l[i] = pass == 0 && i == 10 ? 1 : 0.01; r[i] = 0.01 }
            slot.process(StereoBlock(left: l, right: r, frames: frames))
        }
        let t = slot.telemetry
        check(abs(t.peakLeft - 0.5) < 1e-6 && abs(t.peakRight - 0.005) < 1e-6 && t.sampleCount == 2 * frames * 12,
              "R METERS: a plug-in slot keeps the loudest hit since the last publish (\(t.peakLeft))")
        slot.clearMeter()
        check(slot.telemetry.peakLeft == 0 && slot.telemetry.sampleCount == 0 && slot.telemetry.effectiveWet == 1,
              "R METERS: publishing clears the slot's meter, not its Dry/Wet")
        let wet = SlotNode(instanceID: UUID(), processor: MeterTestGain(gain: 0), correlated: true, maximumFrames: frames)
        wet.configureSmoothing(sampleRate: 48_000)
        wet.dryWet = SmoothedValue(0.5)
        for i in 0..<frames { l[i] = 0.8; r[i] = 0.8 }
        wet.process(StereoBlock(left: l, right: r, frames: frames))
        check(abs(wet.telemetry.peakLeft - 0.8 * (1 - MixLaw.wet(Float(0.5)))) < 1e-4, "R METERS: the slot meters after Dry/Wet (\(wet.telemetry.peakLeft))")
    }

    private static func moduleMeterRegressions(_ check: (Bool, String) -> Void) {
        // Pitch: a 0.05 cent move on a low E is passed on; nothing below 0.01 cent.
        let e = 41.2034
        check(ModuleMeter.pitchMoved(from: e, to: e * pow(2, 0.05 / 1200)) && !ModuleMeter.pitchMoved(from: e, to: e * pow(2, 0.005 / 1200))
              && ModuleMeter.pitchMoved(from: 0, to: e) && ModuleMeter.pitchMoved(from: e, to: 0) && !ModuleMeter.pitchMoved(from: 0, to: 0),
              "R METERS: a tuner reading moves on 0.01 cent, not on a fixed step in Hz")
        let m = ModuleMeter()
        var t = ModuleTelemetry()
        t.detectedHz = Float(e); t.gainReductionDecibels = 6
        t.peakLeft = 0.5; t.peakRight = 0.25
        // A 0.5 sine's mean square is 0.125 per side.
        t.sumSquares = 0.125 * 2 * 1000; t.sampleCount = 2000
        m.apply(t, dt: 1.0 / 60, fresh: true)
        check(abs(m.detectedHz - e) < 1e-4 && m.gainReductionDecibels == 6 && abs(m.outputDecibels - (-6.02)) < 0.05,
              "R METERS: a plug-in's pitch, gain reduction and peak read as sent")
        var quiet = ModuleTelemetry(); quiet.sumSquares = t.sumSquares; quiet.sampleCount = t.sampleCount
        for _ in 0..<90 { m.apply(quiet, dt: 1.0 / 60, fresh: true) }
        check(abs(m.vuDecibels - (-6.02)) < 0.1 && m.gainReductionDecibels == 0,
              String(format: "R METERS: a plug-in's VU is AES17 (%.2f) and its GR falls back to 0", m.vuDecibels))
        let g = ModuleMeter()
        var deep = ModuleTelemetry(); deep.gainReductionDecibels = 12
        g.apply(deep, dt: 1.0 / 60, fresh: true)
        g.apply(ModuleTelemetry(), dt: 0.1, fresh: true)
        check(abs(g.gainReductionDecibels - 9) < 0.06, String(format: "R METERS: plug-in GR shows at once and falls at 30 dB/s (%.2f)", g.gainReductionDecibels))
    }

    private static func scaleRegressions(_ check: (Bool, String) -> Void) {
        let s = EvenMeterScale.masterOut
        var ok = abs(s.fraction(0) - 0.75) < 1e-9 && s.fraction(6) == 1 && s.fraction(-60) == 0 && s.fraction(-90) == 0
        for v in [5.0, 0, -1.5, -8, -15, -30, -48, -59] where abs(s.decibels(atFraction: s.fraction(v)) - v) > 1e-9 { ok = false }
        check(ok, "R METERS: the master OUT scale maps both ways (0 dBFS three labels down)")
        // Each printed label sits inside the topmost segment its level lights.
        let n = 22
        var aligned = true
        for mark in s.marks.dropFirst().dropLast() {
            let lit = (0..<n).filter { mark > EvenMeterScale.ledThreshold(top: $0, of: n, scale: s) }.count
            let f = s.fraction(mark)
            if !(Double(lit - 1) / Double(n) < f + 1e-9 && f <= Double(lit) / Double(n) + 1e-9) { aligned = false }
        }
        check(aligned, "R METERS: the master OUT ladder lights up to each printed label")
        check(abs(EvenMeterScale.ledThreshold(top: 0, of: 14, scale: nil) - 6) < 1e-9 && abs(EvenMeterScale.ledThreshold(top: 13, of: 14, scale: nil) + 48) < 1e-9,
              "R METERS: an unscaled LED bar still runs -48 … +6 dBFS")
        // DSP load: the same half-second average at a 64- and a 1,024-frame buffer.
        func settle(_ frames: Double) -> Double {
            let period = frames / 48_000
            var avg = 0.0, t = 0.0
            while t < 0.5 - 1e-9 { avg += (1 - avg) * DSPLoadMeter.smoothing(period: period); t += period }
            return avg
        }
        let small = settle(64), big = settle(1024)
        check(abs(small - 0.632) < 0.01 && abs(big - 0.632) < 0.03, String(format: "R METERS: the DSP load averages over 0.5 s at any buffer size (%.3f, %.3f)", small, big))
    }

    /// The tuner's tracker: notes from 41.2 Hz to 1,047 Hz within half a cent, at 48 and 44.1 kHz.
    private static func pitchRegressions(_ check: (Bool, String) -> Void) {
        for rate in [48_000.0, 44_100.0] {
            var worst = 0.0, worstHz = 0.0, missed: [Double] = []
            for hz in [41.2034, 55.0, 82.4069, 110.0, 196.0, 329.628, 440.0, 659.255, 1046.5] {
                var p = PitchTracker()
                p.prepare(sampleRate: rate)
                // A string-like tone: the fundamental and two harmonics.
                for i in 0..<Int(rate * 0.25) {
                    let ph = 2 * Double.pi * hz * Double(i) / rate
                    p.push(Float(0.4 * sin(ph) + 0.2 * sin(2 * ph + 0.3) + 0.1 * sin(3 * ph + 1.1)))
                }
                guard p.hz > 0, p.confidence > 0.5 else { missed.append(hz); continue }
                let cents = abs(1200 * log2(Double(p.hz) / hz))
                if cents > worst { worst = cents; worstHz = hz }
            }
            check(missed.isEmpty && worst < 0.5,
                  String(format: "R METERS: the tuner reads 41 Hz – 1 kHz within half a cent at %.1f kHz (worst %.3f ¢ at %.1f Hz, missed %@)",
                         rate / 1000, worst, worstHz, missed.description))
        }
        var silent = PitchTracker()
        silent.prepare(sampleRate: 48_000)
        for _ in 0..<12_000 { silent.push(0) }
        check(silent.hz == 0, "R METERS: silence reads no pitch")
    }
}
