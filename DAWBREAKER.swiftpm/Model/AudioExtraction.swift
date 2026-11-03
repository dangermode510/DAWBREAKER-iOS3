// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Region menu › Audio: Extract Notes, Extract Drums, Stem Separation
//
// Each works on exactly what the region plays (from its trim offset, one pass of the clip, at
// most the region's length) and puts the result under the source track, lined up with the
// region, as one undoable edit:
//   Extract Notes     → a new MIDI track with one MIDI region of the detected notes.
//   Extract Drums     → a new MIDI track, GM drum notes (kick 36, snare 38, hats 42 / 46).
//   Stem Separation   → four new audio tracks (DRUMS, BASS, VOCALS, OTHER); the source region
//                       is muted, like Bounce in Place, so the stems play instead of doubling.
// The work runs on a background queue; the region shows "NOTES 40 %" etc. while it runs.
// Entry points other screens call (the Audio Editor's Functions menu): `extractNotes`,
// `extractDrums`, `separateStems`, each (regionID:trackID:).

extension Session {

    func extractNotes(regionID: UUID, trackID: UUID) { extract(.notes, regionID: regionID, trackID: trackID) }
    func extractDrums(regionID: UUID, trackID: UUID) { extract(.drums, regionID: regionID, trackID: trackID) }
    func separateStems(regionID: UUID, trackID: UUID) { extract(.stems, regionID: regionID, trackID: trackID) }

    enum ExtractionKind: String { case notes = "NOTES", drums = "DRUMS", stems = "STEMS" }

    /// What a region's job shows on the region while it runs ("STEMS 35 %"), nil when idle.
    func extractionStatus(for regionID: UUID) -> String? { regionJobStatus[regionID] }

