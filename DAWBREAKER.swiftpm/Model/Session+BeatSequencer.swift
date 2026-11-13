// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - The Step Sequencer (rebuilt from scratch 2026-11-09)
//
// A step sequencer is a Summing Stack: its main (SEQ n, a `.bus` that hosts Audio FX, sends and
// automation) carries `BeatSequencer`; each subtrack is one LANE, a software instrument track with
// Quick Sampler (one shot, its sound on C3), its own Audio FX, fader and pan. A lane's steps are
// notes kept in the lane (`BeatLane.pattern`, Model/BeatGrid.swift), never a clip on its own:
//
//   Steps and clips are separate things. The steps are for getting the pattern and sounds
//   together; a clip PIANO ROLL makes is edited only in the piano roll from then on (pitch,
//   velocity in its notes; volume, pan, plug-ins on the lane's track, like any Quick Sampler track).
//
//   Hearing it   while the window is open a lane that is ON plays its pattern on a loop (through
//                the cycle when Cycle is on, else from bar 1) and the clips it made are held quiet;
//                a lane that is OFF plays its clips (`Project.playedRegions`, what the engine
//                plays). Closed, only the clips play.
//   The lamp     a lane's green lamp is the sequencer's own on / off (`BeatLane.soundOff`). It never
//                mutes or turns off the track in the arrangement.
//   PIANO ROLL   (toolbar: every lane that is on; ROLL: that lane) turns the pattern into a MIDI
//                clip per lane with steps, turns those lanes OFF and opens the pressed lane's clip
//                in the piano roll (the window closes so the clips are heard). The first clips land
//                at the cycle's start; each next press puts them right after the last ones; once
//                the cycle markers move, the next press lands at the new cycle's start; never on a
//                lane's existing clip. A lane back ON with a clip out shows UPDATE (the newest
//                clip takes the steps again) and NEW (another clip) instead of ROLL.
//   Remove Lane  a lane that made clips leaves the stack as a plain Quick Sampler track with them.
//
//   Make one     + › Step Sequencer (a kit's sounds as lanes); sounds dropped on the track headers ›
//                Create new track with… › Sequencer Stack; an audio region's / track's menu ›
//                Create Sequencer Stack. The arrangement never makes one: sounds there load as audio.
//   Sounds       Library sounds or a folder dropped on the window add lanes; one dropped ON a lane
//                (in the window, or on the lane's track header) replaces its sound and keeps its
//                pattern; FILES (toolbar, or a lane's menu) picks sounds in the Files app.
//                Files sounds are brought down from iCloud in the background first (FileLoading).
//   KIT          swaps every kit lane's sound (a lane the kit has no sound for keeps its own).
//   PATTERN      writes the kit lanes' notes from the pattern bank, and its swing.
//   LENGTH       16 / 32 / 64 steps. Lighting a step past the end (the window shows up to 64)
//                makes the pattern long enough to hold it.
//   SWING        played by the loop and the clips (`Region.swing`), never written into the notes.
//   HUMANIZE     written into the notes: random velocity and small timing moves.
//   VELOCITY     the window's velocity lane (the picked lane's steps): drag to draw, RANDOMIZE.
//
// The stack is a normal Summing Stack (Model/TrackStacks.swift): collapse, mute / solo, Flatten,
// Delete, Save Patch all work. A lane's notes are pads, so Scale Lock leaves them alone.

extension Project {
    /// The step sequencer a track belongs to: its own id for a main, the main's for a lane.
    func sequencerMainID(for id: UUID) -> UUID? {
        guard let t = track(id) else { return nil }
        if t.sequencer != nil && t.stackKind == .summing { return id }
        if let p = t.stackParentID, let main = track(p), main.sequencer != nil, main.stackKind == .summing, t.kind == .midi { return p }
        return nil
    }

    /// What a track plays: its clips; a sequencer lane that is ON while its window is open also
    /// plays its pattern on a loop (through the cycle when Cycle is on, else from bar 1 to the
    /// song's end), with the clips it made held quiet (`BeatGrid.lanePlays`).
    func playedRegions(_ t: Track) -> [Region] {
        guard t.kind == .midi, let mainID = t.stackParentID, windows.sequencers.contains(mainID),
              let main = track(mainID), main.stackKind == .summing, let s = main.sequencer else { return t.regions }
        return BeatGrid.lanePlays(regions: t.regions, lane: t.seqLane, windowOpen: true) {
            let span = BeatGrid.auditionSpan(cycleOn: transport.loopEnabled, cycleStart: transport.loopStartBeats,
                                             cycleEnd: transport.loopEndBeats, songEnd: songEndBeats)
            return BeatGrid.auditionRegion(id: t.id, name: t.name, notes: Project.lanePattern(t, settings: s), settings: s,
                                           start: span.start, end: span.end)
        }
    }

    /// A clip a sequencer lane made, held quiet right now (its lane is on, the window open): the
    /// arrangement draws it dimmed.
    func clipHeldQuiet(_ regionID: UUID, on t: Track) -> Bool {
        guard t.seqLane != nil, let mainID = t.stackParentID else { return false }
        return BeatGrid.heldQuiet(regionID, lane: t.seqLane, windowOpen: windows.sequencers.contains(mainID))
    }

    /// A lane's steps as notes (pattern beats): its pattern, or for a lane from before 2026-11-11
    /// the notes of its old pattern region (`ProjectStore.migrate` copies them into the pattern
    /// when the song opens; the region stays a clip, as it always played).
    static func lanePattern(_ t: Track, settings s: BeatSequencer) -> [MidiNote] {
        if let p = t.seqLane?.pattern { return p }
        guard let r = BeatGrid.patternRegion(in: t.regions, at: s.patternStartBeat) else { return [] }
        return r.notes.compactMap { n in
            var m = n
            m.startBeats -= r.offsetBeats
            return m.startBeats >= -1e-9 ? m : nil
        }
    }

