// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import Accelerate
import CoreML

// MARK: - AI stem separation (HTDemucs 6-stem, on the Neural Engine)
//
// HTDemucs (Rouard, Massa & Défossez, ICASSP 2023; MIT licence, Copyright Meta Platforms) is a
// hybrid transformer: one branch works on the spectrogram, one on the waveform, and a cross-
// attention transformer joins them. The 6-stem model (htdemucs_6s, signature 5c90dfd2) gives
// DRUMS, BASS, OTHER, VOCALS, GUITAR and PIANO.
//
// Core ML has no complex STFT, so the network is converted without its STFT / iSTFT
// (tools/demucs/: core.py, convert.py) and those run here with vDSP:
//   1. the clip is decoded at 44.1 kHz and normalised by its mono mean / std (separate.py);
//   2. it is cut into segments the model's length (7.8 s), 25 % overlap, triangle cross-fade
//      weights (apply.py), each segment taking real audio either side when it is short;
//   3. per segment: reflect padding, STFT (4096, hop 1024, periodic Hann, ×1/√4096), bins
//      0 … 2047 and frames 2 … 2+le as channels L re / L im / R re / R im (HTDemucs._spec,
//      _magnitude); the model gives each source's spectrogram and its waveform branch;
//   4. each source = iSTFT of its spectrogram (HTDemucs._ispec) + its waveform branch;
//   5. the segments are overlap-added, de-normalised and streamed to one WAV per output.
// This algorithm, written in numpy (tools/demucs/mirror.py), equals Demucs' own apply_model to
// 4e-7 of full scale. Background queue only. The model files are Resources/AIModels/HTDemucs6.*;
// without them (or with AI Models off) the signal-processing splitter runs.

enum DemucsStems {

    static let loader = AIModelLoader(name: "HTDemucs6", specExtension: "dmmodel", weightsExtension: "dmweights",
                                      version: "htdemucs6s-5c90dfd2-v1")
    /// The same model on the CPU only: a segment is re-run there if the Neural Engine's FP16
    /// maths ever overflows (non-finite output).
    static let cpuLoader = AIModelLoader(name: "HTDemucs6", specExtension: "dmmodel", weightsExtension: "dmweights",
                                         version: "htdemucs6s-5c90dfd2-v1")
    /// Settings › App › AI Models › Use AI Models (on unless switched off). Off, Stem
    /// Separation and KARATE SAMPLER use the signal-processing splitter.
    static let enabledKey = "DAWBREAKER.App.useAIModels"
    static var enabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
    static let sampleRate = 44100.0
    static let nfft = 4096
    static let hop = 1024
    static let bins = nfft / 2

    /// The model's sources (upper case) and its segment length in samples.
    struct Layout: Equatable {
        var sources: [String]
        var segment: Int
    }

