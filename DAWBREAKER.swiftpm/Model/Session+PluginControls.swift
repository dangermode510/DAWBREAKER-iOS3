// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Session: the host's own controls of any plug-in (Model/PluginControls.swift)
//
// One way in for every plug-in's parameters, whatever kind it is: the Quick Track cards'
// knobs, the generic window of an AUv3 with no view of its own, and Learn MIDI all read and set
// a parameter here. A move through `setPluginControl` is what the plug-in's own face would do:
// the sound, the face, the readout, latch automation and (for plug-ins whose state the song
// keeps) undo follow.

extension Session {
    // MARK: What a plug-in offers

    /// The AUv3 behind `instance`, when it is one and has loaded.
    func auv3Unit(_ instance: UUID) -> AUv3Unit? {
        guard let u = engine.unit(for: instance), u.state == .ready else { return nil }
        return u
    }

    /// Every control of the plug-in `instance`, in its own order (the generic list; a card
    /// shows a few). Empty while an AUv3 is still loading.
    func pluginControlSpecs(_ instance: UUID) -> [ParameterSpec] {
        guard let found = pluginPlace(instance), let t = project.track(found.channelID) else { return [] }
        switch found.place {
        case .midiFX(let i):
            if let d = t.midiRack.slots[i]?.midiDescriptor { return d.parameters }
        case .audioFX(let i):
            if let slot = t.rack.slots[i] {
                if let d = slot.descriptor { return d.parameters }
                let specs = stockSpecs(instance, state: slot.auState) { slot.automatableParameters }
                if !specs.isEmpty { return specs }
            }
        case .instrument:
            if let inst = t.instrument {
                let specs = stockSpecs(instance, state: inst.auState) { inst.automatableParameters }
                if !specs.isEmpty { return specs }
            }
        }
        if let h = engine.stockInstance(for: instance) as? StockHostControl { return h.hostSpecs }
        return auv3Controls(instance)?.specs ?? []
    }

    /// A stock plug-in's automation map for its state (PRISM EQ lists the bands in use), read
    /// again only when the state changes: cards redraw often and reading means decoding it.
    private func stockSpecs(_ instance: UUID, state: Data?, _ read: () -> [ParameterSpec]) -> [ParameterSpec] {
        if let c = stockControlCache[instance], c.state == state { return c.specs }
        let specs = read()
        stockControlCache[instance] = (state, specs)
        return specs
    }

    /// A loaded AUv3's writable parameters (with their groups), their specs and the ones it
    /// names for an overview, read once per load.
    private func auv3Controls(_ instance: UUID) -> (params: [AUv3Parameter], specs: [ParameterSpec], overview: [ParameterID])? {
        guard let u = auv3Unit(instance) else { return nil }
        let key = ObjectIdentifier(u)
        if let c = auv3ControlCache[instance], c.unit == key, c.revision == u.parameterTreeRevision { return (c.params, c.specs, c.overview) }
        let params = PluginControls.controls(u.parameters())
        let specs = auv3Specs(instance, params)
        let overview = u.overviewAddresses(count: PluginControls.cardCount).map(AUv3Parameter.id)
        auv3ControlCache[instance] = (key, u.parameterTreeRevision, params, specs, overview)
        return (params, specs, overview)
    }

    /// An AUv3's writable parameters with their groups (the generic window); empty while loading.
    func auv3Parameters(_ instance: UUID) -> [AUv3Parameter] { auv3Controls(instance)?.params ?? [] }

    /// An AUv3's writable parameters as specs; the first listing remembers the values they
    /// opened with (a double-tap goes back there).
    func auv3Specs(_ instance: UUID, _ params: [AUv3Parameter]) -> [ParameterSpec] {
        let controls = PluginControls.controls(params)
        var opening = auv3OpeningValues[instance] ?? [:]
        for p in controls where opening[p.address] == nil { opening[p.address] = p.value }
        if auv3OpeningValues[instance] != opening { auv3OpeningValues[instance] = opening }
        return controls.map { $0.spec(defaultValue: opening[$0.address]) }
    }

