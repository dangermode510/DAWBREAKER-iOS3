// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Session: track focus, Select mode, track search, Select Track (Model/TrackFocus.swift)

extension Session {
    /// The focused track: the one selected track, or the first picked of several.
    func isTrackFocused(_ id: UUID) -> Bool { selectedChannelID == id }

    /// The Tracks area's rows as they are drawn now (Model/TrackFocus.swift › TrackRows).
    var trackRows: TrackRows {
        let extra = automationView ? automationLaneHeight + 2 : 0
        let fit = tracksFit
        var heights = drawnArrangeTracks(fit).map { $0.laneHeight + 2 + extra }
        if let master = drawnMasterTrack(fit) { heights.append(master.laneHeight + 2 + extra) }
        return TrackRows(heights: heights, view: arrangeScroll.rowsViewHeight)
    }

    /// How the Tracks area fits `area` points with the focused track in view (Model/TrackFocus.swift
    /// › TracksAreaFit): full, the focused row shrunk, or the one-track strip.
    func tracksFit(area: Double) -> TracksAreaFit { tracksFit(area: area, rows: project.arrangeTracks) }

    private func tracksFit(area: Double, rows: [Track]) -> TracksAreaFit {
        let lane: Double? = selectedChannelID.flatMap { id in
            if showMasterTrack && id == project.master.id { return project.master.laneHeight }
            return rows.first { $0.id == id }?.laneHeight
        }
        let bars = Double(TracksAreaView.barsHeight(punch: project.transport.punchEnabled))
        return TracksAreaFit.fit(area: area, bars: bars, lane: lane, extra: automationView ? automationLaneHeight + 4 : 2)
    }

    /// The fit for the Tracks area's height as last laid out.
    var tracksFit: TracksAreaFit { tracksFit(area: arrangeScroll.areaHeight) }

    /// The Tracks area's rows as drawn with `fit` (the one for the height as last laid out when
    /// nil): the focused track's lane at its shrunk height. Every part of the Tracks area
    /// (headers, lanes, scrolling, drag-select, track drags) lays its rows out from this.
    func drawnArrangeTracks(_ fit: TracksAreaFit? = nil) -> [Track] {
        var tracks = project.arrangeTracks
        let fit = fit ?? tracksFit(area: arrangeScroll.areaHeight, rows: tracks)
        if let h = fit.focusLane, let i = tracks.firstIndex(where: { $0.id == selectedChannelID }) { tracks[i].laneHeight = h }
        return tracks
    }

    /// The visible Stereo Out row uses the same fitted height as the scroll geometry.
    func drawnMasterTrack(_ fit: TracksAreaFit? = nil) -> Track? {
        guard showMasterTrack else { return nil }
        var master = project.master
        if selectedChannelID == master.id, let h = (fit ?? tracksFit).focusLane {
            master.laneHeight = h
        }
        return master
    }

    /// Arrangement focus order includes Stereo Out only when it is shown. Keep it
    /// out of the editable regular-track array (reordering and region operations).
    var arrangeFocusIDs: [UUID] {
        var ids = project.arrangeTracks.map(\.id)
        if showMasterTrack { ids.append(project.master.id) }
        return ids
    }

    /// Windows opened, closed or resized, or the focus moved: the scroll that keeps the focused
    /// track in view, moving as little as it can (to its top in a one-track view); nil when it is
    /// in view or not among the rows. Never opens a stack (that is `revealTrack`'s job, an edit).
    func focusedTrackScroll() -> Double? {
        guard let id = selectedChannelID, let i = arrangeFocusIDs.firstIndex(of: id) else { return nil }
        return trackRows.reveal(i, from: scrollY)
    }

    /// Only one track fits in the Tracks area (a dock fills most of the screen).
    var showsSingleTrack: Bool { trackRows.showsSingle(at: scrollY) }

    /// The track's number in the headers (its place in the track list, stacks included).
    func trackNumber(_ id: UUID) -> Int { (project.tracks.firstIndex { $0.id == id } ?? 0) + 1 }

    /// Selects `id` alone (with its regions when Select Regions on Track Selection is on), makes
    /// it the focus and the start of the next Shift range, and brings it into view.
    func focusTrack(_ id: UUID, reveal: Bool = true) {
        guard project.track(id) != nil else { return }
        if !selectedAutomationPoints.isEmpty { selectedAutomationPoints = [] }
        selectedTrackIDs = []
        trackSelectionAnchor = id
        selectTrackFromHeader(id)
        if reveal { revealTrack(id) }
    }

    /// Select mode: a tap adds the track to the selection or takes it out; the focus stays on
    /// the first track picked.
    func toggleTrackInSelection(_ id: UUID) {
        let order = project.tracks.map(\.id)
        let next = TrackSelectToggle.tap(id, selected: selectedTrackIDs, focus: selectedChannelID, order: order)
        selectedTrackIDs = next.selected.count > 1 ? next.selected : []
        if !(trackSelectionAnchor.map(next.selected.contains) ?? false) { trackSelectionAnchor = next.focus }
        if next.focus != selectedChannelID { select(next.focus) }
        selectRegionsOfSelectedTracks()
        if selectedTrackIDs.count > 1 { flash("\(selectedTrackIDs.count) TRACKS SELECTED") }
    }

    /// The Select key: Select mode on or off (the selection stays either way).
    func toggleTrackSelectMode() {
        trackSelectMode.toggle()
        flash(trackSelectMode ? "SELECT: TAP TRACKS OR REGIONS TO ADD OR REMOVE" : "SELECT OFF")
    }

    /// Brings a track into view: a collapsed stack holding it opens (one undo step), the Tracks
    /// area scrolls as little as it can (to the top in a one-track view), the mixer scrolls to
    /// its strip.
    func revealTrack(_ id: UUID) {
        let closed = project.stackAncestorIDs(of: id).filter { project.track($0)?.stackCollapsed == true }
        if !closed.isEmpty {
            edit("Expand stack") { p in for m in closed { p.update(m) { $0.stackCollapsed = false } } }
        }
        if let i = arrangeFocusIDs.firstIndex(of: id), let y = trackRows.reveal(i, from: scrollY) {
            arrangeScroll.handMoved()          // a clip drag can't start under a moving view
            scrollY = y
        }
        trackReveal.request(id)
    }

    /// Track search results, best first (Model/TrackFocus.swift › TrackSearch).
    func trackSearchResults(_ query: String) -> [Track] {
        let rows = project.tracks.enumerated().map { TrackSearch.Row(id: $1.id, number: $0 + 1, name: $1.name) }
        return TrackSearch.matches(query, in: rows).compactMap { project.track($0) }
    }

    /// A pick from track search or the Select Track menu.
    func pickTrack(_ id: UUID) {
        trackSearchOpen = false
        focusTrack(id)
    }
}
