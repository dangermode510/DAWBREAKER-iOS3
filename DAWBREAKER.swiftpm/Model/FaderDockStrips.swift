// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import CoreGraphics

// MARK: - Fader window: the track and the auxes its sends feed
//
// The Fader window (V) shows the focused channel's strip. When Quick Track shows one of that
// channel's sends (tap a send's name in Quick Track › Sends: the aux page with ‹ back), the
// window shows every aux the channel's sends feed beside it, in send order, each as a full
// channel strip (routing, S, M, pan, peak light, fader with meter, level readout); the aux of the
// tapped send has its name lit. A kick with two sends shows aux A and aux B side by side after
// tapping either send, so neither return's strip or meter leaves the window while the other is
// worked on. ‹ back, another track or closing Quick Track takes the aux strips away. Up to
// `maxAuxStrips` strips widen the window; more scroll sideways inside it. Nothing is tiled.
//
// Pure rules here so the self-tests and tools/faderdock/check.sh can check them; the views are
// in UI/FaderDock.swift.

enum FaderDockStrips {
    /// One strip's width (the window's width with a single strip).
    static let stripWidth: CGFloat = 64

    /// The most aux strips that widen the window; more scroll sideways inside those.
    static let maxAuxStrips = 4

    /// The auxes shown beside the focused channel (every aux its sends feed, in send order), or
    /// none for one strip.
    /// - `focused`: the focused channel (`selectedChannelID`).
    /// - `sendAuxes`: the auxes the focused channel's send slots feed, in slot order.
    /// - `shownAux`: the aux Quick Track is showing from a send (`quickAuxID`).
    /// - `quickTrackShowing`: the Plug-ins window is open on Quick Track.
    static func auxIDs(focused: UUID?, sendAuxes: [UUID], shownAux: UUID?, quickTrackShowing: Bool) -> [UUID] {
        guard quickTrackShowing, let focused, let shownAux, shownAux != focused, sendAuxes.contains(shownAux) else { return [] }
        var seen: Set<UUID> = [focused]
        return sendAuxes.filter { seen.insert($0).inserted }
    }

    /// The window's width for the track and `auxes` aux strips (dividers sit inside).
    static func width(auxes: Int) -> CGFloat { stripWidth * CGFloat(1 + min(max(0, auxes), maxAuxStrips)) }
}

extension Session {
    /// The auxes the Fader window shows beside the focused channel (FaderDockStrips.auxIDs).
    var faderDockAuxIDs: [UUID] {
        guard let focused = selectedChannelID, let track = project.track(focused) else { return [] }
        let buses = project.buses
        let sendAuxes = track.sendSlots.compactMap { (b: Int) -> UUID? in buses.indices.contains(b) ? buses[b].id : nil }
        return FaderDockStrips.auxIDs(focused: focused, sendAuxes: sendAuxes, shownAux: quickAuxID,
                                      quickTrackShowing: pluginAreaOpen && pluginDockContent == .quickTrack)
    }
}
