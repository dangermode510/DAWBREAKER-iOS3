// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Session: automatic analysis of audio put in the arrangement, and stems from the cache
//
// Every audio file imported or dropped into the song is analysed in the background
// (Model/AudioAnalysisCenter.swift). When its tempo, key and scale are known:
//   - they are written on its clip (shown on the region, saved with the song); this is not an
//     undo step, and every undo state gets it too, so undo never takes the readout away;
//   - with Smart Tempo on (Settings › Project › Flex, the default), `NewAudioPlan` decides: the
//     first audio in an empty song sets the song's tempo, key and scale (Match Song to Audio, one
//     undo step) and follows it; later audio with a tempo follows the song tempo (Fit to Tempo);
//     a one-shot or anything without a clear tempo is left as it is.
// A song opened from before gets its clips' readouts from the cache, or analysed in the
// background (readouts only; nothing in an existing song moves).
// The region menu's detectors (Model/ClipAnalysis.swift › detect) and Stem Separation read the
// same results: no file is analysed or split twice.

extension Session {

    /// A clip's file in the project's Audio folder.
    func clipFileURL(_ clip: AudioClip) -> URL { store.audioFolder.appendingPathComponent(clip.fileName) }

    func clipFileURL(for region: Region) -> URL? { audioClip(for: region).map(clipFileURL) }

    /// A batch of regions from one import: whether the song was empty before it, and whether a
    /// clip of it already set the song's tempo.
    final class ImportBatch {
        let songWasEmpty: Bool
        let regionIDs: [UUID]
        var songAdapted = false
        init(songWasEmpty: Bool, regionIDs: [UUID]) { self.songWasEmpty = songWasEmpty; self.regionIDs = regionIDs }
    }

    /// Nothing in the song yet (no region on any track): the next import may set its tempo and key.
    var songIsEmpty: Bool { !project.tracks.contains { !$0.regions.isEmpty } }

    /// Main thread, after `processNewAudio`'s trim: analyse the region's clip, then fit it to the song.
    func autoAnalyse(regionID: UUID, trackID: UUID, batch: ImportBatch, alignBars: Bool) {
        guard let region = project.track(trackID)?.region(regionID), let clip = audioClip(for: region) else { return }
        let clipID = clip.id
        AudioAnalysisCenter.shared.analyse(clipFileURL(clip)) { [weak self] found in
            guard let self, var a = found else { return }
            self.storeAnalysisQuietly(a, clipID: clipID)
            // A tempo or key in the file's name wins (Model/SoundNameTags.swift).
            guard let clip = self.project.audioClips.first(where: { $0.id == clipID }),
                  self.project.track(trackID)?.region(regionID) != nil else { return }
            if let t = clip.detectedTempo { a.tempo = t }
            if let k = clip.detectedKey { a.keyRoot = k.root; a.minor = k.minor; a.scaleID = k.scaleID }
            let plan = NewAudioPlan.plan(a, songWasEmpty: batch.songWasEmpty, songAdapted: batch.songAdapted,
                                         smartTempo: self.project.settings.flexMode.smartTempo)
            switch plan {
            case .labelOnly:
                return
            case .adaptSong(let tempo, let key):
                batch.songAdapted = true
                self.matchSongToAudio(tempo: tempo, key: key ? self.project.audioClips.first(where: { $0.id == clipID })?.detectedKey : nil,
                                      regionID: regionID, trackID: trackID, batch: batch.regionIDs)
            case .follow(let tempo):
                self.fit(regionID: regionID, trackID: trackID, clipID: clipID, detected: tempo)
            }
            if alignBars { self.alignToBar(regionID: regionID, trackID: trackID) }
        }
    }

