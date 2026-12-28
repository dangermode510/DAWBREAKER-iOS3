// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Follow Tempo, Stretch Mode and slicing: the region menu's edits
//
// The audio region menu (right-click / two-finger tap on the waveform, in the
// Tracks area and the audio editor; UI/AudioAnalysisMenu.swift) has the audio-clip
// items, each one undo step through `Session.edit`:
//
//   Follow Tempo          on: the region's beats become beats of its audio (source tempo = the
//                         project tempo now, so nothing moves); later BPM changes stretch it
//                         (pitch kept) and its downbeats stay on the grid. Off: plays at its own
//                         speed again, resized so it still holds the same audio.
//   Fit to Tempo          Tempo Detect, then Follow Tempo from the detected tempo: the audio is
//                         stretched to the project tempo now and follows it from then on.
//   Stretch Mode          Auto · Slice (Rhythmic) · Monophonic (Tones) · Polyphonic (Complex) · Speed.
//   Slicing › Detect Transients (Low / Medium / High)   slice markers on the clip (drawn on the waveform)
//             Slice at Transients                       the region is cut into one region per hit
//             Slice to Grid › 1 Bar / 1 Beat / 1/8 / 1/16
//             Quantize Slices to Grid › 1 Beat / 1/8 / 1/16   warp markers pull each hit onto the grid
//             Clear Warp Markers · Clear Slice Markers
//
// Rendering is Engine/FlexCache.swift; the maths is Model/FlexTime.swift.

extension Region {
    /// Follow Tempo is in force (audio with a source tempo).
    var followsTempo: Bool { kind == .audio && followTempo && sourceTempo > 0 }

    /// The region's content beats ↔ file seconds: the audio's own tempo and warps when it
    /// follows, the project tempo when it plays at its own speed.
    func flexMap(projectTempo: Double) -> FlexTimeMap {
        followsTempo ? FlexTimeMap(sourceTempo: sourceTempo, markers: warpMarkers) : FlexTimeMap(sourceTempo: projectTempo)
    }

    /// Everything measured in content beats scaled by `f` (the same audio, at a new beats-per-second).
    mutating func rescaleContent(by f: Double) {
        guard f > 0, abs(f - 1) > 1e-12 else { return }
        lengthBeats = max(Region.minimumPieceBeats, lengthBeats * f)
        offsetBeats *= f
        audioLoopAnchorBeats = audioLoopAnchorBeats.map { $0 * f }
        fadeInBeats *= f
        fadeOutBeats *= f
        loopLengthBeats *= f
        for i in chords.indices { chords[i].startBeats *= f; chords[i].lengthBeats *= f }
        for i in takes.indices { takes[i].delta *= f }
        warpMarkers = warpMarkers.map { WarpMarker(sourceSeconds: $0.sourceSeconds, beat: $0.beat * f) }
    }

    /// The song beat where file second `s` plays in this region (first pass; nil outside it).
    func songBeat(ofSourceSeconds s: Double, projectTempo: Double) -> Double? {
        let b = startBeats + flexMap(projectTempo: projectTempo).beat(atSeconds: s) - offsetBeats
        return b > startBeats && b < endBeats ? b : nil
    }

    /// The region cut at song beats `cuts` (each piece keeps its audio where it was, like the
    /// Scissors): the fade-in stays on the first piece, the fade-out on the last.
    func sliced(at cuts: [Double]) -> [Region] {
        let inside = Array(Set(cuts.filter { $0 > startBeats + Region.minimumPieceBeats - 1e-9 && $0 < endBeats - Region.minimumPieceBeats + 1e-9 })).sorted()
        guard !inside.isEmpty else { return [self] }
        var edges = [startBeats] + inside + [endBeats]
        // Pieces shorter than the finest grid line are merged into the one before.
        var cleaned: [Double] = [edges[0]]
        for e in edges.dropFirst() where e - cleaned[cleaned.count - 1] >= Region.minimumPieceBeats - 1e-9 { cleaned.append(e) }
        if cleaned.last! < endBeats { cleaned[cleaned.count - 1] = endBeats }
        edges = cleaned
        var out: [Region] = []
        for i in 0..<(edges.count - 1) {
            var r = self
            if i > 0 { r.id = UUID() }
            r.startBeats = edges[i]
            r.lengthBeats = edges[i + 1] - edges[i]
            r.offsetBeats = offsetBeats + (edges[i] - startBeats)
            if i > 0 { r.fadeInBeats = 0 }
            if i < edges.count - 2 { r.fadeOutBeats = 0 }
            r.looped = false
            r.audioLoopAnchorBeats = nil
            out.append(r)
        }
        return out
    }
}

