// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AVFoundation
import Combine
import CoreGraphics
import Foundation
import UIKit

// MARK: - Session: knobs and faders, automation, module parameters and the control bar readout

extension Session {
    // MARK: Continuous controls (knobs, faders)

    //
    // A gesture is one undo step: `beginGesture` remembers the project, every move updates
    // the value and posts it to the engine, `endGesture` records the undo entry.
    func beginGesture() {
        if gestureBefore == nil { gestureBefore = project }
    }

    /// The roll owns its transaction, independently of faders, wheel turns and other editors.
    func beginRollEdit(_ owner: UUID) -> Bool {
        guard gestureBefore == nil else { return false }
        beginGesture()
        rollEditOwner = owner
        return true
    }

    @discardableResult func cancelRollEdit(_ owner: UUID? = nil) -> Bool {
        guard let current = rollEditOwner, owner == nil || owner == current else { return false }
        cancelGesture()
        return true
    }

    func endGesture(label: String) {
        rollEditOwner = nil
        commitLatchedAutomation()
        releaseAutomationTouches()
        guard let before = gestureBefore else { return }
        gestureBefore = nil
        if before != project { history.push(before, label: label) }
        finishModulationPick()          // a CONNECT pick waits for the touch to end
        liveLAN?.gestureEnded()
    }

    /// A one-finger edit that turned into a two-finger scroll or zoom (the piano roll): put the
    /// project back as it was when the edit began. No undo step, nothing autosaved. The edit's
    /// uncommitted changes never reached the engine, so it has nothing to undo either.
    func cancelGesture() {
        rollEditOwner = nil
        guard let before = gestureBefore else { return }
        gestureBefore = nil
        if before != project {
            project = before
            structureVersion += 1
        }
    }

    /// A stock plug-in's face changed its state (PRISM EQ). The instance already plays it; the
    /// project keeps a copy in the slot so undo / redo / save carry it. A drag is one undo step
    /// (began … ended); a tap is one step on its own. Moves are written to latch automation.
    func stockStateEdited(instance: UUID, data: Data, phase: StockEditPhase, label: String, changes: [(ParameterID, Double)]) {
        if frozenRefuses(instance: instance) { return }     // a frozen track's render holds it (Model/TrackFreeze.swift)
        if phase == .began { beginGesture() }
        if let first = changes.first { learnTouched(.parameter(instance: instance, id: first.0), instance: instance) }
        let before = project
        defer { if before != project { liveLAN?.otherSoundControlChanged(instance: instance) } }
        if let c = project.allChannels.first(where: { $0.rack.slot(withInstance: instance) != nil }),
           let index = c.rack.slot(withInstance: instance)?.index {
            let old = c.rack.slots[index]?.auState
            if old != data {
                // A KEY or SCALE picked on the face stops it following the project's key.
                let data = keyFollowHandEdit(instance: instance, typeID: c.rack.slots[index]?.source.internalTypeID, old: old, new: data)
                project.update(c.id) { $0.rack.slots[index]?.auState = data }
                // A choice that changes the plug-in's delay (PITCHLINE's MODE or STYLE): the engine
                // re-reads it, so delay compensation and Low Latency Mode follow at once.
                if let modes = (engine.stockInstance(for: instance)?.audioProcessor as? KitEffectProcessor)?.dsp as? KitLatencyModes,
                   modes.latencyParameters.contains(where: { KitState.decoded(old)?.values[$0] != KitState.decoded(data)?.values[$0] }) {
                    engine.apply(project)
                }
            }
            for (id, v) in changes { latch(c.id, .parameter(instance: instance, id: id), v) }
        } else if let t = project.tracks.first(where: { $0.instrument?.instanceID == instance }) {
            // A built-in instrument (Q-Sampler): its state lives in the instrument slot.
            let old = t.instrument?.auState
            if old != data {
                project.update(t.id) { $0.instrument?.auState = data }
                // Extra outputs routed to other auxes: the engine re-reads the routing.
                if let routes = t.instrument?.stockDescriptor?.auxOutputs, routes(old) != routes(data) { engine.apply(project) }
                // A sampler switching between pitched and slice modes changes MIDI address rules.
                // Rebuild only on this transition, never on every knob turn or analysis update.
                if t.instrument?.source.internalTypeID == QuickSamplerStock.typeID,
                   (old.map(QSSliceAddressCache.isSlice) ?? false) != QSSliceAddressCache.isSlice(data) {
                    engine.apply(project)
                }
            }
            for (id, v) in changes { latch(t.id, .parameter(instance: instance, id: id), v) }
        } else { return }
        switch phase {
        case .ended:
            endGesture(label: label)
        case .discrete:
            if gestureBefore == nil && before != project { history.push(before, label: label) }
        case .began, .changed:
            break
        }
    }

