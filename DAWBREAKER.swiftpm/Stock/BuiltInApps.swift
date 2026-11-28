// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Danger Audio's own apps, built in
//
// Each of these apps' code is compiled into DAWBREAKER (MS26, Red Clip, BreaKing, and the
// 500 RACK app's modules) (Stock/<Name>/, owned and edited here).
// The app's own AUv3, if that app is also on the iPad, is never listed or loaded: a song,
// channel patch, stack patch, chain, plug-in preset or recent pick that used it gets the
// built-in plug-in instead, with the sound it had (AppStateConvert reads the app's state).
// Console E is the exception: it is on every channel strip, not a plug-in, so its AUv3 is
// still never listed but an insert that used it is dropped.
// One table: a new app brought in adds a row here.

struct BuiltInApp {
    let name: String
    /// "type/subtype/manufacturer" four-char codes ("aufx/rclp/Tdgr").
    let codes: String
    /// Names the app's AUv3 has gone by (lowercased, no spaces), for a song saved with codes
    /// that changed. Only checked for a Danger Audio AUv3 of the same type.
    let names: [String]
    /// The built-in plug-in it becomes (nil: the 500 RACK app, whose modules move into the
    /// Efx Rack's bays, BuiltInApps.builtIn(_ track:); or Console E, whose inserts are dropped).
    let typeID: String?
    /// The built-in's state from the app AUv3's saved `fullState` (nil = start at defaults).
    let state: (Data?) -> Data?
    /// True for an app with no plug-in in DAWBREAKER: an insert that used its AUv3 is removed.
    var dropsInserts = false

    static let ms26 = BuiltInApp(name: "MS26", codes: "aumu/ms26/Tdgr", names: ["ms26"], typeID: MS26Stock.descriptor.typeID,
                                 state: MS26Stock.stateFromAUFullState)
    static let redClip = BuiltInApp(name: "Red Clip", codes: "aufx/rclp/Tdgr", names: ["redclip"], typeID: RedClipStock.descriptor.typeID,
                                    state: { AppStateConvert.redClip($0, names: Param.allCases.map { String(describing: $0) },
                                                                      defaults: Param.allCases.map(\.defaultValue)) })
    /// Console E is on every channel strip, not a plug-in: its AUv3 inserts are dropped.
    static let consoleE = BuiltInApp(name: "Console E", codes: "aufx/ConE/Tbdg", names: ["consolee"], typeID: nil,
                                     state: { _ in nil }, dropsInserts: true)
    /// BreaKing, the BreakBoss app's AUv3 ("BreakBoss" before it was renamed).
    static let breaKing = BuiltInApp(name: "BreaKing", codes: "aumu/brbs/Tdgr", names: ["breaking", "breakboss"], typeID: BreaKingStock.typeID,
                                     state: AppStateConvert.breaKing)
    static let rack500 = BuiltInApp(name: "500 RACK", codes: "aufx/d5rk/Dngr", names: ["500rack"], typeID: Series500Stock.typeID, state: BuiltInApps.rack500State)

    static let all: [BuiltInApp] = [ms26, redClip, consoleE, breaKing, rack500]

    func matches(_ c: AUv3Component) -> Bool {
        if c.fourCharCodes == codes { return true }
        guard PluginRegistry.isDangerAudio(c), AUv3Component.fourCC(c.type) == String(codes.prefix(4)) else { return false }
        let subtype = codes.split(separator: "/")[1].lowercased()
        if AUv3Component.fourCC(c.subType).lowercased() == subtype { return true }
        return names.contains(c.name.lowercased().replacingOccurrences(of: " ", with: ""))
    }
}

enum BuiltInApps {
    /// The built-in app this AUv3 belongs to, if any.
    static func owner(of c: AUv3Component) -> BuiltInApp? { BuiltInApp.all.first { $0.matches(c) } }

    /// The app's own AUv3: never listed, never loaded.
    static func isAppAUv3(_ c: AUv3Component) -> Bool { owner(of: c) != nil }

    /// The built-in plug-in for a source that named an app's AUv3; anything else unchanged.
    /// Nil for the 500 RACK app (no single built-in) and Console E (none at all): callers drop it.
    static func builtIn(_ source: PluginSource) -> PluginSource? {
        guard let c = source.auv3Component, let app = owner(of: c) else { return source }
        return app.typeID.map { PluginSource.internalModule(typeID: $0) }
    }

    /// An instrument slot that held an app's AUv3: same slot id, volume and power, its sound.
    static func builtIn(_ slot: InstrumentSlot) -> InstrumentSlot {
        guard let c = slot.source.auv3Component, let app = owner(of: c), let typeID = app.typeID else { return slot }
        var s = slot
        s.source = .internalModule(typeID: typeID)
        s.auState = app.state(slot.auState)
        return s
    }