    /// The controls a Quick Track card shows: the ones picked for it, else the plug-in's
    /// overview (AUv3), else its first few.
    func quickControlSpecs(_ instance: UUID) -> [ParameterSpec] {
        let specs = pluginControlSpecs(instance)
        guard !specs.isEmpty else { return [] }
        let overview = auv3Controls(instance)?.overview ?? []
        return PluginControls.card(specs, overview: overview, picked: project.quickControls.byInstance[instance])
    }

    /// A card's control at `position` becomes `id` (the card's menu). Saved with the song, no undo step.
    func pickQuickControl(_ instance: UUID, _ id: ParameterID, at position: Int) {
        var picks = project.quickControls
        let showing = quickControlSpecs(instance).map(\.id)
        picks.byInstance[instance] = PluginControls.picking(id, at: position, current: showing)
        changeQuickControls(picks)
    }

    /// The card goes back to the plug-in's own choice.
    func resetQuickControls(_ instance: UUID) {
        guard project.quickControls.byInstance[instance] != nil else { return }
        var picks = project.quickControls
        picks.byInstance[instance] = nil
        changeQuickControls(picks)
    }

    /// Saves the cards' picks with the song and redraws once. `project` is not published, so
    /// without the `structureVersion` bump a card kept showing its old control until something
    /// else in the app redrew.
    private func changeQuickControls(_ picks: QuickControlPicks) {
        changeViewState(\.quickControls, picks)
        structureVersion += 1
    }

    // MARK: The generic window

    /// The plug-in window shows the generic controls: the AUv3 has no view, or Controls was picked.
    func showsGenericControls(_ instance: UUID) -> Bool {
        auv3WithoutView.contains(instance) || pluginControlsView.contains(instance)
    }

    /// Controls ⇄ Editor (an AUv3 with a view of its own).
    func togglePluginControlsView(_ instance: UUID) {
        if pluginControlsView.contains(instance) { pluginControlsView.remove(instance) } else { pluginControlsView.insert(instance) }
    }

    /// The AUv3 answered that it has no view: its window shows the generic controls.
    func auv3HasNoView(_ instance: UUID) {
        if !auv3WithoutView.contains(instance) { auv3WithoutView.insert(instance) }
    }

    // MARK: Values

    /// An AUv3 control's range (Learn MIDI), nil when it is not one of the loaded plug-in's parameters.
    func auv3ControlSpec(_ instance: UUID, _ id: ParameterID) -> ParameterSpec? {
        guard AUv3Parameter.address(of: id) != nil else { return nil }
        return auv3Controls(instance)?.specs.first { $0.id == id }
    }

    // MARK: Automation lanes

    /// Every target the track's lanes can drive: the track's own (Model/Automation.swift) plus
    /// the controls of plug-ins whose parameters the host reaches here (AUv3s, MS26, Red Clip,
    /// Console E), which their lanes play back (AudioEngine's automation plan).
    func automationTargets(_ track: Track) -> [AutomationTarget] {
        var out = track.automationTargets
        // A group's VCA, on its first channel (Model/VCAAutomation.swift).
        if let g = project.mixGroup(of: track.id), g.vca, project.vcaLaneHolder(g.id) == track.id { out.insert(.vca(group: g.id), at: 2) }
        var have = Set(out)
        var instances = track.midiRack.loaded.map(\.instanceID) + track.rack.loaded.map(\.instanceID)
        if let inst = track.instrument { instances.insert(inst.instanceID, at: 0) }
        for parent in track.rack.loaded where parent.source.internalTypeID == Series500Stock.typeID {
            for child in Series500InsertState.decoded(parent.auState).bays.compactMap({ $0 }) {
                guard let descriptor = child.descriptor else { continue }
                for spec in descriptor.parameters {
                    let target = AutomationTarget.parameter(instance: child.instanceID, id: spec.id)
                    if have.insert(target).inserted { out.append(target) }
                }
                let mix = AutomationTarget.dryWet(instance: child.instanceID)
                if have.insert(mix).inserted { out.append(mix) }
            }
        }
        for instance in instances {
            for spec in pluginControlSpecs(instance) {
                let t = AutomationTarget.parameter(instance: instance, id: spec.id)
                if have.insert(t).inserted { out.append(t) }
            }
        }
        return out
    }

