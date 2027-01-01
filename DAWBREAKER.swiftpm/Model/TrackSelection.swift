// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Several tracks at once (2026-11-04)
//
//   Tap a header            selects that track only (and starts a Shift range there).
//   Shift-tap a header      selects every track from the last tapped one to this one
//                           (Track 1, then Shift-tap Track 5: tracks 1 to 5); the track the
//                           range started from stays focused (Model/TrackFocus.swift).
//   Select mode tap         adds or takes out one track (the Select key, Model/TrackFocus.swift).
//   Shift-tap a selected    takes just that track out of the selection.
//   Right-click / hold      the track menu acts on every selected track: Name, Color, and
//                           Icon › · Duplicate · Duplicate with Content · Create Summing Stack ·
//                           Create Folder Stack · Show Patches · Save Patch · Delete · Delete
//                           Unused Tracks. Each is one undo step.
//   With Settings › General › Select Regions on Track Selection on, the regions of every
//   selected track are selected too.

extension Session {

    /// The selected tracks in track order: the multi-selection, else the one selected track.
    var selectedTrackList: [UUID] {
        if selectedTrackIDs.count > 1 { return project.tracks.filter { selectedTrackIDs.contains($0.id) }.map(\.id) }
        if let id = selectedChannelID, project.tracks.contains(where: { $0.id == id }) { return [id] }
        return []
    }

    func isTrackSelected(_ id: UUID) -> Bool { selectedChannelID == id || selectedTrackIDs.contains(id) }

    /// The tracks a header's menu works on: every selected track when this one is part of a
    /// multi-selection, else just this one.
    func menuTracks(for id: UUID) -> [UUID] {
        selectedTrackIDs.count > 1 && selectedTrackIDs.contains(id) ? selectedTrackList : [id]
    }

    // MARK: Header taps

    /// A click on a mixer strip: like a track header (Shift-click adds a range or takes a selected
    /// track out, a plain click selects that track alone); buses and the master select alone.
    func clickStrip(_ id: UUID) {
        if project.tracks.contains(where: { $0.id == id }) { tapTrackHeader(id); return }
        selectedTrackIDs = []
        select(id)
    }

    /// A tap on a track header: Shift adds a range or takes a selected track out; in Select mode
    /// a tap adds or takes out that one track (Model/TrackFocus.swift); a plain tap selects that
    /// track alone.
    func tapTrackHeader(_ id: UUID) {
        // Picking tracks ends an automation point selection (Delete then acts on the track).
        if !selectedAutomationPoints.isEmpty { selectedAutomationPoints = [] }
        if shiftHeld { shiftTapTrackHeader(id); return }
        if trackSelectMode { toggleTrackInSelection(id); return }
        // A step sequencer's stack header: the stack is what Delete takes, not a clip picked before.
        if project.sequencerMainID(for: id) == id, selectedRegionID != nil || !selectedRegionIDs.isEmpty { selectedRegionID = nil }
        focusTrack(id, reveal: false)
    }

    func shiftTapTrackHeader(_ id: UUID) {
        let current: Set<UUID> = selectedTrackIDs.isEmpty ? Set(selectedChannelID.map { [$0] } ?? []) : selectedTrackIDs
        if current.count > 1, current.contains(id) {
            // Shift-tap on a selected track: just that one leaves the selection.
            let rest = current.subtracting([id])
            let order = project.tracks.filter { rest.contains($0.id) }.map(\.id)
            selectedTrackIDs = rest.count > 1 ? rest : []
            if let focus = (selectedChannelID.flatMap { rest.contains($0) ? $0 : nil }) ?? order.first { select(focus) }
            if trackSelectionAnchor == id { trackSelectionAnchor = order.first }
        } else {
            // A range from the anchor (the last plainly tapped track) to this one, as shown.
            let shown = project.arrangeTracks.map(\.id)
            let anchor = trackSelectionAnchor.flatMap { a in shown.contains(a) ? a : nil }
                ?? selectedChannelID.flatMap { s in shown.contains(s) ? s : nil } ?? id
            guard let a = shown.firstIndex(of: anchor), let b = shown.firstIndex(of: id) else { return }
            let range = Array(shown[min(a, b)...max(a, b)])
            trackSelectionAnchor = anchor
            selectedTrackIDs = range.count > 1 ? Set(range) : []
            // The first track picked (where the range started) keeps the focus.
            select(anchor)
        }
        selectRegionsOfSelectedTracks()
        if selectedTrackIDs.count > 1 { flash("\(selectedTrackIDs.count) TRACKS SELECTED") }
    }

