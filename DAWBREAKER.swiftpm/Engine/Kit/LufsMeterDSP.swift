// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - LUFS METER: loudness meter on its own (stock Audio FX, METERING)
//
// The sound passes through untouched; the plug-in only measures it, the way loudness is
// specified for delivery (ITU-R BS.1770-4 / EBU R 128 and its loudness range, EBU Tech 3342):
//   • K-weighting on both sides (`ImmersiveLoudnessMeter.kWeighting`, the same filter every
//     loudness reading in the app uses), both sides weighted 1;
//   • MOMENTARY (400 ms), SHORT-TERM (3 s) and INTEGRATED (gated: 400 ms blocks every 100 ms,
//     absolute gate −70 LUFS, relative gate −10 LU) in LUFS;
//   • RANGE (LRA): the short-term values (one every 100 ms once 3 s have passed) gated at
//     −70 LUFS and 20 LU under their own mean, from the 10th to the 95th percentile, in LU;
//   • TRUE PEAK per side: 4× oversampled (the shared 48-tap interpolator), the highest since
//     the last reset, in dBTP; and the highest momentary and short-term values.
// Integrated and range keep histograms (0.1 LU bins), so a song of any length measures without
// allocating. PAUSE holds every reading (nothing is added); AUTO RESET starts again each time
// the song starts playing; the face's RESET hands a `LufsMeter.Reset` over. TARGET and PEAK
// LIMIT only colour the face (what the readings are measured against).
//
// Meters (face): 0 momentary, 1 short-term, 2 integrated, 3 range, 4 true peak L, 5 true peak R,
// 6 highest momentary, 7 highest short-term, 8 seconds measured, 9 sample peak now (dBFS, both
// sides, falls back 20 dB/s).

enum LufsMeter {
    static let targets = ["−14 STREAMING", "−16 SPOKEN", "−18 IMMERSIVE", "−23 BROADCAST", "−24 BROADCAST US"]
    static let targetValues: [Double] = [-14, -16, -18, -23, -24]
    static let peaks = ["−1 dBTP", "−2 dBTP"]
    static let peakValues: [Double] = [-1, -2]
    static let params: [KitParam] = [
        .steps("lufs.target", "TARGET", targets, 0),
        .steps("lufs.peak", "PEAK LIMIT", peaks, 0),
        .toggle("lufs.pause", "PAUSE"),
        .toggle("lufs.autoreset", "AUTO RESET", on: true)
    ]
    static let ix = KitIndex(params)
    static let target = ix["lufs.target"], peak = ix["lufs.peak"], pause = ix["lufs.pause"], autoReset = ix["lufs.autoreset"]

    /// The face's RESET: starts every measurement again.
    final class Reset {}

    enum Meter {
        static let momentary = 0, shortTerm = 1, integrated = 2, range = 3, truePeakL = 4, truePeakR = 5
        static let maxMomentary = 6, maxShortTerm = 7, seconds = 8, samplePeak = 9
    }
    /// "No reading yet" in every LUFS meter.
    static let silent: Float = -120

    static func targetLUFS(_ step: Int) -> Double { targetValues[min(max(step, 0), targetValues.count - 1)] }
    static func peakLimit(_ step: Int) -> Double { peakValues[min(max(step, 0), peakValues.count - 1)] }
}

