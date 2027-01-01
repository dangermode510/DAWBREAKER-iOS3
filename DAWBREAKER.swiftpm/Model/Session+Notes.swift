// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AVFoundation
import Combine
import CoreGraphics
import Foundation
import UIKit

// MARK: - Session: the piano roll's note edits (all through the edit funnel)

extension Session {
    // MARK: Notes in regions

    /// The region the piano roll edits: two or more clips picked on the track = all of them,
    /// joined (Model/RollJoin.swift); else the selected one on the track, else the one under the
    /// playhead, else the track's first.
    func editingRegion(for trackID: UUID, atBeat: Double) -> Region? {
        if let members = rollJoinMembers(trackID) { return rollJoinCache.joined(members).region }
        guard let t = project.track(trackID), let id = editingRegionID(for: trackID, atBeat: atBeat) else { return nil }
        return t.region(id)
    }

    /// `editingRegion`'s id without building the joined notes: the roll asks every display
    /// frame whether the playhead has reached another clip.
    func editingRegionID(for trackID: UUID, atBeat: Double) -> UUID? {
        guard let t = project.track(trackID) else { return nil }
        if rollJoinMembers(trackID) != nil { return RollJoin.id }
        if let id = selectedRegionID, let r = t.region(id), r.kind == .midi { return r.id }
        if let r = t.regions.first(where: { $0.kind == .midi && atBeat >= $0.startBeats && atBeat < $0.endBeats }) { return r.id }
        return t.sortedRegions.first { $0.kind == .midi }?.id
    }

    // MARK: Scale Lock on the piano roll

    /// The mask the piano roll snaps a track's notes to: the key's scale while Scale Lock is on,
    /// 0 (nothing snaps) while it is off. Every track shown in the piano roll snaps, the same
    /// rows it highlights (`MusicalKey.highlightMask`), Step Sequencer lane clips included
    /// (2026-11-13: a lane clip opened from PIANO ROLL lit the scale rows but its notes moved
    /// off the scale). Only notes the roll puts down or moves snap: a lane's steps keep their
    /// sound's own pitch, and a key change never re-pitches a lane (`snapRegionsToKey`). A
    /// BreaKing or Q-Sampler SLICE track never snaps: MIDI pad addresses must remain exact.
    func scaleLockMask(for trackID: UUID) -> UInt16 {
        (project.playsBreaKing(trackID) || project.playsQuickSamplerSlices(trackID)) ? 0 : project.key.highlightMask
    }

    /// Where a note drawn at `pitch` lands under Scale Lock: Fit to Scale's rule against the notes
    /// already in the region (a C# drawn on top of a sounding C goes up to D). Unchanged while
    /// Scale Lock is off.
    func scaleLockPitch(_ pitch: Int, startBeats: Double, lengthBeats: Double, regionID: UUID, trackID: UUID) -> Int {
        let mask = scaleLockMask(for: trackID)
        guard mask != 0 else { return pitch }
        let others = rollRegion(regionID, trackID: trackID)?.notes ?? []
        let end = startBeats + lengthBeats
        return MusicScale.fitPitch(pitch, mask: mask, previous: nil) { p in
            others.contains { $0.pitch == p && $0.startBeats < end && $0.endBeats > startBeats }
        }
    }

    /// Scale Lock (2026-11-06; it snaps the notes as well as highlighting, and works as one with
    /// Fit to Scale): when Scale
    /// Lock turns on, or the key or scale changes while it is on, every note in the project's
    /// melodic MIDI regions is fitted to the (new) scale by Fit to Scale (`ScaleFit`), in the
    /// same undo step as the key change. Called inside every key edit.
    func snapRegionsToKey(_ p: inout Project, from old: MusicalKey) {
        let new = p.key
        guard new.scaleLock else { return }
        let mask = new.mask
        guard !(old.scaleLock && old.mask == mask) else { return }      // nothing about the scale changed
        for t in p.tracks where !p.isPadTrack(t.id) {      // sequencer lanes, BreaKing and Q-Sampler slices are pads
            for r in t.regions where r.kind == .midi && !r.notes.isEmpty {
                // Fit to Scale's rules (ties: the free side, then the melody, then down; doubles merge).
                let snapped = ScaleFit.fit(r.notes, targets: Set(r.notes.map(\.id)), mask: mask).notes
                if snapped != r.notes { p.update(t.id) { $0.update(region: r.id) { $0.notes = snapped } } }
            }
        }
    }

    func addNote(_ note: MidiNote, regionID: UUID, trackID: UUID) {
        var note = note
        note.pitch = scaleLockPitch(note.pitch, startBeats: note.startBeats, lengthBeats: note.lengthBeats, regionID: regionID, trackID: trackID)
        note.useNativeDefault()
        edit("Add note") { updateRollRegion(&$0, regionID: regionID, trackID: trackID) { $0.notes.append(note) } }
        selectedNoteIDs = [note.id]
    }

