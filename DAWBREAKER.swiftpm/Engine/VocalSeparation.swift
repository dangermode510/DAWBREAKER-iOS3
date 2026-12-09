// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import Accelerate

// MARK: - Vocal separation maths around the network (no Core ML here)
//
// Everything the vocal model (Engine/VocalSeparatorAI.swift) needs besides the network itself:
//   1. the song is cut into chunks (8 s, 352 800 samples) that start every chunk / overlap
//      samples, so with the default overlap of 8 every sample is separated eight times and the
//      results are averaged. The song is reflect-padded by chunk − step at both ends first (when it
//      is longer than twice that) and each chunk is weighted by a window with linear fades over a
//      tenth of the chunk (none at the song's first and last chunk);
//   2. per chunk and channel: STFT (2048, hop 441, periodic Hann, centred with reflect padding,
//      not normalised), 1025 bins × 801 frames;
//   3. every band's bins (`Bands`) are picked out, L then R, real then imaginary, as the model's
//      input [frames, picks · 2 · 2]; the model gives a complex mask for each pick;
//   4. each bin's masks are added up and divided by the number of bands that share it, the mix's
//      spectrum is multiplied by it, the DC bin is zeroed and the iSTFT gives the vocal;
//   5. INSTRUMENTAL = mix − vocal, sample for sample.
// It equals the training code's own separation (tools/vocalmodel/mirror.py checks the same plan in
// numpy around the real network); tools/vocalmodel/check.sh runs this file on Linux against a
// plain full-length version of the same steps.

enum VocalSplit {

    /// Chunk and STFT sizes. `fv4` is the model's; the Linux check also runs small ones.
    struct Geometry: Equatable {
        var chunk = 352_800
        var nfft = 2048
        var hop = 441
        static let fv4 = Geometry()
        var bins: Int { nfft / 2 + 1 }
        var frames: Int { chunk / hop + 1 }
    }

    static let sampleRate = 44100.0
    /// Settings › App › AI Models › Vocal Overlap. 8 by default: each sample is separated eight
    /// times. 16 is a little smoother and twice as slow; 2 is quick.
    static let overlapKey = "DAWBREAKER.App.vocalOverlap"
    static let overlapChoices = [2, 4, 8, 16]
    static let defaultOverlap = 8
    static func overlap(_ defaults: UserDefaults = .standard) -> Int {
        let v = defaults.object(forKey: overlapKey) as? Int ?? defaultOverlap
        return overlapChoices.contains(v) ? v : defaultOverlap
    }

    /// The periodic Hann window torch.hann_window uses.
    static func hann(_ n: Int) -> [Float] { (0..<n).map { 0.5 - 0.5 * cosf(2 * .pi * Float($0) / Float(n)) } }

    /// The chunk weights: linear fade in over the first tenth, out over the last (torch.linspace).
    static func chunkWindow(_ length: Int) -> [Float] {
        let fade = length / 10
        var w = [Float](repeating: 1, count: length)
        guard fade > 1 else { return w }
        for i in 0..<fade {
            let up = Float(i) / Float(fade - 1)
            w[i] = up
            w[length - 1 - i] = up
        }
        return w
    }

    /// Where chunks start: every chunk / overlap samples from 0 while inside `padded` samples.
    static func chunkStarts(padded: Int, chunk: Int, overlap: Int) -> [Int] {
        let step = chunk / max(overlap, 1)
        return Swift.stride(from: 0, to: max(padded, 1), by: step).map { $0 }
    }

    /// How far the song is reflect-padded at each end (0 when it is too short for it).
    static func lead(count: Int, chunk: Int, overlap: Int) -> Int {
        let border = chunk - chunk / max(overlap, 1)
        return count > 2 * border && border > 0 ? border : 0
    }

    /// numpy "reflect" index into `n` samples (the edge sample is not repeated).
    @inline(__always) static func reflectIndex(_ j: Int, _ n: Int) -> Int {
        guard n > 1 else { return 0 }
        let period = 2 * (n - 1)
        var k = ((j % period) + period) % period
        if k >= n { k = period - k }
        return k
    }

    /// The band picks: the bin of each pick (stereo doubles them) and how many bands share each bin.
    struct Bands: Equatable {
        var bin: [Int]
        var bandsPerBin: [Float]
        /// The model's metadata list ("0,0,1,…"), checked against `bins`.
        init?(_ list: String, bins: Int = Geometry.fv4.bins) {
            let b = list.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            guard !b.isEmpty, b.allSatisfy({ $0 >= 0 && $0 < bins }) else { return nil }
            bin = b
            var count = [Float](repeating: 0, count: bins)
            for k in b { count[k] += 1 }
            guard !count.contains(0) else { return nil }          // every bin must be in a band
            bandsPerBin = count
        }
        /// Floats per frame in the model's input and output.
        var width: Int { bin.count * 4 }
    }

