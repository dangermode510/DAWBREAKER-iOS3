// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - SHRAPNEL: spectral gate (stock Audio FX, FILTER)
//
// Splits the sound into its frequencies and gates each one by its own level: inside a band
// (CENTER ± BANDWIDTH / 2 octaves) every frequency louder than THRESHOLD plays at SUPER and every
// one quieter at SUB; outside the band everything plays at OUTSIDE. Turn SUB down and only the
// loud partials of a sound survive (glassy, metallic, whistling); turn SUPER down and only the
// quiet ones (breath, room, hiss); sweep the band and it moves through the sound.
//
// How it runs (audio thread): a short-time Fourier transform (N = 1024 at 44.1 / 48 kHz, 2048
// to 96, 4096 above, Hann in and out, hops of N / 4; L and R in one complex FFT, as DEFUSE).
// Every hop, per bin: its level (dB, 0 = a full-scale sine, both sides' mean power), whether it
// is in the band (the band's edges fade over a sixth of an octave), and the gain it wants
// (SUPER or SUB, or OUTSIDE). The gain follows SMOOTH (gate opening and closing time, per bin,
// in dB at the hop rate) so the gate never chatters. MIX through MixLaw. The band's centre can
// sweep: SWEEP RATE (Hz) and SWEEP DEPTH (octaves, both ways) on a sine. Latency = N.
// Meters: 0 the band's centre now (Hz), 1 the share of the band's bins over THRESHOLD (0…1),
// 2…57 the level per display band (56 log bands, dBFS) for the face.

enum Shrapnel {
    static let params: [KitParam] = [
        .knob("shrapnel.center", "CENTER", 40, 16000, 1200, .hertz, log: true),
        .knob("shrapnel.width", "BANDWIDTH", 0.2, 10, 4),
        .knob("shrapnel.threshold", "THRESHOLD", -80, 0, -40, .decibels),
        .knob("shrapnel.super", "SUPER", -60, 12, 0, .decibels),
        .knob("shrapnel.sub", "SUB", -60, 12, -60, .decibels),
        .knob("shrapnel.outside", "OUTSIDE", -60, 12, 0, .decibels),
        .time("shrapnel.smooth", "SMOOTH", 500, 20),
        .knob("shrapnel.rate", "SWEEP RATE", 0, 10, 0, .hertz),
        .knob("shrapnel.depth", "SWEEP DEPTH", 0, 4, 1),
        .knob("shrapnel.mix", "MIX", 0, 100, 100, .percent)
    ]
    static let ix = KitIndex(params)
    static let center = ix["shrapnel.center"], width = ix["shrapnel.width"], threshold = ix["shrapnel.threshold"]
    static let superLevel = ix["shrapnel.super"], subLevel = ix["shrapnel.sub"], outside = ix["shrapnel.outside"]
    static let smooth = ix["shrapnel.smooth"], rate = ix["shrapnel.rate"], depth = ix["shrapnel.depth"], mix = ix["shrapnel.mix"]

    static func fftSize(sampleRate: Double) -> Int { Defuse.fftSize(sampleRate: sampleRate) }
    static func latency(sampleRate: Double) -> Int { fftSize(sampleRate: sampleRate) }
    static let displayBands = Defuse.displayBands
    enum Meter { static let center = 0, open = 1, firstBand = 2 }
    /// −60 dB on SUPER, SUB or OUTSIDE is off (silence).
    @inline(__always) static func gain(_ db: Double) -> Float { db <= -59.9 ? 0 : Float(pow(10, db / 20)) }
    /// How much of a frequency is in the band (1 inside, fading to 0 over a sixth of an octave).
    @inline(__always) static func inBand(octavesFromCenter o: Double, width: Double) -> Double {
        let edge = abs(o) - width / 2
        if edge <= 0 { return 1 }
        if edge >= 1.0 / 6 { return 0 }
        return 0.5 + 0.5 * cos(Double.pi * edge * 6)
    }
}

