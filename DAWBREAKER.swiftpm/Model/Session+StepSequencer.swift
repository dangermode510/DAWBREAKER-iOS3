// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Step Sequencer: edit modes, rows, pattern settings, automation rows, recording
//
// The app side of Model/StepSequencerRows.swift. Every edit here is one undo step (a drag lands as
// one when it ends, `commitSequencerGesture`), changes only the sequencer it names and the lane it
// names, and is saved with the song.
//
//   Playing       a lane plays through `StepRender` once it uses anything beyond the plain looping
//                 pattern (`BeatGrid.needsRender`): its own length / loop / rate / direction, skips,
//                 conditions, channels, octaves, or the pattern's rate, direction, legato, transpose,
//                 chords, automation rows. The render is a region on the lane's own track, so the
//                 lane's sound, mixer channel and plug-ins are its own and nothing leaks to another
//                 lane. Built on the main thread when something changes, cached per lane.
//   Automation    a row bound to a lane: a controller row writes controller changes into that lane's
//                 played region; a parameter row stands in for that track's own lane of the same
//                 target while the steps play (`Project.playedAutomation`).
//   Recording     LIVE REC (toolbar) while playing: notes played on any MIDI keyboard or the typing
//                 keys land in the selected lane at the nearest step (Quantize on) or with their
//                 offset, with their velocity and length; a pitch the lane doesn't play adds a
//                 lane for it when LEARN is on. STEP INPUT (Capture key menu) enters steps playing or
//                 stopped. RECORD (the transport, `recordSequencerPatterns`) prints the playing
//                 lanes into the arrangement; nothing else ever prints MIDI.

/// The window's state that is not the song (edit mode, selection, clipboard, learn, live record).
/// Never saved, never undone.
final class StepSeqState: ObservableObject {
    /// The picked steps (lane → steps) for multi-step edits, copy and paste.
    @Published var selection: [UUID: Set<Int>] = [:]
    @Published var inspector: StepInspectorTab = .pattern
    /// LEARN: incoming notes add lanes for pitches no lane plays (Learn Add), or reassign the
    /// selected lane's note (Learn Assign); parameter moves add automation rows.
    @Published var learn: StepLearn = .off
    @Published var liveRecord = false
    @Published var quantizeRecording = true
    /// Every step in a lane shows its value while editing, the selected lane only, or all lanes.
    @Published var valueVisibility: StepValueVisibility = .selectedRow
    /// The velocity lane draws over unlit steps too (their velocity for when they light).
    @Published var velocityInactive = false
    /// MIDI OUT: hear a step as it's edited.
    @Published var auditionEdits = true
    /// Bigger keys for the lanes (vertical auto zoom off) or the fitted height.
    @Published var laneHeightScale: Double = 1
    /// The Pattern / Row / Step inspector at the window's right edge.
    @Published var inspectorShown = false
    /// How far each lane has been rotated in each mode since the window opened ("lane id/mode"; the ↻ chip's count, + = right).
    @Published var rotations: [String: Int] = [:]
    /// The single shared step-value editor, docked below the lanes. Its mode is independent of
    /// the upper grid, which always displays the rhythm while editing values.
    @Published var sharedEditMode: StepEditMode = .velocity
    @Published var velocityOpen = true
    var clipboard: StepEdit.Clip? = nil
    var rowSettingsClipboard: BeatRowSettings? = nil
    /// A copied page: each lane's 16 steps.
    var pageClipboard: [UUID: StepEdit.Clip] = [:]
    /// Live recording: held notes (pitch → song beat they started, velocity).
    var held: [UInt32: (beat: Double, velocity: Int, voice: UMPVoice?)] = [:]

    /// Steps picked on a lane: a run that touches the picked steps grows them; anything else
    /// (another lane, steps apart) starts a new pick.
    func pick(_ rowID: UUID, _ steps: [Int]) {
        guard !steps.isEmpty else { return }
        let now = selection[rowID] ?? []
        let touches = steps.contains { i in now.contains(i) || now.contains(i - 1) || now.contains(i + 1) }
        let next = touches && selection.count == 1 ? now.union(steps) : Set(steps)
        if selection != [rowID: next] { selection = [rowID: next] }
    }

    /// The picked steps of a lane, in order.
    func picked(_ rowID: UUID) -> [Int] { (selection[rowID] ?? []).sorted() }
}

enum StepInspectorTab: String, CaseIterable { case pattern, row, step }
enum StepLearn: String, CaseIterable { case off, add, assign }
enum StepValueVisibility: String, CaseIterable { case editing, selectedRow, allRows }

/// How rows sort.
enum StepRowSort: String, CaseIterable { case kind, note, name, track }

/// Main-thread cache of each lane's rendered region (the inputs it was built from, compared whole).
final class StepRenderCache: @unchecked Sendable {
    static let shared = StepRenderCache()
    private let lock = NSLock()
    private struct Entry {
        var notes: [MidiNote]; var lane: BeatLane?; var settings: BeatSequencer; var autoRows: [BeatAutoRow]
        var start: Double; var end: Double; var harmony: StepHarmony?; var keyShift: Int; var region: Region
    }
    private var store: [UUID: Entry] = [:]

    func region(id: UUID, name: String, notes: [MidiNote], lane: BeatLane?, settings: BeatSequencer, autoRows: [BeatAutoRow],
                start: Double, end: Double, harmony: StepHarmony?, keyShift: Int) -> Region {
        lock.lock()
        if let e = store[id], e.start == start, e.end == end, e.keyShift == keyShift, e.settings == settings, e.lane == lane,
           e.harmony == harmony, e.autoRows == autoRows, e.notes == notes {
            lock.unlock()
            var r = e.region
            r.name = name
            return r
        }
        lock.unlock()
        let seed = StepRender.seed(id)
        let r = BeatGrid.renderedRegion(id: id, name: name, notes: notes, lane: lane, settings: settings, autoRows: autoRows,
                                        start: start, end: end, harmony: harmony, keyShift: keyShift, seed: seed)
        lock.lock()
        store[id] = Entry(notes: notes, lane: lane, settings: settings, autoRows: autoRows, start: start, end: end,
                          harmony: harmony, keyShift: keyShift, region: r)
        lock.unlock()
        return r
    }
}

extension AutomationTarget {
    /// The stable text an automation row keeps its target by (its saved form).
    var stepKey: String { (try? JSONEncoder().encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? "" }
    init?(stepKey: String) {
        guard let d = stepKey.data(using: .utf8), let t = try? JSONDecoder().decode(AutomationTarget.self, from: d) else { return nil }
        self = t
    }
}

extension Project {
    /// The steps a lane's row runs over (its own length, else the pattern's; never fewer).
    static func rowSteps(_ lane: BeatLane?, _ s: BeatSequencer) -> Int { max(s.steps, lane?.row?.length ?? 0) }