    /// Songs from before 2026-11-11: every lane without a pattern gets its old pattern region's
    /// notes as its pattern, so the steps no longer depend on that region staying where it was.
    /// Songs from before 2026-11-13 (no lamp of its own yet): a lane whose clips already hold its
    /// pattern hands them over (its clips are its clips, the lane starts OFF, as if PIANO ROLL had
    /// just been pressed), so opening the window never plays a hit twice; a lane with no clips
    /// starts ON. The lane's track mute stays as it was saved.
    mutating func migrateLanePatterns() {
        for i in tracks.indices where isSequencerRow(tracks[i].id) {
            guard let p = tracks[i].stackParentID, let s = track(p)?.sequencer else { continue }
            var lane = tracks[i].seqLane ?? BeatLane()
            if lane.pattern == nil { lane.pattern = Project.lanePattern(tracks[i], settings: s) }
            if lane.soundOff == nil {
                let clips = tracks[i].sortedRegions.filter { $0.kind == .midi }.map(\.id)
                lane.clipIDs = clips
                lane.soundOff = !clips.isEmpty
            }
            tracks[i].seqLane = lane
        }
    }

    /// A step sequencer's lanes, top to bottom.
    func sequencerRows(_ mainID: UUID) -> [Track] {
        tracks.filter { $0.stackParentID == mainID && $0.kind == .midi }
    }

    /// A lane of a step sequencer (its notes are pads: Scale Lock never moves them).
    func isSequencerRow(_ id: UUID) -> Bool {
        guard let t = track(id), t.kind == .midi, let p = t.stackParentID, let main = track(p) else { return false }
        return main.sequencer != nil && main.stackKind == .summing
    }
}

extension DragPayload {
    /// Every sound the payload brings: the picked sounds, the sound, or (a folder) the folder's sounds.
    /// The caller has the payload's scope open (`withScope`).
    func soundFiles() -> [URL] {
        switch kind {
        case .sample: return sounds
        case .folder: return fileURL.map { SampleFolders.audioFiles(in: $0) } ?? []
        case .plugin: return []
        }
    }
}

/// Lanes and patterns as data, shared by the Session's edits and `ProjectStore.migrate`
/// (Model/SequencerMigration.swift), which builds stacks while a song opens.
enum SequencerLanes {
    /// Quick Sampler, one shot, on this file (in the lane's own slot when it already has Quick Sampler).
    static func slot(file: String, sound: String, reusing old: InstrumentSlot?) -> InstrumentSlot {
        let patch = QuickSamplerHost.patch(fileName: file, sampleName: sound)   // a One Shot, un-edited
        var slot = old.flatMap { o -> InstrumentSlot? in
            if case .internalModule(let id) = o.source, id == QuickSamplerStock.typeID { return o }
            return nil
        } ?? InstrumentSlot(source: .internalModule(typeID: QuickSamplerStock.typeID))
        slot.auState = QuickSamplerStock.encode(patch)
        return slot
    }

    /// A lane's track (no clips, an empty pattern), the sound already copied into the Audio folder.
    static func track(name: String, file: String, sound: String, pad: DrumPad?, mainID: UUID, colorIndex: Int) -> Track {
        var t = Track(name: name.uppercased(), kind: .midi)
        t.instrument = slot(file: file, sound: sound, reusing: nil)
        t.stackParentID = mainID
        t.icon = "square.grid.3x3.fill"
        t.color = TrackColor.allCases[colorIndex % TrackColor.allCases.count]
        t.seqLane = BeatLane(pad: pad, sound: sound.uppercased(), pattern: [], soundOff: false, clipIDs: [])
        return t
    }

    /// A kit's sounds as new lanes (one per sound, in pad order), each copied into the Audio folder.
    static func kitLanes(_ kit: DrumKit, pads: Set<DrumPad>? = nil, mainID: UUID, firstColor: Int) -> [Track] {
        var rows: [Track] = []
        for sound in kit.sounds.sorted(by: { $0.pad < $1.pad }) {
            guard let pad = DrumPad(rawValue: sound.pad), pads?.contains(pad) ?? true,
                  let url = DrumKitLibrary.sampleURL(sound.file), let file = QuickSamplerHost.importFile(url) else { continue }
            rows.append(track(name: pad.title, file: file, sound: sound.name, pad: pad, mainID: mainID, colorIndex: firstColor + rows.count))
        }
        return rows
    }

    /// A pattern's part for a kit lane's pad, at the lane's own pitch (`root`; the 808 part's
    /// numbers go up and down from it). Empty when the pattern has no part for the pad; `notes`
    /// unchanged for a lane with no pad (your own sound).
    static func part(_ pattern: DrumPattern, pad: DrumPad?, notes: [MidiNote], steps: Int, root: Int) -> [MidiNote] {
        guard let pad else { return notes }
        guard let key = pad.laneKey, let text = pattern.lanes[key] else { return [] }
        return BeatGrid.notes(fromPattern: text, key: key, pattern: pattern, count: steps, pitch: root)
    }
}

extension Session {
    // MARK: Lanes as tracks

    /// The lanes a payload's sounds become (each copied into the project's Audio folder).
    private func seqLanes(_ payload: DragPayload, names: [URL: String] = [:], mainID: UUID, room: Int, firstColor: Int) -> (rows: [Track], skipped: Int) {
        payload.withScope { () -> (rows: [Track], skipped: Int) in
            let files = payload.soundFiles()
            var rows: [Track] = []
            var skipped = max(0, files.count - room)
            for url in files.prefix(max(0, room)) {
                let name = names[url] ?? url.deletingPathExtension().lastPathComponent
                guard let file = QuickSamplerHost.importFile(url) else { skipped += 1; continue }
                rows.append(SequencerLanes.track(name: name, file: file, sound: name, pad: nil, mainID: mainID, colorIndex: firstColor + rows.count))
            }
            return (rows, skipped)
        }
    }

    /// A new main (SEQ n), not yet in the project: 32 steps (2 bars).
    private func newSeqMain() -> Track {
        let count = project.tracks.filter { $0.sequencer != nil }.count + 1
        var main = Track(name: "SEQ \(count)", kind: .bus)
        main.stackKind = .summing
        main.icon = "square.grid.4x3.fill"
        main.color = .orange
        main.sequencer = BeatSequencer(steps: 32)
        return main
    }

