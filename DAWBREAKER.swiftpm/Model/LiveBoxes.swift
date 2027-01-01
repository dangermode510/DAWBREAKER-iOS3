// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Combine
import Foundation

// MARK: - Small observable boxes

struct ParameterKey: Hashable {
    let instance: UUID
    let parameter: ParameterID
}

/// One channel strip's values. The strip watches this, not the project.
final class ChannelLive: ObservableObject {
    @Published var name: String
    @Published var faderDecibels: Double
    @Published var pan: Double
    @Published var trimDecibels: Double
    @Published var sends: [Double]
    @Published var mute: Bool
    @Published var solo: Bool
    /// Solo Safe (Track.soloSafe): the S key shows a slash and the channel ignores other solos.
    @Published var soloSafe: Bool
    /// Silenced only by another channel's solo (Project.implicitlyMutedChannels): the M key
    /// flashes on the shared IndicationPhase. Set by Session.rebuildLives, never by the track.
    @Published var implicitMute = false
    @Published var armed: Bool
    @Published var monitor: MonitorMode
    @Published var rackCount: Int
    @Published var midiCount: Int
    @Published var instrumentName: String?
    @Published var chainBypassed: Bool
    @Published var testSignalOn: Bool
    @Published var panMode: PanMode
    @Published var stereoWidth: Double
    /// Immersive projects: the channel's place in the room, and whether it is placed at all (the
    /// project is immersive and the channel plays into the master). Placed channels show the 3D
    /// panner's puck where the pan knob was.
    @Published var immersive: ImmersivePlacement
    @Published var immersivePlaced = false
    let kind: TrackKind

    init(track: Track) {
        name = track.name
        faderDecibels = track.faderDecibels
        pan = track.pan
        trimDecibels = track.inputTrimDecibels
        sends = track.sendLevels
        mute = track.mute
        solo = track.solo
        soloSafe = track.soloSafe
        armed = track.recordArmed
        monitor = track.monitor
        rackCount = track.rack.loadedCount
        midiCount = track.midiRack.loadedCount
        instrumentName = track.instrument?.displayName
        chainBypassed = track.rack.chainBypassed
        testSignalOn = track.testSignal != nil
        panMode = track.panMode
        stereoWidth = track.stereoWidth
        immersive = track.immersive
        kind = track.kind
    }

    func update(from track: Track) {
        if name != track.name { name = track.name }
        if faderDecibels != track.faderDecibels { faderDecibels = track.faderDecibels }
        if pan != track.pan { pan = track.pan }
        if trimDecibels != track.inputTrimDecibels { trimDecibels = track.inputTrimDecibels }
        if sends != track.sendLevels { sends = track.sendLevels }
        if mute != track.mute { mute = track.mute }
        if solo != track.solo { solo = track.solo }
        if soloSafe != track.soloSafe { soloSafe = track.soloSafe }
        if armed != track.recordArmed { armed = track.recordArmed }
        if monitor != track.monitor { monitor = track.monitor }
        if rackCount != track.rack.loadedCount { rackCount = track.rack.loadedCount }
        if midiCount != track.midiRack.loadedCount { midiCount = track.midiRack.loadedCount }
        if instrumentName != track.instrument?.displayName { instrumentName = track.instrument?.displayName }
        if chainBypassed != track.rack.chainBypassed { chainBypassed = track.rack.chainBypassed }
        let tone = track.testSignal != nil
        if testSignalOn != tone { testSignalOn = tone }
        if panMode != track.panMode { panMode = track.panMode }
        if stereoWidth != track.stereoWidth { stereoWidth = track.stereoWidth }
        if immersive != track.immersive { immersive = track.immersive }
    }
}

/// One module parameter's value. A knob watches only its own.
final class ParameterLive: ObservableObject {
    static let dryWetID: ParameterID = "module.dryWet"
    @Published var value: Double
    init(value: Double) { self.value = value }
}

/// The control-bar display's "what just changed" line: title + value, cleared about
/// 1.5 s after the last change. Main thread.
final class ReadoutLive: ObservableObject {
    @Published private(set) var title: String? = nil
    @Published private(set) var value: String = ""
    private var serial = 0
    static let holdSeconds = 1.5

    func show(title: String, value: String) {
        if self.title != title { self.title = title }
        if self.value != value { self.value = value }
        serial += 1
        let mine = serial
        DispatchQueue.main.asyncAfter(deadline: .now() + ReadoutLive.holdSeconds) { [weak self] in
            guard let self, self.serial == mine else { return }
            self.title = nil
        }
    }
}

/// The piano roll's zoom: points per beat and row height (see `Session.rollZoom`). It lives here,
/// not on the session, so a pinch in the roll redraws only the roll's grid, keys, velocity lane
/// and snap readout, never the whole app.
final class RollZoom: ObservableObject {
    @Published var pointsPerBeat: Double = 48
    @Published var rowHeight: Double = 16
}

