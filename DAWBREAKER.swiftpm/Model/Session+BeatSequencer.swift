// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - The Step Sequencer (rebuilt from scratch 2026-11-09)
//
// A step sequencer is a Summing Stack: its main (SEQ n, a `.bus` that hosts Audio FX, sends and
// automation) carries `BeatSequencer`; each subtrack is one LANE, a software instrument track with
// Q-Sampler (one shot, its sound on C3), its own Audio FX, fader and pan. A lane's steps are
// notes kept in the lane (`BeatLane.pattern`, Model/BeatGrid.swift), never a clip on its own:
//
//   Steps and clips are separate things. The steps are for getting the pattern and sounds
//   together; a clip PIANO ROLL makes is edited only in the piano roll from then on (pitch,
//   velocity in its notes; volume, pan, plug-ins on the lane's track, like any Q-Sampler track).
//
//   Hearing it   a lane's track plays from ONE source, never both (Model/PlaybackModes.swift):
//                Song Mode, its clips when it has any in the arrangement (the lane is bypassed and
//                its lamp drawn dimmed with the reason in its name bar), else its pattern on a loop
//                (through the cycle when Cycle is on, else from bar 1). Pattern Mode, its pattern
//                only (`Project.playedRegions`, what the engine plays). The window is only a view:
//                open, hidden or closed, the lanes play the same.
//   The lamp     a lane's green lamp is the sequencer's own on / off (`BeatLane.soundOff`). It never
//                mutes or turns off the track in the arrangement. Song Mode, a bypassed lane's lamp
//                plays its pattern over the arrangement instead (`BeatLane.overrides`) until Back
//                to Arrangement (control bar, Shift-B).
//   PIANO ROLL   (toolbar: every lane whose steps play; ROLL: that lane) turns the pattern into an
//                independent MIDI clip per lane with steps (editing the steps never changes it),
//                gives those tracks back to the arrangement and opens the pressed lane's clip in
//                the piano roll (the window closes). Each lane's clip lands on its own track at
//                the cycle's first bar, or after that lane's own clips there; other lanes' clips
//                never move it. A lane playing its steps with a clip out shows UPDATE (the newest
//                clip takes the steps again) and NEW (another clip) instead of ROLL.
//   Remove Lane  a lane that made clips leaves the stack as a plain Q-Sampler track with them.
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
//   HALF TIME    the pattern plays at half speed (each step an 1/8, twice the bars, same tempo):
//                the loop, the playhead and PIANO ROLL / UPDATE clips follow; the steps never change.
//   SWING        played by the loop and the clips (`Region.swing`), never written into the notes.
//   HUMANIZE     written into the notes: random velocity and small timing moves.
//   VELOCITY     the window's velocity lane (the picked lane's steps): drag to draw, RANDOMIZE.
//
// The stack is a normal Summing Stack (Model/TrackStacks.swift): collapse, mute / solo, Flatten,
// Delete, Save Patch all work. A lane's notes are pads, so Scale Lock leaves them alone.

/// A pending recording is a snapshot, not a live reference to whatever project happens to be
/// selected when the dialog closes. The destination and heard pattern are fixed at Record.
struct SequencerRecordOffer {
    let before: Project
    let mainID: UUID
    let range: BeatGrid.RecordSpan
    let nextFree: BeatGrid.RecordSpan?
    let clips: [UUID: Region]
    let automation: [UUID: [SequencerParameterCapture]]
    let overlapCount: Int
    let automationOverlapCount: Int

    var message: String {
        let noun = overlapCount == 1 ? "clip" : "clips"
        let meter = Double(before.timeSignature.beatsPerBar)
        let bar = Int((range.start / meter + 1e-9).rounded(.down)) + 1
        let move: String
        if let nextFree {
            let nextBar = Int((nextFree.start / meter + 1e-9).rounded(.down)) + 1
            move = "Next Free Range records at bar \(nextBar), keeping existing clips. "
        } else { move = "No later range is free. " }
        let automation = automationOverlapCount > 0 ? " and \(automationOverlapCount) automation lane(s)" : ""
        return "The range at bar \(bar) overlaps \(overlapCount) MIDI \(noun)" + automation + ". " + move
            + "Replace Range replaces only that time, keeping content on either side. Both choices can be undone."
    }
}

struct SequencerParameterCapture {
    let lane: AutomationLane
    let base: Double
    let points: [AutomationPoint]
}

enum SequencerRecordChoice: Equatable { case replaceRange, nextFreeRange }

extension Track {
    /// The persisted value that an automation-free segment of the song already plays.
    /// A removed or unsupported target has no baseline; never replace its state with a guess.
    func sequencerRecordBase(_ target: AutomationTarget) -> Double? {
        switch target {
        case .volume: return faderDecibels
        case .pan: return pan
        case .send(let index): return index >= 0 && sendLevels.indices.contains(index) ? sendLevels[index] : nil
        case .dryWet(let instance): return rack.slot(withInstance: instance)?.slot.dryWet
        case .parameter(let instance, let id):
            if let f = rack.slot(withInstance: instance), let spec = f.slot.automationSpec(id) {
                return f.slot.parameters[id] ?? spec.defaultValue
            }
            if let f = midiRack.slot(withInstance: instance), let spec = f.slot.midiDescriptor?.spec(id) {
                return f.slot.parameters[id] ?? spec.defaultValue
            }
            if let i = instrument, i.instanceID == instance, let spec = i.automationSpec(id) {
                return i.parameters[id] ?? spec.defaultValue
            }
            return nil
        default: return nil
        }
    }
}

extension Project {
    /// The step sequencer a track belongs to: its own id for a main, the main's for a lane.
    func sequencerMainID(for id: UUID) -> UUID? {
        guard let t = track(id) else { return nil }
        if t.sequencer != nil && t.stackKind == .summing { return id }
        if let p = t.stackParentID, let main = track(p), main.sequencer != nil, main.stackKind == .summing, t.kind == .midi { return p }
        return nil
    }

    /// What a track plays (Model/PlaybackModes.swift): Song Mode, its clips; a sequencer lane plays
    /// from ONE source, its clips or its steps on a loop (through the cycle when Cycle is on, else
    /// from bar 1 to the song's end), never both (`BeatGrid.lanePlays`). Pattern Mode, only the
    /// lanes' steps: every other clip is held quiet. The window is only a view: open, hidden or
    /// closed, the lanes play the same.
    func playedRegions(_ t: Track) -> [Region] {
        guard t.kind == .midi, let mainID = t.stackParentID,
              let main = track(mainID), main.stackKind == .summing, let s = main.sequencer else {
            return playbackMode == .pattern && t.kind == .midi ? BeatGrid.quieted(t.regions) : t.regions
        }
        return BeatGrid.lanePlays(regions: t.regions, lane: playingLane(t), mode: laneMode(mainID)) {
            let span = BeatGrid.auditionSpan(cycleOn: transport.loopEnabled, cycleStart: transport.loopStartBeats,
                                             cycleEnd: transport.loopEndBeats, songEnd: songEndBeats)
            return sequencerAudition(t, settings: s, start: span.start, end: span.end)
        }
    }