    /// Puts a new stack in the project (one undo step) and opens its window.
    private func insertSeqStack(main: Track, rows: [Track], label: String) {
        let newMain = main
        edit(label) { p in
            p.tracks.append(newMain)
            p.tracks.append(contentsOf: rows)
            p.normalizeStacks()
        }
        select(main.id)
        trackSelectionAnchor = main.id
        openSequencerWindow(main.id)
    }

    // MARK: Creating

    /// + › Step Sequencer: a new stack with a kit's sounds as lanes (the first kit when none is
    /// given), every step off. Returns the main's id.
    @discardableResult
    func createDrumSequencer(kitID: String? = nil) -> UUID? {
        guard let kit = DrumKitLibrary.kit(kitID) ?? DrumKitLibrary.kits.first else {
            flash("NO KITS FOUND IN THIS BUILD")
            return nil
        }
        var main = newSeqMain()
        main.sequencer?.kitID = kit.id
        let rows = SequencerLanes.kitLanes(kit, mainID: main.id, firstColor: 1)
        guard !rows.isEmpty else { flash("COULDN'T READ THE KIT'S SOUNDS"); return nil }
        insertSeqStack(main: main, rows: rows, label: "New Step Sequencer")
        flash("\(main.name) · \(kit.name) · \(rows.count) LANES")
        return main.id
    }

    /// Sounds → a new step sequencer at the bottom. One undo step. (`names`: lane names for files
    /// whose own name isn't the sound's, like project audio.)
    @discardableResult
    func createSequencerStack(_ payload: DragPayload, names: [URL: String] = [:]) -> UUID? {
        let main = newSeqMain()
        let built = seqLanes(payload, names: names, mainID: main.id, room: BeatSequencer.maxLanes,
                             firstColor: project.tracks.filter { $0.sequencer != nil }.count + 1)
        guard !built.rows.isEmpty else {
            flash(built.skipped > 0 ? "COULDN'T READ THOSE SOUNDS" : "DROP SOUNDS TO MAKE A STEP SEQUENCER")
            return nil
        }
        insertSeqStack(main: main, rows: built.rows, label: "New Step Sequencer")
        flash("\(main.name) · \(built.rows.count) SOUND\(built.rows.count == 1 ? "" : "S")" + (built.skipped > 0 ? " · \(built.skipped) SKIPPED" : ""))
        return main.id
    }

    /// Sound(s) or a folder dropped on the sequencer (not on a lane): a lane per sound at the
    /// bottom, every step off. One undo step. Returns how many lanes were added.
    @discardableResult
    func addSequencerRows(_ payload: DragPayload, to mainID: UUID) -> Int {
        guard let main = project.track(mainID), main.sequencer != nil else { return 0 }
        let existing = project.sequencerRows(mainID)
        let room = BeatSequencer.maxLanes - existing.count
        guard room > 0 else { flash("A STEP SEQUENCER HOLDS \(BeatSequencer.maxLanes) SOUNDS"); return 0 }
        let built = seqLanes(payload, mainID: mainID, room: room, firstColor: existing.count + 1)
        guard !built.rows.isEmpty else { flash(built.skipped > 0 ? "COULDN'T READ THOSE SOUNDS" : "NO SOUNDS TO ADD"); return 0 }
        let rows = built.rows
        edit(rows.count == 1 ? "Add \(rows[0].name) to \(main.name)" : "Add \(rows.count) sounds to \(main.name)") { p in
            p.update(mainID) { $0.stackCollapsed = false }
            p.tracks.append(contentsOf: rows)
            p.normalizeStacks()
        }
        flash("\(rows.count) SOUND\(rows.count == 1 ? "" : "S") → \(main.name)" + (built.skipped > 0 ? " · \(built.skipped) SKIPPED" : ""))
        return rows.count
    }

    /// A sound dropped straight onto a lane: the lane plays it from now on (its steps, clips,
    /// Audio FX, fader and pan stay). The lane takes the sound's name. One undo step.
    @discardableResult
    func replaceSequencerSound(_ payload: DragPayload, rowID: UUID) -> Bool {
        guard let row = project.track(rowID), project.isSequencerRow(rowID),
              let s = row.stackParentID.flatMap({ project.track($0)?.sequencer }) else { return false }
        guard let picked = importedSound(payload) else { return false }
        let slot = SequencerLanes.slot(file: picked.file, sound: picked.name, reusing: row.instrument)
        let name = picked.name.uppercased()
        edit("Sound \(name) on \(row.name)") { p in
            p.update(rowID) { t in
                // The new sound sits on C3: a lane from an older project (another root) moves its notes with it.
                let shift = NoteName.sampleRoot - Session.laneRoot(t)
                let moved = { (notes: [MidiNote]) in notes.map { n in var m = n; m.pitch = min(127, max(0, n.pitch + shift)); return m } }
                let pattern = Project.lanePattern(t, settings: s)
                if shift != 0 {
                    for i in t.regions.indices { t.regions[i].notes = moved(t.regions[i].notes) }
                }
                t.instrument = slot
                t.name = name
                var lane = t.seqLane ?? BeatLane()
                lane.pad = nil
                lane.sound = name
                lane.pattern = shift != 0 ? moved(pattern) : pattern
                t.seqLane = lane
            }
        }
        flash("\(name) → LANE")
        if !isTransportPlaying && !takeInProgress { auditionSequencerRow(rowID) }
        return true
    }

    /// Sounds picked in the Files app (the window's FILES key or a lane's menu): brought down from
    /// iCloud in the background first, then onto the lane (`rowID`, its first sound) or as new
    /// lanes. Never opens a cloud file on the main thread.
    func importSequencerFiles(_ urls: [URL], mainID: UUID, rowID: UUID? = nil) {
        guard !urls.isEmpty else { return }
        FileLoading.whenLocal(Array(urls.prefix(BeatSequencer.maxLanes)), bookmark: nil) { [weak self] ready in
            guard let self, let first = ready.first else { return }
            let payload = DragPayload(kind: .sample, fileURL: first, fileURLs: ready.count > 1 ? ready : nil)
            if let rowID, self.project.track(rowID) != nil {
                self.replaceSequencerSound(payload, rowID: rowID)
            } else {
                self.addSequencerRows(payload, to: mainID)
            }
        }
    }

    // MARK: From sounds already in the project (region and track menus)