    /// What a sequencer's pitched rows read: its key and scale, and its chords (Chord Track or a track's chords).
    func stepHarmony(_ s: BeatSequencer) -> StepHarmony {
        let root = s.keyRoot ?? key.root
        let scale = s.scaleID.map { MusicScale.named($0) } ?? key.scale
        var chords: [StepHarmony.Chord] = []
        switch s.chordSource ?? .off {
        case .off: break
        case .chordTrack:
            chords = chordTrack.compactMap { e in e.shape.map { StepHarmony.Chord(beat: e.beat, root: e.root, classes: $0.classes) } }
        case .track(let id):
            for r in track(id)?.regions ?? [] where r.kind == .midi && !r.muted {
                for c in ChordGrouping.read(r.notes).chords {
                    let at = r.startBeats + c.start - r.offsetBeats
                    guard at >= r.startBeats - 1e-9, at < r.endBeats else { continue }
                    chords.append(StepHarmony.Chord(beat: at, root: c.chord.root, classes: c.chord.shape.classes))
                }
            }
            chords.sort { $0.beat < $1.beat }
        }
        return StepHarmony(chords: chords, keyRoot: root, scaleMask: scale.mask(root: root))
    }

    /// Semitones melodic rows move to follow the song's key (0 when the pattern has no key of its
    /// own, or Follow Key is off): the nearest way, −6 … +5.
    func stepKeyShift(_ s: BeatSequencer) -> Int {
        guard let own = s.keyRoot, s.followKey != false else { return 0 }
        let d = ((key.root - own) % 12 + 12) % 12
        return d > 5 ? d - 12 : d
    }

    /// A lane's live pattern as it plays: the plain looping region, or `StepRender`'s region.
    func sequencerAudition(_ t: Track, settings s: BeatSequencer, start: Double, end: Double) -> Region {
        let notes = Project.lanePattern(t, settings: s)
        guard BeatGrid.needsRender(t.seqLane, settings: s) else {
            return BeatGrid.auditionRegion(id: t.id, name: t.name, notes: notes, settings: s, start: start, end: end)
        }
        let autos = (s.autoRows ?? []).filter { $0.trackID == t.id && $0.target.isController }
        return StepRenderCache.shared.region(id: t.id, name: t.name, notes: notes, lane: t.seqLane, settings: s, autoRows: autos,
                                             start: start, end: end, harmony: stepHarmony(s), keyShift: stepKeyShift(s))
    }

    /// A track's automation as it plays: its own lanes, with a sequencer automation row standing in
    /// for the lane of the same target while its sequencer's steps play (only that track's).
    func playedAutomation(_ t: Track) -> [AutomationLane] {
        guard let mainID = sequencerMainID(for: t.id), let s = track(mainID)?.sequencer,
              let rows = s.autoRows?.filter({ $0.on && $0.trackID == t.id }), !rows.isEmpty, sequencerOn(mainID) else { return t.automation }
        if mainID != t.id {
            guard BeatGrid.lanePlaysSteps(playingLane(t), regions: t.regions, mode: laneMode(mainID)) else { return t.automation }
        }
        let span = BeatGrid.auditionSpan(cycleOn: transport.loopEnabled, cycleStart: transport.loopStartBeats,
                                         cycleEnd: transport.loopEndBeats, songEnd: songEndBeats)
        var lanes = t.automation
        for rendered in renderedSequencerParameters(settings: s, rows: rows, start: span.start, end: span.end) {
            lanes.removeAll { $0.target == rendered.target }
            lanes.append(rendered)
        }
        return lanes
    }

    /// The same parameter lane renderer is used by live playback and Record.
    /// Last enabled row for the same target wins, just as live playback did.
    func renderedSequencerParameters(settings s: BeatSequencer, rows: [BeatAutoRow],
                                     start: Double, end: Double) -> [AutomationLane] {
        let ps = BeatGrid.renderSettings(s, keyShift: stepKeyShift(s))
        var lanes: [AutomationLane] = []
        for a in rows where a.on {
            guard case .parameter(let key, _, let low, let high) = a.target,
                  let target = AutomationTarget(stepKey: key), low.isFinite, high.isFinite else { continue }
            let pts = StepRender.automation(a, rowSteps: s.steps, pattern: ps, length: end - start,
                                            seed: StepRender.seed(a.id))
            guard !pts.isEmpty else { continue }
            lanes.removeAll { $0.target == target }
            lanes.append(AutomationLane(target: target, points: pts.map {
                AutomationPoint(beat: start + $0.beat, value: low + $0.value * (high - low))
            }))
        }
        return lanes
    }

    /// The steps a lane's mode shows (nil where a step has no value).
    func stepValues(_ rowID: UUID, mode: StepEditMode) -> [Int?] {
        guard let t = track(rowID), let mainID = t.stackParentID, let s = track(mainID)?.sequencer else { return [] }
        let lane = t.seqLane
        return StepEdit.values(mode, notes: Project.lanePattern(t, settings: s), meta: lane?.meta ?? [:], row: lane?.row ?? BeatRowSettings(),
                               count: BeatSequencer.maxSteps, patternSteps: s.steps)
    }
}

extension Session {
    // MARK: Lane edits (notes, meta and row together)

    /// One lane's notes, meta and row changed together. `live`: a drag in progress.
    func changeStepLane(mainID: UUID, rowID: UUID, label: String, live: Bool = false,
                        _ change: @escaping (_ notes: [MidiNote], _ lane: BeatLane, _ home: Int, _ s: BeatSequencer) -> (notes: [MidiNote], lane: BeatLane)) {
        guard let s = project.track(mainID)?.sequencer, project.track(rowID) != nil else { return }
        let apply: (inout Project) -> Void = { p in
            p.update(rowID) { t in
                let notes = Project.lanePattern(t, settings: s)
                let home = BeatGrid.lanePitch(notes, home: Session.laneRoot(t))
                let r = change(notes, t.seqLane ?? BeatLane(), home, s)
                var lane = r.lane
                if let m = lane.meta, m.isEmpty { lane.meta = nil }
                if let row = lane.row, row.isDefault { lane.row = nil }
                let oldIDs = Set(notes.map(\.id))
                var edited = r.notes
                for i in edited.indices where !oldIDs.contains(edited[i].id) { edited[i].useNativeDefault() }
                lane.pattern = BeatGrid.trimmed(edited, count: Project.rowSteps(lane, s))
                t.seqLane = lane
            }
        }
        if live { liveEdit(apply) } else { edit(label, apply) }
    }

