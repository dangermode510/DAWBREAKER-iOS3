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
//
// This file holds the session's state, `init` and the edit funnel. Its methods live in
// `Model/Session+<Area>.swift` (one file per job: Layout, Transport, Record, Notes, Regions,
// Arrangement, Tracks, Sends, Controls, Rack, PluginWindows, Export, Files, Settings, Tools,
// QuickTrack), next to the older extensions (AudioEditing, TrackStacks, FlexTimeEdits…).
// State marked "set only by Session" may be set from any of those files and nowhere else;
// views and other types change it through the session's methods.

final class Session: ObservableObject {
    let engine: AudioEngine
    let store: ProjectStore
    /// The PROJECTS page's picked project and DUB (Model/ProjectsDeck.swift).
    lazy var projectsDeck = ProjectsDeck(session: self)
    /// Referenced clips' files (Model/ClipLocator.swift): the app's one, or a self-test's own.
    var clipLocator: ClipLocator = .shared   // set only by Session and self-tests
    let history = UndoHistory()
    // Created only when the user opens the LIVE panel. Ordinary sessions have no network work.
    var liveLAN: LiveLANController?
    @Published var liveLANWindowOpen = false
    /// Get Started, the one-time guided tour (Model/Session+GetStarted.swift).
    let getStarted = GetStartedGuide()

    /// The project value. Not published on its own: continuous moves (a fader drag) change
    /// it without redrawing anything but the control's own box. Structural edits bump
    /// `structureVersion`, which is what views that lay out tracks and racks watch.
    /// Every change arms an autosave (Model/Session+Files.swift › projectChanged).
    var project: Project { didSet { projectChanged() } }   // set only by Session (Model/Session*.swift)
    @Published var structureVersion = 0   // set only by Session (Model/Session*.swift)
    @Published var selectedChannelID: UUID? {
        didSet { if let id = selectedChannelID, !holdsTrackWindows, selectedTrackIDs.count < 2 { windowTrackID = id } }
    }
    /// Exact channel set held by the global Solo Clear / Recall key; retained between presses.
    var soloRecallIDs: Set<UUID> = []
    /// Set only inside `select(_:bringWindows:)`: the focus moves, the windows stay with the track they show.
    private var holdsTrackWindows = false
    /// The track whose windows show (Model/Session+TrackWindows.swift): the focused track, kept
    /// while nothing is selected.
    var windowTrackID: UUID? { didSet { if windowTrackID != oldValue { followSequencerWindow() } } }   // set only by Session (Model/Session*.swift)
    /// The track whose rack is showing (docked or floating), or nil. A floating rack shown on a
    /// track is that track's own window (Model/Session+TrackWindows.swift).
    @Published var openRackChannelID: UUID? {
        didSet { if rackFloating, let id = openRackChannelID, id != oldValue { trackWindows.racks.insert(id) } }
    }
    /// The left side: Library / Browser (Y) or Inspector (I), plus the
    /// Fader / VU strip (V), slide out from the left. Together they never take more than `leftSideMaxFraction` of the width, so the Tracks
    /// area (the arrangement) always stays on screen.
    /// Library and Inspector share one spot on the left (user's call): opening one replaces
    /// the other. The Fader / VU strip opens beside whichever is showing.
    @Published var browserOpen = false { didSet { if browserOpen && inspectorOpen { inspectorOpen = false } } }
    @Published var inspectorOpen = false { didSet { if inspectorOpen && browserOpen { browserOpen = false } } }
    /// The Inspector's page: the focused track or the picked region (Model/Session+RegionParams.swift).
    @Published var inspectorPage: InspectorPage = .track

    // MARK: Window layout state (methods: Model/Session+Layout.swift)

    /// The window whose grabber made it full screen: it fills the space under the top
    /// bar; every other window keeps its open/closed state and size, and comes back as it was
    /// when the grabber is tapped again.
    @Published var maximizedDock: Dock? = nil
    /// The compact tab is UI state only. Resizing never closes or changes a dock's saved size.
    @Published var compactDockFocus: Dock? = nil
    @Published var compactDockLayoutActive = false

    // MARK: Quick Track (B) and clipboards (Model/Session+QuickTrack.swift)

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
    @Published var recentPlugins: [PluginKind: [PluginSource]] = Session.loadRecents()   // set only by Session (Model/Session*.swift)

    // MARK: Windows, panes and the Tracks area's view state

