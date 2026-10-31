// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import Accelerate

// MARK: - IR ROOM (convolution reverb) · RESTORE (spectral noise reduction)
//
// IR ROOM convolves with impulse responses it synthesises at prepare (early reflections +
// frequency-dependent decaying noise, a decorrelated pair for stereo) — four spaces, real
// convolution through PartitionedConvolver. RESTORE learns a noise print (LEARN while only
// the noise plays), then subtracts it per bin with an STFT (1024, 75 % overlap, Hann).

final class IRRoomModule: ModuleBase {
    enum I { static let space = 0, predelay = 1, lowcut = 2, highcut = 3, mix = 4 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.irroom", displayName: "IR ROOM", subtitle: "Convolution reverb (built-in spaces)", category: .reverb,
        searchTags: ["convolution", "impulse", "ir", "room", "hall", "church", "booth"],
        parameters: [.steps("irroom.space", label: "SPACE", names: ["BOOTH", "STUDIO", "CHAMBER", "CHURCH"], defaultIndex: 1),
                     .ms("irroom.predelay", "PRE", 0, 120, 10, log: false), .hz("irroom.lowcut", "LOW CUT", 20, 800, 120),
                     .hz("irroom.highcut", "HIGH CUT", 2000, 20000, 12000), .pct("irroom.mix", "MIX", 30)],
        dryWetIsCorrelated: false, make: { IRRoomModule(descriptor: IRRoomModule.descriptor) })
    override var latencySamples: Int { PartitionedConvolver.partition }
    private var convL: [PartitionedConvolver] = [], convR: [PartitionedConvolver] = []
    private let pre = DelayLine(), preR = DelayLine()
    private var lowcut = DAWStereoBiquad(), highcut = DAWStereoBiquad()
    private var space = 1

    override func setup() {
        pre.prepare(maxSeconds: 0.15, sampleRate: sampleRate); preR.prepare(maxSeconds: 0.15, sampleRate: sampleRate)
        convL = []; convR = []
        let seconds: [Double] = [0.35, 0.9, 1.7, 3.2]
        let damp: [Double] = [0.5, 0.35, 0.25, 0.18]
        for k in 0..<4 {
            let l = PartitionedConvolver(), r = PartitionedConvolver()
            l.load(impulse: IRRoomModule.synthesise(seconds: seconds[k], damping: damp[k], sampleRate: sampleRate, seed: UInt64(k * 7 + 1)))
            r.load(impulse: IRRoomModule.synthesise(seconds: seconds[k], damping: damp[k], sampleRate: sampleRate, seed: UInt64(k * 7 + 4)))
            convL.append(l); convR.append(r)
        }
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
        space = step(I.space)
        lowcut.set(.highpass, frequency: Double(p(I.lowcut)), q: 0.7, sampleRate: sampleRate)
        highcut.set(.lowpass, frequency: Double(p(I.highcut)), q: 0.7, sampleRate: sampleRate)
    }
    override func reset() { super.reset(); convL.forEach { $0.reset() }; convR.forEach { $0.reset() }; pre.reset(); preR.reset(); lowcut.reset(); highcut.reset() }
    override func render(_ b: StereoBlock) {
        guard convL.count == 4 else { return }
        let cl = convL[space], cr = convR[space]
        let mix = p(I.mix) / 100, pd = Float(Double(p(I.predelay)) / 1000 * sampleRate)
        for i in 0..<b.frames {
            let l = b.left[i], r = b.right[i]
            pre.push(l); preR.push(r)
            let inL = pre.read(max(1, pd)), inR = preR.read(max(1, pd))
            var wl = cl.process(inL), wr = cr.process(inR)
            wl = highcut.l.process(lowcut.l.process(wl)); wr = highcut.r.process(lowcut.r.process(wr))
            b.left[i] = lerp(l, wl, mix); b.right[i] = lerp(r, wr, mix)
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
    private var window: [Float] = []
    private var inL: [Float] = [], inR: [Float] = []          // rolling input (frame)
    private var accL: [Float] = [], accR: [Float] = []        // overlap-add output (frame + hop)
    private var inPos = 0
    private var outL: [Float] = [], outR: [Float] = []
    private var outRead = 0, outCount = 0
    private var re: [Float] = [], im: [Float] = [], mag: [Float] = [], noise: [Float] = [], gain: [Float] = [], scratch: [Float] = []
    private var learnFrames = 0

    override func setup() {
        let n = RestoreModule.frame
        window = (0..<n).map { Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(n))) }
        inL = [Float](repeating: 0, count: n); inR = inL
        accL = [Float](repeating: 0, count: n + RestoreModule.hop); accR = accL
        outL = [Float](repeating: 0, count: n * 2); outR = outL
        re = [Float](repeating: 0, count: n / 2); im = re; mag = re; noise = [Float](repeating: 1e-4, count: n / 2); gain = [Float](repeating: 1, count: n / 2)
        scratch = [Float](repeating: 0, count: n)
    }
    override func reset() { super.reset(); inPos = 0; outRead = 0; outCount = 0; for i in accL.indices { accL[i] = 0; accR[i] = 0 } }