    /// A fader moved. A group linking VOLUME moves its other members by the same dB (⌥: alone).
    func setFader(_ channelID: UUID, decibels: Double) {
        learnTouched(.volume, channel: channelID)
        let old = project.track(channelID)?.faderDecibels ?? 0
        let v = moveFader(channelID, decibels: decibels)
        showReadout(channelID, "Volume", PanReadout.decibels(v))
        for peer in groupPeers(channelID, .volume) {
            moveFader(peer, decibels: MixGroups.moved(project.track(peer)?.faderDecibels ?? 0, by: v - old))
        }
    }

    /// One channel's fader, its live box, the engine and the automation it writes.
    @discardableResult private func moveFader(_ channelID: UUID, decibels: Double) -> Double {
        let v = min(max(decibels, MixGroups.faderFloor), MixGroups.faderCeiling)
        project.update(channelID) { $0.faderDecibels = v }
        live(channelID).faderDecibels = v
        if let node = engine.uiSnapshot?.channel(channelID) { engine.post(.channelFader(node, decibels: v)) }
        latch(channelID, .volume, v)
        return v
    }

    /// A pan moved. A group linking PAN moves its other members by the same amount (⌥: alone).
    func setPan(_ channelID: UUID, _ pan: Double) {
        learnTouched(.pan, channel: channelID)
        let old = project.track(channelID)?.pan ?? 0
        let v = movePan(channelID, pan)
        showReadout(channelID, "Pan", PanReadout.signed(v))
        for peer in groupPeers(channelID, .pan) { movePan(peer, (project.track(peer)?.pan ?? 0) + v - old) }
    }

    @discardableResult private func movePan(_ channelID: UUID, _ pan: Double) -> Double {
        let v = min(max(pan, -1), 1)
        project.update(channelID) { $0.pan = v }
        live(channelID).pan = v
        if let node = engine.uiSnapshot?.channel(channelID) { engine.post(.channelPan(node, value: v)) }
        latch(channelID, .pan, v)
        return v
    }

    func setTrim(_ channelID: UUID, decibels: Double) {
        guard !frozenRefuses(channel: channelID, .console) else { return }
        let v = min(max(decibels, -24), 24)
        project.update(channelID) { $0.inputTrimDecibels = v }
        live(channelID).trimDecibels = v
        showReadout(channelID, "Trim", PanReadout.decibels(v))
        if let node = engine.uiSnapshot?.channel(channelID) { engine.post(.channelTrim(node, decibels: v)) }
    }

    /// A send moved. A group linking SENDS moves the same send on its other members by the same
    /// dB; a member whose send is off keeps it off (⌥: alone).
    func setSend(_ channelID: UUID, index: Int, level: Double) {
        let old = project.track(channelID).map { index < $0.sendLevels.count ? $0.sendLevels[index] : 0 } ?? 0
        guard moveSend(channelID, index: index, level: level, readout: true) else { return }
        let new = project.track(channelID).map { index < $0.sendLevels.count ? $0.sendLevels[index] : 0 } ?? 0
        guard old > 0.0001, new > 0.0001 else { return }
        let delta = MixGroups.sendDecibels(new) - MixGroups.sendDecibels(old)
        for peer in groupPeers(channelID, .sends) {
            guard let t = project.track(peer), index < t.sendLevels.count, t.sendLevels[index] > 0.0001 else { continue }
            moveSend(peer, index: index, level: MixGroups.movedSend(t.sendLevels[index], byDecibels: delta), readout: false)
        }
    }

