// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import SwiftUI

// MARK: - The Step Sequencer in the session
//
// The view's choices (which rows, step size, lane, tool) and every edit it makes. Edits go
// through the session's note funnel (`updateNotes` / `updateRegion`), so each is one undo step,
// reaches the engine as a new MIDI plan, autosaves, and shows in the piano roll at once.
//
// BreakBoss: its pads are notes 36-47 and its 808 plays 48-84 (note 60 = the kit's tuning),
// the same map BreakBoss's own MIDI export uses. Its PATTERNS (every genre's presets) and its
// current pattern can be written into the clip. The clip then drives the pads, so BreakBoss is
// put in PADS mode with FOLLOW DAW off: in LOOP mode a clip note would launch one of its loops,
// and with FOLLOW DAW on its own sequencer would play its pattern on top of the clip.

/// What the lane under the grid edits for the chosen row.
enum StepLane: String, CaseIterable, Identifiable {
    case velocity = "VELOCITY", repeats = "REPEAT", length = "LENGTH", pitch = "PITCH", offset = "OFFSET"
    var id: String { rawValue }
    var hint: String {
        switch self {
        case .velocity: return "how hard each step hits (1-127)"
        case .repeats: return "1-4 hits inside the step (note repeat)"
        case .length: return "how many steps the note holds (808 ties)"
        case .pitch: return "the step's note, ±12 semitones (808)"
        case .offset: return "each step early or late (push / pull)"
        }
    }
}

enum StepTool: String, CaseIterable { case draw = "DRAW", erase = "ERASE" }

/// The Step Sequencer's view state. Only the sequencer's views watch it.
final class StepSequencerUIState: ObservableObject {
    @Published var rowSets: [UUID: StepRowSet] = [:]
    @Published var stepBeats: [UUID: Double] = [:]
    @Published var selectedRow: [UUID: String] = [:]
    @Published var lane: StepLane = .velocity
    @Published var laneOpen = true
    @Published var tool: StepTool = .draw
    /// The PATTERNS menu's last genre: the row dice take new steps in this style.
    @Published var style: String = "Boom Bap"
}

extension StepSequencer {
    /// BreakBoss's channel rack, in its own top-to-bottom order (808 first).
    static func breakBossRows() -> [StepRow] {
        Pad.rackOrder.compactMap { raw in
            guard let pad = Pad(rawValue: raw) else { return nil }
            if pad == .bass808 {
                return StepRow(id: "808", name: "808", pitch: Pad.bassRootNote,
                               pitches: Set(Pad.bassNoteRange).union([pad.midiNote]), pitched: true, pad: raw)
            }
            return StepRow(id: "p\(pad.midiNote)", name: pad.channelTitle, pitch: pad.midiNote, pitches: [pad.midiNote], pad: raw)
        }
    }

    /// A BreakBoss pad's note on a General MIDI kit (PATTERNS on a GM drum track).
    static func gmNote(pad: Int) -> Int {
        switch Pad(rawValue: pad) {
        case .kick: return 36
        case .snare: return 38
        case .clap: return 39
        case .rim: return 37
        case .hat: return 42
        case .openHat: return 46
        case .bass808: return 35
        case .perc1: return 56
        case .perc2: return 54
        case .tomLow: return 45
        case .tomHigh: return 50
        case .cymbal: return 49
        case .none: return 36
        }
    }

    /// The note a BreakBoss hit becomes in a row set (nil: the set has no row for it).
    static func pitch(pad: Int, semis: Float, in set: StepRowSet) -> Int? {
        switch set {
        case .breakBoss:
            if pad == Pad.bass808.rawValue {
                return (Pad.bassRootNote + Int(semis.rounded())).stepClampInt(Pad.bassNoteRange.lowerBound, Pad.bassNoteRange.upperBound)
            }
            return Pad(rawValue: pad)?.midiNote
        case .gmDrums: return gmNote(pad: pad)
        case .key, .chromatic: return nil
        }
    }

