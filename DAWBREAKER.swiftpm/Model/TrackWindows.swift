// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

// MARK: - Every track keeps its own windows
//
// Plug-in windows (MIDI FX, instrument, Audio FX), the floating FX rack and the Step Sequencer
// window belong to the track they were opened on. Only the focused track's windows show:
// focusing another track puts the first track's windows away and brings that track's own back,
// each where it was last left; focusing the first track again brings its set back. With nothing
// selected the last focused track's windows stay. A track with no windows open shows none.
//
//   plug-in windows   open on every track at once, back to front; a window shows when its
//                     plug-in sits on the focused track
//   FX rack           one floating rack window per track that opened it
//   Step Sequencer    one window per sequencer; it shows while the focused track is the
//                     sequencer's main or one of its lanes
//
// Saved with the song (Project.windows). Not an undo step: undo never opens or closes a window.
// Pure: no SwiftUI, no Session. Also run on Linux by tools/trackwindows/check.sh.

struct TrackWindows: Codable, Equatable {
    /// Open plug-in windows on every track, by plug-in instance, back to front.
    var plugins: [UUID] = []
    /// Plug-in windows moved or resized by hand (the rest sit in the grid).
    var pluginFrames: [UUID: CGRect] = [:]
    /// Tracks whose floating FX rack window is open.
    var racks: Set<UUID> = []
    /// Where each track's FX rack window was left.
    var rackFrames: [UUID: CGRect] = [:]
    /// Step sequencers (by main) whose window is open.
    var sequencers: Set<UUID> = []
    /// Where each sequencer's window was left.
    var sequencerFrames: [UUID: CGRect] = [:]

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        plugins = (try? c.decodeIfPresent([UUID].self, forKey: .plugins)) ?? []
        pluginFrames = (try? c.decodeIfPresent([UUID: CGRect].self, forKey: .pluginFrames)) ?? [:]
        racks = (try? c.decodeIfPresent(Set<UUID>.self, forKey: .racks)) ?? []
        rackFrames = (try? c.decodeIfPresent([UUID: CGRect].self, forKey: .rackFrames)) ?? [:]
        sequencers = (try? c.decodeIfPresent(Set<UUID>.self, forKey: .sequencers)) ?? []
        sequencerFrames = (try? c.decodeIfPresent([UUID: CGRect].self, forKey: .sequencerFrames)) ?? [:]
    }

    /// The plug-in windows that show with `focus` focused, back to front: those whose plug-in
    /// (`owner` gives its track) sits on that track. None without a focus.
    func shownPlugins(focus: UUID?, owner: (UUID) -> UUID?) -> [UUID] {
        guard let focus else { return [] }
        return plugins.filter { owner($0) == focus }
    }

    /// The track whose floating FX rack shows with `focus` focused (nil = none).
    func shownRack(focus: UUID?) -> UUID? {
        guard let focus, racks.contains(focus) else { return nil }
        return focus
    }

    /// The step sequencer whose window shows with `focus` focused: the focused track's own
    /// sequencer (`sequencerOf` gives the main of a main or a lane), when its window is open.
    func shownSequencer(focus: UUID?, sequencerOf: (UUID) -> UUID?) -> UUID? {
        guard let focus, let main = sequencerOf(focus), sequencers.contains(main) else { return nil }
        return main
    }

    /// Only what can still open: windows of plug-ins (`pluginExists`) and tracks (`trackExists`)
    /// that are still in the song, and frames only for those.
    func pruned(pluginExists: (UUID) -> Bool, trackExists: (UUID) -> Bool) -> TrackWindows {
        var w = self
        w.plugins = plugins.filter(pluginExists)
        w.pluginFrames = pluginFrames.filter { pluginExists($0.key) }
        w.racks = racks.filter(trackExists)
        w.rackFrames = rackFrames.filter { trackExists($0.key) }
        w.sequencers = sequencers.filter(trackExists)
        w.sequencerFrames = sequencerFrames.filter { trackExists($0.key) }
        return w
    }

    /// A clip picked in the Tracks area (tap, Shift-click, drag, selection box) brings its
    /// track's windows only when every picked clip sits on that one track. Clips picked
    /// together across tracks leave the windows as they are: none pops up, none goes away.
    /// `picked`: the clips selected once the pick lands; `trackOf`: the track holding a clip.
    static func regionPickShowsWindows(picked: Set<UUID>, trackOf: (UUID) -> UUID?) -> Bool {
        var first: UUID?
        for id in picked {
            guard let t = trackOf(id) else { continue }
            if let f = first, f != t { return false }
            first = t
        }
        return true
    }
}