extension Session {

    /// The audio regions a region-menu flex item acts on: every selected audio region when the
    /// menu's region is one of several selected, else just it.
    func flexTargets(regionID: UUID, trackID: UUID) -> [(track: UUID, region: UUID)] {
        if selectedRegionIDs.count > 1, selectedRegionIDs.contains(regionID) {
            var out: [(track: UUID, region: UUID)] = []
            for t in project.tracks { for r in t.regions where r.kind == .audio && selectedRegionIDs.contains(r.id) { out.append((track: t.id, region: r.id)) } }
            if !out.isEmpty { return out }
        }
        return [(trackID, regionID)]
    }

    /// What Auto picked for a region's clip ("Auto (Slice)"), once a stretch has run.
    func autoStretchChoice(for region: Region) -> StretchMode? {
        region.audioClipID.flatMap { engine.flex.autoModes[$0] }
    }

    /// Asking a region to stretch is asking for Flex: with Flex Off in Settings › Project › Flex,
    /// it turns on (Flex On, Smart Tempo Off), so the menu item always does what it says.
    @discardableResult
    private func flexAllowed() -> Bool {
        if !project.settings.flexMode.flexOn {
            updateSettings { $0.flexMode = .flexOnSmartTempoOff }
            flash("FLEX TURNED ON (SETTINGS › PROJECT › FLEX)")
        }
        return true
    }

    // MARK: Follow Tempo

    func setFollowTempo(regionID: UUID, trackID: UUID, on: Bool) {
        if on && !flexAllowed() { return }
        let targets = flexTargets(regionID: regionID, trackID: trackID)
        let tempo = project.tempo
        edit(on ? "Follow Tempo" : "Follow Tempo Off") { p in
            for t in targets {
                p.update(t.track) { track in
                    track.update(region: t.region) { r in
                        guard r.kind == .audio else { return }
                        if on {
                            guard !r.followsTempo else { return }
                            r.followTempo = true
                            r.sourceTempo = tempo                  // as heard now: nothing moves
                        } else {
                            guard r.followTempo else { return }
                            if r.sourceTempo > 0 { r.rescaleContent(by: tempo / r.sourceTempo) }
                            r.followTempo = false
                            r.sourceTempo = 0
                        }
                    }
                }
            }
        }
        flash(on ? "FOLLOW TEMPO ON — LOCKED TO THE GRID" : "FOLLOW TEMPO OFF — PLAYS AT ITS OWN SPEED")
    }

    /// Fit to Tempo: detect the clip's tempo, then follow the project from it.
    func fitToTempo(regionID: UUID, trackID: UUID) {
        guard let region = project.track(trackID)?.region(regionID), let clip = audioClip(for: region) else {
            flash("FIT TO TEMPO: PICK AN AUDIO REGION"); return
        }
        flash("TEMPO SYNC FROM PROJECT…")
        detect(clip, title: "TEMPO SYNC FROM PROJECT", tempo: true, key: false) { [weak self] tempo, _, _ in
            guard let self else { return }
            guard let tempo else { self.flash("NO CLEAR TEMPO IN \(clip.name.uppercased())"); return }
            self.fit(regionID: regionID, trackID: trackID, clipID: clip.id, detected: tempo)
        }
    }

    /// Main thread: Follow Tempo from `detected` (taken half / double time toward the project).
    func fit(regionID: UUID, trackID: UUID, clipID: UUID, detected: Double) {
        guard detected.isFinite, detected > 0, project.track(trackID)?.region(regionID)?.audioClipID == clipID else { return }
        let source = (Session.stretchSource(tempo: detected, project: project.tempo) * 100).rounded() / 100
        let tempo = project.tempo
        edit("Tempo Sync from Project") { p in
            if !p.settings.flexMode.flexOn { p.settings.flexMode = .flexOnSmartTempoOff }
            if let i = p.audioClips.firstIndex(where: { $0.id == clipID }) { p.audioClips[i].detectedTempo = (detected * 10).rounded() / 10 }
            p.update(trackID) { track in
                track.update(region: regionID) { r in
                    let current = r.followsTempo ? r.sourceTempo : tempo
                    r.rescaleContent(by: source / current)
                    r.followTempo = true
                    r.sourceTempo = source
                }
            }
        }
        if let r = project.track(trackID)?.region(regionID) { growSong(to: r.endBeats) }
        flash("FIT \(Session.tempoText(source)) → \(Session.tempoText(tempo)) · FOLLOWS TEMPO")
    }

