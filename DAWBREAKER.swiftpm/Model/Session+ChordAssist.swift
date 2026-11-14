// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Combine
import Foundation

// MARK: - Chord Assist: the piano roll's Next Chord bubble, session side
//
// The theory is pure (Model/ChordAssistTheory.swift, Model/ChordAssistSuggest.swift); this file
// runs it and acts on the answer:
//   • `ChordAssistLive` is the bubble's own box (the rest of the app never redraws for it). It asks
//     for an analysis when the region's notes, the key, Scale Lock, the insertion point or the
//     settings change, never during a drag (the bubble waits for the edit to end), debounced, on a
//     background queue, with each chord's reading cached by its notes, so an edit re-reads only
//     the chord it touched. Nothing here goes near the audio thread.
//   • Audition: a held suggestion plays through the track's own instrument on the piano roll's
//     audition path (`auditionNoteOn` / `Off`, like a tapped note); release, cancel, closing the
//     bubble or a 4 s safety stop always send the note-offs.
//   • Insert: the chosen chord's voicing as ordinary MIDI notes in the region, at the next slot on
//     the snap, one undo step ("Add Chord"); a region too short grows to hold it (a looped region
//     doesn't: it says so). The new notes are selected and the suggestions move on.

final class ChordAssistLive: ObservableObject {
    /// The latest answer and the region it is for.
    @Published private(set) var result: ChordSuggestionSet? = nil
    @Published private(set) var resultRegionID: UUID? = nil
    /// The bubble is open (the sparkle is the closed state).
    @Published var expanded = false
    /// Insertion point picked by a long press on empty grid (content beats); nil = after the last chord.
    @Published var anchor: Double? = nil
    /// Which voicing (ChordSuggestion.voicings) the bubble plays and inserts.
    @Published var voicingStep = 0
    @Published var showInfo = false
    /// The suggestion held down (green while held); nil = the lead is the selected one.
    @Published var pressed: Int? = nil

    /// A press shorter than this is a tap (insert); longer is an audition only.
    static let tapSeconds = 0.35
    /// An audition never sounds longer than this, whatever happens to the press.
    static let maxAuditionSeconds = 4.0
    /// Debounce before an analysis: longer for bigger regions, so even a 2,500-note region costs
    /// well under 2 % of a core at the fastest rate edits can ask.
    static func debounce(noteCount: Int) -> Double { 0.15 + Double(noteCount) / 4000 }

    struct Inputs: Equatable {
        var regionID: UUID
        var notes: [MidiNote]
        var key: MusicalKey
        var options: ChordAssistOptions
        var anchor: Double?
        var snap: Double
        var beatsPerBar: Double
        var contentStart: Double
    }

    private var asked: Inputs? = nil
    private var generation = 0
    private var pending: DispatchWorkItem? = nil
    private let queue = DispatchQueue(label: "DAWBREAKER.ChordAssist", qos: .userInitiated)
    /// Chord reading per cluster fingerprint. Only touched on `queue`.
    private var cache: [Int: RecognizedChord] = [:]

    /// The audition sounding now, the track it plays on and its safety-stop token (main thread).
    let audition = NoteAudition()
    var auditionTrack: UUID? = nil
    var auditionToken = 0

    /// Asks for an analysis of these inputs (repeats are ignored). The first for a region runs at
    /// once; changes after it wait for the debounce, and only the newest answer is kept.
    func request(_ inputs: Inputs) {
        guard inputs != asked else { return }
        let first = inputs.regionID != resultRegionID || result == nil
        asked = inputs
        pending?.cancel()
        generation += 1
        let gen = generation
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.queue.async {
                let answer = self.analyse(inputs)
                DispatchQueue.main.async {
                    guard gen == self.generation else { return }
                    self.result = answer
                    self.resultRegionID = inputs.regionID
                }
            }
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (first ? 0 : Self.debounce(noteCount: inputs.notes.count)), execute: work)
    }

    /// The same analysis at once, on the caller's thread (self-tests).
    func runNow(_ inputs: Inputs) {
        pending?.cancel()
        generation += 1
        asked = inputs
        let answer = queue.sync { analyse(inputs) }
        result = answer
        resultRegionID = inputs.regionID
    }

    /// Runs on `queue`.
    private func analyse(_ i: Inputs) -> ChordSuggestionSet {
        if cache.count > 4096 { cache.removeAll(keepingCapacity: true) }
        return NextChord.suggest(notes: i.notes, projectKey: i.key, options: i.options, insertAt: i.anchor, snap: i.snap,
                                 beatsPerBar: i.beatsPerBar, contentStart: i.contentStart) { [self] cluster in
            let f = ChordGrouping.fingerprint(cluster)
            if let hit = cache[f] { return hit }
            let r = ChordGrouping.recognize(cluster)
            if let r { cache[f] = r }
            return r
        }
    }

    /// Forget the answer (another region, or Chord Assist switched off).
    func reset() {
        pending?.cancel()
        generation += 1
        asked = nil
        if result != nil { result = nil }
        if resultRegionID != nil { resultRegionID = nil }
    }
}

extension Session {
    var chordAssistOptions: ChordAssistOptions { AppSettings.shared.chordAssist }

