// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Session: CONVEROOM's own impulse responses (IR LOAD)
//
// The file picked is copied into the app (Documents/Impulses, `ImpulseFiles`) under a new name,
// so the song finds it again whatever happens to the original, and named on the slot
// (`RackSlot.impulseFile`, `impulseName`): one undo step. The engine plays it at the next graph
// build (Catalog/Modules/FXReverb.swift, `ConveroomModule.useImpulse`). Clearing goes back to
// the built-in rooms.

extension Session {
    /// The impulse's name a slot plays (nil = the built-in rooms).
    func impulseName(instance: UUID) -> String? {
        if let rack = engine.series500Owner(ofChild: instance), let i = rack.index(for: instance) { return rack.state.bays[i]?.impulseName }
        return project.allChannels.lazy.compactMap { $0.rack.slot(withInstance: instance)?.slot.impulseName }.first
    }

    /// Copies `url` into the app and plays it in the slot. A file that isn't audio is refused with a notice.
    func loadImpulse(instance: UUID, url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let name = ImpulseFiles.copyIn(url) else {
            flash("IR LOAD: \(url.lastPathComponent) can't be read as audio")
            return
        }
        let title = url.deletingPathExtension().lastPathComponent
        setImpulse(instance: instance, file: name, name: title, label: "Load IR \(title)")
    }

    /// Back to the built-in rooms (one undo step).
    func clearImpulse(instance: UUID) {
        guard impulseName(instance: instance) != nil else { return }
        setImpulse(instance: instance, file: nil, name: nil, label: "Built-in Rooms")
    }

    private func setImpulse(instance: UUID, file: String?, name: String?, label: String) {
        if let rack = engine.series500Owner(ofChild: instance), let owner = rack.ownerID,
           let bay = rack.index(for: instance), !frozenRefuses(instance: owner),
           let channel = project.allChannels.first(where: { $0.rack.slot(withInstance: owner) != nil }) {
            edit(label) { p in p.update(channel.id) { t in
                guard let index = t.rack.slot(withInstance: owner)?.index else { return }
                var state = rack.state
                state.bays[bay]?.impulseFile = file; state.bays[bay]?.impulseName = name
                t.rack.slots[index]?.auState = state.encoded()
            } }
            return
        }
        guard let c = project.allChannels.first(where: { $0.rack.slot(withInstance: instance) != nil }),
              let index = c.rack.slot(withInstance: instance)?.index else { return }
        edit(label) { p in
            p.update(c.id) { $0.rack.slots[index]?.impulseFile = file; $0.rack.slots[index]?.impulseName = name }
        }
        showReadout(c.id, "IR", name?.uppercased() ?? "ROOMS")
    }
}