    /// Use the selected file's detected BPM as the global tempo, in one undoable edit.
    func tempoSyncFromAudio(regionID: UUID, trackID: UUID) {
        guard let region = project.track(trackID)?.region(regionID), let clip = audioClip(for: region) else { return }
        detect(clip, title: "TEMPO SYNC FROM AUDIO", tempo: true, key: false) { [weak self] detected, _, _ in
            guard let self, let detected, detected.isFinite, detected > 0 else { return }
            guard self.project.track(trackID)?.region(regionID)?.audioClipID == clip.id else { return }
            let target = (min(max(detected, Self.tempoRange.lowerBound), Self.tempoRange.upperBound) * 10).rounded() / 10
            let old = self.project.tempo
            self.edit("Tempo Sync from Audio") { p in
                if !p.settings.flexMode.flexOn { p.settings.flexMode = .flexOnSmartTempoOff }
                if let i = p.audioClips.firstIndex(where: { $0.id == clip.id }) { p.audioClips[i].detectedTempo = detected }
                let tempos = Dictionary(uniqueKeysWithValues: p.audioClips.compactMap { c in
                    c.detectedTempo.flatMap { $0.isFinite && $0 > 0 ? (c.id, $0) : nil }
                })
                let targets = p.tracks.flatMap { t in t.regions.filter { $0.kind == .audio }.map { (t.id, $0.id) } }
                for (tid, rid) in targets {
                    p.update(tid) { track in
                        track.update(region: rid) { r in
                            guard let id = r.audioClipID else { return }
                            if r.followsTempo && rid != regionID { return }
                            let current = r.followsTempo ? r.sourceTempo : old
                            if let source = tempos[id] {
                                r.rescaleContent(by: source / max(current, 1))
                                r.sourceTempo = source
                                r.followTempo = true
                            } else {
                                // Unknown tempo: retain native playback duration, do not guess.
                                r.rescaleContent(by: target / max(old, 1))
                            }
                        }
                    }
                }
                p.tempo = target
            }
            self.showReadout(nil, "Tempo", Self.tempoText(target))
        }
    }

    // MARK: Stretch Mode

    func setStretchMode(regionID: UUID, trackID: UUID, _ mode: StretchMode) {
        let targets = flexTargets(regionID: regionID, trackID: trackID)
        edit("Stretch Mode") { p in
            for t in targets { p.update(t.track) { $0.update(region: t.region) { $0.stretchMode = mode } } }
        }
        flash("STRETCH MODE: \(mode.label.uppercased())")
    }

    // MARK: Slice markers

