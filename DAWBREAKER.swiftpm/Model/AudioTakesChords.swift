// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Takes and Folders, and Chords (audio editor › Functions)
//
// TAKE FOLDERS. A take folder is one audio region holding several takes. The active take is
// what plays: its clip, alignment and gain are mirrored in the region's own fields, so the
// engine, the waveform and every edit treat a folder like any region. Each take keeps `delta`,
// where its file starts relative to the active take's file, so moving, trimming and splitting
// the folder keep every take lined up. Comping: split the folder (Split tool or Split at
// Playhead) and pick a different take in each piece; Flatten makes the pieces plain regions.
//
//   Pack Take Folder        the selected regions become one folder (last one active)
//   Take 1…n / Next / Prev  choose the take that plays
//   Delete Active Take      remove it from the folder
//   Unpack to New Tracks    the active take stays; every other take goes to its own track below
//   Flatten                 keep the active take as a plain region
//   Flatten and Merge       flatten the selected comp pieces, then join them into one region
//
// CHORDS. Detect Chords reads the region's audio (ChordDetection, off the main thread) and
// labels it with chord names; Create Chord Track writes the chords as a MIDI region on a new
// track under it; Clear Chords removes the labels.

struct AudioTake: Codable, Equatable, Identifiable {
    var id: UUID = UUID()
    var name: String
    var audioClipID: UUID?
    /// Where this take's file starts, in beats, relative to the active take's file start.
    var delta: Double = 0
    var gainDecibels: Double = 0
}

struct ChordMark: Codable, Equatable, Identifiable {
    var id: UUID = UUID()
    /// Content beats (from the start of the audio file), like a MIDI note's start.
    var startBeats: Double
    var lengthBeats: Double
    var root: Int
    var quality: Int
    var name: String { ChordDetection.name(root: root, quality: quality) }
    var endBeats: Double { startBeats + lengthBeats }
}

extension Region {
    var isTakeFolder: Bool { takes.count >= 2 }

    /// Two or more audio regions (or folders, unrolled) as one take folder, the last one active.
    /// Pack Take Folder and Label Punch's cycle passes both use it.
    static func takeFolder(packing parts: [Region]) -> Region {
        var takes: [(take: AudioTake, fileStart: Double)] = []
        for r in parts {
            let fileStart = r.startBeats - r.offsetBeats
            if r.isTakeFolder {
                for t in r.takes {
                    var tt = t
                    if t.id == r.takes[r.activeTake].id { tt.gainDecibels = r.gainDecibels }
                    takes.append((tt, fileStart + t.delta))
                }
            } else {
                takes.append((AudioTake(name: r.name, audioClipID: r.audioClipID, gainDecibels: r.gainDecibels), fileStart))
            }
        }
        let start = parts.map(\.startBeats).min() ?? 0, end = parts.map(\.endBeats).max() ?? 0
        let active = takes.count - 1
        let activeStart = takes[active].fileStart
        var folder = Region(kind: .audio, name: parts.first?.name ?? "Take Folder", startBeats: start, lengthBeats: end - start)
        folder.takes = takes.enumerated().map { i, t in
            var x = t.take
            x.delta = t.fileStart - activeStart
            if !x.name.hasPrefix("Take ") { x.name = "Take \(i + 1): \(x.name)" }
            return x
        }
        folder.activeTake = active
        folder.audioClipID = takes[active].take.audioClipID
        folder.gainDecibels = takes[active].take.gainDecibels
        folder.offsetBeats = start - activeStart
        folder.color = parts.first?.color
        return folder
    }

    /// Make take `k` the one that plays (the current one's gain is kept with it).
    mutating func activate(take k: Int) {
        guard takes.indices.contains(k), k != activeTake || takes[k].audioClipID != audioClipID else { return }
        if takes.indices.contains(activeTake) { takes[activeTake].gainDecibels = gainDecibels }
        let shift = takes[k].delta
        offsetBeats -= shift
        for i in takes.indices { takes[i].delta -= shift }
        audioClipID = takes[k].audioClipID
        gainDecibels = takes[k].gainDecibels
        activeTake = k
    }
}

extension Session {
    // MARK: Take folders

    /// The selected regions (two or more audio regions) become one take folder.
    func audioPackTakeFolder(_ trackID: UUID) {
        let parts = audioTargets(trackID).filter { $0.kind == .audio && $0.audioClipID != nil }
        guard parts.count >= 2 else { flash("SELECT TWO OR MORE AUDIO REGIONS TO PACK"); return }
        let folder = Region.takeFolder(packing: parts)
        let ids = Set(parts.map(\.id))
        let packed = folder
        edit("Pack take folder") { $0.update(trackID) { t in t.regions.removeAll { ids.contains($0.id) }; t.regions.append(packed) } }
        audioEditor.selection = [packed.id]
        selectedRegionID = packed.id
        flash("TAKE FOLDER: \(packed.takes.count) TAKES")
    }