    /// Runs `change` on the notes, then shortens any note it touched (or that a touched note now
    /// follows) so it ends where the next note of the same pitch starts.
    private static func changeNotesTrimmingOverlaps(_ notes: inout [MidiNote], _ change: (inout [MidiNote]) -> Void) {
        let original = Dictionary(notes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        change(&notes)
        let changed = Set(notes.filter { original[$0.id] != $0 }.map(\.id))
        guard !changed.isEmpty else { return }
        let groups = Dictionary(grouping: notes.indices, by: { notes[$0].pitch })
        for indices in groups.values {
            let ordered = indices.sorted { notes[$0].startBeats < notes[$1].startBeats }
            for (left, right) in zip(ordered, ordered.dropFirst()) {
                let a = notes[left], b = notes[right]
                let gap = b.startBeats - a.startBeats
                if gap > 0 && a.lengthBeats > gap && (changed.contains(a.id) || changed.contains(b.id)) {
                    notes[left].lengthBeats = gap
                }
            }
        }
    }

    /// Continuous note edits (drag): the project updates live, the undo entry lands on commit.
    func updateNotes(regionID: UUID, trackID: UUID, commit: Bool, label: String = "Edit notes", _ change: (inout [MidiNote]) -> Void) {
        guard !frozenRefuses(channel: trackID, .regions) else { return }     // Model/TrackFreeze.swift
        if commit {
            let before = gestureBefore ?? project
            gestureBefore = nil
            rollEditOwner = nil
            var copy = project
            updateRollRegion(&copy, regionID: regionID, trackID: trackID) { Self.changeNotesTrimmingOverlaps(&$0.notes, change) }
            if copy != before {
                history.push(before, label: label)
                self.commit(copy)
            } else {
                project = copy
                structureVersion += 1
            }
        } else {
            if gestureBefore == nil { gestureBefore = project }
            var copy = project
            updateRollRegion(&copy, regionID: regionID, trackID: trackID) { Self.changeNotesTrimmingOverlaps(&$0.notes, change) }
            project = copy
            gesture.touched()
        }
    }

    /// Pitch, timing, length and velocity as one undoable operation, also across joined clips.
    func applyMIDITransform(_ transform: MIDITransform, regionID: UUID, trackID: UUID, selected: Set<UUID>) {
        guard !transform.isIdentity, !frozenRefuses(channel: trackID, .regions),
              let region = rollRegion(regionID, trackID: trackID) else { return }
        let transformed = transform.applying(to: region.notes, selected: selected)
        guard transformed != region.notes else { return }
        edit("MIDI Transform") { p in
            updateRollRegion(&p, regionID: regionID, trackID: trackID) { $0.notes = transformed }
        }
    }

    /// Arrow keys in the piano roll: ±1 semitone, Shift = ±1 octave. With Scale Lock on, a
    /// semitone step moves to the next note IN the key instead, so notes never leave the scale.
    func transposeSelectedNotes(regionID: UUID, trackID: UUID, by semitones: Int) {
        let ids = selectedNoteIDs
        guard !ids.isEmpty else { flash("SELECT NOTES TO TRANSPOSE"); return }
        let mask = scaleLockMask(for: trackID), lock = mask != 0
        edit(abs(semitones) >= 12 ? "Transpose octave" : "Transpose") { p in
            updateRollRegion(&p, regionID: regionID, trackID: trackID) { r in
                for i in r.notes.indices where ids.contains(r.notes[i].id) {
                    var pitch = max(0, min(127, r.notes[i].pitch + semitones))
                    if lock && abs(semitones) < 12 {
                        // The next in-scale pitch in the arrow's direction (a drag's rule).
                        pitch = MusicScale.directedPitch(max(0, min(127, r.notes[i].pitch + (semitones > 0 ? 1 : -1))),
                                                         up: semitones > 0, mask: mask)
                    }
                    r.notes[i].pitch = pitch
                }
            }
        }
        auditionMovedNotes(ids, regionID: regionID, trackID: trackID)
    }

    /// Notes the arrows just moved play at their new pitch on their own track (a chord is heard
    /// as a chord). The next press stops these first, so a run of presses walks.
    private func auditionMovedNotes(_ ids: Set<UUID>, regionID: UUID, trackID: UUID) {
        let moved = (rollRegion(regionID, trackID: trackID)?.notes ?? []).filter { ids.contains($0.id) }
        if let old = transposeAuditionTrack, old != trackID {
            transposeAudition.stop { auditionNoteOff($0, trackID: old) }
        }
        transposeAuditionTrack = trackID
        transposeAuditionPress += 1
        let press = transposeAuditionPress
        transposeAudition.play(moved.map { (pitch: $0.pitch, velocity: $0.velocity) },
                               on: { auditionNoteOn($0, velocity: $1, trackID: trackID) }, off: { auditionNoteOff($0, trackID: trackID) })
        DispatchQueue.main.asyncAfter(deadline: .now() + NoteVelocity.auditionSeconds) { [weak self] in
            guard let self, self.transposeAuditionPress == press else { return }
            self.transposeAudition.stop { self.auditionNoteOff($0, trackID: trackID) }
            self.transposeAuditionTrack = nil
        }
    }


    // MARK: Piano roll auditions

    /// The piano roll plays a note it moves, transposes, draws, stamps or taps on the note's
    /// OWN track, straight to its instrument (Engine/MidiTrackPlayer.swift `AuditionRing`): not to
    /// the armed / selected track the keyboards play, not through Scale Lock, never recorded or
    /// captured. (They used to go through the MIDI input like a keyboard, so with another track
    /// armed, or Scale Lock mapping / rejecting keys, a dragged chord was silent or wrong.)
    func auditionNoteOn(_ pitch: Int, velocity: Int, trackID: UUID) {
        guard (0...127).contains(pitch), let t = project.track(trackID), t.kind == .midi, t.frozenClipID == nil else { return }
        auditionTicket &+= 1
        auditionTickets[trackID, default: [:]][pitch] = auditionTicket
        engine.audition(trackID: trackID, pitch: pitch, velocity: max(1, velocity))
    }

    func auditionNoteOff(_ pitch: Int, trackID: UUID) {
        auditionTickets[trackID]?[pitch] = nil
        if auditionTickets[trackID]?.isEmpty == true { auditionTickets[trackID] = nil }
        // A freeze or changed selection must not prevent a release reaching the old player.
        engine.audition(trackID: trackID, pitch: pitch, velocity: 0)
    }

    /// A short audition (a tap on a note, a lane name; drawn notes go through `auditionAdded`): on now, off after `seconds`.
    func auditionBriefly(_ notes: [(pitch: Int, velocity: Int)], trackID: UUID, seconds: Double) {
        var tickets: [Int: UInt64] = [:]
        for n in notes {
            auditionNoteOn(n.pitch, velocity: n.velocity, trackID: trackID)
            tickets[n.pitch] = auditionTickets[trackID]?[n.pitch]
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self else { return }
            for (pitch, ticket) in tickets where self.auditionTickets[trackID]?[pitch] == ticket {
                self.auditionNoteOff(pitch, trackID: trackID)
            }
        }
    }

    /// An edit target disappears or a two-finger scroll takes it over. Invalidate short
    /// previews and stop any held roll auditions on the OLD track, not the keyboard target.
    func cancelRollAuditions(trackID: UUID) {
        auditionTickets[trackID] = nil
        if transposeAuditionTrack == trackID {
            transposeAuditionPress += 1
            transposeAudition.stop { _ in }
            transposeAuditionTrack = nil
        }
        engine.cancelAudition(trackID: trackID)
    }

    /// An arrangement selection is not a piano-roll note gesture. Cancel any old grid
    /// transaction before changing focus and clear its selection without auditioning it.
    func retireRollFocus() {
        rollFocusRevision &+= 1
        cancelRollEdit()
        if let trackID = editorTrackID { cancelRollAuditions(trackID: trackID) }
        if !selectedNoteIDs.isEmpty { selectedNoteIDs = [] }
        if rollMarquee != nil { rollMarquee = nil }
    }

    /// Notes just put down (a lit step; a note drawn, painted or stamped in the piano roll) are
    /// heard only while the transport is stopped. While playing (or recording) they sound when
    /// the playhead reaches them, so they never sound twice.
    var previewsAddedNotes: Bool { BeatGrid.previewsAddedNotes(playing: isTransportPlaying || takeInProgress) }

    /// A short audition of notes just put down: silent while the transport plays (`previewsAddedNotes`).
    func auditionAdded(_ notes: [(pitch: Int, velocity: Int)], trackID: UUID, seconds: Double) {
        guard previewsAddedNotes else { return }
        auditionBriefly(notes, trackID: trackID, seconds: seconds)
    }

    func selectAllNotes(regionID: UUID, trackID: UUID) {
        selectedNoteIDs = Set(rollRegion(regionID, trackID: trackID)?.notes.map(\.id) ?? [])
    }

    /// Deletes the selected notes (a chord is its notes) wherever they sit on the track, as one
    /// undo step. Never a region.
    func deleteSelectedNotes(trackID: UUID) {
        let ids = selectedNoteIDs
        guard !ids.isEmpty else { return }
        edit("Delete notes") { $0.update(trackID) { t in for i in t.regions.indices { t.regions[i].notes.removeAll { ids.contains($0.id) } } } }
        selectedNoteIDs = []
    }

    func copySelectedNotes(regionID: UUID, trackID: UUID) {
        guard let r = rollRegion(regionID, trackID: trackID) else { return }
        let picked = r.notes.filter { selectedNoteIDs.contains($0.id) }
        guard let first = picked.map(\.startBeats).min() else { return }
        noteClipboard = picked.map { var n = $0; n.startBeats -= first; return n }
        lastCopySource = .notes
        flash("\(picked.count) NOTES COPIED")
    }

    func pasteNotes(regionID: UUID, trackID: UUID, atBeat: Double) {
        guard !noteClipboard.isEmpty else { flash("NOTHING TO PASTE"); return }
        let mask = scaleLockMask(for: trackID)
        let pasted = noteClipboard.map { var n = $0; n.id = UUID(); n.startBeats += atBeat; return n }
        edit("Paste notes") { updateRollRegion(&$0, regionID: regionID, trackID: trackID) { r in
            r.notes.append(contentsOf: pasted)
            // Scale Lock: pasted notes are fitted to the scale (Fit to Scale's rules) among the region's notes.
            if mask != 0 { r.notes = ScaleFit.fit(r.notes, targets: Set(pasted.map(\.id)), mask: mask).notes }
        } }
        selectedNoteIDs = Set(pasted.map(\.id))
    }

    static let sequencerKeptByDelete = "DELETE KEEPS THE STEP SEQUENCER · REMOVE A LANE FROM ITS MENU"

    /// The step sequencer Delete must leave alone: the focused track is one of its lanes while
    /// its window is showing. (Its stack header focused, Delete takes the whole sequencer:
    /// `sequencerHeaderToDelete`.)
    var sequencerSparedByDelete: UUID? {
        guard let id = selectedChannelID, let main = project.sequencerMainID(for: id), id != main else { return nil }
        return floatingSequencerID == main ? main : nil
    }

    /// The step sequencer whose stack header (the SEQ n row above its lanes) is the focused
    /// track: Delete in the Tracks area removes it with every lane, one undo step.
    var sequencerHeaderToDelete: UUID? {
        guard let id = selectedChannelID, project.sequencerMainID(for: id) == id else { return nil }
        return id
    }

    /// Delete: only the selection of the window with the key focus (Model/KeyFocus.swift ›
    /// DeleteScope). The piano roll takes notes and never a clip; the Tracks area takes clips
    /// (and tracks); the mixer takes its selected strips.
    func deleteSelection(atBeat: Double) {
        // Step Input on (Model/Session+StepInput.swift): Delete first takes the last entered step
        // back out, and the cursor with it.
        if stepInputDeleteLast() { return }
        let editorTrack = editorTrackID
        let showsAudio = editorTrack.flatMap { project.track($0)?.kind } == .audio
        switch DeleteScope.of(keyFocus, editorShowsAudio: showsAudio) {
        case .notes:
            if let id = editorTrack, !selectedNoteIDs.isEmpty { deleteSelectedNotes(trackID: id) }
            else if !selectedAutomationPoints.isEmpty { deleteSelectedAutomationPoints() }
            else { flash("NO NOTES SELECTED · CLICK THE TRACKS AREA TO DELETE CLIPS") }
        case .audioEditor:
            if let id = editorTrack { audioDelete(id) }
        case .tracksArea:
            deleteInTracksArea()
        case .strips:
            deleteSelectedTracks()
        }
    }

    /// The Tracks area's Delete: picked automation points, else the picked clips, else the
    /// selected tracks. A step sequencer's stack header focused takes the sequencer and all its
    /// lanes (one undo step). Picked clips always go on the first press, a sequencer lane's
    /// clips included (they are clips, not the steps); a lane focused while its window shows
    /// never removes the sequencer or a lane.
    private func deleteInTracksArea() {
        if let m = tracksMarquee { deleteMarquee(m); return }
        if !selectedAutomationPoints.isEmpty { deleteSelectedAutomationPoints(); return }
        if let mainID = sequencerHeaderToDelete, selectedRegionIDs.isEmpty, selectedRegionID == nil {
            deleteSequencerStack(mainID); return
        }
        if !selectedRegionIDs.isEmpty { deleteSelectedRegions(); return }
        if let rid = selectedRegionID, let t = project.tracks.first(where: { $0.region(rid) != nil }) {
            deleteRegion(rid, trackID: t.id); flash("REGION DELETED"); return
        }
        deleteSelectedTracks()
    }

    /// The whole step sequencer: its main and every lane, one undo step.
    private func deleteSequencerStack(_ mainID: UUID) {
        let name = project.track(mainID)?.name ?? "SEQ"
        let count = project.withStackContents([mainID]).count
        if floatingSequencerID == mainID { closeSequencerWindow() }   // its lanes leave Pattern Mode first
        deleteTracks([mainID])
        flash("\(name.uppercased()) DELETED WITH \(count - 1) LANES")
    }

    /// The selected tracks go (the mixer's Delete, and the Tracks area's with no clip picked):
    /// several as one undo step, as the track menu's Delete (a stack main takes its stack); the
    /// master and buses stay, and so does a step sequencer whose lane is in hand.
    private func deleteSelectedTracks() {
        if sequencerSparedByDelete != nil { flash(Self.sequencerKeptByDelete); return }
        let picked = selectedTrackList.filter { project.track($0)?.kind != .master }
        if selectedTrackIDs.count > 1, !picked.isEmpty { deleteTracks(picked); return }
        if let id = selectedChannelID, project.track(id) != nil, project.track(id)?.kind != .master, project.track(id)?.kind != .bus {
            let name = project.track(id)?.name ?? ""
            removeTrack(id); flash("\(name) DELETED")
        }
    }

    // MARK: Velocity lane

    /// The velocity lane: notes whose start is within `tolerance` beats of `atContentBeat` (region
    /// content beats) get `value`. Only the selected notes if any are selected and one is there.
    func setVelocities(regionID: UUID, trackID: UUID, nearContentBeat b: Double, tolerance: Double, value: Int, commit: Bool) {
        let v = max(1, min(127, value))
        let sel = selectedNoteIDs
        updateNotes(regionID: regionID, trackID: trackID, commit: commit) { notes in
            let near = notes.indices.filter { abs(notes[$0].startBeats - b) <= tolerance }
            let pick = near.contains { sel.contains(notes[$0].id) } ? near.filter { sel.contains(notes[$0].id) } : near
            for i in pick { notes[i].velocity = v }
        }
    }

    /// The group velocity edit (the lane, Velocity…): every note in `origin` (id → its velocity
    /// when the edit started) moves by `delta`, held inside 1…127, so the notes keep their
    /// differences. Live while dragging; one undo step on commit.
    func offsetVelocities(regionID: UUID, trackID: UUID, from origin: [UUID: Int], by delta: Int, commit: Bool) {
        updateNotes(regionID: regionID, trackID: trackID, commit: commit) { notes in
            for i in notes.indices { if let v = origin[notes[i].id] { notes[i].velocity = RollGeometry.offsetVelocity(v, by: delta) } }
        }
        showReadout(trackID, "Velocity", delta >= 0 ? "+\(delta)" : "\(delta)")
    }

    /// Ramp: every note starting between `a` and `b` (content beats) gets a velocity on the
    /// straight line from `va` to `vb` (only the selected ones if a selection is in that span).
    func rampVelocities(regionID: UUID, trackID: UUID, from a: Double, _ va: Int, to b: Double, _ vb: Int) {
        let lo = min(a, b), hi = max(a, b)
        let sel = selectedNoteIDs
        updateNotes(regionID: regionID, trackID: trackID, commit: false) { notes in
            var span = notes.indices.filter { notes[$0].startBeats >= lo - 1e-9 && notes[$0].startBeats <= hi + 1e-9 }
            if span.contains(where: { sel.contains(notes[$0].id) }) { span = span.filter { sel.contains(notes[$0].id) } }
            for i in span {
                let t = hi > lo ? (notes[i].startBeats - a) / (b - a) : 0
                notes[i].velocity = max(1, min(127, Int((Double(va) + (Double(vb) - Double(va)) * t).rounded())))
            }
        }
        updateNotes(regionID: regionID, trackID: trackID, commit: true) { _ in }
    }

    /// Randomizes the selection, or the whole clip when no notes are selected.
    /// Only velocity changes; the complete operation is a single undo step.
    func randomizeNoteVelocities(regionID: UUID, trackID: UUID) {
        guard let region = rollRegion(regionID, trackID: trackID) else { return }
        let all = Set(region.notes.map(\.id))
        let picked = selectedNoteIDs.intersection(all)
        let targets = picked.isEmpty ? all : picked
        guard !targets.isEmpty, !frozenRefuses(channel: trackID, .regions) else { return }
        // Exclude each note's old value so even a one-note click visibly changes it.
        let values: [UUID: Int] = Dictionary(uniqueKeysWithValues:
            region.notes.filter { targets.contains($0.id) }.map { note in
                let random = Int.random(in: 1...126)
                return (note.id, random >= note.velocity ? random + 1 : random)
            })
        edit("Randomize velocity") { project in
            updateRollRegion(&project, regionID: regionID, trackID: trackID) { clip in
                for i in clip.notes.indices {
                    if let velocity = values[clip.notes[i].id] { clip.notes[i].velocity = velocity }
                }
            }
        }
        showReadout(trackID, "Velocity", "Randomized \(values.count)")
    }

    // MARK: Piano roll menu: Quantize, Velocity, Nudge

    /// The notes a roll command works on: the selection, or every note when none is selected.
    func rollTargets(_ r: Region) -> Set<UUID> {
        selectedNoteIDs.isEmpty ? Set(r.notes.map(\.id)) : selectedNoteIDs
    }

    /// Fit to Scale (ported from CPTP, 2026-11-06): the selected notes, or every note in
    /// the region, that are out of the project's key move to the nearest scale note (`ScaleFit`).
    /// Works whether Scale Lock is on or off. Pitch only; one undo step; the notice says what moved.
    func fitToScale(regionID: UUID, trackID: UUID) {
        guard let r = rollRegion(regionID, trackID: trackID) else { return }
        let result = ScaleFit.fit(r.notes, targets: rollTargets(r), mask: project.key.mask)
        if result.notes != r.notes {
            edit("Fit to Scale") { updateRollRegion(&$0, regionID: regionID, trackID: trackID) { $0.notes = result.notes } }
            let left = Set(result.notes.map(\.id))
            selectedNoteIDs = selectedNoteIDs.filter { left.contains($0) }
        }
        flash(ScaleFit.notice(result).uppercased())
    }

    /// Quantize: note starts to the nearest `step` (song beats, the roll's snap).
    func quantizeNotes(regionID: UUID, trackID: UUID, step: Double) {
        guard step > 0, let r = rollRegion(regionID, trackID: trackID) else { return }
        let ids = rollTargets(r)
        edit("Quantize") { p in
            updateRollRegion(&p, regionID: regionID, trackID: trackID) { r in
                for i in r.notes.indices where ids.contains(r.notes[i].id) {
                    let song = r.startBeats + r.notes[i].startBeats - r.offsetBeats
                    let q = (song / step).rounded() * step
                    r.notes[i].startBeats = max(0, q - r.startBeats + r.offsetBeats)
                }
            }
        }
    }

    // MARK: Piano roll snap (the Snap menu in the roll's header)

    /// The grid line the roll draws at its zoom: finer as you zoom in, down to 1/128 beat.
    var rollLineBeats: Double { ZoomGrid.lineBeats(pointsPerBeat: editorPointsPerBeat, beatsPerBar: beatsPerBar) }

    /// The roll's snap in beats: its own setting, or the arrangement's when set to Main.
    var rollSnapBeats: Double { rollSnapValue.beats(beatsPerBar: beatsPerBar, lineBeats: rollLineBeats) }

    /// The roll's snap with Main resolved to the Tracks area's.
    var rollSnapValue: SnapValue { editorSnap.resolved(main: arrangeSnap) }

    /// Quantize / Nudge / Swing step: the snap, or the grid line when the snap is None.
    var rollCommandStep: Double { rollSnapValue == .none ? rollLineBeats : rollSnapBeats }

    /// \ in the piano roll (Model/NoteOverlaps.swift): every selected note still sounding when a
    /// later note starts ends where that note begins. One undo step; a chord keeps its notes whole.
    func trimNoteEndsToRemoveOverlaps(regionID: UUID, trackID: UUID) {
        let ids = selectedNoteIDs
        guard !ids.isEmpty, let r = rollRegion(regionID, trackID: trackID) else { flash("SELECT NOTES TO TRIM"); return }
        let result = NoteOverlaps.trimmed(r.notes, targets: ids)
        guard result.count > 0 else { flash("NO OVERLAPPING NOTES"); return }
        edit("Trim Note Ends") { p in updateRollRegion(&p, regionID: regionID, trackID: trackID) { $0.notes = result.notes } }
        flash("TRIMMED \(result.count) NOTE END\(result.count == 1 ? "" : "S") · NO OVERLAPS")
    }

    /// Align one selected edge and extend it to the next outward snap line.
    func alignSelectedNoteEdge(regionID: UUID, trackID: UUID, edge: RollNoteEdge.Edge) {
        guard !frozenRefuses(channel: trackID, .regions) else { return }
        let ids = selectedNoteIDs
        guard !ids.isEmpty, let r = rollRegion(regionID, trackID: trackID) else { flash("SELECT NOTES TO ALIGN"); return }
        let result = RollNoteEdge.aligned(r.notes, selected: ids, edge: edge, step: rollCommandStep,
                                          songOffset: r.startBeats - r.offsetBeats,
                                          lower: max(0, r.offsetBeats), upper: r.offsetBeats + r.lengthBeats)
        guard result != r.notes else { flash("NOTE EDGE AT LIMIT OR SELECTION CANNOT ALIGN"); return }
        edit(edge == .start ? "Align and Extend Note Starts" : "Align and Extend Note Ends") { p in
            updateRollRegion(&p, regionID: regionID, trackID: trackID) { $0.notes = result }
        }
    }

    /// Align selected starts rightward or selected ends leftward without extending the notes.
    func trimSelectedNoteEdge(regionID: UUID, trackID: UUID, edge: RollNoteEdge.Edge) {
        guard !frozenRefuses(channel: trackID, .regions) else { return }
        let ids = selectedNoteIDs
        guard !ids.isEmpty, let r = rollRegion(regionID, trackID: trackID) else { flash("SELECT NOTES TO TRIM"); return }
        let result = RollNoteEdge.trimmed(r.notes, selected: ids, edge: edge)
        guard result != r.notes else { flash("NOTE EDGES ALREADY ALIGNED OR SELECTION CANNOT TRIM"); return }
        edit(edge == .start ? "Align and Trim Note Starts" : "Align and Trim Note Ends") { p in
            updateRollRegion(&p, regionID: regionID, trackID: trackID) { $0.notes = result }
        }
    }

    /// Shift-I in the piano roll (Model/NoteOverlaps.swift › NoteFlip): the selected notes turn
    /// upside down across their own span, in scale steps when they are all in key; every other
    /// note stays. One undo step; the moved notes sound like a transpose.
    func invertSelectedNotes(regionID: UUID, trackID: UUID) {
        let ids = selectedNoteIDs
        guard ids.count > 1, let r = rollRegion(regionID, trackID: trackID) else { flash("SELECT TWO OR MORE NOTES TO INVERT"); return }
        let moves = NoteFlip.pitches(r.notes, selected: ids, mask: project.key.mask)
        guard !moves.isEmpty else { flash("NOTHING TO INVERT"); return }
        edit("Invert Notes") { p in
            updateRollRegion(&p, regionID: regionID, trackID: trackID) { r in
                for i in r.notes.indices { if let to = moves[r.notes[i].id] { r.notes[i].pitch = to } }
            }
        }
        flash("\(ids.count) NOTES INVERTED")
        auditionMovedNotes(ids, regionID: regionID, trackID: trackID)
    }

    // MARK: Roll note keys: ⌘T ⌘J ⌃M ⌘R ⇧\ (Model/RollNoteKeys.swift), each one undo step

    /// Where song beat `atBeat` falls in `r`'s notes (content beats); nil when the playhead is
    /// off the clip. A looped clip counts each repeat as its content again.
    func rollContentBeat(_ r: Region, atBeat: Double) -> Double? {
        guard atBeat >= r.startBeats - RollNoteKeys.eps, atBeat < r.endBeats else { return nil }
        var into = atBeat - r.startBeats
        if r.looped {
            let period = max(r.loopLengthBeats > 0 ? r.loopLengthBeats : r.lengthBeats, Region.minimumLengthBeats)
            into = into.truncatingRemainder(dividingBy: period)
        }
        return into + r.offsetBeats
    }

    /// ⌘T: the selected notes the playhead crosses are cut there (none selected: every note under
    /// the playhead). Both halves end up selected.
    func splitNotesAtPlayhead(regionID: UUID, trackID: UUID, atBeat: Double) {
        guard let r = rollRegion(regionID, trackID: trackID) else { return }
        guard let b = rollContentBeat(r, atBeat: atBeat) else { flash("MOVE THE PLAYHEAD OVER THE CLIP TO SPLIT"); return }
        let targets = RollNoteKeys.splitTargets(r.notes, selected: selectedNoteIDs, atContentBeat: b)
        guard !targets.isEmpty else {
            flash(selectedNoteIDs.isEmpty ? "NO NOTE UNDER THE PLAYHEAD" : "THE PLAYHEAD ISN'T OVER A SELECTED NOTE"); return
        }
        let result = RollNoteKeys.split(r.notes, targets: targets, atContentBeat: b)
        edit("Split Notes") { p in updateRollRegion(&p, regionID: regionID, trackID: trackID) { $0.notes = result.notes } }
        selectedNoteIDs = targets.union(result.right)
        flash("SPLIT \(RollNoteKeys.count(targets.count)) AT THE PLAYHEAD")
    }

    /// ⌘J: the selected notes of each pitch become one note, first start to last end.
    func joinSelectedNotes(regionID: UUID, trackID: UUID) {
        guard selectedNoteIDs.count > 1, let r = rollRegion(regionID, trackID: trackID) else { flash("SELECT TWO OR MORE NOTES TO JOIN"); return }
        let result = RollNoteKeys.join(r.notes, selected: selectedNoteIDs)
        guard result.joined > 0 else { flash("SELECT NOTES OF THE SAME PITCH TO JOIN"); return }
        edit("Join Notes") { p in updateRollRegion(&p, regionID: regionID, trackID: trackID) { $0.notes = result.notes } }
        selectedNoteIDs = selectedNoteIDs.filter { id in result.notes.contains { $0.id == id } }
        flash("JOINED INTO \(RollNoteKeys.count(result.kept.count))")
    }

    /// ⌃M: the selected notes are muted (drawn dimmed, never played), or played again when all
    /// of them already are.
    func toggleMuteSelectedNotes(regionID: UUID, trackID: UUID) {
        let ids = selectedNoteIDs
        guard !ids.isEmpty, let r = rollRegion(regionID, trackID: trackID) else { flash("SELECT NOTES TO MUTE"); return }
        let on = RollNoteKeys.muting(r.notes, selected: ids)
        edit(on ? "Mute Notes" : "Unmute Notes") { p in
            updateRollRegion(&p, regionID: regionID, trackID: trackID) { RollNoteKeys.setMuted(&$0.notes, selected: ids, on) }
        }
        flash("\(RollNoteKeys.count(ids.count)) \(on ? "MUTED" : "UNMUTED")")
    }

    /// ⌘R: a copy of the selection straight after itself (the roll's Snap step keeps it on the
    /// grid); the copies become the selection, so ⌘R again keeps going.
    func repeatSelectedNotes(regionID: UUID, trackID: UUID) {
        let ids = selectedNoteIDs
        guard !ids.isEmpty, let r = rollRegion(regionID, trackID: trackID) else { flash("SELECT NOTES TO REPEAT"); return }
        let span = RollNoteKeys.repeatSpan(r.notes, selected: ids, step: rollSnapValue == .none ? 0 : rollSnapBeats)
        let copies = RollNoteKeys.repeated(r.notes, selected: ids, span: span)
        guard span > 0, !copies.isEmpty else { flash("SELECT NOTES TO REPEAT"); return }
        edit("Repeat Notes") { p in updateRollRegion(&p, regionID: regionID, trackID: trackID) { $0.notes.append(contentsOf: copies) } }
        selectedNoteIDs = Set(copies.map(\.id))
        let end = r.offsetBeats + r.lengthBeats
        flash(copies.contains { $0.startBeats >= end - RollNoteKeys.eps } && !r.looped
              ? "REPEATED \(RollNoteKeys.count(copies.count)) · SOME ARE PAST THE CLIP'S END, LENGTHEN IT TO HEAR THEM"
              : "REPEATED \(RollNoteKeys.count(copies.count))")
    }

    /// ⌥⇧\ Extend Ends to Next Chord (force legato): each selected note ends where the next
    /// chord starts, longer or shorter; a chord's notes all end together.
    func extendNoteEndsToNextChord(regionID: UUID, trackID: UUID) {
        let ids = selectedNoteIDs
        guard !ids.isEmpty, let r = rollRegion(regionID, trackID: trackID) else { flash("SELECT NOTES TO EXTEND"); return }
        let result = RollNoteKeys.legato(r.notes, targets: ids)
        guard result.count > 0 else { flash("NOTE ENDS ALREADY MEET THE NEXT CHORD"); return }
        edit("Extend Ends to Next Chord") { p in updateRollRegion(&p, regionID: regionID, trackID: trackID) { $0.notes = result.notes } }
        flash("\(RollNoteKeys.count(result.count, "NOTE END")) MEET THE NEXT CHORD")
    }

    /// Nudge: the notes move by `beats` (one grid step left or right).
    func nudgeNotes(regionID: UUID, trackID: UUID, by beats: Double) {
        guard let r = rollRegion(regionID, trackID: trackID) else { return }
        let ids = rollTargets(r)
        edit(beats < 0 ? "Nudge left" : "Nudge right") { p in
            updateRollRegion(&p, regionID: regionID, trackID: trackID) { r in
                for i in r.notes.indices where ids.contains(r.notes[i].id) { r.notes[i].startBeats = max(0, r.notes[i].startBeats + beats) }
            }
        }
    }

    func transformNotes(region id: UUID, track: UUID, label: String, change: (inout MidiNote) -> Void) {
        guard let region = rollRegion(id, trackID: track) else { return }
        let targets = rollTargets(region)
        updateNotes(regionID: id, trackID: track, commit: true, label: label) { notes in
            for i in notes.indices where targets.contains(notes[i].id) { change(&notes[i]) }
        }
    }

    /// Velocity: every target note to `value` (1…127); live while the slider moves, one undo
    /// step when it lets go.
    func setNoteVelocity(regionID: UUID, trackID: UUID, value: Int, commit: Bool) {
        guard let r = rollRegion(regionID, trackID: trackID) else { return }
        let ids = rollTargets(r), v = max(1, min(127, value))
        updateNotes(regionID: regionID, trackID: trackID, commit: commit) { notes in
            for i in notes.indices where ids.contains(notes[i].id) { notes[i].velocity = v }
        }
        showReadout(trackID, "Velocity", "\(v)")
    }

    // MARK: Roll tools: split, isolate

    /// Scissors on a selection: every one of `noteIDs` that crosses beat `b` is cut there, in
    /// one undo step. Each cut makes a new note (same pitch and velocity) that plays its own
    /// note-on, so a note cut twice sounds three times. Notes the cut misses are left alone.
    func splitNotes(_ noteIDs: Set<UUID>, regionID: UUID, trackID: UUID, atContentBeat b: Double) {
        updateNotes(regionID: regionID, trackID: trackID, commit: false) { notes in
            var pieces: [MidiNote] = []
            for i in notes.indices where noteIDs.contains(notes[i].id) {
                let n = notes[i]
                guard b > n.startBeats + 1e-6, b < n.endBeats - 1e-6 else { continue }
                var right = n
                right.id = UUID()
                right.startBeats = b
                right.lengthBeats = n.endBeats - b
                notes[i].lengthBeats = b - n.startBeats
                pieces.append(right)
            }
            notes.append(contentsOf: pieces)
        }
        updateNotes(regionID: regionID, trackID: trackID, commit: true) { _ in }
    }

    /// Double-click in a piano-roll Marquee: cut every note crossing its edges, so the section's
    /// notes stand on their own, and select them.
    func isolateRollMarquee(_ m: MarqueeRange, regionID: UUID, trackID: UUID, contentOffset: Double) {
        let a = m.start - contentOffset, b = m.end - contentOffset
        updateNotes(regionID: regionID, trackID: trackID, commit: false) { notes in
            for edge in [a, b] {
                for i in notes.indices where notes[i].startBeats < edge - 1e-6 && notes[i].endBeats > edge + 1e-6 {
                    var right = notes[i]
                    right.id = UUID()
                    right.startBeats = edge
                    right.lengthBeats = notes[i].endBeats - edge
                    notes[i].lengthBeats = edge - notes[i].startBeats
                    notes.append(right)
                }
            }
        }
        updateNotes(regionID: regionID, trackID: trackID, commit: true) { _ in }
        if let r = rollRegion(regionID, trackID: trackID) {
            selectedNoteIDs = Set(r.notes.filter { $0.startBeats >= a - 1e-6 && $0.endBeats <= b + 1e-6 }.map(\.id))
        }
        rollMarquee = nil
    }

    // MARK: ⌘S: the expression window (strum, flam, humanize, swing)

    /// Opens the window on the selected notes (all of them when none is selected). The notes as
    /// they are now are kept: every control change previews from them, Accept is one undo step,
    /// closing without Accept puts them back.
    func openExpression(regionID: UUID, trackID: UUID) {
        // ⌘S again: accept and close (hidden by Shift-V: show it first).
        guard !expressionOpen else { if popUpsHidden { popUpsHidden = false } else { acceptExpression() }; return }
        popUpsHidden = false                 // hidden pop-up windows (Shift-V) come back with it
        guard let r = rollRegion(regionID, trackID: trackID), !r.notes.isEmpty else { flash("NO NOTES TO STRUM"); return }
        if quickQuantizeOpen { acceptQuickQuantize() }   // one previewing window at a time
        expressionBase = ExpressionBase(regionID: regionID, trackID: trackID, notes: r.notes, targets: rollTargets(r),
                                        swingGrid: rollCommandStep, songOffset: r.startBeats - r.offsetBeats)
        expressionSettings = .neutral
        expressionOpen = true
        raiseFloatingWindow(.expression)
    }

    /// A control moved: the notes become the kept ones with the new settings (live, no undo yet).
    func setExpression(_ settings: NoteExpressionSettings) {
        expressionSettings = settings
        guard let b = expressionBase else { return }
        let out = NoteExpression.apply(settings, to: b.notes, targets: b.targets, beatsPerSecond: project.tempo / 60,
                                       swingGrid: b.swingGrid, songOffset: b.songOffset)
        // In place by ID: never adds, removes or redraws a note, however often a control moves.
        updateNotes(regionID: b.regionID, trackID: b.trackID, commit: false) { $0 = NoteExpression.inPlace(out, onto: $0) }
        engine.apply(project)
    }

    /// Accept: the previewed notes stay, as one undo step ("Strum / Expression").
    func acceptExpression() {
        if let b = expressionBase, gestureBefore != nil {
            updateNotes(regionID: b.regionID, trackID: b.trackID, commit: true, label: "Strum / Expression") { _ in }
        }
        expressionBase = nil
        expressionOpen = false
    }

    /// Close (✕) without Accept: the notes go back, nothing lands in Undo.
    func cancelExpression() {
        if let b = expressionBase, gestureBefore != nil {
            updateNotes(regionID: b.regionID, trackID: b.trackID, commit: false) { $0 = NoteExpression.inPlace(b.notes, onto: $0) }
            engine.apply(project)
            updateNotes(regionID: b.regionID, trackID: b.trackID, commit: true) { _ in }
        }
        expressionBase = nil
        expressionOpen = false
    }
}

/// What the expression window previews from: the region's notes when it opened and which of
/// them it works on, the snap step Swing uses, and content → song beats.
struct ExpressionBase {
    let regionID: UUID
    let trackID: UUID
    let notes: [MidiNote]
    let targets: Set<UUID>
    let swingGrid: Double
    let songOffset: Double
}
