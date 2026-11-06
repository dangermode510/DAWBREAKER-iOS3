// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Sequencer stacks (Tyrone, 2026-11-06)
//
// "add sounds from the library and put them directly onto the tracks area to create a sequencer
// stack, the sequencer routes each sound onto its own track grouped together like a summing
// stack would be grouped letting you add audio fx" — Logic's Drum Machine Designer, built fresh.
//
//   Sound(s) dropped on the track headers › "Create new track with…" › Sequencer Stack
//                      (Model/HeaderDrop.swift, like Logic's Drum Machine Designer choice), or
//                      Create Sequencer Stack in an audio region's / track's menu. The
//                      arrangement never makes one: sounds there load as audio (Tyrone, 2026-11-06).
//                      Each distinct sound becomes a row of a new sequencer stack: a Summing Stack main (SEQ n, an aux that hosts
//                      Audio FX, sends and automation) and one software instrument track per
//                      sound, each with Quick Sampler (one shot, the sound on C1) and its own
//                      Audio FX, M / S, fader and pan. Every row gets a looping pattern region.
//   Add to SEQ n (the header drop's menu on a stack's main or row), or sound(s) / a folder
//                      dropped on the Step Sequencer grid: one more row per sound, at the bottom.
//   E on the main or a row   the Step Sequencer (Editors/StepSequencerView.swift): one row per
//                      sound, steps × rate, swing, velocity, pattern bar; PIANO ROLL opens a
//                      row's notes in the roll.
//
// The stack is a normal Summing Stack (Model/TrackStacks.swift): collapse, mute / solo, Flatten,
// Delete, Save Patch all work as they do there; the main just also carries `SequencerSettings`.
// The steps are notes (Model/SequencerSteps.swift). A row's notes are pads, not pitches, so
// Scale Lock leaves them alone (`isSequencerRow`).

extension Project {
    /// The sequencer stack a track belongs to: its own id for a main, the main's for a row.
    func sequencerMainID(for id: UUID) -> UUID? {
        guard let t = track(id) else { return nil }
        if t.sequencer != nil && t.stackKind == .summing { return id }
        if let p = t.stackParentID, let main = track(p), main.sequencer != nil, main.stackKind == .summing, t.kind == .midi { return p }
        return nil
    }

    /// A sequencer stack's rows, top to bottom.
    func sequencerRows(_ mainID: UUID) -> [Track] {
        tracks.filter { $0.stackParentID == mainID && $0.kind == .midi }
    }

    /// A row of a sequencer stack (its notes are pads: Scale Lock never moves them).
    func isSequencerRow(_ id: UUID) -> Bool {
        guard let t = track(id), t.kind == .midi, let p = t.stackParentID, let main = track(p) else { return false }
        return main.sequencer != nil && main.stackKind == .summing
    }
}

extension Track {
    /// The note a sequencer row's steps write.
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

    // MARK: Creating

    /// The rows a payload's sounds become: each copied into the project's Audio folder and put
    /// on a Quick Sampler (one shot, the sound on C1) on its own software instrument track.
    private func sequencerRowTracks(_ payload: DragPayload, names: [URL: String] = [:], mainID: UUID, room: Int, firstColor: Int) -> (rows: [Track], skipped: Int) {
        payload.withScope { () -> (rows: [Track], skipped: Int) in
            let files = payload.soundFiles()
            var rows: [Track] = []
            var skipped = max(0, files.count - room)
            for url in files.prefix(max(0, room)) {
                let name = names[url] ?? url.deletingPathExtension().lastPathComponent
                guard let file = QuickSamplerHost.importFile(url) else { skipped += 1; continue }
                var patch = QuickSamplerHost.patch(fileName: file, sampleName: name)
                patch.mode = .oneShot            // a hit plays to its end, whatever the step length
                var slot = InstrumentSlot(source: .internalModule(typeID: QuickSamplerStock.typeID))
                slot.auState = QuickSamplerStock.encode(patch)
                var t = Track(name: name.uppercased(), kind: .midi)
                t.instrument = slot
                t.stackParentID = mainID
                t.icon = "square.grid.3x3.fill"
                t.color = TrackColor.allCases[(firstColor + rows.count) % TrackColor.allCases.count]
                t.laneHeight = 64
                rows.append(t)
            }
            return (rows, skipped)
        }
    }