    /// A lane's name: the plug-in and its control, for host-reached controls too ("au.12" → "DELAY · TIME").
    func automationLabel(_ target: AutomationTarget, in track: Track) -> String {
        switch target {
        case .parameter(let instance, let id):
            if let child = series500Child(instance, in: track), let spec = child.saved.descriptor?.spec(id) {
                return "\(child.saved.displayName) · \(spec.label)"
            }
        case .dryWet(let instance):
            if let child = series500Child(instance, in: track) { return "\(child.saved.displayName) · Dry/Wet" }
        case .vca(let group):
            return (project.mixGroups.first { $0.id == group }?.name.uppercased() ?? "GROUP") + " VCA"
        default:
            break
        }
        let label = target.label(in: track)
        guard case .parameter(let instance, let id) = target, label == id.rawValue,
              let spec = pluginControlSpecs(instance).first(where: { $0.id == id }) else { return label }
        let name = track.instrument?.instanceID == instance ? track.instrument?.displayName
            : track.rack.slot(withInstance: instance)?.slot.displayName ?? track.midiRack.slot(withInstance: instance)?.slot.displayName
        return (name.map { $0 + " · " } ?? "") + spec.label
    }

    /// A plug-in control's value now, in its own units (nil: not a plug-in control here).
    func pluginControlValue(_ instance: UUID, _ id: ParameterID) -> Double? {
        if let a = AUv3Parameter.address(of: id) { return auv3Unit(instance)?.parameterValue(a) }
        guard let channel = pluginPlace(instance)?.channelID else { return nil }
        return learnCurrent(channel, .parameter(instance: instance, id: id))
    }

    /// The live value a control draws from; it follows the plug-in (its face, presets, undo).
    func controlLive(_ instance: UUID, _ id: ParameterID) -> ParameterLive {
        // A new live starts at the plug-in's value (`currentParameterValue` asks it).
        controlLiveKeys.insert(ParameterKey(instance: instance, parameter: id))
        return live(instance: instance, parameter: id)
    }

    /// Lives of `instance` (nil = every plug-in) catch up with the plug-in; `only` narrows it to
    /// those parameters. Lives of plug-ins no longer in the song are let go.
    func refreshControlLives(_ instance: UUID?, only: Set<ParameterID>? = nil) {
        var inSong: [UUID: Bool] = [:]
        for key in controlLiveKeys where instance == nil || key.instance == instance {
            if let only, !only.contains(key.parameter) { continue }
            let here = inSong[key.instance] ?? (pluginPlace(key.instance) != nil)
            inSong[key.instance] = here
            guard here else {
                controlLiveKeys.remove(key)
                parameterLives[key] = nil
                continue
            }
            if let v = pluginControlValue(key.instance, key.parameter), let l = parameterLives[key], l.value != v { l.value = v }
        }
        if instance == nil {
            for id in auv3OpeningValues.keys where pluginPlace(id) == nil { auv3OpeningValues[id] = nil }
            for id in auv3ControlCache.keys where pluginPlace(id) == nil { auv3ControlCache[id] = nil }
            for id in stockControlCache.keys where pluginPlace(id) == nil { stockControlCache[id] = nil }
        }
    }

    // MARK: Setting

