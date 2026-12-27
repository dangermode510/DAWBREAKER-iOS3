// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Project packages: a song with its sounds, to move it to another iPad
//
// Project menu › Export Project Package… writes a folder "<song> Package <time>" into Bounces:
// "<song>.dawbreaker" and an Audio folder holding every sound the song uses: its clips (those
// played from elsewhere are copied in and the package's song points at the copies) and any file
// of the app's Audio folder a plug-in's settings name (Q-Sampler's sample and the like). The
// share sheet offers the folder. Importing "<song>.dawbreaker" from such a folder (All
// Projects › Import) copies its Audio folder's files into this iPad's Audio folder first, never
// over a file already there. Sounds a sampler references outside the app (Ref-<id> names) are
// not packed: they stay references and show offline on another iPad.
// This file is the pure part (which files, what names), checked by tools/projectpackage/check.sh.

enum ProjectPackage {
    static let audioFolderName = "Audio"

    /// The package folder's name: "<song> Package <stamp>".
    static func folderName(song: String, stamp: String) -> String {
        "\(ExportSet.cleanName(song)) Package \(stamp)"
    }

    /// Only the actual stock audio-file fields are authoritative. Arbitrary project names,
    /// labels, JSON text or opaque third-party state cannot select another file for sharing.
    static func mediaNames(typeID: String?, state: Data?) -> [String] {
        guard let typeID, let state, state.count <= 32 * 1_048_576,
              let object = try? JSONSerialization.jsonObject(with: state) as? [String: Any] else { return [] }
        let names: [String]
        switch typeID {
        case "danger.quicksampler":
            names = [object["sampleFile"] as? String].compactMap { $0 }
        case "danger.dust", "danger.platinum":
            guard let extras = object["extras"] as? [String: Any], let strings = extras["strings"] as? [String: String] else { return [] }
            let keys = typeID == "danger.dust" ? ["file"] : ["file.a", "file.b", "file.c", "file.d"]
            names = keys.compactMap { strings[$0] }
        default: return []
        }
        return names.filter(InputPath.mediaLeaf)
    }

    /// Replace foreign file references with a locally authorized copied name or an explicit
    /// offline placeholder. Built-in generated Platinum wave sources are not file references.
    static func stockBreaKingName(_ name: String) -> String? {
        #if os(iOS)
        return SampleLoader.portableStockName(name)
        #else
        return nil
        #endif
    }

    static func rewriteMedia(typeID: String?, state: Data?, map: (String) -> String,
                             stockBreaKing: (String) -> String? = stockBreaKingName) -> Data? {
        guard let typeID, let state, state.count <= 32 * 1_048_576,
              var object = try? JSONSerialization.jsonObject(with: state) as? [String: Any] else { return state }
        switch typeID {
        case "danger.quicksampler":
            if let name = object["sampleFile"] as? String { object["sampleFile"] = map(name) }
        case "danger.breakboss":
            // BreaKing's private Sample folder is separate and was never part of this package.
            // Keep factory kit selection; foreign user pad paths cannot bind to local samples.
            if var pads = object["pads"] as? [[String: Any]] {
                for i in pads.indices {
                    if let name = pads[i]["sampleFile"] as? String {
                        pads[i]["sampleFile"] = stockBreaKing(name) ?? "Offline-" + UUID().uuidString + ".wav"
                    }
                }
                object["pads"] = pads
            }
            object["userKit"] = nil
        case "danger.dust", "danger.platinum":
            guard var extras = object["extras"] as? [String: Any], var strings = extras["strings"] as? [String: String] else { return state }
            let keys = typeID == "danger.dust" ? ["file"] : ["file.a", "file.b", "file.c", "file.d"]
            for key in keys {
                if let name = strings[key], !(typeID == "danger.platinum" && name.hasPrefix("gen:")) { strings[key] = map(name) }
            }
            extras["strings"] = strings; object["extras"] = extras
        default: return state
        }
        return (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? nil
    }

    /// A package contains only actual named references and valid regular media names.
    static func namedFiles(available: [String], references: [String]) -> [String] {
        let wanted = Set(references.filter(InputPath.mediaLeaf))
        return available.filter { wanted.contains($0) && InputPath.mediaLeaf($0) && !$0.hasPrefix("Ref-") }.sorted()
    }

    static func filesToImport(package: [String], existing: [String]) -> [String] {
        let have = Set(existing)
        return package.filter { !have.contains($0) && InputPath.mediaLeaf($0) }.sorted()
    }

}

// MARK: - Self-test (R PROJECT PACKAGE)

enum ProjectPackageSelfTest {
    static func failures() -> [String] {
        var f: [String] = []
        let available = ["A1.wav", "QuickSampler-77.aif", "Other.wav", "B2.caf"]
        let sampler = Data(#"{"sampleFile":"QuickSampler-77.aif","sampleName":"Other.wav"}"#.utf8)
        let names = ["A1.wav"] + ProjectPackage.mediaNames(typeID: "danger.quicksampler", state: sampler)
        let named = ProjectPackage.namedFiles(available: available, references: names)
        if named != ["A1.wav", "QuickSampler-77.aif"] { f.append("only exact typed references may select shared audio") }
        if ProjectPackage.filesToImport(package: ["A1.wav", "New.wav", ".DS", "../Other.wav"], existing: ["A1.wav"]) != ["New.wav"] {
            f.append("import copies only valid media names and never over another file")
        }
        if ProjectPackage.folderName(song: "Night/Drive", stamp: "2026") != "Night-Drive Package 2026" { f.append("package folder name is safe") }
        return f
    }
}
