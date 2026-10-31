// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Combine
import Foundation

// MARK: - Session: the one place edits go through
//
// The UI never edits `Project` directly and never talks to the engine directly. It asks the
// session, which:
//   1. records the previous project for undo,
//   2. changes the project value,
//   3. tells the engine (a structural change -> new snapshot; a value change -> mailbox),
//   4. schedules an autosave,
//   5. updates the small observable boxes that views watch.
//
// Views watch SMALL objects (`ChannelLive`, `ParameterLive`, `history`), not the session's
// whole `project`, which only changes on structural edits (add/remove/reorder/rename).

final class Session: ObservableObject {
    let engine: AudioEngine
    let store: ProjectStore
    let history = UndoHistory()

    /// The project value. Not published on its own: continuous moves (a fader drag) change
    /// it without redrawing anything but the control's own box. Structural edits bump
    /// `structureVersion`, which is what views that lay out tracks and racks watch.
    private(set) var project: Project
    @Published private(set) var structureVersion = 0
    @Published var selectedChannelID: UUID?
    /// The track whose rack drawer is open, or nil when the drawer is closed.
    @Published var openRackChannelID: UUID?
    /// Which section the drawer shows: green MIDI FX (above the instrument) or blue AUDIO FX.
    @Published var rackSection: PluginKind = .audioEffect
    /// Slots 1-4 or 5-8 shown as full faces in the drawer.
    @Published var rackBank = 0
    /// The left-hand plug-in browser (Y).
    /// The left panel, like Logic's: Browser (Y) or Inspector (I). One at a time; nil = closed.
    enum LeftPanel { case browser, inspector }
    @Published var leftPanel: LeftPanel? = nil
    var browserVisible: Bool {
        get { leftPanel == .browser }
        set { leftPanel = newValue ? .browser : (leftPanel == .browser ? nil : leftPanel) }
    }
    var inspectorVisible: Bool { leftPanel == .inspector }
    func toggleBrowser() { leftPanel = leftPanel == .browser ? nil : .browser }
    func toggleInspector() { leftPanel = leftPanel == .inspector ? nil : .inspector }
    /// Open AUv3 windows, by instance ID (V hides them all).
    @Published var openPluginWindows: [UUID] = []
    /// Short status line for shortcuts that reach features not built yet.
    @Published var transientMessage: String? = nil
    /// The Editors pane (E): the Piano Roll Editor for the selected MIDI track.
    @Published var editorOpen = false
    /// The Mixer in the bottom pane of the Tracks Area (X toggles).
    @Published var mixerPaneOpen = false
    /// The inspector strip + plug-in area in the bottom pane (shown when neither mixer nor editor is).
    /// The plug-in area (MIDI FX | instrument | Audio FX cards) at the bottom when no editor, mixer or play surface is open.
    @Published var pluginAreaOpen = true
    /// Play Surfaces: the on-screen keyboard pane (P). Shares the bottom pane with the editor and mixer.
    @Published var playSurfaceOpen = false
    /// Tracks whose editor (E) shows the Step Sequencer instead of the Piano Roll. The step
    /// sequencer is BreakBoss's own — it is an instrument's editor, not a page of the DAW.
    @Published var stepSequencerTracks: Set<UUID> = []
    /// Set after a drum instrument lands on a track: the shell asks "Open Step Sequencer / Open BreakBoss".
    @Published var instrumentChoice: UUID? = nil
    /// Tracks Area view: horizontal zoom (points per beat) and scroll (beats), vertical scroll (points).
    @Published var pointsPerBeat: Double = 24
    @Published var scrollBeats: Double = 0
    @Published var scrollY: Double = 0
    @Published var selectedRegionID: UUID? = nil
    @Published var trackTool: TrackTool = .pointer
    /// Workspace panel sizes (points), dragged by their grabbers.
    @Published var bottomPaneHeight: Double = 420
    @Published var browserWidth: Double = 300
    @Published private(set) var metronomeOn = false
    let plugins = PluginRegistry()
    private var rollControllers: [UUID: RollController] = [:]
    private var rollSubscriptions: [UUID: AnyCancellable] = [:]
    @Published private(set) var recoveryOffer: Project?
    @Published private(set) var lastSaveError: String?

    private var channelLives: [UUID: ChannelLive] = [:]
    private var parameterLives: [ParameterKey: ParameterLive] = [:]
    private var gestureBefore: Project?

