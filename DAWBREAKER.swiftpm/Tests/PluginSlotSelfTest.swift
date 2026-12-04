// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: the mixer strips' plug-in slots (Model/PluginSlotRules.swift, UI/MixerPluginSlots.swift)
//
// R MIXER SLOTS: the chain order rule (a move packs the loaded slots, other zones untouched),
// the uniform rows and heights that keep strips lined up, the hold-and-drag landing place,
// then through a Session: Audio FX and MIDI FX moves (one undo step each, instance IDs kept,
// the engine told), Replace in place, a 500-series pick going to the Efx Rack, and the rows a
// mixer of tracks, a bus and a Folder Stack main gets.

@MainActor extension SelfTest {
    static func pluginSlotRegressions(_ check: (Bool, String) -> Void) {
        pluginSlotRuleRegressions(check)
        pluginSlotSessionRegressions(check)
        efxRackOrderRegressions(check)
    }

    static func pluginSlotRuleRegressions(_ check: (Bool, String) -> Void) {
        // Order: loaded entries only, packed to the front of the range.
        let slots: [String?] = ["x", nil, "a", nil, "b", "c", nil]
        let moved = PluginChainOrder.moved(slots, range: 1..<7, from: 0, to: 2)
        check(moved == ["x", "b", "c", "a", nil, nil, nil], "R MIXER SLOTS: a move must re-order the loaded slots and pack them (got \(String(describing: moved)))")
        check(PluginChainOrder.moved(slots, range: 1..<7, from: 2, to: 0) == ["x", "c", "a", "b", nil, nil, nil], "R MIXER SLOTS: moving the last slot to the top")
        check(PluginChainOrder.moved(slots, range: 1..<7, from: 3, to: 0) == nil && PluginChainOrder.moved(slots, range: 1..<7, from: 0, to: 3) == nil,
              "R MIXER SLOTS: a move past the loaded slots must be refused")
        check(PluginChainOrder.moved(slots, range: 1..<9, from: 0, to: 1) == nil, "R MIXER SLOTS: a range outside the slots must be refused")
        check(PluginChainOrder.moved(slots, range: 1..<7, from: 1, to: 1) == ["x", "a", "b", "c", nil, nil, nil], "R MIXER SLOTS: a no-move only packs")

        // Rows: the most any strip needs + the + row; no MIDI section without a MIDI strip.
        let rows = PluginSlotRows.uniform([.init(midiLoaded: 2, audioLoaded: 0), .init(midiLoaded: nil, audioLoaded: 5), .init(midiLoaded: 0, audioLoaded: 1)])
        check(rows == PluginSlotRows(midi: 3, audio: 6), "R MIXER SLOTS: every strip gets the largest section + the + row (got \(rows))")
        check(PluginSlotRows.uniform([.init(midiLoaded: nil, audioLoaded: 0)]) == PluginSlotRows(midi: nil, audio: 1), "R MIXER SLOTS: returns only: no MIDI FX section")
        check(PluginSlotRows.uniform([]) == PluginSlotRows(midi: nil, audio: 1), "R MIXER SLOTS: an empty mixer still has the + Audio FX row")
        check(PluginSlotRows.uniform([.init(midiLoaded: 8, audioLoaded: 8)]) == PluginSlotRows(midi: 9, audio: 9), "R MIXER SLOTS: a filled initial chain keeps its add row")
        let c = PluginSlotMetrics.standard
        check(c.sectionHeight(rows: 1) == 40 && c.sectionHeight(rows: 3) == 108, "R MIXER SLOTS: section heights (rows, gaps, padding)")
        check(c.totalHeight(PluginSlotRows(midi: 1, audio: 1)) == 40 + 8 + 40 + 8 + 40, "R MIXER SLOTS: MIDI FX box, instrument row and Audio FX box add up")
        check(c.totalHeight(PluginSlotRows(midi: nil, audio: 2)) == 74, "R MIXER SLOTS: Audio FX box height")

        // Hold-and-drag: the place a slot lands.
        let ids = [UUID(), UUID(), UUID()]
        if let plan = PluginSlotReorder.plan(ids: ids, pitch: 22, moving: 0) {
            check(PluginSlotDrop.movedPosition(from: 0, insertAt: PluginSlotReorder.insertion(plan, before: plan.before(22 * 1.6))) == 1, "R MIXER SLOTS: dragged down past one slot lands second")
            check(PluginSlotDrop.movedPosition(from: 0, insertAt: PluginSlotReorder.insertion(plan, before: plan.before(22 * 5))) == 2, "R MIXER SLOTS: dragged past the end lands last")
            check(plan.isNoMove(22 * 0.3), "R MIXER SLOTS: a small drag is no move")
            check(plan.offsets(22 * 1.6)[ids[1]] == -22, "R MIXER SLOTS: the slot passed slides up to make room")
        } else { check(false, "R MIXER SLOTS: a slot drag needs a plan") }
        if let plan = PluginSlotReorder.plan(ids: ids, pitch: 22, moving: 2) {
            check(PluginSlotDrop.movedPosition(from: 2, insertAt: PluginSlotReorder.insertion(plan, before: plan.before(-22 * 2))) == 0, "R MIXER SLOTS: dragged up to the top lands first")
        } else { check(false, "R MIXER SLOTS: a slot drag needs a plan (last slot)") }
        check(PluginSlotReorder.plan(ids: ids, pitch: 22, moving: 3) == nil, "R MIXER SLOTS: no plan for a slot that isn't there")
        quickCardReorderRegressions(check)
    }

