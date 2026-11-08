// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: sequencer stacks through a Session (Model/Session+Sequencer.swift)
//
// On a throw-away session with three short WAVs: sounds on the track headers open Create new
// track with…, sounds on the arrangement load audio (never a sequencer); Sequencer Stack makes
// a Summing Stack main with a step sequencer and one Quick Sampler track per sound, routed into the main;
// steps render into each lane's region (one undo step each, a paint drag too); repeats, fills,
// the drop-down values, bars and swing; a lane exports to its own track in the Drum Buss; more
// sounds add lanes; Scale Lock leaves lanes alone; kits and patterns load (R SEQ KITS); Flatten /
// delete end the sequencer cleanly. The pure step rules: R SEQ STEPS.

@MainActor extension SelfTest {
    static func sequencerStackRegressions(_ check: (Bool, String) -> Void) {
        SequencerStepsSelfTest.run(check)
        check(SequencerSteps.defaultPitch == QSPatch.defaultRootKey, "R SEQ STACK: rows must write the note Quick Sampler maps the sound to")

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
        var other = Track(name: "KEYS", kind: .midi)
        other.regions = [Region(kind: .midi, name: "KEYS", startBeats: 0, lengthBeats: 4)]
        s.edit("SEQ setup") { $0.tracks.append(other) }

        // Two sounds dragged together onto the space under the tracks.
        let two = DragPayload(kind: .sample, fileURL: kick, fileURLs: [kick, snare])
        check(two.sounds == [kick, snare], "R SEQ STACK: a payload of picked sounds must bring every one, in order")
        // Dropped on the track headers: "Create new track with…" opens; nothing is added yet.
        let before = s.project.tracks.count
        s.headerDrop(two, onTrack: nil, at: .zero)
        check(s.sampleDropChoice?.name == "2 sounds" && s.project.tracks.count == before,
              "R SEQ STACK: sounds on the track headers must open Create new track with…, adding nothing yet")
        s.sampleDropChoice = nil
        // Dropped on the arrangement: audio, like always, never a sequencer.
        s.drop(two, onTrack: nil, atBeat: 0)
        guard let audio = s.project.tracks.last, s.project.tracks.count == before + 1, audio.kind == .audio, audio.regions.count == 2 else {
            check(false, "R SEQ STACK: sounds dropped on the arrangement must load as audio on a new audio track"); return
        }
        check(!s.project.tracks.contains { $0.sequencer != nil } && s.sampleDropChoice == nil, "R SEQ STACK: an arrangement drop must never make a sequencer stack or ask")
        // The menu's Sequencer Stack.
        s.createSequencerStack(two, atBeat: 0)
        guard let main = s.project.tracks.first(where: { $0.sequencer != nil }) else { check(false, "R SEQ STACK: Sequencer Stack must make a sequencer stack"); return }
        var rows = s.project.sequencerRows(main.id)
        check(main.kind == .bus && main.stackKind == .summing && main.canHostPlugins && main.name == "SEQ 1",
              "R SEQ STACK: the main must be a Summing Stack aux (hosts Audio FX)")
        check(rows.map(\.name) == ["KICK 01", "SNARE 02"], "R SEQ STACK: one track per sound, named after it, in the order picked")
        check(Array(s.project.tracks.map(\.id).suffix(3)) == [main.id] + rows.map(\.id), "R SEQ STACK: the stack must go below the tracks, rows under the main")
        let patch = QuickSamplerStock.patch(from: rows.first?.instrument?.auState)
        check(rows.allSatisfy { $0.instrument?.source == .internalModule(typeID: QuickSamplerStock.typeID) } && patch.mode == .oneShot && patch.rootKey == 24,
              "R SEQ STACK: every row must play its sound on Quick Sampler, one shot from C1")
        check(rows.allSatisfy { $0.regions.count == 1 && $0.regions[0].looped && $0.regions[0].loopLengthBeats == 16 && $0.drumLane != nil },
              "R SEQ STACK: every lane must get its steps and a region looping the 4-bar pattern")
        guard rows.count == 2, rows.allSatisfy({ $0.regions.count == 1 }) else {
            check(false, "R SEQ STACK: two dropped sounds must make two lanes with a region each (got \(rows.count))"); return
        }
        let routing = s.project.stackRouting()
        guard let mainIndex = s.project.tracks.firstIndex(where: { $0.id == main.id }), routing.targets.count == s.project.tracks.count else {
            check(false, "R SEQ STACK: the stack's main must be in the routing table"); return
        }
        check(rows.allSatisfy { r in (s.project.tracks.firstIndex { $0.id == r.id }).map { routing.targets[$0] } == mainIndex } && routing.targets[mainIndex] == -1,
              "R SEQ STACK: each sound must play into the stack's main, the main into the Stereo Out")
        check(s.selectedChannelID == main.id && s.floatingSequencerID == main.id && s.project.sequencerMainID(for: rows[1].id) == main.id,
              "R SEQ STACK: the new stack must be selected with its Step Sequencer window open")

        // Steps.
        let kickID = rows[0].id, snareID = rows[1].id
        s.setSequencerSteps(mainID: main.id, rowID: kickID, steps: [0, 8], on: true, velocity: 110)
        check(s.project.track(kickID)?.regions.first?.notes.map(\.startBeats).sorted() == [0, 2] && s.project.track(kickID)?.drumLane?.litCount == 2,
              "R SEQ STACK: lit steps must be notes in the lane's region")
        s.setSequencerSteps(mainID: main.id, rowID: snareID, steps: [4], on: true, velocity: 100, live: true)
        s.setSequencerSteps(mainID: main.id, rowID: snareID, steps: [12], on: true, velocity: 100, live: true)
        s.commitSequencerGesture("Paint steps")
        check(s.project.track(snareID)?.regions.first?.notes.count == 2, "R SEQ STACK: a paint drag must light every step it crossed")
        s.undo()
        check(s.project.track(snareID)?.regions.first?.notes.isEmpty == true && s.project.track(kickID)?.regions.first?.notes.count == 2,
              "R SEQ STACK: a paint drag must be one undo step")

        // Pull down: note repeats.
        s.setSequencerRepeats(mainID: main.id, rowID: kickID, step: 8, repeats: 3, live: true)
        s.commitSequencerGesture("Note repeat")
        check(s.project.track(kickID)?.regions.first?.notes.count == 4 && s.project.track(kickID)?.drumLane?.steps[8].repeats == 3,
              "R SEQ STACK: pulling a lit step down must make note repeats")
        s.undo()

        // The lane menu's fills, and the drop-down's values.
        s.fillSequencerLane(mainID: main.id, rowID: snareID, every: 4)
        check(s.project.track(snareID)?.regions.first?.notes.count == 16, "R SEQ STACK: Fill Every 4 Steps must light 16 steps of 4 bars")
        s.fillSequencerLane(mainID: main.id, rowID: snareID, every: 2)
        check(s.project.track(snareID)?.regions.first?.notes.count == 32, "R SEQ STACK: Fill Every 2 Steps must light 32")
        s.fillSequencerLane(mainID: main.id, rowID: snareID, every: 1)
        check(s.project.track(snareID)?.regions.first?.notes.count == 64, "R SEQ STACK: Fill Every Step must light all 64")
        s.setSequencerValue(mainID: main.id, rowID: snareID, steps: [0, 1, 2], param: .velocity, level: 0.5, live: true)
        s.setSequencerValue(mainID: main.id, rowID: snareID, steps: [3], param: .chance, level: 0.25, live: true)
        s.commitSequencerGesture("Step velocity")
        let snareNotes = s.project.track(snareID)?.regions.first?.notes.sorted { $0.startBeats < $1.startBeats } ?? []
        check(snareNotes.prefix(3).allSatisfy { $0.velocity == 64 } && snareNotes.count > 3 && snareNotes[3].chance == 0.25,
              "R SEQ STACK: the VELOCITY and CHANCE lanes must reach the notes")
        check(MidiPlan.build(regions: s.project.track(snareID)?.regions ?? []).events.contains { $0.chance == 25 },
              "R SEQ STACK: the engine's plan must carry a step's chance")
        s.clearSequencerRow(mainID: main.id, rowID: snareID)
        check(s.project.track(snareID)?.regions.first?.notes.isEmpty == true, "R SEQ STACK: ✕ must clear the lane")

        // Bars and swing re-render every lane.
        s.setSequencerBars(mainID: main.id, 1)
        check(s.project.track(kickID)?.regions.first?.loopLengthBeats == 4 && s.project.track(kickID)?.regions.first?.notes.count == 2,
              "R SEQ STACK: a 1-bar pattern must loop one bar and keep its steps")
        s.undo()
        s.setSequencerSteps(mainID: main.id, rowID: kickID, steps: [1], on: true, velocity: 100)
        s.toggleSequencerSwing(mainID: main.id)
        let swung = s.project.track(kickID)?.regions.first?.notes.map(\.startBeats).sorted() ?? []
        check(s.project.track(main.id)?.sequencer?.swingOn == true && swung.count == 3 && abs(swung[1] - (0.25 + 0.25 * 0.25)) < 1e-9,
              "R SEQ STACK: SWING must push the off 16ths late")
        s.humanizeSequencer(mainID: main.id)
        s.quantizeSequencer(mainID: main.id)
        check(s.project.track(kickID)?.drumLane?.steps.allSatisfy { $0.offset == 0 } == true, "R SEQ STACK: QUANTIZE must put every lane back on the grid")
        s.toggleSequencerSwing(mainID: main.id)

        // The Step Sequencer window: E opens it only for the stack, a lane or one of their clips.
        s.closeSequencerWindow(); s.editorOpen = false
        s.selectedRegionID = nil; s.selectedChannelID = kickID
        s.toggleEditor()
        check(s.floatingSequencerID == main.id && !s.editorOpen && s.editorKeyLit, "R SEQ WINDOW: E on a lane must open the Step Sequencer window, not the Editors pane")
        s.toggleEditor()
        check(s.floatingSequencerID == nil && !s.editorOpen, "R SEQ WINDOW: E again must close the window")
        s.selectedChannelID = main.id
        s.toggleEditor()
        check(s.floatingSequencerID == main.id && !s.editorOpen, "R SEQ WINDOW: E on the stack's main must open the window")
        s.closeSequencerWindow()
        s.selectedChannelID = other.id
        s.selectedRegionID = s.project.track(snareID)?.regions.first?.id
        s.toggleEditor()
        check(s.floatingSequencerID == main.id && !s.editorOpen, "R SEQ WINDOW: E with a lane's clip picked must open the window")
        s.closeSequencerWindow()
        s.selectedRegionID = nil
        s.toggleEditor()
        check(s.editorOpen && s.floatingSequencerID == nil, "R SEQ WINDOW: E on any other track must open the Editors pane as before")
        s.editorOpen = false
        s.selectedChannelID = kickID
        check(SequencerWindowGeometry.defaultFrame(in: CGSize(width: 1366, height: 900)).width == SequencerWindowGeometry.twoBarWidth
              && SequencerWindowGeometry.twoBarWidth - SequencerWindowGeometry.chromeWidth == 32 * SequencerViewport.keyWidth
              && SequencerWindowGeometry.fourBarWidth - SequencerWindowGeometry.chromeWidth == SequencerViewport.contentWidth,
              "R SEQ WINDOW: the window must open 2 bars wide at the key size; 4 bars need twice the keys, never smaller keys")
        let tiny = SequencerWindowGeometry.dragged(CGRect(x: 10, y: 10, width: 900, height: 500), handle: .corner, by: CGSize(width: -3000, height: -3000),
                                                   in: CGSize(width: 1366, height: 900))
        check(tiny.size == SequencerWindowGeometry.minimumSize, "R SEQ WINDOW: the window must never shrink below its minimum size")

        // Bars past the pattern: lighting one makes the pattern longer; COPY 1–2 → 3–4.
        s.setSequencerBars(mainID: main.id, 2)
        s.setSequencerSteps(mainID: main.id, rowID: kickID, steps: [40], on: true, velocity: 100)
        let grownLane = s.project.track(kickID)?.drumLane
        check(s.project.track(main.id)?.sequencer?.bars == 4 && grownLane?.steps[40].on == true && grownLane?.litCount == 4
              && s.project.track(kickID)?.regions.first?.loopLengthBeats == 16 && s.project.track(snareID)?.regions.first?.loopLengthBeats == 16,
              "R SEQ WINDOW: a step lit in bar 3 of a 2-bar pattern must make every lane 4 bars")
        s.undo()
        check(s.project.track(main.id)?.sequencer?.bars == 2 && s.project.track(kickID)?.drumLane?.litCount == 3, "R SEQ WINDOW: growing the pattern must be one undo step")
        s.copySequencerBarsForward(mainID: main.id)
        let copiedLane = s.project.track(kickID)?.drumLane
        check(s.project.track(main.id)?.sequencer?.bars == 4 && copiedLane?.steps[32].on == true && copiedLane?.steps[33].on == true
              && copiedLane?.steps[40].on == true && copiedLane?.litCount == 6 && s.project.track(kickID)?.regions.first?.notes.count == 6,
              "R SEQ WINDOW: COPY 1–2 → 3–4 must copy every lane's bars 1–2 onto bars 3–4")
        s.undo(); s.undo()
        check(s.project.track(main.id)?.sequencer?.bars == 4 && s.project.track(kickID)?.drumLane?.litCount == 3, "R SEQ WINDOW: COPY must be one undo step")

        // Export a lane: its own MIDI clip and track inside the Drum Buss (made once, then reused).
        let tracksBefore = s.project.tracks.count
        let exported = s.exportSequencerLane(mainID: main.id, rowID: kickID)
        guard let bussID = s.project.drumBussID, let ex = exported.flatMap({ s.project.track($0) }) else {
            check(false, "R SEQ STACK: export must make a Drum Buss with the lane's track"); return
        }
        check(s.project.tracks.count == tracksBefore + 2 && s.project.track(bussID)?.name == "Drum Buss" && s.project.track(bussID)?.stackKind == .summing
              && ex.stackParentID == bussID && ex.kind == .midi && ex.regions.count == 1 && !ex.regions[0].looped && ex.regions[0].notes.count == 3
              && ex.drumLane == nil && ex.instrument?.instanceID != s.project.track(kickID)?.instrument?.instanceID,
              "R SEQ STACK: an export must be a new MIDI track with one clip inside the Drum Buss Summing Stack")
        check(!s.project.isSequencerRow(ex.id) && s.project.sequencerMainID(for: ex.id) == nil && s.project.track(kickID)?.mute == true,
              "R SEQ STACK: an exported track must open in the piano roll, and the lane switch off")
        s.setSequencerSteps(mainID: main.id, rowID: snareID, steps: [4], on: true, velocity: 100)
        s.exportSequencerLane(mainID: main.id, rowID: snareID)
        check(s.project.tracks.filter { $0.name == "Drum Buss" }.count == 1 && s.project.tracks.filter { $0.stackParentID == bussID }.count == 2,
              "R SEQ STACK: a second export must reuse the Drum Buss")
        s.undo(); s.undo(); s.undo()
        check(s.project.drumBussID == nil && s.project.track(kickID)?.mute == false, "R SEQ STACK: an export must be one undo step")

        // Add to SEQ 1 (the header menu on a stack's track, or a drop on the sequencer).
        s.headerDrop(DragPayload(kind: .sample, fileURL: hat), onTrack: snareID, at: .zero)
        check(s.sampleDropChoice?.trackID == snareID && s.project.sequencerMainID(for: snareID) == main.id,
              "R SEQ STACK: a sound on a stack's track header must ask, offering Add to the stack")
        s.sampleDropChoice = nil
        s.addSequencerRows(DragPayload(kind: .sample, fileURL: hat), to: main.id)
        rows = s.project.sequencerRows(main.id)
        check(rows.count == 3 && rows.last?.name == "HAT 03" && s.project.tracks.last?.id == rows.last?.id, "R SEQ STACK: Add to SEQ 1 must add a lane at the stack's bottom")
        guard rows.count == 3, let template = rows[0].regions.first, rows[2].regions.count == 1 else {
            check(false, "R SEQ STACK: Add to SEQ 1 must leave three lanes with a region each"); return
        }
        check(rows[2].regions.count == 1 && rows[2].regions[0].startBeats == template.startBeats && rows[2].regions[0].loopLengthBeats == template.loopLengthBeats
              && rows[2].regions[0].notes.isEmpty, "R SEQ STACK: a new lane's region must match the pattern's, empty")
        s.undo()
        check(s.project.sequencerRows(main.id).count == 2, "R SEQ STACK: adding lanes must be one undo step")

        // Scale Lock leaves the lanes' pads alone (E major has no C).
        s.setKey(root: 4, scaleID: "major", scaleLock: true)
        check(s.project.track(kickID)?.regions.first?.notes.allSatisfy { $0.pitch == 24 } == true && s.scaleLockMask(for: kickID) == 0 && s.scaleLockMask(for: other.id) != 0,
              "R SEQ STACK: Scale Lock must not move a sequencer lane's notes")
        s.setKey(scaleLock: false)

        // Kits and patterns (Resources/DrumKits).
        if let kit = DrumKitLibrary.kits.first(where: { $0.sounds.count >= 6 }), let pattern = DrumKitLibrary.patterns.first(where: { $0.lanes["k"] != nil && $0.lanes["h"] != nil }) {
            check(DrumKitLibrary.kits.count > 400 && DrumKitLibrary.patterns.count > 1000, "R SEQ KITS: the kits and patterns must load")
            check(DrumKitLibrary.kits.allSatisfy { k in k.sounds.allSatisfy { DrumKitLibrary.sampleURL($0.file) != nil } },
                  "R SEQ KITS: every kit sound must be in the app")
            let names = DrumKitLibrary.kits.map(\.name) + DrumKitLibrary.kits.flatMap { $0.sounds.map(\.name) } + DrumKitLibrary.patterns.flatMap { [$0.name, $0.style] }
            check(!names.contains { n in let u = n.uppercased(); return u.contains("BREAK BOSS") || u.contains("BREAKBOSS") || u.contains("BREAKING") || u.hasPrefix("BK ") || u.contains(" BK ") },
                  "R SEQ KITS: no kit, sound or pattern may carry the old product's name")
            // Sound organization: acoustic drums and the 13 live-drummer styles are Vintage only.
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
            check(!DrumKitLibrary.kitOrder(for: .modern).contains { $0.bank == "DRUM MACHINE ERA" } && !DrumKitLibrary.kitOrder(for: .texture).contains { $0.bank == "DRUM MACHINE ERA" }
                  && !DrumKitLibrary.kitMenu.contains { $0.bank != .vintage && $0.tabs.contains { $0.tab == "DRUM MACHINE ERA" } },
                  "R SEQ KITS: Drum Machine Era kits must appear only in Vintage")
            check(Set(DrumKitLibrary.styles(for: .vintage)) == DrumKitLibrary.vintageStyles
                  && Set(DrumKitLibrary.styles(for: .modern)).isDisjoint(with: DrumKitLibrary.vintageStyles)
                  && DrumKitLibrary.styles(for: .texture).count == DrumKitLibrary.styles.count,
                  "R SEQ KITS: the 13 live-drummer styles must be Vintage's only (Texture lists every style)")
            check(DrumKitLibrary.kitMenu.first { $0.bank == .modern }?.tabs.allSatisfy { $0.genres.allSatisfy { !DrumKitLibrary.liveDrummerGenres.contains($0.genre) } } == true,
                  "R SEQ KITS: the KIT menu's Modern folder must hold no live-drummer genres")
            if let v = DrumKitLibrary.kitOrder(for: .vintage).first, let m = modernKits.first {
                check(DrumKitLibrary.mode(forKit: v.id) == .vintage && DrumKitLibrary.mode(forKit: m.id) == .modern,
                      "R SEQ KITS: the loaded kit must decide the mode")
            }
            if let seq = s.createDrumSequencer(kitID: kit.id, atBeat: 0) {
                let lanes = s.project.sequencerRows(seq)
                check(lanes.count == kit.sounds.count && lanes.allSatisfy { $0.drumLane?.pad != nil } && s.project.track(seq)?.sequencer?.kitID == kit.id,
                      "R SEQ KITS: + Step Sequencer must make one lane per kit sound")
                s.loadDrumPattern(mainID: seq, name: pattern.name)
                let kickLane = s.project.sequencerRows(seq).first { $0.drumLane?.pad == .kick }
                check(s.project.track(seq)?.sequencer?.patternName == pattern.name && (kickLane?.drumLane?.litCount ?? 0) > 0
                      && (kickLane?.regions.first?.notes.count ?? 0) > 0, "R SEQ KITS: a pattern must fill the kit lanes")
                let lit = kickLane?.drumLane?.litCount
                if let other = DrumKitLibrary.kits.first(where: { $0.id != kit.id && $0.sounds.contains { $0.pad == DrumPad.kick.rawValue } }) {
                    s.loadDrumKit(mainID: seq, kitID: other.id)
                    let after = s.project.sequencerRows(seq).first { $0.drumLane?.pad == .kick }
                    check(s.project.track(seq)?.sequencer?.kitID == other.id && after?.drumLane?.litCount == lit
                          && after?.instrument?.auState != kickLane?.instrument?.auState, "R SEQ KITS: a new kit must swap the sounds and keep the steps")
                }
                s.deleteTracks([seq])
            } else { check(false, "R SEQ KITS: + Step Sequencer must make a stack") }
        } else { check(false, "R SEQ KITS: the kits and patterns must be in the app") }

        // Clear, remove.
        s.clearSequencerPattern(mainID: main.id)
        check(s.project.track(kickID)?.regions.first?.notes.isEmpty == true, "R SEQ STACK: CLEAR must empty every lane")
        s.removeSequencerRow(snareID)
        check(s.project.sequencerRows(main.id).map(\.id) == [kickID], "R SEQ STACK: Remove Lane must delete just that lane's track")

        // Save / load keeps the sequencer.
        if let data = try? JSONEncoder().encode(s.project), let back = try? JSONDecoder().decode(Project.self, from: data) {
            check(back.track(main.id)?.sequencer == s.project.track(main.id)?.sequencer && back.track(kickID)?.drumLane == s.project.track(kickID)?.drumLane,
                  "R SEQ STACK: the sequencer and its lanes must survive save and open")
        } else { check(false, "R SEQ STACK: the project must encode and decode") }

        // An audio region's menu › Create Sequencer Stack: its sound becomes SEQ 2's row; the audio stays.
        if let audioRegion = s.project.track(audio.id)?.sortedRegions.first?.id {
            s.createSequencerStack(fromRegions: [audioRegion])
            let seq2 = s.project.tracks.first { $0.name == "SEQ 2" }
            check(seq2.map { s.project.sequencerRows($0.id).map(\.name) } == ["KICK 01"] && s.project.track(audio.id)?.regions.count == 2,
                  "R SEQ STACK: Create Sequencer Stack from an audio region must make a stack with its sound, keeping the audio")
        }

        // Flatten: the rows stay as plain tracks and the sequencer ends.
        s.flattenStack(main.id)
        check(s.project.track(main.id) == nil && s.project.track(kickID) != nil && !s.project.isSequencerRow(kickID),
              "R SEQ STACK: Flatten must end the sequencer and keep the sounds' tracks")
    }
}
