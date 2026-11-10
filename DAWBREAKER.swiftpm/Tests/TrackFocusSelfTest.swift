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
    }
}