    /// A BreakBoss pattern as clip notes, from content beat `start`: each hit on its tick plus its
    /// NOTE OFFSET and its track's push / pull; velocity 0…1 → 1…127; an 808 note keeps its length
    /// (a ringing 808 holds to the next 808 note, at most a bar). A drum hit lasts one 16th, or up
    /// to the next hit of the same note (BreakBoss's rolls), so a repeat always retriggers.
    static func notes(from pattern: PatternData, set: StepRowSet, start: Double = 0) -> [MidiNote] {
        let ppq = Double(PatternData.ppq)
        let lengthBeats = Double(pattern.lengthTicks) / ppq
        var raw: [(beat: Double, pitch: Int, vel: Int, len: Double?)] = []
        for e in pattern.events {
            guard let p = pitch(pad: Int(e.pad), semis: e.semis, in: set) else { continue }
            let beat = max(0, (Double(e.tick) + Double(e.offset) + Double(pattern.shift(pad: Int(e.pad)))) / ppq)
            guard beat < lengthBeats else { continue }
            let len: Double? = Int(e.pad) == Pad.bass808.rawValue && e.length > 0 ? Double(e.length) / ppq : nil
            raw.append((beat, p, max(1, min(127, Int((Double(e.velocity) * 127).rounded()))), len))
        }
        raw.sort { $0.beat < $1.beat }
        var out: [MidiNote] = []
        for (k, h) in raw.enumerated() {
            let isBass = h.len != nil || (set == .breakBoss && Pad.bassNoteRange.contains(h.pitch))
            // the next hit this one must end before: the same note (drums), any 808 note (808)
            let next = raw[(k + 1)...].first { n in
                n.beat > h.beat + 1e-9 && (isBass ? (set == .breakBoss ? Pad.bassNoteRange.contains(n.pitch) || n.pitch == Pad.bass808.midiNote : n.pitch == h.pitch) : n.pitch == h.pitch)
            }?.beat ?? lengthBeats
            var len = h.len ?? (isBass ? 4 : 0.25)
            len = min(len, next - h.beat, lengthBeats - h.beat)
            out.append(MidiNote(pitch: h.pitch, startBeats: start + h.beat, lengthBeats: max(MidiNote.minimumLengthBeats, len), velocity: h.vel))
        }
        return out
    }
}

extension Int {
    fileprivate func stepClampInt(_ lo: Int, _ hi: Int) -> Int { Swift.min(Swift.max(self, lo), hi) }
}

extension Session {
    // MARK: What the sequencer shows

    /// The region the Step Sequencer edits: the same one the piano roll edits.
    func stepRegion(for trackID: UUID) -> Region? {
        editingRegion(for: trackID, atBeat: playheadBeats)
    }

    /// The rows a track starts with: BreakBoss's pads when BreakBoss plays it, the key's notes for
    /// a melodic stock instrument, General MIDI drums for anything else (AUv3 kits, Quick Sampler kits).
    func defaultStepRowSet(for trackID: UUID) -> StepRowSet {
        if breakBoss(on: trackID) != nil { return .breakBoss }
        if let id = project.track(trackID)?.instrument?.source.internalTypeID, id == MS26Stock.descriptor.typeID { return .key }
        return .gmDrums
    }

    func stepRowSet(for trackID: UUID) -> StepRowSet { stepSeq.rowSets[trackID] ?? defaultStepRowSet(for: trackID) }

    func stepRows(for trackID: UUID, region: Region?) -> [StepRow] {
        let base: [StepRow]
        switch stepRowSet(for: trackID) {
        case .breakBoss: base = StepSequencer.breakBossRows()
        case .gmDrums: base = StepSequencer.gmRows
        case .key: base = StepSequencer.keyRows(root: project.key.root, degrees: project.key.scale.degrees)
        case .chromatic: base = StepSequencer.chromaticRows
        }
        return StepSequencer.rows(base, covering: region?.notes ?? [])
    }

    func stepBeats(for trackID: UUID) -> Double { stepSeq.stepBeats[trackID] ?? 0.25 }

    /// The pattern a region repeats: its loop length when looped, else its length.
    static func patternBeats(_ r: Region) -> Double {
        r.looped && r.loopLengthBeats > 0 ? r.loopLengthBeats : r.lengthBeats
    }

    func stepGrid(for trackID: UUID, region: Region) -> StepGrid {
        let step = stepBeats(for: trackID)
        let steps = max(1, Int((Session.patternBeats(region) / step + 1e-6).rounded(.down)))
        return StepGrid(startBeat: region.offsetBeats, stepBeats: step, steps: min(steps, 512), swing: region.stepSwing)
    }

    // MARK: Edits (each one undo step; drags land on commit)