    /// One chunk's model call: `input` is [frames × width] (frame-major); fills `mask` the same
    /// way and returns true, or false when the model can't run.
    typealias Predict = (_ input: UnsafePointer<Float>, _ mask: UnsafeMutablePointer<Float>) -> Bool

    /// Separates `count` frames into the vocal and the rest. `write` gets each finished stretch in
    /// order (vocal L, R, instrumental L, R, length). Nil when the model can't run; false when
    /// `keepGoing` says stop.
    static func run(left: UnsafePointer<Float>, right: UnsafePointer<Float>, count: Int,
                    geometry g: Geometry = .fv4, overlap: Int, bands: Bands, predict: Predict,
                    write: (UnsafePointer<Float>, UnsafePointer<Float>, UnsafePointer<Float>, UnsafePointer<Float>, Int) -> Void,
                    progress: (Double) -> Void = { _ in }, keepGoing: () -> Bool = { true }) -> Bool? {
        guard count > 0 else { return true }
        let C = g.chunk, step = C / max(overlap, 1), nfft = g.nfft, hop = g.hop, bins = g.bins, frames = g.frames
        let half = nfft / 2
        let lead = lead(count: count, chunk: C, overlap: overlap)
        let total = count + 2 * lead
        let starts = chunkStarts(padded: total, chunk: C, overlap: overlap)
        let fade = C / 10
        let weight = chunkWindow(C)
        let window = hann(nfft)
        let width = bands.width
        let fft = RealFFT(size: nfft)

        // iSTFT window² envelope over the centred frames.
        let olaLength = nfft + hop * (frames - 1)
        var envelope = [Float](repeating: 0, count: olaLength)
        for t in 0..<frames { for i in 0..<nfft { envelope[t * hop + i] += window[i] * window[i] } }

        var input = [Float](repeating: 0, count: frames * width)
        var mask = [Float](repeating: 0, count: frames * width)
        // Rolling overlap-add from `base` (padded positions before it are written).
        var acc = [[Float]](repeating: [Float](repeating: 0, count: C), count: 2)
        var sumWeight = [Float](repeating: 0, count: C)
        var base = 0

        var part = [[Float]](repeating: [Float](repeating: 0, count: C), count: 2)
        var specRe = [[Float]](repeating: [Float](repeating: 0, count: bins * frames), count: 2)   // [c][k * frames + t]
        var specIm = specRe, maskRe = specRe, maskIm = specRe
        var re = [Float](repeating: 0, count: half), im = [Float](repeating: 0, count: half)
        var frame = [Float](repeating: 0, count: nfft), y = [Float](repeating: 0, count: nfft)
        var ola = [Float](repeating: 0, count: olaLength)
        var vocal = [[Float]](repeating: [Float](repeating: 0, count: C), count: 2)
        var outV = [[Float]](repeating: [Float](repeating: 0, count: step), count: 2), outI = outV

        for (n, start) in starts.enumerated() {
            guard keepGoing() else { return false }
            let length = min(total - start, C)
            // The chunk from the padded song; a short last one is reflect-padded (zero-padded
            // when it is under half a chunk).
            for j in 0..<length {
                let o = reflectIndex(start + j - lead, count)
                part[0][j] = left[o]; part[1][j] = right[o]
            }
            for c in 0..<2 {
                for j in length..<C { part[c][j] = length > C / 2 ? part[c][reflectIndex(j, length)] : 0 }
            }

            // STFT: centred, reflect-padded by nfft / 2.
            for c in 0..<2 {
                for t in 0..<frames {
                    let s0 = t * hop - half
                    for i in 0..<nfft { frame[i] = part[c][reflectIndex(s0 + i, C)] * window[i] }
                    re.withUnsafeMutableBufferPointer { rp in
                        im.withUnsafeMutableBufferPointer { ip in
                            frame.withUnsafeBufferPointer { fp in fft.forward(fp.baseAddress!, realp: rp.baseAddress!, imagp: ip.baseAddress!) }
                        }
                    }
                    // vDSP's forward is 2 × the DFT; imag[0] holds the Nyquist bin's real part.
                    for k in 0..<half {
                        specRe[c][k * frames + t] = re[k] * 0.5
                        specIm[c][k * frames + t] = k == 0 ? 0 : im[k] * 0.5
                    }
                    specRe[c][half * frames + t] = im[0] * 0.5
                    specIm[c][half * frames + t] = 0
                }
            }

            // The model's input: each pick's bin, L then R, real then imaginary.
            for t in 0..<frames {
                let row = t * width
                for (p, k) in bands.bin.enumerated() {
                    for c in 0..<2 {
                        let col = row + (p * 2 + c) * 2
                        input[col] = specRe[c][k * frames + t]
                        input[col + 1] = specIm[c][k * frames + t]
                    }
                }
            }
            let ran = input.withUnsafeBufferPointer { i in mask.withUnsafeMutableBufferPointer { m in predict(i.baseAddress!, m.baseAddress!) } }
            guard ran else { return nil }

            // Each bin's masks added up (then divided by the bands sharing it, below).
            for c in 0..<2 {
                maskRe[c].withUnsafeMutableBufferPointer { $0.update(repeating: 0) }
                maskIm[c].withUnsafeMutableBufferPointer { $0.update(repeating: 0) }
            }
            for t in 0..<frames {
                let row = t * width
                for (p, k) in bands.bin.enumerated() {
                    for c in 0..<2 {
                        let col = row + (p * 2 + c) * 2
                        maskRe[c][k * frames + t] += mask[col]
                        maskIm[c][k * frames + t] += mask[col + 1]
                    }
                }
            }

            // Vocal = iSTFT(mix spectrum × averaged mask), DC zeroed.
            for c in 0..<2 {
                ola.withUnsafeMutableBufferPointer { $0.update(repeating: 0) }
                for t in 0..<frames {
                    re[0] = 0; im[0] = 0
                    for k in 1..<bins {
                        let i = k * frames + t
                        let d = bands.bandsPerBin[k]
                        let mR = maskRe[c][i] / d, mI = maskIm[c][i] / d
                        let sR = specRe[c][i], sI = specIm[c][i]
                        // Packed for vDSP's inverse (its input is 2 × the spectrum); Nyquist in imag[0].
                        if k < half { re[k] = 2 * (sR * mR - sI * mI); im[k] = 2 * (sR * mI + sI * mR) } else { im[0] = 2 * (sR * mR - sI * mI) }
                    }
                    re.withUnsafeMutableBufferPointer { rp in
                        im.withUnsafeMutableBufferPointer { ip in
                            y.withUnsafeMutableBufferPointer { yp in fft.inverse(realp: rp.baseAddress!, imagp: ip.baseAddress!, output: yp.baseAddress!) }
                        }
                    }
                    let f0 = t * hop
                    for i in 0..<nfft { ola[f0 + i] += y[i] * window[i] }
                }
                for j in 0..<C {
                    let e = envelope[half + j]
                    vocal[c][j] = e > 1e-11 ? ola[half + j] / e : 0
                }
            }

            // Weighted overlap-add; the song's first and last chunks keep full weight at that end.
            let first = start == 0, last = start + step >= total
            for j in 0..<length {
                var w = weight[j]
                if first && j < fade { w = 1 }
                if last && j >= C - fade { w = 1 }
                acc[0][start - base + j] += vocal[0][j] * w
                acc[1][start - base + j] += vocal[1][j] * w
                sumWeight[start - base + j] += w
            }

            // Everything before the next chunk is final: write the part inside the song.
            let next = last ? total : start + step
            let from = max(base, lead), to = min(next, lead + count)
            var j0 = from
            while j0 < to {
                let k = min(step, to - j0)
                for j in 0..<k {
                    let a = j0 - base + j
                    let sw = sumWeight[a] > 0 ? sumWeight[a] : 1
                    let o = j0 - lead + j
                    outV[0][j] = acc[0][a] / sw; outV[1][j] = acc[1][a] / sw
                    outI[0][j] = left[o] - outV[0][j]; outI[1][j] = right[o] - outV[1][j]
                }
                write(outV[0], outV[1], outI[0], outI[1], k)
                j0 += k
            }
            if !last {
                let finished = next - base, keep = C - finished
                for c in 0..<2 {
                    acc[c].withUnsafeMutableBufferPointer { b in
                        b.baseAddress!.update(from: b.baseAddress! + finished, count: keep)
                        (b.baseAddress! + keep).update(repeating: 0, count: finished)
                    }
                }
                sumWeight.withUnsafeMutableBufferPointer { b in
                    b.baseAddress!.update(from: b.baseAddress! + finished, count: keep)
                    (b.baseAddress! + keep).update(repeating: 0, count: finished)
                }
                base = next
            }
            progress(Double(n + 1) / Double(starts.count))
        }
        return true
    }
}