    /// A clip held quiet right now (Pattern Mode, or its lane playing its steps over it): the
    /// arrangement draws it dimmed.
    func clipHeldQuiet(_ regionID: UUID, on t: Track) -> Bool {
        guard t.seqLane != nil, t.stackParentID != nil, isSequencerRow(t.id) else { return playbackMode == .pattern && t.kind.isTrack }
        return BeatGrid.heldQuiet(regionID, lane: playingLane(t), regions: t.regions, mode: laneMode(t.stackParentID))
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
    /// pattern hands them over (its clips are its clips, as if PIANO ROLL had just been pressed),
    /// so a hit never plays twice. Songs from before 2026-11-14 (one lamp for both the steps and
    /// the clips): a lane that was OFF with clips gives the arrangement its track with the lamp
    /// back on (its steps sound in Pattern Mode); one that was ON with clips overrides them, as it
    /// played. The lane's track mute stays as it was saved.
    mutating func migrateLanePatterns() {
        for i in tracks.indices where isSequencerRow(tracks[i].id) {
            guard let p = tracks[i].stackParentID, let s = track(p)?.sequencer else { continue }
            var lane = tracks[i].seqLane ?? BeatLane()
            if lane.pattern == nil { lane.pattern = Project.lanePattern(tracks[i], settings: s) }
            let clips = tracks[i].sortedRegions.filter { $0.kind == .midi }.map(\.id)
            if lane.soundOff == nil {
                lane.clipIDs = clips
                lane.soundOff = !clips.isEmpty
            }
            if lane.overrides == nil {
                if clips.isEmpty {
                    lane.overrides = false
                } else {
                    lane.overrides = lane.isOn
                    lane.soundOff = false
                }
            }
            tracks[i].seqLane = lane
        }
    }

    /// A lane leaves its sequencer as a plain Q-Sampler track with its clips, sound, plug-ins,
    /// fader and pan, right under the stack (Remove Lane on a lane with clips; a kit change).
    mutating func releaseSequencerRow(_ rowID: UUID, from mainID: UUID?) {
        guard let i = tracks.firstIndex(where: { $0.id == rowID }) else { return }
        var t = tracks.remove(at: i)
        t.stackParentID = nil
        t.seqLane = nil
        t.icon = "pianokeys"
        if let m = mainID, case .bus(let b) = t.output, b == m { t.output = .automatic }
        let after = tracks.lastIndex { $0.id == mainID || $0.stackParentID == mainID } ?? (tracks.count - 1)
        tracks.insert(t, at: min(tracks.count, after + 1))
    }

    /// A step sequencer's lanes, top to bottom.
    func sequencerRows(_ mainID: UUID) -> [Track] {
        tracks.filter { $0.stackParentID == mainID && $0.kind == .midi }
    }

    /// Pad addresses must survive Scale Lock and Song Transpose unchanged, so the
    /// recorded pad is the one played back.
    func isPadTrack(_ id: UUID) -> Bool { isSequencerRow(id) || playsBreaKing(id) || playsQuickSamplerSlices(id) }

    /// Only slice mode uses MIDI addresses as chop indices; pitched sampler modes
    /// retain normal scale lock and song transpose.
    func playsQuickSamplerSlices(_ id: UUID) -> Bool {
        guard let slot = track(id)?.instrument, slot.source.internalTypeID == QuickSamplerStock.typeID,
              let data = slot.auState else { return false }
        return QSSliceAddressCache.isSlice(data)
    }

    /// A track with BreaKing as its instrument: every note is a pad, so even notes the piano roll
    /// puts down never snap to the scale (a lane's clip does, Session.scaleLockMask).
    func playsBreaKing(_ id: UUID) -> Bool {
        guard let slot = track(id)?.instrument, case .internalModule(let typeID) = slot.source else { return false }
        return typeID == BreaKingStock.typeID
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
        case .plugin, .midiFile: return []
        }
    }
}

/// Lanes and patterns as data, for the Session's Step Sequencer edits.
enum SequencerLanes {
    /// Q-Sampler, one shot, on this file (in the lane's own slot when it already has Q-Sampler).
    static func slot(file: String, sound: String, reusing old: InstrumentSlot?, masterPitchDrum: Bool? = nil,
                     masterPitchBaked: Int? = nil) -> InstrumentSlot {
        var patch = QuickSamplerHost.patch(fileName: file, sampleName: sound)   // a One Shot, un-edited
        patch.masterPitchDrum = masterPitchDrum
        patch.masterPitchBakedSemitones = masterPitchBaked
        var slot = old.flatMap { o -> InstrumentSlot? in
            if case .internalModule(let id) = o.source, id == QuickSamplerStock.typeID { return o }
            return nil
        } ?? InstrumentSlot(source: .internalModule(typeID: QuickSamplerStock.typeID))
        slot.auState = QuickSamplerStock.encode(patch)
        return slot
    }

    /// A lane's track (no clips, an empty pattern), the sound already copied into the Audio folder.
    static func track(name: String, file: String, sound: String, pad: DrumPad?, mainID: UUID, colorIndex: Int, home: Int? = nil,
                      masterPitchDrum: Bool? = nil, masterPitchBaked: Int? = nil) -> Track {
        var t = Track(name: name.uppercased(), kind: .midi)
        t.instrument = slot(file: file, sound: sound, reusing: nil,
                            masterPitchDrum: masterPitchDrum ?? pad.map { $0 != .bass808 }, masterPitchBaked: masterPitchBaked)
        t.stackParentID = mainID
        t.icon = "square.grid.3x3.fill"
        t.color = TrackColor.allCases[colorIndex % TrackColor.allCases.count]
        t.seqLane = BeatLane(pad: pad, sound: sound.uppercased(), pattern: [], soundOff: false, clipIDs: [], overrides: false, home: home)
        return t
    }

    /// A kit's sounds as new lanes (one per sound, in pad order), each copied into the Audio folder.
    /// The 808 lane starts on the key's root in octave 3 (`keyRoot`: the project key's root, 0 = C).
    static func kitLanes(_ kit: DrumKit, pads: Set<DrumPad>? = nil, mainID: UUID, firstColor: Int, keyRoot: Int) -> [Track] {
        var rows: [Track] = []
        for sound in kit.sounds.sorted(by: { $0.pad < $1.pad }) {
            guard let pad = DrumPad(rawValue: sound.pad), pads?.contains(pad) ?? true,
                  let url = DrumKitLibrary.sampleURL(sound.file), let file = QuickSamplerHost.importFile(url) else { continue }
            rows.append(track(name: pad.title, file: file, sound: sound.name, pad: pad, mainID: mainID, colorIndex: firstColor + rows.count,
                              home: pad == .bass808 ? BeatGrid.bassHome(keyRoot: keyRoot) : nil))
        }
        return rows
    }

