// Linux stand-ins for the vDSP calls the convolvers use (Apple's packed real FFT scaling:
// forward = 2 × DFT, inverse = unnormalised sum). Slow on purpose: a plain DFT as the reference.
import Foundation
typealias vDSP_Length = UInt
typealias vDSP_Stride = Int
struct DSPComplex { var real: Float; var imag: Float }
struct DSPSplitComplex { var realp: UnsafeMutablePointer<Float>; var imagp: UnsafeMutablePointer<Float> }
typealias FFTSetup = OpaquePointer
typealias FFTRadix = Int32
let kFFTRadix2: Int32 = 0
typealias FFTDirection = Int32
let FFT_FORWARD: Int32 = 1, FFT_INVERSE: Int32 = -1
func vDSP_create_fftsetup(_ l: vDSP_Length, _ r: FFTRadix) -> FFTSetup? { OpaquePointer(bitPattern: 1) }
func vDSP_destroy_fftsetup(_ s: FFTSetup) {}
func vDSP_ctoz(_ c: UnsafePointer<DSPComplex>, _ s: vDSP_Stride, _ z: UnsafePointer<DSPSplitComplex>, _ zs: vDSP_Stride, _ n: vDSP_Length) {
    let z = z.pointee; for i in 0..<Int(n) { z.realp[i] = c[i * s / 2].real; z.imagp[i] = c[i * s / 2].imag } }
func vDSP_ztoc(_ z: UnsafePointer<DSPSplitComplex>, _ zs: vDSP_Stride, _ c: UnsafeMutablePointer<DSPComplex>, _ s: vDSP_Stride, _ n: vDSP_Length) {
    let z = z.pointee; for i in 0..<Int(n) { c[i * s / 2] = DSPComplex(real: z.realp[i], imag: z.imagp[i]) } }
// Apple's packed real FFT: forward = 2 × DFT, inverse = unnormalised sum (round trip 2N).
func vDSP_fft_zrip(_ s: FFTSetup, _ z: UnsafePointer<DSPSplitComplex>, _ st: vDSP_Stride, _ log2n: vDSP_Length, _ dir: FFTDirection) {
    let N = 1 << Int(log2n), h = N / 2, z = z.pointee
    if dir == FFT_FORWARD {
        var x = [Double](repeating: 0, count: N)
        for i in 0..<h { x[2*i] = Double(z.realp[i]); x[2*i+1] = Double(z.imagp[i]) }
        var re = [Double](repeating: 0, count: h + 1), im = re
        for k in 0...h { var a = 0.0, b = 0.0
            for n in 0..<N { let w = -2 * Double.pi * Double(k * n % N) / Double(N); a += x[n] * cos(w); b += x[n] * sin(w) }
            re[k] = a; im[k] = b }
        z.realp[0] = Float(2 * re[0]); z.imagp[0] = Float(2 * re[h])
        for k in 1..<h { z.realp[k] = Float(2 * re[k]); z.imagp[k] = Float(2 * im[k]) }
    } else {
        var x = [Double](repeating: 0, count: N)
        for n in 0..<N {
            var v = Double(z.realp[0]) + Double(z.imagp[0]) * (n % 2 == 0 ? 1 : -1)
            for k in 1..<h { let w = 2 * Double.pi * Double(k * n % N) / Double(N)
                v += 2 * (Double(z.realp[k]) * cos(w) - Double(z.imagp[k]) * sin(w)) }
            x[n] = v
        }
        for i in 0..<h { z.realp[i] = Float(x[2*i]); z.imagp[i] = Float(x[2*i+1]) }
    }
}
func vDSP_zvmul(_ a: UnsafePointer<DSPSplitComplex>, _ sa: vDSP_Stride, _ b: UnsafePointer<DSPSplitComplex>, _ sb: vDSP_Stride, _ c: UnsafePointer<DSPSplitComplex>, _ sc: vDSP_Stride, _ n: vDSP_Length, _ conj: Int32) {
    let a = a.pointee, b = b.pointee, c = c.pointee
    for i in 0..<Int(n) { let r = a.realp[i] * b.realp[i] - a.imagp[i] * b.imagp[i], m = a.realp[i] * b.imagp[i] + a.imagp[i] * b.realp[i]; c.realp[i] = r; c.imagp[i] = m } }
func vDSP_vadd(_ a: UnsafePointer<Float>, _ sa: vDSP_Stride, _ b: UnsafePointer<Float>, _ sb: vDSP_Stride, _ c: UnsafeMutablePointer<Float>, _ sc: vDSP_Stride, _ n: vDSP_Length) { for i in 0..<Int(n) { c[i] = a[i] + b[i] } }
func vDSP_vsmul(_ a: UnsafePointer<Float>, _ sa: vDSP_Stride, _ s: UnsafePointer<Float>, _ c: UnsafeMutablePointer<Float>, _ sc: vDSP_Stride, _ n: vDSP_Length) { for i in 0..<Int(n) { c[i] = a[i] * s.pointee } }
func vDSP_conv(_ a: UnsafePointer<Float>, _ sa: vDSP_Stride, _ f: UnsafePointer<Float>, _ sf: vDSP_Stride, _ c: UnsafeMutablePointer<Float>, _ sc: vDSP_Stride, _ n: vDSP_Length, _ p: vDSP_Length) {
    for i in 0..<Int(n) { var s: Float = 0; for k in 0..<Int(p) { s += a[i + k] * f[k] }; c[i] = s } }
func vDSP_zvma(_ a: UnsafePointer<DSPSplitComplex>, _ sa: vDSP_Stride, _ b: UnsafePointer<DSPSplitComplex>, _ sb: vDSP_Stride,
               _ c: UnsafePointer<DSPSplitComplex>, _ sc: vDSP_Stride, _ d: UnsafePointer<DSPSplitComplex>, _ sd: vDSP_Stride, _ n: vDSP_Length) {
    let x = a.pointee, y = b.pointee, z = c.pointee, w = d.pointee
    for k in 0..<Int(n) {
        let ar = x.realp[k], ai = x.imagp[k], br = y.realp[k], bi = y.imagp[k]
        let r = ar * br - ai * bi + z.realp[k], i = ar * bi + ai * br + z.imagp[k]
        w.realp[k] = r; w.imagp[k] = i
    }
}
