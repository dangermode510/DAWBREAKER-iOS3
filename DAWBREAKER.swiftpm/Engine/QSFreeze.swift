// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Q-Sampler Freeze loop
//
// Freeze holds a sound at the loop end for as long as the key is down, with no loop to hear: the
// voice plays the sample up to LOOP START, melts from the sample into the frozen sound across
// the loop (LOOP START → LOOP END) and then plays only the frozen sound.
//
// The frozen sound is a spectrum resynthesised without end (overlap-add of inverse FFTs, hop a
// quarter of the frame). Its tone is the loop's average spectrum, at the level of the audio
// at LOOP END. Every steady partial (its frequency read from three frames before LOOP END)
// keeps turning at its own true frequency, with the bins around it locked to it, so a held
// note or an 808 tail stays one clean, steady tone. Bins with no steady frequency (breath,
// noise) get a new random phase every hop, so they keep moving like noise does. Nothing is
// ever read twice, so nothing repeats. The stream starts phase-aligned with the audio at
// LOOP END, which keeps the melt free of dips.
//
// Main thread: `QSFreezePrint` (the analysis, read-only once made, carried by `QSRuntime`)
// and `QSFreezeVoices` (each voice's synthesis state, written only by the audio thread).
// Audio thread: `QSFreezeVoices.read`, one inverse FFT per channel per hop (none for a mono
// sample's second channel), no allocation.

enum QSFreeze {
    /// The FFT frame for the engine's rate: about 85 ms, fine enough to hold an 808's
    /// fundamental apart from its neighbours.
    static func size(rate: Double) -> Int { rate <= 50_000 ? 4096 : rate <= 100_000 ? 8192 : 16_384 }

    /// The inverse FFTs, one per size, shared by every sampler (vDSP setups are read-only).
    static let ffts: [RealFFT] = [RealFFT(size: 4096), RealFFT(size: 8192), RealFFT(size: 16_384)]
    @inline(__always) static func fft(_ n: Int) -> RealFFT? {
        n == 4096 ? ffts[0] : n == 8192 ? ffts[1] : n == 16_384 ? ffts[2] : nil
    }

    /// A phase step's two frequency readings agree within this (radians): a steady partial.
    static let steadyTolerance = 1.0

    /// Where Freeze starts when the loop still covers the whole sound (main thread, on picking
    /// Freeze): LOOP END on the last moment the sound is still within 6 dB of its loudest
    /// (after the attack, before the tail dies), LOOP START 80 ms before it (not before the
    /// loudest moment). Fractions of the buffer; nil when the region is silent or too short.
    static func autoLoop(_ buffer: ClipBuffer, start: Double, end: Double, rate: Double) -> (Double, Double)? {
        let n = buffer.frames
        let s = min(max(Int(start * Double(n)), 0), n), e = min(max(Int(end * Double(n)), s), n)
        let w = max(Int(rate * 0.01), 16)                    // 10 ms windows
        let count = (e - s) / w
        guard count >= 4 else { return nil }
        var rms = [Double](repeating: 0, count: count)
        for i in 0..<count {
            var sum = 0.0
            for j in (s + i * w)..<(s + (i + 1) * w) {
                let m = Double(buffer.left[j] + buffer.right[j]) * 0.5
                sum += m * m
            }
            rms[i] = sqrt(sum / Double(w))
        }
        guard let peak = rms.indices.max(by: { rms[$0] < rms[$1] }), rms[peak] > 1e-5 else { return nil }
        var last = peak
        for i in peak..<count where rms[i] >= rms[peak] * 0.5 { last = i }
        let freezeAt = min(s + (last + 1) * w, e - 1)
        let meltFrom = max(freezeAt - Int(rate * 0.08), s + peak * w, s)
        guard freezeAt - meltFrom >= 2 else { return nil }
        return (Double(meltFrom) / Double(n), Double(freezeAt) / Double(n))
    }
}

/// What a Freeze analysis depends on: a change makes a new one (main thread).
struct QSFreezeKey: Equatable {
    var loopStart: Int, loopEnd: Int, reverse: Bool, rate: Double

    init(_ p: QSParams, rate: Double) {
        loopStart = p.loopStartFrame; loopEnd = p.loopEndFrame; reverse = p.reverse; self.rate = rate
    }

    /// The analysis of `buffer`'s loop with a frozen stream for every voice slot.
    func voices(_ buffer: ClipBuffer) -> QSFreezeVoices? {
        QSFreezePrint(buffer: buffer, loopStart: loopStart, loopEnd: loopEnd, reverse: reverse, rate: rate)
            .map { QSFreezeVoices(print: $0, slots: QuickSamplerEngine.voiceSlots) }
    }
}