    /// One channel's send; false when it was refused (no such aux, or it would feed itself).
    @discardableResult private func moveSend(_ channelID: UUID, index: Int, level: Double, readout: Bool) -> Bool {
        guard index >= 0 && index < project.buses.count, project.track(channelID)?.canHostPlugins != false else { return false }
        if readout { learnTouched(.send(index), channel: channelID) }
        let v = min(max(level, 0), 1)
        let wasOff = (project.track(channelID)?.sendLevels.count ?? 0) <= index || (project.track(channelID)?.sendLevels[index] ?? 0) <= 0
        if wasOff && level > 0 && project.sendLoops(from: channelID, toBus: index) {
            flash("\(project.buses[index].name) WOULD FEED ITSELF"); return false
        }
        project.update(channelID) { t in
            while t.sendLevels.count <= index { t.sendLevels.append(0) }
            t.sendLevels[index] = v
        }
        // A send turned on: rebuild once, so the engine visits it (only sends that sound are
        // visited), the new path is delayed to match (Model/DelayCompensation.swift) and, from an
        // aux, the receiving aux renders after this one.
        if wasOff && v > 0 { engine.apply(project) }
        let l = live(channelID)
        while l.sends.count <= index { l.sends.append(0) }
        l.sends[index] = v
        if readout { showReadout(channelID, "Send \(index + 1)" + (project.buses.indices.contains(index) ? " → \(project.buses[index].name)" : ""),
                    PanReadout.decibels(v <= 0.0001 ? -120 : 20 * log10(v))) }
        latch(channelID, .send(index), v)
        if let node = engine.uiSnapshot?.channel(channelID) { engine.post(.channelSend(node.latestBank, index: index, level: v)) }
        return true
    }

    // MARK: Automation

    func shownAutomationTarget(_ trackID: UUID) -> AutomationTarget { automationTarget[trackID] ?? .volume }

    func setAutomationMode(_ trackID: UUID, _ mode: AutomationMode) {
        endAutomationPasses(on: trackID)
        edit("Automation \(mode.rawValue)") { $0.update(trackID) { $0.automationMode = mode } }
        showReadout(trackID, "Automation", mode.rawValue.uppercased())
    }

    /// A control moved while the transport plays. TOUCH, LATCH, WRITE and TRIM write it over its
    /// lane (Model/Session+AutomationWrite.swift). Record Automation with MIDI Regions: while a
    /// MIDI take records on this track, moves are written too (the track switches to READ);
    /// while playing with no take, moves are kept for Flashback Capture.
    func latch(_ channelID: UUID, _ target: AutomationTarget, _ value: Double) {
        let tr = engine.publishedTransport
        guard tr.playing, let t = project.track(channelID) else { return }
        if !takeInProgress { flashbackMoves.record(track: channelID, target: target, value: value, beat: tr.positionBeats, run: tr.run, lap: tr.lap) }
        if t.automationMode.records {
            automationTouched(channelID, target, value, mode: t.automationMode, beat: tr.positionBeats)
            return
        }
        let withMIDI = AppSettings.shared.recordAutomationWithMIDIRegions && takeInProgress && t.kind == .midi
            && channelID == selectedChannelID
        guard withMIDI else { return }
        let beat = tr.positionBeats
        project.update(channelID) { track in
            if withMIDI && track.automationMode == .off { track.automationMode = .read }
            if let i = track.automation.firstIndex(where: { $0.target == target }) {
                track.automation[i].write(beat: beat, value: value)
            } else {
                var lane = AutomationLane(target: target)
                lane.write(beat: beat, value: value)
                track.automation.append(lane)
            }
        }
        gesture.touched()       // only the lanes that draw it redraw while the knob turns
        automationDirty = true
    }

    /// After a LATCH pass (gesture ends), the lanes reach the engine as one edit.
    func commitLatchedAutomation() {
        guard automationDirty else { return }
        automationDirty = false
        engine.apply(project)
    }

