// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import CoreML

// MARK: - AI vocal separation (Mel-Band RoFormer FV4, on the Neural Engine)
//
// Stem Separation's VOCALS and INSTRUMENTAL come from this model; DRUMS, BASS, GUITAR, PIANO and
// OTHER still come from the 6-stem model (Engine/StemSeparatorAI.swift). Mel-Band RoFormer (Wang,
// Lu & Kong, 2023) splits the spectrogram into 60 overlapping mel bands and runs transformers
// across time and across bands; it predicts a complex mask for the vocal. FV4 is a vocal-trained
// set of its weights (Resources/AIModels/VocalFV4-LICENSE.txt says where they come from).
//
// Core ML has no complex STFT, so only the network is converted (tools/vocalmodel/: core.py,
// convert.py). The chunking (overlap 8 by default), STFT, band picking, mask averaging and iSTFT
// are in Engine/VocalSeparation.swift. Background queue only; the model loads for the split and
// is let go after it. Without the model files (or with AI Models off, or if Core ML refuses it)
// the 6-stem model's vocal is kept.

enum VocalStemsAI {

    /// The weights ship in five parts under 100 MB each (the repository's file limit); the loader
    /// joins them once when it compiles the model.
    static let loader = AIModelLoader(name: "VocalFV4", specExtension: "dmmodel", weightsExtension: "dmweights",
                                      weightParts: 5, version: "vocal-fv4-v1")
    /// The same model on the CPU only: a chunk is re-run there if the Neural Engine's FP16 maths
    /// ever overflows (non-finite output).
    static let cpuLoader = AIModelLoader(name: "VocalFV4", specExtension: "dmmodel", weightsExtension: "dmweights",
                                         weightParts: 5, version: "vocal-fv4-v1")
    /// Saved with each stem set, so stems split before this model (or by another version) are split
    /// again. Nil when the model can't be used.
    static var tag: String? { DemucsStems.enabled && loader.isBundled && !loader.couldNotLoad ? loader.version : nil }

    static func bands(_ model: MLModel) -> VocalSplit.Bands? {
        let g = VocalSplit.Geometry.fv4
        let meta = model.modelDescription.metadata[MLModelMetadataKey.creatorDefinedKey] as? [String: String]
        guard let list = meta?["freq_indices"], let b = VocalSplit.Bands(list, bins: g.bins),
              let input = model.modelDescription.inputDescriptionsByName["bands"]?.multiArrayConstraint,
              input.shape.count == 3, input.shape[1].intValue == g.frames, input.shape[2].intValue == b.width else { return nil }
        return b
    }

    /// Separates `count` frames (44.1 kHz) into the vocal and the rest, written to `vocalsURL` and
    /// `instrumentalURL`. Nil when the model can't run (the caller keeps what it has); false when a
    /// file can't be made or `keepGoing` says stop.
    static func separate(left: UnsafePointer<Float>, right: UnsafePointer<Float>, count: Int,
                         vocalsURL: URL, instrumentalURL: URL, overlap: Int = VocalSplit.overlap(),
                         progress: (Double) -> Void = { _ in }, keepGoing: () -> Bool = { true }) -> Bool? {
        guard DemucsStems.enabled else { return nil }
        // Loaded for this split only; the memory goes back when it ends.
        defer { loader.unload(); cpuLoader.unload() }
        guard let model = loader.model(), let bands = bands(model) else { return nil }
        guard count > 0 else { return false }
        guard let vocals = RecordingWriter(url: vocalsURL, sampleRate: VocalSplit.sampleRate, startFrame: 0),
              let rest = RecordingWriter(url: instrumentalURL, sampleRate: VocalSplit.sampleRate, startFrame: 0) else { return false }
        defer { vocals.finish(); rest.finish() }
        let g = VocalSplit.Geometry.fv4
        guard let input = try? MLMultiArray(shape: [1, NSNumber(value: g.frames), NSNumber(value: bands.width)], dataType: .float32) else { return false }
        let width = bands.width

        // One chunk through the network: the Neural Engine first, the CPU if that fails. Each
        // chunk's outputs are autoreleased objects (tens of MB): the pool frees them as it goes.
        let predict: VocalSplit.Predict = { source, mask in
            autoreleasepool {
                let s = input.strides.map(\.intValue)
                let ip = input.dataPointer.bindMemory(to: Float.self, capacity: input.count)
                for t in 0..<g.frames { for j in 0..<width { ip[t * s[1] + j * s[2]] = source[t * width + j] } }
                func run(_ m: MLModel) -> Bool {
                    guard let features = try? MLDictionaryFeatureProvider(dictionary: ["bands": MLFeatureValue(multiArray: input)]),
                          let result = try? m.prediction(from: features),
                          let out = result.featureValue(for: "mask")?.multiArrayValue,
                          out.shape.count == 3, out.shape[1].intValue == g.frames, out.shape[2].intValue == width,
                          out.dataType == .float32 else { return false }
                    let o = out.strides.map(\.intValue)
                    let op = out.dataPointer.bindMemory(to: Float.self, capacity: out.count)
                    for t in 0..<g.frames {
                        for j in 0..<width {
                            let v = op[t * o[1] + j * o[2]]
                            guard v.isFinite else { return false }          // an FP16 overflow
                            mask[t * width + j] = v
                        }
                    }
                    return true
                }
                return run(model) || (cpuLoader.model(computeUnits: .cpuOnly).map(run) ?? false)
            }
        }
        return VocalSplit.run(left: left, right: right, count: count, geometry: g, overlap: overlap, bands: bands,
                              predict: predict,
                              write: { vL, vR, iL, iR, k in
                                  vocals.append(vL, vR, count: k)
                                  rest.append(iL, iR, count: k)
                              },
                              progress: progress, keepGoing: keepGoing)
    }
}
