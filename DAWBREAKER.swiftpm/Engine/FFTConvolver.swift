// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import Accelerate
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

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
//
// Memory (2026-11-09): an impulse response's spectra (`PartitionKernel`, `ZeroLatencyKernel`)
// are read-only once built, so every convolver playing the same impulse shares one copy (IR
// ROOM builds each space once for the whole app). A convolver's own state, the delay line of
// input spectra, is reserved for the longest impulse it may play in memory the system only
// hands out when a page is first written (`LazyZeroFloats`), so a short impulse only ever
// uses the part it needs.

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

/// Floats in memory that reads as zeros and costs nothing until a page is first written
/// (anonymous memory, mapped on demand). For big buffers of which only part may ever be used.
enum LazyZeroFloats {
    static func allocate(_ count: Int) -> UnsafeMutablePointer<Float> {
        let bytes = max(1, count) * MemoryLayout<Float>.stride
        if let p = mmap(nil, bytes, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0),
           p != UnsafeMutableRawPointer(bitPattern: -1) {
            return p.bindMemory(to: Float.self, capacity: max(1, count))
        }
        let p = UnsafeMutablePointer<Float>.allocate(capacity: max(1, count))      // no mapping: plain zeros
        p.initialize(repeating: 0, count: max(1, count))
        return p
    }
    static func free(_ p: UnsafeMutablePointer<Float>, _ count: Int) {
        let bytes = max(1, count) * MemoryLayout<Float>.stride
        if munmap(UnsafeMutableRawPointer(p), bytes) != 0 { p.deallocate() }
    }
}

/// One impulse response cut into partitions of `partition` samples, as spectra. Read-only once
/// built: any number of convolvers (on any thread) can play it at once.
final class PartitionKernel {
    let partition: Int
    let partitions: Int
    let real: UnsafeMutablePointer<Float>
    let imag: UnsafeMutablePointer<Float>

    init(impulse: [Float], partition b: Int) {
        partition = b
        partitions = max(1, (impulse.count + b - 1) / b)
        let total = partitions * b
        real = .allocate(capacity: total); imag = .allocate(capacity: total)
        real.initialize(repeating: 0, count: total); imag.initialize(repeating: 0, count: total)
        let fft = RealFFT(size: 2 * b)
        var chunk = [Float](repeating: 0, count: 2 * b)
        for k in 0..<partitions {
            for i in 0..<(2 * b) { chunk[i] = 0 }
            for i in 0..<b where k * b + i < impulse.count { chunk[i] = impulse[k * b + i] }
            let re = real + k * b, im = imag + k * b
            chunk.withUnsafeBufferPointer { c in fft.forward(c.baseAddress!, realp: re, imagp: im) }
            // vDSP's forward real FFT is twice the true spectrum and the input's spectrum carries
            // the same 2, so the product is 4×; `inverse` only takes out 2. Halving the stored IR
            // makes the convolver exact (unit gain), which the zero-latency head relies on.
            for i in 0..<b { re[i] *= 0.5; im[i] *= 0.5 }
        }
    }
    deinit { real.deallocate(); imag.deallocate() }
}

final class PartitionedConvolver {
    /// Samples per partition (FFT = twice this).
    let partition: Int
    private let fft: RealFFT
    // Fixed memory (pointers, not arrays: no copy-on-write or exclusivity checks per sample).
    // The impulse's spectra come from a `PartitionKernel` (shared); the delay line of input
    // spectra is this convolver's own: `capacity` rows of `partition` bins, of which the
    // playing kernel uses `partitions`.
    private var irReal: UnsafeMutablePointer<Float>?, irImag: UnsafeMutablePointer<Float>?
    private var fdlReal: UnsafeMutablePointer<Float>, fdlImag: UnsafeMutablePointer<Float>
    private(set) var capacity = 0
    private var fdlIndex = 0
    private let inputBlock: UnsafeMutablePointer<Float>      // last 2B input samples (overlap-save)
    private let inAccum: UnsafeMutablePointer<Float>
    private var inCount = 0
    private let outQueue: UnsafeMutablePointer<Float>
    private let outCapacity: Int
    private var outRead = 0, outCount = 0
    private let accReal: UnsafeMutablePointer<Float>, accImag: UnsafeMutablePointer<Float>
    private let ifftOut: UnsafeMutablePointer<Float>
    private(set) var partitions = 0
    /// Kernels this convolver may play, kept alive here (main thread sets them).
    private var held: [PartitionKernel] = []

    init(partition: Int = 512) {
        self.partition = partition
        fft = RealFFT(size: partition * 2)
        let b = partition
        func zeros(_ n: Int) -> UnsafeMutablePointer<Float> { let p = UnsafeMutablePointer<Float>.allocate(capacity: n); p.initialize(repeating: 0, count: n); return p }
        inputBlock = zeros(2 * b)
        inAccum = zeros(b)
        outCapacity = 4 * b
        outQueue = zeros(4 * b)
        accReal = zeros(b); accImag = zeros(b)
        ifftOut = zeros(2 * b)
        fdlReal = LazyZeroFloats.allocate(1); fdlImag = LazyZeroFloats.allocate(1)
    }
    deinit {
        for p in [inputBlock, inAccum, outQueue, accReal, accImag, ifftOut] { p.deallocate() }
        LazyZeroFloats.free(fdlReal, max(1, capacity * partition)); LazyZeroFloats.free(fdlImag, max(1, capacity * partition))
    }

