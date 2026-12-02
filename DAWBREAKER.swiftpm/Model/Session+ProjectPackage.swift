// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Session: Export Project Package… (Model/ProjectPackage.swift has the rules)

extension Session {
    /// Writes the song and every sound it uses into one folder in Bounces and offers it to share.
    /// The song on the deck is not changed.
    func exportProjectPackage() {
        var song = songToWrite()
        let audio = store.audioFolder
        // Where each clip's sound is now: the Audio folder, or its own place (referenced).
        let sources: [(id: UUID, url: URL?)] = song.audioClips.map { c in
            (c.id, c.isReferenced ? playableClipURL(c) : audio.appendingPathComponent(c.fileName))
        }
        var texts: [String] = []
        if let json = try? JSONEncoder().encode(song) { texts.append(String(decoding: json, as: UTF8.self)) }
        for c in song.allChannels {
            if let d = c.instrument?.auState { texts.append(ProjectPackage.text(d)) }
            for case let slot? in c.rack.slots { if let d = slot.auState { texts.append(ProjectPackage.text(d)) } }
        }
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let folder = bounceFileURL(suffix: "").deletingLastPathComponent()
            .appendingPathComponent(ProjectPackage.folderName(song: song.name, stamp: stamp), isDirectory: true)
        let store = self.store
        flash("PACKING \(song.name.uppercased())…")
        FileLoading.queue.async { [weak self] in
            let fm = FileManager.default
            let packAudio = folder.appendingPathComponent(ProjectPackage.audioFolderName, isDirectory: true)
            var missing = 0
            var result: Result<URL, Error>
            do {
                try fm.createDirectory(at: packAudio, withIntermediateDirectories: true)
                var clipFiles = Set<String>()
                for (id, url) in sources {
                    guard let i = song.audioClips.firstIndex(where: { $0.id == id }) else { continue }
                    guard let url, fm.fileExists(atPath: url.path) else { missing += 1; continue }
                    let referenced = song.audioClips[i].isReferenced
                    let name = referenced ? "\(UUID().uuidString).\(url.pathExtension.isEmpty ? "wav" : url.pathExtension)" : song.audioClips[i].fileName
                    if !clipFiles.contains(name) { try fm.copyItem(at: url, to: packAudio.appendingPathComponent(name)) }
                    clipFiles.insert(name)
                    if referenced { song.audioClips[i].source = nil; song.audioClips[i].fileName = name }
                }
                let listing = (try? fm.contentsOfDirectory(atPath: audio.path)) ?? []
                for name in ProjectPackage.namedFiles(available: listing, texts: texts) where !clipFiles.contains(name) {
                    try fm.copyItem(at: audio.appendingPathComponent(name), to: packAudio.appendingPathComponent(name))
                }
                try store.writeProject(song, to: folder.appendingPathComponent("\(ExportSet.cleanName(song.name)).dawbreaker"))
                result = .success(folder)
            } catch {
                try? fm.removeItem(at: folder)
                result = .failure(error)
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                switch result {
                case .success(let url):
                    self.exportURL = url
                    self.flash(missing == 0 ? "PACKAGE READY — \(url.lastPathComponent.uppercased())"
                                            : "PACKAGE READY — \(missing) OFFLINE SOUND\(missing == 1 ? "" : "S") LEFT OUT")
                case .failure(let e):
                    self.flash("PACKAGE FAILED — \(e.localizedDescription.uppercased())")
                }
            }
        }
    }
}