    /// The distinct sounds of these audio regions, in order: (file, name).
    func audioSounds(ofRegions ids: [UUID]) -> [(url: URL, name: String)] {
        var out: [(url: URL, name: String)] = []
        var seen: Set<UUID> = []
        let picked = Set(ids)
        for t in project.tracks {
            for r in t.sortedRegions where picked.contains(r.id) && r.kind == .audio {
                guard let cid = r.audioClipID, !seen.contains(cid), let clip = project.audioClips.first(where: { $0.id == cid }) else { continue }
                seen.insert(cid)
                out.append((store.audioFolder.appendingPathComponent(clip.fileName), clip.name))
            }
        }
        return out
    }

    /// Create Sequencer Stack (region menu, track menu): every distinct sound in these audio
    /// regions becomes a lane. The audio stays. One undo step.
    @discardableResult
    func createSequencerStack(fromRegions ids: [UUID]) -> UUID? {
        let sounds = audioSounds(ofRegions: ids)
        guard let first = sounds.first else { flash("SELECT AUDIO REGIONS TO MAKE A STEP SEQUENCER"); return nil }
        let payload = DragPayload(kind: .sample, fileURL: first.url, fileURLs: sounds.map(\.url))
        var names: [URL: String] = [:]
        for s in sounds { names[s.url] = s.name }
        return createSequencerStack(payload, names: names)
    }

    /// The region menu's item: the picked audio regions when this one is among them, else this one.
    func createSequencerStack(fromRegion id: UUID) {
        let ids = selectedRegionIDs.contains(id) && selectedRegionIDs.count > 1 ? Array(selectedRegionIDs) : [id]
        createSequencerStack(fromRegions: ids)
    }

    /// The track menu's item: every audio region on these tracks.
    func createSequencerStack(fromTracks ids: [UUID]) {
        let picked = Set(ids)
        let regions = project.tracks.filter { picked.contains($0.id) }.flatMap { $0.regions.filter { $0.kind == .audio }.map(\.id) }
        createSequencerStack(fromRegions: regions)
    }

    /// Sample to Keyboard from an audio region: a new Quick Sampler track with its sound on C3.
    func sampleToKeyboard(regionID: UUID) {
        guard let s = audioSounds(ofRegions: [regionID]).first else { return }
        sampleToKeyboard(DragPayload(kind: .sample, fileURL: s.url), name: s.name)
    }

    // MARK: A lane's notes

    /// What the grid shows for a lane: its pattern's notes as steps.
    func sequencerCells(_ row: Track, settings s: BeatSequencer) -> [BeatCell] {
        BeatGrid.cells(Project.lanePattern(row, settings: s), count: s.steps)
    }

    /// The note a lane's sampler plays its sound at its own pitch: C3 for new lanes; lanes from
    /// older projects keep the root they were saved with.
    static func laneRoot(_ t: Track) -> Int {
        QuickSamplerStock.patch(from: t.instrument?.auState).rootKey
    }

    /// Writes a lane's pattern (`change` gets its notes and the pitch new steps take).
    static func writeLane(_ t: inout Track, settings s: BeatSequencer, _ change: ([MidiNote], Int) -> [MidiNote]) {
        let notes = Project.lanePattern(t, settings: s)
        let home = BeatGrid.lanePitch(notes, home: laneRoot(t))
        var lane = t.seqLane ?? BeatLane()
        lane.pattern = BeatGrid.trimmed(change(notes, home), count: s.steps)
        t.seqLane = lane
    }

    /// Changes one lane's notes. `live`: a drag in progress (screen only; `commitSequencerGesture`
    /// lands it as one undo step).
    private func changeLaneNotes(mainID: UUID, rowID: UUID, label: String, live: Bool = false, _ change: @escaping ([MidiNote], Int, BeatSequencer) -> [MidiNote]) {
        guard let s = project.track(mainID)?.sequencer, project.track(rowID) != nil else { return }
        let apply: (inout Project) -> Void = { p in
            p.update(rowID) { Session.writeLane(&$0, settings: s) { notes, home in change(notes, home, s) } }
        }
        if live { liveEdit(apply) } else { edit(label, apply) }
    }

    /// The stack's settings changed (and every lane's notes by `change`). One undo step, or live.
    private func changeSequencer(mainID: UUID, label: String, live: Bool = false, settings new: BeatSequencer? = nil,
                                 _ change: ((UUID, [MidiNote], Int, BeatSequencer) -> [MidiNote])? = nil) {
        guard let old = project.track(mainID)?.sequencer else { return }
        var s = new ?? old
        s.steps = BeatSequencer.fitSteps(s.steps)
        s.swing = min(0.5, max(0, s.swing))
        s.humanize = min(1, max(0, s.humanize))
        let rows = project.sequencerRows(mainID).map(\.id)
        let final = s
        let apply: (inout Project) -> Void = { p in
            p.update(mainID) { $0.sequencer = final }
            for id in rows {
                // Read with the old settings (an old lane's region), written with the new.
                p.update(id) { t in
                    let notes = Project.lanePattern(t, settings: old)
                    Session.writeLane(&t, settings: final) { _, home in change?(id, notes, home, final) ?? notes }
                }
            }
        }
        if live { liveEdit(apply) } else { edit(label, apply) }
    }

    // MARK: Step edits

    /// Lights or clears steps (a tap, or a paint drag along the lane). A step lit past the
    /// pattern's end makes the pattern long enough to hold it (16 → 32 → 64).
    func setSequencerSteps(mainID: UUID, rowID: UUID, steps: [Int], on: Bool, velocity: Int, live: Bool = false) {
        guard let s = project.track(mainID)?.sequencer else { return }
        let valid = steps.filter { $0 >= 0 && $0 < BeatSequencer.maxSteps }
        guard !valid.isEmpty else { return }
        if on, let last = valid.max(), last >= s.steps {
            var grown = s
            grown.steps = BeatGrid.stepsToFit(step: last, current: s.steps)
            changeSequencer(mainID: mainID, label: "Add steps", live: live, settings: grown) { id, notes, home, g in
                guard id == rowID else { return notes }
                var out = notes
                for i in valid { out = BeatGrid.withStep(out, i, on: true, velocity: velocity, pitch: home, count: g.steps) }
                return out
            }
            return
        }
        changeLaneNotes(mainID: mainID, rowID: rowID, label: on ? "Add steps" : "Clear steps", live: live) { notes, home, s in
            var out = notes
            for i in valid { out = BeatGrid.withStep(out, i, on: on, velocity: velocity, pitch: home, count: s.steps) }
            return out
        }
    }

