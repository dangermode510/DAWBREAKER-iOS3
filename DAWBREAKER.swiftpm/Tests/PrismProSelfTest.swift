// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: PRISM EQ shapes, NATURAL PHASE, CHARACTER, output tools, SPECTRAL dynamics
//
// Through the real processor (tools/prism/check.sh runs these on Linux): FLAT TILT, ALL PASS and
// BRICKWALL measure as drawn; NATURAL PHASE follows the analog curve near the top where ZERO
// LATENCY cramps; GAIN-Q narrows a big bell; CHARACTER adds harmonics only to a working band;
// AUTO GAIN, PAN and polarity do what they say; a SPECTRAL band pulls down a loud tone without
// touching a quiet one beside it, and is otherwise a clean delay of its latency.

extension SelfTest {
    /// Level (dB re. amplitude 1) of `hz` in `x[from..<to]` (Goertzel, Hann-free: whole cycles).
    static func prismTone(_ x: [Float], hz: Double, from: Int, to: Int, rate: Double = 48_000) -> Double {
        let w = 2 * Double.pi * hz / rate
        var re = 0.0, im = 0.0
        for n in from..<min(to, x.count) {
            re += Double(x[n]) * cos(w * Double(n)); im -= Double(x[n]) * sin(w * Double(n))
        }
        let count = Double(min(to, x.count) - from)
        let amp = 2 * (re * re + im * im).squareRoot() / max(count, 1)
        return 20 * log10(max(amp, 1e-12))
    }

