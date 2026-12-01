// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - A/B compare and compare-with-opened, for every plug-in
//
// Each plug-in window's bar has an A/B key. The first press makes B, a copy of A, and B is what
// you hear and edit; each press after swaps the two, so you hear exactly what each bank holds.
// The preset menu adds Copy A to B / Copy B to A, and Compare with Opened: the plug-in as it was
// when its window opened, against how it is now (press again to come back).
// Works the same for stock plug-ins, Danger Audio modules and AUv3s: a bank is the slot's
// parameters, its saved state (stock and AUv3 state blob) and its MIX, applied through the same
// path as loading a preset, one undo step per swap. Banks live for the session, not in the song.

/// One plug-in setting: what a preset holds.
struct PluginState: Equatable {
    var parameters: ParameterValues
    var auState: Data?
    var dryWet: Double
}

/// The A/B banks of one plug-in: the one not playing, and which letter is playing.
struct PluginCompareBank: Equatable {
    var other: PluginState
    var onB: Bool

    /// The key's letter: what is playing now.
    var playing: String { onB ? "B" : "A" }

    /// After a swap: `current` goes into the other bank and the letter flips.
    mutating func swapped(current: PluginState) -> PluginState {
        let next = other
        other = current
        onB.toggle()
        return next
    }
}

extension Session {
    /// This plug-in's setting as it sounds now: the slot, with the running instance's state.
    func pluginState(instance: UUID) -> PluginState? {
        for c in project.allChannels {
            if let f = c.rack.slot(withInstance: instance) {
                let s = f.slot
                let live = s.source.isExternal || s.isStock ? engine.liveState(instance, external: s.source.isExternal, saved: s.auState) : s.auState
                return PluginState(parameters: s.parameters, auState: live, dryWet: s.dryWet)
            }
            if let f = c.midiRack.slot(withInstance: instance) {
                let s = f.slot
                let live = s.source.isExternal ? engine.liveState(instance, external: true, saved: s.auState) : s.auState
                return PluginState(parameters: s.parameters, auState: live, dryWet: 1)
            }
            if let i = c.instrument, i.instanceID == instance {
                return PluginState(parameters: i.parameters, auState: engine.liveState(instance, external: i.source.isExternal, saved: i.auState), dryWet: 1)
            }
        }
        return nil
    }

    /// Puts `state` on the plug-in as one undo step (presets, A/B, compare). The plug-in keeps
    /// its slot and automation; plug-ins that hold their own state take it back straight away.
    func applyPluginState(_ state: PluginState, instance: UUID, label: String, presetName: String? = nil) {
        guard let channel = pluginPlace(instance)?.channelID else { return }
        // The undo step goes back to the plug-in as it sounds now (Model/Session+AUv3Presets.swift).
        noteLiveState(instance: instance)
        edit(label) { proj in
            proj.update(channel) { t in
                if let f = t.rack.slot(withInstance: instance) {
                    t.rack.slots[f.index]?.parameters = state.parameters
                    t.rack.slots[f.index]?.auState = state.auState
                    t.rack.slots[f.index]?.dryWet = state.dryWet
                    if let presetName { t.rack.slots[f.index]?.modulePresetName = presetName }
                } else if let f = t.midiRack.slot(withInstance: instance) {
                    t.midiRack.slots[f.index]?.parameters = state.parameters
                    t.midiRack.slots[f.index]?.auState = state.auState
                } else if t.instrument?.instanceID == instance {
                    t.instrument?.parameters = state.parameters
                    t.instrument?.auState = state.auState
                }
            }
        }
        if let data = state.auState {
            if let stock = engine.stockInstance(for: instance), !(stock is StockProjectState) {
                stock.restore(data)
            } else if let unit = engine.unit(for: instance), let au = unit.audioUnit,
                      let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
                au.fullState = plist
            }
        }
        refreshControlLives(instance, only: nil)
    }

    /// The A/B key: first press makes B (a copy of A, now playing); later presses swap.
    func toggleCompareAB(instance: UUID) {
        guard let now = pluginState(instance: instance) else { return }
        guard var bank = pluginCompare[instance] else {
            pluginCompare[instance] = PluginCompareBank(other: now, onB: true)
            flash("B · A COPY TO EDIT. A/B SWAPS")
            return
        }
        let next = bank.swapped(current: now)
        pluginCompare[instance] = bank
        applyPluginState(next, instance: instance, label: "A/B: \(bank.playing)")
        flash("PLAYING \(bank.playing)")
    }

    /// Copy what is playing into the other bank (Copy A to B, or B to A).
    func copyCompareToOther(instance: UUID) {
        guard let now = pluginState(instance: instance), var bank = pluginCompare[instance] else { return }
        bank.other = now
        pluginCompare[instance] = bank
        flash("COPIED \(bank.playing) TO \(bank.onB ? "A" : "B")")
    }

    /// Remembers the plug-in as its window opens (Compare with Opened).
    func notePluginOpened(_ instance: UUID) {
        guard pluginOpenedState[instance] == nil, let s = pluginState(instance: instance) else { return }
        pluginOpenedState[instance] = s
    }

    /// Compare with Opened: swaps the plug-in with how it was when its window opened; pressed
    /// again, the edits come back. One undo step each way.
    func toggleCompareOpened(instance: UUID) {
        guard let opened = pluginOpenedState[instance], let now = pluginState(instance: instance) else { return }
        guard opened != now else { flash("NO CHANGES SINCE THE WINDOW OPENED"); return }
        pluginOpenedState[instance] = now
        let back = comparingOpened.contains(instance)
        if back { comparingOpened.remove(instance) } else { comparingOpened.insert(instance) }
        applyPluginState(opened, instance: instance, label: back ? "Back to Edited" : "Compare with Opened")
        flash(back ? "EDITED" : "AS OPENED")
    }

    /// A window closed: its compare-with-opened point goes (A/B banks stay for the session).
    func forgetPluginOpened(_ instance: UUID) {
        pluginOpenedState[instance] = nil
        comparingOpened.remove(instance)
    }
}
