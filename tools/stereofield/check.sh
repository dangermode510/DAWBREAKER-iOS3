#!/bin/sh
# STEREO SPREAD's stereo field, on Linux (no Xcode), R STEREO FIELD: the ring the audio thread
# fills (nothing copied while no face watches, wrap-around, the newest pairs when more came),
# the field's arithmetic in Engine/StereoFieldTap.swift (mono straight up, hard left / right on
# the speaker rays, out of phase on the floor, a negative sum folded up, the 48 dB level scale,
# the loudest pair of each slice kept), the vectorscope's three pictures (POLAR SAMPLE and
# LISSAJOUS projections, POLAR LEVEL's spiky shape on its own 30 dB scale with a held outline,
# the phosphor's dots: mono a vertical line, stereo spread, silence dark), the bars' ballistics
# (peak at once, 26 dB/s fall, 1.2 s hold) and the correlation (+1 mono, −1 opposed, 0
# unrelated), then the costs: the audio thread's copy and one display frame's work. Source
# rules: only STEREO SPREAD (and FINISHER's IMAGER) keeps a ring, the processor writes it after
# the block, the field draws on layers with actions off and no SwiftUI redraw, stops copying
# off screen, and the face no longer reads a per-frame meter row.
# Usage: tools/stereofield/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

{ printf "%s\n" "import Foundation" "#if canImport(Atomics)" "import Atomics" "#else" "import Synchronization" "#endif"; awk '/^final class StereoFieldRing/,/^}/' "$app/Engine/KitDSP.swift"; } > "$work/ring.swift"

cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
func check(_ ok: Bool, _ msg: String) { if ok { passed += 1 } else { failed.append("R STEREO FIELD: " + msg) } }
func near(_ a: Float, _ b: Float, _ e: Float = 1e-4) -> Bool { abs(a - b) < e }
let pi: Float = Float.pi

// MARK: The ring
let ring = StereoFieldRing()
let n = 256
let l = UnsafeMutablePointer<Float>.allocate(capacity: n), r = UnsafeMutablePointer<Float>.allocate(capacity: n)
for i in 0..<n { l[i] = Float(i); r[i] = -Float(i) }
let out = UnsafeMutablePointer<Float>.allocate(capacity: 2 * StereoFieldRing.capacity)
var mark = -1
ring.write(l, r, frames: n)
check(ring.written == 0, "nothing is copied while no face watches")
ring.startWatching()
check(ring.copyNew(since: &mark, into: out, maxPairs: StereoFieldRing.capacity) == 0, "a first read only sets the mark")
ring.write(l, r, frames: n)
var got = ring.copyNew(since: &mark, into: out, maxPairs: StereoFieldRing.capacity)
check(got == n && out[0] == 0 && out[1] == 0 && out[2 * 255] == 255 && out[2 * 255 + 1] == -255, "a block comes back in order, L then R")
check(ring.copyNew(since: &mark, into: out, maxPairs: StereoFieldRing.capacity) == 0, "nothing new = nothing copied")
for _ in 0..<40 { ring.write(l, r, frames: n) }   // 10,240 pairs: past the ring's 8,192, wrapping
got = ring.copyNew(since: &mark, into: out, maxPairs: 1000)
check(got == 1000, "more than asked = the newest asked for")
check(out[2 * 999] == 255 && out[2 * 999 + 1] == -255 && out[0] == Float((n - 1000 % n) % n), "the newest pairs, oldest first, across the wrap")
ring.startWatching()
ring.stopWatching()  // A replacement face still watches.
let before = ring.written
ring.write(l, r, frames: n)
check(ring.written == before + n, "closing one of two faces leaves the other feed live")
ring.stopWatching()
ring.write(l, r, frames: n)
check(ring.written == before + n, "closing the last face stops capture")
var reopened = -1
check(ring.copyNew(since: &reopened, into: out, maxPairs: n) == 0, "reopening skips stale samples")
ring.startWatching()
for i in 0..<n { l[i] = Float(i) * 0.001; r[i] = -l[i] }
ring.write(l, r, frames: n)
got = ring.copyNew(since: &reopened, into: out, maxPairs: n)
let pair = (out[2 * (n - 1)], out[2 * (n - 1) + 1])
let polar = StereoFieldScopeMath.polar(pair.0, pair.1)
let xy = StereoFieldScopeMath.lissajous(pair.0, pair.1)
let bin = StereoFieldScopeMath.levelBin(pair.0, pair.1)
check(got == n && abs(polar.x) > 0.1 && abs(xy.x) > 0.1
      && bin != StereoFieldScopeMath.levelBin(0.5, 0.5), "fresh stereo audio drives all three projections after reopening")
