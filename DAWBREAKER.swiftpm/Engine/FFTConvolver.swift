// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import Accelerate

// MARK: - Uniformly partitioned FFT convolution (overlap-save) and a shared real FFT
//
// Used by IR ROOM (convolution reverb) and RESTORE (spectral noise reduction). Everything
// is allocated in `prepare`/`load`; `process` touches fixed buffers only. Partition = 512
// samples, FFT = 1024, so the convolver's latency is 512 samples, reported to the rack.

final class RealFFT {
    let n: Int
    let log2n: vDSP_Length
    private let setup: FFTSetup
    private var splitReal: [Float]
    private var splitImag: [Float]

    init(size: Int) {
        n = size
        log2n = vDSP_Length(log2(Double(size)).rounded())
        setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))!
        splitReal = [Float](repeating: 0, count: size / 2)
        splitImag = [Float](repeating: 0, count: size / 2)
    }
    deinit { vDSP_destroy_fftsetup(setup) }

    /// Real → packed split complex (realp[0] = DC, imagp[0] = Nyquist).
    func forward(_ input: UnsafePointer<Float>, realp: UnsafeMutablePointer<Float>, imagp: UnsafeMutablePointer<Float>) {
        var split = DSPSplitComplex(realp: realp, imagp: imagp)
        input.withMemoryRebound(to: DSPComplex.self, capacity: n / 2) { vDSP_ctoz($0, 2, &split, 1, vDSP_Length(n / 2)) }
        vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
    }

    /// Packed split complex → real (scaled so forward+inverse is identity).
    func inverse(realp: UnsafeMutablePointer<Float>, imagp: UnsafeMutablePointer<Float>, output: UnsafeMutablePointer<Float>) {
        var split = DSPSplitComplex(realp: realp, imagp: imagp)
        vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_INVERSE))
        output.withMemoryRebound(to: DSPComplex.self, capacity: n / 2) { vDSP_ztoc(&split, 1, $0, 2, vDSP_Length(n / 2)) }
        var scale = 1 / Float(n * 2)
        vDSP_vsmul(output, 1, &scale, output, 1, vDSP_Length(n))
    }
}

final class PartitionedConvolver {
    static let partition = 512
    private let fft = RealFFT(size: PartitionedConvolver.partition * 2)
    private var irReal: [[Float]] = []
    private var irImag: [[Float]] = []
    private var fdlReal: [[Float]] = []
    private var fdlImag: [[Float]] = []
    private var fdlIndex = 0
    private var inputBlock: [Float]      // last 2B input samples (overlap-save)
    private var inAccum: [Float]
    private var inCount = 0
    private var outQueue: [Float]
    private var outRead = 0, outCount = 0
    private var accReal: [Float], accImag: [Float], tmpReal: [Float], tmpImag: [Float]
    private var ifftOut: [Float]
    private(set) var partitions = 0

    init() {
        let b = PartitionedConvolver.partition
        inputBlock = [Float](repeating: 0, count: 2 * b)
        inAccum = [Float](repeating: 0, count: b)
        outQueue = [Float](repeating: 0, count: 4 * b)
        accReal = [Float](repeating: 0, count: b); accImag = [Float](repeating: 0, count: b)
        tmpReal = [Float](repeating: 0, count: b); tmpImag = [Float](repeating: 0, count: b)
        ifftOut = [Float](repeating: 0, count: 2 * b)
    }

    var latency: Int { PartitionedConvolver.partition }

    /// Main thread. Splits the impulse response into partitions and stores their spectra.
    func load(impulse: [Float]) {
        let b = PartitionedConvolver.partition
        partitions = max(1, (impulse.count + b - 1) / b)
        irReal = []; irImag = []
        var chunk = [Float](repeating: 0, count: 2 * b)
        for k in 0..<partitions {
            for i in 0..<(2 * b) { chunk[i] = 0 }
            for i in 0..<b where k * b + i < impulse.count { chunk[i] = impulse[k * b + i] }
            var re = [Float](repeating: 0, count: b), im = [Float](repeating: 0, count: b)
            chunk.withUnsafeBufferPointer { c in re.withUnsafeMutableBufferPointer { r in im.withUnsafeMutableBufferPointer { i in
                fft.forward(c.baseAddress!, realp: r.baseAddress!, imagp: i.baseAddress!) } } }
            irReal.append(re); irImag.append(im)
        }
        fdlReal = (0..<partitions).map { _ in [Float](repeating: 0, count: b) }
        fdlImag = (0..<partitions).map { _ in [Float](repeating: 0, count: b) }
        fdlIndex = 0
        reset()
    }

