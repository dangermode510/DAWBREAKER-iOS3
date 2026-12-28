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
        var t = Track(name: source.displayName.uppercased(), kind: .midi)
        t.color = .green
        t.instrument = InstrumentSlot(source: source)
        edit("Add \(source.displayName)") { $0.tracks.append(t) }
        focusTrack(t.id)
        return t.id
    }

    /// The instrument every new software instrument track starts with when no default patch is
    /// set: MS26, the built-in synth.
    static let defaultInstrument = PluginSource.internalModule(typeID: MS26Stock.descriptor.typeID)

    /// Gives a new software instrument track its sound: `patch`, else the default instrument
    /// patch (Set as Default for New), else MS26. Every new instrument track goes through here
    /// (+ menus, mixer keys, Create MIDI Region, Extract Notes / Drums, chord tracks, MIDI file
    /// drops); tracks made for a chosen instrument (Library, Q-Sampler, sequencer lanes) don't.
    func equipNewInstrumentTrack(_ t: inout Track, patch: ChannelStripSetting? = nil) {
        if let p = patch ?? defaultPatch(for: .midi) { p.apply(to: &t) } else { t.instrument = InstrumentSlot(source: Session.defaultInstrument) }
    }

    /// A new audio or MIDI track at the bottom, selected and focused on its own and brought into
    /// view (Tracks area and mixer) (Model/TrackFocus.swift). It starts with `patch`,
    /// else the patch set as the default for new tracks of its kind (Library › a patch's menu ›
    /// Set as Default for New, Model/Session+PatchDefaults.swift), else empty (audio) or MS26
    /// (MIDI, `equipNewInstrumentTrack`).
    @discardableResult
    func addTrack(kind: TrackKind, patch: ChannelStripSetting? = nil, name: String? = nil) -> UUID {
        let n = project.tracks.count + 1
        var t = Track(name: name ?? (kind == .midi ? "MIDI \(n)" : "AUDIO \(n)"), kind: kind)
        t.color = kind == .midi ? .green : .blue          // audio blue, MIDI green by default
        if kind == .midi { equipNewInstrumentTrack(&t, patch: patch) } else if let p = patch ?? defaultPatch(for: kind) { p.apply(to: &t) }
        edit("Add track") { $0.tracks.append(t) }
        focusTrack(t.id)
        return t.id
    }

    /// New Software Instrument: a MIDI track (MS26 unless a default patch is set), selected, with
    /// Quick Track open on its Instrument slot so another instrument can be picked right away.
    func addSoftwareInstrumentTrack() {
        addTrack(kind: .midi)
        pluginTab = 0
        if !pluginAreaOpen { pluginAreaOpen = true }
        if compactDockLayoutActive { selectCompactDock(.plugins) }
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
        forgetRacks(Set(unused))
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

    /// Configure Track Header: which buttons every track header shows (list).
    enum HeaderButton: String, CaseIterable, Codable { case power = "Track On/Off", mute = "Mute", solo = "Solo", record = "Record Enable", input = "Input Monitoring", freeze = "Freeze" }

    /// Every header shows the power light (Track On/Off) and ❄ (Freeze) by default.
    static let defaultHeaderButtons: Set<HeaderButton> = [.power, .mute, .solo, .record, .input, .freeze]

    static let headerKey = "trackheader.buttons"

    static func loadHeaderButtons() -> Set<HeaderButton> {
        let d = UserDefaults.standard
        // A list saved before a key was a default gets it once (FreezeHeaderDefault.migrate):
        // ❄ Freeze, the power light (Track On/Off, Model/TrackPower.swift) and the I key (Input
        // Monitoring, on every audio track). After that a list without it stays so.
        var names = d.stringArray(forKey: headerKey)
        let once: [(key: String, button: HeaderButton)] = [(FreezeHeaderDefault.migratedKey, .freeze),
                                                           (PowerHeaderDefault.migratedKey, .power),
                                                           (InputHeaderDefault.migratedKey, .input)]
        for step in once {
            let m = FreezeHeaderDefault.migrate(saved: names, migrated: d.bool(forKey: step.key), freeze: step.button.rawValue)
            names = m.names
            if m.mark {
                d.set(true, forKey: step.key)
                if let names { d.set(names, forKey: headerKey) }
            }
        }
        guard let raw = names else { return defaultHeaderButtons }
        return Set(raw.compactMap(HeaderButton.init(rawValue:)))
    }

    func toggleHeaderButton(_ b: HeaderButton) {
        if headerButtons.contains(b) { headerButtons.remove(b) } else { headerButtons.insert(b) }
    }

    // MARK: Freeze (Model/TrackFreeze.swift)

    /// The frames a track's freeze renders: song start to its last unmuted region's end plus a
    /// two-second tail (reverbs, delays, releases).
    func freezeFrames(for track: Track) -> Int64 {
        FreezeRender.frames(lastRegionEndBeats: track.regions.filter { !$0.muted }.map(\.endBeats).max(),
                            tempo: project.tempo, sampleRate: engine.sampleRate)
    }

    /// The ❄ key on a header, the track menu's Freeze / Unfreeze, the Inspector's Freeze key.
    /// Pressed on a track inside a multi-selection it acts on every selected track: a
    /// frozen track's key unfreezes the frozen ones, an unfrozen track's key freezes the rest,
    /// one after another. `alone`: the Inspector's key, which edits only the focused track.
    func toggleFreeze(_ trackID: UUID, alone: Bool = false) {
        let group = (alone ? [trackID] : menuTracks(for: trackID)).compactMap { id in
            project.track(id).map { FreezePlan.Candidate(id: id, frozen: $0.frozenClipID != nil, freezable: $0.kind == .audio || $0.kind == .midi) }
        }
        let plan = FreezePlan.targets(pressed: trackID, group: group)
        if !plan.unfreeze.isEmpty { unfreeze(plan.unfreeze) }
        if !plan.freeze.isEmpty { freeze(plan.freeze) }
    }

    /// Freezes the tracks in order, each in its own background render. Tracks with nothing to
    /// play are skipped (one track alone says so).
    func freeze(_ ids: [UUID]) {
        renderTracks(ids, committingToAudio: false)
    }

    /// Renders selected source tracks to editable regions, using the same cancellable offline
    /// render and one undoable project change as Freeze.
    func commitTracksToAudio(_ ids: [UUID]) {
        // A frozen track commits its freeze render at once; the rest render first.
        let frozen = ids.filter { project.track($0)?.frozenClipID != nil }
        if !frozen.isEmpty { commitFrozenTracks(frozen) }
        let rest = ids.filter { !frozen.contains($0) }
        if !rest.isEmpty { renderTracks(rest, committingToAudio: true) }
    }

    /// Frozen tracks: their freeze renders become their regions, one undo step, no new render.
    private func commitFrozenTracks(_ ids: [UUID]) {
        let jobs: [(UUID, Region, String)] = ids.compactMap { id in
            guard let t = project.track(id), let clipID = t.frozenClipID,
                  let clip = project.audioClips.first(where: { $0.id == clipID }) else { return nil }
            let length = Double(clip.frames) / max(clip.sampleRate, 1) * project.tempo / 60
            return (id, Region(kind: .audio, name: "\(t.name) COMMIT", startBeats: 0, lengthBeats: length, audioClipID: clipID), t.name)
        }
        guard !jobs.isEmpty else { return }
        for (id, _, _) in jobs { engine.deferredPluginTracks.remove(id) }
        edit(jobs.count == 1 ? "Commit \(jobs[0].2) to Audio" : "Commit \(jobs.count) tracks to Audio") { p in
            for (id, region, _) in jobs { p.update(id) { $0.flattenToAudio(region) } }
        }
        flash(jobs.count == 1 ? "\(jobs[0].2) COMMITTED TO AUDIO" : "\(jobs.count) TRACKS COMMITTED TO AUDIO")
    }

    private func renderTracks(_ ids: [UUID], committingToAudio: Bool) {
        guard renderJob == nil else { flash("WAIT FOR THE CURRENT RENDER"); return }
        // A track switched off runs nothing to render (Track On/Off, Model/TrackPower.swift).
        if ids.count == 1, let t = project.track(ids[0]), project.trackIsOff(t.id) { flash("TURN \(t.name) ON TO FREEZE"); return }
        let ids = ids.filter { !project.trackIsOff($0) }
        let queue = ids.filter { id in project.track(id).map { $0.frozenClipID == nil && ($0.kind == .audio || $0.kind == .midi) } == true }
        let playable = queue.filter { id in project.track(id).map { freezeFrames(for: $0) > 0 } == true }
        if playable.isEmpty {
            if let t = queue.first.flatMap({ project.track($0) }) { flash("NOTHING TO FREEZE ON \(t.name)") }
            return
        }
        freezeNext(playable, index: 0, frozen: 0, committingToAudio: committingToAudio)
    }

    private func freezeNext(_ queue: [UUID], index: Int, frozen: Int, committingToAudio: Bool) {
        guard index < queue.count else { return }
        freezeOne(queue[index], step: queue.count > 1 ? " (\(index + 1) OF \(queue.count))" : "", committingToAudio: committingToAudio) { [weak self] outcome, name in
            guard let self else { return }
            let frozen = frozen + (outcome == .frozen ? 1 : 0)
            if let next = FreezeRun.next(after: index, outcome: outcome, count: queue.count) {
                self.freezeNext(queue, index: next, frozen: frozen, committingToAudio: committingToAudio)
            } else if outcome == .cancelled {
                self.flash(FreezeRun.cancelledMessage(name: name, frozen: frozen, count: queue.count))
            } else if queue.count > 1 {
                self.flash("\(frozen) OF \(queue.count) TRACKS FROZEN")
            }
        }
    }

    /// Renders one track in its Freeze Mode and switches it to the render. Pre Fader: the
    /// render is the track after every plug-in, and the plug-ins are unloaded (their state
    /// stays in the project). Source Only: the source alone; the Audio FX keep playing on it.
    /// The progress card's Cancel stops the render: the file is thrown away and the track is
    /// left exactly as it was (no undo step, plug-ins loaded or unloaded as before).
    private func freezeOne(_ trackID: UUID, step: String, committingToAudio: Bool, completion: @escaping (FreezeRun.Outcome, String) -> Void) {
        guard let t = project.track(trackID), t.kind == .audio || t.kind == .midi, t.frozenClipID == nil else { completion(.skipped, ""); return }
        let frames = freezeFrames(for: t)
        guard frames > 0 else { completion(.skipped, t.name); return }
        guard beginRender("FREEZING \(t.name)\(step)", cancellable: true) else { completion(.skipped, t.name); return }
        // Plug-ins left unloaded (Only Load Plug-ins Needed for Playback) load for the render.
        let wasDeferred = engine.deferredPluginTracks.contains(trackID)
        if wasDeferred {
            engine.deferredPluginTracks.remove(trackID)
            engine.apply(project)
        }
        let withStates = storeLivePluginStates()       // plug-ins come back as they were
        var straight = withStates
        straight.transport.loopEnabled = false            // the render runs straight through, Cycle or not
        let mode = t.freezeMode
        // Commit Through This Effect: the render stops after that Audio FX (the later ones stay live).
        let through = t.freezeCommitPosition
        let clipID = UUID()
        try? FileManager.default.createDirectory(at: store.audioFolder, withIntermediateDirectories: true)
        let url = store.audioFolder.appendingPathComponent("\(clipID.uuidString).wav")
        engine.renderTrack(trackID, preRack: through == nil && mode.rendersSourceOnly, through: through, fromBeat: 0, frames: frames, to: url, using: straight, restore: withStates,
                           progress: { [weak self] p in self?.renderProgress(p) }) { [weak self] ok in
            guard let self else { return }
            // Cancel pressed: even a render that reached its end in the meantime is thrown away.
            let cancelled = self.renderJob?.cancelling == true
            self.endRender()
            guard ok, !cancelled, self.project.track(trackID) != nil else {
                try? FileManager.default.removeItem(at: url)
                if wasDeferred, self.project.track(trackID) != nil {
                    self.engine.deferredPluginTracks.insert(trackID)
                    self.engine.apply(self.project)
                }
                if !cancelled { self.flash("FREEZE FAILED ON \(t.name)") }
                completion(cancelled ? .cancelled : .skipped, t.name)
                return
            }
            var clip = AudioClip(id: clipID, name: "\(t.name) FREEZE", fileName: url.lastPathComponent,
                                 sampleRate: self.engine.sampleRate, frames: frames, channels: 2)
            withStates.stampMasterPitch(&clip, sources: [(t, withStates.playedRegions(t).filter { !$0.muted })])
            // Pre Fader: nothing of the plug-ins plays any more, so they are unloaded (selecting
            // the track or opening a plug-in window loads them again, still frozen).
            if committingToAudio {
                clip.stemOrigin = .bounced
                self.engine.deferredPluginTracks.remove(trackID)
                let length = Double(frames) / max(clip.sampleRate, 1) * self.project.tempo / 60
                self.edit("Commit \(t.name) to Audio") { p in
                    guard p.track(trackID) != nil else { return }
                    let region = Region(kind: .audio, name: "\(t.name) COMMIT", startBeats: 0,
                                        lengthBeats: length, audioClipID: clipID)
                    p.audioClips.append(clip)
                    // Only what the render holds leaves the track (Model/TrackFlatten.swift).
                    p.update(trackID) { $0.flattenToAudio(region) }
                }
                if self.project.audioClips.contains(where: { $0.id == clipID }) {
                    AudioAnalysisCenter.shared.precacheBackgroundStems(self.clipFileURL(clip), eligible: clip.allowsBackgroundStems)
                }
                self.flash("\(t.name) COMMITTED TO AUDIO")
                completion(.frozen, t.name)
                return
            }
            if mode == .preFader && through == nil { self.engine.deferredPluginTracks.insert(trackID) }
            self.edit("Freeze \(t.name)") { p in
                p.audioClips.append(clip)
                p.update(trackID) { $0.frozenClipID = clipID; $0.recordArmed = false }
            }
            self.flash("\(t.name) FROZEN")
            completion(.frozen, t.name)
        }
    }

    func unfreeze(_ trackID: UUID) { unfreeze([trackID]) }

    /// Unfreeze: the track plays its instrument, regions and plug-ins again, exactly as before
    /// (one undo step for the group). The render's file stays on disk for Undo.
    func unfreeze(_ ids: [UUID]) {
        let frozen = ids.compactMap { project.track($0) }.filter { $0.frozenClipID != nil }
        guard !frozen.isEmpty else { return }
        let clipIDs = Set(frozen.compactMap(\.frozenClipID))
        engine.deferredPluginTracks.subtract(frozen.map(\.id))
        edit(frozen.count == 1 ? "Unfreeze \(frozen[0].name)" : "Unfreeze \(frozen.count) tracks") { p in
            for t in frozen { p.update(t.id) { $0.frozenClipID = nil } }
            let stillUsed = Set(p.tracks.compactMap(\.frozenClipID))
            p.audioClips.removeAll { clipIDs.contains($0.id) && !stillUsed.contains($0.id) }
        }
        flash(frozen.count == 1 ? "\(frozen[0].name) UNFROZEN" : "\(frozen.count) TRACKS UNFROZEN")
    }

    // MARK: Track On/Off (Model/TrackPower.swift)

    /// The power light on a header, or the track menu's Track On / Off. Pressed on a track inside
    /// a multi-selection it acts on every selected track. Off: the track is taken out of
    /// the engine (silent, plug-ins unloaded, record arm released); on: everything loads again as
    /// it was. One undo step.
    func toggleTrackPower(_ trackID: UUID) {
        let group = menuTracks(for: trackID).compactMap { id in project.track(id).map { TrackPowerPlan.Candidate(id: id, off: $0.trackOff) } }
        let plan = TrackPowerPlan.targets(pressed: trackID, group: group)
        setTracksOff(plan.ids, off: plan.off)
    }

    func setTracksOff(_ ids: [UUID], off: Bool) {
        let names = ids.compactMap { project.track($0)?.name }
        guard !names.isEmpty else { return }
        // A MIDI track takes the session's arm while selected: switching it off releases it.
        if off && recordArmed, let sel = selectedChannelID, ids.contains(sel) || project.stackAncestorIDs(of: sel).contains(where: ids.contains) {
            recordArmed = false
        }
        let label = names.count == 1 ? "Track \(off ? "Off" : "On"): \(names[0])" : "Track \(off ? "Off" : "On"): \(names.count) tracks"
        edit(label) { p in
            for id in ids { p.update(id) { $0.trackOff = off; if off { $0.recordArmed = false } } }
            // Inside a stack switched off: the subtracks let go of their arm too.
            if off {
                let inside = Set(ids.flatMap { p.stackDescendantIDs(of: $0) })
                for id in inside { p.update(id) { $0.recordArmed = false } }
            }
        }
        // Back on: commit() loads the plug-ins of whatever it has to play (Only Load Needed keeps
        // the rest waiting, as on open).
        stopRecordLoopIfIdle()
        flash(names.count == 1 ? "\(names[0]) \(off ? "OFF" : "ON")" : "\(names.count) TRACKS \(off ? "OFF" : "ON")")
    }

    /// Track Inspector › Freeze Mode. Locked while the track is frozen (its render was made in
    /// the current mode).
    func setFreezeMode(_ trackID: UUID, _ mode: FreezeMode) {
        guard let t = project.track(trackID), t.freezeMode != mode || t.freezeThrough != nil else { return }
        guard t.frozenClipID == nil else { flash(FreezeLock.message(track: t.name, part: .freezeMode)); return }
        edit("Freeze Mode \(mode.rawValue)") { $0.update(trackID) { $0.freezeMode = mode; $0.freezeThrough = nil } }
        showReadout(trackID, "Freeze Mode", mode.rawValue.uppercased())
    }

    /// Commit Through This Effect (an Audio FX slot's or card's menu, the Inspector's Freeze
    /// Mode): the track freezes through `instance`; everything up to and including it is
    /// rendered, the Audio FX after it stay live. A track already frozen is frozen again this way.
    func commitThrough(channelID: UUID, instance: UUID) {
        guard let t = project.track(channelID), t.kind.isTrack,
              t.rack.slot(withInstance: instance) != nil else { return }
        if t.frozenClipID != nil { unfreeze(channelID) }
        setFreezeThrough(channelID, instance: instance)
        if renderJob == nil { freeze([channelID]) } else { flash("FREEZE \(t.name) WHEN THE RENDER IS DONE") }
    }

    /// The Inspector's Freeze Mode › Through …: the commit point alone, frozen with ❄ later.
    func setFreezeThrough(_ channelID: UUID, instance: UUID) {
        guard let t = project.track(channelID), let slot = t.rack.slot(withInstance: instance)?.slot, t.freezeThrough != instance else { return }
        guard t.frozenClipID == nil else { flash(FreezeLock.message(track: t.name, part: .freezeMode)); return }
        edit("Commit Through \(slot.displayName)") { $0.update(channelID) { $0.freezeThrough = instance } }
        showReadout(channelID, "Freeze Mode", "THROUGH \(slot.displayName.uppercased())")
    }

    /// A control change on a part a frozen track's render holds is refused (with the reason
    /// flashed). `channel` is the track; `part` what the control changes.
    func frozenRefuses(channel id: UUID, _ part: FreezeLock.Part) -> Bool {
        guard let t = project.track(id), t.frozenClipID != nil, t.freezeLocks(part) else { return false }
        flash(FreezeLock.message(track: t.name, part: part))
        return true
    }

    /// The same for a plug-in (or a console, whose instance is its channel) by instance ID.
    func frozenRefuses(instance: UUID) -> Bool {
        for t in project.tracks where t.frozenClipID != nil {
            if t.instrument?.instanceID == instance { return frozenRefuses(channel: t.id, .instrument) }
            if t.midiRack.slot(withInstance: instance) != nil { return frozenRefuses(channel: t.id, .midiFX) }
            if t.rack.slot(withInstance: instance) != nil {
                // Commit Through: a plug-in up to the commit point is in the render; later ones are live.
                let committed = t.freezeCommitPosition.map { FreezeCommit.split(t.audioFXInOrder, through: $0).committed.contains(instance) } ?? false
                return frozenRefuses(channel: t.id, committed ? .committedFX : .audioFX)
            }
            if t.id == instance { return frozenRefuses(channel: t.id, .console) }
        }
        return false
    }

    // MARK: Channel switches: mute, solo, arm, monitor, colour, name

    func setMute(_ channelID: UUID, _ on: Bool) {
        learnTouched(.mute(channelID))
        let ids = [channelID] + groupPeers(channelID, .mute)       // a group linking MUTE follows (⌥: alone)
        edit(on ? "Mute" : "Unmute") { p in for id in ids { p.update(id) { $0.mute = on } } }
        showReadout(channelID, "Mute", on ? "ON" : "OFF")
    }

    func setSolo(_ channelID: UUID, _ on: Bool) {
        learnTouched(.solo(channelID))
        let ids = [channelID] + groupPeers(channelID, .solo)       // a group linking SOLO follows (⌥: alone)
        edit(on ? "Solo" : "Unsolo") { p in for id in ids { p.update(id) { $0.solo = on } } }
        showReadout(channelID, "Solo", on ? "ON" : "OFF")
    }

    /// A press on an S key. With ⌥ held, Exclusive Solo: this channel becomes the only one
    /// soloed (pressing it again when it already is clears it), one undo step. Plain presses add
    /// to or take from the solos, so several channels can be soloed.
    func pressSolo(_ channelID: UUID) {
        guard let t = project.track(channelID) else { return }
        guard optionHeld else { setSolo(channelID, !t.solo); return }
        optionUsedForOther = true       // this ⌥ press was for the solo: the tool pie stays shut
        exclusiveSolo(channelID)
    }

    /// Touch menus and ⌥-press use the same exclusive state change and one undo step.
    func exclusiveSolo(_ channelID: UUID) {
        guard project.track(channelID) != nil else { return }
        learnTouched(.solo(channelID))
        let on = !isExclusivelySoloed(channelID)
        edit(on ? "Exclusive Solo" : "Unsolo") { _ = $0.exclusiveSolo(channelID) }
        showReadout(channelID, on ? "Exclusive Solo" : "Solo", on ? "ON" : "OFF")
    }

    func isExclusivelySoloed(_ channelID: UUID) -> Bool {
        project.track(channelID)?.solo == true && !project.allChannels.contains { $0.solo && $0.id != channelID }
    }

    /// Solo Safe (the track header's or mixer strip's menu): the channel keeps sounding while
    /// other channels are soloed. The master needs none: it always sounds.
    func setSoloSafe(_ channelIDs: [UUID], _ on: Bool) {
        let ids = channelIDs.filter { $0 != project.master.id }
        guard let first = ids.first else { return }
        edit(on ? "Solo Safe" : "Solo Safe Off") { p in for id in ids { p.update(id) { $0.soloSafe = on } } }
        showReadout(first, "Solo Safe", on ? "ON" : "OFF")
    }

    /// Any channel soloed: the global Solo Clear / Recall key lights.
    var anySolo: Bool { project.allChannels.contains { $0.solo } }

    /// A saved solo set can be recalled after Clear, so the key remains active while unlit.
    var canRecallSolo: Bool {
        !soloRecallIDs.isDisjoint(with: Set(project.allChannels.map(\.id)))
    }

    /// Global Solo Clear / Recall (Ctrl-Opt-Cmd-S): first press snapshots the exact
    /// soloed channels and clears them; the next restores only that snapshot. The snapshot stays
    /// available so repeated presses alternate between the same set and silence. Tracks, buses
    /// and master are treated uniformly; deleted channels are pruned when recalled.
    func clearAllSolos() {
        let channels = project.allChannels
        if channels.contains(where: \.solo) {
            soloRecallIDs = Set(channels.filter(\.solo).map(\.id))
            edit("Clear Solo") { p in
                for channel in p.allChannels where channel.solo {
                    p.update(channel.id) { $0.solo = false }
                }
            }
            return
        }

        let liveIDs = Set(channels.map(\.id))
        soloRecallIDs.formIntersection(liveIDs)
        guard !soloRecallIDs.isEmpty else { return }
        let recalledIDs = soloRecallIDs
        edit("Recall Solo") { p in
            for channel in p.allChannels {
                let shouldSolo = recalledIDs.contains(channel.id)
                if channel.solo != shouldSolo {
                    p.update(channel.id) { $0.solo = shouldSolo }
                }
            }
        }
    }

    /// Any channel muted: the Tracks area's Mute All key lights.
    var anyMute: Bool { project.allChannels.contains { $0.mute } }

    /// The Mute All key (Ctrl-Opt-Cmd-M), one undo step either way: with anything muted, mute
    /// comes off every track, bus and the master; with nothing muted, every track is muted
    /// (buses and the master stay open, so unmuting one track brings it straight back).
    func toggleMuteAll() {
        if anyMute {
            edit("Unmute All") { p in for t in p.allChannels where t.mute { p.update(t.id) { $0.mute = false } } }
        } else {
            guard !project.tracks.isEmpty else { return }
            edit("Mute All") { p in for t in p.tracks { p.update(t.id) { $0.mute = true } } }
        }
    }

    func setArmed(_ channelID: UUID, _ on: Bool) {
        learnTouched(.arm(channelID))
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
        let trimmed = NameText.oneLine(name).uppercased()
        guard !trimmed.isEmpty else { return }
        edit("Rename") { $0.update(channelID) { $0.name = trimmed } }
    }
}