/// The Tracks area's scroll position and horizontal zoom (see `Session.arrangeScroll`). The zoom
/// lives here, not on the session, so a pinch redraws only the Tracks area, never the whole app.
final class ArrangeScroll: ObservableObject {
    // Publish a single coherent viewport for each zoom step, never an intermediate
    // page calculated with the new scale and the old origin.
    private var batchingViewport = false
    @Published var beats: Double = 0 { didSet { if beats != oldValue { viewportChanged() } } }
    @Published var y: Double = 0 { didSet { if y != oldValue { viewportChanged() } } }
    @Published var pointsPerBeat: Double = ZoomGrid.initialPointsPerBeat { didSet { if pointsPerBeat != oldValue { viewportChanged() } } }
    private func viewportChanged() {
        guard !batchingViewport else { return }
        page.follow(beats: beats, y: y, pointsPerBeat: pointsPerBeat)
        ScrollMotion.moved(.tracks)
    }
    /// The scroll in whole pages (ArrangePage): the lanes and headers are rebuilt only when it
    /// changes; every step between moves them as a whole (TracksAreaView).
    let page = ArrangePageBox()
    /// The beat ↔ x mapping every part of the Tracks area draws with (Model/Timeline.swift).
    var map: BeatMap { BeatMap(startBeat: max(0, beats), pointsPerBeat: pointsPerBeat) }
    /// Zoom and scroll together (one zoom step).
    func set(_ m: BeatMap) {
        let start = max(0, m.startBeat)
        guard m.pointsPerBeat != pointsPerBeat || start != beats else { return }
        batchingViewport = true
        if m.pointsPerBeat != pointsPerBeat { pointsPerBeat = m.pointsPerBeat }
        if start != beats { beats = start }
        batchingViewport = false
        viewportChanged()
    }
    /// The pinch that is running (Model/Timeline.swift › ZoomLock). Not published.
    var zoomLock = ZoomLock()
    /// Counts hand scrolls and zoom steps (two fingers, trackpad, mouse wheel, pinch). Not
    /// published. A clip drag notes it when it begins; if it has changed by the next step, the
    /// view moved under the drag, so the drag was a scroll and is taken back (ScrollEditRule).
    private(set) var handMoves = 0
    /// When the last hand scroll / zoom step landed (system uptime), glides included.
    private(set) var lastHandMoveAt: TimeInterval = 0
    /// A region group selection may change window layout asynchronously. Keep the visible
    /// rows where the user picked them; a later manual scroll or explicit navigation releases it.
    var preservesSelectionViewport = false
    func handMoved() {
        preservesSelectionViewport = false
        handMoves &+= 1; lastHandMoveAt = ProcessInfo.processInfo.systemUptime
    }
    var secondsSinceHandMove: Double { ProcessInfo.processInfo.systemUptime - lastHandMoveAt }
    /// The height of the part of the Tracks area that shows rows (under the ruler), set by the
    /// Tracks area when it is laid out. Not published.
    var rowsViewHeight: Double = 0
    /// The width of the lanes' visible part (right of the track headers), set by the Tracks area
    /// when it is laid out: the zoom keys' anchor and the drag-select's edges. Not published.
    var lanesViewWidth: Double = 0
    /// The whole Tracks area's height (function buttons, ruler and rows), set with
    /// `rowsViewHeight`; it decides how the focused track is kept in view (TracksAreaFit). Not
    /// published.
    var areaHeight: Double = 0
}

/// A track to bring into view (Model/TrackFocus.swift): the mixer's strip row watches `serial`
/// with onReceive (it never redraws for it) and scrolls to `id`.
final class TrackRevealBox: ObservableObject {
    @Published private(set) var serial = 0
    private(set) var id: UUID? = nil
    func request(_ id: UUID) { self.id = id; serial &+= 1 }
}

/// The Tracks area's scroll rounded to pages (Model/Timeline.swift › ArrangePage). Published
/// only when the page changes, or on a zoom step.
final class ArrangePageBox: ObservableObject {
    @Published private(set) var value = ArrangePage(beats: 0, y: 0, pointsPerBeat: ZoomGrid.initialPointsPerBeat)
    func follow(beats: Double, y: Double, pointsPerBeat: Double) {
        let next = ArrangePage(beats: beats, y: y, pointsPerBeat: pointsPerBeat)
        if next != value { value = next }
    }
}

/// The playhead while it is being dragged (its head, its line or the ruler's bar numbers).
/// Only the playhead watches it (ScrubRule, Model/Timeline.swift).
final class PlayheadScrub: ObservableObject {
    @Published private(set) var dragging: Double? = nil
    private(set) var released: Double? = nil
    private(set) var releasedAt: TimeInterval = 0
    func move(to beat: Double) { if dragging != beat { dragging = beat } }
    func release() {
        guard let d = dragging else { return }
        released = d
        releasedAt = ProcessInfo.processInfo.systemUptime
        dragging = nil
    }
    func shown(engine: Double) -> Double {
        ScrubRule.shown(dragging: dragging, released: released, releasedAt: releasedAt,
                        now: ProcessInfo.processInfo.systemUptime, engine: engine)
    }
}

