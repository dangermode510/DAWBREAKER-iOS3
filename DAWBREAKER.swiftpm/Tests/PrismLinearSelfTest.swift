// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: PRISM EQ LINEAR PHASE and SIDECHAIN (R PRISM LINEAR, R PRISM SIDECHAIN)
//
// Through the real processor in 128-frame blocks at 48 kHz, with filters designed inline (as in an
// offline render): LINEAR PHASE must sound like the curve the face draws, be a pure delay of
// exactly its reported latency with no bands, have a symmetric impulse response (that is what
// linear phase means), keep Mid / Side and dynamic bands working, and report its latency. A KEY
// EXT band must move with the sidechain, not its own input, in both phase modes. The late-track
// order must put every key source before the track that listens to it. Runs on Linux too:
// tools/prism/check.sh.

extension SelfTest {
    /// Runs `seconds` of audio through a fresh PRISM: `input(n)` gives (L, R) at sample n,
    /// `key(n)` the sidechain (nil = no key connected). Returns the output.
    static func prismRun(_ patch: PrismPatch, seconds: Double, input: (Int) -> (Float, Float),
                         key: ((Int) -> (Float, Float))? = nil) -> (left: [Float], right: [Float], latency: Int) {
        let rate = 48_000.0, block = 128
        let wasOffline = RenderContext.offline
        RenderContext.offline = true
        defer { RenderContext.offline = wasOffline }
        let p = PrismEQProcessor()
        p.prepare(sampleRate: rate, maximumFrames: block)
        p.publish(patch, solo: nil)
        let total = Int(seconds * rate)
        let l = UnsafeMutablePointer<Float>.allocate(capacity: block), r = UnsafeMutablePointer<Float>.allocate(capacity: block)
        let kl = UnsafeMutablePointer<Float>.allocate(capacity: block), kr = UnsafeMutablePointer<Float>.allocate(capacity: block)
        defer { l.deallocate(); r.deallocate(); kl.deallocate(); kr.deallocate() }
        var outL = [Float](), outR = [Float]()
        outL.reserveCapacity(total); outR.reserveCapacity(total)
        var n = 0
        while n < total {
            let m = min(block, total - n)
            for i in 0..<m { (l[i], r[i]) = input(n + i) }
            if let key {
                for i in 0..<m { (kl[i], kr[i]) = key(n + i) }
                p.setSidechain(left: kl, right: kr, frames: m)
            }
            p.process(StereoBlock(left: l, right: r, frames: m))
            for i in 0..<m { outL.append(l[i]); outR.append(r[i]) }
            n += m
        }
        return (outL, outR, p.latencySamples)
    }

    /// RMS gain in dB of a steady sine (the second half of the run).
    static func prismSineGain(_ patch: PrismPatch, hz: Double, amplitude: Float = 0.5, rightSign: Float = 1,
                              keyHz: Double? = nil, keyAmplitude: Float = 0.5, seconds: Double = 0.8) -> (left: Double, right: Double) {
        let w = 2 * Double.pi * hz / 48_000
        let input: (Int) -> (Float, Float) = { n in let x = amplitude * Float(sin(w * Double(n))); return (x, rightSign * x) }
        let key: ((Int) -> (Float, Float))? = keyHz.map { kh in
            let kw = 2 * Double.pi * kh / 48_000
            return { n in let x = keyAmplitude * Float(sin(kw * Double(n))); return (x, x) }
        }
        let out = prismRun(patch, seconds: seconds, input: input, key: key)
        let start = out.left.count / 2
        var inSum = 0.0, sl = 0.0, sr = 0.0
        for n in start..<out.left.count {
            let x = Double(amplitude) * sin(w * Double(n))
            inSum += x * x
            sl += Double(out.left[n] * out.left[n]); sr += Double(out.right[n] * out.right[n])
        }
        func dB(_ a: Double) -> Double { 10 * log10(max(a / max(inSum, 1e-30), 1e-30)) }
        return (dB(sl), dB(sr))
    }

