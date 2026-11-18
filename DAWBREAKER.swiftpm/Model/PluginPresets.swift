// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AVFoundation
import Foundation

// MARK: - Your plug-in presets (Library › Plug-in Presets)
//
// Any plug-in (Audio FX, MIDI FX or instrument; built in or AUv3) can save what it is doing
// now as a named preset: the PRESET key on its plug-in window bar or its rack unit's bar ›
// Save Preset. A preset is one .dbpreset file (JSON) in Documents/Presets: the plug-in it
// belongs to, its knob values, its saved state and Dry/Wet. Loading keeps the plug-in where it
// is (same slot, same automation lanes): built-in modules take the values, stock plug-ins and
// AUv3s take the state back. One undo step. Presets can be shared to Files and imported back.

struct PluginPreset: Codable, Equatable, Identifiable {
    var formatVersion = 1
    var name: String
    var source: PluginSource
    var kind: PluginKind
    var parameters: ParameterValues = [:]
    var auState: Data? = nil
    var dryWet: Double = 1
    var saved = Date()

    var id: String { PluginPreset.fileStem(source: source, name: name) }
    var pluginName: String { source.displayName }

    /// "PRISM EQ – Vocal air" → a safe file name, unique per plug-in.
    static func fileStem(source: PluginSource, name: String) -> String {
        let raw = "\(source.displayName) – \(name)"
        return raw.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
    }

    static let fileExtension = "dbpreset"
}

/// The presets folder (Documents/Presets).
enum PluginPresetStore {
    static var folder: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        let url = docs.appendingPathComponent("Presets", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func url(for p: PluginPreset) -> URL {
        folder.appendingPathComponent(p.id).appendingPathExtension(PluginPreset.fileExtension)
    }

    static func save(_ p: PluginPreset) throws {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try e.encode(p).write(to: url(for: p), options: .atomic)
    }

    static func list() -> [PluginPreset] {
        let items = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return items.filter { $0.pathExtension == PluginPreset.fileExtension }.compactMap { url in
            guard let data = try? Data(contentsOf: url) else { return nil }
            // A preset saved from a built-in app's AUv3 lists as the built-in plug-in's.
            // One for a module removed from the app lists as its replacement's (Catalog/RetiredModules.swift).
            // One for a plug-in no longer in the app isn't listed (the file stays on disk).
            guard let decoded = try? JSONDecoder().decode(PluginPreset.self, from: data),
                  let preset = BuiltInApps.builtIn(decoded).map(RetiredModules.replaced) else { return nil }
            if let typeID = preset.source.internalTypeID, !ProjectStore.isAvailable(typeID) { return nil }
            return preset
        }.sorted {
            let a = ($0.pluginName.lowercased(), $0.name.lowercased()), b = ($1.pluginName.lowercased(), $1.name.lowercased())
            return a < b
        }
    }

    static func delete(_ p: PluginPreset) {
        try? FileManager.default.removeItem(at: url(for: p))
    }
}

extension Session {
    // MARK: Where a plug-in instance lives

    /// A plug-in instance on a channel: its kind, source and current (live) settings.
    func pluginSnapshot(instance: UUID) -> (channel: UUID, kind: PluginKind, source: PluginSource, parameters: ParameterValues, auState: Data?, dryWet: Double)? {
        let live = projectWithLiveStates()
        for c in live.allChannels {
            if let f = c.rack.slot(withInstance: instance) {
                return (c.id, .audioEffect, f.slot.source, f.slot.parameters, f.slot.auState, f.slot.dryWet)
            }
            if let f = c.midiRack.slot(withInstance: instance) {
                return (c.id, .midiEffect, f.slot.source, f.slot.parameters, f.slot.auState, 1)
            }
            if let i = c.instrument, i.instanceID == instance {
                return (c.id, .instrument, i.source, i.parameters, i.auState, 1)
            }
        }
        return nil
    }

    /// Presets saved for this instance's plug-in.
    func pluginPresets(for instance: UUID) -> [PluginPreset] {
        _ = patchListVersion
        guard let snap = pluginSnapshot(instance: instance) else { return [] }
        return PluginPresetStore.list().filter { $0.source == snap.source }
    }

    var savedPluginPresets: [PluginPreset] { _ = patchListVersion; return PluginPresetStore.list() }

    // MARK: Save / load / delete

    func savePluginPreset(instance: UUID, name: String) {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, let snap = pluginSnapshot(instance: instance) else { return }
        let preset = PluginPreset(name: n, source: snap.source, kind: snap.kind, parameters: snap.parameters, auState: snap.auState, dryWet: snap.dryWet)
        do {
            try PluginPresetStore.save(preset)
            patchListVersion += 1
            flash("SAVED PRESET \(n.uppercased()) · \(preset.pluginName.uppercased())")
        } catch {
            flash("PRESET NOT SAVED: \(error.localizedDescription.uppercased())")
        }
    }

