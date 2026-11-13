// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Session: automatic analysis of audio put in the arrangement, and stems from the cache
//
// Every audio file imported or dropped into the song is analysed in the background
// (Model/AudioAnalysisCenter.swift). When its tempo, key and scale are known:
//   - they are written on its clip (shown on the region, saved with the song); this is not an
//     undo step, and every undo state gets it too, so undo never takes the readout away;
//   - the song itself never changes: its tempo and key move only when asked from the clip's
//     menu (Track Match (Project Tempo to Audio), Detect and Match);
//   - only with Smart Tempo switched on (Settings › Project › Flex, off by default) does a clip
//     with a tempo follow the song tempo (Fit to Tempo, `NewAudioPlan`); one-shots never do.
// A song opened from before gets its clips' readouts from the cache, or analysed in the
// background (readouts only; nothing in an existing song moves).
// The region menu's detectors (Model/ClipAnalysis.swift › detect) and Stem Separation read the
// same results: no file is analysed or split twice.

extension Session {

    /// A clip's file: in the project's Audio folder, or where a referenced clip lives
    /// (Model/Session+SampleReference.swift). An offline referenced clip gets a path that is
    /// never there, so every reader (waveform, analysis, clip edits) fails cleanly, reads nothing
    /// on the main thread and copies nothing in its place.
    func clipFileURL(_ clip: AudioClip) -> URL {
        playableClipURL(clip) ?? FileManager.default.temporaryDirectory.appendingPathComponent("Offline-\(clip.id.uuidString)", isDirectory: false)
    }

    func clipFileURL(for region: Region) -> URL? { audioClip(for: region).map(clipFileURL) }

    /// Main thread, after `processNewAudio`'s trim: analyse the region's clip and show what it
    /// found; with Smart Tempo on, the clip then follows the song tempo.
    func autoAnalyse(regionID: UUID, trackID: UUID, alignBars: Bool) {
        guard let region = project.track(trackID)?.region(regionID), let clip = audioClip(for: region) else { return }
        let clipID = clip.id
        AudioAnalysisCenter.shared.analyse(clipFileURL(clip)) { [weak self] found in
            guard let self, var a = found else { return }
            self.storeAnalysisQuietly(a, clipID: clipID)
            guard let clip = self.project.audioClips.first(where: { $0.id == clipID }),
                  self.project.track(trackID)?.region(regionID) != nil else { return }
            // A tempo in the file's name wins (Model/SoundNameTags.swift).
            if let t = clip.detectedTempo { a.tempo = t }
            guard case .follow(let tempo) = NewAudioPlan.plan(a, smartTempo: self.project.settings.flexMode.smartTempo) else { return }
            self.fit(regionID: regionID, trackID: trackID, clipID: clipID, detected: tempo)
            if alignBars { self.alignToBar(regionID: regionID, trackID: trackID) }
        }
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
        changeClipsQuietly(fill)
    }

    /// A song just opened: every clip without a readout gets one, from the cache at once or
    /// analysed in the background. Nothing moves. `only`: just these clips (referenced clips
    /// that just came online); referenced clips not open yet wait for that.
    func autoAnalyseSong(only: Set<UUID>? = nil) {
        let used = Set(project.tracks.flatMap { $0.regions.compactMap(\.audioClipID) })
        for clip in project.audioClips where used.contains(clip.id) && clip.detectedTempo == nil && clip.detectedKey == nil {
            if let only, !only.contains(clip.id) { continue }
            guard playableClipURL(clip) != nil else { continue }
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
