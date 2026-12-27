// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Session: ⌘J Join (Model/JoinAcrossTracks.swift has the rules)
//
// ⌘J joins what is picked: in the piano roll the selected notes (Join Selected Notes), in the
// audio Editor its picked regions, in the Tracks area the selected regions. Regions on one track
// join as the region menu's Join does. Regions on several tracks join onto the top one: MIDI at
// once (every note as heard); audio asks first, Mono Mixdown or Stereo Mixdown, then renders each
// track's picked regions (before its plug-ins), mixes them into one file and puts that on the top
// track as one undo step. The picked regions leave every track.

extension Session {
    /// The question ⌘J asks before an audio join across tracks (RootView shows it).
    struct JoinMixdownAsk: Equatable {
        var regions: Int
        var tracks: Int
    }

    /// ⌘J in the Tracks area (or the audio Editor's picked regions while it has the key focus).
    func joinSelectedRegions() {
        if keyFocus == .editor, editorOpen, let id = selectedChannelID, project.track(id)?.kind == .audio,
           !audioEditor.selection.isEmpty {
            audioJoin(id); return
        }
        let groups = joinGroups()
        switch JoinAcrossTracks.plan(groups, kinds: joinKinds(groups)) {
        case .nothing:
            flash("SELECT TWO OR MORE REGIONS TO JOIN (⌘J)")
        case .oneTrack(let trackID):
            joinRegions(trackID: trackID, regionID: selectedRegionID)
        case .mixedKinds:
            flash("JOIN: ALL MIDI OR ALL AUDIO")
        case .midi(let target):
            joinMidiAcrossTracks(groups, onto: target)
        case .audio:
            joinMixdownAsk = JoinMixdownAsk(regions: groups.reduce(0) { $0 + $1.regionIDs.count }, tracks: groups.count)
        }
    }

    /// The answer to the mono / stereo question.
    func answerJoinMixdown(mono: Bool) {
        joinMixdownAsk = nil
        let groups = joinGroups()
        guard case .audio(let target) = JoinAcrossTracks.plan(groups, kinds: joinKinds(groups)) else {
            flash("JOIN: THE SELECTION CHANGED"); return
        }
        joinAudioAcrossTracks(groups, onto: target, mono: mono)
    }

    /// The picked regions by track: a Marquee selection's regions on each track it spans, else
    /// the selected regions (or the one selected region).
    private func joinGroups() -> [JoinAcrossTracks.Group] {
        var picked: [(trackIndex: Int, trackID: UUID, regionID: UUID, start: Double)] = []
        if let m = tracksMarquee, !m.tracks.isEmpty {
            for (i, t) in project.tracks.enumerated() where m.tracks.contains(t.id) {
                for r in t.regions where r.endBeats > m.start && r.startBeats < m.end { picked.append((i, t.id, r.id, r.startBeats)) }
            }
        } else {
            let ids = selectedRegionIDs.isEmpty ? Set(selectedRegionID.map { [$0] } ?? []) : selectedRegionIDs
            for (i, t) in project.tracks.enumerated() {
                for r in t.regions where ids.contains(r.id) { picked.append((i, t.id, r.id, r.startBeats)) }
            }
        }
        return JoinAcrossTracks.groups(picked)
    }

    private func joinKinds(_ groups: [JoinAcrossTracks.Group]) -> Set<RegionKind> {
        Set(joinParts(groups).map(\.region.kind))
    }

    private func joinParts(_ groups: [JoinAcrossTracks.Group]) -> [(trackID: UUID, region: Region)] {
        groups.flatMap { g in g.regionIDs.compactMap { id in project.track(g.trackID)?.region(id).map { (g.trackID, $0) } } }
    }

    /// MIDI from several tracks: one region on the top track holding every note as heard.
    private func joinMidiAcrossTracks(_ groups: [JoinAcrossTracks.Group], onto target: UUID) {
        let parts = joinParts(groups)
        let joined = Session.joinedMidiRegion(parts.map(\.region))
        let ids = Set(parts.map(\.region.id))
        edit("Join") { p in
            for g in groups { p.update(g.trackID) { tt in tt.regions.removeAll { ids.contains($0.id) } } }
            p.update(target) { tt in tt.regions.append(joined) }
        }
        selectedRegionIDs = []
        selectedRegionID = joined.id
        tracksMarquee = nil
        flash("JOINED \(parts.count) REGIONS FROM \(groups.count) TRACKS: \(joined.notes.count) NOTES ON ONE CLIP")
    }