ring.stopWatching()

// MARK: Direction and level
check(near(StereoFieldMath.angle(l: 0.5, r: 0.5), 0), "mono points straight up")
check(near(StereoFieldMath.angle(l: 0.5, r: 0), -pi / 4), "hard left lies on the left speaker ray")
check(near(StereoFieldMath.angle(l: 0, r: 0.5), pi / 4), "hard right lies on the right speaker ray")
check(near(abs(StereoFieldMath.angle(l: 0.5, r: -0.5)), pi / 2), "fully out of phase lies on the floor")
check(near(StereoFieldMath.angle(l: -0.5, r: -0.5), 0), "a negative mono sample folds up to the middle")
check(near(StereoFieldMath.angle(l: -0.5, r: 0), -pi / 4), "a negative left sample stays on the left")
check(near(StereoFieldMath.radius(peak: 1), 1) && near(StereoFieldMath.radius(peak: 4), 1), "0 dBFS and over reach the rim")
check(near(StereoFieldMath.radius(peak: 0.5), (-6.0206 + 48) / 48, 1e-3), "−6 dB sits 6/48 in from the rim")
check(StereoFieldMath.radius(peak: 1e-6) == 0, "below −90 dB draws nothing")

// MARK: Rays
let rays = UnsafeMutablePointer<StereoFieldRay>.allocate(capacity: StereoFieldMath.maxRays)
let many = 4096
let p = UnsafeMutablePointer<Float>.allocate(capacity: 2 * many)
for k in 0..<many { p[2 * k] = 0.01; p[2 * k + 1] = 0.01 }
p[2 * 1000] = 0.9; p[2 * 1000 + 1] = -0.9      // one loud out-of-phase click among quiet mono
var made = StereoFieldMath.rays(p, count: many, into: rays)
check(made == StereoFieldMath.maxRays, "4,096 pairs draw at most \(StereoFieldMath.maxRays) rays (got \(made))")
let outsideRays = (0..<made).filter { rays[$0].outside }
check(outsideRays.count == 1, "the click survives the thinning, as the one ray outside the speakers")
if let k = outsideRays.first { check(rays[k].y < 0.01 && abs(rays[k].x) > 0.9, "the click lies on the floor, near the rim") }
check((0..<made).filter { !rays[$0].outside }.allSatisfy { abs(rays[$0].x) < 1e-4 && rays[$0].y > 0.1 }, "quiet mono rays point straight up")
p[0] = 0.5; p[1] = 0
made = StereoFieldMath.rays(p, count: 1, into: rays)
check(made == 1 && !rays[0].outside && near(rays[0].x, -rays[0].y), "hard left is inside the speakers, at 45° left")
p[0] = 0; p[1] = 0
check(StereoFieldMath.rays(p, count: 1, into: rays) == 0, "silence draws no ray")

