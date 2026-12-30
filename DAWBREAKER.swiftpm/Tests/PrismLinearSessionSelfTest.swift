// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: PRISM EQ sidechain and delay compensation in a real Session
//
// The SIDECHAIN menu's choices and undo, the engine's key wiring (the source's tap, the slot's
// feed, the listener rendering after its source), a deleted source reading as none, and LINEAR
// PHASE's latency reaching the slot and the mixer's delay compensation.

extension SelfTest {
    @MainActor static func prismSidechainSessionRegressions(_ check: (Bool, String) -> Void) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-SelfTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let engine = AudioEngine()
        let s = Session(engine: engine, store: ProjectStore(root: folder))
        let kick = Track(name: "Kick", kind: .audio)
        var bass = Track(name: "Bass", kind: .audio)
        guard let slot = try? bass.rack.add(typeID: PrismEQStock.descriptor.typeID) else {
            check(false, "R PRISM SIDECHAIN SESSION: PRISM must load into a track"); return
        }
        s.edit("Self-test sidechain") { $0.tracks.append(contentsOf: [kick, bass]) }
        guard let eq = engine.stockInstance(for: slot.instanceID) as? PrismEQInstance else {
            check(false, "R PRISM SIDECHAIN SESSION: the engine must make the EQ instance"); return
        }
        check(eq.instanceID == slot.instanceID, "R PRISM SIDECHAIN SESSION: the face knows its slot")
        let choices = s.sidechainChoices(instance: slot.instanceID).map(\.id)
        check(choices.contains(kick.id) && !choices.contains(bass.id), "R PRISM SIDECHAIN SESSION: any other track can key, never the slot's own")

        s.setSidechainSource(instance: slot.instanceID, kick.id)
        check(s.sidechainSource(instance: slot.instanceID) == kick.id && s.history.undoLabel == "Sidechain from Kick",
              "R PRISM SIDECHAIN SESSION: picking a source is one undo step")
        if let snap = engine.uiSnapshot, snap.tracks.count == 2 {
            let feed = snap.tracks[1].keyFeeds.compactMap { $0 }.first
            check(snap.tracks[0].keyTap != nil && feed?.sourceIndex == 0 && feed?.tap === snap.tracks[0].keyTap,
                  "R PRISM SIDECHAIN SESSION: the kick keeps a tap and the bass's EQ reads it")
            check(snap.lateTracks == [1] && !snap.parallelTracks.contains(1), "R PRISM SIDECHAIN SESSION: the bass renders after the kick")
        } else {
            check(false, "R PRISM SIDECHAIN SESSION: the engine must build a snapshot")
        }
        s.undo()
        check(s.sidechainSource(instance: slot.instanceID) == nil && (engine.uiSnapshot?.tracks[1].keyFeeds.compactMap { $0 }.isEmpty ?? false),
              "R PRISM SIDECHAIN SESSION: undo takes the key away")
        s.redo()
        check(s.sidechainSource(instance: slot.instanceID) == kick.id,
              "R PRISM SIDECHAIN SESSION: redo restores the track's key")
        // The device input as the key (Side Chain › Input): one undo step, never with a channel.
        s.setSidechainInput(instance: slot.instanceID, .left)
        let inputFeed = engine.uiSnapshot?.tracks[1].keyFeeds.compactMap { $0 }.first
        check(s.sidechainInput(instance: slot.instanceID) == .left && s.sidechainSource(instance: slot.instanceID) == nil
              && s.history.undoLabel == "Sidechain from Input 1" && inputFeed?.inputSide == 1 && inputFeed?.sourceIndex == -1
              && engine.uiSnapshot?.inputKey === inputFeed?.tap && engine.uiSnapshot?.lateTracks.isEmpty == true,
              "R PRISM SIDECHAIN SESSION: Input 1 keys the EQ from the device input")
        s.setSidechainSource(instance: slot.instanceID, kick.id)
        check(s.sidechainInput(instance: slot.instanceID) == nil && engine.uiSnapshot?.inputKey == nil,
              "R PRISM SIDECHAIN SESSION: picking a track lets go of the input")
        s.undo()
        check(s.sidechainInput(instance: slot.instanceID) == .left && s.sidechainSource(instance: slot.instanceID) == nil,
              "R PRISM SIDECHAIN SESSION: undo restores the input key")
        s.undo()
        check(s.sidechainSource(instance: slot.instanceID) == kick.id && s.sidechainInput(instance: slot.instanceID) == nil,
              "R PRISM SIDECHAIN SESSION: undo goes back to the track's key")
        if let data = try? JSONEncoder().encode(RackSlot(source: .internalModule(typeID: PrismEQStock.descriptor.typeID), parameters: [:], sidechainInput: .right)),
           let back = try? JSONDecoder().decode(RackSlot.self, from: data) {
            check(back.sidechainInput == .right, "R PRISM SIDECHAIN SESSION: the input key is saved with the song")
        } else { check(false, "R PRISM SIDECHAIN SESSION: a slot keyed from the input encodes") }
        s.edit("Self-test delete kick") { $0.tracks.removeAll { $0.id == kick.id }; $0.normalizeOutputs() }
        check(s.sidechainSource(instance: slot.instanceID) == nil
              && s.project.track(bass.id)?.rack.slot(withInstance: slot.instanceID)?.slot.sidechainSource == nil,
              "R PRISM SIDECHAIN SESSION: a deleted source reads as none")
        s.undo()

