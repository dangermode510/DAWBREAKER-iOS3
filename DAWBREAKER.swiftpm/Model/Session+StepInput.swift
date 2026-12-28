// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Combine
import Foundation

// MARK: - Session: Step Input (Step Recording)
//
// The rules are in Model/StepInput.swift. Every key from any source (MIDI keyboards, the typing
// keyboard, the Play Surface) already funnels through `MIDIInput.push`; while Step Input is on, that
// hands each note and the sustain pedal to `stepEvent` on the main thread as well (the note still
// sounds on the track it plays, the pedal is the rest key and never sustains). Entries go through the
// edit funnel, one undo step each. Only the Step Input bar and the sequencer's cursor watch
// `StepInputBox`, so a press never redraws an editor or the Tracks area.

/// The cursor, the step size and the entries Delete can take back.
final class StepInputBox: ObservableObject {
    @Published var size: StepSize = StepSize(rawValue: UserDefaults.standard.string(forKey: StepSize.storageKey) ?? "") ?? .standard {
        didSet { UserDefaults.standard.set(size.rawValue, forKey: StepSize.storageKey) }
    }
    @Published var cursor = StepCursor()
    /// Where the cursor was last used (the bar's readout, the sequencer's cursor column).
    @Published var target: StepTarget? = nil
    /// Delete takes these back, newest last.
    var entries: [StepEntry] = []
    /// The playhead reading at the last entry and where the entry moved it (StepInput.playheadMovedByHand).
    var seenPlayhead: Double? = nil
    var located: Double? = nil
    var pedalDown = false

    func reset() {
        cursor = StepCursor()
        target = nil
        entries = []
        seenPlayhead = nil
        located = nil
        pedalDown = false
    }
}

extension Session {
    // MARK: On / off

    func toggleStepInput() { setStepInput(!stepInputOn) }

    func setStepInput(_ on: Bool) {
        guard on != stepInputOn else { return }
        stepInputOn = on
        stepInput.reset()
        engine.midiInput.setStepTapNative(on || stepSeq.liveRecord || stepSeq.learn != .off ? { [weak self] event in self?.stepEvent(event: event) } : nil)
        markStepNotesCaptured()
        guard on else { flash("STEP INPUT OFF"); return }
        // Nothing to enter into yet: the selected MIDI track's piano roll opens.
        if currentStepTarget() == nil, let id = selectedChannelID, project.track(id)?.kind == .midi { showEditor() }
        if let t = currentStepTarget() {
            syncStepCursor(to: t)
            flash("STEP INPUT ON · \(stepInput.size.label)")
        } else {
            flash("STEP INPUT ON · OPEN THE PIANO ROLL OR STEP SEQUENCER")
        }
    }

    func setStepSize(_ size: StepSize) {
        guard stepInput.size != size else { return }
        stepInput.size = size
    }

    // MARK: Where entries go

    /// The showing Step Sequencer (its selected lane, else its first), else the open piano roll's
    /// MIDI track. nil = nowhere to enter.
    func currentStepTarget() -> StepTarget? {
        if !popUpsHidden, let main = floatingSequencerID, project.track(main)?.sequencer != nil {
            let rows = project.sequencerRows(main)
            guard let row = rows.first(where: { $0.id == selectedChannelID }) ?? rows.first else { return nil }
            return .sequencer(mainID: main, rowID: row.id)
        }
        if editorOpen, let id = selectedChannelID, project.track(id)?.kind == .midi { return .roll(trackID: id) }
        return nil
    }

    /// Step Input's bar shows in this editor.
    func stepInputShows(_ target: StepTarget) -> Bool {
        guard stepInputOn, let now = currentStepTarget() else { return false }
        return now.sharesCursor(with: target)
    }

    var stepEntryOpen: Bool { StepInput.entryOpen(playing: engine.publishedTransport.playing, recording: takeInProgress) }

    /// The cursor follows the target: a new roll track starts at the playhead (on the step grid),
    /// a new sequencer at step 1; a playhead moved by hand since the last entry takes the cursor.
    private func syncStepCursor(to target: StepTarget) {
        let box = stepInput
        let playhead = playheadBeats
        switch target {
        case .roll:
            let moved = StepInput.playheadMovedByHand(now: playhead, seen: box.seenPlayhead, located: box.located)
            if !target.sharesCursor(with: box.target) || (moved && box.cursor.held.isEmpty) {
                box.cursor.jump(to: StepInput.snapped(playhead, size: box.size))
                box.located = nil
                box.seenPlayhead = playhead
            }
        case .sequencer(let main, let row):
            if !target.sharesCursor(with: box.target) { box.cursor.jump(to: 0) }
            // The keys play the lane they enter into.
            if selectedChannelID != row, project.track(main) != nil { select(row) }
        }
        if box.target != target { box.target = target }
    }

