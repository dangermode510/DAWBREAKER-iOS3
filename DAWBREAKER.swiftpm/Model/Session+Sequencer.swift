// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Sequencer stacks: the drum step sequencer (2026-11-06)
//
// Library sounds become a stack of lanes, each sound on its own track, grouped like a Summing
// Stack; the lanes are an FL Studio style step sequencer, and each lane exports as a MIDI clip on
// its own track inside a "Drum Buss" Summing Stack, for pitch edits in the piano roll.
//
// A sequencer stack is a Summing Stack: its main (SEQ n, an aux that hosts Audio FX, sends and
// automation) carries `SequencerSettings`; each subtrack is one LANE: a software instrument
// track with Quick Sampler (one shot, its sound on C1), its own Audio FX, fader and pan, and
// its steps (`Track.drumLane`). The lane's pattern region is rendered from the steps
// (Model/SequencerSteps.swift), so it plays through the engine like any MIDI region.
//
//   Make one     + › Step Sequencer (a kit's sounds as lanes), or sound(s) dropped on the track
//                headers › "Create new track with…" › Sequencer Stack (Model/HeaderDrop.swift),
//                or Create Sequencer Stack in an audio region's / track's menu. The arrangement
//                never makes one: sounds there load as audio.
//   Add lanes    Add to SEQ n (the header drop menu on a stack), or sounds / a folder dropped on the
//                sequencer: one more lane per sound, at the bottom.
//   KIT          swaps every kit lane's sound (a lane the kit doesn't have keeps its own).
//   PATTERN      fills the kit lanes from a pattern (its swing comes with it; the tempo stays).
//   Export       a lane's MIDI key: one pass of the lane becomes a MIDI clip on a new track in
//                the "Drum Buss" Summing Stack (made once, then reused), on C1 + each step's pitch,
//                for the piano roll. The lane switches off so the beat doesn't play twice.
//
// The stack is a normal Summing Stack (Model/TrackStacks.swift): collapse, mute / solo, Flatten,
// Delete, Save Patch all work. A lane's notes are pads, not pitches, so Scale Lock leaves them
// alone (`isSequencerRow`).

extension Project {
    /// The sequencer stack a track belongs to: its own id for a main, the main's for a lane.
    func sequencerMainID(for id: UUID) -> UUID? {
        guard let t = track(id) else { return nil }
        if t.sequencer != nil && t.stackKind == .summing { return id }
        if let p = t.stackParentID, let main = track(p), main.sequencer != nil, main.stackKind == .summing, t.kind == .midi { return p }
        return nil
    }

    /// A sequencer stack's lanes, top to bottom.
    func sequencerRows(_ mainID: UUID) -> [Track] {
        tracks.filter { $0.stackParentID == mainID && $0.kind == .midi }
    }

    /// A lane of a sequencer stack (its notes are pads: Scale Lock never moves them).
    func isSequencerRow(_ id: UUID) -> Bool {
        guard let t = track(id), t.kind == .midi, let p = t.stackParentID, let main = track(p) else { return false }
        return main.sequencer != nil && main.stackKind == .summing
    }

    /// The Drum Buss: the Summing Stack exported lanes go into (by name, not a sequencer stack).
    var drumBussID: UUID? {
        tracks.first { $0.stackKind == .summing && $0.sequencer == nil && $0.name.caseInsensitiveCompare(Session.drumBussName) == .orderedSame }?.id
    }
}

extension Track {
    /// The note a lane's steps play at pitch 0.
    var stepRowPitch: Int { stepPitch ?? SequencerSteps.defaultPitch }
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

extension Session {
    static let drumBussName = "Drum Buss"

    // MARK: Lanes as tracks

    /// A lane's track: Quick Sampler (one shot, the sound on C1) with this sound file, already
    /// copied into the project's Audio folder.
    private func laneTrack(name: String, file: String, sound: String, pad: DrumPad?, mainID: UUID, colorIndex: Int) -> Track {
        var t = Track(name: name.uppercased(), kind: .midi)
        t.instrument = laneSlot(file: file, sound: sound, reusing: nil)
        t.stackParentID = mainID
        t.icon = "square.grid.3x3.fill"
        t.color = TrackColor.allCases[colorIndex % TrackColor.allCases.count]
        t.laneHeight = 64
        t.drumLane = DrumLane(pad: pad, sound: sound.uppercased())
        return t
    }

    /// Quick Sampler, one shot, on this file (in a lane's own slot when it has Quick Sampler).
    private func laneSlot(file: String, sound: String, reusing old: InstrumentSlot?) -> InstrumentSlot {
        var patch = QuickSamplerHost.patch(fileName: file, sampleName: sound)
        patch.mode = .oneShot            // a hit plays to its end, whatever the step length
        var slot = old.flatMap { o -> InstrumentSlot? in
            if case .internalModule(let id) = o.source, id == QuickSamplerStock.typeID { return o }
            return nil
        } ?? InstrumentSlot(source: .internalModule(typeID: QuickSamplerStock.typeID))
        slot.auState = QuickSamplerStock.encode(patch)
        return slot
    }

