// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - The workstation shell: layout, DAWBREAKER's scheme and plug-ins
//
//   Control bar     back · project · transport (rewind, forward, to start, play, record, capture,
//                   cycle) · LCD (bars/beats, time, tempo, signature, key, MIDI, CPU) · metronome,
//                   count-in, tuner · share, undo, redo, more
//   Browser (left)  DANGER AUDIO SOUNDS / YOUR SOUNDS, slides in from the left (Y)
//   Tracks Area     the main screen: track headers, ruler, regions
//   Inspector strip Track · Sends · Output tabs, automation mode (I)
//   Plug-in area    the selected track's MIDI FX + · instrument · Audio FX cards · +
//   Docks stack: Tracks · Editor (E) · Plug-ins (B, a track's Efx Rack, or a plug-in's own window)
//   · Mixer (X) · Play Surfaces (P) at the very bottom; all can be open at once,
//   each resizes from its own drag bar, and opening one shrinks the others to make room
//   Floating circles overlay the full-height workspace: Library / Inspector / Fader,
//   Editors / Plug-ins / Mixer, Play Surfaces. No bottom toolbar consumes space.

struct RootView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    @State private var showSettings = false
    @State private var showOpen = false
    @State private var newTrackTrigger: UUID?
    /// The home-indicator inset keeps floating circles clear of the system gesture zone.
    @State private var homeInset: CGFloat = 0
    /// The window's own height (not the iPad's screen): under Stage Manager the window can be any
    /// size, on the iPad or an external display. Sizes Play Surfaces.
    @State private var windowHeight: CGFloat = 0
    /// The actual column between the top bar and the Play Surfaces dock.
    /// It can change independently of the whole Stage Manager window height.
    @State private var centerColumnHeight: CGFloat = 0

    /// Place the circles over the arrangement, or immediately ABOVE the playable
    /// keyboard when Play Surfaces is open. No window loses height to navigation.
    private var floatingControlsClearance: CGFloat {
        // Clear every visible bottom dock, including its actual drag bar.
        // A maximized dock has no arrangement above it; keep navigation at
        // its ordinary edge instead of pushing it outside the window.
        let dockHeight: CGFloat
        if session.fullScreenDock == nil && !session.usesCompactDockTabs(column: centerColumnHeight) {
            let layout = session.dockLayout(column: centerColumnHeight)
            dockHeight = session.openDocks.reduce(CGFloat.zero) { total, dock in
                total + (layout[dock] ?? 0) + (session.hasDragBar(dock) ? Session.dockBarHeight : 0)
            }
        } else {
            dockHeight = 0
        }
        return FloatingControlClearance.bottom(
            homeInset: homeInset,
            playSurfaceHeight: 0,
            dockBarHeight: 0,
            quickTrackHeight: dockHeight)
    }

    // The body is split in two (workspace + the dialogs and covers) so the compiler checks it in time.
    var body: some View {
        let _ = LagFinder.hit(.shell)
        // Get Started (UI/GetStartedViews.swift): the ring around the step's part of the screen,
        // hidden while a modal card is up; starting the tour from Settings closes Settings.
        dialogs(GetStartedScope(guide: session.getStarted,
                                covered: showSettings || showOpen || newTrackTrigger != nil || session.exportWindowOpen || session.immersiveWindowOpen || session.versionsWindowOpen
                                    || session.commandPaletteOpen || session.liveLANWindowOpen,
                                onStart: { showSettings = false }) { workspace })
    }

    private var workspace: some View {
        VStack(spacing: 0) {
            // Settings › Appearance › Theme (UI/ShellTheme.swift): Spatial and Precision Dark both
            // draw this layout.
            AltTopBar(showSettings: $showSettings, showOpen: $showOpen, history: session.history)
            GeometryReader { outer in
            // Left side: Library · Inspector · Fader/VU, side by side, all open at once if
            // wanted, together never wider than 45 % of the screen; the Tracks area keeps the rest.
            let side = session.leftWidths(total: outer.size.width)
            // A window made full screen by its grabber covers the side panels and the Tracks
            // area too; they keep their state and come back when the grabber is tapped again.
            let full = session.fullScreenDock
            let liveBackdrop = paletteWatch.spatial && !paletteWatch.solidGlass
            HStack(spacing: 0) {
                // Library and Inspector are two
                // pages of ONE fixed-width slot, drawn as a rounded glass card. Switching
                // pages crossfades in place without a queued slide or moving its border.
                // Opening or closing the slot reveals it from the left (UI/Motion.swift).
                if (session.browserOpen || session.inspectorOpen) && full == nil {
                    HStack(spacing: 0) {
                        ZStack {
                            if session.browserOpen {
                                BrowserPanel(registry: session.plugins).tourSpot(.libraryPanel).transition(.slotPage)
                            }
                            if session.inspectorOpen {
                                TrackInspectorPanel().tourSpot(.inspectorPanel).transition(.slotPage)
                            }
                        }
                        .frame(width: side.browser)
                        .slotSwapMotion(value: session.leftPanel)
                        .clipped().contentShape(Rectangle()).dawMenuClip()
                        .sidePanelCard(gutter: [.leading, .vertical])
                        .dockInteractionBoundary()
                        Grabber(axis: .vertical,
                                onBegin: { session.borderDrag.side = session.leftWidths(total: outer.size.width) },
                                onDrag: { dx in session.dragLibraryBorder(dx: Double(dx), total: outer.size.width, from: session.borderDrag.side) },
                                onDoubleTap: { session.browserOpen = false; session.inspectorOpen = false })
                    }
                    .transition(.panel(from: .leading))
                    .zIndex(1) // arrangement pixels extend beneath the side slot
                }
                if session.faderDockOpen && full == nil {
                    FaderDock().frame(width: side.fader)
                        // The window paints its MenuGlass body inside the unchanged card rim.
                        .sidePanelCard(gutter: [.leading, .trailing, .vertical])
                        .dockInteractionBoundary()
                        .tourSpot(.faderPanel).transition(.panel(from: .leading))
                        .zIndex(1)
                }
                // Center column: Tracks on top, then every open dock, each with its own drag bar.
                // Docks share the column; Tracks keeps the rest, never less than the focus strip,
                // so the focused track stays in view with every window open (Model/TrackFocus.swift
                // › TracksAreaFit). Double-tap a bar to close it.
                GeometryReader { geo in
                    // The sizes and give-way order (Session.dockLayout).
                    let layout = session.dockLayout(column: geo.size.height)
                    let compact = session.usesCompactDockTabs(column: geo.size.height)
                    let fullHeight = max(0, geo.size.height - Session.dockBarHeight)
                    // Keep the original editing viewport; extend only the single renderer.
                    let coveredLeading = liveBackdrop ? max(0, outer.size.width - geo.size.width) : 0
                    let coveredBottom = liveBackdrop && full == nil && !compact
                        ? session.openDocks.reduce(CGFloat.zero) { total, dock in
                            total + (layout[dock] ?? 0) + (layout[dock] != nil && session.hasDragBar(dock) ? Session.dockBarHeight : 0)
                        } : 0
                    VStack(spacing: 0) {
                        if compact { compactDockTabs() }
                        if full == nil && (!compact || session.visibleCompactDock == nil) {
                            TracksAreaView(coveredLeading: coveredLeading, coveredBottom: coveredBottom)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .keyFocusArea(.tracks)
                                .tourSpot(.tracksArea)
                        }
                        // Each window slides up from the bottom edge with its bar, and back down
                        // behind the ones below it (UI/Motion.swift).
                        if session.editorOpen && (full == .editor || (full == nil && layout[.editor] != nil)) {
                            VStack(spacing: 0) {
                                dockBar(title: editorTitle, dock: .editor, close: { session.editorOpen = false }, grabber: true, column: geo.size.height)
                                EditorPaneView().frame(height: full == .editor ? fullHeight : (layout[.editor] ?? 0)).clipped().dawMenuClip().contentShape(Rectangle())
                            }
                            .background { if paletteWatch.spatial { MenuGlass() } }
                            .dockInteractionBoundary()
                            .keyFocusArea(.editor)
                            .tourSpot(.editorWindow)
                            .transition(.dockWindow)
                            .zIndex(1)
                        }
                        if session.pluginAreaOpen && ((full == nil && layout[.plugins] != nil) || (full == .plugins && session.pluginDockShowsRack)) {
                            if let rackID = session.dockedRackID {
                                // The track's Efx Rack / MIDI FX rack, docked here (no
                                // overlays). Its bar resizes it like any window, ≡ fills the
                                // screen, ✕ closes it; it follows the selected track.
                                VStack(spacing: 0) {
                                    dockBar(title: rackTitle(rackID), dock: .plugins, close: { session.closeRack() }, grabber: true, column: geo.size.height,
                                            float: { session.setRackFloating(true) })
                                    RackDrawerView(channelID: rackID)
                                        .id(rackID)        // fresh drawer state per track; each track's chain is its own
                                        .frame(height: full == .plugins ? fullHeight : (layout[.plugins] ?? 0))
                                        .clipped().dawMenuClip().contentShape(Rectangle())
                                }
                                .background { if paletteWatch.spatial { MenuGlass() } }
                                .dockInteractionBoundary()
                                .tourSpot(.pluginsWindow)
                                .transition(.dockWindow)
                                .zIndex(2)
                            } else {
                                // Quick Track (B): one size, no drag bar; swipe its header
                                // down to hide it. It slides away behind the windows below it.
                                QuickTrackArea()
                                    .frame(height: layout[.plugins] ?? 0, alignment: .top).clipped().dawMenuClip().contentShape(Rectangle())
                                    .dockInteractionBoundary()
                                    .tourSpot(.pluginsWindow)
                                    .transition(.dockWindow)
                                    .zIndex(2)
                            }
                        }
                        // The mixer always docks LAST, right on top of the bottom buttons, so the
                        // faders sit at the bottom of the screen; the Plug-ins window (Quick
                        // Track or the docked Efx Rack) always sits directly above it.
                        if session.mixerPaneOpen && (full == .mixer || (full == nil && layout[.mixer] != nil)) {
                            VStack(spacing: 0) {
                                dockBar(title: "MIXER", dock: .mixer, close: { session.mixerPaneOpen = false }, grabber: true, column: geo.size.height)
                                AltMixerView().frame(height: full == .mixer ? fullHeight : (layout[.mixer] ?? 0)).clipped().dawMenuClip().contentShape(Rectangle())
                            }
                            // One fixed pane beneath both the drag bar and all scrolling strips.
                            .background(MenuGlass())
                            // Mixer knobs and faders share the contextual cursor zones.
                            .keyFocusArea(.mixer)
                            // Its scrolls are its own: lanes beside it never take them.
                            .fencesLaneScrolls()
                            .dockInteractionBoundary()
                            .tourSpot(.mixerWindow)
                            .transition(.dockWindow)
                            .zIndex(3)
                        }
                    }
                    // Windows slide up from the bottom edge and back down behind the ones below.
                    .motion(.dock, value: session.openDocks)
                    .motion(.dock, value: session.fullScreenDock)
                    .motion(.dock, value: session.pluginDockContent)
                    .onAppear { session.compactDockLayoutActive = compact }
                    .onChange(of: compact) { active in
                        if session.compactDockLayoutActive != active { session.compactDockLayoutActive = active }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Side panels slide in from the left and back out; the Tracks area glides to make room.
            // A tab swap does not animate the whole arrangement again.
            .motion(.panel, open: session.browserOpen || session.inspectorOpen)
            .motion(.panel, open: session.faderDockOpen)
            // A tapped send's aux joins the Fader window: the window widens, the Tracks area glides.
            .motion(.panel, value: session.faderDockAuxID != nil)
            .motion(.panel, value: session.fullScreenDock)
            // Floating windows move aside for the side panels and bottom docks (UI/DockClearance.swift).
            .clearsDockedWindows(session, size: outer.size)
            .onAppear { if centerColumnHeight != outer.size.height { centerColumnHeight = outer.size.height } }
            .onChange(of: outer.size.height) { height in
                if centerColumnHeight != height { centerColumnHeight = height }
            }
            }
            // The pop-up windows over the workspace, in one stack (UI/FloatingWindowStack.swift):
            // the Step Sequencer (UI/BeatSequencerWindow.swift), the FX rack (UI/FloatingRackWindow.swift),
            // Strum & Expression (Editors/NoteExpressionWindow.swift) and every plug-in window (UI/FloatingPluginWindows.swift).
            // Each moves by its title bar and resizes from its edges and corner; the one last pressed
            // or opened is on top. Intentional overlays (windows over the workspace), listed in docs/STATUS.md.
            .overlay { FloatingWindowsLayer() }
            // The tour card still docks normally; the floating navigation doesn't
            // reserve a bar or change the height of any editor, mixer or track.
            GetStartedDock(guide: session.getStarted)
        }
        // Full bleed to the home-indicator edge, even with no docks open. The
        // floating controls aren't a layout child and don't shrink the Tracks area.
        .ignoresSafeArea(.container, edges: .bottom)
        .readHomeInset($homeInset)
        .readWindowHeight($windowHeight)
        .background(ShellBackdrop().ignoresSafeArea())
        .overlay(alignment: .bottom) {
            // The reader fills the window down to the screen's bottom edge (it ignores the
            // home-indicator strip itself), so the clearance is counted from that edge whatever
            // the safe area reports; the circles' lower edge sits `floatingControlsClearance` up.
            GeometryReader { geometry in
                // The left keys slide right of the Library / Inspector and Fader window, in the
                // panels' own motion; a border drag moves them with it, frame for frame.
                AltViewBar(leftPanels: session.sidePanelsRight(total: geometry.size.width) ?? 0)
                    .frame(height: AltViewBar.height)
                    .padding(.bottom, floatingControlsClearance)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }
                .ignoresSafeArea(.container, edges: .bottom)
                .motion(.dock, value: session.playSurfaceOpen)
                .motion(.dock, value: session.openDocks)
                .motion(.panel, open: session.browserOpen || session.inspectorOpen)
                .motion(.panel, open: session.faderDockOpen)
                .motion(.panel, value: session.faderDockAuxID != nil)
                .motion(.panel, value: session.fullScreenDock)
        }
        // Settings › View › ⌘ Key Readout (off by default): where ⌘ goes, for a screenshot.
        .overlay(alignment: .topLeading) { CmdReadoutLayer() }
        // Settings › General › Smoothness › Lag Finder (off by default): where each second goes.
        .overlay(alignment: .topTrailing) { LagFinderLayer() }
        .onAppear { LagFinder.shared.set(AppSettings.shared.lagFinder, session: session) }
        // Freeze / Bounce / Join render with this card over the screen: it takes the touches
        // meanwhile, because an edit mid-render would change the song being rendered. An export
        // shows a small card at the top instead and the song stays editable (Engine/RenderHold.swift).
        .overlay {
            ZStack {
                if let job = session.renderJob, !job.background, !session.instaMasterOpen { RenderProgressCard(job: job, cancel: { session.cancelRender() }) }
            }
            .motion(.modal, open: session.renderJob.map { !$0.background } ?? false)
        }
        // Insta-Master (UI/InstaMasterWindow.swift): its own card shows the render's progress and
        // the chain being chosen, a strip at the top while each plug-in's window is worked, then the verdict.
        .overlay {
            if session.instaMasterOpen {
                InstaMasterWindow(run: session.instaMasterRun, progress: session.renderJob?.progress ?? 1,
                                  cancel: { session.cancelRender() },
                                  skip: { session.skipInstaMasterShow() },
                                  openFinisher: { session.openInstaMasterFinisher() },
                                  export: { session.exportInstaMaster() },
                                  close: { session.instaMasterOpen = false })
            }
        }
        .motion(.modal, open: session.instaMasterOpen)
        .overlay(alignment: .top) {
            ZStack {
                if let job = session.renderJob, job.background {
                    ExportProgressChip(job: job, cancel: { session.cancelRender() })
                        .padding(.top, 8)
                        .transition(.directionalReveal(.top, distance: MotionSpec.menuDrop))
                }
            }
            .motion(.menu, open: session.renderJob?.background == true)
        }
        // One passive in-app banner, clear of the transport and background export controls.
        // Learn MIDI keeps its line up while it listens (⌘L ends it).
        .overlay(alignment: .top) {
            NoticePillLayer(message: NoticePillSpec.visibleMessage(transient: session.transientMessage,
                                learning: session.midiLearnOn, learnStatus: session.learnStatus),
                            exportChipShowing: session.renderJob?.background == true,
                            learning: session.midiLearnOn, transportHeight: AltBarFit.barHeight,
                            homeBottomInset: Double(homeInset))
                .equatable()
        }
        // The tool pie: centred on the pointer when ⌥ is held or tapped, or where two fingers were held.
        // A transient popup: while it is open, a tap / click outside it closes it.
        .overlay {
            ZStack {
                if let b = session.toolBubble {
                    ToolPieLayer(bubble: b)
                        .transition(.opacity)
                }
            }
            .motion(.menu, open: session.toolBubble != nil)
        }
        .background(ShortcutLayer(showSettings: $showSettings, showOpen: $showOpen, newTrackTrigger: $newTrackTrigger))
        // The pointer takes the picked tool's shape (UI/ToolCursor.swift): a background view
        // that hooks the window's pointer, drawing nothing and taking no touches.
        .background(ToolCursorHost(session: session))
        // Three fingers anywhere: tap to undo, double-tap to redo (UI/UndoTapTracker.swift).
        // Not on the Projects page, where there is no song to step back through.
        .background(UndoTapLayer(undo: { if !session.projectsPageShowing { session.undo() } },
                                 redo: { if !session.projectsPageShowing { session.redo() } }))
        // Export Mix (UI/ExportMixWindow.swift): WAV first, MP3, the other formats; its card has
        // the same scrim as every modal card.
        .overlay {
            if session.exportWindowOpen {
                ExportMixWindow(isPresented: $session.exportWindowOpen)
                    .transition(.modalCard)
            }
        }
        .motion(.modal, open: session.exportWindowOpen)
        // Versions… (UI/ProjectVersionsWindow.swift), on the same scrim.
        .overlay {
            if session.versionsWindowOpen {
                ProjectVersionsWindow(isPresented: $session.versionsWindowOpen)
                    .transition(.modalCard)
            }
        }
        .motion(.modal, open: session.versionsWindowOpen)
        // ⌘K's command palette (UI/CommandPaletteView.swift), on the same scrim.
        .overlay {
            if session.commandPaletteOpen {
                CommandPaletteView(isPresented: $session.commandPaletteOpen)
                    .transition(.modalCard)
            }
        }
        .motion(.modal, open: session.commandPaletteOpen)
        .overlay {
            if session.liveLANWindowOpen, let live = session.liveLAN {
                LiveLANWindow(controller: live, isPresented: $session.liveLANWindowOpen)
                    .transition(.modalCard)
            }
        }
        .motion(.modal, open: session.liveLANWindowOpen)
        // Save as Template… (UI/SaveTemplateWindow.swift), on the same scrim.
        .overlay {
            if session.templateWindowOpen {
                SaveTemplateWindow(isPresented: $session.templateWindowOpen)
                    .transition(.modalCard)
            }
        }
        .motion(.modal, open: session.templateWindowOpen)
        // The Immersive panner (UI/ImmersiveWindow.swift): the room, the selected channel's place,
        // monitoring and the immersive meters, on the same scrim as every modal card.
        .overlay {
            if session.immersiveWindowOpen && session.project.immersive.enabled {
                ImmersiveWindow().transition(.modalCard)
            }
        }
        .motion(.modal, open: session.immersiveWindowOpen)
        // The wrench: the Settings window (UI/SettingsWindow.swift), drawn over the workspace with
        // its scrim (the one intentional cover: a tap on it closes the window).
        .overlay {
            if showSettings {
                SettingsWindow(isPresented: $showSettings)
                    .transition(.modalCard)
            }
        }
        .motion(.modal, open: showSettings)
        // Both Add Track keys resolve through one window-level, centered presentation.
        .environment(\.newTrackTrigger, $newTrackTrigger)
        .accessibilityHidden(newTrackTrigger != nil)
        .onChange(of: showOpen) { if $0 { newTrackTrigger = nil } }
        // A render hold must remain the only interactive surface, even if an asynchronous
        // render begins while the picker is up. A background export leaves it available.
        .onChange(of: session.renderJob?.background == false) { if $0 { newTrackTrigger = nil } }
        .overlayPreferenceValue(NewTrackPlayAnchorKey.self) { playAnchor in
            NewTrackPresentation(trigger: $newTrackTrigger, playAnchor: playAnchor, homeBottomInset: homeInset)
        }
    }

    private var automationMoveShown: Binding<Bool> {
        Binding<Bool>(get: { session.automationMoveOffer != nil }, set: { (on: Bool) in if !on { session.declineAutomationMove() } })
    }

    private var feedbackShown: Binding<Bool> {
        Binding<Bool>(get: { session.feedbackAlert }, set: { (on: Bool) in if !on && session.feedbackAlert { session.keepMonitoringOffAfterFeedback() } })
    }

    /// The question dialogs, share sheet, full-screen covers and first-appear work over the workspace.
    private func dialogs<Content: View>(_ content: Content) -> some View {
        content
        // Settings › App › Automation › Move Track Automation with Regions = Ask.
        .confirmationDialog("Move the track automation too?",
                            isPresented: automationMoveShown,
                            titleVisibility: .visible) {
            Button("Move Automation") { session.acceptAutomationMove() }
            Button("Keep in Place", role: .cancel) { session.declineAutomationMove() }
        } message: { Text("The moved regions have track automation under them. Change the default in Settings › App Settings › Automation.") }
        // Record's range is frozen at the press; never overwrite because a lane happens to be busy.
        .confirmationDialog("Recording range already contains clips",
                            isPresented: Binding(get: { session.sequencerRecordOffer != nil },
                                                 set: { if !$0 { session.cancelSequencerRecording() } }),
                            titleVisibility: .visible, presenting: session.sequencerRecordOffer) { offer in
            Button("Next Free Range") { session.finishSequencerRecording(offer, choice: .nextFreeRange) }
                .disabled(offer.nextFree == nil)
            Button("Replace Range", role: .destructive) { session.finishSequencerRecording(offer, choice: .replaceRange) }
            Button("Cancel", role: .cancel) { session.cancelSequencerRecording() }
        } message: { offer in Text(offer.message) }
        // Input monitoring's feedback protection (Model/Session+Monitoring.swift): a howl muted it.
        .confirmationDialog("Feedback detected",
                            isPresented: feedbackShown,
                            titleVisibility: .visible) {
            Button("Monitor Again") { session.monitorAgainAfterFeedback() }
            Button("Keep Monitoring Off", role: .cancel) { session.keepMonitoringOffAfterFeedback() }
        } message: { Text("A monitored input howled, so input monitoring was muted. Put on headphones or turn the microphone away from the speakers, then monitor again.") }
        // Relink… / Find Offline Sounds in Folder… (UI/ClipRelinkPicker.swift): the Files picker.
        .background(ClipRelinkPicker())
        // The system share sheet keeps its native look (OS presentation).
        .sheet(item: Binding(get: { session.exportURL.map { ShareItem(url: $0) } }, set: { if $0 == nil { session.exportURL = nil } })) { item in
            DAWShareSheet(items: [item.url])
        }
        // ⤢ in a plug-in window: the same plug-in, full screen; ⤡ (or closing it) returns.
        .background(Color.clear.fullScreenCover(isPresented: Binding(
            get: { session.pluginWindowFullScreen && session.fullScreenPluginWindow != nil && !session.popUpsHidden },
            set: { if !$0 { session.pluginWindowFullScreen = false } })) {
            if let win = session.fullScreenPluginWindow {
                PluginWindowView(instanceID: win, chrome: .fullScreen)
                    .id(win)
                    .sessionScene(session)
                    .environmentObject(clock)
                    .paletteScene()
            }
        })
        // PROJECTS: the reel-to-reel project menu (‹ in the top bar, All Projects…, ⌘O).
        .background(Color.clear.fullScreenCover(isPresented: $showOpen) {
            ProjectsView(isPresented: $showOpen, deck: session.projectsDeck)
                .sessionScene(session)
                .environmentObject(clock)
                .paletteScene()
        })
        // Save Preset… from any plug-in's preset menu, slot or card menu.
        .modifier(SavePresetAlert())
        // Rename… from the project name's menu (UI/ProjectRenameAlert.swift).
        .modifier(RenameProjectAlert())
        .modifier(SaveVersionAlert())
        // Audio editor › Functions › Spectral Edit… (Editors/SpectralEditorView.swift).
        .modifier(SpectralEditSheet())
        // An audio take folder's menu › Comp Takes… (Editors/CompTakesView.swift).
        .modifier(CompTakesSheet())
        // ⌘J on audio regions from several tracks (Model/Session+JoinRegions.swift).
        .alert("Join regions from \(session.joinMixdownAsk?.tracks ?? 0) tracks", isPresented: Binding(get: { session.joinMixdownAsk != nil }, set: { if !$0 { session.joinMixdownAsk = nil } })) {
            Button("Mono Mixdown") { session.answerJoinMixdown(mono: true) }
            Button("Stereo Mixdown") { session.answerJoinMixdown(mono: false) }
            Button("Cancel", role: .cancel) { session.joinMixdownAsk = nil }
        } message: {
            Text("The \(session.joinMixdownAsk?.regions ?? 0) regions are mixed into one audio region on the top track.")
        }
        // Save As… and Templates › Delete Template from the same menu.
        .modifier(SaveProjectAsAlert())
        .modifier(DeleteTemplateAlert())
        .alert("Recover unsaved work?", isPresented: Binding(get: { session.recoveryOffer != nil }, set: { if !$0 { session.declineRecovery() } })) {
            Button("Recover") { session.acceptRecovery() }
            Button("Start fresh", role: .cancel) { session.declineRecovery(); showOpen = true }
        } message: {
            Text("An autosave from a previous session was found (\(session.recoveryOffer?.name ?? "")).")
        }
        // Get Started opens by itself the first time a project shows (after the Projects page
        // closes, or after Recover), and only once (Model/Session+GetStarted.swift).
        .onChange(of: showOpen) { open in
            session.projectsPageShowing = open
            if !open { startGetStartedSoon() }
        }
        .onChange(of: session.recoveryOffer == nil) { cleared in if cleared && !showOpen { startGetStartedSoon() } }
        .onAppear {
            clock.start()
            // DAWBREAKER opens on the Projects page (the tapes). If there is unsaved work to
            // recover, that question comes first; Start fresh then goes to the tapes.
            if session.recoveryOffer == nil { showOpen = true }
        }
    }

    /// After the Projects page has slid away, so the card's slide is seen.
    private func startGetStartedSoon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + Motion.duration(.modal) + 0.1) {
            session.startGetStartedIfNew(projectsPageShowing: showOpen)
        }
    }

    /// The docked rack's bar: whose rack, how full (Audio FX only).
    private func rackTitle(_ id: UUID) -> String {
        guard let t = session.project.track(id) else { return "EFX RACK" }
        return "EFX RACK \(t.rack.loadedCount)/\(Rack.slotCount) · \(t.name.uppercased())"
    }

    private var editorTitle: String {
        guard let id = session.editorTrackID, let t = session.project.track(id) else { return "EDITOR" }
        if t.kind == .audio { return "AUDIO EDITOR" }
        if t.sequencer != nil {
            return "STEP SEQUENCER · \(t.name)"
        }
        if t.kind == .bus || t.kind == .master { return "EDITOR" }
        return "MIDI WINDOW · PIANO ROLL"
    }

    /// Compact tabs expose every open dock and Arrangement without destroying their
    /// open flags, selections or preferred saved heights. Scroll only if the center is narrow.
    private func compactDockTabs() -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                compactDockTab(nil, icon: "rectangle.split.3x1", name: "Arrangement")
                ForEach(session.openDocks, id: \.self) { dock in
                    switch dock {
                    case .editor: compactDockTab(dock, icon: "square.grid.2x2", name: "Editors")
                    case .plugins: compactDockTab(dock, icon: "powerplug", name: "Plug-ins")
                    case .mixer: compactDockTab(dock, icon: "slider.vertical.3", name: "Mixer")
                    }
                }
            }
            .padding(.horizontal, 6)
        }
        .frame(height: Session.compactDockTabHeight)
        .background(Hardware.arrangementChrome)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Open windows")
    }

    private func compactDockTab(_ dock: Session.Dock?, icon: String, name: String) -> some View {
        let selected = session.visibleCompactDock == dock
        return Button { session.selectCompactDock(dock) } label: {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(selected ? paletteWatch.accent : paletteWatch.textPrimary)
                .frame(width: 48, height: 44)
                .background {
                    if selected { RoundedRectangle(cornerRadius: 8).strokeBorder(paletteWatch.accent, lineWidth: 1.5).padding(2) }
                }
                .contentShape(Rectangle())
        }
        .shellKeyPress()
        .accessibilityLabel(name)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .helpTag(name)
    }

    /// A dock's drag bar: drag up/down to resize, double-tap or ✕ to close.
    /// A lower dock's drag bar: the shared border with the window above it (see
    /// Session.dragDockBorder): one grows exactly as the other shrinks.
    private func dockBar(title: String, dock: Session.Dock, close: @escaping () -> Void, grabber: Bool = false, column: CGFloat,
                         float: (() -> Void)? = nil, back: (String, () -> Void)? = nil) -> some View {
        let isFull = session.fullScreenDock == dock
        return DockDragBar(title: title,
                           onBegin: { session.borderDrag.dock = isFull || session.usesCompactDockTabs(column: column) ? nil : session.beginDockDrag(dock, column: column) },
                           onDrag: { dy in if let s = session.borderDrag.dock { session.dragDockBorder(s, dy: Double(dy)) } },
                           onClose: close,
                           backTitle: back?.0,
                           onBack: back?.1,
                           fullScreen: grabber ? isFull : nil,
                           onFullScreen: grabber ? { session.toggleMaximize(dock) } : nil,
                           onFloat: float)
            // Above its own window and every window above it (its ✕ is never covered), under
            // the windows below, so a window sliding up passes over the ones above it.
            .zIndex(dock == .editor ? 1.5 : (dock == .plugins ? 2.5 : 3.5))          // above every dock's contents, so its ✕ can never be covered
    }

    /// Play Surfaces' bar: drags from the height shown at the press (`shown`), never past `maxHeight`.
    private func dockBar(title: String, height: Binding<Double>, shown: @escaping () -> Double, close: @escaping () -> Void, maxHeight: Double = 1100) -> some View {
        DockDragBar(title: title,
                    onBegin: {
                        let start = min(shown(), maxHeight)
                        session.borderDrag.play = start
                        if height.wrappedValue != start { height.wrappedValue = start }
                    },
                    onDrag: { dy in
                        let v = min(max((session.borderDrag.play ?? height.wrappedValue) - Double(dy), 120), maxHeight)
                        if v != height.wrappedValue { height.wrappedValue = v }
                    },
                    onClose: close)
            .zIndex(2)
    }
}