    /// Match Song to Audio: the song takes the clip's tempo (and key and scale), every region of
    /// the import keeps its length in time, and the clip follows the song tempo from now on. One
    /// undo step. Scale Lock stays as it was.
    func matchSongToAudio(tempo: Double, key: MusicalKey?, regionID: UUID, trackID: UUID, batch: [UUID]) {
        let t = (min(max(tempo, Self.tempoRange.lowerBound), Self.tempoRange.upperBound) * 10).rounded() / 10
        let old = project.tempo
        let f = t / max(old, 1)
        edit("Match Song to Audio") { p in
            p.tempo = t
            // The import's regions last the same time at the new tempo.
            for i in p.tracks.indices {
                for j in p.tracks[i].regions.indices where batch.contains(p.tracks[i].regions[j].id) && !p.tracks[i].regions[j].followsTempo {
                    var r = p.tracks[i].regions[j]
                    r.lengthBeats = max(Region.minimumLengthBeats, r.lengthBeats * f)
                    r.offsetBeats *= f
                    r.fadeInBeats *= f
                    r.fadeOutBeats *= f
                    p.tracks[i].regions[j] = r
                }
            }
            p.update(trackID) { $0.update(region: regionID) { r in r.followTempo = true; r.sourceTempo = t } }
            if let key {
                let before = p.key
                p.key.root = key.root
                p.key.minor = key.minor
                p.key.scaleID = key.scaleID
                snapRegionsToKey(&p, from: before)
            }
        }
        if let r = project.track(trackID)?.region(regionID) { growSong(to: r.endBeats) }
        showReadout(nil, "Song", Self.tempoText(t) + (key.map { " · \($0.label)" } ?? ""))
    }

    /// The found tempo / key / scale on the clip (only where it has none yet), without an undo
    /// step: written into the song and into every undo / redo state that holds the clip.
    func storeAnalysisQuietly(_ a: FileAnalysis, clipID: UUID) {
        let fill: (inout Project) -> Void = { p in
            guard let i = p.audioClips.firstIndex(where: { $0.id == clipID }) else { return }
            if p.audioClips[i].detectedTempo == nil, let t = a.tempo { p.audioClips[i].detectedTempo = t }
            if p.audioClips[i].detectedKey == nil, let root = a.keyRoot {
                p.audioClips[i].detectedKey = MusicalKey(root: root, minor: a.minor, scaleID: a.scaleID)
            }
        }
        var copy = project
        fill(&copy)
        guard copy != project else { return }
        project = copy
        if liveEditBase != nil { fill(&liveEditBase!) }
        history.patchAll(fill)
        structureVersion += 1
    }

    /// A song just opened: every clip without a readout gets one, from the cache at once or
    /// analysed in the background. Nothing moves.
    func autoAnalyseSong() {
        let used = Set(project.tracks.flatMap { $0.regions.compactMap(\.audioClipID) })
        for clip in project.audioClips where used.contains(clip.id) && clip.detectedTempo == nil && clip.detectedKey == nil {
            let id = clip.id
            AudioAnalysisCenter.shared.analyse(clipFileURL(clip)) { [weak self] a in
                if let a { self?.storeAnalysisQuietly(a, clipID: id) }
            }
        }
    }

    // MARK: Stem Separation from the cache

    /// Region menu › Stem Separation: the clip's file is split once (or was already) and the
    /// chosen stems become tracks under the source, each region a copy of the source region (same
    /// place, trim, loop, fades, gain and Follow Tempo) playing its stem. One undo step.
    func separateStems(regionID: UUID, trackID: UUID, choice: StemChoice = .allStems) {
        guard let track = project.track(trackID), let region = track.region(regionID), let clip = audioClip(for: region) else {
            flash("PICK AN AUDIO REGION"); return
        }
        guard !stemRegionsWaiting.contains(regionID) else { flash("STILL WORKING ON \(region.name.uppercased())"); return }
        let url = clipFileURL(clip)
        stemRegionsWaiting.insert(regionID)
        if AudioAnalysisCenter.shared.isSplitting(url) || AudioAnalysisCenter.shared.result(for: url)?.stems == nil {
            flash("STEM SEPARATION…")
        }
        AudioAnalysisCenter.shared.stems(for: url) { [weak self] set, folder in
            guard let self else { return }
            self.stemRegionsWaiting.remove(regionID)
            guard let set, let folder else { self.flash("STEM SEPARATION FAILED"); return }
            guard let region = self.project.track(trackID)?.region(regionID) else { return }      // deleted meanwhile
            self.placeCachedStems(set, folder: folder, source: clip, region: region, trackID: trackID, choice: choice)
        }
    }

