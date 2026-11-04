// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import CoreML

// MARK: - AI note detection (Spotify's Basic Pitch, on the Neural Engine)
//
// Basic Pitch (Bittner et al., ICASSP 2022; Apache 2.0, Copyright 2022 Spotify AB) is a small
// neural network (~17 k parameters, 270 KB) trained on piano, guitar, voice and mixed
// instruments. It hears 2 s of mono audio at 22 050 Hz and gives, every 11.6 ms:
//   note     88 piano keys (A0 … C8): how likely each is sounding,
//   onset    88 keys: how likely each starts here,
//   contour  264 bins (a third of a semitone each): where the pitch actually is.
// The model ships unmodified (Resources/AIModels: BasicPitch.bpmodel = its model.mlmodel,
// BasicPitch.bpweights = its weight.bin; BasicPitch-LICENSE.txt = LICENSE + NOTICE). Opaque
// extensions so neither Swift Playgrounds nor Xcode touches them; on first use they are put
// back into an .mlpackage in Caches, compiled with `MLModel.compileModel`, and the compiled
// model is kept in Application Support. Background queues only.
//
// Used by MIDI Extraction › Extract Notes and by Pitch Detection when Settings › App › AI
// Models › Use AI Models is on (the default). When the model can't load, the signal-processing
// versions (Engine/AudioToMIDI.swift, AudioAnalysis.dominantPitch) run instead.
//
// The windowing, unwrapping, timing and note creation are a line-for-line port of
// basic_pitch/inference.py and note_creation.py (onset 0.5, frame 0.3, minimum 127.7 ms =
// 11 frames, inferred onsets and the "melodia trick" on), so the notes match the reference.

enum NeuralNotes {

    // basic_pitch/constants.py
    static let sampleRate = 22050.0
    static let fftHop = 256
    static let windowSamples = 43844                 // 2 s − one hop
    static let framesPerWindow = 172
    static let keys = 88
    static let contourBins = 264
    static let midiOffset = 21                       // key 0 = A0
    static let overlapFrames = 30
    static let overlapSamples = overlapFrames * fftHop                  // 7680
    static let hopSamples = windowSamples - overlapSamples              // 36 164
    static let onsetThreshold: Float = 0.5
    static let frameThreshold: Float = 0.3
    static let minimumNoteFrames = 11                // round(127.7 ms × 86.13 fps)
    static let energyTolerance = 11