    init(engine: AudioEngine, store: ProjectStore) {
        self.engine = engine
        self.store = store
        project = Project.new()
        if let recovery = store.newestAutosave() {
            recoveryOffer = recovery.project
        }
        selectedChannelID = project.tracks.first?.id
        engine.pluginRegistry = plugins
        engine.audioFolder = store.audioFolder
        engine.pluginStateChanged = { [weak self] in
            guard let self else { return }
            // A plug-in finished loading (or the sample rate changed): rebuild the graph so
            // latency and faces are right. Not an edit, so no undo entry.
            self.engine.apply(self.project)
            self.structureVersion += 1
        }
        ensureRolls()
        engine.apply(project)
        rebuildLives()
        pushMIDITarget()
    }

    /// MIDI from keyboards goes to the armed track if there is one, else the selected track.
    private func pushMIDITarget() {
        let armed = project.tracks.first { $0.recordArmed && $0.instrument != nil }?.id
        engine.post(.midiTarget(armed ?? selectedChannelID))
    }

    // MARK: Observable boxes

    func live(_ channelID: UUID) -> ChannelLive {
        if let l = channelLives[channelID] { return l }
        let l = ChannelLive(track: project.track(channelID) ?? Track(name: "?", kind: .audio))
        channelLives[channelID] = l
        return l
    }

    func live(instance: UUID, parameter: ParameterID) -> ParameterLive {
        let key = ParameterKey(instance: instance, parameter: parameter)
        if let l = parameterLives[key] { return l }
        let l = ParameterLive(value: currentParameterValue(instance: instance, parameter: parameter))
        parameterLives[key] = l
        return l
    }

    private func currentParameterValue(instance: UUID, parameter: ParameterID) -> Double {
        for c in project.allChannels {
            if let found = c.rack.slot(withInstance: instance) {
                let slot = found.slot
                if let spec = slot.descriptor?.spec(parameter) { return slot.parameters.value(for: spec) }
                return slot.parameters[parameter] ?? 0
            }
        }
        return 0
    }

    // MARK: Piano rolls (one per MIDI track)

    /// The roll controller for a MIDI track, made and restored from the track's saved roll
    /// state the first time. nil for anything that is not a MIDI track.
    func rollController(for trackID: UUID) -> RollController? {
        guard let t = project.track(trackID), t.kind == .midi else { return nil }
        if let c = rollControllers[trackID] { return c }
        let c = RollController(engine: engine.roll(for: trackID), isPlugin: true)
        if let data = t.rollData { c.restore(data) }
        rollControllers[trackID] = c
        // Note edits are the roll's own undo; the project autosaves them a moment after they
        // settle, like any other edit.
        rollSubscriptions[trackID] = c.$state
            .dropFirst()
            .debounce(for: .seconds(1.5), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.autosaveRolls() }
        return c
    }

    /// Every MIDI track gets its engine before the graph is built, so the snapshot has it.
    private func ensureRolls() {
        var keep = Set<UUID>()
        for t in project.tracks where t.kind == .midi {
            keep.insert(t.id)
            _ = rollController(for: t.id)
        }
        for id in rollControllers.keys where !keep.contains(id) {
            rollControllers[id] = nil
            rollSubscriptions[id] = nil
        }
        engine.pruneRolls(keeping: keep)
    }

    /// Writes each roll's state into its track (before save / autosave).
    private func collectRollStates() {
        for (id, c) in rollControllers {
            let data = c.stateData()
            project.update(id) { $0.rollData = data }
        }
    }

    private func autosaveRolls() {
        collectRollStates()
        store.scheduleAutosave(project)
    }

    func togglePlaySurface() {
        playSurfaceOpen.toggle()
        if playSurfaceOpen { mixerPaneOpen = false; editorOpen = false }
        flash(playSurfaceOpen ? "PLAY SURFACE" : "PLAY SURFACE CLOSED")
    }

    func toggleMixerPane() {
        mixerPaneOpen.toggle()
        if mixerPaneOpen { editorOpen = false; playSurfaceOpen = false }
    }

    /// The BreakBoss instance on a track, if that is the track's instrument.
    func breakBoss(on trackID: UUID) -> BreakBossInstance? {
        guard let inst = project.track(trackID)?.instrument else { return nil }
        return engine.stockInstance(for: inst.instanceID) as? BreakBossInstance
    }

    func openStepSequencer(_ trackID: UUID) {
        stepSequencerTracks.insert(trackID)
        select(trackID)
        editorOpen = true; mixerPaneOpen = false; playSurfaceOpen = false
    }