    static func layout(_ model: MLModel) -> Layout? {
        guard let mix = model.modelDescription.inputDescriptionsByName["mix"]?.multiArrayConstraint,
              mix.shape.count == 3 else { return nil }
        let meta = model.modelDescription.metadata[MLModelMetadataKey.creatorDefinedKey] as? [String: String]
        let names = (meta?["sources"] ?? "drums,bass,other,vocals,guitar,piano")
            .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).uppercased() }
        return Layout(sources: names, segment: mix.shape[2].intValue)
    }

    /// Can the AI split run (switched on and the model loads)? Loads the model.
    static var available: Bool { DemucsStems.enabled && loader.model() != nil }

    /// The periodic Hann window torch.hann_window(4096) uses.
    static let window: [Float] = (0..<nfft).map { 0.5 - 0.5 * cosf(2 * .pi * Float($0) / Float(nfft)) }

    /// numpy / torch "reflect" padding (the edge sample is not repeated).
    static func reflect(_ x: [Float], left a: Int, right b: Int) -> [Float] {
        let n = x.count
        guard n > 1 else { return [Float](repeating: x.first ?? 0, count: n + a + b) }
        var out = [Float](repeating: 0, count: n + a + b)
        for i in 0..<out.count {
            var j = i - a
            let period = 2 * (n - 1)
            j = ((j % period) + period) % period
            if j >= n { j = period - j }
            out[i] = x[j]
        }
        return out
    }

    /// Triangle cross-fade weights over a segment (apply.py), peak 1.
    static func crossfade(_ length: Int) -> [Float] {
        let h = length / 2
        let peak = Float(max(h, length - h))
        return (0..<length).map { i in Float(i < h ? i + 1 : length - i) / peak }
    }

    /// Separates `count` frames (44.1 kHz) into one WAV per output at `urls`; each output is the
    /// sum of the model's sources named in it (e.g. ["VOCALS"], or the five others for an
    /// instrumental). Nil when the model can't run (the caller uses the DSP splitter); false
    /// when a file can't be written, the model fails part-way or `keepGoing` says stop. `keepGoing`
    /// is asked before each segment (automatic analysis pauses there while the song plays).
    static func separate(left: UnsafePointer<Float>, right: UnsafePointer<Float>, count: Int,
                         outputs: [[String]], to urls: [URL], progress: (Double) -> Void = { _ in },
                         keepGoing: () -> Bool = { true }) -> Bool? {
        guard DemucsStems.enabled, let model = loader.model(), let lay = layout(model) else { return nil }
        guard count > 0, !outputs.isEmpty, urls.count == outputs.count else { return false }
        let picks: [[Int]] = outputs.map { names in names.compactMap { lay.sources.firstIndex(of: $0) } }
        guard picks.allSatisfy({ !$0.isEmpty }) else { return nil }          // a stem this model lacks
        let writers = urls.compactMap { RecordingWriter(url: $0, sampleRate: sampleRate, startFrame: 0) }
        guard writers.count == outputs.count else { return false }
        defer { writers.forEach { $0.finish() } }

        let L = lay.segment, S = lay.sources.count
        let le = Int(ceil(Double(L) / Double(hop)))
        let pad = hop / 2 * 3
        let stride = Int(0.75 * Double(L))
        let weight = crossfade(L)
        let fft = RealFFT(size: nfft)
        let scale = 1 / sqrtf(Float(nfft))

        // separate.py: normalise by the mono mix's mean and (unbiased) std.
        var mean: Double = 0
        for i in 0..<count { mean += Double(left[i] + right[i]) * 0.5 }
        mean /= Double(count)
        var varSum: Double = 0
        for i in 0..<count { let d = Double(left[i] + right[i]) * 0.5 - mean; varSum += d * d }
        let std = max(1e-8, sqrt(varSum / Double(max(count - 1, 1))))
        let fMean = Float(mean), fStd = Float(std)

        // iSTFT: the window² envelope over every frame (le + 4 of them), and where our samples start.
        let frames = le + 4
        let olaLength = nfft + hop * (frames - 1)
        var envelope = [Float](repeating: 0, count: olaLength)
        for f in 0..<frames { for i in 0..<nfft { envelope[f * hop + i] += window[i] * window[i] } }
        let olaStart = nfft / 2 + pad

        guard let specIn = try? MLMultiArray(shape: [1, 4, NSNumber(value: bins), NSNumber(value: le)], dataType: .float32),
              let mixIn = try? MLMultiArray(shape: [1, 2, NSNumber(value: L)], dataType: .float32) else { return false }

        // Rolling overlap-add, from `base` (everything before it is written).
        let O = outputs.count
        var acc = [[Float]](repeating: [Float](repeating: 0, count: L), count: O * 2)
        var sumWeight = [Float](repeating: 0, count: L)
        var base = 0
        var re = [Float](repeating: 0, count: bins), im = [Float](repeating: 0, count: bins)
        var frame = [Float](repeating: 0, count: nfft), y = [Float](repeating: 0, count: nfft)
        var ola = [Float](repeating: 0, count: olaLength)
        var sourceOut = [[Float]](repeating: [Float](repeating: 0, count: L), count: S * 2)
        let chunks = max(1, Int(ceil(Double(count) / Double(stride))))

        var offset = 0, done = 0
        // Each segment's model outputs are autoreleased objects (tens of MB): a pool per segment
        // frees them as it goes. Without it a whole song's segments stayed in memory until the
        // split ended, and a long song ran the iPad out of memory (the app was closed).
        var failed = false
        while offset < count {
            guard keepGoing() else { return false }
            autoreleasepool {
                let length = min(count - offset, L)
                let delta = L - length
                let start = offset - delta / 2

                // The (padded) chunk, normalised.
                var chunk = [[Float]](repeating: [Float](repeating: 0, count: L), count: 2)
                for j in 0..<L {
                    let s = start + j
                    guard s >= 0 && s < count else { continue }
                    chunk[0][j] = (left[s] - fMean) / fStd
                    chunk[1][j] = (right[s] - fMean) / fStd
                }

                // Inputs: the mix, and its spectrogram as four channels.
                let sStrides = specIn.strides.map(\.intValue), mStrides = mixIn.strides.map(\.intValue)
                let sp = specIn.dataPointer.bindMemory(to: Float.self, capacity: specIn.count)
                let mp = mixIn.dataPointer.bindMemory(to: Float.self, capacity: mixIn.count)
                for c in 0..<2 {
                    for j in 0..<L { mp[c * mStrides[1] + j * mStrides[2]] = chunk[c][j] }
                    let padded = reflect(reflect(chunk[c], left: pad, right: pad + le * hop - L), left: nfft / 2, right: nfft / 2)
                    for t in 0..<le {
                        let s0 = (t + 2) * hop
                        for i in 0..<nfft { frame[i] = padded[s0 + i] * window[i] }
                        re.withUnsafeMutableBufferPointer { rp in
                            im.withUnsafeMutableBufferPointer { ip in
                                frame.withUnsafeBufferPointer { fp in fft.forward(fp.baseAddress!, realp: rp.baseAddress!, imagp: ip.baseAddress!) }
                            }
                        }
                        // vDSP's forward is 2 × the DFT; bin 0's imaginary slot holds Nyquist (dropped).
                        for k in 0..<bins {
                            let r = re[k] * 0.5 * scale, q = k == 0 ? 0 : im[k] * 0.5 * scale
                            sp[(c * 2) * sStrides[1] + k * sStrides[2] + t * sStrides[3]] = r
                            sp[(c * 2 + 1) * sStrides[1] + k * sStrides[2] + t * sStrides[3]] = q
                        }
                    }
                }

                func predict(_ m: MLModel) -> (MLMultiArray, MLMultiArray)? {
                    guard let features = try? MLDictionaryFeatureProvider(dictionary: ["spec": MLFeatureValue(multiArray: specIn),
                                                                                       "mix": MLFeatureValue(multiArray: mixIn)]),
                          let result = try? m.prediction(from: features),
                          let zspec = result.featureValue(for: "zspec")?.multiArrayValue,
                          let wave = result.featureValue(for: "wave")?.multiArrayValue,
                          zspec.shape.count == 4, zspec.shape[1].intValue == S * 4, wave.shape.count == 3,
                          Reader(zspec).allFinite, Reader(wave).allFinite else { return nil }
                    return (zspec, wave)
                }
                // Neural Engine first; the CPU if that fails; else give up and let the caller use
                // the signal-processing splitter (nil).
                guard let predicted = predict(model) ?? cpuLoader.model(computeUnits: .cpuOnly).flatMap(predict) else { failed = true; return }
                let (zspec, wave) = predicted
                let z = Reader(zspec), w = Reader(wave)

                // Each source: iSTFT of its spectrogram + its waveform branch.
                for s in 0..<S {
                    for c in 0..<2 {
                        for i in 0..<olaLength { ola[i] = 0 }
                        let rc = s * 4 + c * 2, ic = rc + 1
                        for t in 0..<le {
                            // Packed for vDSP's inverse (its input is 2 × the spectrum); × √4096 undoes
                            // the normalised STFT; Nyquist is the zero bin HTDemucs pads in.
                            for k in 0..<bins {
                                re[k] = 2 * z.value(rc, k, t) / scale
                                im[k] = k == 0 ? 0 : 2 * z.value(ic, k, t) / scale
                            }
                            re.withUnsafeMutableBufferPointer { rp in
                                im.withUnsafeMutableBufferPointer { ip in
                                    y.withUnsafeMutableBufferPointer { yp in fft.inverse(realp: rp.baseAddress!, imagp: ip.baseAddress!, output: yp.baseAddress!) }
                                }
                            }
                            let f0 = (t + 2) * hop
                            for i in 0..<nfft { ola[f0 + i] += y[i] * window[i] }
                        }
                        let wc = s * 2 + c
                        for j in 0..<L {
                            let e = envelope[olaStart + j]
                            sourceOut[wc][j] = (e > 1e-11 ? ola[olaStart + j] / e : 0) + w.value(wc, j)
                        }
                    }
                }

                // Sum the sources of each output; weight the part of the chunk that is real audio.
                let lead = delta / 2
                for (o, members) in picks.enumerated() {
                    for c in 0..<2 {
                        for j in 0..<length {
                            var v: Float = 0
                            for s in members { v += sourceOut[s * 2 + c][lead + j] }
                            acc[o * 2 + c][offset - base + j] += weight[j] * v
                        }
                    }
                }
                for j in 0..<length { sumWeight[offset - base + j] += weight[j] }

                // Everything before the next chunk is final: write it, then slide the window.
                let next = min(offset + stride, count)
                let finished = next - base
                if finished > 0 {
                    var outL = [Float](repeating: 0, count: finished), outR = [Float](repeating: 0, count: finished)
                    for (o, writer) in writers.enumerated() {
                        for j in 0..<finished {
                            let sw = max(sumWeight[j], 1e-8)
                            // separate.py: each source × std + mean, so a sum of n sources gets n × mean.
                            outL[j] = acc[o * 2][j] / sw * fStd + fMean * Float(picks[o].count)
                            outR[j] = acc[o * 2 + 1][j] / sw * fStd + fMean * Float(picks[o].count)
                        }
                        outL.withUnsafeBufferPointer { l in outR.withUnsafeBufferPointer { r in writer.append(l.baseAddress!, r.baseAddress!, count: finished) } }
                    }
                    for k in 0..<(O * 2) {
                        acc[k].withUnsafeMutableBufferPointer { b in
                            b.baseAddress!.update(from: b.baseAddress! + finished, count: L - finished)
                            (b.baseAddress! + (L - finished)).update(repeating: 0, count: finished)
                        }
                    }
                    sumWeight.withUnsafeMutableBufferPointer { b in
                        b.baseAddress!.update(from: b.baseAddress! + finished, count: L - finished)
                        (b.baseAddress! + (L - finished)).update(repeating: 0, count: finished)
                    }
                    base = next
                }
                done += 1
                progress(Double(done) / Double(chunks))
                offset += stride
            }
            if failed { return nil }
        }
        return true
    }

    /// Reads an MLMultiArray of floats by index, honouring its strides and type.
    private struct Reader {
        let a: MLMultiArray
        let strides: [Int]
        let f32: UnsafeMutablePointer<Float>?
        let f64: UnsafeMutablePointer<Double>?
        init(_ a: MLMultiArray) {
            self.a = a
            strides = a.strides.map(\.intValue)
            f32 = a.dataType == .float32 ? a.dataPointer.bindMemory(to: Float.self, capacity: a.count) : nil
            f64 = a.dataType == .double ? a.dataPointer.bindMemory(to: Double.self, capacity: a.count) : nil
        }
        /// No NaN / infinity anywhere (an FP16 overflow would show up as one).
        var allFinite: Bool {
            if let f32 {
                for i in 0..<a.count where !f32[i].isFinite { return false }
                return true
            }
            if let f64 {
                for i in 0..<a.count where !f64[i].isFinite { return false }
                return true
            }
            return true
        }
        /// [1, c, k, t]
        func value(_ c: Int, _ k: Int, _ t: Int) -> Float {
            let o = c * strides[1] + k * strides[2] + t * strides[3]
            if let f32 { return f32[o] }
            if let f64 { return Float(f64[o]) }
            return a[[0, NSNumber(value: c), NSNumber(value: k), NSNumber(value: t)]].floatValue
        }
        /// [1, c, j]
        func value(_ c: Int, _ j: Int) -> Float {
            let o = c * strides[1] + j * strides[2]
            if let f32 { return f32[o] }
            if let f64 { return Float(f64[o]) }
            return a[[0, NSNumber(value: c), NSNumber(value: j)]].floatValue
        }
    }
}
