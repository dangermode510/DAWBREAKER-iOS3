// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Session: a MIDI region's Quantize and playback rows (Model/RegionQuantize.swift)
//
// Region menu › Quantize / Q-Swing / Q-Strength / Q-Algorithm / Transpose / Velocity / Dynamics /
// Gate Time / Delay, and the Inspector's Region page. A change acts on every selected MIDI region
// when the region is one of several picked, else on that region. Each change is one undo step; a
// drag on an Inspector value is one step (live while the finger moves, kept on release).

extension Session {
    /// The MIDI regions a region command acts on: every selected MIDI region when `regionID` is
    /// one of several picked, else just it. (track, region) pairs.
    func regionParamTargets(_ regionID: UUID, trackID: UUID) -> [(track: UUID, region: UUID)] {
        if selectedRegionIDs.count > 1, selectedRegionIDs.contains(regionID) {
            var out: [(track: UUID, region: UUID)] = []
            for t in project.tracks {
                for r in t.regions where r.kind == .midi && selectedRegionIDs.contains(r.id) { out.append((track: t.id, region: r.id)) }
            }
            return out
        }
        guard project.track(trackID)?.region(regionID)?.kind == .midi else { return [] }
        return [(track: trackID, region: regionID)]
    }

    /// Changes the region parameters of `regionID` (and the other selected MIDI regions with it).
    /// `live`: a drag step (screen only, no undo step); the drag's last step comes with `live: false`.
    func setRegionParams(_ regionID: UUID, trackID: UUID, _ label: String, live: Bool = false,
                         _ change: @escaping (inout RegionParameters) -> Void) {
        let targets = regionParamTargets(regionID, trackID: trackID)
        guard !targets.isEmpty else { return }
        let apply: (inout Project) -> Void = { p in
            for x in targets { p.update(x.track) { $0.update(region: x.region) { change(&$0.params) } } }
        }
        if live { liveEdit(apply) } else { edit(label, apply) }
    }

    /// Region menu › Quantize › a grid (Off included).
    func setRegionQuantize(_ regionID: UUID, trackID: UUID, _ grid: QuantizeGrid) {
        setRegionParams(regionID, trackID: trackID, "Quantize") { $0.quantize = grid }
        flash(grid == .off ? "QUANTIZE OFF" : "QUANTIZE \(grid.label.uppercased())")
    }

    /// Apply Quantize to Notes: the notes take the timing (and Q-Velocity / Q-Length) they play
    /// with, and Quantize goes back to Off, in one undo step. The playback rows stay as they are.
    func applyRegionQuantize(_ regionID: UUID, trackID: UUID) {
        let targets = regionParamTargets(regionID, trackID: trackID).filter { x in
            project.track(x.track)?.region(x.region)?.params.quantizes == true
        }
        guard !targets.isEmpty else { flash("PICK A QUANTIZE VALUE FIRST"); return }
        edit("Apply Quantize") { p in
            for x in targets {
                p.update(x.track) { $0.update(region: x.region) { r in
                    var q = r.params
                    q.transpose = 0; q.velocity = 0; q.dynamics = 100; q.gateTime = 100; q.delayTicks = 0
                    r.notes = RegionQuantize.apply(r.notes, base: r.startBeats - r.offsetBeats, q)
                    r.params.quantize = .off
                } }
            }
        }
        flash("QUANTIZE WRITTEN INTO THE NOTES")
    }

    /// Apply Region Parameters to Notes: Quantize, Transpose, Velocity, Dynamics and Gate Time
    /// are written into the notes and set back to neutral; Delay stays a parameter (it moves the
    /// whole region). Notes Transpose would push out of 0 … 127 are dropped, as they play.
    func applyRegionParams(_ regionID: UUID, trackID: UUID) {
        let targets = regionParamTargets(regionID, trackID: trackID).filter { x in
            guard let r = project.track(x.track)?.region(x.region) else { return false }
            return r.params.quantizes || r.params.shapesNotes
        }
        guard !targets.isEmpty else { flash("NOTHING TO WRITE: THE NOTES ALREADY PLAY AS SHOWN"); return }
        edit("Apply Region Parameters") { p in
            for x in targets {
                p.update(x.track) { $0.update(region: x.region) { r in
                    var q = r.params
                    q.delayTicks = 0
                    r.notes = RegionQuantize.apply(r.notes, base: r.startBeats - r.offsetBeats, q)
                    let delay = r.params.delayTicks
                    r.params = RegionParameters()
                    r.params.delayTicks = delay
                } }
            }
        }
        flash("REGION PARAMETERS WRITTEN INTO THE NOTES")
    }

    /// Reset Region Parameters: every row back to where it does nothing (the notes play as stored).
    func resetRegionParams(_ regionID: UUID, trackID: UUID) {
        setRegionParams(regionID, trackID: trackID, "Reset Region Parameters") { $0 = RegionParameters() }
        flash("REGION PARAMETERS RESET")
    }

    /// Region menu › Loop / Loop Off and the Inspector's Loop row. On: the content repeats to the
    /// region's end (one repeat = the content's length before looping). Off: it plays once.
    func setRegionLooped(_ id: UUID, trackID: UUID, _ on: Bool) {
        edit(on ? "Loop region" : "Loop off") { $0.update(trackID) { $0.update(region: id) { r in
            if on {
                if !r.looped { r.loopLengthBeats = r.lengthBeats }
                r.looped = true
            } else {
                r.looped = false
            }
        } } }
    }

    /// The Inspector on the Region page (region menu › Quantize Details…).
    func showRegionInspector() {
        inspectorPage = .region
        inspectorOpen = true
    }

    /// The region the Inspector's Region page edits: the picked region (MIDI or audio) and its track.
    var inspectedRegion: (track: Track, region: Region)? {
        guard let id = selectedRegionID else { return nil }
        for t in project.tracks { if let r = t.region(id) { return (t, r) } }
        return nil
    }
}

/// The Inspector's two pages (its title's menu): the focused track, or the picked region.
enum InspectorPage: String, CaseIterable { case track = "Track", region = "Region" }
