// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Waveform peak cache (mipmapped min / max / RMS)
//
// Tyrone (2026-11-06): "when i zoom in i need to be able to see the waveforms in extreme
// extreme detail". The old drawing took ONE abs-peak per 256 frames and picked a single value
// per column (no max over the column), so waveforms looked like mirrored clumps and quiet
// detail between peaks vanished.
//
// Now every ClipBuffer carries `WavePeaks`: per channel, the signed minimum, maximum and RMS of
// every 16-frame block (level 0), then every 64, 256, 1024 ... frames (each level 4× the one
// below), built once when the clip is decoded. A drawing column asks for the exact frame range
// it covers: whole blocks come from the coarsest level that fits, the edges from finer levels,
// and anything under 16 frames from the samples themselves. So every column shows the true
// loudest and quietest point under it at every zoom, down to single samples. Pure code (no
// SwiftUI): checked on Linux by tools/waveform/check.sh.
//
// Memory: 6 × Int16 per 16 frames (≈ 10 % of the float samples it describes).

/// The minimum, maximum and RMS of some frames of one channel (or both, mixed as a pair).
struct WaveSpan: Equatable {
    var lo: Float = .greatestFiniteMagnitude
    var hi: Float = -.greatestFiniteMagnitude
    var sumSquares: Double = 0
    var count: Double = 0

    var isEmpty: Bool { count == 0 }
    var rms: Float { count > 0 ? Float((sumSquares / count).squareRoot()) : 0 }

    @inline(__always) mutating func add(sample s: Float) {
        if s < lo { lo = s }
        if s > hi { hi = s }
        sumSquares += Double(s) * Double(s)
        count += 1
    }

    @inline(__always) mutating func add(lo l: Float, hi h: Float, rms r: Float, count n: Double) {
        if l < lo { lo = l }
        if h > hi { hi = h }
        sumSquares += Double(r) * Double(r) * n
        count += n
    }
}

final class WavePeaks {
    /// Frames per block at level 0, and how many blocks of one level make a block of the next.
    static let baseBlock = 16
    static let factor = 4
    /// Int16 ↔ sample value: ±4.0 full scale (clips can run over 0 dBFS), 1/8192 steps.
    static let unit: Float = 8192

    struct Level {
        let block: Int
        /// Per block, interleaved: minL, maxL, rmsL, minR, maxR, rmsR.
        let data: [Int16]
        var count: Int { data.count / 6 }
    }

    let frames: Int
    let levels: [Level]
    /// Left and right are not the same (the drawing may split into two lanes).
    let stereo: Bool

    @inline(__always) static func down(_ v: Float) -> Int16 { Int16(clamping: Int((v * unit).rounded(.down))) }
    @inline(__always) static func up(_ v: Float) -> Int16 { Int16(clamping: Int((v * unit).rounded(.up))) }
    @inline(__always) static func near(_ v: Float) -> Int16 { Int16(clamping: Int((v * unit).rounded())) }
    @inline(__always) static func value(_ q: Int16) -> Float { Float(q) / unit }

    init(left: UnsafePointer<Float>, right: UnsafePointer<Float>, frames n: Int) {
        let frames = max(0, n)
        self.frames = frames
        var same = true
        // Level 0 straight from the samples.
        let b0 = WavePeaks.baseBlock
        let blocks0 = (frames + b0 - 1) / b0
        var d0 = [Int16](repeating: 0, count: blocks0 * 6)
        d0.withUnsafeMutableBufferPointer { out in
            guard blocks0 > 0 else { return }
            for i in 0..<blocks0 {
                let a = i * b0, e = min(a + b0, frames)
                var lo0 = left[a], hi0 = left[a], lo1 = right[a], hi1 = right[a]
                var s0: Float = 0, s1: Float = 0
                for k in a..<e {
                    let l = left[k], r = right[k]
                    if l < lo0 { lo0 = l }
                    if l > hi0 { hi0 = l }
                    if r < lo1 { lo1 = r }
                    if r > hi1 { hi1 = r }
                    s0 += l * l
                    s1 += r * r
                    if same && l != r { same = false }
                }
                let c = Float(e - a)
                let o = i * 6
                out[o] = WavePeaks.down(lo0); out[o + 1] = WavePeaks.up(hi0); out[o + 2] = WavePeaks.near((s0 / c).squareRoot())
                out[o + 3] = WavePeaks.down(lo1); out[o + 4] = WavePeaks.up(hi1); out[o + 5] = WavePeaks.near((s1 / c).squareRoot())
            }
        }
        stereo = !same
        var built = [Level(block: b0, data: d0)]
        // Each next level from the one below until a block would cover the whole clip.
        while let last = built.last, last.count > 1 {
            let f = WavePeaks.factor
            let below = last.data, belowCount = last.count
            let count = (belowCount + f - 1) / f
            var d = [Int16](repeating: 0, count: count * 6)
            d.withUnsafeMutableBufferPointer { out in
                below.withUnsafeBufferPointer { src in
                    for i in 0..<count {
                        let a = i * f, e = min(a + f, belowCount)
                        for ch in 0..<2 {
                            let base = ch * 3
                            var lo = src[a * 6 + base], hi = src[a * 6 + base + 1]
                            var ms: Float = 0
                            for j in a..<e {
                                let o = j * 6 + base
                                if src[o] < lo { lo = src[o] }
                                if src[o + 1] > hi { hi = src[o + 1] }
                                let r = WavePeaks.value(src[o + 2]); ms += r * r
                            }
                            let o = i * 6 + base
                            out[o] = lo; out[o + 1] = hi; out[o + 2] = WavePeaks.near((ms / Float(e - a)).squareRoot())
                        }
                    }
                }
            }
            built.append(Level(block: last.block * f, data: d))
        }
        levels = built
        // One flat block of memory for the drawing's reads (no array copies or retains per column).
        let total = built.reduce(0) { $0 + $1.data.count }
        let mem = UnsafeMutablePointer<Int16>.allocate(capacity: max(1, total))
        flat = mem
        var offsets: [Int] = [], blocks: [Int] = [], at = 0
        for lv in built {
            let start = mem + at
            lv.data.withUnsafeBufferPointer { src in if let b = src.baseAddress { start.update(from: b, count: src.count) } }
            offsets.append(at); blocks.append(lv.block)
            at += lv.data.count
        }
        levelOffset = offsets
        levelBlock = blocks
    }

