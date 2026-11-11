// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Track On/Off (the power light on every track header, as in Logic)
//
// A track switched off is taken out of the engine altogether: no regions, instrument, MIDI FX,
// Audio FX, automation, input monitoring or sends run, and its plug-ins are unloaded (their
// settings stay in the project, exactly as they were, for when it comes back on). It is silent
// and costs next to nothing. A stack's main switched off switches off everything inside it.
// The header and the lane's regions are drawn dimmed while it is off.
//
// Pure rules here (Linux-testable: tools/trackpower/check.sh); the Session and engine parts are
// in Session+Tracks.swift and AudioEngine.swift (`Project.trackIsOff`).

/// Which tracks a press of a power light acts on, and which way.
enum TrackPowerPlan {
    struct Candidate: Equatable {
        var id: UUID
        /// The track's own switch is off (`Track.trackOff`).
        var off: Bool
    }

    /// The pressed track decides the direction: a press on a track that is on switches it off,
    /// one that is off switches it on. Pressed on a track inside a multi-selection it acts on
    /// every selected track (Logic): each one that is not already that way is switched.
    /// `group` = the pressed track alone, or the selection it sits in (Session.menuTracks).
    static func targets(pressed: UUID, group: [Candidate]) -> (ids: [UUID], off: Bool) {
        guard let p = group.first(where: { $0.id == pressed }) else { return ([], false) }
        let turnOff = !p.off
        return (group.filter { $0.off != turnOff }.map(\.id), turnOff)
    }
}

extension Project {
    /// The track is silent and unloaded: its own switch is off, or it sits in a stack whose
    /// main is switched off.
    func trackIsOff(_ id: UUID) -> Bool {
        guard let t = tracks.first(where: { $0.id == id }) else { return false }
        if t.trackOff { return true }
        return stackAncestorIDs(of: id).contains { a in tracks.first { $0.id == a }?.trackOff == true }
    }

    /// Every track that is off (own switch or a switched-off stack main), for one pass.
    var offTrackIDs: Set<UUID> {
        let own = Set(tracks.filter(\.trackOff).map(\.id))
        guard !own.isEmpty else { return [] }
        var out = own
        for t in tracks where !own.contains(t.id) {
            if stackAncestorIDs(of: t.id).contains(where: own.contains) { out.insert(t.id) }
        }
        return out
    }
}

/// Configure Track Header: the power light is one of the default keys (every header shows it,
/// as in Logic). Header lists saved before it existed get it once; switching it off in
/// Configure Track Header afterwards sticks.
enum PowerHeaderDefault {
    static let migratedKey = "trackheader.power.default"
}

/// The I key (Input Monitoring) added once to a header list saved before it was a default.
enum InputHeaderDefault {
    static let migratedKey = "trackheader.input.default"
}
