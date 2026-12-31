// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import CoreGraphics
import Foundation

// MARK: - MIDI files dropped on the Tracks area, and Library › MIDI Files
//
// A .mid / .midi file dropped from anywhere (Files, another app beside DAWBREAKER, a mail or
// message, iCloud Drive, Library › MIDI Files) on a lane or on the empty space below the tracks
// is read (Model/MIDIFile.swift) and a plain two-choice pop-up opens where it landed:
//
//   Import Tempo          the song takes the file's opening tempo, and its time signature when
//                         it is n/4; the notes land on their beats.
//   Match Project Tempo   the song keeps its tempo; the notes land on the same beats of its grid.
//
// Tapping outside the pop-up drops nothing. Where the clips go:
//   one part (one track / channel with notes)   onto the MIDI track under the drop point; on
//                                               empty space, an audio track, a stack's main or a
//                                               sequencer lane, a new instrument track.
//   several parts                               one new instrument track per part, named from
//                                               the file's track names, every clip at the drop beat.
// New tracks get the default instrument patch (Set as Default for New) when one is set, else MS26.
// Tempo, time signature, tracks and clips are ONE undo step; it all saves with the song.
// Audio files dropped from outside take the same way in and land like Library sounds
// (`Session.dropFiles`, the arrangement's file drops).

/// A MIDI file dropped on the Tracks area, waiting for Import Tempo / Match Project Tempo.
struct MIDIFileDropChoice: Identifiable {
    /// The part of the Tracks area it was dropped on (the pop-up opens from that view).
    enum Place { case lane, space, headers }
    let id = UUID()
    let file: MIDIFile
    /// The file's name without its extension.
    let name: String
    /// The lane under the finger (nil = the empty space below the tracks).
    let trackID: UUID?
    /// The snapped song beat it landed on.
    let beat: Double
    /// Where it landed, in the dropped-on view (the pop-up opens there).
    let point: CGPoint
    let place: Place

    /// True for the view that shows this choice: `place`, and for a lane, that lane's track.
    func shows(on place: Place, track: UUID? = nil) -> Bool {
        self.place == place && (place != .lane || trackID == track)
    }
}

/// Library › MIDI Files: MIDI files kept for later in Documents/MIDI Files.
enum MIDIFileLibrary {
    static var folder: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        let url = docs.appendingPathComponent("MIDI Files", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Posted on the main thread after files come in or one is deleted.
    static let changed = Notification.Name("DAWBREAKER.MIDIFilesChanged")

    static func isMIDI(_ url: URL) -> Bool { MIDIFile.extensions.contains(url.pathExtension.lowercased()) }

    /// A MIDI file by its name, or (no known extension: a file shared without one) by its first bytes.
    static func holdsMIDI(_ url: URL) -> Bool {
        if isMIDI(url) { return true }
        guard !SampleFolders.audioExtensions.contains(url.pathExtension.lowercased()),
              let h = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? h.close() }
        return MIDIFile.looksLikeMIDI(h.readData(ofLength: 64))
    }

    /// The kept files, by name.
    static func files() -> [URL] {
        let items = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        return items.filter(isMIDI).sorted { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// Copies the MIDI files among `urls` in (each must read as a MIDI file), in the background
    /// (a cloud file is brought down first); `done` on the main thread with how many came in and
    /// how many were skipped.
    static func keep(_ urls: [URL], done: @escaping (_ kept: Int, _ skipped: Int) -> Void) {
        FileLoading.queue.async {
            var kept = 0, skipped = 0
            for url in urls {
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                guard FileLoading.makeLocal(url, ticket: LoadTicket()) == .local,
                      ImportLimits.refusal(url, kind: .midi, checkExtension: false) == nil,
                      let data = try? Data(contentsOf: url), MIDIFile.looksLikeMIDI(data) else { skipped += 1; continue }
                if MIDIClipFile.matches(data), (try? MIDIClipFile.parse(data)) == nil { skipped += 1; continue }
                let name = MIDIClipFile.matches(data) ? url.deletingPathExtension().lastPathComponent + ".midi2"
                    : isMIDI(url) ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent + ".mid"
                let target = ImportedSounds.free(folder.appendingPathComponent(name))
                if (try? data.write(to: target)) != nil { kept += 1 } else { skipped += 1 }
            }
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: changed, object: nil)
                done(kept, skipped)
            }
        }
    }

    static func delete(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
        LibraryFavorites.shared.remove(LibraryFavorites.midiFileID(url))
        NotificationCenter.default.post(name: changed, object: nil)
    }
}

extension LibraryFavorites {
    static func midiFileID(_ url: URL) -> String { "midifile." + url.standardizedFileURL.path }
}

