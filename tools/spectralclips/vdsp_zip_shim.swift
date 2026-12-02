import Foundation
// The Accelerate calls the clip spectrum analyzer makes (UI/ClipSpectralColors.swift ›
// ClipSpectralData.analyze), in plain Swift for the Linux check. vDSP_fft_zip is an in-place,
// unscaled complex FFT on split real / imaginary arrays (forward = e^(−2πi kn/N)); this is a
// radix-2 FFT with the same layout and scaling. The check proves it against a direct DFT before
// it runs the analyzer through it, so a pass here is the analyzer's maths, not the stand-in's.
typealias vDSP_Length = UInt
typealias vDSP_Stride = Int
typealias FFTRadix = Int32
typealias FFTDirection = Int32
let kFFTRadix2: Int32 = 0
let FFT_FORWARD: Int32 = 1
let FFT_INVERSE: Int32 = -1
struct DSPSplitComplex { var realp: UnsafeMutablePointer<Float>; var imagp: UnsafeMutablePointer<Float> }
final class ShimFFTSetup {
    let maxN: Int
    let twR: [Double], twI: [Double]          // e^(−2πi j / maxN), j < maxN / 2
    init(_ n: Int) {
        maxN = n
        twR = (0..<max(1, n / 2)).map { cos(-2 * Double.pi * Double($0) / Double(n)) }
        twI = (0..<max(1, n / 2)).map { sin(-2 * Double.pi * Double($0) / Double(n)) }
    }
}
typealias FFTSetup = ShimFFTSetup
func vDSP_create_fftsetup(_ log2n: vDSP_Length, _ radix: FFTRadix) -> FFTSetup? { ShimFFTSetup(1 << Int(log2n)) }
func vDSP_destroy_fftsetup(_ s: FFTSetup?) {}
func vDSP_fft_zip(_ setup: FFTSetup, _ z: UnsafePointer<DSPSplitComplex>, _ stride: vDSP_Stride,
                  _ log2n: vDSP_Length, _ dir: FFTDirection) {
    let n = 1 << Int(log2n), s = z.pointee
    precondition(stride == 1 && n <= setup.maxN, "stand-in covers stride 1 within the setup's size")
    let sign: Double = dir == FFT_FORWARD ? 1 : -1
    var re = (0..<n).map { Double(s.realp[$0]) }, im = (0..<n).map { Double(s.imagp[$0]) }
    var j = 0
    for i in 1..<n {
        var bit = n >> 1
        while j & bit != 0 { j ^= bit; bit >>= 1 }
        j |= bit
        if i < j { re.swapAt(i, j); im.swapAt(i, j) }
    }
    var len = 2
    while len <= n {
        let half = len / 2, step = setup.maxN / len
        for i in Swift.stride(from: 0, to: n, by: len) {
            for k in 0..<half {
                let cr = setup.twR[k * step], ci = setup.twI[k * step] * sign
                let a = i + k, b = a + half
                let tr = re[b] * cr - im[b] * ci, ti = re[b] * ci + im[b] * cr
                re[b] = re[a] - tr; im[b] = im[a] - ti
                re[a] += tr; im[a] += ti
            }
        }
        len <<= 1
    }
    for k in 0..<n { s.realp[k] = Float(re[k]); s.imagp[k] = Float(im[k]) }
}