    /// Steps take values in `mode` (step → raw value): taps, drags, ramps, numeric entry.
    /// MONO (pattern): lighting a step on a pitched row clears that step on the other pitched rows.
    func setStepValues(mainID: UUID, rowID: UUID, mode: StepEditMode, _ values: [Int: Int], live: Bool = false) {
        guard !values.isEmpty, let s = project.track(mainID)?.sequencer else { return }
        let velocity = noteVelocity
        changeStepLane(mainID: mainID, rowID: rowID, label: mode.title, live: live) { notes, lane, home, s in
            let r = StepEdit.setMany(mode, values, notes: notes, meta: lane.meta ?? [:], row: lane.row ?? BeatRowSettings(),
                                     count: Project.rowSteps(lane, s), pitch: home, velocity: velocity)
            var l = lane
            l.meta = r.meta
            l.row = r.row
            return (r.notes, l)
        }
        if mode == .onOff, s.mono == true, project.track(rowID)?.seqLane?.row?.rowKind.pitched == true {
            let lit = values.filter { $0.value != 0 }.map(\.key)
            for other in project.sequencerRows(mainID) where other.id != rowID && other.seqLane?.row?.rowKind.pitched == true && !lit.isEmpty {
                var clear: [Int: Int] = [:]
                for i in lit { clear[i] = 0 }
                changeStepLane(mainID: mainID, rowID: other.id, label: "Mono", live: live) { notes, lane, home, s in
                    let r = StepEdit.setMany(.onOff, clear, notes: notes, meta: lane.meta ?? [:], row: lane.row ?? BeatRowSettings(),
                                             count: Project.rowSteps(lane, s), pitch: home, velocity: velocity)
                    return (r.notes, lane)
                }
            }
        }
    }

    /// The picked steps move by `delta` in `mode` (mixed values keep their differences).
    func nudgeSteps(mainID: UUID, rowID: UUID, mode: StepEditMode, steps: [Int], by delta: Int) {
        let velocity = noteVelocity
        changeStepLane(mainID: mainID, rowID: rowID, label: "\(mode.title) \(delta > 0 ? "up" : "down")") { notes, lane, home, s in
            let r = StepEdit.nudged(mode, steps: steps, by: delta, notes: notes, meta: lane.meta ?? [:], row: lane.row ?? BeatRowSettings(),
                                    count: Project.rowSteps(lane, s), pitch: home, velocity: velocity)
            var l = lane; l.meta = r.meta; l.row = r.row
            return (r.notes, l)
        }
    }

    /// Reset `mode` on steps (all the row's steps when `steps` is nil): its neutral value.
    func resetSteps(mainID: UUID, rowID: UUID, mode: StepEditMode, steps: [Int]? = nil) {
        changeStepLane(mainID: mainID, rowID: rowID, label: "Reset \(mode.title)") { notes, lane, home, s in
            let n = Project.rowSteps(lane, s)
            let r = StepEdit.reset(mode, steps: steps ?? Array(0..<n), notes: notes, meta: lane.meta ?? [:], row: lane.row ?? BeatRowSettings(),
                                   count: n, pitch: home)
            var l = lane; l.meta = r.meta; l.row = r.row
            return (r.notes, l)
        }
    }

    /// Note-repeat shape for steps: the ramp's end level, curve and timing (nil keeps a value).
    func setRepeatShape(mainID: UUID, rowID: UUID, steps: [Int], end: Double?, curve: Double?, timing: Double?) {
        changeStepLane(mainID: mainID, rowID: rowID, label: "Repeat shape") { notes, lane, _, s in
            var meta = lane.meta ?? [:]
            var out = notes
            let n = Project.rowSteps(lane, s)
            for i in steps {
                var m = meta[i] ?? BeatStepMeta()
                if let end { m.repeatEnd = abs(end - 1) < 1e-6 ? nil : min(2, max(0, end)) }
                if let curve { m.repeatCurve = abs(curve) < 1e-6 ? nil : min(1, max(-1, curve)) }
                if let timing { m.repeatTiming = abs(timing) < 1e-6 ? nil : min(1, max(-1, timing)) }
                meta[i] = m.isEmpty ? nil : m
                let reps = BeatGrid.cells(out, count: n)[safe: i]?.step.repeats ?? 1
                out = BeatGrid.withRepeats(out, i, repeats: reps, count: n, shape: m)
            }
            var l = lane; l.meta = meta
            return (out, l)
        }
    }

    // MARK: Rows

    /// A row's own settings (length, loop, rate, direction, kind, degree, transpose, channel).
    func setRowSettings(mainID: UUID, rowID: UUID, label: String, _ change: @escaping (inout BeatRowSettings) -> Void) {
        changeStepLane(mainID: mainID, rowID: rowID, label: label) { notes, lane, _, s in
            var l = lane
            var r = lane.row ?? BeatRowSettings()
            let before = r.length ?? s.steps
            change(&r)
            if let n = r.length { r.length = min(BeatSequencer.maxSteps, max(1, n)) }
            if let a = r.loopStart, let b = r.loopEnd, b < a { r.loopEnd = a }
            l.row = r
            let after = r.length ?? s.steps
            if after > before {
                let grown = StepEdit.expanded(notes, meta: lane.meta ?? [:], from: before, to: after)
                l.meta = grown.meta
                return (grown.notes, l)
            }
            return (notes, l)
        }
    }

    /// The pattern's settings (rate, direction, key, scale, legato, mono, channel, chords…).
    func setPatternSettings(mainID: UUID, label: String, _ change: (inout BeatSequencer) -> Void) {
        guard var s = project.track(mainID)?.sequencer else { return }
        change(&s)
        if s.rate == .sixteenth && !s.halfTime { s.rate = nil }
        let final = s
        edit(label) { p in p.update(mainID) { $0.sequencer = final } }
    }

    /// LENGTH: any 1–64 steps. Longer: every lane repeats what it plays into the new steps.
    func setPatternLength(mainID: UUID, steps: Int) {
        guard let s = project.track(mainID)?.sequencer else { return }
        let n = BeatSequencer.fitSteps(steps)
        guard n != s.steps else { return }
        let old = s.steps
        let rows = project.sequencerRows(mainID).map(\.id)
        edit("Pattern length") { p in
            p.update(mainID) { $0.sequencer?.steps = n }
            guard n > old else { return }
            for id in rows {
                p.update(id) { t in
                    guard var lane = t.seqLane, lane.row?.length == nil else { return }
                    let notes = Project.lanePattern(t, settings: s)
                    let g = StepEdit.expanded(notes, meta: lane.meta ?? [:], from: old, to: n)
                    lane.pattern = g.notes
                    lane.meta = g.meta.isEmpty ? nil : g.meta
                    t.seqLane = lane
                }
            }
        }
    }

    /// ROTATE: one row, or every row (`rowID` nil), `by` steps (negative: left).
    func rotateSequencer(mainID: UUID, rowID: UUID? = nil, by k: Int) {
        let ids = rowID.map { [$0] } ?? project.sequencerRows(mainID).map(\.id)
        guard let s = project.track(mainID)?.sequencer else { return }
        edit(k > 0 ? "Rotate right" : "Rotate left") { p in
            for id in ids {
                p.update(id) { t in
                    guard var lane = t.seqLane else { return }
                    let n = Project.rowSteps(lane, s)
                    let r = StepEdit.rotated(Project.lanePattern(t, settings: s), meta: lane.meta ?? [:], by: k, count: lane.row?.length ?? n)
                    lane.pattern = r.notes
                    lane.meta = r.meta.isEmpty ? nil : r.meta
                    t.seqLane = lane
                }
            }
        }
    }