    /// Pull down on a lit step: its note repeats (push up: fewer).
    func setSequencerRepeats(mainID: UUID, rowID: UUID, step: Int, repeats: Int, live: Bool = false) {
        changeLaneNotes(mainID: mainID, rowID: rowID, label: "Note repeat", live: live) { notes, _, s in
            BeatGrid.withRepeats(notes, step, repeats: repeats, count: s.steps)
        }
    }

    /// The velocity lane: drawn velocities (step → velocity) for a lane's lit steps. `live`: a drag
    /// in progress (`commitSequencerGesture` lands it as one undo step).
    func setSequencerVelocities(mainID: UUID, rowID: UUID, _ values: [Int: Int], live: Bool = false) {
        guard !values.isEmpty else { return }
        changeLaneNotes(mainID: mainID, rowID: rowID, label: "Step velocity", live: live) { notes, _, s in
            BeatGrid.withVelocities(notes, values, count: s.steps)
        }
    }

    /// The velocity lane's RANDOMIZE: every lit step of the lane gets a new velocity. One undo step.
    func randomizeSequencerVelocities(mainID: UUID, rowID: UUID) {
        let seed = UInt64.random(in: 1...UInt64.max)
        changeLaneNotes(mainID: mainID, rowID: rowID, label: "Randomize velocity") { notes, _, s in
            BeatGrid.randomVelocities(notes, count: s.steps, seed: seed)
        }
        let r = BeatGrid.randomVelocityRange
        flash("\(project.track(rowID)?.name ?? "LANE") · VELOCITY \(r.lowerBound)–\(r.upperBound)")
    }

    /// The end of a paint or repeat drag: everything it changed is one undo step.
    func commitSequencerGesture(_ label: String) {
        edit(label) { _ in }
    }

    /// The lane menu: Fill Every Step / Every 2 Steps / Every 4 Steps.
    func fillSequencerLane(mainID: UUID, rowID: UUID, every n: Int) {
        let velocity = noteVelocity
        changeLaneNotes(mainID: mainID, rowID: rowID, label: n == 1 ? "Fill every step" : "Fill every \(n) steps") { notes, home, s in
            BeatGrid.filled(notes, every: n, count: s.steps, velocity: velocity, pitch: home)
        }
    }

    /// ✕ / Clear Lane: every note of the lane's pattern gone.
    func clearSequencerRow(mainID: UUID, rowID: UUID) {
        changeLaneNotes(mainID: mainID, rowID: rowID, label: "Clear lane") { _, _, _ in [] }
    }

    /// CLEAR: every lane's notes gone. One undo step.
    func clearSequencerPattern(mainID: UUID) {
        changeSequencer(mainID: mainID, label: "Clear pattern") { _, _, _, _ in [] }
    }

    /// The lane's dice: a new part from a pattern of the loaded pattern's style that has this
    /// lane (a kit lane), or a sparse random part (a sound of your own).
    func randomizeSequencerLane(mainID: UUID, rowID: UUID) {
        guard let s = project.track(mainID)?.sequencer, let row = project.track(rowID) else { return }
        let style = DrumKitLibrary.pattern(named: s.patternName)?.style
        let key = row.seqLane?.pad?.laneKey
        let styles = Set(DrumKitLibrary.styles(for: DrumKitLibrary.mode(forKit: s.kitID)))
        let pool = DrumKitLibrary.patterns.filter { p in (style.map { p.style == $0 } ?? styles.contains(p.style)) && key.map { p.lanes[$0] != nil } == true }
        let pick = pool.randomElement()
        let seed = UInt64.random(in: 1...UInt64.max)
        changeLaneNotes(mainID: mainID, rowID: rowID, label: "Random lane") { _, home, s in
            if let key, let pick, let text = pick.lanes[key] {
                return BeatGrid.notes(fromPattern: text, key: key, pattern: pick, count: s.steps, pitch: Session.laneRoot(row))
            }
            return BeatGrid.randomPart(count: s.steps, pitch: home, seed: seed)
        }
    }

    /// HUMANIZE: every lane (or one lane) gets random velocity and small timing moves, written into
    /// its notes (so the piano roll shows them). Swing is separate and stays as it is.
    func humanizeSequencer(mainID: UUID, rowID: UUID? = nil) {
        guard let s = project.track(mainID)?.sequencer else { return }
        let amount = s.humanize
        if let rowID {
            let seed = UInt64.random(in: 1...UInt64.max)
            changeLaneNotes(mainID: mainID, rowID: rowID, label: "Humanize lane") { notes, _, s in
                BeatGrid.humanized(notes, amount: amount, count: s.steps, seed: seed)
            }
        } else {
            var seeds: [UUID: UInt64] = [:]
            for row in project.sequencerRows(mainID) { seeds[row.id] = UInt64.random(in: 1...UInt64.max) }
            changeSequencer(mainID: mainID, label: "Humanize") { id, notes, _, s in
                BeatGrid.humanized(notes, amount: amount, count: s.steps, seed: seeds[id] ?? 1)
            }
        }
        flash("HUMANIZE \(Int((amount * 100).rounded()))%")
    }

    /// QUANTIZE: every step (of every lane, or one lane) back on its 16th. Velocities stay.
    func quantizeSequencer(mainID: UUID, rowID: UUID? = nil) {
        if let rowID {
            changeLaneNotes(mainID: mainID, rowID: rowID, label: "Quantize lane") { notes, _, s in BeatGrid.quantized(notes, count: s.steps) }
        } else {
            changeSequencer(mainID: mainID, label: "Quantize") { _, notes, _, s in BeatGrid.quantized(notes, count: s.steps) }
        }
        flash("QUANTIZED TO 1/16")
    }

