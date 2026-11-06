// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: the waveform peak cache (Engine/WavePeaks.swift)
//
// R WAVEFORM: every drawing column's min / max must be the true loudest and quietest sample
// under it (a one-sample click shows at full height at every zoom), columns tile the clip with
// no gaps, the zoom picks envelope / line / dots, and loops and trims land on the right frames.
// The fuller version (random ranges against a brute-force scan, redraw cost) is
// tools/waveform/check.sh on Linux.

@MainActor extension SelfTest {
    static func waveformRegressions(_ check: (Bool, String) -> Void) {
        let n = 48_000 + 5
        let l = UnsafeMutablePointer<Float>.allocate(capacity: n), r = UnsafeMutablePointer<Float>.allocate(capacity: n)
        for i in 0..<n {
            l[i] = Float(sin(Double(i) * 0.013)) * 0.3
            r[i] = -l[i] * 0.5
        }
        l[30_001] = 0.99                      // a one-sample click
        let clip = ClipBuffer(frames: n, left: l, right: r)
        check(clip.wave.stereo, "R WAVEFORM: different sides read as stereo (two lanes when tall)")
        check(clip.peaks.count == (n + ClipBuffer.peakBlock - 1) / ClipBuffer.peakBlock, "R WAVEFORM: coarse overview still one value per 256 frames")

        var exact = true
        for (a, b) in [(0, 3), (5, 21), (17, 1000), (29_990, 30_100), (100, 47_000), (n - 7, n)] {
            for ch in [-1, 0, 1] {
                let s = clip.span(channel: ch, from: a, to: b)
                var lo: Float = 9, hi: Float = -9
                for k in a..<b {
                    if ch != 1 { lo = min(lo, l[k]); hi = max(hi, l[k]) }
                    if ch != 0 { lo = min(lo, r[k]); hi = max(hi, r[k]) }
                }
                if abs(s.lo - lo) > 2 / WavePeaks.unit || abs(s.hi - hi) > 2 / WavePeaks.unit || s.lo > lo || s.hi < hi { exact = false }
            }
        }
        check(exact, "R WAVEFORM: each column's min / max is the true sample min / max")

        var clickSeen = true
        for fpc in [1, 9, 64, 700, 12_000] {
            var a = 0, top: Float = 0
            while a < n { top = max(top, clip.span(channel: 0, from: a, to: a + fpc).hi); a += fpc }
            if top < 0.99 - 1 / WavePeaks.unit { clickSeen = false }
        }
        check(clickSeen, "R WAVEFORM: a one-sample click reaches full height at every zoom")

        check(WaveLayout.mode(framesPerPoint: 500, scale: 2) == .envelope
              && WaveLayout.mode(framesPerPoint: 1, scale: 2) == .line
              && WaveLayout.mode(framesPerPoint: 0.1, scale: 2) == .dots, "R WAVEFORM: zoom picks envelope, then line, then sample dots")

        let looped = WaveLayout.region(width: 400, from: 0, fullWidth: 400, offsetBeats: 0.5, lengthBeats: 4, looped: true,
                                       contentFrames: 24_000, framesPerBeat: 24_000)
        check(looped.count == 5 && abs(looped[0].frame0 - 12_000) < 1e-6 && abs(looped[1].frame0) < 1e-6,
              "R WAVEFORM: a looped, trimmed region restarts its audio at each pass")

        let seg = WaveLayout.region(width: 300, from: 0, fullWidth: 300, offsetBeats: 0, lengthBeats: 2, looped: false,
                                    contentFrames: n, framesPerBeat: 24_000)[0]
        var prev: Int? = nil, tiles = true
        var x = seg.x0
        while x < seg.x1 {
            if let (a, b) = WaveLayout.columnFrames(seg, x: x, width: 0.5, frames: n) { if let p = prev, a != p { tiles = false }; prev = b }
            x += 0.5
        }
        check(tiles, "R WAVEFORM: pixel columns tile the clip with no gaps")
    }
}