    /// ROTATE a subrow: `mode`'s values move `by` steps; the rhythm stays.
    func rotateSubrow(mainID: UUID, rowID: UUID, mode: StepEditMode, by k: Int) {
        changeStepLane(mainID: mainID, rowID: rowID, label: "Rotate \(mode.title)") { notes, lane, _, s in
            let r = StepEdit.rotatedValues(mode, by: k, notes: notes, meta: lane.meta ?? [:], row: lane.row ?? BeatRowSettings(),
                                           count: lane.row?.length ?? s.steps)
            var l = lane; l.meta = r.meta; l.row = r.row
            return (r.notes, l)
        }
    }

    /// RANDOMIZE in `mode`: a row, or every row (`rowID` nil), the picked steps or all of them.
    func randomizeSteps(mainID: UUID, rowID: UUID?, mode: StepEditMode, steps: [Int]? = nil, probability: Double = 0.5,
                        range: ClosedRange<Int>? = nil, relative: Int? = nil) {
        let ids = rowID.map { [$0] } ?? project.sequencerRows(mainID).map(\.id)
        guard let s = project.track(mainID)?.sequencer else { return }
        let velocity = noteVelocity
        var seed = UInt64(Date().timeIntervalSince1970 * 1000)
        edit("Randomize \(mode.title)") { p in
            for id in ids {
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                let sd = seed
                p.update(id) { t in
                    var lane = t.seqLane ?? BeatLane()
                    let n = Project.rowSteps(lane, s)
                    let notes = Project.lanePattern(t, settings: s)
                    let home = BeatGrid.lanePitch(notes, home: Session.laneRoot(t))
                    let r = StepEdit.randomized(mode, steps: steps ?? Array(0..<(lane.row?.length ?? s.steps)), probability: probability, range: range,
                                                relative: relative, notes: notes, meta: lane.meta ?? [:], row: lane.row ?? BeatRowSettings(),
                                                count: n, pitch: home, velocity: velocity, seed: sd)
                    lane.pattern = BeatGrid.trimmed(r.notes, count: n)
                    lane.meta = r.meta.isEmpty ? nil : r.meta
                    lane.row = r.row.isDefault ? nil : r.row
                    t.seqLane = lane
                }
            }
        }
    }

    /// The dice in the shared bottom editor changes exactly the selected lane and mode,
    /// preserving the original velocity randomizer and treating binary modes as probabilities.
    func randomizeSharedEditor(mainID: UUID, rowID: UUID, mode: StepEditMode) {
        guard project.sequencerMainID(for: rowID) == mainID else { return }
        if mode == .velocity {
            randomizeSequencerVelocities(mainID: mainID, rowID: rowID)
        } else {
            let probability = [StepEditMode.onOff, .tie, .skip].contains(mode) ? 0.5 : 1.0
            randomizeSteps(mainID: mainID, rowID: rowID, mode: mode, probability: probability)
        }
    }

    // MARK: Clipboard and pages

    func copySteps(mainID: UUID, rowID: UUID, steps: ClosedRange<Int>) {
        guard let s = project.track(mainID)?.sequencer, let t = project.track(rowID) else { return }
        stepSeq.clipboard = StepEdit.copy(Project.lanePattern(t, settings: s), meta: t.seqLane?.meta ?? [:], steps: steps,
                                          count: Project.rowSteps(t.seqLane, s))
        flash("\(steps.count) STEP\(steps.count == 1 ? "" : "S") COPIED")
    }

    func cutSteps(mainID: UUID, rowID: UUID, steps: ClosedRange<Int>) {
        copySteps(mainID: mainID, rowID: rowID, steps: steps)
        clearSteps(mainID: mainID, rowID: rowID, steps: steps, label: "Cut steps")
    }

    func pasteSteps(mainID: UUID, rowID: UUID, at: Int) {
        guard let clip = stepSeq.clipboard else { flash("COPY SOME STEPS FIRST"); return }
        changeStepLane(mainID: mainID, rowID: rowID, label: "Paste steps") { notes, lane, _, s in
            let r = StepEdit.paste(clip, at: at, notes: notes, meta: lane.meta ?? [:], count: Project.rowSteps(lane, s))
            var l = lane; l.meta = r.meta
            return (r.notes, l)
        }
    }

    func clearSteps(mainID: UUID, rowID: UUID, steps: ClosedRange<Int>, label: String = "Clear steps") {
        changeStepLane(mainID: mainID, rowID: rowID, label: label) { notes, lane, _, s in
            let r = StepEdit.cleared(notes, meta: lane.meta ?? [:], steps: steps, count: Project.rowSteps(lane, s))
            var l = lane; l.meta = r.meta
            return (r.notes, l)
        }
    }

    /// A page (16 steps) of every lane: cut, copy, paste or clear.
    func pageEdit(mainID: UUID, page: Int, action: StepPageAction) {
        let range = (page * 16)...(page * 16 + 15)
        let rows = project.sequencerRows(mainID)
        guard let s = project.track(mainID)?.sequencer else { return }
        switch action {
        case .copy, .cut:
            var clips: [UUID: StepEdit.Clip] = [:]
            for r in rows { clips[r.id] = StepEdit.copy(Project.lanePattern(r, settings: s), meta: r.seqLane?.meta ?? [:], steps: range, count: BeatSequencer.maxSteps) }
            stepSeq.pageClipboard = clips
            if action == .cut { clearPage(mainID: mainID, range: range, label: "Cut page") } else { flash("PAGE \(page + 1) COPIED") }
        case .paste:
            guard !stepSeq.pageClipboard.isEmpty else { flash("COPY A PAGE FIRST"); return }
            let clips = stepSeq.pageClipboard
            edit("Paste page") { p in
                for r in rows {
                    guard let clip = clips[r.id] else { continue }
                    p.update(r.id) { t in
                        guard var lane = t.seqLane else { return }
                        let x = StepEdit.paste(clip, at: range.lowerBound, notes: Project.lanePattern(t, settings: s), meta: lane.meta ?? [:],
                                               count: BeatSequencer.maxSteps)
                        lane.pattern = x.notes
                        lane.meta = x.meta.isEmpty ? nil : x.meta
                        t.seqLane = lane
                    }
                }
                p.update(mainID) { $0.sequencer?.steps = max(s.steps, min(BeatSequencer.maxSteps, range.upperBound + 1)) }
            }
        case .clear:
            clearPage(mainID: mainID, range: range, label: "Clear page")
        }
    }

    private func clearPage(mainID: UUID, range: ClosedRange<Int>, label: String) {
        guard let s = project.track(mainID)?.sequencer else { return }
        let rows = project.sequencerRows(mainID).map(\.id)
        edit(label) { p in
            for id in rows {
                p.update(id) { t in
                    guard var lane = t.seqLane else { return }
                    let x = StepEdit.cleared(Project.lanePattern(t, settings: s), meta: lane.meta ?? [:], steps: range, count: BeatSequencer.maxSteps)
                    lane.pattern = x.notes
                    lane.meta = x.meta.isEmpty ? nil : x.meta
                    t.seqLane = lane
                }
            }
        }
    }

