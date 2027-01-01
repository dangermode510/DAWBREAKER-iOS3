// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: track focus, Select mode, track search, Select Track (Model/TrackFocus.swift), R TRACK FOCUS
//
// The pure rules (`run`, also on Linux: tools/trackfocus/check.sh): search by number and name,
// the rows in view, the one-track view, the scroll that reveals a track, Select mode taps.

enum TrackFocusSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        // Search.
        let ids = (0..<12).map { _ in UUID() }
        let names = ["Dreamy Piano", "Trap Door", "Smooth Hi-Hat", "Atmosphere", "Bass", "Kick", "Snare", "Vox", "Pad", "Lead", "Bass 2", "Café Keys"]
        let rows = ids.enumerated().map { TrackSearch.Row(id: $1, number: $0 + 1, name: names[$0]) }
        check(TrackSearch.matches("", in: rows) == ids, "R TRACK FOCUS: an empty search lists every track in order")
        check(TrackSearch.matches("1", in: rows) == [ids[0], ids[9], ids[10], ids[11]], "R TRACK FOCUS: a number finds that track first, then numbers starting with it")
        check(TrackSearch.matches("11", in: rows) == [ids[10]], "R TRACK FOCUS: a two-digit number finds that track")
        check(TrackSearch.matches("bass", in: rows) == [ids[4], ids[10]], "R TRACK FOCUS: names match without case")
        check(TrackSearch.matches("door", in: rows) == [ids[1]], "R TRACK FOCUS: a name matches anywhere in it")
        check(TrackSearch.matches("a", in: rows).first == ids[3], "R TRACK FOCUS: names starting with the text come before names containing it")
        check(TrackSearch.matches("cafe", in: rows) == [ids[11]], "R TRACK FOCUS: accents are ignored")
        check(TrackSearch.matches("  vox ", in: rows) == [ids[7]], "R TRACK FOCUS: spaces around the text are ignored")
        check(TrackSearch.matches("zzz", in: rows).isEmpty, "R TRACK FOCUS: no match lists nothing")

        // Rows: five rows of 100 pt in a 250 pt view.
        var r = TrackRows(heights: Array(repeating: 100, count: 5), view: 250)
        check(r.maxScroll == 290, "R TRACK FOCUS: the rows scroll until the last is 40 pt up from the bottom")
        check(r.shown(at: 0) == [0, 1, 2] && r.shown(at: 60) == [1, 2], "R TRACK FOCUS: rows at least half in view count as shown")
        check(!r.showsSingle(at: 0), "R TRACK FOCUS: several rows in view is not a one-track view")
        check(r.reveal(1, from: 0) == nil, "R TRACK FOCUS: a row in view does not scroll")
        check(r.reveal(4, from: 0) == 250, "R TRACK FOCUS: a row below the view scrolls up just enough to show it")
        check(r.reveal(0, from: 200) == 0, "R TRACK FOCUS: a row above the view scrolls down to its top")
        // The mixer fills the screen: a 70 pt view shows one row.
        r.view = 70
        check(r.showsSingle(at: 0) && r.showsSingle(at: 230), "R TRACK FOCUS: a view one row tall is a one-track view")
        check(r.reveal(3, from: 0) == 300, "R TRACK FOCUS: in a one-track view the picked track goes to the top")
        check(!TrackRows(heights: [100], view: 70).showsSingle(at: 0), "R TRACK FOCUS: a project of one track never offers Select Track")
        check(!TrackRows(heights: [100, 100], view: 0).showsSingle(at: 0), "R TRACK FOCUS: before the area is laid out there is no one-track view")
        check(TrackRows(heights: [100, 100], view: 0).reveal(1, from: 0) == nil, "R TRACK FOCUS: nothing scrolls before the area is laid out")
        check(r.clamped(-5) == 0 && r.clamped(1000) == r.maxScroll, "R TRACK FOCUS: scrolls stay inside the rows")

        // Select mode taps: a, then b, then c (track order a b c d).
        let a = UUID(), b = UUID(), c = UUID(), d = UUID(), order = [a, b, c, d]
        var t = TrackSelectToggle.tap(b, selected: [], focus: a, order: order)
        check(t.selected == [a, b] && t.focus == a, "R TRACK FOCUS: Select mode adds a track; the first picked keeps the focus")
        t = TrackSelectToggle.tap(d, selected: t.selected, focus: t.focus, order: order)
        check(t.selected == [a, b, d] && t.focus == a, "R TRACK FOCUS: Select mode adds another, the focus stays")
        t = TrackSelectToggle.tap(b, selected: t.selected, focus: t.focus, order: order)
        check(t.selected == [a, d] && t.focus == a, "R TRACK FOCUS: a tap on a selected track takes it out")
        t = TrackSelectToggle.tap(a, selected: t.selected, focus: t.focus, order: order)
        check(t.selected == [d] && t.focus == d, "R TRACK FOCUS: taking the focused track out moves the focus to the first one left")
        t = TrackSelectToggle.tap(d, selected: t.selected, focus: t.focus, order: order)
        check(t.selected == [d] && t.focus == d, "R TRACK FOCUS: the last selected track stays selected")
        t = TrackSelectToggle.tap(c, selected: [], focus: nil, order: order)
        check(t.selected == [c] && t.focus == c, "R TRACK FOCUS: with nothing selected the first tap selects and focuses")

        func replacement(_ removed: Set<UUID>, hidden: Set<UUID> = []) -> UUID? {
            TrackDeletionFocus.resolve(previous: order, removed: removed,
                                       visible: Set(order).subtracting(removed).subtracting(hidden))
        }
        check(replacement([a]) == b, "R DELETE FOCUS: first track selects the following track")
        check(replacement([b]) == c, "R DELETE FOCUS: middle track selects the following track")
        check(replacement([d]) == c, "R DELETE FOCUS: bottom track selects the preceding track")
        check(replacement([b, c]) == d, "R DELETE FOCUS: range selects below the entire group")
        check(replacement([c, d]) == b, "R DELETE FOCUS: bottom range selects above the group")
        check(replacement([a, c]) == d, "R DELETE FOCUS: disjoint group uses its bottommost row")
        check(replacement([a, d]) == c, "R DELETE FOCUS: disjoint group at bottom uses nearest survivor")
        check(replacement([a, b, c, d]) == nil, "R DELETE FOCUS: removing all tracks clears focus")
        check(replacement([a], hidden: [b]) == c, "R DELETE FOCUS: skip a collapsed stack's hidden child")
        check(replacement([]) == nil, "R DELETE FOCUS: no deleted tracks require no replacement")

        // Windows stacking up (TracksAreaFit): bars 73 pt (function buttons + ruler), a 106 pt
        // focused lane, 2 pt between rows.
        let bars = 73.0, lane = 106.0, gap = 2.0
        check(TracksAreaFit.fit(area: 600, bars: bars, lane: lane, extra: gap) == .full, "R TRACK FOCUS: with room the Tracks area shows in full")
        check(TracksAreaFit.fit(area: bars + lane + gap, bars: bars, lane: lane, extra: gap) == .full, "R TRACK FOCUS: the shared row that just fits is not shrunk")
        let shrunk = TracksAreaFit.fit(area: 150, bars: bars, lane: lane, extra: gap)
        check(!shrunk.strip && shrunk.laneLimit == 150 - bars - gap, "R TRACK FOCUS: a little short, the common row limit follows the room left and the function buttons stay")
        let strip = TracksAreaFit.fit(area: 90, bars: bars, lane: lane, extra: gap)
        check(strip.strip && strip.laneLimit == 90 - TracksAreaFit.stripRuler - gap, "R TRACK FOCUS: with less room the area becomes the focus strip, every row fits its available height")
        let least = TracksAreaFit.fit(area: TracksAreaFit.minimumArea, bars: bars, lane: lane, extra: gap)
        check(least.strip && (least.laneLimit ?? 0) >= TracksAreaFit.minimumLane, "R TRACK FOCUS: at the Tracks area's least height the common row limit is never under the shortest lane")
        check(TracksAreaFit.stripRuler + (least.laneLimit ?? 0) + gap <= TracksAreaFit.minimumArea, "R TRACK FOCUS: the strip fits the Tracks area's least height")
        check(TracksAreaFit.fit(area: 90, bars: bars, lane: 40, extra: gap) == TracksAreaFit(strip: true, laneLimit: nil), "R TRACK FOCUS: short shared lanes keep their saved height in the strip")
        check(TracksAreaFit.fit(area: 90, bars: bars, lane: nil, extra: gap) == .full, "R TRACK FOCUS: with no rows the area shows in full")
        check(TracksAreaFit.fit(area: 0, bars: bars, lane: lane, extra: gap) == .full, "R TRACK FOCUS: before the area is laid out nothing changes")
        check(!TracksAreaFit.full.headersStepFocus, "R TRACK FOCUS: with the headers at full height two fingers over them scroll the rows, the focus stays")
        check(shrunk.headersStepFocus && strip.headersStepFocus && least.headersStepFocus,
              "R TRACK FOCUS: once the open windows shrink the rows two fingers over the headers step the focus")
        var last = TracksAreaFit.full, steps = 0
        for h in stride(from: 600.0, through: TracksAreaFit.minimumArea, by: -1) {
            let f = TracksAreaFit.fit(area: h, bars: bars, lane: lane, extra: gap)
            let drawn = f.drawnLaneHeight(lane)
            if drawn + gap + (f.strip ? TracksAreaFit.stripRuler : bars) > h + 0.001 { steps = -1; break }
            if f.strip != last.strip { steps += 1 }
            last = f
        }
        check(steps == 1, "R TRACK FOCUS: closing in from a tall area, the shared row always fits and the strip starts once")

        // One viewport limit applies to the complete row list, independent of selection. The
        // fit is also defensive for mixed old heights: it never grows a shorter row.
        let savedRows = [32.0, 106, 200, 106]
        for fitted in [TracksAreaFit.full, shrunk, strip, least] {
            let drawnRows = savedRows.map { fitted.drawnLaneHeight($0) }
            check(zip(drawnRows, savedRows).allSatisfy { pair in pair.0 <= pair.1 } &&
                  drawnRows[1] == drawnRows[3], "R TRACK FOCUS: one viewport limit applies evenly without growing rows")
        }

        // Two fingers over the shrunk headers: one touch, one track, fingers up = next.
        var hs = HeaderFocusScroll()
        check(hs.moved(-10) == 0 && hs.moved(-10) == 0 && hs.moved(-10) == 1, "R TRACK FOCUS: a short swipe up over the headers moves the focus to the next track")
        check(hs.moved(-HeaderFocusScroll.step * 3) == 0 && hs.moved(HeaderFocusScroll.step * 5) == 0,
              "R TRACK FOCUS: the rest of that touch moves nothing, however far or which way the fingers go")
        hs.reset()
        check(hs.moved(-HeaderFocusScroll.step * 20) == 1, "R TRACK FOCUS: a long swipe still moves only one track")
        hs.reset()
        check(hs.moved(HeaderFocusScroll.step) == -1, "R TRACK FOCUS: a new touch swiping down moves the focus to the track above")
        hs.reset()
        check(hs.moved(-HeaderFocusScroll.step + 1) == 0, "R TRACK FOCUS: less than a step moves nothing")
        hs.reset()
        check(hs.moved(-HeaderFocusScroll.step + 1) == 0 && hs.moved(HeaderFocusScroll.step - 1) == 0 && hs.moved(1) == 0,
              "R TRACK FOCUS: going back and forth inside a step moves nothing")
        // A mouse wheel over the shrunk headers: each notch (a scroll of its own, often far
        // shorter than a swipe) moves the focus one track; the wheel never stalls.
        var notches = 0
        for _ in 0..<12 { hs.reset(wheel: true); notches += hs.moved(-2) }
        check(notches == 12, "R TRACK FOCUS: every mouse wheel notch over the shrunk headers moves the focus one track (\(notches) of 12)")
        hs.reset(wheel: true)
        check(hs.moved(-40) == 1 && hs.moved(-40) == 0, "R TRACK FOCUS: a wheel notch still moves only one track")
    }
}

