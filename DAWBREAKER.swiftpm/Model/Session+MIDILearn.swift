// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Session: Learn MIDI (⌘L) and controller assignments
//
// The pure rules are in Model/MIDILearn.swift; `MIDIControlRouter` (Engine) takes the
// messages off the MIDI thread. Here: what the last touched control is, learning, and
// applying a controller's value through the same setters the screen uses (so the readout,
// latch automation, the engine and undo all behave as if the control was moved by hand).

extension Session {
    // MARK: Learn on / off

    func toggleMIDILearn() {
        if hotCueMIDILearn != nil { hotCueMIDILearn = nil }
        midiLearnOn.toggle()
        learnTarget = nil
        if midiLearnOn {
            endMIDIGesture()
            learnStatus = "LEARN MIDI · TOUCH A CONTROL, THEN MOVE ONE ON YOUR MIDI DEVICE · ⌘L ENDS"
        } else {
            learnStatus = ""
            flash("LEARN MIDI OFF · \(allMIDIAssignments.count) ASSIGNED")
        }
        refreshMIDIControlRouter()
    }

    /// Every assignment in force: this project's and the app-wide transport ones.
    var allMIDIAssignments: [MIDIAssignment] { project.midiAssignments + midiCommandAssignments }

    /// After every commit (and Learn on / off): which controls the MIDI thread hands over.
    func refreshMIDIControlRouter() {
        let cueKeys = Set(project.midiAssignments.compactMap { assignment -> MIDIControlKey? in
            if case .hotCue = assignment.target { return assignment.key }
            return nil
        })
        engine.midiInput.controlRouter.configure(learning: midiLearnOn || hotCueMIDILearn != nil,
                                                 assigned: Set(allMIDIAssignments.map(\.key)),
                                                 beforeSurface: cueKeys)
    }

    /// Enter or leave Hot Cue learn. The onscreen pad is picked before its controller pad.
    func toggleHotCueMIDILearn(_ sampler: QuickSamplerInstance, pad: Int? = nil) {
        guard let trackID = track(holding: sampler),
              let instance = project.track(trackID)?.instrument?.instanceID else { return }
        if let pad, !(0..<QSHotCues.count).contains(pad) { return }
        if hotCueMIDILearn?.instance == instance {
            if let pad { hotCueMIDILearn?.targetPad = pad; sampler.selectedPad = pad }
            else { hotCueMIDILearn = nil }
        } else {
            if midiLearnOn { toggleMIDILearn() }
            hotCueMIDILearn = HotCueMIDILearn(instance: instance, targetPad: pad)
            if let pad { sampler.selectedPad = pad }
        }
        refreshMIDIControlRouter()
    }

    func selectHotCueMIDITarget(_ sampler: QuickSamplerInstance, pad: Int) {
        guard (0..<QSHotCues.count).contains(pad),
              let instance = hotCueMIDILearn?.instance,
              let trackID = track(holding: sampler),
              project.track(trackID)?.instrument?.instanceID == instance else { return }
        hotCueMIDILearn?.targetPad = pad
        sampler.selectedPad = pad
    }

    private func captureHotCueMIDI(_ events: [MIDIControlEvent]) {
        guard let learning = hotCueMIDILearn, let pad = learning.targetPad else { return }
        for event in events {
            guard let key = learning.capture(event) else { continue }
            // Global transport bindings live outside the project and cannot be part of
            // this project's undo step. Leave them assigned to their existing command.
            if midiCommandAssignments.contains(where: { $0.key == key }) {
                flash("THAT PAD CONTROLS TRANSPORT · CHOOSE ANOTHER MIDI PAD")
                continue
            }
            let instance = learning.instance
            guard let channel = channelHolding(instance: instance),
                  project.track(channel)?.instrument?.instanceID == instance,
                  engine.stockInstance(for: instance) is QuickSamplerInstance else {
                hotCueMIDILearn = nil
                refreshMIDIControlRouter()
                flash("Q-SAMPLER WAS REMOVED · MIDI LEARN CANCELLED")
                return
            }
            edit("Learn Hot Cue MIDI Pad") { project in
                project.midiAssignments = MIDILearnRules.learn(project.midiAssignments, key: key,
                                                               target: .hotCue(instance, pad), mode: .toggle)
            }
            hotCueMIDILearn?.targetPad = nil
            refreshMIDIControlRouter()
            flash("HOT CUE \(pad + 1) MAPPED TO \(key.label) · SELECT ANOTHER PAD OR EXIT LEARN")
            return
        }
    }

    // MARK: The control touched last (called by every setter while Learn is on)

