// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Session: Create New Track (UI/NewTrackPanel.swift, rules in Model/NewTrackPlan.swift)
//
// One call makes any number of MIDI tracks, audio tracks or step sequencers in ONE undo step,
// with the choices from the type's options page (••• on its card):
//   MIDI       Patch / Instrument (default for new, a patch, or any instrument by developer
//              folder), MIDI Input (All or one keyboard), Open Browser + Type, Open Play Surface
//   Audio      Device, Format (Mono / Stereo), Channel (Input 1 / Input 2), Ascending, Patch
//              (default for new, none, factory or yours), Open Browser + Type
//   Sequencer  Kit, Open Browser + Type, Open Editor (the Step Sequencer window)
// The new tracks are selected, the first one focused and brought into view.

/// The options pages' choices, kept for the next time (UserDefaults, this iPad).
struct NewTrackOptions: Codable, Equatable {
    // MIDI
    /// The patch new MIDI tracks load (a `PatchDefaults` ref); "" = none picked.
    var midiPatch: String = ""
    /// The instrument new MIDI tracks load when no patch is picked; nil = the default for new
    /// (Set as Default for New, else MS26: an instrument slot is never left empty).
    var instrument: PluginSource? = nil
    /// MIDI Input: the one keyboard / controller the tracks take (nil = All).
    var midiInputDevice: String? = nil
    var midiOpenBrowser = false
    var midiBrowserPage = "Plug-in Presets"
    var openPlaySurface = false

    // Audio
    /// Mono or Stereo; nil = what the patch says (Input 1-2 when it says nothing).
    var format: NewTrackFormat? = nil
    /// Mono: the first track's input (Input 1 or Input 2).
    var monoInput: InputChannels = .left
    /// Mono, several tracks: each next track one input higher.
    var ascending = false
    /// The patch new audio tracks load: nil = the default for new, "" = none, else a `PatchDefaults` ref.
    var audioPatch: String? = nil
    var audioOpenBrowser = false
    var audioBrowserPage = "Audio Patches"

    // Sequencer
    /// The kit the new step sequencers load (nil = the first kit).
    var kitID: String? = nil
    var seqOpenBrowser = false
    var seqBrowserPage = "Samples"
    /// The Step Sequencer window opens on the first new one (as + › Step Sequencer always did).
    var openEditor = true

    static let key = "newtrack.options"

    static func load() -> NewTrackOptions {
        guard let data = UserDefaults.standard.data(forKey: key),
              let o = try? JSONDecoder().decode(NewTrackOptions.self, from: data) else { return NewTrackOptions() }
        return o
    }

    /// Always begin a new carousel with the saved audio default when configured.
    /// The user can still pick another patch or No Patch for this creation.
    static func loadForCreation() -> NewTrackOptions {
        var options = load()
        if !AppSettings.shared.defaultAudioPatch.isEmpty {
            options.audioPatch = nil
            options.format = nil
        }
        return options
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Self.key) }
    }
}

extension Session {
    // MARK: What the cards show

    /// The patch new MIDI tracks load with these options, if any.
    func newMIDIPatch(_ o: NewTrackOptions) -> ChannelStripSetting? {
        if !o.midiPatch.isEmpty { return patch(ref: o.midiPatch) }
        return o.instrument == nil ? defaultPatch(for: .midi) : nil
    }

    /// The MIDI card's line: the patch or instrument new MIDI tracks start with ("MS26").
    func newMIDISound(_ o: NewTrackOptions) -> String {
        if let p = newMIDIPatch(o) { return p.name }
        return (o.instrument ?? Session.defaultInstrument).displayName
    }

    /// The patch new audio tracks load with these options, if any.
    func newAudioPatch(_ o: NewTrackOptions) -> ChannelStripSetting? {
        guard let ref = o.audioPatch else { return defaultPatch(for: .audio) }
        return ref.isEmpty ? nil : patch(ref: ref)
    }

    /// The format new audio tracks get: the one picked, else the patch's input's.
    func newAudioFormat(_ o: NewTrackOptions) -> NewTrackFormat {
        o.format ?? NewTrackFormat.of(newAudioPatch(o)?.audioInput ?? .stereo)
    }

    /// The mono input the first new audio track gets: the one picked, else the patch's.
    func newAudioMonoInput(_ o: NewTrackOptions) -> InputChannels {
        if o.format == nil, let input = newAudioPatch(o)?.audioInput, input != .stereo { return input }
        return o.monoInput == .stereo ? .left : o.monoInput
    }

    /// The Audio card's line: the device input, then the patch ("iPad Microphone · VOCAL").
    func newAudioSummary(_ o: NewTrackOptions) -> String {
        newAudioPatch(o).map { "\(inputDeviceName) · \($0.name)" } ?? inputDeviceName
    }

    /// Every AUv3 instrument developer's folder without Danger Audio's own apps (those sit in
    /// the Danger Audio folder): Create New Track's and New Tape's instrument menus.
    var otherInstrumentDevelopers: [PluginCompany] {
        let stock = Set(StockCatalog.entries(.instrument, registry: plugins).map(\.source))
        return plugins.instruments
            .map { PluginCompany(name: $0.name, plugins: $0.plugins.filter { !stock.contains(.auv3($0.component)) }) }
            .filter { !$0.plugins.isEmpty }
    }