    /// R QUICK TRACK REORDER: a Quick Track card dragged by its header lands where it was let go
    /// (cards of different widths, the record mark riding with its MIDI FX), and that place is the
    /// chain position the move puts the plug-in at.
    static func quickCardReorderRegressions(_ check: (Bool, String) -> Void) {
        check(QuickCardMetrics.width(controls: 0) == 170 && QuickCardMetrics.width(controls: 3) == 186,
              "R QUICK TRACK REORDER: a card is 170 pt, or as wide as its knobs need")
        check(QuickCardMetrics.pitch(controls: 3) == 198 && QuickCardMetrics.pitch(controls: 3, recordMark: true) == 220,
              "R QUICK TRACK REORDER: a card's room in the row includes its gap and its record mark")
        for from in 0..<4 { for landing in 0..<4 {
            let at = PluginSlotDrop.insertAt(from: from, landing: landing)
            check(PluginSlotDrop.movedPosition(from: from, insertAt: at) == (landing == from ? nil : landing),
                  "R QUICK TRACK REORDER: landing \(landing) from \(from) must move the plug-in to \(landing)")
        } }
        let cards = [UUID(), UUID(), UUID()]
        let widths = [QuickCardMetrics.pitch(controls: 3), QuickCardMetrics.pitch(controls: 0), QuickCardMetrics.pitch(controls: 3)]
        if let plan = RackUnitReorder.plan(ids: cards, widths: widths, moving: 0) {
            check(plan.isNoMove(20), "R QUICK TRACK REORDER: a short drag leaves the card in place")
            check(RackUnitReorder.landing(plan, before: plan.before(130)) == 1, "R QUICK TRACK REORDER: dragged past the next card's middle lands second")
            check(RackUnitReorder.landing(plan, before: plan.before(10_000)) == 2, "R QUICK TRACK REORDER: dragged past the end lands last")
            check(plan.offsets(130)[cards[1]] == -widths[0], "R QUICK TRACK REORDER: the card passed slides over by the dragged card's room")
        } else { check(false, "R QUICK TRACK REORDER: a card drag needs a plan") }
        if let plan = RackUnitReorder.plan(ids: cards, widths: widths, moving: 2) {
            check(RackUnitReorder.landing(plan, before: plan.before(-10_000)) == 0, "R QUICK TRACK REORDER: dragged to the front lands first")
        } else { check(false, "R QUICK TRACK REORDER: a card drag needs a plan (last card)") }
        // The hold-and-drag: the section folds to tiles, the dragged one stays under the finger.
        for k in 0..<3 {
            if let f = QuickCardMetrics.fold(controls: [3, 0, 3], marks: [false, true, false], moving: k) {
                let tiles = [false, true, false].map { QuickCardMetrics.tilePitch(recordMark: $0) }
                check(f.width == widths.reduce(0, +) + QuickCardMetrics.recordMark + QuickCardMetrics.spacing - QuickCardMetrics.spacing
                      && f.pad >= 0 && f.pad + tiles.reduce(0, +) - QuickCardMetrics.spacing <= f.width + 0.001,
                      "R QUICK TRACK REORDER: folded tiles fit in the section's open width (the row never jumps)")
                check(abs(f.shift) < 0.001, "R QUICK TRACK REORDER: the dragged tile \(k) folds under the finger")
            } else { check(false, "R QUICK TRACK REORDER: a fold for card \(k)") }
        }
        check(QuickCardMetrics.fold(controls: [3], marks: [false], moving: 1) == nil, "R QUICK TRACK REORDER: no fold for a missing card")
        check(QuickCardMetrics.hold > 0 && QuickCardMetrics.hold < 0.5, "R QUICK TRACK REORDER: a header is held before it drags, and moves before the menu opens")
    }

