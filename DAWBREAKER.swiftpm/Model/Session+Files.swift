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

    /// The project name's menu › Rename…: the open song takes the typed name, its file is moved
    /// to the new name (everything inside, bookmarks and autosave kept: they go by the song's
    /// id, not its name) and the title, the Projects page and its tapes follow. One undo step;
    /// undo / redo move the file back and forth too (`fileFollowsName`). Returns what is wrong
    /// with the name instead (Model/ProjectRename.swift), changing nothing.
    @discardableResult
    func renameOpenProject(to typed: String) -> String? {
        let name = ProjectRename.cleaned(typed)
        if let problem = ProjectRename.problem(name, current: project.name, takenStems: store.projectStems()) { return problem }
        guard name != project.name else { return nil }
        let before = songToWrite()
        var renamed = before
        renamed.name = name
        do { _ = try store.rename(store.url(for: before), to: name, openProject: before) }
        catch { lastSaveError = error.localizedDescription; return "The project could not be renamed: \(error.localizedDescription)" }
        history.push(before, label: "Rename project")
        commit(renamed)
        didSave(renamed)
        flash("RENAMED \(name.uppercased())")
        return nil
    }

    /// Restore a renamed history state only after its file transaction succeeds.
    func saveRenamedHistoryState(_ renamed: Project) -> Bool {
        do {
            var next = renamed
            next.name = project.name
            _ = try store.rename(store.url(for: project), to: renamed.name, openProject: next)
            return true
        } catch {
            lastSaveError = error.localizedDescription
            flash("RENAME NOT SAVED — \(error.localizedDescription.uppercased())")
            return false
        }
    }

    /// Saves the project on screen (if it has anything in it) and loads `url` onto the deck.
    @discardableResult
    func load(projectAt url: URL) -> Bool {
        // Reject before stop clears transport intent/insertion and finalizes a take.
        // `open` keeps its own guard for callers that do not use this entry point.
        if waitsForExport("OPENING A SONG") { return false }
        stop()
        return open(url)
    }

    /// The song with everything it is set to right now: every plug-in's live state (AUv3
    /// fullState, stock faces, plug-ins out of the graph) and where it was left.
    func songToWrite() -> Project {
        var p = project
        // AUv3 state still uses the exact host collection path. Measure its main-thread
        // cost when Lag Finder is enabled, rather than moving a vendor unit blindly off-main.
        LagFinder.time(.pluginState) { engine.collectPluginStates(into: &p) }
        p.view = currentProjectView()
        return p
    }

    @discardableResult
    func save(offerCopyOnRefusal: Bool = false) -> Bool {
        let p = songToWrite()
        do {
            try store.save(p)
            project = p
            didSave(p)
            return true
        } catch {
            lastSaveError = error.localizedDescription
            flash("NOT SAVED — \(error.localizedDescription.uppercased())")
            // Only an explicit user Save/Projects action may present recovery, never
            // autosave or backgrounding. The original file and live arrangement stay intact.
            if offerCopyOnRefusal, error is ImportLimits.Refused { savingProjectAs = true }
            return false
        }
    }

    func didSave(_ p: Project) {
        autosaveGeneration &+= 1
        managerPlaceholderID = nil
        lastWritten = p
        lastSongOnDisk = p
        autosave.wrote()
        lastSaveError = nil
    }

    /// A clean parked studio is not a project, even if an actual saved tape is named Untitled.
    var studioIsParked: Bool { managerPlaceholderID == project.id && project == lastWritten }

    /// File identity, not the display name, identifies the actual active tape.
    func isCurrentSavedTape(_ url: URL) -> Bool {
        guard !studioIsParked, ProjectStore.sameTapeLocation(store.url(for: project), url),
              let saved = try? store.load(url) else { return false }
        return saved.id == project.id
    }

    /// Do not discard a dirty deck if its save fails. A mere filename collision is not
    /// evidence that the placeholder belongs to that file.
    @discardableResult
    func saveBeforeLeaving(offerCopyOnRefusal: Bool = false) -> Bool {
        guard !studioIsParked else { return true }
        guard !project.tracks.isEmpty || (lastWritten.map { project != $0 } ?? false) ||
              FileManager.default.fileExists(atPath: store.url(for: project).path) ||
              FileManager.default.fileExists(atPath: store.autosaveURL(for: project.id).path) else { return true }
        return save(offerCopyOnRefusal: offerCopyOnRefusal)
    }

    /// Projects is a tape manager, not the arrangement. After a successful save it
    /// releases the active song. On failure the live draft remains available to resume.
    func enterProjectsManager() {
        guard !studioIsParked else { return }
        stop()
        if saveBeforeLeaving() { parkStudio() }
    }

    func parkStudio() {
        startSong(Project.new())
        managerPlaceholderID = project.id
        lastWritten = project
        lastSongOnDisk = nil
        autosave.wrote()
    }

    /// Opens a saved song (the one on the deck is saved first), or its newer autosave.
    @discardableResult
    func open(_ url: URL) -> Bool {
        // The export plays this song: another one can't take its place until the file is done.
        if waitsForExport("OPENING A SONG") { return false }
        guard saveBeforeLeaving() else { return false }
        do {
            startSong(try store.loadLatest(url))
            return true
        } catch {
            // A damaged file: its newest backup that reads opens instead (Model/ProjectVersions.swift);
            // the damaged original is kept; the next Save can restore it only through the
            // store's explicitly verified recovery identity.
            let name = url.deletingPathExtension().lastPathComponent
            if let copy = store.newestReadableCopy(named: name) {
                store.allowRecoveredSave(copy.project, at: url)
                startSong(copy.project)
                flash("THE SONG FILE COULD NOT BE READ — OPENED ITS BACKUP FROM \(ProjectVersions.dateText(copy.version.date).uppercased())")
                return true
            } else {
                lastSaveError = error.localizedDescription
                flash("SONG DID NOT OPEN — \(error.localizedDescription.uppercased())")
                return false
            }
        }
    }

    /// `p` becomes the song on the deck (opened, recovered or new): no undo history, its own
    /// track windows where they were left, and the view it was left in (else the first track
    /// focused, the playhead at the start).
    func startSong(_ p: Project) {
        managerPlaceholderID = nil
        liveLAN?.beforeStartingAnotherProject()
        releaseHeldHotCueMIDIControls()
        hotCueMIDILearn = nil
        history.clear()
        autosaveGeneration &+= 1
        lastSaveError = nil
        clipLocator.reset()      // the last song's referenced files close; this one's are looked up by commit
        selectedNoteIDs = []
        deferPlugins(for: p)
        // A song always opens with its effects in (global FX bypass is never saved).
        fxBypassLatched = false; fxBypassPressedAt = nil; engine.globalFXBypass = false; fxBypassVersion += 1
        pluginCompare = [:]; pluginOpenedState = [:]; comparingOpened = []     // A/B banks belong to the last song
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
        v.dragEditMode = dragEditMode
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
    /// the first track with the playhead at the start, puts every snap on Smart (a new song
    /// never inherits the last song's grid) and leaves the rest as it is.
    /// The audio editor's snap isn't saved with the song, so every song opens it on Smart.
    func restoreProjectView(_ saved: ProjectViewState?) {
        arrangeScroll.preservesSelectionViewport = false
        // A project switch must not let an old range restore clip IDs in the new project.
        if laneSelect != nil { EdgeScroller.shared.stop() }
        laneSelect = nil; rubberBand = nil; rubberBandLead = nil; tracksMarquee = nil
        rubberBandBase = nil; rubberBandRestore = nil
        rubberBandPressAt = PressDown.isDown ? PressDown.downAt : nil
        rubberBandCancelled = PressDown.isDown
        if audioEditor.snap != SnapValue.smartDefault { audioEditor.snap = SnapValue.smartDefault }
        guard let v = saved else {
            arrangeScroll.set(BeatMap(startBeat: 0, pointsPerBeat: ZoomGrid.initialPointsPerBeat))
            arrangeSnap = SnapValue.smartDefault
            dragEditMode = .grid
            editorSnap = SnapValue.smartDefault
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
        dragEditMode = v.dragEditMode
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
        liveLAN?.projectChanged()
    }

    /// A plug-in moved on its own face or by its own preset menu: its state is not in the song
    /// until it is collected, so an autosave is armed for it too.
    func pluginStateTouched() {
        if autosave.changed(plugin: true) { armAutosave() }
        liveLAN?.nativeStockTouched()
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
                            playing: isTransportPlaying || engine.offlineRenderActive) {
        case .wait: armAutosave()
        case .nothing: break
        case .write: writeAutosave(wait: false)
        }
    }

    /// Writes the autosave with every live plug-in state now (`wait`: before returning).
    func writeAutosave(wait: Bool) {
        guard !studioIsParked, !(projectsPageShowing && projectsDeck.dubbing) else { return }
        managerPlaceholderID = nil
        let snapshot = project
        let p = songToWrite()
        guard p != lastSongOnDisk else { return }
        autosaveGeneration &+= 1
        let generation = autosaveGeneration
        store.writeAutosave(p, wait: wait) { [weak self] result in
            guard let self, self.project.id == p.id, self.autosaveGeneration == generation else { return }
            switch result {
            case .success:
                self.lastWritten = snapshot
                self.lastSongOnDisk = p
                self.lastSaveError = nil
            case .failure(let error):
                self.lastSaveError = error.localizedDescription
                self.flash("AUTOSAVE FAILED — \(error.localizedDescription.uppercased())")
                // Do not declare the failed snapshot written. Retry once due again even
                // for plugin-only changes, and preserve newer changes already armed.
                if self.autosave.changed(plugin: true) { self.armAutosave() }
            }
        }
    }

    /// The app went to the background or is closing: the song is saved to its file (as when
    /// another song is opened) and its autosave written, every plug-in's state included, so
    /// reopening or recovering it brings back everything.
    func appLeaving() {
        guard !studioIsParked, !(projectsPageShowing && projectsDeck.dubbing) else { return }
        saveBeforeLeaving()
        writeAutosave(wait: true)
    }

    /// Deletion never opens another song and never creates an unsolicited Untitled tape.
    /// Preserve the live studio if the disk deletion fails.
    @discardableResult
    func deleteProject(at url: URL) -> Bool {
        let isOpen = isCurrentSavedTape(url)
        let doomedID = (try? store.load(url))?.id
        if isOpen { stop() }
        guard store.deleteProject(url, id: doomedID) else {
            flash("PROJECT COULD NOT BE DELETED")
            return false
        }
        if isOpen { parkStudio() }
        projectsDeck.forget(projectAt: url)
        return true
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

    /// Takes an audio file into the song (referenced where it lives, or copied into the Audio
    /// folder: Model/Session+SampleReference.swift › takeAudio), registers it and places a region
    /// at `beat` on `trackID` (or on a new audio track when nil). `scope`: the Library Sample
    /// Folder's bookmark the file came through.
    func importAudio(from url: URL, trackID: UUID?, atBeat: Double, scope: Data? = nil) {
        guard let clip = takeAudio(url, scope: scope) else { return }
        let length = clip.lengthBeats(tempo: project.tempo)
        let region = Region(kind: .audio, name: clip.name, startBeats: snapBeat(atBeat), lengthBeats: max(Region.minimumLengthBeats, length),
                            audioClipID: clip.id)
        let newTrack = newImportTrack(onto: trackID, name: clip.name.uppercased(), regions: [region])
        edit("Import \(clip.name)") { p in
            p.audioClips.append(clip)
            if let newTrack { p.tracks.append(newTrack) } else if let trackID { p.update(trackID) { $0.regions.append(region) } }
        }
        if let newTrack { focusTrack(newTrack.id) }
        selectedRegionID = region.id
        growSong(to: region.endBeats)
        flash("\(clip.name.uppercased()) IMPORTED")
        processNewAudio(regionIDs: [region.id])      // analysis, Settings › Project › Flex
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

    /// A Sample Folder dropped from the Library: its sounds end to end from `atBeat` on one
    /// audio track (`trackID` if it is an audio track, else a new one named `newTrackName`),
    /// as one undo step. Returns how many were placed.
    @discardableResult
    func importAudioFiles(_ urls: [URL], trackID: UUID?, atBeat: Double, newTrackName: String, scope: Data? = nil) -> Int {
        let clips = urls.compactMap { takeAudio($0, scope: scope) }
        guard !clips.isEmpty else { return 0 }
        let regions = Session.endToEnd(clips.map { ($0.id, $0.name, max(Region.minimumLengthBeats, $0.lengthBeats(tempo: project.tempo))) },
                                       from: snapBeat(atBeat))
        let newTrack = newImportTrack(onto: trackID, name: newTrackName, regions: regions)
        edit("Import \(newTrackName)") { p in
            p.audioClips.append(contentsOf: clips)
            if let newTrack { p.tracks.append(newTrack) } else if let trackID { p.update(trackID) { $0.regions.append(contentsOf: regions) } }
        }
        if let newTrack { focusTrack(newTrack.id) }
        selectedRegionID = regions.first?.id
        if let end = regions.last?.endBeats { growSong(to: end) }
        flash("\(clips.count) SOUND\(clips.count == 1 ? "" : "S") FROM \(newTrackName) PLACED")
        processNewAudio(regionIDs: regions.map(\.id))      // analysis, Settings › Project › Flex
        return clips.count
    }
}
