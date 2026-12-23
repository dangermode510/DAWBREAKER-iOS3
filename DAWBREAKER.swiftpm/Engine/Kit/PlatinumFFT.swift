import Foundation

/// The spectral element's transform: a fixed-size complex radix-2 FFT with every table in
/// owned memory (no array checks in the loops). Twiddles are stored stage by stage, so each
/// butterfly row reads them in order and the compiler can vectorise it. Made once off the
/// audio thread; `transform` allocates nothing.
final class PlatinumFFT {
    let n: Int
    private let swaps: UnsafeMutablePointer<Int32>   // bit-reversal pairs (i, j), i < j
    private let swapCount: Int
    private let wr: UnsafeMutablePointer<Float>       // stage twiddles from len 8 up: cos
    private let wi: UnsafeMutablePointer<Float>       // … and -sin

    init(size: Int) {
        var s = 8
        while s < size { s <<= 1 }
        n = s
        var bits = 0
        while (1 << bits) < s { bits += 1 }
        var pairs: [Int32] = []
        for i in 0..<s {
            var x = i, y = 0
            for _ in 0..<bits { y = (y << 1) | (x & 1); x >>= 1 }
            if y > i { pairs += [Int32(i), Int32(y)] }
        }
        swapCount = pairs.count / 2
        swaps = .allocate(capacity: max(pairs.count, 1))
        for (k, p) in pairs.enumerated() { swaps[k] = p }
        wr = .allocate(capacity: s); wi = .allocate(capacity: s)
        var at = 0, len = 8
        while len <= s {
            for j in 0..<(len / 2) {
                let a = -2 * Double.pi * Double(j) / Double(len)
                wr[at + j] = Float(cos(a)); wi[at + j] = Float(sin(a))
            }
            at += len / 2
            len <<= 1
        }
    }

    deinit { swaps.deallocate(); wr.deallocate(); wi.deallocate() }

    /// In place. `inverse` runs the conjugate transform and divides by n.
    func transform(_ re: UnsafeMutablePointer<Float>, _ im: UnsafeMutablePointer<Float>, inverse: Bool) {
        if inverse { for i in 0..<n { im[i] = -im[i] } }
        for k in 0..<swapCount {
            let i = Int(swaps[2 * k]), j = Int(swaps[2 * k + 1])
            let tr = re[i]; re[i] = re[j]; re[j] = tr
            let ti = im[i]; im[i] = im[j]; im[j] = ti
        }
        // Stages of length 2 and 4 together (twiddles 1 and -i).
        var s = 0
        while s < n {
            let r0 = re[s], i0 = im[s], r1 = re[s + 1], i1 = im[s + 1]
            let r2 = re[s + 2], i2 = im[s + 2], r3 = re[s + 3], i3 = im[s + 3]
            let ar = r0 + r1, ai = i0 + i1, br = r0 - r1, bi = i0 - i1
            let cr = r2 + r3, ci = i2 + i3, dr = r2 - r3, di = i2 - i3
            re[s] = ar + cr; im[s] = ai + ci
            re[s + 2] = ar - cr; im[s + 2] = ai - ci
            // (dr + i di) × -i = di - i dr
            re[s + 1] = br + di; im[s + 1] = bi - dr
            re[s + 3] = br - di; im[s + 3] = bi + dr
            s += 4
        }
        var len = 8, tw = 0
        while len <= n {
            let half = len / 2
            let cr = wr + tw, ci = wi + tw
            var start = 0
            while start < n {
                let ar = re + start, ai = im + start, br = re + start + half, bi = im + start + half
                for j in 0..<half {
                    let xr = br[j] * cr[j] - bi[j] * ci[j]
                    let xi = br[j] * ci[j] + bi[j] * cr[j]
                    br[j] = ar[j] - xr; bi[j] = ai[j] - xi
                    ar[j] += xr; ai[j] += xi
                }
                start += len
            }
            tw += half
            len <<= 1
        }
        if inverse {
            let g = 1 / Float(n)
            for i in 0..<n { re[i] *= g; im[i] = -im[i] * g }
        }
    }
}