    /// The folders a take command acts on.
    private func takeFolders(_ trackID: UUID) -> [Region] { audioTargets(trackID).filter(\.isTakeFolder) }

    func audioSelectTake(_ trackID: UUID, _ k: Int) {
        let ids = Set(takeFolders(trackID).map(\.id))
        guard !ids.isEmpty else { flash("SELECT A TAKE FOLDER"); return }
        edit("Choose take") { $0.update(trackID) { t in for i in t.regions.indices where ids.contains(t.regions[i].id) { t.regions[i].activate(take: k) } } }
    }

    /// Next (+1) or previous (−1) take, wrapping round.
    func audioStepTake(_ trackID: UUID, by step: Int) {
        let folders = takeFolders(trackID)
        guard !folders.isEmpty else { flash("SELECT A TAKE FOLDER"); return }
        let next = Dictionary(uniqueKeysWithValues: folders.map { ($0.id, (($0.activeTake + step) % $0.takes.count + $0.takes.count) % $0.takes.count) })
        edit("Choose take") { $0.update(trackID) { t in for i in t.regions.indices { if let k = next[t.regions[i].id] { t.regions[i].activate(take: k) } } } }
        if folders.count == 1, let f = project.track(trackID)?.region(folders[0].id) { flash(f.takes[f.activeTake].name.uppercased()) }
    }

    func audioDeleteActiveTake(_ trackID: UUID) {
        let ids = Set(takeFolders(trackID).map(\.id))
        guard !ids.isEmpty else { flash("SELECT A TAKE FOLDER"); return }
        edit("Delete take") { $0.update(trackID) { t in
            for i in t.regions.indices where ids.contains(t.regions[i].id) {
                var r = t.regions[i]
                let gone = r.activeTake
                r.activate(take: gone == 0 ? 1 : gone - 1)
                r.takes.remove(at: gone)
                if r.activeTake > gone { r.activeTake -= 1 }
                if r.takes.count < 2 { r.takes = []; r.activeTake = 0 }
                t.regions[i] = r
            }
        } }
    }

    func audioFlatten(_ trackID: UUID) {
        let ids = Set(takeFolders(trackID).map(\.id))
        guard !ids.isEmpty else { flash("SELECT A TAKE FOLDER"); return }
        edit("Flatten take folder") { $0.update(trackID) { t in
            for i in t.regions.indices where ids.contains(t.regions[i].id) {
                if let n = t.regions[i].takes[safe: t.regions[i].activeTake]?.name { t.regions[i].name = n }
                t.regions[i].takes = []; t.regions[i].activeTake = 0
            }
        } }
    }

    /// Flatten the selected comp pieces, then join them into one region.
    func audioFlattenAndMerge(_ trackID: UUID) {
        let parts = audioTargets(trackID)
        guard parts.count >= 2 else { flash("SELECT THE COMP PIECES TO MERGE"); return }
        if parts.contains(where: \.isTakeFolder) { audioFlatten(trackID) }
        audioEditor.selection = Set(parts.map(\.id))
        audioJoin(trackID)
    }

    /// Unpack: the active take stays as a plain region; every other take gets its own audio
    /// track right under this one, lined up with the folder.
    func audioUnpackToTracks(_ trackID: UUID) {
        let folders = takeFolders(trackID)
        guard let track = project.track(trackID), !folders.isEmpty else { flash("SELECT A TAKE FOLDER"); return }
        var newTracks: [Track] = []
        for f in folders {
            for (i, take) in f.takes.enumerated() where i != f.activeTake {
                var nt = Track(name: "\(track.name) \(take.name)", kind: .audio)
                nt.color = track.color
                var r = Region(kind: .audio, name: take.name, startBeats: f.startBeats, lengthBeats: f.lengthBeats, audioClipID: take.audioClipID)
                r.offsetBeats = f.offsetBeats - take.delta
                r.gainDecibels = take.gainDecibels
                nt.regions = [r]
                newTracks.append(nt)
            }
        }
        let ids = Set(folders.map(\.id))
        edit("Unpack take folder") { p in
            p.update(trackID) { t in
                for i in t.regions.indices where ids.contains(t.regions[i].id) {
                    if let n = t.regions[i].takes[safe: t.regions[i].activeTake]?.name { t.regions[i].name = n }
                    t.regions[i].takes = []; t.regions[i].activeTake = 0
                }
            }
            let at = (p.tracks.firstIndex { $0.id == trackID } ?? (p.tracks.count - 1)) + 1
            p.tracks.insert(contentsOf: newTracks, at: min(at, p.tracks.count))
        }
        flash("UNPACKED TO \(newTracks.count) TRACK\(newTracks.count == 1 ? "" : "S")")
    }

