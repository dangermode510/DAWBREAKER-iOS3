// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AVFoundation
import Combine
import CoreGraphics
import Foundation
import UIKit

// MARK: - Session: project files (Projects menu, save, open, recovery) and importing audio

extension Session {
    // MARK: Projects menu

    func renameProject(_ name: String) {
        edit("Rename project") { $0.name = name }
    }

    /// Saves the project on screen (if it has anything in it) and loads `url` onto the deck.
    func load(projectAt url: URL) {
        stop()
        open(url)
    }

    /// The song with everything it is set to right now: every plug-in's live state (AUv3
    /// fullState, stock faces, plug-ins out of the graph) and where it was left.
    func songToWrite() -> Project {
        var p = project
        engine.collectPluginStates(into: &p)
        p.view = currentProjectView()
        return p
    }

    func save() {
        let p = songToWrite()
        do {
            try store.save(p)
            project = p
            lastWritten = p
            lastSongOnDisk = p
            autosave.wrote()
            lastSaveError = nil
        } catch {
            lastSaveError = error.localizedDescription
        }
    }

    /// Before another song takes the deck (open, new, the Projects page), the one on it is saved
    /// when it holds anything or already has a file, so leaving it never loses a setting.
    func saveBeforeLeaving() {
        guard !project.tracks.isEmpty || FileManager.default.fileExists(atPath: store.url(for: project).path) else { return }
        save()
    }

    /// Opens a saved song (the one on the deck is saved first), or its newer autosave.
    func open(_ url: URL) {
        saveBeforeLeaving()
        do {
            startSong(try store.loadLatest(url))
        } catch {
            lastSaveError = error.localizedDescription
        }
    }

    /// A new empty song (the one on the deck is saved first).
    func newProject() {
        saveBeforeLeaving()
        startSong(Project.new())
    }

    /// `p` becomes the song on the deck (opened, recovered or new): no undo history, its own
    /// track windows where they were left, and the view it was left in (else the first track
    /// focused, the playhead at the start).
    private func startSong(_ p: Project) {
        history.clear()
        selectedNoteIDs = []
        deferPlugins(for: p)
        commit(p)
        engine.forgetHeldPluginStates()
        lastWritten = p
        lastSongOnDisk = p
        takeTrackWindows(of: p)
        restoreProjectView(p.view?.pruned(to: p))
        autoAnalyseSong()      // readouts for clips not analysed yet (Model/Session+AutoAnalysis.swift)
    }

    // MARK: Where the song was left (Model/ProjectRecall.swift)

    func currentProjectView() -> ProjectViewState {
        var v = ProjectViewState()
        v.tracksPointsPerBeat = arrangeScroll.pointsPerBeat
        v.tracksScrollBeats = arrangeScroll.beats
        v.tracksScrollY = arrangeScroll.y
        v.playheadBeats = playheadBeats
        v.focusedTrackID = selectedChannelID
        v.automationView = automationView
        v.automationLanes = automationTarget
        v.metronomeOn = metronomeOn
        v.arrangeSnap = arrangeSnap
        v.editorSnap = editorSnap
        v.editorPointsPerBeat = editorPointsPerBeat
        v.editorRowHeight = editorRowHeight
        v.followArrange = followArrange
        v.followRoll = followRoll
        v.followAudio = audioEditor.follow
        v.ghostNotesOn = ghostNotesOn
        v.showMasterTrack = showMasterTrack
        v.newNoteVelocity = noteVelocity
        v.editorOpen = editorOpen
        v.mixerOpen = mixerPaneOpen
        v.pluginAreaOpen = pluginAreaOpen
        v.inspectorOpen = inspectorOpen
        v.browserOpen = browserOpen
        v.editorHeight = editorHeight
        v.mixerHeight = mixerHeight
        v.pluginHeight = pluginHeight
        return v
    }