    /// The bubble's suggestions for `region` (content beats), `snap` the roll's snap in beats.
    func chordAssistRefresh(region: Region, snap: Double) {
        let o = chordAssistOptions
        guard o.enabled else { chordAssist.reset(); return }
        chordAssist.request(ChordAssistLive.Inputs(regionID: region.id, notes: region.notes, key: project.key, options: o,
                                                   anchor: chordAssist.anchor, snap: snap, beatsPerBar: beatsPerBar,
                                                   contentStart: region.offsetBeats))
    }

    /// The same, answered at once (self-tests).
    func chordAssistRefreshNow(region: Region, snap: Double) {
        chordAssist.runNow(ChordAssistLive.Inputs(regionID: region.id, notes: region.notes, key: project.key, options: chordAssistOptions,
                                                  anchor: chordAssist.anchor, snap: snap, beatsPerBar: beatsPerBar,
                                                  contentStart: region.offsetBeats))
    }

    /// Opens the bubble; `contentBeat` = an insertion point picked on the grid (nil: after the last chord).
    func chordAssistOpen(at contentBeat: Double? = nil) {
        guard chordAssistOptions.enabled else { return }
        chordAssist.anchor = contentBeat
        chordAssist.voicingStep = 0
        chordAssist.pressed = nil
        chordAssist.expanded = true
    }

    /// Closes the bubble back to the sparkle (any audition stops).
    func chordAssistClose() {
        chordAssistAuditionStop()
        let a = chordAssist
        if a.expanded { a.expanded = false }
        if a.anchor != nil { a.anchor = nil }
        if a.showInfo { a.showInfo = false }
        if a.pressed != nil { a.pressed = nil }
    }

    /// The next voicing of the suggestions (root position, inversions, open), heard on the
    /// selected one.
    func chordAssistCycleVoicing(trackID: UUID) {
        chordAssist.voicingStep += 1
        let i = chordAssist.pressed ?? 0
        chordAssistAuditionStart(i, trackID: trackID)
        let token = chordAssist.auditionToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self, self.chordAssist.auditionToken == token else { return }
            self.chordAssistAuditionStop()
        }
    }

    // MARK: Audition

    /// A suggestion pressed: it plays (Audition on) until `chordAssistAuditionStop`.
    func chordAssistAuditionStart(_ index: Int, trackID: UUID) {
        chordAssistAuditionStop()
        guard chordAssistOptions.audition, let set = chordAssist.result, set.suggestions.indices.contains(index),
              let v = set.suggestions[index].voicing(chordAssist.voicingStep) else { return }
        let vel = noteVelocity
        chordAssist.auditionTrack = trackID
        chordAssist.audition.play(v.pitches.map { (pitch: $0, velocity: vel) },
                                  on: { self.auditionNoteOn($0, velocity: $1, trackID: trackID) },
                                  off: { self.auditionNoteOff($0, trackID: trackID) })
        chordAssist.auditionToken += 1
        let token = chordAssist.auditionToken
        DispatchQueue.main.asyncAfter(deadline: .now() + ChordAssistLive.maxAuditionSeconds) { [weak self] in
            guard let self, self.chordAssist.auditionToken == token else { return }
            self.chordAssistAuditionStop()
        }
    }

    /// Every auditioned note stops (always safe to call).
    func chordAssistAuditionStop() {
        let a = chordAssist
        a.auditionToken += 1
        guard let t = a.auditionTrack else { a.audition.stop { _ in }; return }
        a.audition.stop { self.auditionNoteOff($0, trackID: t) }
        a.auditionTrack = nil
    }

    // MARK: Insert

    /// The notes suggestion `index` puts down (content beats), or nil.
    func chordAssistNotes(_ index: Int) -> [MidiNote]? {
        guard let set = chordAssist.result, set.suggestions.indices.contains(index),
              let v = set.suggestions[index].voicing(chordAssist.voicingStep) else { return nil }
        let vel = noteVelocity
        let notes = v.pitches.filter { (0...127).contains($0) }
            .map { MidiNote(pitch: $0, startBeats: set.start, lengthBeats: set.length, velocity: vel) }
        return notes.isEmpty ? nil : notes
    }

    /// Puts suggestion `index` into the region as ordinary notes: one undo step, selected, heard
    /// (while stopped), and the suggestions move on to the next chord.
    func chordAssistInsert(_ index: Int, trackID: UUID, regionID: UUID) {
        guard chordAssist.resultRegionID == regionID, let notes = chordAssistNotes(index),
              let region = rollRegion(regionID, trackID: trackID), let first = notes.first else { return }
        let end = first.startBeats + first.lengthBeats
        if end > region.offsetBeats + region.lengthBeats + 1e-9 && region.looped {
            flash("NO ROOM FOR THE CHORD IN THIS LOOPED REGION")
            return
        }
        chordAssistAuditionStop()
        edit("Add Chord") { p in
            updateRollRegion(&p, regionID: regionID, trackID: trackID) { r in
                r.notes.append(contentsOf: notes)
                // A chord past the clip's end lengthens it (one clip; picked clips keep their bounds).
                if end > r.offsetBeats + r.lengthBeats { r.lengthBeats = end - r.offsetBeats }
            }
        }
        guard rollRegion(regionID, trackID: trackID)?.notes.contains(where: { $0.id == first.id }) == true else { return }
        selectedNoteIDs = Set(notes.map(\.id))
        if chordAssistOptions.audition {
            auditionAdded(notes.map { (pitch: $0.pitch, velocity: $0.velocity) }, trackID: trackID, seconds: 0.45)
        }
        let a = chordAssist
        a.anchor = nil
        a.voicingStep = 0
        a.pressed = nil
    }
}
