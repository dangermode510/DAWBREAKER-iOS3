// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import Combine

// MARK: - Shift-drag to copy: the session's side (the rules are in Model/CopyDrag.swift)

/// The copy key as views see it: keyboard Shift or ⌥, or the on-screen Shift key. Only the views
/// that draw a copy preview (and the Shift key itself) watch it.
final class CopyKeyLive: ObservableObject {
    /// Any copy key is down now.
    @Published fileprivate(set) var held = false
    /// The on-screen Shift key (held or latched).
    @Published private(set) var screen = ShiftKeyLatch()
    var screenDown: Bool { screen.down }
    var screenLatched: Bool { screen.latched }

    func press(at now: TimeInterval) { screen.press(at: now) }
    func release(at now: TimeInterval) { screen.release(at: now) }
    func reset() { if screen != ShiftKeyLatch() { screen.reset() } }
    fileprivate func set(_ down: Bool) { if held != down { held = down } }
    /// Shift itself is down (keyboard Shift): the control bar's display shows SHIFT.
    @Published fileprivate(set) var shift = false
    fileprivate func setShift(_ down: Bool) { if shift != down { shift = down } }
}

extension Session {
    /// A copy key is down: keyboard Shift or ⌥, or the on-screen Shift key (held or latched).
    /// Every Shift-drag reads this when it is let go.
    var copyHeld: Bool { shiftHeld || optionHeld || copyKey.screenDown }

    /// Shift from the keyboard or the on-screen key (adding to a selection).
    var shiftDown: Bool { shiftHeld || copyKey.screenDown }

    func syncCopyKey() { copyKey.set(copyHeld); copyKey.setShift(shiftDown) }

    /// The on-screen Shift key (UI/CopyKey.swift).
    func screenShiftPressed() {
        copyKey.press(at: ProcessInfo.processInfo.systemUptime)
        syncCopyKey()
    }

    func screenShiftReleased() {
        let was = copyKey.screenLatched
        copyKey.release(at: ProcessInfo.processInfo.systemUptime)
        syncCopyKey()
        if copyKey.screenLatched != was { flash(copyKey.screenLatched ? "SHIFT LATCHED: DRAGS COPY" : "SHIFT OFF") }
    }

    // MARK: Automation onto another parameter

    /// Copies the curve on `from` onto `to` on the same track (scaled to its range, replacing
    /// what `to` had) and shows `to` in the lane. One undo step.
    func copyAutomation(trackID: UUID, from: AutomationTarget, to: AutomationTarget) {
        guard from != to, let t = project.track(trackID) else { return }
        guard let src = t.lane(for: from), !src.points.isEmpty else {
            flash("NO \(from.label(in: t).uppercased()) AUTOMATION TO COPY")
            automationTarget[trackID] = to
            return
        }
        let pts = AutomationCopy.converted(src.points, from: from.range(in: t), to: to.range(in: t))
        edit("Copy automation to \(to.label(in: t))") { p in
            p.update(trackID) { tr in
                if let i = tr.automation.firstIndex(where: { $0.target == to }) { tr.automation[i].points = pts }
                else { tr.automation.append(AutomationLane(target: to, points: pts)) }
            }
        }
        automationTarget[trackID] = to
        selectedAutomationPoints = []
        flash("COPIED \(from.label(in: t).uppercased()) → \(to.label(in: t).uppercased())")
    }

    /// The lane's parameter menu: Shift (or ⌥) down = copy the shown curve onto `target`;
    /// otherwise just show `target`.
    func pickAutomationTarget(trackID: UUID, _ target: AutomationTarget) {
        let shown = shownAutomationTarget(trackID)
        if copyHeld, target != shown { copyAutomation(trackID: trackID, from: shown, to: target) }
        else { automationTarget[trackID] = target }
    }

    // MARK: Plug-ins onto another track

    /// A copy of Audio FX slot `index` of `from` (with its running state, a fresh instance) onto
    /// `to`, in the first free slot of the same rack (Efx Rack / Quick Track Audio FX). One undo step.
    @discardableResult
    func copyAudioEffect(from: UUID, at index: Int, toTrack to: UUID) -> Bool {
        guard from != to, let src = projectWithLiveStates().track(from), src.rack.slots.indices.contains(index),
              let slot = src.rack.slots[index], let dest = project.track(to) else { return false }
        guard dest.canHostPlugins else { flash("\(dest.name.uppercased()) TAKES NO PLUG-INS"); return false }
        var placed = false
        edit("Copy \(slot.displayName) to \(dest.name)") { p in
            p.update(to) { t in
                var c = slot
                if let added = try? t.rack.add(c.source), let pos = t.rack.slot(withInstance: added.instanceID)?.index {
                    c.instanceID = added.instanceID
                    t.rack.slots[pos] = c
                    placed = true
                }
            }
        }
        if placed { flash("COPIED \(slot.displayName.uppercased()) → \(dest.name.uppercased())") }
        else { flash(Rack.zone(for: slot.source) == .quick ? "\(dest.name.uppercased()): AUDIO FX IS FULL (8/8)" : "\(dest.name.uppercased()): EFX RACK IS FULL (8/8)") }
        return placed
    }

    /// A copy of MIDI FX slot `index` of `from` onto `to`'s first free MIDI FX slot.
    @discardableResult
    func copyMidiEffect(from: UUID, at index: Int, toTrack to: UUID) -> Bool {
        guard from != to, let src = projectWithLiveStates().track(from), src.midiRack.slots.indices.contains(index),
              let slot = src.midiRack.slots[index], let dest = project.track(to) else { return false }
        guard dest.supportsInstrument else { flash("MIDI FX GO ON MIDI TRACKS"); return false }
        var placed = false
        edit("Copy \(slot.displayName) to \(dest.name)") { p in
            p.update(to) { t in
                guard let i = t.midiRack.firstEmptyIndex else { return }
                var c = slot
                c.instanceID = UUID()
                t.midiRack.slots[i] = c
                placed = true
            }
        }
        flash(placed ? "COPIED \(slot.displayName.uppercased()) → \(dest.name.uppercased())" : "\(dest.name.uppercased()): MIDI FX IS FULL (8/8)")
        return placed
    }

    // MARK: Channel strip onto another track

    /// `from`'s channel strip setting (plug-ins with their running state, instrument, console,
    /// input trim) onto `to`, without touching the Copy / Paste clipboard. One undo step.
    func copyChannelStrip(from: UUID, to: UUID) {
        guard from != to, let src = projectWithLiveStates().track(from), let dest = project.track(to) else { return }
        guard dest.canHostPlugins else { flash("\(dest.name.uppercased()) TAKES NO PLUG-INS"); return }
        applyChannelStrip(ChannelStripSetting(name: src.name, track: src), to: to, label: "Copy channel strip to \(dest.name)")
        flash("COPIED \(src.name.uppercased()) CHANNEL STRIP → \(dest.name.uppercased())")
    }
}
