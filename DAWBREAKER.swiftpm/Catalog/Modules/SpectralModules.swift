// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import Accelerate

// MARK: - IR ROOM (convolution reverb) · RESTORE (spectral noise reduction)
//
// IR ROOM convolves with impulse responses it synthesises at prepare (early reflections +
// frequency-dependent decaying noise, a decorrelated pair for stereo) — four spaces, real
// convolution through ZeroLatencyConvolver (no delay: the reverb starts on the same sample as
// the dry, so PRE is exact and nothing needs compensating). RESTORE learns a noise print (LEARN while only
// the noise plays), then subtracts it per bin with an STFT (1024, 75 % overlap, Hann).

final class IRRoomModule: ModuleBase, SidechainReceiver {
    enum I { static let space = 0, predelay = 1, lowcut = 2, highcut = 3, mix = 4 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.irroom", displayName: "IR ROOM", subtitle: "Convolution reverb (built-in spaces)", category: .reverb,
        searchTags: ["convolution", "impulse", "ir", "room", "hall", "church", "booth"],
        parameters: [.steps("irroom.space", label: "SPACE", names: ["BOOTH", "STUDIO", "CHAMBER", "CHURCH"], defaultIndex: 1),
                     .ms("irroom.predelay", "PRE", 0, 120, 10, log: false).instant, .hz("irroom.lowcut", "LOW CUT", 20, 800, 120),
                     .hz("irroom.highcut", "HIGH CUT", 2000, 20000, 12000), .pct("irroom.mix", "MIX", 30)] + ModuleReverbReturn.parameters("irroom", low: false, high: false),
        dryWetIsCorrelated: true, make: { IRRoomModule(descriptor: IRRoomModule.descriptor) })
    override var latencySamples: Int { 0 }
    override var silentTailSeconds: Double { 3.2 + ReverbTiming.maxSeconds }
    // One convolver per side, which plays the picked space: the spaces' impulses are built once
    // for the whole app (`kernels`, shared by every IR ROOM) and a convolver holds only its own
    // state, sized for the longest space and only used as far as the picked one reaches.
    private let convL = ZeroLatencyConvolver(), convR = ZeroLatencyConvolver()
    private var spaces: [(left: ZeroLatencyKernel, right: ZeroLatencyKernel)] = []
    private let pre = ReverbPreDelay(), preR = ReverbPreDelay()
    private var lowcut = DAWStereoBiquad(), highcut = DAWStereoBiquad()
    /// A new PRE crossfades to the new tap in 5 ms; MIX ramps per sample.
    private var tapL = CrossfadeTap(), tapR = CrossfadeTap(), mixRamp = GainRamp()
    /// The ramp rounded off per sample (0.5 ms): wet and dry differ so much here (a dense
    /// zero-latency tail against the dry) that the ramp's corners alone ticked.
    private var mixNow: Float = -1
    private var space = 1
    // Block scratch (allocated in setup): pre-delayed input and the convolver's output. Blocks
    // run through in chunks of this size (the convolution is exact whatever the chunk).
    private var sendL: [Float] = [], sendR: [Float] = [], wetL: [Float] = [], wetR: [Float] = []
    static let chunk = 1024

    static let seconds: [Double] = [0.35, 0.9, 1.7, 3.2]
    static let damping: [Double] = [0.5, 0.35, 0.25, 0.18]
    private static let kernelLock = NSLock()
    private static var kernelCache: [Double: [(left: ZeroLatencyKernel, right: ZeroLatencyKernel)]] = [:]

    /// The four spaces at `sampleRate`, built the first time any IR ROOM needs them.
    static func kernels(sampleRate: Double) -> [(left: ZeroLatencyKernel, right: ZeroLatencyKernel)] {
        kernelLock.lock(); defer { kernelLock.unlock() }
        if let k = kernelCache[sampleRate] { return k }
        var k: [(left: ZeroLatencyKernel, right: ZeroLatencyKernel)] = []
        for s in 0..<4 {
            let leftSeed = UInt64(s * 7 + 1)
            let rightSeed = UInt64(s * 7 + 4)
            let left = ZeroLatencyKernel(impulse: impulse(space: s, seed: leftSeed, sampleRate: sampleRate))
            let right = ZeroLatencyKernel(impulse: impulse(space: s, seed: rightSeed, sampleRate: sampleRate))
            k.append((left: left, right: right))
        }
        kernelCache[sampleRate] = k
        return k
    }

