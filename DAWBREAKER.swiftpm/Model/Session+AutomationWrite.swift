// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Session: writing automation while the song plays (Model/AutomationWriter.swift)
//
// A control moved on a track in TOUCH, LATCH, WRITE or TRIM starts a pass on its lane; every
// display frame the passes write up to the playhead (`automationDisplayTick`, from the engine's
// display clock). Letting go ends a TOUCH or TRIM pass; LATCH and WRITE keep writing the last
// value until the song stops. WRITE also starts a pass on every lane of the track when the song
// starts. While a pass runs, its lane stands aside in the engine so the control's own value is
// what sounds (TRIM keeps playing the lane: what it shifts is heard on the next pass). Undo: a
// gesture's own step holds what it wrote; what passes write after it is one more step.

extension Session {
    /// A control moved (`latch` in Model/Session+Controls.swift) on a track that records.
    func automationTouched(_ channelID: UUID, _ target: AutomationTarget, _ value: Double, mode: AutomationMode, beat: Double) {
        let key = AutomationPassKey(channel: channelID, target: target)
        let now = ProcessInfo.processInfo.systemUptime
        if var pass = automationPasses[key] {
            if pass.mode == .trim {
                // A new touch measures from the lane's value where it begins.
                if !pass.touching { pass.reference = pass.original?.value(atBeat: beat) ?? value }
                pass.value = value - pass.reference
            } else {
                pass.value = value
            }
            pass.touching = true
            pass.lastMove = now
            automationPasses[key] = pass
            stepAutomationPass(key, to: beat)
            return
        }
        beginAutomationPass(key, mode: mode, beat: beat, value: value, touching: true)
    }

    /// A pass begins: the lane's old shape kept for TOUCH and TRIM, its value pinned where the
    /// pass starts, and (not TRIM) the lane taken out of the engine's plan.
    private func beginAutomationPass(_ key: AutomationPassKey, mode asked: AutomationMode, beat: Double, value: Double, touching: Bool) {
        guard let track = project.track(key.channel) else { return }
        if automationPasses.isEmpty { automationPassBefore = gestureBefore ?? project }
        let original = track.lane(for: key.target).flatMap { $0.points.isEmpty ? nil : $0 }
        // TRIM shifts a lane; a control with none yet is written as TOUCH.
        let mode: AutomationMode = asked == .trim && original == nil ? .touch : asked
        let reference = original?.value(atBeat: beat) ?? value
        automationPasses[key] = AutomationPass(target: key.target, mode: mode, original: original, startBeat: beat, lastBeat: beat,
                                               value: mode == .trim ? value - reference : value, reference: reference,
                                               touching: touching, lastMove: ProcessInfo.processInfo.systemUptime)
        project.update(key.channel) { t in
            if let i = t.automation.firstIndex(where: { $0.target == key.target }) {
                AutomationWrite.begin(&t.automation[i], at: beat)
            } else {
                t.automation.append(AutomationLane(target: key.target))
            }
        }
        if mode != .trim {
            engine.suspendedAutomation.insert(key)
            engine.apply(project)
        }
        stepAutomationPass(key, to: beat)
    }

    /// Writes one pass up to `beat`.
    private func stepAutomationPass(_ key: AutomationPassKey, to beat: Double) {
        guard var pass = automationPasses[key] else { return }
        let range = automationRange(key)
        project.update(key.channel) { t in
            guard let i = t.automation.firstIndex(where: { $0.target == key.target }) else { return }
            AutomationWrite.step(&pass, lane: &t.automation[i], to: beat, range: range)
        }
        automationPasses[key] = pass
        gesture.touched()           // only the lanes that draw it redraw
    }

    /// The target's range (TRIM holds its shifted values inside it).
    private func automationRange(_ key: AutomationPassKey) -> ClosedRange<Double> {
        if let r = modulationRange(key.channel, key.target), r.maximum > r.minimum { return r.minimum...r.maximum }
        if let t = project.track(key.channel) { return key.target.range(in: t) }
        return 0...1
    }

    /// A pass ends at its last beat: TOUCH and TRIM give the lane back its old values after it,
    /// and the lane plays again.
    private func endAutomationPass(_ key: AutomationPassKey) {
        guard let pass = automationPasses.removeValue(forKey: key) else { return }
        project.update(key.channel) { t in
            guard let i = t.automation.firstIndex(where: { $0.target == key.target }) else { return }
            AutomationWrite.end(&t.automation[i], original: pass.original, at: pass.lastBeat)
            if t.automation[i].points.isEmpty { t.automation.remove(at: i) }
        }
        engine.suspendedAutomation.remove(key)
    }

    /// A track's mode changed: what its lanes were writing ends where it stands.
    func endAutomationPasses(on channelID: UUID) {
        let keys = automationPasses.keys.filter { $0.channel == channelID }
        guard !keys.isEmpty else { return }
        for key in keys { endAutomationPass(key) }
        finishAutomationWriting()
    }

    /// Every finger is off (a gesture ended): TOUCH and TRIM passes end, LATCH and WRITE hold.
    func releaseAutomationTouches() {
        var ended = false
        for (key, pass) in automationPasses where pass.touching {
            if AutomationWrite.holdsAfterRelease(pass.mode) {
                automationPasses[key]?.touching = false
            } else {
                endAutomationPass(key)
                ended = true
            }
        }
        if ended { finishAutomationWriting() }
        // What the gesture's own undo step holds is done; later writing is a step of its own.
        if !automationPasses.isEmpty { automationPassBefore = project }
    }

    /// The engine's display clock, every frame (main thread).
    func automationDisplayTick(_ tr: TransportTelemetry) {
        let playing = tr.playing
        defer { automationWasPlaying = playing }
        if playing && !automationWasPlaying { startWritePasses(at: tr.positionBeats) }
        guard !automationPasses.isEmpty else { return }
        guard playing else {
            for key in Array(automationPasses.keys) { endAutomationPass(key) }
            finishAutomationWriting()
            return
        }
        let beat = tr.positionBeats
        let now = ProcessInfo.processInfo.systemUptime
        var ended = false
        for key in Array(automationPasses.keys) {
            guard let pass = automationPasses[key] else { continue }
            // A controller's touch (no gesture running) ends after a still half second.
            if pass.touching && gestureBefore == nil && now - pass.lastMove > AutomationWrite.touchTimeout {
                if AutomationWrite.holdsAfterRelease(pass.mode) { automationPasses[key]?.touching = false }
                else { stepAutomationPass(key, to: beat); endAutomationPass(key); ended = true; continue }
            }
            stepAutomationPass(key, to: beat)
        }
        if ended { finishAutomationWriting() }
    }

    /// WRITE: the song starts, so every lane of every track in WRITE is written over with the
    /// value it has where playback begins (a touch changes it).
    private func startWritePasses(at beat: Double) {
        for t in project.allChannels where t.automationMode == .write {
            for lane in t.automation where lane.enabled && !lane.points.isEmpty {
                let key = AutomationPassKey(channel: t.id, target: lane.target)
                guard automationPasses[key] == nil, let v = lane.value(atBeat: beat) else { continue }
                beginAutomationPass(key, mode: .write, beat: beat, value: v, touching: false)
            }
        }
    }

    /// Passes ended: the lanes reach the engine, and what was written after the last gesture is
    /// one undo step.
    private func finishAutomationWriting() {
        engine.apply(project)
        guard automationPasses.isEmpty, let before = automationPassBefore else { return }
        automationPassBefore = nil
        if gestureBefore == nil, before != project { history.push(before, label: "Write Automation") }
        structureVersion += 1
    }
}