/// The analysed loop (main thread, read-only once made). Positions are in "travel" frames: the
/// buffer's frames forward, negated frames when the sample plays in reverse, so the voice
/// always moves up through them and the melt runs from `meltStart` to `point`.
final class QSFreezePrint {
    let n: Int, hop: Int, bins: Int
    let reverse: Bool
    /// Both channels the same: one is synthesised and played on both.
    let mono: Bool
    /// Travel frames: the melt starts at `meltStart` and the frozen sound is all from `point`.
    let meltStart: Int, point: Int
    /// The synthesis state at `startFrame` (see `QSFreezeVoices.seek`): per channel (L at 0,
    /// R at `bins`) each bin's phasor, and per bin the turn it makes per hop and whether it is
    /// noise (a random turn per hop instead).
    let zRe: UnsafeMutablePointer<Float>, zIm: UnsafeMutablePointer<Float>
    let turnRe: UnsafeMutablePointer<Float>, turnIm: UnsafeMutablePointer<Float>
    let noise: UnsafeMutablePointer<Bool>
    /// Each phasor's size (same layout as `zRe`).
    let size: UnsafeMutablePointer<Float>
    /// The frame `zRe` / `zIm` stand at: frame m covers travel frames `point − n + m·hop ..< point + m·hop`.
    let startFrame: Int
    /// Periodic Hann over the frame, scaled so the overlap-add of four puts the level back (÷ 1.5).
    let window: UnsafeMutablePointer<Float>

    /// Reads `buffer` around the loop (fractions of it, as the patch has them). The audio before
    /// the sample starts or after it ends reads as silence.
    init?(buffer: ClipBuffer, loopStart: Int, loopEnd: Int, reverse: Bool, rate: Double) {
        let n = QSFreeze.size(rate: rate)
        guard let fft = QSFreeze.fft(n), loopEnd - loopStart >= 2, buffer.frames > 1 else { return nil }
        let hop = n / 4, bins = n / 2
        self.n = n; self.hop = hop; self.bins = bins
        self.reverse = reverse
        point = reverse ? -loopStart : loopEnd
        meltStart = point - (loopEnd - loopStart)
        let frames = buffer.frames
        let L = buffer.left, R = buffer.right
        var same = L == R
        if !same {
            same = true
            let lo = max(min(loopStart, loopEnd) - 3 * n, 0), hi = min(max(loopStart, loopEnd) + n, frames)
            for i in lo..<hi where L[i] != R[i] { same = false; break }
        }
        mono = same
        // The sample in travel frames.
        func sample(_ ch: UnsafeMutablePointer<Float>, _ t: Int) -> Float {
            let i = reverse ? -t : t
            return i >= 0 && i < frames ? ch[i] : 0
        }
        window = .allocate(capacity: n)
        let hann = (0..<n).map { 0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(n)) }
        for j in 0..<n { window[j] = Float(hann[j] / 1.5) }

        // One analysis frame (ending at travel frame `end`) of a channel: magnitude and phase per bin.
        var frame = [Float](repeating: 0, count: n)
        var re = [Float](repeating: 0, count: bins), im = [Float](repeating: 0, count: bins)
        func analyse(_ ch: UnsafeMutablePointer<Float>?, end: Int) -> (mag: [Double], phase: [Double]) {
            for j in 0..<n {
                let t = end - n + j
                let x = ch.map { sample($0, t) } ?? (sample(L, t) + sample(R, t)) * 0.5
                frame[j] = x * Float(hann[j])
            }
            frame.withUnsafeBufferPointer { f in
                re.withUnsafeMutableBufferPointer { r in
                    im.withUnsafeMutableBufferPointer { i in fft.forward(f.baseAddress!, realp: r.baseAddress!, imagp: i.baseAddress!) }
                }
            }
            var mag = [Double](repeating: 0, count: bins), phase = [Double](repeating: 0, count: bins)
            for k in 1..<bins {
                mag[k] = (Double(re[k]) * Double(re[k]) + Double(im[k]) * Double(im[k])).squareRoot()
                phase[k] = atan2(Double(im[k]), Double(re[k]))
            }
            return (mag, phase)
        }
        func wrap(_ x: Double) -> Double { x - 2 * Double.pi * (x / (2 * Double.pi)).rounded() }

