// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AVFoundation
import Combine
import CoreGraphics
import Foundation
import UIKit

// MARK: - Session: Quick Track (B): recent plug-ins, quick add, the Efx rack and mastering shortcuts

extension Session {
    // MARK: Quick Track (B)

    static let recentLimit = 5

    private static let recentsKey = "quicktrack.recents"

    func noteRecent(_ source: PluginSource, kind: PluginKind) {
        var list = recentPlugins[kind] ?? []
        list.removeAll { $0 == source }
        list.insert(source, at: 0)
        recentPlugins[kind] = Array(list.prefix(Self.recentLimit))
        var store: [String: [PluginSource]] = [:]
        for (k, v) in recentPlugins { store[k.rawValue] = v }
        if let data = try? JSONEncoder().encode(store) { UserDefaults.standard.set(data, forKey: Self.recentsKey) }
    }

    static func loadRecents() -> [PluginKind: [PluginSource]] {
        guard let data = UserDefaults.standard.data(forKey: recentsKey),
              let store = try? JSONDecoder().decode([String: [PluginSource]].self, from: data) else { return [:] }
        var out: [PluginKind: [PluginSource]] = [:]
        // Danger Audio's built-in apps: a recent pick of one's AUv3 means the built-in plug-in.
        // A built-in plug-in no longer in the app is dropped.
        for (k, v) in store {
            guard let kind = PluginKind(rawValue: k) else { continue }
            var list: [PluginSource] = []
            for picked in v {
                guard let source = BuiltInApps.builtIn(picked) else { continue }
                if let typeID = source.internalTypeID, !ProjectStore.isAvailable(typeID) { continue }
                if !list.contains(source) { list.append(source) }
            }
            out[kind] = list
        }
        return out
    }

    /// A pick from a Quick Track + menu (or Replace…): instrument, MIDI FX or Audio FX.
    func quickAdd(_ source: PluginSource, kind: PluginKind, channelID: UUID) {
        switch kind {
        case .instrument:
            setInstrument(source, channelID: channelID)
        case .midiEffect:
            loadMidiEffect(source, channelID: channelID, into: nil)
        case .audioEffect:
            // A 500-series module (found in the Audio FX search) goes to the Efx Rack and opens.
            let efx = Rack.zone(for: source) == .efx
            let before = Set(project.track(channelID)?.rack.efxLoaded.map(\.instanceID) ?? [])
            if loadEffect(source, channelID: channelID, into: nil) == .full { flash("EFX RACK IS FULL (8/8)"); return }
            if efx, let added = project.track(channelID)?.rack.efxLoaded.first(where: { !before.contains($0.instanceID) }) {
                openPluginWindow(added.instanceID)
            }
        }
        noteRecent(source, kind: kind)
    }

    /// The Efx Rack (500 series) for a channel: docks in the Plug-ins window at the bottom
    /// (no floating window), in Quick Track's place; ✕ brings Quick Track back.
    func openEfxRack(_ channelID: UUID) {
        openRack(channelID)
    }

    /// Route Effects Rack before Audio FX (Quick Track ••• menu): on, the channel's eight Efx Rack
    /// bays play before its Audio FX; off, after them (the default). One undo step; the engine
    /// swaps the order live with a short dip, so it never clicks (Engine/AudioGraph.swift).
    func setEfxRackFirst(channelID: UUID, _ on: Bool) {
        guard let t = project.track(channelID), t.rack.efxRackFirst != on else { return }
        edit(on ? "Route Effects Rack before Audio FX" : "Route Effects Rack after Audio FX") { p in
            p.update(channelID) { $0.rack.efxRackFirst = on }
        }
        showReadout(channelID, "Effects Rack", on ? "BEFORE AUDIO FX" : "AFTER AUDIO FX")
    }

    /// Output › Mastering: the master's MASTER module (glue, width, air, limiter) in its Efx
    /// Rack; added the first time, then opened.
    func openMastering() {
        let masterID = project.master.id
        if let existing = project.master.rack.efxLoaded.first(where: { $0.source.internalTypeID == "danger.master" }) {
            openPluginWindow(existing.instanceID); return
        }
        if loadEffect(typeID: "danger.master", channelID: masterID, into: nil) == .full { flash("STEREO OUT EFX RACK IS FULL (8/8)"); return }
        if let added = project.master.rack.efxLoaded.first(where: { $0.source.internalTypeID == "danger.master" }) {
            openPluginWindow(added.instanceID)
        }
    }
}
