// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Sounds opened from other apps (Share › DAWBREAKER, Open In)
//
// Info.plist lists DAWBREAKER for audio files (rank Alternate, so it is never the default
// player) and opens documents in place. A sound shared from Files or any other app arrives here:
//   - The original file (opened in place from Files, an external drive, iCloud Drive) with
//     Settings › General › Sample Files on Reference in Place: brought down from iCloud if it has
//     to be, then placed at the playhead and played where it is (Model/SampleReference.swift).
//     Nothing is copied.
//   - A copy iOS made in Documents/Inbox (another app's share sheet has no original to point
//     at), or Copy into Project: copied, off the main thread, into Library › Samples › Opened
//     (Documents/Samples/Opened), so it stays in the Library for later drags, then placed the
//     same way. With Reference in Place the clip plays that Library copy (one copy, not two).
// Names that carry tempo and key are read the same way (Model/SoundNameTags.swift).
// Anything that isn't audio (projects, chain presets) is left to whoever handles it.

extension Session {
    static func isOpenableAudio(_ url: URL) -> Bool {
        url.isFileURL && SampleFolders.audioExtensions.contains(url.pathExtension.lowercased())
    }

    /// Main thread. `true` when `url` was a sound and is on its way in.
    @discardableResult
    func openSharedAudio(_ url: URL) -> Bool {
        guard Session.isOpenableAudio(url) else { return false }
        if AppSettings.shared.sampleImportMode == .referenceInPlace, sampleOrigin(url) == .original {
            flash("OPENING \(url.lastPathComponent.uppercased())…")
            FileLoading.whenLocal([url], bookmark: nil) { [weak self] ready in
                guard let self else { return }
                guard let url = ready.first else { self.flash("COULDN'T OPEN \(url.lastPathComponent.uppercased())"); return }
                self.importAudio(from: url, trackID: self.sharedAudioTarget, atBeat: self.playheadBeats)
            }
            return true
        }
        let folder = ImportedSounds.samples.folder.appendingPathComponent(SoundNameTags.openedFolderName, isDirectory: true)
        flash("OPENING \(url.lastPathComponent.uppercased())…")
        FileLoading.queue.async { [weak self] in
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            var copied: URL? = nil
            let local = FileLoading.makeLocal(url, ticket: LoadTicket()) == .local
            let refusal = local ? ImportLimits.refusal(url, kind: .audio) : nil
            if local, refusal == nil {
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let target = ImportedSounds.free(folder.appendingPathComponent(url.lastPathComponent))
                if (try? FileManager.default.copyItem(at: url, to: target)) != nil { copied = target }
            }
            // A copy iOS made for us in Documents/Inbox is ours to clear once it is in the Library.
            if copied != nil,
               let inbox = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?.appendingPathComponent("Inbox", isDirectory: true),
               let owned = InputPath.inside(inbox, url.lastPathComponent, media: true),
               owned.resolvingSymlinksInPath().standardizedFileURL == url.resolvingSymlinksInPath().standardizedFileURL {
                try? FileManager.default.removeItem(at: url)
            }
            DispatchQueue.main.async {
                guard let self else { return }
                guard let copied else { self.flash(refusal ?? "COULDN'T OPEN \(url.lastPathComponent.uppercased())"); return }
                NotificationCenter.default.post(name: ImportedSounds.changed, object: nil)
                self.importAudio(from: copied, trackID: self.sharedAudioTarget, atBeat: self.playheadBeats)
            }
        }
        return true
    }

    /// The selected track when it is an audio track (the sound lands there), else nil (a new one).
    private var sharedAudioTarget: UUID? {
        selectedChannelID.flatMap { project.track($0)?.kind == .audio ? $0 : nil }
    }
}