    static func prismLinearRegressions(_ check: (Bool, String) -> Void) {
        func band(_ shape: PrismShape, _ f: Double, gain: Double = 0, q: Double = 1, slope: Int = 24,
                  placement: PrismPlacement = .stereo) -> PrismBand {
            var b = PrismBand()
            b.used = true; b.shape = shape; b.frequency = f; b.gain = gain; b.q = q; b.slope = slope; b.placement = placement
            return b
        }
        func linear(_ bands: [PrismBand], resolution: Int = 1) -> PrismPatch {
            var p = PrismPatch()
            for (i, b) in bands.enumerated() { p.bands[i] = b }
            p.linearPhase = true
            p.resolution = resolution
            return p
        }

        // Latency: reported per resolution, 0 in ZERO LATENCY.
        check(PrismLinear.latency(resolution: 1, sampleRate: 48_000) == 256 + 2048 && PrismLinear.latency(resolution: 0, sampleRate: 44_100) == 256 + 1024
              && PrismLinear.latency(resolution: 3, sampleRate: 96_000) == 2048 + 16_384
              && PrismLinear.latency(resolution: 2, sampleRate: 48_000) == 512 + 4096,
              "R PRISM LINEAR: latency = hop + taps / 2 (hops 256 / 256 / 512 / 1024), both doubling at 96 kHz")
        let reported = prismRun(linear([]), seconds: 0.01, input: { _ in (0, 0) }).latency
        check(reported == 2304, "R PRISM LINEAR: MEDIUM must report 2304 samples at 48 kHz (got \(reported))")
        check(prismRun(PrismPatch(), seconds: 0.01, input: { _ in (0, 0) }).latency == 0, "R PRISM LINEAR: ZERO LATENCY must report 0")

        // No bands: a pure delay of exactly the latency (after the mode-switch fade).
        do {
            var seed: UInt32 = 0xBADA55
            func rnd() -> Float { seed = seed &* 1_664_525 &+ 1_013_904_223; return Float(Int32(bitPattern: seed)) / Float(Int32.max) * 0.5 }
            let x = (0..<24_000).map { _ in (rnd(), rnd()) }
            let out = prismRun(linear([]), seconds: 0.5, input: { n in n < x.count ? x[n] : (0, 0) })
            let L = out.latency
            var worst: Float = 0
            for n in 6000..<x.count { worst = max(worst, abs(out.left[n] - x[n - L].0), abs(out.right[n] - x[n - L].1)) }
            check(worst < 1e-4, "R PRISM LINEAR: with no bands the output must be the input delayed by exactly the latency (error \(worst))")
        }

        // Measured = drawn (the FIR follows the same curves).
        let cases: [(PrismBand, [Double], Double)] = [
            (band(.bell, 1000, gain: 6, q: 1), [1000, 300, 3000], 0.35),
            (band(.bell, 250, gain: -9, q: 2), [250, 120], 0.6),
            (band(.highShelf, 5000, gain: -6, q: 0.707), [12_000, 5000, 500], 0.35),
            (band(.lowShelf, 200, gain: 6, q: 0.707), [60, 200, 2000], 0.6),
            (band(.lowCut, 200, q: 0.707, slope: 24), [100, 200, 1000], 1.5),
            (band(.highCut, 2000, q: 0.707, slope: 12), [4000, 2000], 0.6),
            (band(.notch, 1000, q: 4), [700, 1500], 0.6)
        ]
        for (b, freqs, tol) in cases {
            for f in freqs {
                let drawn = PrismEQMath.magnitudeDB(b, gainDB: PrismEQMath.staticGain(b, scale: 100), at: f, sampleRate: 48_000)
                let heard = prismSineGain(linear([b]), hz: f).left
                check(abs(drawn - heard) < tol, "R PRISM LINEAR: \(b.shape.label) \(Int(b.frequency)) Hz at \(Int(f)) Hz must sound like it is drawn (drawn \(drawn), heard \(heard))")
            }
        }
        let fine = prismSineGain(linear([band(.lowCut, 60, q: 0.707, slope: 48)], resolution: 3), hz: 40).left
        let fineDrawn = PrismEQMath.magnitudeDB(band(.lowCut, 60, q: 0.707, slope: 48), gainDB: 0, at: 40, sampleRate: 48_000)
        check(abs(fine - fineDrawn) < 2, "R PRISM LINEAR: MAX must hold a steep low cut down low (drawn \(fineDrawn), heard \(fine))")

        // Linear phase = a symmetric impulse response around the latency.
        do {
            let at = 12_000
            let out = prismRun(linear([band(.bell, 800, gain: 9, q: 2), band(.highShelf, 6000, gain: -6, q: 0.707)]), seconds: 0.5,
                               input: { n in n == at ? (1, 1) : (0, 0) })
            let c = at + out.latency
            var peak: Float = 0, asym: Float = 0
            for m in 0..<2000 {
                peak = max(peak, abs(out.left[c + m]))
                asym = max(asym, abs(out.left[c + m] - out.left[c - m]))
            }
            var maxAt = c
            for n in (c - 3000)...(c + 3000) where abs(out.left[n]) > abs(out.left[maxAt]) { maxAt = n }
            check(maxAt == c && asym < peak * 1e-3, "R PRISM LINEAR: the impulse response must be symmetric around the latency (peak at \(maxAt - at), asymmetry \(asym / max(peak, 1e-9)))")
        }

        // Mid / side and left placements, and the 2 × 2 terms.
        let sideLinear = linear([band(.bell, 1000, gain: 12, q: 1, placement: .side)])
        let mono = prismSineGain(sideLinear, hz: 1000)
        check(abs(mono.left) < 0.1 && abs(mono.right) < 0.1, "R PRISM LINEAR: a side band must leave a mono signal alone (got \(mono.left))")
        let wide = prismSineGain(sideLinear, hz: 1000, rightSign: -1)
        check(abs(wide.left - 12) < 0.4 && abs(wide.right - 12) < 0.4, "R PRISM LINEAR: a side band must shape an out-of-phase signal (got \(wide.left))")
        let leftOnly = prismSineGain(linear([band(.bell, 1000, gain: 6, q: 1, placement: .left)]), hz: 1000)
        check(abs(leftOnly.left - 6) < 0.35 && abs(leftOnly.right) < 0.05, "R PRISM LINEAR: a left band must leave the right channel alone")
        do {
            let d = PrismLinearDesigner(sampleRate: 48_000)
            var bands = [PrismBand](repeating: PrismBand(), count: PrismPatch.bandCount)
            bands[0] = band(.bell, 1000, gain: 6, q: 1)
            let dyn = [Float](repeating: 0, count: PrismPatch.bandCount)
            let plain = bands.withUnsafeBufferPointer { b in dyn.withUnsafeBufferPointer { g in d.magnitudes(bands: b.baseAddress!, dynamic: g.baseAddress!, request: PrismLinearRequest()) } }
            bands[1] = band(.bell, 3000, gain: 6, q: 1, placement: .mid)
            let ms = bands.withUnsafeBufferPointer { b in dyn.withUnsafeBufferPointer { g in d.magnitudes(bands: b.baseAddress!, dynamic: g.baseAddress!, request: PrismLinearRequest()) } }
            check(plain.uses == [true, false, false, true] && ms.uses == [true, true, true, true],
                  "R PRISM LINEAR: cross terms are convolved only when a Mid / Side band needs them")
        }

        // Dynamic bands keep working (a movement filter after the FIR, one latency late).
        var dyn = band(.bell, 1000, gain: 0, q: 1)
        dyn.dynamic = true; dyn.dynamicRange = -12; dyn.threshold = -30
        let loud = prismSineGain(linear([dyn]), hz: 1000, amplitude: 0.5)
        let quiet = prismSineGain(linear([dyn]), hz: 1000, amplitude: 0.001)
        check(loud.left < -6, "R PRISM LINEAR: a dynamic band must cut a loud signal in its range (got \(loud.left) dB)")
        check(abs(quiet.left) < 0.3, "R PRISM LINEAR: a dynamic band must leave a quiet signal alone (got \(quiet.left) dB)")

        // SIDECHAIN: a KEY EXT band listens to the key, not its own input, in both modes.
        var ext = dyn
        ext.externalKey = true
        for lin in [false, true] {
            var p = PrismPatch(); p.bands[0] = ext; p.linearPhase = lin
            let mode = lin ? "LINEAR" : "ZERO LATENCY"
            let keyed = prismSineGain(p, hz: 1000, amplitude: 0.05, keyHz: 1000, keyAmplitude: 0.5)
            check(keyed.left < -6, "R PRISM SIDECHAIN (\(mode)): a loud key in the band's range must duck a quiet input (got \(keyed.left) dB)")
            let noKey = prismSineGain(p, hz: 1000, amplitude: 0.5)
            check(abs(noKey.left) < 0.3, "R PRISM SIDECHAIN (\(mode)): with no key connected a KEY EXT band must not react to its own loud input (got \(noKey.left) dB)")
            // A −20 dBFS key: 10 dB over the threshold in the band's range, under it three octaves away.
            let inBand = prismSineGain(p, hz: 1000, amplitude: 0.05, keyHz: 1000, keyAmplitude: 0.1)
            let offBand = prismSineGain(p, hz: 1000, amplitude: 0.05, keyHz: 8000, keyAmplitude: 0.1)
            check(inBand.left < -3 && offBand.left > -1,
                  "R PRISM SIDECHAIN (\(mode)): the key is heard through the band's own range (in band \(inBand.left) dB, three octaves away \(offBand.left) dB)")
            var internalKey = p; internalKey.bands[0].externalKey = false
            let ignored = prismSineGain(internalKey, hz: 1000, amplitude: 0.001, keyHz: 1000, keyAmplitude: 0.5)
            check(abs(ignored.left) < 0.3, "R PRISM SIDECHAIN (\(mode)): a KEY IN band must ignore the sidechain (got \(ignored.left) dB)")
        }

        // A key from the device input: Input 1 or Input 2 alone is heard in both sides.
        final class KeyProbe: SidechainReceiver {
            var left: UnsafePointer<Float>?, right: UnsafePointer<Float>?, frames = 0
            func setSidechain(left: UnsafePointer<Float>?, right: UnsafePointer<Float>?, frames: Int) { self.left = left; self.right = right; self.frames = frames }
        }
        let probe = KeyProbe(), tap = SidechainTap(maximumFrames: 4)
        let inL: [Float] = [1, 1, 1, 1], inR: [Float] = [2, 2, 2, 2]
        tap.capture(inL, inR, frames: 4)
        var heard: [Float] = []
        for side in [0, 1, 2] {
            SidechainFeed(receiver: probe, tap: tap, sourceIndex: -1, inputSide: side).deliver()
            heard += [probe.left?[0] ?? 0, probe.right?[0] ?? 0]
        }
        check(heard == [1, 2, 1, 1, 2, 2] && probe.frames == 4, "R PRISM SIDECHAIN: Input 1-2 keys in stereo, Input 1 or 2 alone in both sides (got \(heard))")

        // Late-track order: every key source before its listener, loops broken, stack mains left out.
        check(SidechainOrder.lateTracks(deps: [[], [0], [1]], excluded: [false, false, false]) == [1, 2],
              "R PRISM SIDECHAIN: listeners render after their sources, in chain order")
        check(SidechainOrder.lateTracks(deps: [[2], [], [1]], excluded: [false, false, false]) == [2, 0],
              "R PRISM SIDECHAIN: a listener keyed by another listener renders after it")
        let loop = SidechainOrder.lateTracks(deps: [[1], [0]], excluded: [false, false])
        check(Set(loop) == [0, 1] && loop.count == 2, "R PRISM SIDECHAIN: a loop still renders every track once")
        check(SidechainOrder.lateTracks(deps: [[], [0]], excluded: [false, true]).isEmpty, "R PRISM SIDECHAIN: stack mains never join the late phase")

        // Saved state carries the new settings; old patches open in ZERO LATENCY.
        if let old = try? JSONDecoder().decode(PrismPatch.self, from: Data(#"{"outputGain":1}"#.utf8)) {
            check(!old.linearPhase && old.resolution == 1 && !old.bands[0].externalKey, "R PRISM LINEAR: older patches must open in ZERO LATENCY, KEY IN")
        } else {
            check(false, "R PRISM LINEAR: an older patch must decode")
        }
    }
}
