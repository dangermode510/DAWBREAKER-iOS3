import Foundation

// Reference: the per-sample region loop the vector runs replaced.
func referenceMix(_ region: RegionPlay, buffer: ClipBuffer, from: Int64, to: Int64, blockStart: Int64,
                  l: UnsafeMutablePointer<Float>, r: UnsafeMutablePointer<Float>) {
    let g = region.gain
    var f = from
    while f < to {
        var source = region.offsetFrames + (f - region.startFrames)
        // Before the clip's first sample nothing plays. (The old loop's `%` let a looped region
        // with a negative offset play single stray samples there: a click. Fixed with the runs.)
        guard source >= 0 else { f += 1; continue }
        if region.looped && region.contentFrames > 0 { source %= region.contentFrames }
        guard source >= 0, source < Int64(buffer.frames) else { f += 1; continue }
        let i = Int(f - blockStart), si = Int(source)
        let gf = (region.fadeInFrames | region.fadeOutFrames) == 0 ? g : g * region.fadeGain(at: f)
        l[i] += buffer.left[si] * gf
        r[i] += buffer.right[si] * gf
        f += 1
    }
}

var failures = 0
func check(_ ok: Bool, _ msg: String) { if !ok { failures += 1; print("FAIL:", msg) } else { print("ok  ", msg) } }

let frames = 1000
let lp = UnsafeMutablePointer<Float>.allocate(capacity: frames), rp = UnsafeMutablePointer<Float>.allocate(capacity: frames)
for i in 0..<frames { lp[i] = Float(i + 1) * 0.001; rp[i] = -Float(i + 1) * 0.0007 }
let buffer = ClipBuffer(frames: frames, left: lp, right: rp, peaks: [])
let block = 256
func buf() -> UnsafeMutablePointer<Float> { let p = UnsafeMutablePointer<Float>.allocate(capacity: block); p.initialize(repeating: 0, count: block); return p }
let a = buf(), b = buf(), c = buf(), d = buf()
let cases: [(Int64, Int64, Int64, Bool, Int64, Int64, Int64)] = [
    (0, 4000, 0, false, 1000, 0, 0), (100, 3000, 0, true, 300, 0, 0), (50, 3000, -120, false, 1000, 0, 0),
    (0, 5000, 700, true, 1000, 0, 0), (10, 900, 0, false, 1000, 90, 200), (0, 6000, 0, true, 1500, 0, 0),
    (200, 260, 5, false, 1000, 30, 30), (0, 3000, -2500, true, 1000, 0, 0), (0, 3000, 0, true, 1000, 400, 400),
]
var worst: Float = 0
for (k, cs) in cases.enumerated() {
    let region = RegionPlay(startFrames: cs.0, endFrames: cs.1, offsetFrames: cs.2, looped: cs.3, gain: 0.8, buffer: buffer,
                            contentFrames: cs.4, startBeats: 0, offsetBeats: 0, lengthBeats: 0, fadeInFrames: cs.5, fadeOutFrames: cs.6)
    var caseWorst: Float = 0
    var blockStart: Int64 = 0
    while blockStart < cs.1 + 300 {
        for p in [a, b, c, d] { p.update(repeating: 0, count: block) }
        let from = max(region.startFrames, blockStart), to = min(region.endFrames, blockStart + Int64(block))
        if to > from {
            referenceMix(region, buffer: buffer, from: from, to: to, blockStart: blockStart, l: a, r: b)
            ChannelNode.mixRegion(region, buffer: buffer, from: from, to: to, blockStart: blockStart, left: c, right: d)
        }
        for i in 0..<block { caseWorst = max(caseWorst, abs(a[i] - c[i]), abs(b[i] - d[i])) }
        blockStart += Int64(block) + Int64(k)
    }
    check(caseWorst < 1e-6, "region case \(k) matches the per-sample loop (max diff \(caseWorst))")
    worst = max(worst, caseWorst)
}

// VectorOps against plain maths.
let n = 300
let x = buf(), y = buf()
for i in 0..<block { x[i] = sinf(Float(i)); y[i] = 0.5 }
VectorOps.addScaled(UnsafePointer(x), gain: 2, into: y, count: block)
check(abs(y[10] - (0.5 + 2 * sinf(10))) < 1e-6, "addScaled")
check(abs(VectorOps.maxMagnitude(UnsafePointer(x), count: block) - (0..<block).map { abs(sinf(Float($0))) }.max()!) < 1e-7, "maxMagnitude")
_ = n

// Timing: a 4-minute looped region, 100 tracks' worth of 256-frame blocks.
let big = 48000 * 4
let bl = UnsafeMutablePointer<Float>.allocate(capacity: big), br = UnsafeMutablePointer<Float>.allocate(capacity: big)
for i in 0..<big { bl[i] = Float(i % 97) * 0.01; br[i] = bl[i] }
let bigClip = ClipBuffer(frames: big, left: bl, right: br, peaks: [])
let region = RegionPlay(startFrames: 0, endFrames: 48000 * 600, offsetFrames: 0, looped: true, gain: 0.7, buffer: bigClip,
                        contentFrames: Int64(big), startBeats: 0, offsetBeats: 0, lengthBeats: 0)
let blocks = 48000 * 10 / block       // 10 s
func time(_ body: () -> Void) -> Double { let t = DispatchTime.now().uptimeNanoseconds; body(); return Double(DispatchTime.now().uptimeNanoseconds - t) / 1e9 }
let tRef = time { for t in 0..<100 { for k in 0..<blocks { let s = Int64(k * block + t); referenceMix(region, buffer: bigClip, from: s, to: s + Int64(block), blockStart: s, l: a, r: b) } } }
let tNew = time { for t in 0..<100 { for k in 0..<blocks { let s = Int64(k * block + t); ChannelNode.mixRegion(region, buffer: bigClip, from: s, to: s + Int64(block), blockStart: s, left: c, right: d) } } }
print(String(format: "100 tracks x 10 s of region playback: per-sample %.3f s, vector runs %.3f s (%.1fx)", tRef, tNew, tRef / tNew))
print(String(format: "  = %.2f %% vs %.2f %% of one core for 100 tracks' region reads", tRef / 10 * 100, tNew / 10 * 100))
print(failures == 0 ? "ALL CHECKS PASSED" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
