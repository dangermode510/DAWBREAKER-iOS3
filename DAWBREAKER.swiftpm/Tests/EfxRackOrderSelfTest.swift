// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: Route Effects Rack before Audio FX (Quick Track ••• menu)
//
// R EFX RACK FIRST: off (the default) the sound runs the Audio FX, then the Efx Rack; on, the
// Efx Rack first. Through a Session: the switch flips the chain the engine plays, is one undo
// step, is per track, survives a save, and the menu's checkmark reads the song each time.
// The click-free swap itself is measured on Linux by tools/rackorder/check.sh.

@MainActor extension SelfTest {
    static func efxRackOrderRegressions(_ check: (Bool, String) -> Void) {
        // The rule on a bare rack.
        var r = Rack()
        let off = r.processingOrder
        check(off == Array(Rack.slotCount..<Rack.totalSlots) + Array(Rack.efxRange), "R EFX RACK FIRST: off, the Audio FX play first, then the Efx Rack")
        r.efxRackFirst = true
        check(r.processingOrder == Array(Rack.efxRange) + Array(Rack.slotCount..<Rack.totalSlots), "R EFX RACK FIRST: on, the Efx Rack plays first, then the Audio FX")
        check(Set(r.processingOrder) == Set(off) && r.processingOrder.count == r.slots.count, "R EFX RACK FIRST: the swap keeps every slot, once")

        // Through a Session.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-EF-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder))
        let t = Track(name: "ORDER", kind: .audio), other = Track(name: "OTHER", kind: .audio)
        s.edit("Order tracks") { $0.tracks.append(contentsOf: [t, other]) }
        let prism = PluginSource.internalModule(typeID: PrismEQStock.descriptor.typeID)
        guard let module = EffectCatalog.all.first?.typeID,
              s.loadEffect(prism, channelID: t.id, into: nil) == nil,
              s.loadEffect(.internalModule(typeID: module), channelID: t.id, into: nil) == nil else {
            check(false, "R EFX RACK FIRST: an Audio FX and an Efx Rack module must load"); return
        }
        s.closeAllPluginWindows()
        func order() -> [UUID] {
            guard let rack = s.project.track(t.id)?.rack else { return [] }
            return rack.processingOrder.compactMap { rack.slots[$0]?.instanceID }
        }
        func played() -> [UUID] { s.engine.uiSnapshot?.allEntries.first { $0.node.id == t.id }?.loadedSlots.map(\.instanceID) ?? [] }
        let fx = s.project.track(t.id)?.rack.quickLoaded.first?.instanceID, bay = s.project.track(t.id)?.rack.efxLoaded.first?.instanceID
        check(fx != nil && bay != nil && order() == [fx, bay].compactMap { $0 }, "R EFX RACK FIRST: a new track plays its Audio FX before its Efx Rack")
        check(s.project.track(t.id)?.rack.efxRackFirst == false, "R EFX RACK FIRST: the menu item starts unchecked")

        s.setEfxRackFirst(channelID: t.id, true)
        check(s.project.track(t.id)?.rack.efxRackFirst == true, "R EFX RACK FIRST: checking the item turns it on (the checkmark reads this)")
        check(order() == [bay, fx].compactMap { $0 }, "R EFX RACK FIRST: checked, the Efx Rack plays before the Audio FX")
        check(played().isEmpty || played() == order(), "R EFX RACK FIRST: the engine plays the new order")
        check(s.project.track(other.id)?.rack.efxRackFirst == false, "R EFX RACK FIRST: only that track changes")

        // Saved with the song.
        if let data = try? JSONEncoder().encode(s.project), let back = try? JSONDecoder().decode(Project.self, from: data) {
            check(back.track(t.id)?.rack.efxRackFirst == true && back.track(other.id)?.rack.efxRackFirst == false, "R EFX RACK FIRST: the choice is saved with the song")
        } else { check(false, "R EFX RACK FIRST: the song must encode and decode") }
        // A song saved before the switch existed opens with it off.
        if let data = try? JSONEncoder().encode(Rack()), var json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            json["efxRackFirst"] = nil
            let old = (try? JSONSerialization.data(withJSONObject: json)).flatMap { try? JSONDecoder().decode(Rack.self, from: $0) }
            check(old?.efxRackFirst == false && old?.slots.count == Rack.totalSlots, "R EFX RACK FIRST: an older song opens with the Efx Rack after the Audio FX")
        }

        s.undo()
        check(s.project.track(t.id)?.rack.efxRackFirst == false && order() == [fx, bay].compactMap { $0 }, "R EFX RACK FIRST: one undo puts the order back")
        check(played().isEmpty || played() == order(), "R EFX RACK FIRST: the engine plays the order undo put back")
        s.redo()
        check(order() == [bay, fx].compactMap { $0 }, "R EFX RACK FIRST: redo swaps it again")
        s.setEfxRackFirst(channelID: t.id, false)
        check(s.project.track(t.id)?.rack.efxRackFirst == false && order() == [fx, bay].compactMap { $0 }, "R EFX RACK FIRST: unchecking it puts the Efx Rack back after the Audio FX")
    }
}