/// The puller between docks: grip in the middle, title on the left, close on the right.
struct DockDragBar: View {
    /// A two-finger trackpad / mouse scroll passing over never takes this drag (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    @PaletteWatch() private var paletteWatch: ColorPalette
    @State private var press = BorderPress()
    let title: String
    /// The press: the owner notes where the border starts.
    let onBegin: () -> Void
    /// The whole distance moved since the press (screen points, > 0 = down).
    let onDrag: (CGFloat) -> Void
    let onClose: () -> Void
    /// ‹ on the left: back to what the dock showed before (unused by the docks today).
    var backTitle: String? = nil
    var onBack: (() -> Void)? = nil
    /// The full-screen grabber (Editor, Mixer): nil = none; true = this window is full screen.
    var fullScreen: Bool? = nil
    var onFullScreen: (() -> Void)? = nil
    /// The docked FX rack: lift it out into its floating window.
    var onFloat: (() -> Void)? = nil
    /// The keys on the bar (✕, full screen, float, back): 6 pt clear of the bar's top and foot.
    static let keyHeight: CGFloat = Session.dockBarHeight - 12
    var body: some View {
        ZStack {
            // Spatial: a glass strip like the Library rows and track headers (the frost shows
            // through it); Precision Dark and Reduce Transparency: the flat canvas.
            DockBarFill(palette: paletteWatch)
            HStack {
                if let onBack, let backTitle {
                    Button(action: onBack) {
                        HStack(spacing: 3) {
                            Image(systemName: "chevron.left").font(.system(size: 10, weight: .bold))
                            Text(backTitle).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                        }
                        .foregroundStyle(Hardware.textPrimary)
                        .padding(.horizontal, 8)
                        .frame(height: Self.keyHeight)
                        .neuRaised(Hardware.control, corner: 6, depth: 2)
                        .contentShape(Rectangle().inset(by: -8))
                    }
                    .buttonStyle(.plain)
                    .padding(.leading, 6)
                    .accessibilityLabel("Back to \(backTitle)")
                }
                Text(title.capitalized).font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Hardware.textSecondary).padding(.leading, 12).lineLimit(1)
                Spacer()
                if let onFloat {
                    Button(action: onFloat) {
                        Image(systemName: "macwindow.on.rectangle").font(.system(size: 11, weight: .bold)).foregroundStyle(Hardware.textPrimary)
                            .frame(width: 44, height: Self.keyHeight)
                            .neuRaised(Hardware.control, corner: 6, depth: 2)
                            .contentShape(Rectangle().inset(by: -10))
                    }
                    .buttonStyle(.plain)
                    .padding(.trailing, 4)
                    .accessibilityLabel("Float \(title) in its own window")
                }
                // Grabber: tap for full screen, tap again to put every window back.
                if let isFull = fullScreen, let onFullScreen {
                    Button(action: onFullScreen) {
                        VStack(spacing: 3) {
                            Capsule().frame(width: 18, height: 2)
                            Capsule().frame(width: 18, height: 2)
                        }
                        .foregroundStyle(isFull ? Hardware.accentInk : Hardware.textPrimary)
                        .frame(width: 44, height: Self.keyHeight)
                        .neuKey(on: isFull, fill: Hardware.control, onFill: Hardware.accent, corner: 4, depth: 2)
                        // Slim key, finger-sized touch: the hit area reaches 10 pt past it.
                        .contentShape(Rectangle().inset(by: -10))
                    }
                    .buttonStyle(.plain)
                    .padding(.trailing, 4)
                    .accessibilityLabel(isFull ? "Exit full screen \(title)" : "Full screen \(title)")
                    .accessibilityAddTraits(isFull ? .isSelected : [])
                }
                // Close: a real finger-sized key, not a speck.
                Button(action: onClose) {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .heavy)).foregroundStyle(Hardware.textPrimary)
                        .frame(width: 56, height: Self.keyHeight)
                        .neuRaised(Hardware.control, corner: 4, depth: 2)
                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Hardware.shade(0.6), lineWidth: 1))
                        .contentShape(Rectangle().inset(by: -10))
                }
                .buttonStyle(.plain)
                .padding(.trailing, 6)
                .accessibilityLabel("Close \(title)")
            }
            Capsule().fill(Hardware.wash(0.45)).frame(width: 52, height: 4).allowsHitTesting(false)
        }
        .frame(height: Session.dockBarHeight)      // 32 pt: a firm grip and a full-size ✕, still small beside the windows
        .overlay(alignment: .top) { Rectangle().fill(Hardware.wash(0.08)).frame(height: 1) }
        .overlay(alignment: .bottom) { Rectangle().fill(Hardware.edge).frame(height: 1) }
        .contentShape(Rectangle().inset(by: -8))
        .borderDrag(gate: pressGate, press: press, vertical: true, began: onBegin, moved: onDrag)
        .onTapGesture(count: 2) { onClose() }
        .accessibilityLabel("\(title) resize bar; double-tap to close")
    }
}