    /// A step edit on the clip's notes. The first edit on a BreakBoss track hands its pads to the clip.
    func editSteps(trackID: UUID, regionID: UUID, commit: Bool = true, _ change: (inout [MidiNote]) -> Void) {
        updateNotes(regionID: regionID, trackID: trackID, commit: commit, change)
        if commit { handBreakBossToClip(trackID) }
    }

    /// BreakBoss on this track: PADS mode, FOLLOW DAW off, so the clip's notes play its pads and
    /// its own sequencer stays quiet. Said once, on the control bar.
    func handBreakBossToClip(_ trackID: UUID) {
        guard let bb = breakBoss(on: trackID) else { return }
        let c = bb.controller
        guard c.value(.followDAW) > 0.5 || c.value(.playMode) > 0.5 else { return }
        c.set(.followDAW, 0, show: false)
        c.set(.playMode, 0, show: false)
        flash("BREAKBOSS: THE CLIP PLAYS ITS PADS · ITS OWN PATTERN IS OFF")
    }

    /// BB PATTERN switch: BreakBoss's own sequencer back on with the song (LOOP mode, FOLLOW DAW),
    /// or off again.
    func setBreakBossOwnPattern(_ trackID: UUID, on: Bool) {
        guard let c = breakBoss(on: trackID)?.controller else { return }
        c.set(.followDAW, on ? 1 : 0, show: false)
        c.set(.playMode, on ? 1 : 0, show: false)
        flash(on ? "BREAKBOSS PLAYS ITS OWN PATTERN WITH THE SONG" : "BREAKBOSS: THE CLIP PLAYS ITS PADS")
    }

    /// BARS: the pattern's length. A looped region repeats the new length; a plain one becomes it.
    func setPatternBars(trackID: UUID, regionID: UUID, bars: Int) {
        let beats = Double(max(1, bars)) * beatsPerBar
        edit("Pattern length") { p in
            p.update(trackID) { t in
                t.update(region: regionID) { r in
                    if r.looped {
                        r.loopLengthBeats = beats
                        r.lengthBeats = max(r.lengthBeats, beats)
                    } else {
                        r.lengthBeats = beats
                    }
                }
            }
        }
        if let r = project.track(trackID)?.region(regionID) { growSong(to: r.endBeats) }
    }

    /// SWING knob: the knob and every odd step's notes move together (one undo step per turn).
    func setStepSwing(trackID: UUID, regionID: UUID, to value: Double, commit: Bool) {
        let step = stepBeats(for: trackID)
        updateRegion(regionID: regionID, trackID: trackID, commit: commit, label: "Swing") { r in
            let new = min(max(value, 0), 1)
            let steps = max(1, Int((Session.patternBeats(r) / step + 1e-6).rounded(.down)))
            let grid = StepGrid(startBeat: r.offsetBeats, stepBeats: step, steps: steps, swing: r.stepSwing)
            StepSequencer.applySwing(&r.notes, grid: grid, from: r.stepSwing, to: new)
            r.stepSwing = new
        }
    }

    /// No region yet: a one-bar looping pattern region at the playhead's bar.
    func createStepPattern(trackID: UUID) {
        createPatternRegion(trackID: trackID, atBeat: playheadBeats)
    }

    /// Hear a row (tap its name). While the song records, the hit is recorded like a pad.
    /// A Library item dropped on a row's header. A sound swaps the sound that row plays: on a
    /// BreakBoss track, the pad behind the row (its channel in BreakBoss's rack takes the sound and
    /// its name). Anything else (an instrument, an effect, a folder) lands on the track as it would
    /// anywhere in the editor.
    func dropSound(_ payload: DragPayload, onStepRow row: StepRow, trackID: UUID) {
        guard payload.kind == .sample else { drop(payload, onTrack: trackID, atBeat: playheadBeats); return }
        swapRowSound(row, trackID: trackID) { LibrarySound.fromLibrary(payload) }
    }

    /// A sound file onto a row: dragged from the Files app, or picked with the row's Import from Files….
    func importSound(_ url: URL, onStepRow row: StepRow, trackID: UUID) {
        swapRowSound(row, trackID: trackID) { LibrarySound.fromFile(url) }
    }

    /// The pad a row plays on a BreakBoss track (nil: not a BreakBoss track, or a row off its pads).
    func breakBossPad(for row: StepRow, trackID: UUID) -> Int? {
        guard breakBoss(on: trackID) != nil else { return nil }
        return row.pad ?? Pad.index(forMIDINote: row.pitch)
    }

