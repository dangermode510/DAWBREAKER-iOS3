// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import CoreGraphics

// MARK: - Fader window: the track and the one aux its tapped send feeds
//
// The Fader window (V) shows the focused channel's strip alone. Tapping a send's aux in Quick
// Track › Sends (the aux page with ‹ back) puts that ONE aux beside it as a full channel strip
// (routing, S, M, pan, peak light, fader with meter, level readout), its name lit; tapping another
// send's aux swaps the strip. ‹ back, another track or closing Quick Track takes it away. The
// window widens by one strip while the aux shows. Nothing is tiled.
//
// Pure rules here so the self-tests and tools/faderdock/check.sh can check them; the views are
// in UI/FaderDock.swift.

enum FaderDockStrips {
    /// One strip's width (the window's width with a single strip).
    static let stripWidth: CGFloat = 64

    /// The aux shown beside the focused channel, or nil for one strip.
    /// - `focused`: the focused channel (`selectedChannelID`).
    /// - `sendAuxes`: the auxes the focused channel's send slots feed.
    /// - `shownAux`: the aux Quick Track is showing from a tapped send (`quickAuxID`).
    /// - `quickTrackShowing`: the Plug-ins window is open on Quick Track.
    static func auxID(focused: UUID?, sendAuxes: [UUID], shownAux: UUID?, quickTrackShowing: Bool) -> UUID? {
        guard quickTrackShowing, let focused, let shownAux, shownAux != focused, sendAuxes.contains(shownAux) else { return nil }
        return shownAux
    }

    /// The window's width: the track's strip, plus one when an aux shows beside it.
    static func width(withAux: Bool) -> CGFloat { stripWidth * (withAux ? 2 : 1) }
}

extension Session {
    /// The aux the Fader window shows beside the focused channel (FaderDockStrips.auxID).
    var faderDockAuxID: UUID? {
        guard let focused = selectedChannelID, let track = project.track(focused) else { return nil }
        let buses = project.buses
        let sendAuxes = track.sendSlots.compactMap { (b: Int) -> UUID? in buses.indices.contains(b) ? buses[b].id : nil }
        return FaderDockStrips.auxID(focused: focused, sendAuxes: sendAuxes, shownAux: quickAuxID,
                                     quickTrackShowing: pluginAreaOpen && pluginDockContent == .quickTrack)
    }
}