    func deletePluginPreset(_ p: PluginPreset) {
        PluginPresetStore.delete(p)
        LibraryFavorites.shared.remove(LibraryFavorites.presetID(p))
        patchListVersion += 1
        flash("DELETED PRESET \(p.name.uppercased())")
    }

    /// Loads a preset onto this instance (it must be the same plug-in). The plug-in keeps its
    /// slot and its automation lanes; one undo step.
    func loadPluginPreset(_ p: PluginPreset, instance: UUID) {
        guard let snap = pluginSnapshot(instance: instance), snap.source == p.source else {
            flash("THIS PRESET IS FOR \(p.pluginName.uppercased())"); return
        }
        let channel = snap.channel
        // The undo step goes back to the plug-in as it sounds now (Model/Session+AUv3Presets.swift).
        noteLiveState(instance: instance)
        edit(Session.presetLoadLabel + p.name) { proj in
            proj.update(channel) { t in
                if let f = t.rack.slot(withInstance: instance) {
                    t.rack.slots[f.index]?.parameters = p.parameters
                    t.rack.slots[f.index]?.auState = p.auState
                    t.rack.slots[f.index]?.dryWet = p.dryWet
                    t.rack.slots[f.index]?.modulePresetName = p.name
                } else if let f = t.midiRack.slot(withInstance: instance) {
                    t.midiRack.slots[f.index]?.parameters = p.parameters
                    t.midiRack.slots[f.index]?.auState = p.auState
                } else if t.instrument?.instanceID == instance {
                    t.instrument?.parameters = p.parameters
                    t.instrument?.auState = p.auState
                }
            }
        }
        // Plug-ins that keep their own state take it back now (project-state ones already did
        // when the project was applied).
        if let data = p.auState {
            if let stock = engine.stockInstance(for: instance), !(stock is StockProjectState) {
                stock.restore(data)
            } else if let unit = engine.unit(for: instance), let au = unit.audioUnit,
                      let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
                au.fullState = plist
            }
        }
        flash("\(p.name.uppercased()) → \(project.track(channel)?.name.uppercased() ?? "TRACK") \(p.pluginName.uppercased())")
    }

    // MARK: Factory presets of the stock plug-ins (Model/StockFactoryPresets.swift) and of the
    // 500-series modules (Catalog/ModuleFactoryPresets.swift)

    /// Every built-in factory preset: the stock plug-ins' and the 500-series modules'.
    static var builtInFactoryPresets: [StockFactoryPreset] { StockFactoryPresets.all + ModuleFactoryPresets.all }

    /// The plug-in name a built-in factory preset belongs to.
    static func factoryPresetPluginName(_ p: StockFactoryPreset) -> String {
        StockCatalog.descriptor(for: p.typeID)?.displayName ?? EffectCatalog.descriptor(for: p.typeID)?.displayName ?? p.typeID
    }

    /// The factory presets of this instance's plug-in (empty for plug-ins without any).
    func stockFactoryPresets(for instance: UUID) -> [StockFactoryPreset] {
        guard let type = pluginSnapshot(instance: instance)?.source.internalTypeID else { return [] }
        return StockFactoryPresets.presets(for: type) + ModuleFactoryPresets.presets(for: type)
    }

    /// Loads a factory preset onto this instance: the plug-in's sound content stays (sample,
    /// curves), every knob takes the preset's value or its default. A 500-series module's preset
    /// is its parameters (set-up controls kept) and, when it names one, the slot's Dry/Wet.
    /// One undo step.
    func loadStockFactoryPreset(_ p: StockFactoryPreset, instance: UUID) {
        guard let snap = pluginSnapshot(instance: instance), snap.source.internalTypeID == p.typeID else {
            flash("THIS PRESET IS FOR \(Session.factoryPresetPluginName(p).uppercased())"); return
        }
        if let d = EffectCatalog.descriptor(for: p.typeID) {
            loadPluginPreset(PluginPreset(name: p.name, source: snap.source, kind: snap.kind,
                                          parameters: ModuleFactoryPresets.values(p, descriptor: d, current: snap.parameters),
                                          auState: nil, dryWet: ModuleFactoryPresets.dryWet(p, current: snap.dryWet)), instance: instance)
            return
        }
        guard let data = Session.stockFactoryState(p, current: snap.auState) else {
            flash("THIS PRESET IS FOR \(Session.factoryPresetPluginName(p).uppercased())"); return
        }
        loadPluginPreset(PluginPreset(name: p.name, source: snap.source, kind: snap.kind, parameters: snap.parameters,
                                      auState: data, dryWet: snap.dryWet), instance: instance)
    }