    /// The lanes a payload's sounds become (each copied into the project's Audio folder).
    private func sequencerRowTracks(_ payload: DragPayload, names: [URL: String] = [:], mainID: UUID, room: Int, firstColor: Int) -> (rows: [Track], skipped: Int) {
        payload.withScope { () -> (rows: [Track], skipped: Int) in
            let files = payload.soundFiles()
            var rows: [Track] = []
            var skipped = max(0, files.count - room)
            for url in files.prefix(max(0, room)) {
                let name = names[url] ?? url.deletingPathExtension().lastPathComponent
                guard let file = QuickSamplerHost.importFile(url) else { skipped += 1; continue }
                rows.append(laneTrack(name: name, file: file, sound: name, pad: nil, mainID: mainID, colorIndex: firstColor + rows.count))
            }
            return (rows, skipped)
        }
    }

    /// A kit's sounds as new lanes (one per sound, in pad order), copied into the Audio folder.
    private func kitRowTracks(_ kit: DrumKit, pads: Set<DrumPad>? = nil, mainID: UUID, firstColor: Int) -> [Track] {
        var rows: [Track] = []
        for sound in kit.sounds {
            guard let pad = DrumPad(rawValue: sound.pad), pads?.contains(pad) ?? true,
                  let url = DrumKitLibrary.sampleURL(sound.file), let file = QuickSamplerHost.importFile(url) else { continue }
            rows.append(laneTrack(name: pad.title, file: file, sound: sound.name, pad: pad, mainID: mainID, colorIndex: firstColor + rows.count))
        }
        return rows
    }

    /// A new stack main (SEQ n) with its settings, not yet in the project.
    private func newSequencerMain(atBeat: Double) -> Track {
        let count = project.tracks.filter { $0.sequencer != nil }.count + 1
        var main = Track(name: "SEQ \(count)", kind: .bus)
        main.stackKind = .summing
        main.icon = "square.grid.4x3.fill"
        main.color = .orange
        main.laneHeight = 80
        main.sequencer = SequencerSettings(patternStartBeat: SequencerSteps.barStart(atBeat, beatsPerBar: beatsPerBar))
        return main
    }

    /// Puts a new stack in the project (one undo step) and opens its sequencer.
    private func insertSequencerStack(main: Track, rows: [Track], label: String) {
        guard let s = main.sequencer else { return }
        let bpb = beatsPerBar
        let rendered = rows.map { r -> Track in
            var r = r
            Session.renderLane(&r, lane: r.drumLane ?? DrumLane(), settings: s, beatsPerBar: bpb)
            return r
        }
        let newMain = main
        edit(label) { p in
            p.tracks.append(newMain)
            p.tracks.append(contentsOf: rendered)
            p.normalizeStacks()
        }
        select(main.id)
        trackSelectionAnchor = main.id
        openSequencerWindow(main.id)
        if let end = rendered.first?.regions.first?.endBeats { growSong(to: end) }
    }

    // MARK: Creating

    /// + › Step Sequencer: a new stack with a kit's sounds as lanes (the first kit when none is
    /// given), its pattern at the playhead's bar, every step off. Returns the main's id.
    @discardableResult
    func createDrumSequencer(kitID: String? = nil, atBeat: Double? = nil) -> UUID? {
        guard let kit = DrumKitLibrary.kit(kitID) ?? DrumKitLibrary.kits.first else {
            flash("NO KITS FOUND IN THIS BUILD")
            return nil
        }
        var main = newSequencerMain(atBeat: atBeat ?? playheadBeats)
        main.sequencer?.kitID = kit.id
        let rows = kitRowTracks(kit, mainID: main.id, firstColor: 1)
        guard !rows.isEmpty else { flash("COULDN'T READ THE KIT'S SOUNDS"); return nil }
        insertSequencerStack(main: main, rows: rows, label: "New Step Sequencer")
        flash("\(main.name) · \(kit.name) · \(rows.count) LANES")
        return main.id
    }

    /// Sounds → a new sequencer stack at the bottom, its pattern at the bar of `atBeat`. One
    /// undo step. Returns the main's id. (`names`: lane names for files whose own name isn't the
    /// sound's, like the project's audio files.)
    @discardableResult
    func createSequencerStack(_ payload: DragPayload, names: [URL: String] = [:], atBeat: Double) -> UUID? {
        let main = newSequencerMain(atBeat: atBeat)
        let built = sequencerRowTracks(payload, names: names, mainID: main.id, room: SequencerSettings.maxRows, firstColor: project.tracks.filter { $0.sequencer != nil }.count + 1)
        guard !built.rows.isEmpty else {
            flash(built.skipped > 0 ? "COULDN'T READ THOSE SOUNDS" : "DROP SOUNDS TO MAKE A SEQUENCER STACK")
            return nil
        }
        insertSequencerStack(main: main, rows: built.rows, label: "New Sequencer Stack")
        flash("\(main.name) · \(built.rows.count) SOUND\(built.rows.count == 1 ? "" : "S")" + (built.skipped > 0 ? " · \(built.skipped) SKIPPED" : ""))
        return main.id
    }

