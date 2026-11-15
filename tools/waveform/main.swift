import Foundation

var passed = 0, failed = 0
func check(_ ok: Bool, _ what: String) {
    if ok { passed += 1 } else { failed += 1; print("FAIL \(what)") }
}

// A test signal with detail at every scale: a slow tone, a fast tone, clicks, silence, and
// left / right that differ.
let n = 48_000 * 20 + 37
let l = UnsafeMutablePointer<Float>.allocate(capacity: n)
let r = UnsafeMutablePointer<Float>.allocate(capacity: n)
var seed: UInt32 = 12345
for i in 0..<n {
    seed = seed &* 1_664_525 &+ 1_013_904_223
    let noise = Float(Int32(bitPattern: seed)) / Float(Int32.max) * 0.01
    var s = Float(sin(Double(i) * 2 * .pi * 110 / 48000)) * 0.5 + Float(sin(Double(i) * 2 * .pi * 7000 / 48000)) * 0.1 + noise
    if i % 12_000 == 0 { s = 0.98 }          // a one-sample click every quarter second
    if i % 12_000 == 1 { s = -0.97 }
    if (i / 96_000) % 5 == 4 { s = noise * 0.01 }   // quiet stretches
    l[i] = s
    r[i] = s * 0.7 + (i % 3 == 0 ? 0.05 : 0)
}
let t0 = Date()
let wave = WavePeaks(left: l, right: r, frames: n)
let buildSec = Date().timeIntervalSince(t0)

func brute(_ ch: Int, _ a: Int, _ b: Int) -> WaveSpan {
    var s = WaveSpan()
    for k in max(0, a)..<min(n, b) {
        if ch != 1 { s.add(sample: l[k]) }
        if ch != 0 { s.add(sample: r[k]) }
    }
    return s
}
let q: Float = 1.0 / WavePeaks.unit + 1e-6

check(wave.stereo, "left and right differ, so the cache is stereo")
check(wave.levels.first?.block == 16, "level 0 is 16 frames")
check(wave.levels.count >= 6, "levels up to the whole clip (\(wave.levels.count))")

// Random ranges of every size: min / max exact to the 1/8192 step, never inside the true
// peaks (a click can't be lost), RMS close.
var worstMin: Float = 0, worstRMS: Float = 0, inside = 0
for trial in 0..<4000 {
    seed = seed &* 1_664_525 &+ 1_013_904_223
    let len = 1 + Int(seed % UInt32([1, 7, 15, 16, 17, 63, 300, 5000, 70_000, 900_000][trial % 10]))
    seed = seed &* 1_664_525 &+ 1_013_904_223
    let a = Int(seed % UInt32(n - 1))
    let b = min(n, a + len)
    for ch in [-1, 0, 1] {
        let fast = wave.span(channel: ch, from: a, to: b, left: l, right: r)
        let slow = brute(ch, a, b)
        worstMin = max(worstMin, abs(fast.lo - slow.lo), abs(fast.hi - slow.hi))
        if fast.lo > slow.lo + 1e-6 || fast.hi < slow.hi - 1e-6 { inside += 1 }
        worstRMS = max(worstRMS, abs(fast.rms - slow.rms))
        if fast.count != slow.count { check(false, "count \(a)..<\(b) ch \(ch): \(fast.count) vs \(slow.count)") }
    }
}
check(worstMin <= q, "min / max within one 1/8192 step of the samples (worst \(worstMin))")
check(inside == 0, "the envelope never sits inside the true peaks (\(inside) times)")
check(worstRMS < 0.002, "RMS within 0.002 (worst \(worstRMS))")

// Every click shows at full height at every zoom (the old overview could skip it).
var clicksSeen = true
for fpc in [1, 10, 100, 1000, 10_000, 100_000] {
    var a = 0
    var top: Float = 0
    while a < 96_000 { let s = wave.span(channel: 0, from: a, to: a + fpc, left: l, right: r); top = max(top, s.hi); a += fpc }
    if top < 0.98 - q { clicksSeen = false; print("  click lost at \(fpc) frames per column (top \(top))") }
}
check(clicksSeen, "one-sample clicks reach full height at every zoom")

