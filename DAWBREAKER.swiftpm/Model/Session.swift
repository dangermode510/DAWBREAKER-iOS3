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
    /// Slots 1-4 or 5-8 shown as full faces in the drawer.
    @Published var rackBank = 0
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
        engine.apply(project)
        rebuildLives()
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
        engine.apply(newProject)
        store.scheduleAutosave(newProject)
        rebuildLives()
        structureVersion += 1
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

    func openRack(_ channelID: UUID) {
        selectedChannelID = channelID
        openRackChannelID = channelID
        rackBank = 0
    }

    func closeRack() {
        // Closing never unloads anything: the snapshot is untouched.
        openRackChannelID = nil
    }

    @discardableResult
    func loadEffect(typeID: String, channelID: UUID, into index: Int?) -> Rack.RackError? {
        var error: Rack.RackError?
        edit("Load \(EffectCatalog.descriptor(for: typeID)?.displayName ?? typeID)") { p in
            p.update(channelID) { t in
                do {
                    if let index { try t.rack.load(typeID: typeID, into: index) }
                    else { try t.rack.add(typeID: typeID) }
                } catch let e as Rack.RackError { error = e } catch {}
            }
        }
        return error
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
        if selectedChannelID == id { selectedChannelID = project.tracks.first?.id }
        if openRackChannelID == id { openRackChannelID = nil }
    }

    // MARK: Transport

    func play() { engine.post(.play) }
    func stop() { engine.post(.stop) }
    func returnToStart() { engine.post(.returnToStart) }
    func togglePlay(isPlaying: Bool) { isPlaying ? stop() : play() }

    // MARK: Files

    func save() {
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
            commit(p)
            selectedChannelID = p.tracks.first?.id
            openRackChannelID = nil
        } catch {
            lastSaveError = error.localizedDescription
        }
    }

    func newProject() {
        history.clear()
        commit(Project.new())
        selectedChannelID = project.tracks.first?.id
        openRackChannelID = nil
    }

    func acceptRecovery() {
        guard let p = recoveryOffer else { return }
        recoveryOffer = nil
        history.clear()
        commit(p)
        selectedChannelID = p.tracks.first?.id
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