    // MARK: Chords

    /// Detect Chords on the selected regions: one decision every `windowBeats`, merged.
    func audioDetectChords(_ trackID: UUID, windowBeats: Double = 2, then done: (() -> Void)? = nil) {
        let parts = audioTargets(trackID).filter { $0.kind == .audio }
        guard !parts.isEmpty else { flash("NOTHING SELECTED"); return }
        let rate = engine.sampleRate
        let fpb = rate * 60 / max(project.tempo, 1)
        var jobs: [(id: UUID, clipID: UUID, offset: Double, samples: [Float])] = []
        for r in parts {
            guard let clipID = r.audioClipID, let b = engine.playBuffer(for: r), b.frames > 0 else { continue }
            // The audio the region plays, as mono, from its content start (loops unrolled).
            let start = Int(r.offsetBeats * fpb), count = Int(r.lengthBeats * fpb)
            var x = [Float](repeating: 0, count: max(0, count))
            for k in 0..<x.count {
                var i = start + k
                if r.looped { i = ((i % b.frames) + b.frames) % b.frames }
                if i >= 0 && i < b.frames { x[k] = 0.5 * (b.left[i] + b.right[i]) }
            }
            jobs.append((r.id, clipID, r.offsetBeats, x))
        }
        guard !jobs.isEmpty else { flash("NO AUDIO TO ANALYSE"); return }
        for j in jobs { analyzingClipIDs.insert(j.clipID) }
        flash("DETECTING CHORDS…")
        let window = max(1, Int(windowBeats * fpb))
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let found: [(UUID, [ChordMark])] = jobs.map { j in
                let segs = ChordDetection.detect(j.samples, sampleRate: rate, windowFrames: window)
                return (j.id, segs.map { s in
                    ChordMark(startBeats: j.offset + Double(s.startFrame) / fpb, lengthBeats: Double(s.endFrame - s.startFrame) / fpb, root: s.root, quality: s.quality)
                })
            }
            DispatchQueue.main.async {
                guard let self else { return }
                for j in jobs { self.analyzingClipIDs.remove(j.clipID) }
                let map = Dictionary(uniqueKeysWithValues: found)
                self.edit("Detect chords") { $0.update(trackID) { t in for i in t.regions.indices { if let c = map[t.regions[i].id] { t.regions[i].chords = c } } } }
                let names = found.first?.1.prefix(8).map(\.name) ?? []
                self.flash(names.isEmpty ? "NO CHORDS FOUND" : names.joined(separator: " · "))
                done?()
            }
        }
    }

    func audioClearChords(_ trackID: UUID) {
        let ids = Set(audioTargets(trackID).map(\.id))
        guard !ids.isEmpty else { flash("NOTHING SELECTED"); return }
        edit("Clear chords") { $0.update(trackID) { t in for i in t.regions.indices where ids.contains(t.regions[i].id) { t.regions[i].chords = [] } } }
    }

    /// The chords a region plays, in region beats (0 = the region's start), clipped to it.
    static func chordNotes(_ r: Region) -> [MidiNote] {
        var notes: [MidiNote] = []
        for c in r.chords {
            let s = max(0, c.startBeats - r.offsetBeats), e = min(r.lengthBeats, c.endBeats - r.offsetBeats)
            guard e > s + 1e-6 else { continue }
            for p in ChordDetection.voicing(root: c.root, quality: c.quality) {
                notes.append(MidiNote(pitch: p, startBeats: s, lengthBeats: e - s, velocity: 90))
            }
        }
        return notes
    }

    /// Create Chord Track: the detected chords as a MIDI region on a new track under this one
    /// (detects first if the region has no chords yet).
    func audioCreateChordTrack(_ trackID: UUID) {
        guard let r = audioTargets(trackID).first else { flash("NOTHING SELECTED"); return }
        guard !r.chords.isEmpty else {
            audioEditor.selection = [r.id]
            audioDetectChords(trackID) { [weak self] in
                guard let self, let again = self.project.track(trackID)?.region(r.id), !again.chords.isEmpty else { return }
                self.audioEditor.selection = [r.id]
                self.audioCreateChordTrack(trackID)
            }
            return
        }
        var t = Track(name: "\(r.name) CHORDS", kind: .midi)
        t.color = .green
        equipNewInstrumentTrack(&t)
        var m = Region(kind: .midi, name: "Chords", startBeats: r.startBeats, lengthBeats: r.lengthBeats)
        m.notes = Session.chordNotes(r)
        t.regions = [m]
        let newTrack = t
        edit("Create chord track") { p in
            let at = (p.tracks.firstIndex { $0.id == trackID } ?? (p.tracks.count - 1)) + 1
            p.tracks.insert(newTrack, at: min(at, p.tracks.count))
        }
        flash("CHORD TRACK: \(r.chords.count) CHORDS")
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