    /// Audio from several tracks: each track's picked regions rendered on their own (before the
    /// track's plug-ins), one after another, then mixed into one file on the top track.
    private func joinAudioAcrossTracks(_ groups: [JoinAcrossTracks.Group], onto target: UUID, mono: Bool) {
        let parts = joinParts(groups)
        guard parts.count >= 2, let start = parts.map(\.region.startBeats).min(), let end = parts.map(\.region.endBeats).max(),
              let first = parts.first?.region else { return }
        let rate = engine.sampleRate
        let frames = Int64((end - start) * 60 / max(project.tempo, 1) * rate)
        guard frames > 0, beginRender("JOINING \(parts.count) REGIONS FROM \(groups.count) TRACKS (\(mono ? "MONO" : "STEREO"))") else { return }
        let ids = Set(parts.map(\.region.id))
        let live = storeLivePluginStates()
        var only = live
        only.transport.loopEnabled = false
        for g in groups {
            only.update(g.trackID) { tt in for i in tt.regions.indices where !ids.contains(tt.regions[i].id) { tt.regions[i].muted = true } }
        }
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("join-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        let urls = groups.indices.map { temp.appendingPathComponent("track-\($0).wav") }
        let n = Double(groups.count)

        func fail() {
            endRender()
            try? FileManager.default.removeItem(at: temp)
            flash("JOIN FAILED")
        }
        func finish() {
            let renders = urls.compactMap { url -> (left: [Float], right: [Float])? in
                guard let b = AudioClipStore.decode(url, to: rate) else { return nil }
                return (Array(UnsafeBufferPointer(start: b.left, count: b.frames)), Array(UnsafeBufferPointer(start: b.right, count: b.frames)))
            }
            guard renders.count == groups.count else { fail(); return }
            let mix = JoinAcrossTracks.mixdown(renders, frames: Int(frames), mono: mono)
            let clipID = UUID()
            try? FileManager.default.createDirectory(at: store.audioFolder, withIntermediateDirectories: true)
            let url = store.audioFolder.appendingPathComponent("\(clipID.uuidString).wav")
            let written = StereoWav.write(mix.left, mix.right, sampleRate: rate, to: url, channels: mono ? 1 : 2)
            try? FileManager.default.removeItem(at: temp)
            endRender()
            guard written else { flash("JOIN FAILED"); return }
            var clip = AudioClip(id: clipID, name: "\(first.name) JOIN", fileName: url.lastPathComponent, sampleRate: rate,
                                 frames: frames, channels: mono ? 1 : 2)
            let sources: [(Track, [Region])] = groups.compactMap { group in
                guard let track = only.track(group.trackID) else { return nil }
                return (track, only.playedRegions(track).filter { !$0.muted && ids.contains($0.id) })
            }
            only.stampMasterPitch(&clip, sources: sources)
            let joined = Region(kind: .audio, name: first.name, startBeats: start, lengthBeats: end - start, audioClipID: clipID)
            edit("Join") { p in
                p.audioClips.append(clip)
                for g in groups { p.update(g.trackID) { tt in tt.regions.removeAll { ids.contains($0.id) } } }
                p.update(target) { tt in tt.regions.append(joined) }
            }
            selectedRegionIDs = []
            selectedRegionID = joined.id
            tracksMarquee = nil
            flash("JOINED \(parts.count) REGIONS FROM \(groups.count) TRACKS (\(mono ? "MONO" : "STEREO"))")
        }
        func render(_ i: Int) {
            guard i < groups.count else { finish(); return }
            engine.renderTrack(groups[i].trackID, preRack: true, fromBeat: start, frames: frames, to: urls[i], using: only, restore: live,
                               progress: { [weak self] p in self?.renderProgress((Double(i) + p) / n * 0.95) }) { ok in
                ok ? render(i + 1) : fail()
            }
        }
        render(0)
    }
}