    /// Sounds → a new sequencer stack at the bottom, its pattern at the bar of `atBeat`. One
    /// undo step. Returns the main's id. (`names`: row names for files whose own name isn't the
    /// sound's, like the project's audio files.)
    @discardableResult
    func createSequencerStack(_ payload: DragPayload, names: [URL: String] = [:], atBeat: Double) -> UUID? {
        let count = project.tracks.filter { $0.sequencer != nil }.count + 1
        var main = Track(name: "SEQ \(count)", kind: .bus)
        main.stackKind = .summing
        main.icon = "square.grid.4x3.fill"
        main.color = .orange
        main.laneHeight = 80
        main.sequencer = SequencerSettings(patternStartBeat: SequencerSteps.barStart(atBeat, beatsPerBar: beatsPerBar))
        let built = sequencerRowTracks(payload, names: names, mainID: main.id, room: SequencerSettings.maxRows, firstColor: count)
        guard !built.rows.isEmpty, let settings = main.sequencer else {
            flash(built.skipped > 0 ? "COULDN'T READ THOSE SOUNDS" : "DROP SOUNDS TO MAKE A SEQUENCER STACK")
            return nil
        }
        let rows = built.rows.map { r -> Track in
            var r = r
            r.regions = [SequencerSteps.newRegion(name: r.name, settings: settings, beatsPerBar: beatsPerBar, nextRegionStart: nil)]
            return r
        }
        let newMain = main
        edit("New Sequencer Stack") { p in
            p.tracks.append(newMain)
            p.tracks.append(contentsOf: rows)
            p.normalizeStacks()
        }
        select(main.id)
        trackSelectionAnchor = main.id
        sequencerShowsRoll = false
        editorOpen = true
        if let end = rows.first?.regions.first?.endBeats { growSong(to: end) }
        flash("\(main.name) · \(rows.count) SOUND\(rows.count == 1 ? "" : "S")" + (built.skipped > 0 ? " · \(built.skipped) SKIPPED" : ""))
        return main.id
    }