// MARK: All three display projections and balance
// POLAR SAMPLE: linear, side across and mid up, folded into the upper half; one channel at full
// scale reaches the arc, anything louder stops on it.
let polarMono = StereoFieldScopeMath.polar(0.5, 0.5)
let polarLeft = StereoFieldScopeMath.polar(0.5, 0)
let polarRight = StereoFieldScopeMath.polar(0, 0.5)
let polarOpposed = StereoFieldScopeMath.polar(0.5, -0.5)
let half2: Float = 0.70710677
check(near(polarMono.x, 0) && near(polarMono.y, half2), "polar mono is vertical, (L + R)/√2 up")
check(near(polarLeft.x, -polarLeft.y) && polarLeft.x < 0 && near(polarRight.x, polarRight.y) && polarRight.x > 0, "polar panned samples lie on the 45 degree lines, left on the left")
check(near(abs(polarOpposed.x), half2) && near(polarOpposed.y, 0), "polar opposite polarity is horizontal")
let negMono = StereoFieldScopeMath.polar(-0.5, -0.5)
check(near(negMono.x, 0) && near(negMono.y, half2), "a negative mono sample folds up to the same place")
check(near(StereoFieldScopeMath.polar(1, 0).x * StereoFieldScopeMath.polar(1, 0).x + StereoFieldScopeMath.polar(1, 0).y * StereoFieldScopeMath.polar(1, 0).y, 1), "full scale on one channel reaches the arc")
let polarOver = StereoFieldScopeMath.polar(2, 1.5)
check(near((polarOver.x * polarOver.x + polarOver.y * polarOver.y).squareRoot(), 1), "over-range samples stop on the arc")
check(near(StereoFieldScopeMath.polar(0.25, 0.25).y, polarMono.y / 2), "polar distance is linear: half the level, half the way up")
// LISSAJOUS: side across, mid up; the diamond's edges are full scale on one channel.
let xyMono = StereoFieldScopeMath.lissajous(0.5, 0.5)
let xyOpposed = StereoFieldScopeMath.lissajous(0.5, -0.5)
let xyLeft = StereoFieldScopeMath.lissajous(1, 0)
let xyRight = StereoFieldScopeMath.lissajous(0, 1)
check(near(xyMono.x, 0) && near(xyMono.y, 0.5), "Lissajous mono is vertical")
check(near(xyOpposed.x, -0.5) && near(xyOpposed.y, 0), "Lissajous opposite polarity is horizontal")
check(near(xyLeft.x, -0.5) && near(xyLeft.y, 0.5) && near(xyRight.x, 0.5) && near(xyRight.y, 0.5), "Lissajous full-scale left / right sit on the diamond's upper edges")
let xyClip = StereoFieldScopeMath.lissajous(2, -0.4)
check(near(abs(xyClip.x) + abs(xyClip.y), 1), "over-range samples are projected to the diamond edge")
check(StereoFieldScopeMath.lissajous(0, 0) == .zero, "silence sits at the centre")