    /// Samples between an input and its first output (the hop runs on the sample that fills a
    /// partition and that same call already returns the hop's first output).
    var latency: Int { partition - 1 }

    /// Main thread. Room for kernels of up to `partitions` partitions, and keeps `kernels` alive
    /// so `use` can switch between them on the audio thread.
    func reserve(partitions count: Int, holding kernels: [PartitionKernel] = []) {
        held = kernels
        guard count > capacity else { return }
        LazyZeroFloats.free(fdlReal, max(1, capacity * partition)); LazyZeroFloats.free(fdlImag, max(1, capacity * partition))
        capacity = count
        fdlReal = LazyZeroFloats.allocate(count * partition)
        fdlImag = LazyZeroFloats.allocate(count * partition)
    }

    /// Main thread. Splits the impulse response into partitions and stores their spectra.
    func load(impulse: [Float]) {
        let k = PartitionKernel(impulse: impulse, partition: partition)
        reserve(partitions: k.partitions, holding: [k])
        use(k)
    }

    /// Audio thread (allocation-free): plays `kernel` from silence. It must fit (`reserve`) and
    /// be held (`reserve(holding:)` or `load`).
    func use(_ kernel: PartitionKernel) {
        guard kernel.partition == partition, kernel.partitions <= capacity else { return }
        irReal = kernel.real; irImag = kernel.imag
        partitions = kernel.partitions
        fdlIndex = 0
        reset()
    }

    func reset() {
        inputBlock.update(repeating: 0, count: 2 * partition)
        fdlReal.update(repeating: 0, count: partitions * partition)
        fdlImag.update(repeating: 0, count: partitions * partition)
        inCount = 0; outRead = 0; outCount = 0
        outQueue.update(repeating: 0, count: outCapacity)
    }

    /// Audio thread. One sample in, one sample out (`latency` samples later).
    @inline(__always) func process(_ x: Float) -> Float {
        inAccum[inCount] = x
        inCount += 1
        if inCount == partition { inCount = 0; hop() }
        guard outCount > 0 else { return 0 }
        let y = outQueue[outRead]
        outRead += 1; if outRead >= outCapacity { outRead = 0 }
        outCount -= 1
        return y
    }

    /// Audio thread. `output[i] += process(input[i])` for `n` samples.
    func process(_ input: UnsafePointer<Float>, addInto output: UnsafeMutablePointer<Float>, _ n: Int) {
        for i in 0..<n { output[i] += process(input[i]) }
    }

    private func hop() {
        let b = partition
        guard partitions > 0, let irReal, let irImag else { return }
        // Slide: [old B | new B]
        (inputBlock).update(from: inputBlock + b, count: b)
        (inputBlock + b).update(from: inAccum, count: b)
        // Newest spectrum into the delay line slot.
        fft.forward(UnsafePointer(inputBlock), realp: fdlReal + fdlIndex * b, imagp: fdlImag + fdlIndex * b)
        // acc = Σ_k IR[k] · FDL[index - k] (complex multiply-add per partition).
        accReal.update(repeating: 0, count: b); accImag.update(repeating: 0, count: b)
        var dc: Float = 0, ny: Float = 0
        var acc = DSPSplitComplex(realp: accReal, imagp: accImag), sum = acc
        for k in 0..<partitions {
            var j = fdlIndex - k
            if j < 0 { j += partitions }
            let ar = irReal + k * b, ai = irImag + k * b, br = fdlReal + j * b, bi = fdlImag + j * b
            // Packed format: bin 0 holds DC (real) and Nyquist (imag) — multiply those as reals.
            dc += ar[0] * br[0]; ny += ai[0] * bi[0]
            var a = DSPSplitComplex(realp: ar, imagp: ai)
            var bb = DSPSplitComplex(realp: br, imagp: bi)
            vDSP_zvma(&a, 1, &bb, 1, &sum, 1, &acc, 1, vDSP_Length(b))
        }
        accReal[0] = dc; accImag[0] = ny
        fft.inverse(realp: accReal, imagp: accImag, output: ifftOut)
        // Overlap-save: the second half is the valid output.
        var w = (outRead + outCount) % outCapacity
        for i in 0..<b { outQueue[w] = ifftOut[b + i]; w += 1; if w >= outCapacity { w = 0 } }
        outCount = min(outCapacity, outCount + b)
        fdlIndex += 1; if fdlIndex >= partitions { fdlIndex = 0 }
    }
}

/// One impulse response ready for `ZeroLatencyConvolver`: its first taps (reversed, for the
/// direct FIR) and the spectra of the middle and the tail. Read-only once built, so shared.
final class ZeroLatencyKernel {
    let length: Int
    /// h[headCount − 1] … h[0] (vDSP_conv correlates).
    let head: UnsafeMutablePointer<Float>
    let headCount: Int
    let small: PartitionKernel?
    let large: PartitionKernel?