    override func render(_ b: StereoBlock) {
        let hop = RestoreModule.hop, n = RestoreModule.frame
        for i in 0..<b.frames {
            // Slide inputs by one (cheap at 1024) — the frame is analysed every `hop` samples.
            inL[inPos] = b.left[i]; inR[inPos] = b.right[i]
            inPos += 1
            if inPos % hop == 0 {
                analyse(&inL, &accL); analyse(&inR, &accR)
                // Emit `hop` finished samples, then shift the overlap buffers.
                var w = (outRead + outCount) % outL.count
                for k in 0..<hop {
                    outL[w] = accL[k]; outR[w] = accR[k]
                    w += 1; if w >= outL.count { w = 0 }
                }
                outCount = min(outL.count, outCount + hop)
                for k in 0..<n { accL[k] = accL[k + hop]; accR[k] = accR[k + hop] }
                for k in n..<(n + hop) { accL[k] = 0; accR[k] = 0 }
                if inPos >= n {
                    // Keep the last n − hop samples at the front for the next frame.
                    for k in 0..<(n - hop) { inL[k] = inL[k + hop]; inR[k] = inR[k + hop] }
                    inPos = n - hop
                }
            }
            if outCount > 0 {
                b.left[i] = outL[outRead]; b.right[i] = outR[outRead]
                outRead += 1; if outRead >= outL.count { outRead = 0 }
                outCount -= 1
            } else { b.left[i] = 0; b.right[i] = 0 }
        }
    }

    /// One STFT frame: subtract the noise print's magnitude, floor, overlap-add into `acc`.
    private func analyse(_ input: inout [Float], _ acc: inout [Float]) {
        let n = RestoreModule.frame, half = n / 2
        guard inPos >= n - RestoreModule.hop else { return }
        for k in 0..<n { scratch[k] = input[k] * window[k] }
        scratch.withUnsafeBufferPointer { s in re.withUnsafeMutableBufferPointer { r in im.withUnsafeMutableBufferPointer { i in
            fft.forward(s.baseAddress!, realp: r.baseAddress!, imagp: i.baseAddress!) } } }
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
        if learning { learnFrames += 1; if learnFrames > 400 { for k in noise.indices { noise[k] *= 0.999 } } }
        re.withUnsafeMutableBufferPointer { r in im.withUnsafeMutableBufferPointer { i in scratch.withUnsafeMutableBufferPointer { o in
            fft.inverse(realp: r.baseAddress!, imagp: i.baseAddress!, output: o.baseAddress!) } } }
        // Hann² with 75 % overlap sums to 1.5: compensate.
        for k in 0..<n { acc[k] += scratch[k] * window[k] / 1.5 }
    }
}
