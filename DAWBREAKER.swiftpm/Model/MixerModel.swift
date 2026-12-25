// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - The mixer as plain values (both themes)
//
// Each strip in the mixer (UI/AltMixer.swift) draws one `MixerStripState`: everything on it that is not a
// moving value (name, keys, slots, routing, selection, the clip tile). The mixer builds the states
// from the project whenever the session changes (`Session.mixerLayout`, Model/Session+Mixer.swift)
// and a strip redraws only when its own state changed: a strip never watches the session, so a
// change elsewhere (another track selected, a key held, a window opened) redraws nothing on it.
// Moving values (fader, pan, sends, trim, console knobs, meters) come from the small boxes the
// strip's leaves watch (ChannelLive, ParameterLive, ChannelMeter).
//
// Meters run only on strips in view (plus one each side): `MixerViewport.visible` from the
// scroll position, so a mixer built ahead of time (MixerWarm) never redraws off-screen meters.
// A scroll never redraws a strip: `MixerScrollPlan` says which strips' meters go live or rest
// and which strips still need building, and only those strips' own small boxes change.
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
    /// Song beat at the selected clip's left edge. The clip tile's Core Animation
    /// playhead uses this to map the transport to the MIDI preview's width.
    var startBeats: Double
    var lengthBeats: Double
    var notes: [MixerClipNote]
    /// Audio: the clip it plays (the tile draws that clip's peaks), and whether its audio is
    /// loaded yet (the tile draws again once it is).
    var audioClipID: UUID?
    var audioReady: Bool
}

/// Lightweight transport lookup, prepared only when the project changes.
struct MixerClipSpan: Equatable {
    let regionID: UUID
    let startBeats: Double
    let endBeats: Double

    func contains(_ beat: Double) -> Bool { beat >= startBeats && beat < endBeats }

    /// Spans are sorted by descending start. Skip every future clip in O(log n).
    /// If clips overlap, the most recently started unmuted clip wins.
    static func active(at beat: Double, in spans: [MixerClipSpan]) -> MixerClipSpan? {
        var lo = 0, hi = spans.count
        while lo < hi {
            let mid = lo + (hi - lo) / 2
            if spans[mid].startBeats > beat { lo = mid + 1 } else { hi = mid }
        }
        while lo < spans.count {
            if spans[lo].contains(beat) { return spans[lo] }
            lo += 1
        }
        return nil
    }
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
    /// The strip's first send slots (any slot to any aux), in slot order.
    var sends: [MixerSend]
    var automationMode: AutomationMode
    var mute: Bool
    var solo: Bool
    var armed: Bool
    var testSignalOn: Bool
    var monitorKey: InputMonitoring.KeyState
    var monitorHold: MonitorHold?
    /// Efx Rack (500-series) and MIDI FX counts for the RACK keys.
    var rackCount: Int
    var rackInstalled: Bool = false
    var midiCount: Int
    var midiFX: [PluginSlotItem]
    var instrument: PluginSlotItem?
    var audioFX: [PluginSlotItem]
    var selected: Bool
    /// The focused track (the one selected, or the first picked of several): drawn brighter.
    var focused = false
    var rackOpen: Bool
    var clip: MixerClipPreview?
    /// Audio tracks: the Input slot's choice (Input 1-2 / 1 / 2); nil on every other strip.
    var input: InputChannels? = nil
    /// Track On/Off: a powered-down channel stays in the mixer but its whole strip,
    /// including every plug-in slot, is visibly greyed out.
    /// The engine uses Project.offTrackIDs to skip and unload the source processors.
    var trackOff = false
    /// Solo Safe (Track.soloSafe): S shows a slash.
    var soloSafe = false
    /// Silenced only by another channel's solo (Project.implicitlyMutedChannels): M flashes.
    var implicitMute = false
    /// The channel's modulation routes as text (each route's id and settings): a change redraws
    /// the strip, so the pan knob's ring (UI/ModulationRing.swift) shows as soon as a route is made.
    var modRoutes = ""
    /// The mixer group the channel is in (Model/MixGroups.swift): its name ("" = none) and colour.
    var group = ""
    var groupColor: TrackColor? = nil
    var midiPlaybackSpans: [MixerClipSpan] = []
    var midiPlaybackEnabled = true

    var isBus: Bool { kind == .bus }
    /// An aux return (stack mains are buses too, but sit among the tracks).
    var isReturn: Bool { busIndex != nil }
    var isMaster: Bool { kind == .master }
    var isStackMain: Bool { stackKind != nil }
    /// A Folder Stack's main hosts no plug-ins (Model/TrackStacks.swift).
    var canHostPlugins: Bool { stackKind != .folder }
    var supportsInstrument: Bool { kind.takesInstrument }
    /// Strips with AUX / S1 S2 send rows: tracks, a Summing Stack's main and aux returns (an aux
    /// can feed another). Not the master or a Folder Stack's main.
    var hasSends: Bool { !isMaster && stackKind != .folder }
    var hasMonitorKey: Bool { kind == .audio && stackKind == nil }
    var hasRecordKey: Bool { kind.isTrack }
    /// The clip tile (tracks that play regions).
    var hasClipTile: Bool { !isBus && !isMaster && stackKind == nil }
    /// Send slot `row` (nil = empty: the row offers the auxes to send to).
    func send(_ row: Int) -> MixerSend? { sends.indices.contains(row) ? sends[row] : nil }
}