    /// Sound(s) or a folder dropped on a sequencer stack: a lane per sound at the bottom of the
    /// stack, every step off. One undo step.
    @discardableResult
    func addSequencerRows(_ payload: DragPayload, to mainID: UUID) -> Int {
        guard let main = project.track(mainID), let settings = main.sequencer else { return 0 }
        let existing = project.sequencerRows(mainID)
        let room = SequencerSettings.maxRows - existing.count
        guard room > 0 else { flash("A SEQUENCER STACK HOLDS \(SequencerSettings.maxRows) SOUNDS"); return 0 }
        let built = sequencerRowTracks(payload, mainID: mainID, room: room, firstColor: existing.count + 1)
        guard !built.rows.isEmpty else { flash(built.skipped > 0 ? "COULDN'T READ THOSE SOUNDS" : "NO SOUNDS TO ADD"); return 0 }
        let bpb = beatsPerBar
        let rows = built.rows.map { r -> Track in
            var r = r
            Session.renderLane(&r, lane: r.drumLane ?? DrumLane(), settings: settings, beatsPerBar: bpb)
            return r
        }
        edit(rows.count == 1 ? "Add \(rows[0].name) to \(main.name)" : "Add \(rows.count) sounds to \(main.name)") { p in
            p.update(mainID) { $0.stackCollapsed = false }
            p.tracks.append(contentsOf: rows)
            p.normalizeStacks()
        }
        flash("\(rows.count) SOUND\(rows.count == 1 ? "" : "S") → \(main.name)" + (built.skipped > 0 ? " · \(built.skipped) SKIPPED" : ""))
        return rows.count
    }

    // MARK: From sounds already in the project (region and track menus)

    /// The distinct sounds of these audio regions, in order: (file, name, start beat).
    func audioSounds(ofRegions ids: [UUID]) -> [(url: URL, name: String, beat: Double)] {
        var out: [(url: URL, name: String, beat: Double)] = []
        var seen: Set<UUID> = []
        let picked = Set(ids)
        for t in project.tracks {
            for r in t.sortedRegions where picked.contains(r.id) && r.kind == .audio {
                guard let cid = r.audioClipID, !seen.contains(cid), let clip = project.audioClips.first(where: { $0.id == cid }) else { continue }
                seen.insert(cid)
                out.append((store.audioFolder.appendingPathComponent(clip.fileName), clip.name, r.startBeats))
            }
        }
        return out
    }

