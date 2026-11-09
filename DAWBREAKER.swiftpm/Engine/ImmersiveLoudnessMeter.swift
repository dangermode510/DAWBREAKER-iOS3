// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Loudness meter (ITU-R BS.1770-4 / EBU R 128) for the immersive master
//
// Measures the 7.1.4 render the way loudness is specified for Atmos music deliveries:
//   • K-weighting on every channel (the standard's high shelf + high pass, worked out for the
//     running sample rate), the LFE left out, the two side surrounds weighted +1.5 dB (×1.41);
//   • Momentary (400 ms), Short-term (3 s) and Integrated loudness (gated: blocks of 400 ms every
//     100 ms, absolute gate −70 LUFS, relative gate −10 LU), in LUFS;
//   • True peak: every channel 4× oversampled (a 48-tap polyphase interpolator), the highest
//     since the last reset, in dBTP.
// Integrated loudness keeps a histogram of block loudness (0.1 LU bins) instead of every block,
// so a song of any length measures without allocating. Pure Swift; the audio thread runs it.

final class ImmersiveLoudnessMeter {
    static let channelCount = 12
    /// Atmos music targets (the meter shows them): −18 LUFS integrated, −1 dBTP.
    static let targetIntegrated: Float = -18
    static let targetTruePeak: Float = -1

    private struct Biquad {
        var b0: Double = 1, b1: Double = 0, b2: Double = 0, a1: Double = 0, a2: Double = 0
        var z1: Double = 0, z2: Double = 0
        @inline(__always) mutating func run(_ x: Double) -> Double {
            let y = b0 * x + z1
            z1 = b1 * x - a1 * y + z2
            z2 = b2 * x - a2 * y
            return y
        }
    }

    /// Channel weights in the 7.1.4 order (L R C LFE Ls Rs Lrs Rrs Ltf Rtf Ltr Rtr), BS.1770-4
    /// table 4: 1.41 (+1.5 dB) only for the side surrounds (60°–120° from the front, below 30°
    /// of elevation); the rear surrounds (135°–150°) and the heights are 1.0, the LFE is left out.
    static let weights: [Double] = [1, 1, 1, 0, 1.41, 1.41, 1, 1, 1, 1, 1, 1]

    private var shelf = [Biquad](repeating: Biquad(), count: ImmersiveLoudnessMeter.channelCount)
    private var highPass = [Biquad](repeating: Biquad(), count: ImmersiveLoudnessMeter.channelCount)
    private(set) var sampleRate: Double = 48000

    // 100 ms sub-blocks: weighted power summed over channels.
    private var subFrames = 4800
    private var subCount = 0
    private var subPower = 0.0
    private var recent = [Double](repeating: 0, count: 30)      // the last 30 sub-blocks (3 s)
    private var recentIndex = 0
    private var recentFilled = 0

    // Integrated: histogram of 400 ms block loudness, −70 … +10 LUFS in 0.1 LU bins.
    private static let binLow = -70.0, binStep = 0.1, binCount = 800
    private var binBlocks = [Int](repeating: 0, count: ImmersiveLoudnessMeter.binCount)
    private var binPower = [Double](repeating: 0, count: ImmersiveLoudnessMeter.binCount)

    // True peak: 4× polyphase, 12 taps per phase.
    private static let taps = 12, phases = 4
    private var tpFilter = [Float](repeating: 0, count: 48)
    private var tpHistory = [Float](repeating: 0, count: ImmersiveLoudnessMeter.channelCount * 12)
    private var tpIndex = 0
    private var truePeak: Float = 0

    /// The latest readings (LUFS; −inf as −120). Read them under the owner's publish lock.
    private(set) var momentary: Float = -120
    private(set) var shortTerm: Float = -120
    private(set) var integrated: Float = -120
    var truePeakDecibels: Float { truePeak > 0 ? 20 * log10(truePeak) : -120 }

    init(sampleRate: Double = 48000) {
        ImmersiveLoudnessMeter.designOversampler(&tpFilter)
        prepare(sampleRate: sampleRate)
    }