/// One send slot on a mixer strip: the aux it feeds (index in the project's auxes) and its mode.
struct MixerSend: Equatable {
    /// How many send slots a strip shows (every send is in Quick Track and Plug-ins › Sends).
    static let rows = 2
    var bus: Int
    var mode: SendMode
    /// The aux's own name, shown on the send row (a rename refreshes the strip).
    var name: String = ""
}

/// Shared dimensions for the compact channel strips. Every control fits inside its
/// column; optional content reserves the same row height across the whole mixer.
enum MixerStripMetrics {
    static let width: CGFloat = 114.8
    static let sideInset: CGFloat = 5
    static let clipHeight: CGFloat = 34
    static let sendHeight: CGFloat = 28
    static let sendGap: CGFloat = 6
    static let panHeight: CGFloat = 48
    static let automationHeight: CGFloat = 26
    /// M/S/I/R each own one fourth of the usable strip width. Their invisible hit areas
    /// may grow to that width but cannot overlap each other or the adjacent track.
    static var switchTouchWidth: CGFloat { (width - 2 * sideInset) / 4 }

    static var sendSectionHeight: CGFloat {
        CGFloat(MixerSend.rows) * sendHeight + CGFloat(max(0, MixerSend.rows - 1)) * sendGap
    }

    // Leave room for the key's bevel and the track's selection outline.
    static func automationWidth(stripWidth: CGFloat, inset: CGFloat) -> CGFloat {
        min(96, max(0, stripWidth - 2 * (inset + 4)))
    }
}

/// One mixer's strips and what lines them up.
struct MixerLayout: Equatable {
    var strips: [MixerStripState]
    /// The folder bands over each strip, and how many levels every strip's rail has.
    var bands: [UUID: [MixerFolderBand]]
    var depth: Int
    /// Every strip's plug-in slot rows (the most any strip needs), so faders line up.
    var slotRows: PluginSlotRows
    /// Reserve the clip-preview row for every strip when any visible channel has one.
    var hasClipRow: Bool
    /// Strips before the first aux return.
    var trackCount: Int
}

enum MixerModel {
    /// The layout of `strips` (tracks first, then any returns) with the project's folder rows.
    static func layout(strips: [MixerStripState], folderRows: [MixerFolderRow]) -> MixerLayout {
        let folders = MixerFolders.layout(folderRows)
        // Read each strip in place (a filtered copy of every strip state cost more than the rest).
        var needs: [PluginSlotRows.Channel] = []
        needs.reserveCapacity(strips.count)
        var tracks = strips.count
        var hasClipRow = false
        for i in strips.indices {
            if strips[i].canHostPlugins { needs.append(slotNeeds(strips[i])) }
            if strips[i].hasClipTile { hasClipRow = true }
            if tracks == strips.count, strips[i].isReturn { tracks = i }
        }
        return MixerLayout(strips: strips, bands: folders.bands, depth: folders.depth, slotRows: .uniform(needs), hasClipRow: hasClipRow, trackCount: tracks)
    }

    /// What one strip asks of the slot rows: its MIDI FX (strips that take an instrument), its
    /// Audio FX, and an Input slot (audio tracks).
    static func slotNeeds(_ s: MixerStripState) -> PluginSlotRows.Channel {
        PluginSlotRows.Channel(midiLoaded: s.supportsInstrument ? s.midiFX.count : nil, audioLoaded: s.audioFX.count, input: s.input != nil)
    }