    /// Select Regions on Track Selection: the regions on every selected track.
    func selectRegionsOfSelectedTracks() {
        guard AppSettings.shared.selectRegionsOnTrackSelection else { return }
        let ids = project.tracks.filter { isTrackSelected($0.id) }.flatMap { $0.sortedRegions.map(\.id) }
        guard let first = ids.first else { selectedRegionIDs = []; selectedRegionID = nil; return }
        selectedRegionIDs = ids.count > 1 ? Set(ids) : []
        selectedRegionID = first
    }

    // MARK: The track menu, on every selected track

    /// Track menu › Rename…: one track takes the name; several take it numbered
    /// (NAME 1, NAME 2 …).
    func renameTracks(_ ids: [UUID], _ name: String) {
        let n = NameText.oneLine(name).uppercased()
        guard !n.isEmpty, !ids.isEmpty else { return }
        if ids.count == 1 { rename(ids[0], n); return }
        edit("Rename \(ids.count) tracks") { p in
            for (k, id) in ids.enumerated() { p.update(id) { $0.name = "\(n) \(k + 1)" } }
        }
    }

    func setTracksColor(_ ids: [UUID], _ color: TrackColor) {
        edit(ids.count == 1 ? "Track colour" : "Colour \(ids.count) tracks") { p in for id in ids { p.update(id) { $0.color = color } } }
    }

    func setTracksIcon(_ ids: [UUID], _ icon: String?) {
        edit(ids.count == 1 ? "Track icon" : "Icon \(ids.count) tracks") { p in for id in ids { p.update(id) { $0.icon = icon } } }
    }

    /// A copy of a track for Duplicate: a new ID, fresh plug-in instances (automation follows
    /// them), not soloed, armed or frozen (the copy plays live); its regions (with new IDs)
    /// only with content.
    static func duplicated(_ source: Track, withContent: Bool) -> Track {
        var t = source
        var remap: [UUID: UUID] = [:]
        t.id = UUID()
        t.name = t.name + " COPY"
        t.solo = false; t.recordArmed = false
        t.frozenClipID = nil
        if t.instrument != nil { let n = UUID(); remap[t.instrument!.instanceID] = n; t.instrument!.instanceID = n }
        for k in t.rack.slots.indices where t.rack.slots[k] != nil { let n = UUID(); remap[t.rack.slots[k]!.instanceID] = n; t.rack.slots[k]!.instanceID = n }
        for k in t.midiRack.slots.indices where t.midiRack.slots[k] != nil { let n = UUID(); remap[t.midiRack.slots[k]!.instanceID] = n; t.midiRack.slots[k]!.instanceID = n }
        t.midiRack.recordAfter = t.midiRack.recordAfter.flatMap { remap[$0] }      // the record point follows its plug-in
        for k in t.automation.indices {
            switch t.automation[k].target {
            case .parameter(let inst, let pid): if let n = remap[inst] { t.automation[k].target = .parameter(instance: n, id: pid) }
            case .dryWet(let inst): if let n = remap[inst] { t.automation[k].target = .dryWet(instance: n) }
            default: break
            }
        }
        t.automation.removeAll { $0.target.isVCA }        // a group's VCA lane stays on its first channel
        if withContent {
            for k in t.regions.indices {
                t.regions[k].id = UUID()
                for j in t.regions[k].notes.indices { t.regions[k].notes[j].id = UUID() }; t.regions[k].renewMIDITakeNoteIDs()
            }
        } else {
            t.regions = []
        }
        return t
    }

    /// Duplicate / Duplicate with Content on every selected track (a stack main brings its
    /// subtracks). The copies go below the last of them, in the same order and stacks, and
    /// become the selection. One undo step.
    func duplicateTracks(_ ids: [UUID], withContent: Bool) {
        let all = project.withStackContents(ids)
        guard !all.isEmpty else { return }
        var newID: [UUID: UUID] = [:]
        var copies: [Track] = []
        let live = projectWithLiveStates()      // the copies sound like the originals do now
        for id in all {
            guard let t = live.tracks.first(where: { $0.id == id }) else { continue }
            var c = Session.duplicated(t, withContent: withContent)
            newID[id] = c.id
            if let p = t.stackParentID, let np = newID[p] { c.stackParentID = np }
            copies.append(c)
        }
        let block = copies
        let lastOriginal = all.last
        let what = ParameterDisplay.count(copies.count, "track")
        edit(withContent ? "Duplicate \(what) with content" : "Duplicate \(what)") { p in
            let at = lastOriginal.flatMap { id in p.tracks.firstIndex { $0.id == id } }.map { $0 + 1 } ?? p.tracks.count
            p.tracks.insert(contentsOf: block, at: min(at, p.tracks.count))
            p.normalizeStacks()
        }
        let topCopies = ids.compactMap { newID[$0] }
        selectedTrackIDs = topCopies.count > 1 ? Set(topCopies) : []
        select(topCopies.first)
        trackSelectionAnchor = topCopies.first
    }