    /// Sound(s) or a folder dropped on a sequencer stack: a row per sound at the bottom of the
    /// stack, each with an empty region where the other rows have their pattern. One undo step.
    @discardableResult
    func addSequencerRows(_ payload: DragPayload, to mainID: UUID) -> Int {
        guard let main = project.track(mainID), let settings = main.sequencer else { return 0 }
        let existing = project.sequencerRows(mainID)
        let room = SequencerSettings.maxRows - existing.count
        guard room > 0 else { flash("A SEQUENCER STACK HOLDS \(SequencerSettings.maxRows) SOUNDS"); return 0 }
        let built = sequencerRowTracks(payload, mainID: mainID, room: room, firstColor: existing.count + 1)
        guard !built.rows.isEmpty else { flash(built.skipped > 0 ? "COULDN'T READ THOSE SOUNDS" : "NO SOUNDS TO ADD"); return 0 }
        // The pattern region the other rows have (same place, length and loop), else a new one.
        let template = existing.lazy.compactMap { SequencerSteps.patternRegion(in: $0.regions, at: settings.patternStartBeat) }.first
        let rows = built.rows.map { r -> Track in
            var r = r
            if var copy = template {
                copy.id = UUID(); copy.name = r.name; copy.notes = []; copy.muted = false; copy.color = nil
                r.regions = [copy]
            } else {
                r.regions = [SequencerSteps.newRegion(name: r.name, settings: settings, beatsPerBar: beatsPerBar, nextRegionStart: nil)]
            }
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
    /// regions becomes a row of a new sequencer stack, its pattern at the first one's bar. The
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

    // MARK: Steps

    /// The row's region the grid edits, if it has one.
    func sequencerRegion(mainID: UUID, rowID: UUID) -> Region? {
        guard let s = project.track(mainID)?.sequencer, let row = project.track(rowID) else { return nil }
        return SequencerSteps.patternRegion(in: row.regions, at: s.patternStartBeat)
    }

    /// The start of the row's first region after the pattern start (a new region stops there).
    private func nextRegionStart(_ row: Track, after beat: Double) -> Double? {
        row.regions.map(\.startBeats).filter { $0 > beat + 1e-9 }.min()
    }

    /// Changes one row's pattern region (made first when the row has none). `live`: a drag
    /// in progress (screen only, `commitSequencerGesture` lands it as one undo step).
    private func changeSequencerRow(mainID: UUID, rowID: UUID, label: String, live: Bool, _ change: (SequencerSettings, Int, Region) -> Region) {
        guard let s = project.track(mainID)?.sequencer, let row = project.track(rowID) else { return }
        let pitch = row.stepRowPitch
        var created = false
        let region: Region
        if let r = SequencerSteps.patternRegion(in: row.regions, at: s.patternStartBeat) {
            region = r
        } else {
            region = SequencerSteps.newRegion(name: row.name, settings: s, beatsPerBar: beatsPerBar, nextRegionStart: nextRegionStart(row, after: s.patternStartBeat))
            created = true
        }
        let changed = change(s, pitch, region)
        guard created || changed != region else { return }
        let apply: (inout Project) -> Void = { p in
            p.update(rowID) { t in
                if created { t.regions.append(changed) } else { t.update(region: region.id) { $0 = changed } }
            }
        }
        if live { liveEdit(apply) } else { edit(label, apply) }
        if created { growSong(to: changed.endBeats) }
    }

    /// Lights or clears steps of a row (a tap, or a paint drag across the row).
    func setSequencerSteps(mainID: UUID, rowID: UUID, steps: [Int], on: Bool, velocity: Int, live: Bool = false) {
        changeSequencerRow(mainID: mainID, rowID: rowID, label: on ? "Add steps" : "Clear steps", live: live) { s, pitch, r in
            SequencerSteps.setting(on, steps: steps, pitch: pitch, velocity: velocity, settings: s, region: r)
        }
    }

    /// A lit step's velocity (the VELOCITY mode's drag).
    func setSequencerVelocity(mainID: UUID, rowID: UUID, step: Int, velocity: Int, live: Bool = false) {
        changeSequencerRow(mainID: mainID, rowID: rowID, label: "Step velocity", live: live) { s, pitch, r in
            SequencerSteps.settingVelocity(velocity, step: step, pitch: pitch, settings: s, region: r)
        }
    }

    /// The end of a paint or velocity drag: everything it changed is one undo step.
    func commitSequencerGesture(_ label: String) {
        edit(label) { _ in }
    }

    /// Clear Row: every step of the row off.
    func clearSequencerRow(mainID: UUID, rowID: UUID) {
        guard sequencerRegion(mainID: mainID, rowID: rowID) != nil else { return }
        changeSequencerRow(mainID: mainID, rowID: rowID, label: "Clear row", live: false) { s, pitch, r in
            SequencerSteps.clearing(pitch: pitch, settings: s, region: r)
        }
    }

    /// Clear Pattern: every row's steps off. One undo step.
    func clearSequencerPattern(mainID: UUID) {
        guard let s = project.track(mainID)?.sequencer else { return }
        let rows = project.sequencerRows(mainID)
        edit("Clear pattern") { p in
            for row in rows {
                guard let r = SequencerSteps.patternRegion(in: row.regions, at: s.patternStartBeat) else { continue }
                let cleared = SequencerSteps.clearing(pitch: row.stepRowPitch, settings: s, region: r)
                p.update(row.id) { $0.update(region: r.id) { $0 = cleared } }
            }
        }
    }

    // MARK: Layout of the grid

    /// Steps, rate or swing: the lit steps keep their step numbers (moved to the new timing),
    /// and regions that start at the pattern loop the new pattern length. One undo step.
    func setSequencerSettings(mainID: UUID, label: String, _ change: (inout SequencerSettings) -> Void) {
        guard let old = project.track(mainID)?.sequencer else { return }
        var new = old
        change(&new)
        new.steps = min(64, max(1, new.steps))
        new.swing = min(0.5, max(0, new.swing))
        new.patternStartBeat = max(0, new.patternStartBeat)
        guard new != old else { return }
        let rows = project.sequencerRows(mainID)
        let timing = new.rate != old.rate || new.swing != old.swing || new.steps != old.steps
        let moved = new.patternStartBeat != old.patternStartBeat
        edit(label) { p in
            p.update(mainID) { $0.sequencer = new }
            guard timing, !moved else { return }
            for row in rows {
                guard let r = SequencerSteps.patternRegion(in: row.regions, at: old.patternStartBeat) else { continue }
                let next = row.regions.map(\.startBeats).filter { $0 > r.startBeats + 1e-9 }.min()
                let sized = SequencerSteps.resized(r, settings: new, nextRegionStart: next)
                let out = SequencerSteps.retimed(pitch: row.stepRowPitch, from: old, to: new, original: r, resized: sized)
                p.update(row.id) { $0.update(region: r.id) { $0 = out } }
            }
        }
        if timing {
            for row in project.sequencerRows(mainID) {
                if let r = SequencerSteps.patternRegion(in: row.regions, at: new.patternStartBeat) { growSong(to: r.endBeats) }
            }
        }
    }

    func setSequencerStepCount(mainID: UUID, _ steps: Int) {
        setSequencerSettings(mainID: mainID, label: "Pattern length \(steps) steps") { $0.steps = steps }
    }

    func setSequencerRate(mainID: UUID, _ rate: SequencerRate) {
        setSequencerSettings(mainID: mainID, label: "Step rate \(rate.rawValue)") { $0.rate = rate }
    }

    func setSequencerSwing(mainID: UUID, _ swing: Double) {
        setSequencerSettings(mainID: mainID, label: "Swing \(Int((swing * 100).rounded()))%") { $0.swing = swing }
    }

    /// ◀ / ▶ BAR: the grid edits the pattern one bar earlier or later.
    func moveSequencerPattern(mainID: UUID, byBars bars: Int) {
        guard let s = project.track(mainID)?.sequencer else { return }
        let to = max(0, SequencerSteps.barStart(s.patternStartBeat, beatsPerBar: beatsPerBar) + Double(bars) * beatsPerBar)
        setSequencerSettings(mainID: mainID, label: "Pattern at bar \(Int(to / beatsPerBar) + 1)") { $0.patternStartBeat = to }
    }

    /// AT PLAYHEAD: the grid edits the pattern at the playhead's bar.
    func moveSequencerPatternToPlayhead(mainID: UUID) {
        let to = SequencerSteps.barStart(playheadBeats, beatsPerBar: beatsPerBar)
        setSequencerSettings(mainID: mainID, label: "Pattern at bar \(Int(to / beatsPerBar) + 1)") { $0.patternStartBeat = to }
    }

    // MARK: Rows

    /// A row's note: the steps write it, and the row's notes on the old note move with it.
    func setSequencerRowPitch(rowID: UUID, _ pitch: Int) {
        guard let row = project.track(rowID) else { return }
        let old = row.stepRowPitch
        let new = min(127, max(0, pitch))
        guard new != old else { return }
        edit("Row note \(SequencerSteps.noteName(new))") { p in
            p.update(rowID) { t in
                t.stepPitch = new
                for i in t.regions.indices where t.regions[i].kind == .midi {
                    for k in t.regions[i].notes.indices where t.regions[i].notes[k].pitch == old { t.regions[i].notes[k].pitch = new }
                }
            }
        }
        auditionSequencerRow(rowID)
    }

    /// Tapping a row's name: hear its sound (on its own track, through its plug-ins).
    func auditionSequencerRow(_ rowID: UUID) {
        guard let row = project.track(rowID) else { return }
        auditionBriefly([(row.stepRowPitch, noteVelocity)], trackID: rowID, seconds: 0.4)
    }

    /// Remove Row: the row's track goes (one undo step).
    func removeSequencerRow(_ rowID: UUID) {
        deleteTracks([rowID])
    }

    /// PIANO ROLL on a row: the editor shows that row's notes in the piano roll.
    func openSequencerRowInPianoRoll(_ rowID: UUID) {
        select(rowID)
        sequencerShowsRoll = true
        editorOpen = true
    }

    /// STEP SEQUENCER above the piano roll: back to the grid.
    func showSequencerGrid() {
        sequencerShowsRoll = false
    }
}
