// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Modulation edits (Model/Modulation.swift): every change is one undo step

extension Session {
    /// A target's own value and range in its units, for the engine's modulation plans: the same
    /// value and range MIDI Learn uses, so every target a controller can reach can be modulated.
    func modulationRange(_ channel: UUID, _ target: AutomationTarget) -> (base: Double, minimum: Double, maximum: Double)? {
        guard let track = project.track(channel), let base = learnCurrent(channel, target) else { return nil }
        switch learnRange(channel, target) {
        case .fader?:
            let r = target.range(in: track)
            return (base, r.lowerBound, r.upperBound)
        case .spec(let spec)?:
            guard !spec.isSwitch else { return nil }       // on/off switches are not modulated
            return (base, spec.minimum, spec.maximum)
        case nil:
            return nil
        }
    }

    /// Adds a source to the channel; returns its id.
    @discardableResult
    func addModSource(_ channel: UUID, _ kind: ModSourceKind) -> UUID? {
        guard let t = project.track(channel), t.modulation.sources.count < ModRack.maxSources else {
            flash("UP TO \(ModRack.maxSources) MODULATORS ON A TRACK"); return nil
        }
        var id: UUID?
        edit("Add \(kind.label)") { p in p.update(channel) { id = $0.modulation.addSource(kind) } }
        return id
    }

    func removeModSource(_ channel: UUID, _ source: UUID) {
        guard let s = project.track(channel)?.modulation.source(source) else { return }
        edit("Remove \(s.name)") { p in p.update(channel) { $0.modulation.removeSource(source) } }
    }

    /// Changes a source's settings (rate, wave, steps …) as one undo step.
    func updateModSource(_ channel: UUID, _ source: UUID, _ label: String = "Modulator", _ change: (inout ModSource) -> Void) {
        edit(label) { p in
            p.update(channel) { t in
                guard let i = t.modulation.sources.firstIndex(where: { $0.id == source }) else { return }
                change(&t.modulation.sources[i])
            }
        }
    }

    /// Connects a source to a target on the same channel (the parameter menu's Modulate, or a
    /// source dragged onto a control). Refused when it would loop or already exists.
    @discardableResult
    func connectModulation(_ channel: UUID, source: UUID, to target: AutomationTarget, depth: Double = 0.25) -> Bool {
        let target = savedSeries500Target(target, channel: channel)
        guard let t = project.track(channel), let s = t.modulation.source(source) else { return false }
        guard t.modulation.allows(source: source, target: target, instrumentInstance: t.instrument?.instanceID) else {
            flash("A FOLLOWER CAN'T MOVE THE INSTRUMENT IT LISTENS TO"); return false
        }
        guard !t.modulation.routes.contains(where: { $0.source == source && $0.target == target }) else {
            flash("\(s.name) ALREADY MOVES \(automationLabel(target, in: t).uppercased())"); return false
        }
        guard modulationRange(channel, target) != nil else { flash("THIS CONTROL CAN'T BE MODULATED"); return false }
        var ok = false
        edit("Modulate \(automationLabel(target, in: t))") { p in
            p.update(channel) { ok = $0.modulation.connect(source, to: target, depth: depth, instrumentInstance: $0.instrument?.instanceID) != nil }
        }
        return ok
    }

    func updateModRoute(_ channel: UUID, _ route: UUID, _ label: String = "Modulation Depth", _ change: (inout ModRoute) -> Void) {
        edit(label) { p in
            p.update(channel) { t in
                guard let i = t.modulation.routes.firstIndex(where: { $0.id == route }) else { return }
                change(&t.modulation.routes[i])
            }
        }
    }

    func removeModRoute(_ channel: UUID, _ route: UUID) {
        edit("Remove Modulation") { p in p.update(channel) { $0.modulation.routes.removeAll { $0.id == route } } }
    }

    /// A MACRO knob while it turns: heard at once without rebuilding the graph; `commit` saves it
    /// (one undo step) when the finger lifts.
    func setMacro(_ channel: UUID, _ source: UUID, _ value: Double, commit: Bool) {
        let v = min(1, max(0, value))
        if let plan = engine.modulationPlans[channel], let i = plan.sourceIDs.firstIndex(of: source) { plan.macroLive[i] = v }
        guard commit else { return }
        updateModSource(channel, source, "Macro") { $0.macroValue = v }
        if let plan = engine.modulationPlans[channel], let i = plan.sourceIDs.firstIndex(of: source) { plan.macroLive[i] = .nan }
    }

    /// The routes that move a control, for its modulation ring and its menu.
    func modRoutes(_ channel: UUID, to target: AutomationTarget) -> [ModRoute] {
        project.track(channel)?.modulation.routes(to: savedSeries500Target(target, channel: channel)) ?? []
    }

    /// A modulated control's value this block, in its units (nil when not modulated).
    func modulatedValue(_ channel: UUID, _ target: AutomationTarget) -> Double? {
        let saved = savedSeries500Target(target, channel: channel)
        guard let plan = engine.modulationPlans[channel], let i = engine.modulationTargets[channel]?.firstIndex(of: saved), i < plan.destCount else { return nil }
        let v = plan.destValues[i]
        return v.isNaN ? nil : v
    }
}
