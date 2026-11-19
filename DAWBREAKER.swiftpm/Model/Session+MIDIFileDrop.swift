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
                let name = isMIDI(url) ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent + ".mid"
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
