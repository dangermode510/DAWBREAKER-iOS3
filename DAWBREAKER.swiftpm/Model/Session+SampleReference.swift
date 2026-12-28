// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Session: sounds played from where they live (reference in place)
//
// Every sound that comes into the song goes through `takeAudio`: with Settings › General ›
// Sample Files on Reference in Place (the default) the user's own file is bookmarked and played
// where it is; a copy iOS handed over (share sheet, another app's drag) or Copy into Project
// mode copies it into the project's Audio folder as before. The rules and what iPadOS allows:
// Model/SampleReference.swift. Opening the files: Model/ClipLocator.swift.
//
// Clip menu items for referenced clips (UI/AudioClipMenu.swift › SampleFileMenuItems):
//   Relink…                          pick the file again (the clip keeps its regions and edits)
//   Find Offline Sounds in Folder…   pick a folder; every offline sound found there is relinked
//   Copy into Project                the project gets its own copy (to take a song off the drive)

extension Session {
    /// Main thread. The file a clip plays, or nil while a referenced clip is offline or still
    /// being looked up (the engine leaves it silent).
    func playableClipURL(_ clip: AudioClip) -> URL? {
        guard clip.isReferenced else { return InputPath.inside(store.audioFolder, clip.fileName, media: true) }
        return clipLocator.url(clip.id)
    }

    /// Main thread. The song's referenced clips not looked up yet are looked up in the
    /// background; when they are, the engine loads the ones that came online, stale bookmarks
    /// are saved fresh (no undo step), and offline ones are reported once. Called by `commit`.
    func locateClips() {
        clipLocator.recheck = { [weak self] in self?.recheckOfflineClips(announce: true) }
        clipLocator.sync(project.audioClips) { [weak self] result in self?.clipsLocated(result, announceBack: false) }
    }

    /// The app came back to the front, or the look-again timer: offline clips are looked for again.
    func recheckOfflineClips(announce: Bool) {
        clipLocator.recheckOffline(project.audioClips) { [weak self] result in
            guard let self else { return }
            // A recheck that still finds nothing says nothing (it runs every few seconds).
            self.clipsLocated(ClipLocator.Result(opened: result.opened, missing: [], refreshed: result.refreshed), announceBack: announce)
        }
    }

    private func clipsLocated(_ result: ClipLocator.Result, announceBack: Bool) {
        if !result.refreshed.isEmpty {
            changeClipsQuietly { p in
                for i in p.audioClips.indices { if let s = result.refreshed[p.audioClips[i].id] { p.audioClips[i].source = s } }
            }
        }
        if !result.opened.isEmpty {
            engine.apply(project)
            structureVersion += 1
            autoAnalyseSong(only: Set(result.opened))
            if announceBack { flash(SampleReferenceRules.backOnlineMessage(count: result.opened.count)) }
        }
        if !result.missing.isEmpty {
            let volumes = result.missing.map { clipLocator.offlineVolumes[$0] ?? "" }
            flash(SampleReferenceRules.offlineMessage(count: result.missing.count, volumes: volumes))
        }
    }

    /// A change to clips that is not an edit (readouts, refreshed bookmarks): written into the
    /// song and every undo / redo state that holds them, so undo never takes it away. Saved
    /// with the next autosave. Returns whether anything changed.
    @discardableResult
    func changeClipsQuietly(_ fill: (inout Project) -> Void) -> Bool {
        var copy = project
        fill(&copy)
        guard copy != project else { return false }
        project = copy
        if liveEditBase != nil { fill(&liveEditBase!) }
        history.patchAll(fill)
        structureVersion += 1
        return true
    }

    // MARK: Taking a sound in

