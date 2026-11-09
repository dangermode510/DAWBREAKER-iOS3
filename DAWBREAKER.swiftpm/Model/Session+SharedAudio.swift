// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Sounds opened from other apps (Share › DAWBREAKER, Open In)
//
// Info.plist lists DAWBREAKER for audio files (rank Alternate, so it is never the default
// player). A sound shared from Splice, Files or any other app arrives here:
//   1. copied, off the main thread, into Library › Samples › Opened (Documents/Samples/Opened),
//      so it stays in the Library for later drags;
//   2. placed at the playhead on the selected audio track, or on a new audio track, as one undo
//      step (the normal import: the project gets its own copy).
// Splice names carry tempo and key; files in Opened are read that way (Model/SpliceSounds.swift).
// Anything that isn't audio (projects, chain presets) is left to whoever handles it.

extension Session {
    static func isOpenableAudio(_ url: URL) -> Bool {
        url.isFileURL && SampleFolders.audioExtensions.contains(url.pathExtension.lowercased())
    }

    /// Main thread. `true` when `url` was a sound and is on its way in.
    @discardableResult
    func openSharedAudio(_ url: URL) -> Bool {
        guard Session.isOpenableAudio(url) else { return false }
        let folder = ImportedSounds.samples.folder.appendingPathComponent(SpliceSounds.openedFolderName, isDirectory: true)
        flash("OPENING \(url.lastPathComponent.uppercased())…")
        FileLoading.queue.async { [weak self] in
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            var copied: URL? = nil
            if FileLoading.makeLocal(url, ticket: LoadTicket()) == .local {
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let target = ImportedSounds.free(folder.appendingPathComponent(url.lastPathComponent))
                if (try? FileManager.default.copyItem(at: url, to: target)) != nil { copied = target }
            }
            // A copy iOS made for us in Documents/Inbox is ours to clear once it is in the Library.
            if copied != nil, url.deletingLastPathComponent().lastPathComponent == "Inbox" {
                try? FileManager.default.removeItem(at: url)
            }
            DispatchQueue.main.async {
                guard let self else { return }
                guard let copied else { self.flash("COULDN'T OPEN \(url.lastPathComponent.uppercased())"); return }
                NotificationCenter.default.post(name: ImportedSounds.changed, object: nil)
                let target = self.selectedChannelID.flatMap { self.project.track($0)?.kind == .audio ? $0 : nil }
                self.importAudio(from: copied, trackID: target, atBeat: self.playheadBeats)
            }
        }
        return true
    }
}