    func learnTouched(_ target: LearnTarget) {
        guard midiLearnOn, learnTarget != target else { return }
        learnTarget = target
        learnStatus = "LEARN MIDI · \(learnLabel(target)) · NOW MOVE A CONTROL ON YOUR MIDI DEVICE"
    }

    func learnTouched(_ target: AutomationTarget, channel: UUID) {
        if stepSeq.learn != .off { sequencerLearnParameter(target, channel: channel) }
        if modulationPick != nil { modulationTouched(target, channel: channel) }
        guard midiLearnOn else { return }
        learnTouched(.channel(channel, target))
    }

    /// A plug-in (or console) parameter: the channel is the one that holds the instance.
    func learnTouched(_ target: AutomationTarget, instance: UUID) {
        if stepSeq.learn != .off, let channel = channelHolding(instance: instance) { sequencerLearnParameter(target, channel: channel) }
        guard midiLearnOn || modulationPick != nil, let channel = channelHolding(instance: instance) else { return }
        let saved = savedSeries500Target(target, channel: channel)
        if modulationPick != nil { modulationTouched(saved, channel: channel) }
        guard midiLearnOn else { return }
        learnTouched(.channel(channel, saved))
    }

    /// A control on a third-party plug-in's own screen was grabbed or moved: Learn MIDI (and a
    /// modulation pick) take it as the control touched last, as for the host's own controls of it.
    /// Which reports count is `PluginGrab` (Model/MIDILearn.swift).
    func auv3ControlReported(_ instance: UUID, address: UInt64, _ report: PluginGrab.Report) {
        guard midiLearnOn || modulationPick != nil, let unit = auv3Unit(instance),
              let channel = channelHolding(instance: instance) else { return }
        let target = AutomationTarget.parameter(instance: instance, id: AUv3Parameter.id(address))
        var lanePlaying = false
        if isTransportPlaying, let track = project.track(channel), track.automationMode != .off,
           let lane = track.lane(for: target) {
            lanePlaying = lane.enabled && !lane.points.isEmpty
        }
        guard PluginGrab.isGrab(report, marksGestures: unit.marksGestures, windowShowing: unit.viewShowing,
                                lanePlaying: lanePlaying) else { return }
        learnTouched(target, instance: instance)
    }

    func channelHolding(instance: UUID) -> UUID? {
        if let direct = project.allChannels.first(where: { c in
            c.id == instance || c.rack.slot(withInstance: instance) != nil || c.midiRack.slot(withInstance: instance) != nil
                || c.instrument?.instanceID == instance
        }) { return direct.id }
        if let parent = engine.series500Owner(ofChild: instance)?.ownerID,
           let channel = project.allChannels.first(where: { $0.rack.slot(withInstance: parent) != nil }) { return channel.id }
        return project.allChannels.first(where: { series500Child(instance, in: $0) != nil })?.id
    }

    // MARK: Messages from the controllers

    func midiControlEvents(_ events: [MIDIControlEvent]) {
        if hotCueMIDILearn != nil { captureHotCueMIDI(events); return }
        if midiLearnOn {
            AUv3ObserverPump.shared.drain()
            if let e = events.last(where: { !$0.isNoteOff }) { learn(from: e) }
            for e in events { midiControlLast[e.key] = e.value }
            return
        }
        let assignments = allMIDIAssignments
        guard !assignments.isEmpty else { return }
        var modes: [MIDIControlKey: LearnValueMode] = [:]
        for a in assignments { modes[a.key] = a.mode }
        for e in MIDILearnRules.coalesce(events, modes: modes) {
            let previous = midiControlLast[e.key]
            midiControlLast[e.key] = e.value
            for a in assignments where a.key == e.key { run(a, e, previous: previous) }
        }
    }

    private func learn(from e: MIDIControlEvent) {
        guard let target = learnTarget else {
            learnStatus = "LEARN MIDI · HEARD \(e.key.label) · TOUCH A CONTROL ON SCREEN FIRST"
            return
        }
        // A knob sends a stream of values: learn it once.
        if allMIDIAssignments.contains(where: { $0.key == e.key && $0.target == target }) { return }
        let mode = MIDILearnRules.defaultMode(for: e.key, targetIsSwitch: learnIsSwitch(target))
        if target.isCommand {
            midiCommandAssignments = MIDILearnRules.learn(midiCommandAssignments, key: e.key, target: target, mode: mode)
            // The same control may have driven something in the project: it now runs the command.
            if project.midiAssignments.contains(where: { $0.key == e.key }) {
                edit("Learn MIDI") { $0.midiAssignments.removeAll { $0.key == e.key } }
            }
            MIDILearnStore.save(midiCommandAssignments)
        } else {
            midiCommandAssignments.removeAll { $0.key == e.key }
            MIDILearnStore.save(midiCommandAssignments)
            edit("Learn MIDI") { $0.midiAssignments = MIDILearnRules.learn($0.midiAssignments, key: e.key, target: target, mode: mode) }
        }
        refreshMIDIControlRouter()
        learnStatus = "LEARNED \(e.key.label) → \(learnLabel(target)) · TOUCH ANOTHER CONTROL OR ⌘L TO END"
    }