    /// The lanes that leave the sequencer when a kit or pattern loads (`BeatGrid.laneStaysForKit`),
    /// top to bottom. `keepStepped`: a lane with steps of its own stays (a kit change keeps notes).
    static func lanesWithoutSound(_ rows: [Track], kitPads: Set<DrumPad>, patternPads: Set<DrumPad>? = nil,
                                  settings: BeatSequencer? = nil, keepStepped: Bool = false) -> [UUID] {
        rows.filter { r in
            let stepped = keepStepped && settings.map { !Project.lanePattern(r, settings: $0).isEmpty } == true
            return !BeatGrid.laneStaysForKit(r.seqLane, kitPads: kitPads, patternPads: patternPads, hasSteps: stepped)
        }.map(\.id)
    }

    /// The loaded pattern's pads (nil: no pattern loaded).
    static func patternPads(_ s: BeatSequencer?) -> Set<DrumPad>? {
        s?.patternName.flatMap { DrumKitLibrary.pattern(named: $0) }.map(BeatGrid.patternPads)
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

    /// The lanes a payload's sounds become (each referenced or copied, QuickSamplerHost.importFile).
    private func seqLanes(_ payload: DragPayload, names: [URL: String] = [:], masterPitchSources: [URL: (drum: Bool, baked: Int?, noTranspose: Bool)] = [:],
                          mainID: UUID, room: Int, firstColor: Int) -> (rows: [Track], skipped: Int) {
        payload.withScope { () -> (rows: [Track], skipped: Int) in
            let files = payload.soundFiles()
            var rows: [Track] = []
            var skipped = max(0, files.count - room)
            for url in files.prefix(max(0, room)) {
                let name = names[url] ?? url.deletingPathExtension().lastPathComponent
                guard let file = QuickSamplerHost.importFile(url, scope: payload.scopeBookmark) else { skipped += 1; continue }
                let source = masterPitchSources[url]
                var row = SequencerLanes.track(name: name, file: file, sound: name, pad: nil, mainID: mainID, colorIndex: firstColor + rows.count,
                                               masterPitchDrum: source?.drum ?? MasterPitchRules.importedDrumClassification(url, scope: payload.scopeBookmark),
                                               masterPitchBaked: source?.baked)
                row.playback.noTranspose = source?.noTranspose ?? false
                rows.append(row)
            }
            return (rows, skipped)
        }
    }

    /// A new main (SEQ n), not yet in the project: 32 steps (2 bars). `offset`: how many other
    /// new mains come before it in the same edit (Create New Track's Number of Tracks).
    func newSeqMain(offset: Int = 0) -> Track {
        let count = project.tracks.filter { $0.sequencer != nil }.count + 1 + offset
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
        let rows = SequencerLanes.kitLanes(kit, mainID: main.id, firstColor: 1, keyRoot: project.key.root)
        guard !rows.isEmpty else { flash("COULDN'T READ THE KIT'S SOUNDS"); return nil }
        insertSeqStack(main: main, rows: rows, label: "New Step Sequencer")
        flash("\(main.name) · \(kit.name) · \(rows.count) LANES")
        applyDefaultStepTemplate(mainID: main.id)
        return main.id
    }

    /// Sounds → a new step sequencer at the bottom. One undo step. (`names`: lane names for files
    /// whose own name isn't the sound's, like project audio.)
    @discardableResult
    func createSequencerStack(_ payload: DragPayload, names: [URL: String] = [:],
                              masterPitchSources: [URL: (drum: Bool, baked: Int?, noTranspose: Bool)] = [:]) -> UUID? {
        let main = newSeqMain()
        let built = seqLanes(payload, names: names, masterPitchSources: masterPitchSources, mainID: main.id, room: BeatSequencer.maxLanes,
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
        let classification = payload.fileURL.flatMap { MasterPitchRules.importedDrumClassification($0, scope: payload.scopeBookmark) }
        let slot = SequencerLanes.slot(file: picked.file, sound: picked.name, reusing: row.instrument, masterPitchDrum: classification)
        let name = picked.name.uppercased()
        edit("Sound \(name) on \(row.name)") { p in
            p.update(rowID) { t in
                // The new sound sits on C3: a lane from an older project (another root) moves its notes with it.
                let shift = NoteName.sampleRoot - Session.laneSampleRoot(t)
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
    func audioSounds(ofRegions ids: [UUID]) -> [(url: URL, name: String, drum: Bool, baked: Int?, noTranspose: Bool)] {
        var out: [(url: URL, name: String, drum: Bool, baked: Int?, noTranspose: Bool)] = []
        var seen: Set<UUID> = []
        let picked = Set(ids)
        for t in project.tracks {
            for r in t.sortedRegions where picked.contains(r.id) && r.kind == .audio {
                guard let cid = r.audioClipID, !seen.contains(cid), let clip = project.audioClips.first(where: { $0.id == cid }) else { continue }
                seen.insert(cid)
                out.append((clipFileURL(clip), clip.name, project.masterPitchDrumSource(t, clip: clip), clip.masterPitchBakedSemitones, t.playback.noTranspose))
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
        var sources: [URL: (drum: Bool, baked: Int?, noTranspose: Bool)] = [:]
        for s in sounds { names[s.url] = s.name; sources[s.url] = (s.drum, s.baked, s.noTranspose) }
        return createSequencerStack(payload, names: names, masterPitchSources: sources)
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

    /// Sample to Keyboard from an audio region: a new Q-Sampler track with its sound on C3.
    func sampleToKeyboard(regionID: UUID) {
        guard let s = audioSounds(ofRegions: [regionID]).first else { return }
        sampleToKeyboard(DragPayload(kind: .sample, fileURL: s.url), name: s.name,
                         masterPitchDrum: s.drum, masterPitchBaked: s.baked, noTranspose: s.noTranspose)
    }

    // MARK: A lane's notes

    /// What the grid shows for a lane: its pattern's notes as steps.
    func sequencerCells(_ row: Track, settings s: BeatSequencer) -> [BeatCell] {
        BeatGrid.cells(Project.lanePattern(row, settings: s), count: s.steps)
    }

    /// The note a lane's new steps and pattern parts sit on: its own default (`BeatLane.home`, the
    /// 808 on the key's root) or else where its sampler plays the sound at its own pitch (C3 for
    /// new lanes; lanes from older projects keep the root they were saved with).
    static func laneRoot(_ t: Track) -> Int {
        t.seqLane?.home ?? laneSampleRoot(t)
    }

    /// Where a lane's sampler plays its sound at its own pitch.
    static func laneSampleRoot(_ t: Track) -> Int {
        QuickSamplerStock.patch(from: t.instrument?.auState).rootKey
    }

    /// Writes a lane's pattern (`change` gets its notes and the pitch new steps take).
    static func writeLane(_ t: inout Track, settings s: BeatSequencer, _ change: ([MidiNote], Int) -> [MidiNote]) {
        let notes = Project.lanePattern(t, settings: s)
        let home = BeatGrid.lanePitch(notes, home: laneRoot(t))
        var lane = t.seqLane ?? BeatLane()
        let oldIDs = Set(notes.map(\.id))
        var edited = change(notes, home)
        for i in edited.indices where !oldIDs.contains(edited[i].id) { edited[i].useNativeDefault() }
        lane.pattern = BeatGrid.trimmed(edited, count: Project.rowSteps(lane, s))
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

    /// Step Input (Model/StepInput.swift): one press into lane `rowID`'s step `step`, at the played
    /// pitch and velocity. One undo step. Returns the entered note's id.
    @discardableResult
    func enterSequencerStep(mainID: UUID, rowID: UUID, step: Int, pitch: Int, velocity: Int, adding: Bool, native: UMPVoice? = nil) -> UUID? {
        var added: UUID? = nil
        changeLaneNotes(mainID: mainID, rowID: rowID, label: "Step Input") { notes, _, s in
            var r = BeatGrid.withEnteredStep(notes, step, pitch: pitch, velocity: velocity, adding: adding, count: s.steps)
            added = r.id
            if let id = r.id, let native, let i = r.notes.firstIndex(where: { $0.id == id }) {
                r.notes[i].setRecordedVoice(on: native, off: native.noteOff())
            }
            return r.notes
        }
        return added
    }

    /// Step Input's Delete: the notes of the last entry leave the lane again. One undo step.
    func removeSequencerNotes(mainID: UUID, rowID: UUID, ids: Set<UUID>) {
        changeLaneNotes(mainID: mainID, rowID: rowID, label: "Delete Step") { notes, _, _ in notes.filter { !ids.contains($0.id) } }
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
        let bars = s.playedBars
        flash("\(s.steps) STEPS · \(bars) BAR\(bars == 1 ? "" : "S")\(s.halfTime ? " · HALF TIME" : "")")
    }

    func toggleSequencerSwing(mainID: UUID) {
        guard var s = project.track(mainID)?.sequencer else { return }
        s.swingOn.toggle()
        changeSequencer(mainID: mainID, label: s.swingOn ? "Swing on" : "Swing off", settings: s)
        flash(s.swingOn ? "SWING \(Int((s.swing * 200).rounded()))%" : "SWING OFF")
    }

    /// HALF TIME: the pattern plays at half speed (each step an 1/8, twice the bars) at the same
    /// project tempo; the steps stay as they are. One undo step.
    func toggleSequencerHalfTime(mainID: UUID) {
        guard var s = project.track(mainID)?.sequencer else { return }
        s.halfTime.toggle()
        s.rate = nil            // HALF TIME is the 1/8 rate; a rate picked on the menu gives way to it
        changeSequencer(mainID: mainID, label: s.halfTime ? "Half time on" : "Half time off", settings: s)
        let bars = s.playedBars
        flash(s.halfTime ? "HALF TIME · \(bars) BAR\(bars == 1 ? "" : "S")" : "HALF TIME OFF")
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

    /// KIT: the sequencer's lanes become the kit's sounds, one lane per sound, never an empty one:
    /// with a pattern loaded only the sounds it plays (plus any lane you put steps in), with none
    /// every sound of the kit. Every kit lane takes the new kit's sound for its pad (its notes
    /// stay), wanted pads the stack has no lane for get one, and every other lane leaves the
    /// sequencer (a kit lane the kit has no sound for or the pattern doesn't play, a sound of your
    /// own). A leaving lane with clips in the arrangement becomes a plain track right under the
    /// stack with its clips, sound, plug-ins, fader and pan, so the song keeps every clip. The
    /// kit's other sounds: ADD LANE. One undo step.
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
                swaps[row.id] = (SequencerLanes.slot(file: file, sound: sound.name, reusing: row.instrument, masterPitchDrum: pad != .bass808), sound.name.uppercased())
            } else {
                missing.insert(pad)
            }
        }
        let kitPads = Set(kit.sounds.compactMap { DrumPad(rawValue: $0.pad) })
        let current = project.track(mainID)?.sequencer
        let patternPads = SequencerLanes.patternPads(current)
        let leaving = SequencerLanes.lanesWithoutSound(rows, kitPads: kitPads, patternPads: patternPads, settings: current, keepStepped: true)
        missing = missing.intersection(BeatGrid.lanePads(kitPads: kitPads, patternPads: patternPads))
        let dropped = Set(leaving)
        let keepsClips = Set(rows.filter { dropped.contains($0.id) && BeatGrid.hasClips($0.regions) }.map(\.id))
        let staying = rows.filter { !dropped.contains($0.id) }
        let room = max(0, BeatSequencer.maxLanes - staying.count)
        let added = Array(SequencerLanes.kitLanes(kit, pads: missing, mainID: mainID, firstColor: staying.count + 1, keyRoot: project.key.root).prefix(room))
        guard !swaps.isEmpty || !added.isEmpty || !dropped.isEmpty else {
            flash(handedOver.isEmpty ? "COULDN'T READ \(kit.name)'S SOUNDS" : "EVERY LANE HAS HANDED ITS SOUND TO A CLIP · TURN ONE ON FOR THE KIT")
            return
        }
        let bassHome = BeatGrid.bassHome(keyRoot: project.key.root)
        let settings = project.track(mainID)?.sequencer
        edit("Kit \(kit.name)") { p in
            p.update(mainID) { $0.sequencer?.kitID = kit.id; $0.stackCollapsed = false }
            for (id, swap) in swaps {
                p.update(id) { t in
                    // The 808 starts on the key's root in octave 3: its notes move with that
                    // default (a lane already there keeps every note where it is).
                    let shift = t.seqLane?.pad == .bass808 ? bassHome - Session.laneRoot(t) : 0
                    if shift != 0, let settings {
                        Session.writeLane(&t, settings: settings) { notes, _ in
                            notes.map { n in var m = n; m.pitch = min(127, max(0, n.pitch + shift)); return m }
                        }
                    }
                    t.instrument = swap.slot
                    t.seqLane?.sound = swap.sound
                    if t.seqLane?.pad == .bass808 { t.seqLane?.home = bassHome }
                }
            }
            for id in leaving.reversed() where keepsClips.contains(id) { p.releaseSequencerRow(id, from: mainID) }   // each lands right under the stack: bottom first keeps their order
            p.tracks.removeAll { dropped.contains($0.id) && !keepsClips.contains($0.id) }
            p.tracks.append(contentsOf: added)
            p.normalizeStacks()
        }
        let deleted = dropped.subtracting(keepsClips)
        if !deleted.isEmpty {
            forgetRacks(deleted)
            if let sel = selectedChannelID, deleted.contains(sel) { select(mainID) }
        }
        let kept = staying.filter { r in r.seqLane?.pad != nil && swaps[r.id] == nil && !handedOver.contains(r.id) }.count
        flash("KIT \(kit.name)" + (added.isEmpty ? "" : " · \(added.count) NEW LANE\(added.count == 1 ? "" : "S")")
              + (deleted.isEmpty ? "" : " · \(deleted.count) LANE\(deleted.count == 1 ? "" : "S") REMOVED")
              + (keepsClips.isEmpty ? "" : " · \(keepsClips.count) WITH CLIPS MOVED OUT AS TRACKS")
              + (kept > 0 ? " · \(kept) KEPT THEIR SOUND" : "")
              + (handedOver.isEmpty ? "" : " · \(handedOver.count) WITH CLIPS KEPT THEIR SOUND"))
    }

    /// PATTERN: the lanes become the sounds the pattern plays: kit lanes take their part's notes,
    /// a part for a pad the stack has no lane for adds that lane from the loaded kit, and a kit
    /// lane the pattern doesn't play leaves (no lane sits there with no steps; with clips in the
    /// arrangement it becomes a plain track that keeps them). Your own sounds stay as they are.
    /// Its swing turns SWING on at its amount; the song's tempo stays. One undo step.
    func loadDrumPattern(mainID: UUID, name: String) {
        guard let pattern = DrumKitLibrary.pattern(named: name), let old = project.track(mainID)?.sequencer else { return }
        var s = old
        s.patternName = pattern.name
        let swing = BeatGrid.swingFraction(mpcPercent: pattern.swing)
        s.swingOn = swing > 0.001
        if s.swingOn { s.swing = swing }
        let rows = project.sequencerRows(mainID)
        let have = Set(rows.compactMap { $0.seqLane?.pad })
        let wanted = BeatGrid.patternPads(pattern)
        let kit = DrumKitLibrary.kit(s.kitID) ?? DrumKitLibrary.kits.first
        // Kit lanes the pattern doesn't play leave (own sounds, pad nil, stay).
        let leaving = rows.filter { r in r.seqLane?.pad.map { !wanted.contains($0) } ?? false }.map(\.id)
        let dropped = Set(leaving)
        let keepsClips = Set(rows.filter { dropped.contains($0.id) && BeatGrid.hasClips($0.regions) }.map(\.id))
        let room = max(0, BeatSequencer.maxLanes - (rows.count - dropped.count))
        var added = kit.map { Array(SequencerLanes.kitLanes($0, pads: wanted.subtracting(have), mainID: mainID, firstColor: rows.count + 1, keyRoot: project.key.root).prefix(room)) } ?? []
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
        let ids = rows.filter { !dropped.contains($0.id) }.map { ($0.id, $0.seqLane?.pad) }
        edit("Pattern \(pattern.name)") { p in
            p.update(mainID) { $0.sequencer = final; $0.stackCollapsed = false }
            for id in leaving.reversed() where keepsClips.contains(id) { p.releaseSequencerRow(id, from: mainID) }
            p.tracks.removeAll { dropped.contains($0.id) && !keepsClips.contains($0.id) }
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
        let deleted = dropped.subtracting(keepsClips)
        if !deleted.isEmpty {
            forgetRacks(deleted)
            if let sel = selectedChannelID, deleted.contains(sel) { select(mainID) }
        }
        let missing = wanted.subtracting(have).count - newRows.count
        flash("\(pattern.name) · \(Int(pattern.bpm.rounded())) BPM FEEL" + (missing > 0 ? " · \(missing) PART\(missing == 1 ? "" : "S") WITHOUT A SOUND" : "")
              + (dropped.isEmpty ? "" : " · \(dropped.count) LANE\(dropped.count == 1 ? "" : "S") IT DOESN'T PLAY REMOVED"))
    }

    /// The loaded kit's sounds with no lane yet (ADD LANE), in pad order.
    func kitSoundsWithoutLane(mainID: UUID) -> [DrumKit.Sound] {
        guard let s = project.track(mainID)?.sequencer, let kit = DrumKitLibrary.kit(s.kitID) else { return [] }
        let have = Set(project.sequencerRows(mainID).compactMap { $0.seqLane?.pad?.rawValue })
        return kit.sounds.filter { !have.contains($0.pad) }.sorted { $0.pad < $1.pad }
    }

    /// ADD LANE: one of the loaded kit's sounds as a new lane at the bottom, every step off. One undo step.
    func addKitLane(mainID: UUID, pad: Int) {
        guard let s = project.track(mainID)?.sequencer, let kit = DrumKitLibrary.kit(s.kitID),
              let drumPad = DrumPad(rawValue: pad) else { return }
        let rows = project.sequencerRows(mainID)
        guard rows.count < BeatSequencer.maxLanes else { flash("A STEP SEQUENCER HOLDS \(BeatSequencer.maxLanes) SOUNDS"); return }
        guard let lane = SequencerLanes.kitLanes(kit, pads: [drumPad], mainID: mainID, firstColor: rows.count + 1, keyRoot: project.key.root).first else {
            flash("COULDN'T READ THAT SOUND"); return
        }
        edit("Add \(lane.name) lane") { p in
            p.update(mainID) { $0.stackCollapsed = false }
            p.tracks.append(lane)
            p.normalizeStacks()
        }
        flash("\(lane.name) LANE ADDED")
    }

    // MARK: Lanes

    /// The green lamp (Model/PlaybackModes.swift). Pattern Mode, and a lane whose track has no
    /// clips: the lane's steps on / off in the sequencer. Song Mode with clips in the arrangement:
    /// play the pattern over them (the clips are held quiet until Back to Arrangement), or tap
    /// again to give the track back to the arrangement. Never the track's mute. One undo step.
    func toggleSequencerLane(_ rowID: UUID) {
        guard let row = project.track(rowID), project.isSequencerRow(rowID) else { return }
        let mode = project.editLaneMode(row.stackParentID)      // sequencer off: a plain on / off
        let hasClips = BeatGrid.hasClips(row.regions)
        let source = BeatGrid.laneSource(row.seqLane, hasClips: hasClips, mode: mode)
        let next: BeatLane = {
            var lane = row.seqLane ?? BeatLane()
            switch (mode, source) {
            case (.song, .arrangement): lane.soundOff = false; lane.overrides = true
            case (.song, .override): lane.overrides = false
            default: lane.soundOff = lane.isOn
            }
            return lane
        }()
        let label: String
        let message: String
        switch BeatGrid.laneSource(next, hasClips: hasClips, mode: mode) {
        case .override: label = "Play pattern"; message = "\(row.name) PATTERN PLAYS OVER THE ARRANGEMENT · BACK TO ARRANGEMENT RETURNS IT"
        case .arrangement: label = "Back to arrangement"; message = "\(row.name) BACK TO THE ARRANGEMENT"
        case .pattern: label = "Lane on"; message = "\(row.name) ON"
        case .off: label = "Lane off"; message = "\(row.name) OFF"
        }
        edit(label) { p in p.update(rowID) { $0.seqLane = next } }
        flash(message)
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
    /// (its ROLL / NEW), gets its pattern as a new MIDI clip on its own track. Each lane places on
    /// its own (`BeatGrid.lanePlaceBeat`): the cycle's first bar (no cycle: bar 1), or
    /// the first free bar after that lane's own clips there, so a lane's clips line up with the
    /// cycle and never with where another lane's last clip went, and never sit on one of its own
    /// (both would play). The toolbar's PIANO ROLL turns the sequencer OFF (`stepsOff`): the clips
    /// play, the steps don't, until its ON key (the clip has the pattern now; the sequencer never
    /// edits it). With the sequencer off, PIANO ROLL hands over every lane whose lamp is on. The window closes and the piano roll opens on the pressed lane's clip (or the
    /// first one placed). One undo step.
    /// ROLL on a lane that is off with a clip out makes nothing: it opens that clip.
    /// `rowID`: that lane only (ROLL, NEW). `focus`: the toolbar's picked lane, opened if it got a clip.
    /// The Step Sequencer's red button is the same capture operation as transport Record,
    /// explicitly targeting this sequencer instead of arming the selected MIDI lane.
    func recordSequencerFromWindow(mainID: UUID) {
        if waitsForExport("RECORDING") { return }
        liveLAN?.endForUnsupportedRuntime("Recording")
        learnTouched(.command(.record))
        if takeInProgress { stop(); return }
        recordSequencerPatterns(mainID: mainID)
    }

    /// Capture the actual played MIDI regions (including advanced directions, rates, conditions,
    /// swing, key-follow and controller automation), not the raw step notes. No region is
    /// changed when a choice is needed. An accepted take is one undoable project edit.
    func recordSequencerPatterns(mainID: UUID, playhead: Double? = nil) {
        if waitsForExport("RECORDING") { return }
        guard sequencerRecordOffer == nil else { return }
        guard liveEditBase == nil else { flash("FINISH THE CURRENT EDIT BEFORE RECORDING"); return }
        guard let s = project.track(mainID)?.sequencer else { return }
        guard project.sequencerOn(mainID) else {
            flash("TURN THE SEQUENCER ON TO RECORD ITS PATTERN"); return
        }
        let tr = project.transport
        let beatsPerBar = Double(project.timeSignature.beatsPerBar)
        let limit = SongEnd.beats(bars: SongEnd.maximumBars, beatsPerBar: project.timeSignature.beatsPerBar)
        guard let range = BeatGrid.recordSpan(cycleOn: tr.loopEnabled, cycleStart: tr.loopStartBeats,
                                          cycleEnd: tr.loopEndBeats, playhead: playhead ?? playheadBeats,
                                          patternLength: s.patternLengthBeats, beatsPerBar: beatsPerBar,
                                          limit: limit) else {
            flash("NO VALID RECORDING RANGE"); return
        }
        // Preserve the live phase: the pattern runs from Cycle start, or bar 1 without Cycle.
        // Capturing a later bar clips that existing phase rather than restarting its first step.
        let liveSpan = BeatGrid.auditionSpan(cycleOn: tr.loopEnabled, cycleStart: tr.loopStartBeats,
                                          cycleEnd: tr.loopEndBeats, songEnd: project.songEndBeats)
        var clips: [UUID: Region] = [:]
        var occupied: [(start: Double, end: Double)] = []
        for row in project.sequencerRows(mainID) {
            guard BeatGrid.lanePlaysSteps(project.playingLane(row), regions: row.regions,
                                          mode: project.laneMode(mainID)) else { continue }
            let notes = Project.lanePattern(row, settings: s)
            let controllers = (s.autoRows ?? []).contains { $0.trackID == row.id && $0.on && $0.target.isController }
            guard !notes.isEmpty || controllers else { continue }
            if row.frozenClipID != nil {
                flash(FreezeLock.message(track: row.name, part: .arm)); return
            }
            let audition = project.sequencerAudition(row, settings: s, start: liveSpan.start,
                                                     end: max(liveSpan.end, range.end))
            guard var clip = audition.sequencerSlice(from: range.start, to: range.end),
                  clip.startBeats == range.start, abs(clip.lengthBeats - range.length) < 1e-9 else {
                flash("COULDN'T CAPTURE THE COMPLETE RECORDING RANGE"); return
            }
            clip.id = UUID()
            clips[row.id] = clip
            occupied += row.regions.filter { $0.kind == .midi }.map { ($0.startBeats, $0.endBeats) }
        }
        var automation: [UUID: [SequencerParameterCapture]] = [:]
        var automationOccupied: [(start: Double, end: Double)] = []
        for targetID in Set((s.autoRows ?? []).filter { $0.on && !$0.target.isController && !$0.values.isEmpty }.map(\.trackID)) {
            guard let t = project.track(targetID), project.sequencerMainID(for: targetID) == mainID else {
                flash("SEQUENCER AUTOMATION TARGET UNAVAILABLE"); return
            }
            if targetID != mainID && !BeatGrid.lanePlaysSteps(project.playingLane(t), regions: t.regions,
                                                            mode: project.laneMode(mainID)) { continue }
            guard t.frozenClipID == nil, t.automationMode != .off, !t.automationMode.records else {
                flash("ENABLE READ AUTOMATION AND UNFREEZE TARGET BEFORE RECORDING"); return
            }
            let rows = (s.autoRows ?? []).filter { $0.on && $0.trackID == targetID && !$0.target.isController && !$0.values.isEmpty }
            for row in rows {
                guard case .parameter(let key, _, _, _) = row.target, let target = AutomationTarget(stepKey: key),
                      t.sequencerRecordBase(target) != nil else {
                    flash("SEQUENCER AUTOMATION TARGET UNAVAILABLE"); return
                }
            }
            for rendered in project.renderedSequencerParameters(settings: s, rows: rows,
                    start: liveSpan.start, end: max(liveSpan.end, range.end)) {
                guard let base = t.sequencerRecordBase(rendered.target), base.isFinite else {
                    flash("SEQUENCER AUTOMATION VALUE UNAVAILABLE"); return
                }
                let previous = t.lane(for: rendered.target) ?? AutomationLane(target: rendered.target)
                guard previous.enabled, previous.points.allSatisfy({ $0.beat.isFinite && $0.value.isFinite }) else {
                    flash("ENABLE VALID TARGET AUTOMATION BEFORE RECORDING"); return
                }
                let baked = SequencerAutomationSplice.sample(rendered, from: range.start, to: range.end, base: base)
                if !baked.isEmpty {
                    automation[targetID, default: []].append(SequencerParameterCapture(lane: previous, base: base, points: baked))
                    if let first = previous.sorted.first, let last = previous.sorted.last {
                        automationOccupied.append((first.beat, max(first.beat + SequencerAutomationSplice.edge, last.beat + SequencerAutomationSplice.edge)))
                    }
                }
            }
        }
        guard !clips.isEmpty || !automation.isEmpty else {
            flash("LIGHT SOME STEPS OR TURN ON A LANE PATTERN TO RECORD"); return
        }
        let overlaps = occupied.filter { range.overlaps(start: $0.start, end: $0.end) }.count
        let automationOverlaps = automationOccupied.filter { range.overlaps(start: $0.start, end: $0.end) }.count
        let collision = overlaps > 0 || automationOverlaps > 0
        let offer = SequencerRecordOffer(before: project, mainID: mainID, range: range,
                                         nextFree: !collision ? range :
                                            BeatGrid.nextRecordSpan(range, beatsPerBar: beatsPerBar,
                                                                    limit: limit, taken: occupied + automationOccupied),
                                         clips: clips, automation: automation, overlapCount: overlaps,
                                         automationOverlapCount: automationOverlaps)
        if !collision { finishSequencerRecording(offer, choice: .nextFreeRange) }
        else { sequencerRecordOffer = offer }
    }

    func cancelSequencerRecording() { sequencerRecordOffer = nil }

    func finishSequencerRecording(_ offer: SequencerRecordOffer, choice: SequencerRecordChoice) {
        sequencerRecordOffer = nil
        if waitsForExport("RECORDING") { return }
        // Nothing selected/edited/renamed since the request may be overwritten by a stale choice.
        guard project == offer.before, liveEditBase == nil, !takeInProgress else {
            flash("PROJECT CHANGED · PRESS RECORD AGAIN"); return
        }
        let destination: BeatGrid.RecordSpan
        switch choice {
        case .replaceRange: destination = offer.range
        case .nextFreeRange:
            guard let next = offer.nextFree else { flash("NO FREE RECORDING RANGE"); return }
            destination = next
        }
        let clips = offer.clips
        // Resolve every replacement before editing. A refused expansion must
        // never discard an existing region or leave overlapping double playback.
        var replacements: [UUID: [Region]] = [:]
        if choice == .replaceRange {
            for id in clips.keys {
                for old in project.track(id)?.regions ?? [] where old.kind == .midi
                    && destination.overlaps(start: old.startBeats, end: old.endBeats) {
                    let kept = old.outsideSequencerRecordSpan(from: destination.start, to: destination.end)
                    guard kept.allSatisfy({ !destination.overlaps(start: $0.startBeats, end: $0.endBeats) }) else {
                        flash("EXISTING CLIP TOO COMPLEX TO SLICE SAFELY"); return
                    }
                    replacements[old.id] = kept
                }
            }
        }
        edit("Record sequencer patterns") { p in
            for (id, captured) in clips {
                p.update(id) { t in
                    var clip = captured
                    clip.startBeats = destination.start
                    var lane = t.seqLane ?? BeatLane()
                    var replacedIDs: [UUID: [UUID]] = [:]
                    if choice == .replaceRange {
                        t.regions = t.regions.flatMap { old in
                            guard old.kind == .midi,
                                  destination.overlaps(start: old.startBeats, end: old.endBeats) else { return [old] }
                            let kept = replacements[old.id] ?? [old]
                            replacedIDs[old.id] = kept.map(\.id)
                            return kept
                        }
                    }
                    let retained = Set(t.regions.map(\.id))
                    lane.clipIDs = (lane.clipIDs ?? []).flatMap { replacedIDs[$0] ?? [$0] }
                        .filter { retained.contains($0) } + [clip.id]
                    t.regions.append(clip)
                    lane.overrides = false
                    t.seqLane = lane
                }
            }
            for (id, captures) in offer.automation {
                p.update(id) { t in
                    for captured in captures {
                        let baked = SequencerAutomationSplice.replacing(captured.lane, with: captured.points,
                            sourceStart: offer.range.start, at: destination.start, end: destination.end, base: captured.base)
                        if let index = t.automation.firstIndex(where: { $0.target == baked.target }) {
                            t.automation[index] = baked
                        } else { t.automation.append(baked) }
                    }
                }
            }
            // Include Song End growth in this exact same undo/redo edit.
            p.lengthBars = SongEnd.grown(bars: p.lengthBars, toCover: destination.end,
                                         beatsPerBar: p.timeSignature.beatsPerBar)
        }
        guard clips.allSatisfy({ pair in project.track(pair.key)?.region(pair.value.id) != nil }) else { return }
        if choice == .replaceRange {
            let remaining = Set(project.tracks.flatMap { $0.regions.map(\.id) })
            if let picked = selectedRegionID, !remaining.contains(picked) { selectedRegionID = nil }
            selectedRegionIDs = selectedRegionIDs.intersection(remaining)
        }
        let bar = Int((destination.start / Double(project.timeSignature.beatsPerBar) + 1e-9).rounded(.down)) + 1
        let replay = project.playbackMode == .pattern ? " · SONG MODE TO HEAR CLIPS" :
            (project.patternFocusID == offer.mainID ? " · SEQUENCER OFF TO HEAR CLIPS" : "")
        flash("SEQUENCER RECORDED AT BAR \(bar)" + replay + (!offer.automation.isEmpty ? " · AUTOMATION RECORDED" : ""))
    }

    func placeSequencerClips(mainID: UUID, rowID: UUID? = nil, focus: UUID? = nil) {
        guard let main = project.track(mainID), let s = main.sequencer else { return }
        if let rowID, let row = project.track(rowID), let lane = row.seqLane, let clip = lane.newestClip(in: row.regions),
           lane.keys(regions: row.regions, mode: project.editLaneMode(mainID)) == .roll {
            openSequencerClip(mainID: mainID, rowID: rowID, clipID: clip.id)
            return
        }
        let rows = project.sequencerRows(mainID).filter { r in
            (rowID.map { r.id == $0 } ?? BeatGrid.lanePlaysSteps(r.seqLane, regions: r.regions, mode: project.editLaneMode(mainID)))
                && !Project.lanePattern(r, settings: s).isEmpty
        }
        guard !rows.isEmpty else { flash(rowID == nil ? "LIGHT SOME STEPS ON A LANE THAT IS ON FIRST" : "LIGHT SOME STEPS FIRST"); return }
        let tr = project.transport
        let hasCycle = tr.loopEndBeats > tr.loopStartBeats + 1e-9
        let cycleStart = hasCycle ? tr.loopStartBeats : 0      // no cycle: the lane's first free spot from bar 1
        var clips: [UUID: Region] = [:]
        for row in rows {
            let at = BeatGrid.lanePlaceBeat(cycleStart: cycleStart, length: s.patternLengthBeats, beatsPerBar: beatsPerBar, laneClips: row.regions)
            clips[row.id] = BeatGrid.clip(name: row.name, notes: Project.lanePattern(row, settings: s), settings: s, at: at)
        }
        let placed = clips
        let end = placed.values.map(\.endBeats).max() ?? cycleStart
        let turnOff = rowID == nil
        edit(turnOff ? "Piano Roll clips" : "New clip") { p in
            if turnOff { p.update(mainID) { $0.sequencer?.stepsOff = true } }
            for (id, clip) in placed {
                p.update(id) { t in
                    t.regions.append(clip)
                    var lane = t.seqLane ?? BeatLane()
                    lane.clipIDs = (lane.clipIDs ?? []) + [clip.id]
                    lane.overrides = false
                    t.seqLane = lane
                }
            }
        }
        growSong(to: end)
        let open = (rowID ?? focus).flatMap { id in placed[id].map { (id, $0.id) } } ?? rows.first.flatMap { r in placed[r.id].map { (r.id, $0.id) } }
        if let (id, clipID) = open { openSequencerClip(mainID: mainID, rowID: id, clipID: clipID) }
        let bars = Set(placed.values.map { Int(($0.startBeats / beatsPerBar + 1e-9).rounded(.down)) + 1 }).sorted()
        let at = bars.count == 1 ? "AT BAR \(bars[0])" : "AT BARS \(bars.map(String.init).joined(separator: ", "))"
        flash("\(placed.count) CLIP\(placed.count == 1 ? "" : "S") \(at) · PIANO ROLL\(turnOff ? " · SEQUENCER OFF, THE CLIPS PLAY" : "")")
    }

    /// The window's ON / OFF key (`BeatSequencer.stepsOff`, Model/PlaybackModes.swift): off, the
    /// lanes' steps stop and each lane's track plays its clips in the arrangement, so the pattern
    /// can change without doubling them; on, the steps play again (the window open: the lanes'
    /// clips held quiet). One undo step.
    func toggleSequencerPower(mainID: UUID) {
        guard let s = project.track(mainID)?.sequencer else { return }
        let off = !s.stepsOff
        edit(off ? "Sequencer off" : "Sequencer on") { p in p.update(mainID) { $0.sequencer?.stepsOff = off } }
        flash(off ? "SEQUENCER OFF · THE ARRANGEMENT'S CLIPS PLAY" : "SEQUENCER ON · THE STEPS PLAY")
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
                t.seqLane?.overrides = false
            }
        }
        openSequencerClip(mainID: mainID, rowID: rowID, clipID: clip.id)
        let bar = Int((clip.startBeats / beatsPerBar + 1e-9).rounded(.down)) + 1
        flash("\(row.name) CLIP AT BAR \(bar) UPDATED · PIANO ROLL")
    }

    /// The window closes and the piano roll opens on the clip.
    private func openSequencerClip(mainID: UUID, rowID: UUID, clipID: UUID) {
        if trackWindows.sequencers.contains(mainID) { trackWindows.sequencers.remove(mainID) }
        select(rowID)
        selectedRegionIDs = [clipID]
        selectedRegionID = clipID
        editorOpen = true
        // Wait for the piano roll's own measured grid width; the arrangement width and the
        // sequencer window's two-bar default do not describe the editor on this device.
        sequencerRollFit = SequencerRollFit(trackID: rowID, clipID: clipID)
    }

    /// Consume only when the selected, still-existing MIDI clip has a usable editor width.
    /// A late layout from some other track, a hidden editor, or a zero-width measurement must
    /// never steal the request or reset that track's own zoom.
    func consumeSequencerRollFit(trackID: UUID, clipID: UUID, gridWidth: Double,
                                rightInset: Double, maxPointsPerBeat: Double) -> SequencerRollFit.Viewport? {
        guard let request = sequencerRollFit, request.matches(trackID: trackID, clipID: clipID),
              editorOpen, editorTrackID == trackID, selectedRegionID == clipID,
              let clip = project.track(trackID)?.region(clipID), clip.kind == .midi,
              let viewport = SequencerRollFit.viewport(start: clip.startBeats, length: clip.lengthBeats,
                    gridWidth: gridWidth, rightInset: rightInset, maxPointsPerBeat: maxPointsPerBeat) else { return nil }
        sequencerRollFit = nil
        return viewport
    }

    /// Remove Lane: the lane's track goes (one undo step). A lane that made clips leaves the stack
    /// instead, as a plain Q-Sampler track with its clips, sound, plug-ins, fader and pan, right
    /// under the stack: the clips are not the steps, so they stay in the song.
    func removeSequencerRow(_ rowID: UUID) {
        guard let row = project.track(rowID), project.isSequencerRow(rowID),
              row.regions.contains(where: { $0.kind == .midi }) else { deleteTracks([rowID]); return }
        let mainID = row.stackParentID
        edit("Remove lane, keep clips") { p in
            p.releaseSequencerRow(rowID, from: mainID)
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
        if windowTrackID.flatMap({ project.sequencerMainID(for: $0) }) != mainID { focusForWindow(mainID) }
        if !trackWindows.sequencers.contains(mainID), var f = sequencerWindowFrame(mainID) {
            f.size.width = BeatWindowGeometry.twoBarWidth
            trackWindows.sequencerFrames[mainID] = f
        }
        if !trackWindows.sequencers.contains(mainID) {
            stepSeq.rotations = [:]   // the ↻ count starts again
            stepSeq.inspectorShown = false   // i explicitly reveals the inspector; opens closed
        }
        trackWindows.sequencers.insert(mainID)
        raiseFloatingWindow(.sequencer)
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

    /// A clip tapped outside the Tracks area (a mixer strip's clip tile, the clip above the fader
    /// in the Fader window): its track is selected, the clip becomes the selected clip and opens
    /// in its own editor (MIDI: the piano roll).
    func openClipInEditor(trackID: UUID, regionID: UUID) {
        select(trackID)
        selectedRegionID = regionID
        showEditor()
    }
}


/// Bounded cache of immutable saved state; avoids repeated JSON parsing on clip redraws.
/// No timers, no audio render access.
enum QSSliceAddressCache {
    private struct Mode: Decodable { let mode: QSMode? }
    private static let cache: NSCache<NSData, NSNumber> = {
        let c = NSCache<NSData, NSNumber>(); c.countLimit = 64; return c
    }()
    static func isSlice(_ data: Data) -> Bool {
        let key = data as NSData
        if let v = cache.object(forKey: key) { return v.boolValue }
        let slice = (try? JSONDecoder().decode(Mode.self, from: data))?.mode == .slice
        cache.setObject(NSNumber(value: slice), forKey: key)
        return slice
    }
}