    /// Puts the song's view back; nil (a new song, or one saved before views were kept) focuses
    /// the first track with the playhead at the start and leaves the rest as it is.
    func restoreProjectView(_ saved: ProjectViewState?) {
        guard let v = saved else {
            select(project.tracks.first?.id)
            engine.post(.returnToStart)
            return
        }
        let zoom = min(max(v.tracksPointsPerBeat, ZoomLock.minPointsPerBeat), ZoomLock.maxPointsPerBeat)
        arrangeScroll.set(BeatMap(startBeat: v.tracksScrollBeats, pointsPerBeat: zoom))
        if arrangeScroll.y != v.tracksScrollY { arrangeScroll.y = v.tracksScrollY }
        automationView = v.automationView
        automationTarget = v.automationLanes
        if metronomeOn != v.metronomeOn { metronomeOn = v.metronomeOn; engine.setMetronome(v.metronomeOn) }
        arrangeSnap = v.arrangeSnap
        editorSnap = v.editorSnap
        editorPointsPerBeat = v.editorPointsPerBeat
        editorRowHeight = v.editorRowHeight
        followArrange = v.followArrange
        followRoll = v.followRoll
        if audioEditor.follow != v.followAudio { audioEditor.follow = v.followAudio }
        ghostNotesOn = v.ghostNotesOn
        showMasterTrack = v.showMasterTrack
        noteVelocity = NoteVelocity.clamped(v.newNoteVelocity)
        editorHeight = v.editorHeight
        mixerHeight = v.mixerHeight
        pluginHeight = v.pluginHeight
        editorOpen = v.editorOpen
        mixerPaneOpen = v.mixerOpen
        pluginAreaOpen = v.pluginAreaOpen
        inspectorOpen = v.inspectorOpen
        browserOpen = v.browserOpen && !v.inspectorOpen
        select(v.focusedTrackID ?? project.tracks.first?.id)
        engine.post(.locate(beats: v.playheadBeats))
    }

    // MARK: Autosave and the app leaving the screen

    /// Any change to the song arms one autosave (`AutosaveRule`); more changes before it is due ride along.
    func projectChanged() {
        if autosave.changed() { armAutosave() }
    }

    /// A plug-in moved on its own face or by its own preset menu: its state is not in the song
    /// until it is collected, so an autosave is armed for it too.
    func pluginStateTouched() {
        if autosave.changed(plugin: true) { armAutosave() }
    }

    /// An AUv3 window is open: every `AutosaveRule.externalWindowSeconds` its state is autosaved
    /// (only if it changed is a song write cheap; playback waits for the stop, like automation).
    func watchExternalPluginWindows() {
        let external = trackWindows.plugins.contains { project.pluginSlot($0)?.source.isExternal == true }
        if external, externalWindowWatch == nil {
            externalWindowWatch = Timer.scheduledTimer(withTimeInterval: AutosaveRule.externalWindowSeconds, repeats: true) { [weak self] _ in
                self?.pluginStateTouched()
            }
        } else if !external, let watch = externalWindowWatch {
            watch.invalidate()
            externalWindowWatch = nil
        }
    }

    private func armAutosave() {
        DispatchQueue.main.asyncAfter(deadline: .now() + AutosaveRule.delay) { [weak self] in self?.autosaveDue() }
    }

    private func autosaveDue() {
        switch autosave.due(dragging: gestureBefore != nil || liveEditBase != nil, songChanged: project != lastWritten,
                            playing: isTransportPlaying) {
        case .wait: armAutosave()
        case .nothing: break
        case .write: writeAutosave(wait: false)
        }
    }

    /// Writes the autosave with every live plug-in state now (`wait`: before returning).
    func writeAutosave(wait: Bool) {
        lastWritten = project
        autosave.wrote()
        let p = songToWrite()
        guard p != lastSongOnDisk else { return }
        lastSongOnDisk = p
        store.writeAutosave(p, wait: wait)
    }

    /// The app went to the background or is closing: the song is saved to its file (as when
    /// another song is opened) and its autosave written, every plug-in's state included, so
    /// reopening or recovering it brings back everything.
    func appLeaving() {
        saveBeforeLeaving()
        writeAutosave(wait: true)
    }

    /// Deletes a saved project: its file, its autosave and every cached deck tape of it.
    /// Deleting the project that is open (on the deck) first ejects its tape and opens the
    /// newest other project, or a new empty "Untitled" when it was the last one, so nothing
    /// saves the deleted project back. Returns the file of the project open afterwards.
    @discardableResult
    func deleteProject(at url: URL) -> URL {
        let target = url.standardizedFileURL
        let doomedID = (try? store.load(url))?.id
        let isOpen = store.url(for: project).standardizedFileURL == target
        if isOpen {
            tapeDeck.eject()
            stop()
            store.deleteProject(url, id: doomedID ?? project.id)
            if let next = store.listProjects().first(where: { $0.standardizedFileURL != target }) {
                startSong((try? store.loadLatest(next)) ?? Project.new())
            } else {
                startSong(Project.new())      // Project.new() is named "Untitled"
                save()
            }
        } else {
            store.deleteProject(url, id: doomedID)
        }
        if let doomedID { tapeDeck.forget(projectAt: url, id: doomedID) }
        return store.url(for: project)
    }

    /// Recover: the autosave's song, with every plug-in state and the view it held.
    func acceptRecovery() {
        guard let p = recoveryOffer else { return }
        recoveryOffer = nil
        startSong(p)
    }

    /// Start fresh: that autosave is put aside (kept, never offered or opened again).
    func declineRecovery() {
        guard let p = recoveryOffer else { return }
        recoveryOffer = nil
        store.setAsideAutosave(of: p.id)
    }

