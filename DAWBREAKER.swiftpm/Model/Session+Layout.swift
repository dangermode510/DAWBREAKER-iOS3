// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AVFoundation
import Combine
import CoreGraphics
import Foundation
import UIKit

// MARK: - Session: window layout (side panels, docks and their Logic-style sizes, full screen, header width, scrolling)

extension Session {
    // MARK: Left side panels (Library / Inspector / Fader)

    static let leftSideMaxFraction = 0.45

    enum LeftPanel { case browser, inspector }

    /// The shared Library / Inspector slot (Alternate theme) is never narrower than this.
    static let leftSlotMinimum: CGFloat = 220

    /// Older call sites: reading gives the leftmost open panel; nil closes both.
    var leftPanel: LeftPanel? {
        get { browserOpen ? .browser : (inspectorOpen ? .inspector : nil) }
        set {
            switch newValue {
            case .browser: browserOpen = true
            case .inspector: inspectorOpen = true
            case nil: browserOpen = false; inspectorOpen = false
            }
        }
    }

    var browserVisible: Bool {
        get { browserOpen }
        set { browserOpen = newValue }
    }

    var inspectorVisible: Bool { inspectorOpen }

    /// Widths for the open left-side panels. Each keeps its own width, but together they never
    /// exceed 45 % of the screen: if they would, all shrink in proportion (not below a minimum).
    ///
    /// `sharedSlot` (the Alternate theme, Logic Pro for iPad's way): Library and Inspector are
    /// two pages of ONE slot with one width (`browserWidth`). The slot's width comes back as
    /// `browser` whichever page shows and `inspector` is 0, so switching pages never moves or
    /// resizes anything else on screen.
    func leftWidths(total: CGFloat, sharedSlot: Bool = ShellTheme.isAlternate) -> (browser: CGFloat, inspector: CGFloat, fader: CGFloat) {
        let fader: CGFloat = faderDockOpen ? 64 : 0
        if sharedSlot {
            guard browserOpen || inspectorOpen else { return (0, 0, fader) }
            let room = max(0, total * CGFloat(Self.leftSideMaxFraction) - fader - 12)
            return (max(Self.leftSlotMinimum, min(CGFloat(browserWidth), room)), 0, fader)
        }
        var b: CGFloat = browserOpen ? CGFloat(browserWidth) : 0
        var i: CGFloat = inspectorOpen ? CGFloat(inspectorWidth) : 0
        let grabbers: CGFloat = (browserOpen ? 12 : 0) + (inspectorOpen ? 12 : 0)
        let room = max(0, total * CGFloat(Self.leftSideMaxFraction) - fader - grabbers)
        if b + i > room, b + i > 0 {
            let k = room / (b + i)
            b = browserOpen ? max(180, b * k) : 0
            i = inspectorOpen ? max(170, i * k) : 0
        }
        return (b, i, fader)
    }

    /// A dragged side panel's new width: at least `minimum`, and never so wide that the left
    /// side passes 45 % of the screen.
    static func clampSide(_ w: Double, minimum: Double, others: CGFloat, total: CGFloat) -> Double {
        let maxW = Double(total) * Self.leftSideMaxFraction - Double(others) - 24
        return min(max(w, minimum), max(minimum, maxW))
    }

    /// The border between Library and Inspector trades width between them; the border next to
    /// the Tracks area just sets that panel's width (the Tracks area takes the rest).
    func dragLibraryBorder(dx: Double, total: CGFloat, sharedSlot: Bool = ShellTheme.isAlternate) {
        let w = leftWidths(total: total, sharedSlot: sharedSlot)
        if sharedSlot {
            // One slot: its border sets the one width both pages use.
            browserWidth = Self.clampSide(Double(w.browser) + dx, minimum: Double(Self.leftSlotMinimum), others: w.fader, total: total)
        } else if inspectorOpen {
            let move = min(max(dx, -(Double(w.browser) - 220)), Double(w.inspector) - 200)
            browserWidth = Double(w.browser) + move
            inspectorWidth = Double(w.inspector) - move
        } else {
            browserWidth = Self.clampSide(Double(w.browser) + dx, minimum: 220, others: w.fader, total: total)
        }
    }

    func toggleBrowser() { browserOpen.toggle() }

    func toggleInspector() { inspectorOpen.toggle() }

    /// V: the fader (channel strip) section of the Inspector.
    func toggleFader() { faderDockOpen.toggle() }

    // MARK: Docks: shared borders (Logic-style docking)

    //
    // The lower docks stack under the Tracks area in a fixed order. Each drag bar is the border
    // between a dock and whatever is directly above it: dragging it trades height between the
    // two (one grows exactly as much as the other shrinks). Above the first open dock is the
    // Tracks area, which simply takes whatever is left.
    enum Dock: CaseIterable { case editor, plugins, mixer }

    static let dockMinimum = 120.0

    /// The full-screen window, only while it is still open.
    var fullScreenDock: Dock? {
        guard let d = maximizedDock, openDocks.contains(d) else { return nil }
        return d
    }