/// Flashback Capture: true while there is something to capture (the Capture key is red, else
/// grey). Only the Capture key watches it; `Session.refreshFlashback` sets it when it changes.
final class FlashbackLive: ObservableObject {
    @Published private(set) var ready = false
    func set(_ on: Bool) { if ready != on { ready = on } }
}

/// The cycle and the punch locators while a ruler drag runs. Only the rulers and the cycle's
/// locator lines watch this small box, so a drag step redraws those and nothing else: the lanes,
/// headers and regions are never rebuilt while a loop point moves (the band follows the finger
/// on every frame). The project gets the result once, as one undo step, when the drag ends.
final class LoopDragBox: ObservableObject {
    typealias Span = LocatorSpan
    /// Where the dragged locators land (on the snap): the engine, the locator lines and the
    /// release use these.
    @Published private(set) var cycle: Span? = nil
    @Published private(set) var punch: Span? = nil
    /// Where the bands are drawn while dragged: exactly under the finger (Model/CycleRuler.swift
    /// › Tape), so they glide like a measuring tape instead of hopping grid line to grid line.
    @Published private(set) var cycleShown: Span? = nil
    @Published private(set) var punchShown: Span? = nil

    func setCycle(_ s: Span?, shown: Span? = nil) {
        let v = s == nil ? nil : (shown ?? s)
        if s != cycle { cycle = s }
        if v != cycleShown { cycleShown = v }
    }
    func setPunch(_ s: Span?, shown: Span? = nil) {
        let v = s == nil ? nil : (shown ?? s)
        if s != punch { punch = s }
        if v != punchShown { punchShown = v }
    }
    /// The Song End marker while it is dragged (bars, on a bar line); nil = the project's.
    @Published private(set) var songEnd: Int? = nil
    func setSongEnd(_ bars: Int?) { if bars != songEnd { songEnd = bars } }
    /// The song's length as drawn: the dragged marker, else the project's.
    func shownSongEnd(_ projectBars: Int) -> Int { songEnd ?? projectBars }

    /// `t` with the live locators in place (Cycle on while the cycle is dragged).
    func applied(to t: TransportState) -> TransportState {
        var out = t
        if let c = cycle { out.loopStartBeats = c.start; out.loopEndBeats = c.end; out.loopEnabled = true }
        if let p = punch { out.punchInBeats = p.start; out.punchOutBeats = p.end; out.punchEnabled = true }
        return out
    }

    /// The cycle band as drawn: under the finger while dragged, else the project's.
    func shownCycle(_ t: TransportState) -> Span { cycleShown ?? Span(start: t.loopStartBeats, end: t.loopEndBeats) }
    /// The punch band as drawn: under the finger while dragged, else the project's.
    func shownPunch(_ t: TransportState) -> Span { punchShown ?? Span(start: t.punchInBeats, end: t.punchOutBeats) }
}

/// The take being recorded, drawn while it comes in (Model/LiveTake.swift). Only the growing
/// clip in the Tracks area, the armed audio tracks' mixer clip tiles and the piano roll's held
/// notes watch it; it publishes only while a take runs and only when something new came in
/// (at most 30 times a second, from the record loop, never from the audio thread).
final class LiveTakeBox: ObservableObject {
    /// Audio: the take's peaks, and the tracks it records onto.
    let wave = LiveTakeWave()
    private(set) var audioTracks: Set<UUID> = []
    /// MIDI: the track recording, where its clip starts, the keys held down.
    private(set) var midiTrack: UUID? = nil
    private(set) var midiStart: Double = 0
    private(set) var held: [LiveHeldNote] = []
    private var shownFrames = -1
    private var shownTake = -1

    /// An audio take began (its files are open).
    func beginAudio(startFrame: Int64, sampleRate: Double, tracks: Set<UUID>) {
        wave.begin(startFrame: startFrame, sampleRate: sampleRate)
        audioTracks = tracks
    }

    /// The audio take ended (its clip is in the song).
    func endAudio() {
        guard wave.active else { return }
        wave.end()
        audioTracks = []
        objectWillChange.send()
    }

    /// The MIDI take now: the track (nil = none), its clip's start and the keys held.
    func setMIDI(track: UUID?, start: Double, held: [LiveHeldNote]) {
        guard track != midiTrack || start != midiStart || held != self.held else { return }
        midiTrack = track; midiStart = start; self.held = held
        objectWillChange.send()
    }

    /// Record loop tick: redraw if more audio came in or a new take began.
    func tick() {
        guard wave.active, wave.frames != shownFrames || wave.take != shownTake else { return }
        shownFrames = wave.frames; shownTake = wave.take
        objectWillChange.send()
    }
}