    /// COPY 1–2 → 3–4 (the window's title bar): bars 1–2 of every lane also play in bars 3–4 and
    /// the pattern becomes 64 steps. One undo step.
    func copySequencerBarsForward(mainID: UUID) {
        guard let old = project.track(mainID)?.sequencer else { return }
        var new = old
        new.steps = 64
        changeSequencer(mainID: mainID, label: "Copy bars 1–2 to 3–4", settings: new) { _, notes, _, _ in
            BeatGrid.copiedForward(notes, patternSteps: old.steps)
        }
        flash(old.steps <= 16 ? "BAR 1 COPIED TO BARS 2–4" : "BARS 1–2 COPIED TO 3–4")
    }

    // MARK: Pattern settings

    /// LENGTH 16 / 32 / 64: every lane's region loops the new length (a shorter one drops the
    /// steps past its end). One undo step.
    func setSequencerLength(mainID: UUID, steps: Int) {
        guard var s = project.track(mainID)?.sequencer else { return }
        s.steps = BeatSequencer.fitSteps(steps)
        changeSequencer(mainID: mainID, label: "Pattern \(s.steps) steps", settings: s)
        flash("\(s.steps) STEPS · \(s.bars) BAR\(s.bars == 1 ? "" : "S")")
    }

    func toggleSequencerSwing(mainID: UUID) {
        guard var s = project.track(mainID)?.sequencer else { return }
        s.swingOn.toggle()
        changeSequencer(mainID: mainID, label: s.swingOn ? "Swing on" : "Swing off", settings: s)
        flash(s.swingOn ? "SWING \(Int((s.swing * 200).rounded()))%" : "SWING OFF")
    }

    /// A knob turn (SWING or HUMANIZE amount): live while turning, one undo step at the end
    /// (`endSequencerAmount`). A swing change reaches the lanes' regions too.
    func setSequencerAmountLive(mainID: UUID, _ change: (inout BeatSequencer) -> Void) {
        guard let old = project.track(mainID)?.sequencer else { return }
        var new = old
        change(&new)
        new.swing = min(0.5, max(0, new.swing))
        new.humanize = min(1, max(0, new.humanize))
        guard new != old else { return }
        changeSequencer(mainID: mainID, label: "", live: true, settings: new)
    }

    func endSequencerAmount(_ label: String) {
        commitSequencerGesture(label)
    }

    // MARK: Kits and patterns

    /// KIT: every kit lane takes the new kit's sound for its pad (its notes stay); pads the stack
    /// has no lane for get one. A lane the kit has no sound for keeps its own. One undo step.
    func loadDrumKit(mainID: UUID, kitID: String) {
        guard let kit = DrumKitLibrary.kit(kitID), project.track(mainID)?.sequencer != nil else { return }
        let rows = project.sequencerRows(mainID)
        var swaps: [UUID: (slot: InstrumentSlot, sound: String)] = [:]
        var missing: Set<DrumPad> = []
        // A lane that is off with a clip out has handed its sound to the clip: the kit leaves it.
        let handedOver = Set(rows.filter { r in r.seqLane.map { !$0.isOn && $0.newestClip(in: r.regions) != nil } ?? false }.map(\.id))
        for sound in kit.sounds {
            guard let pad = DrumPad(rawValue: sound.pad) else { continue }
            if let row = rows.first(where: { $0.seqLane?.pad == pad }) {
                guard !handedOver.contains(row.id) else { continue }
                guard let url = DrumKitLibrary.sampleURL(sound.file), let file = QuickSamplerHost.importFile(url) else { continue }
                swaps[row.id] = (SequencerLanes.slot(file: file, sound: sound.name, reusing: row.instrument), sound.name.uppercased())
            } else {
                missing.insert(pad)
            }
        }
        let room = max(0, BeatSequencer.maxLanes - rows.count)
        let added = Array(SequencerLanes.kitLanes(kit, pads: missing, mainID: mainID, firstColor: rows.count + 1).prefix(room))
        guard !swaps.isEmpty || !added.isEmpty else {
            flash(handedOver.isEmpty ? "COULDN'T READ \(kit.name)'S SOUNDS" : "EVERY LANE HAS HANDED ITS SOUND TO A CLIP · TURN ONE ON FOR THE KIT")
            return
        }
        edit("Kit \(kit.name)") { p in
            p.update(mainID) { $0.sequencer?.kitID = kit.id; $0.stackCollapsed = false }
            for (id, swap) in swaps {
                p.update(id) { t in
                    t.instrument = swap.slot
                    t.seqLane?.sound = swap.sound
                }
            }
            p.tracks.append(contentsOf: added)
            p.normalizeStacks()
        }
        let kept = rows.filter { r in r.seqLane?.pad != nil && swaps[r.id] == nil && !handedOver.contains(r.id) }.count
        flash("KIT \(kit.name)" + (added.isEmpty ? "" : " · \(added.count) NEW LANE\(added.count == 1 ? "" : "S")")
              + (kept > 0 ? " · \(kept) KEPT THEIR SOUND" : "")
              + (handedOver.isEmpty ? "" : " · \(handedOver.count) WITH CLIPS KEPT THEIR SOUND"))
    }