        // Frequencies from the mid of three frames a hop apart ending at the freeze point.
        let b = analyse(nil, end: point), a = analyse(nil, end: point - hop), c = analyse(nil, end: point - 2 * hop)
        let peakFloor = (b.mag.max() ?? 0) * 1e-5
        var turn = [Double](repeating: 0, count: bins)       // radians per hop
        var isNoise = [Bool](repeating: true, count: bins)
        var peaks: [Int] = []
        for k in 2..<(bins - 2) where b.mag[k] > peakFloor && b.mag[k] >= b.mag[k - 1] && b.mag[k] > b.mag[k + 1]
            && b.mag[k] >= b.mag[k - 2] && b.mag[k] > b.mag[k + 2] { peaks.append(k) }
        // Each bin follows its peak: the region runs to the lowest bin between two peaks.
        var lower = 1
        for (pi, k) in peaks.enumerated() {
            var upper = bins - 1
            if pi + 1 < peaks.count {
                let next = peaks[pi + 1]
                upper = (k..<next).min(by: { b.mag[$0] < b.mag[$1] }) ?? next
            }
            let expected = 2 * Double.pi * Double(k) * Double(hop) / Double(n)
            let dev = wrap(b.phase[k] - a.phase[k] - expected)
            let devBefore = wrap(a.phase[k] - c.phase[k] - expected)
            let steady = abs(wrap(dev - devBefore)) < QSFreeze.steadyTolerance
            for j in lower...min(upper, bins - 1) { turn[j] = expected + dev; isNoise[j] = !steady }
            lower = min(upper + 1, bins - 1)
        }

        // Tone: the loop's average power per bin (up to 16 frames across it), brought to the
        // energy of the frame at the freeze point; phase: the frame at the freeze point.
        let length = point - meltStart
        let count = length > n ? min(16, (length - n) / hop + 1) : 1
        let step = count > 1 ? (length - n) / (count - 1) : 0
        startFrame = QSFreezePrint.firstFrame(reading: meltStart, point: point, n: n, hop: hop)
        zRe = .allocate(capacity: 2 * bins); zIm = .allocate(capacity: 2 * bins)
        zRe.initialize(repeating: 0, count: 2 * bins); zIm.initialize(repeating: 0, count: 2 * bins)
        for (ci, ch) in [L, R].enumerated() where ci == 0 || !mono {
            let last = analyse(ch, end: point)
            var power = [Double](repeating: 0, count: bins)
            for f in 0..<count {
                let m = f == 0 ? last.mag : analyse(ch, end: point - f * step).mag
                for k in 1..<bins { power[k] += m[k] * m[k] }
            }
            let target = last.mag.reduce(0) { $0 + $1 * $1 }, total = power.reduce(0, +)
            let scale = total > 0 ? (target / total).squareRoot() : 0
            for k in 1..<bins {
                let mag = power[k].squareRoot() * scale
                let phase = last.phase[k] + Double(startFrame) * turn[k]
                zRe[ci * bins + k] = Float(mag * cos(phase)); zIm[ci * bins + k] = Float(mag * sin(phase))
            }
        }
        size = .allocate(capacity: 2 * bins)
        for i in 0..<(2 * bins) { size[i] = (zRe[i] * zRe[i] + zIm[i] * zIm[i]).squareRoot() }
        turnRe = .allocate(capacity: bins); turnIm = .allocate(capacity: bins)
        noise = .allocate(capacity: bins)
        for k in 0..<bins {
            turnRe[k] = Float(cos(turn[k])); turnIm[k] = Float(sin(turn[k])); noise[k] = k > 0 && isNoise[k]
        }
        turnRe[0] = 1; turnIm[0] = 0
    }

    deinit {
        zRe.deallocate(); zIm.deallocate(); turnRe.deallocate(); turnIm.deallocate()
        noise.deallocate(); size.deallocate(); window.deallocate()
    }

    /// Travel frame where frame `m` starts (it covers `n` frames from there).
    @inline(__always) func frameStart(_ m: Int) -> Int { point - n + m * hop }
    /// The first frame of a stream that can be read from travel frame `t` on: three frames
    /// before the one whose first whole hop starts at or before `t − 2` (Hermite reads one back).
    @inline(__always) func firstFrame(reading t: Int) -> Int {
        QSFreezePrint.firstFrame(reading: t, point: point, n: n, hop: hop)
    }
    @inline(__always) static func firstFrame(reading t: Int, point: Int, n: Int, hop: Int) -> Int {
        Int((Double(t - 2 - point + n) / Double(hop)).rounded(.down)) - 3
    }

    /// Travel frame of buffer position `pos`.
    @inline(__always) func travel(_ pos: Double) -> Double { reverse ? -pos : pos }
}

