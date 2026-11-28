// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: Route Effects Rack before Audio FX and independent rack power

@MainActor extension SelfTest {
    static func efxRackOrderRegressions(_ check: (Bool, String) -> Void) {
        var rack = Rack()
        check(rack.chainBypassed, "R RACK POWER: new racks default OFF")
        check(!rack.hasSeries500, "R OPTIONAL RACK: new tracks do not have an installed rack")
        var emptyInstalled = Rack(); emptyInstalled.series500Installed = true
        if let data = try? JSONEncoder().encode(emptyInstalled), let decoded = try? JSONDecoder().decode(Rack.self, from: data) {
            check(decoded.hasSeries500 && decoded.chainBypassed && decoded.efxLoaded.isEmpty, "R OPTIONAL RACK: empty explicitly installed rack survives save without a processor")
        } else { check(false, "R OPTIONAL RACK: empty installed rack round trip") }
        for kind in [TrackKind.audio, .midi, .bus, .master] {
            check(Track(name: "NEW", kind: kind).rack.chainBypassed, "R RACK POWER: every new channel starts OFF")
        }
        if let legacyEmpty = try? JSONDecoder().decode(Rack.self, from: Data("{}".utf8)) {
            check(legacyEmpty.chainBypassed, "R RACK POWER: empty legacy racks default OFF")
        } else { check(false, "R RACK POWER: legacy empty rack decodes") }
        var enabled = Rack(); enabled.chainBypassed = false
        if let data = try? JSONEncoder().encode(enabled), let back = try? JSONDecoder().decode(Rack.self, from: data) {
            check(!back.chainBypassed, "R RACK POWER: explicitly saved ON survives reopening")
        } else { check(false, "R RACK POWER: enabled rack round trip") }
        let expected = Array(Rack.slotCount..<Rack.totalSlots) + Array(Rack.efxRange)
        check(rack.processingOrder == expected, "R RACK ROUTING: Audio FX precede the rack by default")
        rack.efxRackFirst = true
        let flipped = Array(Rack.efxRange) + Array(Rack.slotCount..<Rack.totalSlots)
        check(rack.processingOrder == flipped, "R RACK ROUTING: Route Effects Rack before Audio FX puts the bays first")
        rack.chainBypassed = true
        check((0..<Rack.slotCount).allSatisfy { rack.bypassesSlot(at: $0) },
              "R RACK POWER: OFF bypasses every 500-series bay")
        check((Rack.slotCount..<Rack.totalSlots).allSatisfy { !rack.bypassesSlot(at: $0) },
              "R RACK POWER: OFF leaves all ordinary Audio FX on")
        if let data = try? JSONEncoder().encode(rack), let back = try? JSONDecoder().decode(Rack.self, from: data) {
            check(back.chainBypassed && back.efxRackFirst && back.processingOrder == flipped,
                  "R RACK POWER: OFF and the rack order survive save")
        } else { check(false, "R RACK ROUTING: rack project must encode and decode") }

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-RACK-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let session = Session(engine: AudioEngine(), store: ProjectStore(root: folder))
        let track = Track(name: "RACK", kind: .audio)
        session.edit("Add track") { $0.tracks.append(track) }
        let externalZone = PluginSource.internalModule(typeID: PrismEQStock.descriptor.typeID)
        guard let module = EffectCatalog.all.first?.typeID,
              session.loadEffect(externalZone, channelID: track.id, into: nil) == nil,
              session.loadEffect(.internalModule(typeID: module), channelID: track.id, into: nil) == nil else {
            check(false, "R RACK ROUTING: both effect zones load"); return
        }
        let loaded = session.project.track(track.id)!.rack
        check(loaded.hasSeries500, "R OPTIONAL RACK: loaded modules automatically expose their rack")
        check(loaded.chainBypassed && loaded.efxLoaded.first?.bypassed == true,
              "R RACK POWER: a newly loaded 500-series module and rack both start OFF")
        check(loaded.quickLoaded.first?.bypassed == false,
              "R RACK POWER: newly loaded ordinary Audio FX remain ON")
        if let encoded = try? JSONEncoder().encode(loaded),
           var legacy = (try? JSONSerialization.jsonObject(with: encoded)) as? [String: Any] {
            legacy.removeValue(forKey: "chainBypassed")
            if let data = try? JSONSerialization.data(withJSONObject: legacy),
               let back = try? JSONDecoder().decode(Rack.self, from: data) {
                check(!back.chainBypassed, "R RACK POWER: populated legacy rack without power retains original ON behavior")
            } else { check(false, "R RACK POWER: populated legacy rack decodes") }
        } else { check(false, "R RACK POWER: loaded rack encodes") }
        let quick = loaded.quickLoaded.first?.instanceID, bay = loaded.efxLoaded.first?.instanceID
        let order = loaded.processingOrder.compactMap { loaded.slots[$0]?.instanceID }
        check(quick != nil && bay != nil && order == [quick, bay].compactMap { $0 },
              "R RACK ROUTING: Audio FX plays before rack bays on a real track")
        session.setEfxRackFirst(channelID: track.id, true)
        if let r = session.project.track(track.id)?.rack {
            check(r.processingOrder.compactMap { r.slots[$0]?.instanceID } == [bay, quick].compactMap { $0 },
                  "R RACK ROUTING: the switch plays the rack bay before the Audio FX, same plug-ins")
        }
        session.undo()
        check(session.project.track(track.id)?.rack.efxRackFirst == false, "R RACK ROUTING: the switch is one undo")
        session.setChainBypass(channelID: track.id, false)
        check(session.project.track(track.id)?.rack.efxLoaded.first?.bypassed == true,
              "R RACK POWER: turning the rack ON does not activate individual modules")
        session.setChainBypass(channelID: track.id, true)
        if let off = session.project.track(track.id)?.rack {
            check(off.chainBypassed && off.bypassesSlot(at: 0) && !off.bypassesSlot(at: Rack.slotCount),
                  "R RACK POWER: switching OFF affects rack only")
        } else { check(false, "R RACK POWER: track persists after switch") }
        session.undo()
        check(session.project.track(track.id)?.rack.chainBypassed == false,
              "R RACK POWER: switching OFF is undoable")
    }
}