    static func pluginSlotSessionRegressions(_ check: (Bool, String) -> Void) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-MS-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder))
        let t = Track(name: "SLOTS", kind: .midi)
        s.edit("MS track") { $0.tracks.append(t) }
        let prism = PluginSource.internalModule(typeID: PrismEQStock.descriptor.typeID)
        let down = PluginSource.internalModule(typeID: DownshiftProcessor.stockTypeID)
        guard s.loadEffect(prism, channelID: t.id, into: nil) == nil, s.loadEffect(down, channelID: t.id, into: nil) == nil,
              s.loadEffect(prism, channelID: t.id, into: nil) == nil else {
            check(false, "R MIXER SLOTS: three Audio FX must load"); return
        }
        s.closeAllPluginWindows()
        func audioIDs() -> [UUID] { s.project.track(t.id)?.rack.quickLoaded.map(\.instanceID) ?? [] }
        let before = audioIDs()
        check(before.count == 3, "R MIXER SLOTS: the strip lists three Audio FX slots")
        s.moveAudioFX(channelID: t.id, from: 0, to: 2)
        let after = audioIDs()
        check(before.count == 3 && after == [before[test: 1], before[test: 2], before[test: 0]].compactMap { $0 }, "R MIXER SLOTS: dragging the first Audio FX to the bottom moves it there")
        check(s.project.track(t.id)?.rack.loadedIndices(in: .quick) == [Rack.slotCount, Rack.slotCount + 1, Rack.slotCount + 2],
              "R MIXER SLOTS: the moved chain is packed (the slots are the chain order)")
        // The engine's chain: Audio FX in slot order, then the Efx Rack (Rack.processingOrder).
        let played = s.engine.uiSnapshot?.allEntries.first { $0.node.id == t.id }?.loadedSlots.map(\.instanceID) ?? []
        let rack = s.project.track(t.id)?.rack ?? Rack()
        let wanted = rack.processingOrder.compactMap { rack.slots[$0]?.instanceID }
        check(played.isEmpty || played == wanted, "R MIXER SLOTS: the engine must play the new order")
        s.undo()
        check(audioIDs() == before, "R MIXER SLOTS: a slot move must be one undo step")
        // Quick Track: the first card's header dragged to land last moves the plug-in last in the chain.
        s.dropPluginSlot(.audioFX, from: t.id, position: 0,
                         at: PluginSlotDrop.Spot(track: t.id, section: .audioFX, position: PluginSlotDrop.insertAt(from: 0, landing: 2)), copy: false)
        check(audioIDs() == after, "R QUICK TRACK REORDER: a card dragged to the end moves its plug-in to the end of the chain")
        s.undo()
        check(audioIDs() == before, "R QUICK TRACK REORDER: a card move is one undo step")
        s.redo()
        // A gap (a removed plug-in) never counts as a place.
        s.removeEffect(channelID: t.id, at: Rack.slotCount)
        let gapped = audioIDs()
        s.moveAudioFX(channelID: t.id, from: 1, to: 0)
        check(gapped.count == 2 && audioIDs() == [gapped[test: 1], gapped[test: 0]].compactMap { $0 } && s.project.track(t.id)?.rack.loadedIndices(in: .quick) == [Rack.slotCount, Rack.slotCount + 1],
              "R MIXER SLOTS: slots count loaded plug-ins only, never a gap")
        // Replace keeps the place.
        let firstIndex = s.project.track(t.id)?.rack.loadedIndices(in: .quick).first ?? Rack.slotCount
        s.replaceAudioFX(channelID: t.id, at: firstIndex, with: down)
        s.closeAllPluginWindows()
        check(s.project.track(t.id)?.rack.slots[firstIndex]?.source == down && audioIDs().count == 2, "R MIXER SLOTS: Replace… swaps the plug-in in its own slot")
        // Quick Track Replace…: bypass kept, Commit Through follows, one undo step.
        s.setBypass(channelID: t.id, at: firstIndex, true)
        if let commit = s.project.track(t.id)?.rack.slots[firstIndex]?.instanceID { s.setFreezeThrough(t.id, instance: commit) }
        let beforeSwap = audioIDs()
        s.replaceAudioFX(channelID: t.id, at: firstIndex, with: prism)
        s.closeAllPluginWindows()
        let swapped = s.project.track(t.id)?.rack.slots[firstIndex]
        check(swapped?.source == prism && swapped?.bypassed == true, "R QUICK TRACK REPLACE: an Audio FX swapped in keeps the old one's bypass")
        check(swapped != nil && s.project.track(t.id)?.freezeThrough == swapped?.instanceID, "R QUICK TRACK REPLACE: Commit Through moves to the new plug-in")
        s.undo()
        check(audioIDs() == beforeSwap && s.project.track(t.id)?.rack.slots[firstIndex]?.source == down, "R QUICK TRACK REPLACE: an Audio FX swap is one undo step")
        s.setBypass(channelID: t.id, at: firstIndex, false)
        // A 500-series pick goes to the Efx Rack, never into an Audio FX slot.
        let trim = PluginSource.internalModule(typeID: EffectCatalog.all[0].typeID)
        s.replaceAudioFX(channelID: t.id, at: firstIndex, with: trim)
        check(s.project.track(t.id)?.rack.slots[firstIndex]?.source == down && s.project.track(t.id)?.rack.quickLoaded.last?.source.internalTypeID == Series500Stock.typeID,
              "R MIXER SLOTS: a module pick adds an independent native rack")

        // MIDI FX.
        let m0 = PluginSource.internalModule(typeID: MidiEffectCatalog.all[0].typeID)
        let m1 = PluginSource.internalModule(typeID: MidiEffectCatalog.all[1].typeID)
        _ = s.loadMidiEffect(m0, channelID: t.id, into: nil)
        _ = s.loadMidiEffect(m1, channelID: t.id, into: nil)
        let midiBefore = s.project.track(t.id)?.midiRack.loaded.map(\.instanceID) ?? []
        s.moveMidiFX(channelID: t.id, from: 1, to: 0)
        check(s.project.track(t.id)?.midiRack.loaded.map(\.instanceID) == midiBefore.reversed(), "R MIXER SLOTS: a MIDI FX slot moves up its chain")
        s.undo()
        check(s.project.track(t.id)?.midiRack.loaded.map(\.instanceID) == midiBefore, "R MIXER SLOTS: a MIDI FX move is one undo step")
        s.replaceMidiFX(channelID: t.id, at: 0, with: m1)
        check(s.project.track(t.id)?.midiRack.slots[0]?.source == m1 && s.project.track(t.id)?.midiRack.loadedCount == 2, "R MIXER SLOTS: Replace… on a MIDI FX slot keeps its place")
        s.setMidiBypass(channelID: t.id, at: 0, true)
        s.replaceMidiFX(channelID: t.id, at: 0, with: m0)
        check(s.project.track(t.id)?.midiRack.slots[0]?.source == m0 && s.project.track(t.id)?.midiRack.slots[0]?.bypassed == true,
              "R QUICK TRACK REPLACE: a MIDI FX swapped in keeps the old one's bypass")
        s.undo()
        check(s.project.track(t.id)?.midiRack.slots[0]?.source == m1, "R QUICK TRACK REPLACE: a MIDI FX swap is one undo step")
        // The instrument: power key and output level kept, one undo step.
        let inst = StockCatalog.entries(.instrument).prefix(2).map(\.source)
        if inst.count == 2 {
            s.setInstrument(inst[0], channelID: t.id)
            s.edit("MS level") { p in p.update(t.id) { $0.instrument?.volumeDecibels = -6 } }
            s.setInstrumentBypass(channelID: t.id, true)
            s.replaceInstrument(channelID: t.id, with: inst[1])
            let now = s.project.track(t.id)?.instrument
            check(now?.source == inst[1] && now?.bypassed == true && now?.volumeDecibels == -6,
                  "R QUICK TRACK REPLACE: a new instrument keeps the old one's power key and level")
            s.undo()
            check(s.project.track(t.id)?.instrument?.source == inst[0], "R QUICK TRACK REPLACE: an instrument swap is one undo step")
            s.setInstrument(nil, channelID: t.id)
        } else { check(false, "R QUICK TRACK REPLACE: two stock instruments to swap") }

        // Rows over a mixer: tracks with MIDI FX, a return (no MIDI section of its own), a Folder Stack main (skipped).
        var folderMain = Track(name: "FOLDER", kind: .bus)
        folderMain.stackKind = .folder
        let bus = Track(name: "AUX", kind: .bus)
        s.edit("MS more") { p in p.tracks.append(folderMain); p.buses.append(bus) }
        let rows = s.pluginSlotRows(for: [t.id, folderMain.id, bus.id])
        check(rows == PluginSlotRows(midi: 3, audio: 4), "R MIXER SLOTS: a mixer's rows come from its busiest strip (got \(rows))")
        check(s.pluginSlotRows(for: [bus.id]).midi == nil, "R MIXER SLOTS: returns alone show no MIDI FX section")
    }
}
