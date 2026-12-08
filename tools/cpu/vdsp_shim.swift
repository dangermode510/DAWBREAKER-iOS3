import Foundation
// The few Accelerate calls IR ROOM and RESTORE make (Engine/FFTConvolver.swift), in plain Swift
// for the Linux CPU check. Same layouts and scaling as vDSP (zrip: forward ×2, packed DC and
// Nyquist in realp[0] / imagp[0]; inverse unscaled). A radix-2 FFT, so slower than Accelerate:
// the figures for these two modules are an upper bound.
typealias vDSP_Length = UInt
typealias vDSP_Stride = Int
typealias FFTRadix = Int32
typealias FFTDirection = Int32
let kFFTRadix2: Int32 = 0
let FFT_FORWARD: Int32 = 1
let FFT_INVERSE: Int32 = -1
struct DSPComplex { var real: Float; var imag: Float }
struct DSPSplitComplex { var realp: UnsafeMutablePointer<Float>; var imagp: UnsafeMutablePointer<Float> }
final class ShimFFTSetup {
    let maxN: Int
    let re: UnsafeMutablePointer<Float>, im: UnsafeMutablePointer<Float>
    /// e^(−2πi j / maxN), j < maxN / 2 (any smaller power of two strides through it).
    let twR: UnsafeMutablePointer<Float>, twI: UnsafeMutablePointer<Float>
    init(_ n: Int) {
        maxN = n
        re = .allocate(capacity: n); im = .allocate(capacity: n)
        twR = .allocate(capacity: max(1, n / 2)); twI = .allocate(capacity: max(1, n / 2))
        for j in 0..<max(1, n / 2) { let a = -2 * Double.pi * Double(j) / Double(n); twR[j] = Float(cos(a)); twI[j] = Float(sin(a)) }
    }
    deinit { re.deallocate(); im.deallocate(); twR.deallocate(); twI.deallocate() }
    /// In-place complex FFT of `n` points (sign −1 forward, +1 inverse), unscaled.
    func fft(_ n: Int, _ sign: Float) {
        guard n > 1 else { return }
        var j = 0
        for i in 1..<n {
            var bit = n >> 1
            while j & bit != 0 { j ^= bit; bit >>= 1 }
            j |= bit
            if i < j { swap(&re[i], &re[j]); swap(&im[i], &im[j]) }
        }
        var len = 2
        while len <= n {
            let half = len / 2, step = maxN / len
            var i = 0
            while i < n {
                for k in 0..<half {
                    let cr = twR[k * step], ci = twI[k * step] * -sign
                    let a = i + k, b = a + half
                    let tr = re[b] * cr - im[b] * ci, ti = re[b] * ci + im[b] * cr
                    re[b] = re[a] - tr; im[b] = im[a] - ti
                    re[a] += tr; im[a] += ti
                }
                i += len
            }
            len <<= 1
        }
    }
}
typealias FFTSetup = ShimFFTSetup
func vDSP_create_fftsetup(_ log2n: vDSP_Length, _ radix: FFTRadix) -> FFTSetup? { ShimFFTSetup(1 << Int(log2n)) }
func vDSP_destroy_fftsetup(_ s: FFTSetup?) {}
func vDSP_ctoz(_ c: UnsafePointer<DSPComplex>, _ sc: vDSP_Stride, _ z: UnsafePointer<DSPSplitComplex>, _ sz: vDSP_Stride, _ n: vDSP_Length) {
    let s = z.pointee
    for k in 0..<Int(n) { s.realp[k] = c[k * sc / 2].real; s.imagp[k] = c[k * sc / 2].imag }
}
func vDSP_ztoc(_ z: UnsafePointer<DSPSplitComplex>, _ sz: vDSP_Stride, _ c: UnsafeMutablePointer<DSPComplex>, _ sc: vDSP_Stride, _ n: vDSP_Length) {
    let s = z.pointee
    for k in 0..<Int(n) { c[k * sc / 2] = DSPComplex(real: s.realp[k], imag: s.imagp[k]) }
}
func vDSP_fft_zrip(_ setup: FFTSetup, _ z: UnsafePointer<DSPSplitComplex>, _ stride: vDSP_Stride, _ log2n: vDSP_Length, _ dir: FFTDirection) {
    // A real FFT of n points as a complex FFT of n / 2 (even samples real, odd imaginary).
    let n = 1 << Int(log2n), h = n / 2
    let s = z.pointee, re = setup.re, im = setup.im
    let step = setup.maxN / n
    if dir == FFT_FORWARD {
        for k in 0..<h { re[k] = s.realp[k]; im[k] = s.imagp[k] }
        setup.fft(h, -1)
        let z0r = re[0], z0i = im[0]
        for k in 1..<h {
            let ar = re[k], ai = im[k], br = re[h - k], bi = -im[h - k]       // Z[k], conj Z[h − k]
            let er = ar + br, ei = ai + bi, dr = ar - br, di = ai - bi
            let wr = setup.twR[k * step], wi = setup.twI[k * step]
            // 2X[k] = (Z[k] + conj Z[h−k]) − i W^k (Z[k] − conj Z[h−k])
            let pr = wr * dr - wi * di, pi = wr * di + wi * dr
            s.realp[k] = er + pi
            s.imagp[k] = ei - pr
        }
        s.realp[0] = 2 * (z0r + z0i); s.imagp[0] = 2 * (z0r - z0i)
    } else {
        // Z[k] = E[k] + i O[k]; E = Y[k] + conj Y[h−k], O = (Y[k] − conj Y[h−k]) e^(+2πik/n).
        re[0] = s.realp[0] + s.imagp[0]; im[0] = s.realp[0] - s.imagp[0]
        for k in 1..<h {
            let ar = s.realp[k], ai = s.imagp[k], br = s.realp[h - k], bi = -s.imagp[h - k]
            let er = ar + br, ei = ai + bi, dr = ar - br, di = ai - bi
            let wr = setup.twR[k * step], wi = -setup.twI[k * step]
            let or = wr * dr - wi * di, oi = wr * di + wi * dr
            re[k] = er - oi; im[k] = ei + or
        }
        setup.fft(h, 1)
        for k in 0..<h { s.realp[k] = re[k]; s.imagp[k] = im[k] }
    }
}
func vDSP_zvmul(_ a: UnsafePointer<DSPSplitComplex>, _ sa: vDSP_Stride, _ b: UnsafePointer<DSPSplitComplex>, _ sb: vDSP_Stride,
                _ c: UnsafePointer<DSPSplitComplex>, _ sc: vDSP_Stride, _ n: vDSP_Length, _ conj: Int32) {
    let x = a.pointee, y = b.pointee, z = c.pointee
    let sg: Float = conj == -1 ? -1 : 1
    for k in 0..<Int(n) {
        let ar = x.realp[k], ai = x.imagp[k] * sg, br = y.realp[k], bi = y.imagp[k]
        z.realp[k] = ar * br - ai * bi
        z.imagp[k] = ar * bi + ai * br
    }
}
func vDSP_vadd(_ a: UnsafePointer<Float>, _ sa: vDSP_Stride, _ b: UnsafePointer<Float>, _ sb: vDSP_Stride,
               _ c: UnsafeMutablePointer<Float>, _ sc: vDSP_Stride, _ n: vDSP_Length) {
    for k in 0..<Int(n) { c[k * sc] = a[k * sa] + b[k * sb] }
}
func vDSP_vsmul(_ a: UnsafePointer<Float>, _ sa: vDSP_Stride, _ s: UnsafePointer<Float>, _ c: UnsafeMutablePointer<Float>, _ sc: vDSP_Stride, _ n: vDSP_Length) {
    let g = s.pointee
    for k in 0..<Int(n) { c[k * sc] = a[k * sa] * g }
}
func vDSP_conv(_ x: UnsafePointer<Float>, _ sx: vDSP_Stride, _ f: UnsafePointer<Float>, _ sf: vDSP_Stride,
               _ y: UnsafeMutablePointer<Float>, _ sy: vDSP_Stride, _ n: vDSP_Length, _ p: vDSP_Length) {
    for i in 0..<Int(n) {
        var acc: Float = 0
        for k in 0..<Int(p) { acc += x[(i + k) * sx] * f[k * sf] }
        y[i * sy] = acc
    }
}
func vDSP_zvma(_ a: UnsafePointer<DSPSplitComplex>, _ sa: vDSP_Stride, _ b: UnsafePointer<DSPSplitComplex>, _ sb: vDSP_Stride,
               _ c: UnsafePointer<DSPSplitComplex>, _ sc: vDSP_Stride, _ d: UnsafePointer<DSPSplitComplex>, _ sd: vDSP_Stride, _ n: vDSP_Length) {
    let x = a.pointee, y = b.pointee, z = c.pointee, w = d.pointee
    for k in 0..<Int(n) {
        let ar = x.realp[k], ai = x.imagp[k], br = y.realp[k], bi = y.imagp[k]
        let r = ar * br - ai * bi + z.realp[k], i = ar * bi + ai * br + z.imagp[k]
        w.realp[k] = r; w.imagp[k] = i
    }
}

// Audio to MIDI (Engine/AudioToMIDI.swift, tools/audiotomidi): the window and the multiply.
let vDSP_HANN_NORM: Int32 = 2
let vDSP_HANN_DENORM: Int32 = 0
/// Same as vDSP: w[n] = W · 0.5 · (1 − cos(2πn / N)), W = 0.8165 normalized, 1 denormalized.
func vDSP_hann_window(_ c: UnsafeMutablePointer<Float>, _ n: vDSP_Length, _ flag: Int32) {
    let w: Double = flag & vDSP_HANN_NORM != 0 ? 0.8165 : 1
    for i in 0..<Int(n) { c[i] = Float(w * 0.5 * (1 - cos(2 * Double.pi * Double(i) / Double(n)))) }
}
func vDSP_vmul(_ a: UnsafePointer<Float>, _ sa: vDSP_Stride, _ b: UnsafePointer<Float>, _ sb: vDSP_Stride,
               _ c: UnsafeMutablePointer<Float>, _ sc: vDSP_Stride, _ n: vDSP_Length) {
    for i in 0..<Int(n) { c[i * sc] = a[i * sa] * b[i * sb] }
}