    /// The row's sound back to the kit's own (its notes stay).
    func revertRowSound(_ row: StepRow, trackID: UUID) {
        guard let c = breakBoss(on: trackID)?.controller, let pad = breakBossPad(for: row, trackID: trackID),
              let channel = c.rackChannels.first(where: { $0.pad == pad }) else { return }
        c.revertRackSound(channel.id)
        flash("\(row.name) · KIT SOUND")
    }

    private func swapRowSound(_ row: StepRow, trackID: UUID, sound make: () -> LibrarySound?) {
        guard let bb = breakBoss(on: trackID) else {
            let name = project.track(trackID)?.instrument?.source.displayName.uppercased() ?? "NO INSTRUMENT"
            flash("EVERY ROW PLAYS \(name) · ROW SOUNDS SWAP ON BREAKBOSS TRACKS")
            return
        }
        let pad = row.pad ?? Pad.index(forMIDINote: row.pitch)
        guard let pad, let channel = bb.controller.rackChannels.first(where: { $0.pad == pad }) else {
            flash("PICK ROWS › BREAKBOSS PADS TO SWAP A ROW'S SOUND")
            return
        }
        guard let sound = make() else { flash("COULDN'T OPEN THAT SOUND"); return }
        bb.controller.replaceRackSound(channel.id, with: sound)
        flash("\(sound.name) → \(row.name)")
    }