/// Each voice's frozen stream (made with the print on the main thread; only the audio thread
/// writes it). Memory is mapped on demand, so voices that never freeze cost nothing.
final class QSFreezeVoices {
    let print: QSFreezePrint
    let slots: Int
    private let n: Int, bins: Int, hop: Int
    private let stride: Int
    private let memory: UnsafeMutablePointer<Float>
    private let count: Int
    // Per slot: the phasors (2 × bins re, 2 × bins im), the overlap-add (2 × n), the played
    // stream (2 × n ring, a power of two). Bookkeeping per slot in plain arrays sized once.
    private var frame: [Int]          // frame the phasors stand at (next to add)
    private var made: [Int]           // travel frames below this are in the ring
    private var ready: [Bool]
    private var seed: [UInt32]
    // Scratch for one inverse FFT.
    private let scratchRe: UnsafeMutablePointer<Float>, scratchIm: UnsafeMutablePointer<Float>
    private let scratchOut: UnsafeMutablePointer<Float>
    /// 256 unit turns for the noise bins.
    private let randomRe: UnsafeMutablePointer<Float>, randomIm: UnsafeMutablePointer<Float>

    init(print: QSFreezePrint, slots: Int) {
        self.print = print
        self.slots = slots
        n = print.n; bins = print.bins; hop = print.hop
        stride = 4 * bins + 4 * n
        count = stride * slots
        memory = LazyZeroFloats.allocate(count)
        frame = [Int](repeating: 0, count: slots)
        made = [Int](repeating: 0, count: slots)
        ready = [Bool](repeating: false, count: slots)
        seed = (0..<slots).map { UInt32(truncatingIfNeeded: 0x9E37_79B9 &+ $0 &* 0x85EB_CA6B) }
        scratchRe = .allocate(capacity: n); scratchIm = .allocate(capacity: n); scratchOut = .allocate(capacity: n)
        randomRe = .allocate(capacity: 256); randomIm = .allocate(capacity: 256)
        for i in 0..<256 {
            let a = 2 * Double.pi * Double(i) / 256
            randomRe[i] = Float(cos(a)); randomIm[i] = Float(sin(a))
        }
    }

    deinit {
        LazyZeroFloats.free(memory, count)
        scratchRe.deallocate(); scratchIm.deallocate(); scratchOut.deallocate()
        randomRe.deallocate(); randomIm.deallocate()
    }

    /// Audio thread: the voice in `slot` starts (or restarts) its stream.
    @inline(__always) func reset(_ slot: Int) { if slot < slots { ready[slot] = false } }

    /// Audio thread: the frozen sound at travel frame `t` for the voice in `slot` (4-point
    /// Hermite, as the sample is read). Makes hops as the voice reaches them.
    @inline(__always) func read(_ slot: Int, at t: Double) -> (Float, Float) {
        guard slot < slots else { return (0, 0) }
        let i0 = Int(t.rounded(.down))
        if !ready[slot] || i0 - 1 < made[slot] - n || i0 + 2 >= made[slot] + n { seek(slot, to: i0) }
        while made[slot] <= i0 + 2 { makeHop(slot) }
        let base = memory + slot * stride
        let ringL = base + 4 * bins + 2 * n, ringR = ringL + n
        let mask = n - 1
        let frac = Float(t - Double(i0))
        let l = QSHermite.at(ringL[(i0 - 1) & mask], ringL[i0 & mask], ringL[(i0 + 1) & mask], ringL[(i0 + 2) & mask], frac)
        if print.mono { return (l, l) }
        let r = QSHermite.at(ringR[(i0 - 1) & mask], ringR[i0 & mask], ringR[(i0 + 1) & mask], ringR[(i0 + 2) & mask], frac)
        return (l, r)
    }

    /// Puts the voice's stream where travel frame `t` can be read: from the print's own start
    /// when `t` is at the melt (the usual case), else turned on to the frame `t` needs (the
    /// phasors only, no FFT), then three frames into the overlap-add to fill it.
    private func seek(_ slot: Int, to t: Int) {
        let p = print
        let base = memory + slot * stride
        let zRe = base, zIm = base + 2 * bins, acc = base + 4 * bins
        let channels = p.mono ? 1 : 2
        for c in 0..<channels {
            (zRe + c * bins).update(from: p.zRe + c * bins, count: bins)
            (zIm + c * bins).update(from: p.zIm + c * bins, count: bins)
        }
        acc.update(repeating: 0, count: 2 * n)
        frame[slot] = 0
        ready[slot] = true
        var m = p.startFrame
        let wanted = p.firstFrame(reading: t)
        while m < wanted { turn(slot, channels: channels); m += 1 }
        // Frames m … m + 2 go in with their first hops thrown away (not yet whole); the next
        // hop, frame m + 3's, finishes travel frames from its start on.
        for _ in 0..<3 { addFrame(slot, channels: channels); shift(slot, channels: channels, keep: false) }
        made[slot] = p.frameStart(m + 3)
    }

