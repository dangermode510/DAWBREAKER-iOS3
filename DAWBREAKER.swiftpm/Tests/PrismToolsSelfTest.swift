// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: PRISM EQ tools (EQ MATCH, SKETCH, GRAB, piano, collisions)
//
// The fitter draws known curves back with few bands, MATCH learns the tone difference between
// two spectra (not their level), GRAB finds real peaks only, note names read right, collision
// marks show only where both spectra are loud together, and a sketch reads as drawn.

extension SelfTest {
    static func prismToolsRegressions(_ check: (Bool, String) -> Void) {
        let fs = PrismFit.frequencies
        func rms(_ a: [Double], _ b: [Double]) -> Double { PrismFit.error(a, b).squareRoot() }
        func sum(_ bands: [PrismFitBand]) -> [Double] {
            var s = [Double](repeating: 0, count: fs.count)
            for b in bands { for (k, v) in PrismFit.curve(b).enumerated() { s[k] += v } }
            return s
        }

        // One bell comes back as one bell, where it was.
        let bell = PrismFitBand(shape: .bell, frequency: 1200, gain: 6, q: 1.4)
        let one = PrismFit.fit(PrismFit.curve(bell), maxBands: 6)
        check(!one.isEmpty && rms(PrismFit.curve(bell), sum(one)) < 0.3,
              "R PRISM TOOLS: a single bell must be fitted within 0.3 dB RMS (got \(rms(PrismFit.curve(bell), sum(one))))")
        if let b = one.first {
            check(abs(log2(b.frequency / 1200)) < 0.15 && abs(b.gain - 6) < 1,
                  "R PRISM TOOLS: the fitted bell must sit at 1.2 kHz, +6 dB (got \(Int(b.frequency)) Hz, \(b.gain) dB)")
        }

        // A mix: low shelf, a cut and a lift.
        let mix = [PrismFitBand(shape: .lowShelf, frequency: 120, gain: 4, q: 0.707),
                   PrismFitBand(shape: .bell, frequency: 400, gain: -5, q: 2),
                   PrismFitBand(shape: .bell, frequency: 5000, gain: 3, q: 0.8)]
        let target = sum(mix)
        let fitted = PrismFit.fit(target, maxBands: 8)
        check(rms(target, sum(fitted)) < 0.5 && fitted.count <= 8,
              "R PRISM TOOLS: three bands must be fitted within 0.5 dB RMS (got \(rms(target, sum(fitted))) with \(fitted.count))")
        check(PrismFit.fit([Double](repeating: 0, count: fs.count), maxBands: 8).isEmpty,
              "R PRISM TOOLS: a flat target must need no bands")
        check(PrismFit.fit(target, maxBands: 2).count <= 2, "R PRISM TOOLS: the fitter must keep to the band count asked for")

        // MATCH: the reference has +6 dB around 2 kHz and is 10 dB louder overall.
        let points = (0..<220).map { 10 * pow(3000, Double($0) / 219) }
        var learner = PrismMatchLearner(frequencies: points)
        for frame in 0..<30 {
            let wobble = Float(frame % 3) * 0.3
            let cur = points.map { f -> Float in Float(-30 - 3 * log2(f / 1000)) + wobble }
            let ref = points.enumerated().map { k, f -> Float in
                let bump = 6 * exp(-pow(log2(f / 2000) / 0.5, 2))
                return cur[k] + 10 + Float(bump)
            }
            learner.add(reference: ref, current: cur)
        }
        check(learner.frames == 30, "R PRISM TOOLS: MATCH must count every frame it learned")
        if let t = learner.target(smoothing: 0.33, amount: 1) {
            let at2k = t[fs.firstIndex { $0 >= 2000 } ?? 0], at200 = t[fs.firstIndex { $0 >= 200 } ?? 0]
            check(at2k - at200 > 4.5 && at2k - at200 < 7, "R PRISM TOOLS: MATCH must hear the +6 dB at 2 kHz (got \(at2k - at200))")
            check(abs(at200) < 2, "R PRISM TOOLS: MATCH must leave out the level difference (got \(at200) dB at 200 Hz)")
            let half = learner.target(smoothing: 0.33, amount: 0.5) ?? []
            check(half.count > 50 && abs(half[50] - t[50] * 0.5) < 0.01, "R PRISM TOOLS: MATCH AMOUNT must scale the curve")
            let bands = PrismFit.fit(t, maxBands: 6)
            check(!bands.isEmpty && rms(t, sum(bands)) < 1, "R PRISM TOOLS: the match curve must be fitted within 1 dB RMS")
        } else {
            check(false, "R PRISM TOOLS: MATCH must make a curve once it has heard both")
        }
        var silent = PrismMatchLearner(frequencies: points)
        silent.add(reference: [Float](repeating: -140, count: 220), current: [Float](repeating: -30, count: 220))
        check(silent.frames == 0 && silent.target(smoothing: 0.33, amount: 1) == nil,
              "R PRISM TOOLS: MATCH must not learn from silence")

        // GRAB: two resonances on a sloped floor, plus ripple that is not a peak.
        let spec = points.map { (f: Double) -> Float in
            let o: Double = log2(f)
            let floor: Double = -50 - 3 * (o - log2(1000.0)) + 0.8 * sin(o * 20)
            let d1: Double = (o - log2(500.0)) / 0.08, d2: Double = (o - log2(3000.0)) / 0.1
            let p1: Double = 18 * exp(-d1 * d1), p2: Double = 12 * exp(-d2 * d2)
            return Float(floor + p1 + p2)
        }
        let peaks = PrismPeaks.find(spec, frequencies: points)
        check(peaks.count == 2, "R PRISM TOOLS: GRAB must find the two resonances only (found \(peaks.count))")
        if peaks.count == 2 {
            check(abs(log2(peaks[0].frequency / 500)) < 0.05 && abs(log2(peaks[1].frequency / 3000)) < 0.05,
                  "R PRISM TOOLS: GRAB must place the peaks at 500 Hz and 3 kHz (got \(Int(peaks[0].frequency)), \(Int(peaks[1].frequency)))")
            check(peaks[0].q > 2, "R PRISM TOOLS: a narrow resonance must get a narrow Q (got \(peaks[0].q))")
        }

        // Notes.
        check(PrismNotes.name(440) == "A4" && PrismNotes.name(261.63) == "C4", "R PRISM TOOLS: 440 Hz reads A4, 261.6 Hz reads C4")
        check(PrismNotes.name(446) == "A4 +23¢", "R PRISM TOOLS: off-note readouts show cents (got \(PrismNotes.name(446)))")
        check(abs(PrismNotes.snapped(452) - 440) < 0.01 && abs(PrismNotes.snapped(32.9) - 32.703) < 0.01,
              "R PRISM TOOLS: snap to note must land on the nearest note")
        check(PrismNotes.isBlack(61) && !PrismNotes.isBlack(60), "R PRISM TOOLS: the piano must know its black keys")

        // Collisions: both loud and level only between 200 and 800 Hz.
        let a = points.map { f -> Float in f > 100 && f < 1000 ? -20 : -80 }
        let b = points.map { f -> Float in f > 200 && f < 800 ? -22 : (f > 5000 ? -20 : -90) }
        let mask = PrismCollision.mask(a, b)
        let hits = points.indices.filter { mask[$0] }.map { points[$0] }
        check(!hits.isEmpty && hits.allSatisfy { $0 > 200 && $0 < 800 },
              "R PRISM TOOLS: collisions must show only where both are loud together")

        check(!PrismCollision.mask(Array(repeating: -120, count: 32), Array(repeating: -120, count: 32)).contains(true),
              "R PRISM TOOLS: two silent spectra never collide")
        check(!PrismCollision.mask([-80, -20, .nan], [-80, -60, -20]).contains(true),
              "R PRISM TOOLS: silent, dissimilar and nonfinite bins never collide")
        // Tap lifecycle: different instances retain only their own PRE and POST samples.
        let tapA = PrismAnalyzerTap(), tapB = PrismAnalyzerTap()
        let preA = Array(repeating: Float(0.4), count: 32), postA = Array(repeating: Float(0.2), count: 32)
        let preB = Array(repeating: Float(-0.1), count: 32), postB = Array(repeating: Float(-0.6), count: 32)
        func push(_ tap: PrismAnalyzerTap, _ before: [Float], _ after: [Float]) {
            before.withUnsafeBufferPointer { a in after.withUnsafeBufferPointer { b in
                tap.push(preL: a.baseAddress!, preR: a.baseAddress!, postL: b.baseAddress!, postR: b.baseAddress!, keyL: nil, keyR: nil, frames: 32)
            }}
        }
        func read(_ tap: PrismAnalyzerTap) -> (UInt64, [Float], [Float]) {
            var before = Array(repeating: Float(0), count: 32), after = before, revision: UInt64 = 0
            var beforeR = before, afterR = after
            before.withUnsafeMutableBufferPointer { a in beforeR.withUnsafeMutableBufferPointer { b in
                after.withUnsafeMutableBufferPointer { c in afterR.withUnsafeMutableBufferPointer { d in
                    _ = tap.copy(preL: a.baseAddress!, preR: b.baseAddress!, postL: c.baseAddress!, postR: d.baseAddress!, count: 32, revision: &revision)
                }}
            }}
            return (revision, before, after)
        }
        push(tapA, preA, postA)
        check(!tapA.hasWatchers() && read(tapA).0 == 0, "R PRISM TAP: hidden analyzer skips writes")
        // Real stereo histories do not sum opposite-polarity waveforms into silence.
        let neg = preA.map { -$0 }
        tapA.startWatching()
        preA.withUnsafeBufferPointer { a in neg.withUnsafeBufferPointer { b in
            tapA.push(preL: a.baseAddress!, preR: b.baseAddress!, postL: a.baseAddress!, postR: b.baseAddress!, keyL: nil, keyR: nil, frames: 32)
        }}
        var antiPreL = preA, antiPreR = preA, antiPostL = preA, antiPostR = preA, producedAt: UInt64 = 0
        antiPreL.withUnsafeMutableBufferPointer { p in antiPreR.withUnsafeMutableBufferPointer { q in
            antiPostL.withUnsafeMutableBufferPointer { r in antiPostR.withUnsafeMutableBufferPointer { t in
                _ = tapA.copy(preL: p.baseAddress!, preR: q.baseAddress!, postL: r.baseAddress!, postR: t.baseAddress!, count: 32, publishedAt: &producedAt)
            }}
        }}
        check(antiPreL == preA && antiPreR == neg && antiPostL == preA && antiPostR == neg && producedAt > 0 && producedAt <= DispatchTime.now().uptimeNanoseconds,
              "R PRISM TAP: anti-phase PRE/POST channels remain distinct with actual producer timestamp")
        tapA.stopWatching()

        tapA.startWatching(); tapA.startWatching(); tapB.startWatching()
        push(tapA, preA, postA); push(tapB, preB, postB)
        let ra = read(tapA), rb = read(tapB)
        check(ra.0 == 1 && ra.1 == preA && ra.2 == postA && rb.0 == 1 && rb.1 == preB && rb.2 == postB,
              "R PRISM TAP: distinct slots have independent real PRE and POST buffers")
        tapA.stopWatching(); push(tapA, preA, postA)
        check(tapA.hasWatchers() && read(tapA).0 == 2, "R PRISM TAP: closing one of two readers does not stop the other")
        tapA.stopWatching(); push(tapA, preB, postB)
        check(!tapA.hasWatchers() && read(tapA).0 == 2 && tapB.hasWatchers(), "R PRISM TAP: closed slot stops receiving new samples")
        tapA.startWatching()
        check(read(tapA).0 == 0 && read(tapA).1.allSatisfy { $0 == 0 }, "R PRISM TAP: reopening cannot show stale spectrum")
        tapA.stopWatching(); tapB.stopWatching()

        // SKETCH: a drawn line from 100 Hz at +6 to 1 kHz at −6.
        let sketch = PrismSketch.target([(1000, -6), (100, 6), (316.2, 0)])
        let at316 = sketch[fs.firstIndex { $0 >= 316 } ?? 0], below = sketch[0], above = sketch[fs.count - 1]
        check(abs(at316) < 0.5 && below == 0 && above == 0, "R PRISM TOOLS: a sketch must read as drawn, 0 dB outside it")
        let sketched = PrismFit.fit(sketch, maxBands: 6)
        check(!sketched.isEmpty && rms(sketch, sum(sketched)) < 1.6,
              "R PRISM TOOLS: a sketch must become bands within 1.6 dB RMS (got \(rms(sketch, sum(sketched))))")

        // Speed: a full 24-band fit stays quick enough to run as soon as MATCH is pressed.
        let start = Date()
        let busy = (0..<fs.count).map { (k: Int) -> Double in
            let x = Double(k)
            let a: Double = 4 * sin(x * 0.4)
            return a + 3 * cos(x * 0.13)
        }
        _ = PrismFit.fit(busy, maxBands: 24)
        let seconds = Date().timeIntervalSince(start)
        check(seconds < 3, "R PRISM TOOLS: a 24-band fit must take under 3 s (took \(seconds))")
    }
}