    /// Main thread, the file on the iPad (FileLoading) and any security scope it needs open:
    /// the clip for `url`, referenced where it lives or copied into the Audio folder (Settings ›
    /// General › Sample Files and what iPadOS allows, Model/SampleReference.swift). `scope`:
    /// the Library Sample Folder's bookmark it came through. Says what went wrong and returns
    /// nil when it can't be read.
    func takeAudio(_ url: URL, scope: Data? = nil) -> AudioClip? {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        if let why = ImportLimits.refusal(url, kind: .audio, checkExtension: false) { flash(why); return nil }
        guard let info = AudioClipStore.describe(url) else { flash("COULDN'T READ \(url.lastPathComponent.uppercased())"); return nil }
        let clipID = UUID()
        var clip = AudioClip(id: clipID, name: url.deletingPathExtension().lastPathComponent, fileName: url.lastPathComponent,
                             sampleRate: info.sampleRate, frames: info.frames, channels: info.channels)
        clip.stemOrigin = .imported
        if let source = referenceSource(for: url, scope: scope) {
            clip.source = source
            clipLocator.adopt(clipID, source: source, url: url)
        } else {
            guard let fileName = copyIntoAudioFolder(url, clipID: clipID) else { return nil }
            clip.fileName = fileName
        }
        clip.masterPitchDrum = MasterPitchRules.importedDrumClassification(url, scope: scope)
        // A sound whose name says its tempo and key: they become the clip's detected values,
        // so Smart Tempo, Fit to Tempo and Key Detect use them as they are (Model/SoundNameTags.swift).
        if SoundNameTags.readsName(url) {
            let named = SoundNameTags.info(name: url.lastPathComponent)
            if let tempo = named.tempo { clip.detectedTempo = Double(tempo) }
            if let root = named.keyRoot { clip.detectedKey = MusicalKey(root: root, minor: named.minor) }
        }
        return clip
    }

    /// Where `url` sits as far as referencing goes (Model/SampleReference.swift).
    func sampleOrigin(_ url: URL) -> SampleOrigin {
        SampleReferences.origin(of: url, documents: clipLocator.documents, audioFolder: store.audioFolder)
    }

    /// The source a referenced clip keeps for `url`, or nil when it is copied instead (the
    /// setting, a copy iOS handed over, or a file iOS won't bookmark).
    private func referenceSource(for url: URL, scope: Data?) -> ClipSource? {
        let origin = sampleOrigin(url)
        guard SampleReferenceRules.references(origin, mode: AppSettings.shared.sampleImportMode) else { return nil }
        var stale = false
        let root = scope.flatMap { try? URL(resolvingBookmarkData: $0, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) }
        return ClipLocator.source(for: url, origin: origin, folderBookmark: scope, folderRoot: root, documents: clipLocator.documents)
    }

    /// Copies `url` into the Audio folder as `<clip id>.<ext>`; the new file's name, or nil
    /// (said in the control bar) when it can't.
    private func copyIntoAudioFolder(_ url: URL, clipID: UUID) -> String? {
        let fileName = "\(clipID.uuidString).\(url.pathExtension.isEmpty ? "wav" : url.pathExtension)"
        let target = store.audioFolder.appendingPathComponent(fileName)
        do {
            try FileManager.default.createDirectory(at: store.audioFolder, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: url, to: target)
        } catch {
            flash("IMPORT FAILED: \(error.localizedDescription)")
            return nil
        }
        return fileName
    }

    // MARK: Relink, Find in Folder, Copy into Project

    /// The referenced clip a region plays, if it is one.
    func referencedClip(regionID: UUID, trackID: UUID) -> AudioClip? {
        guard let region = project.track(trackID)?.region(regionID), let clip = audioClip(for: region), clip.isReferenced else { return nil }
        return clip
    }

    /// Relink…: `url` (picked in Files) becomes the clip's file. The clip keeps its id, so every
    /// region, edit and readout stays; its length is read again. One undo step.
    func relinkClip(_ clipID: UUID, to url: URL) {
        guard let old = project.audioClips.first(where: { $0.id == clipID }) else { return }
        let ticket = SampleReferenceEditTicket(projectID: project.id, epoch: clipLocator.projectEpoch, clips: [old])
        FileLoading.whenLocal([url], bookmark: nil) { [weak self] ready in
            guard let self, let url = ready.first,
                  ticket.matches(projectID: self.project.id, epoch: self.clipLocator.projectEpoch, clips: self.project.audioClips) else { return }
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            guard let info = AudioClipStore.describe(url) else { self.flash("COULDN'T READ \(url.lastPathComponent.uppercased())"); return }
            let origin = self.sampleOrigin(url)
            guard let source = ClipLocator.source(for: url, origin: origin, documents: self.clipLocator.documents) else {
                self.flash("COULDN'T LINK \(url.lastPathComponent.uppercased())"); return
            }
            self.clipLocator.adopt(clipID, source: source, url: url)
            self.engine.clips.forget(clipID)       // the new file loads in its place
            self.edit("Relink \(old.name)") { p in
                guard let i = p.audioClips.firstIndex(where: { $0.id == clipID }) else { return }
                p.audioClips[i].stemOrigin = p.audioClips[i].effectiveStemOrigin
                p.audioClips[i].source = source
                p.audioClips[i].fileName = url.lastPathComponent
                p.audioClips[i].sampleRate = info.sampleRate
                p.audioClips[i].frames = info.frames
                p.audioClips[i].channels = info.channels
            }
            self.flash("\(old.name.uppercased()) RELINKED")
        }
    }

