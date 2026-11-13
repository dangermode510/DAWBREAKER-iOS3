// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Library › Favorites, and the sounds you import (Loops, Samples)
//
// Favorites: anything the Library lists can be starred (Add to Favorites in its menu): stock
// and AUv3 instruments, Audio FX and MIDI FX, Sample Folders and their sounds, imported loops
// and samples, drum kits and patterns, your patches and track stack patches, Efx Rack chains,
// plug-in presets and the MS26 / Red Clip / Console E presets. A favorite is the Library
// item's id (stable: built from the plug-in, the file path or the preset's name), kept for
// the whole app. Library › Favorites lists them with the same tap / drag / menu as search.
//
// Loops and Samples: audio files (or whole folders of them) picked in Files are copied into
// Documents/Loops or Documents/Samples, so they stay even when the drive or cloud goes away.

final class LibraryFavorites: ObservableObject {
    static let shared = LibraryFavorites()
    static let key = "DAWBREAKER.Library.Favorites"

    /// Newest first.
    @Published private(set) var ids: [String]

    private init() {
        ids = UserDefaults.standard.stringArray(forKey: LibraryFavorites.key) ?? []
    }

    func contains(_ id: String) -> Bool { ids.contains(id) }

    func toggle(_ id: String) {
        if contains(id) { remove(id) } else { add(id) }
    }

    func add(_ id: String) {
        guard !contains(id) else { return }
        ids.insert(id, at: 0)
        save()
    }

    func remove(_ id: String) {
        guard contains(id) else { return }
        ids.removeAll { $0 == id }
        save()
    }

    private func save() { UserDefaults.standard.set(ids, forKey: LibraryFavorites.key) }

    // MARK: The Library item ids (the same ones LibraryIndex gives its items)

    static func pluginID(_ source: PluginSource, kind: PluginKind) -> String {
        switch source {
        case .internalModule(let typeID):
            if StockCatalog.descriptor(for: typeID) != nil { return "stock." + typeID }
            if MidiEffectCatalog.descriptor(for: typeID) != nil { return "midi." + typeID }
            return "module." + typeID
        case .auv3(let c):
            return "au.\(kind.rawValue).\(c.fourCharCodes)"
        }
    }

    static func patchID(_ name: String) -> String { "patch." + name }
    static func factoryAudioPatchID(_ id: String) -> String { "audiopatch.factory." + id }
    static func stackPatchID(_ name: String) -> String { "stackpatch." + name }
    static func chainID(_ name: String) -> String { "chain.user." + name }
    static func presetID(_ p: PluginPreset) -> String { "preset." + p.id }
    static func importedSoundID(_ url: URL) -> String { "imported." + url.standardizedFileURL.path }
    static func importedFolderID(_ url: URL) -> String { "importedfolder." + url.standardizedFileURL.path }
}

/// Where imported loops and samples live.
enum ImportedSounds: String, CaseIterable {
    case loops = "Loops", samples = "Samples"

    var folder: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        let url = docs.appendingPathComponent(rawValue, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Posted on the main thread after an import or a delete.
    static let changed = Notification.Name("DAWBREAKER.ImportedSoundsChanged")

    /// The subfolders and audio files directly in `url`, by name.
    static func contents(of url: URL) -> (folders: [URL], files: [URL]) {
        let items = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        func byName(_ a: URL, _ b: URL) -> Bool { a.lastPathComponent.localizedCaseInsensitiveCompare(b.lastPathComponent) == .orderedAscending }
        let folders = items.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }.sorted(by: byName)
        let files = items.filter { SampleFolders.audioExtensions.contains($0.pathExtension.lowercased()) }.sorted(by: byName)
        return (folders, files)
    }

    /// Every audio file under the folder (for the Library index and Favorites).
    func allFiles(limit: Int = 20_000) -> [URL] {
        var out: [URL] = []
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return [] }
        for case let url as URL in walker where SampleFolders.audioExtensions.contains(url.pathExtension.lowercased()) {
            out.append(url)
            if out.count >= limit { break }
        }
        return out
    }

    /// A tempo written in the file name ("Funk Drums 96 BPM", "loop_120bpm"), for the Loops list.
    static func tempo(inName name: String) -> Int? {
        let lower = name.lowercased()
        guard let r = lower.range(of: #"(\d{2,3})\s*-?\s*bpm"#, options: .regularExpression) else { return nil }
        let digits = lower[r].filter(\.isNumber)
        guard let v = Int(digits), (40...300).contains(v) else { return nil }
        return v
    }

    /// Copies files and folders picked in Files (background; `done` on the main thread with
    /// how many sounds came in and how many were skipped). Each copied sound is then analysed
    /// (tempo, key, scale) in the background (Model/AudioAnalysisCenter.swift).
    func importFiles(_ urls: [URL], done: @escaping (Int, Int) -> Void) {
        let root = folder
        FileLoading.queue.async {
            var count = 0, skipped = 0
            var copied: [URL] = []
            func copy(_ url: URL, into dir: URL) {
                if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                    let sub = ImportedSounds.free(dir.appendingPathComponent(url.lastPathComponent, isDirectory: true))
                    try? FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
                    let items = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
                    for item in items { copy(item, into: sub) }
                    return
                }
                guard SampleFolders.audioExtensions.contains(url.pathExtension.lowercased()) else { skipped += 1; return }
                guard FileLoading.makeLocal(url, ticket: LoadTicket()) == .local else { skipped += 1; return }
                let target = ImportedSounds.free(dir.appendingPathComponent(url.lastPathComponent))
                if (try? FileManager.default.copyItem(at: url, to: target)) != nil { count += 1; copied.append(target) } else { skipped += 1 }
            }
            for url in urls {
                let access = url.startAccessingSecurityScopedResource()
                copy(url, into: root)
                if access { url.stopAccessingSecurityScopedResource() }
            }
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: ImportedSounds.changed, object: nil)
                copied.forEach { AudioAnalysisCenter.shared.analyse($0) }
                done(count, skipped)
            }
        }
    }

    /// A name not taken yet ("Kick.wav", "Kick 2.wav"…).
    static func free(_ url: URL) -> URL {
        guard FileManager.default.fileExists(atPath: url.path) else { return url }
        let ext = url.pathExtension, base = url.deletingPathExtension().lastPathComponent, dir = url.deletingLastPathComponent()
        for n in 2...9999 {
            let name = ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)"
            let candidate = dir.appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: candidate.path) { return candidate }
        }
        return url
    }

    static func delete(_ url: URL) {
        AudioAnalysisCenter.shared.cancel(url)
        try? FileManager.default.removeItem(at: url)
        LibraryFavorites.shared.remove(LibraryFavorites.importedSoundID(url))
        LibraryFavorites.shared.remove(LibraryFavorites.importedFolderID(url))
        NotificationCenter.default.post(name: ImportedSounds.changed, object: nil)
    }
}