extension Session {
    /// Files dropped from outside the app on the Tracks area (`trackID` nil = the empty space):
    /// a MIDI file opens the tempo choice; audio files land like Library sounds.
    func dropFiles(_ urls: [URL], onTrack trackID: UUID?, atBeat: Double, point: CGPoint, place: MIDIFileDropChoice.Place) {
        let midi = urls.filter(MIDIFileLibrary.holdsMIDI)
        let audio = urls.filter { u in !midi.contains(u) && SampleFolders.audioExtensions.contains(u.pathExtension.lowercased()) }
        if let first = midi.first {
            if midi.count > 1 { flash("ONE MIDI FILE PER DROP: \(first.deletingPathExtension().lastPathComponent.uppercased())") }
            dropMIDIFile(first, onTrack: trackID, atBeat: atBeat, point: point, place: place)
            return
        }
        guard !audio.isEmpty else {
            if let u = urls.first { flash("COULDN'T READ \(u.lastPathComponent.uppercased())") }
            return
        }
        let target = trackID.flatMap { project.track($0)?.kind == .audio ? $0 : nil }
        if audio.count > 1 {
            importAudioFiles(Array(audio.prefix(DragPayload.folderLimit)), trackID: target, atBeat: atBeat, newTrackName: "DROPPED AUDIO")
        } else {
            importAudio(from: audio[0], trackID: target, atBeat: atBeat)
        }
    }

    /// Reads a MIDI file and opens Import Tempo / Match Project Tempo at the drop point.
    func dropMIDIFile(_ url: URL, onTrack trackID: UUID?, atBeat: Double, point: CGPoint, place: MIDIFileDropChoice.Place) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let name = url.deletingPathExtension().lastPathComponent
        if let why = ImportLimits.refusal(url, kind: .midi, checkExtension: false) { flash(why); return }
        do {
            let data = try Data(contentsOf: url)
            let file = try MIDIFile.parse(data, smpteTempo: project.tempo)
            midiFileDropChoice = MIDIFileDropChoice(file: file, name: name, trackID: trackID, beat: max(0, atBeat), point: point, place: place)
        } catch MIDIFile.ReadError.noNotes {
            flash("NO NOTES IN \(name.uppercased())")
        } catch {
            flash("COULDN'T READ \(url.lastPathComponent.uppercased())")
        }
    }


    /// Export the chosen region as an actual SMF2 MIDI Clip. The original project remains
    /// untouched. Save one new file in MIDI Files and show the normal Share / Save to Files sheet.
    func exportMIDIClip(_ id: UUID, trackID: UUID) {
        guard let region = project.track(trackID)?.regions.first(where: { $0.id == id }), region.kind == .midi else { return }
        guard exportURL == nil else { flash("FINISH SHARING THE CURRENT EXPORT FIRST"); return }
        let tempo = project.tempo, signature = project.timeSignature, projectID = project.id
        let safe = NameText.oneLine(region.name).unicodeScalars.map { scalar in
            CharacterSet.controlCharacters.contains(scalar) || "/\\:".unicodeScalars.contains(scalar) ? "_" : String(scalar)
        }.joined()
        let stem = safe.unicodeScalars.prefix(40).map { String($0) }.joined().trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        let fileName = (stem.isEmpty ? "MIDI Clip" : stem) + "-" + String(UUID().uuidString.prefix(8)) + ".midi2"
        FileLoading.queue.async { [weak self] in
            do {
                let data = try MIDIClipFile.encode(region: region, tempo: tempo,
                                                   numerator: signature.beatsPerBar, denominator: signature.beatUnit)
                let url = MIDIFileLibrary.folder.appendingPathComponent(fileName)
                try data.write(to: url, options: [.withoutOverwriting])
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: MIDIFileLibrary.changed, object: nil)
                    guard let self, self.project.id == projectID else { return }
                    if self.exportURL == nil { self.exportURL = url }
                    self.flash("MIDI 2.0 CLIP SAVED TO LIBRARY")
                }
            } catch {
                let message = error.localizedDescription
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.project.id == projectID else { return }
                    self.flash(message.uppercased())
                }
            }
        }
    }

    /// The MIDI track a single-part file lands on: the lane it was dropped on when that is a
    /// plain MIDI track (not a stack's main or a sequencer lane).
    func midiDropTrack(_ id: UUID?) -> Track? {
        guard let t = id.flatMap({ project.track($0) }), t.kind == .midi, !t.isStackMain, !project.isSequencerRow(t.id) else { return nil }
        return t
    }

    /// The person picked a choice: the clips are placed (with the file's tempo / meter for
    /// Import Tempo), one undo step. Returns the placed regions' ids.
    @discardableResult
    func placeMIDIFile(_ choice: MIDIFileDropChoice, _ tempoChoice: MIDIFileTempoChoice) -> [UUID] {
        midiFileDropChoice = nil
        let plan = MIDIFileImport.plan(choice.file, fileName: choice.name, choice: tempoChoice, songTempo: project.tempo,
                                       songBeatsPerBar: project.timeSignature.beatsPerBar, tempoRange: Self.tempoRange)
        guard !plan.clips.isEmpty else { flash("NO NOTES IN \(choice.name.uppercased())"); return [] }
        let start = choice.beat
        let regions = plan.clips.map { c -> Region in
            var r = Region(kind: .midi, name: c.name, startBeats: start, lengthBeats: c.lengthBeats)
            r.notes = c.notes
            r.controls = c.controls
            return r
        }
        let onto = regions.count == 1 ? midiDropTrack(choice.trackID)?.id : nil
        var newTracks: [Track] = []
        if onto == nil {
            for (i, (clip, region)) in zip(plan.clips, regions).enumerated() {
                var t = Track(name: clip.name.uppercased(), kind: .midi)
                t.color = regions.count == 1 ? .green : TrackColor.allCases[(project.tracks.count + i) % TrackColor.allCases.count]
                equipNewInstrumentTrack(&t)      // the default instrument patch, else MS26: the file plays at once
                t.regions = [region]
                newTracks.append(t)
            }
        }
        let made = newTracks
        edit("Import \(choice.name)") { p in
            if let t = plan.tempo { p.tempo = t }
            if let b = plan.beatsPerBar { p.timeSignature = TimeSignature(beatsPerBar: b, beatUnit: 4) }
            if let onto { p.update(onto) { $0.regions.append(contentsOf: regions) } } else { p.tracks.append(contentsOf: made) }
        }
        if let first = onto ?? made.first?.id { focusTrack(first) }
        selectedRegionID = regions.first?.id
        if let end = regions.map(\.endBeats).max() { growSong(to: end) }
        var said = regions.count == 1 ? "\(choice.name.uppercased()) PLACED" : "\(choice.name.uppercased()): \(regions.count) TRACKS PLACED"
        if let t = plan.tempo { said += " · \(MIDIFileImport.bpmText(t)) BPM" }
        if let b = plan.beatsPerBar { said += " · \(b)/4" }
        flash(([said] + plan.notes).joined(separator: " · "))
        return regions.map(\.id)
    }
}