    // MARK: Importing audio

    /// Copies an audio file into Documents/Audio, registers it and places a region at `beat`
    /// on `trackID` (or on a new audio track when nil).
    func importAudio(from url: URL, trackID: UUID?, atBeat: Double) {
        guard let clip = copyAudioIntoProject(url) else { return }
        let length = clip.lengthBeats(tempo: project.tempo)
        let region = Region(kind: .audio, name: clip.name, startBeats: snapBeat(atBeat), lengthBeats: max(Region.minimumLengthBeats, length),
                            audioClipID: clip.id)
        let newTrack = newImportTrack(onto: trackID, name: clip.name.uppercased(), regions: [region])
        let wasEmpty = songIsEmpty
        edit("Import \(clip.name)") { p in
            p.audioClips.append(clip)
            if let newTrack { p.tracks.append(newTrack) } else if let trackID { p.update(trackID) { $0.regions.append(region) } }
        }
        if let newTrack { focusTrack(newTrack.id) }
        selectedRegionID = region.id
        growSong(to: region.endBeats)
        flash("\(clip.name.uppercased()) IMPORTED")
        processNewAudio(regionIDs: [region.id], songWasEmpty: wasEmpty)      // analysis, Settings › Project › Flex
    }

    /// The new audio track an import makes (holding `regions`), or nil when `trackID` is an
    /// audio track the regions go onto.
    private func newImportTrack(onto trackID: UUID?, name: String, regions: [Region]) -> Track? {
        if let trackID, project.track(trackID)?.kind == .audio { return nil }
        var track = Track(name: name, kind: .audio)
        track.color = TrackColor.allCases[project.tracks.count % TrackColor.allCases.count]
        track.regions = regions
        return track
    }

    /// Copies an audio file into the project's Audio folder and describes it (the caller has
    /// any security scope open). Says what went wrong and returns nil when it can't.
    private func copyAudioIntoProject(_ url: URL) -> AudioClip? {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let info = AudioClipStore.describe(url) else { flash("COULDN'T READ \(url.lastPathComponent.uppercased())"); return nil }
        let clipID = UUID()
        let fileName = "\(clipID.uuidString).\(url.pathExtension.isEmpty ? "wav" : url.pathExtension)"
        let target = store.audioFolder.appendingPathComponent(fileName)
        do {
            try FileManager.default.copyItem(at: url, to: target)
        } catch {
            flash("IMPORT FAILED: \(error.localizedDescription)")
            return nil
        }
        var clip = AudioClip(id: clipID, name: url.deletingPathExtension().lastPathComponent, fileName: fileName,
                             sampleRate: info.sampleRate, frames: info.frames, channels: info.channels)
        // A sound whose name says its tempo and key: they become the clip's detected values,
        // so Smart Tempo, Fit to Tempo and Key Detect use them as they are (Model/SoundNameTags.swift).
        if SoundNameTags.readsName(url) {
            let named = SoundNameTags.info(name: url.lastPathComponent)
            if let tempo = named.tempo { clip.detectedTempo = Double(tempo) }
            if let root = named.keyRoot { clip.detectedKey = MusicalKey(root: root, minor: named.minor) }
        }
        return clip
    }

    /// A Sample Folder dropped from the Library: its sounds end to end from `atBeat` on one
    /// audio track (`trackID` if it is an audio track, else a new one named `newTrackName`),
    /// as one undo step. Returns how many were placed.
    @discardableResult
    func importAudioFiles(_ urls: [URL], trackID: UUID?, atBeat: Double, newTrackName: String) -> Int {
        let clips = urls.compactMap { copyAudioIntoProject($0) }
        guard !clips.isEmpty else { return 0 }
        let regions = Session.endToEnd(clips.map { ($0.id, $0.name, max(Region.minimumLengthBeats, $0.lengthBeats(tempo: project.tempo))) },
                                       from: snapBeat(atBeat))
        let newTrack = newImportTrack(onto: trackID, name: newTrackName, regions: regions)
        let wasEmpty = songIsEmpty
        edit("Import \(newTrackName)") { p in
            p.audioClips.append(contentsOf: clips)
            if let newTrack { p.tracks.append(newTrack) } else if let trackID { p.update(trackID) { $0.regions.append(contentsOf: regions) } }
        }
        if let newTrack { focusTrack(newTrack.id) }
        selectedRegionID = regions.first?.id
        if let end = regions.last?.endBeats { growSong(to: end) }
        flash("\(clips.count) SOUND\(clips.count == 1 ? "" : "S") FROM \(newTrackName) PLACED")
        processNewAudio(regionIDs: regions.map(\.id), songWasEmpty: wasEmpty)      // analysis, Settings › Project › Flex
        return clips.count
    }
}