// POLAR LEVEL: a centred (mono) song at −12 dBFS RMS is a full-height spike, one degree wide
// with a half-height step each side, never a fan.
do {
    let frames = 800
    let mono = UnsafeMutablePointer<Float>.allocate(capacity: 2 * frames)
    for k in 0..<frames { let v = Float(0.355) * sinf(Float(k) * 0.07); mono[2 * k] = v; mono[2 * k + 1] = v }
    var shape = StereoFieldLevelShape()
    shape.take(mono, count: frames, seconds: 1.0 / 60)
    let mid = StereoFieldScopeMath.levelBins / 2
    check(shape.rms[mid] > 0.9, "POLAR LEVEL: a mono song at −12 dBFS RMS reaches \(shape.rms[mid]) of the radius (> 0.9)")
    check(near(shape.rms[mid - 1], shape.rms[mid] * StereoFieldLevelShape.spread) && near(shape.rms[mid + 1], shape.rms[mid] * StereoFieldLevelShape.spread), "POLAR LEVEL: the next degree each side shares half the reach")
    check(shape.rms[mid - 3] == 0 && shape.rms[mid + 3] == 0, "POLAR LEVEL: a centred sound is a spike, not a fan (±3 bins \(shape.rms[mid - 3]))")
    check(shape.rms[0] == 0 && shape.rms[StereoFieldScopeMath.levelBins - 1] == 0, "POLAR LEVEL: nothing out of phase for a mono song")
    check(zip(shape.peak, shape.rms).allSatisfy { $0 >= $1 }, "POLAR LEVEL: the outline is never inside the fill")
    // A direction holding a tenth of the samples reads 10 dB lower than one holding all of them.
    let tenth = StereoFieldLevelShape.radius(0.1), all = StereoFieldLevelShape.radius(1)
    check(near(StereoFieldLevelShape.radius(1), 1) && near(all - StereoFieldLevelShape.radius(powf(10, -0.5)), 10 / StereoFieldLevelShape.rangeDB) && tenth > 0, "POLAR LEVEL: the radius runs over its own \(Int(StereoFieldLevelShape.rangeDB)) dB")
    // Stereo: an unrelated left and right fill the field between the speakers.
    for k in 0..<frames { mono[2 * k] = 0.3 * sinf(Float(k) * 0.07); mono[2 * k + 1] = 0.3 * sinf(Float(k) * 0.113 + 1) }
    var wide = StereoFieldLevelShape()
    wide.take(mono, count: frames, seconds: 1.0 / 60)
    let lit = wide.rms.filter { $0 > 0.3 }.count
    check(lit > 30, "POLAR LEVEL: wide stereo lights \(lit) of \(StereoFieldScopeMath.levelBins) directions (> 30)")
    // Silence: the fill falls 60 dB a second, the outline holds it and falls 8 dB a second.
    var fading = shape
    for _ in 0..<30 { fading.take(mono, count: 0, seconds: 1.0 / 60) }
    check(fading.rms[mid] == 0 && fading.peak[mid] > 0.8, "POLAR LEVEL: after half a second of silence the fill is gone, the outline still stands (\(fading.peak[mid]))")
    for _ in 0..<210 { fading.take(mono, count: 0, seconds: 1.0 / 60) }
    check(fading.isEmpty, "POLAR LEVEL: four seconds of silence empty the shape")
    shape.clear()
    check(shape.isEmpty, "POLAR LEVEL: a tap clears the outline")
    mono.deallocate()
}
let centerBin = StereoFieldScopeMath.levelBin(0.5, 0.5)
let leftBin = StereoFieldScopeMath.levelBin(0.5, 0)
let rightBin = StereoFieldScopeMath.levelBin(0, 0.5)
check(near(StereoFieldScopeMath.levelAngle(centerBin), 0), "level mono bin centered")
check(near(StereoFieldScopeMath.levelAngle(leftBin), -pi / 4) && near(StereoFieldScopeMath.levelAngle(rightBin), pi / 4), "level bins align to speaker axes")
check(StereoFieldScopeMath.balance(leftEnergy: 1, rightEnergy: 1) == 0, "equal channel energy is balanced")
check(StereoFieldScopeMath.balance(leftEnergy: 1, rightEnergy: 0) == -1 && StereoFieldScopeMath.balance(leftEnergy: 0, rightEnergy: 1) == 1, "hard pan reaches balance extremes")
check(near(StereoFieldScopeMath.balance(leftEnergy: 3, rightEnergy: 1) ?? 0, -0.5), "balance measures energy tilt")
check(StereoFieldScopeMath.balance(leftEnergy: 0, rightEnergy: 0) == nil, "silence has no valid balance")

// MARK: The phosphor (POLAR SAMPLE and LISSAJOUS dots)
do {
    let frames = 800
    let q = UnsafeMutablePointer<Float>.allocate(capacity: 2 * frames)
    func lit(_ ph: StereoScopePhosphor) -> [(Int, Int)] {
        var out: [(Int, Int)] = []
        for y in 0..<ph.height { for x in 0..<ph.width where ph.rgba[4 * (y * ph.width + x) + 3] > 0 { out.append((x, y)) } }
        return out
    }
    for mode in [StereoScopeMode.sample, .lissajous] {
        let layout = StereoScopeLayout(size: CGSize(width: 420, height: 260), mode: mode)
        let s = Float(layout.phosphorScale(screen: 2))
        let ph = StereoScopePhosphor()
        ph.resize(width: Int((layout.dotArea.width * CGFloat(s)).rounded(.up)), height: Int((layout.dotArea.height * CGFloat(s)).rounded(.up)))
        for k in 0..<frames { let v = 0.5 * sinf(Float(k) * 0.05); q[2 * k] = v; q[2 * k + 1] = v }
        ph.take(q, count: frames, seconds: 1.0 / 60, layout: layout, scale: s)
        ph.paint(StereoScopeStyle.trace)
        let midX = Float(layout.centre.x - layout.dotArea.minX) * s
        let pts = lit(ph)
        check(!pts.isEmpty && pts.allSatisfy { abs(Float($0.0) + 0.5 - midX) <= 1.5 }, "\(mode.title): mono draws one vertical line through the middle (\(pts.count) pixels)")
        for k in 0..<frames { q[2 * k] = 0.5 * sinf(Float(k) * 0.05); q[2 * k + 1] = 0.5 * sinf(Float(k) * 0.0731 + 1) }
        ph.take(q, count: frames, seconds: 1.0 / 60, layout: layout, scale: s)
        ph.paint(StereoScopeStyle.trace)
        let xs = Set(lit(ph).map { $0.0 })
        check(xs.count > Int(Float(ph.width) * 0.3), "\(mode.title): unrelated left and right spread across the field (\(xs.count) of \(ph.width) columns)")
        for _ in 0..<60 { ph.take(q, count: 0, seconds: 1.0 / 60, layout: layout, scale: s) }
        ph.paint(StereoScopeStyle.trace)
        check(ph.isDark && lit(ph).isEmpty, "\(mode.title): a second of silence leaves the screen dark")
    }
    // Light adds up: a pile of dots is brighter than one.
    let ph = StereoScopePhosphor()
    ph.resize(width: 8, height: 8)
    ph.dot(3.5, 3.5, 0.2); ph.paint(StereoScopeStyle.trace)
    let one = ph.rgba[4 * (3 * 8 + 3) + 3]
    for _ in 0..<20 { ph.dot(3.5, 3.5, 0.2) }
    ph.paint(StereoScopeStyle.trace)
    check(ph.rgba[4 * (3 * 8 + 3) + 3] > one && one > 0, "overlapping dots add up to brighter light")
    ph.dot(-4, 100, 1)
    ph.clear(); ph.paint(StereoScopeStyle.trace)
    check(ph.isDark && ph.rgba[4 * (3 * 8 + 3) + 3] == 0, "dots off the screen are dropped and clearing darkens it")
    q.deallocate()
}