    override func setup() {
        pre.prepare(freeSeconds: 0.12, sampleRate: sampleRate); preR.prepare(freeSeconds: 0.12, sampleRate: sampleRate)
        let frames = max(16, min(maximumFrames, IRRoomModule.chunk))
        // Four separate arrays: a shared copy would be copied on first write, on the audio thread.
        sendL = [Float](repeating: 0, count: frames); sendR = [Float](repeating: 0, count: frames)
        wetL = [Float](repeating: 0, count: frames); wetR = [Float](repeating: 0, count: frames)
        spaces = IRRoomModule.kernels(sampleRate: sampleRate)
        convL.prepare(kernels: spaces.map(\.left), maximumFrames: frames)
        convR.prepare(kernels: spaces.map(\.right), maximumFrames: frames)
        convL.use(spaces[space].left); convR.use(spaces[space].right)
    }

    /// The impulse a space convolves with. The old convolver played every impulse at twice its
    /// level (a vDSP scaling it never took out); the convolvers are exact now, so the impulses
    /// carry that 2 themselves and every space sounds as loud as it did.
    static func impulse(space k: Int, seed: UInt64, sampleRate: Double) -> [Float] {
        IRRoomModule.synthesise(seconds: seconds[k], damping: damping[k], sampleRate: sampleRate, seed: seed).map { $0 * 2 }
    }

    /// Early reflections then exponentially decaying noise whose highs decay faster.
    static func synthesise(seconds: Double, damping: Double, sampleRate: Double, seed: UInt64) -> [Float] {
        let n = Int(seconds * sampleRate)
        var ir = [Float](repeating: 0, count: n)
        var state = seed &* 6364136223846793005 &+ 1442695040888963407
        func rnd() -> Float { state = state &* 6364136223846793005 &+ 1442695040888963407; return Float(Int64(bitPattern: state >> 11) % 2_000_001) / 1_000_000 - 1 }
        // Early reflections: a dozen taps in the first 70 ms.
        for k in 0..<12 {
            let t = Int((0.004 + Double(k) * 0.0055 + Double(abs(rnd())) * 0.003) * sampleRate)
            if t < n { ir[t] += (0.6 - Float(k) * 0.04) * (rnd() > 0 ? 1 : -1) }
        }
        // Late field: noise × exp decay, lowpassed harder as time passes.
        let tau = seconds / 6.9      // −60 dB at `seconds`
        var lp: Float = 0
        for i in 0..<n {
            let t = Double(i) / sampleRate
            let env = Float(exp(-t / tau))
            let a = Float(min(0.98, 0.2 + damping * (t / seconds) * 4))   // more smoothing later = darker tail
            lp = rnd() + a * (lp - rnd())
            ir[i] += lp * env * 0.25 * Float(min(1, t / 0.02))
        }
        // Normalise to about −6 dB peak-equivalent energy.
        var sum: Float = 0
        for v in ir { sum += v * v }
        let g = 0.35 / max(sqrtf(sum / Float(n)) * 8, 1e-6)
        for i in ir.indices { ir[i] *= min(g, 4) }
        return ir
    }

