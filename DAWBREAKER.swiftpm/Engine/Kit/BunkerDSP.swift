// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - BUNKER: sub-octave generator (stock Audio FX, SPECIALIZED → listed under PITCH)
//
// Adds the octave (or two) below a bass line, kick or low synth: a clean sub that follows the
// notes and the dynamics of what is playing.
//
// How it runs (audio thread):
//   1. The sides are summed and band-limited around FOCUS (a high pass at FOCUS × 0.4 and two
//      low passes at FOCUS × 1.4), so only the fundamental is heard.
//   2. Its level is followed (5 ms up, 80 ms down). Under SENSITIVITY the sub fades out.
//   3. Its pitch: the time between rising zero crossings (with hysteresis at 10 % of the level),
//      kept only between 20 and 500 Hz and within two octaves of FOCUS. The sub's frequency is
//      that ÷ 2 (−1 OCT) or ÷ 4 (−2 OCT), glided in log steps over GLIDE.
//   4. A sine at that frequency, its phase pulled half way back into line at every second (or
//      fourth) crossing, so it stays locked to the bass instead of drifting against it.
//      SHAPE rounds it toward a warmer, more audible tone (soft clip with the level kept).
//   5. Out: the dry signal × DRY (0–100 %, the shared mix-knob law: 100 % = as it came in) plus the sub × the followed level × SUB, the same on both sides.
// Meters: 0 the frequency the sub plays (Hz, 0 when silent), 1 the sub's level now (0…1),
// 2 the band's level (dBFS).

enum Bunker {
    static let octaves = ["−1 OCT", "−2 OCT"]
    static let params: [KitParam] = [
        .steps("bunker.octave", "OCTAVE", octaves, 0),
        .knob("bunker.focus", "FOCUS", 40, 300, 100, .hertz, log: true),
        .knob("bunker.sense", "SENSITIVITY", -60, -12, -40, .decibels),
        .knob("bunker.shape", "SHAPE", 0, 100, 15, .percent),
        .time("bunker.glide", "GLIDE", 200, 15),
        .knob("bunker.sub", "SUB", -30, 12, 0, .decibels),
        .knob("bunker.dry", "DRY", 0, 100, 100, .percent)
    ]
    static let ix = KitIndex(params)
    static let octave = ix["bunker.octave"], focus = ix["bunker.focus"], sense = ix["bunker.sense"]
    static let shape = ix["bunker.shape"], glide = ix["bunker.glide"], sub = ix["bunker.sub"], dry = ix["bunker.dry"]
    enum Meter { static let hz = 0, level = 1, band = 2 }

    /// SHAPE: a soft clip whose drive grows with the amount, level kept (a sine in, a rounder wave out).
    @inline(__always) static func shaped(_ x: Float, _ amount: Float) -> Float {
        guard amount > 0.001 else { return x }
        let drive = 1 + amount * 4
        return tanhf(x * drive) / tanhf(drive)
    }
}

final class BunkerDSP: KitEffectDSP {
    private var rate = 48_000.0
    private var hp = KitSVF(), lp1 = KitSVF(), lp2 = KitSVF()
    private var madeFocus = -1.0
    private var env: Float = 0
    private var last: Float = 0
    private var armed = true
    private var sinceCross = 0
    private var crossings = 0
    private var hz = 0.0          // the sub's frequency now
    private var target = 0.0      // what the tracker heard (sub frequency)
    private var phase = 0.0
    private var amp: Float = 0
    private var subRamp = GainRamp(), dryRamp = GainRamp()
    private var shownBand: Float = -120
    var latencySamples: Int { 0 }

    func prepare(sampleRate: Double, maximumFrames: Int) { rate = sampleRate; madeFocus = -1; reset() }
    func reset() {
        hp.reset(); lp1.reset(); lp2.reset()
        env = 0; last = 0; armed = true; sinceCross = 0; crossings = 0
        hz = 0; target = 0; phase = 0; amp = 0
        subRamp.snap(); dryRamp.snap()
    }

    func process(_ block: StereoBlock, _ v: KitValues) {
        let n = block.frames
        let focus = v[Bunker.focus]
        if focus != madeFocus {
            madeFocus = focus
            hp.set(cutoff: Float(focus * 0.4), resonance: 0, sampleRate: Float(rate))
            lp1.set(cutoff: Float(focus * 1.4), resonance: 0, sampleRate: Float(rate))
            lp2.set(cutoff: Float(focus * 1.4), resonance: 0, sampleRate: Float(rate))
        }
        let divide = v.int(Bunker.octave) == 1 ? 4 : 2
        let threshold = KitMath.dbGain(v.f(Bunker.sense))
        let shape = v.f(Bunker.shape) / 100
        let glideSamples = max(v[Bunker.glide] * 0.001 * rate, 1)
        let glide = 1 - exp(-1 / glideSamples)
        subRamp.set(v[Bunker.sub] <= -29.9 ? 0 : KitMath.dbGain(v.f(Bunker.sub))); subRamp.begin(frames: n)
        dryRamp.set(MixLaw.wet(v.f(Bunker.dry) / 100)); dryRamp.begin(frames: n)
        let up = 1 - expf(-1 / (0.005 * Float(rate))), down = 1 - expf(-1 / (0.08 * Float(rate)))
        let ampStep = 1 - expf(-1 / (0.01 * Float(rate)))
        let lowest = max(20, focus / 4), highest = min(500, focus * 4)
        var peakBand: Float = 0
        for i in 0..<n {
            let x = 0.5 * (block.left[i] + block.right[i])
            let b = lp2.processFast(lp1.processFast(hp.processFast(x, .highpass), .lowpass), .lowpass)
            let a = abs(b)
            env += (a > env ? up : down) * (a - env)
            peakBand = max(peakBand, a)
            // Rising zero crossings with hysteresis (re-armed once the wave goes back under −h).
            let h = env * 0.1
            sinceCross += 1
            if armed {
                if last <= 0 && b > 0 && env > threshold * 0.5 {
                    armed = false
                    let heard = rate / Double(sinceCross)
                    if heard >= lowest && heard <= highest {
                        target = heard / Double(divide)
                        if hz <= 0 { hz = target }
                        crossings += 1
                        if crossings % divide == 0 {
                            // Pull the sub's phase half way back to a new cycle (locked to the bass).
                            var e = phase - phase.rounded()
                            if e < -0.5 { e += 1 }
                            phase -= 0.5 * e
                        }
                    }
                    sinceCross = 0
                }
            } else if b < -h {
                armed = true
            }
            last = b
            if target > 0 { hz *= exp(glide * log(target / max(hz, 1))) }
            let gate: Float = env > threshold ? 1 : 0
            amp += ampStep * (min(env * 2.5, 1) * gate - amp)
            var s: Float = 0
            if hz > 0 && amp > 1e-5 {
                phase += hz / rate
                if phase >= 1 { phase -= floor(phase) }
                s = Bunker.shaped(sinf(Float(2 * Double.pi * phase)), shape) * amp
            }
            let sub = s * subRamp.next(), dry = dryRamp.next()
            block.left[i] = block.left[i] * dry + sub
            block.right[i] = block.right[i] * dry + sub
        }
        hp.settle(); lp1.settle(); lp2.settle()
        if amp < 1e-5 { hz = 0; target = 0 }
        shownBand = peakBand > 1e-6 ? 20 * log10f(peakBand) : -120
    }

    func meter(_ out: UnsafeMutablePointer<Float>) {
        out[Bunker.Meter.hz] = amp > 0.01 ? Float(hz) : 0
        out[Bunker.Meter.level] = amp
        out[Bunker.Meter.band] = shownBand
    }
}