// MARK: Bars and correlation
func sine(_ count: Int, _ f: (Float) -> (Float, Float)) {
    for k in 0..<count {
        let x = sinf(2 * pi * 440 * Float(k) / 48_000)
        let v = f(x)
        p[2 * k] = v.0; p[2 * k + 1] = v.1
    }
}
var m = StereoFieldMeters()
sine(400, { ($0 * 0.5, $0 * 0.5) })
for _ in 0..<60 { m.take(p, count: 400, seconds: 1.0 / 120) }
check(near(m.level[0], -6.02, 0.05) && near(m.level[1], -6.02, 0.05), "a −6 dB mono sine reads −6 dB on L and R")
check(near(m.level[2], -6.02, 0.05) && m.level[3] < -100, "mono: MID = the channels, SIDE silent")
check(m.correlation > 0.98, "mono reads +1 (got \(m.correlation))")
sine(400, { ($0 * 0.5, -$0 * 0.5) })
for _ in 0..<120 { m.take(p, count: 400, seconds: 1.0 / 120) }
check(m.correlation < -0.98 && near(m.level[3], -6.02, 0.05), "opposed reads −1, all SIDE (got \(m.correlation))")
// Unrelated: two sines a fifth apart.
for k in 0..<400 {
    p[2 * k] = 0.5 * sinf(2 * pi * 440 * Float(k) / 48_000)
    p[2 * k + 1] = 0.5 * sinf(2 * pi * 660 * Float(k) / 48_000)
}
for _ in 0..<120 { m.take(p, count: 400, seconds: 1.0 / 120) }
check(abs(m.correlation) < 0.1, "unrelated sides read near 0 (got \(m.correlation))")
// A hard-panned signal must not retain the last correlation, which is undefined here.
sine(400, { ($0 * 0.5, 0) })
m.take(p, count: 400, seconds: 1.0 / 120)
check(!m.correlationValid && m.correlation == 0, "single-channel signal has no valid correlation")
sine(400, { (0, $0 * 0.5) })
m.take(p, count: 400, seconds: 1.0 / 120)
check(!m.correlationValid && m.correlation == 0, "right-only signal has no valid correlation")
// Ballistics: the level falls 26 dB/s, the mark holds 1.2 s.
var b = StereoFieldMeters()
p[0] = 1; p[1] = 1
b.take(p, count: 1, seconds: 0)
check(near(b.level[0], 0) && near(b.mark[0], 0), "a peak shows at once")
p[0] = 0; p[1] = 0
b.take(p, count: 1, seconds: 0.25)
b.take(p, count: 1, seconds: 0.25)
check(near(b.level[0], -13, 0.01) && near(b.mark[0], 0), "half a second later: bar 13 dB down, mark still held")
for _ in 0..<4 { b.take(p, count: 1, seconds: 0.25) }
check(near(b.level[0], -39, 0.01) && b.mark[0] < 0 && b.mark[0] > -13.01, "after the 1.2 s hold the mark falls too")
check(near(b.maximum[0], 0), "the loudest peak is kept for the readout")
b.resetMaximum()
check(b.maximum[0] < -100, "tapping clears the readouts")
for _ in 0..<20 { b.take(p, count: 1, seconds: 0.25) }
check(b.settled, "silence lets the display rest")
check(near(StereoFieldMeters.fraction(6), 1) && near(StereoFieldMeters.fraction(-60), 0), "the bars run −60 … +6 dB")

