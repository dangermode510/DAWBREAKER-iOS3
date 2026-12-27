// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Session: key focus and the arrow keys (Model/KeyFocus.swift)
//
// One window at a time has the key focus (the Tracks area, the Editors pane or the Mixer). The
// arrow keys do that window's job; Tab moves the focus. A touch in a window gives it the focus
// (UI/KeyFocusViews.swift).

enum ArrowKey: Equatable { case up, down, left, right }

extension Session {
    /// The windows that can take the key focus now, top to bottom.
    var keyFocusAreas: [KeyFocusArea] {
        var full: KeyFocusArea?
        switch fullScreenDock {
        case .editor: full = .editor
        case .mixer: full = .mixer
        default: full = nil
        }
        if fullScreenDock == nil, compactDockLayoutActive {
            switch visibleCompactDock {
            case .editor: return [.editor]
            case .mixer: return [.mixer]
            default: return [.tracks]
            }
        }
        return KeyFocusArea.open(editor: editorOpen, mixer: mixerPaneOpen, full: full)
    }

    /// The window that has the key focus (the Tracks area when the picked one is closed).
    var keyFocus: KeyFocusArea { KeyFocusArea.effective(keyFocusPick, open: keyFocusAreas) }

    /// The grey key focus border shows only when there is a choice of window.
    var showsKeyFocusBorder: Bool { keyFocusAreas.count > 1 }

    /// A touch in a window, or the window opening: it takes the key focus.
    func setKeyFocus(_ area: KeyFocusArea) {
        if area != .tracks { marqueeInsertionBeat = nil }
        noteKeys = nil      // a NOTES page keeps the keys only until another window is touched
        if keyFocusPick != area { keyFocusPick = area }
    }

    /// Tab / Shift-Tab: the focus moves to the next (previous) open window.
    func cycleKeyFocus(back: Bool = false) {
        if compactDockLayoutActive, fullScreenDock == nil {
            let tabs: [Dock?] = [nil] + openDocks.map(Optional.some)
            if tabs.count > 1, let i = tabs.firstIndex(of: visibleCompactDock) {
                let next = (i + (back ? tabs.count - 1 : 1)) % tabs.count
                selectCompactDock(tabs[next])
                return
            }
        }
        let open = keyFocusAreas
        guard open.count > 1 else { flash("KEY FOCUS: TRACKS (OPEN THE EDITOR OR MIXER TO TAB TO IT)"); return }
        keyFocusPick = KeyFocusArea.cycled(from: keyFocus, open: open, back: back)
        flash("KEY FOCUS: \(keyFocus.label)")
    }

    // MARK: Select All

    /// Command-A is a one-shot UI selection operation, scoped to the focused window.
    /// No project edits, render work, timers or per-frame scans.
    func selectAllInKeyFocus(atBeat: Double) {
        if noteKeys?.selectAll() == true { return }
        switch keyFocus {
        case .tracks:
            selectAllRegions(insideCycle: false)
        case .editor:
            if let (rid, tid) = rollRegion(atBeat: atBeat) {
                selectAllNotes(regionID: rid, trackID: tid)
            } else if let tid = selectedChannelID, project.track(tid)?.kind == .audio {
                audioSelectAll(tid)
            }
        case .mixer:
            // Never select arrangement clips or piano-roll notes behind the mixer.
            break
        }
    }

    // MARK: The arrow keys

    /// An arrow key (with ⇧ / ⌥) in the window that has the key focus. `atBeat`: the playhead.
    func arrowKey(_ key: ArrowKey, shift: Bool = false, option: Bool = false, atBeat: Double) {
        // A NOTES page touched last (Editors/TuneNoteEditorView.swift) moves and picks its notes.
        if noteKeys?.arrow(key, shift, option) == true { return }
        switch keyFocus {
        case .tracks:
            guard !shift && !option else { return }
            switch key {
            case .up, .down: stepTrack(by: key == .down ? 1 : -1)
            case .left, .right: stepRegion(forward: key == .right, atBeat: atBeat)
            }
        case .editor:
            if let (rid, tid) = rollRegion(atBeat: atBeat) {
                rollArrow(key, shift: shift, option: option, regionID: rid, trackID: tid, atBeat: atBeat)
            } else if !shift && !option && (key == .left || key == .right) {
                // The audio editor: its track's regions, as in the Tracks area.
                stepRegion(forward: key == .right, atBeat: atBeat)
            }
        case .mixer:
            // Up / down never move a fader (no sudden level jumps).
            guard !shift && !option, key == .left || key == .right else { return }
            stepStrip(by: key == .right ? 1 : -1)
        }
    }

    /// The region the piano roll works on when the editor shows a MIDI track (nil otherwise).
    func rollRegion(atBeat: Double) -> (regionID: UUID, trackID: UUID)? {
        guard editorOpen, let id = selectedChannelID, project.track(id)?.kind == .midi,
              let r = editingRegion(for: id, atBeat: atBeat) else { return nil }
        return (r.id, id)
    }