    func reset() {
        for i in inputBlock.indices { inputBlock[i] = 0 }
        for k in fdlReal.indices { for i in fdlReal[k].indices { fdlReal[k][i] = 0; fdlImag[k][i] = 0 } }
        inCount = 0; outRead = 0; outCount = 0
        for i in outQueue.indices { outQueue[i] = 0 }
    }

    /// Audio thread. One sample in, one sample out (latency = one partition).
    @inline(__always) func process(_ x: Float) -> Float {
        inAccum[inCount] = x
        inCount += 1
        if inCount == PartitionedConvolver.partition { inCount = 0; hop() }
        guard outCount > 0 else { return 0 }
        let y = outQueue[outRead]
        outRead += 1; if outRead >= outQueue.count { outRead = 0 }
        outCount -= 1
        return y
    }

    private func hop() {
        let b = PartitionedConvolver.partition
        guard partitions > 0 else { return }
        // Slide: [old B | new B]
        for i in 0..<b { inputBlock[i] = inputBlock[i + b]; inputBlock[i + b] = inAccum[i] }
        // Newest spectrum into the delay line slot.
        inputBlock.withUnsafeBufferPointer { c in
            fdlReal[fdlIndex].withUnsafeMutableBufferPointer { r in fdlImag[fdlIndex].withUnsafeMutableBufferPointer { i in
                fft.forward(c.baseAddress!, realp: r.baseAddress!, imagp: i.baseAddress!) } }
        }
        // acc = Σ_k IR[k] · FDL[index - k]
        for i in 0..<b { accReal[i] = 0; accImag[i] = 0 }
        for k in 0..<partitions {
            var j = fdlIndex - k
            if j < 0 { j += partitions }
            // Packed format: bin 0 holds DC (real) and Nyquist (imag) — multiply those as reals.
            let dc = irReal[k][0] * fdlReal[j][0], ny = irImag[k][0] * fdlImag[j][0]
            irReal[k].withUnsafeBufferPointer { ar in irImag[k].withUnsafeBufferPointer { ai in
                fdlReal[j].withUnsafeBufferPointer { br in fdlImag[j].withUnsafeBufferPointer { bi in
                    tmpReal.withUnsafeMutableBufferPointer { tr in tmpImag.withUnsafeMutableBufferPointer { ti in
                        var a = DSPSplitComplex(realp: UnsafeMutablePointer(mutating: ar.baseAddress!), imagp: UnsafeMutablePointer(mutating: ai.baseAddress!))
                        var bb = DSPSplitComplex(realp: UnsafeMutablePointer(mutating: br.baseAddress!), imagp: UnsafeMutablePointer(mutating: bi.baseAddress!))
                        var t = DSPSplitComplex(realp: tr.baseAddress!, imagp: ti.baseAddress!)
                        vDSP_zvmul(&a, 1, &bb, 1, &t, 1, vDSP_Length(b), 1)
                    } }
                } }
            } }
            tmpReal[0] = dc; tmpImag[0] = ny
            accReal.withUnsafeMutableBufferPointer { a in tmpReal.withUnsafeBufferPointer { t in vDSP_vadd(a.baseAddress!, 1, t.baseAddress!, 1, a.baseAddress!, 1, vDSP_Length(b)) } }
            accImag.withUnsafeMutableBufferPointer { a in tmpImag.withUnsafeBufferPointer { t in vDSP_vadd(a.baseAddress!, 1, t.baseAddress!, 1, a.baseAddress!, 1, vDSP_Length(b)) } }
        }
        accReal.withUnsafeMutableBufferPointer { r in accImag.withUnsafeMutableBufferPointer { i in ifftOut.withUnsafeMutableBufferPointer { o in
            fft.inverse(realp: r.baseAddress!, imagp: i.baseAddress!, output: o.baseAddress!) } } }
        // Overlap-save: the second half is the valid output.
        var w = (outRead + outCount) % outQueue.count
        for i in 0..<b { outQueue[w] = ifftOut[b + i]; w += 1; if w >= outQueue.count { w = 0 } }
        outCount = min(outQueue.count, outCount + b)
        fdlIndex += 1; if fdlIndex >= partitions { fdlIndex = 0 }
    }
}