// MARK: Costs
ring.startWatching()
let blocks = 200_000
var t0 = Date()
for _ in 0..<blocks { ring.write(l, r, frames: n) }
let writeSeconds = Date().timeIntervalSince(t0)
let corePercent = writeSeconds / (Double(blocks * n) / 48_000) * 100
print(String(format: "stereofield: audio-thread copy %.4f %% of one core at 48 kHz", corePercent))
check(corePercent < 0.05, String(format: "the audio thread's copy must stay under 0.05 %% of a core (%.4f)", corePercent))
ring.stopWatching()
t0 = Date()
for _ in 0..<blocks { ring.write(l, r, frames: n) }
let idle = Date().timeIntervalSince(t0) / (Double(blocks * n) / 48_000) * 100
check(idle < 0.005, String(format: "unwatched, the copy costs nothing (%.5f %%)", idle))
// One 120 Hz frame at 48 kHz: 400 pairs into rays and bars.
sine(400, { ($0 * 0.7, $0 * 0.3) })
let frames = 20_000
var fm = StereoFieldMeters()
t0 = Date()
for _ in 0..<frames {
    _ = StereoFieldMath.rays(p, count: 400, into: rays)
    fm.take(p, count: 400, seconds: 1.0 / 120)
}
let us = Date().timeIntervalSince(t0) / Double(frames) * 1e6
print(String(format: "stereofield: %.1f µs of arithmetic per display frame (400 pairs)", us))
check(us < 60, String(format: "a display frame's arithmetic must stay under 60 µs (%.1f)", us))

// The vectorscope's frame: 400 pairs into POLAR LEVEL's shape, or into the phosphor at the
// screen's 2x and painted (a 420 x 260 point scope).
var cost = StereoFieldLevelShape()
t0 = Date()
for _ in 0..<frames { cost.take(p, count: 400, seconds: 1.0 / 120) }
let levelUs = Date().timeIntervalSince(t0) / Double(frames) * 1e6
for k in 0..<400 { p[2 * k] = 0.5 * sinf(Float(k) * 0.05); p[2 * k + 1] = 0.5 * sinf(Float(k) * 0.0731 + 1) }
var dotsUs = 0.0
for mode in [StereoScopeMode.sample, .lissajous] {
    let layout = StereoScopeLayout(size: CGSize(width: 420, height: 260), mode: mode)
    let s = Float(layout.phosphorScale(screen: 2))
    let ph = StereoScopePhosphor()
    ph.resize(width: Int((layout.dotArea.width * CGFloat(s)).rounded(.up)), height: Int((layout.dotArea.height * CGFloat(s)).rounded(.up)))
    let reps = 2_000
    t0 = Date()
    for _ in 0..<reps { ph.take(p, count: 400, seconds: 1.0 / 120, layout: layout, scale: s); ph.paint(StereoScopeStyle.trace) }
    dotsUs = max(dotsUs, Date().timeIntervalSince(t0) / Double(reps) * 1e6)
}
print(String(format: "stereofield: POLAR LEVEL %.1f µs, dots %.0f µs per display frame (400 pairs)", levelUs, dotsUs))
check(levelUs < 60, String(format: "POLAR LEVEL's frame must stay under 60 µs (%.1f)", levelUs))
check(dotsUs < 1500, String(format: "a dot frame (dim, light, paint at 2x) must stay under 1.5 ms (%.0f µs)", dotsUs))

