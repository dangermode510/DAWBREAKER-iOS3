// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AVFoundation
import Combine
import CoreGraphics
import Foundation
import UIKit

// MARK: - Session: the one place edits go through
//
// The UI never edits `Project` directly and never talks to the engine directly. It asks the
// session, which:
//   1. records the previous project for undo,
//   2. changes the project value,
//   3. tells the engine (a structural change -> new snapshot; a value change -> mailbox),
//   4. schedules an autosave,
//   5. updates the small observable boxes that views watch.
//
// Views watch SMALL objects (`ChannelLive`, `ParameterLive`, `history`), not the session's
// whole `project`, which only changes on structural edits (add/remove/reorder/rename).

final class Session: ObservableObject {
    let engine: AudioEngine
    let store: ProjectStore
    /// The PROJECTS page's tape deck (Model/TapeDeck.swift).
    lazy var tapeDeck = TapeDeck(session: self)
    let history = UndoHistory()

    /// The project value. Not published on its own: continuous moves (a fader drag) change
    /// it without redrawing anything but the control's own box. Structural edits bump
    /// `structureVersion`, which is what views that lay out tracks and racks watch.
    private(set) var project: Project
    @Published private(set) var structureVersion = 0
    @Published var selectedChannelID: UUID?
    /// The track whose rack drawer is open, or nil when the drawer is closed.
    @Published var openRackChannelID: UUID?
    /// Which section the drawer shows: green MIDI FX (above the instrument) or blue AUDIO FX.
    @Published var rackSection: PluginKind = .audioEffect
    /// Slots 1-4 or 5-8 shown as full faces in the drawer.
    @Published var rackBank = 0
    /// The left side, like Logic for iPad: Library / Browser (Y) or Inspector (I), plus the
    /// Fader / VU strip (V), slide out from the left. Together they never take more than `leftSideMaxFraction` of the width, so the Tracks
    /// area (the arrangement) always stays on screen.
    /// Library and Inspector share one spot on the left (user's call): opening one replaces
    /// the other. The Fader / VU strip opens beside whichever is showing.
    @Published var browserOpen = false { didSet { if browserOpen && inspectorOpen { inspectorOpen = false } } }
    @Published var inspectorOpen = false { didSet { if inspectorOpen && browserOpen { browserOpen = false } } }
    static let leftSideMaxFraction = 0.45
    enum LeftPanel { case browser, inspector }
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
    func leftWidths(total: CGFloat) -> (browser: CGFloat, inspector: CGFloat, fader: CGFloat) {
        let fader: CGFloat = faderDockOpen ? 64 : 0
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

    // MARK: Shared borders (Logic-style docking)
    //
    // The lower docks stack under the Tracks area in a fixed order. Each drag bar is the border
    // between a dock and whatever is directly above it: dragging it trades height between the
    // two (one grows exactly as much as the other shrinks). Above the first open dock is the
    // Tracks area, which simply takes whatever is left.

    enum Dock: CaseIterable { case editor, plugins, mixer }
    static let dockMinimum = 120.0

    /// The window whose grabber made it full screen (Logic): it fills the space under the top
    /// bar; every other window keeps its open/closed state and size, and comes back as it was
    /// when the grabber is tapped again.
    @Published var maximizedDock: Dock? = nil

    /// The full-screen window, only while it is still open.
    var fullScreenDock: Dock? {
        guard let d = maximizedDock, openDocks.contains(d) else { return nil }
        return d
    }

    // MARK: Quick Track (B)

    /// Sends › an aux: Quick Track shows that aux's channel (its send from the track on the
    /// left, its Audio FX on the right) with ‹ back to the track. nil = the track itself.
    @Published var quickAuxID: UUID? = nil

    /// Copy / Paste on a plug-in or send (Model/FXClipboard.swift): what was copied last.
    /// Audio FX paste only into Audio FX, MIDI FX only into MIDI FX, a send only onto a send.
    @Published var fxClipboard: FXClipboard? = nil
    /// Mixer strip menu › Copy Channel Strip Setting (Model/ChannelStripActions.swift).
    @Published var stripClipboard: ChannelStripSetting? = nil
    /// Bumped when a patch is saved or deleted, so Load Patch lists refresh.
    @Published var patchListVersion = 0

    /// Recently picked plug-ins per kind (the RECENT list at the top of each + menu), newest first.
    @Published private(set) var recentPlugins: [PluginKind: [PluginSource]] = Session.loadRecents()
    static let recentLimit = 5
    private static let recentsKey = "quicktrack.recents"

    func noteRecent(_ source: PluginSource, kind: PluginKind) {
        var list = recentPlugins[kind] ?? []
        list.removeAll { $0 == source }
        list.insert(source, at: 0)
        recentPlugins[kind] = Array(list.prefix(Self.recentLimit))
        var store: [String: [PluginSource]] = [:]
        for (k, v) in recentPlugins { store[k.rawValue] = v }
        if let data = try? JSONEncoder().encode(store) { UserDefaults.standard.set(data, forKey: Self.recentsKey) }
    }

    private static func loadRecents() -> [PluginKind: [PluginSource]] {
        guard let data = UserDefaults.standard.data(forKey: recentsKey),
              let store = try? JSONDecoder().decode([String: [PluginSource]].self, from: data) else { return [:] }
        var out: [PluginKind: [PluginSource]] = [:]
        for (k, v) in store { if let kind = PluginKind(rawValue: k) { out[kind] = v } }
        return out
    }

    /// Send slot `slot` (nil = a new slot at the end) feeds aux `bus`. Moving a slot to another
    /// aux carries its level across.
    func assignSend(_ channelID: UUID, slot: Int?, toBus bus: Int) {
        guard bus >= 0, bus < project.buses.count, let t = project.track(channelID) else { return }
        if t.sendSlots.contains(bus) && slot.map({ t.sendSlots.indices.contains($0) && t.sendSlots[$0] == bus }) != true {
            flash("\(project.buses[bus].name) ALREADY HAS A SEND FROM \(t.name)"); return
        }
        let oldBus = slot.flatMap { t.sendSlots.indices.contains($0) ? t.sendSlots[$0] : nil }
        let level = oldBus.map { t.sendLevels.indices.contains($0) ? t.sendLevels[$0] : 0 } ?? 0.7
        edit("Send to \(project.buses[bus].name)") { p in
            p.update(channelID) { t in
                if let slot, t.sendSlots.indices.contains(slot) { t.sendSlots[slot] = bus } else { t.sendSlots.append(bus) }
                while t.sendLevels.count <= bus { t.sendLevels.append(0) }
                if let oldBus, oldBus != bus, t.sendLevels.indices.contains(oldBus) { t.sendLevels[oldBus] = 0 }
                t.sendLevels[bus] = level
            }
        }
        live(channelID).update(from: project.track(channelID)!)
    }

    /// Sends › Create New Bus: a new aux, fed by this slot, and Quick Track shows the aux.
    func sendToNewBus(_ channelID: UUID, slot: Int?) {
        guard let bus = addSendBus(name: "AUX \(project.buses.count + 1)") else { return }
        assignSend(channelID, slot: slot, toBus: bus)
        quickAuxID = project.buses[bus].id
    }

    /// Sends › Remove Send: the slot goes and its level drops to zero.
    func removeSend(_ channelID: UUID, slot: Int) {
        guard let t = project.track(channelID), t.sendSlots.indices.contains(slot) else { return }
        let bus = t.sendSlots[slot]
        edit("Remove send") { p in
            p.update(channelID) { t in
                t.sendSlots.remove(at: slot)
                if t.sendLevels.indices.contains(bus) { t.sendLevels[bus] = 0 }
            }
        }
        if let b = project.buses.indices.contains(bus) ? project.buses[bus].id : nil, quickAuxID == b { quickAuxID = nil }
        live(channelID).update(from: project.track(channelID)!)
    }

    /// A pick from a Quick Track + menu (or Replace…): instrument, MIDI FX or Audio FX.
    func quickAdd(_ source: PluginSource, kind: PluginKind, channelID: UUID) {
        switch kind {
        case .instrument:
            setInstrument(source, channelID: channelID)
        case .midiEffect:
            if loadMidiEffect(source, channelID: channelID, into: nil) == .full { flash("MIDI FX IS FULL (8/8)"); return }
        case .audioEffect:
            if loadEffect(source, channelID: channelID, into: nil) == .full { flash("AUDIO FX IS FULL (8/8)"); return }
        }
        noteRecent(source, kind: kind)
    }

    /// The Efx Rack (500 series) for a channel: docks in the Plug-ins window at the bottom
    /// (no floating window), in Quick Track's place; ✕ brings Quick Track back.
    func openEfxRack(_ channelID: UUID) {
        openRack(channelID, section: .audioEffect)
    }

    /// Output › Mastering: the master's MASTER module (glue, width, air, limiter) in its Efx
    /// Rack; added the first time, then opened.
    func openMastering() {
        let masterID = project.master.id
        if let existing = project.master.rack.efxLoaded.first(where: { $0.source.internalTypeID == "danger.master" }) {
            openPluginWindow(existing.instanceID); return
        }
        if loadEffect(typeID: "danger.master", channelID: masterID, into: nil) == .full { flash("STEREO OUT EFX RACK IS FULL (8/8)"); return }
        if let added = project.master.rack.efxLoaded.first(where: { $0.source.internalTypeID == "danger.master" }) {
            openPluginWindow(added.instanceID)
        }
    }

    /// Opening another window while one is full screen brings the layout back (Logic).
    private func exitFullScreenForNewWindow() { if maximizedDock != nil { maximizedDock = nil } }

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
            case .window: return pluginWindowHeight
            }
        case .mixer: return mixerHeight
        }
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
            case .window: pluginWindowHeight = v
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

    // MARK: Logic-style sizes (measured from Logic Pro for iPad on a 13-inch iPad)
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

    /// The border between Library and Inspector trades width between them; the border next to
    /// the Tracks area just sets that panel's width (the Tracks area takes the rest).
    func dragLibraryBorder(dx: Double, total: CGFloat) {
        let w = leftWidths(total: total)
        if inspectorOpen {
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
    /// B: the plug-in area (track quick access) at the bottom.
    func togglePluginArea() { pluginAreaOpen.toggle() }
    /// Open AUv3 windows, by instance ID (V hides them all).
    @Published var openPluginWindows: [UUID] = []
    /// Short status line for shortcuts that reach features not built yet.
    @Published var transientMessage: String? = nil
    /// The Editors pane (E): the Piano Roll Editor for the selected MIDI track.
    @Published var editorOpen = false { didSet { if editorOpen && !oldValue { exitFullScreenForNewWindow() } } }
    /// The Mixer in the bottom pane of the Tracks Area (X toggles).
    @Published var mixerPaneOpen = false { didSet { if mixerPaneOpen && !oldValue { exitFullScreenForNewWindow() } } }
    /// The inspector strip + plug-in area in the bottom pane (shown when neither mixer nor editor is).
    /// The plug-in area (MIDI FX | instrument | Audio FX cards) at the bottom when no editor, mixer or play surface is open.
    @Published var pluginAreaOpen = false {
        didSet {
            if pluginAreaOpen && !oldValue { exitFullScreenForNewWindow() }
            // Hiding the Plug-ins window hides the Efx Rack docked in it too, so no RACK key
            // stays lit for a rack nobody can see.
            // A floating rack is its own window: hiding the dock leaves it open.
            if !pluginAreaOpen && oldValue && openRackChannelID != nil && !rackFloating { openRackChannelID = nil; rackOpenedPluginArea = false }
        }
    }
    /// Plug-ins dock tab: 0 Track (chain), 1 Sends, 2 Output.
    @Published var pluginTab = 0
    /// The narrow selected-channel Fader dock (independent of Browser / Inspector).
    @Published var faderDockOpen = false
    /// COUNT IN: clicks before the take's first beat. Saved with the project
    /// (Settings › Project › Recording › Count-in: None, 1–4 bars or 1/4 … 16/4); the COUNT IN
    /// key turns it off and back on to the last length used.
    var countIn: CountIn { project.settings.countIn }
    private var lastCountIn = CountIn(bars: 1, beats: 0)
    var countInOn: Bool {
        get { !countIn.isNone }
        set { setCountIn(newValue ? lastCountIn : .none) }
    }
    func setCountIn(_ c: CountIn) {
        if !c.isNone { lastCountIn = c }
        updateSettings { $0.countIn = c }
    }
    /// Meter point for every channel meter (PRE / POST fader), remembered between launches.
    @Published var meterPoint: MeterPoint = MeterSettings.point {
        didSet { MeterSettings.point = meterPoint; flash("METERS \(meterPoint.rawValue)-FADER") }
    }
    /// Play Surfaces: the on-screen keyboard pane (P). Shares the bottom pane with the editor and mixer.
    @Published var playSurfaceOpen = false
    /// Tracks whose editor (E) shows the Step Sequencer instead of the Piano Roll. The step
    /// sequencer is BreakBoss's own — it is an instrument's editor, not a page of the DAW.
    @Published var stepSequencerTracks: Set<UUID> = []
    /// The Step Sequencer's view choices (rows, step size, lane, tool), per track; its notes live
    /// in the regions (Model/StepSequencer.swift, Model/StepSequencerSession.swift).
    let stepSeq = StepSequencerUIState()
    /// Set after a drum instrument lands on a track: the shell asks "Open Step Sequencer / Open BreakBoss".
    @Published var instrumentChoice: UUID? = nil
    /// A sound dropped on the track headers: Sample to Keyboard / Add to BreakBoss / Cancel (Model/HeaderDrop.swift).
    @Published var sampleDropChoice: SampleDropChoice? = nil
    /// Tracks Area view: horizontal zoom (points per beat) and scroll (beats), vertical scroll (points).
    @Published var pointsPerBeat: Double = 24
    /// Snap (FL-style list, Model/Snap.swift): arrangement, and the piano roll's own (Main = follow
    /// the arrangement).
    @Published var arrangeSnap: SnapValue = .line
    /// Stereo Out shown as a track at the bottom of the Tracks area (+ menu).
    @Published var showMasterTrack = false
    @Published var editorSnap: SnapValue = .main
    /// The Tracks area's scroll (time and tracks). Not on the session itself: a scroll changes
    /// it every frame, and every view that watches the session (the mixer's strips, the top bar,
    /// the inspector, the racks) would redraw with it. Only the Tracks area watches this box.
    let arrangeScroll = ArrangeScroll()
    var scrollBeats: Double {
        get { arrangeScroll.beats }
        set { if newValue != arrangeScroll.beats { arrangeScroll.beats = newValue } }
    }
    /// Follow Playhead (Logic's Catch): while playing, the Tracks area / piano roll page along
    /// so the playhead stays in view. Scrolling by hand while playing only pauses it: the view
    /// catches the playhead again a moment after the fingers stop (`FollowPause`), so the
    /// playhead never runs off and stays gone (Tyrone). The FOLLOW keys still switch it off.
    @Published var followArrange = true
    @Published var followRoll = true
    let arrangeFollowPause = FollowPause()
    let rollFollowPause = FollowPause()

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
    @Published var selectedRegionID: UUID? = nil {
        didSet {
            // Picking one region (or none) ends a Select All; Select All keeps its set.
            if let id = selectedRegionID { if !selectedRegionIDs.contains(id) { selectedRegionIDs = [] } }
            else if !selectedRegionIDs.isEmpty { selectedRegionIDs = [] }
            // A region picked: the automation points' selection ends (Delete acts on the region).
            if selectedRegionID != nil, !selectedAutomationPoints.isEmpty { selectedAutomationPoints = [] }
        }
    }
    /// The beat under the pointer in the Tracks area, for the right-click menu's Create … Region.
    /// Not published: nothing redraws from it.
    var arrangeMenuBeat: Double? = nil
    /// Regions picked together (Select All, Select All Inside Cycle); empty = just `selectedRegionID`.
    @Published var selectedRegionIDs: Set<UUID> = []
    /// Tracks picked together (Shift-tap on track headers, Model/TrackSelection.swift); empty =
    /// just `selectedChannelID`. When not empty it always holds `selectedChannelID`.
    @Published var selectedTrackIDs: Set<UUID> = []
    /// Where a Shift-tap range on the track headers starts: the last header tapped plainly.
    var trackSelectionAnchor: UUID? = nil
    /// Show Patches: the Browser page to open (read once by the Browser panel, then cleared).
    @Published var browserRequestedPage: String? = nil
    /// The audio editor's own state (tool, selection, zoom, clipboard): Model/AudioEditing.swift.
    let audioEditor = AudioEditorModel()
    /// Clips being analysed or time-stretched by the region menu (Model/ClipAnalysis.swift).
    @Published var analyzingClipIDs: Set<UUID> = []
    /// Region menu › Audio jobs in progress, by region: "STEMS 35 %" (Model/AudioExtraction.swift).
    @Published var regionJobStatus: [UUID: String] = [:]
    /// How far each of those region jobs is, 0 … 1 (drawn as the bar on the clip).
    @Published var regionJobFraction: [UUID: Double] = [:]
    /// Region menu analysis running on a clip (Tempo Detect, Pitch Detection, Key Detect,
    /// Match Track Tempo…): its name and how far it is (UI/ClipProgressBar.swift).
    @Published var clipJobs: [UUID: ClipJob] = [:]
    /// Follow Tempo stretches rendering, by clip: how far (0 … 1). Model/FlexTimeEdits.swift.
    @Published var flexProgress: [UUID: Double] = [:]
    /// Live pitch / note / tempo of the incoming audio (Engine/LiveInputAnalyzer.swift).
    lazy var liveAnalyzer = LiveInputAnalyzer(engine: engine)
    /// The Tracks toolbar's mode. Loop / Split / Text hand the pointer back from a pie tool, so
    /// the toolbar and the pie never fight over what a click does.
    @Published var trackTool: TrackTool = .pointer { didSet { if trackTool != .pointer, tracksTool != .pointer { tracksTool = .pointer } } }
    /// Workspace panel sizes (points), dragged by their grabbers.
    @Published var bottomPaneHeight: Double = 420
    // Every dock has its own height (drag its bar; double-tap the bar to close it). Several docks
    // can be open at once; the Tracks area keeps whatever height is left (never below 120 pt).
    @Published var editorHeight: Double = 564
    @Published var pluginHeight: Double = 216
    /// Height of the Plug-ins dock while a plug-in's own window is showing in it.
    @Published var pluginWindowHeight: Double = 564
    @Published var playHeight: Double = 364
    @Published var mixerHeight: Double = 564
    /// Height of the Plug-ins dock while the Efx Rack is docked in it (drag its bar).
    @Published var rackDockHeight: Double = 564
    @Published var browserWidth: Double = 300
    @Published var inspectorWidth: Double = 260
    /// Track header column width on the Tracks Area (drag the divider: narrow = number, name, icon only).
    @Published var headerWidth: Double = Session.headerExpandedWidth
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
    /// Inspector: the channel strip / fader section (V).
    @Published var inspectorFaderOpen = false
    @Published private(set) var metronomeOn = false
    let plugins = PluginRegistry()
    /// Each new plug-in scan gives MISSING / FAILED AUv3 slots another try.
    private var scanWatch: AnyCancellable?
    /// Record arm (R): live notes on the selected MIDI track are written into a region while playing.
    @Published private(set) var recordArmed = false
    /// Any track armed (MIDI via R, or an audio track).
    var isArmed: Bool { recordArmed || project.tracks.contains { $0.recordArmed } }
    private var recordTimer: Timer?
    /// Notes held while recording: pitch → (song beat, velocity).
    private var openRecordNotes: [Int: (Double, Int)] = [:]
    private var recordRegionID: UUID?
    /// Where the take started (beats), the latest note start written, and the notes written in
    /// this pass (Replace keeps them; a new cycle pass starts a fresh set).
    private var takeStartBeat: Double = 0
    private var lastRecordedBeat: Double = -Double.infinity
    private var passNoteIDs = Set<UUID>()
    /// Piano roll selection (note IDs) in the selected region.
    @Published var selectedNoteIDs: Set<UUID> = []
    /// The velocity window: one value shared by the piano roll's VEL, the Play Surface's VEL and
    /// the typing keyboard (C / V no longer change it).
    @Published var noteVelocity = 100
    /// The piano roll's velocity lane (CPTP-style), under the notes.
    @Published var velocityLaneOpen = true

    /// The velocity lane: notes whose start is within `tolerance` beats of `atContentBeat` (region
    /// content beats) get `value`. Only the selected notes if any are selected and one is there.
    func setVelocities(regionID: UUID, trackID: UUID, nearContentBeat b: Double, tolerance: Double, value: Int, commit: Bool) {
        let v = max(1, min(127, value))
        let sel = selectedNoteIDs
        updateNotes(regionID: regionID, trackID: trackID, commit: commit) { notes in
            let near = notes.indices.filter { abs(notes[$0].startBeats - b) <= tolerance }
            let pick = near.contains { sel.contains(notes[$0].id) } ? near.filter { sel.contains(notes[$0].id) } : near
            for i in pick { notes[i].velocity = v }
        }
    }

    /// Logic's group velocity edit (the lane, Velocity…): every note in `origin` (id → its velocity
    /// when the edit started) moves by `delta`, held inside 1…127, so the notes keep their
    /// differences. Live while dragging; one undo step on commit.
    func offsetVelocities(regionID: UUID, trackID: UUID, from origin: [UUID: Int], by delta: Int, commit: Bool) {
        updateNotes(regionID: regionID, trackID: trackID, commit: commit) { notes in
            for i in notes.indices { if let v = origin[notes[i].id] { notes[i].velocity = RollGeometry.offsetVelocity(v, by: delta) } }
        }
        showReadout(trackID, "Velocity", delta >= 0 ? "+\(delta)" : "\(delta)")
    }

    /// Ramp: every note starting between `a` and `b` (content beats) gets a velocity on the
    /// straight line from `va` to `vb` (only the selected ones if a selection is in that span).
    func rampVelocities(regionID: UUID, trackID: UUID, from a: Double, _ va: Int, to b: Double, _ vb: Int) {
        let lo = min(a, b), hi = max(a, b)
        let sel = selectedNoteIDs
        updateNotes(regionID: regionID, trackID: trackID, commit: false) { notes in
            var span = notes.indices.filter { notes[$0].startBeats >= lo - 1e-9 && notes[$0].startBeats <= hi + 1e-9 }
            if span.contains(where: { sel.contains(notes[$0].id) }) { span = span.filter { sel.contains(notes[$0].id) } }
            for i in span {
                let t = hi > lo ? (notes[i].startBeats - a) / (b - a) : 0
                notes[i].velocity = max(1, min(127, Int((Double(va) + (Double(vb) - Double(va)) * t).rounded())))
            }
        }
        updateNotes(regionID: regionID, trackID: trackID, commit: true) { _ in }
    }
    /// Musical typing inside the editor. Off by default so E / X / B / P and the other view keys
    /// keep opening and closing windows; turn TYPING on in the piano roll header to play notes.
    @Published var editorTypingOn = false
    @Published var ghostNotesOn = true
    @Published var editorPointsPerBeat: Double = 48
    @Published var editorRowHeight: Double = 16
    /// Copied notes (Cmd-C), relative to the earliest one.
    private var noteClipboard: [MidiNote] = []
    @Published private(set) var recoveryOffer: Project?
    @Published private(set) var lastSaveError: String?

    private var channelLives: [UUID: ChannelLive] = [:]
    private var parameterLives: [ParameterKey: ParameterLive] = [:]
    private var gestureBefore: Project?

    init(engine: AudioEngine, store: ProjectStore) {
        self.engine = engine
        self.store = store
        project = Project.new()
        if let recovery = store.newestAutosave() {
            recoveryOffer = recovery.project
        }
        selectedChannelID = project.tracks.first?.id
        engine.pluginRegistry = plugins
        engine.audioFolder = store.audioFolder
        engine.pluginStateChanged = { [weak self] in
            guard let self else { return }
            // A plug-in finished loading (or the sample rate changed): rebuild the graph so
            // latency and faces are right. Not an edit, so no undo entry.
            self.engine.apply(self.project)
            self.structureVersion += 1
        }
        engine.pluginParameterReadout = { [weak self] instance, name, value in
            self?.readoutForPluginFace(instance: instance, name: name, value: value)
        }
        // Follow Tempo: a stretch finished rendering; play it (no undo step) and redraw its waveform.
        engine.flex.onReady = { [weak self] in
            guard let self, !self.engine.offlineRenderActive else { return }
            self.engine.apply(self.project)
            self.structureVersion += 1
        }
        engine.flex.onProgress = { [weak self] clipID, fraction in
            guard let self else { return }
            if let fraction { self.flexProgress[clipID] = fraction } else { self.flexProgress[clipID] = nil }
        }
        engine.stockStateEdited = { [weak self] instance, data, phase, label, changes in
            self?.stockStateEdited(instance: instance, data: data, phase: phase, label: label, changes: changes)
        }
        engine.apply(project)
        scanWatch = plugins.$lastScan.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in
            self?.engine.retryUnavailablePlugins()
        }
        rebuildLives()
        pushMIDITarget()
        wireSettings()
        // A modifier released while the app was in the background never reports its key-up.
        modifierReset = NotificationCenter.default.addObserver(forName: Notification.Name("UIApplicationWillResignActiveNotification"),
                                                               object: nil, queue: .main) { [weak self] _ in
            self?.setCmdHeld(false); self?.optionHeld = false; self?.shiftHeld = false
        }
    }
    private var modifierReset: NSObjectProtocol?
    private var backgroundWatch: NSObjectProtocol?
    private var foregroundWatch: NSObjectProtocol?
    private var routeWatch: NSObjectProtocol?
    /// Move Track Automation with Regions = Ask: the question shown after a region move
    /// (Model/AutomationFollow.swift).
    @Published var automationMoveOffer: AutomationMoveOffer? = nil

    /// MIDI from keyboards goes to the armed track if there is one, else the selected track.
    private func pushMIDITarget() {
        let armed = project.tracks.first { $0.recordArmed && $0.instrument != nil }?.id
        let target = armed ?? selectedChannelID
        engine.post(.midiTarget(target))
        // Articulation remote keys follow the track the MIDI goes to (Per Track settings).
        engine.midiInput.setArticulationRemote(AppSettings.shared.remote(for: target.flatMap { project.track($0) }))
    }

    // MARK: Settings (Model/Settings.swift; the window is UI/SettingsWindow.swift)

    /// Changes Settings › Project. Saved with the project, not an undo step; the engine,
    /// metronome, tuning and MIDI clock follow at once.
    func updateSettings(_ change: (inout ProjectSettings) -> Void) {
        var s = project.settings
        change(&s)
        guard s != project.settings else { return }
        project.settings = s
        settingsVersion += 1
        store.scheduleAutosave(project)
        applySettingsToEngine()
        if !s.onlyLoadNeededPlugins, !engine.deferredPluginTracks.isEmpty {
            engine.deferredPluginTracks = []
            engine.apply(project)
            structureVersion += 1
        }
    }

    /// A track's own articulation-switch settings (Settings › App › MIDI › Articulation
    /// Switches, the Per Track rows). Saved with the project, not an undo step.
    func updateArticulation(_ trackID: UUID, _ change: (inout TrackArticulation) -> Void) {
        guard let t = project.track(trackID) else { return }
        var a = t.articulation ?? TrackArticulation()
        change(&a)
        guard a != t.articulation else { return }
        project.update(trackID) { $0.articulation = a }
        store.scheduleAutosave(project)
        engine.apply(project)
        structureVersion += 1
        settingsVersion += 1
        pushMIDITarget()
    }

    /// A remote key was pressed: the track the MIDI goes to switches to that articulation (the
    /// engine sends the key to its instrument now and again whenever playback starts).
    func pickArticulation(_ note: Int) {
        let armed = project.tracks.first { $0.recordArmed && $0.instrument != nil }?.id
        guard let id = armed ?? selectedChannelID, project.track(id) != nil else { return }
        updateArticulation(id) { $0.currentKey = note }
        showReadout(nil, "Articulation", AudioAnalysis.noteName(note))
    }

    /// The project settings the engine was last given (with the bits of the project they use).
    private struct AppliedSettings: Equatable {
        var settings: ProjectSettings
        var beatsPerBar: Int
        var root: Int
    }

    /// Main thread. Hands the project settings to the engine when they (or the time signature
    /// or key they depend on) changed.
    func applySettingsToEngine(force: Bool = false) {
        let s = project.settings
        let bpb = project.timeSignature.beatsPerBar
        let stamp = AppliedSettings(settings: s, beatsPerBar: bpb, root: project.key.root)
        guard force || stamp != appliedSettings else { return }
        let old = appliedSettings?.settings
        appliedSettings = stamp
        engine.setSampleRate(s.sampleRate.hz)
        engine.setMetronomeConfig(MetronomeConfig.make(s.metronome, beatsPerBar: bpb))
        Tuning.apply(s.tuning, root: project.key.root)
        engine.midiClock.configure(s.clockDestinations, mode: s.clockMode, startBeat: s.clockStart.beats(beatsPerBar: bpb),
                                   pdcSeconds: AVAudioSession.sharedInstance().outputLatency)
        engine.clockFollower.active = s.syncMode == .midiClock
        if let old, old.syncMode != s.syncMode {
            flash(s.syncMode == .midiClock ? "FOLLOWING EXTERNAL MIDI CLOCK" : "INTERNAL CLOCK")
        }
    }
    private var appliedSettings: AppliedSettings? = nil

    /// Main thread. After an App Settings value is written: the engine, MIDI input and the
    /// Tracks area pick it up. `devices` (the Audio › Devices rows) also asks the audio session
    /// for the input, microphone and gain again; other settings leave the route alone.
    func appSettingsChanged(devices: Bool = false) {
        let app = AppSettings.shared
        engine.softwareMonitoring = app.softwareMonitoring
        if devices {
            AudioDevices.applyInput(autoselect: app.autoselectAudioDevices, uid: app.preferredInputUID)
            if !app.microphoneOrientation.isEmpty { AudioDevices.applyMicrophone(app.microphoneOrientation) }
            applyInputGain()
        }
        engine.midiInput.setDisabledSources(app.disabledMIDIInputs)
        pushMIDITarget()
        engine.apply(project)
        settingsVersion += 1
        structureVersion += 1
    }

    /// Settings › App › Audio › Input Gain: the interface's own gain when it has one, else the
    /// engine scales the input.
    func applyInputGain() {
        let g = AppSettings.shared.inputGain
        engine.softwareInputGain = AudioDevices.applyInputGain(g) ? 1 : Float(g)
    }

    /// External MIDI Clock: the project tempo follows the incoming clock (not an undo step, like
    /// a tempo that is played rather than edited).
    private func followExternalTempo(_ bpm: Double) {
        let t = (min(max(bpm, Self.tempoRange.lowerBound), Self.tempoRange.upperBound) * 100).rounded() / 100
        guard abs(t - project.tempo) >= 0.1 else { return }
        project.tempo = t
        engine.apply(project)
        structureVersion += 1
        store.scheduleAutosave(project)
    }

    /// Bumped by every settings change (the settings window and the Tracks area redraw).
    @Published private(set) var settingsVersion = 0

    /// Only load plug-ins needed for project playback: on open, tracks with nothing to play
    /// (no unmuted regions, not armed) and frozen tracks wait to load their plug-ins until
    /// they are selected, armed or given a region.
    private func deferPlugins(for p: Project) {
        guard p.settings.onlyLoadNeededPlugins else { engine.deferredPluginTracks = []; return }
        let first = p.tracks.first?.id
        engine.deferredPluginTracks = Set(p.tracks.filter { t in
            guard t.kind == .audio || t.kind == .midi, t.id != first else { return false }
            if t.frozenClipID != nil { return true }
            return !t.recordArmed && !t.regions.contains { !$0.muted }
        }.map(\.id))
    }

    /// Loads a deferred track's plug-ins (it was selected, armed or given a region).
    func loadDeferredPlugins(_ trackID: UUID) {
        guard engine.deferredPluginTracks.contains(trackID) else { return }
        if let t = project.track(trackID), t.frozenClipID != nil, !t.recordArmed, selectedChannelID != trackID { return }
        engine.deferredPluginTracks.remove(trackID)
        engine.apply(project)
        structureVersion += 1
    }

    /// Settings › Project › Synchronization: the transport follows external MIDI clock; App
    /// Settings › General › Run in Background.
    private func wireSettings() {
        let f = engine.clockFollower
        f.onStart = { [weak self] in
            guard let self, self.project.settings.syncMode == .midiClock else { return }
            self.engine.post(.locate(beats: 0)); self.play()
        }
        f.onContinue = { [weak self] in
            guard let self, self.project.settings.syncMode == .midiClock else { return }
            self.play()
        }
        f.onStop = { [weak self] in
            guard let self, self.project.settings.syncMode == .midiClock else { return }
            self.stop()
        }
        f.onSongPosition = { [weak self] sixteenths in
            guard let self, self.project.settings.syncMode == .midiClock else { return }
            self.engine.post(.locate(beats: Double(sixteenths) / 4))
        }
        f.onTempo = { [weak self] bpm in
            guard let self, self.project.settings.syncMode == .midiClock else { return }
            self.followExternalTempo(bpm)
        }
        engine.midiInput.onArticulationKey = { [weak self] note in self?.pickArticulation(note) }
        backgroundWatch = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification,
                                                                 object: nil, queue: .main) { [weak self] _ in
            guard let self, !AppSettings.shared.runInBackground, !self.takeInProgress else { return }
            self.engine.suspendForBackground()
        }
        foregroundWatch = NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification,
                                                                 object: nil, queue: .main) { [weak self] _ in
            self?.engine.resumeFromBackground()
        }
        routeWatch = NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification,
                                                            object: nil, queue: .main) { [weak self] _ in
            // Autoselect off: the picked input is asked for again when devices come and go.
            guard let self else { return }
            let app = AppSettings.shared
            if !app.autoselectAudioDevices { AudioDevices.applyInput(autoselect: false, uid: app.preferredInputUID) }
            self.settingsVersion += 1
        }
        applySettingsToEngine(force: true)
        appSettingsChanged(devices: true)
    }

    // MARK: Observable boxes

    func live(_ channelID: UUID) -> ChannelLive {
        if let l = channelLives[channelID] { return l }
        let l = ChannelLive(track: project.track(channelID) ?? Track(name: "?", kind: .audio))
        channelLives[channelID] = l
        return l
    }

    func live(instance: UUID, parameter: ParameterID) -> ParameterLive {
        let key = ParameterKey(instance: instance, parameter: parameter)
        if let l = parameterLives[key] { return l }
        let l = ParameterLive(value: currentParameterValue(instance: instance, parameter: parameter))
        parameterLives[key] = l
        return l
    }

    private func currentParameterValue(instance: UUID, parameter: ParameterID) -> Double {
        for c in project.allChannels {
            if let found = c.rack.slot(withInstance: instance) {
                let slot = found.slot
                if let spec = slot.descriptor?.spec(parameter) { return slot.parameters.value(for: spec) }
                return slot.parameters[parameter] ?? 0
            }
            if let found = c.midiRack.slot(withInstance: instance) {
                let slot = found.slot
                if let spec = slot.midiDescriptor?.spec(parameter) { return slot.parameters.value(for: spec) }
                return slot.parameters[parameter] ?? 0
            }
            if c.id == instance, let spec = DeskModule.descriptor.spec(parameter) ?? ConsoleEStock.channelSpec(parameter) {
                return c.console[parameter] ?? spec.defaultValue
            }
        }
        return 0
    }

    // MARK: Live notes, recording, note editing (the DAW's own piano roll)

    /// A note from the typing keyboard or the Play Surface: into the MIDI input ring, so it
    /// reaches the target track exactly like a MIDI keyboard (Scale Lock, recording, MIDI FX).
    func liveNoteOn(_ pitch: Int, velocity: Int = 100) {
        engine.midiInput.push(status: 0x90, data1: UInt8(max(0, min(127, pitch))), data2: UInt8(max(1, min(127, velocity))))
    }
    func liveNoteOff(_ pitch: Int) {
        engine.midiInput.push(status: 0x80, data1: UInt8(max(0, min(127, pitch))), data2: 0)
    }
    func liveAllNotesOff() { engine.midiInput.push(status: 0xB0, data1: 123, data2: 0) }

    /// The whole-app key: root, scale and Scale Lock (LCD, piano roll, Play Surface).
    /// Map to Whites / Reject Out are Scale Lock's options: switching one on switches Scale
    /// Lock on too, so the box never shows an option ticked that is doing nothing.
    func setKey(root: Int? = nil, scaleID: String? = nil, scaleLock: Bool? = nil,
                mapToWhites: Bool? = nil, rejectOut: Bool? = nil) {
        edit("Key") { p in
            if let root { p.key.root = max(0, min(11, root)) }
            if let scaleID { p.key.scaleID = scaleID; p.key.minor = scaleID.contains("minor") }
            if let scaleLock { p.key.scaleLock = scaleLock }
            if let mapToWhites { p.key.mapToWhites = mapToWhites; if mapToWhites { p.key.scaleLock = true } }
            if let rejectOut { p.key.rejectOut = rejectOut; if rejectOut { p.key.scaleLock = true } }
        }
        if let mapToWhites { showReadout(nil, "Map to Whites", mapToWhites ? "ON" : "OFF") }
        else if let rejectOut { showReadout(nil, "Reject Out", rejectOut ? "ON" : "OFF") }
        else if let scaleLock, root == nil, scaleID == nil { showReadout(nil, "Scale Lock", scaleLock ? "ON" : "OFF") }
        else { showReadout(nil, "Key", project.key.label) }
    }

    private func prunePlayers() {
        engine.prunePlayers(keeping: Set(project.tracks.filter { $0.kind == .midi }.map(\.id)))
    }

    /// R: arm / disarm recording on the selected MIDI track. Notes are captured while the
    /// transport plays; audio-track recording arrives in Milestone 4.
    func toggleRecord() {
        guard let id = selectedChannelID, let t = project.track(id) else { flash("SELECT A TRACK TO RECORD"); return }
        guard t.kind == .midi || t.kind == .audio else { flash("SELECT A MIDI OR AUDIO TRACK"); return }
        if t.kind == .audio {
            // Audio: arm the track (asks for the microphone the first time), monitor through its rack.
            let arming = !t.recordArmed
            if arming && !engine.inputEnabled {
                engine.enableInput { [weak self] ok in
                    guard let self else { return }
                    if ok { self.setArm(id, true); self.startRecordLoop(); self.flash("\(t.name): RECORD ARMED — INPUT LIVE") }
                    else { self.flash("MICROPHONE ACCESS DENIED — ALLOW IT IN SETTINGS") }
                }
                return
            }
            setArm(id, arming)
            if arming { startRecordLoop() } else { stopRecordLoopIfIdle() }
            flash(arming ? "\(t.name): ARMED — INPUT LIVE, PRESS RECORD" : "\(t.name): RECORD OFF")
            return
        }
        recordArmed.toggle()
        if recordArmed {
            recordRegionID = nil
            openRecordNotes.removeAll()
            startRecordLoop()
        } else {
            drainRecording()
            closeOpenRecordNotes(atBeat: nil)
            stopRecordLoopIfIdle()
        }
        flash(recordArmed ? "\(t.name): ARMED — PRESS RECORD" : "\(t.name): RECORD OFF")
    }

    /// Arming only prepares a track (input live, monitoring through its rack); the Record
    /// button starts the take.
    private func setArm(_ trackID: UUID, _ on: Bool) {
        edit(on ? "Arm" : "Disarm") { $0.update(trackID) { $0.recordArmed = on } }
    }

    private func startRecordLoop() {
        guard recordTimer == nil else { return }
        recordTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            self?.drainRecording()
            self?.drainAudioRecording()
        }
    }

    private func stopRecordLoopIfIdle() {
        let anyArmed = project.tracks.contains { $0.recordArmed && $0.kind == .audio }
        guard !recordArmed && !anyArmed else { return }
        drainAudioRecording()
        finishAudioTake()
        recordTimer?.invalidate(); recordTimer = nil
        engine.setRecording(false)
    }

    // MARK: Bounce

    /// The last bounce, for the share sheet.
    @Published var exportURL: URL? = nil
    @Published var bounceProgress: Double? = nil
    /// The render running in the background (Bounce, Dub, Freeze, Bounce in Place, Join): its
    /// title and 0…1 progress, for the progress card. Nil when nothing renders. While it runs the
    /// card covers the screen (an edit mid-render would change what is being rendered).
    struct RenderJob: Equatable { var title: String; var progress: Double }
    @Published var renderJob: RenderJob? = nil

    /// Starts a render job's card; the engine's progress updates it; `endRender` removes it.
    private func beginRender(_ title: String) -> Bool {
        guard renderJob == nil, !engine.offlineRenderActive else { flash("WAIT — STILL RENDERING"); return false }
        renderJob = RenderJob(title: title, progress: 0)
        return true
    }
    private func renderProgress(_ p: Double) {
        renderJob?.progress = p
        if bounceProgress != nil { bounceProgress = p }
    }
    private func endRender() { renderJob = nil; bounceProgress = nil }

    /// Bounce the whole song (to the end of the last region plus a tail) to a WAV in Documents/Bounces.
    func bounceMix() {
        let lastEnd = project.tracks.flatMap { $0.regions }.map(\.endBeats).max() ?? 0
        guard lastEnd > 0 else { flash("NOTHING TO BOUNCE — THE SONG IS EMPTY"); return }
        let seconds = lastEnd * 60 / project.tempo + 2.0
        let frames = Int64(seconds * engine.sampleRate)
        let folder = store.audioFolder.deletingLastPathComponent().appendingPathComponent("Bounces", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let url = folder.appendingPathComponent("\(project.name) \(stamp).wav")
        guard beginRender("BOUNCING MIX") else { return }
        bounceProgress = 0
        engine.bounce(to: url, frames: frames, progress: { [weak self] p in self?.renderProgress(p) }) { [weak self] ok in
            guard let self else { return }
            self.endRender()
            if ok { self.exportURL = url; self.flash("BOUNCE DONE — \(url.lastPathComponent.uppercased())") } else { self.flash("BOUNCE FAILED") }
        }
    }

    // MARK: Dubbing (export the project's audio)

    /// Renders the whole song through every track, rack, bus and the master, then encodes it in
    /// `format`. Completion (main thread) gets the file, or nil with the reason flashed.
    func dub(_ format: DubFormat, completion: @escaping (URL?) -> Void) {
        guard format.isSupported else { flash("\(format.label) — \(format.unsupportedReason ?? "NOT AVAILABLE")"); completion(nil); return }
        guard let seconds = songRenderSeconds() else { flash("NOTHING TO DUB — THE SONG IS EMPTY"); completion(nil); return }
        let frames = Int64(seconds * engine.sampleRate)
        let folder = store.documents.appendingPathComponent("Dubs", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let base = "\(project.name) \(stamp)"
        let wav = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).wav")
        let out = folder.appendingPathComponent("\(base)\(format.fileSuffix)")
        guard beginRender("DUBBING \(format.label)") else { completion(nil); return }
        bounceProgress = 0
        engine.bounce(to: wav, frames: frames, progress: { [weak self] p in self?.renderProgress(p) }) { [weak self] ok in
            guard let self else { return }
            self.endRender()
            guard ok else { self.flash("DUB FAILED"); completion(nil); return }
            DispatchQueue.global(qos: .userInitiated).async {
                let result: Result<URL, Error> = Result { try DubEncoder.encode(wav: wav, to: out, format: format) }
                try? FileManager.default.removeItem(at: wav)
                DispatchQueue.main.async {
                    switch result {
                    case .success(let url): self.flash("DUB DONE — \(url.lastPathComponent.uppercased())"); completion(url)
                    case .failure(let e): self.flash("DUB FAILED — \(e.localizedDescription)"); completion(nil)
                    }
                }
            }
        }
    }

    /// How long a full-song render runs: to the end of the last region plus a two-second tail.
    /// Nil when the song has no regions.
    func songRenderSeconds() -> Double? {
        let lastEnd = project.tracks.flatMap { $0.regions }.map(\.endBeats).max() ?? 0
        guard lastEnd > 0 else { return nil }
        return lastEnd * 60 / project.tempo + 2.0
    }

    /// The Projects deck's tape: the whole song rendered to a 24-bit WAV at `url` (the same
    /// render as Bounce). Returns false (and calls nothing) when another render is running.
    @discardableResult
    func renderTape(to url: URL, progress: @escaping (Double) -> Void, completion: @escaping (Bool) -> Void) -> Bool {
        guard let seconds = songRenderSeconds() else { return false }
        guard renderJob == nil, !engine.offlineRenderActive else { return false }
        renderJob = RenderJob(title: "THREADING TAPE", progress: 0)
        stop()
        engine.bounce(to: url, frames: Int64(seconds * engine.sampleRate), progress: { [weak self] p in
            self?.renderProgress(p); progress(p)
        }) { [weak self] ok in
            self?.endRender()
            completion(ok)
        }
        return true
    }

    /// DUB from the deck: encodes an already rendered tape in `format` (no second render).
    /// Completion (main thread) gets the file, or nil, and a line for the deck.
    func dub(_ format: DubFormat, fromTape wav: URL, completion: @escaping (URL?, String) -> Void) {
        guard format.isSupported else { completion(nil, "\(format.label) — \(format.unsupportedReason ?? "NOT AVAILABLE")"); return }
        let folder = store.documents.appendingPathComponent("Dubs", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let out = folder.appendingPathComponent("\(project.name) \(stamp)\(format.fileSuffix)")
        DispatchQueue.global(qos: .userInitiated).async {
            let result: Result<URL, Error> = Result { try DubEncoder.encode(wav: wav, to: out, format: format) }
            DispatchQueue.main.async {
                switch result {
                case .success(let url): completion(url, "DUB DONE — \(url.lastPathComponent.uppercased())")
                case .failure(let e): completion(nil, "DUB FAILED — \(e.localizedDescription.uppercased())")
                }
            }
        }
    }

    // MARK: Projects menu

    func renameProject(_ name: String) {
        edit("Rename project") { $0.name = name }
    }

    /// Saves the project on screen (if it has anything in it) and loads `url` onto the deck.
    func load(projectAt url: URL) {
        if !project.tracks.isEmpty { save() }
        stop()
        open(url)
        engine.post(.returnToStart)
    }

    // MARK: Audio takes

    private var audioWriter: RecordingWriter?

    /// Main thread, 30 Hz: input recorded by the engine goes to a WAV in Documents/Audio.
    /// The take becomes a clip and a region on every armed audio track when it ends.
    private func drainAudioRecording() {
        let t = engine.publishedTransport
        if t.recordingAudio && audioWriter == nil {
            let id = UUID()
            // Settings › App › Recording › File Type and Bit Depth.
            let app = AppSettings.shared
            let depth = app.recordingBitDepth.available(for: app.recordingFileType) ? app.recordingBitDepth : .b24
            let url = store.audioFolder.appendingPathComponent("\(id.uuidString).\(app.recordingFileType.fileExtension)")
            audioWriter = RecordingWriter(url: url, sampleRate: t.sampleRate, startFrame: t.recordStartFrames,
                                          bitDepth: depth.rawValue, isFloat: depth.isFloat)
            engine.recordRing.clear()
        }
        if let w = audioWriter {
            engine.recordRing.drain(chunk: 8192) { l, r, n in w.append(l, r, count: n) }
            if !t.recordingAudio { finishAudioTake() }
        }
    }

    private func finishAudioTake() {
        guard let w = audioWriter else { return }
        audioWriter = nil
        w.finish()
        guard w.framesWritten > Int64(w.sampleRate * 0.05) else { try? FileManager.default.removeItem(at: w.url); return }
        let clipID = UUID(uuidString: w.url.deletingPathExtension().lastPathComponent) ?? UUID()
        let takeNumber = project.audioClips.count + 1
        let clip = AudioClip(id: clipID, name: "TAKE \(takeNumber)", fileName: w.url.lastPathComponent,
                             sampleRate: w.sampleRate, frames: w.framesWritten, channels: 2)
        let startBeat = Double(w.startFrame) / w.sampleRate * project.tempo / 60
        let length = clip.lengthBeats(tempo: project.tempo)
        edit("Record \(clip.name)") { p in
            p.audioClips.append(clip)
            for i in p.tracks.indices where p.tracks[i].kind == .audio && p.tracks[i].recordArmed {
                p.tracks[i].regions.append(Region(kind: .audio, name: clip.name, startBeats: startBeat, lengthBeats: max(Region.minimumLengthBeats, length), audioClipID: clip.id))
            }
        }
        growSong(to: startBeat + length)
        flash("\(clip.name) RECORDED")
    }

    /// Main thread, 30 Hz while armed: the player's recorded events become notes in a region on
    /// the armed track (made at the bar the first note lands in, grown as notes run past it).
    private func drainRecording() {
        guard let id = selectedChannelID, let ring = engine.recordRing(for: id) else { return }
        var changed = false
        ring.drain { item in
            let pitch = Int(item.data1)
            switch item.status & 0xF0 {
            case 0x90 where item.data2 > 0:
                openRecordNotes[pitch] = (item.beat, Int(item.data2))
            case 0x80, 0x90:
                guard let open = openRecordNotes.removeValue(forKey: pitch) else { return }
                writeRecordedNote(trackID: id, pitch: pitch, start: open.0, end: max(item.beat, open.0 + MidiNote.minimumLengthBeats), velocity: open.1)
                changed = true
            default: break
            }
        }
        if changed { structureVersion += 1; engine.apply(project); store.scheduleAutosave(project) }
    }

    private func closeOpenRecordNotes(atBeat: Double?) {
        guard let id = selectedChannelID, !openRecordNotes.isEmpty else { return }
        for (pitch, open) in openRecordNotes {
            writeRecordedNote(trackID: id, pitch: pitch, start: open.0, end: open.0 + 1, velocity: open.1)
        }
        openRecordNotes.removeAll()
        structureVersion += 1; engine.apply(project); store.scheduleAutosave(project)
    }

    private func writeRecordedNote(trackID: UUID, pitch: Int, start: Double, end: Double, velocity: Int) {
        // Settings › App › Recording › Overlapping MIDI Recordings (Cycle on / Cycle off).
        let cycling = project.transport.loopEnabled
        let mode = cycling ? AppSettings.shared.overlapCycleOn : AppSettings.shared.overlapCycleOff
        // A cycle pass starts again when a note lands well before the last one (the playhead wrapped).
        if cycling && start < lastRecordedBeat - 0.25 {
            passNoteIDs.removeAll()
            if mode == .newRegion { recordRegionID = nil }
            lastRecordedBeat = start
        } else {
            lastRecordedBeat = max(lastRecordedBeat, start)
        }
        // The region: the one being recorded into, else (Merge / Replace) the region under the
        // note, else a new one. New Region always starts its own.
        var regionID = recordRegionID
        if regionID == nil, mode != .newRegion, let t = project.track(trackID) {
            regionID = t.regions.first { $0.kind == .midi && start >= $0.startBeats && start < $0.endBeats }?.id
        }
        if regionID == nil {
            let passStart = cycling ? project.transport.loopStartBeats : takeStartBeat
            let barStart = mode == .newRegion ? floor(min(start, max(passStart, 0)) / beatsPerBar) * beatsPerBar
                                              : floor(start / beatsPerBar) * beatsPerBar
            let r = Region(kind: .midi, name: project.track(trackID)?.name ?? "MIDI", startBeats: barStart, lengthBeats: beatsPerBar)
            project.update(trackID) { $0.regions.append(r) }
            regionID = r.id
            history.push(project, label: "Record")
        }
        guard let rid = regionID else { return }
        recordRegionID = rid
        // Read everything from `self` BEFORE the in-place update: touching `project` (beatsPerBar
        // reads it) inside its own mutation is a Swift exclusivity violation and aborts the app.
        let beatsPerBar = self.beatsPerBar
        let replaceFrom = project.transport.loopEnabled ? project.transport.loopStartBeats : takeStartBeat
        let keep = passNoteIDs
        let note = MidiNote(pitch: pitch, startBeats: 0, lengthBeats: end - start, velocity: velocity)
        passNoteIDs.insert(note.id)
        project.update(trackID) { t in
            t.update(region: rid) { r in
                // Replace: notes from before this pass that start inside what it has recorded over go.
                if mode == .replace {
                    let lo = replaceFrom - r.startBeats + r.offsetBeats, hi = end - r.startBeats + r.offsetBeats
                    r.notes.removeAll { !keep.contains($0.id) && $0.startBeats >= lo && $0.startBeats < hi }
                }
                var note = note
                note.startBeats = start - r.startBeats + r.offsetBeats
                r.notes.append(note)
                // Grow to whole bars so the take keeps going past the region's end.
                let needed = end - r.startBeats
                if needed > r.lengthBeats { r.lengthBeats = (needed / beatsPerBar).rounded(.up) * beatsPerBar }
                if r.looped { r.loopLengthBeats = r.lengthBeats }
            }
        }
        if let r = project.track(trackID)?.region(rid) { growSong(to: r.endBeats) }
    }

    /// True while letter keys are piano keys: the Play Surface is open, or the editor's typing
    /// keyboard is on for a MIDI track. All plain-letter shortcuts stand aside then.
    /// Musical typing owns the letter keys while the Play Surface is open or TYPING is on
    /// (piano roll header, top bar or ⌘T). Notes go to the selected track; turning TYPING off gives every
    /// letter shortcut back straight away.
    var typingOwnsKeys: Bool { playSurfaceOpen || editorTypingOn }

    // MARK: Notes in regions (the piano roll's edits, all through the edit funnel)

    /// The region the piano roll edits: the selected one on the selected track, else the one
    /// under the playhead, else the track's first.
    func editingRegion(for trackID: UUID, atBeat: Double) -> Region? {
        guard let t = project.track(trackID) else { return nil }
        if let id = selectedRegionID, let r = t.region(id), r.kind == .midi { return r }
        if let r = t.regions.first(where: { $0.kind == .midi && atBeat >= $0.startBeats && atBeat < $0.endBeats }) { return r }
        return t.sortedRegions.first { $0.kind == .midi }
    }

    func addNote(_ note: MidiNote, regionID: UUID, trackID: UUID) {
        var note = note
        if project.key.scaleLock { note.pitch = MusicScale.snap(note.pitch, mask: project.key.mask) }   // drawn notes land in key
        edit("Add note") { $0.update(trackID) { $0.update(region: regionID) { $0.notes.append(note) } } }
        selectedNoteIDs = [note.id]
    }

    /// Continuous note edits (drag): the project updates live, the undo entry lands on commit.
    func updateNotes(regionID: UUID, trackID: UUID, commit: Bool, _ change: (inout [MidiNote]) -> Void) {
        if commit {
            let before = gestureBefore ?? project
            gestureBefore = nil
            var copy = project
            copy.update(trackID) { $0.update(region: regionID) { change(&$0.notes) } }
            if copy != before {
                history.push(before, label: "Edit notes")
                self.commit(copy)
            } else {
                project = copy
                structureVersion += 1
            }
        } else {
            if gestureBefore == nil { gestureBefore = project }
            project.update(trackID) { $0.update(region: regionID) { change(&$0.notes) } }
            structureVersion += 1
        }
    }

    /// Continuous region edits (the Step Sequencer's SWING knob moves notes and the knob together):
    /// live while dragging, one undo step on commit, like `updateNotes`.
    func updateRegion(regionID: UUID, trackID: UUID, commit: Bool, label: String = "Edit region", _ change: (inout Region) -> Void) {
        if commit {
            let before = gestureBefore ?? project
            gestureBefore = nil
            var copy = project
            copy.update(trackID) { $0.update(region: regionID) { change(&$0) } }
            if copy != before {
                history.push(before, label: label)
                self.commit(copy)
            } else {
                project = copy
                structureVersion += 1
            }
        } else {
            if gestureBefore == nil { gestureBefore = project }
            project.update(trackID) { $0.update(region: regionID) { change(&$0) } }
            structureVersion += 1
        }
    }

    /// Arrow keys in the piano roll: ±1 semitone, Shift = ±1 octave. With Scale Lock on, a
    /// semitone step moves to the next note IN the key instead, so notes never leave the scale.
    func transposeSelectedNotes(regionID: UUID, trackID: UUID, by semitones: Int) {
        let ids = selectedNoteIDs
        guard !ids.isEmpty else { flash("SELECT NOTES TO TRANSPOSE"); return }
        let lock = project.key.scaleLock, mask = project.key.mask
        edit(abs(semitones) >= 12 ? "Transpose octave" : "Transpose") { p in
            p.update(trackID) { t in
                t.update(region: regionID) { r in
                    for i in r.notes.indices where ids.contains(r.notes[i].id) {
                        var pitch = r.notes[i].pitch + semitones
                        if lock && abs(semitones) < 12 {
                            // Walk to the next in-scale pitch in the arrow's direction.
                            let dir = semitones > 0 ? 1 : -1
                            pitch = r.notes[i].pitch + dir
                            while !MusicScale.inScale(pitch, mask: mask) && pitch > 0 && pitch < 127 { pitch += dir }
                        }
                        r.notes[i].pitch = max(0, min(127, pitch))
                    }
                }
            }
        }
        // Every transposed note plays at its new pitch (a chord is heard as a chord), as in Logic.
        let moved = (project.track(trackID)?.region(regionID)?.notes ?? []).filter { ids.contains($0.id) }
        let audition = NoteAudition()
        audition.play(moved.map { (pitch: $0.pitch, velocity: $0.velocity) }, on: { liveNoteOn($0, velocity: $1) }, off: { liveNoteOff($0) })
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in audition.stop { self?.liveNoteOff($0) } }
    }

    func selectAllNotes(regionID: UUID, trackID: UUID) {
        selectedNoteIDs = Set(project.track(trackID)?.region(regionID)?.notes.map(\.id) ?? [])
    }

    func deleteSelectedNotes(regionID: UUID, trackID: UUID) {
        let ids = selectedNoteIDs
        guard !ids.isEmpty else { return }
        edit("Delete notes") { $0.update(trackID) { $0.update(region: regionID) { $0.notes.removeAll { ids.contains($0.id) } } } }
        selectedNoteIDs = []
    }

    func copySelectedNotes(regionID: UUID, trackID: UUID) {
        guard let r = project.track(trackID)?.region(regionID) else { return }
        let picked = r.notes.filter { selectedNoteIDs.contains($0.id) }
        guard let first = picked.map(\.startBeats).min() else { return }
        noteClipboard = picked.map { var n = $0; n.startBeats -= first; return n }
        flash("\(picked.count) NOTES COPIED")
    }

    func pasteNotes(regionID: UUID, trackID: UUID, atBeat: Double) {
        guard !noteClipboard.isEmpty else { flash("NOTHING TO PASTE"); return }
        let lock = project.key.scaleLock, mask = project.key.mask
        let pasted = noteClipboard.map { var n = $0; n.id = UUID(); n.startBeats += atBeat; if lock { n.pitch = MusicScale.snap(n.pitch, mask: mask) }; return n }
        edit("Paste notes") { $0.update(trackID) { $0.update(region: regionID) { $0.notes.append(contentsOf: pasted) } } }
        selectedNoteIDs = Set(pasted.map(\.id))
    }

    /// Delete: whatever is selected — notes in the open editor, else the selected region, else the track.
    func deleteSelection(atBeat: Double) {
        if editorOpen, let id = selectedChannelID, !selectedNoteIDs.isEmpty, let r = editingRegion(for: id, atBeat: atBeat) {
            deleteSelectedNotes(regionID: r.id, trackID: id); return
        }
        if !selectedAutomationPoints.isEmpty { deleteSelectedAutomationPoints(); return }
        if !selectedRegionIDs.isEmpty { deleteSelectedRegions(); return }
        if let rid = selectedRegionID, let t = project.tracks.first(where: { $0.region(rid) != nil }) {
            deleteRegion(rid, trackID: t.id); flash("REGION DELETED"); return
        }
        if let id = selectedChannelID, project.track(id) != nil, project.track(id)?.kind != .master, project.track(id)?.kind != .bus {
            let name = project.track(id)?.name ?? ""
            removeTrack(id); flash("\(name) DELETED")
        }
    }

    /// Cycle range (the yellow bar on the ruler).
    func setLoopRange(start: Double, end: Double, commit: Bool) {
        let s = max(0, snapBeat(start)), e = max(s + beatsPerBar, snapBeat(end))
        if commit {
            edit("Cycle range") { $0.transport.loopStartBeats = s; $0.transport.loopEndBeats = e; $0.transport.loopEnabled = true }
        } else {
            liveEdit { $0.transport.loopStartBeats = s; $0.transport.loopEndBeats = e; $0.transport.loopEnabled = true }
        }
    }

    /// A new MIDI track holding this instrument (dropped from the Browser or picked from +).
    @discardableResult
    func addInstrumentTrack(_ source: PluginSource) -> UUID {
        let n = project.tracks.count + 1
        var t = Track(name: source.displayName.uppercased(), kind: .midi)
        t.color = .green
        t.instrument = InstrumentSlot(source: source)
        edit("Add \(source.displayName)") { $0.tracks.append(t) }
        select(t.id)
        if case .internalModule(let typeID) = source, typeID == "danger.breakboss" { instrumentChoice = t.id }
        return t.id
    }

    func togglePlaySurface() {
        playSurfaceOpen.toggle()
        flash(playSurfaceOpen ? "PLAY SURFACE" : "PLAY SURFACE CLOSED")
    }

    func toggleMixerPane() {
        mixerPaneOpen.toggle()
    }

    /// The BreakBoss instance on a track, if that is the track's instrument.
    func breakBoss(on trackID: UUID) -> BreakBossInstance? {
        guard let inst = project.track(trackID)?.instrument else { return nil }
        return engine.stockInstance(for: inst.instanceID) as? BreakBossInstance
    }

    func openStepSequencer(_ trackID: UUID) {
        stepSequencerTracks.insert(trackID)
        select(trackID)
        editorOpen = true
    }

    func toggleEditor() {
        editorOpen.toggle()
    }

    func toggleMetronome() {
        metronomeOn.toggle()
        engine.setMetronome(metronomeOn)
        flash(metronomeOn ? "METRONOME ON" : "METRONOME OFF")
    }

    private func rebuildLives() {
        for c in project.allChannels {
            live(c.id).update(from: c)
            for s in c.rack.loaded {
                guard let d = s.descriptor else { continue }
                for p in d.parameters {
                    live(instance: s.instanceID, parameter: p.id).value = s.parameters.value(for: p)
                }
                live(instance: s.instanceID, parameter: ParameterLive.dryWetID).value = s.dryWet
            }
            for spec in DeskModule.descriptor.parameters where parameterLives[ParameterKey(instance: c.id, parameter: spec.id)] != nil {
                live(instance: c.id, parameter: spec.id).value = c.console[spec.id] ?? spec.defaultValue
            }
            for m in c.midiRack.loaded {
                guard let d = m.midiDescriptor else { continue }
                for p in d.parameters { live(instance: m.instanceID, parameter: p.id).value = m.parameters.value(for: p) }
            }
        }
    }

    // MARK: The edit funnel

    /// A structural or discrete edit: undoable as one step, applied to the engine as a new
    /// snapshot.
    func edit(_ label: String, _ change: (inout Project) throws -> Void) rethrows {
        // A drag (clip move / trim / loop) changes `project` live for the screen only; its
        // final edit compares against the project from before the drag, so the engine and undo
        // always get the change. (Comparing against the live copy saw "no change" and the clip
        // kept playing where it used to be.)
        let base = liveEditBase ?? project
        liveEditBase = nil
        var copy = project
        try change(&copy)
        guard copy != base else { return }
        // Settings › App › Automation › Move Track Automation with Regions.
        var askAbout: Project? = nil
        if Session.isRegionMove(label), let moved = Session.automationFollowingRegions(from: base, to: copy) {
            switch AppSettings.shared.moveAutomationWithRegions {
            case .always: copy = moved
            case .ask: askAbout = moved
            case .never: break
            }
        }
        history.push(base, label: label)
        commit(copy)
        if let askAbout { automationMoveOffer = AutomationMoveOffer(after: copy, moved: askAbout) }
    }

    /// The project before a live drag began (see `edit`).
    private var liveEditBase: Project? = nil

    /// A live drag that turned into a two-finger scroll or pinch (the audio editor): put the
    /// project back as it was before the drag. No undo step, nothing autosaved; the live steps
    /// never reached the engine.
    func cancelLiveEdit() {
        guard let base = liveEditBase else { return }
        liveEditBase = nil
        if base != project { project = base }
        structureVersion += 1
    }

    /// A live, screen-only change during a drag; the drag's last step goes through `edit`.
    func liveEdit(_ change: (inout Project) -> Void) {
        if liveEditBase == nil { liveEditBase = project }
        change(&project)
        structureVersion += 1
    }

    private func commit(_ newProject: Project) {
        project = newProject
        prunePlayers()
        applySettingsToEngine()
        // A deferred track that now has something to play (a region, an arm) loads its plug-ins.
        if !engine.deferredPluginTracks.isEmpty {
            let needed = project.tracks.filter { t in
                engine.deferredPluginTracks.contains(t.id) && t.frozenClipID == nil && (t.recordArmed || t.regions.contains { !$0.muted })
            }.map(\.id)
            engine.deferredPluginTracks.subtract(needed)
        }
        engine.apply(project)
        store.scheduleAutosave(newProject)
        rebuildLives()
        structureVersion += 1
        pushMIDITarget()
    }

    func select(_ channelID: UUID?) {
        // A multi-track selection stays while the focus moves inside it; anything else ends it.
        if let channelID, selectedTrackIDs.contains(channelID) {} else if !selectedTrackIDs.isEmpty { selectedTrackIDs = [] }
        selectedChannelID = channelID
        if let channelID { loadDeferredPlugins(channelID) }
        // An open FX rack follows the selected track (like Logic's plug-in window "link"):
        // every track keeps its own chain and every module keeps its own saved parameters,
        // so switching tracks just shows that track's rack as it was left.
        if let channelID, openRackChannelID != nil, openRackChannelID != channelID, project.track(channelID) != nil {
            openRackChannelID = channelID
            rackBank = 0
        }
        // The Editors pane and the plug-in window follow the selected track too
        // (Model/SelectionLinks.swift).
        if let channelID {
            followEditor(to: channelID)
            followPluginWindow(to: channelID)
        }
        pushMIDITarget()
    }

    func undo() {
        guard var p = history.undo(current: project) else { return }
        p.settings = project.settings       // project settings are not undo steps (like Logic)
        commit(p)
    }

    func redo() {
        guard var p = history.redo(current: project) else { return }
        p.settings = project.settings
        commit(p)
    }

    // MARK: Continuous controls (knobs, faders)
    //
    // A gesture is one undo step: `beginGesture` remembers the project, every move updates
    // the value and posts it to the engine, `endGesture` records the undo entry.

    func beginGesture() {
        if gestureBefore == nil { gestureBefore = project }
    }

    func endGesture(label: String) {
        commitLatchedAutomation()
        guard let before = gestureBefore else { return }
        gestureBefore = nil
        if before != project {
            history.push(before, label: label)
            store.scheduleAutosave(project)
        }
    }

    /// A one-finger edit that turned into a two-finger scroll or zoom (the piano roll): put the
    /// project back as it was when the edit began. No undo step, nothing autosaved. The edit's
    /// uncommitted changes never reached the engine, so it has nothing to undo either.
    func cancelGesture() {
        guard let before = gestureBefore else { return }
        gestureBefore = nil
        if before != project {
            project = before
            structureVersion += 1
        }
    }

    /// A stock plug-in's face changed its state (PRISM EQ). The instance already plays it; the
    /// project keeps a copy in the slot so undo / redo / save carry it. A drag is one undo step
    /// (began … ended); a tap is one step on its own. Moves are written to latch automation.
    func stockStateEdited(instance: UUID, data: Data, phase: StockEditPhase, label: String, changes: [(ParameterID, Double)]) {
        if phase == .began { beginGesture() }
        let before = project
        if let c = project.allChannels.first(where: { $0.rack.slot(withInstance: instance) != nil }),
           let index = c.rack.slot(withInstance: instance)?.index {
            if c.rack.slots[index]?.auState != data {
                project.update(c.id) { $0.rack.slots[index]?.auState = data }
            }
            for (id, v) in changes { latch(c.id, .parameter(instance: instance, id: id), v) }
        } else if let t = project.tracks.first(where: { $0.instrument?.instanceID == instance }) {
            // A built-in instrument (Quick Sampler): its state lives in the instrument slot.
            if t.instrument?.auState != data {
                project.update(t.id) { $0.instrument?.auState = data }
            }
            for (id, v) in changes { latch(t.id, .parameter(instance: instance, id: id), v) }
        } else { return }
        switch phase {
        case .ended:
            endGesture(label: label)
        case .discrete:
            if gestureBefore == nil && before != project {
                history.push(before, label: label)
                store.scheduleAutosave(project)
            }
        case .began, .changed:
            break
        }
    }

    func setFader(_ channelID: UUID, decibels: Double) {
        let v = min(max(decibels, -120), 6)
        project.update(channelID) { $0.faderDecibels = v }
        live(channelID).faderDecibels = v
        showReadout(channelID, "Volume", PanReadout.decibels(v))
        if let node = engine.uiSnapshot?.channel(channelID) { engine.post(.channelFader(node, decibels: v)) }
        latch(channelID, .volume, v)
    }

    func setPan(_ channelID: UUID, _ pan: Double) {
        let v = min(max(pan, -1), 1)
        project.update(channelID) { $0.pan = v }
        live(channelID).pan = v
        showReadout(channelID, "Pan", PanReadout.signed(v))
        if let node = engine.uiSnapshot?.channel(channelID) { engine.post(.channelPan(node, value: v)) }
        latch(channelID, .pan, v)
    }

    // MARK: Automation

    /// Tracks Area: show the automation lanes.
    @Published var automationView = false
    /// Which lane each track shows (default VOLUME).
    @Published var automationTarget: [UUID: AutomationTarget] = [:]

    func shownAutomationTarget(_ trackID: UUID) -> AutomationTarget { automationTarget[trackID] ?? .volume }
    /// Automation points picked with a click / Shift-click (Model/Automation.swift). Delete
    /// removes them; picking a region clears them.
    @Published var selectedAutomationPoints: Set<UUID> = []

    func setAutomationMode(_ trackID: UUID, _ mode: AutomationMode) {
        edit("Automation \(mode.rawValue)") { $0.update(trackID) { $0.automationMode = mode } }
        showReadout(trackID, "Automation", mode.rawValue.uppercased())
    }

    /// LATCH: a control moved while the transport plays writes a point at the playhead.
    private func latch(_ channelID: UUID, _ target: AutomationTarget, _ value: Double) {
        guard let t = project.track(channelID), t.automationMode == .latch, engine.publishedTransport.playing else { return }
        let beat = engine.publishedTransport.positionBeats
        project.update(channelID) { track in
            if let i = track.automation.firstIndex(where: { $0.target == target }) {
                track.automation[i].write(beat: beat, value: value)
            } else {
                var lane = AutomationLane(target: target)
                lane.write(beat: beat, value: value)
                track.automation.append(lane)
            }
        }
        structureVersion += 1
        automationDirty = true
    }
    private var automationDirty = false

    /// After a LATCH pass (gesture ends), the lanes reach the engine as one edit.
    func commitLatchedAutomation() {
        guard automationDirty else { return }
        automationDirty = false
        engine.apply(project)
        store.scheduleAutosave(project)
    }

    func addAutomationPoint(trackID: UUID, target: AutomationTarget, beat: Double, value: Double) {
        edit("Automation point") { p in
            p.update(trackID) { t in
                if let i = t.automation.firstIndex(where: { $0.target == target }) {
                    t.automation[i].points.append(AutomationPoint(beat: max(0, beat), value: value))
                } else {
                    t.automation.append(AutomationLane(target: target, points: [AutomationPoint(beat: max(0, beat), value: value)]))
                }
            }
        }
    }

    func moveAutomationPoint(trackID: UUID, target: AutomationTarget, pointID: UUID, beat: Double, value: Double, commit: Bool) {
        func apply(_ t: inout Track) {
            guard let i = t.automation.firstIndex(where: { $0.target == target }),
                  let k = t.automation[i].points.firstIndex(where: { $0.id == pointID }) else { return }
            t.automation[i].points[k].beat = max(0, beat)
            t.automation[i].points[k].value = value
        }
        if commit {
            let before = gestureBefore ?? project
            gestureBefore = nil
            var copy = project; copy.update(trackID, apply)
            if copy != before { history.push(before, label: "Move automation"); self.commit(copy) } else { project = copy; structureVersion += 1 }
        } else {
            if gestureBefore == nil { gestureBefore = project }
            project.update(trackID, apply)
            structureVersion += 1
        }
    }

    func deleteAutomationPoint(trackID: UUID, target: AutomationTarget, pointID: UUID) {
        edit("Delete automation point") { p in
            p.update(trackID) { t in
                guard let i = t.automation.firstIndex(where: { $0.target == target }) else { return }
                t.automation[i].points.removeAll { $0.id == pointID }
                if t.automation[i].points.isEmpty { t.automation.remove(at: i) }
            }
        }
    }

    func clearAutomation(trackID: UUID, target: AutomationTarget) {
        edit("Clear automation") { $0.update(trackID) { $0.automation.removeAll { $0.target == target } } }
    }

    func setTrim(_ channelID: UUID, decibels: Double) {
        let v = min(max(decibels, -24), 24)
        project.update(channelID) { $0.inputTrimDecibels = v }
        live(channelID).trimDecibels = v
        showReadout(channelID, "Trim", PanReadout.decibels(v))
        if let node = engine.uiSnapshot?.channel(channelID) { engine.post(.channelTrim(node, decibels: v)) }
    }

    func setSend(_ channelID: UUID, index: Int, level: Double) {
        guard index >= 0 && index < ChannelNode.maxSends, project.track(channelID)?.canHostPlugins != false else { return }
        let v = min(max(level, 0), 1)
        project.update(channelID) { t in
            while t.sendLevels.count <= index { t.sendLevels.append(0) }
            t.sendLevels[index] = v
        }
        let l = live(channelID)
        while l.sends.count <= index { l.sends.append(0) }
        l.sends[index] = v
        showReadout(channelID, "Send \(index + 1)" + (project.buses.indices.contains(index) ? " → \(project.buses[index].name)" : ""),
                    PanReadout.decibels(v <= 0.0001 ? -120 : 20 * log10(v)))
        latch(channelID, .send(index), v)
        if let node = engine.uiSnapshot?.channel(channelID) { engine.post(.channelSend(node, index: index, level: v)) }
    }

    // MARK: Sends and aux returns (Logic-style)

    /// Pre/post fader for one send on one channel.
    func setSendPre(_ channelID: UUID, index: Int, _ pre: Bool) {
        guard index >= 0 && index < ChannelNode.maxSends else { return }
        edit(pre ? "Send pre-fader" : "Send post-fader") { p in
            p.update(channelID) { t in
                while t.sendPre.count <= index { t.sendPre.append(false) }
                t.sendPre[index] = pre
            }
        }
    }

    /// A new aux return (empty rack), returning its send index. Up to eight, like the engine.
    @discardableResult
    func addSendBus(name: String? = nil) -> Int? {
        guard project.buses.count < ChannelNode.maxSends else { flash("EIGHT SENDS IS THE MAXIMUM"); return nil }
        let index = project.buses.count
        var bus = Track(name: name ?? "SEND \(index + 1)", kind: .bus)
        bus.color = TrackColor.allCases[(index + 4) % TrackColor.allCases.count]
        edit("New aux") { $0.buses.append(bus) }
        flash("\(bus.name) ADDED — ADD AUDIO FX TO IT FROM ITS RACK")
        return index
    }

    /// Logic's "send to new aux": makes the return, turns this channel's send up to 0 dB-ish.
    func sendToNewAux(from channelID: UUID) {
        guard let index = addSendBus() else { return }
        beginGesture(); setSend(channelID, index: index, level: 0.7); endGesture(label: "Send")
    }

    func renameBus(_ busID: UUID, _ name: String) {
        let n = name.trimmingCharacters(in: .whitespaces).uppercased()
        guard !n.isEmpty else { return }
        edit("Rename aux") { $0.update(busID) { $0.name = n } }
    }

    /// Removes an aux return; every channel's sends after it shift down so indexes stay matched.
    func removeSendBus(_ busID: UUID) {
        guard let index = project.buses.firstIndex(where: { $0.id == busID }) else { return }
        edit("Remove aux") { p in
            p.buses.remove(at: index)
            func shift(_ t: inout Track) {
                if t.sendLevels.count > index { t.sendLevels.remove(at: index) }
                if t.sendPre.count > index { t.sendPre.remove(at: index) }
                t.sendSlots = t.sendSlots.filter { $0 != index }.map { $0 > index ? $0 - 1 : $0 }
                t.automation.removeAll { if case .send(let k) = $0.target { return k == index }; return false }
                for i in t.automation.indices { if case .send(let k) = t.automation[i].target, k > index { t.automation[i].target = .send(k - 1) } }
            }
            for i in p.tracks.indices { shift(&p.tracks[i]) }
            // Channels that played into this aux go back to their default output.
            p.normalizeOutputs()
        }
        if selectedChannelID == busID { select(project.tracks.first?.id) }
    }

    func setMute(_ channelID: UUID, _ on: Bool) {
        edit(on ? "Mute" : "Unmute") { $0.update(channelID) { $0.mute = on } }
        showReadout(channelID, "Mute", on ? "ON" : "OFF")
    }

    func clearAllSolos() {
        edit("Clear solos") { p in for c in p.allChannels where c.solo { p.update(c.id) { $0.solo = false } } }
    }

    func setSolo(_ channelID: UUID, _ on: Bool) {
        edit(on ? "Solo" : "Unsolo") { $0.update(channelID) { $0.solo = on } }
        showReadout(channelID, "Solo", on ? "ON" : "OFF")
    }

    func setArmed(_ channelID: UUID, _ on: Bool) {
        edit(on ? "Arm" : "Disarm") { $0.update(channelID) { $0.recordArmed = on } }
        showReadout(channelID, "Record", on ? "ARMED" : "OFF")
    }

    func setMonitor(_ channelID: UUID, _ mode: MonitorMode) {
        edit("Monitor \(mode.rawValue)") { $0.update(channelID) { $0.monitor = mode } }
        showReadout(channelID, "Input Monitoring", mode.rawValue.uppercased())
    }

    func setColor(_ channelID: UUID, _ color: TrackColor) {
        edit("Track colour") { $0.update(channelID) { $0.color = color } }
    }

    func rename(_ channelID: UUID, _ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces).uppercased()
        guard !trimmed.isEmpty else { return }
        edit("Rename") { $0.update(channelID) { $0.name = trimmed } }
    }

    func setTestSignal(_ channelID: UUID, _ signal: TestSignal?) {
        edit(signal == nil ? "Test signal off" : "Test signal on") { $0.update(channelID) { $0.testSignal = signal } }
    }

    /// Continuous tweak of the test tone (knob drag): straight to the engine, one undo step
    /// per gesture via begin/endGesture.
    func setTestSignalLive(_ channelID: UUID, _ signal: TestSignal) {
        project.update(channelID) { $0.testSignal = signal }
        showReadout(channelID, "Test Signal", String(format: "%.0f Hz · ", signal.frequencyHz) + PanReadout.decibels(signal.levelDecibels))
        if let node = engine.uiSnapshot?.channel(channelID) {
            engine.post(.testTone(node, enabled: true, frequencyHz: signal.frequencyHz, levelDecibels: signal.levelDecibels))
        }
    }

    /// The master's MONO check: hear the mix summed to mono (monitoring only, not saved,
    /// never in a bounce). Off at launch.
    @Published private(set) var monoCheck = false
    func setMonoCheck(_ on: Bool) {
        monoCheck = on
        showReadout(nil, "Mono Check", on ? "On" : "Off")
        engine.post(.monitorMono(on))
    }

    func setMonitorLevel(_ level: Double) {
        let v = min(max(level, 0), 1)
        project.monitorLevel = v
        showReadout(nil, "Monitor", PanReadout.decibels(v <= 0.0001 ? -120 : 20 * log10(v)))
        engine.post(.monitorLevel(v))
    }

    static let tempoRange: ClosedRange<Double> = 20...400

    /// `announce: false` keeps the control bar's display as it is (the Tap to Tempo pop-up shows
    /// the number itself and hangs from the display, so the display must not blank under it).
    func setTempo(_ tempo: Double, announce: Bool = true) {
        let t = (min(max(tempo, Self.tempoRange.lowerBound), Self.tempoRange.upperBound) * 10).rounded() / 10
        edit("Tempo") { $0.tempo = t }
        if announce { showReadout(nil, "Tempo", Self.tempoText(t)) }
    }

    /// "97.3 BPM", or "120 BPM" when there is no decimal (as the top bar shows it).
    static func tempoText(_ t: Double) -> String {
        (t.rounded() == t ? String(format: "%.0f", t) : String(format: "%.1f", t)) + " BPM"
    }

    /// The tempo slider while it moves: the engine follows at once (clicks, MIDI timing), one
    /// undo step when it lets go (`commit`). Audio regions re-place on commit.
    /// `announce: false` keeps the control bar's display as it is: the top bar's tempo slider
    /// lives in that display and shows the number itself, so it must not be hidden mid-drag.
    func setTempoLive(_ tempo: Double, commit: Bool, announce: Bool = true) {
        let t = (min(max(tempo, Self.tempoRange.lowerBound), Self.tempoRange.upperBound) * 10).rounded() / 10
        if announce { showReadout(nil, "Tempo", Self.tempoText(t)) }
        if commit { edit("Tempo") { $0.tempo = t }; return }
        liveEdit { $0.tempo = t }
        let tr = project.transport
        engine.post(.transportSettings(tempo: t, beatsPerBar: project.timeSignature.beatsPerBar, loopEnabled: tr.loopEnabled,
                                       loopStartBeats: tr.loopStartBeats, loopEndBeats: tr.loopEndBeats))
    }

    /// TAP: the tempo of your taps (the average of the last eight intervals). A pause of more
    /// than two seconds starts a new count.
    /// `announce: false` (the Tap to Tempo pop-up) skips the toast and the display readout; the
    /// pop-up shows the count and the tempo itself.
    private(set) var tapTimes: [TimeInterval] = []
    @discardableResult
    func tapTempo(at time: TimeInterval = ProcessInfo.processInfo.systemUptime, announce: Bool = true) -> Double? {
        if let last = tapTimes.last, time - last > Self.tapResetGap { tapTimes.removeAll() }
        tapTimes.append(time)
        if tapTimes.count > 9 { tapTimes.removeFirst(tapTimes.count - 9) }
        guard tapTimes.count >= 2 else { if announce { flash("TAP AGAIN…") }; return nil }
        let intervals = zip(tapTimes.dropFirst(), tapTimes).map { $0 - $1 }
        let bpm = 60 / (intervals.reduce(0, +) / Double(intervals.count))
        setTempo(bpm, announce: announce)
        return project.tempo
    }

    /// A pause longer than this (seconds) starts a new tap count.
    static let tapResetGap: TimeInterval = 2

    /// How many taps the current count holds (0 once a pause has started a new count).
    func tapCount(at time: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Int {
        guard let last = tapTimes.last, time - last <= Self.tapResetGap else { return 0 }
        return tapTimes.count
    }

    /// Forget the taps (the pop-up closing), so the next visit starts a fresh count.
    func resetTapTempo() { tapTimes.removeAll() }

    /// A typed tempo: "128", "97.3" or "97,3"; nil when it isn't a number. Clamped to 20…400.
    static func parseTempo(_ text: String) -> Double? {
        let cleaned = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
            .replacingOccurrences(of: "BPM", with: "", options: .caseInsensitive).trimmingCharacters(in: .whitespaces)
        guard let v = Double(cleaned), v.isFinite else { return nil }
        return min(max(v, tempoRange.lowerBound), tempoRange.upperBound)
    }

    func setKey(root: Int, minor: Bool) {
        // Root and Major / Minor only: Scale Lock and its options stay as they were.
        edit("Key") { p in p.key.root = max(0, min(11, root)); p.key.minor = minor; p.key.scaleID = nil }
        showReadout(nil, "Key", project.key.label)
    }

    // MARK: Module parameters

    func setParameter(instance: UUID, _ id: ParameterID, value: Double) {
        var stored = value
        var isMidi = false
        for c in project.allChannels {
            if let found = c.rack.slot(withInstance: instance) {
                let index = found.index, slot = found.slot
                if let spec = slot.descriptor?.spec(id) { stored = spec.clamped(value) }
                project.update(c.id) { $0.rack.slots[index]?.parameters[id] = stored }
                break
            }
            if let found = c.midiRack.slot(withInstance: instance) {
                let index = found.index, slot = found.slot
                if let spec = slot.midiDescriptor?.spec(id) { stored = spec.clamped(value) }
                project.update(c.id) { $0.midiRack.slots[index]?.parameters[id] = stored }
                isMidi = true
                break
            }
        }
        // The built-in console: the "instance" is the channel itself.
        var isConsole = false
        if !isMidi, project.allChannels.contains(where: { $0.id == instance }), project.allChannels.allSatisfy({ $0.rack.slot(withInstance: instance) == nil }) {
            if let spec = DeskModule.descriptor.spec(id) ?? ConsoleEStock.channelSpec(id) { stored = spec.clamped(value) }
            if let p = ConsoleEStock.stripParameter(id) {
                stored = Double(p.spec.clamp(Float(stored)))     // discrete switches land on 0 / 1
            }
            project.update(instance) { $0.console[id] = stored }
            isConsole = true
        }
        live(instance: instance, parameter: id).value = stored
        readoutForParameter(instance: instance, id: id, value: stored)
        if isConsole {
            if let node = engine.uiSnapshot?.channel(instance), let t = project.track(instance) {
                if ConsoleEStock.isChannelID(id) {
                    node.channelE.setParameter(id, value: stored)
                    let active = ConsoleEStock.channelIsActive(t.console)
                    if node.appliedChannelEActive != active { node.appliedChannelEActive = active; engine.post(.channelE(node, active: active)) }
                    node.appliedConsole[id] = stored
                } else {
                    engine.post(.console(node, id: id, value: stored, active: AudioEngine.consoleIsActive(t.console)))
                }
            }
            return
        }
        if let c = project.allChannels.first(where: { $0.rack.slot(withInstance: instance) != nil || $0.midiRack.slot(withInstance: instance) != nil }) {
            latch(c.id, .parameter(instance: instance, id: id), stored)
        }
        if isMidi {
            if let proc = engine.midiProcessor(for: instance) { engine.post(.midiParameter(proc, id: id, value: stored)) }
        } else if let node = engine.uiSnapshot?.slot(instance) {
            engine.post(.parameter(slot: node, id: id, value: stored))
        }
    }

    func setDryWet(instance: UUID, _ value: Double) {
        let v = min(max(value, 0), 1)
        for c in project.allChannels {
            guard let found = c.rack.slot(withInstance: instance) else { continue }
            let index = found.index
            project.update(c.id) { $0.rack.slots[index]?.dryWet = v }
            break
        }
        live(instance: instance, parameter: ParameterLive.dryWetID).value = v
        if let c = project.allChannels.first(where: { $0.rack.slot(withInstance: instance) != nil }),
           let f = c.rack.slot(withInstance: instance) {
            readout.show(title: "\(c.name) · \(f.slot.displayName) · Dry/Wet", value: String(format: "%.0f%% wet", v * 100))
        }
        if let c = project.allChannels.first(where: { $0.rack.slot(withInstance: instance) != nil }) { latch(c.id, .dryWet(instance: instance), v) }
        if let node = engine.uiSnapshot?.slot(instance) { engine.post(.dryWet(slot: node, value: v)) }
    }

    func resetModule(instance: UUID) {
        edit("Reset module") { p in
            for c in p.allChannels {
                guard let found = c.rack.slot(withInstance: instance), let d = found.slot.descriptor else { continue }
                let index = found.index
                p.update(c.id) {
                    $0.rack.slots[index]?.parameters = d.defaults
                    $0.rack.slots[index]?.dryWet = 1
                }
            }
        }
    }

    /// A/B: swap the live settings with the stored alternate. First press copies A to B.
    func toggleAB(instance: UUID) {
        edit("A/B") { p in
            for c in p.allChannels {
                guard let found = c.rack.slot(withInstance: instance) else { continue }
                let index = found.index, slot = found.slot
                p.update(c.id) { t in
                    var s = slot
                    if let alt = s.alternateParameters {
                        s.alternateParameters = s.parameters
                        s.parameters = alt
                    } else {
                        s.alternateParameters = s.parameters
                    }
                    t.rack.slots[index] = s
                }
            }
        }
    }

    // MARK: Rack edits (structural)

    func rackCount(_ channelID: UUID) -> Int { project.track(channelID)?.rack.loadedCount ?? 0 }

    /// RACK / EFX RACK / MIDI FX: the track's rack docks in the Plug-ins window at the bottom
    /// (Tyrone: no overlays). It sits in that window's place, sized and resized like any dock;
    /// a plug-in window opened from it goes in front, and closing that brings the rack back.
    func openRack(_ channelID: UUID, section: PluginKind = .audioEffect) {
        select(channelID)
        if refusePlugins(on: channelID) { return }          // a Folder Stack's main has no rack
        if rackFloating {
            // Its own floating window (UI/FloatingRackWindow.swift): the docks stay as they are.
            openRackChannelID = channelID
            rackSection = section
            rackBank = 0
            rackInFront = true
            pluginWindowFullScreen = false
            return
        }
        if openRackChannelID == nil { rackOpenedPluginArea = !pluginAreaOpen }
        pluginAreaOpen = true
        openRackChannelID = channelID
        rackSection = section
        rackBank = 0
        rackInFront = true
        pluginWindowFullScreen = false
    }

    func toggleRack(_ channelID: UUID, section: PluginKind) {
        if openRackChannelID == channelID && rackSection == section { closeRack() }
        else { openRack(channelID, section: section) }
    }

    func closeRack() {
        // Closing never unloads anything: the snapshot is untouched.
        if rackFloating {
            openRackChannelID = nil
            rackOpenedPluginArea = false
            return
        }
        if rackFullScreen { maximizedDock = nil }
        let hideDock = rackOpenedPluginArea && openPluginWindows.isEmpty
        openRackChannelID = nil
        rackOpenedPluginArea = false
        // Opened with the Plug-ins window closed: ✕ closes the window again instead of
        // leaving Quick Track there; opened over Quick Track, Quick Track comes back.
        if hideDock { pluginAreaOpen = false }
    }

    /// The Plug-ins window was closed when the rack opened (✕ on the rack closes it again).
    private var rackOpenedPluginArea = false
    /// The rack is in front of any plug-in window in the Plug-ins dock (false once a plug-in
    /// window opens over it; closing that window shows the rack again).
    @Published var rackInFront = false

    /// What the Plug-ins dock at the bottom shows.
    enum PluginDockContent: Equatable { case quickTrack, rack(UUID), window(UUID) }

    var pluginDockContent: PluginDockContent {
        if !rackFloating, let r = openRackChannelID, project.track(r) != nil, rackInFront || openPluginWindows.isEmpty { return .rack(r) }
        if let w = openPluginWindows.last { return .window(w) }
        return .quickTrack
    }

    /// The track whose rack is docked in the Plug-ins window right now (nil = not showing).
    var dockedRackID: UUID? {
        if case .rack(let id) = pluginDockContent { return id }
        return nil
    }

    var pluginDockShowsRack: Bool { dockedRackID != nil }

    // MARK: The floating FX rack (Tyrone, 2026-11-04)

    static let rackFloatingKey = "DAWBREAKER.RackFloating.v1"
    static let rackFrameKey = "DAWBREAKER.RackWindowFrame.v1"

    /// The FX rack opens as a movable, resizable floating window (true, the default) or docks in
    /// the Plug-ins window (false). The window's title bar has Dock; the docked rack's bar has
    /// Float. Kept on this iPad for every project.
    @Published var rackFloating: Bool = UserDefaults.standard.object(forKey: Session.rackFloatingKey) as? Bool ?? true {
        didSet { if rackFloating != oldValue { UserDefaults.standard.set(rackFloating, forKey: Session.rackFloatingKey) } }
    }

    /// Where the floating rack sits in the workspace (points; nil = not placed yet, so it opens
    /// centred near the bottom). Saved when a move or resize ends.
    @Published var rackWindowFrame: CGRect? = Session.loadRackFrame() {
        didSet {
            if let f = rackWindowFrame { UserDefaults.standard.set(NSCoder.string(for: f), forKey: Session.rackFrameKey) }
            else { UserDefaults.standard.removeObject(forKey: Session.rackFrameKey) }
        }
    }

    private static func loadRackFrame() -> CGRect? {
        guard let s = UserDefaults.standard.string(forKey: rackFrameKey) else { return nil }
        let r = NSCoder.cgRect(for: s)
        return r.width > 0 && r.height > 0 ? r : nil
    }

    /// The track whose rack is in the floating window right now (nil = no window).
    var floatingRackID: UUID? {
        guard rackFloating, let r = openRackChannelID, project.track(r) != nil else { return nil }
        return r
    }

    /// Float ⇄ Dock, keeping the rack open on the same track and section.
    func setRackFloating(_ on: Bool) {
        guard on != rackFloating else { return }
        let open = openRackChannelID
        if on {
            // Out of the dock: a Plug-ins window the rack opened closes again, full screen ends.
            let hideDock = rackOpenedPluginArea && openPluginWindows.isEmpty
            if rackFullScreen { maximizedDock = nil }
            rackFloating = true
            rackOpenedPluginArea = false
            if open != nil && hideDock { pluginAreaOpen = false }
        } else {
            rackFloating = false
            if let open {
                rackOpenedPluginArea = !pluginAreaOpen
                pluginAreaOpen = true
                openRackChannelID = open
                rackInFront = true
            }
        }
    }

    /// ≡ on the rack's dock bar: the Plug-ins dock (holding the rack) fills the screen; tap
    /// again to put every window back as it was.
    var rackFullScreen: Bool { pluginDockShowsRack && fullScreenDock == .plugins }

    func toggleRackFullScreen() {
        if rackFullScreen { maximizedDock = nil; return }
        guard pluginDockShowsRack else { return }
        maximizedDock = .plugins
    }

    @discardableResult
    func loadEffect(_ source: PluginSource, channelID: UUID, into index: Int?) -> Rack.RackError? {
        if refusePlugins(on: channelID) { return nil }     // a Folder Stack's main
        var error: Rack.RackError?
        var added: UUID?
        edit("Load \(source.displayName)") { p in
            p.update(channelID) { t in
                do {
                    if let index { added = try t.rack.load(source, into: index).instanceID }
                    else { added = try t.rack.add(source).instanceID }
                } catch let e as Rack.RackError { error = e } catch {}
            }
        }
        // A built-in plug-in whose face lives in its own window (PRISM EQ) opens straight away,
        // as a newly inserted plug-in does in Logic; Console E and Red Clip show in the bay.
        if error == nil, let added, Session.opensWindowOnLoad(source) { openPluginWindow(added) }
        return error
    }

    /// Stock audio effects drawn in a plug-in window rather than in the rack bay.
    static func opensWindowOnLoad(_ source: PluginSource) -> Bool {
        guard let id = source.internalTypeID, let d = StockCatalog.descriptor(for: id), d.kind == .audioEffect else { return false }
        return id != RedClipStock.descriptor.typeID && id != ConsoleEStock.descriptor.typeID
    }

    @discardableResult
    func loadEffect(typeID: String, channelID: UUID, into index: Int?) -> Rack.RackError? {
        loadEffect(.internalModule(typeID: typeID), channelID: channelID, into: index)
    }

    // MARK: MIDI FX (green slots) and the instrument

    @discardableResult
    func loadMidiEffect(_ source: PluginSource, channelID: UUID, into index: Int?) -> Rack.RackError? {
        if refusePlugins(on: channelID) { return nil }     // a Folder Stack's main
        var error: Rack.RackError?
        edit("Load MIDI FX \(source.displayName)") { p in
            p.update(channelID) { t in
                do {
                    if let index { try t.midiRack.load(source, into: index) }
                    else { try t.midiRack.add(source) }
                } catch let e as Rack.RackError { error = e } catch {}
            }
        }
        // The Step Sequencer opens on its track as soon as it is put in front of the instrument.
        if error == nil, source.internalTypeID == StepSequencerModule.typeID { openStepSequencer(channelID) }
        return error
    }

    func removeMidiEffect(channelID: UUID, at index: Int) {
        edit("Remove MIDI FX") { p in p.update(channelID) { try? $0.midiRack.remove(at: index) } }
    }

    func moveMidiEffect(channelID: UUID, from: Int, to: Int) {
        edit("Reorder MIDI FX") { p in p.update(channelID) { try? $0.midiRack.move(from: from, to: to) } }
    }

    func setMidiBypass(channelID: UUID, at index: Int, _ bypassed: Bool) {
        edit(bypassed ? "Bypass MIDI FX" : "Enable MIDI FX") { p in p.update(channelID) { $0.midiRack.slots[index]?.bypassed = bypassed } }
    }

    /// Built-in instruments are `.internalModule(typeID)`; AUv3 instruments are `.auv3`.
    func setInstrument(_ source: PluginSource?, channelID: UUID) {
        // STEP SEQUENCER picked from an instrument list: it is a MIDI FX in front of the instrument,
        // so it goes in the green slots and BreakBoss plays it when the track has no instrument yet.
        if source?.internalTypeID == StepSequencerModule.typeID { placeStepSequencer(channelID: channelID); return }
        edit(source == nil ? "Remove instrument" : "Load \(source!.displayName)") { p in
            p.update(channelID) { t in
                guard t.supportsInstrument else { return }
                if let source { t.instrument = InstrumentSlot(source: source) } else { t.instrument = nil }
            }
        }
    }

    /// The Step Sequencer on a track: its MIDI FX (once) and, on an empty instrument slot, BreakBoss.
    func placeStepSequencer(channelID: UUID) {
        guard let t = project.track(channelID), t.supportsInstrument else { flash("THE STEP SEQUENCER GOES ON SOFTWARE INSTRUMENT TRACKS"); return }
        if t.instrument == nil { setInstrument(.internalModule(typeID: BreakBossStock.descriptor.typeID), channelID: channelID) }
        if project.track(channelID)?.midiRack.loaded.contains(where: { $0.source.internalTypeID == StepSequencerModule.typeID }) == true {
            openStepSequencer(channelID)
        } else if loadMidiEffect(.internalModule(typeID: StepSequencerModule.typeID), channelID: channelID, into: nil) == .full {
            flash("MIDI FX IS FULL (8/8)"); openStepSequencer(channelID)
        }
    }

    /// Adds `source` to the selected track in the section that fits its kind (browser taps).
    @discardableResult
    func addToSelectedTrack(_ source: PluginSource, kind: PluginKind) -> String {
        guard let id = selectedChannelID ?? project.tracks.first?.id, let t = project.track(id) else { return "No track selected" }
        guard t.canHostPlugins else { return "Select a track which can host plug-ins." }
        switch kind {
        case .instrument:
            guard t.supportsInstrument else { return "\(t.name) cannot hold an instrument" }
            setInstrument(source, channelID: id)
            if case .internalModule(let typeID) = source, typeID == "danger.breakboss" { instrumentChoice = id }
            return "\(source.displayName) → \(t.name) INSTRUMENT"
        case .midiEffect:
            guard t.supportsInstrument else { return "\(t.name) cannot hold MIDI FX" }
            if loadMidiEffect(source, channelID: id, into: nil) == .full { return "\(t.name) MIDI FX is full (8/8)" }
            return "\(source.displayName) → \(t.name) MIDI FX"
        case .audioEffect:
            let quick = Rack.zone(for: source) == .quick
            if loadEffect(source, channelID: id, into: nil) == .full { return quick ? "\(t.name) QUICK TRACK AUDIO FX is full (8/8)" : "\(t.name) EFX RACK is full (8/8)" }
            return "\(source.displayName) → \(t.name) " + (quick ? "AUDIO FX" : "EFX RACK")
        }
    }

    // MARK: Regions (Tracks Area)

    var beatsPerBar: Double { Double(max(project.timeSignature.beatsPerBar, 1)) }

    /// The grid line the arrangement draws at the current zoom (bar / beat / quarter-beat).
    var arrangementLineBeats: Double { ZoomGrid.lineBeats(pointsPerBeat: pointsPerBeat, beatsPerBar: beatsPerBar) }

    /// Arrangement snap size in beats (Main is not offered there, so it acts like Line).
    var arrangementSnapBeats: Double { arrangeSnap.beats(beatsPerBar: beatsPerBar, lineBeats: arrangementLineBeats) }

    /// The arrangement's Snap readout: Line / Cell show what the zoom has made them (Logic-style).
    var arrangementSnapReadout: String { arrangeSnap.readout(beatsPerBar: beatsPerBar, lineBeats: arrangementLineBeats) }

    /// Snap a beat to the arrangement's snap setting.
    func snapBeat(_ beat: Double) -> Double {
        let grid = arrangementSnapBeats
        return max(0, (beat / grid).rounded() * grid)
    }

    func addMidiRegion(trackID: UUID, atBeat: Double, bars: Int = 4) {
        guard let t = project.track(trackID), t.kind == .midi else { return }
        let start = snapBeat(atBeat)
        let region = Region(kind: .midi, name: t.name, startBeats: start, lengthBeats: Double(bars) * beatsPerBar, looped: true)
        edit("Add MIDI region") { $0.update(trackID) { $0.regions.append(region) } }
        selectedRegionID = region.id
        growSong(to: region.endBeats)
    }

    // MARK: Arrangement context menu (Logic's empty-area menu)

    /// The MIDI track a Create … Region lands on: `trackID` if it is a MIDI track; from the
    /// empty space under the tracks (nil), a new Software Instrument track.
    private func midiTrackForCreate(_ trackID: UUID?) -> UUID? {
        if let trackID {
            guard project.track(trackID)?.kind == .midi else { flash("MIDI REGIONS GO ON SOFTWARE INSTRUMENT TRACKS"); return nil }
            return trackID
        }
        addTrack(kind: .midi)
        return project.tracks.last?.id
    }

    /// Create MIDI Region: an empty one-bar region at the bar that was clicked.
    func createMidiRegion(trackID: UUID?, atBeat beat: Double) {
        guard let id = midiTrackForCreate(trackID) else { return }
        let start = (max(0, beat) / beatsPerBar).rounded(.down) * beatsPerBar
        addEmptyRegion(trackID: id, startBeat: start, lengthBeats: beatsPerBar)
        select(id)
    }

    /// Create Pattern Region: a one-bar looping region for step programming, opened in the
    /// Step Sequencer (DAWBREAKER's own, for any instrument).
    func createPatternRegion(trackID: UUID?, atBeat beat: Double) {
        guard let id = midiTrackForCreate(trackID) else { return }
        let start = (max(0, beat) / beatsPerBar).rounded(.down) * beatsPerBar
        let r = Region(kind: .midi, name: "Pattern", startBeats: start, lengthBeats: beatsPerBar, looped: true)
        edit("Create Pattern Region") { $0.update(id) { $0.regions.append(r) } }
        select(id)
        selectedRegionID = r.id
        growSong(to: r.endBeats)
        openStepSequencer(id)     // a pattern region is for step programming, on any instrument (Logic)
    }

    enum SessionPlayerStyle: String, CaseIterable { case drummer = "Drummer", bass = "Bass", keys = "Keys" }

    /// Create Session Player Region: four bars played for you in the project key and tempo:
    /// a drum groove (General MIDI drums), a bass line on the progression, or keys chords.
    func createSessionPlayerRegion(trackID: UUID?, atBeat beat: Double, style: SessionPlayerStyle) {
        guard let id = midiTrackForCreate(trackID) else { return }
        let start = (max(0, beat) / beatsPerBar).rounded(.down) * beatsPerBar
        let bars = 4
        var r = Region(kind: .midi, name: "\(style.rawValue) Player", startBeats: start, lengthBeats: Double(bars) * beatsPerBar, looped: true)
        r.notes = Session.sessionPlayerNotes(style, key: project.key, bars: bars, beatsPerBar: beatsPerBar)
        edit("Create Session Player Region") { $0.update(id) { $0.regions.append(r) } }
        select(id)
        selectedRegionID = r.id
        growSong(to: r.endBeats)
        flash("\(style.rawValue.uppercased()) PLAYER · \(bars) BARS IN \(project.key.label)")
    }

    /// The Session Player's part. Progression i–VI–III–VII in minor-type scales, I–V–vi–IV
    /// otherwise, one chord per bar; velocities vary so it doesn't sound like a machine gun.
    static func sessionPlayerNotes(_ style: SessionPlayerStyle, key: MusicalKey, bars: Int, beatsPerBar: Double) -> [MidiNote] {
        let degrees = key.scale.degrees.isEmpty ? [0, 2, 4, 5, 7, 9, 11] : key.scale.degrees
        let minorish = degrees.count > 2 && degrees[2] == 3
        let progression = minorish ? [0, 5, 2, 6] : [0, 4, 5, 3]
        func pitch(_ step: Int, octaveBase: Int) -> Int {
            let n = degrees.count
            return octaveBase + key.root + degrees[((step % n) + n) % n] + 12 * (step >= 0 ? step / n : (step - n + 1) / n)
        }
        var notes: [MidiNote] = []
        let beats = Int(beatsPerBar.rounded())
        for bar in 0..<max(bars, 0) {
            let b0 = Double(bar) * beatsPerBar
            let chord = progression[bar % progression.count]
            switch style {
            case .drummer:
                if bar == 0 { notes.append(MidiNote(pitch: 49, startBeats: 0, lengthBeats: 0.5, velocity: 100)) }   // crash
                for e in 0..<(beats * 2) {                                                                          // hats, eighths
                    let open = bar == bars - 1 && e == beats * 2 - 1
                    notes.append(MidiNote(pitch: open ? 46 : 42, startBeats: b0 + Double(e) * 0.5, lengthBeats: 0.25, velocity: e % 2 == 0 ? 92 : 64))
                }
                for k in [0.0, 2.0, 2.5] where k < beatsPerBar { notes.append(MidiNote(pitch: 36, startBeats: b0 + k, lengthBeats: 0.25, velocity: k == 0 ? 112 : 96)) }
                for sn in stride(from: 1.0, to: beatsPerBar, by: 2.0) { notes.append(MidiNote(pitch: 38, startBeats: b0 + sn, lengthBeats: 0.25, velocity: 108)) }
                if bar == bars - 1, beatsPerBar >= 4 {                                                              // fill
                    for (i, t) in [3.0, 3.25, 3.5, 3.75].enumerated() { notes.append(MidiNote(pitch: [45, 45, 43, 43][i], startBeats: b0 + t, lengthBeats: 0.25, velocity: 90 + i * 6)) }
                }
            case .bass:
                let root = pitch(chord, octaveBase: 36), fifth = pitch(chord + 4, octaveBase: 36)
                let line: [(Double, Int, Double, Int)] = [(0, root, 1.25, 110), (1.5, root, 0.5, 88), (2, fifth, 1, 100), (3.5, root + 12, 0.5, 92)]
                for (t, p, len, v) in line where t < beatsPerBar {
                    notes.append(MidiNote(pitch: p, startBeats: b0 + t, lengthBeats: min(len, beatsPerBar - t), velocity: v))
                }
            case .keys:
                let voicing = [pitch(chord, octaveBase: 60), pitch(chord + 2, octaveBase: 60), pitch(chord + 4, octaveBase: 60)]
                for (i, p) in voicing.enumerated() {
                    notes.append(MidiNote(pitch: p, startBeats: b0, lengthBeats: beatsPerBar * 0.5 - 0.05, velocity: 84 - i * 4))
                    if beatsPerBar >= 4 { notes.append(MidiNote(pitch: p, startBeats: b0 + beatsPerBar * 0.5 + 0.5, lengthBeats: beatsPerBar * 0.5 - 0.6, velocity: 72 - i * 4)) }
                }
            }
        }
        return notes.sorted { $0.startBeats < $1.startBeats }
    }

    /// Select All / Select All Inside Cycle: every region (or every region touching the cycle).
    func selectAllRegions(insideCycle: Bool) {
        let tr = project.transport
        let ids = project.tracks.flatMap { $0.regions }.filter { r in
            !insideCycle || (r.endBeats > tr.loopStartBeats && r.startBeats < tr.loopEndBeats)
        }.map(\.id)
        tracksMarquee = nil
        selectedRegionIDs = Set(ids)
        selectedRegionID = ids.first
        flash(ids.isEmpty ? (insideCycle ? "NO REGIONS INSIDE THE CYCLE" : "NO REGIONS") : "\(ids.count) REGION\(ids.count == 1 ? "" : "S") SELECTED")
    }

    func moveRegion(_ id: UUID, trackID: UUID, toBeat: Double, commit: Bool) {
        let start = snapBeat(toBeat)
        if commit {
            edit("Move region") { $0.update(trackID) { $0.update(region: id) { $0.startBeats = start } } }
        } else {
            liveEdit { $0.update(trackID) { $0.update(region: id) { $0.startBeats = start } } }
        }
    }

    /// Drag a region onto another track of the same kind (MIDI clip → MIDI track, audio → audio).
    /// `rows` is how many tracks up (negative) or down (positive) the finger travelled.
    func moveRegion(_ id: UUID, fromTrack trackID: UUID, rows: Int, toBeat: Double) {
        // Rows count the tracks on screen (a collapsed stack hides its subtracks).
        let shown = project.arrangeTracks
        guard rows != 0, let from = shown.firstIndex(where: { $0.id == trackID }),
              let region = shown[from].regions.first(where: { $0.id == id }) else {
            moveRegion(id, trackID: trackID, toBeat: toBeat, commit: true); return
        }
        let to = from + rows
        guard shown.indices.contains(to), shown[to].kind == shown[from].kind else {
            moveRegion(id, trackID: trackID, toBeat: toBeat, commit: true); return
        }
        let target = shown[to].id
        var moved = region
        moved.startBeats = snapBeat(toBeat)
        edit("Move region") { p in
            p.update(trackID) { $0.regions.removeAll { $0.id == id } }
            p.update(target) { $0.regions.append(moved) }
        }
        select(target)
        selectedRegionID = id
    }

    /// Trim: drag the start (left) or end (right) edge. The content stays where it was.
    func trimRegion(_ id: UUID, trackID: UUID, leftEdgeTo: Double? = nil, rightEdgeTo: Double? = nil, commit: Bool) {
        // Snap first: snapBeat reads `project`, which must not happen inside project.update.
        let left = leftEdgeTo.map { snapBeat($0) }, right = rightEdgeTo.map { snapBeat($0) }
        func apply(_ r: inout Region) {
            if let x = left {
                let newStart = min(x, r.endBeats - Region.minimumLengthBeats)
                let delta = newStart - r.startBeats
                r.startBeats = newStart
                r.lengthBeats -= delta
                r.offsetBeats = max(0, r.offsetBeats + delta)
            }
            if let x = right {
                r.lengthBeats = max(Region.minimumLengthBeats, x - r.startBeats)
            }
        }
        if commit {
            edit("Trim region") { $0.update(trackID) { $0.update(region: id, apply) } }
        } else {
            liveEdit { $0.update(trackID) { $0.update(region: id, apply) } }
        }
        if let r = project.track(trackID)?.region(id) { growSong(to: r.endBeats) }
    }

    /// Loop tool: drag the upper-right handle; the content repeats to fill the length.
    func loopRegion(_ id: UUID, trackID: UUID, rightEdgeTo: Double, commit: Bool) {
        let end = snapBeat(rightEdgeTo)      // before the update (exclusivity)
        func apply(_ r: inout Region) {
            if !r.looped { r.loopLengthBeats = r.lengthBeats }   // one repeat = the length before looping
            r.looped = true
            r.lengthBeats = max(Region.minimumLengthBeats, end - r.startBeats)
        }
        if commit {
            edit("Loop region") { $0.update(trackID) { $0.update(region: id, apply) } }
        } else {
            liveEdit { $0.update(trackID) { $0.update(region: id, apply) } }
        }
        if let r = project.track(trackID)?.region(id) { growSong(to: r.endBeats) }
    }

    // MARK: Tools (the pie's pick is the pointer; ⌘ flips to the alternate; the tool pie)

    /// ⌘ / ⌥ held on a hardware keyboard (KeyHost tracks them on every screen).
    @Published private(set) var cmdHeld = false { didSet { if cmdHeld != oldValue { ToolCursor.refresh() } } }
    @Published var optionHeld = false
    /// Shift held (not published: read by the trackpad zoom, Shift-pinch = track height).
    var shiftHeld = false
    /// A finger pinch is zooming the Tracks area; the trackpad pinch path stands aside.
    var touchPinchActive = false
    /// The pointer's x in the Tracks lanes (trackpad zoom anchors there); nil when it is elsewhere.
    var lanePointerX: CGFloat? = nil
    /// Each window's ⌘-click alternate while the Pointer is on: the last tool picked there
    /// (Pencil in both to start; the Marquee is no longer a tool there, the Pointer drag-selects).
    @Published var tracksCmdTool: EditTool = .pencil
    @Published var rollCmdTool: EditTool = .pencil
    /// Each window's pointer tool, picked in the tool pie (⌘ held or two-finger touch-and-hold)
    /// or the piano roll's tool keys. It stays on until Pointer is picked again.
    @Published var tracksTool: EditTool = .pointer { didSet { if tracksTool != oldValue { ToolCursor.refresh() } } }
    @Published var rollTool: EditTool = .pointer { didSet { if rollTool != oldValue { ToolCursor.refresh() } } }
    /// Stamp Chord (piano roll): the chord the Stamp tool puts down, picked in the roll's chord
    /// menu (CPTP's list), and the voicing its "From the Key" chords use.
    @Published var stampChord: StampChord = .major
    @Published var stampVoicing: StampVoicing = .close

    /// A pick in the roll's chord menu: that chord, and the Stamp tool on as the pointer so the
    /// next tap or click on the grid places it.
    func pickStampChord(_ c: StampChord) {
        stampChord = c
        setTool(.stamp, window: .pianoRoll)
        flash("STAMP: \(c.name.uppercased()) — TAP THE ROLL")
    }

    struct ToolBubble: Equatable { var window: ToolWindow; var point: CGPoint; var touch: Bool
        /// The slices of the pie, clockwise from the top: Pointer, then the window's tools.
        var tools: [EditTool] { window.pieTools }
    }
    /// The tool pie on screen, centred on the pointer / fingers (global coordinates), if any.
    @Published var toolBubble: ToolBubble? = nil {
        didSet { if toolBubble != oldValue { toolPieHover = nil; ToolCursor.refresh() } }
    }
    /// The slice the pointer (or finger) is pointing at in the pie; letting go of ⌘ picks it.
    @Published var toolPieHover: EditTool? = nil
    /// Which editing window the pointer is over (nil = none of them); not published. The
    /// pointer takes the tool's shape only over these, and the ⌘ pie opens only over them.
    var pointerWindow: ToolWindow? = nil { didSet { if pointerWindow != oldValue { ToolCursor.refresh() } } }
    var pointerPoint: CGPoint = .zero
    private var cmdUsedForShortcut = false

    /// A window's view reports that the pointer left it (another window may already own it).
    /// The tool pie covering the screen also ends the window's hover: that one is kept, so the
    /// next ⌘ still opens the pie there without the pointer having to move first.
    func pointerLeft(_ w: ToolWindow) { if pointerWindow == w, toolBubble == nil { pointerWindow = nil } }

    func cmdTool(_ w: ToolWindow) -> EditTool {
        switch w {
        case .tracks: return tracksCmdTool
        case .pianoRoll: return rollCmdTool
        case .audioEditor: return .pointer
        }
    }
    /// The window's pointer tool (what the pie picked).
    func tool(_ w: ToolWindow) -> EditTool {
        switch w {
        case .tracks: return tracksTool
        case .pianoRoll: return rollTool
        case .audioEditor: return audioEditor.pieTool
        }
    }
    /// The tool a click / touch uses right now in window `w`: the pointer tool, or with ⌘ held
    /// its alternate (the last picked tool while the Pointer is on, else the Pointer).
    func activeTool(_ w: ToolWindow) -> EditTool {
        let t = tool(w)
        guard cmdHeld, w != .audioEditor else { return t }
        return t == .pointer ? cmdTool(w) : .pointer
    }

    /// Make `t` window `w`'s pointer tool (the pie, the piano roll's tool keys). A tool other
    /// than the Pointer also becomes the ⌘-click alternate for when the Pointer is back. In
    /// the Tracks area it takes over from the toolbar's Loop / Split / Text modes, so the
    /// picked tool is what a click does.
    func setTool(_ t: EditTool, window w: ToolWindow) {
        guard w.pieTools.contains(t) else { return }
        switch w {
        case .tracks:
            tracksTool = t
            if t != .pointer { tracksCmdTool = t }
            trackTool = .pointer
        case .pianoRoll:
            rollTool = t
            if t != .pointer { rollCmdTool = t }
        case .audioEditor:
            audioEditor.setPieTool(t)
        }
        ToolCursor.refresh()
    }

    /// KeyHost: ⌘ went down or up. Held on its own for a moment over the Tracks area, the
    /// piano roll or the audio editor, the tool pie opens centred on the pointer; any other key
    /// (⌘Z…) cancels it. Letting go of ⌘ picks the slice the pointer moved toward, if any, and
    /// it becomes the pointer.
    func setCmdHeld(_ down: Bool) {
        guard down != cmdHeld else { return }
        cmdHeld = down
        if down {
            cmdUsedForShortcut = false
            let downAt = pointerPoint
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                // ⌘ held still opens the pie; ⌘ held while the pointer moves is the ⌘ tool in use
                // (Tyrone, 2026-11-04: "hold cmd, select tool, use tool").
                guard let self, self.cmdHeld, !self.cmdUsedForShortcut, let w = self.pointerWindow,
                      Session.pieWaits(from: downAt, to: self.pointerPoint) else { return }
                self.toolBubble = ToolBubble(window: w, point: self.pointerPoint, touch: false)
            }
        } else if let b = toolBubble, !b.touch {
            // Letting go of ⌘ confirms the slice the pointer moved toward as the ⌘ tool.
            if let t = toolPieHover, b.tools.contains(t) { setCmdTool(t, window: b.window); flashCmdTool(t) }
            toolBubble = nil
        }
    }
    /// KeyHost: another key went down while ⌘ was held (a shortcut, not a tool change).
    func keyPressedWithCmd() { cmdUsedForShortcut = true; if toolBubble?.touch == false { toolBubble = nil } }
    /// A trackpad scroll with ⌘ held is a Command-swipe (UI/Trackpad.swift), not a look for the
    /// ⌘ tool pie: the pie stays shut, or closes, for the rest of this ⌘ hold.
    func commandScrolled() {
        guard cmdHeld else { return }
        cmdUsedForShortcut = true
        if toolBubble?.touch == false { toolBubble = nil }
    }

    func showTouchToolBubble(_ w: ToolWindow, at point: CGPoint) { toolBubble = ToolBubble(window: w, point: point, touch: true) }

    /// A pick in the pie (a tap or click on a slice, ⌘ pie or touch pie): the tool becomes that
    /// window's pointer until Pointer is picked again, and the pie closes.
    func pickTool(_ t: EditTool) {
        guard let b = toolBubble, b.tools.contains(t) else { return }
        if b.touch {
            // The two-finger pie has no ⌘ to hold: the pick is the pointer until Pointer is picked.
            setTool(t, window: b.window)
            flashTool(t)
        } else {
            // The ⌘ pie (Tyrone, 2026-11-04): the pick is the ⌘ tool. While ⌘ stays down the
            // pointer IS that tool; let go of ⌘ and the Pointer (select, trim, drag-select) is back.
            setCmdTool(t, window: b.window)
            cmdUsedForShortcut = true            // the pie doesn't reopen during this hold
            flashCmdTool(t)
        }
        toolBubble = nil
    }

    /// The ⌘ pie's pick: the tool used while ⌘ is held; the window's main tool goes back to the Pointer.
    func setCmdTool(_ t: EditTool, window w: ToolWindow) {
        guard w.pieTools.contains(t) else { return }
        switch w {
        case .tracks:
            tracksTool = .pointer
            if t != .pointer { tracksCmdTool = t }
            trackTool = .pointer
        case .pianoRoll:
            rollTool = .pointer
            if t != .pointer { rollCmdTool = t }
        case .audioEditor:
            audioEditor.setPieTool(t)
        }
        ToolCursor.refresh()
    }

    /// The ⌘ pie waits for the pointer to stay put: moving more than this while ⌘ is held means
    /// the ⌘ tool is being used, not looked for.
    static let pieStillDistance: CGFloat = 6
    static func pieWaits(from a: CGPoint, to b: CGPoint) -> Bool {
        hypot(b.x - a.x, b.y - a.y) <= pieStillDistance
    }

    private func flashCmdTool(_ t: EditTool) {
        flash(t == .pointer ? "POINTER" : "⌘ \(t.rawValue) — HOLD ⌘ TO USE IT")
    }

    private func flashTool(_ t: EditTool) {
        flash(t == .pointer ? "POINTER" : "\(t.rawValue) — PICK POINTER IN THE TOOL PIE TO GO BACK")
    }

    // Marquee selections.
    @Published var tracksMarquee: MarqueeRange? = nil
    /// Pointer drag on empty lanes: the drag-select box (Model/RegionSelection.swift).
    @Published var rubberBand: RubberBand? = nil
    /// Dragging one region of a multi-selection: how far the others follow on screen.
    @Published var regionGroupDrag: RegionGroupDrag? = nil
    /// Two fingers are scrolling the Tracks area: a one-finger drag-select stands aside.
    var touchScrollActive = false
    /// The selection a drag-select started from (Shift keeps it), and whether a scroll took over.
    var rubberBandBase: Set<UUID>? = nil
    var rubberBandCancelled = false
    @Published var rollMarquee: MarqueeRange? = nil
    private var rangePlayToken = 0

    /// Click in a Marquee selection: play just that section, then stop.
    func playRange(_ m: MarqueeRange) {
        guard m.end > m.start else { return }
        rangePlayToken += 1
        let token = rangePlayToken
        engine.post(.locate(beats: m.start))
        engine.post(.play)
        let seconds = (m.end - m.start) * 60 / max(project.tempo, 1)
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self, self.rangePlayToken == token, self.engine.publishedTransport.playing else { return }
            self.engine.post(.stop)
        }
    }

    /// Double-click in a Marquee selection (Tracks area): cut the regions under it at both
    /// edges, so the section becomes its own region(s), and select the section's region.
    func isolateMarquee(_ m: MarqueeRange) {
        guard m.end > m.start else { return }
        edit("Split at selection") { p in
            for id in m.tracks { p.update(id) { t in t.split(at: m.start); t.split(at: m.end) } }
        }
        if let first = m.tracks.first, let r = project.track(first)?.regions.first(where: { abs($0.startBeats - m.start) < 1e-6 }) {
            selectedRegionID = r.id
        }
        tracksMarquee = nil
    }

    /// Option-drag (Pointer): a copy of the region lands where it was dropped; the original stays.
    func copyRegion(_ id: UUID, fromTrack trackID: UUID, rows: Int, toBeat: Double) {
        let shown = project.arrangeTracks
        guard let from = shown.firstIndex(where: { $0.id == trackID }),
              var copy = shown[from].regions.first(where: { $0.id == id }) else { return }
        let to = from + rows
        guard shown.indices.contains(to), shown[to].kind == shown[from].kind else {
            flash("A COPY CAN ONLY GO ON A TRACK OF THE SAME KIND"); return
        }
        let start = snapBeat(toBeat)
        guard start != copy.startBeats || rows != 0 else { return }   // dropped where it started: nothing to copy
        copy.id = UUID()
        copy.startBeats = start
        for i in copy.notes.indices { copy.notes[i].id = UUID() }
        let target = shown[to].id
        edit("Copy region") { $0.update(target) { $0.regions.append(copy) } }
        selectedRegionID = copy.id
        growSong(to: copy.endBeats)
    }

    /// Pencil in the Tracks area: a new empty region (MIDI on a MIDI track, audio on an audio
    /// track — an empty audio region is a placeholder to record or paste into).
    func addEmptyRegion(trackID: UUID, startBeat: Double, lengthBeats: Double) {
        guard let t = project.track(trackID), t.kind == .midi || t.kind == .audio else { return }
        let start = snapBeat(startBeat)
        let length = max(Region.minimumLengthBeats, lengthBeats)
        let r = Region(kind: t.kind == .midi ? .midi : .audio, name: t.name, startBeats: start, lengthBeats: length)
        edit("Pencil region") { $0.update(trackID) { $0.regions.append(r) } }
        selectedRegionID = r.id
        growSong(to: r.endBeats)
    }

    /// Fade tool: drag in from a region's edge. Lengths are clamped so the fades never overlap.
    func setFade(_ id: UUID, trackID: UUID, fadeIn: Double? = nil, fadeOut: Double? = nil, commit: Bool) {
        func apply(_ r: inout Region) {
            if let f = fadeIn { r.fadeInBeats = min(max(0, f), r.lengthBeats - r.fadeOutBeats) }
            if let f = fadeOut { r.fadeOutBeats = min(max(0, f), r.lengthBeats - r.fadeInBeats) }
        }
        if commit { edit("Fade") { $0.update(trackID) { $0.update(region: id, apply) } } }
        else { liveEdit { $0.update(trackID) { $0.update(region: id, apply) } } }
        if let r = project.track(trackID)?.region(id) {
            if fadeIn != nil { showReadout(trackID, "Fade In", String(format: "%.2f beats", r.fadeInBeats)) }
            if fadeOut != nil { showReadout(trackID, "Fade Out", String(format: "%.2f beats", r.fadeOutBeats)) }
        }
    }

    /// Scissors in the piano roll: cut one note in two at `atContentBeat` (region-content beats).
    func splitNote(_ noteID: UUID, regionID: UUID, trackID: UUID, atContentBeat b: Double) {
        splitNotes([noteID], regionID: regionID, trackID: trackID, atContentBeat: b)
    }

    /// Scissors on a selection: every one of `noteIDs` that crosses beat `b` is cut there, in
    /// one undo step. Each cut makes a new note (same pitch and velocity) that plays its own
    /// note-on, so a note cut twice sounds three times. Notes the cut misses are left alone.
    func splitNotes(_ noteIDs: Set<UUID>, regionID: UUID, trackID: UUID, atContentBeat b: Double) {
        updateNotes(regionID: regionID, trackID: trackID, commit: false) { notes in
            var pieces: [MidiNote] = []
            for i in notes.indices where noteIDs.contains(notes[i].id) {
                let n = notes[i]
                guard b > n.startBeats + 1e-6, b < n.endBeats - 1e-6 else { continue }
                var right = n
                right.id = UUID()
                right.startBeats = b
                right.lengthBeats = n.endBeats - b
                notes[i].lengthBeats = b - n.startBeats
                pieces.append(right)
            }
            notes.append(contentsOf: pieces)
        }
        updateNotes(regionID: regionID, trackID: trackID, commit: true) { _ in }
    }

    /// Double-click in a piano-roll Marquee: cut every note crossing its edges, so the section's
    /// notes stand on their own, and select them.
    func isolateRollMarquee(_ m: MarqueeRange, regionID: UUID, trackID: UUID, contentOffset: Double) {
        let a = m.start - contentOffset, b = m.end - contentOffset
        updateNotes(regionID: regionID, trackID: trackID, commit: false) { notes in
            for edge in [a, b] {
                for i in notes.indices where notes[i].startBeats < edge - 1e-6 && notes[i].endBeats > edge + 1e-6 {
                    var right = notes[i]
                    right.id = UUID()
                    right.startBeats = edge
                    right.lengthBeats = notes[i].endBeats - edge
                    notes[i].lengthBeats = edge - notes[i].startBeats
                    notes.append(right)
                }
            }
        }
        updateNotes(regionID: regionID, trackID: trackID, commit: true) { _ in }
        if let r = project.track(trackID)?.region(regionID) {
            selectedNoteIDs = Set(r.notes.filter { $0.startBeats >= a - 1e-6 && $0.endBeats <= b + 1e-6 }.map(\.id))
        }
        rollMarquee = nil
    }

    /// Where a scissors cut lands: the nearest snap line, or exactly under the finger when the
    /// snap is off ("(none)").
    func scissorsBeat(_ beat: Double) -> Double { snapBeat(beat) }

    func splitRegion(trackID: UUID, atBeat: Double) {
        let cut = scissorsBeat(atBeat)          // snap first: never read `project` inside an edit
        edit("Split region") { $0.update(trackID) { $0.split(at: cut) } }
    }

    /// ⌥-drag on a clip's start or end grabber: stretch the clip and its notes. `original` is
    /// the clip as it was when the drag began, so the stretch never compounds.
    func stretchRegion(_ id: UUID, trackID: UUID, original: Region, leftEdgeTo: Double? = nil, rightEdgeTo: Double? = nil, commit: Bool) {
        var start = original.startBeats, end = original.endBeats
        if let l = leftEdgeTo { start = min(snapBeat(l), end - Region.minimumLengthBeats) }
        if let r = rightEdgeTo { end = max(snapBeat(r), start + Region.minimumLengthBeats) }
        var new = original.stretched(toStart: max(0, start), end: end)
        if original.kind == .audio {
            // Flex Time: the audio fills the new length, pitch kept. Done through Follow Tempo
            // (Model/FlexTimeEdits.swift): its own tempo scales with the length, no new file.
            guard project.settings.flexMode.flexOn else {
                if commit { flash("FLEX IS OFF — TURN IT ON IN SETTINGS › PROJECT › FLEX") }
                return
            }
            let f = (end - max(0, start)) / max(original.lengthBeats, 1e-9)
            new = original
            new.rescaleContent(by: f)
            new.startBeats = max(0, start)
            new.lengthBeats = end - max(0, start)
            new.sourceTempo = (original.followsTempo ? original.sourceTempo : project.tempo) * f
            new.followTempo = true
        }
        if commit { edit("Stretch region") { $0.update(trackID) { $0.update(region: id) { $0 = new } } } }
        else { liveEdit { $0.update(trackID) { $0.update(region: id) { $0 = new } } } }
        growSong(to: new.endBeats)
    }

    func renameRegion(_ id: UUID, trackID: UUID, _ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        edit("Rename region") { $0.update(trackID) { $0.update(region: id) { $0.name = trimmed } } }
    }

    func deleteRegion(_ id: UUID, trackID: UUID) {
        edit("Delete region") { $0.update(trackID) { $0.regions.removeAll { $0.id == id } } }
        if selectedRegionID == id { selectedRegionID = nil }
    }

    func setRegionMuted(_ id: UUID, trackID: UUID, _ muted: Bool) {
        edit(muted ? "Mute region" : "Unmute region") { $0.update(trackID) { $0.update(region: id) { $0.muted = muted } } }
    }

    func setLaneHeight(_ height: Double) {
        let h = min(max(height, 32), 200)
        project.tracks.indices.forEach { project.tracks[$0].laneHeight = h }
        structureVersion += 1
    }

    func growSong(to beat: Double) {
        let bars = Int((beat / beatsPerBar).rounded(.up)) + 4
        if bars > project.lengthBars { project.lengthBars = bars }
    }

    /// Copies an audio file into Documents/Audio, registers it and places a region at `beat`
    /// on `trackID` (or on a new audio track when nil).
    func importAudio(from url: URL, trackID: UUID?, atBeat: Double) {
        guard let clip = copyAudioIntoProject(url) else { return }
        let length = clip.lengthBeats(tempo: project.tempo)
        let region = Region(kind: .audio, name: clip.name, startBeats: snapBeat(atBeat), lengthBeats: max(Region.minimumLengthBeats, length),
                            audioClipID: clip.id)
        edit("Import \(clip.name)") { p in
            p.audioClips.append(clip)
            if let trackID, let t = p.track(trackID), t.kind == .audio {
                p.update(trackID) { $0.regions.append(region) }
            } else {
                var track = Track(name: clip.name.uppercased(), kind: .audio)
                track.color = TrackColor.allCases[p.tracks.count % TrackColor.allCases.count]
                track.regions = [region]
                p.tracks.append(track)
            }
        }
        selectedRegionID = region.id
        growSong(to: region.endBeats)
        flash("\(clip.name.uppercased()) IMPORTED")
        processNewAudio(regionIDs: [region.id])      // Settings › Project › Flex
    }

    /// Copies an audio file into the project's Audio folder and describes it (the caller has
    /// any security scope open). Says what went wrong and returns nil when it can't.
    private func copyAudioIntoProject(_ url: URL) -> AudioClip? {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let info = AudioClipStore.describe(url) else { flash("COULDN'T READ \(url.lastPathComponent.uppercased())"); return nil }
        let clipID = UUID()
        let fileName = "\(clipID.uuidString).\(url.pathExtension.isEmpty ? "wav" : url.pathExtension)"
        let target = store.audioFolder.appendingPathComponent(fileName)
        do {
            try FileManager.default.copyItem(at: url, to: target)
        } catch {
            flash("IMPORT FAILED: \(error.localizedDescription)")
            return nil
        }
        return AudioClip(id: clipID, name: url.deletingPathExtension().lastPathComponent, fileName: fileName,
                         sampleRate: info.sampleRate, frames: info.frames, channels: info.channels)
    }

    /// A Sample Folder dropped from the Library: its sounds end to end from `atBeat` on one
    /// audio track (`trackID` if it is an audio track, else a new one named `newTrackName`),
    /// as one undo step. Returns how many were placed.
    @discardableResult
    func importAudioFiles(_ urls: [URL], trackID: UUID?, atBeat: Double, newTrackName: String) -> Int {
        let clips = urls.compactMap { copyAudioIntoProject($0) }
        guard !clips.isEmpty else { return 0 }
        let regions = Session.endToEnd(clips.map { ($0.id, $0.name, max(Region.minimumLengthBeats, $0.lengthBeats(tempo: project.tempo))) },
                                       from: snapBeat(atBeat))
        edit("Import \(newTrackName)") { p in
            p.audioClips.append(contentsOf: clips)
            if let trackID, let t = p.track(trackID), t.kind == .audio {
                p.update(trackID) { $0.regions.append(contentsOf: regions) }
            } else {
                var track = Track(name: newTrackName, kind: .audio)
                track.color = TrackColor.allCases[p.tracks.count % TrackColor.allCases.count]
                track.regions = regions
                p.tracks.append(track)
            }
        }
        selectedRegionID = regions.first?.id
        if let end = regions.last?.endBeats { growSong(to: end) }
        flash("\(clips.count) SOUND\(clips.count == 1 ? "" : "S") FROM \(newTrackName) PLACED")
        processNewAudio(regionIDs: regions.map(\.id))      // Settings › Project › Flex
        return clips.count
    }

    /// Regions laid end to end from `start`, in order (clip id, name, length in beats).
    static func endToEnd(_ items: [(UUID, String, Double)], from start: Double) -> [Region] {
        var beat = start
        return items.map { item in
            let r = Region(kind: .audio, name: item.1, startBeats: beat, lengthBeats: item.2, audioClipID: item.0)
            beat += item.2
            return r
        }
    }

    // MARK: Plug-in windows

    /// The stock descriptor behind a slot or instrument instance, if it is a built-in.
    func stockDescriptor(for instanceID: UUID) -> StockDescriptor? {
        for c in project.allChannels {
            if let found = c.rack.slot(withInstance: instanceID) { return found.slot.stockDescriptor }
            if let inst = c.instrument, inst.instanceID == instanceID, let t = inst.source.internalTypeID { return StockCatalog.descriptor(for: t) }
        }
        return nil
    }

    /// Opens a plug-in's own window in the Plug-ins dock (like Logic for iPad: the plug-in
    /// takes over that pane, the other docks make room, the Play Surface stays at the bottom).
    func openPluginWindow(_ instanceID: UUID) {
        // The window shows the running instance: if its track's plug-ins were left unloaded
        // (Only Load Plug-ins Needed for Playback, or a frozen track), load them now, or a
        // built-in like PRISM EQ would open on "NOT LOADED".
        if let owner = project.allChannels.first(where: { c in
            c.rack.slot(withInstance: instanceID) != nil || c.instrument?.instanceID == instanceID
        })?.id, engine.deferredPluginTracks.contains(owner) {
            engine.deferredPluginTracks.remove(owner)
            engine.apply(project)
            structureVersion += 1
        }
        openPluginWindows.removeAll { $0 == instanceID }
        openPluginWindows.append(instanceID)
        pluginAreaOpen = true
        rackInFront = false
        // The docked rack's full screen belongs to the rack; a plug-in window has its own ⤢.
        // Any other dock filling the screen (the mixer, the editor) would hide the window it
        // was asked to open, so the layout comes back, as Logic does for a new window.
        if maximizedDock != nil { maximizedDock = nil }
    }

    func closePluginWindow(_ instanceID: UUID) {
        openPluginWindows.removeAll { $0 == instanceID }
        if openPluginWindows.isEmpty { pluginWindowFullScreen = false }
        // A plug-in window opened from the docked rack: closing it goes back to the rack.
        if openRackChannelID != nil { rackInFront = true }
    }

    func hideAllPluginWindows() { openPluginWindows.removeAll(); pluginWindowFullScreen = false }

    /// ⤢ in a plug-in window's header: the plug-in covers the whole screen; ⤡ puts it back in
    /// the Plug-ins dock. (One place at a time: an AUv3's own view can only be shown once.)
    @Published var pluginWindowFullScreen = false
    func togglePluginWindowFullScreen() {
        guard !openPluginWindows.isEmpty else { pluginWindowFullScreen = false; return }
        pluginWindowFullScreen.toggle()
    }

    func flash(_ message: String) {
        transientMessage = message
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            if self?.transientMessage == message { self?.transientMessage = nil }
        }
    }

    func removeEffect(channelID: UUID, at index: Int) {
        edit("Remove effect") { p in p.update(channelID) { try? $0.rack.remove(at: index) } }
    }

    func moveEffect(channelID: UUID, from: Int, to: Int) {
        edit("Reorder rack") { p in p.update(channelID) { try? $0.rack.move(from: from, to: to) } }
    }

    func setBypass(channelID: UUID, at index: Int, _ bypassed: Bool) {
        edit(bypassed ? "Bypass" : "Enable") { p in p.update(channelID) { try? $0.rack.setBypassed(bypassed, at: index) } }
        let name = project.track(channelID).flatMap { $0.rack.slots.indices.contains(index) ? $0.rack.slots[index]?.displayName : nil }
        showReadout(channelID, (name ?? "Slot \(index + 1)") + " · Bypass", bypassed ? "ON" : "OFF")
    }

    func setChainBypass(channelID: UUID, _ bypassed: Bool) {
        edit(bypassed ? "Bypass rack" : "Enable rack") { p in p.update(channelID) { $0.rack.chainBypassed = bypassed } }
        showReadout(channelID, "Rack Bypass", bypassed ? "ON" : "OFF")
    }

    func clearRack(channelID: UUID) {
        edit("Clear rack") { p in p.update(channelID) { t in for i in Rack.efxRange { t.rack.slots[i] = nil } } }   // the Efx Rack only
    }

    func saveChain(channelID: UUID, name: String) {
        guard let t = project.track(channelID) else { return }
        let preset = ChainPreset(name: name, rack: t.rack)
        do {
            try store.saveChain(preset)
            edit("Name chain") { p in p.update(channelID) { $0.rack.chainPresetName = name } }
        } catch {
            lastSaveError = error.localizedDescription
        }
    }

    /// Recall with fresh instance IDs: the other track keeps its own modules.
    func recallChain(_ chain: ChainPreset, channelID: UUID) {
        edit("Recall chain \(chain.name)") { p in p.update(channelID) { t in
            var r = chain.makeRack()
            for i in Rack.quickRange where t.rack.slots.indices.contains(i) { r.slots[i] = t.rack.slots[i] }   // Quick Track FX stay
            t.rack = r
        } }
    }

    // MARK: Tracks

    func addTrack(kind: TrackKind) {
        edit("Add track") { p in
            let n = p.tracks.count + 1
            var t = Track(name: kind == .midi ? "MIDI \(n)" : "AUDIO \(n)", kind: kind)
            t.color = kind == .midi ? .green : .blue          // audio blue, MIDI green by default
            p.tracks.append(t)
        }
    }

    // MARK: Control bar readout (Logic): the value being changed shows in the top display

    /// Its own small object, so a pan drag redraws only the display, not the app.
    let readout = ReadoutLive()

    /// "VOCALS · Pan" / "R12": shown in the top-bar display while it changes, then the
    /// playhead position comes back.
    /// A plug-in knob: "MIDI 1 · ECHO · TIME" / "250.0 ms".
    private func readoutForParameter(instance: UUID, id: ParameterID, value: Double) {
        for c in project.allChannels {
            if let f = c.rack.slot(withInstance: instance), let spec = f.slot.automationSpec(id) {
                readout.show(title: "\(c.name) · \(f.slot.displayName) · \(spec.label)", value: spec.formatted(value)); return
            }
            if let f = c.midiRack.slot(withInstance: instance), let spec = f.slot.midiDescriptor?.spec(id) {
                readout.show(title: "\(c.name) · \(f.slot.displayName) · \(spec.label)", value: spec.formatted(value)); return
            }
            if let inst = c.instrument, inst.instanceID == instance, let spec = inst.automationSpec(id) {
                readout.show(title: "\(c.name) · \(inst.displayName) · \(spec.label)", value: spec.formatted(value)); return
            }
            if c.id == instance, let spec = DeskModule.descriptor.spec(id) {
                readout.show(title: "\(c.name) · \(spec.label)", value: spec.formatted(value)); return
            }
            if c.id == instance, let p = ConsoleEStock.stripParameter(id) {
                readout.show(title: "\(c.name) · CONSOLE E · \(p.spec.name.uppercased())", value: ConsoleEStock.text(p, Float(value))); return
            }
        }
    }

    /// A control on a plug-in's own face (Red Clip, Console E, MS26, BreakBoss, any AUv3):
    /// "BASS · MS26 · CUTOFF" / "6.20". An AUv3 only while its window is open, so a unit that
    /// moves its own parameters (LFOs, macros) never takes over the display.
    func readoutForPluginFace(instance: UUID, name: String, value: String) {
        for c in project.allChannels {
            var slotName: String?
            var external = false
            if let f = c.rack.slot(withInstance: instance) { slotName = f.slot.displayName; external = f.slot.source.isExternal }
            else if let f = c.midiRack.slot(withInstance: instance) { slotName = f.slot.displayName; external = f.slot.source.isExternal }
            else if let i = c.instrument, i.instanceID == instance { slotName = i.displayName; external = i.source.isExternal }
            guard let slotName else { continue }
            if external && !openPluginWindows.contains(instance) { return }
            readout.show(title: "\(c.name) · \(slotName) · \(name)", value: value)
            return
        }
    }

    func showReadout(_ channelID: UUID?, _ what: String, _ value: String) {
        let name = channelID.flatMap { project.track($0)?.name }
        readout.show(title: name.map { "\($0) · \(what)" } ?? what, value: value)
    }

    // MARK: Track header menu: icon, header buttons, Freeze

    /// Change Icon: the choices (SF Symbols), shown in place of the ♫ in the header.
    static let trackIcons: [String] = ["music.note", "pianokeys", "guitars", "mic", "music.mic", "headphones", "speaker.wave.2",
                                       "waveform", "metronome", "music.quarternote.3", "tuningfork", "dial.medium",
                                       "slider.vertical.3", "bolt", "flame", "sparkles", "star", "heart", "moon", "sun.max", "cloud",
                                       "hifispeaker", "radio", "tv", "gamecontroller", "person", "person.2", "hand.raised", "music.note.list"]

    func setTrackIcon(_ trackID: UUID, _ icon: String?) {
        edit("Track icon") { $0.update(trackID) { $0.icon = icon } }
    }

    /// Configure Track Header: which buttons every track header shows (Logic's list).
    enum HeaderButton: String, CaseIterable, Codable { case mute = "Mute", solo = "Solo", record = "Record Enable", input = "Input Monitoring", freeze = "Freeze" }
    static let defaultHeaderButtons: Set<HeaderButton> = [.mute, .solo, .record, .input]
    private static let headerKey = "trackheader.buttons"
    @Published var headerButtons: Set<HeaderButton> = Session.loadHeaderButtons() {
        didSet { UserDefaults.standard.set(headerButtons.map(\.rawValue), forKey: Session.headerKey) }
    }
    private static func loadHeaderButtons() -> Set<HeaderButton> {
        guard let raw = UserDefaults.standard.stringArray(forKey: headerKey) else { return defaultHeaderButtons }
        return Set(raw.compactMap(HeaderButton.init(rawValue:)))
    }
    func toggleHeaderButton(_ b: HeaderButton) {
        if headerButtons.contains(b) { headerButtons.remove(b) } else { headerButtons.insert(b) }
    }

    /// New Software Instrument: a MIDI track, selected, with Quick Track open on its
    /// Instrument slot so the instrument can be picked right away.
    func addSoftwareInstrumentTrack() {
        addTrack(kind: .midi)
        if let t = project.tracks.last { select(t.id) }
        pluginTab = 0
        if !pluginAreaOpen { pluginAreaOpen = true }
    }

    /// The song beats a track's freeze covers: from the start to its last region's end plus a
    /// two-second tail (reverbs, delays, releases).
    func freezeFrames(for track: Track) -> Int64 {
        let lastEnd = track.regions.filter { !$0.muted }.map(\.endBeats).max() ?? 0
        guard lastEnd > 0 else { return 0 }
        return Int64((lastEnd * 60 / max(project.tempo, 1) + 2.0) * engine.sampleRate)
    }

    /// Freeze: renders the track after its plug-ins (before fader, pan and sends) and plays
    /// that instead; its instrument, MIDI FX, regions and plug-ins stop using the CPU. Again on a
    /// frozen track = Unfreeze.
    func toggleFreeze(_ trackID: UUID) {
        guard let t = project.track(trackID), t.kind == .audio || t.kind == .midi else { return }
        if t.frozenClipID != nil { unfreeze(trackID); return }
        let frames = freezeFrames(for: t)
        guard frames > 0 else { flash("NOTHING TO FREEZE ON \(t.name)"); return }
        guard beginRender("FREEZING \(t.name)") else { return }
        var withStates = project
        engine.collectPluginStates(into: &withStates)       // plug-ins come back as they were
        project = withStates
        var straight = withStates
        straight.transport.loopEnabled = false            // the render runs straight through, Cycle or not
        let clipID = UUID()
        try? FileManager.default.createDirectory(at: store.audioFolder, withIntermediateDirectories: true)
        let url = store.audioFolder.appendingPathComponent("\(clipID.uuidString).wav")
        engine.renderTrack(trackID, preRack: false, fromBeat: 0, frames: frames, to: url, using: straight, restore: withStates,
                           progress: { [weak self] p in self?.renderProgress(p) }) { [self] ok in
            endRender()
            guard ok else { try? FileManager.default.removeItem(at: url); flash("FREEZE FAILED"); return }
            let clip = AudioClip(id: clipID, name: "\(t.name) FREEZE", fileName: url.lastPathComponent,
                                 sampleRate: engine.sampleRate, frames: frames, channels: 2)
            edit("Freeze \(t.name)") { p in
                p.audioClips.append(clip)
                p.update(trackID) { $0.frozenClipID = clipID }
            }
            flash("\(t.name) FROZEN")
        }
    }

    func unfreeze(_ trackID: UUID) {
        guard let t = project.track(trackID), let clipID = t.frozenClipID else { return }
        edit("Unfreeze \(t.name)") { p in
            p.update(trackID) { $0.frozenClipID = nil }
            p.audioClips.removeAll { $0.id == clipID }
        }
        flash("\(t.name) UNFROZEN")
    }

    // MARK: Region menu: Bounce in Place, Join, color

    func setRegionColor(_ regionID: UUID, trackID: UUID, _ color: TrackColor?) {
        edit("Region color") { $0.update(trackID) { $0.update(region: regionID) { $0.color = color } } }
    }

    /// Bounce in Place: the region through the track's plug-ins to audio, on a new audio track
    /// right under it; the original region is muted (Logic's default).
    func bounceInPlace(_ regionID: UUID, trackID: UUID) {
        guard let t = project.track(trackID), let r = t.region(regionID), t.kind != .bus else { return }
        guard t.frozenClipID == nil else { flash("UNFREEZE \(t.name) FIRST"); return }
        let frames = Int64(r.lengthBeats * 60 / max(project.tempo, 1) * engine.sampleRate)
        guard frames > 0 else { return }
        guard beginRender("BOUNCING \(r.name.uppercased())") else { return }
        var live = project
        engine.collectPluginStates(into: &live)
        project = live
        var solo = live
        solo.transport.loopEnabled = false
        solo.update(trackID) { tt in for i in tt.regions.indices where tt.regions[i].id != regionID { tt.regions[i].muted = true } }
        let clipID = UUID()
        try? FileManager.default.createDirectory(at: store.audioFolder, withIntermediateDirectories: true)
        let url = store.audioFolder.appendingPathComponent("\(clipID.uuidString).wav")
        engine.renderTrack(trackID, preRack: false, fromBeat: r.startBeats, frames: frames, to: url, using: solo, restore: live,
                           progress: { [weak self] p in self?.renderProgress(p) }) { [self] ok in
            endRender()
            guard ok else { try? FileManager.default.removeItem(at: url); flash("BOUNCE FAILED"); return }
            let clip = AudioClip(id: clipID, name: "\(r.name) BNC", fileName: url.lastPathComponent, sampleRate: engine.sampleRate, frames: frames, channels: 2)
            var newTrack = Track(name: "\(t.name) BNC", kind: .audio)
            newTrack.color = t.color
            newTrack.regions = [Region(kind: .audio, name: clip.name, startBeats: r.startBeats, lengthBeats: r.lengthBeats, audioClipID: clipID)]
            edit("Bounce in Place") { p in
                p.audioClips.append(clip)
                p.update(trackID) { $0.update(region: regionID) { $0.muted = true } }
                let at = (p.tracks.firstIndex { $0.id == trackID } ?? (p.tracks.count - 1)) + 1
                p.tracks.insert(newTrack, at: min(at, p.tracks.count))
            }
            flash("BOUNCED TO \(newTrack.name)")
        }
    }

    /// The regions Join would merge on a track: every region the Marquee selection touches.
    func joinCandidates(trackID: UUID) -> [Region] {
        guard let m = tracksMarquee, m.tracks.contains(trackID), let t = project.track(trackID) else { return [] }
        return t.sortedRegions.filter { $0.endBeats > m.start && $0.startBeats < m.end }
    }

    /// Join: the regions in the Marquee selection become one. MIDI notes merge exactly as they
    /// play (loops unrolled); audio is rendered (the regions alone, before the plug-ins).
    func joinRegions(trackID: UUID) {
        let parts = joinCandidates(trackID: trackID)
        guard parts.count >= 2, let t = project.track(trackID) else { flash("SELECT TWO OR MORE REGIONS WITH THE MARQUEE TOOL"); return }
        guard Set(parts.map(\.kind)).count == 1 else { flash("JOIN: ALL MIDI OR ALL AUDIO"); return }
        let start = parts.map(\.startBeats).min() ?? 0, end = parts.map(\.endBeats).max() ?? 0
        let ids = Set(parts.map(\.id))
        if parts[0].kind == .midi {
            let joined = Session.joinedMidiRegion(parts)
            edit("Join") { p in p.update(trackID) { tt in tt.regions.removeAll { ids.contains($0.id) }; tt.regions.append(joined) } }
            selectedRegionID = joined.id
            tracksMarquee = nil
            return
        }
        let frames = Int64((end - start) * 60 / max(project.tempo, 1) * engine.sampleRate)
        guard beginRender("JOINING \(parts.count) REGIONS") else { return }
        var live = project
        engine.collectPluginStates(into: &live)
        project = live
        var only = live
        only.transport.loopEnabled = false
        only.update(trackID) { tt in for i in tt.regions.indices where !ids.contains(tt.regions[i].id) { tt.regions[i].muted = true } }
        let clipID = UUID()
        try? FileManager.default.createDirectory(at: store.audioFolder, withIntermediateDirectories: true)
        let url = store.audioFolder.appendingPathComponent("\(clipID.uuidString).wav")
        engine.renderTrack(trackID, preRack: true, fromBeat: start, frames: frames, to: url, using: only, restore: live,
                           progress: { [weak self] p in self?.renderProgress(p) }) { [self] ok in
            endRender()
            guard ok else { try? FileManager.default.removeItem(at: url); flash("JOIN FAILED"); return }
            let clip = AudioClip(id: clipID, name: "\(parts[0].name) JOIN", fileName: url.lastPathComponent, sampleRate: engine.sampleRate, frames: frames, channels: 2)
            let joined = Region(kind: .audio, name: parts[0].name, startBeats: start, lengthBeats: end - start, audioClipID: clipID)
            edit("Join") { p in
                p.audioClips.append(clip)
                p.update(trackID) { tt in tt.regions.removeAll { ids.contains($0.id) }; tt.regions.append(joined) }
            }
            selectedRegionID = joined.id
            tracksMarquee = nil
            flash("JOINED \(parts.count) REGIONS ON \(t.name)")
        }
    }

    /// MIDI Join: one region from the first start to the last end holding every note as heard.
    static func joinedMidiRegion(_ parts: [Region]) -> Region {
        let start = parts.map(\.startBeats).min() ?? 0, end = parts.map(\.endBeats).max() ?? 0
        var r = Region(kind: .midi, name: parts.sorted { $0.startBeats < $1.startBeats }.first?.name ?? "MIDI", startBeats: start, lengthBeats: end - start)
        r.notes = parts.filter { !$0.muted }.flatMap { $0.playedNotes() }.map { n in
            var m = n; m.id = UUID(); m.startBeats = n.startBeats - start; return m
        }.sorted { $0.startBeats < $1.startBeats }
        return r
    }

    // MARK: Workspace menu: Insert Silence, Delete Section

    /// The section the workspace menu works on: the Marquee selection, else the cycle range.
    var editSection: (start: Double, end: Double)? {
        if let m = tracksMarquee, m.end > m.start { return (m.start, m.end) }
        let tr = project.transport
        if tr.loopEnabled, tr.loopEndBeats > tr.loopStartBeats { return (tr.loopStartBeats, tr.loopEndBeats) }
        return nil
    }

    /// Insert Silence: everything from the section's start moves later by its length (regions
    /// crossing the start are cut there first; automation moves too).
    func insertSilence() {
        guard let sec = editSection else { flash("SELECT A SECTION WITH THE MARQUEE TOOL OR SET THE CYCLE"); return }
        let len = sec.end - sec.start
        edit("Insert Silence") { p in
            for i in p.tracks.indices { Session.insertSilence(&p.tracks[i], at: sec.start, length: len) }
            p.lengthBars += Int((len / Double(max(p.timeSignature.beatsPerBar, 1))).rounded(.up))
        }
        tracksMarquee = nil
    }

    /// Delete Section: what is inside the section goes, everything after it moves earlier to
    /// close the gap (regions crossing its edges are cut there first; automation too).
    func deleteSection() {
        guard let sec = editSection else { flash("SELECT A SECTION WITH THE MARQUEE TOOL OR SET THE CYCLE"); return }
        edit("Delete Section") { p in
            for i in p.tracks.indices { Session.deleteSection(&p.tracks[i], from: sec.start, to: sec.end) }
        }
        tracksMarquee = nil
    }

    /// Cut every region crossing `beat` (bounded, in case a cut is refused).
    static func cutAll(_ t: inout Track, at beat: Double) {
        var guardCount = 0
        while guardCount < 64, t.regions.contains(where: { $0.startBeats < beat - 1e-9 && $0.endBeats > beat + 1e-9 }) {
            let before = t.regions.count
            t.split(at: beat)
            if t.regions.count == before { break }
            guardCount += 1
        }
    }

    static func insertSilence(_ t: inout Track, at start: Double, length len: Double) {
        guard len > 0 else { return }
        cutAll(&t, at: start)
        for i in t.regions.indices where t.regions[i].startBeats >= start - 1e-9 { t.regions[i].startBeats += len }
        for k in t.automation.indices {
            for j in t.automation[k].points.indices where t.automation[k].points[j].beat >= start { t.automation[k].points[j].beat += len }
        }
    }

    static func deleteSection(_ t: inout Track, from start: Double, to end: Double) {
        let len = end - start
        guard len > 0 else { return }
        cutAll(&t, at: start)
        cutAll(&t, at: end)
        t.regions.removeAll { $0.startBeats >= start - 1e-9 && $0.endBeats <= end + 1e-9 }
        for i in t.regions.indices where t.regions[i].startBeats >= end - 1e-9 { t.regions[i].startBeats -= len }
        for k in t.automation.indices {
            t.automation[k].points.removeAll { $0.beat > start && $0.beat < end }
            for j in t.automation[k].points.indices where t.automation[k].points[j].beat >= end { t.automation[k].points[j].beat -= len }
        }
    }

    // MARK: Piano roll menu: Quantize, Velocity, Nudge (Transpose: transposeSelectedNotes)

    /// The notes a roll command works on: the selection, or every note when none is selected.
    private func rollTargets(_ r: Region) -> Set<UUID> {
        selectedNoteIDs.isEmpty ? Set(r.notes.map(\.id)) : selectedNoteIDs
    }

    /// Quantize: note starts to the nearest `step` (song beats, the roll's snap).
    func quantizeNotes(regionID: UUID, trackID: UUID, step: Double) {
        guard step > 0, let r = project.track(trackID)?.region(regionID) else { return }
        let ids = rollTargets(r)
        edit("Quantize") { p in
            p.update(trackID) { $0.update(region: regionID) { r in
                for i in r.notes.indices where ids.contains(r.notes[i].id) {
                    let song = r.startBeats + r.notes[i].startBeats - r.offsetBeats
                    let q = (song / step).rounded() * step
                    r.notes[i].startBeats = max(0, q - r.startBeats + r.offsetBeats)
                }
            } }
        }
    }

    /// Nudge: the notes move by `beats` (one grid step left or right).
    func nudgeNotes(regionID: UUID, trackID: UUID, by beats: Double) {
        guard let r = project.track(trackID)?.region(regionID) else { return }
        let ids = rollTargets(r)
        edit(beats < 0 ? "Nudge left" : "Nudge right") { p in
            p.update(trackID) { $0.update(region: regionID) { r in
                for i in r.notes.indices where ids.contains(r.notes[i].id) { r.notes[i].startBeats = max(0, r.notes[i].startBeats + beats) }
            } }
        }
    }

    /// Velocity: every target note to `value` (1…127); live while the slider moves, one undo
    /// step when it lets go.
    func setNoteVelocity(regionID: UUID, trackID: UUID, value: Int, commit: Bool) {
        guard let r = project.track(trackID)?.region(regionID) else { return }
        let ids = rollTargets(r), v = max(1, min(127, value))
        updateNotes(regionID: regionID, trackID: trackID, commit: commit) { notes in
            for i in notes.indices where ids.contains(notes[i].id) { notes[i].velocity = v }
        }
        showReadout(trackID, "Velocity", "\(v)")
    }

    // MARK: Context menus (right-click, two-finger click / tap, touch-and-hold) — Logic's menus

    /// Cut / Copy keep one region here; Paste puts a copy back (new IDs) on a track of its kind.
    struct ClipboardRegion {
        var region: Region; var kind: TrackKind
        /// The rest of a multi-region Copy / Cut: each with its track offset (rows) from `region`'s.
        var others: [(region: Region, kind: TrackKind, rows: Int)] = []
    }
    /// A track rename asked for from its menu (the Tracks area shows the name box).
    @Published var renameTrackRequest: UUID? = nil
    /// Track menu › Save Patch: the tracks waiting for a patch name (Model/TrackSelection.swift).
    @Published var savePatchTracksRequest: [UUID]? = nil
    @Published var regionClipboard: ClipboardRegion? = nil

    func copyRegionToClipboard(_ id: UUID, trackID: UUID) {
        if selectedRegionIDs.count > 1, selectedRegionIDs.contains(id) { copySelectedRegions(); return }
        guard let t = project.track(trackID), let r = t.region(id) else { return }
        regionClipboard = ClipboardRegion(region: r, kind: t.kind)
        flash("COPIED \(r.name.uppercased())")
    }

    func cutRegion(_ id: UUID, trackID: UUID) {
        if selectedRegionIDs.count > 1, selectedRegionIDs.contains(id) { copySelectedRegions(); deleteSelectedRegions(); return }
        copyRegionToClipboard(id, trackID: trackID)
        deleteRegion(id, trackID: trackID)
    }

    /// Paste onto `trackID` if it is the right kind, else the selected track, else the first
    /// track of that kind; at `atBeat` (snapped).
    func pasteRegion(onTrack trackID: UUID?, atBeat: Double) {
        guard let clip = regionClipboard else { flash("NOTHING TO PASTE"); return }
        let candidates = [trackID, selectedChannelID].compactMap { $0 }
        guard let target = candidates.first(where: { project.track($0)?.kind == clip.kind })
                ?? project.tracks.first(where: { $0.kind == clip.kind })?.id else {
            flash("NO \(clip.kind == .midi ? "MIDI" : "AUDIO") TRACK TO PASTE ONTO"); return
        }
        var r = clip.region
        r.id = UUID()
        r.startBeats = snapBeat(atBeat)
        for i in r.notes.indices { r.notes[i].id = UUID() }
        guard !clip.others.isEmpty else {
            edit("Paste region") { $0.update(target) { $0.regions.append(r) } }
            selectedRegionID = r.id
            growSong(to: r.endBeats)
            return
        }
        // A multi-region paste keeps the regions' spacing in time and across tracks; one that
        // would land past the last track, or on a track of the other kind, is left out.
        let row0 = project.tracks.firstIndex { $0.id == target } ?? 0
        var placed: [(UUID, Region)] = [(target, r)]
        for o in clip.others {
            let row = row0 + o.rows
            guard project.tracks.indices.contains(row), project.tracks[row].kind == o.kind else { continue }
            var c = o.region
            c.id = UUID()
            c.startBeats = max(0, r.startBeats + (o.region.startBeats - clip.region.startBeats))
            for i in c.notes.indices { c.notes[i].id = UUID() }
            placed.append((project.tracks[row].id, c))
        }
        edit("Paste regions") { p in for (tid, reg) in placed { p.update(tid) { $0.regions.append(reg) } } }
        selectedRegionIDs = Set(placed.map { $0.1.id })
        selectedRegionID = r.id
        growSong(to: placed.map { $0.1.endBeats }.max() ?? r.endBeats)
        let skipped = 1 + clip.others.count - placed.count
        flash("PASTED \(placed.count) REGIONS" + (skipped > 0 ? " (\(skipped) HAD NO TRACK)" : ""))
    }

    /// A copy placed straight after the region.
    func duplicateRegion(_ id: UUID, trackID: UUID) {
        guard let r = project.track(trackID)?.region(id) else { return }
        copyRegion(id, fromTrack: trackID, rows: 0, toBeat: r.endBeats)
    }

    func setCycle(toRegion id: UUID, trackID: UUID) {
        guard let r = project.track(trackID)?.region(id) else { return }
        edit("Cycle to region") { $0.transport.loopStartBeats = r.startBeats; $0.transport.loopEndBeats = r.endBeats; $0.transport.loopEnabled = true }
        flash("CYCLE \(Int(r.startBeats / beatsPerBar) + 1) – \(Int(r.endBeats / beatsPerBar) + 1)")
    }

    var playheadBeats: Double { max(0, engine.publishedTransport.positionBeats) }

    func nudgeRegion(_ id: UUID, trackID: UUID, bars: Double) {
        guard let r = project.track(trackID)?.region(id) else { return }
        moveRegion(id, trackID: trackID, toBeat: max(0, r.startBeats + bars * beatsPerBar), commit: true)
    }

    /// Duplicate a track (settings, rack, instrument), optionally with its regions. Every
    /// plug-in gets a fresh instance (its own state), and automation follows the new instances.
    func duplicateTrack(_ id: UUID, withContent: Bool) {
        guard let i = project.tracks.firstIndex(where: { $0.id == id }) else { return }
        var t = project.tracks[i]
        var remap: [UUID: UUID] = [:]
        t.id = UUID()
        t.name = t.name + " COPY"
        t.solo = false; t.recordArmed = false
        if t.instrument != nil { let n = UUID(); remap[t.instrument!.instanceID] = n; t.instrument!.instanceID = n }
        for k in t.rack.slots.indices where t.rack.slots[k] != nil { let n = UUID(); remap[t.rack.slots[k]!.instanceID] = n; t.rack.slots[k]!.instanceID = n }
        for k in t.midiRack.slots.indices where t.midiRack.slots[k] != nil { let n = UUID(); remap[t.midiRack.slots[k]!.instanceID] = n; t.midiRack.slots[k]!.instanceID = n }
        for k in t.automation.indices {
            switch t.automation[k].target {
            case .parameter(let inst, let pid): if let n = remap[inst] { t.automation[k].target = .parameter(instance: n, id: pid) }
            case .dryWet(let inst): if let n = remap[inst] { t.automation[k].target = .dryWet(instance: n) }
            default: break
            }
        }
        if withContent {
            for k in t.regions.indices {
                t.regions[k].id = UUID()
                for j in t.regions[k].notes.indices { t.regions[k].notes[j].id = UUID() }
            }
        } else {
            t.regions = []
        }
        let copy = t
        edit(withContent ? "Duplicate track with content" : "Duplicate track") { $0.tracks.insert(copy, at: i + 1) }
        select(copy.id)
    }

    /// Delete Unused Tracks: every track with no regions on it.
    /// A stack's main goes too when nothing inside it has regions (an empty stack).
    func deleteUnusedTracks() {
        let empty = Set(project.tracks.filter { !$0.isStackMain && $0.regions.isEmpty }.map(\.id))
        let unused = project.tracks.filter { t in
            if t.isStackMain { return project.stackDescendantIDs(of: t.id).allSatisfy { id in empty.contains(id) || project.track(id)?.isStackMain == true } }
            return empty.contains(t.id)
        }.map(\.id)
        guard !unused.isEmpty else { flash("NO UNUSED TRACKS"); return }
        edit("Delete unused tracks") { p in p.tracks.removeAll { unused.contains($0.id) }; p.normalizeStacks() }
        selectedTrackIDs.subtract(unused)
        if selectedTrackIDs.count < 2 { selectedTrackIDs = [] }
        if let sel = selectedChannelID, unused.contains(sel) { select(project.tracks.first?.id) }
        if let r = openRackChannelID, unused.contains(r) { openRackChannelID = nil }
        flash("DELETED \(unused.count) UNUSED TRACK\(unused.count == 1 ? "" : "S")")
    }

    /// A stack's main takes its subtracks with it (Model/TrackSelection.swift).
    func removeTrack(_ id: UUID) { deleteTracks([id]) }

    // MARK: Transport

    /// Play (Space). With Cycle on, playback always restarts from the cycle's first bar; with
    /// Cycle off it resumes where it paused. A take's count-in position is left alone.
    func play() {
        engine.ensureRunning()
        let tr = project.transport
        let pos = engine.publishedTransport.positionBeats
        _ = pos
        // Cycle on: every restart begins at the first bar of the cycle. Cycle off: playback
        // continues from wherever it was paused.
        if tr.loopEnabled && !takeInProgress {
            engine.post(.locate(beats: tr.loopStartBeats))
        }
        engine.post(.play)
        noteTransport(true)
    }
    func locate(beats: Double) { engine.post(.locate(beats: max(0, beats))) }
    func stop() {
        engine.post(.stop)
        noteTransport(false)
        if takeInProgress { finishTake() }
    }
    /// Return / Enter (and the to-start keys), from any window: Cycle on = the playhead goes to
    /// the first beat of the cycle, wherever the cycle sits in the arrangement; Cycle off = the
    /// song start (1 1 1 1). Playing keeps playing from there.
    func returnToStart() {
        let beats = Session.returnTarget(project.transport)
        if beats > 0 {
            engine.post(.locate(beats: beats))
        } else {
            engine.post(.returnToStart)
        }
    }
    /// Where Return puts the playhead, in beats.
    static func returnTarget(_ t: TransportState) -> Double {
        guard t.loopEnabled, t.loopEndBeats > t.loopStartBeats else { return 0 }
        return max(0, t.loopStartBeats)
    }
    /// Space / the Play key: play, or pause if playing. Decided from what this session last
    /// told the engine (for half a second), then from the engine itself — never from the
    /// screen's display clock, which updates only 10× a second when idle and made quick
    /// presses start playback again instead of pausing.
    func togglePlay() {
        // A stopped audio device (interruption, another app) restarts first; until it does,
        // the last thing it reported can say "playing", and Space would only ever send Stop.
        if !engine.isDeviceRunning {
            engine.ensureRunning()
            if !takeInProgress { play(); return }
        }
        if isTransportPlaying || takeInProgress { stop(); return }
        play()
    }
    func togglePlay(isPlaying _: Bool) { togglePlay() }

    private var transportIntent: (playing: Bool, at: TimeInterval)? = nil
    var isTransportPlaying: Bool {
        if let i = transportIntent, ProcessInfo.processInfo.systemUptime - i.at < 0.5 { return i.playing }
        return engine.publishedTransport.playing
    }
    private func noteTransport(_ playing: Bool) { transportIntent = (playing, ProcessInfo.processInfo.systemUptime) }

    // MARK: Record (Logic-style: the Record button starts a take)

    /// True from pressing Record until the transport stops.
    @Published private(set) var takeInProgress = false

    /// Record button / R key. Starts a take on the selected track: from the start of the cycle
    /// when Cycle is on, else from the start of the selected clip on that track, else from the
    /// playhead; one bar of count-in clicks first when COUNT IN is lit (nothing is kept from the
    /// count-in). Pressing it again (or Stop / Space) ends the take.
    func recordButton() {
        if takeInProgress { stop(); return }
        guard let id = selectedChannelID, let t = project.track(id), t.kind == .midi || t.kind == .audio else {
            flash("SELECT A MIDI OR AUDIO TRACK TO RECORD"); return
        }
        if t.kind == .audio && !t.recordArmed {
            if !engine.inputEnabled {
                engine.enableInput { [weak self] ok in
                    guard let self else { return }
                    guard ok else { self.flash("MICROPHONE ACCESS DENIED — ALLOW IT IN SETTINGS"); return }
                    self.setArm(id, true)
                    self.beginTake(on: id)
                }
                return
            }
            setArm(id, true)
        }
        if t.kind == .midi {
            recordArmed = true
            recordRegionID = nil
            openRecordNotes.removeAll()
        }
        beginTake(on: id)
    }

    private func beginTake(on id: UUID) {
        let start: Double
        if project.transport.loopEnabled {
            start = project.transport.loopStartBeats
        } else if let rid = selectedRegionID, let r = project.track(id)?.regions.first(where: { $0.id == rid }) {
            start = r.startBeats
        } else {
            start = max(0, engine.publishedTransport.positionBeats)
        }
        engine.post(.recordFrom(beats: start))
        engine.setRecording(true)
        takeStartBeat = start
        lastRecordedBeat = -Double.infinity
        passNoteIDs.removeAll()
        startRecordLoop()
        // Count-in (Settings › Project › Recording): early by its length (may run before bar 1);
        // the engine clicks it and keeps nothing.
        let countBeats = countIn.lengthBeats(beatsPerBar: project.timeSignature.beatsPerBar)
        engine.post(.locate(beats: start - countBeats))
        takeInProgress = true
        play()
        flash(countInOn ? "COUNT IN \(countIn.label.uppercased())… RECORDING FROM BAR \(Int(start / beatsPerBar) + 1)" : "RECORDING FROM BAR \(Int(start / beatsPerBar) + 1)")
    }

    /// Stop ends the take: MIDI notes still held are closed, the audio take is written as a clip.
    private func finishTake() {
        takeInProgress = false
        drainRecording()
        closeOpenRecordNotes(atBeat: nil)
        recordArmed = false
        engine.setRecording(false)
        // The audio take closes on the record loop's next tick (it sees recording stop).
        drainAudioRecording()
        stopRecordLoopIfIdle()
    }

    func toggleLoop() {
        edit(project.transport.loopEnabled ? "Cycle off" : "Cycle on") { $0.transport.loopEnabled.toggle() }
        flash(project.transport.loopEnabled ? "CYCLE ON" : "CYCLE OFF")
    }

    /// Move the playhead by whole bars from where it is now (the last published position).
    func nudge(bars: Int) {
        let t = engine.publishedTransport
        let beatsPerBar = Double(max(project.timeSignature.beatsPerBar, 1))
        let currentBar = floor(t.positionBeats / beatsPerBar)
        let target = max(0, (currentBar + Double(bars)) * beatsPerBar)
        engine.post(.locate(beats: target))
    }

    // MARK: Files

    func save() {
        engine.collectPluginStates(into: &project)
        do {
            try store.save(project)
            lastSaveError = nil
        } catch {
            lastSaveError = error.localizedDescription
        }
    }

    func open(_ url: URL) {
        do {
            let p = try store.load(url)
            history.clear()
            selectedNoteIDs = []
            deferPlugins(for: p)
            commit(p)
            select(p.tracks.first?.id)
            openRackChannelID = nil
        } catch {
            lastSaveError = error.localizedDescription
        }
    }

    func newProject() {
        history.clear()
        selectedNoteIDs = []
        engine.deferredPluginTracks = []
        commit(Project.new())
        select(project.tracks.first?.id)
        openRackChannelID = nil
    }

    /// Deletes a saved project: its file, its autosave and every cached deck tape of it.
    /// Deleting the project that is open (on the deck) first ejects its tape and opens the
    /// newest other project, or a new empty "Untitled" when it was the last one, so nothing
    /// saves the deleted project back. Returns the file of the project open afterwards.
    @discardableResult
    func deleteProject(at url: URL) -> URL {
        let target = url.standardizedFileURL
        let doomedID = (try? store.load(url))?.id
        let isOpen = store.url(for: project).standardizedFileURL == target
        if isOpen {
            store.cancelAutosave()
            tapeDeck.eject()
            stop()
            store.deleteProject(url, id: doomedID ?? project.id)
            if let next = store.listProjects().first(where: { $0.standardizedFileURL != target }) {
                open(next)
                engine.post(.returnToStart)
            } else {
                newProject()                  // Project.new() is named "Untitled"
                save()
            }
        } else {
            store.deleteProject(url, id: doomedID)
        }
        if let doomedID { tapeDeck.forget(projectAt: url, id: doomedID) }
        return store.url(for: project)
    }

    func acceptRecovery() {
        guard let p = recoveryOffer else { return }
        recoveryOffer = nil
        history.clear()
        selectedNoteIDs = []
        deferPlugins(for: p)
        commit(p)
        select(p.tracks.first?.id)
    }

    func declineRecovery() { recoveryOffer = nil }
}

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
    @Published var armed: Bool
    @Published var monitor: MonitorMode
    @Published var rackCount: Int
    @Published var midiCount: Int
    @Published var instrumentName: String?
    @Published var chainBypassed: Bool
    @Published var testSignalOn: Bool
    @Published var panMode: PanMode
    @Published var stereoWidth: Double
    let kind: TrackKind

    init(track: Track) {
        name = track.name
        faderDecibels = track.faderDecibels
        pan = track.pan
        trimDecibels = track.inputTrimDecibels
        sends = track.sendLevels + Array(repeating: 0, count: max(0, ChannelNode.maxSends - track.sendLevels.count))
        mute = track.mute
        solo = track.solo
        armed = track.recordArmed
        monitor = track.monitor
        rackCount = track.rack.loadedCount
        midiCount = track.midiRack.loadedCount
        instrumentName = track.instrument?.displayName
        chainBypassed = track.rack.chainBypassed
        testSignalOn = track.testSignal != nil
        panMode = track.panMode
        stereoWidth = track.stereoWidth
        kind = track.kind
    }

    func update(from track: Track) {
        if name != track.name { name = track.name }
        if faderDecibels != track.faderDecibels { faderDecibels = track.faderDecibels }
        if pan != track.pan { pan = track.pan }
        if trimDecibels != track.inputTrimDecibels { trimDecibels = track.inputTrimDecibels }
        let s = track.sendLevels + Array(repeating: 0, count: max(0, ChannelNode.maxSends - track.sendLevels.count))
        if sends != s { sends = s }
        if mute != track.mute { mute = track.mute }
        if solo != track.solo { solo = track.solo }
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
    }
}

/// One module parameter's value. A knob watches only its own.
final class ParameterLive: ObservableObject {
    static let dryWetID: ParameterID = "module.dryWet"
    @Published var value: Double
    init(value: Double) { self.value = value }
}


/// The control-bar display's "what just changed" line (Logic): title + value, cleared about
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

/// The Tracks area's scroll position (see `Session.arrangeScroll`).
final class ArrangeScroll: ObservableObject {
    @Published var beats: Double = 0
    @Published var y: Double = 0
}