    func auditionStepRow(_ row: StepRow, velocity: Int) {
        liveNoteOn(row.pitch, velocity: velocity)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in self?.liveNoteOff(row.pitch) }
    }

    // MARK: BreakBoss's patterns into the clip

    /// The region a whole pattern lands in: the edited one, else a new looping one at the playhead.
    private func patternTarget(trackID: UUID, name: String) -> UUID? {
        if let r = stepRegion(for: trackID) { return r.id }
        guard project.track(trackID)?.kind == .midi else { return nil }
        let start = (playheadBeats / beatsPerBar).rounded(.down) * beatsPerBar
        let r = Region(kind: .midi, name: name, startBeats: start, lengthBeats: beatsPerBar, looped: true)
        edit("Create Pattern Region") { $0.update(trackID) { $0.regions.append(r) } }
        selectedRegionID = r.id
        return r.id
    }

    /// Write a BreakBoss pattern into the clip: its notes replace the clip's, the region loops
    /// the pattern's length, and SWING takes the pattern's swing. One undo step.
    func writePattern(_ pattern: PatternData, swing: Double, name: String, trackID: UUID) {
        let set = stepRowSet(for: trackID)
        guard set == .breakBoss || set == .gmDrums else { flash("PATTERNS NEED BREAKBOSS PADS OR GM DRUMS ROWS"); return }
        guard let regionID = patternTarget(trackID: trackID, name: name) else { return }
        guard let region = project.track(trackID)?.region(regionID) else { return }
        let trackName = project.track(trackID)?.name
        let beats = max(Double(pattern.lengthTicks) / Double(PatternData.ppq), Region.minimumLengthBeats)
        var notes = StepSequencer.notes(from: pattern, set: set, start: region.offsetBeats)
        let step = 0.25
        let grid = StepGrid(startBeat: region.offsetBeats, stepBeats: step, steps: max(1, Int((beats / step).rounded(.down))), swing: 0)
        let sw = min(max(swing, 0), 1)
        StepSequencer.applySwing(&notes, grid: grid, from: 0, to: sw)
        edit("Pattern \(name)") { p in
            p.update(trackID) { t in
                t.update(region: regionID) { r in
                    r.notes = notes
                    r.looped = true
                    r.loopLengthBeats = beats
                    r.lengthBeats = max(r.lengthBeats, beats)
                    r.stepSwing = sw
                    if r.name.isEmpty || r.name == "Pattern" || r.name == trackName { r.name = name }
                }
            }
        }
        stepSeq.stepBeats[trackID] = step
        if let r = project.track(trackID)?.region(regionID) { growSong(to: r.endBeats) }
        handBreakBossToClip(trackID)
        flash("\(name) → CLIP · \(notes.count) NOTES")
    }

    /// PATTERNS menu: one of BreakBoss's presets (every genre) into the clip.
    func writePreset(_ preset: PatternPreset, trackID: UUID) {
        stepSeq.style = preset.style
        writePattern(preset.pattern, swing: Double(preset.bounce), name: preset.name, trackID: trackID)
    }

    /// BREAKBOSS → CLIP: the pattern on BreakBoss's screen (what its own sequencer was playing),
    /// with its SWING, as notes in the clip. This is how a beat made inside BreakBoss gets into
    /// the song: from here the clip plays it, records with it and shows it in the piano roll.
    func writeBreakBossPattern(trackID: UUID) {
        guard let c = breakBoss(on: trackID)?.controller else { flash("BREAKBOSS IS NOT ON THIS TRACK"); return }
        guard c.loops.indices.contains(c.screenPattern) else { flash("BREAKBOSS HAS NO PATTERN"); return }
        stepSeq.rowSets[trackID] = .breakBoss
        let p = c.loops[c.screenPattern]
        stepSeq.style = PatternRandomizer.style(for: c.state.presetName)
        writePattern(p, swing: Double(c.value(.bounce)), name: p.name.isEmpty ? "BreakBoss" : p.name, trackID: trackID)
    }

    // MARK: BreakBoss's kits

    /// KIT menu: one of BreakBoss's factory kits on this track, the way BreakBoss's own KITS menu picks it
    /// (the kit decides the mode). A track without BreakBoss gets it as its instrument first (Undo brings
    /// the old one back); the rows become BreakBoss's pads so the steps play the kit (Tyrone, Nov 6).
    func selectStepKit(_ kit: KitDefinition, trackID: UUID) {
        guard let c = breakBossForKits(trackID) else { return }
        c.selectKit(kit)
        stepSeq.rowSets[trackID] = .breakBoss
        flash("KIT \(kit.name) · \(KitLibrary.mode(of: kit).title)")
    }

    /// KIT menu, MY KITS: a kit saved in BreakBoss.
    func selectStepUserKit(_ name: String, trackID: UUID) {
        guard let c = breakBossForKits(trackID) else { return }
        c.selectUserKit(name)
        stepSeq.rowSets[trackID] = .breakBoss
        flash("KIT \(name.uppercased())")
    }

    /// The kit on this track's BreakBoss, for the KIT chip ("—" without BreakBoss).
    func stepKitName(trackID: UUID) -> String {
        breakBoss(on: trackID)?.controller.state.kitName ?? "—"
    }

    private func breakBossForKits(_ trackID: UUID) -> KnockController? {
        if let c = breakBoss(on: trackID)?.controller { return c }
        guard let t = project.track(trackID), t.supportsInstrument else { flash("KITS NEED A MIDI TRACK"); return nil }
        let replaced = t.instrument?.source.displayName
        setInstrument(.internalModule(typeID: BreakBossStock.descriptor.typeID), channelID: trackID)
        guard let c = breakBoss(on: trackID)?.controller else { flash("BREAKBOSS DIDN'T LOAD"); return nil }
        if let replaced { flash("BREAKBOSS REPLACES \(replaced.uppercased()) · UNDO TO GET IT BACK") }
        return c
    }

    /// The dice on a row: new steps in the PATTERNS style (BreakBoss's channel randomizer) for a
    /// pad row, a light random part for any other row. One undo step.
    func randomizeStepRow(_ row: StepRow, trackID: UUID, regionID: UUID, grid: StepGrid) {
        let velocity = noteVelocity
        let set = stepRowSet(for: trackID)
        if let pad = row.pad, set == .breakBoss || set == .gmDrums {
            let length = Int32((grid.patternBeats * Double(PatternData.ppq)).rounded())
            let empty = PatternData(name: "", lengthTicks: max(length, PatternData.stepTicks), events: [])
            let made = PatternRandomizer.randomChannel(empty, pad: pad, style: stepSeq.style, seed: UInt32.random(in: 2...UInt32.max))
            var fresh = StepSequencer.notes(from: made, set: set, start: grid.startBeat).filter { row.pitches.contains($0.pitch) }
            if grid.swings { StepSequencer.applySwing(&fresh, grid: grid, from: 0, to: grid.swing) }
            editSteps(trackID: trackID, regionID: regionID) { notes in
                StepSequencer.clearRow(&notes, row: row, grid: grid)
                notes.append(contentsOf: fresh)
            }
        } else {
            let pick = StepSequencer.randomPick(seed: UInt64.random(in: 1...UInt64.max))
            editSteps(trackID: trackID, regionID: regionID) { notes in
                StepSequencer.fillRow(&notes, row: row, grid: grid) { s in pick(s).map { min(127, max(1, $0 + velocity - 100)) } }
            }
        }
    }
}
