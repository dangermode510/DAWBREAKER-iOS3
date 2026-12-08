// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: Shift-drag to copy through a Session, R COPY DRAG
//
// The copy key (keyboard Shift or ⌥) and what each
// Shift-drag lands as: automation onto another parameter, a plug-in onto another track, a
// channel strip onto another track, the reorder preview keeping still while copying.
// The pure rules: Tests/CopyDragSelfTest.swift (also on Linux).

@MainActor extension SelfTest {
    static func copyDragRegressions(_ check: (Bool, String) -> Void) {
        CopyDragSelfTest.run(check)

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-COPYDRAG-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder))

        // The copy key.
        check(!s.copyHeld && !s.copyKey.held, "R COPY DRAG: no copy key must be down at the start")
        s.shiftHeld = true
        check(s.copyHeld && s.copyKey.held, "R COPY DRAG: the keyboard's Shift must be the copy key (and the views' box must follow it)")
        s.shiftHeld = false
        check(!s.copyHeld && !s.copyKey.held, "R COPY DRAG: letting go of Shift must end the copy")
        s.setOptionHeld(true)
        check(s.copyHeld, "R COPY DRAG: ⌥ must still copy")
        s.setOptionHeld(false)
        check(!s.copyHeld && !s.copyKey.held, "R COPY DRAG: letting go of ⌥ must end the copy")

        // Tracks: A with TRIM (input +4) and pan automation; B and a MIDI track M.
        let fx = PluginSource.internalModule(typeID: "danger.trim")
        var a = Track(name: "A", kind: .audio)
        a.rack.slots[0] = RackSlot(source: fx, parameters: [:])
        a.inputTrimDecibels = 3
        a.automation = [AutomationLane(target: .pan, points: [AutomationPoint(beat: 0, value: -1), AutomationPoint(beat: 8, value: 1)])]
        let b = Track(name: "B", kind: .audio)
        var m = Track(name: "M", kind: .midi)
        m.midiRack.slots[0] = MidiSlot(source: .internalModule(typeID: ArpModule.descriptor.typeID))
        let m2 = Track(name: "M2", kind: .midi)
        s.edit("Copy drag tracks") { $0.tracks.append(contentsOf: [a, b, m, m2]) }
        func track(_ id: UUID) -> Track? { s.project.track(id) }
        if let inst = track(a.id)?.rack.slots[0]?.instanceID { s.setParameter(instance: inst, TrimProcessor.P.input, value: 4) }

        // Automation: a plain pick only shows the parameter; Shift-click copies the curve onto it.
        s.automationTarget[a.id] = .pan
        s.pickAutomationTarget(trackID: a.id, .send(0))
        check(s.shownAutomationTarget(a.id) == .send(0) && track(a.id)?.lane(for: .send(0)) == nil,
              "R COPY DRAG: picking a parameter without Shift must only show it")
        s.automationTarget[a.id] = .pan
        s.shiftHeld = true
        s.pickAutomationTarget(trackID: a.id, .send(0))
        s.shiftHeld = false
        let sent = track(a.id)?.lane(for: .send(0))?.sorted ?? []
        check(sent.map(\.beat) == [0, 8] && sent.map(\.value) == [0, 1] && s.shownAutomationTarget(a.id) == .send(0),
              "R COPY DRAG: Shift-click on another parameter must copy the curve onto it, scaled to its range, and show it")
        check(track(a.id)?.lane(for: .pan)?.points.count == 2, "R COPY DRAG: the curve copied from must stay as it was")
        s.undo()
        check(track(a.id)?.lane(for: .send(0)) == nil, "R COPY DRAG: copying automation must be one undo step")
        s.copyAutomation(trackID: a.id, from: .pan, to: .volume)
        let vol = track(a.id)?.lane(for: .volume)?.sorted ?? []
        check(vol.first?.value == -60 && vol.last?.value == 6, "R COPY DRAG: Copy Curve To › Volume must map the pan curve onto −60…+6 dB")

        // A plug-in Shift-dragged onto another track.
        let placed = s.copyAudioEffect(from: a.id, at: 0, toTrack: b.id)
        let copied = track(b.id)?.rack.loaded.first
        check(placed && copied?.source == fx && copied?.parameters[TrimProcessor.P.input] == 4
              && copied?.instanceID != track(a.id)?.rack.slots[0]?.instanceID && track(a.id)?.rack.loaded.count == 1,
              "R COPY DRAG: a plug-in Shift-dragged onto another track must land there with its settings, a new instance, the original kept")
        s.undo()
        check(track(b.id)?.rack.loaded.isEmpty == true, "R COPY DRAG: a plug-in copied onto a track must be one undo step")
        check(!s.copyAudioEffect(from: a.id, at: 0, toTrack: a.id), "R COPY DRAG: a plug-in dropped back on its own track must not copy")
        let midiPlaced = s.copyMidiEffect(from: m.id, at: 0, toTrack: m2.id)
        check(midiPlaced && track(m2.id)?.midiRack.loaded.first?.source == m.midiRack.slots[0]?.source,
              "R COPY DRAG: a MIDI FX Shift-dragged onto another MIDI track must land there")

        // A channel strip Shift-dragged onto another track: plug-ins, trim; not the clipboard.
        let clipboardBefore = s.canPasteChannelStrip
        s.copyChannelStrip(from: a.id, to: b.id)
        // A's TRIM sits in an old-style rack bay: a copied strip carries it inside a 500 RACK
        // insert (ChannelStripSetting.apply › promoteLegacy500), its settings kept.
        let strip = track(b.id)?.rack.loaded.first
        let bay = Series500InsertState.decoded(strip?.auState).bays[0]
        check(track(b.id)?.rack.loaded.count == 1 && track(b.id)?.inputTrimDecibels == 3
              && strip?.source == PluginSource.internalModule(typeID: Series500Stock.typeID)
              && bay?.source == fx && bay?.parameters[TrimProcessor.P.input] == 4
              && bay?.instanceID != track(a.id)?.rack.slots[0]?.instanceID,
              "R COPY DRAG: a channel strip Shift-dragged onto another track must copy its plug-ins and settings (got \(strip?.displayName ?? "nothing"), bay \(bay?.displayName ?? "empty"))")
        check(s.canPasteChannelStrip == clipboardBefore, "R COPY DRAG: a channel strip drag must leave the Copy / Paste clipboard alone")
        check((s.project.tracks.map(\.id).firstIndex(of: a.id) ?? .max) < (s.project.tracks.map(\.id).firstIndex(of: b.id) ?? .min),
              "R COPY DRAG: copying a channel strip must not move the track")

        // The reorder preview while Shift is down: only the dragged row follows the finger.
        let rows = [a.id, b.id, m.id].map { TrackReorderPlan.Row(id: $0, parent: nil, length: 50) }
        if let plan = TrackReorderPlan(rows: rows, moving: a.id) {
            let box = TrackReorderBox()
            box.begin(plan, axis: .vertical)
            box.move(travel: 80, finger: .zero)
            check((box.motion.offsets[b.id] ?? 0) != 0, "R COPY DRAG: a plain track drag must make room")
            box.copying = true
            check((box.motion.offsets[b.id] ?? 0) == 0 && (box.motion.offsets[a.id] ?? 0) != 0,
                  "R COPY DRAG: with Shift down the other rows must stay put while the dragged one follows the finger")
            box.copying = false
            check((box.motion.offsets[b.id] ?? 0) != 0, "R COPY DRAG: letting go of Shift mid-drag must make room again")
            box.cancel()
        } else {
            check(false, "R COPY DRAG: a reorder plan must be made for the preview check")
        }
    }
}