final class ShrapnelDSP: KitEffectDSP {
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
    private var aR: UnsafeMutablePointer<Float>!, aI: UnsafeMutablePointer<Float>!
    private var bR: UnsafeMutablePointer<Float>!, bI: UnsafeMutablePointer<Float>!
    /// Per bin: the gain now (dB, follows SMOOTH), its octave above 20 Hz, its display band.
    private var gainDB: UnsafeMutablePointer<Float>!, octave: UnsafeMutablePointer<Float>!
    private var band: UnsafeMutablePointer<Int32>!
    private let shown: UnsafeMutablePointer<Float> = {
        let p = UnsafeMutablePointer<Float>.allocate(capacity: Shrapnel.displayBands)
        p.initialize(repeating: -120, count: Shrapnel.displayBands)
        return p
    }()
    private var fill = 0
    private var lfo = 0.0
    private var centerNow: Float = 1200
    private var openShare: Float = 0

    var latencySamples: Int { Shrapnel.latency(sampleRate: sampleRate) }

    deinit { free(); shown.deallocate() }

    private func free() {
        guard prepared else { return }
        for p in [window, frameL, frameR, inL, inR, outL, outR, accL, accR, zRe, zIm, aR, aI, bR, bI, gainDB, octave] { p?.deallocate() }
        band.deallocate()
        prepared = false
    }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        free()
        self.sampleRate = sampleRate
        n = Shrapnel.fftSize(sampleRate: sampleRate)
        hop = n / 4
        bins = n / 2 + 1
        fft = KitFFT(size: n)
        func buf(_ c: Int) -> UnsafeMutablePointer<Float> { let p = UnsafeMutablePointer<Float>.allocate(capacity: c); p.initialize(repeating: 0, count: c); return p }
        window = buf(n)
        for j in 0..<n { window[j] = 0.5 - 0.5 * Float(cos(2 * Double.pi * Double(j) / Double(n))) }
        frameL = buf(n); frameR = buf(n); accL = buf(n); accR = buf(n); zRe = buf(n); zIm = buf(n)
        inL = buf(hop); inR = buf(hop); outL = buf(hop); outR = buf(hop)
        aR = buf(bins); aI = buf(bins); bR = buf(bins); bI = buf(bins)
        gainDB = buf(bins); octave = buf(bins)
        band = .allocate(capacity: bins)
        for k in 0..<bins {
            let hz = Double(k) * sampleRate / Double(n)
            octave[k] = Float(log2(max(hz, 1)))
            let b = hz < 20 ? -1 : Int((log(hz / 20) / log(1000) * Double(Shrapnel.displayBands)).rounded(.down))
            band[k] = Int32(b >= Shrapnel.displayBands ? -1 : b)
        }
        prepared = true
        reset()
    }

    func reset() {
        guard prepared else { return }
        frameL.update(repeating: 0, count: n); frameR.update(repeating: 0, count: n)
        accL.update(repeating: 0, count: n); accR.update(repeating: 0, count: n)
        inL.update(repeating: 0, count: hop); inR.update(repeating: 0, count: hop)
        outL.update(repeating: 0, count: hop); outR.update(repeating: 0, count: hop)
        gainDB.update(repeating: 0, count: bins)
        shown.update(repeating: -120, count: Shrapnel.displayBands)
        fill = 0; lfo = 0
    }

    func process(_ block: StereoBlock, _ v: KitValues) {
        guard prepared else { return }
        var i = 0
        let frames = block.frames
        while i < frames {
            let m = min(hop - fill, frames - i)
            (inL + fill).update(from: block.left + i, count: m)
            (inR + fill).update(from: block.right + i, count: m)
            (block.left + i).update(from: outL + fill, count: m)
            (block.right + i).update(from: outR + fill, count: m)
            fill += m
            i += m
            if fill == hop { runHop(v); fill = 0 }
        }
    }

    private func runHop(_ v: KitValues) {
        let keep = n - hop
        frameL.update(from: frameL + hop, count: keep); (frameL + keep).update(from: inL, count: hop)
        frameR.update(from: frameR + hop, count: keep); (frameR + keep).update(from: inR, count: hop)
        for j in 0..<n { zRe[j] = frameL[j] * window[j]; zIm[j] = frameR[j] * window[j] }
        fft.transform(zRe, zIm, inverse: false)
        for k in 0..<bins {
            let j = (n - k) & (n - 1)
            let xr = zRe[k], xi = zIm[k], yr = zRe[j], yi = -zIm[j]
            aR[k] = 0.5 * (xr + yr); aI[k] = 0.5 * (xi + yi)
            bR[k] = 0.5 * (xi - yi); bI[k] = -0.5 * (xr - yr)
        }
        let hopSeconds = Double(hop) / sampleRate
        // The band's centre, swept.
        lfo += v[Shrapnel.rate] * hopSeconds
        lfo -= floor(lfo)
        let centerOct = log2(v[Shrapnel.center]) + v[Shrapnel.depth] * sin(2 * Double.pi * lfo) * (v[Shrapnel.rate] > 0 ? 1 : 0)
        centerNow = Float(min(max(pow(2, centerOct), 20), sampleRate / 2))
        let width = v[Shrapnel.width]
        let threshold = v.f(Shrapnel.threshold)
        let superDB = Float(v[Shrapnel.superLevel]), subDB = Float(v[Shrapnel.subLevel]), outDB = Float(v[Shrapnel.outside])
        // Gains follow SMOOTH in dB: off (−60) is reached as −90 so the fade really closes.
        func floorDB(_ d: Float) -> Float { d <= -59.9 ? -90 : d }
        let sup = floorDB(superDB), sub = floorDB(subDB), out = floorDB(outDB)
        let k1 = Float(exp(-hopSeconds / max(v[Shrapnel.smooth] * 0.001, hopSeconds * 0.5)))
        let scale = 4 / Float(n), s2 = scale * scale
        let wet = MixLaw.wet(v.f(Shrapnel.mix) / 100)
        let fallBack = Float(30 * hopSeconds)
        for b in 0..<Shrapnel.displayBands { shown[b] = max(shown[b] - fallBack, -120) }
        var open = 0, inside = 0
        let co = Float(centerOct)
        for k in 0..<bins {
            let p = 0.5 * (aR[k] * aR[k] + aI[k] * aI[k] + bR[k] * bR[k] + bI[k] * bI[k]) * s2 + 1e-14
            let level = 10 * log10f(p)
            let bandShare = Float(Shrapnel.inBand(octavesFromCenter: Double(octave[k] - co), width: width))
            let gate = level > threshold ? sup : sub
            if bandShare > 0.5 { inside += 1; if level > threshold { open += 1 } }
            let target = out + bandShare * (gate - out)
            gainDB[k] = target + k1 * (gainDB[k] - target)
            let g = gainDB[k] <= -89 ? 0 : expf(gainDB[k] * 0.115_129_25)
            let f = 1 + wet * (g - 1)
            aR[k] *= f; aI[k] *= f; bR[k] *= f; bI[k] *= f
            let d = Int(band[k])
            if d >= 0 && level > shown[d] { shown[d] = level }
        }
        openShare = inside > 0 ? Float(open) / Float(inside) : 0
        let half = n / 2
        for k in 0..<bins { zRe[k] = aR[k] - bI[k]; zIm[k] = aI[k] + bR[k] }
        for k in 1..<half { zRe[n - k] = aR[k] + bI[k]; zIm[n - k] = -aI[k] + bR[k] }
        fft.transform(zRe, zIm, inverse: true)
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

    func meter(_ out: UnsafeMutablePointer<Float>) {
        out[Shrapnel.Meter.center] = centerNow
        out[Shrapnel.Meter.open] = openShare
        (out + Shrapnel.Meter.firstBand).update(from: shown, count: Shrapnel.displayBands)
    }
}