    /// Settings › App › AI Models › Use AI Models (on unless switched off).
    static let enabledKey = "DAWBREAKER.App.useAIModels"
    static var enabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }

    // MARK: Model

    /// Bump when the bundled model changes, so the compiled copy is rebuilt.
    static let modelVersion = "basic-pitch-icassp2022-fa5997a"
    private static let lock = NSLock()
    private static var cached: MLModel?
    private static var loadFailed = false

    /// What Settings shows: "Ready (Neural Engine)", "Not loaded yet", or why it can't run.
    private(set) static var statusText = "Not loaded yet"

    /// The model, loaded (and compiled the first time) on the calling background queue. Nil
    /// when the files are missing or Core ML refuses them; the caller then uses the DSP path.
    static func model() -> MLModel? {
        lock.lock(); defer { lock.unlock() }
        if let cached { return cached }
        if loadFailed { return nil }
        do {
            let compiled = try compiledModelURL()
            let config = MLModelConfiguration()
            config.computeUnits = .all                // Neural Engine when it can, else GPU / CPU
            let m = try MLModel(contentsOf: compiled, configuration: config)
            cached = m
            statusText = "Ready (Neural Engine)"
            return m
        } catch {
            loadFailed = true
            statusText = "Can't load: \(error.localizedDescription)"
            return nil
        }
    }

    /// The bundled model files, wherever the build put them (bundle root or AIModels/).
    static func bundledFile(_ name: String, _ ext: String) -> URL? {
        for bundle in [Bundle.main] + Bundle.allBundles {
            if let u = bundle.url(forResource: name, withExtension: ext) ?? bundle.url(forResource: name, withExtension: ext, subdirectory: "AIModels") {
                return u
            }
        }
        return nil
    }

    static var isBundled: Bool { bundledFile("BasicPitch", "bpmodel") != nil && bundledFile("BasicPitch", "bpweights") != nil }

    private struct Missing: LocalizedError { var errorDescription: String? { "the model files are not in the app" } }

    private static func compiledModelURL() throws -> URL {
        let fm = FileManager.default
        let support = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("AIModels", isDirectory: true)
        let compiled = support.appendingPathComponent("\(modelVersion).mlmodelc", isDirectory: true)
        if fm.fileExists(atPath: compiled.path) { return compiled }
        guard let spec = bundledFile("BasicPitch", "bpmodel"), let weights = bundledFile("BasicPitch", "bpweights") else { throw Missing() }

        // Rebuild the .mlpackage exactly as Spotify ships it.
        let caches = try fm.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let package = caches.appendingPathComponent("\(modelVersion).mlpackage", isDirectory: true)
        try? fm.removeItem(at: package)
        let data = package.appendingPathComponent("Data/com.apple.CoreML", isDirectory: true)
        try fm.createDirectory(at: data.appendingPathComponent("weights", isDirectory: true), withIntermediateDirectories: true)
        try fm.copyItem(at: spec, to: data.appendingPathComponent("model.mlmodel"))
        try fm.copyItem(at: weights, to: data.appendingPathComponent("weights/weight.bin"))
        let manifest = """
        {
            "fileFormatVersion": "1.0.0",
            "itemInfoEntries": {
                "7EB69391-53BD-4281-BFA1-831180579ABC": {
                    "author": "com.apple.CoreML",
                    "description": "CoreML Model Specification",
                    "name": "model.mlmodel",
                    "path": "com.apple.CoreML/model.mlmodel"
                },
                "C784FB56-1BA8-4A0E-AC2A-F0388FE1A2DB": {
                    "author": "com.apple.CoreML",
                    "description": "CoreML Model Weights",
                    "name": "weights",
                    "path": "com.apple.CoreML/weights"
                }
            },
            "rootModelIdentifier": "7EB69391-53BD-4281-BFA1-831180579ABC"
        }
        """
        try Data(manifest.utf8).write(to: package.appendingPathComponent("Manifest.json"))
        defer { try? fm.removeItem(at: package) }

        let temp = try MLModel.compileModel(at: package)
        try fm.createDirectory(at: support, withIntermediateDirectories: true)
        try? fm.removeItem(at: compiled)
        try fm.moveItem(at: temp, to: compiled)
        return compiled
    }

    // MARK: Inference

    /// The three posteriorgrams for the whole input, frame-major (`frames` × 88 / × 264).
    struct Output {
        var frames: Int
        var note: [Float]
        var onset: [Float]
        var contour: [Float]
        func noteAt(_ t: Int, _ k: Int) -> Float { note[t * NeuralNotes.keys + k] }
    }

    /// Runs the model over `x` (mono, any rate; resampled to 22 050 Hz). Nil without a model.
    static func run(_ x: [Float], sampleRate rate: Double, progress: (Double) -> Void = { _ in }) -> Output? {
        guard let model = model(), !x.isEmpty else { return nil }
        let audio = resample(x, from: rate)
        let originalLength = audio.count
        // inference.get_audio_input: half the overlap of silence in front.
        var padded = [Float](repeating: 0, count: overlapSamples / 2)
        padded.append(contentsOf: audio)

        let keep = framesPerWindow - overlapFrames                     // 142 frames per window
        let half = overlapFrames / 2
        var note: [Float] = [], onset: [Float] = [], contour: [Float] = []
        let windows = max(1, Int(ceil(Double(padded.count) / Double(hopSamples))))
        note.reserveCapacity(windows * keep * keys)
        onset.reserveCapacity(windows * keep * keys)
        contour.reserveCapacity(windows * keep * contourBins)

        guard let input = try? MLMultiArray(shape: [1, NSNumber(value: windowSamples), 1], dataType: .float32) else { return nil }
        var start = 0, w = 0
        while start < padded.count {
            let p = input.dataPointer.bindMemory(to: Float.self, capacity: windowSamples)
            let n = min(windowSamples, padded.count - start)
            padded.withUnsafeBufferPointer { src in p.update(from: src.baseAddress! + start, count: n) }
            if n < windowSamples { (p + n).update(repeating: 0, count: windowSamples - n) }
            guard let features = try? MLDictionaryFeatureProvider(dictionary: ["input_2": MLFeatureValue(multiArray: input)]),
                  let out = try? model.prediction(from: features),
                  let c = out.featureValue(for: "Identity")?.multiArrayValue,
                  let nt = out.featureValue(for: "Identity_1")?.multiArrayValue,
                  let on = out.featureValue(for: "Identity_2")?.multiArrayValue else { return nil }
            // unwrap_output: drop half the overlap at each end of every window.
            append(nt, bins: keys, frames: half..<(framesPerWindow - half), to: &note)
            append(on, bins: keys, frames: half..<(framesPerWindow - half), to: &onset)
            append(c, bins: contourBins, frames: half..<(framesPerWindow - half), to: &contour)
            start += hopSamples
            w += 1
            progress(Double(w) / Double(windows))
        }
        // …and trim to the windows the original audio fills.
        let frames = min(note.count / keys, Int(Double(originalLength) / Double(hopSamples) * Double(keep)))
        note.removeLast(note.count - frames * keys)
        onset.removeLast(onset.count - frames * keys)
        contour.removeLast(contour.count - frames * contourBins)
        return Output(frames: frames, note: note, onset: onset, contour: contour)
    }

    /// Copies frames `range` of a [1, 172, bins] output into `dest`, honouring its strides.
    private static func append(_ a: MLMultiArray, bins: Int, frames range: Range<Int>, to dest: inout [Float]) {
        let s1 = a.strides[1].intValue, s2 = a.strides[2].intValue
        switch a.dataType {
        case .float32:
            let p = a.dataPointer.bindMemory(to: Float.self, capacity: a.count)
            for t in range { for k in 0..<bins { dest.append(p[t * s1 + k * s2]) } }
        case .double:
            let p = a.dataPointer.bindMemory(to: Double.self, capacity: a.count)
            for t in range { for k in 0..<bins { dest.append(Float(p[t * s1 + k * s2])) } }
        default:
            for t in range { for k in 0..<bins { dest.append(a[[0, NSNumber(value: t), NSNumber(value: k)]].floatValue) } }
        }
    }

    /// Any rate → 22 050 Hz: a box low-pass to the new rate, then linear interpolation.
    static func resample(_ x: [Float], from rate: Double) -> [Float] {
        guard rate > 0, abs(rate - sampleRate) > 0.5 else { return x }
        var src = x
        let ratio = rate / sampleRate
        if ratio > 1.2 {
            let k = Int(ratio.rounded(.down))
            if k > 1 {
                var smoothed = [Float](repeating: 0, count: x.count)
                var acc: Float = 0
                for i in 0..<x.count {
                    acc += x[i]
                    if i >= k { acc -= x[i - k] }
                    smoothed[i] = acc / Float(min(i + 1, k))
                }
                src = smoothed
            }
        }
        let count = Int((Double(src.count) / ratio).rounded())
        var out = [Float](repeating: 0, count: count)
        for i in 0..<count {
            let pos = Double(i) * ratio
            let j = Int(pos), f = Float(pos - Double(j))
            let a = src[min(j, src.count - 1)], b = src[min(j + 1, src.count - 1)]
            out[i] = a + (b - a) * f
        }
        return out
    }

    // MARK: Notes (note_creation.py)

    /// note_creation.model_frames_to_time, including its per-window offset.
    static func frameTime(_ t: Int) -> Double {
        let original = Double(t * fftHop) / sampleRate
        let windowOffset = Double(fftHop) / sampleRate * (Double(framesPerWindow) - Double(windowSamples) / Double(fftHop)) + 0.0018
        return original - windowOffset * floor(Double(t) / Double(framesPerWindow))
    }

    /// Posteriorgrams → notes (seconds from the start of the audio). output_to_notes_polyphonic.
    static func notes(note frames: [Float], onset rawOnsets: [Float], frameCount n: Int,
                      onsetThreshold: Float = onsetThreshold, frameThreshold: Float = frameThreshold,
                      minimumFrames: Int = minimumNoteFrames, melodia: Bool = true) -> [AudioToMIDI.Note] {
        let K = keys
        guard n > 0, frames.count >= n * K, rawOnsets.count >= n * K else { return [] }
        // get_infered_onsets: the smaller of the 1- and 2-frame rises, scaled to the onsets' peak.
        var diff = [Float](repeating: 0, count: n * K)
        var maxDiff: Float = 0
        for t in 2..<max(2, n) {
            for k in 0..<K {
                let v = frames[t * K + k]
                let d = max(0, min(v - frames[(t - 1) * K + k], v - frames[(t - 2) * K + k]))
                diff[t * K + k] = d
                maxDiff = max(maxDiff, d)
            }
        }
        let maxOnset = rawOnsets.prefix(n * K).max() ?? 0
        var onsets = Array(rawOnsets.prefix(n * K))
        if maxDiff > 0 {
            let scale = maxOnset / maxDiff
            for i in 0..<(n * K) { onsets[i] = max(onsets[i], diff[i] * scale) }
        }

        // Peaks in time (scipy argrelmax, axis 0: strictly above both neighbours) over the threshold.
        var starts: [(t: Int, k: Int)] = []
        if n >= 3 {
            for t in 1..<(n - 1) {
                for k in 0..<K {
                    let v = onsets[t * K + k]
                    if v >= onsetThreshold, v > onsets[(t - 1) * K + k], v > onsets[(t + 1) * K + k] { starts.append((t, k)) }
                }
            }
        }
        var remaining = Array(frames.prefix(n * K))
        var events: [(start: Int, end: Int, key: Int, amplitude: Float)] = []
        func mean(_ a: Int, _ b: Int, _ k: Int) -> Float {
            guard b > a else { return 0 }
            var s: Float = 0
            for t in a..<b { s += frames[t * K + k] }
            return s / Float(b - a)
        }
        func clear(_ t: Int, _ k: Int) {
            remaining[t * K + k] = 0
            if k < K - 1 { remaining[t * K + k + 1] = 0 }
            if k > 0 { remaining[t * K + k - 1] = 0 }
        }

        // Backwards in time (and down in pitch), as the reference does.
        for (s, k) in starts.reversed() {
            if s >= n - 1 { continue }
            var i = s + 1, below = 0
            while i < n - 1 && below < energyTolerance {
                if remaining[i * K + k] < frameThreshold { below += 1 } else { below = 0 }
                i += 1
            }
            i -= below
            if i - s <= minimumFrames { continue }
            for t in s..<i { clear(t, k) }
            events.append((s, i, k + midiOffset, mean(s, i, k)))
        }

        if melodia {
            // Repeatedly take the loudest energy left and follow it both ways. Values only ever
            // drop to zero, so walking the cells in loudest-first order (ties: first in memory,
            // as numpy's argmax) and skipping the ones already cleared visits the same maxima.
            var order: [Int] = []
            for i in 0..<(n * K) where remaining[i] > frameThreshold { order.append(i) }
            order.sort { remaining[$0] != remaining[$1] ? remaining[$0] > remaining[$1] : $0 < $1 }
            for idx in order {
                guard remaining[idx] > frameThreshold else { continue }
                let mid = idx / K, k = idx % K
                remaining[idx] = 0
                var i = mid + 1, below = 0
                while i < n - 1 && below < energyTolerance {
                    if remaining[i * K + k] < frameThreshold { below += 1 } else { below = 0 }
                    clear(i, k)
                    i += 1
                }
                let end = i - 1 - below
                i = mid - 1; below = 0
                while i > 0 && below < energyTolerance {
                    if remaining[i * K + k] < frameThreshold { below += 1 } else { below = 0 }
                    clear(i, k)
                    i -= 1
                }
                let begin = i + 1 + below
                if end - begin <= minimumFrames { continue }
                events.append((begin, end, k + midiOffset, mean(begin, end, k)))
            }
        }

        return events
            .map { e in
                AudioToMIDI.Note(pitch: e.key, start: max(0, frameTime(e.start)), end: max(0, frameTime(min(e.end, n - 1))),
                                 velocity: min(127, max(1, Int((127 * e.amplitude).rounded()))))
            }
            .filter { $0.end > $0.start }
            .sorted { $0.start != $1.start ? $0.start < $1.start : $0.pitch < $1.pitch }
    }

    /// MIDI Extraction › Extract Notes with the model. Nil when it can't run (use the DSP path).
    static func extractNotes(_ x: [Float], sampleRate: Double, progress: (Double) -> Void = { _ in }) -> [AudioToMIDI.Note]? {
        guard enabled, let out = run(x, sampleRate: sampleRate, progress: { progress($0 * 0.9) }) else { return nil }
        let found = notes(note: out.note, onset: out.onset, frameCount: out.frames)
        progress(1)
        return found
    }

    // MARK: Pitch Detection

    /// The note a clip mostly sits on and its tuning, from the contour (a third of a semitone per
    /// bin, refined between bins): frames where a key is clearly sounding vote for it. Nil when
    /// too little of the clip is pitched.
    static func dominantPitch(_ out: Output) -> AudioAnalysis.Pitch? {
        let K = keys, C = contourBins
        var votes: [Int: [Double]] = [:]
        var voiced = 0
        for t in 0..<out.frames {
            var best = 0
            var level: Float = 0
            for k in 0..<K where out.noteAt(t, k) > level { level = out.noteAt(t, k); best = k }
            guard level >= 0.5 else { continue }
            // The contour peak within a semitone of that key.
            let centre = best * 3
            var c = centre, peak: Float = -1
            for b in max(0, centre - 3)...min(C - 1, centre + 3) where out.contour[t * C + b] > peak { peak = out.contour[t * C + b]; c = b }
            var bin = Double(c)
            if c > 0 && c < C - 1 {
                let a = Double(out.contour[t * C + c - 1]), m = Double(out.contour[t * C + c]), z = Double(out.contour[t * C + c + 1])
                let den = a - 2 * m + z
                if abs(den) > 1e-9 { bin += max(-0.5, min(0.5, 0.5 * (a - z) / den)) }
            }
            let exact = Double(midiOffset) + bin / 3
            let nearest = Int(exact.rounded())
            votes[nearest, default: []].append((exact - Double(nearest)) * 100)
            voiced += 1
        }
        guard voiced >= 4, Double(voiced) / Double(max(out.frames, 1)) >= 0.1,
              let win = votes.max(by: { $0.value.count != $1.value.count ? $0.value.count < $1.value.count : $0.key > $1.key }) else { return nil }
        let cents = win.value.sorted()[win.value.count / 2]
        let hz = 440 * pow(2, (Double(win.key) + cents / 100 - 69) / 12)
        return AudioAnalysis.Pitch(hz: hz, midi: win.key, cents: cents, clarity: Double(win.value.count) / Double(voiced))
    }

    /// Pitch Detection with the model. Nil when it can't run (use the DSP path).
    static func dominantPitch(_ x: [Float], sampleRate: Double, progress: (Double) -> Void = { _ in }) -> AudioAnalysis.Pitch?? {
        guard enabled, let out = run(x, sampleRate: sampleRate, progress: progress) else { return nil }
        return .some(dominantPitch(out))
    }
}