    /// Detect Transients: slice markers on the clip, found on a background queue.
    func detectTransients(regionID: UUID, trackID: UUID, sensitivity: Double, then: (() -> Void)? = nil) {
        guard let region = project.track(trackID)?.region(regionID), let clip = audioClip(for: region),
              let buffer = engine.clips.buffer(for: clip.id) else {
            flash("DETECT TRANSIENTS: PICK AN AUDIO REGION"); return
        }
        guard !analyzingClipIDs.contains(clip.id) else { flash("STILL ANALYSING \(clip.name.uppercased())"); return }
        analyzingClipIDs.insert(clip.id)
        clipJobs[clip.id] = ClipJob(title: "TRANSIENTS", fraction: nil)
        let rate = engine.sampleRate
        let clipID = clip.id
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let frames = TransientDetector.detect(left: buffer.left, right: buffer.right, frames: buffer.frames,
                                                  sampleRate: rate, sensitivity: sensitivity)
            let seconds = frames.map { Double($0) / rate }
            DispatchQueue.main.async {
                guard let self else { return }
                self.analyzingClipIDs.remove(clipID)
                self.clipJobs[clipID] = nil
                self.edit("Detect Transients") { p in
                    guard let i = p.audioClips.firstIndex(where: { $0.id == clipID }) else { return }
                    p.audioClips[i].transients = seconds
                    p.audioClips[i].transientSensitivity = sensitivity
                }
                self.flash(seconds.isEmpty ? "NO TRANSIENTS FOUND" : "\(seconds.count) SLICE MARKERS")
                then?()
            }
        }
    }

    /// The clip's slice markers, detected first (Medium) if it has none.
    private func withTransients(regionID: UUID, trackID: UUID, _ body: @escaping ([Double]) -> Void) {
        guard let region = project.track(trackID)?.region(regionID), let clip = audioClip(for: region) else {
            flash("PICK AN AUDIO REGION"); return
        }
        if let t = clip.transients { body(t); return }
        detectTransients(regionID: regionID, trackID: trackID, sensitivity: TransientDetector.defaultSensitivity) { [weak self] in
            guard let self, let r = self.project.track(trackID)?.region(regionID), let c = self.audioClip(for: r) else { return }
            body(c.transients ?? [])
        }
    }

    func clearSliceMarkers(regionID: UUID, trackID: UUID) {
        guard let region = project.track(trackID)?.region(regionID), let clip = audioClip(for: region) else { return }
        edit("Clear Slice Markers") { p in
            guard let i = p.audioClips.firstIndex(where: { $0.id == clip.id }) else { return }
            p.audioClips[i].transients = nil
            p.audioClips[i].transientSensitivity = nil
        }
        flash("SLICE MARKERS CLEARED")
    }

    // MARK: Slicing

    /// Slice at Transients: one region per hit (chop at transient markers).
    func sliceAtTransients(regionID: UUID, trackID: UUID) {
        withTransients(regionID: regionID, trackID: trackID) { [weak self] seconds in
            guard let self, let r = self.project.track(trackID)?.region(regionID) else { return }
            guard !r.looped else { self.flash("TURN LOOP OFF TO SLICE"); return }
            let cuts = seconds.compactMap { r.songBeat(ofSourceSeconds: $0, projectTempo: self.project.tempo) }
            self.replaceWithSlices(regionID: regionID, trackID: trackID, cuts: cuts, label: "Slice at Transients")
        }
    }

    /// Slice to Grid: a cut on every `grid`-beat line of the song inside the region.
    func sliceToGrid(regionID: UUID, trackID: UUID, grid: Double) {
        guard let r = project.track(trackID)?.region(regionID), grid > 0 else { return }
        guard !r.looped else { flash("TURN LOOP OFF TO SLICE"); return }
        var cuts: [Double] = []
        var b = (r.startBeats / grid).rounded(.down) * grid + grid
        while b < r.endBeats - 1e-9 { cuts.append(b); b += grid }
        replaceWithSlices(regionID: regionID, trackID: trackID, cuts: cuts, label: "Slice to Grid")
    }

    private func replaceWithSlices(regionID: UUID, trackID: UUID, cuts: [Double], label: String) {
        guard let r = project.track(trackID)?.region(regionID) else { return }
        let pieces = r.sliced(at: cuts)
        guard pieces.count > 1 else { flash("NOTHING TO SLICE IN THIS REGION"); return }
        edit(label) { p in
            p.update(trackID) { track in
                track.regions.removeAll { $0.id == regionID }
                track.regions.append(contentsOf: pieces)
            }
        }
        selectedRegionIDs = Set(pieces.map(\.id))
        flash("\(pieces.count) SLICES")
    }

    // MARK: Warp markers

    /// Quantize Slices to Grid: each hit pinned to the nearest `grid` line (turns Follow Tempo on).
    /// Store Inspector quantization settings even when no transients have been detected.
    /// Re-quantize existing slices only; never start an unexpected analysis during a knob drag.
    func setAudioQuantizeSettings(regionID: UUID, trackID: UUID,
                                  strength: Int? = nil, swing: Int? = nil) {
        guard let region = project.track(trackID)?.region(regionID), region.kind == .audio else { return }
        let amount = min(100, max(0, strength ?? region.audioQuantizeStrength))
        let groove = min(75, max(50, swing ?? region.audioQuantizeSwing))
        guard amount != region.audioQuantizeStrength || groove != region.audioQuantizeSwing else { return }
        // Calculate from cached transients only. One edit covers the settings and any warp
        // update so a single Undo restores both.
        var updatedMarkers: [WarpMarker]? = nil
        if !region.warpMarkers.isEmpty,
           let clip = audioClip(for: region), let transients = clip.transients, !transients.isEmpty {
            let source = region.followsTempo ? region.sourceTempo : project.tempo
            updatedMarkers = FlexTimeMap.quantized(transients: transients, sourceTempo: source,
                                                   grid: region.audioQuantizeGrid,
                                                   gridOffset: region.offsetBeats - region.startBeats,
                                                   strength: Double(amount) / 100,
                                                   swing: Double(groove) / 100)
        }
        let markers = updatedMarkers
        edit("Audio Quantization Settings") { p in
            p.update(trackID) { track in
                track.update(region: regionID) { r in
                    r.audioQuantizeStrength = amount
                    r.audioQuantizeSwing = groove
                    if let markers { r.warpMarkers = markers }
                }
            }
        }
    }

    func quantizeSlices(regionID: UUID, trackID: UUID, grid: Double, strength: Int? = nil, swing: Int? = nil) {
        guard flexAllowed() else { return }
        withTransients(regionID: regionID, trackID: trackID) { [weak self] seconds in
            guard let self, let r = self.project.track(trackID)?.region(regionID) else { return }
            guard !seconds.isEmpty else { self.flash("NO TRANSIENTS TO QUANTIZE"); return }
            let tempo = self.project.tempo
            let source = r.followsTempo ? r.sourceTempo : tempo
            // A content beat on the song's grid: the file's start sits at song beat start − offset.
            let gridOffset = r.offsetBeats - r.startBeats
            let amount = min(100, max(0, strength ?? r.audioQuantizeStrength))
            let groove = min(75, max(50, swing ?? r.audioQuantizeSwing))
            let markers = FlexTimeMap.quantized(transients: seconds, sourceTempo: source, grid: grid,
                                                gridOffset: gridOffset, strength: Double(amount) / 100,
                                                swing: Double(groove) / 100)
            self.edit("Quantize Slices") { p in
                p.update(trackID) { track in
                    track.update(region: regionID) { x in
                        x.followTempo = true
                        x.sourceTempo = source
                        x.warpMarkers = markers
                        x.audioQuantizeGrid = grid
                        x.audioQuantizeStrength = amount
                        x.audioQuantizeSwing = groove
                    }
                }
            }
            self.flash("\(markers.count) SLICES ON THE GRID")
        }
    }

    /// Playback-only delay: independent of region placement, source samples and project tempo.
    func setAudioRegionDelay(regionID: UUID, trackID: UUID, milliseconds: Int, live: Bool = false) {
        guard project.track(trackID)?.region(regionID)?.kind == .audio else { return }
        let value = min(500, max(-500, milliseconds))
        let apply: (inout Project) -> Void = { p in
            p.update(trackID) { track in
                track.update(region: regionID) { $0.audioDelayMilliseconds = value }
            }
        }
        // Always commit the final drag value, even when it equals the latest live preview:
        // edit() captures the undo boundary; liveEdit() deliberately does not.
        if live {
            liveEdit(apply)
        } else {
            edit("Audio Region Delay", apply)
        }
    }

    /// Restore the original timing and quantize defaults in one undo step.
    func resetAudioQuantization(regionID: UUID, trackID: UUID) {
        guard project.track(trackID)?.region(regionID)?.kind == .audio else { return }
        edit("Reset Audio Quantization") { p in
            p.update(trackID) { track in
                track.update(region: regionID) { region in
                    region.warpMarkers = []
                    region.audioQuantizeGrid = 0.25
                    region.audioQuantizeStrength = 100
                    region.audioQuantizeSwing = 50
                }
            }
        }
        flash("AUDIO QUANTIZATION RESET")
    }

    func clearWarpMarkers(regionID: UUID, trackID: UUID) {
        let targets = flexTargets(regionID: regionID, trackID: trackID)
        edit("Clear Warp Markers") { p in
            for t in targets { p.update(t.track) { $0.update(region: t.region) { $0.warpMarkers = [] } } }
        }
        flash("WARP MARKERS CLEARED")
    }

    /// The slice markers to draw on a region: song beats (first pass, or every pass of a loop),
    /// and whether each is a warp marker (pinned to the grid).
    func sliceMarkerBeats(for region: Region) -> [(beat: Double, warped: Bool)] {
        guard let clip = audioClip(for: region), let seconds = clip.transients, !seconds.isEmpty else { return [] }
        let map = region.flexMap(projectTempo: project.tempo)
        let warped = Set(region.followsTempo ? region.warpMarkers.map(\.sourceSeconds) : [])
        var out: [(beat: Double, warped: Bool)] = []
        // A repeat is the selected span of the source. Transients in the hidden
        // part of the file must not appear in the clip's waveform on any pass.
        let anchor = region.audioLoopAnchor, period = region.audioLoopPeriod
        for s in seconds {
            let source = map.beat(atSeconds: s)
            var local = source - region.offsetBeats
            if region.looped {
                guard source >= anchor, source < anchor + period else { continue }
                local = local.truncatingRemainder(dividingBy: period)
                if local < 0 { local += period }
            }
            repeat {
                if local > 0, local < region.lengthBeats { out.append((beat: region.startBeats + local, warped: warped.contains(s))) }
                local += period
            } while region.looped && local < region.lengthBeats && out.count < 4096
            if out.count >= 4096 { break }
        }
        out.sort { $0.beat < $1.beat }
        return out
    }
}