    func addAutomationPoint(trackID: UUID, target: AutomationTarget, beat: Double, value: Double) {
        edit("Automation point") { p in
            p.update(trackID) { t in
                if let i = t.automation.firstIndex(where: { $0.target == target }) {
                    t.automation[i].points.append(AutomationPoint(beat: max(0, beat), value: value))
                } else {
                    t.automation.append(AutomationLane(target: target, points: [AutomationPoint(beat: max(0, beat), value: value)]))
                }
            }
        }
    }

    func deleteAutomationPoint(trackID: UUID, target: AutomationTarget, pointID: UUID) {
        edit("Delete automation point") { p in
            p.update(trackID) { t in
                guard let i = t.automation.firstIndex(where: { $0.target == target }) else { return }
                t.automation[i].points.removeAll { $0.id == pointID }
                if t.automation[i].points.isEmpty { t.automation.remove(at: i) }
            }
        }
    }

    func clearAutomation(trackID: UUID, target: AutomationTarget) {
        edit("Clear automation") { $0.update(trackID) { $0.automation.removeAll { $0.target == target } } }
    }

    // MARK: Module parameters

    /// `keyFollow: false`: the follow rule's own writes (they never count as a hand pick).
    func setParameter(instance: UUID, _ id: ParameterID, value: Double, keyFollow: Bool = true) {
        // The render plays these plug-ins: a change now would land part way through the file.
        if waitsForExport("PLUG-IN CONTROL") { return }
        if let channel = channelHolding(instance: instance), let track = project.track(channel),
           let child = series500Child(instance, in: track), let runtimeID = child.runtimeID,
           let rack = engine.series500Owner(ofChild: runtimeID), let parent = rack.ownerID {
            guard !frozenRefuses(instance: parent), let spec = child.saved.descriptor?.spec(id) else { return }
            learnTouched(.parameter(instance: instance, id: id), instance: instance)
            let stored = spec.clamped(value)
            if rack.set(runtimeID, id, stored) { latch(channel, .parameter(instance: child.saved.instanceID, id: id), stored) }
            return
        }
        guard !frozenRefuses(instance: instance) else { return }      // a frozen track's render holds it
        learnTouched(.parameter(instance: instance, id: id), instance: instance)
        var stored = value
        var isMidi = false
        // TUNE / KEYMAP: their parameters before and after, for the one-key rule below.
        var keyLink: (link: ProjectKeyFollow.Link, before: ParameterValues, after: ParameterValues)? = nil
        for c in project.allChannels {
            if let found = c.rack.slot(withInstance: instance) {
                let index = found.index, slot = found.slot
                if let spec = slot.descriptor?.spec(id) { stored = spec.clamped(value) }
                project.update(c.id) { $0.rack.slots[index]?.parameters[id] = stored }
                if let link = ProjectKeyFollow.link(slot.source.internalTypeID), !slot.isStock {
                    keyLink = (link: link, before: slot.parameters, after: project.track(c.id)?.rack.slots[index]?.parameters ?? slot.parameters)
                }
                break
            }
            if let found = c.midiRack.slot(withInstance: instance) {
                let index = found.index, slot = found.slot
                if let spec = slot.midiDescriptor?.spec(id) { stored = spec.clamped(value) }
                project.update(c.id) { $0.midiRack.slots[index]?.parameters[id] = stored }
                isMidi = true
                if let link = ProjectKeyFollow.link(slot.source.internalTypeID) {
                    keyLink = (link: link, before: slot.parameters, after: project.track(c.id)?.midiRack.slots[index]?.parameters ?? slot.parameters)
                }
                break
            }
        }
        defer {
            // One key for the song (Model/ProjectKeyFollow.swift): a KEY or SCALE picked by hand
            // turns the plug-in's follow switch off; the switch turned on takes the project's key.
            if keyFollow, let k = keyLink { settleKeyFollow(instance: instance, k.link, before: k.before, after: k.after) }
        }
        // The built-in console: the "instance" is the channel itself.
        var isConsole = false
        if !isMidi, project.allChannels.contains(where: { $0.id == instance }), project.allChannels.allSatisfy({ $0.rack.slot(withInstance: instance) == nil }) {
            // Old mixer Console E controls are no longer live; leave saved values untouched.
            guard DeskModule.descriptor.spec(id) != nil || id == ChannelConsole.offID else { return }
            if let spec = DeskModule.descriptor.spec(id) { stored = spec.clamped(value) }
            if id == ChannelConsole.offID { stored = value > 0.5 ? 1 : 0 }
            let wasOff = project.track(instance).map { ChannelConsole.isOff($0.console) }
            project.update(instance) { $0.console[id] = stored }
            isConsole = true
            if id == ChannelConsole.offID, let was = wasOff, was != (stored > 0.5) { structureVersion += 1 }
        }
        live(instance: instance, parameter: id).value = stored
        readoutForParameter(instance: instance, id: id, value: stored)
        if isConsole {
            if let node = engine.uiSnapshot?.channel(instance), let t = project.track(instance) {
                engine.post(.console(node, id: id, value: stored, active: AudioEngine.consoleIsActive(t.console)))
            }
            return
        }
        let owner = project.allChannels.first(where: { $0.rack.slot(withInstance: instance) != nil || $0.midiRack.slot(withInstance: instance) != nil })
        if let c = owner { latch(c.id, .parameter(instance: instance, id: id), stored) }
        if isMidi {
            if let proc = engine.midiProcessor(for: instance) {
                let node = owner.flatMap { engine.uiSnapshot?.channel($0.id) }
                engine.post(.midiParameter(proc, channel: node, id: id, value: stored))
            }
        } else if let node = engine.uiSnapshot?.slot(instance) {
            engine.post(.parameter(slot: node, id: id, value: stored))
        }
        liveLAN?.parameterChanged(instance: instance, id: id, value: stored)
    }