/// A dock bar's strip. Spatial: a glass plate (the panel colour at the plate cover, a sheen and a
/// light top edge), so the frost under it shows through like the Library rows. Precision Dark
/// and Reduce Transparency: the flat canvas.
struct DockBarFill: View {
    let palette: ColorPalette
    var body: some View {
        let p = palette
        if p.spatial && !p.solidGlass {
            Rectangle().fill(p.panel.opacity(SpatialLook.plateOpacity(p)))
                .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(p.isLight ? 0.70 : 0.16)).frame(height: 1) }
        } else {
            p.canvas
        }
    }
}

/// A border being dragged (dock bar or panel grabber): where its press began (nil = none yet).
/// A drag SwiftUI cancels never ends, so a new start point also counts as a new press.
final class BorderPress { var start: CGPoint? = nil }

extension View {
    /// Drag a border so it stays under the pointer (trackpad click-drag, mouse, finger): the
    /// owner hears `began` once a real press is seen, then `moved` with the whole distance since
    /// the press, measured on the screen. (Measured in the border's own space, which moves with
    /// the border, each step came out short and the border fell behind the pointer.)
    func borderDrag(gate: PressGate, press: BorderPress, vertical: Bool,
                    began: @escaping () -> Void, moved: @escaping (CGFloat) -> Void) -> some View {
        // Trackpad / mouse over the border: the resize pointer along its drag (Intelligent Cursor).
        cursorZone(vertical ? .resizeV : .resizeH, level: CursorLevel.border)
        .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { g in
                guard gate.admit(g.startLocation) else { return }
                if press.start != g.startLocation { press.start = g.startLocation; began() }
                moved(vertical ? g.translation.height : g.translation.width)
            }
            .onEnded { g in _ = gate.end(g.startLocation); press.start = nil })
    }
}