    /// Copy only a row's settings / paste them onto another row (its steps stay).
    func copyRowSettings(_ rowID: UUID) {
        stepSeq.rowSettingsClipboard = project.track(rowID)?.seqLane?.row ?? BeatRowSettings()
        flash("ROW SETTINGS COPIED")
    }

    func pasteRowSettings(mainID: UUID, rowID: UUID) {
        guard let r = stepSeq.rowSettingsClipboard else { flash("COPY A ROW'S SETTINGS FIRST"); return }
        setRowSettings(mainID: mainID, rowID: rowID, label: "Paste row settings") { $0 = r }
    }

    // MARK: Subrows

    func toggleRowExpanded(_ rowID: UUID) {
        guard let mainID = project.track(rowID)?.stackParentID else { return }
        changeStepLane(mainID: mainID, rowID: rowID, label: "Show subrows") { notes, lane, _, _ in
            var l = lane
            let open = !(lane.expanded ?? false)
            l.expanded = open ? true : nil
            if open && (l.subrows ?? []).isEmpty { l.subrows = [.velocity] }
            return (notes, l)
        }
    }

    /// Add a subrow for `mode` (never two of one mode), or take one away.
    func setSubrow(_ rowID: UUID, mode: StepEditMode, shown: Bool) {
        guard let mainID = project.track(rowID)?.stackParentID, mode != .onOff else { return }
        changeStepLane(mainID: mainID, rowID: rowID, label: shown ? "Add \(mode.title) subrow" : "Remove \(mode.title) subrow") { notes, lane, _, _ in
            var l = lane
            var list = lane.subrows ?? []
            list.removeAll { $0 == mode }
            if shown { list.append(mode); l.expanded = true }
            l.subrows = list.isEmpty ? nil : list
            return (notes, l)
        }
    }

    /// A subrow moves up or down among the lane's subrows (its handle's menu).
    func moveSubrow(_ rowID: UUID, mode: StepEditMode, by d: Int) {
        guard let mainID = project.track(rowID)?.stackParentID else { return }
        changeStepLane(mainID: mainID, rowID: rowID, label: d < 0 ? "Move \(mode.title) subrow up" : "Move \(mode.title) subrow down") { notes, lane, _, _ in
            var l = lane
            var list = lane.subrows ?? []
            guard let i = list.firstIndex(of: mode) else { return (notes, lane) }
            let j = min(list.count - 1, max(0, i + d))
            guard j != i else { return (notes, lane) }
            list.swapAt(i, j)
            l.subrows = list
            return (notes, l)
        }
    }

    /// A subrow shows another mode (one it doesn't already show).
    func replaceSubrow(_ rowID: UUID, from old: StepEditMode, to new: StepEditMode) {
        guard let mainID = project.track(rowID)?.stackParentID, new != .onOff else { return }
        changeStepLane(mainID: mainID, rowID: rowID, label: "\(new.title) subrow") { notes, lane, _, _ in
            var l = lane
            var list = lane.subrows ?? []
            guard !list.contains(new), let i = list.firstIndex(of: old) else { return (notes, lane) }
            list[i] = new
            l.subrows = list
            return (notes, l)
        }
    }

    // MARK: Row management

    /// Duplicate a lane (its own new track, sound, mixer channel and steps) with the next free
    /// assignment: a drum lane takes the kit's next unused sound when there is one, a pitched
    /// lane the next semitone up.
    func duplicateSequencerRow(_ rowID: UUID) {
        guard let row = project.track(rowID), let mainID = row.stackParentID, project.isSequencerRow(rowID) else { return }
        let rows = project.sequencerRows(mainID)
        guard rows.count < BeatSequencer.maxLanes else { flash("A STEP SEQUENCER HOLDS \(BeatSequencer.maxLanes) SOUNDS"); return }
        var copy = Session.duplicated(row, withContent: false)
        var lane = row.seqLane ?? BeatLane()
        lane.clipIDs = []
        lane.overrides = false
        let pitched = lane.row?.rowKind.pitched == true || lane.row?.rowKind == .note
        if pitched, let s = project.track(mainID)?.sequencer {
            let home = BeatGrid.lanePitch(Project.lanePattern(row, settings: s), home: Session.laneRoot(row))
            let taken = Set(rows.map { BeatGrid.lanePitch(Project.lanePattern($0, settings: s), home: Session.laneRoot($0)) })
            var next = home + 1
            while taken.contains(next) && next < 127 { next += 1 }
            lane.home = next
            lane.pattern = (lane.pattern ?? []).map { n in var x = n; x.id = UUID(); x.pitch = min(127, n.pitch + (next - home)); return x }
            copy.name = StepEdit.noteName(next)
        } else {
            lane.pattern = (lane.pattern ?? []).map { n in var x = n; x.id = UUID(); return x }
        }
        copy.seqLane = lane
        copy.color = TrackColor.allCases[(rows.count + 1) % TrackColor.allCases.count]
        let newID = copy.id
        edit("Duplicate lane") { p in
            guard let at = p.tracks.firstIndex(where: { $0.id == rowID }) else { return }
            p.tracks.insert(copy, at: at + 1)
            p.normalizeStacks()
        }
        select(newID)
        flash("\(row.name) DUPLICATED")
    }

    /// Move a lane up or down among its sequencer's lanes (`by`: −1 up, +1 down).
    func moveSequencerRow(_ rowID: UUID, by d: Int) {
        guard let mainID = project.track(rowID)?.stackParentID else { return }
        let ids = project.sequencerRows(mainID).map(\.id)
        guard let i = ids.firstIndex(of: rowID) else { return }
        let j = min(ids.count - 1, max(0, i + d))
        guard j != i else { return }
        var order = ids
        order.remove(at: i)
        order.insert(rowID, at: j)
        reorderSequencerRows(mainID: mainID, order, label: "Move lane")
    }

    /// Sort the lanes (by kind, note, name or their arrangement order), ascending or descending.
    func sortSequencerRows(mainID: UUID, by key: StepRowSort, ascending: Bool) {
        guard let s = project.track(mainID)?.sequencer else { return }
        let rows = project.sequencerRows(mainID)
        let all = project.tracks.map(\.id)
        func kind(_ t: Track) -> Int { BeatRowKind.allCases.firstIndex(of: t.seqLane?.row?.rowKind ?? .drum) ?? 0 }
        func pitch(_ t: Track) -> Int { BeatGrid.lanePitch(Project.lanePattern(t, settings: s), home: Session.laneRoot(t)) }
        let sorted = rows.sorted { a, b in
            let less: Bool
            switch key {
            case .kind: less = kind(a) != kind(b) ? kind(a) < kind(b) : a.name < b.name
            case .note: less = pitch(a) < pitch(b)
            case .name: less = a.name.localizedStandardCompare(b.name) == .orderedAscending
            case .track: less = (all.firstIndex(of: a.id) ?? 0) < (all.firstIndex(of: b.id) ?? 0)
            }
            return ascending ? less : !less
        }
        reorderSequencerRows(mainID: mainID, sorted.map(\.id), label: "Sort lanes")
    }