    /// Opening another window while one is full screen brings the layout back (Logic).
    func exitFullScreenForNewWindow() { if maximizedDock != nil { maximizedDock = nil } }

    func toggleMaximize(_ d: Dock) {
        maximizedDock = (fullScreenDock == d) ? nil : d
    }

    var openDocks: [Dock] {
        Dock.allCases.filter {
            switch $0 {
            case .editor: return editorOpen
            case .plugins: return pluginAreaOpen
            case .mixer: return mixerPaneOpen
            }
        }
    }

    /// B: the plug-in area (track quick access) at the bottom.
    func togglePluginArea() { pluginAreaOpen.toggle() }

    func togglePlaySurface() {
        playSurfaceOpen.toggle()
        flash(playSurfaceOpen ? "PLAY SURFACE" : "PLAY SURFACE CLOSED")
    }

    func toggleMixerPane() {
        mixerPaneOpen.toggle()
    }

    /// E / the Editors key. With a sequencer stack, one of its lanes or one of its clips selected
    /// it opens or closes the Step Sequencer window (UI/FloatingSequencerWindow.swift); with
    /// anything else it opens or closes the Editors pane.
    func toggleEditor() {
        if let m = editorSequencerID {
            if floatingSequencerID == m { closeSequencerWindow() } else { openSequencerWindow(m) }
            return
        }
        editorOpen.toggle()
    }

    // MARK: Docks: Logic-style sizes (measured from Logic Pro for iPad on a 13-inch iPad)

    /// Quick Track (B) is one size (Logic): header + one row of plug-in cards. It has no drag
    /// bar; swipe its header down to hide it.
    static let quickTrackHeight = 216.0   // Logic's B strip, measured

    /// Docks with a drag bar above them (Quick Track has none; a plug-in window does).
    func hasDragBar(_ d: Dock) -> Bool { !(d == .plugins && pluginDockContent == .quickTrack) }

    func dockHeight(_ d: Dock) -> Double {
        switch d {
        case .editor: return editorHeight
        case .plugins:
            switch pluginDockContent {
            case .quickTrack: return Self.quickTrackHeight
            case .rack: return rackDockHeight
            case .window: return pluginWindowFits ? Double(pluginWindowFitHeight()) : pluginWindowHeight
            }
        case .mixer: return mixerHeight
        }
    }

    /// While a plug-in window keeps the Tracks area at least this share of the column.
    static let tracksShareBesidePluginWindow: CGFloat = 0.3

    /// The height a plug-in window opens at in the Plug-ins dock: its saved height, but no more
    /// than leaves the Tracks area its share beside the other open windows, and never less than
    /// Quick Track's own height (the window takes Quick Track's place, at least).
    func pluginWindowFitHeight() -> CGFloat {
        let column = lastDockColumn
        guard column > 0 else { return CGFloat(pluginWindowHeight) }
        let others = openDocks.filter { $0 != .plugins }.reduce(CGFloat(0)) { $0 + CGFloat(dockHeight($1)) }
        let bars = CGFloat(openDocks.filter { hasDragBar($0) }.count) * Self.dockBarHeight
        let keep = max(Self.tracksMinimum, column * Self.tracksShareBesidePluginWindow)
        let spare = column - keep - others - bars
        return min(CGFloat(pluginWindowHeight), max(CGFloat(Self.quickTrackHeight), spare))
    }

    private func setDockHeight(_ d: Dock, _ h: Double) {
        let v = min(max(h, Self.dockMinimum), 1100)
        if isSlim(d) { return }                     // Quick Track keeps its one size
        switch d {
        case .editor: editorHeight = v
        case .plugins:
            switch pluginDockContent {
            case .quickTrack: pluginHeight = v
            case .rack: rackDockHeight = v
            case .window:
                pluginWindowHeight = v
                pluginWindowFits = false            // sized by hand from now on
            }
        case .mixer: mixerHeight = v
        }
    }

    /// The dock directly above `d` (nil = the Tracks area).
    /// The resizable dock directly above `d` (nil = the Tracks area). Quick Track never
    /// resizes, so a border next to it trades with the window above it instead.
    func dockAbove(_ d: Dock) -> Dock? {
        let open = openDocks
        guard var i = open.firstIndex(of: d), i > 0 else { return nil }
        while i > 0 {
            i -= 1
            if !isSlim(open[i]) { return open[i] }
        }
        return nil
    }

    /// `dy` > 0: the border moves down (the dock below shrinks, the one above grows).
    func dragDockBorder(above d: Dock, dy: Double) {
        guard let up = dockAbove(d) else { setDockHeight(d, dockHeight(d) - dy); return }
        // Never push either neighbour under its minimum: limit the move to what both allow.
        let maxDown = dockHeight(d) - Self.dockMinimum
        let maxUp = dockHeight(up) - Self.dockMinimum
        let move = min(max(dy, -maxUp), maxDown)
        setDockHeight(d, dockHeight(d) - move)
        setDockHeight(up, dockHeight(up) + move)
    }