    deinit { flat.deallocate() }

    private let flat: UnsafeMutablePointer<Int16>
    private let levelOffset: [Int]
    private let levelBlock: [Int]

    /// The old overview: the loudest |sample| of either channel per `block` frames (a level's block).
    func absPeaks(block: Int) -> [Float] {
        guard let level = levels.first(where: { $0.block == block }) else { return [] }
        var out = [Float](repeating: 0, count: level.count)
        for i in 0..<level.count {
            let o = i * 6
            let m = max(abs(Int(level.data[o])), Int(level.data[o + 1]), abs(Int(level.data[o + 3])), Int(level.data[o + 4]))
            out[i] = Float(m) / WavePeaks.unit
        }
        return out
    }

    /// Exact min / max / RMS of frames a ..< b. channel 0 = left, 1 = right, -1 = both (a pair
    /// counts as two samples). `left` / `right` are the samples the cache was built from.
    func span(channel: Int, from a: Int, to b: Int, left: UnsafePointer<Float>, right: UnsafePointer<Float>) -> WaveSpan {
        var s = WaveSpan()
        let a = max(0, a), b = min(frames, b)
        guard b > a else { return s }
        levelBlock.withUnsafeBufferPointer { blocks in
            levelOffset.withUnsafeBufferPointer { offsets in
                var top = blocks.count - 1
                while top >= 0 && blocks[top] > b - a { top -= 1 }
                collect(&s, channel, a, b, top, blocks, offsets, left, right)
            }
        }
        return s
    }

    private func collect(_ s: inout WaveSpan, _ channel: Int, _ a: Int, _ b: Int, _ level: Int,
                         _ blocks: UnsafeBufferPointer<Int>, _ offsets: UnsafeBufferPointer<Int>,
                         _ left: UnsafePointer<Float>, _ right: UnsafePointer<Float>) {
        guard b > a else { return }
        if level < 0 {
            var lo = s.lo, hi = s.hi, sq: Float = 0
            if channel != 1 {
                for k in a..<b { let v = left[k]; lo = min(lo, v); hi = max(hi, v); sq += v * v }
            }
            if channel != 0 {
                for k in a..<b { let v = right[k]; lo = min(lo, v); hi = max(hi, v); sq += v * v }
            }
            s.lo = lo; s.hi = hi
            s.sumSquares += Double(sq)
            s.count += Double((b - a) * (channel == -1 ? 2 : 1))
            return
        }
        let blk = blocks[level]
        let i0 = (a + blk - 1) / blk, i1 = b / blk
        guard i1 > i0 else { collect(&s, channel, a, b, level - 1, blocks, offsets, left, right); return }
        collect(&s, channel, a, i0 * blk, level - 1, blocks, offsets, left, right)
        let d = flat + offsets[level]
        var lo = s.lo, hi = s.hi
        var sq: Float = 0
        let base0 = channel == 1 ? 3 : 0, base1 = channel == 0 ? 0 : 3
        for i in i0..<i1 {
            let o = i * 6
            var c = base0
            while c <= base1 {
                let l = WavePeaks.value(d[o + c]), h = WavePeaks.value(d[o + c + 1]), r = WavePeaks.value(d[o + c + 2])
                if l < lo { lo = l }
                if h > hi { hi = h }
                sq += r * r
                c += 3
            }
        }
        let lanes = Double(base1 == base0 ? 1 : 2)
        s.lo = lo; s.hi = hi
        s.sumSquares += Double(sq) * Double(blk)
        s.count += Double(i1 - i0) * Double(blk) * lanes
        collect(&s, channel, i1 * blk, b, level - 1, blocks, offsets, left, right)
    }

