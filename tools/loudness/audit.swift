// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// LUFS METER conformance: the test signals are built here from the published case descriptions
// (EBU Tech 3341 and 3342), fed through `StereoLoudness` (the meter's whole measuring engine) in
// 512-sample blocks, and each reading is held to the published tolerance. Every line prints what
// it measured and the limit; any miss fails the check.

var failures = 0
func line(_ ok: Bool, _ text: String) {
    print((ok ? "  ok    " : "  FAIL  ") + text)
    if !ok { failures += 1 }
}
setvbuf(stdout, nil, _IOLBF, 0)

/// One stretch of a test signal: a sine on both sides at `dBFS` peak for `seconds`.
struct Part { var dBFS: Double; var seconds: Double; var hz = 1000.0 }

/// Feeds the parts back to back (phase continuous) and returns the meter.
@discardableResult
func feed(_ parts: [Part], rate: Double = 48_000, into given: StereoLoudness? = nil,
          watch: ((StereoLoudness, Double) -> Void)? = nil) -> StereoLoudness {
    let m = given ?? StereoLoudness()
    if given == nil { m.prepare(sampleRate: rate) }
    let block = 512
    var l = [Float](repeating: 0, count: block), r = l
    var phase = 0.0, t = 0.0
    for part in parts {
        let a = pow(10, part.dBFS / 20), step = 2 * Double.pi * part.hz / rate
        var left = Int((part.seconds * rate).rounded())
        while left > 0 {
            let n = min(block, left)
            for i in 0..<n {
                let s = Float(a * sin(phase)); l[i] = s; r[i] = s
                phase += step; if phase > 2 * Double.pi { phase -= 2 * Double.pi }
            }
            l.withUnsafeBufferPointer { lp in r.withUnsafeBufferPointer { rp in m.measure(lp.baseAddress!, rp.baseAddress!, frames: n) } }
            left -= n; t += Double(n) / rate
            watch?(m, t)
        }
    }
    return m
}
func f(_ x: Float) -> String { String(format: "%.2f", x) }

/// Integrated loudness worked out plainly: K-weighted power per 400 ms block every 100 ms, the
/// absolute gate (−70 LUFS), the relative gate (10 LU under the gated mean), all in Double arrays.
func referenceIntegrated(_ parts: [Part], rate: Double = 48_000) -> Double {
    let kw = ImmersiveLoudnessMeter.kWeighting(sampleRate: rate)
    var z = [0.0, 0.0, 0.0, 0.0], power: [Double] = []
    var phase = 0.0
    for part in parts {
        let a = pow(10, part.dBFS / 20), step = 2 * Double.pi * part.hz / rate
        for _ in 0..<Int((part.seconds * rate).rounded()) {
            let x = a * sin(phase); phase += step
            let s = kw.shelf, h = kw.highPass
            let y1 = s[0] * x + z[0]; z[0] = s[1] * x - s[3] * y1 + z[1]; z[1] = s[2] * x - s[4] * y1
            let y2 = h[0] * y1 + z[2]; z[2] = h[1] * y1 - h[3] * y2 + z[3]; z[3] = h[2] * y1 - h[4] * y2
            power.append(2 * y2 * y2)                    // both sides
        }
    }
    let hop = Int(rate * 0.1), len = 4 * hop
    var blocks: [Double] = []
    var start = 0
    while start + len <= power.count { blocks.append(power[start..<(start + len)].reduce(0, +) / Double(len)); start += hop }
    func lufs(_ p: Double) -> Double { -0.691 + 10 * log10(p) }
    let loud = blocks.filter { lufs($0) > -70 }
    let gate = lufs(loud.reduce(0, +) / Double(loud.count)) - 10
    let kept = loud.filter { lufs($0) > gate }
    return lufs(kept.reduce(0, +) / Double(kept.count))
}

// MARK: EBU Tech 3341, loudness cases 1 to 5 (tolerance ±0.1 LU)