    // MARK: Editing the list (Settings › MIDI › Controller Assignments)

    func setMIDIAssignment(_ id: UUID, _ change: (inout MIDIAssignment) -> Void) {
        if let i = midiCommandAssignments.firstIndex(where: { $0.id == id }) {
            change(&midiCommandAssignments[i])
            MIDILearnStore.save(midiCommandAssignments)
            settingsVersion += 1
        } else if project.midiAssignments.contains(where: { $0.id == id }) {
            edit("MIDI assignment") { p in
                if let i = p.midiAssignments.firstIndex(where: { $0.id == id }) { change(&p.midiAssignments[i]) }
            }
        }
        refreshMIDIControlRouter()
    }

    func removeMIDIAssignment(_ id: UUID) {
        if midiCommandAssignments.contains(where: { $0.id == id }) {
            midiCommandAssignments.removeAll { $0.id == id }
            MIDILearnStore.save(midiCommandAssignments)
            settingsVersion += 1
        } else {
            edit("Delete MIDI assignment") { $0.midiAssignments.removeAll { $0.id == id } }
        }
        refreshMIDIControlRouter()
    }

    func clearMIDIAssignments() {
        midiCommandAssignments.removeAll()
        MIDILearnStore.save(midiCommandAssignments)
        if !project.midiAssignments.isEmpty { edit("Clear MIDI assignments") { $0.midiAssignments.removeAll() } }
        settingsVersion += 1
        refreshMIDIControlRouter()
    }

    // MARK: Names

    func learnLabel(_ t: LearnTarget) -> String {
        func name(_ id: UUID) -> String { project.track(id)?.name ?? "REMOVED TRACK" }
        switch t {
        case .command(let c): return c.label
        case .hotCue(let instance, let pad):
            let name = channelHolding(instance: instance).flatMap { project.track($0)?.name } ?? "REMOVED SAMPLER"
            return "\(name) · HOT CUE \(pad + 1)"
        case .mute(let id): return "\(name(id)) · MUTE"
        case .solo(let id): return "\(name(id)) · SOLO"
        case .arm(let id): return "\(name(id)) · RECORD"
        case .channel(let id, let a):
            guard let track = project.track(id) else { return "REMOVED TRACK" }
            if case .parameter(let instance, let pid) = a {
                if instance == id, let spec = consoleSpec(pid) { return "\(track.name) · \(spec.label)" }
                if let h = engine.stockInstance(for: instance) as? StockHostControl, let spec = h.hostSpec(pid),
                   let slot = track.rack.slot(withInstance: instance)?.slot {
                    return "\(track.name) · \(slot.displayName) · \(spec.label)"
                }
                if learnRange(id, a) == nil { return "\(track.name) · \(pid.rawValue.uppercased()) (PLUG-IN REMOVED)" }
            }
            return "\(track.name) · \(automationLabel(a, in: track))"
        }
    }

    // MARK: Ranges and values

    enum LearnRange {
        /// The channel fader's travel (0 dB at three quarters).
        case fader
        case spec(ParameterSpec)
    }

    private func consoleSpec(_ id: ParameterID) -> ParameterSpec? {
        if id == ChannelConsole.offID { return .toggle(id, label: "CONSOLE ON") }
        return DeskModule.descriptor.spec(id)
    }

