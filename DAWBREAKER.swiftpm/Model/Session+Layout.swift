// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AVFoundation
import Combine
import CoreGraphics
import Foundation
import SwiftUI
import UIKit

// MARK: - Session: window layout (side panels, docks and their standard sizes, full screen, header width, scrolling)

extension Session {
    // MARK: Left side panels (Library / Inspector / Fader)

    static let leftSideMaxFraction = 0.45

    enum LeftPanel { case browser, inspector }

    /// The shared Library / Inspector slot is never narrower than this.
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

    /// Widths for the left side: the Library / Inspector slot and the Fader window. Library and
    /// Inspector are two pages of ONE slot with one width (`browserWidth`), so switching pages
    /// never moves or resizes anything else on screen. Together with the Fader window the left
    /// side never passes 45 % of the screen; the slot gives way first (not below its minimum).
    typealias SideWidths = (browser: CGFloat, fader: CGFloat)

    func leftWidths(total: CGFloat) -> SideWidths {
        // The Fader window: one strip, plus the tapped send's aux while Quick Track shows it (Model/FaderDockStrips.swift).
        let fader: CGFloat = faderDockOpen ? FaderDockStrips.width(withAux: faderDockAuxID != nil) : 0
        guard browserOpen || inspectorOpen else { return (0, fader) }
        let room = max(0, total * CGFloat(Self.leftSideMaxFraction) - fader - Self.sideBorderWidth)
        return (max(Self.leftSlotMinimum, min(CGFloat(browserWidth), room)), fader)
    }

    /// The right edge of everything open on the left (`total` wide): the Library / Inspector slot
    /// and its border, then the Fader window. nil when none is open or a window fills the screen.
    /// Floating windows stay right of it (UI/DockClearance.swift).
    func sidePanelsRight(total: CGFloat) -> CGFloat? {
        guard fullScreenDock == nil, browserOpen || inspectorOpen || faderDockOpen else { return nil }
        let w = leftWidths(total: total)
        // The Library / Inspector card's left gutter and border, then the Fader card's two gutters.
        let slot: CGFloat = (browserOpen || inspectorOpen) ? Self.sideGutter + Self.sideBorderWidth : 0
        let fader: CGFloat = faderDockOpen ? w.fader + 2 * Self.sideGutter : 0
        return w.browser + slot + fader
    }

    /// The backdrop showing round a side card (UI/SpatialShell.swift › `SidePanelCard`).
    static let sideGutter: CGFloat = 6

    /// A side panel's border (`Grabber`, vertical): its width beside the panel.
    static let sideBorderWidth: CGFloat = 12

    /// A dragged side panel's new width: at least `minimum`, and never so wide that the left
    /// side passes 45 % of the screen.
    static func clampSide(_ w: Double, minimum: Double, others: CGFloat, total: CGFloat) -> Double {
        let maxW = Double(total) * Self.leftSideMaxFraction - Double(others) - 24
        return min(max(w, minimum), max(minimum, maxW))
    }

    /// The slot's border sets the one width both pages use (the Tracks area takes the rest).
    /// `from`: the widths shown when the border was pressed (then `dx` is the whole drag so far,
    /// so the border stays under the pointer); nil = one step from the widths shown now.
    func dragLibraryBorder(dx: Double, total: CGFloat, from start: SideWidths? = nil) {
        let w = start ?? leftWidths(total: total)
        browserWidth = Self.clampSide(Double(w.browser) + dx, minimum: Double(Self.leftSlotMinimum), others: w.fader, total: total)
    }

    func toggleBrowser() { browserOpen.toggle() }

    func toggleInspector() { inspectorOpen.toggle() }

    /// V: the fader (channel strip) section of the Inspector.
    func toggleFader() { faderDockOpen.toggle() }

    // MARK: Docks: shared borders (standard docking)

    //
    // The lower docks stack under the Tracks area in a fixed order. Each drag bar is the border
    // between a dock and whatever is directly above it: dragging it trades height between the
    // two (one grows exactly as much as the other shrinks). Above the first open dock is the
    // Tracks area, which simply takes whatever is left.
    enum Dock: CaseIterable { case editor, plugins, mixer }

    static let dockMinimum = 120.0
    static let compactDockTabHeight: CGFloat = 44

    /// Preserve the established full-size stack, but avoid squeezing an entire editor
    /// or mixer to a header-only sliver. A compact tab gets the whole available column.
    func minimumContentHeight(_ d: Dock) -> CGFloat {
        isSlim(d) ? CGFloat(Self.quickTrackHeight) : min(216, max(CGFloat(Self.dockMinimum), preferredHeight(d)))
    }