    /// The window picked for the key focus (Model/Session+KeyFocus.swift; `keyFocus` is the one
    /// that has it). Opening the editor or the mixer gives it to that window.
    @Published var keyFocusPick: KeyFocusArea = .tracks
    /// Set Nudge Value (piano roll note menu › Nudge): kept on this iPad for every project.
    @Published var nudgeValue: NudgeValue = NudgeValue(rawValue: UserDefaults.standard.string(forKey: Session.nudgeValueKey) ?? "") ?? .snap {
        didSet { UserDefaults.standard.set(nudgeValue.rawValue, forKey: Session.nudgeValueKey) }
    }
    /// Every track's open windows and where they were left (Model/TrackWindows.swift); only the
    /// focused track's show (Model/Session+TrackWindows.swift). Saved with the song.
    @Published var trackWindows = TrackWindows() { didSet { if trackWindows != oldValue { trackWindowsChanged() } } }
    /// The line in the notice pill at the top of the screen (`flash`, UI/NoticePill.swift).
    @Published var transientMessage: String? = nil
    /// Counts `flash` calls, so only the latest line's timer takes the pill down.
    var transientSerial = 0
    /// Learn MIDI (⌘L) is listening (Model/Session+MIDILearn.swift).
    @Published var midiLearnOn = false
    /// The control touched last while Learn is on: the next controller moved drives it.
    @Published var learnTarget: LearnTarget? = nil
    /// Learn's line in the toast while it is on.
    @Published var learnStatus = ""
    /// Q-Sampler Hot Cues: the 12 controller pads being learned in order.
    @Published var hotCueMIDILearn: HotCueMIDILearn? = nil
    /// Mapped pad presses keep their original sampler until the matching release.
    var heldHotCueMIDIControls: [MIDIControlKey: PadPress] = [:]
    /// Transport assignments (app-wide, every project).
    var midiCommandAssignments: [MIDIAssignment] = MIDILearnStore.load()
    /// A keyboard's transport buttons: which message presses which control-bar key (app-wide,
    /// Model/Session+TransportButtons.swift).
    var transportButtons: TransportButtonMap = TransportButtonStore.load()
    /// Settings › MIDI › Transport Buttons: the key waiting for a button to be pressed.
    @Published var transportLearning: TransportButton? = nil
    /// Each assigned control's last value (buttons: a press is a crossing of the middle).
    var midiControlLast: [MIDIControlKey: Double] = [:]
    /// A controller move in progress: the undo step closes a moment after it stops.
    var midiGestureEnd: DispatchWorkItem? = nil
    /// Control surfaces: their setup, bank, knob assignment and what each was last sent
    /// (Model/Session+ControlSurfaces.swift).
    let surfaceHub = ControlSurfaceHub()
    /// The Editors pane (E): the Piano Roll Editor for the selected MIDI track.
    /// Opening the Editors pane brings the piano roll up with its velocity lane folded (its
    /// fold arrow unfolds it for as long as the pane stays open), and the pop-up windows slide
    /// off to the screen's edges so it is in full view (Shift-V brings them back, still floating).
    @Published var editorOpen = false { didSet {
        if editorOpen && !oldValue { exitFullScreenForNewWindow(); keyFocusPick = .editor; hidePopUpWindows(); velocityLaneFolded = true }
        if !editorOpen, sequencerRollFit != nil { sequencerRollFit = nil }
        if editorOpen != oldValue { updateCompactDockFocus(.editor, opened: editorOpen) }
    } }
    /// Transient one-shot fit for an explicit sequencer-to-roll opening; consumed after layout.
    @Published var sequencerRollFit: SequencerRollFit? = nil
    /// The Mixer in the bottom pane of the Tracks Area (X toggles).
    @Published var mixerPaneOpen = false { didSet {
        if mixerPaneOpen && !oldValue { exitFullScreenForNewWindow(); keyFocusPick = .mixer }
        if mixerPaneOpen != oldValue { updateCompactDockFocus(.mixer, opened: mixerPaneOpen) }
    } }
    /// The inspector strip + plug-in area in the bottom pane (shown when neither mixer nor editor is).
    /// The plug-in area (MIDI FX | instrument | Audio FX cards) at the bottom when no editor, mixer or play surface is open.
    @Published var pluginAreaOpen = false {
        didSet {
            if pluginAreaOpen && !oldValue { exitFullScreenForNewWindow() }
            if pluginAreaOpen != oldValue { updateCompactDockFocus(.plugins, opened: pluginAreaOpen) }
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
    var lastCountIn = CountIn(bars: 1, beats: 0)
    /// Meter point for every channel meter (PRE / POST fader), remembered between launches.
    @Published var meterPoint: MeterPoint = MeterSettings.point {
        didSet { MeterSettings.point = meterPoint; flash("METERS \(meterPoint.rawValue)-FADER") }
    }
    /// Play Surfaces: the on-screen keyboard pane (P). Shares the bottom pane with the editor and mixer.
    @Published var playSurfaceOpen = false {
        didSet { if oldValue && !playSurfaceOpen { nitrousPerformance.releaseAll(session: self) } }
    }
    @Published var playSurfaceNitrous = false {
        didSet { if oldValue != playSurfaceNitrous { nitrousPerformance.releaseAll(session: self) } }
    }
    let nitrousPerformance = NitrousPerformance()
    /// Where the Play Surface window sits (nil = not placed yet: it opens low and centred).
    @Published var playSurfaceFrame: CGRect?
    @Published var playSurfaceChordTyping = true
    @Published var playSurfaceTypingBank = 0
    @Published var playSurfaceTypingOctave = 3
    /// Physical chord-typing keys currently held; drives the matching on-screen chord-pad ink.
    @Published var playSurfaceHeldChordInputs: Set<String> = []
    let playSurfaceExpression = PlaySurfaceExpression()
    /// The Projects page (the tapes) is up. It is only for picking and making songs: no MIDI
    /// keyboard, typing key or pad plays an instrument behind it, and whatever was sounding stops
    /// (Engine/MIDIInput.swift › setNotesBlocked). Set by RootView as the page opens and closes.
    @Published var projectsPageShowing = false {
        didSet {
            if projectsPageShowing != oldValue {
                engine.midiInput.setNotesBlocked(projectsPageShowing)
                if projectsPageShowing { liveLAN?.beforeStartingAnotherProject() }
            }
        }
    }
    /// A sound dropped on the track headers: Sample to Keyboard / Cancel (Model/HeaderDrop.swift).
    @Published var sampleDropChoice: SampleDropChoice? = nil
    /// A MIDI file dropped on the Tracks area: Import Tempo / Match Project Tempo (Model/Session+MIDIFileDrop.swift).
    @Published var midiFileDropChoice: MIDIFileDropChoice? = nil
    /// Snap (Model/Snap.swift): arrangement, and the piano roll's own (Main = follow the
    /// arrangement). Both start on Smart (`.line`, the grid that follows the zoom): every new
    /// song, and every editor (`SnapValue.smartDefault`).
    @Published var arrangeSnap: SnapValue = SnapValue.smartDefault
    /// Tracks area Snap menu › Drag: Grid, Slip or Spot (Model/DragEditMode.swift).
    @Published var dragEditMode: DragEditMode = .grid
    /// Stereo Out shown as a track at the bottom of the Tracks area (+ menu).
    @Published var showMasterTrack = false
    @Published var editorSnap: SnapValue = SnapValue.smartDefault
    /// The Tracks area's scroll (time and tracks). Not on the session itself: a scroll changes
    /// it every frame, and every view that watches the session (the mixer's strips, the top bar,
    /// the inspector, the racks) would redraw with it. Only the Tracks area watches this box.
    let arrangeScroll = ArrangeScroll()
    /// Drag steps and drag feedback (Model/GestureBox.swift): never published by the session.
    let gesture = GestureBox()
    /// The playhead while it is dragged (Tracks area ruler / playhead). Only the playhead watches it.
    let playheadScrub = PlayheadScrub()
    /// The cycle / punch locators while a ruler drag runs (Model/LiveBoxes.swift).
    let loopDrag = LoopDragBox()
    /// The take being recorded, drawn while it comes in (Model/LiveTake.swift). Only the growing
    /// clip, the armed tracks' mixer clip tiles and the piano roll's held notes watch it.
    let liveTake = LiveTakeBox()
    /// Follow Playhead (Catch): while playing, the Tracks area / piano roll page along
    /// so the playhead stays in view. Scrolling by hand while playing only pauses it: the view
    /// catches the playhead again a moment after the fingers stop (`FollowPause`), so the
    /// playhead never runs off and stays gone. The FOLLOW keys still switch it off.
    @Published var followArrange = true
    @Published var followRoll = true
    let arrangeFollowPause = FollowPause()
    let rollFollowPause = FollowPause()
    /// A track being held and dragged to a new place (Tracks area or mixer). Its own box: the
    /// rows read it while the finger moves, nothing else redraws (UI/TrackReorderGesture.swift).
    let trackReorder = TrackReorderBox()
    /// Track stacks opening or closing in the Tracks area: their rows stay drawn while they
    /// slide (Model/StackFold.swift).
    let stackFold = StackFoldBox()
    /// Global FX bypass (Model/GlobalFXBypass.swift): latched state, the press being held, and
    /// a counter the FX key watches. Never saved: a song always opens with its effects in.
    var fxBypassLatched = false
    var fxBypassPressedAt: TimeInterval? = nil
    @Published var fxBypassVersion = 0   // set only by Session (Model/GlobalFXBypass.swift)
    /// A swipe across header M / S keys in progress (Model/SwitchSwipe.swift).
    let switchSwipe = SwitchSwipeBox()
    /// Shift-drag to copy (Model/CopyDrag.swift): the copy key's state (keyboard Shift or ⌥)
    /// in its own box, so only the views that draw a copy watch it.
    let copyKey = CopyKeyLive()
    /// The piano roll's last join of several picked clips (Model/RollJoin.swift). Not published.
    let rollJoinCache = RollJoin.Cache()
    /// Where each track sits on screen (track headers, mixer strips, Quick Track rows), for a
    /// plug-in or a channel strip Shift-dragged onto another track.
    let trackTargets = TrackDropTargets()

    @Published var selectedRegionID: UUID? = nil {
        didSet {
            if let fit = sequencerRollFit, fit.clipID != selectedRegionID { sequencerRollFit = nil }
            // Picking one region (or none) ends a Select All; Select All keeps its set.
            if let id = selectedRegionID { if !selectedRegionIDs.contains(id) { selectedRegionIDs = [] } }
            else if !selectedRegionIDs.isEmpty { selectedRegionIDs = [] }
            // A region picked: the automation points' selection ends (Delete acts on the region).
            if selectedRegionID != nil, !selectedAutomationPoints.isEmpty { selectedAutomationPoints = [] }
            // A region picked: ⌘C copies it, not the mixer slot picked before it.
            if selectedRegionID != nil { pluginSlotFocus = nil }
        }
    }
    /// The beat under the pointer in the Tracks area, for the right-click menu's Create … Region.
    /// Not published: nothing redraws from it.
    var arrangeMenuBeat: Double? = nil
    /// Regions picked together (Select All, Select All Inside Cycle); empty = just `selectedRegionID`.
    @Published var selectedRegionIDs: Set<UUID> = [] {
        didSet {
            if selectedRegionIDs.count > 1, sequencerRollFit != nil { sequencerRollFit = nil }
            // Clips picked (a box, Shift-clicks, Select All): automation points picked before
            // are let go, so the first Delete takes the clips, never hidden points.
            if !selectedRegionIDs.isEmpty, !selectedAutomationPoints.isEmpty { selectedAutomationPoints = [] }
        }
    }
    /// Tracks picked together (Shift-tap on track headers, Model/TrackSelection.swift); empty =
    /// just `selectedChannelID`. When not empty it always holds `selectedChannelID`.
    /// Several tracks picked put every pop-up window away; back to one, the focused track's return
    /// (Model/Session+TrackWindows.swift › putTrackWindowsAway).
    @Published var selectedTrackIDs: Set<UUID> = [] {
        didSet {
            if selectedTrackIDs.count > 1 { if oldValue.count < 2 { putTrackWindowsAway() } }
            else if oldValue.count > 1, let id = selectedChannelID { windowTrackID = id; showTrackWindows(of: id) }
        }
    }
    /// Where a Shift-tap range on the track headers starts: the last header tapped plainly.
    var trackSelectionAnchor: UUID? = nil
    /// Select mode (the Select key in the Tracks area's function buttons): taps add tracks and
    /// regions to the selection or take them out (Model/TrackFocus.swift).
    @Published var trackSelectMode = false
    /// Track search's panel above the track headers is open.
    @Published var trackSearchOpen = false
    /// A track to bring into view (new, searched, picked from Select Track): the mixer scrolls to
    /// it. Its own box, so asking redraws nothing else.
    let trackReveal = TrackRevealBox()
    /// Show Patches: the Browser page to open (read once by the Browser panel, then cleared).
    @Published var browserRequestedPage: String? = nil
    /// The audio editor's own state (tool, selection, zoom, clipboard): Model/AudioEditing.swift.
    let audioEditor = AudioEditorModel()
    /// Each MIDI clip's key and scale, read from its notes (Model/MidiKeyDetect.swift).
    let midiKeys = MidiKeyCache()
    /// Clips being analysed or time-stretched by the region menu (Model/ClipAnalysis.swift).
    @Published var analyzingClipIDs: Set<UUID> = []
    /// Clips whose notes are being found (Session.detectNotes), with what runs when they land.
    var notesLanded: [UUID: [() -> Void]] = [:]
    /// Region menu › Audio jobs in progress, by region: "STEMS 35 %" (Model/AudioExtraction.swift).
    @Published var regionJobStatus: [UUID: String] = [:]
    /// How far each of those region jobs is, 0 … 1 (drawn as the bar on the clip).
    @Published var regionJobFraction: [UUID: Double] = [:]
    /// Region menu analysis running on a clip (Tempo Detect, Pitch Detection, Key Detect,
    /// Match Track Tempo…): its name and how far it is (UI/ClipProgressBar.swift).
    @Published var clipJobs: [UUID: ClipJob] = [:]
    /// Follow Tempo stretches rendering, by clip: how far (0 … 1). Model/FlexTimeEdits.swift.
    @Published var flexProgress: [UUID: Double] = [:]
    /// TUNE's note edits rendering, per clip (0 … 1; Engine/NoteTuneCache.swift).
    @Published var noteTuneProgress: [UUID: Double] = [:]
    /// TUNE instances showing their NOTES page instead of the face (Editors/TuneNoteEditorView.swift).
    @Published var tuneNotesPages: Set<UUID> = []
    /// The NOTES page touched last takes the arrow keys and ⌘A until another window is touched.
    var noteKeys: NoteKeyRoute? = nil
    /// Live pitch / note / tempo of the incoming audio (Engine/LiveInputAnalyzer.swift).
    lazy var liveAnalyzer = LiveInputAnalyzer(engine: engine)
    /// The Tracks toolbar's mode. Loop / Split / Text hand the pointer back from a pie tool, so
    /// the toolbar and the pie never fight over what a click does.
    @Published var trackTool: TrackTool = .pointer {
        didSet {
            if trackTool != .pointer, tracksTool != .pointer { tracksTool = .pointer }
            if trackTool != oldValue { ToolCursor.refresh() }
        }
    }
    // Every dock has its own height (drag its bar; double-tap the bar to close it). Several docks
    // can be open at once; the Tracks area keeps whatever height is left (never below 120 pt).
    @Published var editorHeight: Double = 564
    @Published var pluginHeight: Double = 216
    @Published var playHeight: Double = 364
    @Published var mixerHeight: Double = 564
    /// Height of the Plug-ins dock while the Efx Rack is docked in it (drag its bar).
    @Published var rackDockHeight: Double = 564
    @Published var browserWidth: Double = 300
    /// Where the border being dragged started (dock bars, side-panel grabbers, Play Surfaces).
    /// Not published: pressing a border redraws nothing (Model/Session+Layout.swift).
    var borderDrag = BorderDragStarts()
    /// Track header column width on the Tracks Area (drag the divider: narrow = number, name, icon only).
    @Published var headerWidth: Double = Session.headerExpandedWidth
    /// Inspector: the channel strip / fader section (V).
    @Published var inspectorFaderOpen = false
    @Published var metronomeOn = false   // set only by Session (Model/Session*.swift)
    /// A Settings page to open at (the metronome menu's Metronome Settings…): "project.metronome".
    var settingsRequestedPage: String? = nil
    let plugins: PluginRegistry
    /// Each new plug-in scan gives MISSING / FAILED AUv3 slots another try.
    private var scanWatch: AnyCancellable?
    /// Record arm (R): live notes on the selected MIDI track are written into a region while playing.
    @Published var recordArmed = false   // set only by Session (Model/Session*.swift)
    var recordTimer: Timer?
    /// Notes held while recording: pitch → (song beat, velocity).
    var openRecordNotes: [UInt32: MIDIRecordOpen] = [:]
    /// Stable MIDI destination for an active take, even if focus changes in another window.
    var midiTakeTrackID: UUID?
    var recordRegionID: UUID?
    /// The take running now has its undo step (pushed just before its first write, so Undo
    /// takes the whole take back, the clip it made included).
    var takeUndoMarked = false
    /// Every clip the take running now (or just ended) wrote, oldest first; the
    /// newest on the focused track is selected when it ends, never automatically grouped
    /// with another cycle take (Model/TakeSelection.swift).
    var takeRegionIDs: [UUID] = []
    /// Where the take started (beats), the latest note start written, and the notes written in
    /// this pass (Replace keeps them; a new cycle pass starts a fresh set).
    var takeStartBeat: Double = 0
    var lastRecordedBeat: Double = -Double.infinity
    var midiCycleRecordPass = MIDICycleRecordPass()
    var passNoteIDs = Set<UUID>()
    /// Recorded controllers (Model/MidiControls.swift): each one's last move written in this pass
    /// (song beats). Replace clears what an earlier pass left between two moves.
    var passControlLast: [Int: Double] = [:]
    /// Piano roll selection (note IDs) in the selected region.
    @Published var selectedNoteIDs: Set<UUID> = []
    /// An arrangement focus action starts a new grid lifetime even when its fallback clip
    /// is unchanged. The selection publishers redraw the editor; this counter need not.
    var rollFocusRevision: UInt64 = 0
    /// The velocity window: one value shared by the piano roll's VEL, the Play Surface's VEL and
    /// the typing keyboard (C / V no longer change it).
    @Published var noteVelocity = NoteVelocity.newNotes
    /// The Pencil's next note copies this length (beats; nil = one beat): the last note drawn,
    /// trimmed or tapped (`NewNoteLength`, Model/NoteVelocity.swift). Not published: only read on a draw.
    var lastNoteLength: Double? = nil
    /// The piano roll's velocity lane (CPTP-style), always under the notes. Folded (its fold
    /// arrow, its only control for this): only the lane's top row shows and the notes get the
    /// room. It folds each time the Editors pane opens.
    @Published var velocityLaneFolded = true

    /// Musical typing: the letter keys play notes. Caps Lock is its only switch (UI/KeyHost.swift):
    /// on exactly while the Caps Lock light is on. Off by default so E / X / B / P and the other view keys keep
    /// opening and closing windows; opening a Play Surface leaves it as it is.
    @Published var editorTypingOn = false
    /// Step Input (Step Recording, the Capture key's menu): keys enter notes one step at a time
    /// while stopped (Model/Session+StepInput.swift). Its cursor and step size live in `stepInput`,
    /// so a press redraws only the Step Input bar and the cursor, never the editors.
    @Published var stepInputOn = false
    let stepInput = StepInputBox()
    /// The Step Sequencer window's edit mode, selection, clipboard, learn and live record
    /// (Model/Session+StepSequencer.swift). Never saved, never undone.
    let stepSeq = StepSeqState()
    @Published var ghostNotesOn = true
    /// The piano roll's zoom, in its own box (Model/LiveBoxes.swift › RollZoom): a pinch step
    /// never makes the whole app redraw. Read and set through the two properties below.
    let rollZoom = RollZoom()
    /// The pop-up windows' stacking order: the last pressed or opened draws on top
    /// (Model/WindowStack.swift, Model/Session+WindowStack.swift). Changes only on a press that
    /// lands on a window not already in front.
    @Published var windowStack = WindowStack()       // changed only through raiseFloatingWindow
    var editorPointsPerBeat: Double {
        get { rollZoom.pointsPerBeat }
        set { if newValue != rollZoom.pointsPerBeat { rollZoom.pointsPerBeat = newValue } }
    }
    var editorRowHeight: Double {
        get { rollZoom.rowHeight }
        set { if newValue != rollZoom.rowHeight { rollZoom.rowHeight = newValue } }
    }
    /// The piano roll's ⌘S expression window (Editors/NoteExpressionWindow.swift): open, its
    /// controls (kept for the next open), and the notes it previews from (Session+Notes.swift).
    @Published var expressionOpen = false
    /// Where the Strum & Expression window sits in the workspace (nil = not placed yet, so it
    /// opens centred near the bottom). Saved when a move or resize ends; kept on this iPad.
    @Published var expressionWindowFrame: CGRect? = Session.savedWindowFrame(Session.expressionFrameKey) {
        didSet { Session.saveWindowFrame(expressionWindowFrame, Session.expressionFrameKey) }
    }
    static let expressionFrameKey = "DAWBREAKER.ExpressionWindowFrame.v1"
    @Published var expressionSettings = NoteExpressionSettings.neutral
    var expressionBase: ExpressionBase?
    /// The piano roll's Quick Quantize window (Editors/QuickQuantizeWindow.swift): open, its
    /// settings (the Q- values are kept for the next open; the grid follows the roll's Snap), and
    /// the notes it previews from (Model/Session+QuickQuantize.swift).
    @Published var quickQuantizeOpen = false
    /// Where the Quick Quantize window sits (nil = not placed yet). Saved when a move or resize ends.
    @Published var quickQuantizeFrame: CGRect? = Session.savedWindowFrame(Session.quickQuantizeFrameKey) {
        didSet { Session.saveWindowFrame(quickQuantizeFrame, Session.quickQuantizeFrameKey) }
    }
    static let quickQuantizeFrameKey = "DAWBREAKER.QuickQuantizeWindowFrame.v1"
    @Published var quickQuantizeSettings = QuickQuantize.settings(RegionParameters(), grid: .note16)
    var quickQuantizeBase: ExpressionBase?
    /// Ctrl-X Strip Silence (UI/StripSilenceWindow.swift, Model/Session+StripSilence.swift): open,
    /// its settings (kept on this iPad for the next open), the clips it works on, and the parts
    /// each would keep (beats from the clip's start), drawn over the clips while it is open.
    @Published var stripSilenceOpen = false
    @Published var stripSilenceFrame: CGRect? = Session.savedWindowFrame(Session.stripSilenceFrameKey) {
        didSet { Session.saveWindowFrame(stripSilenceFrame, Session.stripSilenceFrameKey) }
    }
    static let stripSilenceFrameKey = "DAWBREAKER.StripSilenceWindowFrame.v1"
    @Published var stripSilenceSettings = Session.savedStripSilenceSettings()
    @Published var stripSilencePreview: [UUID: [ClosedRange<Double>]] = [:]
    var stripSilenceTargets: [(trackID: UUID, regionID: UUID)] = []
    /// Bounce in Place (UI/BounceInPlaceWindow.swift, Model/Session+BounceInPlace.swift): open,
    /// where it sits, its choices (kept on this iPad for the next bounce), the name typed for this
    /// bounce, and the regions it bounces, by track.
    @Published var bounceInPlaceOpen = false
    @Published var bounceInPlaceFrame: CGRect? = Session.savedWindowFrame(Session.bounceInPlaceFrameKey) {
        didSet { Session.saveWindowFrame(bounceInPlaceFrame, Session.bounceInPlaceFrameKey) }
    }
    static let bounceInPlaceFrameKey = "DAWBREAKER.BounceInPlaceWindowFrame.v1"
    var bounceInPlaceSettings = Session.savedBounceInPlaceSettings()
    var bounceInPlaceName = ""
    var bounceInPlaceTargets: [(trackID: UUID, regionIDs: [UUID])] = []
    /// The Modulation window (UI/ModulationWindow.swift, Model/Session+ModulationWindow.swift):
    /// open, where it sits (it shows the focused track), and a CONNECT pick waiting for the
    /// next control moved.
    @Published var modulationOpen = false
    @Published var modulationFrame: CGRect? = Session.savedWindowFrame(Session.modulationFrameKey) {
        didSet { Session.saveWindowFrame(modulationFrame, Session.modulationFrameKey) }
    }
    static let modulationFrameKey = "DAWBREAKER.ModulationWindowFrame.v1"
    @Published var modulationPick: ModulationPick? = nil
    /// The control a pick landed on, connected once its touch ends (one undo step of its own).
    var modulationPickTarget: AutomationTarget? = nil
    /// When a modulator slider last reached the engine (it is heard a few times a second as it moves).
    var modulationAppliedAt: TimeInterval = 0
    /// Bumped by each step of a slider drag in the window (the song isn't published on a drag).
    let modulationEdits = ModulationEdits()
    /// ⌘J on audio regions from several tracks asks Mono or Stereo Mixdown first (RootView).
    @Published var joinMixdownAsk: JoinMixdownAsk? = nil
    /// Record collision asks for an explicit destination before changing any lane clips.
    @Published var sequencerRecordOffer: SequencerRecordOffer? = nil
    /// Copied notes (Cmd-C), relative to the earliest one.
    var noteClipboard: [MidiNote] = []
    /// What the last Cut / Copy took, so ⌘V pastes that: clips in the Tracks area, notes in the
    /// piano roll, regions in the audio Editor, or a plug-in (FXClipboard).
    enum CopySource { case regions, notes, audioEditor, plugin }
    var lastCopySource: CopySource = .regions
    /// The mixer slot last tapped or held (its plug-in's instance ID): ⌘C copies it, ⌘V pastes
    /// after it (Model/Session+PluginSlotDrop.swift). Not published: nothing redraws for it.
    var pluginSlotFocus: UUID?
    /// The notes the last arrow-key transpose is sounding, and which press they belong to (so a
    /// quick run of presses never cuts the newest one short). Session+Notes.swift.
    /// Notes auditioned on each track; a delayed short-preview release must not stop a newer one.
    var auditionTicket: UInt64 = 0
    var auditionTickets: [UUID: [Int: UInt64]] = [:]
    let transposeAudition = NoteAudition()
    var transposeAuditionPress = 0
    var transposeAuditionTrack: UUID?
    @Published var recoveryOffer: Project?   // set only by Session (Model/Session*.swift)
    @Published var lastSaveError: String?   // set only by Session (Model/Session*.swift)
    /// When the next autosave is due (Model/ProjectRecall.swift › AutosaveRule) and the song as
    /// it was last written (saved, autosaved or opened), so an unchanged song is not written again.
    var autosave = AutosaveRule()
    var autosaveGeneration: UInt64 = 0
    var lastWritten: Project?
    /// No real song owns the studio until a tape is opened or created. The blank
    /// launch/parked model must never claim an on-disk tape just by its name.
    var managerPlaceholderID: UUID?
    /// The last song written to disk with its plug-in states and view: an autosave that would
    /// write the same again (an open AUv3 window that changed nothing) is skipped.
    var lastSongOnDisk: Project?
    /// While an AUv3's window is open: its own view can change state no parameter reports (a
    /// preset or sample picked inside it), so an autosave is asked for every few seconds.
    var externalWindowWatch: Timer?

    private var channelLives: [UUID: ChannelLive] = [:]
    var parameterLives: [ParameterKey: ParameterLive] = [:]
    /// Lives of stock and AUv3 controls (Quick Track cards, generic windows): they follow the
    /// plug-in rather than the slot's parameter values (Model/Session+PluginControls.swift).
    var controlLiveKeys: Set<ParameterKey> = []
    /// AUv3 windows showing the host's generic controls instead of the plug-in's own view
    /// (View › Controls), and AUv3s that have no view of their own.
    @Published var pluginControlsView: Set<UUID> = []
    @Published var auv3WithoutView: Set<UUID> = []
    /// Save Preset… asked for a name for this plug-in (UI/LibraryPages.swift › SavePresetAlert).
    @Published var presetNamingFor: UUID? = nil
    /// Each AUv3's parameter values when the host first listed them: a control's double-tap
    /// goes back there (AUv3s publish no defaults).
    var auv3OpeningValues: [UUID: [UInt64: Double]] = [:]
    /// Each loaded AUv3's controls and overview, read from its parameter tree once per load
    /// (cards redraw often; walking a big tree each time would not be cheap).
    /// Stock plug-ins' controls by the state they were read from (Model/Session+PluginControls.swift).
    var stockControlCache: [UUID: (state: Data?, specs: [ParameterSpec])] = [:]
    var auv3ControlCache: [UUID: (unit: ObjectIdentifier, revision: UInt64, params: [AUv3Parameter], specs: [ParameterSpec], overview: [ParameterID])] = [:]
    /// Only the note grid that began this undo transaction may cancel it on a late gesture.
    var rollEditOwner: UUID?
    var gestureBefore: Project?

    /// A Session that goes away (the self-test's temporary ones) stops its repeating timers;
    /// they hold the Session weakly, so left running they would fire for nothing forever.
    deinit {
        recordTimer?.invalidate()
        externalWindowWatch?.invalidate()
        flashbackTimer?.invalidate()
    }

    init(engine: AudioEngine, store: ProjectStore) {
        self.engine = engine
        plugins = PluginRegistry(discoverInstalled: engine.ownsAudioDevice)
        self.store = store
        project = Project.new()
        lastWritten = project     // clean initial deck; a subsequent empty-tape edit is dirty
        managerPlaceholderID = project.id
        if let recovery = store.newestAutosave() {
            recoveryOffer = recovery.project
        }
        selectedChannelID = project.tracks.first?.id
        windowTrackID = selectedChannelID   // observers don't run in init
        engine.pluginRegistry = plugins
        // Where each clip's sound is: the Audio folder, or a referenced file where it lives.
        engine.clipFile = { [weak self] clip in self?.playableClipURL(clip) }
        installBreaKingPadNotes()
        // The removed chord generator window kept its settings here; nothing reads them now.
        UserDefaults.standard.removeObject(forKey: "DAWBREAKER.ChordGeneratorSettings.v1")
        engine.pluginStateChanged = { [weak self] in
            guard let self else { return }
            // A plug-in finished loading (or the sample rate changed): rebuild the graph so
            // latency and faces are right. Not an edit, so no undo entry.
            self.engine.apply(self.project)
            self.structureVersion += 1
        }
        engine.pluginParameterReadout = { [weak self] instance, name, value in
            self?.readoutForPluginFace(instance: instance, name: name, value: value)
            self?.pluginStateTouched()
        }
        // Region pitch editing: install the immutable result on the next snapshot and
        // report a render failure rather than silently exporting the original pitch.
        engine.regionTranspose.onReady = { [weak self] in
            guard let self, !self.engine.offlineRenderActive else { return }
            self.engine.apply(self.project)
            self.structureVersion += 1
            if self.engine.regionTranspose.hasFailure { self.flash("REGION TRANSPOSE FAILED · RESET OR TRY AGAIN") }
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
        // TUNE's note edits: a render finished; play it (no undo step) and redraw its waveform.
        engine.noteTune.onReady = { [weak self] in
            guard let self, !self.engine.offlineRenderActive else { return }
            self.engine.apply(self.project)
            self.structureVersion += 1
        }
        engine.noteTune.onProgress = { [weak self] clipID, fraction in
            guard let self else { return }
            if let fraction { self.noteTuneProgress[clipID] = fraction } else { self.noteTuneProgress[clipID] = nil }
        }
        engine.feedbackDetected = { [weak self] in self?.feedbackDetected() }
        engine.displayTick = { [weak self] t in self?.automationDisplayTick(t) }
        // Modulation (Model/Modulation.swift): each target's own value and range, in its units.
        engine.modulationResolver = { [weak self] channel, target in self?.modulationRange(channel, target) }
        engine.stockStateEdited = { [weak self] instance, data, phase, label, changes in
            self?.stockStateEdited(instance: instance, data: data, phase: phase, label: label, changes: changes)
        }
        // BreaKing's pad Output (Stock/BreaKingStock.swift): a route moved, the graph follows.
        engine.stockOutputsRerouted = { [weak self] in
            guard let self else { return }
            self.engine.apply(self.project)
            self.pluginStateTouched()
        }
        engine.notesPageTypeIDs = Session.notesPageTypeIDs
        engine.pluginControlTouched = { [weak self] instance, id in
            self?.learnTouched(.parameter(instance: instance, id: id), instance: instance)
            self?.refreshControlLives(instance, only: [id])
            self?.pluginStateTouched()
        }
        engine.pluginControlReported = { [weak self] instance, address, report in
            self?.auv3ControlReported(instance, address: address, report)
        }
        engine.pluginParameterTreeChanged = { [weak self] instance in
            guard let self else { return }
            self.auv3ControlCache[instance] = nil
            self.structureVersion += 1
        }
        engine.pluginParametersMoved = { [weak self] instance, addresses in
            self?.refreshControlLives(instance, only: addresses.map { Set($0.map(AUv3Parameter.id)) })
            self?.pluginStateTouched()
        }
        engine.midiInput.controlRouter.deliver = { [weak self] events in self?.midiControlEvents(events) }
        engine.midiInput.controlRouter.sourcesDisconnected = { [weak self] in self?.releaseHeldHotCueMIDIControls() }
        engine.midiInput.transportRouter.deliver = { [weak self] d in self?.transportButtonDelivered(d) }
        refreshTransportRouter()
        pushMIDITarget(reapply: false)
        engine.apply(project)
        engine.setSpaces(AppSettings.shared.spaces)
        scanWatch = plugins.$lastScan.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in
            self?.engine.retryUnavailablePlugins()
        }
        rebuildLives()
        wireSettings()
        guard engine.ownsAudioDevice else { return }
        startControlSurfaces()
        // A modifier released while the app was in the background never reports its key-up.
        modifierReset = NotificationCenter.default.addObserver(forName: Notification.Name("UIApplicationWillResignActiveNotification"),
                                                               object: nil, queue: .main) { [weak self] _ in
            self?.setCmdHeld(false); self?.setOptionHeld(false); self?.shiftHeld = false; self?.syncCopyKey(); KnobTurn.fineKeyDown = false
        }
        // Sounds coming down from iCloud for a drop / import say so in the control bar (Model/FileLoading.swift).
        fileLoadingWatch = NotificationCenter.default.addObserver(forName: FileLoading.message, object: nil, queue: .main) { [weak self] note in
            if let text = note.object as? String { self?.flash(text) }
        }
    }
    private var modifierReset: NSObjectProtocol?
    private var fileLoadingWatch: NSObjectProtocol?
    var backgroundWatch: NSObjectProtocol?
    var foregroundWatch: NSObjectProtocol?
    var routeWatch: NSObjectProtocol?
    // Input monitoring (Model/Session+Monitoring.swift, Model/InputMonitoring.swift).
    /// Why monitoring is held right now (nil = it isn't). Changes rarely (a route change, a howl).
    @Published var monitorHold: MonitorHold? = nil
    /// The howl detector tripped: the question card is up (Monitor Again / Keep Off).
    @Published var feedbackAlert = false
    /// Monitoring stays muted after a howl until the user lets it back.
    var feedbackMuted = false
    /// The output route monitoring last ran on (a latency warning is shown once per route).
    var monitorRoute: MonitorRoute = .none
    var monitorRouteWarned: MonitorRoute? = nil
    /// The microphone was asked for (once per launch when it's refused, so nothing nags).
    var monitorInputRequested = false
    /// The input last heard (a new mic or interface is announced).
    var monitorInputName: String? = nil
    /// Move Track Automation with Regions = Ask: the question shown after a region move
    /// (Model/AutomationFollow.swift).
    @Published var automationMoveOffer: AutomationMoveOffer? = nil

    // MARK: Settings state (Model/Session+Settings.swift)

    var appliedSettings: AppliedSettings? = nil

    /// Bumped by every settings change (the settings window and the Tracks area redraw).
    @Published var settingsVersion = 0   // set only by Session (Model/Session*.swift)

    // MARK: Observable boxes

    func live(_ channelID: UUID) -> ChannelLive {
        if let l = channelLives[channelID] { return l }
        let l = ChannelLive(track: project.track(channelID) ?? Track(name: "?", kind: .audio))
        channelLives[channelID] = l
        return l
    }

    func live(instance: UUID, parameter: ParameterID) -> ParameterLive {
        if let rack = engine.series500Owner(ofChild: instance), let value = rack.live(instance, parameter) { return value }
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
                return pluginControlValue(instance, parameter) ?? slot.parameters[parameter] ?? 0
            }
            if let found = c.midiRack.slot(withInstance: instance) {
                let slot = found.slot
                if let spec = slot.midiDescriptor?.spec(parameter) { return slot.parameters.value(for: spec) }
                return pluginControlValue(instance, parameter) ?? slot.parameters[parameter] ?? 0
            }
            if c.instrument?.instanceID == instance { return pluginControlValue(instance, parameter) ?? 0 }
            if c.id == instance, let spec = DeskModule.descriptor.spec(parameter) {
                return c.console[parameter] ?? spec.defaultValue
            }
            if c.id == instance, parameter == ChannelConsole.offID { return c.console[parameter] ?? 0 }
        }
        return 0
    }