    static func prismProRegressions(_ check: (Bool, String) -> Void) {
        let rate = 48_000.0
        func band(_ shape: PrismShape, _ f: Double, gain: Double = 0, q: Double = 1, slope: Int = 24,
                  placement: PrismPlacement = .stereo) -> PrismBand {
            var b = PrismBand()
            b.used = true; b.shape = shape; b.frequency = f; b.gain = gain; b.q = q; b.slope = slope; b.placement = placement
            return b
        }
        func patch(_ bands: [PrismBand], _ edit: (inout PrismPatch) -> Void = { _ in }) -> PrismPatch {
            var p = PrismPatch()
            for (i, b) in bands.enumerated() { p.bands[i] = b }
            edit(&p)
            return p
        }

        // FLAT TILT: 0 dB at the pivot, gain / 10 dB per octave, heard as drawn.
        let tilt = band(.flatTilt, 1000, gain: 12)
        let at1k = PrismEQMath.magnitudeDB(tilt, gainDB: 12, at: 1000, sampleRate: rate)
        let at2k = PrismEQMath.magnitudeDB(tilt, gainDB: 12, at: 2000, sampleRate: rate)
        let at250 = PrismEQMath.magnitudeDB(tilt, gainDB: 12, at: 250, sampleRate: rate)
        check(abs(at1k) < 0.15 && abs(at2k - 1.2) < 0.35 && abs(at250 + 2.4) < 0.5,
              "R PRISM SHAPES: FLAT TILT +12 dB must pivot at its frequency at 1.2 dB/oct (1k \(at1k), 2k \(at2k), 250 \(at250))")
        for f in [100.0, 1000, 8000] {
            let heard = prismSineGain(patch([tilt]), hz: f).left
            let drawn = PrismEQMath.magnitudeDB(tilt, gainDB: 12, at: f, sampleRate: rate)
            check(abs(heard - drawn) < 0.35, "R PRISM SHAPES: FLAT TILT must sound as drawn at \(Int(f)) Hz (drawn \(drawn), heard \(heard))")
        }

        // ALL PASS: flat in level, but it moves phase.
        let ap = patch([band(.allPass, 1000, q: 2)])
        for f in [200.0, 1000, 5000] {
            check(abs(prismSineGain(ap, hz: f).left) < 0.1, "R PRISM SHAPES: ALL PASS must keep the level at \(Int(f)) Hz")
        }
        let apImpulse = prismRun(ap, seconds: 0.05, input: { n in n == 100 ? (1, 1) : (0, 0) })
        check(abs(apImpulse.left[100] - 1) > 0.05, "R PRISM SHAPES: ALL PASS must change the phase (an impulse is not passed untouched)")

        // BRICKWALL: a wall at the frequency.
        let wall = band(.lowCut, 1000, q: 0.707, slope: PrismBand.brickwall)
        let below = PrismEQMath.magnitudeDB(wall, gainDB: 0, at: 707, sampleRate: rate)
        let above = PrismEQMath.magnitudeDB(wall, gainDB: 0, at: 1414, sampleRate: rate)
        check(below < -80 && above > -0.5, "R PRISM SHAPES: BRICKWALL must be down 80 dB half an octave below and flat half an octave above (\(below), \(above))")
        let wallHeard = prismSineGain(patch([wall]), hz: 1600).left
        check(abs(wallHeard - PrismEQMath.magnitudeDB(wall, gainDB: 0, at: 1600, sampleRate: rate)) < 0.4,
              "R PRISM SHAPES: BRICKWALL must sound as drawn (heard \(wallHeard))")
        check(PrismBand.slopeLabel(PrismBand.brickwall) == "BRICKWALL", "R PRISM SHAPES: the brickwall slope is labelled BRICKWALL")

        // NATURAL PHASE: matches the analog bell up top, where ZERO LATENCY cramps; the same down low.
        let high = band(.bell, 14_000, gain: 12, q: 1)
        let natural = PrismDesignOptions(natural: true, gainQ: false)
        func analogBell(_ f: Double) -> Double {
            let x = f / 14_000, A = pow(10, 12.0 / 40), k = 1 / A
            let nr = 1 - x * x, ni = k * A * A * x, dr = 1 - x * x, di = k * x
            return 10 * log10((nr * nr + ni * ni) / (dr * dr + di * di))
        }
        let nat20 = PrismEQMath.magnitudeDB(high, gainDB: 12, at: 20_000, sampleRate: rate, options: natural)
        let zero20 = PrismEQMath.magnitudeDB(high, gainDB: 12, at: 20_000, sampleRate: rate)
        check(abs(nat20 - analogBell(20_000)) < 1.0 && abs(zero20 - analogBell(20_000)) > 1.5,
              "R PRISM NATURAL: a 14 kHz bell must follow the analog curve at 20 kHz (analog \(analogBell(20_000)), natural \(nat20), zero latency \(zero20))")
        let nat14 = PrismEQMath.magnitudeDB(high, gainDB: 12, at: 14_000, sampleRate: rate, options: natural)
        check(abs(nat14 - 12) < 0.1, "R PRISM NATURAL: the bell must keep its gain at its frequency (\(nat14))")
        let low = band(.bell, 1000, gain: 6, q: 1)
        let lowDiff = abs(PrismEQMath.magnitudeDB(low, gainDB: 6, at: 1500, sampleRate: rate, options: natural)
                          - PrismEQMath.magnitudeDB(low, gainDB: 6, at: 1500, sampleRate: rate))
        check(lowDiff < 0.15, "R PRISM NATURAL: down low it must match ZERO LATENCY (difference \(lowDiff) dB)")
        let natPatch = patch([high]) { $0.naturalPhase = true }
        for f in [8000.0, 14_000, 19_000] {
            let heard = prismSineGain(natPatch, hz: f).left
            let drawn = PrismEQMath.magnitudeDB(high, gainDB: 12, at: f, sampleRate: rate, options: natural)
            check(abs(heard - drawn) < 0.4, "R PRISM NATURAL: it must sound as drawn at \(Int(f)) Hz (drawn \(drawn), heard \(heard))")
        }
        for shape in [PrismShape.lowShelf, .highShelf, .lowCut, .highCut, .notch, .bandPass, .tiltShelf, .flatTilt] {
            let b = band(shape, 3000, gain: 6, q: 0.9, slope: 36)
            let g = shape.hasGain ? 6.0 : 0
            let ok = [100.0, 3000, 12_000].allSatisfy {
                PrismEQMath.magnitudeDB(b, gainDB: g, at: $0, sampleRate: rate, options: natural).isFinite
            }
            check(ok, "R PRISM NATURAL: \(shape.label) must design a finite curve")
        }
        check(patch([]) { $0.naturalPhase = true }.latency(sampleRate: rate) == 0, "R PRISM NATURAL: NATURAL PHASE adds no latency")

        // GAIN-Q: a big bell narrows.
        let big = band(.bell, 1000, gain: 18, q: 1)
        let wide = PrismEQMath.magnitudeDB(big, gainDB: 18, at: 2000, sampleRate: rate)
        let narrow = PrismEQMath.magnitudeDB(big, gainDB: 18, at: 2000, sampleRate: rate, options: PrismDesignOptions(natural: false, gainQ: true))
        check(narrow < wide - 3, "R PRISM GAIN-Q: an 18 dB bell must be narrower with GAIN-Q (an octave up: \(wide) → \(narrow) dB)")
        let gq = prismSineGain(patch([big]) { $0.gainQ = true }, hz: 2000).left
        check(abs(gq - narrow) < 0.4, "R PRISM GAIN-Q: it must sound as drawn (drawn \(narrow), heard \(gq))")

        // CHARACTER: harmonics from a working band only, more of them in WARM.
        func harmonics(_ character: Int, gain: Double, amp: Float) -> (h2: Double, h3: Double, fund: Double) {
            let p = patch([band(.bell, 1000, gain: gain, q: 0.7)]) { $0.character = character }
            let w = 2 * Double.pi * 1000 / rate
            let out = prismRun(p, seconds: 0.5, input: { n in let x = amp * Float(sin(w * Double(n))); return (x, x) })
            return (prismTone(out.left, hz: 2000, from: 12_000, to: 24_000), prismTone(out.left, hz: 3000, from: 12_000, to: 24_000),
                    prismTone(out.left, hz: 1000, from: 12_000, to: 24_000))
        }
        let clean = harmonics(0, gain: 12, amp: 0.25), subtle = harmonics(1, gain: 12, amp: 0.25), warm = harmonics(2, gain: 12, amp: 0.25)
        check(clean.h3 < -100 && subtle.h3 > clean.h3 + 30, "R PRISM CHARACTER: SUBTLE must add odd harmonics a CLEAN band does not (3rd: clean \(clean.h3), subtle \(subtle.h3))")
        check(warm.h2 > subtle.h2 + 20 && warm.h2 > -70, "R PRISM CHARACTER: WARM must add even harmonics (2nd: subtle \(subtle.h2), warm \(warm.h2))")
        check(abs(subtle.fund - clean.fund) < 1.5, "R PRISM CHARACTER: the band's gain stays about the same (clean \(clean.fund), subtle \(subtle.fund))")
        let resting = harmonics(2, gain: 0, amp: 0.25)
        check(resting.h2 < -100 && abs(resting.fund - 20 * log10(0.25)) < 0.05, "R PRISM CHARACTER: a band at 0 dB adds nothing (2nd \(resting.h2))")

        // AUTO GAIN: a broad boost is answered by a cut that keeps pink loudness level.
        var boost = [PrismBand](repeating: PrismBand(), count: PrismPatch.bandCount)
        boost[0] = band(.bell, 1000, gain: 6, q: 0.5)
        let scratch = UnsafeMutablePointer<PrismSection>.allocate(capacity: PrismEQMath.maxSections)
        scratch.initialize(repeating: .identity, count: PrismEQMath.maxSections)
        let trim = boost.withUnsafeBufferPointer {
            PrismEQMath.autoGainDB(bands: $0.baseAddress!, count: PrismPatch.bandCount, scale: 100, options: .plain, sampleRate: rate, scratch: scratch)
        }
        scratch.deallocate()
        check(trim < -1.5 && trim > -6, "R PRISM AUTO GAIN: a broad +6 dB bell must be answered by a cut (got \(trim) dB)")
        let autoOn = prismSineGain(patch([boost[0]]) { $0.autoGain = true }, hz: 1000).left
        let autoOff = prismSineGain(patch([boost[0]]), hz: 1000).left
        check(abs((autoOff - autoOn) + trim) < 0.3, "R PRISM AUTO GAIN: the output must drop by the trim (off \(autoOff), on \(autoOn), trim \(trim))")

        // PAN and polarity.
        let right = prismSineGain(PrismPatch(), hz: 1000)
        var panned = PrismPatch(); panned.outputPan = 1
        let p1 = prismSineGain(panned, hz: 1000)
        check(p1.left < -60 && abs(p1.right - right.right) < 0.05, "R PRISM OUTPUT: PAN fully right must silence the left only (\(p1.left), \(p1.right))")
        var flipped = PrismPatch(); flipped.invert = true
        let inv = prismRun(flipped, seconds: 0.05, input: { n in n == 500 ? (0.5, 0.25) : (0, 0) })
        check(abs(inv.left[500] + 0.5) < 1e-4 && abs(inv.right[500] + 0.25) < 1e-4, "R PRISM OUTPUT: polarity must flip both sides")
        check(PrismParam.index(of: PrismParam.pan) == PrismParam.panIndex && PrismParam.spec(PrismParam.pan)?.unit == .pan,
              "R PRISM OUTPUT: OUTPUT PAN is an automatable parameter")

        // Every band control is a parameter of its own (MIDI Learn, cards, lanes), and rides as automation.
        func ridden(_ p: PrismPatch, hz: Double, _ automation: [(ParameterID, Double)]) -> (left: Double, right: Double) {
            let eq = PrismEQProcessor()
            eq.prepare(sampleRate: rate, maximumFrames: 128)
            eq.publish(p, solo: nil)
            eq.mailbox.setAutomated(Set(automation.map { $0.0 }))
            for (id, v) in automation { eq.setParameter(id, value: v) }
            let w = 2 * Double.pi * hz / rate, total = Int(0.6 * rate)
            let l = UnsafeMutablePointer<Float>.allocate(capacity: 128), r = UnsafeMutablePointer<Float>.allocate(capacity: 128)
            defer { l.deallocate(); r.deallocate() }
            var inSum = 0.0, out = 0.0, n = 0
            while n < total {
                for i in 0..<128 { let x = 0.5 * Float(sin(w * Double(n + i))); l[i] = x; r[i] = x }
                let measuring = n >= total / 2
                if measuring { for i in 0..<128 { inSum += Double(l[i] * l[i]) } }
                eq.process(StereoBlock(left: l, right: r, frames: 128))
                if measuring { for i in 0..<128 { out += Double(l[i] * l[i]) } }
                n += 128
            }
            let g = 10 * log10(max(out / max(inSum, 1e-30), 1e-30))
            return (g, g)
        }
        check(PrismParam.Field.allCases.count == PrismParam.perBand
              && PrismParam.index(of: "prismeq.24.thresh") == 23 * PrismParam.perBand + PrismParam.Field.thresh.rawValue
              && PrismParam.index(of: "prismeq.2.shape") != PrismParam.index(of: "prismeq.2.slope")
              && PrismParam.index(of: "prismeq.2.thresholds") == nil && PrismParam.index(of: "prismeq.outputs") == nil,
              "R PRISM EQ: shape, slope, placement and the dynamics have IDs of their own")
        var auto = PrismPatch(); auto.bands[0] = band(.bell, 1000, gain: 0, q: 1)
        var learned = auto
        PrismParam.set(PrismParam.index(of: PrismParam.id(band: 0, .shape)) ?? 0, Double(PrismShape.highCut.rawValue), in: &learned)
        PrismParam.set(PrismParam.index(of: PrismParam.id(band: 0, .slope)) ?? 0, 99, in: &learned)
        PrismParam.set(PrismParam.index(of: PrismParam.id(band: 0, .thresh)) ?? 0, -200, in: &learned)
        PrismParam.set(PrismParam.index(of: PrismParam.id(band: 0, .key)) ?? 0, 1, in: &learned)
        check(learned.bands[0].shape == .highCut && learned.bands[0].slope == PrismBand.brickwall
              && learned.bands[0].threshold == -80 && learned.bands[0].externalKey,
              "R PRISM EQ: a learned control sets the band, kept in range (slope by its step)")
        let cutIDs = PrismParam.specs(for: learned).map(\.id)
        check(cutIDs.contains(PrismParam.id(band: 0, .slope)) && !cutIDs.contains(PrismParam.id(band: 0, .thresh))
              && PrismParam.specs(for: auto).map(\.id).contains(PrismParam.id(band: 0, .thresh)),
              "R PRISM EQ: a band offers the controls its shape has (SLOPE on cuts, dynamics with a gain)")
        let moved = PrismParam.changes(from: auto, to: learned).map(\.0)
        check(moved.contains(PrismParam.id(band: 0, .shape)) && moved.contains(PrismParam.id(band: 0, .key)) && !moved.contains(PrismParam.id(band: 0, .freq)),
              "R PRISM EQ: touching a band control reports that control (Learn, latch)")
        var dynamic = auto; dynamic.bands[0].gain = 0; dynamic.bands[0].dynamic = true; dynamic.bands[0].threshold = -60; dynamic.bands[0].dynamicRange = -12
        let quiet = ridden(dynamic, hz: 1000, [(PrismParam.id(band: 0, .thresh), 0)])
        let loud = ridden(dynamic, hz: 1000, [(PrismParam.id(band: 0, .thresh), -60)])
        check(loud.left < quiet.left - 1, "R PRISM EQ: an automated THRESHOLD moves the dynamic band (\(quiet.left) → \(loud.left))")
        let asCut = ridden(auto, hz: 8000, [(PrismParam.id(band: 0, .shape), Double(PrismShape.highCut.rawValue))])
        check(asCut.left < -20, "R PRISM EQ: an automated SHAPE changes the band's curve")


        // SPECTRAL: a loud 1 kHz tone is pulled down; a quiet 1.25 kHz tone in the same band is not.
        var spec = band(.bell, 1100, gain: 0, q: 0.7)
        spec.dynamic = true; spec.spectral = true; spec.dynamicRange = -12; spec.threshold = -30
        let specPatch = patch([spec])
        let latency = specPatch.latency(sampleRate: rate)
        check(latency == 1024, "R PRISM SPECTRAL: the stage must report its 1024-sample latency at 48 kHz (got \(latency))")
        var lowRes = specPatch; lowRes.resolution = 0
        var highRes = specPatch; highRes.resolution = 2
        var maxRes = specPatch; maxRes.resolution = 3
        check(lowRes.latency(sampleRate: rate) == 512 && highRes.latency(sampleRate: rate) == 2048 && maxRes.latency(sampleRate: rate) == 2048,
              "R PRISM SPECTRAL: RESOLUTION sets the spectral size (LOW 512, HIGH 2048, MAX runs as HIGH)")
        // SPECTRAL TILT: a 4 kHz tone 3 dB under the threshold triggers with the tilt (+6 dB at two octaves up) and not without it.
        var tilted = band(.bell, 4000, gain: 0, q: 0.7)
        tilted.dynamic = true; tilted.spectral = true; tilted.dynamicRange = -12; tilted.threshold = -9
        var flat = tilted; flat.spectralTilt = false
        let w4 = 2 * Double.pi * 4000 / rate
        let tone4: (Int) -> (Float, Float) = { n in let x = 0.25 * Float(sin(w4 * Double(n))); return (x, x) }
        let withTilt = prismTone(prismRun(patch([tilted]), seconds: 1, input: tone4).left, hz: 4000, from: 30_000, to: 48_000)
        let noTilt = prismTone(prismRun(patch([flat]), seconds: 1, input: tone4).left, hz: 4000, from: 30_000, to: 48_000)
        check(withTilt < noTilt - 0.5 && abs(noTilt - 20 * log10(0.25)) < 0.5,
              "R PRISM SPECTRAL: SPECTRAL TILT lets the highs trigger sooner (tilt \(withTilt), flat \(noTilt))")
        // DYNAMIC: RANGE reaches ±30 dB; TRIGGERING FREE listens only between its cuts; AUTO THRESHOLD follows the level.
        var widest = band(.bell, 1000, gain: 0, q: 1); widest.dynamic = true; widest.dynamicRange = -40; widest.sanitize()
        check(widest.dynamicRange == -30, "R PRISM DYNAMIC: RANGE goes to -30 dB (got \(widest.dynamicRange))")
        let w1k = 2 * Double.pi * 1000 / rate
        let tone1k: (Int) -> (Float, Float) = { n in let x = 0.5 * Float(sin(w1k * Double(n))); return (x, x) }
        var byBand = band(.bell, 1000, gain: 0, q: 1); byBand.dynamic = true; byBand.dynamicRange = -12; byBand.threshold = -20
        var byFree = byBand; byFree.triggerFree = true; byFree.triggerLow = 4000; byFree.triggerHigh = 8000
        var byAuto = byBand; byAuto.autoThreshold = true
        let heardBand = prismTone(prismRun(patch([byBand]), seconds: 1, input: tone1k).left, hz: 1000, from: 30_000, to: 48_000)
        let heardFree = prismTone(prismRun(patch([byFree]), seconds: 1, input: tone1k).left, hz: 1000, from: 30_000, to: 48_000)
        let heardAuto = prismTone(prismRun(patch([byAuto]), seconds: 8, input: tone1k).left, hz: 1000, from: 330_000, to: 380_000)
        let input1k = 20 * log10(0.5)
        check(heardBand < input1k - 5 && abs(heardFree - input1k) < 1,
              "R PRISM DYNAMIC: BAND triggers on its own range, FREE 4–8 kHz ignores a 1 kHz tone (band \(heardBand), free \(heardFree))")
        check(abs(heardAuto - input1k) < 1,
              "R PRISM DYNAMIC: AUTO THRESHOLD settles over a steady level, leaving it untouched (got \(heardAuto), input \(input1k))")
        var quick = byBand; quick.attack = 0; var slow = byBand; slow.attack = 100
        check(quick.attackMs < byBand.attackMs / 5 && slow.attackMs > byBand.attackMs * 5 && abs(byBand.attackMs - 3) < 0.01,
              "R PRISM DYNAMIC: ATTACK 50 % is the band's automatic time, 0 % ten times faster, 100 % ten times slower")
        let w1 = 2 * Double.pi * 1000 / rate, w2 = 2 * Double.pi * 1250 / rate
        let two: (Int) -> (Float, Float) = { n in
            let x = 0.5 * Float(sin(w1 * Double(n))) + 0.003 * Float(sin(w2 * Double(n)))
            return (x, x)
        }
        let specOut = prismRun(specPatch, seconds: 1.5, input: two)
        var whole = spec; whole.spectral = false
        let wholeOut = prismRun(patch([whole]), seconds: 1.5, input: two)
        let loudS = prismTone(specOut.left, hz: 1000, from: 48_000, to: 72_000), quietS = prismTone(specOut.left, hz: 1250, from: 48_000, to: 72_000)
        let quietW = prismTone(wholeOut.left, hz: 1250, from: 48_000, to: 72_000)
        let quietIn = 20 * log10(0.003)
        check(loudS < 20 * log10(0.5) - 6, "R PRISM SPECTRAL: the loud tone must be pulled down (got \(loudS) dB)")
        check(abs(quietS - quietIn) < 1.5 && quietW < quietIn - 3,
              "R PRISM SPECTRAL: the quiet tone must stay put (spectral \(quietS), whole band \(quietW), input \(quietIn))")
        // Below the threshold the stage is a clean delay of its latency.
        var seed: UInt32 = 0x5EED
        func rnd() -> Float { seed = seed &* 1_664_525 &+ 1_013_904_223; return Float(Int32(bitPattern: seed)) / Float(Int32.max) * 0.005 }
        let noise = (0..<30_000).map { _ in (rnd(), rnd()) }
        let clean2 = prismRun(specPatch, seconds: 0.7, input: { n in n < noise.count ? noise[n] : (0, 0) })
        var worst: Float = 0
        for n in 6000..<noise.count { worst = max(worst, abs(clean2.left[n] - noise[n - latency].0), abs(clean2.right[n] - noise[n - latency].1)) }
        check(worst < 2e-4, "R PRISM SPECTRAL: below the threshold the output must be the input delayed by the latency (error \(worst))")
        // A KEY EXT spectral band moves with the key.
        var keyed = spec; keyed.externalKey = true
        let keyedOut = prismSineGain(patch([keyed]), hz: 1000, amplitude: 0.05, keyHz: 1000, keyAmplitude: 0.5, seconds: 1.2)
        let unkeyed = prismSineGain(patch([keyed]), hz: 1000, amplitude: 0.5, seconds: 1.2)
        check(keyedOut.left < -6 && abs(unkeyed.left) < 0.5,
              "R PRISM SPECTRAL: a KEY EXT band must move with the key, not its input (keyed \(keyedOut.left), own loud input \(unkeyed.left))")
        // The face's meter and movement come from the processor: a KEY EXT spectral band reports what
        // its key brings (dB) and how far it moved; with the key gone it hears nothing.
        do {
            let wasOffline = RenderContext.offline
            RenderContext.offline = true
            defer { RenderContext.offline = wasOffline }
            let p = PrismEQProcessor()
            p.prepare(sampleRate: rate, maximumFrames: 128)
            p.publish(patch([keyed]), solo: nil)
            let l = UnsafeMutablePointer<Float>.allocate(capacity: 128), r = UnsafeMutablePointer<Float>.allocate(capacity: 128)
            let kl = UnsafeMutablePointer<Float>.allocate(capacity: 128)
            defer { l.deallocate(); r.deallocate(); kl.deallocate() }
            func play(blocks: Int, key: Bool, from start: Int) {
                for b in 0..<blocks {
                    for i in 0..<128 {
                        let n = start + b * 128 + i
                        l[i] = Float(0.05 * sin(2 * Double.pi * 1000 * Double(n) / rate)); r[i] = l[i]
                        kl[i] = Float(0.5 * sin(2 * Double.pi * 1000 * Double(n) / rate))
                    }
                    if key { p.setSidechain(left: kl, right: kl, frames: 128) }
                    p.process(StereoBlock(left: l, right: r, frames: 128))
                }
            }
            play(blocks: 300, key: true, from: 0)
            let heard = p.mailbox.readLevels()[0], moved = p.mailbox.readDynamicGains()[0]
            check(abs(heard - 20 * log10f(0.5)) < 3 && moved < -6,
                  "R PRISM SPECTRAL: the face reads the key's level and the band's movement from the processor (heard \(heard) dB, moved \(moved) dB)")
            play(blocks: 300, key: false, from: 300 * 128)
            check(p.mailbox.readLevels()[0] < -90, "R PRISM SPECTRAL: with the key gone the band hears nothing (\(p.mailbox.readLevels()[0]) dB)")
        }
        // A low band between two FFT bins still moves by its full range at its centre (RESOLUTION HIGH).
        var between = spec
        between.frequency = 60; between.q = 1; between.threshold = -40; between.dynamicRange = -12; between.spectralTilt = false
        let lowOut = prismRun(patch([between], { $0.resolution = 2 }), seconds: 2, input: { n in
            let x = Float(0.25 * sin(2 * Double.pi * 60 * Double(n) / rate)); return (x, x) })
        let lowDepth = prismTone(lowOut.left, hz: 60, from: 48_000, to: 96_000) - 20 * log10(0.25)
        check(lowDepth < -10.5, "R PRISM SPECTRAL: a 60 Hz band reaches its range at its centre (moved \(lowDepth) dB of -12)")
        // RESONANCE: no extra latency, no whole-spectrum auto band creation, and no boost.
        var res = spec
        res.resonance = true; res.spectralDensity = 50; res.frequency = 3000; res.q = 3; res.threshold = -40
        let resonancePatch = patch([res])
        check(resonancePatch.latency(sampleRate: rate) == latency, "R PRISM RESONANCE: shares the existing spectral stage")
        let flatPower: Float = 0.01
        check(PrismSpectral.resonanceTarget(levelPower: flatPower, referencePower: flatPower, threshold: -60, span: 12, density: 50) == 0,
              "R PRISM RESONANCE: flat local spectrum is not suppressed")
        check(PrismSpectral.resonanceTarget(levelPower: 0.1, referencePower: 0.0001, threshold: -40, span: 6, density: 50) == 6,
              "R PRISM RESONANCE: prominent peak is capped at range")
        check(PrismSpectral.resonanceTarget(levelPower: 0.0001, referencePower: 1e-10, threshold: -30, span: 12, density: 50) == 0,
              "R PRISM RESONANCE: threshold protects quiet peaks")
        let resonanceSignal: (Int) -> (Float, Float) = { n in
            let x = Float(0.35 * sin(2 * Double.pi * 3000 * Double(n) / rate)
                          + 0.35 * sin(2 * Double.pi * 12000 * Double(n) / rate))
            return (x, x)
        }
        let resOut = prismRun(resonancePatch, seconds: 1.5, input: resonanceSignal)
        let target = prismTone(resOut.left, hz: 3000, from: 48_000, to: 72_000)
        let outside = prismTone(resOut.left, hz: 12000, from: 48_000, to: 72_000)
        let inputDB = 20 * log10(0.35)
        check(target < inputDB - 3 && abs(outside - inputDB) < 1,
              "R PRISM RESONANCE: manually placed band cuts its ring but not the outside tone")
        if let data = try? JSONEncoder().encode(resonancePatch),
           let restored = try? JSONDecoder().decode(PrismPatch.self, from: data) {
            check(restored.bands[0].resonance && restored.bands[0].spectralDensity == 50,
                  "R PRISM RESONANCE: per-band settings survive save and restore")
        } else { check(false, "R PRISM RESONANCE: patch must round-trip") }
        // With LINEAR PHASE both latencies add up.
        var both = specPatch; both.linearPhase = true
        check(both.latency(sampleRate: rate) == 1024 + PrismLinear.latency(resolution: 1, sampleRate: rate),
              "R PRISM SPECTRAL: LINEAR PHASE and SPECTRAL latencies must add")

        // LINEAR PHASE: a dynamic band no longer redesigns the FIR (its movement runs after it).
        var dynLinear = band(.bell, 1000, gain: 0, q: 1)
        dynLinear.dynamic = true; dynLinear.dynamicRange = -12; dynLinear.threshold = -30
        let lin = prismSineGain(patch([dynLinear]) { $0.linearPhase = true; $0.resolution = 3 }, hz: 1000, amplitude: 0.5, seconds: 1.2)
        check(lin.left < -6, "R PRISM LINEAR: a dynamic band at MAX must still cut a loud tone (got \(lin.left) dB)")

        // Everything new saves with the patch; older patches open as before.
        var saved = PrismPatch()
        saved.naturalPhase = true; saved.character = 2; saved.gainQ = true; saved.autoGain = true; saved.outputPan = -0.4
        saved.invert = true; saved.piano = true; saved.analyzerResolution = 3; saved.analyzerSpeed = 1; saved.analyzerRange = 2
        saved.analyzerTilt = 4; saved.bands[0] = spec; saved.bands[1] = tilt; saved.bands[2] = wall
        saved.compareOther = PrismPatch().encodedSorted(); saved.compareB = true
        let back = (try? JSONEncoder().encode(saved)).flatMap { try? JSONDecoder().decode(PrismPatch.self, from: $0) }
        check(back == saved, "R PRISM SAVE: every new setting must survive a save")
        if let old = try? JSONDecoder().decode(PrismPatch.self, from: Data(#"{"outputGain":1,"bands":[{"used":true,"shape":0}]}"#.utf8)) {
            check(!old.naturalPhase && old.character == 0 && !old.autoGain && old.outputPan == 0 && !old.bands[0].spectral && old.analyzerResolution == 2,
                  "R PRISM SAVE: older patches open CLEAN, ZERO LATENCY, no auto gain, centred")
        } else {
            check(false, "R PRISM SAVE: an older patch must decode")
        }
    }
}