    /// An insert that held an app's AUv3: same slot id, Dry/Wet and IN, its sound.
    static func builtIn(_ slot: RackSlot) -> RackSlot {
        guard let c = slot.source.auv3Component, let app = owner(of: c), let typeID = app.typeID else { return slot }
        var s = slot
        s.source = .internalModule(typeID: typeID)
        s.auState = app.state(slot.auState)
        s.alternateParameters = nil
        return s
    }

    /// Every slot of a track (also a channel patch's: `builtIn(_ rack:)`).
    static func builtIn(_ track: inout Track) {
        if let i = track.instrument { track.instrument = builtIn(i) }
        track.removeAutomation(of: builtIn(&track.rack))     // a dropped insert's lanes go with it
    }

    /// An app's insert moves to the Efx Rack (Red Clip is a 500-series panel there), placed
    /// first in the bays: the Efx Rack plays right after the Audio FX, so it keeps its place in
    /// the sound unless Audio FX followed it. A Console E insert is removed (Console E is on
    /// the channel strip). A 500 RACK app's modules go
    /// into the bays the same way, in its order. When the bays have no room (or a 500 RACK uses
    /// bay faders or levels the Efx Rack doesn't have) the AUv3 stays.
    /// Returns the instance ids of the inserts it removed.
    @discardableResult
    static func builtIn(_ rack: inout Rack) -> Set<UUID> {
        var dropped = Set<UUID>()
        for i in rack.quickRange {
            guard let s = rack.slots[i], let c = s.source.auv3Component, let app = owner(of: c) else { continue }
            if app.dropsInserts { dropped.insert(s.instanceID); rack.slots[i] = nil; continue }
            if app.typeID == Series500Stock.typeID {
                guard let data = app.state(s.auState) else { continue }
                var native = builtIn(s); native.auState = data
                rack.slots[i] = native
                continue
            }
            if app.typeID == RedClipStock.descriptor.typeID { rack.slots[i] = builtIn(s); continue }
            let free = Rack.efxRange.filter { rack.slots[$0] == nil }.count
            let moved: [RackSlot]
            if app.typeID != nil {
                guard free >= 1 else { continue }
                moved = [builtIn(s)]
            } else {
                guard let modules = AppStateConvert.rack500(s.auState, freeBays: free, known: isKnownModule) else { continue }
                moved = modules.map(rackSlot)
            }
            rack.slots[i] = nil
            let bays = moved + Rack.efxRange.compactMap { rack.slots[$0] }
            for b in Rack.efxRange { rack.slots[b] = b < bays.count ? bays[b] : nil }
        }
        return dropped
    }

    /// A plug-in preset saved from an app's AUv3 becomes the built-in plug-in's preset (nil for
    /// a 500 RACK or Console E app preset: there is no one plug-in to load it into).
    static func builtIn(_ preset: PluginPreset) -> PluginPreset? {
        guard let c = preset.source.auv3Component, let app = owner(of: c) else { return preset }
        guard let typeID = app.typeID else { return nil }
        var p = preset
        p.source = .internalModule(typeID: typeID)
        p.auState = app.state(preset.auState)
        return p
    }

    static func rack500State(_ data: Data?) -> Data? {
        guard let modules = AppStateConvert.rack500(data, freeBays: 8, known: isKnownModule) else { return nil }
        var state = Series500InsertState()
        for (i, m) in modules.prefix(8).enumerated() { state.bays[i] = rackSlot(m) }
        return state.encoded()
    }

    private static func isKnownModule(_ typeID: String) -> Bool {
        EffectCatalog.descriptor(for: RetiredModules.current(typeID)) != nil || Rack.series500StockTypeIDs.contains(typeID)
    }

    /// A 500 RACK app module as an Efx Rack bay.
    private static func rackSlot(_ m: AppStateConvert.RackModule) -> RackSlot {
        var params = m.parameters          // a removed module's values, for its replacement to carry
        if let d = EffectCatalog.descriptor(for: m.typeID) {
            params = [:]
            for spec in d.parameters { params[spec.id] = spec.clamped(m.parameters[spec.id] ?? spec.defaultValue) }
        }
        var s = RackSlot(source: .internalModule(typeID: m.typeID), parameters: params)
        s.dryWet = m.dryWet
        s.bypassed = m.bypassed
        s.auState = m.stockState
        // A module removed from DAWBREAKER comes in as its replacement (Catalog/RetiredModules.swift).
        return RetiredModules.replaced(s)
    }
}