    /// Which cached stems a choice uses, with the track name each gets.
    static func stemPicks(_ choice: StemChoice, in set: StemSet) -> [(file: String, name: String)] {
        func pick(_ name: String, as shown: String? = nil) -> (file: String, name: String)? {
            set.file(name).map { ($0, shown ?? name) }
        }
        switch choice {
        case .allStems:
            return set.names.filter { $0 != "INSTRUMENTAL" }.compactMap { pick($0) }
        case .vocalsAndInstrumental:
            return [pick("VOCALS"), pick("INSTRUMENTAL")].compactMap { $0 }
        case .single(let s):
            return [pick(s.name) ?? pick("OTHER")].compactMap { $0 }
        }
    }

    private func placeCachedStems(_ set: StemSet, folder: URL, source: AudioClip, region: Region, trackID: UUID, choice: StemChoice) {
        let picks = Self.stemPicks(choice, in: set)
        guard !picks.isEmpty else { flash("STEM SEPARATION FAILED"); return }
        let audioFolder = store.audioFolder
        let ids = picks.map { _ in UUID() }
        // Copies into the song's Audio folder (a clone on the iPad's drive: instant, no extra space).
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            try? FileManager.default.createDirectory(at: audioFolder, withIntermediateDirectories: true)
            let ok = zip(picks, ids).allSatisfy { p, id in
                (try? FileManager.default.copyItem(at: folder.appendingPathComponent(p.file),
                                                   to: audioFolder.appendingPathComponent("\(id.uuidString).wav"))) != nil
            }
            DispatchQueue.main.async {
                guard let self else { return }
                guard ok else {
                    ids.forEach { try? FileManager.default.removeItem(at: audioFolder.appendingPathComponent("\($0.uuidString).wav")) }
                    self.flash("STEM SEPARATION FAILED"); return
                }
                self.addStemTracks(picks: picks, ids: ids, set: set, source: source, region: region, trackID: trackID, choice: choice)
            }
        }
    }

    private func addStemTracks(picks: [(file: String, name: String)], ids: [UUID], set: StemSet, source: AudioClip,
                               region: Region, trackID: UUID, choice: StemChoice) {
        let sourceName = project.track(trackID)?.name ?? region.name
        var clips: [AudioClip] = []
        var tracks: [Track] = []
        for (i, p) in picks.enumerated() {
            var clip = AudioClip(id: ids[i], name: "\(region.name) \(p.name)", fileName: "\(ids[i].uuidString).wav",
                                 sampleRate: set.sampleRate, frames: set.frames, channels: 2,
                                 detectedTempo: source.detectedTempo, detectedKey: source.detectedKey)
            // Same times as the source file, so its slice markers fit the stem too.
            clip.transients = source.transients
            clip.transientSensitivity = source.transientSensitivity
            var t = Track(name: "\(sourceName) \(p.name)", kind: .audio)
            t.color = Self.stemColor(p.name)
            var r = region
            r.id = UUID()
            r.name = clip.name
            r.audioClipID = clip.id
            r.muted = false
            r.takes = []
            r.color = nil
            t.regions = [r]
            clips.append(clip)
            tracks.append(t)
        }
        edit("Stem Separation") { p in
            p.audioClips.append(contentsOf: clips)
            if choice.mutesOriginal { p.update(trackID) { $0.update(region: region.id) { $0.muted = true } } }
            let at = (p.tracks.firstIndex { $0.id == trackID } ?? (p.tracks.count - 1)) + 1
            p.tracks.insert(contentsOf: tracks, at: min(at, p.tracks.count))
        }
        let how = set.byAI ? " (AI)" : ""
        if case .single(.piano) = choice, !set.byAI {
            flash("PIANO NEEDS THE AI MODEL: GAVE OTHER INSTRUMENTS UNDER \(sourceName.uppercased())")
        } else {
            flash(choice.mutesOriginal ? "\(tracks.count) STEMS\(how) UNDER \(sourceName.uppercased()) · ORIGINAL MUTED"
                                       : "\(picks.map(\.name).joined(separator: " + "))\(how) UNDER \(sourceName.uppercased())")
        }
    }

    static func stemColor(_ name: String) -> TrackColor {
        switch name {
        case "VOCALS": return .amber
        case "DRUMS": return .red
        case "BASS": return .violet
        case "GUITAR": return .orange
        case "PIANO": return .blue
        default: return .teal
        }
    }
}
