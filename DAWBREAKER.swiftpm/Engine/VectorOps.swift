// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
#if canImport(Accelerate)
import Accelerate
#endif

// MARK: - Vector maths for the mixer
//
// The handful of whole-block operations every channel does every block (mix into a bus, a send,
// a gain, a peak, a sum of squares). On the iPad they are Accelerate's vDSP routines, which use
// the CPU's vector unit; elsewhere (the Linux checks in tools/perf) they are plain loops with
// the same results. Audio-thread safe: no allocation, no locks.

enum VectorOps {
    /// `dst[i] += src[i]`
    @inline(__always) static func add(_ src: UnsafePointer<Float>, into dst: UnsafeMutablePointer<Float>, count n: Int) {
        guard n > 0 else { return }
        #if canImport(Accelerate)
        vDSP_vadd(src, 1, UnsafePointer(dst), 1, dst, 1, vDSP_Length(n))
        #else
        for i in 0..<n { dst[i] += src[i] }
        #endif
    }

    /// `dst[i] += src[i] * gain`
    @inline(__always) static func addScaled(_ src: UnsafePointer<Float>, gain: Float, into dst: UnsafeMutablePointer<Float>, count n: Int) {
        guard n > 0 else { return }
        #if canImport(Accelerate)
        var g = gain
        vDSP_vsma(src, 1, &g, UnsafePointer(dst), 1, dst, 1, vDSP_Length(n))
        #else
        for i in 0..<n { dst[i] += src[i] * gain }
        #endif
    }

    /// `buffer[i] *= gain`
    @inline(__always) static func scale(_ buffer: UnsafeMutablePointer<Float>, by gain: Float, count n: Int) {
        guard n > 0 else { return }
        #if canImport(Accelerate)
        var g = gain
        vDSP_vsmul(UnsafePointer(buffer), 1, &g, buffer, 1, vDSP_Length(n))
        #else
        for i in 0..<n { buffer[i] *= gain }
        #endif
    }

    /// The strip already measured this buffer before its settled fader. At exact
    /// unity both the samples and peak are unchanged; skip the multiplication and
    /// second scan. Other gains still measure the actual scaled samples.
    @inline(__always) static func scaleAndPeak(_ buffer: UnsafeMutablePointer<Float>, by gain: Float, inputPeak: Float, count n: Int) -> Float {
        guard n > 0 else { return 0 }
        if gain == 1 { return inputPeak }
        scale(buffer, by: gain, count: n)
        return maxMagnitude(buffer, count: n)
    }

    /// The largest `|x[i]|` (0 for an empty block).
    @inline(__always) static func maxMagnitude(_ x: UnsafePointer<Float>, count n: Int) -> Float {
        guard n > 0 else { return 0 }
        #if canImport(Accelerate)
        var m: Float = 0
        vDSP_maxmgv(x, 1, &m, vDSP_Length(n))
        return m
        #else
        var m: Float = 0
        for i in 0..<n { let a = abs(x[i]); if a > m { m = a } }
        return m
        #endif
    }

    /// True when every sample of both channels is below `floor` in size (a sleeping module's
    /// "is anything coming?" check, run on every block, so it must cost next to nothing). The
    /// fallback sums squares eight lanes at a time: a sum under floor² means no sample reaches
    /// floor (it can only call a block loud that is just under, never miss a loud one).
    @inline(__always) static func isSilent(_ l: UnsafePointer<Float>, _ r: UnsafePointer<Float>, count n: Int, floor: Float) -> Bool {
        guard n > 0 else { return true }
        #if canImport(Accelerate)
        return maxMagnitude(l, count: n) < floor && maxMagnitude(r, count: n) < floor
        #else
        var acc = SIMD8<Float>(repeating: 0)
        var i = 0
        let rl = UnsafeRawPointer(l), rr = UnsafeRawPointer(r)
        while i + 8 <= n {
            let a = rl.loadUnaligned(fromByteOffset: i * 4, as: SIMD8<Float>.self)
            let b = rr.loadUnaligned(fromByteOffset: i * 4, as: SIMD8<Float>.self)
            acc += a * a + b * b
            i += 8
        }
        var s = acc.sum()
        while i < n { s += l[i] * l[i] + r[i] * r[i]; i += 1 }
        return s < floor * floor
        #endif
    }

    /// `Σ a[i]·b[i]` (FORMANT's prediction filters and their analysis).
    @inline(__always) static func dot(_ a: UnsafePointer<Float>, _ b: UnsafePointer<Float>, count n: Int) -> Float {
        guard n > 0 else { return 0 }
        #if canImport(Accelerate)
        var s: Float = 0
        vDSP_dotpr(a, 1, b, 1, &s, vDSP_Length(n))
        return s
        #else
        var acc = SIMD8<Float>(repeating: 0)
        var i = 0
        let ra = UnsafeRawPointer(a), rb = UnsafeRawPointer(b)
        while i + 8 <= n {
            acc += ra.loadUnaligned(fromByteOffset: i * 4, as: SIMD8<Float>.self) * rb.loadUnaligned(fromByteOffset: i * 4, as: SIMD8<Float>.self)
            i += 8
        }
        var s = acc.sum()
        while i < n { s += a[i] * b[i]; i += 1 }
        return s
        #endif
    }

    /// `Σ x[i]²`
    @inline(__always) static func sumOfSquares(_ x: UnsafePointer<Float>, count n: Int) -> Float {
        guard n > 0 else { return 0 }
        #if canImport(Accelerate)
        var s: Float = 0
        vDSP_svesq(x, 1, &s, vDSP_Length(n))
        return s
        #else
        var s: Float = 0
        for i in 0..<n { s += x[i] * x[i] }
        return s
        #endif
    }

    /// `buffer[i] = 0`
    @inline(__always) static func clear(_ buffer: UnsafeMutablePointer<Float>, count n: Int) {
        guard n > 0 else { return }
        buffer.update(repeating: 0, count: n)
    }
    /// `dst[i] += src[i] * (start + step * i)`: a gain gliding across the block (the immersive
    /// panner moves between two blocks' gains without a zipper).
    @inline(__always) static func addRamped(_ src: UnsafePointer<Float>, start: Float, step: Float,
                                            into dst: UnsafeMutablePointer<Float>, count n: Int) {
        guard n > 0 else { return }
        if step == 0 { addScaled(src, gain: start, into: dst, count: n); return }
        #if canImport(Accelerate)
        var s = start, st = step
        vDSP_vrampmuladd(src, 1, &s, &st, dst, 1, vDSP_Length(n))
        #else
        var g = start
        for i in 0..<n { dst[i] += src[i] * g; g += step }
        #endif
    }

    /// `dst[i] *= gains[i]`
    @inline(__always) static func multiply(_ dst: UnsafeMutablePointer<Float>, by gains: UnsafePointer<Float>, count n: Int) {
        guard n > 0 else { return }
        #if canImport(Accelerate)
        vDSP_vmul(UnsafePointer(dst), 1, gains, 1, dst, 1, vDSP_Length(n))
        #else
        for i in 0..<n { dst[i] *= gains[i] }
        #endif
    }
}
