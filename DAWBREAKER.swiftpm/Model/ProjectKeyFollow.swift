// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - One key for the whole song
//
// The project's key and scale (`Project.key`, set by the toolbar's Snap to Scale key menu, the
// Play Surface and the piano roll) is the only key in the song. Every stock plug-in that has a
// KEY and SCALE of its own copies it:
//
//   PITCHLINE   pitchline.root / pitchline.scale, switch pitchline.songkey (FOLLOW PROJECT KEY)
//   TUNE        tune.root / tune.scale, switch tune.followkey (SONG KEY, printed on its face)
//   KEYMAP      keymap.root / keymap.scale, switch keymap.follow (PROJECT KEY)
//   RESONANCE   rs.root / rs.scale, switch rs.songkey (FOLLOW PROJECT KEY)
//
// The switch is on when a plug-in is added or loaded. While it is on, the plug-in's KEY and SCALE
// are written with the project's key whenever the song changes (a key change from anywhere,
// undo, a song opened), so its face, its sound and the saved song agree.
// Picking a KEY or SCALE on the plug-in itself (its face, a Quick Track card, a learned MIDI
// control) is an override: the switch turns off and the plug-in keeps the key that was picked.
// Turning the switch back on takes the project's key again. A preset that changes many values
// at once is not an override: its key is replaced by the project's while the switch is on.
//
// Chord Assist, Scale Lock, the Play Surface, the chord MIDI FX and the note editor's
// SNAP read `Project.key` directly; they have no key of their own to copy.

enum ProjectKeyFollow {
    /// A plug-in's KEY, SCALE and follow switch, by parameter ID.
    struct Link: Equatable {
        let typeID: String
        let root: String
        let scale: String
        let follow: String
        /// RESONANCE predates this switch. A saved state without it kept its own tuning.
        var legacyMissingFollowOff = false

        /// Is the switch on? A value the state does not hold yet is on (its default).
        func follows(_ values: [String: Double]) -> Bool { (values[follow] ?? 1) >= 0.5 }
    }

    static let links: [Link] = [
        Link(typeID: "danger.pitchline", root: "pitchline.root", scale: "pitchline.scale", follow: "pitchline.songkey"),
        Link(typeID: "danger.tune", root: "tune.root", scale: "tune.scale", follow: "tune.followkey"),
        Link(typeID: "danger.keymap", root: "keymap.root", scale: "keymap.scale", follow: "keymap.follow"),
        Link(typeID: "danger.resonance", root: "rs.root", scale: "rs.scale", follow: "rs.songkey", legacyMissingFollowOff: true),
    ]

    static func link(_ typeID: String?) -> Link? {
        guard let typeID else { return nil }
        return links.first { $0.typeID == typeID }
    }

    /// The plug-ins' KEY and SCALE values for a project key: the root (0 = C) and the scale's
    /// place in `MusicScale.all` (every plug-in lists the scales in that order).
    static func values(root: Int, scaleIndex: Int) -> (root: Double, scale: Double) {
        (Double(max(0, min(11, root))), Double(max(0, scaleIndex)))
    }

    /// While the switch is on, KEY and SCALE are the project's. Returns whether anything changed.
    @discardableResult
    static func follow(_ values: inout [String: Double], _ link: Link, root: Int, scaleIndex: Int) -> Bool {
        guard link.follows(values) else { return false }
        let want = Self.values(root: root, scaleIndex: scaleIndex)
        guard values[link.root] != want.root || values[link.scale] != want.scale else { return false }
        values[link.root] = want.root
        values[link.scale] = want.scale
        return true
    }

    /// A single control of the plug-in moved by hand (`old` → `new`): picking a KEY or SCALE
    /// while following turns the switch off and keeps the pick; anything else (the switch turned
    /// back on included) leaves the plug-in following the project. Returns whether `new` changed.
    @discardableResult
    static func handEdit(_ new: inout [String: Double], old: [String: Double], _ link: Link, root: Int, scaleIndex: Int) -> Bool {
        let changed = Set(new.keys).union(old.keys).filter { new[$0] != old[$0] }
        if link.follows(old) && link.follows(new) && !changed.isEmpty && changed.isSubset(of: [link.root, link.scale]) {
            new[link.follow] = 0
            return true
        }
        return follow(&new, link, root: root, scaleIndex: scaleIndex)
    }
}

// MARK: The song

extension MusicalKey {
    /// The scale's place in `MusicScale.all` (what a plug-in's SCALE value holds).
    var scaleIndex: Int {
        let id = scale.id
        return MusicScale.all.firstIndex { $0.id == id } ?? 0
    }
}

extension ProjectKeyFollow {
    /// Main thread, on every committed song: each following plug-in takes the project's key.
    /// Stock effect states are decoded only when a linked slot is present; other linked
    /// parameters are dictionary look-ups. This work stays on the model thread, outside audio.
    static func apply(to p: inout Project) {
        let root = p.key.root, scaleIndex = p.key.scaleIndex
        let ids = p.allChannels.map(\.id)
        for id in ids {
            guard let track = p.track(id) else { continue }
            var rack = track.rack
            var midi = track.midiRack
            var changed = false
            for i in rack.slots.indices {
                guard var slot = rack.slots[i], let link = link(slot.source.internalTypeID) else { continue }
                if slot.isStock {
                    var state = KitState.decoded(slot.auState) ?? KitState()
                    if link.legacyMissingFollowOff, slot.auState == nil {
                        // Mark a genuinely new instance explicitly before its first key write,
                        // so the next project edit cannot mistake it for an old saved patch.
                        state.values[link.follow] = 1
                    }
                    if link.legacyMissingFollowOff, slot.auState != nil, state.values[link.follow] == nil {
                        // Older saved RESONANCE patches had no follow switch. Keep their root and
                        // scale, and persist the explicit off state for the face and next recall.
                        state.values[link.follow] = 0
                        guard let data = state.encoded() else { continue }
                        slot.auState = data
                        rack.slots[i] = slot
                        changed = true
                        continue
                    }
                    guard follow(&state.values, link, root: root, scaleIndex: scaleIndex), let data = state.encoded() else { continue }
                    slot.auState = data
                } else {
                    var values = slot.parameters.stringKeyed
                    guard follow(&values, link, root: root, scaleIndex: scaleIndex) else { continue }
                    slot.parameters[ParameterID(link.root)] = values[link.root]
                    slot.parameters[ParameterID(link.scale)] = values[link.scale]
                }
                rack.slots[i] = slot
                changed = true
            }
            for i in midi.slots.indices {
                guard var slot = midi.slots[i], let link = link(slot.source.internalTypeID) else { continue }
                var values = slot.parameters.stringKeyed
                guard follow(&values, link, root: root, scaleIndex: scaleIndex) else { continue }
                slot.parameters[ParameterID(link.root)] = values[link.root]
                slot.parameters[ParameterID(link.scale)] = values[link.scale]
                midi.slots[i] = slot
                changed = true
            }
            if changed { p.update(id) { $0.rack = rack; $0.midiRack = midi } }
        }
    }
}

extension Dictionary where Key == ParameterID, Value == Double {
    /// The values by plain ID (what the follow rule reads).
    var stringKeyed: [String: Double] {
        var d: [String: Double] = [:]
        for (k, v) in self { d[k.rawValue] = v }
        return d
    }
}