    // MARK: Bounce state (Model/Session+Export.swift)

    /// The last bounce, for the share sheet.
    @Published var exportURL: URL? = nil
    /// The Export Mix window (project menu › Export Mix…, the top bar's share key).
    @Published var exportWindowOpen = false
    /// The project name's menu › Rename… is asking for a name (UI/ProjectRenameAlert.swift).
    @Published var renamingProject = false
    /// The project name's menu › Save As… is asking for the copy's name (UI/ProjectRenameAlert.swift).
    @Published var savingProjectAs = false
    /// The project name's menu › Save Version… is asking for a name, and › Versions… is open
    /// (Model/Session+ProjectVersions.swift, UI/ProjectVersionsWindow.swift).
    @Published var savingVersion = false
    @Published var versionsWindowOpen = false
    /// ⌘K's command palette (UI/CommandPaletteView.swift).
    @Published var commandPaletteOpen = false
    /// Settings › Keyboard Shortcuts: the shortcut waiting for its new keys, and why the last keys
    /// pressed were refused (Model/Session+Shortcuts.swift).
    @Published var shortcutCapture: String? = nil
    @Published var shortcutProblem: String? = nil
    /// The project name's menu › Save as Template… window (UI/SaveTemplateWindow.swift).
    @Published var templateWindowOpen = false
    /// Templates › Delete Template: the template waiting for its confirmation.
    @Published var templatePendingDelete: String? = nil
    /// Bumped when a template is saved, deleted or made the default, so the menus list it.
    @Published var templatesVersion = 0
    @Published var bounceProgress: Double? = nil
    @Published var renderJob: RenderJob? = nil
    /// Insta-Master's window (UI/InstaMasterWindow.swift) and the run it shows (Model/Session+InstaMaster.swift).
    @Published var instaMasterOpen = false
    let instaMasterRun = InstaMasterRun()
    /// The chain's plug-ins worked on screen one by one (Model/InstaMasterShow.swift); nil when none plays.
    var instaMasterShow: InstaMasterShow?
    /// The press whose chain is being decided and put on the master (Model/Session+InstaMaster.swift).
    var instaMasterBuildNow: InstaMasterBuild?

