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
        if !project.tracks.isEmpty { save() }
        stop()
        open(url)
        engine.post(.returnToStart)
    }

    func save() {
        engine.collectPluginStates(into: &project)
        do {
            try store.save(project)
            lastSaveError = nil
        } catch {
            lastSaveError = error.localizedDescription
        }
    }

    func open(_ url: URL) {
        do {
            let p = try store.load(url)
            history.clear()
            selectedNoteIDs = []
            deferPlugins(for: p)
            commit(p)
            select(p.tracks.first?.id)
            openRackChannelID = nil
        } catch {
            lastSaveError = error.localizedDescription
        }
    }

    func newProject() {
        history.clear()
        selectedNoteIDs = []
        engine.deferredPluginTracks = []
        commit(Project.new())
        select(project.tracks.first?.id)
        openRackChannelID = nil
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
            store.cancelAutosave()
            tapeDeck.eject()
            stop()
            store.deleteProject(url, id: doomedID ?? project.id)
            if let next = store.listProjects().first(where: { $0.standardizedFileURL != target }) {
                open(next)
                engine.post(.returnToStart)
            } else {
                newProject()                  // Project.new() is named "Untitled"
                save()
            }
        } else {
            store.deleteProject(url, id: doomedID)
        }
        if let doomedID { tapeDeck.forget(projectAt: url, id: doomedID) }
        return store.url(for: project)
    }

    func acceptRecovery() {
        guard let p = recoveryOffer else { return }
        recoveryOffer = nil
        history.clear()
        selectedNoteIDs = []
        deferPlugins(for: p)
        commit(p)
        select(p.tracks.first?.id)
    }

    func declineRecovery() { recoveryOffer = nil }

    // MARK: Importing audio

    /// Copies an audio file into Documents/Audio, registers it and places a region at `beat`
    /// on `trackID` (or on a new audio track when nil).
    func importAudio(from url: URL, trackID: UUID?, atBeat: Double) {
        guard let clip = copyAudioIntoProject(url) else { return }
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
        processNewAudio(regionIDs: [region.id])      // Settings › Project › Flex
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
        // A Splice sound's name says its tempo and key: they become the clip's detected values,
        // so Smart Tempo, Fit to Tempo and Key Detect use them as they are (Model/SpliceSounds.swift).
        if SpliceSounds.readsName(url) {
            let named = SpliceSounds.info(name: url.lastPathComponent)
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
        edit("Import \(newTrackName)") { p in
            p.audioClips.append(contentsOf: clips)
            if let newTrack { p.tracks.append(newTrack) } else if let trackID { p.update(trackID) { $0.regions.append(contentsOf: regions) } }
        }
        if let newTrack { focusTrack(newTrack.id) }
        selectedRegionID = regions.first?.id
        if let end = regions.last?.endBeats { growSong(to: end) }
        flash("\(clips.count) SOUND\(clips.count == 1 ? "" : "S") FROM \(newTrackName) PLACED")
        processNewAudio(regionIDs: regions.map(\.id))      // Settings › Project › Flex
        return clips.count
    }
}