    /// Bytes the cache holds (for the memory check).
    var bytes: Int { levels.reduce(0) { $0 + $1.data.count * MemoryLayout<Int16>.size } }
}

// MARK: - Where a drawing meets the clip

/// A stretch of a drawing where the clip runs straight on (no loop wrap): x from x0 to x1
/// (points, in the drawing), the clip's frame at x0 and how many frames one point covers.
struct WaveSegment: Equatable {
    var x0: Double
    var x1: Double
    var frame0: Double
    var framesPerPoint: Double

    @inline(__always) func frame(atX x: Double) -> Double { frame0 + (x - x0) * framesPerPoint }
    @inline(__always) func x(atFrame f: Double) -> Double { x0 + (f - frame0) / framesPerPoint }
}

enum WaveLayout {
    /// How a drawing should render a segment at `framesPerPixel`.
    enum Mode: Equatable {
        /// One min / max / RMS column per device pixel.
        case envelope
        /// The samples themselves joined by a line (more than a pixel between samples)…
        case line
        /// …and, when they are this far apart, a dot on each sample.
        case dots
    }

    /// Points between two samples at which each one gets its own dot.
    static let dotSpacing = 4.0

    static func mode(framesPerPoint fpp: Double, scale: Double) -> Mode {
        if fpp / max(scale, 1) >= 1 { return .envelope }
        return 1 / max(fpp, 1e-9) >= dotSpacing ? .dots : .line
    }

    /// A region's clip, drawn into a view `width` points wide that starts `from` points into
    /// the region (whose whole width is `fullWidth` for `lengthBeats`). The clip starts
    /// `offsetBeats` into its audio and repeats every `contentFrames` when `looped`.
    static func region(width: Double, from: Double, fullWidth: Double, offsetBeats: Double, lengthBeats: Double,
                       looped: Bool, contentFrames: Int, framesPerBeat: Double) -> [WaveSegment] {
        guard width > 0, fullWidth > 0, lengthBeats > 0, contentFrames > 0, framesPerBeat > 0 else { return [] }
        let ppb = fullWidth / lengthBeats
        let fpp = framesPerBeat / ppb
        let content = Double(contentFrames)
        // Only where the region is.
        let xEnd = min(width, fullWidth - from)
        var x = max(0, -from)
        guard xEnd > x else { return [] }
        var out: [WaveSegment] = []
        // Source frame (unwrapped) at drawing x.
        func raw(_ x: Double) -> Double { (offsetBeats + (x + from) / ppb) * framesPerBeat }
        if !looped {
            // Frames 0 ..< content only.
            let xa = max(x, x + (0 - raw(x)) / fpp), xb = min(xEnd, x + (content - raw(x)) / fpp)
            if xb > xa { out.append(WaveSegment(x0: xa, x1: xb, frame0: raw(xa), framesPerPoint: fpp)) }
            return out
        }
        var guardCount = 0
        while x < xEnd && guardCount < 100_000 {
            guardCount += 1
            let f = raw(x)
            let pass = (f / content).rounded(.down)
            let f0 = f - pass * content
            let xNext = min(xEnd, x + (content - f0) / fpp)
            if xNext > x { out.append(WaveSegment(x0: x, x1: xNext, frame0: f0, framesPerPoint: fpp)) }
            if xNext <= x { break }
            x = xNext
        }
        return out
    }

    /// One drawing column's frames: [a, b), never empty, inside 0 ..< frames (nil outside).
    /// Columns of 64+ frames start and end on the cache's 16-frame grid (under a quarter of a
    /// column: invisible), so they read whole blocks and no loose samples; neighbours still
    /// meet exactly, so no frame (and no click) falls between two columns.
    @inline(__always) static func columnFrames(_ seg: WaveSegment, x: Double, width: Double, frames: Int) -> (Int, Int)? {
        let fa = seg.frame(atX: x), fb = seg.frame(atX: x + width)
        var a = Int(fa.rounded(.down)), b = Int(fb.rounded(.down))
        let grid = WavePeaks.baseBlock
        if fb - fa >= Double(grid * 4) {
            a -= ((a % grid) + grid) % grid
            if b < frames { b -= ((b % grid) + grid) % grid }
        }
        if b <= a { b = a + 1 }
        a = max(0, a); b = min(frames, b)
        return b > a ? (a, b) : nil
    }
}