    func usesCompactDockTabs(column: CGFloat) -> Bool {
        guard fullScreenDock == nil, !openDocks.isEmpty else { return false }
        let required = openDocks.reduce(Self.tracksMinimum) { total, dock in
            total + minimumContentHeight(dock) + (hasDragBar(dock) ? Self.dockBarHeight : 0)
        }
        return column < required
    }

    var visibleCompactDock: Dock? {
        guard let dock = compactDockFocus, openDocks.contains(dock) else { return nil }
        return dock
    }

    func updateCompactDockFocus(_ dock: Dock, opened: Bool) {
        if opened { compactDockFocus = dock }
        else if compactDockFocus == dock { compactDockFocus = openDocks.last }
    }

    func selectCompactDock(_ dock: Dock?) {
        if let dock, !openDocks.contains(dock) { return }
        compactDockFocus = dock
        switch dock {
        case .editor: setKeyFocus(.editor)
        case .mixer: setKeyFocus(.mixer)
        case .plugins, nil: setKeyFocus(.tracks)
        }
    }

    /// The full-screen window, only while it is still open.
    var fullScreenDock: Dock? {
        guard let d = maximizedDock, openDocks.contains(d) else { return nil }
        return d
    }

    /// Opening another window while one is full screen brings the layout back.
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

    /// B: the plug-in area (track quick access) and its floating plug-in windows.
    /// Selecting an already-open compact tab is a reveal, not a close.
    func togglePluginArea() {
        if compactDockLayoutActive, pluginAreaOpen, visibleCompactDock != .plugins {
            pluginWindowsHiddenByQuickTrack = false
            selectCompactDock(.plugins)
        } else if pluginAreaOpen {
            pluginWindowsHiddenByQuickTrack = true
            pluginAreaOpen = false
        } else {
            pluginAreaOpen = true
            pluginWindowsHiddenByQuickTrack = false
        }
    }

    func togglePlaySurface() {
        playSurfaceOpen.toggle()
        if playSurfaceOpen { popUpsHidden = false; raiseFloatingWindow(.playSurface) }
        flash(playSurfaceOpen ? "PLAY SURFACE" : "PLAY SURFACE CLOSED")
    }

    func toggleMixerPane() {
        if compactDockLayoutActive, mixerPaneOpen, visibleCompactDock != .mixer { selectCompactDock(.mixer) }
        else { mixerPaneOpen.toggle() }
    }

    /// E / the Editors key. With a step sequencer's main selected it opens or closes the Step
    /// Sequencer window (UI/BeatSequencerWindow.swift); with anything else, a sequencer's lane
    /// included (its notes are its steps), it opens or closes the Editors pane.
    func toggleEditor() {
        if let m = editorSequencerID {
            if floatingSequencerID == m { closeSequencerWindow() } else { openSequencerWindow(m) }
            return
        }
        if compactDockLayoutActive, editorOpen, visibleCompactDock != .editor { selectCompactDock(.editor) }
        else { editorOpen.toggle() }
    }

    // MARK: Docks: standard sizes (for a 13-inch iPad)

    /// Quick Track (B) is one size: header + one row of plug-in cards. It has no drag
    /// bar; swipe its header down to hide it.
    static let quickTrackHeight = 216.0   // the B strip, measured

    /// Docks with a drag bar above them (Quick Track has none; the docked rack does).
    func hasDragBar(_ d: Dock) -> Bool { !(d == .plugins && pluginDockContent == .quickTrack) }

    func dockHeight(_ d: Dock) -> Double {
        switch d {
        case .editor: return editorHeight
        case .plugins:
            switch pluginDockContent {
            case .quickTrack: return Self.quickTrackHeight
            case .rack: return rackDockHeight
            }
        case .mixer: return mixerHeight
        }
    }