        // LINEAR PHASE: the slot reports its latency and the other track is delayed to match.
        eq.model.update(label: "EQ linear phase") { $0.linearPhase = true }
        let latency = PrismLinear.latency(resolution: 1, sampleRate: engine.sampleRate)
        check(eq.processor.latencySamples == latency, "R PRISM SIDECHAIN SESSION: LINEAR PHASE reports its latency (got \(eq.processor.latencySamples))")
        engine.apply(s.project)
        check(engine.compensationFrames == latency && engine.uiSnapshot?.tracks[0].compOutput?.delay == latency
              && engine.uiSnapshot?.tracks[1].compOutput == nil,
              "R PRISM SIDECHAIN SESSION: the kick waits \(latency) samples for the linear-phase bass (got \(engine.compensationFrames))")
        eq.model.update(label: "EQ zero latency") { $0.linearPhase = false }
        engine.apply(s.project)
        check(engine.compensationFrames == 0 && engine.uiSnapshot?.tracks[0].compOutput == nil,
              "R PRISM SIDECHAIN SESSION: back to ZERO LATENCY, nothing is delayed")

        // The same header picker drives real stock Audio FX, only when their detector exists.
        var destination = Track(name: "Keyed effects", kind: .audio)
        let supported = ["danger.studiocompressor", "danger.studionoisegate", "danger.studioexpander",
                         "danger.studiodeesser", "danger.studioenveloper", "danger.mangle", "danger.detonator"]
        var inserted: [RackSlot] = []
        for type in supported {
            if let fx = try? destination.rack.add(typeID: type) { inserted.append(fx) }
        }
        let noKey = try? destination.rack.add(typeID: "danger.studiomultipressor")
        let sourceInstrument = Track(name: "Instrument trigger", kind: .midi)
        let sourceBus = Track(name: "Bus trigger", kind: .bus)
        s.edit("Self-test stock sidechain") { project in
            project.tracks.append(contentsOf: [sourceInstrument, destination])
            project.buses.append(sourceBus)
        }
        check(inserted.count == supported.count, "R STOCK SIDECHAIN: requested effect IDs load")
        for fx in inserted {
            check(s.hasSidechainBarKey(fx.instanceID), "R STOCK SIDECHAIN: \(fx.source.displayName) advertises real receiver")
            let options = s.sidechainChoices(instance: fx.instanceID)
            check(options.contains { $0.id == sourceInstrument.id } && options.contains { $0.id == sourceBus.id }
                  && !options.contains { $0.id == destination.id }, "R STOCK SIDECHAIN: instrument/bus sources selectable")
            s.setSidechainSource(instance: fx.instanceID, sourceInstrument.id)
            let feed = engine.uiSnapshot?.tracks.first { $0.node.id == destination.id }?.keyFeeds.compactMap { $0 }
                .first { $0.sourceIndex == 2 }
            check(s.sidechainSource(instance: fx.instanceID) == sourceInstrument.id && feed != nil,
                  "R STOCK SIDECHAIN: picker writes actual graph feed")
            s.undo()
            check(s.sidechainSource(instance: fx.instanceID) == nil, "R STOCK SIDECHAIN: undo clears route")
            s.redo()
            check(s.sidechainSource(instance: fx.instanceID) == sourceInstrument.id, "R STOCK SIDECHAIN: redo restores route")
            s.setSidechainSource(instance: fx.instanceID, sourceBus.id)
            check(s.sidechainSource(instance: fx.instanceID) == sourceBus.id, "R STOCK SIDECHAIN: bus choice saved")
        }
        if let noKey { check(!s.hasSidechainBarKey(noKey.instanceID), "R STOCK SIDECHAIN: MULTIPRESSOR has no false selector") }
        else { check(false, "R STOCK SIDECHAIN: MULTIPRESSOR loads for negative capability check") }
        let instrumentState = InstrumentSlot(source: .internalModule(typeID: "danger.ms26"),
                                             sidechainSource: sourceInstrument.id, sidechainInput: nil)
        if let bytes = try? JSONEncoder().encode(instrumentState),
           let stored = try? JSONDecoder().decode(InstrumentSlot.self, from: bytes) {
            check(stored.sidechainSource == sourceInstrument.id, "R STOCK SIDECHAIN: instrument route persists")
            if var old = (try? JSONSerialization.jsonObject(with: bytes)) as? [String: Any] {
                old.removeValue(forKey: "sidechainSource"); old.removeValue(forKey: "sidechainInput")
                if let bytes = try? JSONSerialization.data(withJSONObject: old),
                   let loaded = try? JSONDecoder().decode(InstrumentSlot.self, from: bytes) {
                    check(loaded.sidechainSource == nil && loaded.sidechainInput == nil, "R STOCK SIDECHAIN: old instrument has no key")
                } else { check(false, "R STOCK SIDECHAIN: old instrument decodes") }
            }
        } else { check(false, "R STOCK SIDECHAIN: instrument route serializes") }
    }
}