    //
    // Editor, Mixer and a plug-in's window open at 564 pt; the B strip (MIDI FX · instrument ·
    // audio FX cards) is slim at 216 pt and keeps its size; Play Surfaces opens at 364 pt under
    // the buttons and drops to ~31 % of the screen when another window is open. When windows
    // compete, the Tracks area gives way first, down to one track row; then the big windows
    // share what is left in proportion. The B strip shrinks only if nothing else can.
    static let tracksMinimum: CGFloat = 64

    /// A dock's drag bar (title, grip, ✕): slim, so the windows under it get the height.
    static let dockBarHeight: CGFloat = 24

    /// The height a dock wants (the Mixer includes the FX rack drawer above its strips).
    func preferredHeight(_ d: Dock) -> CGFloat {
        switch d {
        case .mixer:
            return CGFloat(mixerHeight)          // the Efx Rack is its own floating window now
        default: return CGFloat(dockHeight(d))
        }
    }

    /// The slim B strip keeps its height; everything else shares.
    func isSlim(_ d: Dock) -> Bool { d == .plugins && pluginDockContent == .quickTrack }

    /// Heights for the open docks in a centre column `column` points tall (bars included).
    func dockLayout(column: CGFloat) -> [Dock: CGFloat] {
        lastDockColumn = column
        let open = openDocks
        var out: [Dock: CGFloat] = [:]
        guard !open.isEmpty else { return out }
        let room = max(0, column - Self.tracksMinimum - CGFloat(open.filter { hasDragBar($0) }.count) * Self.dockBarHeight)
        let slim = open.filter { isSlim($0) }, big = open.filter { !isSlim($0) }
        let slimWant = slim.reduce(0) { $0 + preferredHeight($1) }
        let bigWant = big.reduce(0) { $0 + preferredHeight($1) }
        if slimWant + bigWant <= room {
            for d in open { out[d] = preferredHeight(d) }
        } else if slimWant < room && big.count > 0 && room - slimWant >= CGFloat(big.count) * CGFloat(Self.dockMinimum) {
            let k = (room - slimWant) / bigWant
            for d in slim { out[d] = preferredHeight(d) }
            for d in big { out[d] = preferredHeight(d) * k }
        } else {
            let k = room / max(slimWant + bigWant, 1)
            for d in open { out[d] = preferredHeight(d) * k }
        }
        return out
    }

    /// Play Surfaces (under the buttons): its own height alone, at most ~31 % of the screen
    /// while another window is open (Logic: 364 pt alone, 316 pt with the Mixer).
    func playSurfaceHeight(screen: CGFloat) -> CGFloat {
        let h = CGFloat(playHeight)
        return openDocks.isEmpty ? min(h, screen * 0.5) : min(h, screen * 0.31)
    }

    // MARK: Tracks area: scrolling, header width, lane height

    var scrollBeats: Double {
        get { arrangeScroll.beats }
        set { let v = max(0, newValue); if v != arrangeScroll.beats { arrangeScroll.beats = v } }
    }

    /// Tracks area horizontal zoom (points per beat). Kept in `arrangeScroll`, so a zoom
    /// redraws only the Tracks area.
    var pointsPerBeat: Double {
        get { arrangeScroll.pointsPerBeat }
        set { if newValue != arrangeScroll.pointsPerBeat { arrangeScroll.pointsPerBeat = newValue } }
    }

    /// Where a following view should scroll to (nil = leave it): when the playhead runs past
    /// the right edge (or is left of the view), the page turns so it sits near the left.
    static func followScroll(scroll: Double, visible: Double, playhead: Double) -> Double? {
        guard visible > 0 else { return nil }
        if playhead < scroll || playhead > scroll + visible * 0.92 { return max(0, playhead - visible * 0.05) }
        return nil
    }

    var scrollY: Double {
        get { arrangeScroll.y }
        set { if newValue != arrangeScroll.y { arrangeScroll.y = newValue } }
    }

    /// The track header has two fixed sizes, like Logic for iPad: wide (the full channel header)
    /// and narrow (number, name, icon, M S I R). Tap the divider, or flick it, to switch.
    static let headerExpandedWidth: Double = 560

    static let headerCompactWidth: Double = 210

    var headerExpanded: Bool { headerWidth >= 300 }

    func setHeaderExpanded(_ expanded: Bool) {
        let w = expanded ? Session.headerExpandedWidth : Session.headerCompactWidth
        guard headerWidth != w else { return }
        headerWidth = w
    }

    func toggleHeaderWidth() { setHeaderExpanded(!headerExpanded) }

    /// A quick drag on the divider: right opens, left closes; a tiny movement counts as a tap.
    static func headerExpandedAfterDrag(_ dx: Double, wasExpanded: Bool) -> Bool {
        if dx > 12 { return true }
        if dx < -12 { return false }
        return !wasExpanded
    }

    func setLaneHeight(_ height: Double) {
        let h = min(max(height, 32), 200)
        project.tracks.indices.forEach { project.tracks[$0].laneHeight = h }
        structureVersion += 1
    }
}