extension Session {
    /// Files from outside dropped on the track headers: a MIDI file opens the tempo choice (the
    /// clip at the playhead); sounds open "Create new track with…" like Library sounds.
    func headerDropFiles(_ urls: [URL], onTrack trackID: UUID?, at point: CGPoint) {
        let audio = urls.filter { SampleFolders.audioExtensions.contains($0.pathExtension.lowercased()) }
        if audio.count == urls.count, let first = audio.first {
            headerDrop(DragPayload(kind: .sample, fileURL: first, fileURLs: audio.count > 1 ? audio : nil), onTrack: trackID, at: point)
        } else {
            dropFiles(urls, onTrack: trackID, atBeat: snapBeat(playheadBeats), point: point, place: .headers)
        }
    }
}

extension MIDIClipFile {
    /// Export the visible region window with edits, loops and deterministic ratchets. Off the
    /// render thread. Bounds are checked before expanding a long loop or any ratchet.
    static func encode(region: Region, tempo: Double, numerator: Int, denominator: Int) throws -> Data {
        let length = region.lengthBeats
        guard region.kind == .midi, length.isFinite, length > 0, length <= beatLimit,
              region.startBeats.isFinite, region.offsetBeats.isFinite, region.loopLengthBeats.isFinite else { throw ClipError.malformed }
        let period = region.looped ? max(region.loopLengthBeats > 0 ? region.loopLengthBeats : length, Region.minimumLengthBeats) : length
        let repeats = Int(ceil(length / period))
        // Estimate ratchet expansion, and stop before creating potentially huge performed arrays.
        let upper = region.notes.reduce(0) { min(eventLimit, $0 + ($1.ratchetBeats == nil ? 1 : 128)) }
        guard upper + region.controls.count <= eventLimit / max(1, repeats) / 4 else { throw ClipError.tooLarge }
        let sourceNotes = MidiNote.performed(region.playbackNotes)
        var notes: [MidiNote] = [], controls: [MidiControl] = []
        for index in 0..<repeats {
            let base = Double(index) * period, window = min(period, length - base)
            for n in sourceNotes where !n.isMuted {
                let local = n.startBeats - region.offsetBeats
                guard local >= 0, local < window else { continue }
                let off = min(n.endBeats - region.offsetBeats, window)
                guard off > local else { continue }
                // Apply actual swing/region-delay timing, measured from the clip's song start.
                let shift = region.params.delayBeats
                let on = max(0, min(length, GrooveSwing.warp(region.startBeats + base + local,
                                                             amount: region.swing, step: region.swingStep) + shift - region.startBeats))
                let end = max(0, min(length, GrooveSwing.warp(region.startBeats + base + off,
                                                              amount: region.swing, step: region.swingStep) + shift - region.startBeats))
                guard end > on else { continue }
                var out = n
                out.startBeats = on; out.lengthBeats = end - on
                notes.append(out)
            }
            // Keep the native controller bits intact, and the exact source boundary including
            // a release/controller at End Of Clip; do not invent controller resets for export.
            for c in region.controls {
                let local = c.beat - region.offsetBeats
                guard local >= 0, local < window || (index == repeats - 1 && local == window) else { continue }
                var out = c
                out.beat = max(0, min(length, base + local + region.params.delayBeats))
                controls.append(out)
            }
        }
        return try encode(notes: notes, controls: controls, lengthBeats: length, tempo: tempo,
                          numerator: numerator, denominator: denominator)
    }
}