/// Stereo BS.1770 loudness with range and true peak; no allocation after `init`.
final class StereoLoudness {
    private struct Biquad {
        var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0, z1 = 0.0, z2 = 0.0
        @inline(__always) mutating func run(_ x: Double) -> Double {
            let y = b0 * x + z1
            z1 = b1 * x - a1 * y + z2
            z2 = b2 * x - a2 * y
            return y
        }
        mutating func clear() { z1 = 0; z2 = 0 }
        mutating func flush() { if abs(z1) < 1e-30 { z1 = 0 }; if abs(z2) < 1e-30 { z2 = 0 } }
    }
    private var shelf = (Biquad(), Biquad()), highPass = (Biquad(), Biquad())
    private(set) var sampleRate = 48_000.0
    private var subFrames = 4800, subCount = 0, subPower = 0.0
    private let recent = KitStore(repeating: 0.0, count: 30)
    private var recentIndex = 0, recentFilled = 0
    private static let binLow = -70.0, binStep = 0.1, binCount = 800
    private let gateBlocks = KitStore(repeating: 0, count: StereoLoudness.binCount)
    private let gatePower = KitStore(repeating: 0.0, count: StereoLoudness.binCount)
    private let shortBins = KitStore(repeating: 0, count: StereoLoudness.binCount)
    private let shortPower = KitStore(repeating: 0.0, count: StereoLoudness.binCount)
    private static let taps = 12, phases = 4
    private let tpFilter: KitStore<Float>
    private let tpHistory = KitStore(repeating: Float(0), count: 2 * StereoLoudness.taps)
    private var tpIndex = 0
    /// The interpolator's largest phase sum of |taps| (how far a point between samples can reach).
    private let tpReach: Float
    private(set) var peakL: Float = 0, peakR: Float = 0
    private(set) var momentary = LufsMeter.silent, shortTerm = LufsMeter.silent, integrated = LufsMeter.silent
    private(set) var range: Float = 0
    private(set) var maxMomentary = LufsMeter.silent, maxShortTerm = LufsMeter.silent
    private(set) var measuredFrames = 0

    init() {
        var h = [Float](repeating: 0, count: StereoLoudness.taps * StereoLoudness.phases)
        ImmersiveLoudnessMeter.designOversampler(&h)
        tpFilter = KitStore({ 0 }, count: h.count)
        for i in h.indices { tpFilter[i] = h[i] }
        var reach: Float = 1
        for p in 0..<StereoLoudness.phases {
            var sum: Float = 0
            for k in 0..<StereoLoudness.taps { sum += abs(h[p + StereoLoudness.phases * k]) }
            reach = max(reach, sum)
        }
        tpReach = reach * 1.0001
    }

    deinit { recent.free(); gateBlocks.free(); gatePower.free(); shortBins.free(); shortPower.free(); tpFilter.free(); tpHistory.free() }

    func prepare(sampleRate rate: Double) {
        sampleRate = max(rate, 8000)
        let kw = ImmersiveLoudnessMeter.kWeighting(sampleRate: sampleRate)
        var s = Biquad(), h = Biquad()
        s.b0 = kw.shelf[0]; s.b1 = kw.shelf[1]; s.b2 = kw.shelf[2]; s.a1 = kw.shelf[3]; s.a2 = kw.shelf[4]
        h.b0 = kw.highPass[0]; h.b1 = kw.highPass[1]; h.b2 = kw.highPass[2]; h.a1 = kw.highPass[3]; h.a2 = kw.highPass[4]
        shelf = (s, s); highPass = (h, h)
        subFrames = max(1, Int((sampleRate * 0.1).rounded()))
        reset()
    }

    func reset() {
        shelf.0.clear(); shelf.1.clear(); highPass.0.clear(); highPass.1.clear()
        subCount = 0; subPower = 0
        for i in recent.indices { recent[i] = 0 }
        recentIndex = 0; recentFilled = 0
        for i in 0..<StereoLoudness.binCount { gateBlocks[i] = 0; gatePower[i] = 0; shortBins[i] = 0; shortPower[i] = 0 }
        for i in tpHistory.indices { tpHistory[i] = 0 }
        tpIndex = 0
        peakL = 0; peakR = 0
        momentary = LufsMeter.silent; shortTerm = LufsMeter.silent; integrated = LufsMeter.silent; range = 0
        maxMomentary = LufsMeter.silent; maxShortTerm = LufsMeter.silent
        measuredFrames = 0
    }

    static func lufs(_ power: Double) -> Float { power > 0 ? Float(-0.691 + 10 * log10(power)) : LufsMeter.silent }

