// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import AVFoundation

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
        AudioAnalysisCenter.shared.analyse(clipFileURL(clip), backgroundStemEligible: clip.allowsBackgroundStems) { [weak self] found in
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
        for clip in project.audioClips where used.contains(clip.id) {
            if let only, !only.contains(clip.id) { continue }
            guard let url = playableClipURL(clip) else { continue }
            let id = clip.id
            if clip.detectedTempo == nil && clip.detectedKey == nil {
                AudioAnalysisCenter.shared.analyse(url, backgroundStemEligible: clip.allowsBackgroundStems) { [weak self] a in
                    if let a { self?.storeAnalysisQuietly(a, clipID: id) }
                }
            } else {
                // Known BPM/key is not proof that the stem cache still exists.
                AudioAnalysisCenter.shared.precacheBackgroundStems(url, eligible: clip.allowsBackgroundStems)
            }
        }
    }

    // MARK: Stem Separation from the cache

    /// Region menu › Stem Separation: the chosen stems become tracks in a Folder Stack under the
    /// source (one stem a track; a single stem goes straight under it), each region a copy of the
    /// source region (same place, trim, fades, gain and Follow Tempo) playing its stem. With Cycle
    /// on over part of the clip, only that part is split and the stems cover just the cycle
    /// (Model/StemCycle.swift); else the whole file is split once and reused. One undo step.
    /// The tracks come as soon as the stems are split; the vocal model's cleaner VOCALS and
    /// INSTRUMENTAL follow in the background and replace those two tracks' sound when they land.
    func separateStems(regionID: UUID, trackID: UUID, choice: StemChoice = .allStems) {
        guard let track = project.track(trackID), let region = track.region(regionID), let clip = audioClip(for: region) else {
            flash("PICK AN AUDIO REGION"); return
        }
        guard !stemRegionsWaiting.contains(regionID) else { flash("STILL WORKING ON \(region.name.uppercased())"); return }
        let url = clipFileURL(clip)
        let transport = project.transport
        let cycle = StemCycle.cut(region, cycleOn: transport.loopEnabled, start: transport.loopStartBeats, end: transport.loopEndBeats)
        let bounds: (start: Double, end: Double)? = cycle.inCycle ? (transport.loopStartBeats, transport.loopEndBeats) : nil
        let map = project.settings.flexMode.flexOn ? region.flexMap(projectTempo: project.tempo) : FlexTimeMap(sourceTempo: project.tempo)
        let center = AudioAnalysisCenter.shared
        let wholeCached = center.result(for: url)?.stems != nil
        let span = cycle.inCycle && !wholeCached
            ? StemCycle.excerpt(cycle.region, map: map, fileSeconds: Double(clip.frames) / max(clip.sampleRate, 1)) : nil
        stemRegionsWaiting.insert(regionID)

        guard let span else {
            // The whole file: from the cache, or split now and kept for next time.
            if center.isSplitting(url) || !wholeCached { flash(cycle.inCycle ? "STEM SEPARATION · CYCLE…" : "STEM SEPARATION…") }
            AudioAnalysisCenter.shared.stems(for: url, vocalsAsked: choice.usesVocalPass) { [weak self] set, folder in
                guard let self else { return }
                self.stemRegionsWaiting.remove(regionID)
                guard let set, let folder else { self.flash("STEM SEPARATION FAILED"); return }
                guard let region = self.project.track(trackID)?.region(regionID) else { return }      // deleted meanwhile
                let part = bounds.flatMap { AudioClipEdits.trimmed(region, toStart: $0.start, end: $0.end) } ?? region
                self.placeCachedStems(set, folder: folder, source: clip, stemRegion: part, marks: clip.transients,
                                      trackID: trackID, sourceRegionID: regionID, cycle: bounds, choice: choice, splitURL: url)
            }
            return
        }

        // Only the cycle: its excerpt of the file is written, split, then thrown away (its stems
        // stay in the cache under its content, so the same cycle again is instant).
        flash("STEM SEPARATION · CYCLE…")
        let excerptURL = Self.stemExcerptURL(clipID: clip.id, span: span)
        let stemRegion = StemCycle.excerptRegion(cycle.region, from: span.from, map: map)
        let marks = StemCycle.excerptMarks(clip.transients, from: span.from, to: span.to)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let written = Self.writeExcerpt(of: url, from: span.from, to: span.to, into: excerptURL)
            DispatchQueue.main.async {
                guard let self else { return }
                guard written else {
                    self.stemRegionsWaiting.remove(regionID)
                    self.flash("STEM SEPARATION FAILED"); return
                }
                center.stems(for: excerptURL, shownOn: url, vocalsAsked: choice.usesVocalPass) { [weak self] set, folder in
                    // The excerpt stays until the vocal pass that follows has read it.
                    let removeExcerpt: () -> Void = { _ = try? FileManager.default.removeItem(at: excerptURL) }
                    if !choice.usesVocalPass {
                        center.cancel(excerptURL)                 // no vocal pass on an excerpt nobody needs VOCALS from
                        removeExcerpt()
                    } else if !center.whenVocalsImprove(excerptURL, shownOn: url, done: { _, _ in removeExcerpt() }) {
                        removeExcerpt()
                    }
                    guard let self else { return }
                    self.stemRegionsWaiting.remove(regionID)
                    guard let set, let folder else { self.flash("STEM SEPARATION FAILED"); return }
                    guard self.project.track(trackID)?.region(regionID) != nil else { return }        // deleted meanwhile
                    self.placeCachedStems(set, folder: folder, source: clip, stemRegion: stemRegion, marks: marks,
                                          trackID: trackID, sourceRegionID: regionID, cycle: bounds, choice: choice, splitURL: excerptURL)
                }
            }
        }
    }

    /// Where a cycle excerpt is written while it is split: named by clip and span, so the same
    /// cycle asked twice at once is one file.
    private static func stemExcerptURL(clipID: UUID, span: (from: Double, to: Double)) -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("StemCycle", isDirectory: true)
        let ms = { (s: Double) in Int((s * 1000).rounded()) }
        return dir.appendingPathComponent("\(clipID.uuidString)-\(ms(span.from))-\(ms(span.to)).wav")
    }

    /// File seconds `from…to` of `source`, at its own rate, as a stereo WAV (background queue).
    private static func writeExcerpt(of source: URL, from: Double, to: Double, into url: URL) -> Bool {
        guard let file = try? AVAudioFile(forReading: source) else { return false }
        let format = file.processingFormat
        let rate = format.sampleRate
        let first = AVAudioFramePosition(max(0, from * rate))
        let count = min(AVAudioFramePosition(max(0, (to - from) * rate)), file.length - first)
        guard count > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)) else { return false }
        file.framePosition = first
        guard (try? file.read(into: buffer, frameCount: AVAudioFrameCount(count))) != nil,
              let data = buffer.floatChannelData, buffer.frameLength > 0 else { return false }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let right = format.channelCount > 1 ? data[1] : data[0]
        return StereoWav.write(left: data[0], right: right, count: Int(buffer.frameLength), sampleRate: rate, to: url)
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

    /// `stemRegion`: the region every stem gets (its clip swapped in); `marks`: the stems' slice
    /// markers; `cycle`: the cycle when only its part was split; `splitURL`: the file that was split
    /// (the clip's, or its cycle excerpt), whose vocal pass may follow.
    private func placeCachedStems(_ set: StemSet, folder: URL, source: AudioClip, stemRegion: Region, marks: [Double]?,
                                  trackID: UUID, sourceRegionID: UUID, cycle: (start: Double, end: Double)?, choice: StemChoice,
                                  splitURL: URL) {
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
                self.addStemTracks(picks: picks, ids: ids, set: set, source: source, stemRegion: stemRegion, marks: marks,
                                   trackID: trackID, sourceRegionID: sourceRegionID, cycle: cycle, choice: choice)
                self.awaitBetterVocals(splitURL, set: set, placed: zip(picks, ids).map { p, id in (id: id, file: p.file) })
            }
        }
    }

    private func addStemTracks(picks: [(file: String, name: String)], ids: [UUID], set: StemSet, source: AudioClip,
                               stemRegion: Region, marks: [Double]?, trackID: UUID, sourceRegionID: UUID,
                               cycle: (start: Double, end: Double)?, choice: StemChoice) {
        guard let sourceTrack = project.track(trackID) else { return }
        let sourceName = sourceTrack.name
        var clips: [AudioClip] = []
        var tracks: [Track] = []
        // Two stems or more: in their own Folder Stack, where the source sat.
        var folder: Track? = nil
        if picks.count > 1 {
            var main = Track(name: "\(sourceName) STEMS", kind: .bus)
            main.stackKind = .folder
            main.stackParentID = sourceTrack.stackParentID
            main.color = .violet
            main.icon = "folder"
            folder = main
        }
        for (i, p) in picks.enumerated() {
            var clip = AudioClip(id: ids[i], name: "\(stemRegion.name) \(p.name)", fileName: "\(ids[i].uuidString).wav",
                                 sampleRate: set.sampleRate, frames: set.frames, channels: 2,
                                 detectedTempo: source.detectedTempo, detectedKey: source.detectedKey)
            // Same times as the split audio, so its slice markers fit the stem too.
            clip.transients = marks
            clip.stemOrigin = .stem
            clip.transientSensitivity = source.transientSensitivity
            clip.masterPitchBakedSemitones = source.masterPitchBakedSemitones
            // The separator actually labels its drum stream, so this is not a name guess.
            clip.masterPitchDrum = p.name.uppercased() == "DRUMS"
            var t = Track(name: "\(sourceName) \(p.name)", kind: .audio)
            t.color = Self.stemColor(p.name)
            t.stackParentID = folder?.id ?? sourceTrack.stackParentID
            var r = stemRegion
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
        let added = (folder.map { [$0] } ?? []) + tracks
        edit("Stem Separation") { p in
            p.audioClips.append(contentsOf: clips)
            if choice.mutesOriginal {
                p.update(trackID) { t in
                    guard let i = t.regions.firstIndex(where: { $0.id == sourceRegionID }) else { return }
                    if let c = cycle {
                        // Only the part the stems replace goes quiet: the original is cut at the cycle edges.
                        t.regions.replaceSubrange(i...i, with: StemCycle.mutedPieces(t.regions[i], start: c.start, end: c.end))
                    } else {
                        t.regions[i].muted = true
                    }
                }
            }
            let at = (p.tracks.firstIndex { $0.id == trackID } ?? (p.tracks.count - 1)) + 1
            p.tracks.insert(contentsOf: added, at: min(at, p.tracks.count))
            p.normalizeStacks()
        }
        let how = set.byAI ? " (AI)" : ""
        let part = cycle == nil ? "" : " · CYCLE"
        let place = folder.map { "IN \($0.name.uppercased())" } ?? "UNDER \(sourceName.uppercased())"
        if case .single(.piano) = choice, !set.byAI {
            flash("PIANO NEEDS THE AI MODEL: GAVE OTHER INSTRUMENTS\(part) UNDER \(sourceName.uppercased())")
        } else {
            flash(choice.mutesOriginal ? "\(tracks.count) STEMS\(how)\(part) \(place) · ORIGINAL MUTED"
                                       : "\(picks.map(\.name).joined(separator: " + "))\(how)\(part) \(place)")
        }
    }

    /// The vocal model's pass over `url`'s split, if one is coming: when it lands, the placed VOCALS
    /// and INSTRUMENTAL clips play its files. Clips deleted, undone or given another file meanwhile
    /// are left alone.
    private func awaitBetterVocals(_ url: URL, set: StemSet, placed: [(id: UUID, file: String)]) {
        let upgraded = Set([set.file("VOCALS"), set.file("INSTRUMENTAL")].compactMap { $0 })
        let wanted = placed.filter { upgraded.contains($0.file) }
        guard !wanted.isEmpty else { return }
        let projectID = project.id
        let names = Dictionary(uniqueKeysWithValues: wanted.map { w in
            (w.id, project.audioClips.first { $0.id == w.id }?.fileName ?? "")
        })
        AudioAnalysisCenter.shared.whenVocalsImprove(url) { [weak self] better, folder in
            guard let self, self.project.id == projectID, better != nil, let folder else { return }
            self.swapInBetterVocals(wanted, from: folder, placedNames: names)
        }
    }

    /// Copies the improved stem files into the Audio folder and points the clips at them without
    /// an undo step (every undo state gets the new file too, like a relinked clip).
    private func swapInBetterVocals(_ clips: [(id: UUID, file: String)], from folder: URL, placedNames: [UUID: String]) {
        let audioFolder = store.audioFolder
        let projectID = project.id
        let rate = engine.sampleRate
        // Capture only the still-live, original stem files. An unrelated clip edit,
        // relink or undo must never be overwritten by a late background result.
        let wanted = clips.compactMap { request -> (clip: AudioClip, file: String, previousFrames: Int?)? in
            guard let original = project.audioClips.first(where: { $0.id == request.id }),
                  original.fileName == placedNames[request.id], !original.isReferenced else { return nil }
            return (original, request.file, engine.clips.buffer(for: original.id)?.frames)
        }
        guard !wanted.isEmpty else { return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            // Copy and decode before touching the current project or graph. The old
            // snapshot keeps playing throughout. Unique filenames preserve all source files.
            var prepared: [(old: AudioClip, new: AudioClip, url: URL, buffer: ClipBuffer, identity: AudioClipStore.SourceIdentity)] = []
            for request in wanted {
                var replacement = request.clip
                replacement.fileName = "\(UUID().uuidString).wav"
                let url = audioFolder.appendingPathComponent(replacement.fileName)
                guard (try? FileManager.default.copyItem(at: folder.appendingPathComponent(request.file), to: url)) != nil else {
                    try? FileManager.default.removeItem(at: url)
                    continue
                }
                guard let info = AudioClipStore.describe(url),
                      request.clip.refinementTarget.acceptsMedia(.init(sampleRate: info.sampleRate, frames: info.frames, channels: info.channels)),
                      let identity = AudioClipStore.sourceIdentity(clip: replacement, url: url, sampleRate: rate),
                      let buffer = AudioClipStore.decode(url, to: rate, toFile: true),
                      request.clip.refinementTarget.acceptsDecode(frames: buffer.frames, at: rate, previousFrames: request.previousFrames) else {
                    try? FileManager.default.removeItem(at: url)
                    continue
                }
                prepared.append((request.clip, replacement, url, buffer, identity))
            }
            DispatchQueue.main.async {
                // Reject a rate change, deletion, undo or relink without touching a
                // live buffer. Clean up only the unpublished UUID-named copies.
                guard let self, self.project.id == projectID, self.store.audioFolder == audioFolder,
                      self.engine.sampleRate == rate else {
                    for item in prepared { try? FileManager.default.removeItem(at: item.url) }
                    return
                }
                var live: [UUID: (target: StemRefinementTarget, name: String)] = [:]
                for item in prepared {
                    guard self.project.audioClips.contains(where: {
                        item.old.refinementTarget.accepts($0.refinementTarget)
                    }),
                    self.engine.clips.installPrepared(clip: item.new, url: item.url, sampleRate: rate,
                                                      buffer: item.buffer, expectedIdentity: item.identity) else {
                        try? FileManager.default.removeItem(at: item.url)
                        continue
                    }
                    live[item.old.id] = (item.old.refinementTarget, item.new.fileName)
                }
                guard !live.isEmpty else { return }
                // Quietly repoint all still-matching historical versions, without
                // altering region timing, gain, note edits, undo labels or selection.
                // Install first, then publish the graph on the same control-thread turn.
                if self.changeClipsQuietly({ p in
                    for i in p.audioClips.indices {
                        let id = p.audioClips[i].id
                        guard let item = live[id], item.target.accepts(p.audioClips[i].refinementTarget) else { continue }
                        p.audioClips[i].fileName = item.name
                    }
                }) {
                    self.engine.apply(self.project)
                    self.flash(live.count == 1 ? "CLEANER STEM IN: VOCAL MODEL" : "CLEANER VOCALS + INSTRUMENTAL IN: VOCAL MODEL")
                }
            }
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

private extension AudioClip {
    var refinementTarget: StemRefinementTarget {
        .init(id: id, fileName: fileName, media: .init(sampleRate: sampleRate, frames: frames, channels: channels),
              referenced: isReferenced)
    }
}
