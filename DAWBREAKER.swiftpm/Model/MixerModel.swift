// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - The mixer as plain values (both themes)
//
// Each strip in the Classic mixer (UI/MixerView.swift, UI/ConsoleStrip.swift) and the Alternate
// mixer (UI/AltMixer.swift) draws one `MixerStripState`: everything on it that is not a
// moving value (name, keys, slots, routing, selection, the clip tile). The mixer builds the states
// from the project whenever the session changes (`Session.mixerLayout`, Model/Session+Mixer.swift)
// and a strip redraws only when its own state changed: a strip never watches the session, so a
// change elsewhere (another track selected, a key held, a window opened) redraws nothing on it.
// Moving values (fader, pan, sends, trim, console knobs, meters) come from the small boxes the
// strip's leaves watch (ChannelLive, ParameterLive, ChannelMeter).
//
// Meters run only on strips in view (plus one each side): `MixerViewport.visible` from the
// scroll position, so a mixer built ahead of time (MixerWarm) never redraws off-screen meters.
// Foundation only: tools/mixer/check.sh runs these rules and their timings on Linux.

/// One plug-in in a strip's slot list.
struct PluginSlotItem: Equatable, Identifiable {
    let id: UUID
    let name: String
    let bypassed: Bool
    /// MIDI FX: Record MIDI to Track Here is on this slot (the take is its output).
    var recordsHere = false
}

/// A note on a MIDI clip tile (beats from the region's start).
struct MixerClipNote: Equatable {
    var start: Double
    var length: Double
    var pitch: Int
}

/// What a strip's clip tile shows: the selected region on that track, else its last one.
struct MixerClipPreview: Equatable {
    /// The most notes a tile draws.
    static let noteLimit = 60
    var regionID: UUID
    var name: String
    var isMIDI: Bool
    var lengthBeats: Double
    var notes: [MixerClipNote]
    /// Audio: the clip it plays (the tile draws that clip's peaks), and whether its audio is
    /// loaded yet (the tile draws again once it is).
    var audioClipID: UUID?
    var audioReady: Bool
}

struct MixerStripState: Equatable {
    var id: UUID
    var kind: TrackKind
    var name: String
    var color: TrackColor
    /// SF Symbol for the Alternate name plate.
    var icon: String
    var stackKind: TrackStackKind?
    var stackCollapsed: Bool
    /// How many tracks a stack's main holds.
    var stackTrackCount: Int
    /// Aux returns: which send feeds it, and its first plug-in.
    var busIndex: Int?
    var returnPlugin: String?
    /// Aux returns in the project (a strip's sends need one each).
    var busCount: Int
    var sendModes: [SendMode]
    var automationMode: AutomationMode
    var mute: Bool
    var solo: Bool
    var armed: Bool
    var testSignalOn: Bool
    var monitorKey: InputMonitoring.KeyState
    var monitorHold: MonitorHold?
    /// Efx Rack (500-series) and MIDI FX counts for the RACK keys.
    var rackCount: Int
    var midiCount: Int
    var midiFX: [PluginSlotItem]
    var instrument: PluginSlotItem?
    var audioFX: [PluginSlotItem]
    var midiFull: Bool
    var audioFull: Bool
    var selected: Bool
    /// The focused track (the one selected, or the first picked of several): drawn brighter.
    var focused = false
    var rackOpen: Bool
    var clip: MixerClipPreview?

    var isBus: Bool { kind == .bus }
    /// An aux return (stack mains are buses too, but sit among the tracks).
    var isReturn: Bool { busIndex != nil }
    var isMaster: Bool { kind == .master }
    var isStackMain: Bool { stackKind != nil }
    /// A Folder Stack's main hosts no plug-ins (Model/TrackStacks.swift).
    var canHostPlugins: Bool { stackKind != .folder }
    var supportsInstrument: Bool { kind == .audio || kind == .midi }
    /// Strips with AUX / S1 S2 send rows: tracks, and a Summing Stack's main.
    var hasSends: Bool { !isBus && !isMaster || stackKind == .summing }
    var hasMonitorKey: Bool { kind == .audio && stackKind == nil }
    var hasRecordKey: Bool { kind == .audio || kind == .midi }
    /// The clip tile (tracks that play regions).
    var hasClipTile: Bool { !isBus && !isMaster && stackKind == nil }
    func sendMode(_ bus: Int) -> SendMode { SendMode.of(sendModes, bus: bus) }
    /// The send has a return to go to.
    func sendExists(_ bus: Int) -> Bool { bus < busCount }
}

/// One mixer's strips and what lines them up.
struct MixerLayout: Equatable {
    var strips: [MixerStripState]
    /// The folder bands over each strip, and how many levels every strip's rail has.
    var bands: [UUID: [MixerFolderBand]]
    var depth: Int
    /// Every strip's plug-in slot rows (the most any strip needs), so faders line up.
    var slotRows: PluginSlotRows
    /// Strips before the first aux return (the Classic mixer's divider goes there).
    var trackCount: Int
}

enum MixerModel {
    /// The layout of `strips` (tracks first, then any returns) with the project's folder rows.
    static func layout(strips: [MixerStripState], folderRows: [MixerFolderRow]) -> MixerLayout {
        let folders = MixerFolders.layout(folderRows)
        let rows = PluginSlotRows.uniform(strips.filter(\.canHostPlugins).map {
            PluginSlotRows.Channel(midiLoaded: $0.supportsInstrument ? $0.midiFX.count : nil, audioLoaded: $0.audioFX.count)
        })
        let tracks = strips.firstIndex { $0.isReturn } ?? strips.count
        return MixerLayout(strips: strips, bands: folders.bands, depth: folders.depth, slotRows: rows, trackCount: tracks)
    }

    /// How many strips redraw going from `old` to `new`: strips that are new or whose state
    /// changed. (A strip redraws only from its own state; see the top of this file.)
    static func redrawn(from old: [MixerStripState], to new: [MixerStripState]) -> Int {
        var before: [UUID: MixerStripState] = [:]
        before.reserveCapacity(old.count)
        for s in old { before[s.id] = s }
        return new.reduce(0) { $0 + (before[$1.id] == $1 ? 0 : 1) }
    }
}

/// Which strips are on screen in a mixer row scrolled sideways.
enum MixerViewport {
    /// Strips each side of the screen kept live, so one scrolled in already moves.
    static let margin = 1

    /// Indices of the strips at least partly inside `minX ..< minX + width` (content points),
    /// widened by `margin`. `lead`: space before the first strip; `pitch`: a strip and its gap.
    static func visible(minX: Double, width: Double, lead: Double, pitch: Double, count: Int) -> ClosedRange<Int>? {
        guard count > 0, pitch > 0, width > 0, minX.isFinite, width.isFinite else { return nil }
        let first = Int(((minX - lead) / pitch).rounded(.down)) - margin
        let last = Int(((minX + width - lead) / pitch).rounded(.up)) + margin
        let lo = max(0, first), hi = min(count - 1, last)
        return lo <= hi ? lo...hi : nil
    }
}