    /// Audio thread.
    func measure(_ l: UnsafePointer<Float>, _ r: UnsafePointer<Float>, frames: Int) {
        var done = 0
        while done < frames {
            let n = min(frames - done, subFrames - subCount)
            truePeak(l + done, r + done, n)
            var s0 = shelf.0, s1 = shelf.1, h0 = highPass.0, h1 = highPass.1
            var sum = 0.0
            for i in 0..<n {
                let a = h0.run(s0.run(Double(l[done + i])))
                let b = h1.run(s1.run(Double(r[done + i])))
                sum += a * a + b * b
            }
            s0.flush(); s1.flush(); h0.flush(); h1.flush()
            shelf = (s0, s1); highPass = (h0, h1)
            subPower += sum
            subCount += n
            done += n
            if subCount >= subFrames { finishSubBlock() }
        }
        measuredFrames += frames
    }

    @inline(__always) private func truePeak(_ l: UnsafePointer<Float>, _ r: UnsafePointer<Float>, _ n: Int) {
        let taps = StereoLoudness.taps, phases = StereoLoudness.phases
        var pl = peakL, pr = peakR
        var idx = tpIndex
        // No point between samples can exceed the samples around it times the interpolator's
        // largest phase sum of |taps| (`tpReach`): a block that cannot raise either peak (both
        // sides, this block and the history) only keeps its newest samples as history.
        var sl: Float = 0, sr: Float = 0
        for i in 0..<n { sl = max(sl, abs(l[i])); sr = max(sr, abs(r[i])) }
        for k in 0..<taps { sl = max(sl, abs(tpHistory[k])); sr = max(sr, abs(tpHistory[taps + k])) }
        if sl * tpReach <= pl && sr * tpReach <= pr {
            for i in max(0, n - taps)..<n {
                let j = (idx + i) % taps
                tpHistory[j] = l[i]; tpHistory[taps + j] = r[i]
            }
            tpIndex = (idx + n) % taps
            return
        }
        for i in 0..<n {
            tpHistory[idx] = l[i]; tpHistory[taps + idx] = r[i]
            for p in 0..<phases {
                var a: Float = 0, b: Float = 0
                var j = idx
                for k in 0..<taps {
                    let h = tpFilter[p + phases * k]
                    a += h * tpHistory[j]; b += h * tpHistory[taps + j]
                    j = j == 0 ? taps - 1 : j - 1
                }
                pl = max(pl, abs(a)); pr = max(pr, abs(b))
            }
            pl = max(pl, abs(l[i])); pr = max(pr, abs(r[i]))
            idx = idx + 1 == taps ? 0 : idx + 1
        }
        tpIndex = idx
        peakL = pl; peakR = pr
    }

    private func average(_ count: Int) -> Double {
        let k = min(count, recentFilled)
        guard k > 0 else { return 0 }
        var s = 0.0
        for i in 1...k { s += recent[(recentIndex - i + 30) % 30] }
        return s / Double(count)
    }

    @inline(__always) private static func bin(_ l: Double) -> Int? {
        guard l >= binLow else { return nil }
        return min(binCount - 1, Int((l - binLow) / binStep))
    }

    private func finishSubBlock() {
        recent[recentIndex] = subPower / Double(subFrames)
        recentIndex = (recentIndex + 1) % 30
        recentFilled = min(recentFilled + 1, 30)
        subPower = 0; subCount = 0
        guard recentFilled >= 4 else { return }
        let m = average(4)
        momentary = StereoLoudness.lufs(m)
        maxMomentary = max(maxMomentary, momentary)
        shortTerm = StereoLoudness.lufs(average(min(recentFilled, 30)))
        if recentFilled >= 30 {
            maxShortTerm = max(maxShortTerm, shortTerm)
            let st = average(30)
            if let b = StereoLoudness.bin(Double(StereoLoudness.lufs(st))) { shortBins[b] += 1; shortPower[b] += st }
            range = loudnessRange()
        }
        if let b = StereoLoudness.bin(Double(momentary)) { gateBlocks[b] += 1; gatePower[b] += m }
        integrated = gated()
    }

