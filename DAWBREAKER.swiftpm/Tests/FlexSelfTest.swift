// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: transient detection, the stretch algorithms and Follow Tempo's time map
//
// Synthetic audio with known answers: clicks at known places for the detector and Slice,
// a steady tone for Monophonic (its pitch must not move), a three-note chord for Polyphonic
// (its partials must stay where they were), and the beat ↔ second maths Follow Tempo uses.
// Pure Foundation, so tools/flex/check.sh runs exactly these lines on Linux too.

enum FlexSelfTest {
    static let rate = 44100.0

    /// Clicks (noise burst + low thump) at `times` seconds, `seconds` long, stereo copies.
    static func clicks(_ times: [Double], seconds: Double) -> [Float] {
        let n = Int(seconds * rate)
        var x = [Float](repeating: 0, count: n)
        var seed: UInt32 = 777
        for t in times {
            let start = Int(t * rate)
            for k in 0..<min(3000, n - start) {
                seed = seed &* 1664525 &+ 1013904223
                let noise = Float(Double(seed) / 4294967296.0 * 2 - 1)
                let fk = Float(k)
                x[start + k] += 0.6 * noise * expf(-fk / 300) + 0.4 * sinf(2 * .pi * 70 * fk / Float(rate)) * expf(-fk / 900)
            }
        }
        return x
    }

    static func tone(_ hz: [Double], seconds: Double, amp: Double = 0.25) -> [Float] {
        (0..<Int(seconds * rate)).map { i in
            let t = Double(i) / rate
            return Float(hz.reduce(0) { $0 + amp * sin(2 * .pi * $1 * t) })
        }
    }

    /// Strongest frequency between `lo` and `hi` Hz (autocorrelation peak, parabolic), from the middle of `x`.
    static func frequency(_ x: [Float], lo: Double, hi: Double) -> Double {
        let w = 4096
        let start = max(0, x.count / 2 - w)
        let minLag = Int(rate / hi), maxLag = Int(rate / lo)
        var best = -Double.greatestFiniteMagnitude, lag = minLag
        var r = [Double](repeating: 0, count: maxLag + 2)
        for l in max(1, minLag - 1)...(maxLag + 1) {
            var s = 0.0
            for i in 0..<w where start + i + l < x.count { s += Double(x[start + i] * x[start + i + l]) }
            r[l] = s
        }
        for l in minLag...maxLag where r[l] > best { best = r[l]; lag = l }
        let a = r[lag - 1], b = r[lag], c = r[lag + 1]
        let den = a - 2 * b + c
        let shift = abs(den) > 1e-12 ? 0.5 * (a - c) / den : 0
        return rate / (Double(lag) + shift)
    }

    /// Magnitude of `x`'s middle at `hz` (single-bin DFT, Hann window).
    static func level(_ x: [Float], at hz: Double) -> Double {
        let w = 8192
        let start = max(0, x.count / 2 - w / 2)
        var re = 0.0, im = 0.0
        for i in 0..<min(w, x.count - start) {
            let win = 0.5 - 0.5 * cos(2 * .pi * Double(i) / Double(w))
            let v = Double(x[start + i]) * win
            let ph = 2 * .pi * hz * Double(i) / rate
            re += v * cos(ph); im -= v * sin(ph)
        }
        return (re * re + im * im).squareRoot() / Double(w)
    }

    static func rms(_ x: [Float]) -> Double {
        let mid = x[(x.count / 4)..<(3 * x.count / 4)]
        return (mid.reduce(0.0) { $0 + Double($1 * $1) } / Double(max(mid.count, 1))).squareRoot()
    }

