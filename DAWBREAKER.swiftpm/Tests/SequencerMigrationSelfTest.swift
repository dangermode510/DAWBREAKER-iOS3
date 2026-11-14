// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: songs saved with the old built-in drum machine, R OLD DRUMS
//
// Model/SequencerMigration.swift: each track that used it opens as a Step Sequencer stack with
// the same kit and pattern; ONE-SHOT clips split onto the lanes by pad, LOOP clips become the
// pattern looped over the clip; an unknown kit leaves an empty Instrument slot and the clips.
// The old Step Sequencer MIDI FX ("danger.stepseq", removed 2026-11-06) still opens empty.

enum SequencerMigrationSelfTest {
    static func song(kitID: String, preset: String?, playMode: Int?, notes: [Int], length: Double = 4) -> Project {
        var p = Project.new(name: "OldDrums")
        var t = Track(name: "DRUMS", kind: .midi)
        var state: [String: Any] = ["kitID": kitID, "values": ["volume": 0.8], "bpm": 140, "version": 4]
        if let preset { state["presetName"] = preset }
        if let playMode { state["playMode"] = playMode }
        var slot = InstrumentSlot(source: .internalModule(typeID: SequencerMigration.oldTypeID))
        slot.auState = try? JSONSerialization.data(withJSONObject: state)
        t.instrument = slot
        t.midiRack.slots[0] = MidiSlot(source: .internalModule(typeID: "danger.stepseq"))
        t.faderDecibels = -4
        var r = Region(kind: .midi, name: "Beat", startBeats: 8, lengthBeats: length)
        r.notes = notes.enumerated().map { i, pitch in MidiNote(pitch: pitch, startBeats: Double(i) * 0.5, lengthBeats: 0.25, velocity: 100) }
        t.regions = [r]
        p.tracks = [t, Track(name: "BASS", kind: .midi)]
        return p
    }