    private func reorderSequencerRows(mainID: UUID, _ order: [UUID], label: String) {
        edit(label) { p in
            let set = Set(order)
            let moving = order.compactMap { id in p.tracks.first { $0.id == id } }
            guard let first = p.tracks.firstIndex(where: { set.contains($0.id) }) else { return }
            p.tracks.removeAll { set.contains($0.id) }
            p.tracks.insert(contentsOf: moving, at: min(first, p.tracks.count))
            p.normalizeStacks()
        }
    }

    /// Remove Unused Lanes: every lane with no steps and no clips leaves (one undo step).
    func removeUnusedSequencerRows(mainID: UUID) {
        guard let s = project.track(mainID)?.sequencer else { return }
        let unused = project.sequencerRows(mainID).filter { Project.lanePattern($0, settings: s).isEmpty && !BeatGrid.hasClips($0.regions) }.map(\.id)
        guard !unused.isEmpty else { flash("EVERY LANE IS IN USE"); return }
        let gone = Set(unused)
        edit("Remove unused lanes") { p in
            p.tracks.removeAll { gone.contains($0.id) }
            if var seq = p.track(mainID)?.sequencer {
                seq.autoRows = seq.autoRows?.filter { !gone.contains($0.trackID) }
                p.update(mainID) { $0.sequencer = seq }
            }
            p.normalizeStacks()
        }
        flash("\(unused.count) UNUSED LANE\(unused.count == 1 ? "" : "S") REMOVED")
    }

    /// Note range: lanes from `low` to `high`, each its own track playing `rowID`'s sound at that pitch.
    func addNoteRangeRows(mainID: UUID, from rowID: UUID, low: Int, high: Int) {
        guard let row = project.track(rowID) else { return }
        let rows = project.sequencerRows(mainID)
        let lo = min(low, high), hi = max(low, high)
        let room = BeatSequencer.maxLanes - rows.count
        guard room > 0 else { flash("A STEP SEQUENCER HOLDS \(BeatSequencer.maxLanes) SOUNDS"); return }
        var added: [Track] = []
        for p in lo...hi where added.count < room {
            var t = Session.duplicated(row, withContent: false)
            t.name = StepEdit.noteName(p)
            var lane = row.seqLane ?? BeatLane()
            lane.pattern = []
            lane.meta = nil
            lane.clipIDs = []
            lane.overrides = false
            lane.home = p
            var r = lane.row ?? BeatRowSettings()
            r.kind = .melodic
            lane.row = r
            t.seqLane = lane
            t.color = row.color
            added.append(t)
        }
        edit("Add note range") { pr in
            guard let at = pr.tracks.lastIndex(where: { $0.stackParentID == mainID }) else { return }
            pr.tracks.insert(contentsOf: added, at: at + 1)
            pr.normalizeStacks()
        }
        flash("\(added.count) LANES \(StepEdit.noteName(lo))–\(StepEdit.noteName(hi))\(added.count < hi - lo + 1 ? " · THE SEQUENCER IS FULL" : "")")
    }

    /// The lane's note (fixed-note / melodic rows): every step moves with it.
    func setRowNote(mainID: UUID, rowID: UUID, pitch: Int) {
        changeStepLane(mainID: mainID, rowID: rowID, label: "Row note") { notes, lane, home, _ in
            var l = lane
            let p = min(127, max(0, pitch))
            l.home = p
            return (notes.map { n in var x = n; x.pitch = min(127, max(0, n.pitch + (p - home))); return x }, l)
        }
    }

    // MARK: Automation rows

    /// A new automation row on lane `trackID` (or the sequencer's main) for `target`.
    func addAutoRow(mainID: UUID, trackID: UUID, target: StepAutoTarget, name: String) {
        guard project.track(mainID)?.sequencer != nil else { return }
        if (project.track(mainID)?.sequencer?.autoRows ?? []).contains(where: { $0.trackID == trackID && $0.target == target }) {
            flash("\(name) ALREADY HAS A ROW"); return
        }
        var row = BeatAutoRow(name: name, trackID: trackID, target: target)
        if case .controller(let cc) = target, cc == MidiControl.pitchBend { row.values = [:] }
        let new = row
        setPatternSettings(mainID: mainID, label: "Add automation row") { s in s.autoRows = (s.autoRows ?? []) + [new] }
        flash("\(name) AUTOMATION ROW ADDED")
    }

    func changeAutoRow(mainID: UUID, rowID: UUID, label: String, live: Bool = false, _ change: @escaping (inout BeatAutoRow) -> Void) {
        guard var s = project.track(mainID)?.sequencer, let i = s.autoRows?.firstIndex(where: { $0.id == rowID }) else { return }
        change(&s.autoRows![i])
        let final = s
        let apply: (inout Project) -> Void = { p in p.update(mainID) { $0.sequencer = final } }
        if live { liveEdit(apply) } else { edit(label, apply) }
    }

    /// Values for an automation row's steps (0 … 1; nil clears the step: no change there).
    func setAutoValues(mainID: UUID, rowID: UUID, _ values: [Int: Double?], live: Bool = false) {
        changeAutoRow(mainID: mainID, rowID: rowID, label: "Automation steps", live: live) { r in
            for (i, v) in values { r.values[i] = v.map { min(1, max(0, $0)) } }
        }
    }

    func removeAutoRow(mainID: UUID, rowID: UUID) {
        setPatternSettings(mainID: mainID, label: "Remove automation row") { s in
            s.autoRows?.removeAll { $0.id == rowID }
            if s.autoRows?.isEmpty == true { s.autoRows = nil }
        }
    }

    /// The automation targets a lane's track offers a row for: controllers, then its parameters.
    func autoTargets(for trackID: UUID) -> [(target: StepAutoTarget, name: String)] {
        var out: [(StepAutoTarget, String)] = [1, 7, 10, 11, 64, 71, 74].map { (.controller($0), MidiControl.name($0)) }
        out.append((.controller(MidiControl.pitchBend), MidiControl.name(MidiControl.pitchBend)))
        out.append((.controller(MidiControl.pressure), MidiControl.name(MidiControl.pressure)))
        guard let t = project.track(trackID) else { return out.map { (target: $0.0, name: $0.1) } }
        for target in t.automationTargets where !target.isImmersive {
            let range = target.range(in: t)
            out.append((.parameter(key: target.stepKey, label: target.label(in: t), low: range.lowerBound, high: range.upperBound), target.label(in: t)))
        }
        return out.map { (target: $0.0, name: $0.1) }
    }

    // MARK: MIDI → pattern

