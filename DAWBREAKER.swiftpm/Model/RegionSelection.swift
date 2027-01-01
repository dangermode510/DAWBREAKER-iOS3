// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import CoreGraphics

// MARK: - Drag-select and multi-region edits in the Tracks area
//
//   Drag-select   with the Pointer, click-drag (mouse, trackpad) or one-finger drag (touch) on
//                 empty lane space draws a box; every region it touches is selected, live, as
//                 the box grows. Shift-drag adds to the regions already selected. Past an edge
//                 of the lanes they scroll that way and the box keeps growing (Model/EdgeScroll.swift).
//   Group edits   drag one region of the selection and they all move together (across tracks
//                 too, when every one lands on a track of its kind); Shift-drag copies them all;
//                 trim a MIDI edge and every selected MIDI region's same edge moves by as much.
//                 Cut / Copy / Paste / Delete from the region menu (and the Delete key) act on
//                 the whole selection. Each of these is one undo step.

/// The drag-select box, in the lanes' content space: x in song beats, y in points from the top
/// of the first lane (scrolling does not move it).
struct RubberBand: Equatable {
    var startBeat: Double
    var endBeat: Double
    var startY: Double
    var endY: Double
    var lowBeat: Double { min(startBeat, endBeat) }
    var highBeat: Double { max(startBeat, endBeat) }
    var top: Double { min(startY, endY) }
    var bottom: Double { max(startY, endY) }
}

/// A multi-region drag in progress: the regions that follow the one under the finger, and how
/// far (points) they are drawn from where they sit. Moves change `x` through the project
/// itself, so `dx` is only used by a copy, which leaves the originals in place.
struct RegionGroupDrag: Equatable {
    var ids: Set<UUID>
    var dx: CGFloat
    var dy: CGFloat
    /// Shift-drag (or ⌥-drag): the originals stay put and a copy of each is drawn at the offset.
    var copy: Bool = false
}

extension Session {

    // MARK: Drag-select

    /// Each track's lane top and height in the lanes' content space, in the order they are drawn
    /// (2 pt between lanes, an automation lane under each track when that view is on).
    func laneLayout() -> [(track: Track, top: Double, height: Double)] {
        Session.laneLayout(tracks: drawnArrangeTracks(), automation: automationView ? automationLaneHeight : nil)
    }

    static func laneLayout(tracks: [Track], automation: Double?) -> [(track: Track, top: Double, height: Double)] {
        var y = 0.0
        var out: [(track: Track, top: Double, height: Double)] = []
        for t in tracks {
            out.append((t, y, t.laneHeight))
            y += t.laneHeight + 2
            if let a = automation { y += a + 2 }
        }
        return out
    }

    /// How many lanes away from `trackID`'s lane the point `y` is (points from the top of that
    /// lane, negative above it), counted with each lane's own height and the automation lanes
    /// between them: where a clip dragged by the finger lands (Model/ClipPaste.swift).
    func laneRows(from trackID: UUID, y: Double) -> Int {
        let lanes = laneLayout()
        guard let i = lanes.firstIndex(where: { $0.track.id == trackID }) else { return 0 }
        let extra: Double = automationView ? automationLaneHeight + 2 : 0
        let pitches: [Double] = lanes.map { $0.height + 2 + extra }
        return ClipPaste.rowOffset(from: i, y: y, pitches: pitches)
    }

    /// How far (points) a clip dragged from `trackID`'s lane is drawn up or down while the finger
    /// is at `y`: snapped to the top of the lane it would land on, so the copy is seen sitting
    /// in that lane; nil past the last lane or above the first (it then follows the finger).
    func laneShift(from trackID: UUID, y: Double) -> Double? {
        let lanes = laneLayout()
        guard let i = lanes.firstIndex(where: { $0.track.id == trackID }) else { return nil }
        let j = i + laneRows(from: trackID, y: y)
        guard lanes.indices.contains(j) else { return nil }
        return lanes[j].top - lanes[i].top
    }