/// The thin grabber between panels: drag to resize, double-tap to close.
struct Grabber: View {
    /// A two-finger trackpad / mouse scroll passing over never takes this drag (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    @PaletteWatch() private var paletteWatch: ColorPalette
    enum Axis { case horizontal, vertical }
    @State private var press = BorderPress()
    let axis: Axis
    /// The press: the owner notes where the border starts.
    let onBegin: () -> Void
    /// The whole distance moved since the press (screen points).
    let onDrag: (CGFloat) -> Void
    let onDoubleTap: () -> Void

    var body: some View {
        ZStack {
            // Between two side cards the backdrop shows through (UI/SpatialShell.swift › SidePanelCard).
            Rectangle().fill(axis == .vertical ? Color.clear : Hardware.rail)
            Capsule().fill(Hardware.textSecondary)
                .frame(width: axis == .horizontal ? 44 : 4, height: axis == .horizontal ? 4 : 44)
        }
        .frame(width: axis == .vertical ? 12 : nil, height: axis == .horizontal ? 12 : nil)
        .contentShape(Rectangle())
        .borderDrag(gate: pressGate, press: press, vertical: axis == .horizontal, began: onBegin, moved: onDrag)
        .onTapGesture(count: 2) { onDoubleTap() }
        .accessibilityLabel("Resize handle; double-tap to toggle the panel")
    }
}

