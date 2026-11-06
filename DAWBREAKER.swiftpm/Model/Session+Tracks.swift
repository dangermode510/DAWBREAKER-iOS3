// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AVFoundation
import Combine
import CoreGraphics
import Foundation
import UIKit

// MARK: - Session: tracks (add, duplicate, remove, header buttons and icons, Freeze, mute / solo / arm)

extension Session {
    // MARK: Adding and removing tracks

    /// A new MIDI track holding this instrument (dropped from the Browser or picked from +).
    @discardableResult
    func addInstrumentTrack(_ source: PluginSource) -> UUID {
        let n = project.tracks.count + 1
        var t = Track(name: source.displayName.uppercased(), kind: .midi)
        t.color = .green
        t.instrument = InstrumentSlot(source: source)
        edit("Add \(source.displayName)") { $0.tracks.append(t) }
        select(t.id)
        if case .internalModule(let typeID) = source, typeID == BreakBossStock.descriptor.typeID { handBreakBossToClip(t.id, quiet: true); openBreakBossSequencer(t.id) }
        return t.id
    }

    /// The BreakBoss instance on a track, if that is the track's instrument.
    func breakBoss(on trackID: UUID) -> BreakBossInstance? {
        guard let inst = project.track(trackID)?.instrument,
              let bb = engine.stockInstance(for: inst.instanceID) as? BreakBossInstance else { return nil }
        if bb.controller.onPatternEdited == nil { wireBreakBossClip(bb, trackID: trackID) }
        return bb
    }

    /// Every BreakBoss on a track writes its hand edits into that track's clip.
    func wireBreakBossClips() {
        for t in project.tracks where t.instrument?.source.internalTypeID == BreakBossStock.descriptor.typeID {
            if let inst = t.instrument, let bb = engine.stockInstance(for: inst.instanceID) as? BreakBossInstance {
                wireBreakBossClip(bb, trackID: t.id)
            }
        }
    }

    private func wireBreakBossClip(_ bb: BreakBossInstance, trackID: UUID) {
        bb.controller.onPatternEdited = { [weak self] in self?.scheduleBreakBossMirror(trackID) }
    }

    /// A pause after the last edit, then one write (a drag or a slider is one undo step, not dozens).
    func scheduleBreakBossMirror(_ trackID: UUID) {
        breakBossMirrorWork[trackID]?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.breakBossMirrorWork[trackID] = nil
            self?.mirrorBreakBossPattern(trackID)
        }
        breakBossMirrorWork[trackID] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    /// Which editor a MIDI track's Editor pane (E) shows. Both sequencers work side by side
    /// (Tyrone, 2026-11-05): DAWBREAKER's Step Sequencer (any instrument; its steps are the
    /// region's notes) and BreakBoss's own sequencer (its Face 2, its kits and patterns).
    enum MidiEditorPage: String, CaseIterable { case pianoRoll = "Piano Roll", stepSequencer = "Step Sequencer", breakBoss = "BreakBoss" }

    func editorPage(for trackID: UUID) -> MidiEditorPage {
        if breakBossFaceTracks.contains(trackID), breakBoss(on: trackID) != nil { return .breakBoss }
        return stepSequencerTracks.contains(trackID) ? .stepSequencer : .pianoRoll
    }

    func showEditorPage(_ page: MidiEditorPage, trackID: UUID) {
        switch page {
        case .pianoRoll: stepSequencerTracks.remove(trackID); breakBossFaceTracks.remove(trackID)
        case .stepSequencer: breakBossFaceTracks.remove(trackID); stepSequencerTracks.insert(trackID)
        case .breakBoss: showBreakBossSequencer(trackID)
        }
    }

    /// The BREAKBOSS tab: BreakBoss's Face 2 on this track. A track without BreakBoss gets it as
    /// its instrument first (in place of the one it had; Undo brings that back).
    func showBreakBossSequencer(_ trackID: UUID) {
        guard let t = project.track(trackID), t.supportsInstrument else { return }
        if breakBoss(on: trackID) != nil { stepSequencerTracks.remove(trackID); breakBossFaceTracks.insert(trackID); return }
        let replaced = t.instrument?.source.displayName
        setInstrument(.internalModule(typeID: BreakBossStock.descriptor.typeID), channelID: trackID)
        flash(replaced.map { "BREAKBOSS REPLACES \($0.uppercased()) · UNDO TO GET IT BACK" } ?? "BREAKBOSS LOADED")
    }

    /// DAWBREAKER's Step Sequencer on this track, in the Editor pane.
    func openStepSequencer(_ trackID: UUID) {
        breakBossFaceTracks.remove(trackID)
        stepSequencerTracks.insert(trackID)
        select(trackID)
        editorOpen = true
    }

    /// BreakBoss's own sequencer (Face 2) on this track, in the Editor pane.
    func openBreakBossSequencer(_ trackID: UUID) {
        stepSequencerTracks.remove(trackID)
        breakBossFaceTracks.insert(trackID)
        select(trackID)
        editorOpen = true
    }