    static func run(_ check: (Bool, String) -> Void) {
        guard let kit = DrumKitLibrary.kits.first(where: { k in Set(k.sounds.map(\.pad)).isSuperset(of: [0, 1, 6]) }),
              let pattern = DrumKitLibrary.patterns.first(where: { $0.lanes["k"] != nil && $0.lanes["s"] != nil }) else {
            check(false, "R OLD DRUMS: the sequencer's kits and patterns must load"); return
        }
        let lanesIn = kit.sounds.count

        // ONE-SHOT: kick (C1), snare (C#1) and the 808 a fifth up (G3) go to their lanes.
        let oneShot = song(kitID: kit.id, preset: "BK " + pattern.name, playMode: 0, notes: [36, 37, 67])
        guard let opened = try? ProjectStore.migrate(oneShot) else { check(false, "R OLD DRUMS: an old song must open"); return }
        guard let main = opened.tracks.first, main.id == oneShot.tracks[0].id else { check(false, "R OLD DRUMS: the track keeps its place"); return }
        let lanes = opened.sequencerRows(main.id)
        check(main.kind == .bus && main.stackKind == .summing && main.sequencer?.kitID == kit.id && main.instrument == nil,
              "R OLD DRUMS: the drum machine track must become a Step Sequencer main with the same kit")
        check(main.name == "DRUMS" && main.faderDecibels == -4 && main.regions.isEmpty && main.midiRack.slots.allSatisfy { $0 == nil },
              "R OLD DRUMS: the main keeps its name and fader; its clips move to the lanes; the old STEP SEQUENCER MIDI FX is dropped")
        check(main.sequencer?.patternName == pattern.name, "R OLD DRUMS: the saved pattern preset (with or without a BK prefix) must load")
        check(lanes.count == lanesIn && opened.tracks.count == lanesIn + 2 && opened.tracks.last?.name == "BASS",
              "R OLD DRUMS: one lane per kit sound, right under the main; other tracks untouched")
        func lane(_ pad: DrumPad) -> Track? { lanes.first { $0.seqLane?.pad == pad } }
        let kick = lane(.kick), snare = lane(.snare), bass = lane(.bass808)
        check(kick.map { !Project.lanePattern($0, settings: main.sequencer!).isEmpty } == true,
              "R OLD DRUMS: the pattern's kick part must be the kick lane's steps")
        check(kick?.regions.count == 1 && kick?.regions.first?.notes.map(\.pitch) == [kick.map(Session.laneRoot) ?? -1]
              && kick?.regions.first?.startBeats == 8 && kick?.seqLane?.overrides == false && kick?.seqLane?.clipIDs == kick?.regions.map(\.id),
              "R OLD DRUMS: a ONE-SHOT kick note must land on the kick lane at its root, at the clip's place, the lane handed over (the arrangement has it)")
        check(snare?.regions.first?.notes.count == 1 && snare?.regions.first?.notes.first?.startBeats == 0.5,
              "R OLD DRUMS: the snare note keeps its time")
        check(bass?.regions.first?.notes.first?.pitch == (bass.map(Session.laneRoot) ?? -100) + 7,
              "R OLD DRUMS: an 808 key plays the 808 lane at its pitch")
        check(lanes.filter { $0.regions.isEmpty }.allSatisfy { $0.seqLane?.isOn == true },
              "R OLD DRUMS: lanes without clips stay on")

        // LOOP (the default): the clip becomes the pattern looped over its span.
        let loop = song(kitID: kit.id, preset: pattern.name, playMode: nil, notes: [36], length: 16)
        if let back = try? ProjectStore.migrate(loop), let m = back.tracks.first {
            let k = back.sequencerRows(m.id).first { $0.seqLane?.pad == .kick }
            let clip = k?.regions.first
            check(clip?.startBeats == 8 && clip?.lengthBeats == 16 && clip?.looped == true
                  && clip?.loopLengthBeats == m.sequencer?.patternLengthBeats && clip?.notes.isEmpty == false && k?.seqLane?.overrides == false,
                  "R OLD DRUMS: a LOOP clip must become the pattern looped over the clip on each lane")
        } else { check(false, "R OLD DRUMS: an old LOOP song must open") }

        // A kit the sequencer doesn't have: an empty Instrument slot, the clips stay.
        let lost = song(kitID: "no-such-kit", preset: nil, playMode: 0, notes: [36])
        if let back = try? ProjectStore.migrate(lost), let t = back.tracks.first {
            check(t.kind == .midi && t.instrument == nil && t.regions.count == 1 && t.regions[0].notes.count == 1 && t.sequencer == nil
                  && t.midiRack.slots[0] == nil && back.tracks.count == 2,
                  "R OLD DRUMS: an unknown kit leaves the track with an empty Instrument slot and its clips")
        } else { check(false, "R OLD DRUMS: an old song with an unknown kit must open") }

        // Opening twice changes nothing more.
        if let twice = try? ProjectStore.migrate(opened) {
            check(twice.tracks.count == opened.tracks.count && twice.tracks.map(\.id) == opened.tracks.map(\.id),
                  "R OLD DRUMS: a song already brought over opens the same")
        }

        // The app's AUv3 means the same thing.
        let appAU = BuiltInAppsSelfTest.au("aumu/brbs/Tdgr", "BreaKing", "Tab Danger")
        check(BuiltInApps.isAppAUv3(appAU) && BuiltInApps.builtIn(PluginSource.auv3(appAU)) == PluginSource.internalModule(typeID: SequencerMigration.oldTypeID),
              "R OLD DRUMS: the app's AUv3 is never listed; a song that used it opens the same way")
        check(StockCatalog.descriptor(for: SequencerMigration.oldTypeID) == nil && !ProjectStore.isAvailable(SequencerMigration.oldTypeID),
              "R OLD DRUMS: no drum machine instrument is built in")
    }
}