    /// The BS.1770 K-weighting pre-filter for a sample rate, as two biquads (b0 b1 b2 a1 a2,
    /// a0 = 1): stage 1 the high shelf (+4 dB above ~1.7 kHz), stage 2 the ~38 Hz high pass.
    /// At 48 kHz these are the standard's printed coefficients; other rates get the same analog
    /// prototype. Shared by every loudness reading in the app (FINISHER too).
    static func kWeighting(sampleRate fs: Double) -> (shelf: [Double], highPass: [Double]) {
        var k = tan(Double.pi * 1681.974450955533 / fs)
        let vh = pow(10, 3.999843853973347 / 20)
        let vb = pow(vh, 0.4996667741545416)
        var q = 0.7071752369554196
        var a0 = 1 + k / q + k * k
        let shelf = [(vh + vb * k / q + k * k) / a0, 2 * (k * k - vh) / a0, (vh - vb * k / q + k * k) / a0,
                     2 * (k * k - 1) / a0, (1 - k / q + k * k) / a0]
        k = tan(Double.pi * 38.13547087602444 / fs)
        q = 0.5003270373238773
        a0 = 1 + k / q + k * k
        let hp = [1, -2, 1, 2 * (k * k - 1) / a0, (1 - k / q + k * k) / a0]
        return (shelf, hp)
    }

    /// No allocation: safe on the audio thread when the device's rate changes.
    func prepare(sampleRate rate: Double) {
        sampleRate = max(rate, 8000)
        let kw = ImmersiveLoudnessMeter.kWeighting(sampleRate: sampleRate)
        var s = Biquad()
        s.b0 = kw.shelf[0]; s.b1 = kw.shelf[1]; s.b2 = kw.shelf[2]; s.a1 = kw.shelf[3]; s.a2 = kw.shelf[4]
        var h = Biquad()
        h.b0 = kw.highPass[0]; h.b1 = kw.highPass[1]; h.b2 = kw.highPass[2]; h.a1 = kw.highPass[3]; h.a2 = kw.highPass[4]
        for i in 0..<ImmersiveLoudnessMeter.channelCount { shelf[i] = s; highPass[i] = h }
        subFrames = max(1, Int((sampleRate * 0.1).rounded()))
        reset()
    }

    /// Starts every measurement again (playback starts, or RESET).
    func reset() {
        for i in 0..<ImmersiveLoudnessMeter.channelCount {
            shelf[i].z1 = 0; shelf[i].z2 = 0; highPass[i].z1 = 0; highPass[i].z2 = 0
        }
        subCount = 0; subPower = 0
        for i in recent.indices { recent[i] = 0 }
        recentIndex = 0; recentFilled = 0
        for i in 0..<ImmersiveLoudnessMeter.binCount { binBlocks[i] = 0; binPower[i] = 0 }
        for i in tpHistory.indices { tpHistory[i] = 0 }
        tpIndex = 0
        truePeak = 0
        momentary = -120; shortTerm = -120; integrated = -120
    }

    /// A windowed-sinc interpolator for 4× oversampling: phase p's taps are h[p + 4k].
    static func designOversampler(_ h: inout [Float]) {
        let n = taps * phases
        let centre = Double(n - 1) / 2
        for i in 0..<n {
            let t = (Double(i) - centre) / Double(phases)
            let sinc = t == 0 ? 1 : sin(Double.pi * t) / (Double.pi * t)
            let w = 0.5 - 0.5 * cos(2 * Double.pi * (Double(i) + 0.5) / Double(n))     // Hann
            h[i] = Float(sinc * w)
        }
        // Each phase sums to 1 (DC passes at unity on every interpolated sample).
        for p in 0..<phases {
            var sum: Float = 0
            for k in 0..<taps { sum += h[p + phases * k] }
            if sum != 0 { for k in 0..<taps { h[p + phases * k] /= sum } }
        }
    }

    private static func lufs(_ power: Double) -> Float {
        power > 0 ? Float(-0.691 + 10 * log10(power)) : -120
    }

