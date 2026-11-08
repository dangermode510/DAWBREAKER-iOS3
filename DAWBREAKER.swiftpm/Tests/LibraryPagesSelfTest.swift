// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: Library pages (R LIBRARY PAGES)
//
// Plug-in presets save and load (same slot, one undo step), Favorites keep ids, imported
// loops read a tempo from the name, imported names never overwrite, a learned Library item id
// is the same one the page's menu stars.

@MainActor extension SelfTest {
    static func libraryPagesRegressions(_ check: (Bool, String) -> Void) {
        check(ImportedSounds.tempo(inName: "Funk Drums 96 BPM") == 96 && ImportedSounds.tempo(inName: "loop_120bpm") == 120
              && ImportedSounds.tempo(inName: "Kick 909") == nil, "R LIBRARY PAGES: a loop's tempo comes from its name")
        check(LibraryFavorites.pluginID(.internalModule(typeID: "danger.trim"), kind: .audioEffect) == "module.danger.trim"
              && LibraryFavorites.pluginID(.internalModule(typeID: PrismEQStock.descriptor.typeID), kind: .audioEffect) == "stock." + PrismEQStock.descriptor.typeID,
              "R LIBRARY PAGES: a plug-in's favorite id matches its Library item")

        // Favorites keep their order (newest first) and toggle.
        let fav = LibraryFavorites.shared
        let id = "selftest.\(UUID().uuidString)"
        fav.add(id)
        check(fav.ids.first == id && fav.contains(id), "R LIBRARY PAGES: a new favorite is listed first")
        fav.toggle(id)
        check(!fav.contains(id), "R LIBRARY PAGES: toggling a favorite again removes it")

        // A file name already taken gets a number.
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-LIB-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let kick = dir.appendingPathComponent("Kick.wav")
        FileManager.default.createFile(atPath: kick.path, contents: Data([1]))
        check(ImportedSounds.free(kick).lastPathComponent == "Kick 2.wav", "R LIBRARY PAGES: an import never overwrites a sound")

        // Plug-in presets: save TRIM at +6 dB, move it, load the preset back.
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: dir.appendingPathComponent("store", isDirectory: true)))
        let track = Track(name: "PRESET", kind: .audio)
        s.edit("Self-test presets") { $0.tracks.append(track) }
        _ = s.loadEffect(.internalModule(typeID: "danger.trim"), channelID: track.id, into: nil)
        guard let instance = s.project.track(track.id)?.rack.loaded.first?.instanceID else { check(false, "R LIBRARY PAGES: TRIM loads"); return }
        s.setParameter(instance: instance, TrimProcessor.P.input, value: 6)
        let name = "Self-test \(UUID().uuidString.prefix(6))"
        s.savePluginPreset(instance: instance, name: name)
        guard let preset = s.pluginPresets(for: instance).first(where: { $0.name == name }) else { check(false, "R LIBRARY PAGES: the preset is saved for TRIM"); return }
        defer { PluginPresetStore.delete(preset) }
        s.setParameter(instance: instance, TrimProcessor.P.input, value: -3)
        s.loadPluginPreset(preset, instance: instance)
        let slot = s.project.track(track.id)?.rack.slot(withInstance: instance)?.slot
        check(slot?.parameters[TrimProcessor.P.input] == 6, "R LIBRARY PAGES: loading the preset brings TRIM back to +6 dB on the same slot")
        s.undo()
        check(s.project.track(track.id)?.rack.slot(withInstance: instance)?.slot.parameters[TrimProcessor.P.input] == -3,
              "R LIBRARY PAGES: loading a preset is one undo step")
        check(LibraryIndex.savedItems(patches: [], stacks: [], chains: []).contains { $0.id == LibraryFavorites.presetID(preset) },
              "R LIBRARY PAGES: the preset is in the Library (search and Favorites)")
    }
}