// MARK: - What an edit changes on a frozen track (FreezeLock)

extension Track {
    /// The Audio FX instances in the order the sound passes them (empty slots nil).
    var audioFXInOrder: [UUID?] {
        rack.processingOrder.map { rack.slots[$0]?.instanceID }
    }

    /// Commit Through This Effect: the commit point's position in `audioFXInOrder` (nil = none,
    /// or its plug-in was removed: Freeze Mode applies).
    var freezeCommitPosition: Int? { FreezeCommit.position(of: freezeThrough, inOrder: audioFXInOrder) }

    /// A frozen track whose plug-ins have nothing left to do (Pre Fader, no commit point): they unload.
    var freezeUnloadsPlugins: Bool { freezeMode == .preFader && freezeCommitPosition == nil }

    /// True when the track's render holds `part`.
    func freezeLocks(_ part: FreezeLock.Part) -> Bool {
        FreezeLock.locked(part, mode: freezeMode, committed: freezeCommitPosition != nil)
    }

    /// What the render holds, for the Inspector and menus: "Pre Fader", "Source Only" or
    /// "Through PRISM EQ".
    var freezeModeTitle: String {
        let order = rack.processingOrder
        guard let p = freezeCommitPosition, let i = order.indices.contains(p) ? order[p] : nil,
              let slot = rack.slots[i] else { return freezeMode.rawValue }
        return "Through \(slot.displayName)"
    }

