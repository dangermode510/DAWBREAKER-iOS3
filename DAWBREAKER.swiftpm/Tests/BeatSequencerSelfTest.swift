// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: the Step Sequencer through a Session (Model/Session+BeatSequencer.swift)
//
// On a throw-away session with three short WAVs: sounds on the headers ask, on the arrangement load
// audio; Sequencer Stack makes a Summing Stack of Q-Sampler lanes; steps ARE the lane region's
// notes (a note added or moved in the piano roll shows on the grid, and back); repeats, fills,
// length 16 / 32 / 64, growing past the end, COPY, swing at playback, humanize, quantize; a sound
// dropped on a lane (or its track header) replaces its sound; the velocity lane; E opens the window for the main and the piano roll for a
// lane; kits and patterns (R SEQ KITS); save / open; Flatten. Pure rules: R SEQ GRID.

@MainActor extension SelfTest {
    static func stepSequencerRegressions(_ check: (Bool, String) -> Void) {
        BeatGridSelfTest.run(check)
        StepSequencerRowsSelfTest.run(check)
        // Live, from this session's use (Settings › General › Smoothness), like R MIXER STALL: no
        // Step Sequencer frame may take over 50 ms while it scrolls. Skipped until it has scrolled.
        if let t = FrameWatchBox.current?.tally, t.shown[FrameArea.sequencer.rawValue] > 0 {
            let n = t.stalls[FrameArea.sequencer.rawValue]
            check(n == 0, String(format: "R SEQ STALL: %d Step Sequencer frames took over %.0f ms (longest %.0f ms) while it scrolled",
                                 n, FrameTally.stallMs, t.longestMs[FrameArea.sequencer.rawValue]))
        }

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-SEQ-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let savedFolder = QuickSamplerHost.audioFolder
        QuickSamplerHost.audioFolder = folder.appendingPathComponent("Audio", isDirectory: true)
        defer {
            QuickSamplerHost.audioFolder = savedFolder
            try? FileManager.default.removeItem(at: folder)
        }
        func wav(_ name: String) -> URL {
            let url = folder.appendingPathComponent(name + ".wav")
            let tone = (0..<4800).map { Float(0.5 * sin(2 * Double.pi * 110 * Double($0) / 48_000)) * Float(4800 - $0) / 4800 }
            try? QuickSamplerInstance.writeWAV(left: tone, right: tone, rate: 48_000, to: url)
            return url
        }
        let kick = wav("Kick 01"), snare = wav("Snare 02"), hat = wav("Hat 03")
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder.appendingPathComponent("Projects", isDirectory: true)))
        check(s.stepSeq.sharedEditMode == .velocity && s.stepSeq.velocityOpen,
              "R SEQ SHARED: shared editor opens in Velocity without changing the upper grid")
        var other = Track(name: "KEYS", kind: .midi)
        other.regions = [Region(kind: .midi, name: "KEYS", startBeats: 0, lengthBeats: 4)]
        s.edit("SEQ setup") { $0.tracks.append(other) }

        // Sounds on the headers ask; on the arrangement they load as audio, never a sequencer.
        let two = DragPayload(kind: .sample, fileURL: kick, fileURLs: [kick, snare])
        let before = s.project.tracks.count
        s.headerDrop(two, onTrack: nil, at: .zero)
        check(s.sampleDropChoice?.name == "2 sounds" && s.project.tracks.count == before,
              "R SEQ STACK: sounds on the track headers must open Create new track with…, adding nothing yet")
        s.sampleDropChoice = nil
        s.drop(two, onTrack: nil, atBeat: 0)
        guard let audio = s.project.tracks.last, s.project.tracks.count == before + 1, audio.kind == .audio else {
            check(false, "R SEQ STACK: sounds dropped on the arrangement must load as audio"); return
        }
        check(!s.project.tracks.contains { $0.sequencer != nil }, "R SEQ STACK: an arrangement drop must never make a step sequencer")

        // Sequencer Stack.
        s.createSequencerStack(two)
        guard let main = s.project.tracks.first(where: { $0.sequencer != nil }), main.sequencer?.steps == 32 else {
            check(false, "R SEQ STACK: Sequencer Stack must make a 32-step sequencer"); return
        }
        var rows = s.project.sequencerRows(main.id)
        check(main.kind == .bus && main.stackKind == .summing && main.canHostPlugins && main.name == "SEQ 1",
              "R SEQ STACK: the main must be a Summing Stack aux (hosts Audio FX)")
        check(rows.map(\.name) == ["KICK 01", "SNARE 02"], "R SEQ STACK: one lane per sound, named after it, in the order picked")
        let patch = QuickSamplerStock.patch(from: rows.first?.instrument?.auState)
        check(rows.allSatisfy { $0.instrument?.source == .internalModule(typeID: QuickSamplerStock.typeID) } && patch.mode == .oneShot && patch.rootKey == NoteName.sampleRoot && Session.laneRoot(rows[0]) == NoteName.sampleRoot,
              "R SEQ STACK: every lane must play its sound on Q-Sampler, one shot from C3")
        check(rows.allSatisfy { $0.regions.isEmpty && $0.seqLane?.pattern == [] },
              "R SEQ STACK: a new sequencer must make no MIDI clips (each lane an empty pattern)")
        guard rows.count == 2 else { check(false, "R SEQ STACK: two sounds must make two lanes"); return }
        check(s.selectedChannelID == main.id && s.floatingSequencerID == main.id && s.project.sequencerMainID(for: rows[1].id) == main.id,
              "R SEQ STACK: the new sequencer must be selected with its window open")
        let routing = s.project.stackRouting()
        if let mainIndex = s.project.tracks.firstIndex(where: { $0.id == main.id }) {
            check(rows.allSatisfy { r in (s.project.tracks.firstIndex { $0.id == r.id }).map { routing.targets[$0] } == mainIndex },
                  "R SEQ STACK: each lane must play into the sequencer's main")
        }

        // Steps are notes.
        let kickID = rows[0].id, snareID = rows[1].id
        func notes(_ id: UUID) -> [MidiNote] { s.project.track(id)?.seqLane?.pattern ?? [] }
        func cells(_ id: UUID) -> [BeatCell] {
            guard let t = s.project.track(id), let st = s.project.track(main.id)?.sequencer else { return [] }
            return s.sequencerCells(t, settings: st)
        }
        func litSteps(_ id: UUID) -> [Int] { cells(id).enumerated().filter { $0.element.step.on }.map(\.offset) }
        s.setSequencerSteps(mainID: main.id, rowID: kickID, steps: [0, 8], on: true, velocity: 110)
        check(notes(kickID).map(\.startBeats).sorted() == [0, 2] && notes(kickID).allSatisfy { $0.velocity == 110 && $0.pitch == NoteName.sampleRoot },
              "R SEQ STACK: lit steps must be notes in the lane's region")
        // The Half Time face button calls this exact existing Session action. It must modify
        // the saved sequencer rate, not the project tempo, step content or selected track.
        let beforeHalfNotes = notes(kickID)
        let beforeHalfTempo = s.project.tempo
        let beforeHalfSelection = s.selectedChannelID
        s.toggleSequencerHalfTime(mainID: main.id)
        check(s.project.track(main.id)?.sequencer?.halfTime == true
              && s.project.track(main.id)?.sequencer?.playedStepBeats == 0.5
              && notes(kickID) == beforeHalfNotes && s.project.tempo == beforeHalfTempo
              && s.selectedChannelID == beforeHalfSelection,
              "R SEQ HALF TIME KEY: direct action halves speed without changing steps, tempo or selection")
        s.undo()
        check(s.project.track(main.id)?.sequencer?.halfTime == false
              && s.project.track(main.id)?.sequencer?.playedStepBeats == 0.25
              && notes(kickID) == beforeHalfNotes,
              "R SEQ HALF TIME KEY: one undo restores full speed and the same steps")
        s.redo()
        check(s.project.track(main.id)?.sequencer?.halfTime == true
              && s.project.track(main.id)?.sequencer?.playedStepBeats == 0.5,
              "R SEQ HALF TIME KEY: redo restores its selected state and half speed")
        s.undo()  // Leave the fixture at full speed for the placement tests below.
        s.setSequencerSteps(mainID: main.id, rowID: snareID, steps: [4], on: true, velocity: 100, live: true)
        s.setSequencerSteps(mainID: main.id, rowID: snareID, steps: [12], on: true, velocity: 100, live: true)
        s.commitSequencerGesture("Paint steps")
        check(notes(snareID).count == 2, "R SEQ STACK: a paint drag must light every step it crossed")
        s.undo()
        check(notes(snareID).isEmpty && notes(kickID).count == 2, "R SEQ STACK: a paint drag must be one undo step")

        // No clips while editing: a lane that is on plays the pattern on a loop.
        check(s.project.track(kickID)?.regions.isEmpty == true, "R SEQ PLACE: lighting steps must not make a MIDI clip")
        let looping = s.project.track(kickID).map { s.project.playedRegions($0) } ?? []
        check(looping.count == 1 && looping[0].looped && looping[0].notes == notes(kickID) && looping[0].loopLengthBeats == 8,
              "R SEQ PLACE: with the window open a lane must play its pattern on a loop")

        // PIANO ROLL: clips at the cycle's start, then right after the last ones; a moved cycle starts again there.
        let keptTransport = s.project.transport
        s.edit("Cycle") { $0.transport.loopStartBeats = 16; $0.transport.loopEndBeats = 32; $0.transport.loopEnabled = true }
        s.placeSequencerClips(mainID: main.id, rowID: kickID)
        let firstClip = s.project.track(kickID)?.regions.last
        check(s.project.track(kickID)?.regions.count == 1 && firstClip?.startBeats == 16 && firstClip?.lengthBeats == 8 && firstClip?.notes.count == 2
              && s.project.track(snareID)?.regions.isEmpty == true,
              "R SEQ PLACE: PIANO ROLL must put the pattern as a clip at the cycle's start (lanes without steps get none)")
        check(s.editorOpen && s.editorTrackID == kickID && s.selectedRegionID == firstClip?.id && s.floatingSequencerID == nil
              && s.project.track(kickID).map { s.project.playedRegions($0) } == s.project.track(kickID)?.regions,
              "R SEQ PLACE: PIANO ROLL must open the lane's new clip in the piano roll")
        if let clip = firstClip {
            let request = s.sequencerRollFit
            let wrong = s.consumeSequencerRollFit(trackID: snareID, clipID: clip.id,
                gridWidth: 500, rightInset: 14, maxPointsPerBeat: 2400)
            let unlaid = s.consumeSequencerRollFit(trackID: kickID, clipID: clip.id,
                gridWidth: 0, rightInset: 14, maxPointsPerBeat: 2400)
            check(request?.matches(trackID: kickID, clipID: clip.id) == true && wrong == nil
                  && unlaid == nil && s.sequencerRollFit == request,
                  "R SEQ ROLL FIT: opening requests only its own clip and waits for real layout")
            let fit = s.consumeSequencerRollFit(trackID: kickID, clipID: clip.id,
                gridWidth: 510, rightInset: 14, maxPointsPerBeat: 2400)
            check(fit?.scrollBeats == 16 && fit?.pointsPerBeat == 62 && s.sequencerRollFit == nil,
                  "R SEQ ROLL FIT: clip at bar 5 fits its complete 8 beats with space for the scroll bar")
            check(s.consumeSequencerRollFit(trackID: kickID, clipID: clip.id,
                gridWidth: 1000, rightInset: 14, maxPointsPerBeat: 2400) == nil,
                  "R SEQ ROLL FIT: later layouts cannot refit after the one-shot request is consumed")
        } else { check(false, "R SEQ ROLL FIT: expected printed MIDI clip") }
        check(s.project.track(kickID)?.seqLane?.overrides == false && s.project.track(kickID)?.seqLane?.isOn == true
              && s.project.track(kickID)?.seqLane?.clipIDs == [firstClip?.id].compactMap { $0 },
              "R SEQ HANDOFF: PIANO ROLL must give the lane's track to the arrangement (lamp kept for Pattern Mode) and remember the clip it made")
        s.editorOpen = false
        s.openSequencerWindow(main.id)
        s.placeSequencerClips(mainID: main.id)
        check(s.project.track(kickID)?.regions.map(\.startBeats).sorted() == [16, 24], "R SEQ PLACE: the next press must put the clips right after the last ones")
        s.edit("Cycle") { $0.transport.loopStartBeats = 64; $0.transport.loopEndBeats = 72 }
        s.openSequencerWindow(main.id)
        s.placeSequencerClips(mainID: main.id)
        s.openSequencerWindow(main.id)
        s.placeSequencerClips(mainID: main.id)
        check(s.project.track(kickID)?.regions.map(\.startBeats).sorted() == [16, 24, 64, 72],
              "R SEQ PLACE: after the cycle moves, clips must land at its start and then follow on from there")
        s.edit("Cycle back") { $0.transport.loopStartBeats = 16; $0.transport.loopEndBeats = 32 }
        s.openSequencerWindow(main.id)
        s.placeSequencerClips(mainID: main.id)
        let kickStarts = s.project.track(kickID)?.regions.map(\.startBeats).sorted() ?? []
        check(kickStarts == [16, 24, 32, 64, 72] && Set(kickStarts).count == kickStarts.count,
              "R SEQ PLACE: back at an old cycle, PIANO ROLL must not lay clips over the ones there (every hit would sound twice)")
        for _ in 0..<7 { s.undo() }
        check(s.project.track(kickID)?.regions.isEmpty == true && notes(kickID).count == 2 && s.project.track(kickID)?.seqLane?.isOn == true,
              "R SEQ PLACE: each PIANO ROLL press must be one undo step (the open window plays the lanes' steps by itself: no lamp press needed)")

        // A song from before 2026-11-11: the lane's steps sat in a region at the pattern start.
        // Opening it copies them into the lane, and PIANO ROLL puts its clip after that region, never on it.
        var oldSong = s.project
        oldSong.transport.loopStartBeats = 0; oldSong.transport.loopEndBeats = 8
        if let k = oldSong.tracks.firstIndex(where: { $0.id == kickID }), let st = oldSong.track(main.id)?.sequencer {
            var region = BeatGrid.clip(name: "KICK 01", notes: notes(kickID), settings: st, at: st.patternStartBeat)
            region.looped = true; region.loopLengthBeats = st.patternLengthBeats
            oldSong.tracks[k].regions = [region]
            oldSong.tracks[k].seqLane?.pattern = nil
            oldSong.tracks[k].seqLane?.soundOff = nil       // from before the lamp and the one-source rule
            oldSong.tracks[k].seqLane?.overrides = nil
        }
        if let opened = try? ProjectStore.migrate(oldSong), let k = opened.track(kickID) {
            check(k.seqLane?.pattern?.map(\.startBeats).sorted() == [0, 2] && k.regions.count == 1,
                  "R SEQ PLACE: an old lane's steps must move into its pattern when the song opens, its region kept")
            check(k.seqLane?.overrides == false && k.seqLane?.isOn == true && k.seqLane?.clipIDs == k.regions.map(\.id)
                  && opened.track(snareID)?.seqLane?.isOn == true,
                  "R SEQ HANDOFF: an old lane with clips must open handed over (the arrangement has it, its clips its own); one without clips on")
            let saved = s.project
            s.edit("Old song") { $0 = opened }
            s.openSequencerWindow(main.id)
            s.placeSequencerClips(mainID: main.id, rowID: kickID)
            check(s.project.track(kickID)?.regions.map(\.startBeats).sorted() == [0, 8],
                  "R SEQ PLACE: an old lane's PIANO ROLL clip must land after its old region, never on top of it")
            s.edit("Back") { $0 = saved }
        } else {
            check(false, "R SEQ PLACE: an old song with sequencer lanes must open")
        }
        s.edit("Cycle back") { $0.transport = keptTransport; $0.transport.loopEnabled = false }
        s.editorOpen = false
        s.openSequencerWindow(main.id)
        recordIntoArrangement(s, main: main.id, kickID: kickID, snareID: snareID, check: check)
        handOff(s, main: main.id, kickID: kickID, snareID: snareID, check: check)
        s.openSequencerWindow(main.id)

        // Pull down: note repeats. Every intermediate value is published to the grid,
        // and the whole drag still lands as one undo transaction.
        let repeatRevision = s.gesture.live
        s.setSequencerRepeats(mainID: main.id, rowID: kickID, step: 8, repeats: 2, live: true)
        check(s.gesture.live != repeatRevision && cells(kickID)[8].step.repeats == 2 &&
              s.project.stepValues(kickID, mode: .repeats)[8] == 2 && s.liveEditBase != nil,
              "R SEQ LIVE VIEW: note repeats change in the note and value grid before release")
        s.setSequencerRepeats(mainID: main.id, rowID: kickID, step: 8, repeats: 3, live: true)
        check(cells(kickID)[8].step.repeats == 3 && s.project.stepValues(kickID, mode: .repeats)[8] == 3,
              "R SEQ LIVE VIEW: later repeat drag positions redraw both projections")
        s.commitSequencerGesture("Note repeat")
        check(notes(kickID).count == 4 && cells(kickID)[8].step.repeats == 3 && litSteps(kickID) == [0, 8],
              "R SEQ STACK: pulling a step down must make note repeats")
        s.undo()
        check(notes(kickID).count == 2, "R SEQ STACK: a pull must be one undo step")
        let sharedKick = s.project.track(kickID)?.seqLane
        let sharedSnare = s.project.track(snareID)?.seqLane
        let kickNotesBefore = notes(kickID)
        s.stepSeq.sharedEditMode = .loopStart
        s.randomizeSharedEditor(mainID: main.id, rowID: kickID, mode: s.stepSeq.sharedEditMode)
        check((s.project.track(kickID)?.seqLane?.row?.loopStart ?? 0) > 0 &&
              s.project.track(snareID)?.seqLane == sharedSnare && notes(kickID) == kickNotesBefore,
              "R SEQ SHARED: dice changes only the selected lane's chosen parameter, not the lit notes")
        s.undo()
        check(s.project.track(kickID)?.seqLane == sharedKick && s.project.track(snareID)?.seqLane == sharedSnare,
              "R SEQ SHARED: randomization is one undo step")
        s.stepSeq.sharedEditMode = .velocity
        // Pulling down on an unlit key lights it and repeats it (the drag's two edits are one step).
        s.setSequencerSteps(mainID: main.id, rowID: snareID, steps: [6], on: true, velocity: 100, live: true)
        s.setSequencerRepeats(mainID: main.id, rowID: snareID, step: 6, repeats: 4, live: true)
        s.commitSequencerGesture("Note repeat")
        check(notes(snareID).count == 4 && cells(snareID)[6].step.repeats == 4, "R SEQ STACK: pulling down on an unlit step must light it with repeats")
        s.undo()
        check(notes(snareID).isEmpty, "R SEQ STACK: that pull must be one undo step")

        // Fills, clear.
        s.fillSequencerLane(mainID: main.id, rowID: snareID, every: 4)
        check(notes(snareID).count == 8, "R SEQ STACK: Fill Every 4 Steps must light 8 steps of 2 bars")
        s.fillSequencerLane(mainID: main.id, rowID: snareID, every: 1)
        check(notes(snareID).count == 32, "R SEQ STACK: Fill Every Step must light all 32")
        s.clearSequencerRow(mainID: main.id, rowID: snareID)
        check(notes(snareID).isEmpty, "R SEQ STACK: ✕ must clear the lane")

        // Length 16 / 32 / 64, growing past the end, COPY.
        s.setSequencerLength(mainID: main.id, steps: 16)
        func loopLength(_ id: UUID) -> Double? { s.project.track(id).flatMap { s.project.playedRegions($0).first?.loopLengthBeats } }
        check(s.project.track(main.id)?.sequencer?.steps == 16 && loopLength(kickID) == 4 && notes(kickID).count == 2,
              "R SEQ LENGTH: 16 steps must loop one bar and keep its steps")
        s.setSequencerLength(mainID: main.id, steps: 64)
        check(loopLength(kickID) == 16 && loopLength(snareID) == 16, "R SEQ LENGTH: 64 steps must loop 4 bars on every lane")
        s.undo(); s.undo()
        s.setSequencerSteps(mainID: main.id, rowID: kickID, steps: [40], on: true, velocity: 100)
        check(s.project.track(main.id)?.sequencer?.steps == 64 && litSteps(kickID) == [0, 8, 40]
              && loopLength(snareID) == 16, "R SEQ LENGTH: a step lit in bar 3 must make every lane 64 steps")
        s.undo()
        check(s.project.track(main.id)?.sequencer?.steps == 32 && notes(kickID).count == 2, "R SEQ LENGTH: growing must be one undo step")
        s.copySequencerBarsForward(mainID: main.id)
        check(s.project.track(main.id)?.sequencer?.steps == 64 && litSteps(kickID) == [0, 8, 32, 40], "R SEQ LENGTH: COPY must play bars 1–2 again in bars 3–4")
        s.undo()

        // SWING plays the off 16ths late; the notes stay on the grid.
        s.setSequencerSteps(mainID: main.id, rowID: kickID, steps: [1], on: true, velocity: 100)
        s.toggleSequencerSwing(mainID: main.id)
        let swing = s.project.track(main.id)?.sequencer?.swing ?? 0
        let kickRegion = s.project.track(kickID).flatMap { s.project.playedRegions($0).first }
        let plan = MidiPlan.build(regions: kickRegion.map { [$0] } ?? [])
        check(s.project.track(main.id)?.sequencer?.swingOn == true && kickRegion?.swing == swing && notes(kickID).contains { $0.startBeats == 0.25 }
              && plan.events.contains { $0.velocity > 0 && abs($0.beat - (0.25 + swing * 0.25)) < 1e-6 },
              "R SEQ SWING: SWING must play the off 16ths late while the notes stay on the grid")
        s.setSequencerAmountLive(mainID: main.id) { $0.swing = 0.5 }
        s.endSequencerAmount("Swing amount")
        func playedSwing(_ id: UUID) -> Double? { s.project.track(id).flatMap { s.project.playedRegions($0).first?.swing } }
        check(playedSwing(kickID) == 0.5 && playedSwing(snareID) == 0.5, "R SEQ SWING: the SWING knob must reach every lane")
        s.toggleSequencerSwing(mainID: main.id)
        check(playedSwing(kickID) == 0, "R SEQ SWING: SWING off must play straight")

        // HUMANIZE writes velocity and timing into the notes; QUANTIZE puts timing back.
        let straight = notes(kickID)
        s.humanizeSequencer(mainID: main.id)
        let human = notes(kickID)
        check(human.count == straight.count && litSteps(kickID) == [0, 1, 8] && human != straight,
              "R SEQ HUMANIZE: HUMANIZE must move the notes a little and keep every step")
        s.quantizeSequencer(mainID: main.id)
        check(Set(notes(kickID).map(\.startBeats)) == Set(straight.map(\.startBeats)), "R SEQ HUMANIZE: QUANTIZE must put every step back on the grid")

        // The velocity lane: drawn velocities (one undo step a drag), RANDOMIZE.
        let velocityRevision = s.gesture.live
        s.setSequencerVelocities(mainID: main.id, rowID: kickID, [0: 30, 1: 50], live: true)
        check(s.gesture.live != velocityRevision && cells(kickID)[0].step.velocity == 30 &&
              s.project.stepValues(kickID, mode: .velocity)[1] == 50,
              "R SEQ LIVE VIEW: velocities are readable in both grids before release")
        s.setSequencerVelocities(mainID: main.id, rowID: kickID, [8: 70, 2: 99], live: true)
        check(cells(kickID)[8].step.velocity == 70 && s.project.stepValues(kickID, mode: .velocity)[8] == 70,
              "R SEQ LIVE VIEW: another velocity position updates while held")
        s.commitSequencerGesture("Step velocity")
        check(cells(kickID)[0].step.velocity == 30 && cells(kickID)[1].step.velocity == 50 && cells(kickID)[8].step.velocity == 70
              && litSteps(kickID) == [0, 1, 8], "R SEQ VELOCITY: the velocity lane must set the lit steps' velocities and light nothing")
        s.undo()
        check(cells(kickID)[0].step.velocity != 30 || cells(kickID)[8].step.velocity != 70, "R SEQ VELOCITY: a velocity drag must be one undo step")
        let beforeRandom = notes(kickID)
        // A second finger (scroll) takes back the still-uncommitted edit and redraws the leaves.
        let oldChance = s.project.stepValues(kickID, mode: .chance)[0]
        s.setStepValues(mainID: main.id, rowID: kickID, mode: .chance, [0: 15], live: true)
        check(s.project.stepValues(kickID, mode: .chance)[0] == 15 && s.liveEditBase != nil,
              "R SEQ LIVE VIEW: any edit mode reads the in-progress value")
        let cancelRevision = s.gesture.live
        s.cancelLiveEdit()
        check(s.gesture.live != cancelRevision && s.project.stepValues(kickID, mode: .chance)[0] == oldChance &&
              notes(kickID) == beforeRandom && s.liveEditBase == nil,
              "R SEQ LIVE VIEW: cancellation restores original data and publishes redraw")
        s.randomizeSequencerVelocities(mainID: main.id, rowID: kickID)
        check(litSteps(kickID) == [0, 1, 8] && notes(kickID).allSatisfy { BeatGrid.randomVelocityRange.contains($0.velocity) }
              && Set(notes(kickID).map(\.startBeats)) == Set(beforeRandom.map(\.startBeats)),
              "R SEQ VELOCITY: RANDOMIZE must give every lit step a new velocity and keep the pattern")
        s.undo()
        check(notes(kickID) == beforeRandom, "R SEQ VELOCITY: RANDOMIZE must be one undo step")

        // A sound dropped straight on a lane: that lane plays it; its steps stay.
        let oldState = s.project.track(snareID)?.instrument?.auState
        s.setSequencerSteps(mainID: main.id, rowID: snareID, steps: [4], on: true, velocity: 100)
        check(s.replaceSequencerSound(DragPayload(kind: .sample, fileURL: hat), rowID: snareID)
              && s.project.track(snareID)?.name == "HAT 03" && s.project.track(snareID)?.instrument?.auState != oldState && notes(snareID).count == 1,
              "R SEQ DROP: a sound dropped on a lane must replace its sound and keep its steps")
        check(QuickSamplerStock.patch(from: s.project.track(snareID)?.instrument?.auState).mode == .oneShot,
              "R SEQ ONE SHOT: a lane's new sound must play as a One Shot")
        s.undo()
        check(s.project.track(snareID)?.name == "SNARE 02", "R SEQ DROP: replacing a lane's sound must be one undo step")
        // A lane from an older project (its sound on C1): a new sound goes on C3 and the steps move with it.
        s.edit("Old lane") { p in
            p.update(snareID) { t in
                var old = QuickSamplerStock.patch(from: t.instrument?.auState); old.rootKey = 24
                t.instrument?.auState = QuickSamplerStock.encode(old)
                let pattern = t.seqLane?.pattern?.map { n in var m = n; m.pitch = 24; return m }
                t.seqLane?.pattern = pattern
            }
        }
        _ = s.replaceSequencerSound(DragPayload(kind: .sample, fileURL: hat), rowID: snareID)
        check(s.project.track(snareID).map(Session.laneRoot) == NoteName.sampleRoot && !notes(snareID).isEmpty && notes(snareID).allSatisfy { $0.pitch == NoteName.sampleRoot },
              "R SEQ DROP: a new sound on an older lane goes on C3 and its steps move with it")
        s.undo(); s.undo()
        // One sound on a lane's track header (Tracks area): replaced at once, no menu, pattern kept.
        let laneNotes = notes(snareID)
        s.sampleDropChoice = nil
        s.headerDrop(DragPayload(kind: .sample, fileURL: hat), onTrack: snareID, at: .zero)
        check(s.sampleDropChoice == nil && s.project.track(snareID)?.name == "HAT 03" && notes(snareID) == laneNotes,
              "R SEQ DROP: a sound on a lane's track header must replace its sound at once and keep its pattern")
        s.undo()
        s.headerDrop(two, onTrack: snareID, at: .zero)
        check(s.sampleDropChoice != nil && s.project.track(snareID)?.name == "SNARE 02",
              "R SEQ DROP: several sounds on a lane's header must still ask (Add to SEQ)")
        s.sampleDropChoice = nil
        s.addSequencerRows(DragPayload(kind: .sample, fileURL: hat), to: main.id)
        rows = s.project.sequencerRows(main.id)
        check(rows.count == 3 && rows.last?.name == "HAT 03" && rows.last?.regions.isEmpty == true && rows.last?.seqLane?.pattern == [],
              "R SEQ DROP: sounds dropped on the sequencer must add a lane with an empty pattern and no clip")
        s.undo()

        // E: the window for the main, the piano roll for a lane.
        s.closeSequencerWindow(); s.editorOpen = false
        s.selectedRegionID = nil; s.selectedChannelID = main.id
        s.toggleEditor()
        check(s.floatingSequencerID == main.id && !s.editorOpen && s.editorKeyLit, "R SEQ WINDOW: E on the main must open the Step Sequencer window")
        s.toggleEditor()
        check(s.floatingSequencerID == nil, "R SEQ WINDOW: E again must close it")
        s.selectedChannelID = kickID
        s.toggleEditor()
        check(s.editorOpen && s.floatingSequencerID == nil, "R SEQ WINDOW: E on a lane must open the piano roll on its notes")
        s.editorOpen = false
        let g = BeatWindowGeometry.self
        let keys = { (w: CGFloat) in g.keyViewport(windowWidth: w, inspectorShown: false) }
        check(g.defaultFrame(in: CGSize(width: 1366, height: 900)).width == g.twoBarWidth && keys(g.twoBarWidth).barsShown == 2
              && keys(g.fourBarWidth - 1).barsShown == 2 && keys(g.fourBarWidth).barsShown == 4 && keys(g.minimumSize.width).barsShown == 2,
              "R SEQ WINDOW: the window must open on 2 bars and show 4 bars once stretched")
        let wide = g.dragged(CGRect(x: 0, y: 0, width: g.twoBarWidth, height: 500), handle: .right, by: CGSize(width: 600, height: 0), in: CGSize(width: 1366, height: 900))
        let tiny = g.dragged(CGRect(x: 10, y: 10, width: 900, height: 500), handle: .corner, by: CGSize(width: -3000, height: -3000), in: CGSize(width: 1366, height: 900))
        check(keys(wide.width).barsShown == 4 && tiny.size == g.minimumSize, "R SEQ WINDOW: stretching shows 4 bars; shrinking stops at 2 bars of the smallest keys")
        check(g.keyViewport(windowWidth: g.fourBarWidth, inspectorShown: true).barsShown == 2
              && g.keyViewport(windowWidth: g.minimumSize.width, inspectorShown: true).barsShown == 2
              && g.keyViewport(windowWidth: g.inspectorChromeWidth + BeatViewport.fourBarMinimum, inspectorShown: true).barsShown == 4,
              "R SEQ WINDOW: visible inspector docks only where it fits, without stealing the compact grid")
        let keptFrame = s.sequencerDefaultFrame
        defer { s.sequencerDefaultFrame = keptFrame }
        s.setSequencerWindowFrame(main.id, CGRect(x: 40, y: 40, width: g.fourBarWidth, height: 500))
        s.stepSeq.inspectorShown = true
        s.openSequencerWindow(main.id)
        check(s.sequencerWindowFrame(main.id)?.width == g.twoBarWidth && s.sequencerWindowFrame(main.id)?.origin == CGPoint(x: 40, y: 40) && !s.stepSeq.inspectorShown,
              "R SEQ WINDOW: opens two bars wide at last position, inspector closed until explicitly opened")
        // Its own track's window: a lane keeps it showing, another track puts it away, back again brings it back.
        s.select(kickID)
        let onLane = s.floatingSequencerID == main.id
        if let elsewhere = s.project.tracks.first(where: { s.project.sequencerMainID(for: $0.id) == nil })?.id {
            s.select(elsewhere)
            let away = s.floatingSequencerID == nil
            s.select(main.id)
            check(onLane && away && s.floatingSequencerID == main.id,
                  "R TRACK WINDOWS: the Step Sequencer window shows with its main or a lane focused, hides on another track and comes back")
        }
        // Delete with the sequencer in hand: the lane's picked clips go on the first press (one
        // undo step); with nothing picked it never removes the sequencer or a lane.
        s.openSequencerWindow(main.id)
        s.select(kickID)
        let tracksBefore = s.project.tracks.map(\.id), kickBefore = s.project.track(kickID)?.regions
        let picked = Set(kickBefore?.map(\.id) ?? [])
        s.selectedRegionIDs = picked
        s.deleteSelection(atBeat: 0)
        let clipsGone = picked.isEmpty || (s.project.track(kickID)?.regions.allSatisfy { !picked.contains($0.id) } ?? false)
        let lanesKept = s.project.tracks.map(\.id) == tracksBefore
        if !picked.isEmpty { s.undo() }
        s.selectedRegionIDs = []
        s.deleteSelection(atBeat: 0)
        check(clipsGone && lanesKept && s.project.tracks.map(\.id) == tracksBefore && s.project.track(kickID)?.regions == kickBefore,
              "R SEQ DELETE: a lane's picked clips must go on the first Delete; with nothing picked the sequencer and its lanes stay")
        // The stack header (SEQ n) selected: Delete takes the sequencer and every lane, one undo
        // step; a clip picked before the header tap does not go instead.
        let stackIDs = Set(s.project.withStackContents([main.id]))
        if let otherClip = s.project.tracks.first(where: { !stackIDs.contains($0.id) && !$0.regions.isEmpty })?.regions.first?.id {
            s.selectedRegionID = otherClip
        }
        let clipsBefore = Dictionary(uniqueKeysWithValues: s.project.tracks.map { ($0.id, $0.regions) })
        s.tapTrackHeader(main.id)
        s.deleteSelection(atBeat: 0)
        let stackGone = s.project.tracks.allSatisfy { !stackIDs.contains($0.id) }
            && s.project.tracks.map(\.id) == tracksBefore.filter { !stackIDs.contains($0) }
            && s.floatingSequencerID == nil && s.project.patternFocusID == nil
        let othersKept = s.project.tracks.allSatisfy { clipsBefore[$0.id] == $0.regions }
        s.undo()
        check(stackGone && othersKept && s.project.tracks.map(\.id) == tracksBefore && s.project.track(kickID)?.regions == kickBefore,
              "R SEQ DELETE: Delete with the sequencer's stack header selected must remove the sequencer and all its lanes as one undo step, and nothing else")
        s.select(main.id)
        s.closeSequencerWindow()

        // Scale Lock leaves the lanes' pads alone (E major has no C).
        s.setKey(root: 4, scaleID: "major", scaleLock: true)
        check(notes(kickID).allSatisfy { $0.pitch == NoteName.sampleRoot }
              && s.scaleLockMask(for: kickID) == s.project.key.highlightMask
              && s.scaleLockMask(for: other.id) != 0,
              "R SEQ STACK: Scale Lock must not move a lane's notes")
        // BreaKing's pads (C3 up, a semitone a pad) are never moved by Scale Lock, the key or Song Transpose.
        var bk = Track(name: "BREAKING", kind: .midi)
        bk.instrument = InstrumentSlot(source: .internalModule(typeID: BreaKingStock.typeID))
        let padNotes = (0..<12).map { MidiNote(pitch: NoteName.sampleRoot + $0, startBeats: Double($0) / 4, lengthBeats: 0.25) }
        var padRegion = Region(kind: .midi, name: "PADS", startBeats: 0, lengthBeats: 4)
        padRegion.notes = padNotes
        bk.regions = [padRegion]
        s.edit("BreaKing track") { $0.tracks.append(bk) }
        s.setKey(root: 2, scaleID: "minor", scaleLock: true)
        check(s.project.isPadTrack(bk.id) && s.scaleLockMask(for: bk.id) == 0 && s.ignoresSongTranspose(bk.id)
              && s.project.track(bk.id)?.regions.first?.notes.map(\.pitch) == padNotes.map(\.pitch),
              "R BREAKING PADS: Scale Lock, a key change and Song Transpose leave BreaKing's pad notes alone")
        s.deleteTracks([bk.id])
        s.setKey(scaleLock: false)

        // Kits and patterns (Resources/DrumKits).
        if let kit = DrumKitLibrary.kits.first(where: { $0.sounds.count >= 6 }), let pattern = DrumKitLibrary.patterns.first(where: { $0.lanes["k"] != nil && $0.lanes["h"] != nil }) {
            check(DrumKitLibrary.kits.count > 400 && DrumKitLibrary.patterns.count > 1000, "R SEQ KITS: the kits and patterns must load")
            check(DrumKitLibrary.kits.allSatisfy { k in k.sounds.allSatisfy { DrumKitLibrary.sampleURL($0.file) != nil } },
                  "R SEQ KITS: every kit sound must be in the app")
            let names = DrumKitLibrary.kits.map(\.name) + DrumKitLibrary.kits.flatMap { $0.sounds.map(\.name) } + DrumKitLibrary.patterns.flatMap { [$0.name, $0.style] }
            check(!names.contains { n in let u = n.uppercased(); return u.contains("BREAK BOSS") || u.contains("BREAKBOSS") || u.contains("BREAKING") || u.hasPrefix("BK ") || u.contains(" BK ") },
                  "R SEQ KITS: no kit, sound or pattern may carry the old product's name")
            let acoustic = { (f: String) in f.hasPrefix("ac_") || f.hasPrefix("va_") }
            check(!DrumKitLibrary.kits.contains { $0.bank == "MODERN" && $0.sounds.contains { acoustic($0.file) } },
                  "R SEQ KITS: no Modern kit may play an acoustic sound")
            check(DrumKitLibrary.kits.filter { $0.bank == "VINTAGE" }.allSatisfy { $0.sounds.allSatisfy { acoustic($0.file) } },
                  "R SEQ KITS: Vintage kits must play acoustic sounds only")
            let modernKits = DrumKitLibrary.kitOrder(for: .modern)
            check(!modernKits.isEmpty && !modernKits.contains { $0.bank == "VINTAGE" || DrumKitLibrary.liveDrummerGenres.contains($0.genre) },
                  "R SEQ KITS: Modern must list no Vintage or live-drummer kits")
            check(DrumKitLibrary.kitOrder(for: .vintage).allSatisfy { $0.bank == "VINTAGE" || $0.bank == "DRUM MACHINE ERA" } && !DrumKitLibrary.kitOrder(for: .vintage).isEmpty,
                  "R SEQ KITS: Vintage must list only its own and the Drum Machine Era kits")
            let era = DrumKitLibrary.kits.filter { $0.bank == "DRUM MACHINE ERA" }
            check(!era.isEmpty && era.allSatisfy { k in k.sounds.allSatisfy { $0.file.hasPrefix("dm_") } && DrumKitLibrary.mode(forKit: k.id) == .vintage },
                  "R SEQ KITS: Drum Machine Era kits must play synthesized sounds and play in Vintage")
            check(Set(DrumKitLibrary.styles(for: .vintage)) == DrumKitLibrary.vintageStyles
                  && Set(DrumKitLibrary.styles(for: .modern)).isDisjoint(with: DrumKitLibrary.vintageStyles)
                  && DrumKitLibrary.styles(for: .texture).count == DrumKitLibrary.styles.count,
                  "R SEQ KITS: the 13 live-drummer styles must be Vintage's only (Texture lists every style)")
            if let seq = s.createDrumSequencer(kitID: kit.id) {
                let lanes = s.project.sequencerRows(seq)
                check(lanes.count == kit.sounds.count && lanes.allSatisfy { $0.seqLane?.pad != nil } && s.project.track(seq)?.sequencer?.kitID == kit.id,
                      "R SEQ KITS: + Step Sequencer must make one lane per kit sound")
                s.loadDrumPattern(mainID: seq, name: pattern.name)
                let kickLane = s.project.sequencerRows(seq).first { $0.seqLane?.pad == .kick }
                let kickNotes = kickLane?.seqLane?.pattern ?? []
                check(s.project.track(seq)?.sequencer?.patternName == pattern.name && !kickNotes.isEmpty,
                      "R SEQ KITS: a pattern must write the kit lanes' notes")
                // A pattern gets lanes only for the sounds it plays that the kit has: no lane
                // without steps, nothing added for a part the kit has no sound for.
                let kitPads = Set(kit.sounds.compactMap { DrumPad(rawValue: $0.pad) })
                let playedPads = Set(s.project.sequencerRows(seq).compactMap { $0.seqLane?.pad })
                check(playedPads == kitPads.intersection(BeatGrid.patternPads(pattern))
                      && s.project.sequencerRows(seq).count == playedPads.count,
                      "R SEQ PATTERN LANES: \(pattern.name) must leave one lane per sound it plays (got \(playedPads.count))")
                // ADD LANE: the kit's other sounds are offered and one becomes a lane.
                let spare = s.kitSoundsWithoutLane(mainID: seq)
                check(spare.count == kit.sounds.count - playedPads.count, "R SEQ ADD LANE: the kit's sounds without a lane must be offered")
                if let first = spare.first {
                    s.addKitLane(mainID: seq, pad: first.pad)
                    check(s.project.sequencerRows(seq).contains { $0.seqLane?.pad?.rawValue == first.pad }
                          && s.kitSoundsWithoutLane(mainID: seq).count == spare.count - 1, "R SEQ ADD LANE: adding a sound must make its lane")
                    s.undo()
                    check(!s.project.sequencerRows(seq).contains { $0.seqLane?.pad?.rawValue == first.pad }, "R SEQ ADD LANE: one undo takes the lane back")
                }
                if let other = DrumKitLibrary.kits.first(where: { $0.id != kit.id && $0.sounds.contains { $0.pad == DrumPad.kick.rawValue } }) {
                    s.loadDrumKit(mainID: seq, kitID: other.id)
                    let after = s.project.sequencerRows(seq).first { $0.seqLane?.pad == .kick }
                    check(s.project.track(seq)?.sequencer?.kitID == other.id && after?.seqLane?.pattern == kickNotes
                          && after?.instrument?.auState != kickLane?.instrument?.auState, "R SEQ KITS: a new kit must swap the sounds and keep the notes")
                }
                // With no pattern loaded a kit gives every one of its sounds a lane.
                s.edit("No pattern") { p in p.update(seq) { $0.sequencer?.patternName = nil } }
                // A kit of N sounds is N lanes, nothing extra: a big kit then a small one leaves the
                // small kit's lanes only (no blank lanes in the sequencer or the arrangement).
                let bySize = DrumKitLibrary.kits.sorted { $0.sounds.count < $1.sounds.count }
                if let small = bySize.first, let big = bySize.last, small.sounds.count < big.sounds.count {
                    s.loadDrumKit(mainID: seq, kitID: big.id)
                    s.loadDrumKit(mainID: seq, kitID: small.id)
                    let lanes = s.project.sequencerRows(seq)
                    let pads = Set(small.sounds.map(\.pad))
                    check(lanes.count == small.sounds.count && lanes.allSatisfy { $0.seqLane?.pad.map { pads.contains($0.rawValue) } ?? false },
                          "R SEQ KITS: a kit of \(small.sounds.count) sounds must leave \(small.sounds.count) lanes, nothing extra (got \(lanes.count))")
                }
                // Kit after kit (one of each size in every bank, big and small in turn): the lanes
                // are always exactly the kit's sounds, never an empty lane.
                var seen = Set<String>()
                for k in DrumKitLibrary.kits where seen.insert("\(k.bank) \(k.sounds.count)").inserted {
                    s.loadDrumKit(mainID: seq, kitID: k.id)
                    let pads = s.project.sequencerRows(seq).compactMap { $0.seqLane?.pad?.rawValue }
                    if pads.count != s.project.sequencerRows(seq).count || Set(pads) != Set(k.sounds.map(\.pad)) {
                        check(false, "R SEQ KITS: \(k.name) must load as its \(k.sounds.count) sounds, one lane each (got \(pads.count) lanes)")
                        break
                    }
                }
                // The 808 lane starts on the key's root in octave 3 (key of F → F3), on a new
                // sequencer and on a kit change; the piano roll can move its notes after.
                if let bassKit = DrumKitLibrary.kits.first(where: { $0.sounds.contains { $0.pad == DrumPad.bass808.rawValue } }) {
                    let oldKey = s.project.key
                    s.edit("Key F") { p in p.key.root = 5 }
                    if let bassSeq = s.createDrumSequencer(kitID: bassKit.id),
                       let bass = s.project.sequencerRows(bassSeq).first(where: { $0.seqLane?.pad == .bass808 }) {
                        check(Session.laneRoot(bass) == 53, "R SEQ 808 KEY: a new sequencer's 808 lane starts on F3 in the key of F")
                        s.edit("Key G") { p in p.key.root = 7 }
                        s.loadDrumKit(mainID: bassSeq, kitID: bassKit.id)
                        let after = s.project.sequencerRows(bassSeq).first { $0.seqLane?.pad == .bass808 }
                        check(after.map(Session.laneRoot) == 55, "R SEQ 808 KEY: picking a kit sets the 808 lane to the key's root (G3)")
                        s.deleteTracks([bassSeq] + s.project.sequencerRows(bassSeq).map(\.id))
                    } else { check(false, "R SEQ 808 KEY: a kit with an 808 must make an 808 lane") }
                    s.edit("Key back") { p in p.key = oldKey }
                }
                // R SEQ LANE M/S: a lane's M and S are its track's mute and solo: a soloed lane
                // sounds with its sequencer's bus, the other lanes don't; one undo each.
                if let msSeq = s.createDrumSequencer(kitID: bySize.last?.id) {
                    let lanes = s.project.sequencerRows(msSeq)
                    if lanes.count >= 2 {
                        s.setSolo(lanes[0].id, true)
                        let heard = s.project.soloedChannels()
                        check(heard.contains(lanes[0].id) && heard.contains(msSeq) && !heard.contains(lanes[1].id),
                              "R SEQ LANE M/S: S on a lane plays that lane through its sequencer, not the other lanes")
                        s.undo()
                        check(s.project.track(lanes[0].id)?.solo == false, "R SEQ LANE M/S: one undo takes the solo back")
                        s.setMute(lanes[1].id, true)
                        check(s.project.track(lanes[1].id)?.mute == true, "R SEQ LANE M/S: M mutes the lane's track")
                        s.undo()
                    }
                    s.deleteTracks([msSeq] + s.project.sequencerRows(msSeq).map(\.id))
                }
                if let fresh = s.createDrumSequencer(kitID: bySize.first?.id) {
                    check(s.project.sequencerRows(fresh).count == bySize.first?.sounds.count,
                          "R SEQ KITS: + Step Sequencer makes one lane per sound in the kit")
                    s.deleteTracks([fresh] + s.project.sequencerRows(fresh).map(\.id))
                }
                s.deleteTracks([seq] + s.project.sequencerRows(seq).map(\.id))
            } else { check(false, "R SEQ KITS: + Step Sequencer must make a sequencer") }
        } else { check(false, "R SEQ KITS: the kits and patterns must be in the app") }

        // A lane from before PIANO ROLL (its steps in a region at the pattern start): the grid shows
        // them, the region stays a clip, and the first edit keeps them in the lane.
        let legacyRegion: Region = {
            var r = Region(kind: .midi, name: "OLD", startBeats: 0, lengthBeats: 16, looped: true, loopLengthBeats: 8)
            r.notes = [MidiNote(pitch: NoteName.sampleRoot, startBeats: 1, lengthBeats: 0.25)]
            return r
        }()
        s.edit("Old lane") { p in p.update(kickID) { t in t.seqLane?.pattern = nil; t.regions = [legacyRegion] } }
        check(litSteps(kickID) == [4], "R SEQ OLD: an old lane's grid must show the steps of its region")
        s.setSequencerSteps(mainID: main.id, rowID: kickID, steps: [0], on: true, velocity: 100)
        check(litSteps(kickID) == [0, 4] && s.project.track(kickID)?.regions == [legacyRegion],
              "R SEQ OLD: editing an old lane must keep its steps in the lane and leave its region as a clip")
        s.undo(); s.undo()

        // Save / open keeps the sequencer and its notes.
        if let data = try? JSONEncoder().encode(s.project), let back = try? JSONDecoder().decode(Project.self, from: data) {
            check(back.track(main.id)?.sequencer == s.project.track(main.id)?.sequencer && back.track(kickID)?.seqLane == s.project.track(kickID)?.seqLane,
                  "R SEQ STACK: the sequencer and its lanes' notes must survive save and open")
        } else { check(false, "R SEQ STACK: the project must encode and decode") }

        // Clear, remove, Create Sequencer Stack from audio, Flatten.
        s.clearSequencerPattern(mainID: main.id)
        check(notes(kickID).isEmpty && notes(snareID).isEmpty, "R SEQ STACK: CLEAR must empty every lane")
        s.removeSequencerRow(snareID)
        check(s.project.sequencerRows(main.id).map(\.id) == [kickID], "R SEQ STACK: Remove Lane must delete just that lane's track")
        if let audioRegion = s.project.track(audio.id)?.sortedRegions.first?.id {
            s.createSequencerStack(fromRegions: [audioRegion])
            let seq2 = s.project.tracks.first { $0.name == "SEQ 2" }
            check(seq2.map { s.project.sequencerRows($0.id).map(\.name) } == ["KICK 01"], "R SEQ STACK: Create Sequencer Stack from an audio region must make a sequencer with its sound")
        }
        s.flattenStack(main.id)
        check(s.project.track(main.id) == nil && s.project.track(kickID) != nil && !s.project.isSequencerRow(kickID),
              "R SEQ STACK: Flatten must end the sequencer and keep the sounds' tracks")
    }

    /// R SEQ POWER: the window's ON / OFF key. Off, the lanes' steps stop anywhere and their clips
    /// play (window open too); lamps, NEW and PIANO ROLL still work on the pattern. The toolbar's
    /// PIANO ROLL turns it off. Leaves the song as it found it, window closed.
    private static func power(_ s: Session, main: UUID, kickID: UUID, check: (Bool, String) -> Void) {
        let before = s.project
        func kick() -> Track? { s.project.track(kickID) }
        func played() -> [Region] { kick().map { s.project.playedRegions($0) } ?? [] }
        func stepsPlay() -> Bool { played().contains { $0.looped && !$0.muted } }
        s.editorOpen = false
        s.openSequencerWindow(main)
        guard stepsPlay(), let old = kick()?.regions, !old.isEmpty else {
            check(false, "R SEQ POWER: the test needs the kick lane's steps playing with clips out"); return
        }
        s.toggleSequencerPower(mainID: main)
        check(s.project.track(main)?.sequencer?.stepsOff == true && played() == old && !s.project.arrangementBypassed
              && old.allSatisfy { r in kick().map { !s.project.clipHeldQuiet(r.id, on: $0) } == true },
              "R SEQ POWER: OFF with the window open must play the lane's clips and not its steps")
        check(kick()?.seqLane?.keys(regions: old, mode: s.project.editLaneMode(main)) == .updateOrNew,
              "R SEQ POWER: with the sequencer off a lane with a clip out must still offer NEW")
        s.setSequencerSteps(mainID: main, rowID: kickID, steps: [8], on: true, velocity: 100)
        check(played() == kick()?.regions, "R SEQ POWER: a step edit while off must not reach the arrangement")
        s.placeSequencerClips(mainID: main)
        let now = kick()?.regions ?? []
        let added = now.filter { r in !old.contains { $0.id == r.id } }
        check(added.count == 1 && old.allSatisfy { o in added[0].startBeats >= o.endBeats - 1e-9 || added[0].endBeats <= o.startBeats + 1e-9 }
              && s.project.track(main)?.sequencer?.stepsOff == true && played() == now,
              "R SEQ POWER: PIANO ROLL while off must put the pattern in a new clip in a free spot, the sequencer staying off")
        s.editorOpen = false
        s.openSequencerWindow(main)
        s.toggleSequencerPower(mainID: main)
        check(s.project.track(main)?.sequencer?.stepsOff == false && stepsPlay() && played().filter { !$0.looped }.allSatisfy(\.muted),
              "R SEQ POWER: ON with the window open must play the steps again, the clips quiet")
        s.placeSequencerClips(mainID: main)
        check(s.project.track(main)?.sequencer?.stepsOff == true && s.floatingSequencerID == nil && played() == kick()?.regions,
              "R SEQ POWER: the toolbar's PIANO ROLL must turn the sequencer off so the clips play")
        if let data = try? JSONEncoder().encode(s.project), let back = try? JSONDecoder().decode(Project.self, from: data) {
            check(back.track(main)?.sequencer?.stepsOff == true, "R SEQ POWER: OFF must survive save and open")
        }
        s.closeSequencerWindow()
        s.edit("Back") { $0 = before }
    }

    /// The real Session operation: window Record and transport Record use the same capture,
    /// overlap choices are inert until accepted, and both edits are atomic and undoable.
    private static func recordIntoArrangement(_ s: Session, main: UUID, kickID: UUID, snareID: UUID,
                                               check: (Bool, String) -> Void) {
        let restore = s.project
        let oldSelection = s.selectedChannelID
        defer {
            s.cancelSequencerRecording()
            s.edit("Record-test restore") { $0 = restore }
            s.select(oldSelection)
            s.editorOpen = false
            s.openSequencerWindow(main)
        }
        let settings = s.project.track(main)?.sequencer
        guard let settings else { check(false, "R SEQ RECORD: sequencer missing"); return }
        // A nonzero playhead, with Cycle disabled and an old cycle still saved.
        s.edit("Record-test setup") { p in
            p.transport.loopEnabled = false
            p.transport.loopStartBeats = 0; p.transport.loopEndBeats = 4
        }
        let originalSteps = s.project.track(kickID)?.seqLane?.pattern
        s.recordSequencerPatterns(mainID: main, playhead: 13.5)
        let first = s.project.track(kickID)?.regions.last
        check(first?.startBeats == 12 && first?.lengthBeats == settings.patternLengthBeats
              && first?.looped == true && s.project.track(kickID)?.seqLane?.pattern == originalSteps,
              "R SEQ RECORD: capture at the playhead's bar must make an independent looping clip without altering the steps")
        guard let first else { return }
        s.undo()
        check(s.project.track(kickID)?.regions.allSatisfy { $0.id != first.id } == true,
              "R SEQ RECORD: one Undo removes the capture")
        s.redo()
        check(s.project.track(kickID)?.region(first.id) == first,
              "R SEQ RECORD: Redo restores the identical capture")

        // A real occupied cycle, longer clip on both sides, and another occupied lane
        // past its end. Both action choices must be offered without modifying anything.
        s.edit("Record-test collision setup") { p in
            p.transport.loopEnabled = true
            p.transport.loopStartBeats = 8; p.transport.loopEndBeats = 12
            p.update(kickID) { t in
                var old = Region(kind: .midi, name: "Existing", startBeats: 4, lengthBeats: 12,
                                 notes: [MidiNote(pitch: 60, startBeats: 1, lengthBeats: 0.5)])
                old.offsetBeats = 2
                t.regions = [old]
                t.seqLane?.clipIDs = [old.id]
            }
            p.update(snareID) { t in
                t.seqLane?.pattern = [MidiNote(pitch: 60, startBeats: 0, lengthBeats: 0.25)]
                t.seqLane?.soundOff = false
                t.regions = [Region(kind: .midi, name: "Other lane", startBeats: 16, lengthBeats: 8)]
            }
        }
        let collision = s.project
        guard let original = s.project.track(kickID)?.regions.first else {
            check(false, "R SEQ RECORD: collision fixture needs a kick clip"); return
        }
        s.recordSequencerFromWindow(mainID: main)
        guard let next = s.sequencerRecordOffer else {
            check(false, "R SEQ RECORD: window Record must offer a collision choice, not arm a MIDI lane"); return
        }
        check(s.project == collision && next.overlapCount == 1 && next.nextFree?.start == 24,
              "R SEQ RECORD: overlap must not modify the project, and a common next free range must check both lanes")
        s.cancelSequencerRecording()
        check(s.project == collision && s.sequencerRecordOffer == nil,
              "R SEQ RECORD: Cancel must not create an edit")
        // Global Record dispatch follows the user's selected sequencer or one of its lanes.
        s.select(main)
        s.recordButton()
        guard let offer = s.sequencerRecordOffer else {
            check(false, "R SEQ RECORD: transport Record must offer the same range choice"); return
        }
        s.finishSequencerRecording(offer, choice: .replaceRange)
        let regions = s.project.track(kickID)?.sortedRegions ?? []
        check(regions.map(\.startBeats) == [4, 8, 12] && regions.map(\.lengthBeats) == [4, 4, 4]
              && regions.first?.id == original.id && regions.last?.offsetBeats == 10
              && regions.last?.notes == original.notes
              && s.project.track(kickID)?.seqLane?.pattern == originalSteps
              && s.project.track(snareID)?.regions.count == 2,
              "R SEQ RECORD: Replace Range must keep both original outside pieces, source timing and all other lane clips")
        let replaced = s.project
        s.undo()
        check(s.project.track(kickID)?.regions == collision.track(kickID)?.regions
              && s.project.track(snareID)?.regions == collision.track(snareID)?.regions,
              "R SEQ RECORD: one Undo restores both lanes after replacing")
        s.redo()
        check(s.project.track(kickID)?.regions == replaced.track(kickID)?.regions,
              "R SEQ RECORD: Redo restores both outside pieces and the new clip")
        s.undo()
        s.recordSequencerPatterns(mainID: main)
        guard let free = s.sequencerRecordOffer else {
            check(false, "R SEQ RECORD: restored collision must still ask"); return
        }
        s.finishSequencerRecording(free, choice: .nextFreeRange)
        check(s.project.track(kickID)?.regions.map(\.startBeats) == [4, 24]
              && s.project.track(snareID)?.regions.map(\.startBeats) == [16, 24]
              && s.project.track(kickID)?.region(original.id) == original,
              "R SEQ RECORD: Next Free Range moves the entire pattern together, leaving prior clips untouched")
        s.undo()
        s.recordSequencerPatterns(mainID: main)
        if let stale = s.sequencerRecordOffer {
            s.edit("Concurrent layout edit") { $0.transport.loopEndBeats = 16 }
            let newer = s.project
            s.finishSequencerRecording(stale, choice: .replaceRange)
            check(s.project == newer, "R SEQ RECORD: stale approval must never overwrite subsequent edits")
        } else { check(false, "R SEQ RECORD: stale-confirmation fixture must have an offer") }

        // Parameter-only row on the stack and one on the kick track. Existing
        // automation must make Record offer the same explicit replacement choice.
        s.cancelSequencerRecording()
        let trackTarget = AutomationTarget.pan
        let mainTarget = AutomationTarget.volume
        var auto = BeatAutoRow(name: "Pan", trackID: kickID,
                              target: .parameter(key: trackTarget.stepKey, label: "PAN", low: -1, high: 1))
        auto.values = [0: 0, 4: 1]
        var stackAuto = BeatAutoRow(name: "Volume", trackID: main,
                                   target: .parameter(key: mainTarget.stepKey, label: "VOLUME", low: -60, high: 6))
        stackAuto.values = [0: 0.5]
        let originalAuto = AutomationLane(target: .volume, points: [AutomationPoint(beat: 4, value: -12),
                                                                   AutomationPoint(beat: 16, value: -24)])
        s.edit("Automation record-test setup") { p in
            p.transport.loopEnabled = true
            p.transport.loopStartBeats = 8; p.transport.loopEndBeats = 12
            p.update(main) { t in
                t.sequencer?.autoRows = [auto, stackAuto]
                t.automation = [originalAuto]; t.automationMode = .read
            }
            p.update(kickID) { t in t.regions = []; t.automationMode = .read }
            p.update(snareID) { t in t.regions = [] }
        }
        let beforeAutomation = s.project
        s.recordSequencerPatterns(mainID: main)
        if let capture = s.sequencerRecordOffer {
            check(capture.automationOverlapCount == 1 && s.project == beforeAutomation
                  && capture.automation[main]?.count == 1 && capture.automation[kickID]?.count == 1,
                  "R SEQ RECORD: parameter rows participate in the same inert overlap choice")
            s.finishSequencerRecording(capture, choice: .replaceRange)
            let after = s.project
            let lane = after.track(main)?.lane(for: .volume)
            check(lane?.id == originalAuto.id && lane?.value(atBeat: 8) == -27
                  && lane?.value(atBeat: 12) == originalAuto.value(atBeat: 12)
                  && after.track(kickID)?.lane(for: .pan)?.value(atBeat: 8) == -1
                  && after.track(main)?.sequencer?.autoRows == [auto, stackAuto],
                  "R SEQ RECORD: bake matching parameter automation, preserve original outside and source steps")
            s.undo()
            check(s.project == beforeAutomation, "R SEQ RECORD: automation and MIDI capture undo together")
            s.redo()
            check(s.project == after, "R SEQ RECORD: automation and MIDI capture redo together")
        } else { check(false, "R SEQ RECORD: prior track automation must trigger explicit replacement") }

        // Retaining a loop's outside pieces must keep original source phase and the exact
        // replacement boundary even when the remainder is less than an interactive trim.
        let loop = Region(kind: .midi, name: "Repeat", startBeats: 0, lengthBeats: 16,
                          looped: true, loopLengthBeats: 4,
                          notes: [MidiNote(pitch: 60, startBeats: 2, lengthBeats: 0.25)])
        let keep = loop.outsideSequencerRecordSpan(from: 0.125, to: 10)
        check(keep.count == 2 && keep[0].lengthBeats == 0.125
              && keep[1].startBeats == 10 && keep[1].lengthBeats == 6
              && keep[1].loopLengthBeats == 4 && keep[1].notes.first?.startBeats == 0
              && keep[0].id != keep[1].id,
              "R SEQ RECORD: looped remnants preserve repeat phase and exact slice boundaries")
    }

    /// R SEQ HANDOFF: the steps and the clips PIANO ROLL makes are separate things. The lamp is the
    /// sequencer's own; a clip, once made, is edited only in the piano roll (UPDATE aside); a lane
    /// back on holds its clips quiet, window open or closed; UPDATE / NEW hand the steps over again.
    private static func handOff(_ s: Session, main: UUID, kickID: UUID, snareID: UUID, check: (Bool, String) -> Void) {
        let before = s.project
        func kick() -> Track? { s.project.track(kickID) }
        func played() -> [Region] { kick().map { s.project.playedRegions($0) } ?? [] }
        guard kick()?.regions.isEmpty == true, (kick()?.seqLane?.pattern ?? []).count == 2, s.floatingSequencerID == main else {
            check(false, "R SEQ HANDOFF: the test needs the kick lane with 2 steps, no clips and the window open"); return
        }
        // The lamp never touches the arrangement track.
        s.toggleSequencerLane(kickID)
        check(kick()?.seqLane?.isOn == false && kick()?.mute == false && kick()?.trackOff == false && !s.project.trackIsOff(kickID),
              "R SEQ HANDOFF: turning a lane off in the sequencer must not mute or turn off its track")
        check(played().isEmpty, "R SEQ HANDOFF: a lane that is off must not play its pattern")
        s.toggleSequencerLane(kickID)
        check(played().count == 1 && played()[0].looped, "R SEQ HANDOFF: a lane back on must play its pattern again")

        // ROLL: the clip has the pattern; the arrangement has the lane's track (one source).
        s.placeSequencerClips(mainID: main, rowID: kickID)
        guard let clip = kick()?.regions.first, kick()?.regions.count == 1 else { check(false, "R SEQ HANDOFF: ROLL must make one clip"); s.edit("Back") { $0 = before }; return }
        check(kick()?.seqLane?.overrides == false && kick()?.seqLane?.isOn == true && kick()?.seqLane?.clipIDs == [clip.id] && kick()?.mute == false
              && s.project.track(snareID)?.regions.isEmpty == true,
              "R SEQ HANDOFF: ROLL must hand that lane's steps over as a clip and give just that lane's track to the arrangement")
        check(s.floatingSequencerID == nil && s.project.patternFocusID == nil && played() == kick()?.regions
              && kick()?.seqLane?.keys(regions: kick()?.regions ?? []) == .roll,
              "R SEQ HANDOFF: with the window closed, a bypassed lane must play its clip (not its pattern) and show ROLL")

        // AUTOMATIC: the window open puts this sequencer's lanes in Pattern Mode by themselves.
        s.editorOpen = false
        s.openSequencerWindow(main)
        let auto = played()
        check(s.project.patternFocusID == main && s.project.playbackMode == .song
              && auto.first { $0.id == clip.id }?.muted == true && auto.contains { $0.looped && !$0.muted }
              && kick()?.seqLane?.keys(regions: kick()?.regions ?? [], mode: s.project.editLaneMode(main)) == .updateOrNew
              && s.project.arrangementBypassed,
              "R SEQ AUTO: opening the sequencer window must play its lanes' steps (their clips quiet) without touching the song's mode")
        s.popUpsHidden = true
        check(s.project.patternFocusID == nil && played() == kick()?.regions,
              "R SEQ AUTO: hiding the window (Shift-V) must give the lanes back to the arrangement")
        s.popUpsHidden = false
        check(s.project.patternFocusID == main, "R SEQ AUTO: the window back must put its lanes in Pattern Mode again")

        // Copy, not reference: the sequencer never edits the clip.
        s.setSequencerSteps(mainID: main, rowID: kickID, steps: [4], on: true, velocity: 90)
        s.setSequencerVelocities(mainID: main, rowID: kickID, [0: 20])
        s.humanizeSequencer(mainID: main)
        check(kick()?.region(clip.id) == clip, "R SEQ HANDOFF: step, velocity and humanize edits must never change a clip already made")
        s.closeSequencerWindow()
        check(s.project.patternFocusID == nil && played() == kick()?.regions,
              "R SEQ AUTO: closing the window must give the lanes back to the arrangement")

        // The lamp of a bypassed lane (window closed): its pattern plays over the arrangement, the clip held quiet.
        s.toggleSequencerLane(kickID)
        let p = played()
        check(kick()?.seqLane?.overrides == true && p.count == 2 && p.first { $0.id == clip.id }?.muted == true && p.contains { $0.looped && !$0.muted }
              && kick()?.region(clip.id)?.muted == false && kick().map { s.project.clipHeldQuiet(clip.id, on: $0) } == true,
              "R SEQ PRIORITY: pressing a bypassed lane's lamp must play its pattern over the arrangement, its clip quiet (not saved muted)")
        check(kick()?.seqLane?.keys(regions: kick()?.regions ?? []) == .updateOrNew && s.project.anyLaneOverriding && s.project.arrangementBypassed,
              "R SEQ PRIORITY: a lane playing over its clip shows UPDATE and NEW, and Back to Arrangement lights")
        s.openSequencerWindow(main)

        // UPDATE: the same clip, same place, the steps as they are now; the arrangement has the track again.
        s.updateSequencerClip(mainID: main, rowID: kickID)
        let updated = kick()?.region(clip.id)
        let steps = kick()?.seqLane?.pattern ?? []
        check(kick()?.regions.count == 1 && updated?.startBeats == clip.startBeats && updated?.notes.count == steps.count
              && updated?.notes.map(\.velocity).sorted() == steps.map(\.velocity).sorted() && kick()?.seqLane?.overrides == false
              && s.project.patternFocusID == nil,
              "R SEQ HANDOFF: UPDATE must rewrite the lane's clip in place from its steps and give the track back to the arrangement")

        // NEW (window open: the lane already plays its steps): another clip in the first free bar.
        s.editorOpen = false
        s.openSequencerWindow(main)
        s.placeSequencerClips(mainID: main, rowID: kickID)
        let starts = kick()?.sortedRegions.map(\.startBeats) ?? []
        check(starts.count == 2 && starts[1] >= starts[0] + (updated?.lengthBeats ?? 0) - 1e-9 && kick()?.seqLane?.clipIDs?.count == 2
              && kick()?.seqLane?.overrides == false,
              "R SEQ HANDOFF: NEW must add another clip after the first (never on it) and give the track back to the arrangement")

        // Over the arrangement, then the lamp again: the clips play as they were.
        s.closeSequencerWindow()
        s.toggleSequencerLane(kickID)
        s.toggleSequencerLane(kickID)
        check(played() == kick()?.regions && played().allSatisfy { !$0.muted } && !s.project.anyLaneOverriding,
              "R SEQ HANDOFF: a lane's lamp pressed again must give its clips back")

        // Back to Arrangement with the window open closes it.
        s.openSequencerWindow(main)
        s.backToArrangement()
        check(s.floatingSequencerID == nil && s.project.patternFocusID == nil && played() == kick()?.regions,
              "R SEQ AUTO: Back to Arrangement must close the sequencer window and give its lanes back to the arrangement")

        power(s, main: main, kickID: kickID, check: check)
        priority(s, main: main, kickID: kickID, snareID: snareID, check: check)

        // Save / open keeps the lamp and the clips the lane made.
        if let data = try? JSONEncoder().encode(s.project), let back = try? JSONDecoder().decode(Project.self, from: data) {
            check(back.track(kickID)?.seqLane == kick()?.seqLane, "R SEQ HANDOFF: the lamp and the lane's clips must survive save and open")
        }

        // Each lane places on its own track: the snare's clip lines up with the cycle's first bar,
        // wherever the kick's last clip went.
        s.setSequencerSteps(mainID: main, rowID: snareID, steps: [4], on: true, velocity: 100)
        s.placeSequencerClips(mainID: main, rowID: snareID)
        let snareStart = s.project.track(snareID)?.regions.first?.startBeats
        check(snareStart != nil && snareStart == kick()?.sortedRegions.first?.startBeats,
              "R SEQ PLACE: a lane's clip must land at the cycle's first bar on its own track, never after another lane's clip")

        // Remove Lane: a lane that made clips leaves the stack as a plain track with them.
        let clips = kick()?.regions
        s.removeSequencerRow(kickID)
        check(kick() != nil && kick()?.regions == clips && kick()?.stackParentID == nil && kick()?.seqLane == nil
              && !s.project.isSequencerRow(kickID) && s.project.sequencerRows(main).map(\.id) == [snareID] && s.project.track(snareID)?.regions.count == 1,
              "R SEQ HANDOFF: removing a lane that made clips must keep them on their own track")
        s.edit("Back") { $0 = before }
    }


    /// R SEQ PRIORITY (Model/PlaybackModes.swift) through a Session: Back to Arrangement, Pattern
    /// Mode (only the lanes' steps; every other clip quiet, audio through the region gate), a clip
    /// dropped on an overriding lane's track, old songs, save / open, undo.
    private static func priority(_ s: Session, main: UUID, kickID: UUID, snareID: UUID, check: (Bool, String) -> Void) {
        func kick() -> Track? { s.project.track(kickID) }
        func played(_ id: UUID) -> [Region] { s.project.track(id).map { s.project.playedRegions($0) } ?? [] }
        guard let kickClips = kick()?.regions, !kickClips.isEmpty, kick()?.seqLane?.overrides == false else {
            check(false, "R SEQ PRIORITY: the test needs the kick lane with clips, the arrangement playing it"); return
        }
        // An ordinary track with a MIDI clip and an audio track with a clip.
        var keys = Track(name: "KEYS", kind: .midi)
        keys.regions = [Region(kind: .midi, name: "KEYS", startBeats: 0, lengthBeats: 4)]
        var vox = Track(name: "VOX", kind: .audio)
        vox.regions = [Region(kind: .audio, name: "VOX", startBeats: 0, lengthBeats: 4)]
        s.edit("Tracks") { $0.tracks.append(keys); $0.tracks.append(vox) }

        // Back to Arrangement: every overriding lane returns, one undo step.
        s.toggleSequencerLane(kickID)
        check(s.project.anyLaneOverriding, "R SEQ PRIORITY: the lamp of a bypassed lane must override the arrangement")
        s.backToArrangement()
        check(!s.project.anyLaneOverriding && !s.project.arrangementBypassed && played(kickID) == kick()?.regions,
              "R SEQ PRIORITY: Back to Arrangement must hand every lane's track back to its clips")
        s.undo()
        check(s.project.anyLaneOverriding, "R SEQ PRIORITY: Back to Arrangement must be one undo step")

        // A clip put on an overriding lane's track hands it back to the arrangement.
        let dropped = Region(kind: .midi, name: "DROPPED", startBeats: 96, lengthBeats: 4)
        s.edit("Paste") { p in p.update(kickID) { $0.regions.append(dropped) } }
        check(kick()?.seqLane?.overrides == false && played(kickID).allSatisfy { !$0.muted },
              "R SEQ PRIORITY: a clip dropped on an overriding lane's track must give the track back to the arrangement")
        s.undo()
        check(kick()?.seqLane?.overrides == true && kick()?.region(dropped.id) == nil, "R SEQ PRIORITY: undo must bring back the override")
        s.backToArrangement()

        // Pattern Mode: only the lanes' steps; every other clip quiet, audio clips through the gate.
        s.setPlaybackMode(.pattern)
        let k = played(kickID)
        check(s.project.playbackMode == .pattern && k.contains { $0.looped && !$0.muted } && k.filter { !$0.looped }.allSatisfy(\.muted),
              "R SEQ PRIORITY: Pattern Mode must play a lit lane's steps even when the arrangement had its track, its clips quiet")
        check(played(keys.id).allSatisfy(\.muted) && s.project.track(keys.id).map { s.project.clipHeldQuiet(keys.regions[0].id, on: $0) } == true,
              "R SEQ PRIORITY: Pattern Mode must hold every other track's MIDI clips quiet (drawn dimmed)")
        check(s.project.track(vox.id).map { !s.project.regionGateOpen($0) } == true && kick().map { s.project.regionGateOpen($0) } == true
              && played(vox.id) == s.project.track(vox.id)?.regions,
              "R SEQ PRIORITY: Pattern Mode must close the audio tracks' region gate (a fade, never a cut) and leave the lanes open")
        if let node = s.engine.uiSnapshot?.channel(vox.id) {
            check(!node.applied.regionGateOpen, "R SEQ PRIORITY: the engine must get the closed region gate")
        }
        if let data = try? JSONEncoder().encode(s.project), let back = try? JSONDecoder().decode(Project.self, from: data) {
            check(back.playbackMode == .pattern, "R SEQ PRIORITY: Pattern Mode must be saved with the song")
        }
        s.backToArrangement()
        check(s.project.playbackMode == .song && played(keys.id).allSatisfy { !$0.muted }
              && s.project.track(vox.id).map { s.project.regionGateOpen($0) } == true,
              "R SEQ PRIORITY: Back to Arrangement must go back to Song Mode")
        s.undo()
        s.undo()
        check(s.project.playbackMode == .song, "R SEQ PRIORITY: Pattern Mode must be one undo step")
        let legacy = (try? JSONEncoder().encode(s.project)).flatMap { data -> Project? in
            guard var dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
            dict.removeValue(forKey: "playbackMode")
            return (try? JSONSerialization.data(withJSONObject: dict)).flatMap { try? JSONDecoder().decode(Project.self, from: $0) }
        }
        check(legacy?.playbackMode == .song, "R SEQ PRIORITY: a song from before the modes must open in Song Mode")

        // An old song whose lane was ON with clips (it played its steps over them) opens overriding.
        var old = s.project
        if let i = old.tracks.firstIndex(where: { $0.id == kickID }) {
            old.tracks[i].seqLane?.overrides = nil
            old.tracks[i].seqLane?.soundOff = false
        }
        check((try? ProjectStore.migrate(old))?.track(kickID)?.seqLane?.overrides == true,
              "R SEQ PRIORITY: an old lane that was on with clips must open playing its steps over them, as it played")
        s.edit("Tracks back") { p in p.tracks.removeAll { $0.id == keys.id || $0.id == vox.id } }
    }
}