    /// Convert a MIDI clip on a lane's track into the lane's steps (the clip stays). Limits are
    /// reported, never dropped silently.
    func convertClipToPattern(mainID: UUID, rowID: UUID, regionID: UUID) {
        guard let s = project.track(mainID)?.sequencer, let r = project.track(rowID)?.region(regionID), r.kind == .midi else { return }
        let content = r.notes.filter { $0.startBeats >= r.offsetBeats - 1e-9 && $0.startBeats < r.offsetBeats + r.lengthBeats }
            .map { n -> MidiNote in var x = n; x.startBeats -= r.offsetBeats; return x }
        let conv = StepRender.pattern(fromNotes: content, stepBeats: s.playedStepBeats, controllers: r.controls.count)
        changeStepLane(mainID: mainID, rowID: rowID, label: "Convert clip to pattern") { _, lane, _, _ in
            var l = lane
            l.meta = nil
            return (conv.notes, l)
        }
        if conv.steps > s.steps { setPatternLength(mainID: mainID, steps: BeatSequencer.grownSteps(conv.steps)) }
        flash((["CLIP CONVERTED TO \(conv.steps) STEPS"] + conv.report).joined(separator: " · "))
    }

    // MARK: Live recording and learn

    func setSequencerLiveRecord(_ on: Bool) {
        stepSeq.liveRecord = on
        stepSeq.held = [:]
        engine.midiInput.setStepTapNative(on || stepInputOn || stepSeq.learn != .off ? { [weak self] event in self?.stepEvent(event: event) } : nil)
        flash(on ? "LIVE PATTERN RECORDING · PLAY TO RECORD INTO THE SELECTED LANE" : "LIVE PATTERN RECORDING OFF")
    }

    /// A note or controller from a keyboard while LIVE REC or LEARN is on (main thread).
    /// Returns true when the sequencer took it.
    func sequencerLiveEvent(status: UInt8, data1: UInt8, data2: UInt8, event: AUv3Unit.MIDIEventBytes? = nil) -> Bool {
        guard stepSeq.liveRecord || stepSeq.learn != .off, let mainID = openSequencerMainID,
              let s = project.track(mainID)?.sequencer else { return false }
        let kind = status & 0xF0
        let rows = project.sequencerRows(mainID)
        guard let selected = rows.first(where: { $0.id == selectedChannelID }) ?? rows.first else { return false }
        if kind == 0x90 && data2 > 0 {
            let pitch = Int(data1)
            // LEARN: a pitch no lane plays adds one (Add) or the selected lane takes it (Assign).
            if stepSeq.learn == .add && !rows.contains(where: { BeatGrid.lanePitch(Project.lanePattern($0, settings: s), home: Session.laneRoot($0)) == pitch }) {
                addNoteRangeRows(mainID: mainID, from: selected.id, low: pitch, high: pitch)
            } else if stepSeq.learn == .assign {
                setRowNote(mainID: mainID, rowID: selected.id, pitch: pitch)
            }
            if stepSeq.liveRecord && engine.publishedTransport.playing {
                let key = event?.noteAddress.packed ?? MIDINoteAddress.packed(port: 0, group: 0, status: status, pitch: data1)
                stepSeq.held[key] = (playheadBeats, Int(data2), event?.ump)
            }
            return true
        }
        if kind == 0x80 || (kind == 0x90 && data2 == 0) {
            let key = event?.noteAddress.packed ?? MIDINoteAddress.packed(port: 0, group: 0, status: status, pitch: data1)
            guard stepSeq.liveRecord, let h = stepSeq.held.removeValue(forKey: key) else { return stepSeq.learn != .off }
            let span = BeatGrid.auditionSpan(cycleOn: project.transport.loopEnabled, cycleStart: project.transport.loopStartBeats,
                                             cycleEnd: project.transport.loopEndBeats, songEnd: project.songEndBeats)
            let into = rows.first { BeatGrid.lanePitch(Project.lanePattern($0, settings: s), home: Session.laneRoot($0)) == Int(data1) } ?? selected
            let pos = (h.beat - span.start).truncatingRemainder(dividingBy: max(s.patternLengthBeats, 1.0 / 64))
            let rec = StepRender.recordedStep(beat: pos, held: max(0, playheadBeats - h.beat), stepBeats: s.playedStepBeats, steps: s.steps,
                                              quantize: stepSeq.quantizeRecording)
            let vel = h.velocity
            let pitch = Int(data1)
            changeStepLane(mainID: mainID, rowID: into.id, label: "Record step") { notes, lane, _, s in
                var out = BeatGrid.withEnteredStep(notes, rec.step, pitch: pitch, velocity: vel, adding: true, count: Project.rowSteps(lane, s)).notes
                if let k = out.indices.last {
                    out[k].startBeats = (Double(rec.step) + rec.offset) * BeatSequencer.stepBeats
                    out[k].lengthBeats = rec.gate
                    out[k].setRecordedVoice(on: h.voice, off: event?.ump ?? h.voice?.noteOff())
                }
                return (out, lane)
            }
            return true
        }
        if kind == 0xB0, stepSeq.learn != .off {
            // A controller moved: an automation row for it on the selected lane.
            addAutoRow(mainID: mainID, trackID: selected.id, target: .controller(Int(data1)), name: MidiControl.name(Int(data1)))
            stepSeq.learn = .off
            return true
        }
        return false
    }

    /// LEARN on a parameter: the touched control becomes an automation row on its track.
    func sequencerLearnParameter(_ target: AutomationTarget, channel: UUID) {
        guard stepSeq.learn != .off, let mainID = openSequencerMainID, let t = project.track(channel),
              project.sequencerMainID(for: channel) == mainID else { return }
        let range = target.range(in: t)
        addAutoRow(mainID: mainID, trackID: channel,
                   target: .parameter(key: target.stepKey, label: target.label(in: t), low: range.lowerBound, high: range.upperBound),
                   name: target.label(in: t))
        stepSeq.learn = .off
    }

    /// The sequencer whose window shows now.
    var openSequencerMainID: UUID? { floatingSequencerID }
}

enum StepPageAction { case cut, copy, paste, clear }

// MARK: - Saved patterns, templates and kits

extension Session {
    /// Save Pattern… / Save as Template…: the sequencer's settings and every lane's steps (a
    /// template keeps settings and rows, never steps) into the user's patterns.
    func saveStepPattern(mainID: UUID, name: String, category: String, template: Bool) {
        guard let s = project.track(mainID)?.sequencer else { return }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { flash("NAME THE PATTERN FIRST"); return }
        let lanes = project.sequencerRows(mainID).map { t in
            UserStepPattern.Lane(pad: t.seqLane?.pad, name: t.name, pattern: template ? [] : Project.lanePattern(t, settings: s),
                                 meta: template ? nil : t.seqLane?.meta, row: t.seqLane?.row, subrows: t.seqLane?.subrows)
        }
        var settings = s
        settings.autoRows = template ? s.autoRows?.map { var r = $0; r.values = [:]; return r } : s.autoRows
        let rowIDs = project.sequencerRows(mainID).map(\.id)
        var autoLanes: [UUID: Int] = [:]
        for a in s.autoRows ?? [] { if let i = rowIDs.firstIndex(of: a.trackID) { autoLanes[a.id] = i } }
        var p = UserStepPattern(name: clean, category: category, isTemplate: template, settings: settings, lanes: lanes, kitID: s.kitID)
        p.autoLanes = autoLanes
        StepPatternStore.shared.save(p)
        flash("\(template ? "TEMPLATE" : "PATTERN") SAVED · \(clean.uppercased())")
        objectWillChange.send()
    }

