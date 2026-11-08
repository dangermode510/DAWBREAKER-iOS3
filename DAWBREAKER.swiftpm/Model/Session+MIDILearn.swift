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
        engine.midiInput.controlRouter.configure(learning: midiLearnOn, assigned: Set(allMIDIAssignments.map(\.key)))
    }

    // MARK: The control touched last (called by every setter while Learn is on)

    func learnTouched(_ target: LearnTarget) {
        guard midiLearnOn, learnTarget != target else { return }
        learnTarget = target
        learnStatus = "LEARN MIDI · \(learnLabel(target)) · NOW MOVE A CONTROL ON YOUR MIDI DEVICE"
    }

    func learnTouched(_ target: AutomationTarget, channel: UUID) {
        guard midiLearnOn else { return }
        learnTouched(.channel(channel, target))
    }

    /// A plug-in (or console) parameter: the channel is the one that holds the instance.
    func learnTouched(_ target: AutomationTarget, instance: UUID) {
        guard midiLearnOn, let channel = channelHolding(instance: instance) else { return }
        learnTouched(.channel(channel, target))
    }

    func channelHolding(instance: UUID) -> UUID? {
        project.allChannels.first { c in
            c.id == instance || c.rack.slot(withInstance: instance) != nil || c.midiRack.slot(withInstance: instance) != nil
                || c.instrument?.instanceID == instance
        }?.id
    }

    // MARK: Messages from the controllers

    func midiControlEvents(_ events: [MIDIControlEvent]) {
        if midiLearnOn {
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
            return "\(track.name) · \(a.label(in: track))"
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
        return DeskModule.descriptor.spec(id) ?? ConsoleEStock.channelSpec(id)
    }

    func learnRange(_ channel: UUID, _ a: AutomationTarget) -> LearnRange? {
        guard let track = project.track(channel) else { return nil }
        switch a {
        case .volume: return .fader
        case .pan: return .spec(ParameterSpec(id: "learn.pan", label: "PAN", minimum: -1, maximum: 1, defaultValue: 0, unit: .pan))
        case .send(let i): return .spec(ParameterSpec(id: ParameterID("learn.send\(i)"), label: "SEND", minimum: 0, maximum: 1, defaultValue: 0, unit: .none))
        case .dryWet: return .spec(ParameterSpec(id: "learn.drywet", label: "DRY/WET", minimum: 0, maximum: 1, defaultValue: 1, unit: .none))
        case .immersive(let axis):
            return .spec(ParameterSpec(id: ParameterID("learn.3d.\(axis.label)"), label: axis.label,
                                       minimum: axis.range.lowerBound, maximum: axis.range.upperBound, defaultValue: 0, unit: .none))
        case .parameter(let instance, let id):
            if instance == channel { return consoleSpec(id).map { .spec($0) } }
            if let f = track.rack.slot(withInstance: instance), let s = f.slot.automationSpec(id) { return .spec(s) }
            if let f = track.midiRack.slot(withInstance: instance), let s = f.slot.midiDescriptor?.spec(id) { return .spec(s) }
            if let inst = track.instrument, inst.instanceID == instance, let s = inst.automationSpec(id) { return .spec(s) }
            if channelHolding(instance: instance) == channel, let h = engine.stockInstance(for: instance) as? StockHostControl,
               let s = h.hostSpec(id) { return .spec(s) }
            return nil
        }
    }

    private func learnIsSwitch(_ t: LearnTarget) -> Bool {
        switch t {
        case .command, .mute, .solo, .arm: return true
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
        case .dryWet(let instance): return track.rack.slot(withInstance: instance)?.slot.dryWet
        case .immersive(let axis): return track.immersive.value(axis)
        case .parameter(let instance, let id):
            if instance == channel { return track.console[id] ?? consoleSpec(id)?.defaultValue }
            if let f = track.rack.slot(withInstance: instance), let v = f.slot.baseValue(id) { return v }
            if let f = track.midiRack.slot(withInstance: instance), let s = f.slot.midiDescriptor?.spec(id) { return f.slot.parameters[id] ?? s.defaultValue }
            if let inst = track.instrument, inst.instanceID == instance, let v = inst.baseValue(id) { return v }
            if let h = engine.stockInstance(for: instance) as? StockHostControl { return MainActor.assumeIsolated { h.hostValue(id) } }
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

    /// Sets the value through the screen's own setters.
    private func applyLearned(_ channel: UUID, _ a: AutomationTarget, _ value: Double) {
        guard let track = project.track(channel) else { return }
        switch a {
        case .volume: setFader(channel, decibels: value)
        case .pan: setPan(channel, value)
        case .send(let i): setSend(channel, index: i, level: value)
        case .dryWet(let instance): setDryWet(instance: instance, value)
        case .immersive(let axis): setImmersive(channel, axis, value)
        case .parameter(let instance, let id):
            if instance == channel || track.midiRack.slot(withInstance: instance) != nil
                || track.rack.slot(withInstance: instance)?.slot.descriptor != nil {
                setParameter(instance: instance, id, value: value)
                return
            }
            // A stock plug-in whose state the project keeps (PRISM EQ, DOWNSHIFT, Quick Sampler).
            if let f = track.rack.slot(withInstance: instance), let type = f.slot.source.internalTypeID,
               let data = StockStateWriter.write(typeID: type, id, value, into: f.slot.auState) {
                let index = f.index
                project.update(channel) { $0.rack.slots[index]?.auState = data }
                stockStateWritten(channel, instance: instance, id: id, value: value, data: data, spec: f.slot.automationSpec(id))
                return
            }
            if let inst = track.instrument, inst.instanceID == instance, let type = inst.source.internalTypeID,
               let data = StockStateWriter.write(typeID: type, id, value, into: inst.auState) {
                project.update(channel) { $0.instrument?.auState = data }
                stockStateWritten(channel, instance: instance, id: id, value: value, data: data, spec: inst.automationSpec(id))
                return
            }
            // A stock face that keeps its own state (Red Clip, Console E): it shows the readout itself.
            if let h = engine.stockInstance(for: instance) as? StockHostControl {
                MainActor.assumeIsolated { h.hostSet(id, value) }
                latch(channel, .parameter(instance: instance, id: id), value)
            }
        }
    }

    private func stockStateWritten(_ channel: UUID, instance: UUID, id: ParameterID, value: Double, data: Data, spec: ParameterSpec?) {
        (engine.stockInstance(for: instance) as? StockProjectState)?.projectStateChanged(data)
        if let spec, let track = project.track(channel) {
            readout.show(title: "\(track.name) · \(AutomationTarget.parameter(instance: instance, id: id).label(in: track))", value: spec.formatted(value))
        }
        latch(channel, .parameter(instance: instance, id: id), value)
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