    init(impulse: [Float]) {
        length = impulse.count
        let headCount = max(1, min(ZeroLatencyConvolver.headTaps, impulse.count))
        self.headCount = headCount
        head = .allocate(capacity: headCount)
        head.initialize(repeating: 0, count: headCount)
        for k in 0..<min(headCount, impulse.count) { head[headCount - 1 - k] = impulse[k] }
        // Each stage's slice starts at its own delay, so its output lands on time.
        let smallStart = ZeroLatencyConvolver.smallPartition - 1, largeStart = ZeroLatencyConvolver.largePartition - 1
        small = impulse.count > smallStart
            ? PartitionKernel(impulse: Array(impulse[smallStart..<min(impulse.count, largeStart)]), partition: ZeroLatencyConvolver.smallPartition)
            : nil
        large = impulse.count > largeStart
            ? PartitionKernel(impulse: Array(impulse[largeStart...]), partition: ZeroLatencyConvolver.largePartition)
            : nil
    }
    deinit { head.deallocate() }
}

/// Convolution with no delay (non-uniform partitioning). Head: the first `headTaps` taps as a
/// direct FIR over each block (vDSP_conv). Middle: the taps from `headTaps` to 511 through a
/// 64-sample partitioned convolver, whose 63-sample delay is exactly where its taps start.
/// Tail: everything from 511 on through a 512-sample one (delay 511). Each stage is the plain
/// convolution of its slice, so the sum is the whole impulse response from sample 0.
/// Allocates in `load` / `prepare` only; `process` and `use` are audio-thread safe. `input` and
/// `output` must not overlap.
final class ZeroLatencyConvolver {
    static let smallPartition = 64
    static let largePartition = 512
    /// Taps the direct FIR covers: up to where the small stage's delay ends.
    static let headTaps = smallPartition - 1
    private var headReversed: UnsafePointer<Float>? = nil
    private var headCount = 1
    private var history: UnsafeMutablePointer<Float> = .allocate(capacity: 1)   // headTaps − 1 older inputs, then one block
    private var historyCount = 0
    private let small = PartitionedConvolver(partition: ZeroLatencyConvolver.smallPartition)
    private let large = PartitionedConvolver(partition: ZeroLatencyConvolver.largePartition)
    private var smallOn = false, largeOn = false
    private var blockLimit = 0
    private(set) var length = 0
    /// Kernels this convolver may play (kept alive for `use`).
    private var held: [ZeroLatencyKernel] = []

    deinit { history.deallocate() }

    /// Main thread. `maximumFrames` is the largest block `process` gets in one go (longer blocks
    /// are split, so it is a cost bound, not a limit).
    func load(impulse: [Float], maximumFrames: Int) {
        let k = ZeroLatencyKernel(impulse: impulse)
        prepare(kernels: [k], maximumFrames: maximumFrames)
        use(k)
    }

    /// Main thread. Room to play any of `kernels` (shared, never copied); `use` picks one.
    func prepare(kernels: [ZeroLatencyKernel], maximumFrames: Int) {
        held = kernels
        blockLimit = max(16, maximumFrames)
        history.deallocate()
        historyCount = ZeroLatencyConvolver.headTaps - 1 + blockLimit
        history = .allocate(capacity: historyCount)
        history.initialize(repeating: 0, count: historyCount)
        small.reserve(partitions: kernels.compactMap { $0.small?.partitions }.max() ?? 0, holding: kernels.compactMap(\.small))
        large.reserve(partitions: kernels.compactMap { $0.large?.partitions }.max() ?? 0, holding: kernels.compactMap(\.large))
    }

    /// Audio thread (allocation-free). Plays `kernel` (one passed to `prepare`) from silence.
    func use(_ kernel: ZeroLatencyKernel) {
        length = kernel.length
        headReversed = UnsafePointer(kernel.head); headCount = kernel.headCount
        if let s = kernel.small { small.use(s); smallOn = true } else { smallOn = false }
        if let l = kernel.large { large.use(l); largeOn = true } else { largeOn = false }
        reset()
    }

    /// Audio thread.
    func reset() {
        history.update(repeating: 0, count: historyCount)
        small.reset(); large.reset()
    }

    /// Audio thread. `output[i]` = Σ h[k]·input[i − k], with no delay.
    func process(_ input: UnsafePointer<Float>, _ output: UnsafeMutablePointer<Float>, count: Int) {
        guard count > 0, blockLimit > 0, let head = headReversed else { return }
        let taps = headCount
        var done = 0
        let base = history
        while done < count {
            let n = min(blockLimit, count - done)
            let x = input + done, y = output + done
            (base + (taps - 1)).update(from: x, count: n)
            vDSP_conv(base, 1, head, 1, y, 1, vDSP_Length(n), vDSP_Length(taps))
            // Keep the newest taps − 1 inputs at the front for the next block.
            if taps > 1 { memmove(base, base + n, (taps - 1) * MemoryLayout<Float>.stride) }
            if smallOn { small.process(x, addInto: y, n) }
            if largeOn { large.process(x, addInto: y, n) }
            done += n
        }
    }
}