    func learnRange(_ channel: UUID, _ a: AutomationTarget) -> LearnRange? {
        guard let track = project.track(channel) else { return nil }
        switch a {
        case .volume: return .fader
        case .pan: return .spec(ParameterSpec(id: "learn.pan", label: "PAN", minimum: -1, maximum: 1, defaultValue: 0, unit: .pan))
        case .send(let i): return .spec(ParameterSpec(id: ParameterID("learn.send\(i)"), label: "SEND", minimum: 0, maximum: 1, defaultValue: 0, unit: .none))
        case .dryWet(let instance):
            guard track.rack.slot(withInstance: instance) != nil || series500Child(instance, in: track) != nil else { return nil }
            return .spec(ParameterSpec(id: "learn.drywet", label: "DRY/WET", minimum: 0, maximum: 1, defaultValue: 1, unit: .none))
        case .immersive(let axis):
            return .spec(ParameterSpec(id: ParameterID("learn.3d.\(axis.label)"), label: axis.label,
                                       minimum: axis.range.lowerBound, maximum: axis.range.upperBound, defaultValue: 0, unit: .none))
        case .vca(let group):
            guard project.mixGroups.contains(where: { $0.id == group }) else { return nil }
            return .fader
        case .parameter(let instance, let id):
            if instance == channel { return consoleSpec(id).map { .spec($0) } }
            if let f = track.rack.slot(withInstance: instance), let s = f.slot.automationSpec(id) { return .spec(s) }
            if let child = series500Child(instance, in: track), let s = child.saved.descriptor?.spec(id) { return .spec(s) }
            if let f = track.midiRack.slot(withInstance: instance), let s = f.slot.midiDescriptor?.spec(id) { return .spec(s) }
            if let inst = track.instrument, inst.instanceID == instance, let s = inst.automationSpec(id) { return .spec(s) }
            if channelHolding(instance: instance) == channel, let h = engine.stockInstance(for: instance) as? StockHostControl,
               let s = h.hostSpec(id) { return .spec(s) }
            if channelHolding(instance: instance) == channel, let s = auv3ControlSpec(instance, id) { return .spec(s) }
            return nil
        }
    }

    private func learnIsSwitch(_ t: LearnTarget) -> Bool {
        switch t {
        case .command, .mute, .solo, .arm, .hotCue: return true
        case .channel(let id, let a):
            if case .spec(let s)? = learnRange(id, a) { return s.isSwitch }
            return false
        }
    }

    /// The target's value now (before automation), in its own units.
    func learnCurrent(_ channel: UUID, _ a: AutomationTarget) -> Double? {
        guard let track = project.track(channel) else { return nil }
        switch a {
        case .volume: return track.faderDecibels
        case .pan: return track.pan
        case .send(let i): return track.sendLevels.indices.contains(i) ? track.sendLevels[i] : 0
        case .dryWet(let instance): return track.rack.slot(withInstance: instance)?.slot.dryWet ?? series500Child(instance, in: track)?.saved.dryWet
        case .immersive(let axis): return track.immersive.value(axis)
        case .vca(let group): return project.mixGroups.first { $0.id == group }?.vcaDecibels
        case .parameter(let instance, let id):
            if instance == channel { return track.console[id] ?? consoleSpec(id)?.defaultValue }
            if let f = track.rack.slot(withInstance: instance), let v = f.slot.baseValue(id) { return v }
            if let child = series500Child(instance, in: track), let v = child.saved.baseValue(id) { return v }
            if let f = track.midiRack.slot(withInstance: instance), let s = f.slot.midiDescriptor?.spec(id) { return f.slot.parameters[id] ?? s.defaultValue }
            if let inst = track.instrument, inst.instanceID == instance, let v = inst.baseValue(id) { return v }
            if let h = engine.stockInstance(for: instance) as? StockHostControl { return MainActor.assumeIsolated { h.hostValue(id) } }
            if let a = AUv3Parameter.address(of: id) { return auv3Unit(instance)?.parameterValue(a) }
            return nil
        }
    }

    private func normalized(_ r: LearnRange, _ v: Double) -> Double {
        switch r {
        case .fader: return LongFader.position(forDecibels: v)
        case .spec(let s): return s.normalized(v)
        }
    }

    private func denormalized(_ r: LearnRange, _ t: Double) -> Double {
        switch r {
        case .fader: return LongFader.decibels(forPosition: t)
        case .spec(let s): return s.denormalized(t)
        }
    }

    // MARK: Applying