    private func settleKeyFollow(instance: UUID, _ link: ProjectKeyFollow.Link, before: ParameterValues, after: ParameterValues) {
        let key = project.key
        let now = after.stringKeyed
        var settled = now
        guard ProjectKeyFollow.handEdit(&settled, old: before.stringKeyed, link, root: key.root, scaleIndex: key.scaleIndex) else { return }
        for id in [link.follow, link.root, link.scale] {
            if let v = settled[id], v != now[id] { setParameter(instance: instance, ParameterID(id), value: v, keyFollow: false) }
        }
    }

    /// A kit plug-in's new state after a hand edit (its face, a Quick Track card, a learned
    /// control), with the one-key rule applied: picking KEY or SCALE turns the follow switch
    /// off; turning it on takes the project's key (Model/ProjectKeyFollow.swift). The instance
    /// is handed the settled state when the rule changed it.
    func keyFollowHandEdit(instance: UUID, typeID: String?, old: Data?, new data: Data) -> Data {
        guard let typeID, let link = ProjectKeyFollow.link(typeID), let index = KitParamCatalog.byType[typeID],
              var state = KitState.decoded(data) else { return data }
        // Both states in full (a saved state may hold only some values; missing = default).
        func full(_ d: Data?) -> [String: Double] {
            let v = index.values(from: KitState.decoded(d)?.values ?? [:])
            var out: [String: Double] = [:]
            for (p, x) in zip(index.params, v) { out[p.spec.id.rawValue] = x }
            return out
        }
        state.values = full(data)
        let key = project.key
        guard ProjectKeyFollow.handEdit(&state.values, old: full(old), link, root: key.root, scaleIndex: key.scaleIndex),
              let settled = state.encoded() else { return data }
        (engine.stockInstance(for: instance) as? StockProjectState)?.projectStateChanged(settled)
        return settled
    }