    /// The kit new step sequencers load.
    func newSequencerKit(_ o: NewTrackOptions) -> DrumKit? { DrumKitLibrary.kit(o.kitID) ?? DrumKitLibrary.kits.first }

    // MARK: Creating

    /// Construct MIDI/audio tracks without modifying the current song or the engine.
    /// New Tape uses the same factory before its first atomic save.
    func plannedPlainTracks(_ type: NewTrackType, count n: Int, options o: NewTrackOptions,
                            startingAt firstNumber: Int) -> [Track] {
        var added: [Track] = []
        switch type {
        case .midi:
            let patch = newMIDIPatch(o)
            let names = NewTrackNames.numbered("MIDI", from: firstNumber, count: n)
            for i in 0..<n {
                var t = Track(name: names[i], kind: .midi)
                t.color = .green
                if let patch {
                    patch.apply(to: &t)
                    t.name = n == 1 ? patch.name.uppercased() : "\(patch.name.uppercased()) \(i + 1)"
                } else if let source = o.instrument {
                    t.instrument = InstrumentSlot(source: source)
                    t.name = n == 1 ? source.displayName.uppercased() : "\(source.displayName.uppercased()) \(i + 1)"
                } else {
                    equipNewInstrumentTrack(&t)
                }
                // Never an empty instrument slot (a patch without one, a plug-in gone missing).
                if t.instrument == nil { t.instrument = InstrumentSlot(source: Session.defaultInstrument) }
                t.midiInputDevice = o.midiInputDevice
                added.append(t)
            }
        case .audio:
            let patch = newAudioPatch(o)
            let names = NewTrackNames.numbered("AUDIO", from: firstNumber, count: n)
            let inputs = NewTrackInputs.plan(count: n, format: newAudioFormat(o), first: newAudioMonoInput(o),
                                             ascending: o.ascending, deviceChannels: AudioDevices.inputChannels)
            for i in 0..<n {
                var t = Track(name: names[i], kind: .audio)
                t.color = .blue
                patch?.apply(to: &t)
                t.audioInput = inputs[i]
                added.append(t)
            }
        case .sequencer: return []
        }
        return added
    }

    /// Create New Track: `count` tracks of `type` (1 and up, no upper limit) at the bottom, all
    /// in one undo step. They come out selected, the first one focused and in view; then the
    /// Library, Play Surface or Step Sequencer window opens as the options say. Returns the new
    /// tracks' ids (a step sequencer's main only).
    @discardableResult
    func createNewTracks(_ type: NewTrackType, count: Int, options o: NewTrackOptions) -> [UUID] {
        let n = max(1, count)
        var added: [Track] = []
        var ids: [UUID] = []
        switch type {
        case .midi, .audio:
            added = plannedPlainTracks(type, count: n, options: o, startingAt: project.tracks.count + 1)
            ids = added.map(\.id)
        case .sequencer:
            guard let kit = newSequencerKit(o) else { flash("NO KITS FOUND IN THIS BUILD"); return [] }
            for i in 0..<n {
                var main = newSeqMain(offset: i)
                main.sequencer?.kitID = kit.id
                let rows = SequencerLanes.kitLanes(kit, mainID: main.id, firstColor: 1, keyRoot: project.key.root)
                guard !rows.isEmpty else { flash("COULDN'T READ THE KIT'S SOUNDS"); return [] }
                added.append(main)
                added.append(contentsOf: rows)
                ids.append(main.id)
            }
        }
        let tracks = added
        edit("Add \(type.counted(n).lowercased())") { p in
            p.tracks.append(contentsOf: tracks)
            if type == .sequencer { p.normalizeStacks() }
        }
        guard let first = ids.first, project.track(first) != nil else { return [] }
        focusTrack(first)
        if ids.count > 1 { selectedTrackIDs = Set(ids) }
        afterCreating(type, first: first, options: o)
        let what = type == .sequencer ? newSequencerKit(o)?.name.uppercased() ?? "" : (type == .midi ? newMIDISound(o).uppercased() : inputDeviceName.uppercased())
        flash("\(type.counted(n)) · \(what)")
        return ids
    }

    /// Open Browser / Open Play Surface / Open Editor, as the type's options say.
    private func afterCreating(_ type: NewTrackType, first: UUID, options o: NewTrackOptions) {
        switch type {
        case .midi:
            if o.midiOpenBrowser { libraryOpenPage(o.midiBrowserPage) }
            if o.openPlaySurface && !playSurfaceOpen { playSurfaceOpen = true }
        case .audio:
            if o.audioOpenBrowser { libraryOpenPage(o.audioBrowserPage) }
        case .sequencer:
            if o.seqOpenBrowser { libraryOpenPage(o.seqBrowserPage) }
            if o.openEditor { openSequencerWindow(first) }
        }
    }
}