    /// Tracks area ↑ / ↓, and two fingers up / down over the track headers (Model/TrackFocus.swift
    /// › HeaderFocusScroll): the track `steps` below (+) or above (−), as drawn with closed stacks
    /// skipped and stopping at the first and last, is selected alone, focused and brought into
    /// view; its windows come up in place of the last track's (Model/TrackWindows.swift).
    func stepTrack(by steps: Int) {
        guard let next = ArrowStep.neighbour(of: selectedChannelID, in: arrangeFocusIDs, by: steps) else { return }
        focusTrack(next)
    }

    /// ← / →: the region before / after the picked one on the focused track (from the playhead
    /// when none is picked there).
    func stepRegion(forward: Bool, atBeat: Double) {
        guard let id = selectedChannelID, let t = project.track(id) else { return }
        let picked: Set<UUID> = selectedRegionID.map { t.region($0) != nil ? [$0] : [] } ?? []
        guard let next = ArrowStep.onTimeline(t.regions.map { (id: $0.id, start: $0.startBeats) }, picked: picked, at: atBeat, forward: forward) else { return }
        selectedRegionIDs = []
        selectedRegionID = next
    }

    /// Mixer ← / →: the channel strip to the left / right (tracks, then returns, then the
    /// master) is selected and scrolled into view.
    func stepStrip(by steps: Int) {
        let strips = project.mixerTracks.map(\.id) + project.buses.map(\.id) + [project.master.id]
        guard let next = ArrowStep.neighbour(of: selectedChannelID, in: strips, by: steps) else { return }
        focusTrack(next)
    }

    // MARK: Piano roll

    private func rollArrow(_ key: ArrowKey, shift: Bool, option: Bool, regionID: UUID, trackID: UUID, atBeat: Double) {
        switch (key, shift, option) {
        case (.up, _, true), (.down, _, true): selectExtremeNotes(highest: key == .up, regionID: regionID, trackID: trackID)
        case (.up, true, _): transposeSelectedNotes(regionID: regionID, trackID: trackID, by: 12)
        case (.down, true, _): transposeSelectedNotes(regionID: regionID, trackID: trackID, by: -12)
        case (.up, false, _): transposeSelectedNotes(regionID: regionID, trackID: trackID, by: 1)
        case (.down, false, _): transposeSelectedNotes(regionID: regionID, trackID: trackID, by: -1)
        case (.left, true, _), (.right, true, _): nudgeSelectedNotes(forward: key == .right, regionID: regionID, trackID: trackID)
        case (.left, false, _), (.right, false, _): stepNote(forward: key == .right, regionID: regionID, trackID: trackID, atBeat: atBeat)
        }
    }

    /// ← / →: the note after the last selected (before the first), alone, and heard.
    func stepNote(forward: Bool, regionID: UUID, trackID: UUID, atBeat: Double) {
        guard let r = rollRegion(regionID, trackID: trackID) else { return }
        let notes = r.notes.sorted { $0.startBeats != $1.startBeats ? $0.startBeats < $1.startBeats : $0.pitch < $1.pitch }
        let local = atBeat - (r.startBeats - r.offsetBeats)
        guard let next = ArrowStep.onTimeline(notes.map { (id: $0.id, start: $0.startBeats) }, picked: selectedNoteIDs, at: local, forward: forward),
              let note = notes.first(where: { $0.id == next }) else { return }
        selectedNoteIDs = [next]
        auditionBriefly([(pitch: note.pitch, velocity: note.velocity)], trackID: trackID, seconds: NoteVelocity.auditionSeconds)
    }

    /// ⌥↑ / ⌥↓: the highest (lowest) note of each chord in the selection, or in the region when
    /// nothing is selected.
    func selectExtremeNotes(highest: Bool, regionID: UUID, trackID: UUID) {
        guard let r = rollRegion(regionID, trackID: trackID) else { return }
        let pool = selectedNoteIDs.isEmpty ? r.notes : r.notes.filter { selectedNoteIDs.contains($0.id) }
        guard !pool.isEmpty else { return }
        selectedNoteIDs = ArrowStep.extremes(pool.map { (id: $0.id, start: $0.startBeats, pitch: $0.pitch) }, highest: highest)
        flash("\(highest ? "HIGHEST" : "LOWEST") NOTES · \(selectedNoteIDs.count) SELECTED")
    }

    /// ⇧← / ⇧→: the selected notes move by the Nudge Value.
    func nudgeSelectedNotes(forward: Bool, regionID: UUID, trackID: UUID) {
        guard !selectedNoteIDs.isEmpty else { flash("SELECT NOTES TO NUDGE"); return }
        nudgeNotes(regionID: regionID, trackID: trackID, by: forward ? rollNudgeStep : -rollNudgeStep)
    }

    // MARK: Set Nudge Value

    static let nudgeValueKey = "DAWBREAKER.NudgeValue.v1"

    /// How far Nudge and ⇧← / ⇧→ move notes, in beats.
    var rollNudgeStep: Double { nudgeValue.beats(snap: rollCommandStep, beatsPerBar: beatsPerBar) }

    func setNudgeValue(_ v: NudgeValue) {
        nudgeValue = v
        flash("NUDGE VALUE: \(v.label.uppercased())")
    }
}