    // MARK: Immersive state (Model/Session+Immersive.swift)

    /// The Immersive window (Mix › Immersive…, the master strip's 3D key, a placed strip's puck):
    /// open, and the channel its 3D panner shows.
    @Published var immersiveWindowOpen = false
    @Published var immersiveChannelID: UUID? = nil
    /// AirPods head tracking for binaural monitoring.
    let headTracker = HeadTracker()

    // MARK: Recording state (Model/Session+Record.swift)

    /// The audio take being written: one file per Input the armed audio tracks record.
    var audioTake: TakeWriters?
    /// Label Punch or Cycle: the region each armed audio track got from this take's first pass;
    /// later passes (laps) are packed with it into a take folder (track → region).
    var punchTakeRegions: [UUID: UUID] = [:]
    /// The take running now started with Cycle on: each lap is a pass, packed into a take folder.
    var takeCycles = false

    // MARK: The edit funnel

    /// A structural or discrete edit: undoable as one step, applied to the engine as a new
    /// snapshot.
    func edit(_ label: String, _ change: (inout Project) throws -> Void) rethrows {
        // A drag (clip move / trim / loop) changes `project` live for the screen only; its
        // final edit compares against the project from before the drag, so the engine and undo
        // always get the change. (Comparing against the live copy saw "no change" and the clip
        // kept playing where it used to be.)
        let base = liveEditBase ?? project
        let wasLive = liveEditBase != nil
        liveEditBase = nil
        var copy = project
        try change(&copy)
        copy.patternFocusID = project.patternFocusID      // view state: only the windows move it
        // Settings › View › Automatic Crossfades: joins a clip move, copy, paste or trim made.
        if AppSettings.shared.autoCrossfadeMs > 0, AutoCrossfade.applies(to: label) { autoCrossfade(&copy, since: base) }
        guard copy != base else { return }
        // Settings › App › View › Track Color › Auto Assign: tracks this edit added take the
        // next shades of the spectrum, whichever way they were added.
        copy.colorNewTracks(since: base, steps: AppSettings.shared.trackColorMode.steps)
        // A lane playing its pattern over the arrangement that got a new clip on its track
        // hands the track back to the arrangement (Model/PlaybackModes.swift).
        copy.yieldLanesGainingClips(before: base.overridingLaneClips)
        // A frozen track's render holds its regions and plug-ins: an edit that changes them is
        // refused (Model/TrackFreeze.swift), and a live drag goes back where it started.
        if let block = base.freezeBlock(to: copy) {
            if wasLive { project = base; structureVersion += 1; gesture.touched() }
            flash(FreezeLock.message(track: block.name, part: block.part))
            return
        }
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
    var liveEditBase: Project? = nil

    /// A live drag that turned into a two-finger scroll or pinch (the audio editor): put the
    /// project back as it was before the drag. No undo step, nothing autosaved; the live steps
    /// never reached the engine.
    func cancelLiveEdit() {
        guard let base = liveEditBase else { return }
        liveEditBase = nil
        if base != project { project = base }
        structureVersion += 1
        gesture.touched()   // Grid leaves re-read the restored values immediately.
    }

    /// A live, screen-only change during a drag; the drag's last step goes through `edit`.
    /// Redraws only the views that watch `gesture` (the editors); `wide` (a live tempo change,
    /// which moves every bar line and readout) redraws everything that watches the session.
    func liveEdit(wide: Bool = false, _ change: (inout Project) -> Void) {
        if liveEditBase == nil { liveEditBase = project }
        let before = project
        change(&project)
        // A drag on a frozen track's regions does not move them (Model/TrackFreeze.swift).
        if let block = before.freezeBlock(to: project) {
            project = before
            flash(FreezeLock.message(track: block.name, part: block.part))
            return
        }
        if wide { structureVersion += 1 } else { gesture.touched() }
    }

    /// A deferred track that now has something to play (a region, an arm, a sequencer lane's
    /// pattern while its window is open) loads its plug-ins.
    func loadNeededDeferredPlugins() {
        guard !engine.deferredPluginTracks.isEmpty else { return }
        let needed = project.tracks.filter { t in
            engine.deferredPluginTracks.contains(t.id) && (t.frozenClipID == nil || !t.freezeUnloadsPlugins)
                && (t.recordArmed || t.monitor == .on || project.playedRegions(t).contains { !$0.muted })
        }.map(\.id)
        engine.deferredPluginTracks.subtract(needed)
    }

    func commit(_ newProject: Project) {
        // One key for the song: plug-ins that follow it take the project's key (Model/ProjectKeyFollow.swift).
        var newProject = newProject
        ProjectKeyFollow.apply(to: &newProject)
        let assignmentsChanged = project.midiAssignments != newProject.midiAssignments
        if assignmentsChanged { releaseHeldHotCueMIDIControls() }
        project = newProject
        if assignmentsChanged { refreshMIDIControlRouter() }
        prunePlayers()
        applySettingsToEngine()
        loadNeededDeferredPlugins()
        locateClips()       // referenced clips not open yet are looked up (Model/Session+SampleReference.swift)
        pushMIDITarget(reapply: false)
        engine.apply(project)
        syncInputMonitoring()
        syncImmersive()
        rebuildLives()
        structureVersion += 1
        liveLAN?.projectCommitted()
    }

    /// `bringWindows` false: clips picked together across tracks move the focus and put every
    /// pop-up window away (Model/TrackWindows.swift, `regionPickShowsWindows`).
    func select(_ channelID: UUID?, bringWindows: Bool = true, preserveArrangeViewport: Bool = false) {
        arrangeScroll.preservesSelectionViewport = preserveArrangeViewport
        if channelID != selectedChannelID && bringWindows { retireRollFocus() }
        // A multi-track selection stays while the focus moves inside it; anything else ends it.
        if let channelID, selectedTrackIDs.contains(channelID) {} else if !selectedTrackIDs.isEmpty { selectedTrackIDs = [] }
        // Several tracks picked: the selection comes first, no pop-up window shows.
        let popUps = bringWindows && selectedTrackIDs.count < 2
        holdsTrackWindows = !popUps
        selectedChannelID = channelID
        holdsTrackWindows = false
        if !popUps { putTrackWindowsAway() }
        if let channelID { loadDeferredPlugins(channelID) }
        // Every track keeps its own windows: the focused track's plug-in windows, floating FX
        // rack and Step Sequencer window show, the others are put away (Model/Session+TrackWindows.swift).
        if let channelID {
            if popUps { showTrackWindows(of: channelID) }
            // The Editors pane follows the selected track too (Model/SelectionLinks.swift).
            // A cross-track region pick changes focus before its region is added to the
            // selection. Clearing the old editor region here would discard that selection.
            if bringWindows { followEditor(to: channelID) }
        }
        pushMIDITarget()
    }

    func undo() { undo(steps: 1) }

    /// Takes back the newest `steps` undo steps as one move (the Undo key's history list,
    /// UI/UndoHistoryMenu.swift). A plug-in preset load among them puts the plug-ins'
    /// own states back too.
    func undo(steps: Int) {
        learnTouched(.command(.undo))
        history.transaction {
            guard let back = history.undo(steps: steps, current: project) else { return true }
            let label = back.labels.first { $0.hasPrefix(Session.presetLoadLabel) } ?? back.labels.first ?? ""
            return commitKeepingViewState(back.project, label: label)
        }
    }

    func redo() {
        learnTouched(.command(.redo))
        history.transaction {
            let label = history.redoLabel
            guard let p = history.redo(current: project) else { return true }
            return commitKeepingViewState(p, label: label)
        }
    }

    /// Undo / redo: project settings, the ghost notes track pick, the open windows
    /// and the Quick Track cards' picked controls are not undo steps, so they stay as they are.
    private func commitKeepingViewState(_ restored: Project, label: String) -> Bool {
        var p = restored
        p.settings = project.settings
        p.ghostHiddenTrackIDs = project.ghostHiddenTrackIDs
        p.windows = project.windows
        p.patternFocusID = project.patternFocusID
        p.quickControls = project.quickControls
        p.view = project.view
        let renamed = p.name != project.name
        if renamed {
            if !label.hasPrefix(Session.presetLoadLabel) { engine.collectPluginStates(into: &p) }
            p.view = currentProjectView()
            if !saveRenamedHistoryState(p) { return false }
        }
        restorePresetLoadStates(label: label, from: project, to: p)
        let previousTrackOrder = project.tracks.map(\.id)
        commit(p)
        reconcileDeletedTrackFocus(previous: previousTrackOrder)
        if renamed { didSave(p) }
        return true
    }

    // MARK: Automation state (Model/Session+Controls.swift)

    /// Tracks Area: show the automation lanes.
    @Published var automationView = false
    /// Which lane each track shows (default VOLUME).
    @Published var automationTarget: [UUID: AutomationTarget] = [:]

    /// Automation points picked with a click / Shift-click (Model/Automation.swift). Delete
    /// removes them; picking a region clears them.
    @Published var selectedAutomationPoints: Set<UUID> = [] {
        didSet { if !selectedAutomationPoints.isEmpty { tracksMarquee = nil } }
    }

    var automationDirty = false
    /// Lanes being written while the song plays (Model/Session+AutomationWrite.swift), the song
    /// before the writing that no gesture's undo step holds, and the transport's last state.
    var automationPasses: [AutomationPassKey: AutomationPass] = [:]
    var automationPassBefore: Project? = nil
    var automationWasPlaying = false

    // MARK: Monitoring and TAP tempo state (Model/Session+Sends.swift, Model/Session+Transport.swift)

    /// The master's MONO check: hear the mix summed to mono (monitoring only, not saved,
    /// never in a bounce). Off at launch.
    @Published var monoCheck = false   // set only by Session (Model/Session*.swift)

    /// TAP: the tempo of your taps (the average of the last eight intervals). A pause of more
    /// than two seconds starts a new count.
    /// `announce: false` (the Tap to Tempo pop-up) skips the toast and the display readout; the
    /// pop-up shows the count and the tempo itself.
    var tapTimes: [TimeInterval] = []   // set only by Session (Model/Session*.swift)

    // MARK: Rack state (Model/Session+Rack.swift)

    /// The Plug-ins window was closed when the rack opened (✕ on the rack closes it again).
    var rackOpenedPluginArea = false

    // MARK: The Step Sequencer window's state (rebuilt 2026-11-09)

    /// Where a Step Sequencer window opens the first time (nil = not placed yet): the last place
    /// any of them was left, kept on this iPad for every project. Each sequencer's own place is
    /// in `trackWindows`.
    var sequencerDefaultFrame: CGRect? = Session.savedWindowFrame(Session.sequencerFrameKey) {
        didSet { Session.saveWindowFrame(sequencerDefaultFrame, Session.sequencerFrameKey) }
    }

    // MARK: The floating FX rack's state (2026-11-04)

    /// The FX rack opens as a movable, resizable floating window (true, the default) or docks in
    /// the Plug-ins window (false). The window's title bar has Dock; the docked rack's bar has
    /// Float. Kept on this iPad for every project.
    @Published var rackFloating: Bool = UserDefaults.standard.object(forKey: Session.rackFloatingKey) as? Bool ?? true {
        didSet { if rackFloating != oldValue { UserDefaults.standard.set(rackFloating, forKey: Session.rackFloatingKey) } }
    }

    /// Where a track's floating rack opens the first time (nil = not placed yet, so it opens
    /// centred near the bottom): the last place any rack was left, kept on this iPad for every
    /// project. Each track's own place is in `trackWindows`.
    var rackDefaultFrame: CGRect? = Session.savedWindowFrame(Session.rackFrameKey) {
        didSet { Session.saveWindowFrame(rackDefaultFrame, Session.rackFrameKey) }
    }

    /// A floating window's frame kept on this iPad for every project (nil = not placed yet).
    static func savedWindowFrame(_ key: String) -> CGRect? {
        guard let s = UserDefaults.standard.string(forKey: key) else { return nil }
        let r = NSCoder.cgRect(for: s)
        return r.width > 0 && r.height > 0 ? r : nil
    }

    static func saveWindowFrame(_ f: CGRect?, _ key: String) {
        if let f { UserDefaults.standard.set(NSCoder.string(for: f), forKey: key) }
        else { UserDefaults.standard.removeObject(forKey: key) }
    }

    // MARK: Tool state (Model/Session+Tools.swift)

    /// ⌘ / ⌥ held on a hardware keyboard (KeyHost tracks them on every screen).
    @Published var cmdHeld = false { didSet { if cmdHeld != oldValue { ToolCursor.refresh() } } }   // set only by Session (Model/Session*.swift)
    /// The ⌘ hold began with a real ⌘ key-down (KeyHost, CmdKeyWatch), not just an event's flags.
    var cmdFromKey = false
    @Published var optionHeld = false { didSet { if optionHeld != oldValue { syncCopyKey() } } }   // set only by Session.setOptionHeld
    /// Shift held on a hardware keyboard (not published: read by the trackpad zoom, Shift-pinch =
    /// track height). Shift is also the copy key (Model/CopyDrag.swift): `copyKey` follows it.
    var shiftHeld = false { didSet { if shiftHeld != oldValue { syncCopyKey() } } }
    /// A finger pinch is zooming the Tracks area; the trackpad pinch path stands aside.
    var touchPinchActive = false
    /// The pointer's x in the Tracks lanes (trackpad zoom anchors there); nil when it is elsewhere.
    var lanePointerX: CGFloat? = nil
    /// Each window's ⌘-click alternate while the Pointer is on: the last tool picked there
    /// Marquee in Tracks, Pencil in the piano roll. Primary Pointer still selects whole clips.
    @Published var tracksCmdTool: EditTool = .marquee
    @Published var rollCmdTool: EditTool = .pencil
    /// Audio Editor's momentary secondary tool, independent of its normal Trim/Pointer tool.
    @Published var audioEditorCmdTool: EditTool = .scissors
    /// Each window's pointer tool, picked in the tool pie (⌥ held or two-finger touch-and-hold)
    /// or the piano roll's tool keys. It stays on until Pointer is picked again.
    @Published var tracksTool: EditTool = .pointer { didSet { if tracksTool != oldValue { ToolCursor.refresh() } } }
    @Published var rollTool: EditTool = .pointer { didSet { if rollTool != oldValue { ToolCursor.refresh() } } }
    /// Stamp Chord (piano roll): the chord the Stamp tool puts down, picked in the roll's chord
    /// menu (CPTP's list), and the voicing its "From the Key" chords use.
    @Published var stampChord: StampChord = .major
    @Published var stampVoicing: StampVoicing = .close
    /// The Stamp's length in beats, set with ⌘ + mouse wheel or ⌘↑ / ⌘↓ (Model/RollWheel.swift);
    /// nil = the default (one bar, or the snap when that is longer).
    @Published var stampLengthBeats: Double? = nil

    /// The tool pie on screen, centred on the pointer / fingers (global coordinates), if any.
    @Published var toolBubble: ToolBubble? = nil {
        didSet { if toolBubble != oldValue { toolPieHover = nil; ToolCursor.refresh() } }
    }
    /// The slice the pointer (or finger) is pointing at in the pie; letting go of ⌥ picks it.
    var toolPieHover: EditTool? {
        get { gesture.toolPieHover }
        set { if newValue != gesture.toolPieHover { gesture.toolPieHover = newValue } }
    }
    /// Which editing window the pointer is over (nil = none of them); not published. The
    /// pointer takes the tool's shape only over these, and the ⌥ pie opens only over them.
    var pointerWindow: ToolWindow? = nil { didSet { if pointerWindow != oldValue { ToolCursor.refresh() } } }
    var pointerPoint: CGPoint = .zero
    /// This ⌥ press did something else (click / drag, scroll, a key), so it doesn't open the pie.
    var optionUsedForOther = false
    var optionDownAt: TimeInterval = 0
    var optionDownPoint: CGPoint = .zero

    // Marquee selections and drag feedback: they change on every step of a drag, so they live
    // in `gesture` (Model/GestureBox.swift) and redraw only the views that draw them.
    /// Exact point picked by a Marquee tap for the next playback start (not a project edit).
    var marqueeInsertionBeat: Double? = nil
    var tracksMarquee: MarqueeRange? {
        get { gesture.tracksMarquee }
        set {
            marqueeInsertionBeat = nil
            if newValue != gesture.tracksMarquee { gesture.tracksMarquee = newValue }
        }
    }
    var rubberBand: RubberBand? {
        get { gesture.rubberBand }
        set { if newValue != gesture.rubberBand { gesture.rubberBand = newValue } }
    }
    var regionGroupDrag: RegionGroupDrag? {
        get { gesture.regionGroupDrag }
        set { if newValue != gesture.regionGroupDrag { gesture.regionGroupDrag = newValue } }
    }
    /// Two fingers are scrolling the Tracks area: a one-finger drag-select stands aside.
    var touchScrollActive = false
    /// The selection a drag-select adds to (Shift keeps it), the exact selection it replaces,
    /// and the physical press owning that gesture. A cancelled drag cannot restart on lift.
    var rubberBandBase: Set<UUID>? = nil
    var rubberBandRestore: (ids: Set<UUID>, primary: UUID?)? = nil
    var rubberBandPressAt: TimeInterval? = nil
    var rubberBandCancelled = false
    /// The top-left clip the drag-select box touches; its track takes the focus when the finger
    /// lifts, never during the drag (Model/RegionSelection.swift › endRubberBand). Not published.
    var rubberBandLead: UUID? = nil
    /// The drag-select running on the lanes (Pointer box or Marquee), kept in song terms so the
    /// lanes can scroll under it at an edge (Model/EdgeScroll.swift). Not published.
    var laneSelect: LaneSelect? = nil
    var rollMarquee: MarqueeRange? {
        get { gesture.rollMarquee }
        set { if newValue != gesture.rollMarquee { gesture.rollMarquee = newValue } }
    }
    var rangePlayToken = 0

    // MARK: Plug-in window state (Model/Session+PluginWindows.swift)

    /// ⤢ in a plug-in window's bar: the front plug-in covers the whole screen; ⤡ puts it back
    /// in its window. (One place at a time: an AUv3's own view can only be shown once.)
    @Published var pluginWindowFullScreen = false
    /// Every plug-in window tucked into a tab on the screen's edge (HIDE; a tab brings them back).
    @Published var pluginWindowsTucked = false
    /// Shift-V hid every pop-up window (plug-in windows and tabs, floating FX rack, Step
    /// Sequencer, Strum & Expression); they stay open (Model/Session+PopUpWindows.swift).
    /// Opening a pop-up window brings them all back.
    @Published var popUpsHidden = false {
        didSet {
            if popUpsHidden != oldValue {
                if popUpsHidden { nitrousPerformance.releaseAll(session: self) }
                followSequencerWindow()
            }
        }
    }
    /// When each window was opened (the grid's order breaks ties with it).
    var pluginWindowOpenOrder: [UUID: Int] = [:]
    /// A/B banks per plug-in (Model/PluginCompare.swift); for the session, not saved in the song.
    @Published var pluginCompare: [UUID: PluginCompareBank] = [:]   // set only by Session (Model/PluginCompare.swift)
    /// Each open window's plug-in as it was when the window opened (Compare with Opened).
    var pluginOpenedState: [UUID: PluginState] = [:]
    /// Plug-ins showing their as-opened setting right now (the bar's compare key lights).
    @Published var comparingOpened: Set<UUID> = []   // set only by Session (Model/PluginCompare.swift)
    var pluginWindowOpenCounter = 0

    // MARK: Control bar readout state (Model/Session+Controls.swift)

    /// Its own small object, so a pan drag redraws only the display, not the app.
    let readout = ReadoutLive()
    /// Flashback Capture: lights the Capture key (Model/Session+Flashback.swift).
    let flashbackLive = FlashbackLive()
    var flashbackTimer: Timer?
    /// Flashback Capture: volume, pan and plug-in moves made while playing (Record Automation
    /// with MIDI Regions writes them with the captured MIDI).
    var flashbackMoves = FlashbackMoveHistory<AutomationTarget>()

    // MARK: Track header state (Model/Session+Tracks.swift)

    @Published var headerButtons: Set<HeaderButton> = Session.loadHeaderButtons() {
        didSet { UserDefaults.standard.set(headerButtons.map(\.rawValue), forKey: Session.headerKey) }
    }

    // MARK: Context menu requests and the region clipboard

    /// A track rename asked for from its menu (the Tracks area shows the name box).
    @Published var clipPlacementRequest: ClipPlacement.Request?
    @Published var renameTrackRequest: UUID? = nil
    /// The clip the Spectral Edit window is open on (Model/Session+SpectralEdit.swift).
    @Published var spectralEditRequest: SpectralEditRequest? = nil
    /// The Comp Takes window (Model/SwipeComp.swift, Editors/CompTakesView.swift).
    @Published var compTakesRequest: CompTakesRequest? = nil
    /// Track menu › Save Patch: the tracks waiting for a patch name (Model/TrackSelection.swift).
    @Published var savePatchTracksRequest: [UUID]? = nil
    @Published var saveAudioDefaultTrackRequest: UUID? = nil
    @Published var regionClipboard: ClipboardRegion? = nil

    // MARK: Transport state (Model/Session+Transport.swift)

    var transportIntent: (playing: Bool, at: TimeInterval)? = nil

    // MARK: Take state (Model/Session+Record.swift)

    /// True from pressing Record until the transport stops.
    @Published var takeInProgress = false {   // set only by Session (Model/Session*.swift)
        // Automatic analysis waits while recording (Model/AudioAnalysisCenter.swift).
        didSet { if takeInProgress != oldValue { noteAnalysisTransport() } }
    }
    /// Regions whose Stem Separation is waiting for its split (Model/Session+AutoAnalysis.swift).
    var stemRegionsWaiting: Set<UUID> = []
}