    /// Moves one control of a plug-in as its own face would. Wrap a drag in `beginGesture` /
    /// `endGesture` for one undo step (plug-ins whose state the song keeps).
    func setPluginControl(_ instance: UUID, _ id: ParameterID, _ value: Double) {
        defer { liveLAN?.otherSoundControlChanged(instance: instance, parameter: id) }
        if let channel = channelHolding(instance: instance), let track = project.track(channel),
           series500Child(instance, in: track) != nil {
            setParameter(instance: instance, id, value: value)
            return
        }
        guard let channel = pluginPlace(instance)?.channelID ?? (project.track(instance) != nil ? instance : nil) else { return }
        guard !frozenRefuses(instance: instance) else { return }      // a frozen track's render holds it
        if let a = AUv3Parameter.address(of: id) {
            guard let u = auv3Unit(instance) else { return }
            learnTouched(.parameter(instance: instance, id: id), instance: instance)
            u.setParameterValue(a, value)                  // its view and the control bar's readout follow
            if let v = u.parameterValue(a) {
                controlLive(instance, id).value = v
                latch(channel, .parameter(instance: instance, id: id), v)     // LATCH writes it; the lane plays it back
            }
            return
        }
        guard let track = project.track(channel) else { return }
        if instance == channel || track.midiRack.slot(withInstance: instance) != nil
            || track.rack.slot(withInstance: instance)?.slot.descriptor != nil {
            setParameter(instance: instance, id, value: value)
            return
        }
        learnTouched(.parameter(instance: instance, id: id), instance: instance)
        // A stock plug-in whose state the song keeps (PRISM EQ, DOWNSHIFT, Q-Sampler, kits).
        if let f = track.rack.slot(withInstance: instance), let type = f.slot.source.internalTypeID,
           let written = StockStateWriter.write(typeID: type, id, value, into: f.slot.auState) {
            let index = f.index
            let data = keyFollowHandEdit(instance: instance, typeID: type, old: f.slot.auState, new: written)
            project.update(channel) { $0.rack.slots[index]?.auState = data }
            stockStateWritten(channel, instance: instance, id: id, value: value, data: data, spec: f.slot.automationSpec(id))
        } else if let inst = track.instrument, inst.instanceID == instance, let type = inst.source.internalTypeID,
                  let data = StockStateWriter.write(typeID: type, id, value, into: inst.auState) {
            project.update(channel) { $0.instrument?.auState = data }
            stockStateWritten(channel, instance: instance, id: id, value: value, data: data, spec: inst.automationSpec(id))
        } else if let h = engine.stockInstance(for: instance) as? StockHostControl {
            // A stock face that keeps its own state (Red Clip, Console E, MS26): it shows the readout itself.
            MainActor.assumeIsolated { h.hostSet(id, value) }
            latch(channel, .parameter(instance: instance, id: id), value)
        }
        if let v = pluginControlValue(instance, id) { controlLive(instance, id).value = v }
    }

    private func stockStateWritten(_ channel: UUID, instance: UUID, id: ParameterID, value: Double, data: Data, spec: ParameterSpec?) {
        (engine.stockInstance(for: instance) as? StockProjectState)?.projectStateChanged(data)
        if let spec, let track = project.track(channel) {
            readout.show(title: "\(track.name) · \(automationLabel(.parameter(instance: instance, id: id), in: track))", value: spec.formatted(value))
        }
        latch(channel, .parameter(instance: instance, id: id), value)
    }

    /// The readout text for a control's value: the AUv3's own words when it has them.
    func pluginControlText(_ instance: UUID, _ spec: ParameterSpec, _ value: Double) -> String {
        if let a = AUv3Parameter.address(of: spec.id), let text = auv3Unit(instance)?.parameterText(a, value), !text.isEmpty { return text }
        if let h = engine.stockInstance(for: instance) as? StockHostControl, let text = h.hostText(spec.id, value) { return text }
        return spec.formatted(value)
    }
}