    override func update() {
        let picked = max(0, min(3, step(I.space)))
        // A new space starts from silence (the old space's tail stops, as it always has).
        if picked != space && spaces.count == 4 { convL.use(spaces[picked].left); convR.use(spaces[picked].right) }
        space = picked
        lowcut.set(.highpass, frequency: Double(p(I.lowcut)), q: 0.7, sampleRate: sampleRate)
        highcut.set(.lowpass, frequency: Double(p(I.highcut)), q: 0.7, sampleRate: sampleRate)
        // `read(d)` after `push` is d − 1 samples back, so +1 makes PRE exact (0 ms = no delay).
        let pd = reverbReturn!.preDelaySamples(free: Float(Double(p(I.predelay)) / 1000 * sampleRate)) + 1
        tapL.set(pd, sampleRate: sampleRate); tapR.set(pd, sampleRate: sampleRate)
        pre.use(tapL); preR.use(tapR)
        mixRamp.set(MixLaw.wet(p(I.mix) / 100))
    }
    override func reset() {
        super.reset(); convL.reset(); convR.reset(); pre.reset(); preR.reset(); lowcut.reset(); highcut.reset()
        tapL.snap(); tapR.snap(); mixRamp.snap(); mixNow = -1
    }
    override func render(_ b: StereoBlock) {
        guard spaces.count == 4, !sendL.isEmpty else { return }
        let pd = reverbReturn!.preDelaySamples(free: Float(Double(p(I.predelay)) / 1000 * sampleRate)) + 1
        tapL.set(pd, sampleRate: sampleRate); tapR.set(pd, sampleRate: sampleRate)
        pre.use(tapL); preR.use(tapR)
        let cl = convL, cr = convR
        mixRamp.begin(frames: b.frames)
        let round = Float(1 - exp(-1 / (0.0005 * sampleRate)))
        let chunk = sendL.count
        var start = 0
        while start < b.frames {
            let n = min(chunk, b.frames - start)
            let l0 = b.left + start, r0 = b.right + start
            sendL.withUnsafeMutableBufferPointer { sl in sendR.withUnsafeMutableBufferPointer { sr in
                wetL.withUnsafeMutableBufferPointer { wl in wetR.withUnsafeMutableBufferPointer { wr in
                    let sL = sl.baseAddress!, sR = sr.baseAddress!, wL = wl.baseAddress!, wR = wr.baseAddress!
                    for i in 0..<n {
                        pre.push(l0[i]); preR.push(r0[i])
                        sL[i] = tapL.read(pre, sampleRate: sampleRate); sR[i] = tapR.read(preR, sampleRate: sampleRate)
                    }
                    cl.process(sL, wL, count: n)
                    cr.process(sR, wR, count: n)
                    for i in 0..<n {
                        let wetLeft = highcut.l.process(lowcut.l.process(wL[i]))
                        let wetRight = highcut.r.process(lowcut.r.process(wR[i]))
                        let target = mixRamp.next()
                        if mixNow < 0 { mixNow = target } else { mixNow += (target - mixNow) * round }
                        let mix = mixNow
                        let (left, right) = reverbWet(wetLeft, wetRight, dryL: l0[i], dryR: r0[i], frame: start + i)
                        l0[i] = lerp(l0[i], left, mix); r0[i] = lerp(r0[i], right, mix)
                    }
                } }
            } }
            start += n
        }
    }
}

/// STFT noise reduction: magnitude spectral subtraction with a learned noise print.
final class RestoreModule: ModuleBase {
    enum I { static let learn = 0, amount = 1, floor = 2, smooth = 3 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.restore", displayName: "RESTORE", subtitle: "Noise reduction (learn the noise, then reduce)", category: .utility,
        searchTags: ["noise", "reduction", "denoise", "hiss", "hum", "restore", "clean"],
        parameters: [.toggle("restore.learn", label: "LEARN"), .db("restore.amount", "REDUCE", 0, 40, 12),
                     .db("restore.floor", "FLOOR", -60, 0, -30), .pct("restore.smooth", "SMOOTH", 40)],
        dryWetIsCorrelated: true, make: { RestoreModule(descriptor: RestoreModule.descriptor) })
    static let frame = 1024
    static let hop = 256
    override var latencySamples: Int { RestoreModule.frame - RestoreModule.hop }
    private let fft = RealFFT(size: RestoreModule.frame)
    // Fixed-capacity buffers: the hop never triggers Array uniqueness or inout
    // exclusivity checks. The module owns them from construction to deinit.
    private static func buffer(_ count: Int) -> UnsafeMutablePointer<Float> {
        let p = UnsafeMutablePointer<Float>.allocate(capacity: count)
        p.initialize(repeating: 0, count: count)
        return p
    }
    private let window = RestoreModule.buffer(RestoreModule.frame)
    private let inL = RestoreModule.buffer(RestoreModule.frame), inR = RestoreModule.buffer(RestoreModule.frame)
    private let accL = RestoreModule.buffer(RestoreModule.frame + RestoreModule.hop)
    private let accR = RestoreModule.buffer(RestoreModule.frame + RestoreModule.hop)
    private var inPos = 0
    private let outCapacity = RestoreModule.frame * 2
    private let outL = RestoreModule.buffer(RestoreModule.frame * 2), outR = RestoreModule.buffer(RestoreModule.frame * 2)
    private var outRead = 0, outCount = 0
    private let re = RestoreModule.buffer(RestoreModule.frame / 2), im = RestoreModule.buffer(RestoreModule.frame / 2)
    private let noise = RestoreModule.buffer(RestoreModule.frame / 2), gain = RestoreModule.buffer(RestoreModule.frame / 2)
    private let scratch = RestoreModule.buffer(RestoreModule.frame)
    private var learnFrames = 0