    func toggleEditor() {
        editorOpen.toggle()
        if editorOpen { mixerPaneOpen = false; playSurfaceOpen = false }
    }

    func toggleMetronome() {
        metronomeOn.toggle()
        engine.setMetronome(metronomeOn)
        flash(metronomeOn ? "METRONOME ON" : "METRONOME OFF")
    }

    /// R: arm / disarm recording on the selected MIDI track's roll. Recording runs while the
    /// DAW transport plays; audio-track recording arrives in Milestone 4.
    func toggleRecord() {
        guard let id = selectedChannelID, let t = project.track(id) else { flash("SELECT A TRACK TO RECORD"); return }
        guard t.kind == .midi, let c = rollController(for: id) else { flash("AUDIO RECORDING — NOT BUILT YET (MILESTONE 4)"); return }
        c.toggleRecord()
        flash(c.recordArmed || c.isRecording ? "\(t.name): RECORD ARMED — PRESS PLAY" : "\(t.name): RECORD OFF")
    }

    /// True while a roll's musical typing owns the letter keys.
    var typingOwnsKeys: Bool {
        guard editorOpen, let id = selectedChannelID, let c = rollControllers[id] else { return false }
        return c.typingEnabled && c.panel == nil
    }

    private func rebuildLives() {
        for c in project.allChannels {
            live(c.id).update(from: c)
            for s in c.rack.loaded {
                guard let d = s.descriptor else { continue }
                for p in d.parameters {
                    live(instance: s.instanceID, parameter: p.id).value = s.parameters.value(for: p)
                }
                live(instance: s.instanceID, parameter: ParameterLive.dryWetID).value = s.dryWet
            }
        }
    }

    // MARK: The edit funnel

    /// A structural or discrete edit: undoable as one step, applied to the engine as a new
    /// snapshot.
    func edit(_ label: String, _ change: (inout Project) throws -> Void) rethrows {
        var copy = project
        try change(&copy)
        guard copy != project else { return }
        history.push(project, label: label)
        commit(copy)
    }

    private func commit(_ newProject: Project) {
        project = newProject
        ensureRolls()
        engine.apply(project)
        store.scheduleAutosave(newProject)
        rebuildLives()
        structureVersion += 1
        pushMIDITarget()
    }

    func select(_ channelID: UUID?) {
        selectedChannelID = channelID
        pushMIDITarget()
    }

    func undo() {
        guard let p = history.undo(current: project) else { return }
        commit(p)
    }

    func redo() {
        guard let p = history.redo(current: project) else { return }
        commit(p)
    }

    // MARK: Continuous controls (knobs, faders)
    //
    // A gesture is one undo step: `beginGesture` remembers the project, every move updates
    // the value and posts it to the engine, `endGesture` records the undo entry.

    func beginGesture() {
        if gestureBefore == nil { gestureBefore = project }
    }

    func endGesture(label: String) {
        guard let before = gestureBefore else { return }
        gestureBefore = nil
        if before != project {
            history.push(before, label: label)
            store.scheduleAutosave(project)
        }
    }

    func setFader(_ channelID: UUID, decibels: Double) {
        let v = min(max(decibels, -120), 6)
        project.update(channelID) { $0.faderDecibels = v }
        live(channelID).faderDecibels = v
        if let node = engine.uiSnapshot?.channel(channelID) { engine.post(.channelFader(node, decibels: v)) }
    }

    func setPan(_ channelID: UUID, _ pan: Double) {
        let v = min(max(pan, -1), 1)
        project.update(channelID) { $0.pan = v }
        live(channelID).pan = v
        if let node = engine.uiSnapshot?.channel(channelID) { engine.post(.channelPan(node, value: v)) }
    }

    func setTrim(_ channelID: UUID, decibels: Double) {
        let v = min(max(decibels, -24), 24)
        project.update(channelID) { $0.inputTrimDecibels = v }
        live(channelID).trimDecibels = v
        if let node = engine.uiSnapshot?.channel(channelID) { engine.post(.channelTrim(node, decibels: v)) }
    }

    func setSend(_ channelID: UUID, index: Int, level: Double) {
        let v = min(max(level, 0), 1)
        project.update(channelID) { t in
            while t.sendLevels.count < 3 { t.sendLevels.append(0) }
            t.sendLevels[index] = v
        }
        live(channelID).sends[index] = v
        if let node = engine.uiSnapshot?.channel(channelID) { engine.post(.channelSend(node, index: index, level: v)) }
    }

    func setMute(_ channelID: UUID, _ on: Bool) {
        edit(on ? "Mute" : "Unmute") { $0.update(channelID) { $0.mute = on } }
    }

