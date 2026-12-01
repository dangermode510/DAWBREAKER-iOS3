// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - HUSH: voice and dialog clean-up, noise and room (stock Audio FX, RESTORE)
//
// Two cleaners on one short-time spectrum (frames of 1024 at 44.1/48 kHz, 2048 at 88.2/96 kHz,
// four to a frame, Hann; both sides read together and given the same gains so the image holds):
//   DENOISE    steady noise (hiss, hum, air conditioning, room tone) under the voice. Its level per
//              bin is followed all the time (ADAPTIVE: each bin's chance of holding more than noise
//              is judged every hop and the noise level moves only as far as the bin looks like
//              noise, so it follows the noise's true mean; ADAPT lets a bin that has looked like
//              sound for a while still move, so a noise that grows is caught up with), or learned
//              (LEARN: play the noise alone; FIXED: use what was learned). Each bin is then turned down by how far it stands over that
//              level, with the decision-directed estimate (the last hop's clean level weighs in, so
//              the gain moves smoothly and leaves no warbling tones behind), and leant towards the
//              floor as far as the bin looks like noise alone, never more than DENOISE dB. SENSITIVITY moves the noise level the gains are worked out against.
//   DEREVERB   the room's tail. What still sounds of the sound EARLY ms ago, fallen by ROOM DECAY
//              (60 dB per DECAY seconds), is counted as late reverberation and taken out of each
//              bin, never more than DEREVERB dB. EARLY keeps the first reflections (the voice's own
//              body); DEREVERB 0 = off.
//   SMOOTHING  the gains are averaged with the neighbouring bins and over time.
// LISTEN plays CLEAN (the result) or REMOVED (only what was taken out, to hear that nothing of the
// voice goes). OUTPUT. Latency one frame (21 ms at 48 kHz), reported. Nothing allocates in
// `process`.
// Meters (face): 0…19 input per band (dB), 20…39 noise level the gains use per band (dB), 40…59
// reduction per band (dB, 0 or below), 60 overall reduction now (dB), 61 1 while LEARN is taking
// the noise in.

enum Hush {
    static let typeID = "danger.hush"
    static let modes = ["ADAPTIVE", "LEARN", "FIXED"]
    static let listens = ["CLEAN", "REMOVED"]
    static let displayBands = 20
    static let params: [KitParam] = [
        .knob("hush.noise", "DENOISE", 0, 30, 12, .decibels),
        .knob("hush.sense", "SENSITIVITY", -10, 10, 0, .decibels),
        .steps("hush.mode", "NOISE", modes, 0),
        .knob("hush.adapt", "ADAPT", 1, 20, 5, .percent),
        .knob("hush.verb", "DEREVERB", 0, 30, 0, .decibels),
        .knob("hush.decay", "ROOM DECAY", 0.1, 4, 0.8, log: true),
        .knob("hush.early", "EARLY", 10, 120, 40, .milliseconds),
        .knob("hush.smooth", "SMOOTHING", 0, 100, 50, .percent),
        .steps("hush.listen", "LISTEN", listens, 0),
        .knob("hush.output", "OUTPUT", -12, 12, 0, .decibels),
    ]
    static let ix = KitIndex(params)
    static let noise = ix["hush.noise"], sense = ix["hush.sense"], mode = ix["hush.mode"], adapt = ix["hush.adapt"]
    static let verb = ix["hush.verb"], decay = ix["hush.decay"], early = ix["hush.early"], smooth = ix["hush.smooth"]
    static let listen = ix["hush.listen"], output = ix["hush.output"]
    enum Meter { static let input = 0, noise = 20, reduction = 40, overall = 60, learning = 61 }

    /// The frame at a rate (about the same bin width in Hz at every rate).
    static func frameSize(sampleRate: Double) -> Int { 1024 * (sampleRate <= 50_000 ? 1 : sampleRate <= 100_000 ? 2 : 4) }
    static let overlap = 4
    /// The longest EARLY in hops (at 48 kHz a hop is 5.3 ms): the history kept per bin.
    static let historyHops = 24
    /// The noise level is never taken above `minimumHeadroom` × the quietest the bin was over the
    /// last 8 stretches of `minimumPartSeconds` (about 2.4 s): a held note shorter than that is
    /// never mistaken for noise, however steady.
    static let minimumParts = 8, minimumPartSeconds = 0.3
    static let minimumHeadroom: Float = 8
    /// The display bands' edges: 20 bands evenly in octaves from 40 Hz to 16 kHz.
    static func band(of hz: Double) -> Int {
        guard hz >= 40, hz < 16_000 else { return -1 }
        return min(displayBands - 1, Int(log2(hz / 40) / log2(400) * Double(displayBands)))
    }
}