    static func stretch(_ x: [Float], factor: Double, mode: StretchMode, transients: [Int] = []) -> [Float] {
        let tl = StretchTimeline.uniform(sourceLength: x.count, factor: factor)
        var outL = [Float](repeating: 0, count: tl.targetLength), outR = outL
        x.withUnsafeBufferPointer { src in
            outL.withUnsafeMutableBufferPointer { l in
                outR.withUnsafeMutableBufferPointer { r in
                    _ = StretchEngine.render(left: src.baseAddress!, right: src.baseAddress!, frames: x.count, sampleRate: rate,
                                             timeline: tl, mode: mode, transients: transients,
                                             outLeft: l.baseAddress!, outRight: r.baseAddress!)
                }
            }
        }
        return outL
    }

    static func run(_ check: (Bool, String) -> Void) {
        // Time map.
        let tl = StretchTimeline.uniform(sourceLength: 44100, factor: 2)
        check(tl.targetLength == 88200 && abs(tl.source(atTarget: 1000) - 500) < 1e-6 && abs(tl.target(atSource: 500) - 1000) < 1e-6,
              "R FLEX: a ×2 stretch must be twice as long and play source frame 500 at output 1000")
        let map = FlexTimeMap(sourceTempo: 120)
        check(abs(map.seconds(atBeat: 8) - 4) < 1e-9 && abs(map.beat(atSeconds: 4) - 8) < 1e-9,
              "R FOLLOW TEMPO: 4 s of a 120 BPM file must be 8 beats")
        let at100 = map.timeline(sourceFrames: Int(4 * rate), sampleRate: rate, projectTempo: 100)
        check(abs(Double(at100.targetLength) - 4.8 * rate) < 2,
              "R FOLLOW TEMPO: 120 → 100 BPM must stretch by 120 / 100 (8 beats = 4.8 s, got \(Double(at100.targetLength) / rate) s)")
        let warped = FlexTimeMap(sourceTempo: 120, markers: [WarpMarker(sourceSeconds: 1.1, beat: 2), WarpMarker(sourceSeconds: 1.3, beat: 1.5)])
        check(warped.markers.count == 1 && abs(warped.beat(atSeconds: 1.1) - 2) < 1e-9 && abs(warped.seconds(atBeat: warped.beat(atSeconds: 0.7)) - 0.7) < 1e-9,
              "R WARP: markers must rise in time and beats (a crossing one dropped) and beats ↔ seconds must round-trip")
        let wtl = warped.timeline(sourceFrames: Int(2 * rate), sampleRate: rate, projectTempo: 120)
        check(abs(wtl.target(atSource: 1.1 * rate) - 2 * rate * 0.5) < 1 && abs(wtl.source(atTarget: 0.5 * rate * 0.5) - warped.seconds(atBeat: 0.5) * rate) < 1,
              "R WARP: the engine's timeline must put a warp marker's moment on its beat")
        let q = FlexTimeMap.quantized(transients: [0.48, 0.52, 1.03, 1.47], sourceTempo: 120, grid: 1)
        check(q.map(\.beat) == [1, 2, 3] && abs(q[0].sourceSeconds - 0.52) < 1e-9,
              "R QUANTIZE: hits near beats 1, 2, 3 must be pinned there, the nearer of two on one line kept (got \(q.map(\.beat)))")
        let shifted = FlexTimeMap.quantized(transients: [0.27, 0.74], sourceTempo: 120, grid: 1, gridOffset: 0.5)
        check(shifted.map(\.beat) == [0.5, 1.5],
              "R QUANTIZE: a region whose file starts half a beat off the grid must quantize to the song's grid (got \(shifted.map(\.beat)))")

        // Transients.
        let times = [0.1, 0.35, 0.6, 0.85, 1.2]
        let drums = clicks(times, seconds: 1.6)
        let found = TransientDetector.detect(drums, sampleRate: rate)
        let foundSec = found.map { Double($0) / rate }
        let matched = times.allSatisfy { t in foundSec.contains { abs($0 - t) < 0.004 } }
        check(matched && found.count == times.count,
              "R TRANSIENTS: 5 hits must give 5 markers within 4 ms (got \(foundSec.map { String(format: "%.3f", $0) }))")
        check(TransientDetector.detect([Float](repeating: 0, count: 44100), sampleRate: rate).isEmpty
              && TransientDetector.detect(tone([220], seconds: 1), sampleRate: rate).count <= 1
              && TransientDetector.detect(tone([220, 261.63, 329.63], seconds: 1.5, amp: 0.15), sampleRate: rate).count <= 1,
              "R TRANSIENTS: silence, a steady tone and a held chord (its beating) must give no slices")

        // Slice: twice as slow puts every hit twice as late, and each hit keeps its attack.
        let slow = stretch(drums, factor: 2, mode: .slice, transients: found)
        let slowHits = TransientDetector.detect(slow, sampleRate: rate).map { Double($0) / rate }
        check(slow.count == drums.count * 2 && times.allSatisfy { t in slowHits.contains { abs($0 - 2 * t) < 0.006 } },
              "R SLICE: ×2 must move hits at \(times) to twice as late (got \(slowHits.map { String(format: "%.3f", $0) }))")
        let fast = stretch(drums, factor: 0.75, mode: .slice, transients: found)
        let fastHits = TransientDetector.detect(fast, sampleRate: rate).map { Double($0) / rate }
        check(times.allSatisfy { t in fastHits.contains { abs($0 - 0.75 * t) < 0.006 } },
              "R SLICE: ×0.75 must move every hit to 3/4 of its time")

        // Monophonic: a 196 Hz tone keeps its pitch and level slowed and sped up.
        let g3 = tone([196, 392], seconds: 1.5, amp: 0.2)
        for f in [1.5, 0.7] {
            let y = stretch(g3, factor: f, mode: .monophonic)
            let hz = frequency(y, lo: 150, hi: 260)
            let db = 20 * log10(rms(y) / rms(g3))
            check(y.count == Int((Double(g3.count) * f).rounded()) && abs(hz / 196 - 1) < 0.01 && abs(db) < 1.5,
                  "R MONOPHONIC: ×\(f) must keep 196 Hz (got \(String(format: "%.1f", hz))) and the level (\(String(format: "%+.1f", db)) dB)")
        }

        // Polyphonic: an A minor triad keeps its three partials, no new ones between.
        let chord = tone([220, 261.63, 329.63], seconds: 1.5, amp: 0.15)
        for f in [1.25, 0.8] {
            let y = stretch(chord, factor: f, mode: .polyphonic)
            let on = [220, 261.63, 329.63].map { level(y, at: $0) / level(chord, at: $0) }
            let off = level(y, at: 290) / max(level(y, at: 261.63), 1e-12)
            check(on.allSatisfy { $0 > 0.7 && $0 < 1.3 } && off < 0.05 && abs(Double(y.count) - Double(chord.count) * f) < 2,
                  "R POLYPHONIC: ×\(f) must keep A3, C4, E4 at their levels (got \(on.map { String(format: "%.2f", $0) }), between \(String(format: "%.3f", off)))")
        }

        // The long polyphonic FFT may smear a hit before or after its target. A mapped
        // attack uses the original stereo samples at its onset, then returns to the vocoder.
        do {
            var l = [Float](repeating: 0, count: 22_050), r = l
            l[10_000] = 1; r[10_000] = 0.4
            let timeline = StretchTimeline.uniform(sourceLength: l.count, factor: 2)
            var outL = [Float](repeating: 0, count: timeline.targetLength), outR = outL
            l.withUnsafeBufferPointer { lp in r.withUnsafeBufferPointer { rp in
                outL.withUnsafeMutableBufferPointer { a in outR.withUnsafeMutableBufferPointer { b in
                    _ = StretchEngine.render(left: lp.baseAddress!, right: rp.baseAddress!, frames: l.count,
                                             sampleRate: rate, timeline: timeline, mode: .polyphonic,
                                             transients: [10_000], outLeft: a.baseAddress!, outRight: b.baseAddress!)
                } }
            } }
            check(abs(outL[20_000] - 1) < 1e-5 && abs(outR[20_000] - 0.4) < 1e-5
                  && outL.allSatisfy(\.isFinite) && outR.allSatisfy(\.isFinite),
                  "R POLYPHONIC: restored transient lands at the mapped sample with its stereo balance")
        }

        // Stereo holds: a left-only and a right-only note stay on their own sides.
        do {
            let l = tone([220], seconds: 1.5, amp: 0.2), r = tone([330], seconds: 1.5, amp: 0.2)
            let tl = StretchTimeline.uniform(sourceLength: l.count, factor: 1.3)
            var oL = [Float](repeating: 0, count: tl.targetLength), oR = oL
            l.withUnsafeBufferPointer { lp in r.withUnsafeBufferPointer { rp in
                oL.withUnsafeMutableBufferPointer { a in oR.withUnsafeMutableBufferPointer { b in
                    _ = StretchEngine.render(left: lp.baseAddress!, right: rp.baseAddress!, frames: l.count, sampleRate: rate, timeline: tl,
                                             mode: .polyphonic, transients: [], outLeft: a.baseAddress!, outRight: b.baseAddress!)
                } }
            } }
            // An off-frequency DFT bin also sees a tone's own phase-vocoder sidebands;
            // it cannot measure channel leakage. Drive one side with silence and measure
            // the signal that actually appears on that silent side instead.
            let silence = [Float](repeating: 0, count: l.count)
            func sideLeak(_ source: [Float], activeLeft: Bool) -> Double {
                var heard = [Float](repeating: 0, count: tl.targetLength)
                var silent = heard
                let inputL = activeLeft ? source : silence, inputR = activeLeft ? silence : source
                inputL.withUnsafeBufferPointer { lp in inputR.withUnsafeBufferPointer { rp in
                    heard.withUnsafeMutableBufferPointer { hp in silent.withUnsafeMutableBufferPointer { sp in
                        _ = StretchEngine.render(left: lp.baseAddress!, right: rp.baseAddress!, frames: source.count,
                                                 sampleRate: rate, timeline: tl, mode: .polyphonic, transients: [],
                                                 outLeft: activeLeft ? hp.baseAddress! : sp.baseAddress!,
                                                 outRight: activeLeft ? sp.baseAddress! : hp.baseAddress!)
                    } }
                } }
                return rms(silent) / max(rms(heard), 1e-12)
            }
            let leak = max(sideLeak(l, activeLeft: true), sideLeak(r, activeLeft: false))
            check(leak < 1e-4 && level(oL, at: 220) / level(l, at: 220) > 0.8
                  && level(oR, at: 330) / level(r, at: 330) > 0.8,
                  "R POLYPHONIC: stereo must stay apart (channel leak \(String(format: "%.6f", leak)))")
        }

        // Varispeed: pitch follows.
        let vs = stretch(tone([200], seconds: 1), factor: 2, mode: .varispeed)
        check(abs(frequency(vs, lo: 60, hi: 160) / 100 - 1) < 0.01, "R SPEED: ×2 varispeed must halve the pitch")

        // Auto picks by the material.
        func classify(_ x: [Float]) -> StretchMode {
            let t = TransientDetector.detect(x, sampleRate: rate)
            return x.withUnsafeBufferPointer { p in
                StretchEngine.classify(left: p.baseAddress!, right: p.baseAddress!, frames: x.count, sampleRate: rate, transients: t)
            }
        }
        let beat = clicks(stride(from: 0.05, to: 3.9, by: 0.25).map { $0 }, seconds: 4)
        check(classify(beat) == .slice && classify(tone([110, 220], seconds: 2, amp: 0.2)) == .monophonic
              && classify(tone([220, 277.18, 329.63, 415.3], seconds: 2, amp: 0.1)) == .polyphonic,
              "R AUTO: drums → Slice, a bass note → Monophonic, a chord → Polyphonic (got \(classify(beat)), \(classify(tone([110, 220], seconds: 2, amp: 0.2))), \(classify(tone([220, 277.18, 329.63, 415.3], seconds: 2, amp: 0.1))))")
    }
}
