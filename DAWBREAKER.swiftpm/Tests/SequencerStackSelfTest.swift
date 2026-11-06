// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: sequencer stacks through a Session (Model/Session+Sequencer.swift)
//
// On a throw-away session with three short WAVs: sounds on the track headers open Create new
// track with…, sounds on the arrangement load audio (never a sequencer); Sequencer Stack makes
// a Summing Stack main with a step sequencer and one Quick Sampler track per sound, routed into the main;
// steps are notes in each row's region (one undo step each, a paint drag too); more sounds
// add rows with the same pattern region; the rate keeps step numbers; Scale Lock leaves rows
// alone; Flatten / delete end the sequencer cleanly. The pure step rules: R SEQ STEPS.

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
        check(rows.allSatisfy { $0.regions.count == 1 && $0.regions[0].looped && $0.regions[0].loopLengthBeats == 4 },
              "R SEQ STACK: every row must get a region looping the pattern")
        let routing = s.project.stackRouting()
        let mainIndex = s.project.tracks.firstIndex { $0.id == main.id } ?? -9
        check(rows.allSatisfy { r in routing.targets[s.project.tracks.firstIndex { $0.id == r.id } ?? 0] == mainIndex } && routing.targets[mainIndex] == -1,
              "R SEQ STACK: each sound must play into the stack's main, the main into the Stereo Out")
        check(s.selectedChannelID == main.id && s.editorOpen && s.project.sequencerMainID(for: rows[1].id) == main.id,
              "R SEQ STACK: the new stack must be selected with its Step Sequencer open")

        // Steps.
        let kickID = rows[0].id, snareID = rows[1].id
        s.setSequencerSteps(mainID: main.id, rowID: kickID, steps: [0, 8], on: true, velocity: 110)
        check(s.project.track(kickID)?.regions.first?.notes.map(\.startBeats).sorted() == [0, 2], "R SEQ STACK: lit steps must be notes in the row's region")
        s.setSequencerSteps(mainID: main.id, rowID: snareID, steps: [4], on: true, velocity: 100, live: true)
        s.setSequencerSteps(mainID: main.id, rowID: snareID, steps: [12], on: true, velocity: 100, live: true)
        s.commitSequencerGesture("Paint steps")
        check(s.project.track(snareID)?.regions.first?.notes.count == 2, "R SEQ STACK: a paint drag must light every step it crossed")
        s.undo()
        check(s.project.track(snareID)?.regions.first?.notes.isEmpty == true && s.project.track(kickID)?.regions.first?.notes.count == 2,
              "R SEQ STACK: a paint drag must be one undo step")
        s.setSequencerRate(mainID: main.id, .eighth)
        check(s.project.track(kickID)?.regions.first?.notes.map(\.startBeats).sorted() == [0, 4] && s.project.track(kickID)?.regions.first?.loopLengthBeats == 8,
              "R SEQ STACK: a new rate must keep the steps on their step numbers")
        s.undo()

        // Add to SEQ 1 (the header menu on a stack's track, or a drop on the Step Sequencer).
        s.headerDrop(DragPayload(kind: .sample, fileURL: hat), onTrack: snareID, at: .zero)
        check(s.sampleDropChoice?.trackID == snareID && s.project.sequencerMainID(for: snareID) == main.id,
              "R SEQ STACK: a sound on a stack's track header must ask, offering Add to the stack")
        s.sampleDropChoice = nil
        s.addSequencerRows(DragPayload(kind: .sample, fileURL: hat), to: main.id)
        rows = s.project.sequencerRows(main.id)
        check(rows.count == 3 && rows.last?.name == "HAT 03" && s.project.tracks.last?.id == rows.last?.id, "R SEQ STACK: Add to SEQ 1 must add a row at the stack's bottom")
        let template = rows[0].regions[0]
        check(rows[2].regions.count == 1 && rows[2].regions[0].startBeats == template.startBeats && rows[2].regions[0].lengthBeats == template.lengthBeats
              && rows[2].regions[0].notes.isEmpty, "R SEQ STACK: a new row's region must match the pattern's, empty")
        s.undo()
        check(s.project.sequencerRows(main.id).count == 2, "R SEQ STACK: adding rows must be one undo step")

        // Scale Lock leaves the rows' pads alone (E major has no C).
        s.setKey(root: 4, scaleID: "major", scaleLock: true)
        check(s.project.track(kickID)?.regions.first?.notes.allSatisfy { $0.pitch == 24 } == true && s.scaleLockMask(for: kickID) == 0 && s.scaleLockMask(for: other.id) != 0,
              "R SEQ STACK: Scale Lock must not move a sequencer row's notes")
        s.setKey(scaleLock: false)

        // Row note, clear, remove.
        s.setSequencerRowPitch(rowID: kickID, 36)
        check(s.project.track(kickID)?.stepPitch == 36 && s.project.track(kickID)?.regions.first?.notes.allSatisfy { $0.pitch == 36 } == true,
              "R SEQ STACK: a row's new note must carry its steps with it")
        s.clearSequencerPattern(mainID: main.id)
        check(s.project.track(kickID)?.regions.first?.notes.isEmpty == true, "R SEQ STACK: CLEAR must empty every row")
        s.removeSequencerRow(snareID)
        check(s.project.sequencerRows(main.id).map(\.id) == [kickID], "R SEQ STACK: Remove Row must delete just that row's track")

        // Save / load keeps the sequencer.
        if let data = try? JSONEncoder().encode(s.project), let back = try? JSONDecoder().decode(Project.self, from: data) {
            check(back.track(main.id)?.sequencer == s.project.track(main.id)?.sequencer && back.track(kickID)?.stepPitch == 36,
                  "R SEQ STACK: the sequencer and row notes must survive save and open")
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
