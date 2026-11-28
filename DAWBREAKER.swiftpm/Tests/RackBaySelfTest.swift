// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: 500 RACK units stay in their bays; the header module menu swaps in place
//
// R RACK BAYS: adding a module (into a tapped bay, or from elsewhere into the first empty bay;
// Red Clip into the last empty bay) never moves a module already in the rack. The unit header's
// module menu (UI/RackDrawerView.swift ModuleFrame.moduleMenu) lists DANGER AUDIO first, then
// the category folders in the rack's order, every module; a pick swaps the module in its own
// bay with IN and Dry / Wet kept, Commit Through following, in one undo step.
// Linux check: tools/rackbays/check.sh.

@MainActor extension SelfTest {
    static func rackBayRegressions(_ check: (Bool, String) -> Void) {
        let a = PluginSource.internalModule(typeID: EffectCatalog.all[0].typeID)
        let b = PluginSource.internalModule(typeID: EffectCatalog.all[1].typeID)
        let clip = PluginSource.internalModule(typeID: RedClipStock.descriptor.typeID)

        // Pure rack: Red Clip lands in the last empty bay, and nothing added later moves it.
        var rack = Rack()
        _ = try? rack.load(a, into: 0)
        _ = try? rack.load(a, into: 3)
        _ = try? rack.add(clip)
        check(rack.efxLoaded.count == 3 && rack.efxLoaded.allSatisfy { $0.bypassed },
              "R RACK POWER: direct load, add and Red Clip all default OFF")
        rack.chainBypassed = false
        let held = (0..<Rack.slotCount).map { rack.slots[$0]?.instanceID }
        check(rack.slots[Rack.slotCount - 1]?.source == clip, "R RACK BAYS: Red Clip added from elsewhere fills the last empty bay")
        _ = try? rack.add(b)
        check(rack.slots[1]?.bypassed == true, "R RACK POWER: new module in an enabled rack still defaults OFF")
        check(rack.slots[1]?.source == b, "R RACK BAYS: a module added from elsewhere fills the first empty bay")
        let kept = (0..<Rack.slotCount).allSatisfy { i in held[i] == nil || rack.slots[i]?.instanceID == held[i] }
        check(kept, "R RACK BAYS: adding a module never moves the modules already in the rack")
        try? rack.move(from: Rack.slotCount - 1, to: 2)      // the clipper dragged in front of an empty bay by hand
        let byHand = (0..<Rack.slotCount).map { rack.slots[$0]?.instanceID }
        _ = try? rack.add(a)
        check((0..<Rack.slotCount).allSatisfy { i in byHand[i] == nil || rack.slots[i]?.instanceID == byHand[i] },
              "R RACK BAYS: a module added after Red Clip leaves Red Clip where it is")

        // Swap in place: same bay, IN and Dry / Wet kept, neighbours untouched, an empty bay refused.
        rack.slots[3]?.bypassed = true
        rack.slots[3]?.dryWet = 0.4
        let neighbours = (0..<Rack.slotCount).filter { $0 != 3 }.map { rack.slots[$0]?.instanceID }
        let swapped = try? rack.swapModule(at: 3, with: b)
        check(swapped?.source == b && rack.slots[3]?.source == b && rack.slots[3]?.bypassed == true && rack.slots[3]?.dryWet == 0.4,
              "R RACK BAYS: a module swapped from the header menu keeps its bay, IN and Dry / Wet")
        check((0..<Rack.slotCount).filter { $0 != 3 }.map { rack.slots[$0]?.instanceID } == neighbours, "R RACK BAYS: a swap never moves the other units")
        let empty = (0..<Rack.slotCount).first { rack.slots[$0] == nil }
        check(empty.map { i in (try? rack.swapModule(at: i, with: a)) == nil && rack.slots[i] == nil } ?? true, "R RACK BAYS: a swap never fills an empty bay")

        // The header menu: DANGER AUDIO first, then the rack's category order; every module listed.
        let folders = Series500Entry.menuFolders
        check(folders.first?.key == RackModuleMenu.ownFolder, "R RACK BAYS: the module menu starts with DANGER AUDIO")
        let keys = folders.dropFirst().map(\.key)
        let order = keys.compactMap { RackModuleMenu.categoryOrder.firstIndex(of: $0) }
        check(order.count == keys.count && order == order.sorted(), "R RACK BAYS: the category folders follow the rack's order (got \(keys))")
        let listed = Set(folders.dropFirst().flatMap { $0.items.map(\.typeID) })
        check(listed == Set(Series500Entry.all.map(\.typeID)), "R RACK BAYS: every 500-series module is in a category folder")
        check(folders.first?.items.contains { $0.typeID == RedClipStock.descriptor.typeID } == true, "R RACK BAYS: DANGER AUDIO lists Red Clip")

        // Through a Session: one undo step, Commit Through follows.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-RB-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder))
        let t = Track(name: "BAYS", kind: .audio)
        s.edit("RB track") { $0.tracks.append(t) }
        _ = s.loadEffect(a, channelID: t.id, into: 2)
        _ = s.loadEffect(a, channelID: t.id, into: 5)
        guard let unit = s.project.track(t.id)?.rack.slots[5] else { check(false, "R RACK BAYS: a module loads into a tapped bay"); return }
        check(s.project.track(t.id)?.rack.slots[2] != nil && s.project.track(t.id)?.rack.slots[0] == nil,
              "R RACK BAYS: a module loads into the bay that was tapped, the bays before it stay empty")
        s.setDryWet(instance: unit.instanceID, 0.25)
        s.setFreezeThrough(t.id, instance: unit.instanceID)
        let before = s.project.track(t.id)?.rack.slots.map { $0?.instanceID }
        s.replaceModule(channelID: t.id, at: 5, with: b)
        let now = s.project.track(t.id)?.rack.slots[5]
        let left: UUID? = s.project.track(t.id)?.rack.slots[2]?.instanceID
        let leftBefore: UUID? = before.flatMap { $0[2] }
        check(now?.source == b && now?.dryWet == 0.25 && left == leftBefore,
              "R RACK BAYS: the header menu swaps the module in its own bay, Dry / Wet kept")
        check(now != nil && s.project.track(t.id)?.freezeThrough == now?.instanceID, "R RACK BAYS: Commit Through moves to the swapped module")
        s.replaceModule(channelID: t.id, at: 5, with: .internalModule(typeID: "danger.nosuchmodule"))
        check(s.project.track(t.id)?.rack.slots[5]?.source == b, "R RACK BAYS: an unknown module leaves the unit as it was")
        s.undo()
        check(s.project.track(t.id)?.rack.slots.map { $0?.instanceID } == before, "R RACK BAYS: a header-menu swap is one undo step")
    }
}