    /// A Marquee range from beat `a` to `b`, on the track the drag began on and every track the
    /// finger has passed (rows by the lane height).
    /// `y`: the finger, in points from the top of `trackID`'s lane (negative above it).
    func marqueeRange(from trackID: UUID, y: Double, a: Double, b: Double) -> MarqueeRange {
        let lanes = laneLayout()
        guard let i = lanes.firstIndex(where: { $0.track.id == trackID }) else {
            return MarqueeRange(tracks: [], start: 0, end: 0)
        }
        let point = lanes[i].top + y
        let j = lanes.lastIndex(where: { $0.top <= point }) ?? 0
        let ids = lanes[min(i, j)...max(i, j)].map { $0.track.id }
        return MarqueeRange(tracks: ids, start: max(0, snapBeat(min(a, b))), end: snapBeat(max(a, b)))
    }

    /// The regions a box touches: on a lane the box overlaps, and overlapping its time span.
    static func regionsTouched(by band: RubberBand, lanes: [(track: Track, top: Double, height: Double)]) -> [UUID] {
        guard band.highBeat > band.lowBeat || band.bottom > band.top else { return [] }
        var hits: [UUID] = []
        for lane in lanes where lane.top < band.bottom && lane.top + lane.height > band.top {
            for r in lane.track.regions.sorted(by: { $0.startBeats < $1.startBeats })
            where r.endBeats > band.lowBeat && r.startBeats < band.highBeat {
                hits.append(r.id)
            }
        }
        return hits
    }

    /// The box moved: draw it and select what it touches (plus `keeping`, for Shift-drag).
    func updateRubberBand(_ band: RubberBand, keeping base: Set<UUID>) {
        arrangeScroll.preservesSelectionViewport = true
        arrangeFollowPause.scrolled()
        rubberBand = band
        tracksMarquee = nil
        let hits = Session.regionsTouched(by: band, lanes: laneLayout())
        let all = base.union(hits)
        // Called on every step of the drag: the session publishes (and the whole app redraws)
        // only when the selection really changes, not on each step.
        // The single selection must be one of the set, or setting it would clear the set.
        let single = hits.first ?? base.first
        guard all != selectedRegionIDs || single != selectedRegionID else { return }
        setKeyFocus(.tracks)
        selectedRegionIDs = all
        selectedRegionID = single
        // The focused track and its windows wait for the lift (`endRubberBand`): moving the focus
        // here scrolled the rows to it and opened windows that shrank the Tracks area, so the box
        // (held in song terms) grew, touched more, moved the focus again and ran off on its own.
        // While the box is out, only a finger past an edge scrolls (Model/EdgeScroll.swift).
        rubberBandLead = hits.first
    }

    /// The finger lifted: the box goes, the selection stays, and the track of the top-left clip it
    /// touched becomes the focus (Settings › App › General › Select Track on Region Selection; a
    /// box across tracks pops up no windows, Model/TrackWindows.swift).
    func endRubberBand() {
        if rubberBand != nil {
            arrangeFollowPause.scrolled()
            if selectedRegionIDs.count > 1 { flash("\(selectedRegionIDs.count) REGIONS SELECTED") }
        }
        rubberBand = nil
        guard let lead = rubberBandLead else { return }
        rubberBandLead = nil
        guard selectedRegionIDs.contains(lead), let t = project.tracks.first(where: { $0.region(lead) != nil }) else { return }
        selectTrackForRegion(t.id, bringWindows: regionPickShowsWindows(selectedRegionIDs), preserveArrangeViewport: true)
    }

    /// Two fingers took over (a scroll): no box, and the selection goes back to what it was.
    func cancelRubberBand(restoring ids: Set<UUID>, primary: UUID?) {
        rubberBand = nil
        rubberBandLead = nil
        selectedRegionIDs = ids
        selectedRegionID = primary
    }