// Under 16 frames the samples themselves are read (exact, no quantising).
let tiny = wave.span(channel: 0, from: 1000, to: 1003, left: l, right: r)
check(tiny.lo == min(l[1000], l[1001], l[1002]) && tiny.hi == max(l[1000], l[1001], l[1002]), "3-frame column is the exact samples")
check(wave.span(channel: 0, from: n - 5, to: n + 100, left: l, right: r).count == 5, "a column past the end stops at the clip's end")
check(wave.span(channel: 0, from: 50, to: 50, left: l, right: r).isEmpty, "an empty range is empty")

// Old coarse overview kept for the Fader dock scope.
let peaks = wave.absPeaks(block: 256)
check(peaks.count == (n + 255) / 256, "abs overview has one value per 256 frames")
var peakOK = true
for i in stride(from: 0, to: peaks.count, by: 97) {
    let a = i * 256, b = min(n, a + 256)
    var m: Float = 0
    for k in a..<b { m = max(m, abs(l[k]), abs(r[k])) }
    if abs(m - peaks[i]) > q { peakOK = false }
}
check(peakOK, "abs overview matches the samples")

// Mono: identical sides are not split into lanes.
let m = WavePeaks(left: l, right: l, frames: 4096)
check(!m.stereo, "identical sides read as mono")
let empty = WavePeaks(left: l, right: r, frames: 0)
check(empty.span(channel: -1, from: 0, to: 10, left: l, right: r).isEmpty, "an empty clip draws nothing")

// Memory: about a tenth of the float samples.
let ratio = Double(wave.bytes) / Double(n * 2 * 4)
check(ratio < 0.14, "cache is \(String(format: "%.1f", ratio * 100)) % of the samples' memory")

// Layout: zoom modes.
check(WaveLayout.mode(framesPerPoint: 3000, scale: 2) == .envelope, "zoomed out: envelope")
check(WaveLayout.mode(framesPerPoint: 2, scale: 2) == .envelope, "a frame per pixel: envelope")
check(WaveLayout.mode(framesPerPoint: 1, scale: 2) == .line, "two pixels per sample: line")
check(WaveLayout.mode(framesPerPoint: 0.1, scale: 2) == .dots, "10 points per sample: dots")

// Layout: a plain region 4 beats at 120 BPM / 48 k (24 000 frames per beat), 400 pt wide,
// trimmed one beat into its audio.
let fpb = 24_000.0
var segs = WaveLayout.region(width: 400, from: 0, fullWidth: 400, offsetBeats: 1, lengthBeats: 4, looped: false, contentFrames: 96_000, framesPerBeat: fpb)
check(segs.count == 1 && abs(segs[0].x0) < 1e-9 && abs(segs[0].frame0 - 24_000) < 1e-6, "trimmed region starts one beat into its audio")
check(abs(segs[0].x1 - 300) < 1e-6, "audio runs out after 3 beats (x 300), the rest is empty")
// Windowed: only the visible 100 pt starting 250 pt in.
segs = WaveLayout.region(width: 100, from: 250, fullWidth: 400, offsetBeats: 1, lengthBeats: 4, looped: false, contentFrames: 96_000, framesPerBeat: fpb)
check(segs.count == 1 && abs(segs[0].frame0 - (1 + 2.5) * fpb) < 1e-6 && abs(segs[0].x1 - 50) < 1e-6, "a window into the clip starts at its own frame")
// Looped: 1-beat audio in a 4-beat region gives 4 passes, each from frame 0.
segs = WaveLayout.region(width: 400, from: 0, fullWidth: 400, offsetBeats: 0, lengthBeats: 4, looped: true, contentFrames: 24_000, framesPerBeat: fpb)
check(segs.count == 4 && segs.allSatisfy { abs($0.x1 - $0.x0 - 100) < 1e-6 } && abs(segs[2].frame0) < 1e-6, "looped region: one segment per pass")
// Looped with an offset half a beat in: the first pass is half long.
segs = WaveLayout.region(width: 400, from: 0, fullWidth: 400, offsetBeats: 0.5, lengthBeats: 4, looped: true, contentFrames: 24_000, framesPerBeat: fpb)
check(abs(segs[0].x1 - 50) < 1e-6 && abs(segs[0].frame0 - 12_000) < 1e-6, "looped with offset: first pass starts mid-audio")
// Region starts left of the drawing (audio editor) and ends inside it.
segs = WaveLayout.region(width: 1000, from: -200, fullWidth: 400, offsetBeats: 0, lengthBeats: 4, looped: false, contentFrames: 96_000, framesPerBeat: fpb)
check(segs.count == 1 && abs(segs[0].x0 - 200) < 1e-6 && abs(segs[0].x1 - 600) < 1e-6, "region inside a wider drawing")
// Columns tile the frames exactly: no gaps, no overlaps, at any zoom.
var tiles = true
for ppb in [0.5, 3.0, 40.0, 900.0, 30_000.0] {
    let full = 4 * ppb
    let s = WaveLayout.region(width: min(full, 3000), from: 0, fullWidth: full, offsetBeats: 0, lengthBeats: 4, looped: false, contentFrames: 96_000, framesPerBeat: fpb)[0]
    let scale = 3.0
    var prevEnd: Int? = nil
    var x = s.x0
    while x < s.x1 {
        if let (a, b) = WaveLayout.columnFrames(s, x: x, width: 1 / scale, frames: 96_000) {
            if let p = prevEnd, s.framesPerPoint / scale >= 1, a != p { tiles = false }
            prevEnd = b
        }
        x += 1 / scale
    }
}
check(tiles, "pixel columns tile the frames with no gaps")