    func setSolo(_ channelID: UUID, _ on: Bool) {
        edit(on ? "Solo" : "Unsolo") { $0.update(channelID) { $0.solo = on } }
    }

    func setArmed(_ channelID: UUID, _ on: Bool) {
        edit(on ? "Arm" : "Disarm") { $0.update(channelID) { $0.recordArmed = on } }
    }

    func setMonitor(_ channelID: UUID, _ mode: MonitorMode) {
        edit("Monitor \(mode.rawValue)") { $0.update(channelID) { $0.monitor = mode } }
    }

    func setColor(_ channelID: UUID, _ color: TrackColor) {
        edit("Track colour") { $0.update(channelID) { $0.color = color } }
    }

    func rename(_ channelID: UUID, _ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces).uppercased()
        guard !trimmed.isEmpty else { return }
        edit("Rename") { $0.update(channelID) { $0.name = trimmed } }
    }

    func setTestSignal(_ channelID: UUID, _ signal: TestSignal?) {
        edit(signal == nil ? "Test signal off" : "Test signal on") { $0.update(channelID) { $0.testSignal = signal } }
    }

    /// Continuous tweak of the test tone (knob drag): straight to the engine, one undo step
    /// per gesture via begin/endGesture.
    func setTestSignalLive(_ channelID: UUID, _ signal: TestSignal) {
        project.update(channelID) { $0.testSignal = signal }
        if let node = engine.uiSnapshot?.channel(channelID) {
            engine.post(.testTone(node, enabled: true, frequencyHz: signal.frequencyHz, levelDecibels: signal.levelDecibels))
        }
    }

    func setMonitorLevel(_ level: Double) {
        let v = min(max(level, 0), 1)
        project.monitorLevel = v
        engine.post(.monitorLevel(v))
    }

    func setTempo(_ tempo: Double) {
        edit("Tempo") { $0.tempo = min(max(tempo, 20), 400) }
    }

    func setKey(root: Int, minor: Bool) {
        edit("Key") { $0.key = MusicalKey(root: root, minor: minor) }
    }

    // MARK: Module parameters

    func setParameter(instance: UUID, _ id: ParameterID, value: Double) {
        var stored = value
        for c in project.allChannels {
            guard let found = c.rack.slot(withInstance: instance) else { continue }
            let index = found.index, slot = found.slot
            if let spec = slot.descriptor?.spec(id) { stored = spec.clamped(value) }
            project.update(c.id) { $0.rack.slots[index]?.parameters[id] = stored }
            break
        }
        live(instance: instance, parameter: id).value = stored
        if let node = engine.uiSnapshot?.slot(instance) { engine.post(.parameter(slot: node, id: id, value: stored)) }
    }

    func setDryWet(instance: UUID, _ value: Double) {
        let v = min(max(value, 0), 1)
        for c in project.allChannels {
            guard let found = c.rack.slot(withInstance: instance) else { continue }
            let index = found.index
            project.update(c.id) { $0.rack.slots[index]?.dryWet = v }
            break
        }
        live(instance: instance, parameter: ParameterLive.dryWetID).value = v
        if let node = engine.uiSnapshot?.slot(instance) { engine.post(.dryWet(slot: node, value: v)) }
    }

    func resetModule(instance: UUID) {
        edit("Reset module") { p in
            for c in p.allChannels {
                guard let found = c.rack.slot(withInstance: instance), let d = found.slot.descriptor else { continue }
                let index = found.index
                p.update(c.id) {
                    $0.rack.slots[index]?.parameters = d.defaults
                    $0.rack.slots[index]?.dryWet = 1
                }
            }
        }
    }

    /// A/B: swap the live settings with the stored alternate. First press copies A to B.
    func toggleAB(instance: UUID) {
        edit("A/B") { p in
            for c in p.allChannels {
                guard let found = c.rack.slot(withInstance: instance) else { continue }
                let index = found.index, slot = found.slot
                p.update(c.id) { t in
                    var s = slot
                    if let alt = s.alternateParameters {
                        s.alternateParameters = s.parameters
                        s.parameters = alt
                    } else {
                        s.alternateParameters = s.parameters
                    }
                    t.rack.slots[index] = s
                }
            }
        }
    }

    // MARK: Rack edits (structural)

    func rackCount(_ channelID: UUID) -> Int { project.track(channelID)?.rack.loadedCount ?? 0 }

    func openRack(_ channelID: UUID, section: PluginKind = .audioEffect) {
        select(channelID)
        openRackChannelID = channelID
        rackSection = section
        rackBank = 0
    }

    func toggleRack(_ channelID: UUID, section: PluginKind) {
        if openRackChannelID == channelID && rackSection == section { closeRack() }
        else { openRack(channelID, section: section) }
    }

    func closeRack() {
        // Closing never unloads anything: the snapshot is untouched.
        openRackChannelID = nil
    }

    @discardableResult
    func loadEffect(_ source: PluginSource, channelID: UUID, into index: Int?) -> Rack.RackError? {
        var error: Rack.RackError?
        edit("Load \(source.displayName)") { p in
            p.update(channelID) { t in
                do {
                    if let index { try t.rack.load(source, into: index) }
                    else { try t.rack.add(source) }
                } catch let e as Rack.RackError { error = e } catch {}
            }
        }
        return error
    }

    @discardableResult
    func loadEffect(typeID: String, channelID: UUID, into index: Int?) -> Rack.RackError? {
        loadEffect(.internalModule(typeID: typeID), channelID: channelID, into: index)
    }

    // MARK: MIDI FX (green slots) and the instrument

    @discardableResult
    func loadMidiEffect(_ source: PluginSource, channelID: UUID, into index: Int?) -> Rack.RackError? {
        var error: Rack.RackError?
        edit("Load MIDI FX \(source.displayName)") { p in
            p.update(channelID) { t in
                do {
                    if let index { try t.midiRack.load(source, into: index) }
                    else { try t.midiRack.add(source) }
                } catch let e as Rack.RackError { error = e } catch {}
            }
        }
        return error
    }

    func removeMidiEffect(channelID: UUID, at index: Int) {
        edit("Remove MIDI FX") { p in p.update(channelID) { try? $0.midiRack.remove(at: index) } }
    }

    func moveMidiEffect(channelID: UUID, from: Int, to: Int) {
        edit("Reorder MIDI FX") { p in p.update(channelID) { try? $0.midiRack.move(from: from, to: to) } }
    }

    func setMidiBypass(channelID: UUID, at index: Int, _ bypassed: Bool) {
        edit(bypassed ? "Bypass MIDI FX" : "Enable MIDI FX") { p in p.update(channelID) { $0.midiRack.slots[index]?.bypassed = bypassed } }
    }

    /// Built-in instruments are `.internalModule(typeID)`; AUv3 instruments are `.auv3`.
    func setInstrument(_ source: PluginSource?, channelID: UUID) {
        edit(source == nil ? "Remove instrument" : "Load \(source!.displayName)") { p in
            p.update(channelID) { t in
                guard t.supportsInstrument else { return }
                if let source { t.instrument = InstrumentSlot(source: source) } else { t.instrument = nil }
            }
        }
    }

    /// Adds `source` to the selected track in the section that fits its kind (browser taps).
    @discardableResult
    func addToSelectedTrack(_ source: PluginSource, kind: PluginKind) -> String {
        guard let id = selectedChannelID ?? project.tracks.first?.id, let t = project.track(id) else { return "No track selected" }
        switch kind {
        case .instrument:
            guard t.supportsInstrument else { return "\(t.name) cannot hold an instrument" }
            setInstrument(source, channelID: id)
            if case .internalModule(let typeID) = source, typeID == "danger.breakboss" { instrumentChoice = id }
            return "\(source.displayName) → \(t.name) INSTRUMENT"
        case .midiEffect:
            guard t.supportsInstrument else { return "\(t.name) cannot hold MIDI FX" }
            if loadMidiEffect(source, channelID: id, into: nil) == .full { return "\(t.name) MIDI FX is full (8/8)" }
            return "\(source.displayName) → \(t.name) MIDI FX"
        case .audioEffect:
            if loadEffect(source, channelID: id, into: nil) == .full { return "\(t.name) AUDIO FX is full (8/8)" }
            return "\(source.displayName) → \(t.name) AUDIO FX"
        }
    }

    // MARK: Regions (Tracks Area)

    var beatsPerBar: Double { Double(max(project.timeSignature.beatsPerBar, 1)) }

    /// Snap a beat to the grid the current zoom shows (bar / beat / quarter-beat).
    func snapBeat(_ beat: Double) -> Double {
        let grid: Double = pointsPerBeat < 8 ? beatsPerBar : (pointsPerBeat < 40 ? 1 : 0.25)
        return max(0, (beat / grid).rounded() * grid)
    }

    func addMidiRegion(trackID: UUID, atBeat: Double, bars: Int = 4) {
        guard let t = project.track(trackID), t.kind == .midi else { return }
        let start = snapBeat(atBeat)
        let region = Region(kind: .midi, name: t.name, startBeats: start, lengthBeats: Double(bars) * beatsPerBar, looped: true)
        edit("Add MIDI region") { $0.update(trackID) { $0.regions.append(region) } }
        selectedRegionID = region.id
        growSong(to: region.endBeats)
    }

    func moveRegion(_ id: UUID, trackID: UUID, toBeat: Double, commit: Bool) {
        let start = snapBeat(toBeat)
        if commit {
            edit("Move region") { $0.update(trackID) { $0.update(region: id) { $0.startBeats = start } } }
        } else {
            project.update(trackID) { $0.update(region: id) { $0.startBeats = start } }
            structureVersion += 1
        }
    }

    /// Trim: drag the start (left) or end (right) edge. The content stays where it was.
    func trimRegion(_ id: UUID, trackID: UUID, leftEdgeTo: Double? = nil, rightEdgeTo: Double? = nil, commit: Bool) {
        func apply(_ r: inout Region) {
            if let x = leftEdgeTo {
                let newStart = min(snapBeat(x), r.endBeats - Region.minimumLengthBeats)
                let delta = newStart - r.startBeats
                r.startBeats = newStart
                r.lengthBeats -= delta
                r.offsetBeats = max(0, r.offsetBeats + delta)
            }
            if let x = rightEdgeTo {
                r.lengthBeats = max(Region.minimumLengthBeats, snapBeat(x) - r.startBeats)
            }
        }
        if commit {
            edit("Trim region") { $0.update(trackID) { $0.update(region: id, apply) } }
        } else {
            project.update(trackID) { $0.update(region: id, apply) }
            structureVersion += 1
        }
        if let r = project.track(trackID)?.region(id) { growSong(to: r.endBeats) }
    }

    /// Loop tool: drag the upper-right handle; the content repeats to fill the length.
    func loopRegion(_ id: UUID, trackID: UUID, rightEdgeTo: Double, commit: Bool) {
        func apply(_ r: inout Region) {
            r.looped = true
            r.lengthBeats = max(Region.minimumLengthBeats, snapBeat(rightEdgeTo) - r.startBeats)
        }
        if commit {
            edit("Loop region") { $0.update(trackID) { $0.update(region: id, apply) } }
        } else {
            project.update(trackID) { $0.update(region: id, apply) }
            structureVersion += 1
        }
        if let r = project.track(trackID)?.region(id) { growSong(to: r.endBeats) }
    }

    func splitRegion(trackID: UUID, atBeat: Double) {
        edit("Split region") { $0.update(trackID) { $0.split(at: snapBeat(atBeat)) } }
    }

    func renameRegion(_ id: UUID, trackID: UUID, _ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        edit("Rename region") { $0.update(trackID) { $0.update(region: id) { $0.name = trimmed } } }
    }

    func deleteRegion(_ id: UUID, trackID: UUID) {
        edit("Delete region") { $0.update(trackID) { $0.regions.removeAll { $0.id == id } } }
        if selectedRegionID == id { selectedRegionID = nil }
    }

    func setRegionMuted(_ id: UUID, trackID: UUID, _ muted: Bool) {
        edit(muted ? "Mute region" : "Unmute region") { $0.update(trackID) { $0.update(region: id) { $0.muted = muted } } }
    }

    func setLaneHeight(_ height: Double) {
        let h = min(max(height, 32), 200)
        project.tracks.indices.forEach { project.tracks[$0].laneHeight = h }
        structureVersion += 1
    }

    private func growSong(to beat: Double) {
        let bars = Int((beat / beatsPerBar).rounded(.up)) + 4
        if bars > project.lengthBars { project.lengthBars = bars }
    }

    /// Copies an audio file into Documents/Audio, registers it and places a region at `beat`
    /// on `trackID` (or on a new audio track when nil).
    func importAudio(from url: URL, trackID: UUID?, atBeat: Double) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let info = AudioClipStore.describe(url) else { flash("COULDN'T READ \(url.lastPathComponent.uppercased())"); return }
        let clipID = UUID()
        let fileName = "\(clipID.uuidString).\(url.pathExtension.isEmpty ? "wav" : url.pathExtension)"
        let target = store.audioFolder.appendingPathComponent(fileName)
        do {
            try FileManager.default.copyItem(at: url, to: target)
        } catch {
            flash("IMPORT FAILED: \(error.localizedDescription)")
            return
        }
        let clip = AudioClip(id: clipID, name: url.deletingPathExtension().lastPathComponent, fileName: fileName,
                             sampleRate: info.sampleRate, frames: info.frames, channels: info.channels)
        let length = clip.lengthBeats(tempo: project.tempo)
        let region = Region(kind: .audio, name: clip.name, startBeats: snapBeat(atBeat), lengthBeats: max(Region.minimumLengthBeats, length),
                            audioClipID: clip.id)
        edit("Import \(clip.name)") { p in
            p.audioClips.append(clip)
            if let trackID, let t = p.track(trackID), t.kind == .audio {
                p.update(trackID) { $0.regions.append(region) }
            } else {
                var track = Track(name: clip.name.uppercased(), kind: .audio)
                track.color = TrackColor.allCases[p.tracks.count % TrackColor.allCases.count]
                track.regions = [region]
                p.tracks.append(track)
            }
        }
        selectedRegionID = region.id
        growSong(to: region.endBeats)
        flash("\(clip.name.uppercased()) IMPORTED")
    }

    // MARK: Plug-in windows

    /// The stock descriptor behind a slot or instrument instance, if it is a built-in.
    func stockDescriptor(for instanceID: UUID) -> StockDescriptor? {
        for c in project.allChannels {
            if let found = c.rack.slot(withInstance: instanceID) { return found.slot.stockDescriptor }
            if let inst = c.instrument, inst.instanceID == instanceID, let t = inst.source.internalTypeID { return StockCatalog.descriptor(for: t) }
        }
        return nil
    }

    func openPluginWindow(_ instanceID: UUID) {
        if !openPluginWindows.contains(instanceID) { openPluginWindows.append(instanceID) }
    }

    func closePluginWindow(_ instanceID: UUID) {
        openPluginWindows.removeAll { $0 == instanceID }
    }

    func hideAllPluginWindows() { openPluginWindows.removeAll() }

    func flash(_ message: String) {
        transientMessage = message
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            if self?.transientMessage == message { self?.transientMessage = nil }
        }
    }

    func removeEffect(channelID: UUID, at index: Int) {
        edit("Remove effect") { p in p.update(channelID) { try? $0.rack.remove(at: index) } }
    }

    func moveEffect(channelID: UUID, from: Int, to: Int) {
        edit("Reorder rack") { p in p.update(channelID) { try? $0.rack.move(from: from, to: to) } }
    }

    func setBypass(channelID: UUID, at index: Int, _ bypassed: Bool) {
        edit(bypassed ? "Bypass" : "Enable") { p in p.update(channelID) { try? $0.rack.setBypassed(bypassed, at: index) } }
    }

    func setChainBypass(channelID: UUID, _ bypassed: Bool) {
        edit(bypassed ? "Bypass rack" : "Enable rack") { p in p.update(channelID) { $0.rack.chainBypassed = bypassed } }
    }

    func clearRack(channelID: UUID) {
        edit("Clear rack") { p in p.update(channelID) { $0.rack = Rack() } }
    }

    func saveChain(channelID: UUID, name: String) {
        guard let t = project.track(channelID) else { return }
        let preset = ChainPreset(name: name, rack: t.rack)
        do {
            try store.saveChain(preset)
            edit("Name chain") { p in p.update(channelID) { $0.rack.chainPresetName = name } }
        } catch {
            lastSaveError = error.localizedDescription
        }
    }

    /// Recall with fresh instance IDs: the other track keeps its own modules.
    func recallChain(_ chain: ChainPreset, channelID: UUID) {
        edit("Recall chain \(chain.name)") { p in p.update(channelID) { $0.rack = chain.makeRack() } }
    }

    // MARK: Tracks

    func addTrack(kind: TrackKind) {
        edit("Add track") { p in
            let n = p.tracks.count + 1
            p.tracks.append(Track(name: kind == .midi ? "MIDI \(n)" : "AUDIO \(n)", kind: kind))
        }
    }

    func removeTrack(_ id: UUID) {
        edit("Remove track") { p in p.tracks.removeAll { $0.id == id } }
        if selectedChannelID == id { select(project.tracks.first?.id) }
        if openRackChannelID == id { openRackChannelID = nil }
    }

    // MARK: Transport

    func play() { engine.post(.play) }
    func stop() { engine.post(.stop) }
    func returnToStart() { engine.post(.returnToStart) }
    func togglePlay(isPlaying: Bool) { isPlaying ? stop() : play() }

    func toggleLoop() {
        edit(project.transport.loopEnabled ? "Cycle off" : "Cycle on") { $0.transport.loopEnabled.toggle() }
        flash(project.transport.loopEnabled ? "CYCLE ON" : "CYCLE OFF")
    }

    /// Move the playhead by whole bars from where it is now (the last published position).
    func nudge(bars: Int) {
        let t = engine.publishedTransport
        let beatsPerBar = Double(max(project.timeSignature.beatsPerBar, 1))
        let currentBar = floor(t.positionBeats / beatsPerBar)
        let target = max(0, (currentBar + Double(bars)) * beatsPerBar)
        engine.post(.locate(beats: target))
    }

    // MARK: Files

    func save() {
        engine.collectPluginStates(into: &project)
        collectRollStates()
        do {
            try store.save(project)
            lastSaveError = nil
        } catch {
            lastSaveError = error.localizedDescription
        }
    }

    func open(_ url: URL) {
        do {
            let p = try store.load(url)
            history.clear()
            rollControllers.removeAll()
            rollSubscriptions.removeAll()
            commit(p)
            select(p.tracks.first?.id)
            openRackChannelID = nil
        } catch {
            lastSaveError = error.localizedDescription
        }
    }

    func newProject() {
        history.clear()
        rollControllers.removeAll()
        rollSubscriptions.removeAll()
        commit(Project.new())
        select(project.tracks.first?.id)
        openRackChannelID = nil
    }

    func acceptRecovery() {
        guard let p = recoveryOffer else { return }
        recoveryOffer = nil
        history.clear()
        rollControllers.removeAll()
        rollSubscriptions.removeAll()
        commit(p)
        select(p.tracks.first?.id)
    }

    func declineRecovery() { recoveryOffer = nil }
}