// MARK: - Control bar (top bar)

// (bottom pane is now Quick Track: UI/QuickTrackView.swift.)

// MARK: - Bottom toolbar

private struct ShareItem: Identifiable { let url: URL; var id: URL { url } }

/// The system share sheet (Files, AirDrop, Mail…) for an exported mix.
private struct DAWShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}


// MARK: - Tool pie (⌥ held or tapped, or two-finger touch-and-hold)

/// The pie's geometry: slices clockwise from the top, a dead centre, a little slack outside the
/// rim. Pure maths so the self-tests can check it.
enum ToolPieGeometry {
    static let outerRadius: CGFloat = 92
    static let innerRadius: CGFloat = 28
    /// Moving the pointer this far from the centre in a slice's direction points at it.
    static let deadZone: CGFloat = 18
    /// The ring's width centre, where each icon sits.
    static var iconRadius: CGFloat { (outerRadius + innerRadius) / 2 + 2 }

    /// Centre angle of slice `i` of `n`, in radians, 0 = right, clockwise on screen (top = -π/2).
    static func angle(of i: Int, count n: Int) -> Double { -Double.pi / 2 + Double(i) * 2 * .pi / Double(max(n, 1)) }

    /// The slice in direction (dx, dy) from the centre (screen y grows down). `reach` caps the
    /// distance (nil = any distance, as for the ⌘ pointer moving toward a slice).
    static func slice(dx: CGFloat, dy: CGFloat, count n: Int, reach: CGFloat? = nil) -> Int? {
        guard n > 0 else { return nil }
        let d = (dx * dx + dy * dy).squareRoot()
        guard d >= deadZone else { return nil }
        if let reach, d > reach { return nil }
        let step = 2 * Double.pi / Double(n)
        var a = atan2(Double(dy), Double(dx)) + Double.pi / 2 + step / 2   // 0 at the top slice's leading edge
        a = a.truncatingRemainder(dividingBy: 2 * .pi); if a < 0 { a += 2 * .pi }
        return min(n - 1, Int(a / step))
    }