    /// Clips stacked on each other on one track (two Flashback captures over the same bars):
    /// `id` and every region overlapping it in time, and the ones overlapping those, and so on.
    static func overlapStack(_ id: UUID, in regions: [Region]) -> Set<UUID> {
        guard regions.contains(where: { $0.id == id }) else { return [] }
        var stack: Set<UUID> = [id]
        var grew = true
        while grew {
            grew = false
            let members = regions.filter { stack.contains($0.id) }
            for r in regions where !stack.contains(r.id) {
                if members.contains(where: { r.startBeats < $0.endBeats && r.endBeats > $0.startBeats }) { stack.insert(r.id); grew = true }
            }
        }
        return stack
    }

    /// A press that starts a drag acts on ONE clip, even when two recorded takes overlap.
    /// An explicit multi-selection (marquee, Shift-click or Select All) stays intact
    /// only when the grabbed clip is already part of it, so that dragging it moves
    /// every deliberately selected clip. Overlap in time is NEVER implicit grouping.
    func selectRegionForDirectHit(_ id: UUID) {
        if selectedRegionIDs.count > 1 && selectedRegionIDs.contains(id) {
            arrangeScroll.preservesSelectionViewport = true
            arrangeFollowPause.scrolled()
            retireRollFocus()
            setKeyFocus(.tracks)
            selectedRegionID = id
            return
        }
        selectRegionForTap(id)
    }

    /// A plain tap or click (released without a drag): just that clip, even when it was one of
    /// several picked. The group only holds while it is being dragged.
    func selectRegionForTap(_ id: UUID) {
        arrangeScroll.preservesSelectionViewport = false
        retireRollFocus()
        setKeyFocus(.tracks)
        selectedRegionIDs = []
        selectedRegionID = id
    }

    /// Shift-click on a region: add it to the selection, or take it out.
    func toggleRegionInSelection(_ id: UUID) {
        arrangeScroll.preservesSelectionViewport = true
        arrangeFollowPause.scrolled()
        retireRollFocus()
        setKeyFocus(.tracks)
        var set = selectedRegionIDs
        if set.isEmpty, let one = selectedRegionID { set = [one] }
        if set.contains(id) { set.remove(id) } else { set.insert(id) }
        selectedRegionIDs = set
        selectedRegionID = set.contains(id) ? id : set.first
    }

    /// The selected regions when more than one is picked, else nil (single-region behaviour).
    func groupSelection(containing id: UUID) -> Set<UUID>? {
        selectedRegionIDs.count > 1 && selectedRegionIDs.contains(id) ? selectedRegionIDs : nil
    }

    // MARK: Group move / copy / trim

    /// Where each region of `ids` sits now: its track and the region itself.
    func regionOrigins(_ ids: Set<UUID>) -> [UUID: (track: UUID, region: Region)] {
        var out: [UUID: (track: UUID, region: Region)] = [:]
        for t in project.tracks { for r in t.regions where ids.contains(r.id) { out[r.id] = (t.id, r) } }
        return out
    }

    /// The beat shift that puts `anchor` at `toBeat` (snapped), held back so no region crosses
    /// bar 1.
    private func groupDelta(_ origins: [UUID: (track: UUID, region: Region)], anchor: UUID, toBeat: Double) -> Double {
        guard let a = origins[anchor] else { return 0 }
        let earliest = origins.values.map { $0.region.startBeats }.min() ?? 0
        return max(dragBeat(toBeat) - a.region.startBeats, -earliest)
    }