for rate in [48_000.0, 44_100.0] {
    let khz = rate == 48_000 ? "48" : "44.1"
    let c1 = feed([Part(dBFS: -23, seconds: 20)], rate: rate)
    line(abs(c1.momentary + 23) <= 0.1 && abs(c1.shortTerm + 23) <= 0.1 && abs(c1.integrated + 23) <= 0.1,
         "3341 case 1 (\(khz) kHz), 1 kHz at −23 dBFS: M \(f(c1.momentary)) S \(f(c1.shortTerm)) I \(f(c1.integrated)) (−23.0 ±0.1)")
    let c2 = feed([Part(dBFS: -33, seconds: 20)], rate: rate)
    line(abs(c2.momentary + 33) <= 0.1 && abs(c2.shortTerm + 33) <= 0.1 && abs(c2.integrated + 33) <= 0.1,
         "3341 case 2 (\(khz) kHz), 1 kHz at −33 dBFS: M \(f(c2.momentary)) S \(f(c2.shortTerm)) I \(f(c2.integrated)) (−33.0 ±0.1)")
    let c3 = feed([Part(dBFS: -36, seconds: 10), Part(dBFS: -23, seconds: 60), Part(dBFS: -36, seconds: 10)], rate: rate)
    line(abs(c3.integrated + 23) <= 0.1, "3341 case 3 (\(khz) kHz), −36 / −23 / −36 dBFS (relative gate): I \(f(c3.integrated)) (−23.0 ±0.1)")
    let c4 = feed([Part(dBFS: -72, seconds: 10), Part(dBFS: -36, seconds: 10), Part(dBFS: -23, seconds: 60),
                   Part(dBFS: -36, seconds: 10), Part(dBFS: -72, seconds: 10)], rate: rate)
    line(abs(c4.integrated + 23) <= 0.1, "3341 case 4 (\(khz) kHz), −72 / −36 / −23 / −36 / −72 dBFS (both gates): I \(f(c4.integrated)) (−23.0 ±0.1)")
    let c5 = feed([Part(dBFS: -26, seconds: 20), Part(dBFS: -20, seconds: 20.1), Part(dBFS: -26, seconds: 20)], rate: rate)
    line(abs(c5.integrated + 23) <= 0.1, "3341 case 5 (\(khz) kHz), −26 / −20 / −26 dBFS: I \(f(c5.integrated)) (−23.0 ±0.1)")
}

// Momentary and short-term follow a step within their windows.
do {
    var mAt = Float(0), sAt = Float(0)
    feed([Part(dBFS: -40, seconds: 5), Part(dBFS: -20, seconds: 3.5)]) { m, t in
        if mAt == 0 && t >= 5.45 { mAt = m.momentary }
        if sAt == 0 && t >= 8.05 { sAt = m.shortTerm }
    }
    line(abs(mAt + 20) <= 0.1, "momentary reads the new level 0.4 s after a step: \(f(mAt)) at 5.45 s (−20.0 ±0.1)")
    line(abs(sAt + 20) <= 0.1, "short-term reads the new level 3 s after a step: \(f(sAt)) at 8.05 s (−20.0 ±0.1)")
}

// Silence under the absolute gate never counts.
do {
    let m = feed([Part(dBFS: -80, seconds: 10)])
    line(m.integrated == LufsMeter.silent, "−80 dBFS only (under the −70 LUFS gate): integrated \(f(m.integrated)) (no reading)")
    // Blocks that straddle the edges count too (BS.1770 gates whole 400 ms blocks), so the
    // expected value is worked out here from the blocks themselves, without the meter's histogram.
    let parts = [Part(dBFS: -80, seconds: 30), Part(dBFS: -23, seconds: 10), Part(dBFS: -80, seconds: 30)]
    let n = feed(parts)
    let want = referenceIntegrated(parts)
    line(abs(Double(n.integrated) - want) <= 0.1,
         String(format: "10 s at −23 between 60 s under the gate: I %.2f against %.2f worked out block by block (±0.1)", n.integrated, want))
}

