// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import CoreML

// MARK: - On-device AI models: bundling, compiling, loading
//
// Each model ships unmodified in Resources/AIModels/ as its Core ML spec (model.mlmodel) and
// weights (weight.bin), under neutral extensions so neither Swift Playgrounds nor Xcode tries
// to compile them, plus a licence file. On first use the .mlpackage is rebuilt in Caches,
// compiled with `MLModel.compileModel` and the compiled model kept in Application Support,
// so later runs start at once. Loading happens on the calling background queue, and only when
// asked: nothing loads a model at launch, on import or during analysis. The stem model loads
// when Stem Separation runs (the audio region menu or
// Settings' Split in Background) and is let go when the split ends.
//
//   HTDemucs 6-stem (Engine/StemSeparatorAI.swift)      HTDemucs6.dmmodel / .dmweights
//   Mel-Band RoFormer FV4 vocals (Engine/VocalSeparatorAI.swift)
//                                                    VocalFV4.dmmodel / VocalFV4-1…5.dmweights
// Weights over the repository's 100 MB file limit ship in numbered parts; they are joined, a
// block at a time, into the package's weight.bin when the model is first compiled.

final class AIModelLoader {
    let name: String
    let specExtension: String
    let weightsExtension: String
    /// 1: one weights file `<name>.<ext>`; more: `<name>-1.<ext>` … `<name>-<n>.<ext>`, joined in order.
    let weightParts: Int
    /// Bump when the bundled model changes, so the compiled copy is rebuilt.
    let version: String
    private let lock = NSLock()
    private var cached: MLModel?
    private var failed = false
    /// What Settings shows: "Ready", "Not loaded yet", or why it can't run.
    private(set) var statusText = AIModelLoader.restingText
    static let restingText = "Loads only while stems are split"

    init(name: String, specExtension: String, weightsExtension: String, weightParts: Int = 1, version: String) {
        self.name = name; self.specExtension = specExtension; self.weightsExtension = weightsExtension
        self.weightParts = max(1, weightParts); self.version = version
    }

    /// The weights file names, in joining order.
    var weightNames: [String] { weightParts == 1 ? [name] : (1...weightParts).map { "\(name)-\($0)" } }

    var isBundled: Bool {
        AIModelLoader.bundledFile(name, specExtension) != nil && weightNames.allSatisfy { AIModelLoader.bundledFile($0, weightsExtension) != nil }
    }

    /// The model (compiled the first time). Nil when the files are missing or Core ML refuses
    /// them; callers then use their signal-processing path.
    func model(computeUnits: MLComputeUnits = .all) -> MLModel? {
        lock.lock(); defer { lock.unlock() }
        if let cached { return cached }
        if failed { return nil }
        do {
            let config = MLModelConfiguration()
            config.computeUnits = computeUnits            // Neural Engine when it can, else GPU / CPU
            let m = try MLModel(contentsOf: try compiledURL(), configuration: config)
            cached = m
            statusText = "Ready (Neural Engine)"
            return m
        } catch {
            failed = true
            statusText = "Can't load: \(error.localizedDescription)"
            return nil
        }
    }

    /// True once Core ML has refused the model (it is not tried again this run).
    var couldNotLoad: Bool { lock.lock(); defer { lock.unlock() }; return failed }

    /// Lets the model go (its compiled copy stays on disk, so the next load is quick). A model
    /// that couldn't load stays marked, so it isn't tried again.
    func unload() {
        lock.lock(); defer { lock.unlock() }
        cached = nil
        if !failed { statusText = Self.restingText }
    }

    /// A bundled file, wherever the build put it (bundle root or AIModels/).
    static func bundledFile(_ name: String, _ ext: String) -> URL? {
        for bundle in [Bundle.main] + Bundle.allBundles {
            if let u = bundle.url(forResource: name, withExtension: ext) ?? bundle.url(forResource: name, withExtension: ext, subdirectory: "AIModels") {
                return u
            }
        }
        return nil
    }

    private struct Missing: LocalizedError { var errorDescription: String? { "the model files are not in the app" } }

    private func compiledURL() throws -> URL {
        let fm = FileManager.default
        let support = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("AIModels", isDirectory: true)
        let compiled = support.appendingPathComponent("\(version).mlmodelc", isDirectory: true)
        if fm.fileExists(atPath: compiled.path) { return compiled }
        guard let spec = Self.bundledFile(name, specExtension) else { throw Missing() }
        let weights = weightNames.compactMap { Self.bundledFile($0, weightsExtension) }
        guard weights.count == weightNames.count else { throw Missing() }

        // Rebuild the .mlpackage as coremltools writes it.
        let caches = try fm.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let package = caches.appendingPathComponent("\(version).mlpackage", isDirectory: true)
        try? fm.removeItem(at: package)
        let data = package.appendingPathComponent("Data/com.apple.CoreML", isDirectory: true)
        try fm.createDirectory(at: data.appendingPathComponent("weights", isDirectory: true), withIntermediateDirectories: true)
        try fm.copyItem(at: spec, to: data.appendingPathComponent("model.mlmodel"))
        try Self.join(weights, to: data.appendingPathComponent("weights/weight.bin"))
        try Data(Self.manifest.utf8).write(to: package.appendingPathComponent("Manifest.json"))
        defer { try? fm.removeItem(at: package) }

        let temp = try MLModel.compileModel(at: package)
        try fm.createDirectory(at: support, withIntermediateDirectories: true)
        try? fm.removeItem(at: compiled)
        try fm.moveItem(at: temp, to: compiled)
        return compiled
    }

    /// Copies the parts end to end into one file, 8 MB at a time (never the whole model in memory).
    static func join(_ parts: [URL], to target: URL) throws {
        let fm = FileManager.default
        if parts.count == 1 { try fm.copyItem(at: parts[0], to: target); return }
        guard fm.createFile(atPath: target.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        let out = try FileHandle(forWritingTo: target)
        defer { try? out.close() }
        for part in parts {
            let input = try FileHandle(forReadingFrom: part)
            defer { try? input.close() }
            while true {
                let block = try autoreleasepool { try input.read(upToCount: 8 << 20) ?? Data() }
                if block.isEmpty { break }
                try out.write(contentsOf: block)
            }
        }
    }

    static let manifest = """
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
}