    func addTrack(kind: TrackKind) {
        edit("Add track") { p in
            let n = p.tracks.count + 1
            var t = Track(name: kind == .midi ? "MIDI \(n)" : "AUDIO \(n)", kind: kind)
            t.color = kind == .midi ? .green : .blue          // audio blue, MIDI green by default
            p.tracks.append(t)
        }
    }

    /// New Software Instrument: a MIDI track, selected, with Quick Track open on its
    /// Instrument slot so the instrument can be picked right away.
    func addSoftwareInstrumentTrack() {
        addTrack(kind: .midi)
        if let t = project.tracks.last { select(t.id) }
        pluginTab = 0
        if !pluginAreaOpen { pluginAreaOpen = true }
    }

    /// Duplicate a track (settings, rack, instrument), optionally with its regions. Every
    /// plug-in gets a fresh instance (its own state), and automation follows the new instances.
    func duplicateTrack(_ id: UUID, withContent: Bool) {
        guard let i = project.tracks.firstIndex(where: { $0.id == id }) else { return }
        var t = project.tracks[i]
        var remap: [UUID: UUID] = [:]
        t.id = UUID()
        t.name = t.name + " COPY"
        t.solo = false; t.recordArmed = false
        if t.instrument != nil { let n = UUID(); remap[t.instrument!.instanceID] = n; t.instrument!.instanceID = n }
        for k in t.rack.slots.indices where t.rack.slots[k] != nil { let n = UUID(); remap[t.rack.slots[k]!.instanceID] = n; t.rack.slots[k]!.instanceID = n }
        for k in t.midiRack.slots.indices where t.midiRack.slots[k] != nil { let n = UUID(); remap[t.midiRack.slots[k]!.instanceID] = n; t.midiRack.slots[k]!.instanceID = n }
        for k in t.automation.indices {
            switch t.automation[k].target {
            case .parameter(let inst, let pid): if let n = remap[inst] { t.automation[k].target = .parameter(instance: n, id: pid) }
            case .dryWet(let inst): if let n = remap[inst] { t.automation[k].target = .dryWet(instance: n) }
            default: break
            }
        }
        if withContent {
            for k in t.regions.indices {
                t.regions[k].id = UUID()
                for j in t.regions[k].notes.indices { t.regions[k].notes[j].id = UUID() }
            }
        } else {
            t.regions = []
        }
        let copy = t
        edit(withContent ? "Duplicate track with content" : "Duplicate track") { $0.tracks.insert(copy, at: i + 1) }
        select(copy.id)
    }

    /// Delete Unused Tracks: every track with no regions on it.
    /// A stack's main goes too when nothing inside it has regions (an empty stack).
    func deleteUnusedTracks() {
        let empty = Set(project.tracks.filter { !$0.isStackMain && $0.regions.isEmpty }.map(\.id))
        let unused = project.tracks.filter { t in
            if t.isStackMain { return project.stackDescendantIDs(of: t.id).allSatisfy { id in empty.contains(id) || project.track(id)?.isStackMain == true } }
            return empty.contains(t.id)
        }.map(\.id)
        guard !unused.isEmpty else { flash("NO UNUSED TRACKS"); return }
        edit("Delete unused tracks") { p in p.tracks.removeAll { unused.contains($0.id) }; p.normalizeStacks() }
        selectedTrackIDs.subtract(unused)
        if selectedTrackIDs.count < 2 { selectedTrackIDs = [] }
        if let sel = selectedChannelID, unused.contains(sel) { select(project.tracks.first?.id) }
        if let r = openRackChannelID, unused.contains(r) { openRackChannelID = nil }
        flash("DELETED \(unused.count) UNUSED TRACK\(unused.count == 1 ? "" : "S")")
    }

    /// A stack's main takes its subtracks with it (Model/TrackSelection.swift).
    func removeTrack(_ id: UUID) { deleteTracks([id]) }

    // MARK: Track header menu: icon, header buttons

    /// Change Icon: the choices (SF Symbols), shown in place of the ♫ in the header.
    static let trackIcons: [String] = ["music.note", "pianokeys", "guitars", "mic", "music.mic", "headphones", "speaker.wave.2",
                                       "waveform", "metronome", "music.quarternote.3", "tuningfork", "dial.medium",
                                       "slider.vertical.3", "bolt", "flame", "sparkles", "star", "heart", "moon", "sun.max", "cloud",
                                       "hifispeaker", "radio", "tv", "gamecontroller", "person", "person.2", "hand.raised", "music.note.list"]

    func setTrackIcon(_ trackID: UUID, _ icon: String?) {
        edit("Track icon") { $0.update(trackID) { $0.icon = icon } }
    }

    /// Configure Track Header: which buttons every track header shows (Logic's list).
    enum HeaderButton: String, CaseIterable, Codable { case mute = "Mute", solo = "Solo", record = "Record Enable", input = "Input Monitoring", freeze = "Freeze" }