    /// Load a saved pattern (or template) into the sequencer: each saved lane onto the lane with
    /// the same kit piece, else the same name; parts with no lane are reported. One undo step.
    func loadUserStepPattern(mainID: UUID, id: UUID) {
        guard let saved = StepPatternStore.shared.pattern(id), let old = project.track(mainID)?.sequencer else { return }
        let rows = project.sequencerRows(mainID)
        var used: Set<UUID> = []
        var targets: [(UUID, UserStepPattern.Lane)] = []
        var missing = 0
        for lane in saved.lanes {
            let hit = rows.first { r in !used.contains(r.id) && lane.pad != nil && r.seqLane?.pad == lane.pad }
                ?? rows.first { r in !used.contains(r.id) && r.name.caseInsensitiveCompare(lane.name) == .orderedSame }
            guard let hit else { missing += 1; continue }
            used.insert(hit.id)
            targets.append((hit.id, lane))
        }
        var s = saved.settings
        s.kitID = old.kitID
        s.patternName = saved.name
        s.patternStartBeat = old.patternStartBeat
        s.stepsOff = old.stepsOff
        // Automation rows follow the lane their saved lane landed on (lane ids are the song's own).
        var laneTarget: [Int: UUID] = [:]
        for (k, lane) in saved.lanes.enumerated() { if let hit = targets.first(where: { $0.1 == lane }) { laneTarget[k] = hit.0 } }
        s.autoRows = saved.settings.autoRows?.compactMap { a -> BeatAutoRow? in
            if rows.contains(where: { $0.id == a.trackID }) { return a }
            guard let k = saved.autoLanes?[a.id], let id = laneTarget[k] else { return nil }
            var x = a; x.trackID = id; return x
        }
        let final = s
        let template = saved.isTemplate
        edit(template ? "Load template" : "Load pattern") { p in
            p.update(mainID) { $0.sequencer = final }
            for (id, lane) in targets {
                p.update(id) { t in
                    var l = t.seqLane ?? BeatLane()
                    if !template { l.pattern = lane.pattern; l.meta = lane.meta } else { l.pattern = []; l.meta = nil }
                    l.row = lane.row
                    l.subrows = lane.subrows
                    t.seqLane = l
                }
            }
        }
        flash("\(saved.name.uppercased())\(missing > 0 ? " · \(missing) PART\(missing == 1 ? "" : "S") HAD NO LANE" : "")")
    }

    /// A pattern menu entry: a factory pattern (as before) or a saved one.
    func loadStepPattern(mainID: UUID, _ ref: StepPatternRef) {
        switch ref {
        case .factory(let name): loadDrumPattern(mainID: mainID, name: name)
        case .user(let id): loadUserStepPattern(mainID: mainID, id: id)
        }
    }

    /// Save Kit…: every lane's sound copied into the user's kits (Documents/StepKits).
    func saveStepKit(mainID: UUID, name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { flash("NAME THE KIT FIRST"); return }
        let id = UUID()
        let folder = StepPatternStore.kitFolder(id)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var sounds: [UserStepKit.Sound] = []
        for t in project.sequencerRows(mainID) {
            let patch = QuickSamplerStock.patch(from: t.instrument?.auState)
            guard let sample = patch.sampleFile, !sample.isEmpty else { continue }
            let src = QuickSamplerHost.fileURL(sample)
            let file = "\(sounds.count)-" + src.lastPathComponent
            guard (try? FileManager.default.copyItem(at: src, to: folder.appendingPathComponent(file))) != nil else { continue }
            sounds.append(UserStepKit.Sound(pad: t.seqLane?.pad, name: t.seqLane?.sound ?? t.name, file: file))
        }
        guard !sounds.isEmpty else { flash("NO SOUNDS TO SAVE"); return }
        StepPatternStore.shared.saveKit(UserStepKit(id: id, name: clean, sounds: sounds))
        flash("KIT SAVED · \(clean.uppercased()) · \(sounds.count) SOUNDS")
        objectWillChange.send()
    }

    /// A kit menu entry: a factory kit (as before), a user kit (each sound onto the lane with its
    /// kit piece, else a new lane) or an imported folder (its sounds as new lanes).
    func loadStepKitEntry(mainID: UUID, _ entry: String) {
        if entry.hasPrefix("user:"), let id = UUID(uuidString: String(entry.dropFirst(5))), let kit = StepPatternStore.shared.userKit(id) {
            let folder = StepPatternStore.kitFolder(id)
            let rows = project.sequencerRows(mainID)
            var newFiles: [URL] = []
            for sound in kit.sounds {
                guard let url = InputPath.inside(folder, sound.file, media: true) else { continue }
                if let pad = sound.pad, let lane = rows.first(where: { $0.seqLane?.pad == pad }) {
                    replaceSequencerSound(DragPayload(kind: .sample, fileURL: url), rowID: lane.id)
                } else {
                    newFiles.append(url)
                }
            }
            if !newFiles.isEmpty { addSequencerRows(DragPayload(kind: .sample, fileURL: newFiles[0], fileURLs: newFiles), to: mainID) }
            flash("KIT · \(kit.name.uppercased())")
            return
        }
        if entry.hasPrefix("folder:") {
            let key = String(entry.dropFirst(7))
            guard let folder = SampleFolders.bookmarkedFolders().first(where: { $0.id == key }) else { flash("THAT FOLDER IS NO LONGER LINKED"); return }
            let files = SampleFolders.withAccess(bookmark: folder.scope) { SampleFolders.audioFiles(in: folder.url) }
            guard !files.isEmpty else { flash("NO SOUNDS IN \(folder.name.uppercased())"); return }
            FileLoading.whenLocal(Array(files.prefix(BeatSequencer.maxLanes)), bookmark: folder.scope) { [weak self] ready in
                guard let self, let first = ready.first else { return }
                var payload = DragPayload(kind: .sample, fileURL: first, fileURLs: ready.count > 1 ? ready : nil)
                payload.scopeBookmark = folder.scope
                self.addSequencerRows(payload, to: mainID)
            }
            return
        }
        loadDrumKit(mainID: mainID, kitID: entry)
    }

    /// The template new sequencers start from: set, or back to the built-in start.
    func setDefaultStepTemplate(_ id: UUID?) {
        StepPatternStore.shared.defaultTemplateID = id
        flash(id == nil ? "NEW SEQUENCERS START PLAIN" : "NEW SEQUENCERS START FROM THIS TEMPLATE")
    }

    /// A new sequencer takes the default template's settings and rows (no steps).
    func applyDefaultStepTemplate(mainID: UUID) {
        guard let id = StepPatternStore.shared.defaultTemplateID, StepPatternStore.shared.pattern(id) != nil else { return }
        loadUserStepPattern(mainID: mainID, id: id)
    }
}