@MainActor extension SelfTest {
    /// The same rules through a Session: new tracks are selected and focused, a Shift range keeps
    /// the focus where it started, Select mode, search picks, Select Track in a one-track view.
    static func trackFocusRegressions(_ check: (Bool, String) -> Void) {
        TrackFocusSelfTest.run(check)

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-FOCUS-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder.appendingPathComponent("Projects", isDirectory: true)))
        s.newProject()
        let first = s.addTrack(kind: .midi)
        check(s.selectedChannelID == first && s.selectedTrackIDs.isEmpty, "R TRACK FOCUS: the first track added to a new project is selected and focused")
        check(s.mixerLayout(.all).strips.first { $0.id == first }?.focused == true, "R TRACK FOCUS: the mixer draws the new track as focused")
        let second = s.addTrack(kind: .audio)
        check(s.selectedChannelID == second && !s.isTrackSelected(first), "R TRACK FOCUS: a later new track takes the selection alone")
        let third = s.addTrack(kind: .audio)
        let fourth = s.addTrack(kind: .midi)
        let saved = AppSettings.shared.selectRegionsOnTrackSelection
        AppSettings.shared.selectRegionsOnTrackSelection = true
        defer { AppSettings.shared.selectRegionsOnTrackSelection = saved }
        s.addMidiRegion(trackID: fourth, atBeat: 0)
        s.addMidiRegion(trackID: fourth, atBeat: 32)

        // Plain tap: the track and its regions.
        s.tapTrackHeader(fourth)
        check(s.selectedRegionIDs.count == 2, "R TRACK FOCUS: selecting a track selects its regions")

        // Shift range from track 2 to track 4: track 2 keeps the focus.
        s.tapTrackHeader(second)
        s.shiftHeld = true
        s.tapTrackHeader(fourth)
        s.shiftHeld = false
        check(s.selectedTrackIDs == [second, third, fourth] && s.selectedChannelID == second,
              "R TRACK FOCUS: with several tracks selected the first selected is the focused track")
        check(s.selectedRegionIDs.count == 2, "R TRACK FOCUS: a Shift range selects the regions of every selected track")
        let strips = s.mixerLayout(.all).strips
        check(strips.filter(\.focused).map(\.id) == [second] && strips.filter(\.selected).count == 3,
              "R TRACK FOCUS: the mixer draws one focused strip among the selected ones")

        // Select mode.
        s.toggleTrackSelectMode()
        s.tapTrackHeader(first)
        s.tapTrackHeader(fourth)
        check(s.selectedTrackIDs == [first, second, third] && s.selectedChannelID == second,
              "R TRACK FOCUS: in Select mode taps add and take out tracks, the focus stays on the first picked")
        s.tapTrackHeader(second)
        check(s.selectedTrackIDs == [first, third] && s.selectedChannelID == first,
              "R TRACK FOCUS: taking the focused track out moves the focus to the first one left")
        s.toggleTrackSelectMode()
        check(!s.trackSelectMode && s.selectedTrackIDs == [first, third], "R TRACK FOCUS: leaving Select mode keeps the selection")

        // Search picks a track alone and asks the mixer to show it.
        let asked = s.trackReveal.serial
        check(s.trackSearchResults("4").first?.id == fourth, "R TRACK FOCUS: a number finds that track")
        s.trackSearchOpen = true
        s.pickTrack(fourth)
        check(s.selectedChannelID == fourth && s.selectedTrackIDs.isEmpty && !s.trackSearchOpen,
              "R TRACK FOCUS: a search pick selects that track alone and closes the panel")
        check(s.trackReveal.serial > asked && s.trackReveal.id == fourth, "R TRACK FOCUS: a search pick brings the track into the mixer's view")

        // One-track view (the mixer fills the screen): Select Track shows the pick at the top.
        let lane = s.project.arrangeTracks.first?.laneHeight ?? 80
        s.arrangeScroll.rowsViewHeight = lane + 10
        s.scrollY = 0
        check(s.showsSingleTrack, "R TRACK FOCUS: a Tracks area one track tall is a one-track view")
        s.pickTrack(third)
        check(s.selectedChannelID == third && abs(s.scrollY - s.trackRows.top(2)) < 0.5,
              "R TRACK FOCUS: Select Track shows the picked track in the one row")
        s.arrangeScroll.rowsViewHeight = 2000
        check(!s.showsSingleTrack, "R TRACK FOCUS: a tall Tracks area shows the track menu, not Select Track")

        // Windows stack up: all drawn rows share a smaller limit (saved height kept), and
        // explicit focus navigation still scrolls into view.
        s.focusTrack(fourth)
        let own = s.project.track(fourth)?.laneHeight ?? 0
        let bars = Double(TracksAreaView.barsHeight(punch: s.project.transport.punchEnabled))
        s.arrangeScroll.areaHeight = TracksAreaFit.minimumArea
        s.arrangeScroll.rowsViewHeight = TracksAreaFit.minimumArea - TracksAreaFit.stripRuler
        s.scrollY = 0
        check(s.tracksFit.strip, "R TRACK FOCUS: with every window open the Tracks area is the focus strip")
        let compactHeight = TracksAreaFit.minimumArea - TracksAreaFit.stripRuler - 2
        check(s.drawnArrangeTracks().allSatisfy { $0.laneHeight == min(own, compactHeight) } &&
              s.project.tracks.allSatisfy { $0.laneHeight == own },
              "R TRACK FOCUS: every row fits the strip without altering the saved project height")

        // Tap a partially visible ordinary header, with scroll away from the origin.
        // The real selection path must update track focus/Inspector, but not change the
        // viewport, the shared fit, any row height, or request an explicit reveal.
        s.scrollY = s.trackRows.top(1) - 6
        s.arrangeScroll.beats = 17
        let beforeRows = s.trackRows, beforeFit = s.tracksFit, beforeScroll = s.scrollY
        let beforeBeat = s.arrangeScroll.beats, beforeReveal = s.trackReveal.serial
        s.tapTrackHeader(second)
        check(s.selectedChannelID == second && s.inspectorPage == .track,
              "R TRACK FOCUS: a compact header tap still focuses track and Inspector")
        check(s.trackRows == beforeRows && s.tracksFit == beforeFit && s.scrollY == beforeScroll &&
              s.arrangeScroll.beats == beforeBeat && s.trackReveal.serial == beforeReveal,
              "R TRACK FOCUS: a compact header tap preserves complete lane geometry and both scroll axes")
        s.tapTrackHeader(first)
        check(s.trackRows == beforeRows && s.tracksFit == beforeFit && s.scrollY == beforeScroll,
              "R TRACK FOCUS: another visible header tap cannot shift earlier rows")
        s.showMasterTrack = true
        check(s.drawnMasterTrack()?.laneHeight == min(own, compactHeight),
              "R TRACK FOCUS: Stereo Out obeys the same compact row limit")
        let rowsWithMaster = s.trackRows, fitWithMaster = s.tracksFit
        s.tapTrackHeader(s.project.master.id)
        check(s.selectedChannelID == s.project.master.id && s.trackRows == rowsWithMaster &&
              s.tracksFit == fitWithMaster && s.scrollY == beforeScroll,
              "R TRACK FOCUS: selecting Stereo Out cannot change the arrangement geometry")
        s.showMasterTrack = false
        s.focusTrack(fourth)
        if let y = s.focusedTrackScroll() { s.scrollY = y }
        let i4 = s.project.arrangeTracks.firstIndex { $0.id == fourth } ?? 0
        check(abs(s.scrollY - s.trackRows.top(i4)) < 0.5 && s.trackRows.shown(at: s.scrollY) == [i4],
              "R TRACK FOCUS: the strip shows the focused track")
        check(s.focusedTrackScroll() == nil, "R TRACK FOCUS: a focused track in view does not scroll again")
        // Two fingers over the headers in the strip: the focus steps a track and the strip shows it.
        let arranged = s.project.arrangeTracks.map(\.id)
        s.stepTrack(by: -1)
        let above = i4 > 0 ? arranged[i4 - 1] : fourth
        check(s.selectedChannelID == above && s.selectedTrackIDs.isEmpty && s.trackRows.shown(at: s.scrollY) == [max(0, i4 - 1)],
              "R TRACK FOCUS: a scroll down over the headers focuses the track above, alone, and the strip shows it")
        s.stepTrack(by: -50)
        check(s.selectedChannelID == arranged.first && s.trackRows.shown(at: s.scrollY) == [0],
              "R TRACK FOCUS: a long scroll stops at the first track")
        s.stepTrack(by: -1)
        check(s.selectedChannelID == arranged.first, "R TRACK FOCUS: scrolling on past the first track leaves the focus there")
        s.stepTrack(by: arranged.count)
        check(s.selectedChannelID == arranged.last, "R TRACK FOCUS: a scroll up over the headers runs down to the last track")
        s.focusTrack(fourth)
        if let y = s.focusedTrackScroll() { s.scrollY = y }
        s.arrangeScroll.areaHeight = bars + own + 200
        check(s.tracksFit == .full && s.drawnArrangeTracks().first { $0.id == fourth }?.laneHeight == own, "R TRACK FOCUS: with the windows closed the row is its own height again")
        s.arrangeScroll.areaHeight = 0

        // Stereo Out is drawn below the ordinary tracks, and must count towards
        // the shared scroll limit (including its own automation lane).
        s.arrangeScroll.areaHeight = 1200
        s.arrangeScroll.rowsViewHeight = 250
        s.showMasterTrack = false
        let hiddenRows = s.trackRows
        s.showMasterTrack = true
        let visibleRows = s.trackRows
        let masterIndex = visibleRows.heights.count - 1
        check(visibleRows.heights.count == hiddenRows.heights.count + 1 &&
              visibleRows.heights.last == s.project.master.laneHeight + 2,
              "R MASTER SCROLL: visible master contributes its full row height")
        check(visibleRows.top(masterIndex) + visibleRows.heights[masterIndex] <= visibleRows.maxScroll + visibleRows.view,
              "R MASTER SCROLL: the entire master row fits at the bottom scroll limit")
        check(s.arrangeFocusIDs.last == s.project.master.id, "R MASTER SCROLL: master is the final focusable row")
        s.automationView = true
        let automationRows = s.trackRows
        check(automationRows.heights.last == s.project.master.laneHeight + automationLaneHeight + 4,
              "R MASTER SCROLL: master automation contributes to the scroll limit")
        check(automationRows.total <= automationRows.maxScroll + automationRows.view,
              "R MASTER SCROLL: master and automation fit at the bottom")
        s.automationView = false
        s.showMasterTrack = false
        check(s.trackRows == hiddenRows && !s.arrangeFocusIDs.contains(s.project.master.id),
              "R MASTER SCROLL: hiding master restores normal bounds and focus order")
        s.arrangeScroll.areaHeight = 0

        // The piano roll opens with its velocity lane closed.
        s.editorOpen = false
        s.velocityLaneFolded = false
        s.editorOpen = true
        check(s.velocityLaneFolded, "R VELOCITY LANE: opening the editor shows the velocity lane folded")
        s.velocityLaneFolded = false
        s.editorOpen = true
        check(!s.velocityLaneFolded, "R VELOCITY LANE: the lane unfolded in an open editor stays unfolded")
        s.editorOpen = false

        // A track inside a collapsed stack: picking it opens the stack.
        s.createTrackStack(.folder, from: [first, second])
        if let main = s.project.track(first)?.stackParentID {
            if s.project.track(main)?.stackCollapsed == false { s.toggleStackCollapsed(main) }
            s.pickTrack(second)
            check(s.project.track(main)?.stackCollapsed == false && s.project.arrangeTracks.contains { $0.id == second },
                  "R TRACK FOCUS: picking a track in a collapsed stack opens the stack")
        } else {
            check(false, "R TRACK FOCUS: could not make the test stack")
        }

        // Real Session edit paths, not just the ordering helper.
        s.deleteTracks(s.project.tracks.map(\.id))
        let da = s.addTrack(kind: .audio), db = s.addTrack(kind: .audio)
        let dc = s.addTrack(kind: .audio), dd = s.addTrack(kind: .audio)
        let de = s.addTrack(kind: .audio)
        s.tapTrackHeader(db)
        s.removeTrack(db)
        check(s.selectedChannelID == dc && s.project.tracks.map(\.id) == [da, dc, dd, de],
              "R DELETE FOCUS: middle deletion focuses the following ID without reordering survivors")
        s.undo()
        check(s.project.tracks.map(\.id) == [da, db, dc, dd, de], "R DELETE FOCUS: undo returns exact track identities")
        s.tapTrackHeader(db)
        s.redo()
        check(s.selectedChannelID == dc, "R DELETE FOCUS: redo reconciles the focused track it removes")
        s.removeTrack(da)
        check(s.selectedChannelID == dc, "R DELETE FOCUS: deleting a different track preserves focus")
        s.tapTrackHeader(dc)
        s.shiftHeld = true
        s.tapTrackHeader(dd)
        s.shiftHeld = false
        s.deleteTracks(s.selectedTrackList)
        check(s.selectedChannelID == de && s.selectedTrackIDs.isEmpty &&
              s.mixerLayout(.all).strips.first { $0.id == de }?.focused == true,
              "R DELETE FOCUS: multi-track deletion focuses the next mixer strip too")
        let last = s.addTrack(kind: .audio)
        s.removeTrack(last)
        check(s.selectedChannelID == de, "R DELETE FOCUS: deleting the last track selects the prior one")
        s.removeTrack(de)
        check(s.project.tracks.isEmpty && s.selectedChannelID == nil && s.selectedTrackIDs.isEmpty &&
              s.trackSelectionAnchor == nil, "R DELETE FOCUS: deleting the only track leaves an empty project and no stale selection")

    }
}