// MARK: EBU Tech 3341, true-peak cases 15 to 19 (tolerance +0.2 / −0.4 dB)

/// A sine at `hz` whose own peak is `dBTP`, started at `phaseDeg`, for 2 s at 48 kHz.
func truePeak(hz: Double, phaseDeg: Double, dBTP: Double) -> (Float, Double) {
    let m = StereoLoudness(); m.prepare(sampleRate: 48_000)
    let a = pow(10, dBTP / 20), n = 96_000
    var l = [Float](repeating: 0, count: n)
    var samplePeak = 0.0
    for i in 0..<n {
        // A 20 ms raised-cosine fade in: a sine switched on at full level overshoots between
        // samples at its first edge (any correct interpolator shows it), which is not the case.
        let fade = i < 960 ? 0.5 - 0.5 * cos(Double.pi * Double(i) / 960) : 1
        let s = fade * a * sin(2 * Double.pi * hz * Double(i) / 48_000 + phaseDeg * Double.pi / 180)
        l[i] = Float(s); samplePeak = max(samplePeak, abs(s))
    }
    l.withUnsafeBufferPointer { p in
        var done = 0
        while done < n { let k = min(512, n - done); m.measure(p.baseAddress! + done, p.baseAddress! + done, frames: k); done += k }
    }
    return (20 * log10f(max(m.peakL, m.peakR)), 20 * log10(samplePeak))
}
for (case_, hz, ph, want) in [(15, 12_000.0, 0.0, -6.0), (16, 12_000.0, 45.0, -6.0), (17, 8_000.0, 60.0, -6.0),
                              (18, 6_000.0, 67.5, -6.0), (19, 12_000.0, 45.0, 3.0)] {
    let (tp, sp) = truePeak(hz: hz, phaseDeg: ph, dBTP: want)
    let err = Double(tp) - want
    line(err <= 0.2 && err >= -0.4, String(format: "3341 case %d, %.0f Hz at %.1f° (sample peak %.2f dBFS): true peak %.2f dBTP (%.1f +0.2/−0.4)",
                                          case_, hz, ph, sp, tp, want))
}

// MARK: EBU Tech 3342, loudness range cases 1 to 4 (tolerance ±1 LU)

for (k, c) in [([(-20.0, 20.0), (-30, 20)], 10.0), ([(-20, 20), (-15, 20)], 5),
               ([(-40, 20), (-20, 20)], 20), ([(-50, 20), (-35, 20), (-20, 20), (-35, 20), (-50, 20)], 15)].enumerated() {
    let m = feed(c.0.map { Part(dBFS: $0.0, seconds: $0.1) })
    let steps = c.0.map { String(format: "%.0f", $0.0) }.joined(separator: " / ")
    line(abs(Double(m.range) - c.1) <= 1, String(format: "3342 case %d, %@ dBFS: LRA %.1f LU (%.0f ±1)", k + 1, steps, m.range, c.1))
}

// MARK: Reset and CPU

do {
    let m = feed([Part(dBFS: -6, seconds: 10)])
    m.reset()
    feed([Part(dBFS: -30, seconds: 10)], into: m)
    line(abs(m.integrated + 30) <= 0.1 && m.peakL < pow(10, -29.0 / 20),
         "reset forgets the earlier song: I \(f(m.integrated)), true peak \(f(20 * log10f(m.peakL))) (−30.0 ±0.1)")
    let t0 = DispatchTime.now().uptimeNanoseconds
    feed([Part(dBFS: -18, seconds: 60)], into: m)
    let pct = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e9 / 60 * 100
    line(pct < 2, String(format: "CPU measuring stereo with 4× true peak: %.2f %% of one core, signal making included (< 2)", pct))
}

print(failures == 0 ? "LUFS METER: all lines pass" : "LUFS METER: \(failures) line(s) fail")
exit(failures == 0 ? 0 : 1)