    /// Delete on every selected track (a stack main takes its subtracks with it). One undo step.
    func deleteTracks(_ ids: [UUID]) {
        let gone = Set(project.withStackContents(ids))
        guard !gone.isEmpty else { return }
        let previous = project.tracks.map(\.id)
        edit(gone.count == 1 ? "Remove track" : "Delete \(gone.count) tracks") { p in
            p.keepingVCALanes { q in
                q.tracks.removeAll { gone.contains($0.id) }
                q.normalizeStacks()
                q.pruneMixGroups()
            }
        }
        let removed = reconcileDeletedTrackFocus(previous: previous)
        guard !removed.isEmpty else { return }
        forgetRacks(removed)
        if removed.count > 1 { flash("DELETED \(removed.count) TRACKS") }
    }

    /// Shared by track deletion, Delete Unused Tracks and undo/redo. Use actual
    /// removed IDs, not requested IDs: a frozen track can refuse the edit.
    @discardableResult
    func reconcileDeletedTrackFocus(previous: [UUID]) -> Set<UUID> {
        let removed = Set(previous).subtracting(project.tracks.map(\.id))
        guard !removed.isEmpty else { return removed }
        if let focus = selectedChannelID, removed.contains(focus) {
            let replacement = TrackDeletionFocus.resolve(previous: previous, removed: removed,
                                                         visible: Set(project.arrangeTracks.map(\.id)))
            selectedTrackIDs = []
            trackSelectionAnchor = replacement
            select(replacement, preserveArrangeViewport: true)
            if replacement == nil {
                selectedRegionID = nil
                putTrackWindowsAway()
            } else {
                selectRegionsOfSelectedTracks()
            }
        } else {
            // Deleting an unrelated track must not steal focus.
            let remaining = selectedTrackIDs.subtracting(removed)
            let selection = remaining.count > 1 ? remaining : []
            if selectedTrackIDs != selection { selectedTrackIDs = selection }
            if let anchor = trackSelectionAnchor, removed.contains(anchor) {
                trackSelectionAnchor = selectedChannelID
            }
        }
        return removed
    }

    /// Save Patch from the track menu: one track saves its channel strip under the name, a stack
    /// main saves the whole stack as one track stack patch (Model/TrackStackPatches.swift);
    /// several save one patch each, NAME – TRACK (a subtrack inside a picked stack goes with
    /// its stack, not on its own).
    func saveTrackPatches(_ ids: [UUID], name: String) {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, !ids.isEmpty else { return }
        if ids.count == 1 { savePatch(ids[0], name: n); return }
        let picked = Set(ids)
        var saved = 0
        for id in ids {
            guard let t = project.track(id) else { continue }
            if project.stackAncestorIDs(of: id).contains(where: { picked.contains($0) && project.track($0)?.isStackMain == true }) { continue }
            if t.isStackMain { saveStackPatch(id, name: "\(n) – \(t.name)"); saved += 1 }
            else if t.canHostPlugins, saveChannelPatch(id, name: "\(n) – \(t.name)") { saved += 1 }
        }
        if saved > 0 { flash("SAVED \(saved) PATCHES") }
    }

    /// Show Patches: the Library opens on your saved patches for the track's kind (track stack
    /// patches for a stack main, instrument patches for a software instrument track, Audio
    /// Patches (yours, then factory) otherwise); tapping one there loads it onto every selected track (a track stack
    /// patch comes in as a new stack below the selection).
    func showPatches(for id: UUID) {
        let t = project.track(id)
        browserRequestedPage = t?.isStackMain == true ? "Your Track Stack Patches"
            : t?.kind == .midi ? "Your Instrument Patches" : "Audio Patches"
        browserOpen = true
    }

    /// A patch from the Library onto every selected track that can take it. One undo step.
    func loadPatchOntoSelectedTracks(_ patch: ChannelStripSetting) {
        let ids = selectedTrackList.filter { project.track($0)?.canHostPlugins == true }
        guard !ids.isEmpty else { flash("SELECT A TRACK WHICH CAN HOST PLUG-INS"); return }
        edit(ids.count == 1 ? "Load patch \(patch.name)" : "Load patch \(patch.name) on \(ids.count) tracks") { p in
            for id in ids { p.update(id) { patch.apply(to: &$0) } }
        }
        flash(ids.count == 1 ? "LOADED PATCH \(patch.name.uppercased())" : "LOADED PATCH \(patch.name.uppercased()) ON \(ids.count) TRACKS")
    }
}
