// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - SCANNER: organ scanner vibrato and chorus (stock Audio FX, MODULATION)
//
// A tonewheel organ's vibrato is a delay line made of coils and capacitors with nine taps along
// it, and a spinning pickup (the scanner) that reads one tap after another and back, about seven
// times a second. The sound picks up a little pitch wobble (the delay sweeping), a faint pulse
// (later taps are slightly quieter) and a soft top (the line rolls off the highs). The CHORUS
// settings play the swept line together with the straight signal.
//
// Here (audio thread): a delay line per side; the scanner's place runs 0 → 8 → 0 as a triangle
// at RATE; the delay is the place between two taps, eased from one to the next (smoothstep, so
// the sweep moves tap by tap like the real one); DEPTH steps V1 / V2 / V3 sweep 0.35 / 0.7 /
// 1.1 ms of delay (C1 / C2 / C3 the same depths played with the dry: CHORUS MIX 100 % = equal
// parts, less leans to the dry). Each tap is
// 1 % quieter than the one before (the pulse), and TONE sets the line's low pass (3–12 kHz).
// STEREO PHASE puts the right side's scanner up to half a turn behind the left (0° = mono-like).
// OUTPUT −12…+12 dB. No latency.

enum Scanner {
    static let modes = ["V1", "V2", "V3", "C1", "C2", "C3"]
    /// Each depth step's whole sweep (ms of delay).
    static let sweepMs: [Double] = [0.35, 0.7, 1.1]
    static let params: [KitParam] = [
        .steps("scanner.mode", "MODE", modes, 2),
        .knob("scanner.rate", "RATE", 2, 12, 6.9, .hertz),
        .knob("scanner.phase", "STEREO PHASE", 0, 180, 0),
        .knob("scanner.chorus", "CHORUS MIX", 0, 100, 100, .percent),
        .knob("scanner.tone", "TONE", 3000, 12000, 7000, .hertz, log: true),
        .knob("scanner.output", "OUTPUT", -12, 12, 0, .decibels)
    ]
    static let ix = KitIndex(params)
    static let mode = ix["scanner.mode"], rate = ix["scanner.rate"], phase = ix["scanner.phase"]
    static let chorus = ix["scanner.chorus"], tone = ix["scanner.tone"], output = ix["scanner.output"]

    static let taps = 9
    /// The scanner's place (0…8, tap units) at phase p (0…1): a triangle, 0 → 8 → 0.
    @inline(__always) static func place(_ p: Double) -> Double {
        let x = p - floor(p)
        return (x < 0.5 ? x * 2 : 2 - x * 2) * Double(taps - 1)
    }
    /// The delay (0…1 of the sweep) at a place: eased from tap to tap.
    @inline(__always) static func eased(_ place: Double) -> Double {
        let i = floor(place), f = place - i
        let s = f * f * (3 - 2 * f)
        return (i + s) / Double(taps - 1)
    }
    /// Meters: 0 the left scanner's place (0…8), 1 the right's.
    enum Meter { static let left = 0, right = 1 }
}

final class ScannerDSP: KitEffectDSP {
    private var rate = 48_000.0
    private let size = 4096, mask = 4095
    private let bufL = KitStore(repeating: Float(0), count: 4096), bufR = KitStore(repeating: Float(0), count: 4096)
    private var w = 0
    private var phase = 0.0
    private var lpL: Float = 0, lpR: Float = 0
    private var outRamp = GainRamp(), dryRamp = GainRamp(), sweepRamp = GainRamp()
    private var placeL = 0.0, placeR = 0.0
    var latencySamples: Int { 0 }

    deinit { bufL.free(); bufR.free() }

    func prepare(sampleRate: Double, maximumFrames: Int) { rate = sampleRate; reset() }
    func reset() {
        for i in 0..<size { bufL[i] = 0; bufR[i] = 0 }
        w = 0; phase = 0; lpL = 0; lpR = 0
        outRamp.snap(); dryRamp.snap(); sweepRamp.snap()
    }

    @inline(__always) private func read(_ b: KitStore<Float>, _ delay: Double) -> Float {
        let d = max(delay, 1)
        let pos = Double(w) - d
        let i0 = Int(floor(pos)), f = Float(pos - floor(pos))
        let a = b[(i0 - 1) & mask], x0 = b[i0 & mask], x1 = b[(i0 + 1) & mask], c = b[(i0 + 2) & mask]
        // Cubic (Hermite) read: the sweep never buzzes.
        let c1 = 0.5 * (x1 - a), c2 = a - 2.5 * x0 + 2 * x1 - 0.5 * c, c3 = 0.5 * (c - a) + 1.5 * (x0 - x1)
        return ((c3 * f + c2) * f + c1) * f + x0
    }

    func process(_ block: StereoBlock, _ v: KitValues) {
        let n = block.frames
        let mode = min(max(v.int(Scanner.mode), 0), Scanner.modes.count - 1)
        let depth = mode % 3, chorus = mode >= 3
        let sweep = Scanner.sweepMs[depth] * 0.001 * rate
        sweepRamp.set(Float(sweep)); sweepRamp.begin(frames: n)
        let wet = chorus ? MixLaw.wet(v.f(Scanner.chorus) / 100) : 1
        dryRamp.set(chorus ? 1 - wet * 0.5 : 0); dryRamp.begin(frames: n)
        outRamp.set(KitMath.dbGain(v.f(Scanner.output))); outRamp.begin(frames: n)
        let wetGain: Float = chorus ? 0.5 * wet : 1
        let inc = v[Scanner.rate] / rate
        let offset = v[Scanner.phase] / 360
        let coef = 1 - expf(-2 * Float.pi * v.f(Scanner.tone) / Float(rate))
        // The base delay keeps the read clear of the write (≥ 2 samples for the cubic read).
        let base = 3.0
        for i in 0..<n {
            bufL[w] = block.left[i]; bufR[w] = block.right[i]
            let pl = Scanner.place(phase), pr = Scanner.place(phase + offset)
            let s = Double(sweepRamp.next())
            var yl = read(bufL, base + Scanner.eased(pl) * s)
            var yr = read(bufR, base + Scanner.eased(pr) * s)
            // Later taps are a little quieter (the pulse), then the line's soft top.
            yl *= 1 - 0.01 * Float(pl); yr *= 1 - 0.01 * Float(pr)
            lpL += coef * (yl - lpL); lpR += coef * (yr - lpR)
            let dry = dryRamp.next(), out = outRamp.next()
            block.left[i] = (block.left[i] * dry + lpL * wetGain) * out
            block.right[i] = (block.right[i] * dry + lpR * wetGain) * out
            w = (w + 1) & mask
            phase += inc
            if phase >= 1 { phase -= 1 }
            placeL = pl; placeR = pr
        }
        if !(lpL + lpR).isFinite { lpL = 0; lpR = 0 }
    }

    func meter(_ out: UnsafeMutablePointer<Float>) {
        out[Scanner.Meter.left] = Float(placeL)
        out[Scanner.Meter.right] = Float(placeR)
    }
}
