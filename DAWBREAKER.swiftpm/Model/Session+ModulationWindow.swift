// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import Combine

// MARK: - Session: the Modulation window and its CONNECT pick (Model/ModulationRules.swift)

/// What the Modulation window watches while one of its sliders drags (only it redraws).
final class ModulationEdits: ObservableObject {
    @Published var version = 0
}

extension Session {
    /// The track the window shows: the focused one, when it is a track (auxes and the master
    /// have no modulators yet).
    var modulationTrackID: UUID? {
        guard let id = selectedChannelID, project.track(id) != nil, project.master.id != id else { return nil }
        return id
    }

    /// Shift-M, or Modulation… in a track's menu: opens the window (on top), or closes it.
    func toggleModulationWindow() {
        if modulationOpen && !popUpsHidden && windowStack.front(among: shownFloatingWindows) == .modulation {
            closeModulationWindow()
        } else {
            openModulationWindow()
        }
    }

    func openModulationWindow(for channel: UUID? = nil) {
        if let channel, selectedChannelID != channel { focusTrack(channel) }
        popUpsHidden = false
        modulationOpen = true
        raiseFloatingWindow(.modulation)
    }

    /// ✕ or ⌘W. A pick still waiting ends with it.
    func closeModulationWindow() {
        modulationOpen = false
        endModulationPick()
    }

    /// CONNECT on a source: the next control moved on its track gets wired to it. Pressed again
    /// (or on another source) the pick ends or moves.
    func toggleModulationPick(channel: UUID, source: UUID) {
        let pick = ModulationPick(channel: channel, source: source)
        if modulationPick == pick { endModulationPick(); return }
        modulationPick = pick
        modulationPickTarget = nil
        let name = project.track(channel)?.modulation.source(source)?.name ?? "THE SOURCE"
        flash("CONNECT \(name) · MOVE ANY CONTROL ON THIS TRACK")
    }

    func endModulationPick() {
        modulationPick = nil
        modulationPickTarget = nil
    }

    /// Every control setter reports here (through `learnTouched`) while a pick waits.
    func modulationTouched(_ target: AutomationTarget, channel: UUID) {
        guard let pick = modulationPick, modulationPickTarget == nil else { return }
        switch pick.touched(channel: channel) {
        case .otherTrack:
            flash("CONNECT MOVES CONTROLS ON \((project.track(pick.channel)?.name ?? "ITS TRACK").uppercased()) ONLY")
        case .connect:
            modulationPickTarget = target
            // After the setter returns; a turning knob connects when the finger lifts (endGesture).
            DispatchQueue.main.async { [weak self] in self?.finishModulationPick() }
        }
    }

    /// Wires the picked control once no touch is under way: its own undo step after the move's.
    func finishModulationPick() {
        guard gestureBefore == nil, let pick = modulationPick, let target = modulationPickTarget else { return }
        endModulationPick()
        guard let t = project.track(pick.channel), let s = t.modulation.source(pick.source) else { return }
        if connectModulation(pick.channel, source: pick.source, to: target) {
            flash("\(s.name) NOW MOVES \(automationLabel(target, in: t).uppercased())")
        }
    }

    /// A knob's menu › Modulate › New LFO: a new source wired to the control, one undo step.
    func modulateWithNewSource(_ channel: UUID, _ kind: ModSourceKind, target: AutomationTarget) {
        guard let t = project.track(channel), t.modulation.sources.count < ModRack.maxSources else {
            flash("UP TO \(ModRack.maxSources) MODULATORS ON A TRACK"); return
        }
        guard modulationRange(channel, target) != nil else { flash("THIS CONTROL CAN'T BE MODULATED"); return }
        var made: UUID?
        edit("Modulate \(automationLabel(target, in: t)) with \(kind.label)") { p in
            p.update(channel) { tr in
                guard let id = tr.modulation.addSource(kind) else { return }
                if tr.modulation.connect(id, to: target, instrumentInstance: tr.instrument?.instanceID) == nil {
                    tr.modulation.removeSource(id)
                } else { made = id }
            }
        }
        if made == nil { flash("A FOLLOWER CAN'T MOVE THE INSTRUMENT IT LISTENS TO") }
    }

    /// The controls of the track a route can reach, for the window's Add Route menu: every
    /// automation target that has a range to move in.
    func modulatableTargets(_ channel: UUID) -> [AutomationTarget] {
        guard let t = project.track(channel) else { return [] }
        return automationTargets(t).filter { modulationRange(channel, $0) != nil }
    }

    /// Each source's value this block (0…1) for the window's meters; nil when it isn't running.
    func modSourceValue(_ channel: UUID, _ source: UUID) -> Double? {
        guard let plan = engine.modulationPlans[channel], let i = plan.sourceIDs.firstIndex(of: source), i < plan.sourceCount else { return nil }
        let v = plan.sourceValues[i]
        return v.isFinite ? v : nil
    }

    // MARK: Sliders in the window: one undo step per drag, heard while it moves

    /// A slider in the window starts moving.
    func beginModulationDrag() { beginGesture() }

    /// The slider moves: the song (and the window) follow at once; the engine takes the new
    /// settings up to seven times a second (a rebuild carries every source's phase over).
    func moveModulation(_ channel: UUID, _ change: (inout ModRack) -> Void) {
        project.update(channel) { change(&$0.modulation) }
        modulationEdits.version &+= 1
        let now = Date().timeIntervalSinceReferenceDate
        if now - modulationAppliedAt > 0.15 {
            modulationAppliedAt = now
            engine.apply(project)
        }
    }

    /// The finger lifts: the engine gets the last value and the drag is one undo step.
    func endModulationDrag(_ label: String) {
        modulationAppliedAt = 0
        engine.apply(project)
        endGesture(label: label)
    }
}