    /// `rows` tracks up / down for every region, or nil when any would land off the list or on
    /// a track of the other kind (then the group only moves in time).
    private func groupTargets(_ origins: [UUID: (track: UUID, region: Region)], rows: Int) -> [UUID: UUID]? {
        guard rows != 0 else { return nil }
        var out: [UUID: UUID] = [:]
        let shown = project.arrangeTracks     // rows count the tracks on screen (a collapsed stack hides some)
        for (id, o) in origins {
            guard let i = shown.firstIndex(where: { $0.id == o.track }) else { return nil }
            let j = i + rows
            guard shown.indices.contains(j), shown[j].kind == shown[i].kind else { return nil }
            out[id] = shown[j].id
        }
        return out
    }

    /// Move every region of the selection by the same amount as the one under the finger.
    func moveRegionGroup(_ origins: [UUID: (track: UUID, region: Region)], anchor: UUID, toBeat: Double, rows: Int, commit: Bool) {
        let delta = groupDelta(origins, anchor: anchor, toBeat: toBeat)
        let shift: (inout Project) -> Void = { p in
            for (id, o) in origins { p.update(o.track) { $0.update(region: id) { $0.startBeats = o.region.startBeats + delta } } }
        }
        guard commit else { liveEdit(shift); return }
        if let targets = groupTargets(origins, rows: rows) {
            edit("Move \(origins.count) regions") { p in
                for (id, o) in origins {
                    var moved = o.region
                    moved.startBeats = o.region.startBeats + delta
                    p.update(o.track) { $0.regions.removeAll { $0.id == id } }
                    if let to = targets[id] { p.update(to) { $0.regions.append(moved) } }
                }
            }
        } else {
            if rows != 0 { flash("THE REGIONS CAN'T ALL MOVE THERE: MOVED IN TIME ONLY") }
            edit("Move \(origins.count) regions", shift)
        }
        selectedRegionIDs = Set(origins.keys)
        selectedRegionID = anchor
        growSong(to: origins.values.map { $0.region.endBeats + delta }.max() ?? 0)
    }

    /// Shift-drag of a selected region: a copy of every selected region, the same distance away.
    func copyRegionGroup(_ origins: [UUID: (track: UUID, region: Region)], anchor: UUID, toBeat: Double, rows: Int) {
        let delta = groupDelta(origins, anchor: anchor, toBeat: toBeat)
        let targets = rows == 0 ? nil : groupTargets(origins, rows: rows)
        if rows != 0, targets == nil { flash("THE REGIONS CAN'T ALL BE COPIED THERE"); return }
        var copies: [(UUID, Region)] = []
        var anchorCopy: UUID? = nil
        for (id, o) in origins {
            var c = o.region
            c.id = UUID()
            c.startBeats = o.region.startBeats + delta
            for i in c.notes.indices { c.notes[i].id = UUID() }; c.renewMIDITakeNoteIDs()
            copies.append((targets?[id] ?? o.track, c))
            if id == anchor { anchorCopy = c.id }
        }
        guard delta != 0 || rows != 0 else { return }   // dropped where it started: nothing to copy
        edit("Copy \(copies.count) regions") { p in for (tid, c) in copies { p.update(tid) { $0.regions.append(c) } } }
        selectedRegionIDs = Set(copies.map { $0.1.id })
        selectedRegionID = anchorCopy ?? copies.first?.1.id
        growSong(to: copies.map { $0.1.endBeats }.max() ?? 0)
    }

    /// Snapshot only deliberately selected MIDI clips, even across different tracks. A
    /// selected audio clip is not dragged along with a MIDI trim (and an audio grab stays
    /// single-clip); overlap or adjacency alone never creates a group.
    func midiTrimOrigins(containing anchor: UUID) -> [UUID: (track: UUID, region: Region)]? {
        guard let ids = groupSelection(containing: anchor) else { return nil }
        let origins = regionOrigins(ids).filter { $0.value.region.kind == .midi }
        guard origins.count > 1, origins[anchor] != nil else { return nil }
        return origins
    }