    private func run(_ a: MIDIAssignment, _ e: MIDIControlEvent, previous: Double?) {
        let press = MIDILearnRules.isPress(e, previous: previous)
        switch a.target {
        case .hotCue(let instance, let pad):
            // Note-off must reach the sampler that handled note-on, even if focus changed.
            let released = e.isNoteOff || (!e.isNoteOn && e.value < 0.5)
            if released {
                if let held = heldHotCueMIDIControls.removeValue(forKey: e.key), let sampler = held.sampler {
                    hotCueRelease(sampler, held)
                }
                return
            }
            guard press, heldHotCueMIDIControls[e.key] == nil,
                  let sampler = engine.stockInstance(for: instance) as? QuickSamplerInstance,
                  track(holding: sampler) != nil, sampler.patch.hotCuesOn,
                  let held = hotCuePress(sampler, pad: pad, velocity: e.isNoteOn ? e.raw : noteVelocity) else { return }
            heldHotCueMIDIControls[e.key] = held
        case .command(let c):
            guard press else { return }
            endMIDIGesture()
            perform(c)
        case .mute(let id), .solo(let id), .arm(let id):
            guard let t = project.track(id) else { return }
            let now: Bool = { switch a.target { case .mute: return t.mute; case .solo: return t.solo; default: return t.recordArmed } }()
            var on = now
            if a.mode == .absolute, !e.isNoteOn, !e.isNoteOff { on = e.value >= 0.5 }
            else if press { on.toggle() }
            guard on != now else { return }
            endMIDIGesture()
            switch a.target {
            case .mute: setMute(id, on)
            case .solo: setSolo(id, on)
            default: setArmed(id, on)
            }
        case .channel(let id, let target):
            guard let range = learnRange(id, target), let current = learnCurrent(id, target) else { return }
            var value: Double
            switch a.mode {
            case .toggle:
                guard press else { return }
                if case .spec(let s) = range, s.isSwitch {
                    value = MIDILearnRules.toggled(current: current, minimum: s.minimum, maximum: s.maximum,
                                                   isTwoState: s.maximum - s.minimum <= 1)
                } else {
                    let here = normalized(range, current)
                    let mid = (a.minimum + a.maximum) / 2
                    value = denormalized(range, here >= mid ? min(a.minimum, a.maximum) : max(a.minimum, a.maximum))
                }
                endMIDIGesture()
                beginGesture()
                applyLearned(id, target, value)
                endGesture(label: "MIDI \(target.shortLabel)")
                return
            case .relative:
                let steps: Int
                if case .cc = e.key.control { steps = MIDILearnRules.relativeSteps(raw: e.raw) } else { steps = 0 }
                guard steps != 0 else { return }
                value = denormalized(range, MIDILearnRules.travel(relative: steps, current: normalized(range, current),
                                                                    minimum: a.minimum, maximum: a.maximum))
            case .absolute:
                if e.isNoteOff { return }
                value = denormalized(range, MIDILearnRules.travel(absolute: e.value, minimum: a.minimum, maximum: a.maximum))
            }
            if gestureBefore == nil { beginGesture() }
            applyLearned(id, target, value)
            scheduleMIDIGestureEnd(label: "MIDI \(target.shortLabel)")
        }
    }

    /// A remap or undo can remove a held pad's assignment before its note-off arrives.
    func releaseHeldHotCueMIDIControls() {
        for held in heldHotCueMIDIControls.values {
            if let sampler = held.sampler { hotCueRelease(sampler, held) }
        }
        heldHotCueMIDIControls.removeAll()
    }

    /// Sets the value through the screen's own setters.
    private func applyLearned(_ channel: UUID, _ a: AutomationTarget, _ value: Double) {
        guard project.track(channel) != nil else { return }
        switch a {
        case .volume: setFader(channel, decibels: value)
        case .pan: setPan(channel, value)
        case .send(let i): setSend(channel, index: i, level: value)
        case .dryWet(let instance): setDryWet(instance: instance, value)
        case .immersive(let axis): setImmersive(channel, axis, value)
        case .vca(let group): setVCALevel(group, decibels: value)
        case .parameter(let instance, let id):
            // Plug-ins and the console: as the face would move it (Model/Session+PluginControls.swift).
            if instance == channel { setParameter(instance: instance, id, value: value) } else { setPluginControl(instance, id, value) }
        }
    }

    private func perform(_ c: LearnCommand) {
        switch c {
        case .playStop: togglePlay()
        case .record: recordButton()
        case .capture: captureRecording()
        case .goToStart: returnToStart()
        case .cycle: toggleLoop()
        case .punch: togglePunch()
        case .metronome: toggleMetronome()
        case .countIn: toggleCountIn()
        case .forwardBar: nudge(bars: 1)
        case .rewindBar: nudge(bars: -1)
        case .undo: undo()
        case .redo: redo()
        case .playbackMode: togglePlaybackMode()
        case .backToArrangement: backToArrangement()
        }
    }

    // MARK: One undo step per controller move

    private func scheduleMIDIGestureEnd(label: String) {
        midiGestureEnd?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.midiGestureEnd = nil
            self?.endGesture(label: label)
        }
        midiGestureEnd = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    /// Closes a controller move now (before a button's own undo step, or Learn).
    func endMIDIGesture() {
        guard let work = midiGestureEnd else { return }
        work.cancel()
        midiGestureEnd = nil
        endGesture(label: "MIDI")
    }
}