    private func extract(_ kind: ExtractionKind, regionID: UUID, trackID: UUID) {
        guard let track = project.track(trackID), let region = track.region(regionID), let clip = audioClip(for: region) else {
            flash("PICK AN AUDIO REGION"); return
        }
        guard regionJobStatus[regionID] == nil else { flash("STILL WORKING ON \(region.name.uppercased())"); return }
        regionJobStatus[regionID] = "\(kind.rawValue) 0 %"

        let rate = engine.sampleRate
        let tempo = max(project.tempo, 1)
        let framesPerBeat = rate * 60 / tempo
        let buffer = engine.clips.buffer(for: clip.id)
        let url = store.audioFolder.appendingPathComponent(clip.fileName)
        let offset = max(0, Int(region.offsetBeats * framesPerBeat))
        let wanted = Int(region.lengthBeats * framesPerBeat)
        let stemIDs = (0..<4).map { _ in UUID() }
        let stemURLs = stemIDs.map { store.audioFolder.appendingPathComponent("\($0.uuidString).wav") }
        try? FileManager.default.createDirectory(at: store.audioFolder, withIntermediateDirectories: true)

        // Progress: posted to the main thread only when the whole percent changes.
        var lastPercent = -1
        let report: (Double) -> Void = { [weak self] fraction in
            let percent = Int(fraction * 100)
            guard percent != lastPercent else { return }
            lastPercent = percent
            DispatchQueue.main.async { self?.regionJobStatus[regionID] = "\(kind.rawValue) \(percent) %" }
        }

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let source = buffer ?? AudioClipStore.decode(url, to: rate) else {
                DispatchQueue.main.async { self?.regionJobStatus[regionID] = nil; self?.flash("COULDN'T READ \(clip.name.uppercased())") }
                return
            }
            let count = max(0, min(wanted, source.frames - offset))
            var notes: [AudioToMIDI.Note] = []
            var stemsOK = false
            if count > 0 {
                switch kind {
                case .notes, .drums:
                    let mono = AudioAnalysis.monoDecimated(left: source.left + offset, right: source.right + offset,
                                                           frames: count, sampleRate: rate)
                    notes = kind == .notes
                        ? AudioToMIDI.extractNotes(mono.samples, sampleRate: mono.rate, progress: report)
                        : AudioToMIDI.extractDrums(mono.samples, sampleRate: mono.rate, progress: report)
                case .stems:
                    stemsOK = StemSeparator.separate(left: source.left + offset, right: source.right + offset, count: count,
                                                     sampleRate: rate, to: stemURLs, progress: report)
                }
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.regionJobStatus[regionID] = nil
                guard self.project.track(trackID)?.region(regionID) != nil else {          // deleted meanwhile
                    stemURLs.forEach { try? FileManager.default.removeItem(at: $0) }; return
                }
                switch kind {
                case .notes, .drums:
                    self.placeExtractedNotes(notes, kind: kind, region: region, trackID: trackID, tempo: tempo)
                case .stems:
                    guard stemsOK else {
                        stemURLs.forEach { try? FileManager.default.removeItem(at: $0) }
                        self.flash("STEM SEPARATION FAILED"); return
                    }
                    self.placeStems(ids: stemIDs, urls: stemURLs, frames: Int64(count), rate: rate, region: region, trackID: trackID)
                }
            }
        }
    }

    /// Notes (seconds from the region's start) → a MIDI region on a new MIDI track under the source.
    func placeExtractedNotes(_ notes: [AudioToMIDI.Note], kind: ExtractionKind, region: Region, trackID: UUID, tempo: Double) {
        guard !notes.isEmpty else { flash(kind == .drums ? "NO DRUM HITS FOUND" : "NO NOTES FOUND"); return }
        let beatsPerSecond = tempo / 60
        let midiNotes = notes.map { n in
            MidiNote(pitch: n.pitch, startBeats: n.start * beatsPerSecond,
                     lengthBeats: max(MidiNote.minimumLengthBeats, (n.end - n.start) * beatsPerSecond), velocity: n.velocity)
        }.filter { $0.startBeats < region.lengthBeats }
        let suffix = kind == .drums ? "DRUMS" : "NOTES"
        var midiRegion = Region(kind: .midi, name: "\(region.name) \(suffix)", startBeats: region.startBeats, lengthBeats: region.lengthBeats)
        midiRegion.notes = midiNotes
        let sourceName = project.track(trackID)?.name ?? region.name
        var newTrack = Track(name: "\(sourceName) \(suffix)", kind: .midi)
        newTrack.color = .green
        newTrack.regions = [midiRegion]
        edit(kind == .drums ? "Extract Drums" : "Extract Notes") { p in
            let at = (p.tracks.firstIndex { $0.id == trackID } ?? (p.tracks.count - 1)) + 1
            p.tracks.insert(newTrack, at: min(at, p.tracks.count))
        }
        selectedRegionID = midiRegion.id
        flash("\(midiNotes.count) \(kind == .drums ? "HITS" : "NOTES") → \(newTrack.name)")
    }

    private func placeStems(ids: [UUID], urls: [URL], frames: Int64, rate: Double, region: Region, trackID: UUID) {
        let sourceName = project.track(trackID)?.name ?? region.name
        let colors: [TrackColor] = [.red, .violet, .amber, .teal]
        var clips: [AudioClip] = []
        var tracks: [Track] = []
        for (i, name) in StemSeparator.names.enumerated() {
            let clip = AudioClip(id: ids[i], name: "\(region.name) \(name)", fileName: urls[i].lastPathComponent,
                                 sampleRate: rate, frames: frames, channels: 2)
            var t = Track(name: "\(sourceName) \(name)", kind: .audio)
            t.color = colors[i]
            var r = Region(kind: .audio, name: clip.name, startBeats: region.startBeats, lengthBeats: region.lengthBeats, audioClipID: clip.id)
            r.fadeInBeats = region.fadeInBeats
            r.fadeOutBeats = region.fadeOutBeats
            r.gainDecibels = region.gainDecibels
            t.regions = [r]
            clips.append(clip)
            tracks.append(t)
        }
        edit("Stem Separation") { p in
            p.audioClips.append(contentsOf: clips)
            p.update(trackID) { $0.update(region: region.id) { $0.muted = true } }
            let at = (p.tracks.firstIndex { $0.id == trackID } ?? (p.tracks.count - 1)) + 1
            p.tracks.insert(contentsOf: tracks, at: min(at, p.tracks.count))
        }
        flash("4 STEMS UNDER \(sourceName.uppercased()) · ORIGINAL MUTED")
    }
}