    /// PATTERN: the kit lanes' notes come from the pattern (kit lanes it has no part for are
    /// cleared; your own sounds stay as they are), and its swing turns SWING on at its amount.
    /// A part for a pad the stack has no lane for adds that lane from the loaded kit. The song's
    /// tempo stays. One undo step.
    func loadDrumPattern(mainID: UUID, name: String) {
        guard let pattern = DrumKitLibrary.pattern(named: name), let old = project.track(mainID)?.sequencer else { return }
        var s = old
        s.patternName = pattern.name
        let swing = BeatGrid.swingFraction(mpcPercent: pattern.swing)
        s.swingOn = swing > 0.001
        if s.swingOn { s.swing = swing }
        let rows = project.sequencerRows(mainID)
        let have = Set(rows.compactMap { $0.seqLane?.pad })
        let wanted = Set(pattern.lanes.keys.compactMap { DrumPad.laneKeys[$0] })
        let kit = DrumKitLibrary.kit(s.kitID) ?? DrumKitLibrary.kits.first
        let room = max(0, BeatSequencer.maxLanes - rows.count)
        var added = kit.map { Array(SequencerLanes.kitLanes($0, pads: wanted.subtracting(have), mainID: mainID, firstColor: rows.count + 1).prefix(room)) } ?? []
        let final = s
        func part(_ pad: DrumPad?, _ notes: [MidiNote], root: Int) -> [MidiNote] {
            SequencerLanes.part(pattern, pad: pad, notes: notes, steps: final.steps, root: root)
        }
        for i in added.indices {
            let pad = added[i].seqLane?.pad
            let root = Session.laneRoot(added[i])
            Session.writeLane(&added[i], settings: final) { notes, _ in part(pad, notes, root: root) }
        }
        let newRows = added
        let ids = rows.map { ($0.id, $0.seqLane?.pad) }
        edit("Pattern \(pattern.name)") { p in
            p.update(mainID) { $0.sequencer = final; $0.stackCollapsed = false }
            for (id, pad) in ids {
                p.update(id) { t in
                    let root = Session.laneRoot(t)
                    let notes = Project.lanePattern(t, settings: old)
                    Session.writeLane(&t, settings: final) { _, _ in part(pad, notes, root: root) }
                }
            }
            p.tracks.append(contentsOf: newRows)
            p.normalizeStacks()
        }
        let missing = wanted.subtracting(have).count - newRows.count
        flash("\(pattern.name) · \(Int(pattern.bpm.rounded())) BPM FEEL" + (missing > 0 ? " · \(missing) PART\(missing == 1 ? "" : "S") WITHOUT A SOUND" : ""))
    }

    // MARK: Lanes

    /// The green lamp: the lane's sound plays in the sequencer or not. Only the sequencer's: the
    /// track in the arrangement is never muted or turned off by it. Back ON, the clips the lane made
    /// are held quiet while the window is open (UPDATE or NEW hands the steps over again); OFF, they
    /// play as they are. One undo step.
    func toggleSequencerLane(_ rowID: UUID) {
        guard let row = project.track(rowID), project.isSequencerRow(rowID) else { return }
        let on = !(row.seqLane?.isOn ?? true)
        edit(on ? "Lane on" : "Lane off") { p in
            p.update(rowID) { t in
                var lane = t.seqLane ?? BeatLane()
                lane.soundOff = !on
                t.seqLane = lane
            }
        }
        let held = on && row.seqLane?.newestClip(in: row.regions) != nil
        flash("\(row.name) " + (on ? (held ? "ON · ITS CLIP IS QUIET · UPDATE OR NEW" : "ON") : "OFF"))
    }

    /// Tapping a lane's name: hear its sound (on its own track, through its plug-ins).
    func auditionSequencerRow(_ rowID: UUID) {
        guard let row = project.track(rowID) else { return }
        let root = Session.laneRoot(row)
        let pitch = project.track(row.stackParentID ?? rowID)?.sequencer.map { s in
            BeatGrid.lanePitch(Project.lanePattern(row, settings: s), home: root)
        } ?? root
        auditionBriefly([(pitch, noteVelocity)], trackID: rowID, seconds: 0.4)
    }

    /// Lighting a step: heard only while the transport is stopped. While playing (or recording)
    /// the new step plays when the playhead reaches it, so it never sounds twice.
    func auditionAddedStep(_ rowID: UUID) {
        guard previewsAddedNotes else { return }
        auditionSequencerRow(rowID)
    }

    /// PIANO ROLL hands the steps over: every lane with steps that is ON (the toolbar), or one lane
    /// (its ROLL / NEW), gets its pattern as a new MIDI clip, all at one place
    /// (`BeatGrid.placeBeat`): the cycle's start the first time and whenever the cycle markers have
    /// moved, else right after the last clips; never on top of a clip a lane already has there
    /// (`BeatGrid.freePlaceBeat`: both would play). Those lanes turn OFF (the clip has the pattern
    /// now; the sequencer never edits it). The window closes (so the clips are heard) and the piano
    /// roll opens on the pressed lane's clip (or the first one placed). One undo step.
    /// ROLL on a lane that is off with a clip out makes nothing: it opens that clip.
    /// `rowID`: that lane only (ROLL, NEW). `focus`: the toolbar's picked lane, opened if it got a clip.
    func placeSequencerClips(mainID: UUID, rowID: UUID? = nil, focus: UUID? = nil) {
        guard let main = project.track(mainID), let s = main.sequencer else { return }
        if let rowID, let row = project.track(rowID), let lane = row.seqLane, !lane.isOn, let clip = lane.newestClip(in: row.regions) {
            openSequencerClip(mainID: mainID, rowID: rowID, clipID: clip.id)
            return
        }
        let rows = project.sequencerRows(mainID).filter { r in
            (rowID.map { r.id == $0 } ?? (r.seqLane?.isOn ?? true)) && !Project.lanePattern(r, settings: s).isEmpty
        }
        guard !rows.isEmpty else { flash(rowID == nil ? "LIGHT SOME STEPS ON A LANE THAT IS ON FIRST" : "LIGHT SOME STEPS FIRST"); return }
        let tr = project.transport
        let hasCycle = tr.loopEndBeats > tr.loopStartBeats + 1e-9
        let cycleStart = hasCycle ? tr.loopStartBeats : BeatGrid.barStart(playheadBeats, beatsPerBar: beatsPerBar)
        let cycleEnd = hasCycle ? tr.loopEndBeats : cycleStart
        let wanted = BeatGrid.placeBeat(cycleStart: cycleStart, cycleEnd: cycleEnd, placedCycle: s.placedCycle, next: s.nextPlaceBeat)
        let taken: [(start: Double, end: Double)] = rows.flatMap { row in
            row.regions.filter { $0.kind == .midi }.map { r -> (start: Double, end: Double) in (r.startBeats, r.endBeats) }
        }
        let at = BeatGrid.freePlaceBeat(wanted, length: s.patternLengthBeats, beatsPerBar: beatsPerBar, taken: taken)
        var clips: [UUID: Region] = [:]
        for row in rows { clips[row.id] = BeatGrid.clip(name: row.name, notes: Project.lanePattern(row, settings: s), settings: s, at: at) }
        let end = at + s.patternLengthBeats
        let placed = clips
        edit(rowID == nil ? "Piano Roll clips" : "New clip") { p in
            p.update(mainID) { $0.sequencer?.nextPlaceBeat = end; $0.sequencer?.placedCycle = [cycleStart, cycleEnd] }
            for (id, clip) in placed {
                p.update(id) { t in
                    t.regions.append(clip)
                    var lane = t.seqLane ?? BeatLane()
                    lane.clipIDs = (lane.clipIDs ?? []) + [clip.id]
                    lane.soundOff = true
                    t.seqLane = lane
                }
            }
        }
        growSong(to: end)
        let open = (rowID ?? focus).flatMap { id in placed[id].map { (id, $0.id) } } ?? rows.first.flatMap { r in placed[r.id].map { (r.id, $0.id) } }
        if let (id, clipID) = open { openSequencerClip(mainID: mainID, rowID: id, clipID: clipID) }
        let bar = Int((at / beatsPerBar + 1e-9).rounded(.down)) + 1
        flash("\(placed.count) CLIP\(placed.count == 1 ? "" : "S") AT BAR \(bar) · PIANO ROLL")
    }