    /// Integrated loudness: the blocks over −70 LUFS, then those within 10 LU of their mean.
    private func gated() -> Float {
        var count = 0, power = 0.0
        for i in 0..<StereoLoudness.binCount where gateBlocks[i] > 0 { count += gateBlocks[i]; power += gatePower[i] }
        guard count > 0 else { return LufsMeter.silent }
        let relative = Double(StereoLoudness.lufs(power / Double(count))) - 10
        var c2 = 0, p2 = 0.0
        for i in 0..<StereoLoudness.binCount where gateBlocks[i] > 0 {
            if StereoLoudness.binLow + (Double(i) + 0.5) * StereoLoudness.binStep >= relative { c2 += gateBlocks[i]; p2 += gatePower[i] }
        }
        return c2 > 0 ? StereoLoudness.lufs(p2 / Double(c2)) : LufsMeter.silent
    }

    /// Loudness range (EBU Tech 3342): short-term values within 20 LU of their power mean, the
    /// spread from the 10th to the 95th percentile.
    private func loudnessRange() -> Float {
        var count = 0, power = 0.0
        for i in 0..<StereoLoudness.binCount where shortBins[i] > 0 { count += shortBins[i]; power += shortPower[i] }
        guard count > 0 else { return 0 }
        let gate = Double(StereoLoudness.lufs(power / Double(count))) - 20
        let first = max(0, Int(((gate - StereoLoudness.binLow) / StereoLoudness.binStep).rounded(.up)))
        var kept = 0
        for i in first..<StereoLoudness.binCount { kept += shortBins[i] }
        guard kept > 1 else { return 0 }
        func percentile(_ p: Double) -> Double {
            let want = Int((p * Double(kept - 1)).rounded())
            var seen = 0
            for i in first..<StereoLoudness.binCount where shortBins[i] > 0 {
                seen += shortBins[i]
                if seen > want { return StereoLoudness.binLow + (Double(i) + 0.5) * StereoLoudness.binStep }
            }
            return StereoLoudness.binLow
        }
        return Float(max(0, percentile(0.95) - percentile(0.10)))
    }
}

final class LufsMeterDSP: KitEffectDSP {
    let loudness = StereoLoudness()
    private var rate = 48_000.0
    private var wasPlaying = false
    private var samplePeak: Float = LufsMeter.silent
    var latencySamples: Int { 0 }

    func prepare(sampleRate: Double, maximumFrames: Int) { rate = sampleRate; loudness.prepare(sampleRate: sampleRate) }
    func reset() { samplePeak = LufsMeter.silent }
    func take(_ object: AnyObject) { if object is LufsMeter.Reset { loudness.reset() } }

    func process(_ block: StereoBlock, _ v: KitValues) {
        let playing = ModuleClock.host?.playing ?? false
        if playing && !wasPlaying && v.on(LufsMeter.autoReset) { loudness.reset() }
        wasPlaying = playing
        if !v.on(LufsMeter.pause) { loudness.measure(block.left, block.right, frames: block.frames) }
        var p: Float = 0
        for i in 0..<block.frames { p = max(p, max(abs(block.left[i]), abs(block.right[i]))) }
        let db = p > 1e-6 ? 20 * log10f(p) : LufsMeter.silent
        samplePeak = max(db, samplePeak - 20 * Float(Double(block.frames) / rate))
    }

    var readout: Float { loudness.integrated }

    func meter(_ out: UnsafeMutablePointer<Float>) {
        let l = loudness
        out[LufsMeter.Meter.momentary] = l.momentary
        out[LufsMeter.Meter.shortTerm] = l.shortTerm
        out[LufsMeter.Meter.integrated] = l.integrated
        out[LufsMeter.Meter.range] = l.range
        out[LufsMeter.Meter.truePeakL] = l.peakL > 0 ? 20 * log10f(l.peakL) : LufsMeter.silent
        out[LufsMeter.Meter.truePeakR] = l.peakR > 0 ? 20 * log10f(l.peakR) : LufsMeter.silent
        out[LufsMeter.Meter.maxMomentary] = l.maxMomentary
        out[LufsMeter.Meter.maxShortTerm] = l.maxShortTerm
        out[LufsMeter.Meter.seconds] = Float(Double(l.measuredFrames) / max(rate, 1))
        out[LufsMeter.Meter.samplePeak] = samplePeak
    }
}