    static let defaultHeaderButtons: Set<HeaderButton> = [.mute, .solo, .record, .input]

    static let headerKey = "trackheader.buttons"

    static func loadHeaderButtons() -> Set<HeaderButton> {
        guard let raw = UserDefaults.standard.stringArray(forKey: headerKey) else { return defaultHeaderButtons }
        return Set(raw.compactMap(HeaderButton.init(rawValue:)))
    }

    func toggleHeaderButton(_ b: HeaderButton) {
        if headerButtons.contains(b) { headerButtons.remove(b) } else { headerButtons.insert(b) }
    }

    // MARK: Freeze

    /// The song beats a track's freeze covers: from the start to its last region's end plus a
    /// two-second tail (reverbs, delays, releases).
    func freezeFrames(for track: Track) -> Int64 {
        let lastEnd = track.regions.filter { !$0.muted }.map(\.endBeats).max() ?? 0
        guard lastEnd > 0 else { return 0 }
        return Int64((lastEnd * 60 / max(project.tempo, 1) + 2.0) * engine.sampleRate)
    }

    /// Freeze: renders the track after its plug-ins (before fader, pan and sends) and plays
    /// that instead; its instrument, MIDI FX, regions and plug-ins stop using the CPU. Again on a
    /// frozen track = Unfreeze.
    func toggleFreeze(_ trackID: UUID) {
        guard let t = project.track(trackID), t.kind == .audio || t.kind == .midi else { return }
        if t.frozenClipID != nil { unfreeze(trackID); return }
        let frames = freezeFrames(for: t)
        guard frames > 0 else { flash("NOTHING TO FREEZE ON \(t.name)"); return }
        guard beginRender("FREEZING \(t.name)") else { return }
        let withStates = storeLivePluginStates()       // plug-ins come back as they were
        var straight = withStates
        straight.transport.loopEnabled = false            // the render runs straight through, Cycle or not
        let clipID = UUID()
        try? FileManager.default.createDirectory(at: store.audioFolder, withIntermediateDirectories: true)
        let url = store.audioFolder.appendingPathComponent("\(clipID.uuidString).wav")
        engine.renderTrack(trackID, preRack: false, fromBeat: 0, frames: frames, to: url, using: straight, restore: withStates,
                           progress: { [weak self] p in self?.renderProgress(p) }) { [self] ok in
            endRender()
            guard ok else { try? FileManager.default.removeItem(at: url); flash("FREEZE FAILED"); return }
            let clip = AudioClip(id: clipID, name: "\(t.name) FREEZE", fileName: url.lastPathComponent,
                                 sampleRate: engine.sampleRate, frames: frames, channels: 2)
            edit("Freeze \(t.name)") { p in
                p.audioClips.append(clip)
                p.update(trackID) { $0.frozenClipID = clipID }
            }
            flash("\(t.name) FROZEN")
        }
    }

    func unfreeze(_ trackID: UUID) {
        guard let t = project.track(trackID), let clipID = t.frozenClipID else { return }
        edit("Unfreeze \(t.name)") { p in
            p.update(trackID) { $0.frozenClipID = nil }
            p.audioClips.removeAll { $0.id == clipID }
        }
        flash("\(t.name) UNFROZEN")
    }

    // MARK: Channel switches: mute, solo, arm, monitor, colour, name

    func setMute(_ channelID: UUID, _ on: Bool) {
        edit(on ? "Mute" : "Unmute") { $0.update(channelID) { $0.mute = on } }
        showReadout(channelID, "Mute", on ? "ON" : "OFF")
    }

    func clearAllSolos() {
        edit("Clear solos") { p in for c in p.allChannels where c.solo { p.update(c.id) { $0.solo = false } } }
    }

    func setSolo(_ channelID: UUID, _ on: Bool) {
        edit(on ? "Solo" : "Unsolo") { $0.update(channelID) { $0.solo = on } }
        showReadout(channelID, "Solo", on ? "ON" : "OFF")
    }

    func setArmed(_ channelID: UUID, _ on: Bool) {
        edit(on ? "Arm" : "Disarm") { $0.update(channelID) { $0.recordArmed = on } }
        showReadout(channelID, "Record", on ? "ARMED" : "OFF")
    }

    func setMonitor(_ channelID: UUID, _ mode: MonitorMode) {
        edit("Monitor \(mode.rawValue)") { $0.update(channelID) { $0.monitor = mode } }
        showReadout(channelID, "Input Monitoring", mode.rawValue.uppercased())
    }

    func setColor(_ channelID: UUID, _ color: TrackColor) {
        edit("Track colour") { $0.update(channelID) { $0.color = color } }
    }

    func rename(_ channelID: UUID, _ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces).uppercased()
        guard !trimmed.isEmpty else { return }
        edit("Rename") { $0.update(channelID) { $0.name = trimmed } }
    }
}
