// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: the Step Sequencer writes real notes into the clip (R STEP SEQ)
//
// Tyrone (2026-11-04): BreakBoss's sequencer notes never reached the DAW. The Step Sequencer is
// now DAWBREAKER's own: its steps are the region's notes. These checks hold that: a step is a
// note the piano roll sees and the player plays, a piano-roll note lights its step, undo works,
// BreakBoss patterns land as notes on BreakBoss's pad map, and the STEP SEQUENCER MIDI FX
// passes the track's MIDI through to the instrument unchanged.

@MainActor extension SelfTest {
    static func stepSequencerRegressions(_ check: (Bool, String) -> Void) {
        // The grid rules on their own.
        let kick = StepRow.single("KICK", 36)
        let hat = StepRow.single("HAT", 42)
        let grid = StepGrid(startBeat: 0, stepBeats: 0.25, steps: 16)
        var n: [MidiNote] = []
        for s in [0, 4, 8, 12] { StepSequencer.toggle(&n, row: kick, step: s, grid: grid, velocity: 100) }
        check(n.map(\.startBeats).sorted() == [0, 1, 2, 3] && n.allSatisfy { $0.pitch == 36 && $0.velocity == 100 },
              "R STEP SEQ: four steps on a 1/16 grid must be four notes on the beats")
        StepSequencer.toggle(&n, row: kick, step: 4, grid: grid, velocity: 100)
        check(n.count == 3, "R STEP SEQ: tapping a lit step must remove its note")
        n.append(MidiNote(pitch: 36, startBeats: 1.27, lengthBeats: 0.2))
        check(StepSequencer.cells(n, row: kick, grid: grid)[5] != nil, "R STEP SEQ: a note drawn off the grid in the piano roll must light its nearest step")
        StepSequencer.setRepeat(&n, row: kick, step: 0, grid: grid, 4)
        check(StepSequencer.cell(n, row: kick, step: 0, grid: grid)?.notes.map(\.startBeats) == [0, 0.0625, 0.125, 0.1875],
              "R STEP SEQ: REPEAT 4 must be four hits inside the step")
        var sw: [MidiNote] = []
        for s in 0..<16 { StepSequencer.toggle(&sw, row: hat, step: s, grid: grid, velocity: 90) }
        StepSequencer.applySwing(&sw, grid: grid, from: 0, to: 1)
        check(sw.contains { abs($0.startBeats - 0.36) < 1e-9 } && sw.contains { $0.startBeats == 0.5 }
              && StepSequencer.cells(sw, row: hat, grid: grid).count == 16,
              "R STEP SEQ: SWING 72% must move odd 16ths 0.44 of a step late and keep every note in its step")
        var sh: [MidiNote] = []
        StepSequencer.toggle(&sh, row: kick, step: 15, grid: grid, velocity: 100)
        StepSequencer.shiftRow(&sh, row: kick, grid: grid, by: 1)
        check(sh.first?.startBeats == 0, "R STEP SEQ: ▶ on a row must wrap the last step round to the first")
        check(!StepGrid(startBeat: 0, stepBeats: 1.0 / 6, steps: 24).swings && StepGrid(startBeat: 0, stepBeats: 0.125, steps: 32).maxRepeat == 2,
              "R STEP SEQ: triplet steps don't swing; 1/32 steps repeat at most twice")
        let looped = Region(kind: .midi, name: "P", startBeats: 8, lengthBeats: 16, looped: true, loopLengthBeats: 4)
        check(StepGrid.playingStep(songBeat: 13.3, region: looped, grid: grid) == 5 && StepGrid.playingStep(songBeat: 7, region: looped, grid: grid) == nil,
              "R STEP SEQ: the playhead's step must follow the region's loop")

        // BreakBoss's pad map and patterns.
        let bbRows = StepSequencer.breakBossRows()
        check(bbRows.count == 12 && bbRows.first?.id == "808" && bbRows.first?.pitches.contains(60) == true
              && bbRows.contains { $0.pitch == Pad.kick.midiNote && $0.name == "KICK" },
              "R STEP SEQ: BreakBoss rows must be its channel rack (808 first) on its MIDI notes 36-47, 808 on 48-84")
        var ev: [GrooveEvent] = [GrooveEvent(tick: 0, pad: 0, velocity: 1), GrooveEvent(tick: 96, pad: 1, velocity: 1)]
        for k in 0..<4 { ev.append(GrooveEvent(tick: 15 * 24 + Int32(k) * 6, pad: 4, velocity: 0.6)) }
        ev.append(GrooveEvent(tick: 48, pad: 6, velocity: 0.9, semis: 3, length: 46))
        let pat = PatternData(name: "T", lengthTicks: 384, events: ev)
        let pn = StepSequencer.notes(from: pat, set: .breakBoss)
        let hatRow = bbRows.first { $0.pitch == Pad.hat.midiNote }!
        check(pn.count == 7 && pn.contains { $0.pitch == 36 && $0.startBeats == 0 && $0.velocity == 127 }
              && pn.contains { $0.pitch == 63 && abs($0.lengthBeats - 46.0 / 96) < 1e-9 }
              && StepSequencer.cells(pn, row: hatRow, grid: grid)[15]?.count == 4,
              "R STEP SEQ: a BreakBoss pattern must become notes on its pads, the 808 pitched and held, a roll as one step's repeats")
        check(StepSequencer.notes(from: pat, set: .gmDrums).contains { $0.pitch == 38 } && StepSequencer.gmNote(pad: Pad.hat.rawValue) == 42,
              "R STEP SEQ: on GM DRUMS rows a pattern must use General MIDI notes")

        // In a session: the steps are the clip.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-SS-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder))
        var t = Track(name: "Drums", kind: .midi)
        let region = Region(kind: .midi, name: "Pattern", startBeats: 4, lengthBeats: 8, looped: true, loopLengthBeats: 4)
        t.regions = [region]
        s.edit("SS track") { $0.tracks.append(t) }
        s.selectedRegionID = region.id
        let g = s.stepGrid(for: t.id, region: region)
        check(g.steps == 16 && g.stepBeats == 0.25, "R STEP SEQ: a one-bar pattern must show 16 steps at 1/16")
        let rows = s.stepRows(for: t.id, region: region)
        let kickRow = rows.first { $0.pitch == 36 }!
        s.editSteps(trackID: t.id, regionID: region.id) { StepSequencer.toggle(&$0, row: kickRow, step: 4, grid: g, velocity: 110) }
        let written = s.project.track(t.id)?.region(region.id)?.notes ?? []
        check(written.count == 1 && written[0].startBeats == 1 && written[0].pitch == 36 && written[0].velocity == 110,
              "R STEP SEQ: a step must be a note in the track's region")
        check(s.editingRegion(for: t.id, atBeat: 0)?.notes == written, "R STEP SEQ: the piano roll must edit the same region and see the step's note")
        let plan = MidiPlan.build(regions: s.project.track(t.id)?.regions ?? [])
        check(plan.events.filter { $0.velocity > 0 }.map(\.beat) == [5, 9], "R STEP SEQ: the player must play the step on every loop pass (song beats 5 and 9)")
        s.addNote(MidiNote(pitch: 36, startBeats: 2, lengthBeats: 0.25), regionID: region.id, trackID: t.id)
        let after = s.project.track(t.id)?.region(region.id) ?? region
        check(StepSequencer.cells(after.notes, row: kickRow, grid: s.stepGrid(for: t.id, region: after))[8] != nil,
              "R STEP SEQ: a note added in the piano roll must light its step")
        s.undo(); s.undo()
        check(s.project.track(t.id)?.region(region.id)?.notes.isEmpty == true, "R STEP SEQ: undo must take the step and the piano-roll note back out")
        s.setPatternBars(trackID: t.id, regionID: region.id, bars: 2)
        let two = s.project.track(t.id)?.region(region.id)
        check(two?.loopLengthBeats == 2 * s.beatsPerBar && s.stepGrid(for: t.id, region: two!).steps == Int(8 * s.beatsPerBar),
              "R STEP SEQ: BARS 2 must make the pattern two bars")
        s.editSteps(trackID: t.id, regionID: region.id) { StepSequencer.toggle(&$0, row: kickRow, step: 1, grid: g, velocity: 100) }
        s.setStepSwing(trackID: t.id, regionID: region.id, to: 0.5, commit: false)
        s.setStepSwing(trackID: t.id, regionID: region.id, to: 1, commit: false)
        s.setStepSwing(trackID: t.id, regionID: region.id, to: 1, commit: true)
        let swung = s.project.track(t.id)?.region(region.id)
        check(swung?.stepSwing == 1 && swung?.notes.first.map { abs($0.startBeats - 0.36) < 1e-9 } == true,
              "R STEP SEQ: the SWING knob must move the odd step's note")
        s.undo()
        check(s.project.track(t.id)?.region(region.id)?.stepSwing == 0 && s.project.track(t.id)?.region(region.id)?.notes.first?.startBeats == 0.25,
              "R STEP SEQ: one SWING turn must undo in one step")
        if let preset = PatternBank.all.first {
            s.writePreset(preset, trackID: t.id)
            let r = s.project.track(t.id)?.region(region.id)
            check((r?.notes.count ?? 0) > 0 && r?.looped == true && r?.loopLengthBeats == Double(preset.pattern.lengthTicks) / Double(PatternData.ppq)
                  && r?.notes.allSatisfy { (35...84).contains($0.pitch) } == true,
                  "R STEP SEQ: PATTERNS must write a BreakBoss preset into the clip as notes, looping its length")
        }
        check(s.defaultStepRowSet(for: t.id) == .gmDrums, "R STEP SEQ: a track without BreakBoss starts on GM DRUMS rows")

        // The STEP SEQUENCER MIDI FX: in the list, opens the sequencer, passes MIDI through.
        check(MidiEffectCatalog.descriptor(for: StepSequencerModule.typeID) != nil && QuickPluginMenu.logicName(.stepSequencer) == "Step Sequencer",
              "R STEP SEQ: STEP SEQUENCER must be in the MIDI FX list")
        s.stepSequencerTracks.remove(t.id)
        s.loadMidiEffect(.internalModule(typeID: StepSequencerModule.typeID), channelID: t.id, into: nil)
        check(s.stepSequencerTracks.contains(t.id) && s.project.track(t.id)?.midiRack.loadedCount == 1,
              "R STEP SEQ: loading the STEP SEQUENCER MIDI FX must open the Step Sequencer on its track")
        let fresh = Track(name: "Beat", kind: .midi)
        s.edit("SS fresh") { $0.tracks.append(fresh) }
        s.setInstrument(.internalModule(typeID: StepSequencerModule.typeID), channelID: fresh.id)
        let ft = s.project.track(fresh.id)
        check(ft?.instrument?.source.internalTypeID == BreakBossStock.descriptor.typeID
              && ft?.midiRack.loaded.first?.source.internalTypeID == StepSequencerModule.typeID && s.stepSequencerTracks.contains(fresh.id),
              "R STEP SEQ: STEP SEQUENCER picked as an instrument must load its MIDI FX in front of BreakBoss and open")
        let m = StepSequencerModule(descriptor: StepSequencerModule.descriptor)
        let inBuf = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 2)
        let outBuf = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 4)
        defer { inBuf.deallocate(); outBuf.deallocate() }
        var on = AUv3Unit.MIDIEventBytes(); on.sampleOffset = 12; on.length = 3; on.b0 = 0x90; on.b1 = 36; on.b2 = 100
        var off = on; off.sampleOffset = 40; off.b0 = 0x80; off.b2 = 0
        inBuf[0] = on; inBuf[1] = off
        let count = m.process(frames: 64, host: HostTiming(), input: UnsafePointer(inBuf), inputCount: 2, output: outBuf, capacity: 4)
        check(count == 2 && outBuf[0].b1 == 36 && outBuf[0].b2 == 100 && outBuf[0].sampleOffset == 12 && outBuf[1].b0 == 0x80,
              "R STEP SEQ: the STEP SEQUENCER MIDI FX must pass the clip's notes to the instrument unchanged")

        // Both sequencers side by side (Tyrone, Nov 5): three editor tabs, one shown at a time.
        let both = Track(name: "Both", kind: .midi)
        s.edit("SS both") { $0.tracks.append(both) }
        s.showEditorPage(.stepSequencer, trackID: both.id)
        check(s.editorPage(for: both.id) == .stepSequencer && s.project.track(both.id)?.instrument == nil,
              "R STEP SEQ: the Step Sequencer tab must open on any track without changing its instrument")
        s.showEditorPage(.breakBoss, trackID: both.id)
        check(s.project.track(both.id)?.instrument?.source.internalTypeID == BreakBossStock.descriptor.typeID
              && s.editorPage(for: both.id) == .breakBoss && !s.stepSequencerTracks.contains(both.id),
              "R STEP SEQ: the BreakBoss tab must load BreakBoss and show its own sequencer")
        s.showEditorPage(.stepSequencer, trackID: both.id)
        check(s.editorPage(for: both.id) == .stepSequencer && s.project.track(both.id)?.instrument?.source.internalTypeID == BreakBossStock.descriptor.typeID,
              "R STEP SEQ: back to the Step Sequencer keeps BreakBoss as the instrument (its rows are BreakBoss's pads)")
        s.showEditorPage(.pianoRoll, trackID: both.id)
        check(s.editorPage(for: both.id) == .pianoRoll, "R STEP SEQ: the Piano Roll tab must close both sequencers")

        // BreakBoss's own sequencer edits the clip (Tyrone, Nov 6): a step removed there is gone from
        // the clip, and BreakBoss's own pattern never plays the kit beside it.
        if let bb = s.breakBoss(on: both.id) {
            let c = bb.controller
            check(c.value(.followDAW) < 0.5 && c.value(.playMode) < 0.5,
                  "R STEP SEQ: BreakBoss loaded on a track must leave its own pattern off (only the clip plays its pads)")
            check(c.onPatternEdited != nil, "R STEP SEQ: BreakBoss on a track must write its edits into the clip")
            let full = PatternData(name: "MIRROR", lengthTicks: 384, events: [GrooveEvent(tick: 0, pad: Int8(Pad.kick.rawValue), velocity: 1),
                                                                            GrooveEvent(tick: 96, pad: Int8(Pad.snare.rawValue), velocity: 1),
                                                                            GrooveEvent(tick: 192, pad: Int8(Pad.kick.rawValue), velocity: 1)])
            c.setLoop(0, full)
            s.mirrorBreakBossPattern(both.id)
            let clip = s.stepRegion(for: both.id)
            check(clip?.notes.filter { $0.pitch == Pad.kick.midiNote }.count == 2 && clip?.notes.filter { $0.pitch == Pad.snare.midiNote }.count == 1,
                  "R STEP SEQ: steps drawn in BreakBoss's sequencer must be notes in the clip")
            var cut = full; cut.events.removeAll { Int($0.pad) == Pad.snare.rawValue }
            c.setLoop(0, cut)
            s.mirrorBreakBossPattern(both.id)
            let after = s.stepRegion(for: both.id)
            check(after?.id == clip?.id && after?.notes.contains { $0.pitch == Pad.snare.midiNote } == false && after?.notes.count == 2,
                  "R STEP SEQ: a step removed in BreakBoss's sequencer must be removed from the same clip")
            s.undo()
            check(s.stepRegion(for: both.id)?.notes.contains { $0.pitch == Pad.snare.midiNote } == true, "R STEP SEQ: one Undo brings the removed step back to the clip")
        } else {
            check(false, "R STEP SEQ: the BreakBoss tab must leave a running BreakBoss on the track")
        }

        // A Library sound dropped on a row header (or a Face 2 track header) becomes a sound of its own.
        let wav = folder.appendingPathComponent("Snare Crack.wav")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: wav.path, contents: Data(repeating: 0, count: 64))
        let dropped = LibrarySound.fromLibrary(DragPayload(kind: .sample, fileURL: wav))
        check(dropped?.name == "SNARE CRACK" && dropped.map { FileManager.default.fileExists(atPath: $0.url.path) && $0.url != wav } == true,
              "R STEP SEQ: a Library sound dropped on a sequencer track must be copied out of its folder under its own name")
        if let dropped { try? FileManager.default.removeItem(at: dropped.url) }
        check(LibrarySound.fromLibrary(DragPayload(kind: .folder, fileURL: folder)) == nil, "R STEP SEQ: only a sound swaps a track's sound")
        let roll = DragPayload(kind: .sample, fileURL: wav)
        let plain = Track(name: "Plain", kind: .midi)
        s.edit("SS plain") { $0.tracks.append(plain) }
        s.dropSound(roll, onStepRow: kick, trackID: plain.id)
        check(s.project.track(plain.id)?.instrument == nil && s.project.track(plain.id)?.regions.isEmpty == true,
              "R STEP SEQ: a sound on a row of a track without BreakBoss must not change the track")
        // A file from Files (dropped, or Import from Files… on the row's menu) onto a BreakBoss row (Tyrone, Nov 6).
        if let c = s.breakBoss(on: both.id)?.controller, let kickPadRow = StepSequencer.breakBossRows().first(where: { $0.pitch == Pad.kick.midiNote }) {
            s.importSound(wav, onStepRow: kickPadRow, trackID: both.id)
            check(c.rackChannels.first { $0.pad == Pad.kick.rawValue }?.name == "SNARE CRACK",
                  "R STEP SEQ: a file imported onto a row's name must become that pad's sound, under its own name")
            check(s.breakBossPad(for: kickPadRow, trackID: both.id) == Pad.kick.rawValue && s.breakBossPad(for: kickPadRow, trackID: plain.id) == nil,
                  "R STEP SEQ: a row's menu offers Import from Files… on BreakBoss tracks only")
            s.revertRowSound(kickPadRow, trackID: both.id)
            check(c.rackChannels.first { $0.pad == Pad.kick.rawValue }?.soundID == "kit", "R STEP SEQ: Back to the Kit's Sound must bring the kit's kick back")
        }
    }
}