if failed.isEmpty { print("stereofield: \(passed) checks passed") } else { failed.forEach { print("FAIL " + $0) }; exit(1) }
SWIFT

"$swiftc" -O "$work/ring.swift" "$app/Engine/StereoFieldTap.swift" "$work/main.swift" -o "$work/stereofield"
[ -x "$work/stereofield" ] || { echo "stereofield: FAILED to compile"; exit 1; }
"$work/stereofield" || exit 1

fail=0
rule() { if eval "$1"; then :; else echo "FAIL R STEREO FIELD: $2"; fail=1; fi; }
scope="$app/UI/StereoFieldScope.swift"
faces="$app/UI/StudioFXFaces.swift"
suite="$app/Stock/Kit/StudioFXSuite.swift"
core="$app/Engine/KitCore.swift"
rule '[ $(grep -c "stereoField: true" "$suite") -eq 1 ] && grep "stereoField: true" "$suite" | grep -q "slug: \"stereospread\"\|\"spread\"" ' "only STEREO SPREAD keeps a stereo field ring in the suite"
rule 'grep -q "d.stereoField = entry.stereoField" "$suite"' "the suite hands the flag to the definition"
rule 'grep -q "mailbox: mailbox, stereoField: d.stereoField)" "$app/Stock/Kit/KitPlugin.swift"' "the instance makes its processor with the flag"
rule 'grep -q "stereoField?.write(block.left, block.right, frames: block.frames)" "$core" && grep -q "processor.observeSlotOutput(block)" "$app/Engine/AudioGraph.swift"' "the field reads the actual slot output after host blend and bypass"
rule 'awk "/final class StereoFieldRing/,/^}/" "$app/Engine/KitDSP.swift" | grep -q "guard watchers.load"' "no face watching = no copy"
rule '! grep -qE "Canvas|TimelineView|@Published|ObservableObject|Timer" "$scope"' "the field draws on layers, with no SwiftUI redraw or timer"
rule '[ $(grep -c "CATransaction.setDisableActions(true)" "$scope") -ge 3 ]' "layer changes run with implicit animation off"
rule 'grep -q "ring.stopWatching()" "$scope" && grep -q "ring.startWatching()" "$scope" && grep -q "window != nil, !isHidden, sceneActive" "$scope"' "the copy runs only while the field is on screen"
rule 'grep -q "restRange" "$scope" && grep -q "DisplayClock.screenHz" "$scope"' "the field uses a capped active display rate and rests without sound"
rule 'grep -q "field ? 0..<0 : 0..<7" "$faces"' "STEREO SPREAD's face reads no per-frame meter row"
rule 'grep -q "StereoFieldScope(ring: stereoField)" "$faces"' "the face shows the field"
rule 'grep -q "d.stereoField = true" "$app/Stock/Kit/KitEffects.swift" && grep -q "StereoFieldScope(ring: ring)" "$app/UI/EffectFacesFinisher.swift"' "FINISHER's IMAGER page shows the same field"
rule 'grep -q "scenePhase != .background" "$scope"' "an inactive scene (Stage Manager, a screenshot) keeps the field running"
rule 'grep -q "\"Polar Level\", \"Polar Sample\", \"Lissajous\"" "$app/Engine/StereoFieldTap.swift" && grep -q "StereoScopeMode.allCases" "$scope"' "all three scope modes are exposed, one key each"
rule 'grep -q "shape.clear()" "$scope" && grep -q "#selector(clearPeaks)" "$scope"' "a tap clears POLAR LEVEL's outline"
rule 'grep -q "StereoFieldScopeMath.balance" "$scope" && grep -q "layout.balanceMark" "$scope"' "stereo balance comes from measured channel energy"
rule 'grep -q "kit.processor?.shareStereoField(kept)" "$app/Engine/AudioEngine.swift" && grep -q "stereoFields.keys where project.pluginSlot(id) == nil" "$app/Engine/AudioEngine.swift"' "a slot keeps one ring across its instance being remade (tools/scopefeed plays it)"
rule 'grep -q "pluginFace().id(ObjectIdentifier(stock))" "$app/UI/PluginWindowView.swift"' "an open face is made again for a remade instance, never left on the silent one"
[ $fail -eq 0 ] || exit 1
echo "stereofield: source rules passed"