    /// The saved state a factory preset makes from the plug-in's current one.
    static func stockFactoryState(_ p: StockFactoryPreset, current: Data?) -> Data? {
        switch p.typeID {
        case PrismEQStock.descriptor.typeID:
            return PrismEQStock.encode(StockFactoryPresets.prismState(p, current: PrismEQStock.patch(from: current)))
        case DownshiftStock.descriptor.typeID:
            return DownshiftStock.encode(StockFactoryPresets.downshiftState(p))
        case QuickSamplerStock.typeID:
            return QuickSamplerStock.encode(StockFactoryPresets.quickSamplerState(p, current: QuickSamplerStock.patch(from: current),
                                                                                  specs: QuickSamplerStock.specs))
        default:
            guard let kit = (KitEffects.all + KitInstruments.all).first(where: { $0.typeID == p.typeID }) else { return nil }
            let defaults = Dictionary(kit.params.map { ($0.spec.id.rawValue, $0.spec.defaultValue) }, uniquingKeysWith: { a, _ in a })
            return StockFactoryPresets.kitState(p, defaults: defaults, current: KitState.decoded(current)).encoded()
        }
    }

    /// Library › Plug-in Presets: a factory preset onto that plug-in on the selected track
    /// (added first when the track has none).
    func libraryLoadStockFactoryPreset(_ p: StockFactoryPreset) {
        let kind: PluginKind
        if let d = StockCatalog.descriptor(for: p.typeID) { kind = d.kind }
        else if EffectCatalog.descriptor(for: p.typeID) != nil { kind = .audioEffect }
        else { return }
        libraryPluginTarget(.internalModule(typeID: p.typeID), kind: kind) { [weak self] instance, _ in
            self?.loadStockFactoryPreset(p, instance: instance)
        }
    }

    /// Library › Plug-in Presets: onto that plug-in on the selected track; when the track has
    /// none, the plug-in is added first (an instrument on a new track if the track can't hold it).
    func libraryLoadPluginPreset(_ p: PluginPreset) {
        libraryPluginTarget(p.source, kind: p.kind) { [weak self] instance, _ in self?.loadPluginPreset(p, instance: instance) }
    }

    /// The plug-in on the selected track that a Library preset loads onto. When the track has
    /// none it is added first (an instrument goes on a new track if the selected one can't
    /// hold it), and `body` runs once the project holds it (`fresh` = it was just added).
    func libraryPluginTarget(_ source: PluginSource, kind: PluginKind, _ body: @escaping (UUID, _ fresh: Bool) -> Void) {
        if let id = selectedChannelID, let instance = pluginInstance(source, kind: kind, on: id) {
            body(instance, false)
            return
        }
        var trackID = selectedChannelID
        switch kind {
        case .instrument:
            if let id = trackID, let t = project.track(id), t.kind == .midi, t.supportsInstrument, t.sequencer == nil {
                setInstrument(source, channelID: id)
            } else {
                trackID = addInstrumentTrack(source)
            }
        case .audioEffect, .midiEffect:
            guard let id = trackID, let t = project.track(id), t.canHostPlugins else { flash("SELECT A TRACK FOR THE PRESET"); return }
            let message = addToSelectedTrack(source, kind: kind)
            if pluginInstance(source, kind: kind, on: id) == nil { flash(message); return }
        }
        guard let id = trackID, let instance = pluginInstance(source, kind: kind, on: id) else { return }
        // A new plug-in is made when the project is applied; give the engine a moment.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { body(instance, true) }
    }

    func pluginInstance(_ source: PluginSource, kind: PluginKind, on trackID: UUID) -> UUID? {
        guard let t = project.track(trackID) else { return nil }
        switch kind {
        case .instrument: return t.instrument?.source == source ? t.instrument?.instanceID : nil
        case .midiEffect: return t.midiRack.slots.compactMap { $0 }.first { $0.source == source }?.instanceID
        case .audioEffect: return t.rack.slots.compactMap { $0 }.first { $0.source == source }?.instanceID
        }
    }

    // MARK: Importing from Files (.dbpreset, .dbpatch, .dbstack, .dbchain)

    /// Copies DAWBREAKER preset / patch / chain files picked in Files into the Library. Off the
    /// main thread (a file may still be in iCloud); reports on the main thread.
    func importLibraryFiles(_ urls: [URL]) {
        let presets = PluginPresetStore.folder, patches = store.patchesFolder, chains = store.chainsFolder
        FileLoading.queue.async { [weak self] in
            var count = 0, skipped = 0
            for url in urls {
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                let ext = url.pathExtension.lowercased()
                let folder: URL
                switch ext {
                case PluginPreset.fileExtension: folder = presets
                case "dbpatch", "dbstack": folder = patches
                case "dbchain": folder = chains
                default: skipped += 1; continue
                }
                let wait = FileLoading.makeLocal(url, ticket: LoadTicket())
                guard wait == .local, ImportLimits.refusal(url, kind: .preset) == nil,
                      let data = try? Data(contentsOf: url) else { skipped += 1; continue }
                let target = folder.appendingPathComponent(url.lastPathComponent)
                if (try? data.write(to: target, options: .atomic)) != nil { count += 1 } else { skipped += 1 }
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.patchListVersion += 1
                self.flash("IMPORTED \(count) FILE\(count == 1 ? "" : "S")" + (skipped > 0 ? " · \(skipped) SKIPPED (NOT A DAWBREAKER PRESET, PATCH OR CHAIN, OR TOO BIG)" : ""))
            }
        }
    }
}