    /// Audio thread. `channels`: the twelve 7.1.4 channels for `frames` samples.
    func measure(_ channels: UnsafePointer<UnsafeMutablePointer<Float>>, frames: Int) {
        var done = 0
        while done < frames {
            let n = min(frames - done, subFrames - subCount)
            for c in 0..<ImmersiveLoudnessMeter.channelCount {
                let x = channels[c] + done
                // True peak (all channels, the LFE too).
                truePeakRun(channel: c, x, n)
                let w = ImmersiveLoudnessMeter.weights[c]
                guard w > 0 else { continue }
                var s1 = shelf[c], s2 = highPass[c]
                var sum = 0.0
                for i in 0..<n {
                    let y = s2.run(s1.run(Double(x[i])))
                    sum += y * y
                }
                if abs(s1.z1) < 1e-30 { s1.z1 = 0 }; if abs(s1.z2) < 1e-30 { s1.z2 = 0 }
                if abs(s2.z1) < 1e-30 { s2.z1 = 0 }; if abs(s2.z2) < 1e-30 { s2.z2 = 0 }
                shelf[c] = s1; highPass[c] = s2
                subPower += w * sum
            }
            subCount += n
            done += n
            if subCount >= subFrames { finishSubBlock() }
        }
    }

    @inline(__always) private func truePeakRun(channel c: Int, _ x: UnsafeMutablePointer<Float>, _ n: Int) {
        let taps = ImmersiveLoudnessMeter.taps
        var peak = truePeak
        tpFilter.withUnsafeBufferPointer { h in
            tpHistory.withUnsafeMutableBufferPointer { hist in
                let base = c * taps
                var idx = tpIndex
                for i in 0..<n {
                    let v = x[i]
                    hist[base + idx] = v
                    // Four interpolated samples between the last input and the one before it.
                    for p in 0..<ImmersiveLoudnessMeter.phases {
                        var acc: Float = 0
                        var j = idx
                        for k in 0..<taps {
                            acc += h[p + ImmersiveLoudnessMeter.phases * k] * hist[base + j]
                            j = j == 0 ? taps - 1 : j - 1
                        }
                        let a = abs(acc)
                        if a > peak { peak = a }
                    }
                    let a = abs(v)
                    if a > peak { peak = a }
                    idx = idx + 1 == taps ? 0 : idx + 1
                }
                if c == ImmersiveLoudnessMeter.channelCount - 1 { tpIndex = idx }
            }
        }
        truePeak = peak
    }

    private func finishSubBlock() {
        let mean = subPower / Double(subFrames)
        recent[recentIndex] = mean
        recentIndex = (recentIndex + 1) % recent.count
        recentFilled = min(recentFilled + 1, recent.count)
        subPower = 0
        subCount = 0
        // Momentary: the last 4 sub-blocks. Short-term: the last 30.
        func average(_ count: Int) -> Double {
            let k = min(count, recentFilled)
            guard k > 0 else { return 0 }
            var s = 0.0
            for i in 1...k { s += recent[(recentIndex - i + recent.count) % recent.count] }
            return s / Double(count)
        }
        let m = average(4)
        momentary = recentFilled >= 4 ? ImmersiveLoudnessMeter.lufs(m) : -120
        shortTerm = recentFilled >= 30 ? ImmersiveLoudnessMeter.lufs(average(30)) : (recentFilled >= 4 ? ImmersiveLoudnessMeter.lufs(average(recentFilled)) : -120)
        // Gating block (400 ms, 75 % overlap): one every sub-block once four have passed.
        if recentFilled >= 4 {
            let l = Double(ImmersiveLoudnessMeter.lufs(m))
            if l >= ImmersiveLoudnessMeter.binLow {
                let bin = min(ImmersiveLoudnessMeter.binCount - 1, Int((l - ImmersiveLoudnessMeter.binLow) / ImmersiveLoudnessMeter.binStep))
                binBlocks[bin] += 1
                binPower[bin] += m
            }
            integrated = gatedIntegrated()
        }
    }

    /// The gated integrated loudness from the histogram.
    private func gatedIntegrated() -> Float {
        var count = 0, power = 0.0
        for i in 0..<ImmersiveLoudnessMeter.binCount where binBlocks[i] > 0 { count += binBlocks[i]; power += binPower[i] }
        guard count > 0 else { return -120 }
        let relative = Double(ImmersiveLoudnessMeter.lufs(power / Double(count))) - 10
        var c2 = 0, p2 = 0.0
        for i in 0..<ImmersiveLoudnessMeter.binCount where binBlocks[i] > 0 {
            let binLoudness = ImmersiveLoudnessMeter.binLow + (Double(i) + 0.5) * ImmersiveLoudnessMeter.binStep
            if binLoudness >= relative { c2 += binBlocks[i]; p2 += binPower[i] }
        }
        return c2 > 0 ? ImmersiveLoudnessMeter.lufs(p2 / Double(c2)) : -120
    }
}
