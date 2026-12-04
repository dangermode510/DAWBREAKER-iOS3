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

        // A/B compare (Model/PluginCompare.swift): B starts as A, swaps hear each bank, one undo each.
        func trim() -> Double? { s.project.track(track.id)?.rack.slot(withInstance: instance)?.slot.parameters[TrimProcessor.P.input] }
        s.toggleCompareAB(instance: instance)                                   // B = copy of A (-3)
        check(s.pluginCompare[instance]?.onB == true && trim() == -3, "R A/B: the first press makes B a copy of A, playing")
        s.setParameter(instance: instance, TrimProcessor.P.input, value: 4)      // B = +4
        s.toggleCompareAB(instance: instance)
        check(s.pluginCompare[instance]?.onB == false && trim() == -3, "R A/B: swapping plays A as it was")
        s.toggleCompareAB(instance: instance)
        check(s.pluginCompare[instance]?.onB == true && trim() == 4, "R A/B: swapping again plays B's edit")
        s.undo()
        check(trim() == -3 && s.pluginCompare[instance]?.onB == true, "R A/B: a swap is one undo step (the banks stay)")
        s.copyCompareToOther(instance: instance)
        check(s.pluginCompare[instance]?.other.parameters[TrimProcessor.P.input] == -3, "R A/B: Copy puts what plays into the other bank")
        // Loading the module may already have opened its window. Start a fresh window lifetime.
        s.forgetPluginOpened(instance)
        s.notePluginOpened(instance)
        s.setParameter(instance: instance, TrimProcessor.P.input, value: 9)
        s.toggleCompareOpened(instance: instance)
        check(trim() == -3 && s.comparingOpened.contains(instance), "R A/B: Compare with Opened plays the plug-in as its window opened")
        s.toggleCompareOpened(instance: instance)
        check(trim() == 9 && !s.comparingOpened.contains(instance), "R A/B: pressed again, the edits come back")
        s.forgetPluginOpened(instance)

        // Global FX bypass (Model/GlobalFXBypass.swift): every Audio FX out, the song untouched.
        let wasBypassed = s.project.track(track.id)?.rack.slot(withInstance: instance)?.slot.bypassed
        let originalBypass = s.engine.moduleNode(instance)?.appliedBypass
        s.toggleGlobalFXBypass()
        check(s.engine.globalFXBypass && s.engine.moduleNode(instance)?.appliedBypass == true,
              "R FX BYPASS: the FX key takes every Audio FX out")
        check(s.project.track(track.id)?.rack.slot(withInstance: instance)?.slot.bypassed == wasBypassed,
              "R FX BYPASS: the slot's own bypass is not changed")
        s.toggleGlobalFXBypass()
        check(!s.engine.globalFXBypass && originalBypass != nil && s.engine.moduleNode(instance)?.appliedBypass == originalBypass, "R FX BYPASS: pressed again, the effects are back")
        s.fxBypassPressed()
        check(s.fxBypassed, "R FX BYPASS: holding the key bypasses at once")
        s.fxBypassPressedAt = ProcessInfo.processInfo.systemUptime - 1      // held a second
        s.fxBypassReleased()
        check(!s.fxBypassed && !s.fxBypassLatched, "R FX BYPASS: letting go of a hold brings the effects back (momentary)")

        // TRIM lives inside a native 500 RACK. The project stores its child ID, while the
        // face uses a runtime ID; both must resolve to the same live DSP node and saved route.
        guard let savedChild = Series500InsertState.decoded(slot?.auState).bays.compactMap({ $0 }).first,
              let rack = s.engine.stockInstance(for: instance) as? Series500InsertInstance,
              let runtimeChild = rack.runtimeID(for: savedChild.instanceID) else {
            check(false, "R MODULATION: TRIM has a saved child and a runtime node"); return
        }
        let trimInput = AutomationTarget.parameter(instance: savedChild.instanceID, id: TrimProcessor.P.input)
        let faceInput = AutomationTarget.parameter(instance: runtimeChild, id: TrimProcessor.P.input)
        check(s.channelHolding(instance: runtimeChild) == track.id
              && s.savedSeries500Target(faceInput, channel: track.id) == trimInput,
              "R MODULATION: the face's runtime child resolves to the project's saved child")
        s.toggleMIDILearn()
        s.learnTouched(faceInput, instance: runtimeChild)
        check(s.learnTarget == .channel(track.id, trimInput),
              "R MODULATION: MIDI Learn saves the 500 RACK child's project ID")
        s.toggleMIDILearn()
        s.beginGesture()
        s.setParameter(instance: runtimeChild, TrimProcessor.P.input, value: 1)
        s.endGesture(label: "Self-test TRIM")
        let storedChild = s.project.track(track.id)?.rack.slot(withInstance: instance)?.slot.auState
        check(Series500InsertState.decoded(storedChild).bays.compactMap({ $0 }).first?.parameters[TrimProcessor.P.input] == 1,
              "R MODULATION: the face changes the saved 500 RACK child parameter")
        if let current = s.project.track(track.id) {
            check(s.automationTargets(current).contains(trimInput)
                  && s.automationLabel(trimInput, in: current).contains("TRIM"),
                  "R MODULATION: a 500 RACK child's parameter is offered and named for automation")
        }
        guard let macro = s.addModSource(track.id, .macro) else { check(false, "R MODULATION: a MACRO is added"); return }
        check(s.modulationRange(track.id, trimInput) != nil && s.modulationRange(track.id, faceInput) != nil,
              "R MODULATION: TRIM's input has a range to modulate")
        check(s.connectModulation(track.id, source: macro, to: faceInput, depth: 0.5)
              && s.engine.modulationPlans[track.id] != nil
              && s.engine.modulationTargets[track.id]?.contains(trimInput) == true
              && s.modRoutes(track.id, to: faceInput).count == 1,
              "R MODULATION: a route builds the track's plan")
        check(!s.connectModulation(track.id, source: macro, to: trimInput), "R MODULATION: the same route twice is refused")
        s.undo()
        check(s.project.track(track.id)?.modulation.routes.isEmpty == true && s.engine.modulationPlans[track.id] == nil,
              "R MODULATION: a route is one undo step, and with no routes the track has no plan")
        s.redo()
        check(s.project.track(track.id)?.modulation.routes.first?.target == trimInput
              && s.engine.modulationPlans[track.id] != nil,
              "R MODULATION: redo restores the saved child route and its audio plan")
        s.undo()
        s.removeModSource(track.id, macro)
        check(s.project.track(track.id)?.modulation.sources.isEmpty == true, "R MODULATION: a source can be removed")
    }

    /// R AUV3 PRESETS: every AUv3's own presets as Library items and Plug-in Presets folders.
    static func auv3PresetRegressions(_ check: (Bool, String) -> Void) {
        AUv3PresetListSelfTest.run(check)
        let f0 = AUv3PresetRecord(number: 0, name: "Init"), f1 = AUv3PresetRecord(number: 1, name: "Big Pad")
        let u = AUv3PresetRecord(number: -1, name: "My Lead")
        let sheet = AUv3PresetListSelfTest.sheet("Synt", maker: "Acme", name: "Acme Synth", factory: [f0, f1], user: [u])
        let empty = AUv3PresetListSelfTest.sheet("Empt", maker: "Acme", name: "Nothing")
        let items = LibraryIndex.auv3PresetItems([sheet, empty])
        let component = AUv3Component(sheet: sheet)
        check(items.count == 3 && items.allSatisfy { $0.group == .presets },
              "R AUV3 PRESETS: every preset of every AUv3 is a Library preset (search, Favorites)")
        check(items.map(\.id) == [f0, f1, u].map { AUv3PresetRef(component: component, kind: .instrument, record: $0).id },
              "R AUV3 PRESETS: an item's id is the id Favorites stores for that preset")
        check(component.fourCharCodes == sheet.key, "R AUV3 PRESETS: a cached plug-in rebuilds the same Audio Unit")

        // Folders: built-in plug-ins first, then AUv3s; inside, factory → saved in the plug-in → yours.
        let mine = PluginPreset(name: "Yours", source: .auv3(component), kind: .instrument)
        let yours = LibraryItem(id: LibraryFavorites.presetID(mine), group: .presets, title: mine.name, subtitle: "", icon: "", action: .pluginPreset(mine))
        let red = LibraryItem(id: "redclip.x", group: .presets, title: "Red", subtitle: "", icon: "", action: .redClipPreset(0))
        let folders = LibraryIndex.presetFolders([yours] + items + [red])
        check(folders.map(\.title) == [RedClipStock.descriptor.displayName, "Acme Synth"],
              "R AUV3 PRESETS: built-in plug-ins' folders come before AUv3 folders")
        check(folders.last?.items.map(\.title) == ["Init", "Big Pad", "My Lead", "Yours"],
              "R AUV3 PRESETS: inside a folder: factory in the plug-in's order, then saved in the plug-in, then yours")
        check(folders.last?.id == LibraryFavorites.pluginID(.auv3(component), kind: .instrument) && folders.last?.isAUv3 == true,
              "R AUV3 PRESETS: an AUv3's folder is that plug-in (yours for it join its own presets)")

        // Undo of a preset load puts the plug-in back: only steps labelled as preset loads.
        check(Session.presetLoadLabel == "Load preset ", "R AUV3 PRESETS: preset loads share one undo label")
        var p = Project()
        var t = Track(name: "AU", kind: .midi)
        let instance = UUID()
        t.instrument = InstrumentSlot(instanceID: instance, source: .auv3(component), auState: Data([1]))
        p.tracks.append(t)
        check(Session.pluginStates(p)[instance] == Data([1]), "R AUV3 PRESETS: a project's plug-in states are found by instance")
    }
}