    /// Where the pie's centre goes: on the point, pulled in so the whole pie stays on screen.
    static func centre(for p: CGPoint, in size: CGSize) -> CGPoint {
        let m = outerRadius + 6
        return CGPoint(x: min(max(p.x, m), max(m, size.width - m)), y: min(max(p.y, m), max(m, size.height - m)))
    }
}

/// The full-screen layer while the pie is open: follows the pointer to light the slice it moves
/// toward, and closes the pie on a tap outside it.
struct ToolPieLayer: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let bubble: Session.ToolBubble
    @EnvironmentObject var session: Session

    var body: some View {
        GeometryReader { g in
            let frame = g.frame(in: .global)
            let c = ToolPieGeometry.centre(for: CGPoint(x: bubble.point.x - frame.minX, y: bubble.point.y - frame.minY), in: g.size)
            let tools = bubble.tools
            ZStack(alignment: .topLeading) {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { session.toolBubble = nil }
                ToolPieView(bubble: bubble, tools: tools)
                    .frame(width: ToolPieGeometry.outerRadius * 2, height: ToolPieGeometry.outerRadius * 2)
                    .position(c)
            }
            // Pointer moves (trackpad / mouse): the slice it moves toward lights up; letting go of
            // ⌥ (or tapping it again) picks it (Session.setOptionHeld).
            .onContinuousHover(coordinateSpace: .local) { phase in
                guard case .active(let p) = phase else { return }
                let i = ToolPieGeometry.slice(dx: p.x - c.x, dy: p.y - c.y, count: tools.count,
                                              reach: bubble.touch ? ToolPieGeometry.outerRadius + 24 : nil)
                let t = i.map { tools[$0] }
                if session.toolPieHover != t { session.toolPieHover = t }
            }
        }
    }
}