    /// UPDATE (a lane back on with a clip out): the lane's newest clip takes its steps again
    /// (`BeatGrid.updated`: its place stays; it never runs into the next clip) and the lane turns
    /// OFF, so the clip plays again. Opens it in the piano roll. One undo step.
    func updateSequencerClip(mainID: UUID, rowID: UUID) {
        guard let s = project.track(mainID)?.sequencer, let row = project.track(rowID),
              let clip = row.seqLane?.newestClip(in: row.regions) else { return }
        let notes = Project.lanePattern(row, settings: s)
        guard !notes.isEmpty else { flash("LIGHT SOME STEPS FIRST"); return }
        let next = row.regions.filter { $0.kind == .midi && $0.id != clip.id && $0.startBeats > clip.startBeats + 1e-9 }.map(\.startBeats).min()
        let new = BeatGrid.updated(clip, notes: notes, settings: s, nextStart: next)
        edit("Update clip") { p in
            p.update(rowID) { t in
                t.update(region: clip.id) { $0 = new }
                t.seqLane?.soundOff = true
            }
        }
        openSequencerClip(mainID: mainID, rowID: rowID, clipID: clip.id)
        let bar = Int((clip.startBeats / beatsPerBar + 1e-9).rounded(.down)) + 1
        flash("\(row.name) CLIP AT BAR \(bar) UPDATED · PIANO ROLL")
    }

    /// The window closes (so the clips are heard) and the piano roll opens on the clip.
    private func openSequencerClip(mainID: UUID, rowID: UUID, clipID: UUID) {
        if trackWindows.sequencers.contains(mainID) { trackWindows.sequencers.remove(mainID) }
        select(rowID)
        selectedRegionIDs = [clipID]
        selectedRegionID = clipID
        editorOpen = true
    }

    /// Remove Lane: the lane's track goes (one undo step). A lane that made clips leaves the stack
    /// instead, as a plain Quick Sampler track with its clips, sound, plug-ins, fader and pan, right
    /// under the stack: the clips are not the steps, so they stay in the song.
    func removeSequencerRow(_ rowID: UUID) {
        guard let row = project.track(rowID), project.isSequencerRow(rowID),
              row.regions.contains(where: { $0.kind == .midi }) else { deleteTracks([rowID]); return }
        let mainID = row.stackParentID
        edit("Remove lane, keep clips") { p in
            guard let i = p.tracks.firstIndex(where: { $0.id == rowID }) else { return }
            var t = p.tracks.remove(at: i)
            t.stackParentID = nil
            t.seqLane = nil
            t.icon = "pianokeys"
            if let m = mainID, case .bus(let b) = t.output, b == m { t.output = .automatic }
            let after = p.tracks.lastIndex { $0.id == mainID || $0.stackParentID == mainID } ?? (p.tracks.count - 1)
            p.tracks.insert(t, at: min(p.tracks.count, after + 1))
            p.normalizeStacks()
        }
        flash("\(row.name) LEFT THE SEQUENCER · ITS CLIPS STAY ON THEIR OWN TRACK")
    }

    // MARK: The Step Sequencer window

    static let sequencerFrameKey = "DAWBREAKER.StepSequencerWindowFrame.v2"

    /// The step sequencer whose main is the editor's track: E opens its window. A lane (or a
    /// lane's region) is a MIDI track like any other, so E opens it in the piano roll.
    var editorSequencerID: UUID? {
        guard let id = editorTrackID, let t = project.track(id), t.sequencer != nil, t.stackKind == .summing else { return nil }
        return id
    }

    /// The step sequencer whose window is showing (nil = none): the focused track's own (its
    /// main or one of its lanes is focused) when its window is open. Each sequencer keeps its
    /// own window (Model/TrackWindows.swift).
    var floatingSequencerID: UUID? {
        trackWindows.shownSequencer(focus: windowTrackID) { project.sequencerMainID(for: $0) }
    }

    /// Opens the window; it starts 2 bars wide every time (stretch it for 4 bars), where
    /// this sequencer's window was last left. The sequencer takes the focus unless its main or
    /// one of its lanes has it, so the window opens among its own track's windows.
    func openSequencerWindow(_ mainID: UUID) {
        guard project.track(mainID)?.sequencer != nil else { return }
        popUpsHidden = false                 // hidden pop-up windows (Shift-V) come back with it
        if windowTrackID.flatMap({ project.sequencerMainID(for: $0) }) != mainID { select(mainID) }
        if !trackWindows.sequencers.contains(mainID), var f = sequencerWindowFrame(mainID) {
            f.size.width = BeatWindowGeometry.twoBarWidth
            trackWindows.sequencerFrames[mainID] = f
        }
        trackWindows.sequencers.insert(mainID)
    }

    /// ✕ / E again: the showing sequencer's window closes.
    func closeSequencerWindow() {
        if let m = floatingSequencerID { trackWindows.sequencers.remove(m) }
    }

    /// Whether the Editors key is lit: the Step Sequencer window for a sequencer's main, the
    /// Editors pane for everything else.
    var editorKeyLit: Bool { editorSequencerID != nil ? floatingSequencerID != nil : editorOpen }

    /// A clip tile (mixer) or anything else that shows a track's editor.
    func showEditor() {
        if let m = editorSequencerID { openSequencerWindow(m) } else { editorOpen = true }
    }
}
