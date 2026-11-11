// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Session: Logic's MIDI FX slot menu (Record MIDI to Track Here, Add Plug-in Before…)
//
// Record MIDI to Track Here (`MidiRack.recordAfter`): the track records what that MIDI FX puts
// out (an arpeggio, the chord a key triggers) instead of the keys played. The MIDI FX above the
// point run on the live input only; the recorded regions play into the chain after it, so a
// recorded arpeggio is not arpeggiated again. Scale Lock fits the keys before any MIDI FX.
// The engine side is ChannelEntry.midiRecordStages (Engine/AudioGraph.swift). Chosen again on
// the same slot, the point goes back to the input. One undo step each.

extension Session {
    /// Record MIDI to Track Here on MIDI FX `instanceID` of `channelID` (nil = the input).
    func setMidiRecordPoint(channelID: UUID, after instanceID: UUID?) {
        guard let t = project.track(channelID), t.supportsInstrument, t.midiRack.recordPoint != instanceID else { return }
        if let instanceID, t.midiRack.slot(withInstance: instanceID) == nil { return }
        let name = instanceID.flatMap { t.midiRack.slot(withInstance: $0)?.slot.displayName }
        edit(name == nil ? "Record MIDI at Input" : "Record MIDI to Track Here") { p in
            p.update(channelID) { $0.midiRack.recordAfter = instanceID }
        }
        flash(name.map { "\(t.name.uppercased()) RECORDS MIDI AFTER \($0.uppercased())" } ?? "\(t.name.uppercased()) RECORDS MIDI AT ITS INPUT")
    }

    /// The slot menu's Record MIDI to Track Here: on, or back to the input when it is already here.
    func toggleMidiRecordPoint(channelID: UUID, at instanceID: UUID) {
        let here = project.track(channelID)?.midiRack.recordPoint == instanceID
        setMidiRecordPoint(channelID: channelID, after: here ? nil : instanceID)
    }

    /// Add Plug-in Before…: `source` goes in at chain position `position` of its section (the
    /// slot the menu was opened on moves down one). A 500-series module goes to the Efx Rack.
    func addPlugin(_ source: PluginSource, kind: PluginKind, channelID: UUID, before position: Int) {
        if kind == .midiEffect ? refuseMidiFX(on: channelID) : refusePlugins(on: channelID) { return }
        guard kind != .instrument, kind != .audioEffect || Rack.zone(for: source) == .quick else {
            quickAdd(source, kind: kind, channelID: channelID); return
        }
        var refused = false
        edit("Add \(source.displayName)") { p in
            p.update(channelID) { t in
                do {
                    if kind == .midiEffect {
                        let id = try t.midiRack.add(source).instanceID
                        if let k = t.midiRack.loaded.firstIndex(where: { $0.instanceID == id }), k > position { try t.midiRack.moveLoaded(from: k, to: position) }
                    } else {
                        let id = try t.rack.add(source).instanceID
                        if let k = t.rack.quickLoaded.firstIndex(where: { $0.instanceID == id }), k > position { try t.rack.moveLoaded(in: .quick, from: k, to: position) }
                    }
                } catch { refused = true }      // an effect that isn't one (no limit on how many)
            }
        }
        if refused { flash("\(source.displayName.uppercased()) CAN'T GO THERE"); return }
        noteRecent(source, kind: kind)
    }
}
