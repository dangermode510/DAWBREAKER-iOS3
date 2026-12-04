// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: Danger Audio's own apps built in (Stock/BuiltInApps.swift), R BUILT-IN APPS

enum BuiltInAppsSelfTest {
    static func au(_ codes: String, _ name: String, _ maker: String) -> AUv3Component {
        let c = codes.split(separator: "/").map { s in s.unicodeScalars.reduce(UInt32(0)) { $0 << 8 | UInt32($1.value) } }
        return AUv3Component(type: c[0], subType: c[1], manufacturer: c[2], name: name, manufacturerName: maker)
    }

    @MainActor static func run(_ check: (Bool, String) -> Void) {
        let redAU = au("aufx/rclp/Tdgr", "Red Clip", "Tabdanger")
        let consoleAU = au("aufx/ConE/Tbdg", "Console E", "Tab Danger")
        let rackAU = au("aufx/d5rk/Dngr", "500 RACK", "Danger Audio")
        let stranger = au("aufx/rclp/ABCD", "Red Clip", "Someone Else")
        check(BuiltInApps.isAppAUv3(redAU) && BuiltInApps.isAppAUv3(consoleAU) && BuiltInApps.isAppAUv3(rackAU) && !BuiltInApps.isAppAUv3(stranger),
              "R BUILT-IN APPS: Red Clip, Console E and 500 RACK app AUv3s are recognised, nobody else's")
        let redSource: PluginSource? = BuiltInApps.builtIn(PluginSource.auv3(redAU))
        check(redSource == PluginSource.internalModule(typeID: RedClipStock.descriptor.typeID)
              && BuiltInApps.builtIn(PluginSource.auv3(consoleAU)) == nil
              && BuiltInApps.builtIn(PluginSource.auv3(rackAU)) == PluginSource.internalModule(typeID: Series500Stock.typeID)
              && BuiltInApps.builtIn(PluginSource.auv3(stranger)) == PluginSource.auv3(stranger),
              "R BUILT-IN APPS: an app's AUv3 means its built-in plug-in (none for Console E); others stay")

        // Red Clip: the app's saved knobs come back on the built-in.
        let names = Param.allCases.map { String(describing: $0) }
        var saved: [String: Any] = [:]
        for p in Param.allCases { saved[String(describing: p)] = NSNumber(value: p.defaultValue) }
        saved[String(describing: Param.driveDB)] = NSNumber(value: Float(7.5))
        let redFull = try? PropertyListSerialization.data(fromPropertyList: ["redclip.params": saved, "redclip.power": false] as [String: Any], format: .binary, options: 0)
        let redState = BuiltInApp.redClip.state(redFull)
        let red = RedClipInstance()
        if let redState { red.restore(redState) }
        let back = red.stateData().flatMap { AppStateConvert.fullState($0) }
        let values = (back?["params"] as? [Float]) ?? (back?["params"] as? [Double])?.map { Float($0) }
        check(values?[Param.driveDB.rawValue] == 7.5 && (back?["power"] as? Bool) == false && names.count == values?.count,
              "R BUILT-IN APPS: a Red Clip AUv3's knobs and power must reach the built-in Red Clip")

        // Legacy Console E migration: a song with the old
        // built-in Console E in a bay, or the app's AUv3 in Audio FX, opens without those
        // inserts and their automation lanes; the other bay moves into a native 500 RACK.
        var ceSong = Project.new(name: "OldConsoleE")
        ceSong.tracks = [Track(name: "VOX", kind: .audio)]
        // Frozen historical HF gain parameter ID; do not depend on the removed mixer API.
        let ceBay = RackSlot(source: .internalModule(typeID: ConsoleEStock.typeID), parameters: ["consolee.22": 4])
        let ceAU = RackSlot(source: .auv3(consoleAU), parameters: [:])
        let press = RackSlot(source: .internalModule(typeID: EffectCatalog.all[0].typeID), parameters: [:])
        ceSong.tracks[0].rack.slots[0] = ceBay
        ceSong.tracks[0].rack.slots[1] = press
        ceSong.tracks[0].rack.slots[Rack.slotCount] = ceAU
        ceSong.tracks[0].automation = [AutomationLane(target: .parameter(instance: ceBay.instanceID, id: "consolee.22")),
                                       AutomationLane(target: .parameter(instance: ceAU.instanceID, id: "0")),
                                       AutomationLane(target: .volume)]
        if let p = try? ProjectStore.migrate(ceSong), let t = p.tracks.first {
            let ids = t.rack.loaded.map(\.instanceID)
            let modules = t.rack.quickLoaded
                .filter { $0.source.internalTypeID == Series500Stock.typeID }
                .flatMap { Series500InsertState.decoded($0.auState).bays.compactMap { $0 } }
            check(!ids.contains(ceBay.instanceID) && !ids.contains(ceAU.instanceID)
                  && modules.map(\.instanceID).contains(press.instanceID),
                  "R BUILT-IN APPS: an old song's Console E (bay or AUv3) opens empty, the other modules stay")
            check(t.automation.count == 1 && t.automation.first?.target == .volume,
                  "R BUILT-IN APPS: the removed Console E's automation lanes go with it")
        } else { check(false, "R BUILT-IN APPS: an old song with Console E in a rack must open") }

        // A song: Red Clip AUv3 stays in Audio FX as the built-in with its settings.
        var old = Project.new(name: "OldAppAUs")
        old.tracks = [Track(name: "VOX", kind: .audio)]
        var slot = RackSlot(source: .auv3(redAU), parameters: [:])
        slot.dryWet = 0.6
        slot.auState = redFull
        old.tracks[0].rack.slots[Rack.slotCount] = slot
        if let p = try? ProjectStore.migrate(old), let rack = p.tracks.first?.rack {
            let first = rack.slots[Rack.slotCount]
            check(first?.source == PluginSource.internalModule(typeID: RedClipStock.descriptor.typeID) && first?.instanceID == slot.instanceID
                  && first?.dryWet == 0.6 && first?.auState == redState && rack.slots[0] == nil,
                  "R BUILT-IN APPS: an old song's Red Clip AUv3 opens as the built-in Red Clip in Audio FX (same id, Dry/Wet, sound)")
        } else { check(false, "R BUILT-IN APPS: an old song with app AUv3s must open") }

        // 500 RACK: modules stay in a native Audio FX insert in order; muted ones out of circuit.
        let rackJSON = #"{"slots":[{"id":"3F2504E0-4F89-11D3-9A0C-0305E82C3301","typeID":"\#(EffectCatalog.all[0].typeID)","parameters":[],"dryWet":0.5,"muted":true},null,{"id":"3F2504E0-4F89-11D3-9A0C-0305E82C3302","typeID":"\#(EffectCatalog.all[1].typeID)","parameters":[]}],"bayDecibels":[0,0,0],"inputDecibels":0,"outputDecibels":0}"#
        let rackFull = try? PropertyListSerialization.data(fromPropertyList: ["dawbreaker500.rack": Data(rackJSON.utf8)] as [String: Any], format: .binary, options: 0)
        var r = Rack()
        var rs = RackSlot(source: .auv3(rackAU), parameters: [:])
        rs.auState = rackFull
        r.slots[Rack.slotCount] = rs
        BuiltInApps.builtIn(&r)
        let native = r.slots[Rack.slotCount]
        let nativeBays = Series500InsertState.decoded(native?.auState).bays
        check(native?.source == PluginSource.internalModule(typeID: Series500Stock.typeID) && native?.instanceID == rs.instanceID
              && nativeBays[0]?.source == PluginSource.internalModule(typeID: EffectCatalog.all[0].typeID)
              && nativeBays[0]?.bypassed == true && nativeBays[0]?.dryWet == 0.5
              && nativeBays[1]?.source == PluginSource.internalModule(typeID: EffectCatalog.all[1].typeID),
              "R BUILT-IN APPS: a 500 RACK AUv3's modules move into a native 500 RACK insert in order")
        var faded = Rack()
        var fs = rs
        fs.auState = try? PropertyListSerialization.data(fromPropertyList: ["dawbreaker500.rack": Data(rackJSON.replacingOccurrences(of: "\"inputDecibels\":0", with: "\"inputDecibels\":3").utf8)] as [String: Any], format: .binary, options: 0)
        faded.slots[Rack.slotCount] = fs
        BuiltInApps.builtIn(&faded)
        check(faded.slots[Rack.slotCount] == fs, "R BUILT-IN APPS: a 500 RACK with levels the Efx Rack lacks stays as it was")
    }
}