    /// How many strips redraw going from `old` to `new`: strips that are new or whose state
    /// changed. (A strip redraws only from its own state; see the top of this file.) Strips that
    /// kept their place (nearly every change) are compared in place; only a reorder, an added or
    /// a removed strip looks the old ones up by id.
    static func redrawn(from old: [MixerStripState], to new: [MixerStripState]) -> Int {
        var count = 0
        if old.count == new.count {
            var i = 0
            while i < new.count, old[i].id == new[i].id {
                if old[i] != new[i] { count += 1 }
                i += 1
            }
            if i == new.count { return count }
        }
        var before: [UUID: Int] = [:]
        before.reserveCapacity(old.count)
        for i in old.indices { before[old[i].id] = i }
        count = 0
        for i in new.indices {
            if let j = before[new[i].id], old[j] == new[i] { continue }
            count += 1
        }
        return count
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

/// What a scroll of the mixer's row changes, strip by strip (UI/MixerStripParts.swift applies it
/// to each strip's own box, so nothing else in the row redraws): which strips' meters go live or
/// rest, and which strips must be built now (MixerWarm: on screen and not built yet). Before the
/// first scroll report every strip counts as on screen.
struct MixerScrollPlan {
    struct Change: Equatable {
        var meterOn: [Int] = []
        var meterOff: [Int] = []
        var build: [Int] = []
        var isEmpty: Bool { meterOn.isEmpty && meterOff.isEmpty && build.isEmpty }
        /// Strips whose boxes change (each one redraws only its own meters or placeholder).
        var touched: Int { meterOn.count + meterOff.count + build.count }
    }

    private(set) var built: [Bool] = []
    private(set) var shown: ClosedRange<Int>? = nil
    /// Whether the last scroll report has come in (before it, every strip is live).
    private(set) var reported = false
    private var lead = 0.0, pitch = 1.0
    private var last: (minX: Double, width: Double)? = nil

    var count: Int { built.count }
    func isLive(_ i: Int) -> Bool { !reported || (shown?.contains(i) ?? false) }

    /// The row's strips (whether each is built), the space before the first and a strip's pitch.
    /// Returns the strips on screen that must be built now; whether each strip is live is then
    /// `isLive` (strips may have moved, so the caller sets every strip's meters from it).
    mutating func configure(built: [Bool], lead: Double, pitch: Double) -> [Int] {
        self.built = built
        self.lead = lead; self.pitch = pitch
        if let l = last { shown = MixerViewport.visible(minX: l.minX, width: l.width, lead: lead, pitch: pitch, count: built.count) }
        guard reported, let r = shown else { return [] }
        var build: [Int] = []
        for i in r where !self.built[i] { self.built[i] = true; build.append(i) }
        return build
    }

    /// The scroll view moved: only the strips at the edges of the screen change.
    mutating func scrolled(minX: Double, width: Double) -> Change {
        last = (minX, width)
        let r = MixerViewport.visible(minX: minX, width: width, lead: lead, pitch: pitch, count: count)
        guard !reported || r != shown else { return Change() }
        var c = Change()
        if !reported {
            // First report: every strip was live; the ones off screen rest from now on.
            reported = true
            shown = r
            for i in 0..<count where !(r?.contains(i) ?? false) { c.meterOff.append(i) }
        } else {
            let old = shown
            shown = r
            // A large scrollbar jump must touch only the previous and new viewport,
            // not every intervening track.
            if let old { for i in old where !(r?.contains(i) ?? false) { c.meterOff.append(i) } }
            if let r { for i in r where !(old?.contains(i) ?? false) { c.meterOn.append(i) } }
        }
        if let r { for i in r where !built[i] { built[i] = true; c.build.append(i) } }
        return c
    }

    /// The next strip to build ahead of time: the unbuilt one nearest the screen, nil when all are.
    mutating func warmNext() -> Int? {
        let around = shown.map { ($0.lowerBound + $0.upperBound) / 2 } ?? 0
        guard let i = MixerWarm.next(built: built, around: around) else { return nil }
        built[i] = true
        return i
    }

}

// MARK: - Mixer warm-up (no strip is ever built mid-scroll)
//
// A channel strip is a big view (plug-in slots, sends and fader).
// Built lazily, each strip was made the moment it scrolled into sight, and making one takes
// longer than a frame: a sideways scroll stuttered every time a new strip came in. A mixer of
// up to `eagerLimit` strips (a 100-track session with its returns) builds every strip ahead of
// time: the ones on screen at once, then the rest one at a time while nothing scrolls (one
// every `stepSeconds`, nearest the screen first), so by the time a strip is scrolled to it
// already exists and the scroll only moves pictures. A strip scrolled to before its turn is
// built at once (never an empty place on screen). Bigger mixers stay lazy. Pure (R MIXER WARM).
enum MixerWarm {
    /// Most strips built ahead of time; above this the mixer builds strips as they come into sight.
    static let eagerLimit = 128
    /// One more strip is built this often until all are (about every third frame at 120 Hz).
    static let stepSeconds = 0.025
    /// Wait this long after the mixer opens before building the rest (its 0.12 s slide-in stays
    /// smooth; was 0.45 with the old 0.24 s slide).
    static let startDelaySeconds = 0.2

    static func eager(count: Int) -> Bool { count <= eagerLimit }

    /// Strips built straight away: the ones that fit on screen, plus one either side.
    static func firstBuilt(viewportWidth: Double, stripWidth: Double, count: Int) -> Int {
        guard stripWidth > 0, viewportWidth.isFinite else { return count }
        return min(count, max(1, Int((viewportWidth / stripWidth).rounded(.up)) + 2))
    }

    /// The next strip to build: the unbuilt one nearest `around` (the left one on a tie), nil
    /// when every strip is built.
    static func next(built: [Bool], around: Int) -> Int? {
        guard !built.isEmpty else { return nil }
        let c = min(max(around, 0), built.count - 1)
        for d in 0..<built.count {
            if c - d >= 0, !built[c - d] { return c - d }
            if c + d < built.count, !built[c + d] { return c + d }
            if c - d < 0 && c + d >= built.count { break }
        }
        return nil
    }
}