final class HushDSP: KitEffectDSP {
    private var sampleRate = 48_000.0
    private var n = 1024, hop = 256, bins = 513
    private var fft = KitFFT(size: 1024)
    private var window: UnsafeMutablePointer<Float> = .allocate(capacity: 1)
    private var prepared = false

    private enum Buf: Int, CaseIterable {
        // Frames (n).
        case frameL, frameR, inL, inR, outL, outR, accL, accR, zRe, zIm
        // Bins.
        case aR, aI, bR, bI, power, smoothed, tracked, presenceBuf, runMin, likely, learned, cleanPrev, gainNoise, gainVerb, gain, spread
        // Bins × history: the power of each past hop, newest last.
        case history
        // Bins × sub-windows: the quietest each bin was in each of the last eight stretches.
        case minima
    }
    private var buffers: [UnsafeMutablePointer<Float>] = []
    private func count(_ k: Buf) -> Int {
        switch k {
        case .history: return bins * Hush.historyHops
        case .minima: return bins * Hush.minimumParts
        default: return k.rawValue < Buf.aR.rawValue ? n : bins
        }
    }
    @inline(__always) private func b(_ k: Buf) -> UnsafeMutablePointer<Float> { buffers[k.rawValue] }
    private var band: UnsafeMutablePointer<Int32> = .allocate(capacity: 1)
    private let shown: UnsafeMutablePointer<Float> = {
        let p = UnsafeMutablePointer<Float>.allocate(capacity: 62)
        p.initialize(repeating: -120, count: 62)
        return p
    }()
    private var fill = 0
    private var historyAt = 0, historyFilled = 0
    private var hopsSeen = 0, learnedHops = 0
    private var learning = false, wasLearning = false
    private var partHops = 0, partAt = 0, partsFilled = 0

    var latencySamples: Int { Hush.frameSize(sampleRate: sampleRate) }
    var gainReductionDB: Float { shown[Hush.Meter.overall] }

    deinit { release(); shown.deallocate(); band.deallocate() }