    // MARK: Events (main thread)

    func stepEvent(status: UInt8, data1: UInt8, data2: UInt8) {
        stepEvent(event: AUv3Unit.MIDIEventBytes(sampleOffset: 0, length: 3, b0: status, b1: data1, b2: data2))
    }

    func stepEvent(event: AUv3Unit.MIDIEventBytes) {
        let (status, data1, data2) = (event.b0, event.b1, event.b2)
        // The Step Sequencer's live pattern recording and LEARN take keys first.
        if sequencerLiveEvent(status: status, data1: data1, data2: data2, event: event) && !stepInputOn { return }
        guard stepInputOn else { return }
        switch StepInput.event(status: status, data1: data1, data2: data2) {
        case .noteOn(let pitch, let velocity):
            stepNoteOn(pitch, velocity: velocity, native: event.ump)
        case .noteOff(let pitch):
            stepInput.cursor.release(pitch)
            markStepNotesCaptured()
        case .pedal(let down):
            if down && !stepInput.pedalDown { stepInputMove(1) }
            stepInput.pedalDown = down
        case .other:
            break
        }
    }

    private func stepNoteOn(_ pitch: Int, velocity: Int, native: UMPVoice? = nil) {
        guard let target = currentStepTarget() else { flash("STEP INPUT · OPEN THE PIANO ROLL OR STEP SEQUENCER"); return }
        // The Step Sequencer takes steps playing or stopped; the piano roll only while stopped.
        if case .roll = target, !stepEntryOpen { return }
        syncStepCursor(to: target)
        switch target {
        case .roll(let trackID): enterRollStep(pitch, velocity: velocity, trackID: trackID, native: native)
        case .sequencer(let mainID, let rowID): enterSequencerStep(pitch, velocity: velocity, mainID: mainID, rowID: rowID, native: native)
        }
    }

    // MARK: Piano roll

    private func enterRollStep(_ pitch: Int, velocity: Int, trackID: UUID, native: UMPVoice? = nil) {
        guard let t = project.track(trackID), !frozenRefuses(channel: trackID, .regions) else { return }
        let box = stepInput
        let size = box.size.beats
        let joined = rollJoinMembers(trackID)
        let at = box.cursor.press(pitch, advance: size, wrap: nil)
        let chord = box.cursor.inChord
        let bar = beatsPerBar

        // The clip: one of the picked clips (joined roll), else the one under the cursor, else a
        // clip ending just before it (it grows), else a new one at the cursor's bar.
        var newRegion: Region? = nil
        let regionID: UUID
        if let joined {
            guard let m = joined.first(where: { at >= $0.startBeats - StepInput.eps && at < $0.endBeats - StepInput.eps }) else {
                flash("STEP INPUT · MOVE THE PLAYHEAD INTO A PICKED CLIP"); return
            }
            regionID = m.id
        } else {
            let clips = t.regions.filter { $0.kind == .midi }.map { (id: $0.id, start: $0.startBeats, end: $0.endBeats) }
            switch StepInput.regionPick(clips, at: at, beatsPerBar: bar, preferred: selectedRegionID) {
            case .existing(let id), .grow(let id):
                regionID = id
            case .new(let start):
                let r = Region(kind: .midi, name: t.name, startBeats: start, lengthBeats: bar, looped: true)
                newRegion = r
                regionID = r.id
            }
        }
        guard let region = newRegion ?? t.region(regionID) else { return }
        let content = StepInput.contentBeat(at, regionStart: region.startBeats, offset: region.offsetBeats)
        var note = MidiNote(pitch: max(0, min(127, pitch)), startBeats: content, lengthBeats: size, velocity: max(1, min(127, velocity)))
        // Scale Lock fits it like a drawn note (a new clip simply has no notes to weigh yet).
        note.pitch = scaleLockPitch(note.pitch, startBeats: content, lengthBeats: size, regionID: regionID, trackID: trackID)
        note.setRecordedVoice(on: native?.withPitch(UInt8(note.pitch)), off: native?.withPitch(UInt8(note.pitch)).noteOff())
        let entered = note
        edit("Step Input") { p in
            if let newRegion { p.update(trackID) { $0.regions.append(newRegion) } }
            p.update(trackID) { tr in
                tr.update(region: regionID) { r in
                    let g = StepInput.grown(start: r.startBeats, length: r.lengthBeats, offset: r.offsetBeats, loopLength: r.loopLengthBeats,
                                            looped: r.looped, noteEnd: at + size, beatsPerBar: bar)
                    r.lengthBeats = g.length
                    r.loopLengthBeats = g.loopLength
                    r.notes.append(entered)
                }
            }
        }
        if joined == nil { selectedRegionID = regionID }
        if let end = project.track(trackID)?.region(regionID)?.endBeats { growSong(to: end) }
        selectedNoteIDs = chord ? selectedNoteIDs.union([entered.id]) : [entered.id]
        record(StepEntry(target: .roll(trackID: trackID), at: at, noteIDs: [entered.id]), chord: chord)
        locateStepCursor()
    }