// Cost of one full redraw: 20 visible stereo regions, 1366 pt at 2× (2732 columns, two lanes)
// at a range of zooms. The 100-track rule: redraws happen on scroll / zoom only.
let widthPx = 2732
var worstMs = 0.0
for fpp in [0.5, 4.0, 20.0, 120.0, 2000.0, 40_000.0] {
    let t = Date()
    var sink: Float = 0
    for region in 0..<20 {
        let start = (region * 7919) % max(1, n - min(n - 1, Int(Double(widthPx) * fpp)))
        for ch in 0..<2 {
            let seg = WaveSegment(x0: 0, x1: Double(widthPx), frame0: Double(start), framesPerPoint: fpp)
            for c in 0..<widthPx {
                if fpp < 1 { sink += (ch == 0 ? l : r)[min(n - 1, start + Int(Double(c) * fpp))]; continue }
                guard let (a, b) = WaveLayout.columnFrames(seg, x: Double(c), width: 1, frames: n) else { continue }
                let s = wave.span(channel: ch, from: a, to: b, left: l, right: r)
                sink += s.hi - s.lo + s.rms
            }
        }
    }
    let ms = Date().timeIntervalSince(t) * 1000
    worstMs = max(worstMs, ms)
    print(String(format: "  redraw, 20 stereo regions × 2732 px at %8.1f frames/px: %6.2f ms (%.0f)", fpp, ms, sink))
}
check(worstMs < 25, "a full-screen redraw of 20 regions reads its peaks in under 25 ms (worst \(String(format: "%.2f", worstMs)))")
print(String(format: "  build: %.1f ms for %.0f s of stereo (%d KB)", buildSec * 1000, Double(n) / 48000, wave.bytes / 1024))
check(buildSec < 0.5, "building the cache for 20 s of stereo takes under 0.5 s")

// Detail curve (2026-11-14): full scale reaches the edge, sign and order kept, quiet detail stands up.
check(WaveLayout.display(1) == 1 && WaveLayout.display(-1) == -1 && WaveLayout.display(0) == 0, "detail curve: 0 stays 0, full scale reaches the lane's edge")
check(WaveLayout.display(2) == 1 && WaveLayout.display(-3) == -1, "detail curve: over full scale stops at the edge")
var mono = true
var prev: Float = -2
for i in -1000...1000 { let v = WaveLayout.display(Float(i) / 1000); if v < prev { mono = false }; prev = v }
check(mono, "detail curve keeps every level in order")
let m20 = WaveLayout.display(0.1), m40 = WaveLayout.display(0.01)
check(m20 > 0.2 && m20 < 0.3, "−20 dBFS draws at about a quarter of the height (\(m20))")
check(m40 > 0.05, "−40 dBFS still shows (\(m40))")
check(abs(WaveLayout.display(-0.3) + WaveLayout.display(0.3)) < 1e-7, "detail curve is symmetric")
check(WaveLayout.clipLevel > 0.98 && WaveLayout.clipLevel < 1, "clip marks from −0.1 dBFS")

print("WAVEFORM: \(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
