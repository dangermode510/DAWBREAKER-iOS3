// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: track stack patches (Model/TrackStackPatches.swift)
//
// On a throw-away session: a Summing Stack (two subtracks with an instrument, MIDI FX, Audio FX
// in both zones, sends, an output into the main, a nested Folder Stack) saves as one patch and
// lists in the Library; loading it makes a whole new stack with fresh IDs, the same plug-ins and
// settings, sends on the right auxes, routing inside the stack, no regions, one undo step; an
// aux that isn't in the song comes with the stack; Save Patch on a main saves the stack.

@MainActor extension SelfTest {
    static func stackPatchRegressions(_ check: (Bool, String) -> Void) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-SP-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder))

        let fx = PluginSource.internalModule(typeID: "danger.trim")
        var verb = Track(name: "VERB", kind: .bus)
        verb.rack.slots[0] = RackSlot(source: fx, parameters: [:])
        var a = Track(name: "KEYS", kind: .midi)
        a.instrument = InstrumentSlot(source: .internalModule(typeID: QuickSamplerStock.descriptor.typeID))
        a.rack.slots[0] = RackSlot(source: fx, parameters: [:])                      // Efx Rack
        a.rack.slots[Rack.slotCount] = RackSlot(source: fx, parameters: [:])         // Quick Track Audio FX
        a.rack.slots[Rack.slotCount]?.dryWet = 0.4
        a.faderDecibels = -4
        a.pan = -0.3
        a.regions = [Region(kind: .midi, name: "R", startBeats: 0, lengthBeats: 4)]
        a.recordArmed = true
        var b = Track(name: "PAD", kind: .audio)
        b.rack.slots[1] = RackSlot(source: fx, parameters: [:])
        b.rack.slots[1]?.bypassed = true
        let c = Track(name: "INNER", kind: .audio)
        s.edit("SP tracks") { p in
            p.buses = [Track(name: "SEND 1", kind: .bus), verb]
            p.tracks.append(contentsOf: [a, b, c])
        }
        // Sends: KEYS → VERB (aux 2) at 0.6, pre-fader, in Send slot 1.
        s.edit("SP sends") { p in
            p.update(a.id) { t in t.sendLevels = [0, 0.6, 0]; t.sendPre = [false, true]; t.sendSlots = [1] }
        }
        s.createTrackStack(.folder, from: [c.id])
        guard let inner = s.project.track(c.id)?.stackParentID else { check(false, "R STACK PATCH: the inner Folder Stack must be made"); return }
        s.createTrackStack(.summing, from: [a.id, b.id, inner])
        guard let main = s.project.track(a.id)?.stackParentID else { check(false, "R STACK PATCH: the Summing Stack must be made"); return }
        s.edit("SP main fx") { p in p.update(main) { $0.rack.slots[2] = RackSlot(source: fx, parameters: [:]) } }
        s.edit("SP output") { p in p.update(b.id) { $0.output = .bus(main) } }
        let before = s.project

        // Save from the main: one patch with the whole stack.
        s.savePatch(main, name: "Keys Stack")
        let saved = s.savedStackPatches
        check(saved.map(\.name) == ["Keys Stack"], "R STACK PATCH: Save Patch on a stack main must write one track stack patch the Library lists")
        check(s.savedPatches.isEmpty, "R STACK PATCH: a stack patch must not show up as a channel strip patch")
        guard let patch = saved.first else { return }
        check(patch.kind == .summing && patch.tracks.count == 5, "R STACK PATCH: the patch must hold the main and every subtrack, nested stacks too (got \(patch.tracks.count))")
        check(patch.tracks.allSatisfy { $0.regions.isEmpty && !$0.recordArmed }, "R STACK PATCH: regions and record arm stay with the song")
        check(patch.auxes.map(\.channel.name) == ["VERB"] && patch.auxes.first?.index == 1, "R STACK PATCH: the aux the stack sends to must be saved with it")
        check(s.project == before, "R STACK PATCH: saving must not change the song")

        // Load below the stack: a whole new stack, one undo step.
        s.select(main)
        let count = s.project.tracks.count
        let newMain = s.loadStackPatch(patch)
        let p = s.project
        check(p.tracks.count == count + 5, "R STACK PATCH: loading must add the main and every subtrack")
        guard let nm = newMain, let m = p.track(nm) else { check(false, "R STACK PATCH: loading must return the new main"); return }
        let inside = p.stackDescendantIDs(of: nm)
        let made = inside.compactMap { p.track($0) }
        check(m.stackKind == .summing && m.rack.loaded.count == 1 && inside.count == 4, "R STACK PATCH: the new main must be a Summing Stack with its plug-ins and four tracks inside")
        check(Set([nm] + inside).isDisjoint(with: Set(before.tracks.map(\.id))), "R STACK PATCH: every loaded track must get a new ID")
        check(p.tracks.firstIndex { $0.id == nm } == before.tracks.count, "R STACK PATCH: the stack must land below the selected stack")
        if let keys = made.first(where: { $0.name == "KEYS" }), let old = before.track(a.id) {
            check(keys.instrument?.source == old.instrument?.source && keys.instrument?.instanceID != old.instrument?.instanceID,
                  "R STACK PATCH: the instrument must come back with its own instance")
            check(keys.rack.slots[Rack.slotCount]?.dryWet == 0.4 && keys.rack.slots[0] != nil, "R STACK PATCH: Audio FX in both zones must come back with their settings")
            check(keys.faderDecibels == -4 && keys.pan == -0.3, "R STACK PATCH: fader and pan must come back")
            check(keys.sendLevels.count > 1 && keys.sendLevels[1] == 0.6 && keys.sendPre.count > 1 && keys.sendPre[1] && keys.sendSlots == [1],
                  "R STACK PATCH: the send must land on the same aux, pre-fader, in its slot")
            check(keys.regions.isEmpty && !keys.recordArmed, "R STACK PATCH: a loaded stack has no regions and nothing armed")
        } else { check(false, "R STACK PATCH: KEYS must be in the loaded stack") }
        if let pad = made.first(where: { $0.name == "PAD" }) {
            check(pad.output == .bus(nm), "R STACK PATCH: an output into the stack's main must point at the new main")
            check(pad.rack.slots[1]?.bypassed == true, "R STACK PATCH: a bypassed plug-in must stay bypassed")
        } else { check(false, "R STACK PATCH: PAD must be in the loaded stack") }
        check(made.contains { $0.stackKind == .folder } && p.buses.count == 2, "R STACK PATCH: the nested Folder Stack must come back and the matching aux be reused")
        s.undo()
        check(s.project.tracks.count == count && s.project.buses.count == 2, "R STACK PATCH: Undo must take the whole loaded stack away in one step")

        // In a song without the aux: it comes with the stack.
        s.edit("SP no verb") { p in p.buses = [Track(name: "SEND 1", kind: .bus)] }
        s.loadStackPatch(patch)
        let auxes = s.project.buses
        check(auxes.count == 2 && auxes[1].name == "VERB" && auxes[1].rack.loaded.count == 1, "R STACK PATCH: a missing aux must be added with its plug-ins")
        if let keys = s.project.tracks.last(where: { $0.name == "KEYS" }) {
            check(keys.sendLevels.count > 1 && keys.sendLevels[1] == 0.6, "R STACK PATCH: the send must feed the added aux")
        }

        // Delete.
        s.deleteStackPatch(patch)
        check(s.savedStackPatches.isEmpty, "R STACK PATCH: Delete Patch must remove the track stack patch")

        // Codable round trip.
        if let data = try? JSONEncoder().encode(patch), let back = try? JSONDecoder().decode(TrackStackPatch.self, from: data) {
            check(back == patch, "R STACK PATCH: a patch must survive a save unchanged")
        } else { check(false, "R STACK PATCH: a patch must encode and decode") }
    }
}