    private func release() {
        guard prepared else { return }
        for p in buffers { p.deallocate() }
        buffers = []
        window.deallocate()
        prepared = false
    }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        release()
        self.sampleRate = sampleRate
        n = Hush.frameSize(sampleRate: sampleRate); hop = n / Hush.overlap; bins = n / 2 + 1
        fft = KitFFT(size: n)
        buffers = Buf.allCases.map { k in
            let c = count(k)
            let p = UnsafeMutablePointer<Float>.allocate(capacity: c)
            p.initialize(repeating: 0, count: c)
            return p
        }
        window = .allocate(capacity: n)
        for j in 0..<n { window[j] = 0.5 - 0.5 * Float(cos(2 * Double.pi * Double(j) / Double(n))) }
        band.deallocate(); band = .allocate(capacity: bins)
        for k in 0..<bins { band[k] = Int32(Hush.band(of: Double(k) * sampleRate / Double(n))) }
        prepared = true
        reset()
    }

    func reset() {
        guard prepared else { return }
        // May run on the audio thread: walks the raw values (no `allCases`, which makes an array).
        for r in 0..<buffers.count {
            guard let k = Buf(rawValue: r) else { continue }
            buffers[r].update(repeating: 0, count: count(k))
        }
        b(.gainNoise).update(repeating: 1, count: bins); b(.gainVerb).update(repeating: 1, count: bins)
        b(.gain).update(repeating: 1, count: bins)
        shown.update(repeating: -120, count: 62)
        shown[Hush.Meter.overall] = 0; shown[Hush.Meter.learning] = 0
        fill = 0; historyAt = 0; historyFilled = 0; hopsSeen = 0; learnedHops = 0; learning = false; wasLearning = false
        partHops = 0; partAt = 0; partsFilled = 0
    }

    func meter(_ out: UnsafeMutablePointer<Float>) { out.update(from: shown, count: 62) }

    func process(_ block: StereoBlock, _ v: KitValues) {
        guard prepared else { return }
        let inL = b(.inL), inR = b(.inR), outL = b(.outL), outR = b(.outR)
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
        let n = self.n, hop = self.hop, bins = self.bins, window = self.window
        let frameL = b(.frameL), frameR = b(.frameR), zRe = b(.zRe), zIm = b(.zIm)
        let aR = b(.aR), aI = b(.aI), bR = b(.bR), bI = b(.bI)
        let keep = n - hop
        frameL.update(from: frameL + hop, count: keep); (frameL + keep).update(from: b(.inL), count: hop)
        frameR.update(from: frameR + hop, count: keep); (frameR + keep).update(from: b(.inR), count: hop)
        for j in 0..<n { zRe[j] = frameL[j] * window[j]; zIm[j] = frameR[j] * window[j] }
        fft.transform(zRe, zIm, inverse: false)
        for k in 0..<bins {
            let j = (n - k) & (n - 1)
            let xr = zRe[k], xi = zIm[k], yr = zRe[j], yi = -zIm[j]
            aR[k] = 0.5 * (xr + yr); aI[k] = 0.5 * (xi + yi)
            bR[k] = 0.5 * (xi - yi); bI[k] = -0.5 * (xr - yr)
        }

        // Settings for this hop.
        let hopSeconds = Double(hop) / sampleRate
        let floorNoise = Float(pow(10, -v[Hush.noise] / 20)), floorVerb = Float(pow(10, -v[Hush.verb] / 20))
        let lnFloor = logf(floorNoise)
        let senseScale = Float(pow(10, v[Hush.sense] / 10))
        let mode = v.int(Hush.mode)
        let cap = Float(1 - min(max(v[Hush.adapt], 1), 20) / 100)                // ADAPT: how much a "sound" bin still updates
        let dereverb = v[Hush.verb] > 0.01
        let decayPerHop = pow(10, -6 * hopSeconds / max(v[Hush.decay], 0.05))    // power: 60 dB per DECAY
        let earlyHops = min(max(Int((v[Hush.early] * 0.001 / hopSeconds).rounded()), 1), Hush.historyHops - 1)
        let late = Float(pow(decayPerHop, Double(earlyHops)))
        let s = Float(min(max(v[Hush.smooth] / 100, 0), 1))
        let dd: Float = 0.92 + 0.07 * s                                           // decision-directed weight
        let removed = v.int(Hush.listen) == 1
        let out = Float(pow(10, v[Hush.output] / 20))

        let power = b(.power), sm = b(.smoothed), tracked = b(.tracked), learned = b(.learned), presence = b(.presenceBuf), likely = b(.likely)
        let prevClean = b(.cleanPrev), gN = b(.gainNoise), gV = b(.gainVerb), g = b(.gain), spread = b(.spread)
        let history = b(.history), runMin = b(.runMin), minima = b(.minima)
        let hopsPerPart = max(1, Int((Hush.minimumPartSeconds / hopSeconds).rounded()))
        partHops += 1
        let partDone = partHops >= hopsPerPart
        hopsSeen += 1
        learning = mode == 1
        // Pressing LEARN again starts a new noise print.
        if learning && !wasLearning { learnedHops = 0 }
        wasLearning = learning
        if learning { learnedHops += 1 }
        let learnWeight = 1 / Float(max(learnedHops, 1))
        let first = hopsSeen == 1
        let pastRow = (historyAt - earlyHops + Hush.historyHops) % Hush.historyHops
        let havePast = historyFilled > earlyHops

        for k in 0..<bins {
            let p = 0.5 * (aR[k] * aR[k] + aI[k] * aI[k] + bR[k] * bR[k] + bI[k] * bI[k]) + 1e-20
            power[k] = p
            // Lightly smoothed power (the late-tail estimate and the quietest-stretch ceiling use it).
            sm[k] = first ? p : 0.7 * sm[k] + 0.3 * p
            // The noise level, without a bias: how likely the bin holds more than noise (against
            // a 15 dB louder sound), the noise expected from that, then smoothed. A bin that has
            // looked like sound for long is still let through by ADAPT, so the level can rise.
            if first {
                tracked[k] = p; presence[k] = 0
            } else {
                let n0 = max(tracked[k], 1e-20)
                var sp = 1 / (1 + 32.6 * expf(-min(p / n0, 80) * 0.9693))
                presence[k] = 0.9 * presence[k] + 0.1 * sp
                if presence[k] > 0.99 { sp = min(sp, cap) }
                tracked[k] = 0.8 * n0 + 0.2 * ((1 - sp) * p + sp * n0)
            }
            // The ceiling from the quietest stretch.
            runMin[k] = first || partHops == 1 ? sm[k] : min(runMin[k], sm[k])
            var quietest = runMin[k]
            for q in 0..<partsFilled { quietest = min(quietest, minima[q * bins + k]) }
            tracked[k] = min(tracked[k], quietest * Hush.minimumHeadroom)
            if partDone { minima[partAt * bins + k] = runMin[k] }
            if learning { learned[k] += (p - learned[k]) * learnWeight }
            let noiseLevel = (mode == 0 || learnedHops == 0 ? tracked[k] : learned[k]) * senseScale
            // Decision-directed: the clean level is what the last hop kept, blended with now.
            let gamma = p / max(noiseLevel, 1e-20)
            let xi = dd * prevClean[k] / max(noiseLevel, 1e-20) + (1 - dd) * max(gamma - 1, 0)
            // How likely the bin holds sound now (against a sound 15 dB over the noise level used):
            // the gain leans to DENOISE's floor as far as the bin looks like noise alone, so noise
            // between words goes all the way down while the voice keeps its own gain.
            let q = first ? 1 : 1 / (1 + 32.6 * expf(-min(gamma, 80) * 0.9693))
            likely[k] = q
            let gH = max(xi / (1 + xi), floorNoise)
            gN[k] = expf(q * logf(gH) + (1 - q) * lnFloor)
            // The late tail: what sounded EARLY ago, fallen by the room's decay.
            if dereverb && havePast {
                let tail = history[pastRow * bins + k] * late
                let keepV = max(1 - tail / sm[k], floorVerb * floorVerb)            // as power
                gV[k] = 0.5 * gV[k] + 0.5 * keepV.squareRoot()
            } else {
                gV[k] = dereverb ? gV[k] : 1
            }
            g[k] = gN[k] * gV[k]
        }
        // SMOOTHING across the neighbouring bins (and the clean estimate for the next hop).
        if s > 0 && bins > 2 {
            spread[0] = g[0]; spread[bins - 1] = g[bins - 1]
            for k in 1..<(bins - 1) { spread[k] = (1 - s) * g[k] + s * (g[k - 1] + g[k] + g[k + 1]) / 3 }
            g.update(from: spread, count: bins)
        }
        for k in 0..<bins {
            prevClean[k] = gN[k] * gN[k] * power[k]
            // History: this hop's power for the late-tail estimate later.
            history[historyAt * bins + k] = sm[k]
        }
        historyAt = (historyAt + 1) % Hush.historyHops
        if partDone { partHops = 0; partAt = (partAt + 1) % Hush.minimumParts; partsFilled = min(partsFilled + 1, Hush.minimumParts) }
        historyFilled = min(historyFilled + 1, Hush.historyHops)

        // Apply (or keep only what was taken out), both sides with the same gain.
        var removedPower = 0.0, totalPower = 0.0
        for k in 0..<bins {
            let gk = removed ? 1 - g[k] : g[k]
            aR[k] *= gk; aI[k] *= gk; bR[k] *= gk; bI[k] *= gk
            totalPower += Double(power[k]); removedPower += Double(power[k] * g[k] * g[k])
        }
        if bins > 1 { aI[0] = 0; aI[bins - 1] = 0; bI[0] = 0; bI[bins - 1] = 0 }

        // The face: per band the input, the noise level used and the reduction.
        let scale = 4 / Float(n)
        for d in 0..<Hush.displayBands { shown[Hush.Meter.input + d] = 0; shown[Hush.Meter.noise + d] = 0; shown[Hush.Meter.reduction + d] = 0 }
        let counts = spread    // reused as per-band counters (first 20 slots) after the smoothing above
        for d in 0..<Hush.displayBands { counts[d] = 0 }
        for k in 0..<bins {
            let d = Int(band[k]); guard d >= 0 else { continue }
            let nl = (mode == 0 || learnedHops == 0 ? tracked[k] : learned[k]) * senseScale
            shown[Hush.Meter.input + d] += power[k]
            shown[Hush.Meter.noise + d] += nl
            shown[Hush.Meter.reduction + d] += g[k] * g[k] * power[k]
            counts[d] += 1
        }
        for d in 0..<Hush.displayBands {
            let pin = shown[Hush.Meter.input + d], kept = shown[Hush.Meter.reduction + d], c = max(counts[d], 1)
            shown[Hush.Meter.reduction + d] = pin > 1e-20 ? min(0, 10 * log10f(max(kept, 1e-30) / pin)) : 0
            shown[Hush.Meter.input + d] = 10 * log10f(pin / c * scale * scale + 1e-14)
            shown[Hush.Meter.noise + d] = 10 * log10f(shown[Hush.Meter.noise + d] / c * scale * scale + 1e-14)
        }
        shown[Hush.Meter.overall] = totalPower > 1e-20 ? Float(min(0, 10 * log10(max(removedPower, 1e-30) / totalPower))) : 0
        shown[Hush.Meter.learning] = learning ? 1 : 0

        let half = n / 2
        for k in 0..<bins { zRe[k] = aR[k] - bI[k]; zIm[k] = aI[k] + bR[k] }
        for k in 1..<half { zRe[n - k] = aR[k] + bI[k]; zIm[n - k] = -aI[k] + bR[k] }
        fft.transform(zRe, zIm, inverse: true)
        let norm: Float = out / 1.5
        let accL = b(.accL), accR = b(.accR)
        for j in 0..<n {
            let w = window[j] * norm
            accL[j] += zRe[j] * w
            accR[j] += zIm[j] * w
        }
        b(.outL).update(from: accL, count: hop); b(.outR).update(from: accR, count: hop)
        accL.update(from: accL + hop, count: keep); accR.update(from: accR + hop, count: keep)
        (accL + keep).update(repeating: 0, count: hop); (accR + keep).update(repeating: 0, count: hop)
    }
}