    /// The playhead shows the roll's cursor.
    private func locateStepCursor() {
        let box = stepInput
        box.seenPlayhead = playheadBeats
        box.located = box.cursor.position
        locate(beats: box.cursor.position)
    }

    // MARK: Step Sequencer

    private func enterSequencerStep(_ pitch: Int, velocity: Int, mainID: UUID, rowID: UUID, native: UMPVoice? = nil) {
        guard let s = project.track(mainID)?.sequencer else { return }
        let box = stepInput
        let advance = Double(box.size.sequencerSteps(stepBeats: s.playedStepBeats))
        let at = box.cursor.press(pitch, advance: advance, wrap: Double(s.steps))
        let chord = box.cursor.inChord
        let step = Int((at + StepInput.eps).rounded(.down))
        guard let id = enterSequencerStep(mainID: mainID, rowID: rowID, step: step, pitch: pitch, velocity: velocity, adding: chord, native: native) else { return }
        record(StepEntry(target: .sequencer(mainID: mainID, rowID: rowID), at: Double(step), noteIDs: [id]), chord: chord)
    }

    // MARK: Rest, back, take back

    /// REST (+) / BACK (−): the cursor moves `steps` steps without entering anything.
    func stepInputMove(_ steps: Int) {
        guard stepInputOn else { return }
        guard let target = currentStepTarget() else { flash("STEP INPUT · OPEN THE PIANO ROLL OR STEP SEQUENCER"); return }
        syncStepCursor(to: target)
        let box = stepInput
        switch target {
        case .roll:
            box.cursor.move(by: Double(steps) * box.size.beats, wrap: nil)
            locateStepCursor()
        case .sequencer(let mainID, _):
            guard let s = project.track(mainID)?.sequencer else { return }
            box.cursor.move(by: Double(steps * box.size.sequencerSteps(stepBeats: s.playedStepBeats)), wrap: Double(s.steps))
        }
    }

    /// Delete while Step Input is on: the last entry (a whole chord) leaves the song again and the
    /// cursor goes back to where it went in. False when there is nothing to take back here.
    @discardableResult
    func stepInputDeleteLast() -> Bool {
        guard stepInputOn, let target = currentStepTarget() else { return false }
        let box = stepInput
        guard let last = box.entries.last, last.target.sharesCursor(with: target) else { return false }
        box.entries.removeLast()
        let ids = Set(last.noteIDs)
        switch last.target {
        case .roll(let trackID):
            edit("Delete Step") { p in
                p.update(trackID) { t in
                    for r in t.regions where r.kind == .midi && r.notes.contains(where: { ids.contains($0.id) }) {
                        t.update(region: r.id) { $0.notes.removeAll { ids.contains($0.id) } }
                    }
                }
            }
            selectedNoteIDs.subtract(ids)
            box.cursor.jump(to: last.at)
            box.target = last.target
            locateStepCursor()
        case .sequencer(let mainID, let rowID):
            removeSequencerNotes(mainID: mainID, rowID: rowID, ids: ids)
            box.cursor.jump(to: last.at)
            box.target = last.target
        }
        return true
    }

    private func record(_ entry: StepEntry, chord: Bool) {
        let box = stepInput
        if chord, var last = box.entries.last, last.target == entry.target, abs(last.at - entry.at) < StepInput.eps {
            last.noteIDs += entry.noteIDs
            box.entries[box.entries.count - 1] = last
        } else {
            box.entries.append(entry)
            if box.entries.count > StepInput.historyLimit { box.entries.removeFirst(box.entries.count - StepInput.historyLimit) }
        }
        markStepNotesCaptured()
    }

    /// Notes played to enter steps are already in the song: Capture never offers them again. The
    /// audio thread writes them into the history a block later, so this runs a moment after.
    private func markStepNotesCaptured() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            guard let self else { return }
            for (_, ring) in self.engine.flashbackMIDI { ring.markAllCaptured() }
        }
    }
}
