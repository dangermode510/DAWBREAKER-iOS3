// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import CoreGraphics

// MARK: - Fader window: track level and the selected send level
//
// The Fader window (V) shows the focused channel's strip alone. Tapping a send's aux in Quick
// Track › Sends (the aux page with ‹ back) shows that source's SEND gain beside its track
// fader, never the aux return's channel volume. Another send replaces it. ‹ back, another track
// or closing Quick Track takes it away. The window widens by one strip while the send shows.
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

    /// Resolve by destination UUID on every edit: deleting an earlier bus can shift bus indices.
    static func sendIndex(aux: UUID, buses: [UUID], slots: [Int]) -> Int? {
        guard let i = buses.firstIndex(of: aux), slots.contains(i) else { return nil }
        return i
    }

    /// The same gain (0…1) and silent floor as the send knob/readout, on a dB fader.
    static func sendDecibels(_ gain: Double) -> Double {
        gain.isFinite && gain > SendLevel.silent ? Gain.decibels(fromLinear: min(1, gain)) : -120
    }

    static func sendGain(_ decibels: Double) -> Double {
        guard decibels.isFinite, decibels > -80 else { return 0 }
        return Gain.linear(fromDecibels: min(0, decibels))
    }

    /// The window's width: the track's strip, plus one when a send shows beside it.
    static func width(withAux: Bool) -> CGFloat { stripWidth * (withAux ? 2 : 1) }
}

extension Session {
    /// The target is the source's send, not the return. A stale gesture cannot affect a
    /// different source or a newly reassigned send, even if its old bus index is reused.
    func faderDockSendIndex(source: UUID, aux: UUID) -> Int? {
        guard faderDockOpen, selectedChannelID == source, faderDockAuxID == aux,
              let track = project.track(source) else { return nil }
        return FaderDockStrips.sendIndex(aux: aux, buses: project.buses.map(\.id), slots: track.sendSlots)
    }

    func setFaderDockSend(source: UUID, aux: UUID, decibels: Double) {
        guard let i = faderDockSendIndex(source: source, aux: aux) else { return }
        setSend(source, index: i, level: FaderDockStrips.sendGain(decibels))
    }

    /// The destination of the source send shown beside the focused channel.
    var faderDockAuxID: UUID? {
        guard let focused = selectedChannelID, let track = project.track(focused) else { return nil }
        let buses = project.buses
        let sendAuxes = track.sendSlots.compactMap { (b: Int) -> UUID? in buses.indices.contains(b) ? buses[b].id : nil }
        return FaderDockStrips.auxID(focused: focused, sendAuxes: sendAuxes, shownAux: quickAuxID,
                                     quickTrackShowing: pluginAreaOpen && pluginDockContent == .quickTrack)
    }
}