    /// Create Sequencer Stack (region menu, track menu): every distinct sound in these audio
    /// regions becomes a lane of a new sequencer stack, its pattern at the first one's bar. The
    /// audio regions stay where they are. One undo step.
    @discardableResult
    func createSequencerStack(fromRegions ids: [UUID]) -> UUID? {
        let sounds = audioSounds(ofRegions: ids)
        guard let first = sounds.first else { flash("SELECT AUDIO REGIONS TO MAKE A SEQUENCER STACK"); return nil }
        let payload = DragPayload(kind: .sample, fileURL: first.url, fileURLs: sounds.map(\.url))
        var names: [URL: String] = [:]
        for s in sounds { names[s.url] = s.name }
        return createSequencerStack(payload, names: names, atBeat: sounds.map(\.beat).min() ?? 0)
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

    /// Sample to Keyboard from an audio region: a new Quick Sampler track with its sound on C1.
    func sampleToKeyboard(regionID: UUID) {
        guard let s = audioSounds(ofRegions: [regionID]).first else { return }
        sampleToKeyboard(DragPayload(kind: .sample, fileURL: s.url), name: s.name)
    }

    // MARK: Steps → the lane's region

    /// A lane's steps (read from its region's notes when it was saved before lanes kept them).
    func drumLane(_ row: Track, settings s: SequencerSettings) -> DrumLane {
        if let l = row.drumLane { return l }
        return SequencerSteps.lane(fromNotes: SequencerSteps.patternRegion(in: row.regions, at: s.patternStartBeat),
                                   rowPitch: row.stepRowPitch, settings: s)
    }

    /// Stores the lane on its track and renders it into the region holding the pattern start
    /// (made there when the track has none, never running into the next region).
    static func renderLane(_ t: inout Track, lane: DrumLane, settings s: SequencerSettings, beatsPerBar: Double) {
        t.drumLane = lane
        let start = s.patternStartBeat
        let next = t.regions.map(\.startBeats).filter { $0 > start + 1e-9 }.min()
        if let r = SequencerSteps.patternRegion(in: t.regions, at: start) {
            let after = t.regions.map(\.startBeats).filter { $0 > r.startBeats + 1e-9 }.min()
            let out = SequencerSteps.rendered(r, lane: lane, rowPitch: t.stepRowPitch, settings: s, nextRegionStart: after)
            t.update(region: r.id) { $0 = out }
        } else {
            let r = SequencerSteps.newRegion(name: t.name, settings: s, beatsPerBar: beatsPerBar, nextRegionStart: next)
            t.regions.append(SequencerSteps.rendered(r, lane: lane, rowPitch: t.stepRowPitch, settings: s, nextRegionStart: next))
        }
    }

    /// Changes one lane's steps. `live`: a drag in progress (screen only; `commitSequencerGesture`
    /// lands it as one undo step).
    private func changeLane(mainID: UUID, rowID: UUID, label: String, live: Bool = false, _ change: (DrumLane, SequencerSettings) -> DrumLane) {
        guard let s = project.track(mainID)?.sequencer, let row = project.track(rowID) else { return }
        let lane = drumLane(row, settings: s)
        let new = change(lane, s)
        guard new != lane || row.drumLane == nil else { return }
        let bpb = beatsPerBar
        let apply: (inout Project) -> Void = { p in p.update(rowID) { Session.renderLane(&$0, lane: new, settings: s, beatsPerBar: bpb) } }
        if live { liveEdit(apply) } else { edit(label, apply) }
        if let r = project.track(rowID).flatMap({ SequencerSteps.patternRegion(in: $0.regions, at: s.patternStartBeat) }) { growSong(to: r.endBeats) }
    }

    /// Every lane of the stack re-rendered (one undo step), each changed by `change`.
    private func changeAllLanes(mainID: UUID, label: String, settings new: SequencerSettings? = nil, _ change: (DrumLane, SequencerSettings) -> DrumLane = { l, _ in l }) {
        guard let old = project.track(mainID)?.sequencer else { return }
        let s = new ?? old
        let bpb = beatsPerBar
        let rows = project.sequencerRows(mainID)
        let moved = s.patternStartBeat != old.patternStartBeat
        edit(label) { p in
            p.update(mainID) { $0.sequencer = s }
            for row in rows {
                // A moved pattern start edits the region there: its notes become the lane.
                let lane = moved && SequencerSteps.patternRegion(in: row.regions, at: s.patternStartBeat) != nil
                    ? SequencerSteps.lane(fromNotes: SequencerSteps.patternRegion(in: row.regions, at: s.patternStartBeat), rowPitch: row.stepRowPitch, settings: s)
                        .with(pad: row.drumLane?.pad, sound: row.drumLane?.sound)
                    : drumLane(row, settings: old)
                let out = change(lane, s)
                p.update(row.id) { Session.renderLane(&$0, lane: out, settings: s, beatsPerBar: bpb) }
            }
        }
        for row in project.sequencerRows(mainID) {
            if let r = SequencerSteps.patternRegion(in: row.regions, at: s.patternStartBeat) { growSong(to: r.endBeats) }
        }
    }

    // MARK: Step edits

    /// Lights or clears steps (a tap, or a paint drag along the lane). A step lit again starts
    /// fresh at the New Steps velocity.
    func setSequencerSteps(mainID: UUID, rowID: UUID, steps: [Int], on: Bool, velocity: Int, live: Bool = false) {
        // A step lit past the pattern's end (the window's bars 3–4 of a 2-bar pattern) makes the
        // pattern long enough to hold it: 2 bars for bar 2, 4 bars for bar 3 or 4.
        if on, let s = project.track(mainID)?.sequencer,
           let last = steps.filter({ $0 >= 0 && $0 < DrumLane.maxSteps }).max(), last >= s.steps {
            growSequencerPattern(mainID: mainID, toBars: SequencerSteps.barsToFit(step: last), label: "Add steps", live: live) { id, lane, new in
                guard id == rowID else { return lane }
                var l = lane
                for i in steps where i >= 0 && i < min(new.steps, l.steps.count) && !l.steps[i].on {
                    l.steps[i] = DrumStep(on: true, velocity: velocity)
                }
                return l
            }
            return
        }
        changeLane(mainID: mainID, rowID: rowID, label: on ? "Add steps" : "Clear steps", live: live) { lane, s in
            var l = lane
            for i in steps where i >= 0 && i < min(s.steps, l.steps.count) {
                if on { if !l.steps[i].on { l.steps[i] = DrumStep(on: true, velocity: velocity) } } else { l.steps[i].on = false }
            }
            return l
        }
    }

    /// Pull down on a lit step: its note repeats.
    func setSequencerRepeats(mainID: UUID, rowID: UUID, step: Int, repeats: Int, live: Bool = false) {
        changeLane(mainID: mainID, rowID: rowID, label: "Note repeat", live: live) { lane, _ in
            var l = lane
            guard l.steps.indices.contains(step), l.steps[step].on else { return l }
            l.steps[step].repeats = repeats
            l.steps[step].clamp()
            return l
        }
    }

    /// A drop-down lane's drag: the touched lit steps take the value at the finger's height.
    func setSequencerValue(mainID: UUID, rowID: UUID, steps: [Int], param: DrumLaneParam, level: Double, live: Bool = false) {
        changeLane(mainID: mainID, rowID: rowID, label: "Step \(param.rawValue)", live: live) { lane, s in
            var l = lane
            let degrees = Session.scaleDegrees(s.scaleID)
            for i in steps where l.steps.indices.contains(i) && l.steps[i].on {
                l.steps[i] = SequencerSteps.setting(l.steps[i], param, level: level, keyRoot: s.keyRoot, degrees: degrees, snap: s.snap)
            }
            return l
        }
    }

    /// The end of a paint, repeat or value drag: everything it changed is one undo step.
    func commitSequencerGesture(_ label: String) {
        edit(label) { _ in }
    }

    /// The lane menu: Fill Every Step / Every 2 Steps / Every 4 Steps.
    func fillSequencerLane(mainID: UUID, rowID: UUID, every n: Int) {
        let name = n == 1 ? "every step" : "every \(n) steps"
        changeLane(mainID: mainID, rowID: rowID, label: "Fill \(name)") { lane, s in
            SequencerSteps.filled(lane, every: n, steps: s.steps, velocity: noteVelocity)
        }
    }

    /// ✕ / Clear Lane: every step off.
    func clearSequencerRow(mainID: UUID, rowID: UUID) {
        changeLane(mainID: mainID, rowID: rowID, label: "Clear lane") { lane, _ in SequencerSteps.cleared(lane) }
    }

    /// Clear: every lane's steps off. One undo step.
    func clearSequencerPattern(mainID: UUID) {
        changeAllLanes(mainID: mainID, label: "Clear pattern") { lane, _ in SequencerSteps.cleared(lane) }
    }

    /// The drop-down lane's dice: new random values of that kind on the lane's lit steps.
    func randomizeSequencerValues(mainID: UUID, rowID: UUID, param: DrumLaneParam) {
        changeLane(mainID: mainID, rowID: rowID, label: "Random \(param.rawValue)") { lane, s in
            SequencerSteps.randomized(lane, param: param, steps: s.steps, keyRoot: s.keyRoot, degrees: Session.scaleDegrees(s.scaleID),
                                      seed: UInt64.random(in: 1...UInt64.max))
        }
    }

    /// The lane's dice: a new part for the lane from a pattern of the loaded pattern's style
    /// that has this lane (a kit lane), or a sparse random part (a sound of your own).
    func randomizeSequencerLane(mainID: UUID, rowID: UUID) {
        guard let s = project.track(mainID)?.sequencer, let row = project.track(rowID) else { return }
        let lane = drumLane(row, settings: s)
        let style = DrumKitLibrary.pattern(named: s.patternName)?.style
        let key = lane.pad.flatMap { pad in DrumPad.laneKeys.first { $0.value == pad }?.key }
        // No pattern loaded: any style the kit's mode lists (Vintage's live-drummer styles stay with Vintage kits).
        let styles = Set(DrumKitLibrary.styles(for: DrumKitLibrary.mode(forKit: s.kitID)))
        let pool = DrumKitLibrary.patterns.filter { p in (style.map { p.style == $0 } ?? styles.contains(p.style)) && key.map { p.lanes[$0] != nil } == true }
        changeLane(mainID: mainID, rowID: rowID, label: "Random lane") { lane, s in
            if let key, let pick = pool.randomElement(), let text = pick.lanes[key] {
                return SequencerSteps.lane(fromPattern: text, key: key, pattern: pick, steps: s.steps).with(pad: lane.pad, sound: lane.sound)
            }
            var l = SequencerSteps.cleared(lane)
            var rng = SeqRandom(seed: UInt64.random(in: 1...UInt64.max))
            for i in 0..<s.steps where rng.unit() < (i % 4 == 0 ? 0.45 : 0.15) {
                l.steps[i] = DrumStep(on: true, velocity: 60 + Int(rng.unit() * 67))
            }
            return l
        }
    }

    /// FIT (the PITCH lane): the lane's pitches moved into the key.
    func fitSequencerLane(mainID: UUID, rowID: UUID) {
        changeLane(mainID: mainID, rowID: rowID, label: "Fit to key") { lane, s in
            SequencerSteps.fitted(lane, keyRoot: s.keyRoot, degrees: Session.scaleDegrees(s.scaleID))
        }
    }

    /// HUMANIZE: every lane (or one lane) gets small random moves in velocity and timing.
    func humanizeSequencer(mainID: UUID, rowID: UUID? = nil) {
        guard let s = project.track(mainID)?.sequencer else { return }
        if let rowID {
            changeLane(mainID: mainID, rowID: rowID, label: "Humanize lane") { lane, s in
                SequencerSteps.humanized(lane, amount: s.humanize, steps: s.steps, seed: UInt64.random(in: 1...UInt64.max))
            }
        } else {
            changeAllLanes(mainID: mainID, label: "Humanize") { lane, _ in
                SequencerSteps.humanized(lane, amount: s.humanize, steps: s.steps, seed: UInt64.random(in: 1...UInt64.max))
            }
        }
        flash("HUMANIZE \(Int((s.humanize * 100).rounded()))%")
    }

    /// QUANTIZE: every step (of every lane, or one lane) back on the grid.
    func quantizeSequencer(mainID: UUID, rowID: UUID? = nil) {
        if let rowID {
            changeLane(mainID: mainID, rowID: rowID, label: "Quantize lane") { lane, _ in SequencerSteps.quantized(lane) }
        } else {
            changeAllLanes(mainID: mainID, label: "Quantize") { lane, _ in SequencerSteps.quantized(lane) }
        }
        flash("QUANTIZED TO 1/16")
    }

    /// The pattern made longer (every lane re-rendered in one change): the steps that were past
    /// its end start empty, then `change` edits each lane. `live`: part of a drag.
    private func growSequencerPattern(mainID: UUID, toBars bars: Int, label: String, live: Bool,
                                      _ change: (UUID, DrumLane, SequencerSettings) -> DrumLane) {
        guard let old = project.track(mainID)?.sequencer else { return }
        var new = old
        new.bars = SequencerSettings.fitBars(max(bars, old.bars))
        let bpb = beatsPerBar
        let lanes = project.sequencerRows(mainID).map { row -> (UUID, DrumLane) in
            (row.id, change(row.id, SequencerSteps.grown(drumLane(row, settings: old), from: old.steps, to: new.steps), new))
        }
        let apply: (inout Project) -> Void = { p in
            p.update(mainID) { $0.sequencer = new }
            for (id, lane) in lanes { p.update(id) { Session.renderLane(&$0, lane: lane, settings: new, beatsPerBar: bpb) } }
        }
        if live { liveEdit(apply) } else { edit(label, apply) }
        for row in project.sequencerRows(mainID) {
            if let r = SequencerSteps.patternRegion(in: row.regions, at: new.patternStartBeat) { growSong(to: r.endBeats) }
        }
    }

    /// COPY 1–2 → 3–4 (the window's title bar): what plays in bars 1–2 of every lane is copied
    /// onto bars 3–4 and the pattern becomes 4 bars. One undo step.
    func copySequencerBarsForward(mainID: UUID) {
        guard let old = project.track(mainID)?.sequencer else { return }
        growSequencerPattern(mainID: mainID, toBars: 4, label: "Copy bars 1–2 to 3–4", live: false) { id, _, _ in
            guard let row = project.track(id) else { return DrumLane() }
            return SequencerSteps.copiedForward(drumLane(row, settings: old), patternSteps: old.steps)
        }
        flash("BARS 1–2 COPIED TO 3–4")
    }

    // MARK: The Step Sequencer window (2026-11-07)

    static let sequencerFrameKey = "DAWBREAKER.SequencerWindowFrame.v1"

    static func loadSequencerFrame() -> CGRect? {
        guard let s = UserDefaults.standard.string(forKey: sequencerFrameKey) else { return nil }
        let r = NSCoder.cgRect(for: s)
        return r.width > 0 && r.height > 0 ? r : nil
    }

    /// The sequencer stack the editor key is about: the stack of the picked clip's track, else
    /// of the selected track (its main or one of its lanes). nil = E opens the Editors pane.
    var editorSequencerID: UUID? {
        editorTrackID.flatMap { project.sequencerMainID(for: $0) }
    }

    /// The stack whose window is showing (nil = closed). Like the FX rack it follows the
    /// selection: picking another stack's track or clip shows that stack.
    var floatingSequencerID: UUID? {
        guard let open = sequencerWindowMainID else { return nil }
        if let m = editorSequencerID { return m }
        return project.track(open)?.sequencer != nil ? open : nil
    }

    func openSequencerWindow(_ mainID: UUID) {
        guard project.track(mainID)?.sequencer != nil else { return }
        sequencerWindowMainID = mainID
    }

    func closeSequencerWindow() { sequencerWindowMainID = nil }

    /// Whether the Editors key is lit: the Step Sequencer window for a sequencer stack, the
    /// Editors pane for everything else.
    var editorKeyLit: Bool { editorSequencerID != nil ? floatingSequencerID != nil : editorOpen }

    /// A clip tile (mixer) or anything else that shows a track's editor: the Step Sequencer
    /// window for a sequencer stack's track or clip, the Editors pane otherwise.
    func showEditor() {
        if let m = editorSequencerID { openSequencerWindow(m) } else { editorOpen = true }
    }

    // MARK: Pattern settings

    /// Length, swing, key or where the pattern sits: every lane re-rendered. One undo step.
    func setSequencerSettings(mainID: UUID, label: String, _ change: (inout SequencerSettings) -> Void) {
        guard let old = project.track(mainID)?.sequencer else { return }
        var new = old
        change(&new)
        new.bars = SequencerSettings.fitBars(new.bars)
        new.swing = min(0.5, max(0, new.swing))
        new.humanize = min(1, max(0, new.humanize))
        new.patternStartBeat = max(0, new.patternStartBeat)
        guard new != old else { return }
        let timing = new.bars != old.bars || new.activeSwing != old.activeSwing || new.patternStartBeat != old.patternStartBeat
        if timing {
            changeAllLanes(mainID: mainID, label: label, settings: new)
        } else {
            edit(label) { p in p.update(mainID) { $0.sequencer = new } }
        }
    }

    /// A knob turn on the pattern (SWING or HUMANIZE amount): live while turning, one undo step at
    /// the end (`endGesture`). The lanes re-render only when the swing in force changes.
    func setSequencerAmountLive(mainID: UUID, _ change: (inout SequencerSettings) -> Void) {
        guard let old = project.track(mainID)?.sequencer else { return }
        var new = old
        change(&new)
        new.swing = min(0.5, max(0, new.swing))
        new.humanize = min(1, max(0, new.humanize))
        guard new != old else { return }
        let bpb = beatsPerBar
        let rerender = new.activeSwing != old.activeSwing
        let lanes = rerender ? project.sequencerRows(mainID).map { ($0.id, drumLane($0, settings: old)) } : []
        project.update(mainID) { $0.sequencer = new }
        for (id, lane) in lanes { project.update(id) { Session.renderLane(&$0, lane: lane, settings: new, beatsPerBar: bpb) } }
        gesture.touched()
    }

    /// The end of a SWING turn: the engine gets the re-rendered lanes with the undo step.
    func endSequencerAmount(_ label: String) {
        guard let before = gestureBefore else { return }
        gestureBefore = nil
        let now = project
        project = before
        if before != now {
            history.push(before, label: label)
            commit(now)
        }
    }

    func setSequencerBars(mainID: UUID, _ bars: Int) {
        setSequencerSettings(mainID: mainID, label: "Pattern \(bars) bar\(bars == 1 ? "" : "s")") { $0.bars = bars }
    }

    func toggleSequencerSwing(mainID: UUID) {
        guard let s = project.track(mainID)?.sequencer else { return }
        setSequencerSettings(mainID: mainID, label: s.swingOn ? "Swing off" : "Swing on") { $0.swingOn.toggle() }
        flash(s.swingOn ? "SWING OFF" : "SWING \(Int((s.swing * 200).rounded()))%")
    }

    func setSequencerKey(mainID: UUID, root: Int? = nil, scaleID: String? = nil, snap: Bool? = nil) {
        setSequencerSettings(mainID: mainID, label: "Sequencer key") { s in
            if let root { s.keyRoot = (root % 12 + 12) % 12 }
            if let scaleID { s.scaleID = scaleID }
            if let snap { s.snap = snap }
        }
    }

    /// The scale's degrees for the PITCH lane (chromatic when the id is unknown).
    static func scaleDegrees(_ id: String) -> [Int] {
        MusicScale.all.first { $0.id == id }?.degrees ?? Array(0..<12)
    }

    /// ◀ / ▶ BAR: the lanes play from one bar earlier or later.
    func moveSequencerPattern(mainID: UUID, byBars bars: Int) {
        guard let s = project.track(mainID)?.sequencer else { return }
        let to = max(0, SequencerSteps.barStart(s.patternStartBeat, beatsPerBar: beatsPerBar) + Double(bars) * beatsPerBar)
        setSequencerSettings(mainID: mainID, label: "Pattern at bar \(Int(to / beatsPerBar) + 1)") { $0.patternStartBeat = to }
    }

    /// AT PLAYHEAD: the lanes play from the playhead's bar.
    func moveSequencerPatternToPlayhead(mainID: UUID) {
        let to = SequencerSteps.barStart(playheadBeats, beatsPerBar: beatsPerBar)
        setSequencerSettings(mainID: mainID, label: "Pattern at bar \(Int(to / beatsPerBar) + 1)") { $0.patternStartBeat = to }
    }

    // MARK: Kits and patterns

    /// KIT: every kit lane takes the new kit's sound for its pad (the steps stay); pads the stack
    /// has no lane for yet get one. A lane the kit has no sound for keeps its own. One undo step.
    func loadDrumKit(mainID: UUID, kitID: String) {
        guard let kit = DrumKitLibrary.kit(kitID), project.track(mainID)?.sequencer != nil else { return }
        let rows = project.sequencerRows(mainID)
        var swaps: [UUID: (slot: InstrumentSlot, sound: String)] = [:]
        var missing: Set<DrumPad> = []
        for sound in kit.sounds {
            guard let pad = DrumPad(rawValue: sound.pad) else { continue }
            if let row = rows.first(where: { $0.drumLane?.pad == pad }) {
                guard let url = DrumKitLibrary.sampleURL(sound.file), let file = QuickSamplerHost.importFile(url) else { continue }
                swaps[row.id] = (laneSlot(file: file, sound: sound.name, reusing: row.instrument), sound.name.uppercased())
            } else {
                missing.insert(pad)
            }
        }
        let room = max(0, SequencerSettings.maxRows - rows.count)
        let added = Array(kitRowTracks(kit, pads: missing, mainID: mainID, firstColor: rows.count + 1).prefix(room))
        guard !swaps.isEmpty || !added.isEmpty else { flash("COULDN'T READ \(kit.name)'S SOUNDS"); return }
        guard let s0 = project.track(mainID)?.sequencer else { return }
        let bpb = beatsPerBar
        let rendered = added.map { r -> Track in
            var r = r
            Session.renderLane(&r, lane: r.drumLane ?? DrumLane(), settings: s0, beatsPerBar: bpb)
            return r
        }
        edit("Kit \(kit.name)") { p in
            p.update(mainID) { $0.sequencer?.kitID = kit.id; $0.stackCollapsed = false }
            for (id, swap) in swaps {
                p.update(id) { t in
                    t.instrument = swap.slot
                    t.drumLane?.sound = swap.sound
                }
            }
            p.tracks.append(contentsOf: rendered)
            p.normalizeStacks()
        }
        let kept = rows.filter { r in r.drumLane?.pad != nil && swaps[r.id] == nil }.count
        flash("KIT \(kit.name)" + (added.isEmpty ? "" : " · \(added.count) NEW LANE\(added.count == 1 ? "" : "S")")
              + (kept > 0 ? " · \(kept) KEPT THEIR SOUND" : ""))
    }

    /// PATTERN: the kit lanes take the pattern's parts (kit lanes it has no part for are
    /// cleared; your own sounds stay as they are), and its swing. A part for a pad the stack
    /// has no lane for adds that lane from the loaded kit. The song's tempo stays. One undo step.
    func loadDrumPattern(mainID: UUID, name: String) {
        guard let pattern = DrumKitLibrary.pattern(named: name), let old = project.track(mainID)?.sequencer else { return }
        var s = old
        s.patternName = pattern.name
        let swing = SequencerSteps.swingFraction(mpcPercent: pattern.swing)
        s.swingOn = swing > 0.001
        if s.swingOn { s.swing = swing }
        let rows = project.sequencerRows(mainID)
        let have = Set(rows.compactMap { $0.drumLane?.pad })
        let wanted = Set(pattern.lanes.keys.compactMap { DrumPad.laneKeys[$0] })
        let kit = DrumKitLibrary.kit(s.kitID) ?? DrumKitLibrary.kits.first
        let room = max(0, SequencerSettings.maxRows - rows.count)
        let added = kit.map { Array(kitRowTracks($0, pads: wanted.subtracting(have), mainID: mainID, firstColor: rows.count + 1).prefix(room)) } ?? []
        let bpb = beatsPerBar
        func part(_ pad: DrumPad?, _ lane: DrumLane) -> DrumLane {
            guard let pad else { return lane }
            guard let key = DrumPad.laneKeys.first(where: { $0.value == pad })?.key, let text = pattern.lanes[key] else {
                return SequencerSteps.cleared(lane)
            }
            return SequencerSteps.lane(fromPattern: text, key: key, pattern: pattern, steps: s.steps).with(pad: pad, sound: lane.sound)
        }
        let newRows = added.map { r -> Track in
            var r = r
            Session.renderLane(&r, lane: part(r.drumLane?.pad, r.drumLane ?? DrumLane()), settings: s, beatsPerBar: bpb)
            return r
        }
        let lanes = rows.map { ($0.id, part($0.drumLane?.pad, drumLane($0, settings: old))) }
        let final = s
        edit("Pattern \(pattern.name)") { p in
            p.update(mainID) { $0.sequencer = final; $0.stackCollapsed = false }
            for (id, lane) in lanes { p.update(id) { Session.renderLane(&$0, lane: lane, settings: final, beatsPerBar: bpb) } }
            p.tracks.append(contentsOf: newRows)
            p.normalizeStacks()
        }
        for row in project.sequencerRows(mainID) {
            if let r = SequencerSteps.patternRegion(in: row.regions, at: final.patternStartBeat) { growSong(to: r.endBeats) }
        }
        let missing = wanted.subtracting(have).count - added.count
        flash("\(pattern.name) · \(Int(pattern.bpm.rounded())) BPM FEEL" + (missing > 0 ? " · \(missing) PART\(missing == 1 ? "" : "S") WITHOUT A SOUND" : ""))
    }

    // MARK: Export to the arrangement

    /// A lane's MIDI key: one pass of the lane becomes a MIDI clip on its own new track (the
    /// lane's sound, Audio FX, fader and pan) inside the Drum Buss Summing Stack, made at the
    /// bottom the first time and reused after. The notes sit on C1 + each step's pitch, ready
    /// for the piano roll. The lane switches off so the part doesn't play twice. One undo step.
    @discardableResult
    func exportSequencerLane(mainID: UUID, rowID: UUID) -> UUID? {
        guard let s = project.track(mainID)?.sequencer, let row = project.track(rowID) else { return nil }
        let lane = drumLane(row, settings: s)
        guard lane.steps.prefix(s.steps).contains(where: \.on) else { flash("\(row.name) HAS NO STEPS TO EXPORT"); return nil }
        var t = Session.duplicated(row, withContent: false)
        t.name = row.name
        t.drumLane = nil
        t.stepPitch = nil
        t.mute = false
        t.icon = "pianokeys"
        t.laneHeight = 80
        var region = SequencerSteps.exportRegion(lane: lane, name: row.name, settings: s)
        // The lane's own note (a row note moved off C1) carries over.
        let shift = row.stepRowPitch - SequencerSteps.defaultPitch
        if shift != 0 { for k in region.notes.indices { region.notes[k].pitch = min(127, max(0, region.notes[k].pitch + shift)) } }
        t.regions = [region]
        let existing = project.drumBussID
        var buss = Track(name: Session.drumBussName, kind: .bus)
        buss.stackKind = .summing
        buss.icon = "square.stack.3d.down.forward.fill"
        buss.color = .red
        buss.laneHeight = 80
        let bussID = existing ?? buss.id
        t.stackParentID = bussID
        let newTrack = t
        let newBuss = buss
        edit("Export \(row.name) to \(Session.drumBussName)") { p in
            if existing == nil { p.tracks.append(newBuss) }
            p.update(bussID) { $0.stackCollapsed = false }
            p.tracks.append(newTrack)
            p.update(rowID) { $0.mute = true }
            p.normalizeStacks()
        }
        growSong(to: region.endBeats)
        flash("\(row.name) → \(Session.drumBussName.uppercased()) · NEW MIDI CLIP · LANE OFF")
        return newTrack.id
    }

    // MARK: Lanes

    /// The green lamp: the lane plays or not (its track's mute).
    func toggleSequencerLane(_ rowID: UUID) {
        guard let row = project.track(rowID) else { return }
        setMute(rowID, !row.mute)
    }

    /// Tapping a lane's name: hear its sound (on its own track, through its plug-ins).
    func auditionSequencerRow(_ rowID: UUID, pitch: Int = 0) {
        guard let row = project.track(rowID) else { return }
        auditionBriefly([(min(127, max(0, row.stepRowPitch + pitch)), noteVelocity)], trackID: rowID, seconds: 0.4)
    }

    /// Lighting a step: hear it only while the transport is stopped. While playing (or
    /// recording) the new step is silent and simply plays when the playhead reaches it,
    /// so it never sounds twice.
    func auditionAddedStep(_ rowID: UUID) {
        guard SequencerSteps.previewsAddedStep(playing: isTransportPlaying || takeInProgress) else { return }
        auditionSequencerRow(rowID)
    }

    /// Remove Lane: the lane's track goes (one undo step).
    func removeSequencerRow(_ rowID: UUID) {
        deleteTracks([rowID])
    }
}

extension DrumLane {
    /// The same steps with the lane's own kit pad and sound name kept.
    func with(pad: DrumPad?, sound: String?) -> DrumLane {
        var l = self
        l.pad = pad
        l.sound = sound
        return l
    }
}
