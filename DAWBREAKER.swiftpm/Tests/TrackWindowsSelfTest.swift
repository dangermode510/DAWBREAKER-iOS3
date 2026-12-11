// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

// MARK: - Self-test: every track keeps its own windows (Model/TrackWindows.swift), R TRACK WINDOWS
//
// Pure: no Session, no SwiftUI. Also run on Linux by tools/trackwindows/check.sh. The session
// checks (focus switches, the rack, the sequencer, saving) are in PluginWindowSessionSelfTest.

enum TrackWindowsSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        let t1 = UUID(), t2 = UUID(), lane = UUID(), gone = UUID()
        let ms26 = UUID(), prism = UUID(), vector = UUID(), deleted = UUID()
        let owners = [ms26: t1, prism: t1, vector: t2]
        let owner: (UUID) -> UUID? = { owners[$0] }
        var w = TrackWindows()
        w.plugins = [ms26, vector, prism]
        w.pluginFrames = [ms26: CGRect(x: 10, y: 20, width: 400, height: 300), vector: CGRect(x: 500, y: 40, width: 420, height: 320)]
        w.racks = [t2]
        w.sequencers = [t1]

        check(w.shownPlugins(focus: t1, owner: owner) == [ms26, prism] && w.shownPlugins(focus: t2, owner: owner) == [vector],
              "R TRACK WINDOWS: only the focused track's plug-in windows show, back to front")
        check(w.shownPlugins(focus: nil, owner: owner).isEmpty && w.shownPlugins(focus: gone, owner: owner).isEmpty,
              "R TRACK WINDOWS: a track with no windows open shows none")
        check(w.shownRack(focus: t2) == t2 && w.shownRack(focus: t1) == nil,
              "R TRACK WINDOWS: the floating FX rack shows only on the track that opened it")
        let c1 = UUID(), c2 = UUID(), c3 = UUID()
        let clipTrack: (UUID) -> UUID? = { [c1: t1, c2: t1, c3: t2][$0] }
        check(TrackWindows.regionPickShowsWindows(picked: [c1], trackOf: clipTrack)
              && TrackWindows.regionPickShowsWindows(picked: [c1, c2], trackOf: clipTrack),
              "R TRACK WINDOWS: clips picked on one track bring that track's windows")
        check(!TrackWindows.regionPickShowsWindows(picked: [c1, c3], trackOf: clipTrack)
              && !TrackWindows.regionPickShowsWindows(picked: [c2, c1, c3], trackOf: clipTrack),
              "R TRACK WINDOWS: clips picked together across tracks pop up no windows")
        let mainOf: (UUID) -> UUID? = { $0 == t1 || $0 == lane ? t1 : nil }
        check(w.shownSequencer(focus: lane, sequencerOf: mainOf) == t1 && w.shownSequencer(focus: t2, sequencerOf: mainOf) == nil,
              "R TRACK WINDOWS: a Step Sequencer window shows while its main or one of its lanes is focused")

        // Saved with the song: a round trip keeps every window and every place.
        let data = try? JSONEncoder().encode(w)
        let back = data.flatMap { try? JSONDecoder().decode(TrackWindows.self, from: $0) }
        check(back == w, "R TRACK WINDOWS: the open windows and their places are saved with the song")
        let old = #"{"plugins":[]}"#.data(using: .utf8).flatMap { try? JSONDecoder().decode(TrackWindows.self, from: $0) }
        check(old == TrackWindows(), "R TRACK WINDOWS: a song saved before track windows opens with none")

        // Opened again: only what is still in the song.
        var stale = w
        stale.plugins.append(deleted)
        stale.pluginFrames[deleted] = .zero
        stale.racks.insert(gone)
        stale.rackFrames[gone] = .zero
        let pruned = stale.pruned(pluginExists: { owners[$0] != nil }, trackExists: { $0 != gone })
        check(pruned == w, "R TRACK WINDOWS: windows of deleted plug-ins and tracks are dropped when the song opens")
    }
}