/// The pie itself: one slice per tool with its icon and name; the window's pointer tool has an
/// accent ring, the slice being pointed at is filled with the accent. Tap / click a slice, or
/// drag a finger onto one and lift, to pick it (it becomes the pointer); the centre closes the pie.
struct ToolPieView: View {
    /// A two-finger trackpad / mouse scroll passing over never takes this drag (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    @PaletteWatch() private var paletteWatch: ColorPalette
    let bubble: Session.ToolBubble
    let tools: [EditTool]
    @EnvironmentObject var session: Session

    /// The ⌥ pie rings the stored secondary tool; the touch pie rings its primary tool.
    private var current: EditTool { bubble.touch ? session.tool(bubble.window) : session.cmdTool(bubble.window) }

    // The hovered slice lives in the gesture box (Model/GestureBox.swift).
    var body: some View { Watching(session.gesture) { gestureBody } }

    @ViewBuilder private var gestureBody: some View {
        let R = ToolPieGeometry.outerRadius
        let n = tools.count
        let hover = session.toolPieHover
        ZStack {
            ForEach(Array(tools.enumerated()), id: \.element) { i, t in
                let on = hover == t
                let a = ToolPieGeometry.angle(of: i, count: n)
                let wedge = PieWedge(index: i, count: n, inner: ToolPieGeometry.innerRadius, outer: R, gapDegrees: n > 1 ? 1.5 : 0)
                ZStack {
                    wedge.fill(on ? Hardware.accent : Hardware.control)
                    if t == current && !on {
                        wedge.stroke(Hardware.accent, lineWidth: 2)
                    }
                    VStack(spacing: 2) {
                        Image(systemName: t.symbol).font(.system(size: 19, weight: .semibold))
                        Text(t.rawValue).font(.system(size: ShellType.floor, weight: .bold)).kerning(0.4)
                            .lineLimit(1).minimumScaleFactor(0.7)
                    }
                    // Narrower when the pie has many slices (the audio editor's seven).
                    .frame(width: min(58, 2 * .pi * ToolPieGeometry.iconRadius / CGFloat(max(n, 1)) - 4))
                    .foregroundStyle(on ? Hardware.accentInk : Hardware.textPrimary)
                    .position(x: R + ToolPieGeometry.iconRadius * CGFloat(cos(a)),
                              y: R + ToolPieGeometry.iconRadius * CGFloat(sin(a)))
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(t.rawValue.capitalized + " tool")
                .accessibilityAddTraits(t == current ? [.isButton, .isSelected] : .isButton)
                .accessibilityAction { session.pickTool(t) }
            }
            // The hub: ⌥ (or the touch pie's ✕), ringed like the rim.
            Circle().fill(Hardware.popover).frame(width: ToolPieGeometry.innerRadius * 2 - 6, height: ToolPieGeometry.innerRadius * 2 - 6)
            Image(systemName: bubble.touch ? "xmark" : "option")
                .font(.system(size: 14, weight: .bold)).foregroundStyle(Hardware.textSecondary)
                .accessibilityLabel("Close tools")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { session.toolBubble = nil }
        }
        .frame(width: R * 2, height: R * 2)
        .background(Circle().fill(Hardware.popover))
        .overlay(Circle().strokeBorder(ColorPalette.current.divider, lineWidth: 1))
        .clipShape(Circle())
        .contentShape(Circle())
        // One gesture for tap, click and drag-and-lift: where it ends picks the slice there.
        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { v in
                guard pressGate.admit(v.startLocation) else { return }
                let i = ToolPieGeometry.slice(dx: v.location.x - R, dy: v.location.y - R, count: n, reach: R + 24)
                let t = i.map { tools[$0] }
                if session.toolPieHover != t { session.toolPieHover = t }
            }
            .onEnded { v in
                guard pressGate.end(v.startLocation) else { return }
                if let i = ToolPieGeometry.slice(dx: v.location.x - R, dy: v.location.y - R, count: n, reach: R + 24) {
                    session.pickTool(tools[i])
                } else if bubble.touch || hypot(v.location.x - R, v.location.y - R) < ToolPieGeometry.deadZone {
                    session.toolBubble = nil
                }
            })
    }
}