    /// The parts of this track `after` differs in. Plug-in state blobs (`auState`) are left out:
    /// they are refreshed from the running plug-ins by many edits without anything changing.
    func freezeChanges(to after: Track) -> Set<FreezeLock.Part> {
        var out: Set<FreezeLock.Part> = []
        // The Inspector's playback parameters shape the notes the render holds.
        if regions != after.regions || playback != after.playback { out.insert(.regions) }
        func inst(_ s: InstrumentSlot?) -> InstrumentSlot? { var s = s; s?.auState = nil; return s }
        func midi(_ s: MidiSlot?) -> MidiSlot? { var s = s; s?.auState = nil; return s }
        func fx(_ s: RackSlot?) -> RackSlot? { var s = s; s?.auState = nil; return s }
        if inst(instrument) != inst(after.instrument) { out.insert(.instrument) }
        if midiRack.slots.map(midi) != after.midiRack.slots.map(midi) { out.insert(.midiFX) }
        // Commit Through: the Audio FX up to the commit point are in the render, the rest live.
        let commit = freezeCommitPosition
        if let commit {
            let order = rack.processingOrder
            let held = order.prefix(commit + 1), live = order.dropFirst(commit + 1)
            func slots(_ t: Track, _ idx: ArraySlice<Int>) -> [RackSlot?] { idx.map { t.rack.slots.indices.contains($0) ? fx(t.rack.slots[$0]) : nil } }
            if slots(self, held) != slots(after, held) { out.insert(.committedFX) }
            if slots(self, live) != slots(after, live) { out.insert(.audioFX) }
        } else if rack.slots.map(fx) != after.rack.slots.map(fx) {
            out.insert(.audioFX)
        }
        // Route Effects Rack before Audio FX reorders the whole chain, the committed part too.
        if rack.efxRackFirst != after.rack.efxRackFirst { out.insert(.audioFX); if commit != nil { out.insert(.committedFX) } }
        if console != after.console || inputTrimDecibels != after.inputTrimDecibels { out.insert(.console) }
        if automation != after.automation {
            var source = Set(midiRack.loaded.map(\.instanceID))
            if let i = instrument { source.insert(i.instanceID) }
            // Committed Audio FX are part of the render like the source: their lanes are locked too.
            if let commit { source.formUnion(FreezeCommit.split(audioFXInOrder, through: commit).committed) }
            func lanes(_ t: Track, _ fxLanes: Bool) -> [AutomationLane] {
                t.automation.filter { lane in
                    switch lane.target {
                    case .parameter(let instance, _): return source.contains(instance) != fxLanes
                    case .dryWet(let instance): return source.contains(instance) != fxLanes
                    default: return false
                    }
                }
            }
            if lanes(self, false) != lanes(after, false) { out.insert(.sourceAutomation) }
            if lanes(self, true) != lanes(after, true) { out.insert(.fxAutomation) }
        }
        if freezeMode != after.freezeMode || freezeThrough != after.freezeThrough { out.insert(.freezeMode) }
        if !recordArmed && after.recordArmed { out.insert(.arm) }
        return out
    }
}

extension Project {
    /// The first frozen track (frozen before and after, on the same render) whose locked parts
    /// `after` changes, with the part. nil = the edit may go ahead.
    func freezeBlock(to after: Project) -> (name: String, part: FreezeLock.Part)? {
        for (i, t) in tracks.enumerated() where t.frozenClipID != nil {
            let a: Track? = after.tracks.indices.contains(i) && after.tracks[i].id == t.id ? after.tracks[i] : after.tracks.first(where: { $0.id == t.id })
            guard let a, a.frozenClipID == t.frozenClipID else { continue }
            if let part = FreezeLock.blocking(t.freezeChanges(to: a), mode: t.freezeMode, committed: t.freezeCommitPosition != nil) { return (t.name, part) }
        }
        return nil
    }
}