    /// One hop: the next frame goes into the overlap-add, whose first hop is now whole and
    /// goes to the ring.
    private func makeHop(_ slot: Int) {
        let channels = print.mono ? 1 : 2
        addFrame(slot, channels: channels)
        shift(slot, channels: channels, keep: true)
        made[slot] += hop
    }

    /// The overlap-add moves on a hop; `keep`: its first hop goes to the ring at `made`.
    @inline(__always) private func shift(_ slot: Int, channels: Int, keep: Bool) {
        let base = memory + slot * stride
        let acc = base + 4 * bins, ring = acc + 2 * n
        let mask = n - 1, first = made[slot]
        for c in 0..<channels {
            let a = acc + c * n
            if keep {
                let r = ring + c * n
                for j in 0..<hop { r[(first + j) & mask] = a[j] }
            }
            a.update(from: a + hop, count: n - hop)
            (a + n - hop).update(repeating: 0, count: hop)
        }
    }

    /// Adds the phasors' frame (inverse FFT × window) into the overlap-add, then turns them on a hop.
    private func addFrame(_ slot: Int, channels: Int) {
        guard let fft = QSFreeze.fft(n) else { return }
        let base = memory + slot * stride
        let zRe = base, zIm = base + 2 * bins, acc = base + 4 * bins
        let w = print.window
        for c in 0..<channels {
            scratchRe.update(from: zRe + c * bins, count: bins)
            scratchIm.update(from: zIm + c * bins, count: bins)
            scratchRe[0] = 0; scratchIm[0] = 0             // no DC, no Nyquist
            fft.inverse(realp: scratchRe, imagp: scratchIm, output: scratchOut)
            let a = acc + c * n
            for j in 0..<n { a[j] += scratchOut[j] * w[j] }
        }
        turn(slot, channels: channels)
        frame[slot] += 1
        if frame[slot] & 1023 == 0 { renormalise(slot, channels: channels) }
    }

    /// Float turns drift the phasors' size by about 1e-7 a hop: every 1,024 hops (about 20 s)
    /// each is set back to the print's size, so a held note never changes level.
    private func renormalise(_ slot: Int, channels: Int) {
        let base = memory + slot * stride
        let zRe = base, zIm = base + 2 * bins
        for i in 0..<(channels * bins) {
            let size = (zRe[i] * zRe[i] + zIm[i] * zIm[i]).squareRoot()
            guard size > 0 else { continue }
            let k = print.size[i] / size
            zRe[i] *= k; zIm[i] *= k
        }
    }

    /// Every bin turns on a hop: a steady one by its peak's frequency, noise by a random turn
    /// (the same for both channels, so the stereo image holds).
    @inline(__always) private func turn(_ slot: Int, channels: Int) {
        let p = print
        let base = memory + slot * stride
        let zRe = base, zIm = base + 2 * bins
        var s = seed[slot]
        for k in 1..<bins {
            var cr: Float, ci: Float
            if p.noise[k] {
                s = s &* 1_664_525 &+ 1_013_904_223
                let r = Int(s >> 24)
                cr = randomRe[r]; ci = randomIm[r]
            } else {
                cr = p.turnRe[k]; ci = p.turnIm[k]
            }
            for c in 0..<channels {
                let i = c * bins + k
                let x = zRe[i], y = zIm[i]
                zRe[i] = x * cr - y * ci
                zIm[i] = x * ci + y * cr
            }
        }
        seed[slot] = s
    }
}

/// 4-point Hermite read between samples (the sampler's voices and the frozen stream).
enum QSHermite {
    @inline(__always) static func at(_ xm: Float, _ x0: Float, _ x1: Float, _ x2: Float, _ t: Float) -> Float {
        let c = (x1 - xm) * 0.5
        let v = x0 - x1
        let w = c + v
        let a = w + v + (x2 - x0) * 0.5
        let b = w + a
        return ((a * t - b) * t + c) * t + x0
    }
}