    /// Find Offline Sounds in Folder…: every offline sound whose file is found under `folder`
    /// (same name, best matching path, Model/SampleReference.swift › matches) is relinked to it:
    /// the song's clips as one undo step, samplers' sounds in the app's reference list (every
    /// sampler using one loads it again). The folder is kept as each one's second way back.
    func relinkOfflineClips(inFolder folder: URL) {
        let wanted = project.audioClips.filter { clipLocator.offline.contains($0.id) && $0.isReferenced }
        let samplers = SampleReferences.shared.offline
        let ticket = SampleReferenceEditTicket(projectID: project.id, epoch: clipLocator.projectEpoch, clips: wanted)
        let total = wanted.count + samplers.count
        guard total > 0 else { flash(SampleReferenceRules.relinkMessage(found: 0, of: 0)); return }
        let docs = clipLocator.documents
        flash("LOOKING IN \(folder.lastPathComponent.uppercased())…")
        FileLoading.queue.async { [weak self] in
            let access = folder.startAccessingSecurityScopedResource()
            defer { if access { folder.stopAccessingSecurityScopedResource() } }
            let folderBookmark = try? folder.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
            let files = SampleFolders.audioFilesDeep(in: folder)
            let paths = wanted.map { $0.source?.path ?? $0.fileName } + samplers.map(\.source.path)
            let picks = SampleReferenceRules.matches(wanted: paths, candidates: files.map(\.path))
            // The file a pick names, on the iPad and bookmarked, or nil.
            let take: (Int?) -> (URL, ClipSource)? = { pick in
                guard let pick else { return nil }
                let url = files[pick]
                guard FileLoading.makeLocal(url, ticket: LoadTicket()) == .local,
                      let source = ClipLocator.source(for: url, origin: .original, folderBookmark: folderBookmark, folderRoot: folder, documents: docs)
                else { return nil }
                return (url, source)
            }
            var found: [(UUID, URL, ClipSource, (sampleRate: Double, frames: Int64, channels: Int))] = []
            for (clip, pick) in zip(wanted, picks.prefix(wanted.count)) {
                guard let (url, source) = take(pick), let info = AudioClipStore.describe(url) else { continue }
                found.append((clip.id, url, source, info))
            }
            var sounds: [(id: UUID, url: URL, source: ClipSource)] = []
            for (ref, pick) in zip(samplers, picks.dropFirst(wanted.count)) {
                guard let (url, source) = take(pick) else { continue }
                sounds.append((ref.id, url, source))
            }
            DispatchQueue.main.async {
                guard let self,
                      ticket.matches(projectID: self.project.id, epoch: self.clipLocator.projectEpoch, clips: self.project.audioClips) else { return }
                // A quiet automatic recheck may have reopened a sound while the search ran.
                let found = found.filter { self.clipLocator.offline.contains($0.0) }
                var adopted = 0
                if !found.isEmpty {
                    for f in found {
                        self.clipLocator.adopt(f.0, source: f.2, url: f.1)
                        self.engine.clips.forget(f.0)
                    }
                    self.edit(found.count == 1 ? "Relink Sound" : "Relink \(found.count) Sounds") { p in
                        for f in found {
                            guard let i = p.audioClips.firstIndex(where: { $0.id == f.0 }) else { continue }
                            p.audioClips[i].stemOrigin = p.audioClips[i].effectiveStemOrigin
                            p.audioClips[i].source = f.2
                            p.audioClips[i].fileName = f.1.lastPathComponent
                            p.audioClips[i].sampleRate = f.3.sampleRate
                            p.audioClips[i].frames = f.3.frames
                            p.audioClips[i].channels = f.3.channels
                        }
                    }
                    adopted = found.filter { item in self.project.audioClips.contains { $0.id == item.0 && $0.source == item.2 } }.count
                }
                // Registry compare-and-update is atomic under its lock, so a newer automatic
                // reopen or explicit relink cannot be overwritten by stale scan results.
                guard ticket.isCurrent(projectID: self.project.id, epoch: self.clipLocator.projectEpoch) else { return }
                let samplerCount = SampleReferences.shared.relink(sounds, expected: Dictionary(uniqueKeysWithValues: samplers.map { ($0.id, $0.source) }))
                self.flash(SampleReferenceRules.relinkMessage(found: adopted + samplerCount, of: total))
            }
        }
    }