    private func setDockHeight(_ d: Dock, _ h: Double) {
        let v = min(max(h, Self.dockMinimum), 1100)
        if isSlim(d) || v == dockHeight(d) { return }   // Quick Track keeps its one size; no redraw for no change
        switch d {
        case .editor: editorHeight = v
        case .plugins:
            switch pluginDockContent {
            case .quickTrack: pluginHeight = v
            case .rack: rackDockHeight = v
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

    /// Where a dock border drag started: every open dock's height as shown at the press, and
    /// the room the docks share in the column (infinite when the column is not known).
    struct DockDrag {
        let dock: Dock
        let heights: [Dock: Double]
        let room: Double
    }

    /// The press on the bar above `d`. The docks' shown heights become their own sizes first
    /// (the layout may be scaling them to fit the column), so from here the border sits exactly
    /// under the pointer: the drag is measured from this start, never added up step by step.
    func beginDockDrag(_ d: Dock, column: CGFloat?) -> DockDrag {
        var room = Double.infinity
        if let column {
            let bars = CGFloat(openDocks.filter { hasDragBar($0) }.count) * Self.dockBarHeight
            room = Double(max(0, column - Self.tracksMinimum - bars))
            for (k, h) in dockLayout(column: column) where !isSlim(k) { setDockHeight(k, Double(h)) }
        }
        var heights: [Dock: Double] = [:]
        for k in openDocks { heights[k] = dockHeight(k) }
        return DockDrag(dock: d, heights: heights, room: room)
    }

    /// The border above `s.dock` is `dy` points from where it was pressed (> 0 = down). With a
    /// dock above, the two trade height (one grows exactly as the other shrinks, neither under
    /// its minimum); under the Tracks area the dock grows only into the room the docks share.
    func dragDockBorder(_ s: DockDrag, dy: Double) {
        let d = s.dock
        let h = s.heights[d] ?? dockHeight(d)
        guard let up = dockAbove(d), let hu = s.heights[up] else {
            let others = s.heights.filter { $0.key != d }.values.reduce(0, +)
            setDockHeight(d, min(h - dy, max(Self.dockMinimum, s.room - others)))
            return
        }
        let move = min(max(dy, -(hu - Self.dockMinimum)), h - Self.dockMinimum)
        setDockHeight(d, h - move)
        setDockHeight(up, hu + move)
    }

    /// One step of `dy` from the docks' own sizes (no column to fit).
    func dragDockBorder(above d: Dock, dy: Double) { dragDockBorder(beginDockDrag(d, column: nil), dy: dy) }

    //
    // Editor and Mixer open at 564 pt; the B strip (MIDI FX · instrument ·
    // audio FX cards) is slim at 216 pt and keeps its size; Play Surfaces opens at 364 pt under
    // the buttons and drops to ~31 % of the screen when another window is open. When windows
    // compete, the Tracks area gives way first, down to the focus strip (the focused track's row
    // under a slim ruler, Model/TrackFocus.swift › TracksAreaFit); then the big windows share
    // what is left in proportion. The B strip shrinks only if nothing else can.
    static let tracksMinimum = CGFloat(TracksAreaFit.minimumArea)

    /// A dock's drag bar (title, grip, ✕): firm enough to grab and hit ✕ on, still small beside the windows.
    static let dockBarHeight: CGFloat = 32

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
    /// Quick Track (B) is on screen: open in the Plug-ins dock, no window filling the screen.
    var quickTrackShowing: Bool { pluginAreaOpen && pluginDockContent == .quickTrack && fullScreenDock == nil }

    /// The top edge of the windows docked at the bottom of the centre column (`column` tall):
    /// Quick Track or the docked Efx Rack, and the Mixer under it, bars included. nil when
    /// neither is open or a window fills the screen. The editor is left out: opening it hides
    /// the floating windows. Floating windows stay above it (UI/DockClearance.swift).
    func bottomDocksTop(column: CGFloat) -> CGFloat? {
        guard fullScreenDock == nil, !usesCompactDockTabs(column: column),
              pluginAreaOpen || mixerPaneOpen else { return nil }
        let l = dockLayout(column: column)
        var below: CGFloat = 0
        for d in [Dock.plugins, .mixer] {
            guard let h = l[d] else { continue }
            below += h + (hasDragBar(d) ? Self.dockBarHeight : 0)
        }
        return column - below
    }

    /// The part of the workspace (`size`) clear of the side panels and the bottom docks, where
    /// the plug-in windows' grid goes. The whole workspace when that part is smaller than one
    /// plug-in window.
    func floatingRoom(in size: CGSize) -> CGRect {
        let left = sidePanelsRight(total: size.width) ?? 0
        let bottom = bottomDocksTop(column: size.height) ?? size.height
        let room = CGRect(x: left, y: 0, width: size.width - left, height: bottom)
        let min = PluginWindowLayout.minimumSize
        return room.width >= min.width && room.height >= min.height ? room : CGRect(origin: .zero, size: size)
    }

    func dockLayout(column: CGFloat) -> [Dock: CGFloat] {
        let open = openDocks
        var out: [Dock: CGFloat] = [:]
        guard !open.isEmpty else { return out }
        if usesCompactDockTabs(column: column) {
            if let dock = visibleCompactDock {
                out[dock] = max(0, column - Self.compactDockTabHeight - (hasDragBar(dock) ? Self.dockBarHeight : 0))
            }
            return out
        }

        let room = max(0, column - Self.tracksMinimum - CGFloat(open.filter { hasDragBar($0) }.count) * Self.dockBarHeight)
        let slim = open.filter { isSlim($0) }
        var flexible = open.filter { !isSlim($0) }
        var remaining = room
        for dock in slim { out[dock] = preferredHeight(dock); remaining -= preferredHeight(dock) }
        // Water-fill against minimums rather than scaling a small preferred dock below
        // its minimum while a large neighbour retains excessive space.
        while !flexible.isEmpty {
            let want = flexible.reduce(CGFloat.zero) { $0 + max(minimumContentHeight($1), preferredHeight($1)) }
            let scale = min(1, remaining / max(1, want))
            let capped = flexible.filter { max(minimumContentHeight($0), preferredHeight($0)) * scale < minimumContentHeight($0) }
            if capped.isEmpty {
                for dock in flexible { out[dock] = max(minimumContentHeight(dock), preferredHeight(dock)) * scale }
                break
            }
            for dock in capped { out[dock] = minimumContentHeight(dock); remaining -= minimumContentHeight(dock) }
            flexible.removeAll { capped.contains($0) }
        }
        return out
    }

    /// Play Surfaces (under the buttons): its own height alone, at most ~31 % of the screen
    /// while another window is open (364 pt alone, 316 pt with the Mixer).
    func playSurfaceHeight(screen: CGFloat) -> CGFloat { min(CGFloat(playHeight), playSurfaceCap(screen: screen)) }

    /// The most Play Surfaces may take: half the screen alone, ~31 % beside another window.
    func playSurfaceCap(screen: CGFloat) -> CGFloat { screen * (openDocks.isEmpty ? 0.5 : 0.31) }

    // MARK: Tracks area: scrolling, header width, lane height

    /// The rightmost viewport start follows the saved project end, not an unlimited grid.
    func boundedArrangeStart(_ proposed: Double) -> Double {
        let end = SongEnd.beats(bars: project.lengthBars, beatsPerBar: project.timeSignature.beatsPerBar)
        return BeatMap(startBeat: proposed, pointsPerBeat: arrangeScroll.pointsPerBeat)
            .boundedStart(songEnd: end, width: arrangeScroll.lanesViewWidth)
    }

    func setArrangementZoom(_ map: BeatMap, width: Double) {
        var next = map
        if loopDrag.songEnd == nil {
            let end = SongEnd.beats(bars: project.lengthBars, beatsPerBar: project.timeSignature.beatsPerBar)
            next.startBeat = map.boundedStart(songEnd: end, width: width)
        }
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) { arrangeScroll.set(next) }
    }

    func clampArrangeScroll() {
        guard loopDrag.songEnd == nil else { return }
        let current = arrangeScroll.beats
        scrollBeats = current
    }

    var scrollBeats: Double {
        get { arrangeScroll.beats }
        set {
            // The marker itself has a dedicated unbounded edge drag; ordinary
            // panning, follow and editing cannot scroll beyond the song.
            let v = boundedArrangeStart(newValue)
            if v != arrangeScroll.beats { arrangeScroll.beats = v }
        }
    }

    /// Tracks area horizontal zoom (points per beat). Kept in `arrangeScroll`, so a zoom
    /// redraws only the Tracks area.
    var pointsPerBeat: Double {
        get { arrangeScroll.pointsPerBeat }
        set { if newValue != arrangeScroll.pointsPerBeat { arrangeScroll.pointsPerBeat = newValue; clampArrangeScroll() } }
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

    /// The track header has two fixed sizes: wide (the full channel header)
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

    /// Vertical zoom (a pinch over the track headers, or up / down over the lanes): the one
    /// height every track shares grows or shrinks, headers and lanes of every track type together
    /// (LaneHeights, Model/Timeline.swift).
    func scaleLaneHeights(by factor: Double) {
        let next = LaneHeights.zoomed(project.laneHeight, by: factor)
        guard next != project.laneHeight else { return }
        project.laneHeight = next
        structureVersion += 1
    }
}

/// The start of a border drag, so the border follows the pointer 1:1: each step sets the size
/// from the start plus the whole distance moved, never from the last step (a step lost to a
/// limit or a scaled layout used to leave the border behind the pointer for good).
struct BorderDragStarts {
    var dock: Session.DockDrag? = nil
    var side: Session.SideWidths? = nil
    var play: Double? = nil
}
