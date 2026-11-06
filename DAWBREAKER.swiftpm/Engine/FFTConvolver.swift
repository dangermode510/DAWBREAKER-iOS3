// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import Accelerate

// MARK: - Uniformly partitioned FFT convolution (overlap-save) and a shared real FFT
//
// Used by IR ROOM (convolution reverb) and RESTORE (spectral noise reduction). Everything
// is allocated in `prepare`/`load`; `process` touches fixed buffers only.
//
// A PartitionedConvolver with partition B answers with a delay of B − 1 samples (the output of
// a hop comes out on the sample that completes it). ZeroLatencyConvolver hides that delay:
// the impulse response is cut where each stage's delay ends, the first taps run directly
// (vDSP_conv over the block), the next stretch through a 64-sample partitioned convolver and
// the rest through a 512-sample one. The three outputs sum to the full convolution with no
// delay at all, so IR ROOM reports 0 latency.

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
    /// Samples per partition (FFT = twice this).
    let partition: Int
    private let fft: RealFFT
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

    init(partition: Int = 512) {
        self.partition = partition
        fft = RealFFT(size: partition * 2)
        let b = partition
        inputBlock = [Float](repeating: 0, count: 2 * b)
        inAccum = [Float](repeating: 0, count: b)
        outQueue = [Float](repeating: 0, count: 4 * b)
        accReal = [Float](repeating: 0, count: b); accImag = [Float](repeating: 0, count: b)
        tmpReal = [Float](repeating: 0, count: b); tmpImag = [Float](repeating: 0, count: b)
        ifftOut = [Float](repeating: 0, count: 2 * b)
    }

    /// Samples between an input and its first output (the hop runs on the sample that fills a
    /// partition and that same call already returns the hop's first output).
    var latency: Int { partition - 1 }

    /// Main thread. Splits the impulse response into partitions and stores their spectra.
    func load(impulse: [Float]) {
        let b = partition
        partitions = max(1, (impulse.count + b - 1) / b)
        irReal = []; irImag = []
        var chunk = [Float](repeating: 0, count: 2 * b)
        for k in 0..<partitions {
            for i in 0..<(2 * b) { chunk[i] = 0 }
            for i in 0..<b where k * b + i < impulse.count { chunk[i] = impulse[k * b + i] }
            var re = [Float](repeating: 0, count: b), im = [Float](repeating: 0, count: b)
            chunk.withUnsafeBufferPointer { c in re.withUnsafeMutableBufferPointer { r in im.withUnsafeMutableBufferPointer { i in
                fft.forward(c.baseAddress!, realp: r.baseAddress!, imagp: i.baseAddress!) } } }
            // vDSP's forward real FFT is twice the true spectrum and the input's spectrum carries
            // the same 2, so the product is 4×; `inverse` only takes out 2. Halving the stored IR
            // makes the convolver exact (unit gain), which the zero-latency head relies on.
            for i in 0..<b { re[i] *= 0.5; im[i] *= 0.5 }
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

    /// Audio thread. One sample in, one sample out (`latency` samples later).
    @inline(__always) func process(_ x: Float) -> Float {
        inAccum[inCount] = x
        inCount += 1
        if inCount == partition { inCount = 0; hop() }
        guard outCount > 0 else { return 0 }
        let y = outQueue[outRead]
        outRead += 1; if outRead >= outQueue.count { outRead = 0 }
        outCount -= 1
        return y
    }

    private func hop() {
        let b = partition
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

/// Convolution with no delay (non-uniform partitioning). Head: the first `headTaps` taps as a
/// direct FIR over each block (vDSP_conv). Middle: the taps from `headTaps` to 511 through a
/// 64-sample partitioned convolver, whose 63-sample delay is exactly where its taps start.
/// Tail: everything from 511 on through a 512-sample one (delay 511). Each stage is the plain
/// convolution of its slice, so the sum is the whole impulse response from sample 0.
/// Allocates in `load` only; `process` is audio-thread safe. `input` and `output` must not overlap.
final class ZeroLatencyConvolver {
    static let smallPartition = 64
    static let largePartition = 512
    /// Taps the direct FIR covers: up to where the small stage's delay ends.
    static let headTaps = smallPartition - 1
    private var headReversed: [Float] = [0]     // h[headTaps − 1] … h[0] (vDSP_conv correlates)
    private var history: [Float] = []           // headCount − 1 older inputs, then one block
    private var small: PartitionedConvolver?
    private var large: PartitionedConvolver?
    private var blockLimit = 0
    private(set) var length = 0

    /// Main thread. `maximumFrames` is the largest block `process` gets in one go (longer blocks
    /// are split, so it is a cost bound, not a limit).
    func load(impulse: [Float], maximumFrames: Int) {
        length = impulse.count
        blockLimit = max(16, maximumFrames)
        let head = ZeroLatencyConvolver.headTaps
        let headCount = max(1, min(head, impulse.count))
        headReversed = [Float](repeating: 0, count: headCount)
        for k in 0..<min(headCount, impulse.count) { headReversed[headCount - 1 - k] = impulse[k] }
        history = [Float](repeating: 0, count: headCount - 1 + blockLimit)

        let smallStage = PartitionedConvolver(partition: ZeroLatencyConvolver.smallPartition)
        let largeStage = PartitionedConvolver(partition: ZeroLatencyConvolver.largePartition)
        // Each stage's slice starts at its own delay, so its output lands on time.
        let smallStart = smallStage.latency, largeStart = largeStage.latency
        if impulse.count > smallStart {
            smallStage.load(impulse: Array(impulse[smallStart..<min(impulse.count, largeStart)]))
            small = smallStage
        } else { small = nil }
        if impulse.count > largeStart {
            largeStage.load(impulse: Array(impulse[largeStart...]))
            large = largeStage
        } else { large = nil }
    }

    /// Audio thread.
    func reset() {
        for i in history.indices { history[i] = 0 }
        small?.reset(); large?.reset()
    }

    /// Audio thread. `output[i]` = Σ h[k]·input[i − k], with no delay.
    func process(_ input: UnsafePointer<Float>, _ output: UnsafeMutablePointer<Float>, count: Int) {
        guard count > 0, blockLimit > 0 else { return }
        let taps = headReversed.count
        var done = 0
        while done < count {
            let n = min(blockLimit, count - done)
            let x = input + done, y = output + done
            history.withUnsafeMutableBufferPointer { hist in
                let base = hist.baseAddress!
                (base + (taps - 1)).update(from: x, count: n)
                headReversed.withUnsafeBufferPointer { f in
                    vDSP_conv(base, 1, f.baseAddress!, 1, y, 1, vDSP_Length(n), vDSP_Length(taps))
                }
                // Keep the newest taps − 1 inputs at the front for the next block.
                if taps > 1 { memmove(base, base + n, (taps - 1) * MemoryLayout<Float>.stride) }
            }
            if let s = small { for i in 0..<n { y[i] += s.process(x[i]) } }
            if let l = large { for i in 0..<n { y[i] += l.process(x[i]) } }
            done += n
        }
    }
}
