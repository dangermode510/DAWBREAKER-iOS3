// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Session: Ctrl-X Strip Silence (Model/StripSilence.swift, UI/StripSilenceWindow.swift)
//
// Ctrl-X (or an audio clip's menu › Strip Silence…) opens the window on the selected audio clips:
// the audio Editor's picked regions while it has the key focus, else the clips picked in the
// Tracks area. Nothing in the song changes while it is open: the parts that would be cut out are
// drawn dimmed over each clip and follow every control. Accept or Ctrl-X again splits each clip
// into its kept parts (one undo step, "Strip Silence"); ✕ or ⌘W closes and leaves the clips.

extension Session {
    private static let stripSilenceSettingsKey = "DAWBREAKER.StripSilenceSettings.v1"

    static func savedStripSilenceSettings() -> StripSilenceSettings {
        guard let d = UserDefaults.standard.data(forKey: stripSilenceSettingsKey),
              let s = try? JSONDecoder().decode(StripSilenceSettings.self, from: d) else { return StripSilenceSettings() }
        return s.clamped
    }

    /// The audio clips Ctrl-X works on, in song order: the audio Editor's picked regions while it
    /// has the key focus, else every audio clip picked in the Tracks area.
    func stripSilenceCandidates() -> [(trackID: UUID, regionID: UUID)] {
        if keyFocus == .editor, editorOpen, let id = selectedChannelID, project.track(id)?.kind == .audio {
            let picked = audioTargets(id).filter { $0.kind == .audio }
            if !picked.isEmpty { return picked.map { (trackID: id, regionID: $0.id) } }
        }
        let ids = selectedRegionIDs.isEmpty ? Set(selectedRegionID.map { [$0] } ?? []) : selectedRegionIDs
        var out: [(trackID: UUID, regionID: UUID)] = []
        for t in project.tracks {
            for r in t.sortedRegions where ids.contains(r.id) && r.kind == .audio { out.append((trackID: t.id, regionID: r.id)) }
        }
        return out
    }

    /// Ctrl-X. Open already: shows it when Shift-V hid it, else accepts and closes.
    func openStripSilence(regionID: UUID? = nil, trackID: UUID? = nil) {
        guard !stripSilenceOpen else { if popUpsHidden { popUpsHidden = false } else { acceptStripSilence() }; return }
        var targets = stripSilenceCandidates()
        // From a clip's menu: that clip, with the rest of the selection when it is part of it.
        if let regionID, let trackID, !targets.contains(where: { $0.regionID == regionID }) {
            targets = project.track(trackID)?.region(regionID)?.kind == .audio ? [(trackID: trackID, regionID: regionID)] : []
        }
        let looped = targets.filter { project.track($0.trackID)?.region($0.regionID)?.looped == true }.count
        targets.removeAll { project.track($0.trackID)?.region($0.regionID)?.looped == true }
        guard !targets.isEmpty else {
            flash(looped > 0 ? "STRIP SILENCE: TURN LOOP OFF ON THE CLIP FIRST" : "SELECT AUDIO CLIPS FOR STRIP SILENCE (CTRL-X)")
            return
        }
        popUpsHidden = false
        stripSilenceTargets = targets
        stripSilenceOpen = true
        raiseFloatingWindow(.stripSilence)
        refreshStripSilencePreview()
        let n = targets.count
        flash("STRIP SILENCE ON \(n) CLIP\(n == 1 ? "" : "S")\(looped > 0 ? " (\(looped) LOOPED SKIPPED)" : "") · CTRL-X KEEPS · ⌘W CLOSES")
    }

    /// A control moved: the settings are kept for next time and the dimmed parts follow.
    func setStripSilence(_ settings: StripSilenceSettings) {
        let s = settings.clamped
        guard s != stripSilenceSettings else { return }
        stripSilenceSettings = s
        if let d = try? JSONEncoder().encode(s) { UserDefaults.standard.set(d, forKey: Self.stripSilenceSettingsKey) }
        refreshStripSilencePreview()
    }