// MARK: - Small observable boxes

struct ParameterKey: Hashable {
    let instance: UUID
    let parameter: ParameterID
}

/// One channel strip's values. The strip watches this, not the project.
final class ChannelLive: ObservableObject {
    @Published var name: String
    @Published var faderDecibels: Double
    @Published var pan: Double
    @Published var trimDecibels: Double
    @Published var sends: [Double]
    @Published var mute: Bool
    @Published var solo: Bool
    @Published var armed: Bool
    @Published var monitor: MonitorMode
    @Published var rackCount: Int
    @Published var midiCount: Int
    @Published var instrumentName: String?
    @Published var chainBypassed: Bool
    @Published var testSignalOn: Bool
    let kind: TrackKind

    init(track: Track) {
        name = track.name
        faderDecibels = track.faderDecibels
        pan = track.pan
        trimDecibels = track.inputTrimDecibels
        sends = track.sendLevels + Array(repeating: 0, count: max(0, 3 - track.sendLevels.count))
        mute = track.mute
        solo = track.solo
        armed = track.recordArmed
        monitor = track.monitor
        rackCount = track.rack.loadedCount
        midiCount = track.midiRack.loadedCount
        instrumentName = track.instrument?.displayName
        chainBypassed = track.rack.chainBypassed
        testSignalOn = track.testSignal != nil
        kind = track.kind
    }

