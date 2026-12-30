// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: audio tracks through a Session (R AUDIO TRACK)
//
// On a throw-away session: an audio track holds Audio FX only (no MIDI FX or instrument, also
// in songs saved before), its Input is one undo step and reaches the graph, an audio patch keeps
// Input Monitoring and the Input, factory audio patches load, Set as Default for New loads on
// every new audio track, rename / delete carry the default. The pure rules: AudioTrackSelfTest.

@MainActor extension SelfTest {
    static func audioTrackRegressions(_ check: (Bool, String) -> Void) {
        AudioTrackSelfTest.run(check)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-AT-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ProjectStore(root: folder)
        let s = Session(engine: AudioEngine(), store: store)
        let app = AppSettings.shared
        let savedDefaults = (app.defaultAudioPatch, app.defaultInstrumentPatch)
        let savedNewTrackOptions = UserDefaults.standard.data(forKey: NewTrackOptions.key)
        defer {
            app.defaultAudioPatch = savedDefaults.0; app.defaultInstrumentPatch = savedDefaults.1
            if let savedNewTrackOptions { UserDefaults.standard.set(savedNewTrackOptions, forKey: NewTrackOptions.key) }
            else { UserDefaults.standard.removeObject(forKey: NewTrackOptions.key) }
        }

        // Audio FX only.
        let vox = s.addTrack(kind: .audio)
        func track(_ id: UUID) -> Track? { s.project.track(id) }
        check(track(vox)?.supportsInstrument == false && track(vox)?.rack.loaded.isEmpty == true,
              "R AUDIO TRACK: a new audio track holds Audio FX only and starts empty (a self-test store has no defaults)")
        check(s.addToSelectedTrack(.internalModule(typeID: QuickSamplerStock.typeID), kind: .instrument).contains("cannot hold"),
              "R AUDIO TRACK: an instrument is refused on an audio track")
        _ = s.loadMidiEffect(.internalModule(typeID: MidiEffectCatalog.all[0].typeID), channelID: vox, into: nil)
        check(track(vox)?.midiRack.loadedCount == 0, "R AUDIO TRACK: MIDI FX are refused on an audio track")
        var old = Track(name: "OLD", kind: .audio)
        old.instrument = InstrumentSlot(source: .internalModule(typeID: QuickSamplerStock.typeID))
        old.midiRack.slots[0] = MidiSlot(source: .internalModule(typeID: MidiEffectCatalog.all[0].typeID))
        if let data = try? JSONEncoder().encode(old), let back = try? JSONDecoder().decode(Track.self, from: data) {
            check(back.instrument == nil && back.midiRack.loadedCount == 0 && back.audioInput == .stereo,
                  "R AUDIO TRACK: an audio track saved with MIDI FX or an instrument opens with Audio FX only, Input 1-2")
        } else { check(false, "R AUDIO TRACK: an old audio track must decode") }
        var keys = Track(name: "KEYS", kind: .midi)
        keys.instrument = InstrumentSlot(source: .internalModule(typeID: QuickSamplerStock.typeID))
        if let data = try? JSONEncoder().encode(keys), let back = try? JSONDecoder().decode(Track.self, from: data) {
            check(back.instrument != nil, "R AUDIO TRACK: a software instrument track keeps its instrument")
        }

        // One height for every track: a vertical zoom resizes audio and software instrument
        // headers together, and a track added later comes in at that height.
        let keysRow = s.addTrack(kind: .midi)
        s.scaleLaneHeights(by: 0.5)
        let later = s.addTrack(kind: .audio)
        let heights = Set(s.project.tracks.map(\.laneHeight) + [s.project.master.laneHeight])
        check(heights == [s.project.laneHeight] && s.project.laneHeight == LaneHeights.zoomed(LaneHeights.standard, by: 0.5)
              && track(later)?.laneHeight == track(keysRow)?.laneHeight,
              "R AUDIO TRACK: audio track headers resize with every other track header, one shared height (got \(heights.sorted()))")
        s.scaleLaneHeights(by: 2)

        // The I key (Input Monitoring) on every audio track's header, before R.
        check(Session.defaultHeaderButtons.contains(.input), "R AUDIO TRACK: track headers show the I key by default")
        let oldList = [Session.HeaderButton.mute.rawValue, Session.HeaderButton.record.rawValue]
        check(FreezeHeaderDefault.migrate(saved: oldList, migrated: false, freeze: Session.HeaderButton.input.rawValue).names?.contains(Session.HeaderButton.input.rawValue) == true
              && FreezeHeaderDefault.migrate(saved: oldList, migrated: true, freeze: Session.HeaderButton.input.rawValue).names == oldList,
              "R AUDIO TRACK: a header list saved before the I key was a default gets it once; hidden again later, it stays hidden")

        // The Input.
        s.setAudioInput(vox, .left)
        check(track(vox)?.audioInput == .left, "R AUDIO TRACK: Input 1 is set on the track")
        let side = s.engine.uiSnapshot?.tracks.first { $0.node.id == vox }?.inputSide
        check(side == InputChannels.left.rawValue, "R AUDIO TRACK: the graph hears the track's Input (got \(side.map(String.init) ?? "none"))")
        s.undo()
        check(track(vox)?.audioInput == .stereo, "R AUDIO TRACK: setting the Input is one undo step")
        check(track(vox).map { s.mixerStrip($0).input } == .stereo && s.mixerStrip(Track(name: "M", kind: .midi)).input == nil,
              "R AUDIO TRACK: an audio strip has the Input slot, a MIDI strip doesn't")
        check(s.pluginSlotRows(for: [vox]).sourceRow, "R AUDIO TRACK: a mixer with an audio track keeps the Input / Instrument row")

        // A patch keeps Input Monitoring and the Input.
        s.setMonitor(vox, .on)
        s.setAudioInput(vox, .right)
        _ = s.loadEffect(.internalModule(typeID: "danger.trim"), channelID: vox, into: nil)
        s.saveChannelPatch(vox, name: "AT Vox")
        guard let patch = s.savedPatches.first(where: { $0.name == "AT Vox" }) else { check(false, "R AUDIO TRACK: the audio patch is saved"); return }
        check(!patch.isInstrumentPatch && patch.monitor == .on && patch.audioInput == .right,
              "R AUDIO TRACK: an audio patch saves Input Monitoring and the Input")
        let plain = s.addTrack(kind: .audio)
        s.loadChannelPatch(patch, onto: plain)
        check(track(plain)?.monitor == .on && track(plain)?.audioInput == .right && track(plain)?.rack.loaded.count == 1,
              "R AUDIO TRACK: loading the patch brings its plug-ins, Input Monitoring and Input")

        // Set as Default for New (the app's store only: this test asks for it).
        store.usesAppDefaults = true
        app.defaultInstrumentPatch = ""        // put back by the defer above
        var previousOptions = NewTrackOptions.load()
        previousOptions.audioPatch = "" // A remembered "No Patch" used to conceal the new default.
        previousOptions.format = .stereo
        previousOptions.save()
        s.setDefaultPatch(PatchDefaults.user("AT Vox"), for: .audio)
        check(NewTrackOptions.load().audioPatch == nil && NewTrackOptions.load().format == nil,
              "R AUDIO TRACK: setting the default clears an old carousel patch override")
        let reloaded = ProjectStore(root: folder).listPatches().first { $0.name == "AT Vox" }
        check(reloaded?.monitor == .on && reloaded?.audioInput == .right && reloaded?.rack.loaded.count == 1,
              "R AUDIO TRACK: fresh disk store reads back the saved chain")
        s.setDefaultPatch(PatchDefaults.user("DOES NOT EXIST"), for: .audio)
        check(s.defaultPatch(for: .audio)?.name == "AT Vox", "R AUDIO TRACK: missing patch cannot erase default")
        // An explicit, one-off "No Patch" choice must not override the default
        // on the next New Track opening.
        var oneOff = NewTrackOptions.load()
        oneOff.audioPatch = ""
        oneOff.save()
        let carousel = s.createNewTracks(.audio, count: 2, options: NewTrackOptions.loadForCreation())
        check(carousel.count == 2 && carousel.allSatisfy { track($0)?.monitor == .on && track($0)?.audioInput == .right && track($0)?.rack.loaded.count == 1 },
              "R AUDIO TRACK: carousel loads the selected default with its input and monitoring")
        let fresh = s.addTrack(kind: .audio)
        check(track(fresh)?.monitor == .on && track(fresh)?.audioInput == .right && track(fresh)?.rack.loaded.count == 1,
              "R AUDIO TRACK: a new audio track starts with the default patch, Input Monitoring and Input included")
        check(track(s.addTrack(kind: .midi))?.rack.loaded.isEmpty == true, "R AUDIO TRACK: the audio default doesn't reach software instrument tracks")
        s.renameChannelPatch(patch, to: "AT Lead")
        check(app.defaultAudioPatch == PatchDefaults.user("AT Lead") && s.defaultPatch(for: .audio)?.name == "AT Lead",
              "R AUDIO TRACK: renaming the default patch keeps it the default")
        if let renamed = s.savedPatches.first(where: { $0.name == "AT Lead" }) { s.deleteChannelPatch(renamed) }
        check(app.defaultAudioPatch.isEmpty && s.defaultPatch(for: .audio) == nil, "R AUDIO TRACK: deleting the default patch clears the default")

        s.saveAudioPatchAsDefault(vox, name: "AT Default")
        check(s.defaultPatch(for: .audio)?.name == "AT Default" && s.savedPatches.contains { $0.name == "AT Default" },
              "R AUDIO TRACK: Save as Default persists current audio track first")
        s.saveAudioPatchAsDefault(vox, name: "invalid\\name")
        check(s.defaultPatch(for: .audio)?.name == "AT Default",
              "R AUDIO TRACK: failed Save as Default leaves the previous setting")
        if let saved = s.savedPatches.first(where: { $0.name == "AT Default" }) { s.deleteChannelPatch(saved) }

        // Factory audio patches.
        check(!FactoryChains.audioPatchChains.isEmpty && FactoryChains.audioPatchChains.allSatisfy { !$0.audioPatch.isInstrumentPatch && !$0.audioPatch.rack.loaded.isEmpty },
              "R AUDIO TRACK: every factory audio patch is an Audio FX chain")
        let vocalPatches = FactoryChains.stockVocals + FactoryChains.stockVocalExpansion + [FactoryChains.stockVoiceOver]
        check(vocalPatches.count == 121 && Set(vocalPatches.map(\.id)).count == 121,
              "R AUDIO TRACK: 120 vocal styles and one voice-over, unique IDs")
        let expansion = FactoryChains.stockVocalExpansion
        check(expansion.count == 100 &&
              expansion.filter { $0.name.hasPrefix("Hip-Hop ·") }.count == 20 &&
              expansion.filter { $0.name.hasPrefix("Rap ·") || $0.name.hasPrefix("Rap / Trap ·") }.count == 20 &&
              expansion.filter { $0.name.hasPrefix("R&B ·") }.count == 20 &&
              expansion.filter { $0.folder == "VOCALS · AD-LIBS" }.count == 15 &&
              expansion.filter { $0.folder == "VOCALS · CREATIVE" }.count == 25,
              "R AUDIO TRACK: exactly 100 expansion patches with the requested genre split")
        // The signature styles: eighteen, in their own folder. They and the eight artist leads are
        // built on the classic recording chain, in order: VINTAGE CONSOLE EQ (class-A pre), OPTICAL,
        // the FET and / or OPTO, CONSOLE E; then the de-esser and a reverb or delay.
        let signature = FactoryChains.signatureStyles
        let artistIDs: Set<String> = ["vox.gunna", "vox.thug", "vox.future", "vox.don", "vox.chris", "vox.laroi", "vox.yeat", "vox.sza"]
        let artists = FactoryChains.stockVocals.filter { artistIDs.contains($0.id) } + signature
        let space: Set<String> = ["danger.halo", "danger.studiotapedelay", "danger.studiostereodelay"]
        func classicChain(_ c: FactoryChain) -> Bool {
            let types = c.modules.map(\.typeID)
            guard let pre = types.firstIndex(of: "danger.studioconsoleeq"), let optical = types.firstIndex(of: "danger.optical"),
                  let strip = types.firstIndex(of: "danger.consoleechannel") else { return false }
            let levelers = types.indices.filter { types[$0] == "danger.fet" || types[$0] == "danger.opto" }
            return pre < optical && !levelers.isEmpty && levelers.allSatisfy { optical < $0 && $0 < strip }
                && types.contains("danger.studiodeesser") && types.contains { space.contains($0) }
        }
        check(signature.count == 18 && Set(signature.map(\.id)).count == 18 && signature.allSatisfy { $0.folder == "VOCALS · SIGNATURE" }
              && FactoryChains.audioPatchChains.filter { $0.folder == "VOCALS · SIGNATURE" }.count == 18,
              "R AUDIO TRACK: 18 signature vocal styles in their own folder")
        check(artists.count == 26 && artists.allSatisfy(classicChain),
              "R AUDIO TRACK: every artist vocal style runs class-A pre, OPTICAL, FET / OPTO, CONSOLE E, de-esser and space, in that order")
        for chain in vocalPatches + signature {
            let rack = chain.audioPatch.rack
            check(rack.efxLoaded.isEmpty && rack.quickLoaded.count == chain.modules.count,
                  "R AUDIO TRACK: \(chain.name) uses standalone Audio FX only, no missing slots")
            for (slot, module) in zip(rack.quickLoaded, chain.modules) {
                let d = KitEffects.all.first { $0.typeID == module.typeID }
                let state = KitState.decoded(slot.auState)
                check(slot.source.internalTypeID == module.typeID && state != nil &&
                      module.values.allSatisfy { key, value in
                          guard let spec = d?.spec(key) else { return false }
                          return value >= spec.minimum && value <= spec.maximum && state?.values[key] == spec.clamped(value)
                      }, "R AUDIO TRACK: \(chain.name) saves real parameters on \(module.typeID)")
            }
        }
        if let chain = FactoryChains.audioPatchChains.first {
            s.setDefaultPatch(PatchDefaults.factory(chain.id), for: .audio)
            let f = s.addTrack(kind: .audio)
            check(track(f)?.rack.loaded.count == chain.audioPatch.rack.loaded.count, "R AUDIO TRACK: a factory audio patch can be the default for new audio tracks")
            let n = s.newTrack(with: chain.audioPatch)
            check(track(n)?.kind == .audio && track(n)?.name == chain.name.uppercased(), "R AUDIO TRACK: New Track with Patch makes an audio track named after it")
        }
        store.usesAppDefaults = false
    }
}