    /// The parts each clip keeps (beats from the clip's start), for the drawing over the clips.
    func refreshStripSilencePreview() {
        var preview: [UUID: [ClosedRange<Double>]] = [:]
        let spb = 60 / max(project.tempo, 1)
        for t in stripSilenceTargets {
            guard let r = project.track(t.trackID)?.region(t.regionID), let parts = stripSilenceParts(r) else { continue }
            preview[r.id] = parts.map { ($0.start / spb)...($0.end / spb) }
        }
        stripSilencePreview = preview
    }

    /// What a summary line says: parts kept and seconds cut, over every clip.
    var stripSilenceSummary: (parts: Int, removedSeconds: Double, clips: Int) {
        let spb = 60 / max(project.tempo, 1)
        var parts = 0, removed = 0.0
        for t in stripSilenceTargets {
            guard let r = project.track(t.trackID)?.region(t.regionID), let kept = stripSilencePreview[r.id] else { continue }
            parts += kept.count
            removed += max(0, r.lengthBeats - kept.reduce(0) { $0 + ($1.upperBound - $1.lowerBound) }) * spb
        }
        return (parts, removed, stripSilenceTargets.count)
    }

    /// Accept: every clip becomes its kept parts, one undo step. The parts end up selected.
    func acceptStripSilence() {
        let spb = 60 / max(project.tempo, 1)
        let fade = stripSilenceSettings.fadeMs
        var plan: [(trackID: UUID, regionID: UUID, pieces: [Region])] = []
        for t in stripSilenceTargets {
            guard let r = project.track(t.trackID)?.region(t.regionID), !r.looped, let parts = stripSilenceParts(r) else { continue }
            let pieces = StripSilence.pieces(of: r, parts: parts, secondsPerBeat: spb, fadeMs: fade)
            if pieces != [r] { plan.append((t.trackID, r.id, pieces)) }
        }
        closeStripSilence()
        guard !plan.isEmpty else { flash("STRIP SILENCE: NOTHING UNDER THE THRESHOLD TO CUT"); return }
        edit("Strip Silence") { p in
            for step in plan {
                p.update(step.trackID) { tt in
                    tt.regions.removeAll { $0.id == step.regionID }
                    tt.regions.append(contentsOf: step.pieces)
                }
            }
        }
        let kept = plan.flatMap { $0.pieces.map(\.id) }
        selectedRegionIDs = Set(kept)
        selectedRegionID = kept.first
        tracksMarquee = nil
        let n = kept.count
        flash("STRIP SILENCE: \(plan.count) CLIP\(plan.count == 1 ? "" : "S") → \(n) PART\(n == 1 ? "" : "S")")
    }

    /// ✕ / ⌘W: closes, the clips stay as they were.
    func cancelStripSilence() { closeStripSilence() }

    private func closeStripSilence() {
        stripSilenceOpen = false
        stripSilenceTargets = []
        stripSilencePreview = [:]
    }

    /// A clip's kept parts at the current settings (seconds from its start); nil = its audio isn't
    /// loaded (offline) or it loops.
    private func stripSilenceParts(_ r: Region) -> [SilenceSpan]? {
        guard r.kind == .audio, !r.looped, let levels = stripSilenceLevels(r) else { return nil }
        return StripSilence.keep(levels, stripSilenceSettings)
    }

    /// The clip as it plays (its stretch, its gain), block by block, from the waveform overview
    /// every clip already has (no file read, no decode).
    private func stripSilenceLevels(_ r: Region) -> StripSilence.Levels? {
        guard let buffer = engine.playBuffer(for: r), !buffer.peaks.isEmpty else { return nil }
        let rate = engine.sampleRate
        let fpb = rate * 60 / max(project.tempo, 1)
        let block = Double(ClipBuffer.peakBlock)
        let f0 = r.offsetBeats * fpb, f1 = f0 + r.lengthBeats * fpb
        let i0 = max(0, Int((f0 / block).rounded(.down)))
        let i1 = min(buffer.peaks.count, Int((f1 / block).rounded(.up)))
        let gain = Float(pow(10, r.gainDecibels / 20))
        let peaks = i1 > i0 ? buffer.peaks[i0..<i1].map { $0 * gain } : []
        return StripSilence.Levels(peaks: peaks, blockSeconds: block / rate,
                                   origin: (Double(i0) * block - f0) / rate, total: r.lengthBeats * 60 / max(project.tempo, 1))
    }
}