    func setDryWet(instance: UUID, _ value: Double) {
        if let channel = channelHolding(instance: instance), let track = project.track(channel),
           let child = series500Child(instance, in: track), let runtimeID = child.runtimeID,
           let rack = engine.series500Owner(ofChild: runtimeID), let parent = rack.ownerID {
            guard !frozenRefuses(instance: parent) else { return }
            learnTouched(.dryWet(instance: instance), instance: instance)
            let stored = min(1, max(0, value))
            if rack.set(runtimeID, ParameterLive.dryWetID, stored) { latch(channel, .dryWet(instance: child.saved.instanceID), stored) }
            return
        }
        guard !frozenRefuses(instance: instance) else { return }
        learnTouched(.dryWet(instance: instance), instance: instance)
        let v = min(max(value, 0), 1)
        for c in project.allChannels {
            guard let found = c.rack.slot(withInstance: instance) else { continue }
            let index = found.index
            project.update(c.id) { $0.rack.slots[index]?.dryWet = v }
            break
        }
        live(instance: instance, parameter: ParameterLive.dryWetID).value = v
        if let c = project.allChannels.first(where: { $0.rack.slot(withInstance: instance) != nil }),
           let f = c.rack.slot(withInstance: instance) {
            readout.show(title: "\(c.name) · \(f.slot.displayName) · Dry/Wet", value: String(format: "%.0f%% wet", v * 100))
        }
        if let c = project.allChannels.first(where: { $0.rack.slot(withInstance: instance) != nil }) { latch(c.id, .dryWet(instance: instance), v) }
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

    // MARK: Control bar readout: the value being changed shows in the top display

    /// Shows `message` in the notice pill at the top (UI/NoticePill.swift). A line shown again,
    /// or a new one while the pill is up, starts the hold time again: only the latest line's
    /// timer takes the pill down.
    func flash(_ message: String) {
        transientMessage = message
        transientSerial &+= 1
        let serial = transientSerial
        DispatchQueue.main.asyncAfter(deadline: .now() + NoticePillSpec.hold) { [weak self] in
            guard let self, self.transientSerial == serial else { return }
            self.transientMessage = nil
        }
    }

    /// "VOCALS · Pan" / "R12": shown in the top-bar display while it changes, then the
    /// playhead position comes back.
    /// A plug-in knob: "MIDI 1 · ECHO · TIME" / "250.0 ms".
    private func readoutForParameter(instance: UUID, id: ParameterID, value: Double) {
        for c in project.allChannels {
            if let f = c.rack.slot(withInstance: instance), let spec = f.slot.automationSpec(id) {
                readout.show(title: "\(c.name) · \(f.slot.displayName) · \(spec.label)", value: spec.formatted(value)); return
            }
            if let f = c.midiRack.slot(withInstance: instance), let spec = f.slot.midiDescriptor?.spec(id) {
                readout.show(title: "\(c.name) · \(f.slot.displayName) · \(spec.label)", value: spec.formatted(value)); return
            }
            if let inst = c.instrument, inst.instanceID == instance, let spec = inst.automationSpec(id) {
                readout.show(title: "\(c.name) · \(inst.displayName) · \(spec.label)", value: spec.formatted(value)); return
            }
            if c.id == instance, let spec = DeskModule.descriptor.spec(id) {
                readout.show(title: "\(c.name) · \(spec.label)", value: spec.formatted(value)); return
            }
            if c.id == instance, id == ChannelConsole.offID {
                readout.show(title: "\(c.name) · CONSOLE", value: ChannelConsole.text(value)); return
            }
        }
    }

    /// A control on a plug-in's own face (Red Clip, Console E, MS26, any AUv3):
    /// "BASS · MS26 · CUTOFF" / "6.20". An AUv3 only while its window is open, so a unit that
    /// moves its own parameters (LFOs, macros) never takes over the display.
    func readoutForPluginFace(instance: UUID, name: String, value: String) {
        for c in project.allChannels {
            var slotName: String?
            var external = false
            if let f = c.rack.slot(withInstance: instance) { slotName = f.slot.displayName; external = f.slot.source.isExternal }
            else if let f = c.midiRack.slot(withInstance: instance) { slotName = f.slot.displayName; external = f.slot.source.isExternal }
            else if let i = c.instrument, i.instanceID == instance { slotName = i.displayName; external = i.source.isExternal }
            guard let slotName else { continue }
            if external && !openPluginWindows.contains(instance) { return }
            readout.show(title: "\(c.name) · \(slotName) · \(name)", value: value)
            return
        }
    }

    func showReadout(_ channelID: UUID?, _ what: String, _ value: String) {
        let name = channelID.flatMap { project.track($0)?.name }
        readout.show(title: name.map { "\($0) · \(what)" } ?? what, value: value)
    }
}
