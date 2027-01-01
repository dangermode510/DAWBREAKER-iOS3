// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Session: Export Project Package… (Model/ProjectPackage.swift has the rules)

extension Session {
    /// Writes the song and every sound it uses into one folder in Bounces and offers it to share.
    /// The song on the deck is not changed.
    func exportProjectPackage(savedSong: Project? = nil, locator: ClipLocator? = nil,
                              completion: ((URL?, String) -> Void)? = nil) {
        // Projects exports the selected saved value, not the arrangement's identity or
        // live plug-in state. A private locator holds its referenced sounds during packing.
        var song = savedSong ?? songToWrite()
        let audio = store.audioFolder
        // Where each clip's sound is now: the Audio folder, or its own place (referenced).
        let sources: [(id: UUID, url: URL?)] = song.audioClips.map { c in
            (c.id, savedSong == nil ? playableClipURL(c) :
                (c.isReferenced ? locator?.url(c.id) : InputPath.inside(audio, c.fileName, media: true)))
        }
        var names: [String] = []
        for c in song.allChannels {
            names += ProjectPackage.mediaNames(typeID: c.instrument?.source.internalTypeID, state: c.instrument?.auState)
            for case let slot? in c.rack.slots {
                names += ProjectPackage.mediaNames(typeID: slot.source.internalTypeID, state: slot.auState)
            }
        }
        let mediaNames = names
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let folder = store.documents.appendingPathComponent("Bounces", isDirectory: true)
            .appendingPathComponent(ProjectPackage.folderName(song: song.name, stamp: stamp + "-" + UUID().uuidString.prefix(8)), isDirectory: true)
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
                    guard let url, (try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]))?.isRegularFile == true,
                          (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink != true else { missing += 1; continue }
                    let referenced = song.audioClips[i].isReferenced
                    let name = referenced ? "\(UUID().uuidString).\(url.pathExtension.isEmpty ? "wav" : url.pathExtension)" : song.audioClips[i].fileName
                    guard InputPath.mediaLeaf(name) else { missing += 1; continue }
                    if !clipFiles.contains(name) {
                        guard let target = InputPath.inside(packAudio, name, media: true, existing: false) else { missing += 1; continue }
                        try fm.copyItem(at: url, to: target)
                    }
                    clipFiles.insert(name)
                    if referenced {
                        song.audioClips[i].stemOrigin = song.audioClips[i].effectiveStemOrigin
                        song.audioClips[i].source = nil; song.audioClips[i].fileName = name
                    }
                }
                let listing = (try? fm.contentsOfDirectory(atPath: audio.path)) ?? []
                for name in ProjectPackage.namedFiles(available: listing, references: mediaNames) where !clipFiles.contains(name) {
                    guard let source = InputPath.inside(audio, name, media: true),
                          let target = InputPath.inside(packAudio, name, media: true, existing: false) else { missing += 1; continue }
                    try fm.copyItem(at: source, to: target)
                }
                // A package cannot confer this device's bookmarks or reveal unrelated private paths.
                for i in song.audioClips.indices where song.audioClips[i].isReferenced {
                    let name = (song.audioClips[i].fileName as NSString).lastPathComponent
                    song.audioClips[i].stemOrigin = song.audioClips[i].effectiveStemOrigin
                    song.audioClips[i].source = ClipSource(path: InputPath.mediaLeaf(name) ? name : "Offline.wav")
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
                    let message = missing == 0 ? "PACKAGE READY — \(url.lastPathComponent.uppercased())"
                                               : "PACKAGE READY — \(missing) OFFLINE SOUND\(missing == 1 ? "" : "S") LEFT OUT"
                    if let completion { completion(url, message) }
                    else { self.exportURL = url; self.flash(message) }
                case .failure(let e):
                    let message = "PACKAGE FAILED — \(e.localizedDescription.uppercased())"
                    if let completion { completion(nil, message) }
                    else { self.flash(message) }
                }
            }
        }
    }
}
