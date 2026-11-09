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
        // BreakBoss is removed entirely (2026-11-06): a recent pick of it (built-in or its AUv3) is dropped.
        func isBreakBoss(_ s: PluginSource) -> Bool {
            if s.internalTypeID == "danger.breakboss" { return true }
            if let c = s.auv3Component { return PluginRegistry.isBreakBoss(c) }
            return false
        }
        // MS26 is built in: a recent pick of the MS26 app's AUv3 means the built-in MS26.
        for (k, v) in store {
            guard let kind = PluginKind(rawValue: k) else { continue }
            var list: [PluginSource] = []
            for picked in v where !isBreakBoss(picked) {
                let source = MS26Stock.builtIn(picked)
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
            if loadMidiEffect(source, channelID: channelID, into: nil) == .full { flash("MIDI FX IS FULL (8/8)"); return }
        case .audioEffect:
            // A 500-series module (found in the Audio FX search) goes to the Efx Rack and opens.
            let efx = Rack.zone(for: source) == .efx
            let before = Set(project.track(channelID)?.rack.efxLoaded.map(\.instanceID) ?? [])
            if loadEffect(source, channelID: channelID, into: nil) == .full {
                flash(efx ? "EFX RACK IS FULL (8/8)" : "AUDIO FX IS FULL (8/8)"); return
            }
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