    deinit {
        for p in [window, inL, inR, accL, accR, outL, outR, re, im, noise, gain, scratch] { p.deallocate() }
    }

    override func setup() {
        let n = RestoreModule.frame
        for i in 0..<n { window[i] = Float(0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(n))) }
        noise.update(repeating: 1e-4, count: n / 2)
        gain.update(repeating: 1, count: n / 2)
        clearAudio()
    }
    override func reset() { super.reset(); clearAudio() }
    private func clearAudio() {
        inPos = 0; outRead = 0; outCount = 0
        // A reset must not analyse samples from a previous take/transport position.
        // Preserve the learned noise print, as before.
        inL.update(repeating: 0, count: RestoreModule.frame)
        inR.update(repeating: 0, count: RestoreModule.frame)
        accL.update(repeating: 0, count: RestoreModule.frame + RestoreModule.hop)
        accR.update(repeating: 0, count: RestoreModule.frame + RestoreModule.hop)
    }

    override func render(_ b: StereoBlock) {
        let hop = RestoreModule.hop, n = RestoreModule.frame
        for i in 0..<b.frames {
            // Slide inputs by one (cheap at 1024) — the frame is analysed every `hop` samples.
            inL[inPos] = b.left[i]; inR[inPos] = b.right[i]
            inPos += 1
            if inPos % hop == 0 {
                analyse(inL, accL); analyse(inR, accR)
                // Emit `hop` finished samples, then shift the overlap buffers.
                var w = (outRead + outCount) % outCapacity
                for k in 0..<hop {
                    outL[w] = accL[k]; outR[w] = accR[k]
                    w += 1; if w >= outCapacity { w = 0 }
                }
                outCount = min(outCapacity, outCount + hop)
                memmove(accL, accL + hop, n * MemoryLayout<Float>.stride)
                memmove(accR, accR + hop, n * MemoryLayout<Float>.stride)
                (accL + n).update(repeating: 0, count: hop)
                (accR + n).update(repeating: 0, count: hop)
                if inPos >= n {
                    // Keep the last n − hop samples at the front for the next frame.
                    memmove(inL, inL + hop, (n - hop) * MemoryLayout<Float>.stride)
                    memmove(inR, inR + hop, (n - hop) * MemoryLayout<Float>.stride)
                    inPos = n - hop
                }
            }
            if outCount > 0 {
                b.left[i] = outL[outRead]; b.right[i] = outR[outRead]
                outRead += 1; if outRead >= outCapacity { outRead = 0 }
                outCount -= 1
            } else { b.left[i] = 0; b.right[i] = 0 }
        }
    }

    /// One STFT frame: subtract the noise print's magnitude, floor, overlap-add into `acc`.
    private func analyse(_ input: UnsafePointer<Float>, _ acc: UnsafeMutablePointer<Float>) {
        let n = RestoreModule.frame, half = n / 2
        guard inPos >= n - RestoreModule.hop else { return }
        for k in 0..<n { scratch[k] = input[k] * window[k] }
        fft.forward(scratch, realp: re, imagp: im)
        let learning = on(I.learn)
        let reduce = dbToLin(-p(I.amount)), floorG = dbToLin(p(I.floor)), smooth = p(I.smooth) / 100 * 0.9
        for k in 1..<half {
            let m = sqrtf(re[k] * re[k] + im[k] * im[k])
            if learning {
                noise[k] = max(noise[k] * 0.9, m)            // the print follows the loudest noise seen
                continue
            }
            // Spectral subtraction with an over-subtraction factor and a floor, smoothed over time.
            let clean = max(m - noise[k] * 1.5, m * floorG)
            var g = m > 1e-9 ? clean / m : 1
            g = max(g, reduce)                                // never cut more than REDUCE
            gain[k] = gain[k] * smooth + g * (1 - smooth)
            re[k] *= gain[k]; im[k] *= gain[k]
        }
        if learning { learnFrames += 1; if learnFrames > 400 { for k in 0..<half { noise[k] *= 0.999 } } }
        fft.inverse(realp: re, imagp: im, output: scratch)
        // Hann² with 75 % overlap sums to 1.5: compensate.
        for k in 0..<n { acc[k] += scratch[k] * window[k] / 1.5 }
    }
}