    func update(from track: Track) {
        if name != track.name { name = track.name }
        if faderDecibels != track.faderDecibels { faderDecibels = track.faderDecibels }
        if pan != track.pan { pan = track.pan }
        if trimDecibels != track.inputTrimDecibels { trimDecibels = track.inputTrimDecibels }
        let s = track.sendLevels + Array(repeating: 0, count: max(0, 3 - track.sendLevels.count))
        if sends != s { sends = s }
        if mute != track.mute { mute = track.mute }
        if solo != track.solo { solo = track.solo }
        if armed != track.recordArmed { armed = track.recordArmed }
        if monitor != track.monitor { monitor = track.monitor }
        if rackCount != track.rack.loadedCount { rackCount = track.rack.loadedCount }
        if midiCount != track.midiRack.loadedCount { midiCount = track.midiRack.loadedCount }
        if instrumentName != track.instrument?.displayName { instrumentName = track.instrument?.displayName }
        if chainBypassed != track.rack.chainBypassed { chainBypassed = track.rack.chainBypassed }
        let tone = track.testSignal != nil
        if testSignalOn != tone { testSignalOn = tone }
    }
}

/// One module parameter's value. A knob watches only its own.
final class ParameterLive: ObservableObject {
    static let dryWetID: ParameterID = "module.dryWet"
    @Published var value: Double
    init(value: Double) { self.value = value }
}