    /// Copy into Project: the clip's file is copied into the Audio folder and the clip plays the
    /// copy from then on (a song that has to leave the drive). One undo step; undo plays the
    /// original again. With several clips selected, every referenced one among them.
    func copyClipsIntoProject(regionID: UUID, trackID: UUID) {
        let ids = Set(audioMenuTargets(regionID: regionID, trackID: trackID).compactMap(\.region.audioClipID))
        let clips = project.audioClips.filter { ids.contains($0.id) && $0.isReferenced }
        copyIntoProject(clips) { [weak self] copied, _ in
            guard let self else { return }
            self.flash(copied == 1 ? "COPIED INTO THE PROJECT" : "\(copied) SOUNDS COPIED INTO THE PROJECT")
        }
    }

    /// Project menu › Collect and Save: every sound the song plays from elsewhere (a drive,
    /// iCloud Drive, another app's folder) is copied into the project's Audio folder, as one undo
    /// step, then the song is saved, so it no longer needs those places. Sounds that are offline
    /// stay referenced and are counted.
    func collectAndSave() {
        let clips = project.audioClips.filter(\.isReferenced)
        guard !clips.isEmpty else {
            if save() { flash("SAVED — EVERY SOUND IS ALREADY IN THE PROJECT") }
            return
        }
        copyIntoProject(clips, label: "Collect and Save") { [weak self] copied, offline in
            guard let self else { return }
            guard self.save() else { return }
            let sounds = copied == 1 ? "1 SOUND" : "\(copied) SOUNDS"
            self.flash(offline == 0 ? "COLLECTED \(sounds) AND SAVED" : "COLLECTED \(sounds) AND SAVED — \(offline) OFFLINE, RELINK THEM FIRST")
        }
    }

    /// Copies `clips`' files into the Audio folder (off the main thread) and points the clips at
    /// the copies in one undo step. `done` gets how many were copied and how many were offline;
    /// it is not called when nothing could be copied (the reason is flashed).
    private func copyIntoProject(_ clips: [AudioClip], label: String? = nil, done: @escaping (_ copied: Int, _ offline: Int) -> Void) {
        let ticket = SampleReferenceEditTicket(projectID: project.id, epoch: clipLocator.projectEpoch, clips: clips)
        let reachable = clips.compactMap { c in playableClipURL(c).map { (c.id, $0, ClipLocator.holdScopes(url: $0, folderBookmark: c.source?.folderBookmark)) } }
        guard !reachable.isEmpty else { flash(clips.isEmpty ? "ALREADY IN THE PROJECT" : "RELINK IT FIRST: THE FILE IS OFFLINE"); return }
        let offline = clips.count - reachable.count
        let folder = store.audioFolder
        FileLoading.queue.async { [weak self] in
            // An independent scope stays open while the copy runs, even if opening another
            // project resets ClipLocator. The batch exclusively owns its generated paths.
            let batch = SampleReferenceCopyBatch(folder: folder)
            for (id, url, close) in reachable {
                batch?.copy(id: id, url: url)
                close()
            }
            DispatchQueue.main.async {
                guard let self,
                      ticket.matches(projectID: self.project.id, epoch: self.clipLocator.projectEpoch, clips: self.project.audioClips) else { return }
                guard let batch else { self.flash("COPY FAILED"); return }
                let copied = batch.publish()
                guard !copied.isEmpty else { self.flash("COPY FAILED"); return }
                self.edit(label ?? (copied.count == 1 ? "Copy into Project" : "Copy \(copied.count) Sounds into Project")) { p in
                    for i in p.audioClips.indices {
                        guard let name = copied[p.audioClips[i].id] else { continue }
                        p.audioClips[i].stemOrigin = p.audioClips[i].effectiveStemOrigin
                        p.audioClips[i].source = nil
                        p.audioClips[i].fileName = name
                    }
                }
                let adopted = Set(self.project.audioClips.compactMap { clip in
                    copied[clip.id] == clip.fileName && clip.source == nil ? clip.id : nil
                })
                batch.keep(adopted)
                guard !adopted.isEmpty,
                      ticket.isCurrent(projectID: self.project.id, epoch: self.clipLocator.projectEpoch) else { return }
                done(adopted.count, offline + reachable.count - adopted.count)
            }
        }
    }
}
