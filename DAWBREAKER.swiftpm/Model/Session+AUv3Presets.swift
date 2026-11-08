// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AVFoundation
import Foundation

// MARK: - Loading an AUv3's own presets (Library › Plug-in Presets, search, Favorites, PRESET key)
//
// Tap a preset: the plug-in on the selected track loads it (the plug-in is added first when the
// track has none, and the preset waits for the plug-in to finish loading). The plug-in keeps its
// slot and automation; its new state goes into the project as ONE undo step, and undo / redo
// put the plug-in itself back (`restorePresetLoadStates`), not only the project's copy.

extension Session {
    /// Every preset load uses this undo label (undo / redo look for it).
    static let presetLoadLabel = "Load preset "

    /// Library: onto that AUv3 on the selected track (added first if missing).
    func libraryLoadAUv3Preset(_ ref: AUv3PresetRef) {
        libraryPluginTarget(ref.source, kind: ref.kind) { [weak self] instance, _ in
            self?.whenUnitReady(instance, attempts: 100) { self?.loadAUv3Preset(ref, instance: instance) }
        }
    }

    /// An instrument preset on a new instrument track with that AUv3.
    func libraryNewAUv3Track(with ref: AUv3PresetRef) {
        let id = addInstrumentTrack(ref.source)
        guard let instance = project.track(id)?.instrument?.instanceID else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.whenUnitReady(instance, attempts: 100) { self?.loadAUv3Preset(ref, instance: instance) }
        }
    }

    /// Runs `body` once the AUv3 behind `instance` has loaded (polls every 0.1 s).
    private func whenUnitReady(_ instance: UUID, attempts: Int, _ body: @escaping () -> Void) {
        if let u = engine.unit(for: instance) {
            switch u.state {
            case .ready: body(); return
            case .missing: flash("\(u.component.name.uppercased()) IS NOT ON THIS IPAD"); return
            case .failed(let m): flash("\(u.component.name.uppercased()) DID NOT LOAD: \(m.uppercased())"); return
            case .loading: break
            }
        }
        guard attempts > 0 else { flash("THE PLUG-IN ISN'T READY YET — TRY AGAIN"); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.whenUnitReady(instance, attempts: attempts - 1, body)
        }
    }

    /// Loads one of the plug-in's own presets into this live instance.
    func loadAUv3Preset(_ ref: AUv3PresetRef, instance: UUID) {
        guard let unit = engine.unit(for: instance), unit.state == .ready, let au = unit.audioUnit,
              let snap = pluginSnapshot(instance: instance) else { flash("THE PLUG-IN ISN'T READY YET — TRY AGAIN"); return }
        noteLiveState(instance: instance)
        guard AUv3PresetCatalog.apply(ref.record, to: au) else {
            flash("\(ref.record.name.uppercased()) IS NO LONGER IN \(ref.component.name.uppercased())")
            AUv3PresetCatalog.shared.refreshLive(self)
            return
        }
        // Out-of-process plug-ins finish switching a moment after they are told: read the new
        // state then, and keep it in the project (one undo step).
        let channel = snap.channel
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            guard let self, let data = self.engine.unit(for: instance)?.currentStateData() else { return }
            self.edit(Session.presetLoadLabel + ref.record.name) { proj in
                proj.update(channel) { t in
                    if let f = t.rack.slot(withInstance: instance) {
                        t.rack.slots[f.index]?.auState = data
                        t.rack.slots[f.index]?.modulePresetName = ref.record.name
                    } else if let f = t.midiRack.slot(withInstance: instance) {
                        t.midiRack.slots[f.index]?.auState = data
                    } else if t.instrument?.instanceID == instance {
                        t.instrument?.auState = data
                    }
                }
            }
        }
        flash("\(ref.record.name.uppercased()) → \(project.track(channel)?.name.uppercased() ?? "TRACK") \(ref.component.name.uppercased())")
    }

    /// The project's copy of a plug-in's state becomes what it is doing now (no undo step: the
    /// plug-in already sounds like this). A preset load's undo then goes back to this.
    func noteLiveState(instance: UUID) {
        guard let snap = pluginSnapshot(instance: instance), let data = snap.auState else { return }
        project.update(snap.channel) { t in
            if let f = t.rack.slot(withInstance: instance) {
                t.rack.slots[f.index]?.auState = data
            } else if let f = t.midiRack.slot(withInstance: instance) {
                t.midiRack.slots[f.index]?.auState = data
            } else if t.instrument?.instanceID == instance {
                t.instrument?.auState = data
            }
        }
    }

    /// The plug-in's own presets (PRESET key on its window / rack bar): what the Library read,
    /// else straight from the loaded plug-in. Nil for built-in plug-ins.
    func ownPresets(instance: UUID) -> (component: AUv3Component, kind: PluginKind, factory: [AUv3PresetRecord], user: [AUv3PresetRecord])? {
        guard let found = pluginSource(instance: instance), let component = found.0.auv3Component else { return nil }
        let kind = found.1
        if let sheet = AUv3PresetCatalog.shared.sheet(for: component), !sheet.failed {
            return (component, kind, sheet.factory, sheet.user)
        }
        guard let unit = engine.unit(for: instance), unit.state == .ready, let au = unit.audioUnit else { return nil }
        let factory = (au.factoryPresets ?? []).map { ($0.number, $0.name) }
        let user = au.supportsUserPresets ? au.userPresets.map { ($0.number, $0.name) } : []
        let clean = AUv3PresetList.clean(factory: factory, user: user)
        return (component, kind, clean.factory, clean.user)
    }

    /// Which plug-in an instance is (from the project, without gathering live states).
    func pluginSource(instance: UUID) -> (PluginSource, PluginKind)? {
        for c in project.allChannels {
            if let f = c.rack.slot(withInstance: instance) { return (f.slot.source, .audioEffect) }
            if let f = c.midiRack.slot(withInstance: instance) { return (f.slot.source, .midiEffect) }
            if let i = c.instrument, i.instanceID == instance { return (i.source, .instrument) }
        }
        return nil
    }

    // MARK: Undo / redo of a preset load

    /// Undo / redo of "Load preset …": the plug-ins whose saved state differs between the two
    /// projects take the state they are going back (or forward) to. Only for preset loads:
    /// other steps can hold an older copy of a plug-in's state (it is only gathered on save).
    func restorePresetLoadStates(label: String, from old: Project, to new: Project) {
        guard label.hasPrefix(Session.presetLoadLabel) else { return }
        let before = Session.pluginStates(old), after = Session.pluginStates(new)
        for (instance, data) in after {
            guard let was = before[instance], was != data, let data else { continue }
            if let unit = engine.unit(for: instance), let au = unit.audioUnit,
               let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
                au.fullState = plist
            } else if let stock = engine.stockInstance(for: instance), !(stock is StockProjectState) {
                stock.restore(data)
            }
        }
    }

    /// Every plug-in's saved state in a project, by instance.
    static func pluginStates(_ p: Project) -> [UUID: Data?] {
        var out: [UUID: Data?] = [:]
        for c in p.allChannels {
            for s in c.rack.slots.compactMap({ $0 }) { out[s.instanceID] = s.auState }
            for s in c.midiRack.slots.compactMap({ $0 }) { out[s.instanceID] = s.auState }
            if let i = c.instrument { out[i.instanceID] = i.auState }
        }
        return out
    }
}
