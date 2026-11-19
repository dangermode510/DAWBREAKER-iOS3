// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Track Freeze: the pure rules (Freeze)
//
// Freeze renders a track to audio and plays that render instead, so the parts it holds stop
// using the CPU. Two modes, like the Track Inspector:
//
//   Pre Fader     the track after its instrument, MIDI FX, trim, console and every Audio FX,
//                 before fader, pan and sends. Only the render plays; the plug-ins are unloaded.
//   Source Only   the track's source alone (the instrument and MIDI FX of a MIDI track, the
//                 regions with their stretch and note edits of an audio track). The trim,
//                 console and Audio FX keep running live on the render and stay editable.
//   Commit Through This Effect (an Audio FX slot's menu): the source, trim, console and the
//                 Audio FX up to and including that slot are rendered; the Audio FX after it
//                 keep running live on the render and stay editable (freeze a heavy synth and
//                 its EQ, keep the reverb, delay or sidechain compressor at the end live).
//
// While a track is frozen, whatever its render holds is locked: changing it would make the
// render wrong. Fader, pan, sends, mute, solo, output, name, colour and their automation stay
// free. Unfreeze gives everything back exactly as it was.
//
// Session side: Model/Session+Tracks.swift (freeze / unfreeze / the queue), Session.edit's lock
// and the control setters (Model/Session.swift, Model/Session+Controls.swift). Engine: the
// frozen branch of AudioEngine's channel build. Checks: tools/freeze/check.sh (also on Linux)
// and R FREEZE in Tests/SelfTest.swift.

/// Track Inspector › Freeze Mode.
enum FreezeMode: String, Codable, CaseIterable, Equatable {
    case preFader = "Pre Fader"
    case sourceOnly = "Source Only"

    /// The render is taken before the trim, console and Audio FX (they keep running on it).
    var rendersSourceOnly: Bool { self == .sourceOnly }

    var detail: String {
        switch self {
        case .preFader: return "Instrument and every plug-in rendered; fader, pan and sends stay live"
        case .sourceOnly: return "Only the instrument or regions rendered; Audio FX stay live"
        }
    }
}

enum FreezeLock {
    /// The parts of a track an edit can touch, as far as Freeze cares.
    enum Part: Hashable, CaseIterable {
        case regions          // regions, notes, takes, stretch: the source
        case instrument       // the instrument slot and its settings
        case midiFX           // the green MIDI FX chain
        case sourceAutomation // automation of the instrument or a MIDI FX
        case audioFX          // the Audio FX inserts (load, remove, move, bypass, parameters)
        case console          // input trim and the built-in console
        case fxAutomation     // automation of an Audio FX parameter or Dry/Wet
        case committedFX      // Commit Through: the Audio FX up to and including the commit point
        case freezeMode       // Freeze Mode itself (the render was made in the old one)
        case arm              // record arm switched on
    }

    /// True when `part` is baked into a render made in `mode`; `committed`: the render was made
    /// through an Audio FX (Commit Through), so the trim and console are in it and the Audio FX
    /// after the commit point (`.audioFX`) are live.
    static func locked(_ part: Part, mode: FreezeMode, committed: Bool = false) -> Bool {
        switch part {
        case .regions, .instrument, .midiFX, .sourceAutomation, .freezeMode, .arm, .committedFX: return true
        case .console: return mode == .preFader || committed
        case .audioFX, .fxAutomation: return mode == .preFader && !committed
        }
    }

    /// The first locked part among `changed`, if any (nil = the edit may go ahead).
    static func blocking(_ changed: Set<Part>, mode: FreezeMode, committed: Bool = false) -> Part? {
        Part.allCases.first { changed.contains($0) && locked($0, mode: mode, committed: committed) }
    }

    /// What the flash says when an edit is refused.
    static func message(track name: String, part: Part) -> String {
        switch part {
        case .arm: return "UNFREEZE \(name) TO RECORD"
        default: return "\(name) IS FROZEN — UNFREEZE IT FIRST"
        }
    }
}