/// One ring slice of the tool pie (slice `index` of `count`, clockwise from the top).
struct PieWedge: Shape {
    var index: Int
    var count: Int
    var inner: CGFloat
    var outer: CGFloat
    var gapDegrees: Double

    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let step = 360.0 / Double(max(count, 1))
        let mid = ToolPieGeometry.angle(of: index, count: count) * 180 / .pi
        let a0 = Angle(degrees: mid - step / 2 + gapDegrees / 2)
        let a1 = Angle(degrees: mid + step / 2 - gapDegrees / 2)
        var p = Path()
        p.addArc(center: c, radius: outer, startAngle: a0, endAngle: a1, clockwise: false)
        p.addArc(center: c, radius: inner, startAngle: a1, endAngle: a0, clockwise: true)
        p.closeSubpath()
        return p
    }
}

/// The card over the screen while a Freeze / Bounce / Join / mix bounce renders in the background.
/// An export rendering while the song stays editable: title, a thin bar, percent and (stems)
/// Cancel, in one row at the top. Takes touches only on itself.
struct ExportProgressChip: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let job: Session.RenderJob
    let cancel: () -> Void
    var body: some View {
        let p = min(max(job.progress, 0), 1)
        HStack(spacing: 12) {
            Text(job.title.uppercased()).font(Hardware.label(11)).kerning(1.2).foregroundStyle(Hardware.textPrimary)
                .lineLimit(1).minimumScaleFactor(0.7)
            ProgressView(value: p).progressViewStyle(.linear).tint(Hardware.accent).frame(width: 140)
            Text("\(Int((p * 100).rounded())) %").font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(Hardware.textSecondary).frame(width: 44, alignment: .trailing)
            if job.cancellable {
                Button(action: cancel) {
                    Text(job.cancelling ? "CANCELLING" : "CANCEL").font(Hardware.label(11)).kerning(1.2)
                        .foregroundStyle(job.cancelling ? Hardware.textSecondary : Hardware.textPrimary)
                        .frame(width: 96, height: 30)
                        .neuRaised(Hardware.control, corner: 6, depth: 2)
                        .contentShape(Rectangle().inset(by: -7))
                }
                .buttonStyle(.plain)
                .shellKeyPress()
                .disabled(job.cancelling)
                .accessibilityLabel(job.cancelling ? "Cancelling" : "Cancel export")
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
        .background(RoundedRectangle(cornerRadius: 12).fill(Hardware.popover))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Hardware.textSecondary.opacity(0.18)))
        .accessibilityElement(children: .contain)
    }
}

struct RenderProgressCard: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let job: Session.RenderJob
    /// The Cancel key's action, shown only for a cancellable job (Freeze).
    let cancel: () -> Void
    var body: some View {
        // A dark scrim and a popover-role card: bright regions behind never compete with the text.
        PaletteModalCard(preferredWidth: 308) { bounds in
            VStack(spacing: 10) {
                ModalScrollBody {
                    VStack(spacing: 10) {
                        Text(job.title.uppercased() + "…").font(Hardware.label(12)).kerning(1.5).foregroundStyle(Hardware.textPrimary)
                        ProgressView(value: min(max(job.progress, 0), 1)).progressViewStyle(.linear).tint(Hardware.accent).frame(maxWidth: min(260, bounds.contentWidth))
                        Text("\(Int((min(max(job.progress, 0), 1) * 100).rounded())) %").font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Hardware.textSecondary)
                    }
                    .accessibilityElement(children: .combine)
                }
                if job.cancellable {
                    // Stops the render and leaves the track as it was (Esc does the same). The
                    // key keeps its size while it stops, so nothing on the card moves.
                    Button(action: cancel) {
                        Text(job.cancelling ? "CANCELLING" : "CANCEL").font(Hardware.label(12)).kerning(1.5)
                            .foregroundStyle(job.cancelling ? Hardware.textSecondary : Hardware.textPrimary)
                            .frame(width: 120, height: 40)
                            .neuRaised(Hardware.control, corner: 8, depth: 2)
                            .contentShape(Rectangle())
                    }
                    .shellKeyPress()
                    .disabled(job.cancelling)
                    .keyboardShortcut(.cancelAction)
                    .padding(.top, 4)
                    .accessibilityLabel(job.cancelling ? "Cancelling" : "Cancel freeze")
                    .layoutPriority(1)
                }
            }
        }
        .transition(.modalCard)
    }
}