    /// Trim the same edge of the selected MIDI clips by one common delta, from their
    /// original snapshots on every move. Preview freely like a single clip; on release
    /// apply the drag mode's grid to the grabbed edge only, and keep the others relative.
    func trimRegionGroup(_ origins: [UUID: (track: UUID, region: Region)], anchor: UUID,
                         leftEdgeTo: Double? = nil, rightEdgeTo: Double? = nil, commit: Bool) {
        let midi = origins.filter { $0.value.region.kind == .midi }
        guard midi.count > 1, let a = midi[anchor]?.region,
              (leftEdgeTo != nil) != (rightEdgeTo != nil),
              let edge = leftEdgeTo ?? rightEdgeTo else { return }
        let atStart = leftEdgeTo != nil
        let requested = (commit ? dragBeat(edge) : edge) - (atStart ? a.startBeats : a.endBeats)
        let d = Region.midiGroupTrimDelta(requested, originals: midi.values.map(\.region), atStart: atStart)
        let resized = midi.mapValues {
            Session.trimmed($0.region, leftDelta: atStart ? d : nil, rightDelta: atStart ? nil : d)
        }
        let apply: (inout Project) -> Void = { p in
            for (id, o) in midi {
                guard let replacement = resized[id] else { continue }
                p.update(o.track) { $0.update(region: id) { $0 = replacement } }
            }
            // Extending a clip beyond Song End is part of the same undo transaction.
            // Never grow the live project/viewport while the finger is dragging, or when
            // the group came back to its original position.
            if commit, d != 0, let end = resized.values.map(\.endBeats).max() {
                p.lengthBars = SongEnd.grown(bars: p.lengthBars, toCover: end, beatsPerBar: p.timeSignature.beatsPerBar)
            }
        }
        if commit { edit("Trim \(midi.count) regions", apply) } else { liveEdit(apply) }
    }

    /// A region with its start and / or end moved by a number of beats, as Trim does it: the
    /// content stays put. A zero delta is the exact original (including loop anchors and takes).
    static func trimmed(_ o: Region, leftDelta: Double?, rightDelta: Double?) -> Region {
        var r = o
        if let d = leftDelta, d != 0 { r = r.trimmingStart(to: o.startBeats + d) }
        if let d = rightDelta, d != 0 { r = r.trimmingEnd(to: o.endBeats + d) }
        return r
    }

    // MARK: Group clipboard / delete

    /// Copy every selected region; Paste puts them back with the same spacing in time and across
    /// tracks, starting where the earliest one goes.
    func copySelectedRegions() {
        let origins = regionOrigins(selectedRegionIDs)
        // Rows count the tracks on screen, the same rows a paste counts.
        let shown = project.arrangeTracks
        let rowOf: (UUID) -> Int = { tid in shown.firstIndex { $0.id == tid } ?? 0 }
        let sorted = origins.values.sorted {
            $0.region.startBeats != $1.region.startBeats ? $0.region.startBeats < $1.region.startBeats : rowOf($0.track) < rowOf($1.track)
        }
        guard let first = sorted.first, let firstKind = project.track(first.track)?.kind else { return }
        let row0 = rowOf(first.track)
        let others = sorted.dropFirst().compactMap { o -> (region: Region, kind: TrackKind, rows: Int)? in
            guard let k = project.track(o.track)?.kind else { return nil }
            return (o.region, k, rowOf(o.track) - row0)
        }
        regionClipboard = ClipboardRegion(region: first.region, kind: firstKind, others: others)
        lastCopySource = .regions
        flash("COPIED \(sorted.count) REGIONS")
    }

    /// Delete every selected region (one undo step).
    func deleteSelectedRegions() {
        let ids = selectedRegionIDs
        guard !ids.isEmpty else { return }
        edit("Delete regions") { p in for i in p.tracks.indices { p.tracks[i].regions.removeAll { ids.contains($0.id) } } }
        selectedRegionIDs = []
        selectedRegionID = nil
        flash("\(ids.count) REGION\(ids.count == 1 ? "" : "S") DELETED")
    }
}