/// Commit Through This Effect: where the render stops in the Audio FX chain.
enum FreezeCommit {
    /// The position of `instance` among the Audio FX in the order the sound passes them
    /// (`inOrder`, empty slots nil). nil = not there (the slot was removed: a plain freeze).
    static func position(of instance: UUID?, inOrder: [UUID?]) -> Int? {
        guard let instance else { return nil }
        return inOrder.firstIndex { $0 == instance }
    }

    /// The plug-ins the render holds (positions up to `through`) and the ones that stay live.
    static func split(_ inOrder: [UUID?], through: Int) -> (committed: Set<UUID>, live: Set<UUID>) {
        var committed = Set<UUID>(), live = Set<UUID>()
        for (i, id) in inOrder.enumerated() {
            guard let id else { continue }
            if i <= through { committed.insert(id) } else { live.insert(id) }
        }
        return (committed, live)
    }
}

/// Which tracks a press of a Freeze key (or the track menu's Freeze) acts on.
enum FreezePlan {
    struct Candidate: Equatable {
        var id: UUID
        var frozen: Bool
        /// Audio or MIDI track (buses, auxes and stack mains have nothing to freeze).
        var freezable: Bool
    }

    /// The rule: the pressed key decides the direction. A frozen track's key unfreezes every
    /// frozen track in the group; an unfrozen one freezes every unfrozen, freezable one.
    static func targets(pressed: UUID, group: [Candidate]) -> (freeze: [UUID], unfreeze: [UUID]) {
        guard let p = group.first(where: { $0.id == pressed }), p.freezable else { return ([], []) }
        if p.frozen { return ([], group.filter { $0.frozen }.map(\.id)) }
        return (group.filter { $0.freezable && !$0.frozen }.map(\.id), [])
    }
}

enum FreezeRender {
    /// Seconds rendered after the last region ends (reverb and delay tails, releases).
    static let tailSeconds = 2.0

    /// Frames a freeze renders: from the song start to the last unmuted region's end plus the
    /// tail. 0 = nothing to freeze.
    static func frames(lastRegionEndBeats: Double?, tempo: Double, sampleRate: Double) -> Int64 {
        guard let end = lastRegionEndBeats, end > 0 else { return 0 }
        return Int64(((end * 60 / max(tempo, 1)) + tailSeconds) * sampleRate)
    }
}

/// Configure Track Header: Freeze is one of the default keys (every track header shows ❄).
/// Lists saved before it became a default get it once; switching it off
/// afterwards sticks.
enum FreezeHeaderDefault {
    static let migratedKey = "trackheader.freeze.default"

    /// `saved` = the stored raw names (nil = never saved: the defaults, which hold Freeze).
    /// Returns the list to use and `mark`: the one-time step ran now, so the caller stores
    /// `migratedKey` (and the list); after that a list without Freeze stays without it.
    static func migrate(saved: [String]?, migrated: Bool, freeze: String) -> (names: [String]?, mark: Bool) {
        guard !migrated else { return (saved, false) }
        guard let saved else { return (nil, true) }
        if saved.contains(freeze) { return (saved, true) }
        return (saved + [freeze], true)
    }
}

/// One freeze run over one or more tracks, and the progress card's Cancel.
enum FreezeRun {
    /// What happened to one track of the run.
    enum Outcome: Equatable {
        case frozen
        /// Nothing rendered (failed, or nothing to freeze): the run goes on with the next track.
        case skipped
        /// Cancel was pressed: the track is left as it was and the rest of the run stops.
        case cancelled
    }

    /// The track the run moves to after `outcome` on track `index`; nil = the run is over.
    static func next(after index: Int, outcome: Outcome, count: Int) -> Int? {
        guard outcome != .cancelled, index + 1 < count else { return nil }
        return index + 1
    }

    /// The line a cancelled run leaves on screen. `frozen`: tracks of the run frozen before
    /// Cancel (they stay frozen; Undo or ❄ puts them back). `name`: the track being rendered.
    static func cancelledMessage(name: String, frozen: Int, count: Int) -> String {
        guard count > 1 else { return "FREEZE CANCELLED — \(name) UNCHANGED" }
        return "FREEZE CANCELLED — \(frozen) OF \(count) TRACKS FROZEN"
    }
}
