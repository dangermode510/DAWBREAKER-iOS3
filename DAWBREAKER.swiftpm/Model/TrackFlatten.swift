// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Commit to Editable Audio: flatten what the render holds
//
// The track's render replaces its regions, and everything the render holds leaves the track,
// so nothing plays twice; everything it doesn't hold stays live:
//   Pre Fader:                instrument, MIDI FX, input trim, console and every Audio FX go.
//   Commit Through an effect: instrument, MIDI FX, trim, console and the Audio FX up to and
//                             including that one go; the later Audio FX stay.
//   Source Only:              instrument and MIDI FX go; trim, console and every Audio FX stay.
// Automation and modulation of the plug-ins that went go with them. A frozen track commits
// its freeze render at once (no new render): its render was made by the same rule.
// Pure rule here (tools/trackflatten); the renders: Model/Session+Tracks.swift.

enum TrackFlatten {
    /// The Audio FX (instance IDs, in the order the sound passes them) a render holds.
    static func committed(_ inOrder: [UUID?], through: Int?, sourceOnly: Bool) -> Set<UUID> {
        if let through { return FreezeCommit.split(inOrder, through: through).committed }
        return sourceOnly ? [] : Set(inOrder.compactMap { $0 })
    }

    /// Whether the render holds the input trim and console (they run just before the Audio FX).
    static func holdsStrip(through: Int?, sourceOnly: Bool) -> Bool { through != nil || !sourceOnly }
}

extension Track {
    /// The track becomes an audio track playing `region` (its render), minus what the render holds.
    mutating func flattenToAudio(_ region: Region) {
        let through = freezeCommitPosition, sourceOnly = through == nil && freezeMode.rendersSourceOnly
        let gone = TrackFlatten.committed(audioFXInOrder, through: through, sourceOnly: sourceOnly)
        var removed = gone
        if let id = instrument?.instanceID { removed.insert(id) }
        for s in midiRack.slots { if let id = s?.instanceID { removed.insert(id) } }
        kind = .audio
        instrument = nil
        midiRack = MidiRack()
        if gone.count == audioFXInOrder.compactMap({ $0 }).count && through == nil && !sourceOnly {
            rack = Rack()
        } else {
            for i in rack.slots.indices where rack.slots[i].map({ gone.contains($0.instanceID) }) == true { rack.slots[i] = nil }
        }
        if TrackFlatten.holdsStrip(through: through, sourceOnly: sourceOnly) {
            console = ChannelConsole.newChannel
            inputTrimDecibels = 0
        }
        regions = [region]
        func goes(_ target: AutomationTarget) -> Bool {
            switch target {
            case .parameter(let instance, _), .dryWet(let instance): return removed.contains(instance)
            default: return false
            }
        }
        automation.removeAll { goes($0.target) }
        modulation.routes.removeAll { goes($0.target) }
        frozenClipID = nil
        freezeThrough = nil
        recordArmed = false
        testSignal = nil
    }
}
