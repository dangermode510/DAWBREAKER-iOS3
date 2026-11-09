// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - The workstation shell: Logic Pro for iPad's layout, DAWBREAKER's scheme and plug-ins
//
//   Control bar     back · project · transport (rewind, forward, to start, play, record, capture,
//                   cycle) · LCD (bars/beats, time, tempo, signature, key, MIDI, CPU) · metronome,
//                   count-in, tuner · share, undo, redo, more
//   Browser (left)  DANGER AUDIO SOUNDS / YOUR SOUNDS, slides in from the left (Y)
//   Tracks Area     the main screen: track headers, ruler, regions
//   Inspector strip Track · Sends · Output tabs, automation mode (I)
//   Plug-in area    the selected track's MIDI FX + · instrument · Audio FX cards · +
//   Docks stack like Logic for iPad: Tracks · Editor (E) · Plug-ins (B, a track's Efx Rack, or a plug-in's own window)
//   · Mixer (X) · bottom buttons · Play Surfaces (P) at the very bottom; all can be open at once,
//   each resizes from its own drag bar, and opening one shrinks the others to make room
//   Bottom toolbar  browser, mixer, inspector · editor, metronome, mixer · play surface

struct RootView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    @State private var showSettings = false
    @State private var showOpen = false
    /// The screen's home-indicator strip (bottom safe-area inset), for the bottom bar.
    @State private var homeInset: CGFloat = 0

    // The body is split in two (workspace + the dialogs and covers) so the compiler checks it in time.
    var body: some View {
        dialogs(workspace)
    }

    private var workspace: some View {
        VStack(spacing: 0) {
            // Settings › Appearance › Theme (UI/ShellTheme.swift): the Classic or Alternate shell (Glass is the Alternate layout in glass).
            if ShellTheme.isAlternate {
                AltTopBar(showSettings: $showSettings, showOpen: $showOpen, history: session.history)
            } else {
                TopBar(showSettings: $showSettings, showOpen: $showOpen, history: session.history)
            }
            GeometryReader { outer in
            // Left side: Library · Inspector · Fader/VU, side by side, all open at once if
            // wanted, together never wider than 45 % of the screen; the Tracks area keeps the rest.
            let side = session.leftWidths(total: outer.size.width)
            // A window made full screen by its grabber covers the side panels and the Tracks
            // area too; they keep their state and come back when the grabber is tapped again.
            let full = session.fullScreenDock
            HStack(spacing: 0) {
                if ShellTheme.isAlternate {
                    // Alternate theme, Logic Pro for iPad's way: Library and Inspector are two
                    // pages of ONE fixed-width slot. Switching pages cross-fades inside the slot
                    // (for those moments both pages are drawn in it, fading, then only one is
                    // left). Opening or closing the slot slides it in from the left edge and back
                    // out (UI/Motion.swift), its border with it.
                    if (session.browserOpen || session.inspectorOpen) && full == nil {
                        HStack(spacing: 0) {
                            ZStack {
                                if session.browserOpen {
                                    BrowserPanel(registry: session.plugins).transition(.opacity)
                                }
                                if session.inspectorOpen {
                                    TrackInspectorPanel().transition(.opacity)
                                }
                            }
                            .frame(width: side.browser)
                            .animation(Motion.panel, value: session.leftPanel)
                            .clipped().contentShape(Rectangle()).dawMenuClip()
                            Grabber(axis: .vertical,
                                    onDrag: { dx in session.dragLibraryBorder(dx: Double(dx), total: outer.size.width) },
                                    onDoubleTap: { session.browserOpen = false; session.inspectorOpen = false })
                        }
                        .transition(.panel(from: .leading))
                    }
                } else {
                    // Classic: each panel slides in from the left edge with its border, and back
                    // out (UI/Motion.swift).
                    if session.browserOpen && full == nil {
                        HStack(spacing: 0) {
                            BrowserPanel(registry: session.plugins)
                                .frame(width: side.browser)
                                .clipped().contentShape(Rectangle()).dawMenuClip()
                            Grabber(axis: .vertical,
                                    onDrag: { dx in session.dragLibraryBorder(dx: Double(dx), total: outer.size.width) },
                                    onDoubleTap: { session.browserOpen = false })
                        }
                        .transition(.panel(from: .leading))
                    }
                    if session.inspectorOpen && full == nil {
                        HStack(spacing: 0) {
                            TrackInspectorPanel()
                                .frame(width: side.inspector)
                                .clipped().contentShape(Rectangle()).dawMenuClip()
                            Grabber(axis: .vertical,
                                    onDrag: { dx in session.inspectorWidth = Session.clampSide(session.inspectorWidth + Double(dx), minimum: 200, others: side.browser + side.fader, total: outer.size.width) },
                                    onDoubleTap: { session.inspectorOpen = false })
                        }
                        .transition(.panel(from: .leading))
                    }
                }
                if session.faderDockOpen && full == nil {
                    FaderDock().frame(width: side.fader).transition(.panel(from: .leading))
                }
                // Center column: Tracks on top, then every open dock, each with its own drag bar.
                // Docks share the column; Tracks keeps the rest (never less than 150 pt, so the
                // arrangement stays visible with every window open). Double-tap a bar to close it.
                GeometryReader { geo in
                    // Logic's sizes and give-way order (Session.dockLayout).
                    let layout = session.dockLayout(column: geo.size.height)
                    let fullHeight = max(0, geo.size.height - Session.dockBarHeight)
                    VStack(spacing: 0) {
                        if full == nil {
                            TracksAreaView()
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        // Each window slides up from the bottom edge with its bar, and back down
                        // behind the ones below it (UI/Motion.swift).
                        if session.editorOpen && (full == nil || full == .editor) {
                            VStack(spacing: 0) {
                                dockBar(title: editorTitle, dock: .editor, close: { session.editorOpen = false }, grabber: true)
                                EditorPaneView().frame(height: full == .editor ? fullHeight : (layout[.editor] ?? 0)).clipped().dawMenuClip().contentShape(Rectangle())
                            }
                            .transition(.dockWindow)
                            .zIndex(1)
                        }
                        if session.pluginAreaOpen && (full == nil || (full == .plugins && session.pluginDockShowsRack)) {
                            if let rackID = session.dockedRackID {
                                // The track's Efx Rack / MIDI FX rack, docked here (no
                                // overlays). Its bar resizes it like any window, ≡ fills the
                                // screen, ✕ closes it; it follows the selected track.
                                VStack(spacing: 0) {
                                    dockBar(title: rackTitle(rackID), dock: .plugins, close: { session.closeRack() }, grabber: true,
                                            float: { session.setRackFloating(true) })
                                    RackDrawerView(channelID: rackID)
                                        .id(rackID)        // fresh drawer state per track; each track's chain is its own
                                        .frame(height: full == .plugins ? fullHeight : (layout[.plugins] ?? 0))
                                        .clipped().dawMenuClip().contentShape(Rectangle())
                                }
                                .transition(.dockWindow)
                                .zIndex(2)
                            } else {
                                // Quick Track (B): one size, no drag bar (Logic); swipe its header
                                // down to hide it. It slides away behind the windows below it.
                                QuickTrackArea()
                                    .frame(height: layout[.plugins] ?? 0, alignment: .top).clipped().dawMenuClip().contentShape(Rectangle())
                                    .transition(.dockWindow)
                                    .zIndex(2)
                            }
                        }
                        // The mixer always docks LAST, right on top of the bottom buttons, so the
                        // faders sit at the bottom of the screen; the Plug-ins window (Quick
                        // Track or the docked Efx Rack) always sits directly above it.
                        if session.mixerPaneOpen && (full == nil || full == .mixer) {
                            VStack(spacing: 0) {
                                dockBar(title: "MIXER", dock: .mixer, close: { session.mixerPaneOpen = false }, grabber: true)
                                Group { if ShellTheme.isAlternate { AltMixerView() } else { MixerView() } }.frame(height: full == .mixer ? fullHeight : (layout[.mixer] ?? 0)).clipped().dawMenuClip().contentShape(Rectangle())
                            }
                            .transition(.dockWindow)
                            .zIndex(3)
                        }
                    }
                    // Windows slide up from the bottom edge and back down behind the ones below.
                    .animation(Motion.dock, value: session.openDocks)
                    .animation(Motion.dock, value: session.fullScreenDock)
                    .animation(Motion.dock, value: session.pluginDockContent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Side panels slide in from the left and back out; the Tracks area glides to make room.
            .animation(Motion.panel, value: session.browserOpen)
            .animation(Motion.panel, value: session.inspectorOpen)
            .animation(Motion.panel, value: session.faderDockOpen)
            .animation(Motion.panel, value: session.fullScreenDock)
            }
            // The FX rack as a floating window (2026-11-04): moved by its title bar,
            // resized from its edges and corner, kept inside the workspace (UI/FloatingRackWindow.swift).
            // An intentional overlay: it is a window over the workspace, listed in docs/STATUS.md.
            // The Step Sequencer window (2026-11-07, UI/FloatingSequencerWindow.swift): the same kind
            // of window, under the rack so a lane's Audio FX… shows over it.
            .overlay { FloatingSequencerLayer() }
            .overlay { FloatingRackLayer() }
            // Plug-in windows (2026-11-08, UI/FloatingPluginWindows.swift): every plug-in in its
            // own floating window, tiled side by side, tucked to the screen's edges (and back)
            // by a three-finger swipe down. Intentional overlays (windows over the workspace), listed
            // in docs/STATUS.md. Above the rack, so a plug-in opened from the rack shows over it.
            .overlay { FloatingPluginLayer() }
            // The bottom bar: a 57 pt key band, and the home-indicator strip under it when the bar
            // is the bottom-most thing on screen (with Play Surfaces open they take the bottom edge).
            if ShellTheme.isAlternate { AltViewBar(homeInset: session.playSurfaceOpen ? 0 : homeInset) }
            else { ViewBar(homeInset: session.playSurfaceOpen ? 0 : homeInset) }
            // Play Surfaces always dock at the very bottom, under the button rail (Logic for
            // iPad): 364 pt alone, ~31 % of the screen while another window is open.
            if session.playSurfaceOpen {
                VStack(spacing: 0) {
                    dockBar(title: "PLAY SURFACES", height: $session.playHeight, close: { session.playSurfaceOpen = false }, maxHeight: 520)
                    PlaySurfaceView().frame(height: session.playSurfaceHeight(screen: UIScreen.main.bounds.height)).clipped().dawMenuClip().contentShape(Rectangle())
                }
                .transition(.dockWindow)
            }
        }
        .animation(Motion.dock, value: session.playSurfaceOpen)
        // The bottom bar (or Play Surfaces) reaches the screen's bottom edge: no empty strip of
        // background under it. The bar keeps its keys above the home indicator by filling the
        // home-indicator strip with its own surface (`BottomBar`). The keyboard inset still applies.
        .ignoresSafeArea(.container, edges: .bottom)
        .readHomeInset($homeInset)
        // A tap on the bottom bar is a tap; a swipe up there needs a second swipe to go home.
        .defersSystemGestures(on: .bottom)
        // Glass theme (UI/Glass.swift): a still wallpaper the glass bars and panes sit on.
        .background {
            if ShellTheme.isGlass { GlassWallpaper(palette: paletteWatch).ignoresSafeArea() }
            else { Hardware.surround.ignoresSafeArea() }
        }
        // Freeze / Bounce / Join / Export Mix render in the background: the screen keeps moving
        // and this card shows how far it is. It takes the touches meanwhile, because an edit
        // mid-render would change what is being rendered.
        .overlay {
            ZStack {
                if let job = session.renderJob { RenderProgressCard(job: job) }
            }
            .animation(Motion.modal, value: session.renderJob == nil)
        }
        .overlay(alignment: .bottom) {
            // Learn MIDI keeps its line up while it listens (⌘L ends it).
            if let m = session.midiLearnOn ? session.learnStatus : session.transientMessage {
                Text(m).font(Hardware.label(10)).kerning(1).foregroundStyle(Hardware.accentInk)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 3).fill(Hardware.accent))
                    // Clear of the bottom bar (band + home-indicator strip), never over its keys.
                    .padding(.bottom, BottomBar.height(homeInset: homeInset) + 23)
                    .allowsHitTesting(false)      // a toast never eats a tap on what is under it
                    .transition(.opacity)
            }
        }
        // The tool pie: centred on the pointer when ⌥ is held or tapped, or where two fingers were held.
        // A transient popup: while it is open, a tap / click outside it closes it.
        .overlay {
            if let b = session.toolBubble {
                ToolPieLayer(bubble: b)
                    .transition(.opacity.combined(with: .scale(scale: 0.85)))
            }
        }
        .animation(.easeOut(duration: 0.12), value: session.toolBubble)
        .background(ShortcutLayer(showSettings: $showSettings, showOpen: $showOpen))
        // The pointer takes the picked tool's shape (UI/ToolCursor.swift): a background view
        // that hooks the window's pointer, drawing nothing and taking no touches.
        .background(ToolCursorHost(session: session))
        // Three fingers down on the screen shows / hides the plug-in windows; three fingers up
        // is left to iPadOS (a recognizer on the window; draws nothing, takes no touches).
        .background(PluginWindowSwipeHost(session: session))
        // Export Mix (UI/ExportMixWindow.swift): WAV first, MP3, the other formats; its card has
        // the same scrim as every modal card.
        .overlay {
            if session.exportWindowOpen {
                ExportMixWindow(isPresented: $session.exportWindowOpen)
                    .transition(.modalCard)
            }
        }
        .animation(Motion.modal, value: session.exportWindowOpen)
        // The Immersive panner (UI/ImmersiveWindow.swift): the room, the selected channel's place,
        // monitoring and the immersive meters, on the same scrim as every modal card.
        .overlay {
            if session.immersiveWindowOpen && session.project.immersive.enabled {
                ImmersiveWindow().transition(.modalCard)
            }
        }
        .animation(Motion.modal, value: session.immersiveWindowOpen)
        // The wrench: the Settings window (UI/SettingsWindow.swift), drawn over the workspace with
        // its scrim (the one intentional cover: a tap on it closes the window).
        .overlay {
            if showSettings {
                SettingsWindow(isPresented: $showSettings)
                    .transition(.modalCard)
            }
        }
        .animation(Motion.modal, value: showSettings)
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
        // Input monitoring's feedback protection (Model/Session+Monitoring.swift): a howl muted it.
        .confirmationDialog("Feedback detected",
                            isPresented: feedbackShown,
                            titleVisibility: .visible) {
            Button("Monitor Again") { session.monitorAgainAfterFeedback() }
            Button("Keep Monitoring Off", role: .cancel) { session.keepMonitoringOffAfterFeedback() }
        } message: { Text("A monitored input howled, so input monitoring was muted. Put on headphones or turn the microphone away from the speakers, then monitor again.") }
        // The system share sheet keeps its native look (OS presentation).
        .sheet(item: Binding(get: { session.exportURL.map { ShareItem(url: $0) } }, set: { if $0 == nil { session.exportURL = nil } })) { item in
            DAWShareSheet(items: [item.url])
        }
        // ⤢ in a plug-in window: the same plug-in, full screen; ⤡ (or closing it) returns.
        .background(Color.clear.fullScreenCover(isPresented: Binding(
            get: { session.pluginWindowFullScreen && session.fullScreenPluginWindow != nil },
            set: { if !$0 { session.pluginWindowFullScreen = false } })) {
            if let win = session.fullScreenPluginWindow {
                PluginWindowView(instanceID: win, chrome: .fullScreen)
                    .id(win)
                    .environmentObject(session)
                    .environmentObject(clock)
                    .paletteScene()
            }
        })
        // PROJECTS: the reel-to-reel project menu (‹ in the top bar, All Projects…, ⌘O).
        .background(Color.clear.fullScreenCover(isPresented: $showOpen) {
            ProjectsView(isPresented: $showOpen, deck: session.tapeDeck)
                .environmentObject(session)
                .environmentObject(clock)
                .paletteScene()
        })
        .alert("Recover unsaved work?", isPresented: Binding(get: { session.recoveryOffer != nil }, set: { if !$0 { session.declineRecovery() } })) {
            Button("Recover") { session.acceptRecovery() }
            Button("Start fresh", role: .cancel) { session.declineRecovery(); showOpen = true }
        } message: {
            Text("An autosave from a previous session was found (\(session.recoveryOffer?.name ?? "")).")
        }
        .onAppear {
            clock.start()
            // DAWBREAKER opens on the Projects page (the tapes). If there is unsaved work to
            // recover, that question comes first; Start fresh then goes to the tapes.
            if session.recoveryOffer == nil { showOpen = true }
        }
    }

    private var openDockHeights: [CGFloat] {
        var h: [CGFloat] = []
        if session.mixerPaneOpen { h.append(mixerDockHeight) }
        if session.editorOpen { h.append(CGFloat(session.editorHeight)) }
        if session.pluginAreaOpen { h.append(CGFloat(session.dockHeight(.plugins))) }
        return h
    }

    /// Strips plus, when a track's FX rack is open, the rack drawer stacked above them.
    private var mixerDockHeight: CGFloat {
        return CGFloat(session.mixerHeight)
    }

    /// The docked rack's bar: whose rack, how full (Audio FX only).
    private func rackTitle(_ id: UUID) -> String {
        guard let t = session.project.track(id) else { return "EFX RACK" }
        return "EFX RACK \(t.rack.loadedCount)/\(Rack.slotCount) · \(t.name.uppercased())"
    }

    private var editorTitle: String {
        guard let id = session.editorTrackID, let t = session.project.track(id) else { return "EDITOR" }
        if t.kind == .audio { return "AUDIO EDITOR" }
        if let main = session.project.sequencerMainID(for: id) {
            return "STEP SEQUENCER · \(session.project.track(main)?.name ?? t.name)"
        }
        if t.kind == .bus || t.kind == .master { return "EDITOR" }
        return "MIDI WINDOW · PIANO ROLL"
    }

    /// A dock's drag bar: drag up/down to resize, double-tap or ✕ to close.
    /// A lower dock's drag bar: the shared border with the window above it (see
    /// Session.dragDockBorder): one grows exactly as the other shrinks.
    private func dockBar(title: String, dock: Session.Dock, close: @escaping () -> Void, grabber: Bool = false, float: (() -> Void)? = nil,
                         back: (String, () -> Void)? = nil) -> some View {
        let isFull = session.fullScreenDock == dock
        return DockDragBar(title: title,
                           onDrag: { dy in if !isFull { session.dragDockBorder(above: dock, dy: Double(dy)) } },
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

    private func dockBar(title: String, height: Binding<Double>, close: @escaping () -> Void, maxHeight: Double = 1100) -> some View {
        DockDragBar(title: title, onDrag: { dy in height.wrappedValue = min(max(height.wrappedValue - Double(dy), 120), maxHeight) }, onClose: close)
            .zIndex(2)
    }
}

/// The puller between docks: grip in the middle, title on the left, close on the right.
struct DockDragBar: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let title: String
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
    @State private var last: CGFloat = 0
    var body: some View {
        let alt = ShellTheme.isAlternate
        ZStack {
            // Alternate theme: one flat fill (the canvas), sentence-case title; Classic: the bar gradient.
            if alt { paletteWatch.canvas } else {
                LinearGradient(colors: [paletteWatch.barTop, paletteWatch.barBottom], startPoint: .top, endPoint: .bottom)
            }
            HStack {
                if let onBack, let backTitle {
                    Button(action: onBack) {
                        HStack(spacing: 3) {
                            Image(systemName: "chevron.left").font(.system(size: 10, weight: .bold))
                            Text(backTitle).font(.system(size: alt ? 12 : 10, weight: .semibold)).lineLimit(1)
                        }
                        .foregroundStyle(Hardware.textPrimary)
                        .padding(.horizontal, 8)
                        .frame(height: 18)
                        .background(RoundedRectangle(cornerRadius: alt ? 6 : 4).fill(Hardware.control))
                        .contentShape(Rectangle().inset(by: -8))
                    }
                    .buttonStyle(.plain)
                    .padding(.leading, 6)
                    .accessibilityLabel("Back to \(backTitle)")
                }
                Text(alt ? title.capitalized : title).font(.system(size: alt ? 12 : 10, weight: alt ? .semibold : .bold)).kerning(alt ? 0 : 1)
                    .foregroundStyle(Hardware.textSecondary).padding(.leading, 12).lineLimit(1)
                Spacer()
                if let onFloat {
                    Button(action: onFloat) {
                        Image(systemName: "macwindow.on.rectangle").font(.system(size: 11, weight: .bold)).foregroundStyle(Hardware.textPrimary)
                            .frame(width: 44, height: 18)
                            .background(RoundedRectangle(cornerRadius: alt ? 6 : 4).fill(Hardware.control))
                            .contentShape(Rectangle().inset(by: -10))
                    }
                    .buttonStyle(.plain)
                    .padding(.trailing, 4)
                    .accessibilityLabel("Float \(title) in its own window")
                }
                // Grabber (Logic): tap for full screen, tap again to put every window back.
                if let isFull = fullScreen, let onFullScreen {
                    Button(action: onFullScreen) {
                        VStack(spacing: 3) {
                            Capsule().frame(width: 18, height: 2)
                            Capsule().frame(width: 18, height: 2)
                        }
                        .foregroundStyle(isFull ? Hardware.accentInk : Hardware.textPrimary)
                        .frame(width: 44, height: 18)
                        .background(RoundedRectangle(cornerRadius: 4).fill(isFull ? Hardware.accent : Hardware.control))
                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(isFull ? Hardware.accent : Hardware.shade(0.6), lineWidth: 1))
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
                    Image(systemName: "xmark").font(.system(size: 12, weight: .heavy)).foregroundStyle(Hardware.textPrimary)
                        .frame(width: 52, height: 18)
                        .background(RoundedRectangle(cornerRadius: 4).fill(Hardware.control))
                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Hardware.shade(0.6), lineWidth: 1))
                        .contentShape(Rectangle().inset(by: -10))
                }
                .buttonStyle(.plain)
                .padding(.trailing, 6)
                .accessibilityLabel("Close \(title)")
            }
            Capsule().fill(Hardware.wash(0.45)).frame(width: 52, height: 4).allowsHitTesting(false)
        }
        .frame(height: Session.dockBarHeight)      // slim (24 pt) so the windows get the room
        .overlay(alignment: .top) { Rectangle().fill(Hardware.wash(0.08)).frame(height: 1) }
        .overlay(alignment: .bottom) { Rectangle().fill(Hardware.edge).frame(height: 1) }
        .contentShape(Rectangle().inset(by: -8))
        .gesture(DragGesture(minimumDistance: 1)
            .onChanged { g in onDrag(g.translation.height - last); last = g.translation.height }
            .onEnded { _ in last = 0 })
        .onTapGesture(count: 2) { onClose() }
        .accessibilityLabel("\(title) resize bar; double-tap to close")
    }
}

private struct PluginWindowID: Identifiable {
    let id: UUID
}

/// The thin grabber between panels: drag to resize, double-tap to close.
struct Grabber: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    enum Axis { case horizontal, vertical }
    let axis: Axis
    let onDrag: (CGFloat) -> Void
    let onDoubleTap: () -> Void
    @State private var last: CGFloat = 0

    var body: some View {
        ZStack {
            Rectangle().fill(Hardware.rail)
            Capsule().fill(Hardware.textSecondary)
                .frame(width: axis == .horizontal ? 44 : 4, height: axis == .horizontal ? 4 : 44)
        }
        .frame(width: axis == .vertical ? 12 : nil, height: axis == .horizontal ? 12 : nil)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 1)
                .onChanged { g in
                    let v = axis == .horizontal ? g.translation.height : g.translation.width
                    onDrag(v - last)
                    last = v
                }
                .onEnded { _ in last = 0 }
        )
        .onTapGesture(count: 2) { onDoubleTap() }
        .accessibilityLabel("Resize handle; double-tap to toggle the panel")
    }
}

// MARK: - Control bar (Logic's top bar)

private struct ControlBar: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Binding var showSettings: Bool
    @Binding var showOpen: Bool
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    @State private var showTempo = false
    @State private var tempoEntry = ""

    var body: some View {
        HStack(spacing: 10) {
            // Project
            Button { showOpen = true } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.left").font(.system(size: 15, weight: .semibold)).foregroundStyle(Hardware.amberInk)
                    Text(session.project.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(Hardware.textPrimary).lineLimit(1)
                    Image(systemName: "chevron.down.circle.fill").font(.system(size: 13)).foregroundStyle(Hardware.textSecondary)
                }
            }
            .buttonStyle(.plain)
            .frame(width: 180, alignment: .leading)
            .padding(.leading, 12)

            // Transport · metronome · count-in
            TransportCluster()
            HStack(spacing: 2) {
                barKey("metronome.fill", lit: session.metronomeOn, tint: Hardware.capAmber) { session.toggleMetronome() }
                barKey("123.rectangle.fill", lit: session.countInOn, tint: Hardware.capAmber) { session.toggleCountIn() }
            }
            .padding(4)
            .background(RoundedRectangle(cornerRadius: 6).fill(Hardware.rail))

            // LCD
            LCDView(showTempo: $showTempo, tempoEntry: $tempoEntry)


            Spacer()

            HStack(spacing: 4) {
                barKey("square.and.arrow.up", lit: session.bounceProgress != nil, tint: Hardware.textPrimary) { session.bounceMix() }
                UndoRedoKeys(history: session.history)
                barKey("square.and.arrow.down", lit: false, tint: Hardware.textPrimary) { session.save(); session.flash("SAVED") }
                barKey("ellipsis.circle", lit: false, tint: Hardware.textPrimary) { showSettings = true }
            }
            .padding(.trailing, 12)
        }
        .frame(height: 56)
        .background(BrushedMetal())
        .alert("Tempo", isPresented: $showTempo) {
            TextField("BPM", text: $tempoEntry).keyboardType(.decimalPad)
            Button("Set") { if let t = Double(tempoEntry) { session.setTempo(t) } }
            Button("Cancel", role: .cancel) {}
        }
        .overlay(alignment: .bottomLeading) {
            if let e = session.lastSaveError {
                Text(e).font(.system(size: 9)).foregroundStyle(Hardware.capRed).padding(.leading, 14)
            }
        }
    }

    private func barKey(_ icon: String, lit: Bool, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ConsoleKeyCap(icon: icon, lit: lit, tint: tint == Hardware.textPrimary ? Hardware.capAmber : tint, width: 40, height: 36, iconSize: 15)
        }
        .buttonStyle(.plain)
    }
}

private struct UndoRedoKeys: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var history: UndoHistory
    @EnvironmentObject var session: Session
    var body: some View {
        HStack(spacing: 2) {
            Button { session.undo() } label: {
                Image(systemName: "arrow.uturn.backward.circle").font(.system(size: 18)).foregroundStyle(history.canUndo ? Hardware.textPrimary : Hardware.textSecondary).frame(width: 40, height: 36)
            }.buttonStyle(.plain).disabled(!history.canUndo)
            Button { session.redo() } label: {
                Image(systemName: "arrow.uturn.forward.circle").font(.system(size: 18)).foregroundStyle(history.canRedo ? Hardware.textPrimary : Hardware.textSecondary).frame(width: 40, height: 36)
            }.buttonStyle(.plain).disabled(!history.canRedo)
        }
    }
}

private struct TransportCluster: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock

    // Watches the display clock's small box only (UI/DisplayClock.swift), so only this view redraws.
    var body: some View { PlayStateReader(clock.state) { _ in clockedBody } }

    @ViewBuilder private var clockedBody: some View {
        HStack(spacing: 2) {
            key("backward.fill", lit: false, tint: Hardware.textPrimary) { session.nudge(bars: -1) }
            key("forward.fill", lit: false, tint: Hardware.textPrimary) { session.nudge(bars: 1) }
            key("backward.end.fill", lit: false, tint: Hardware.textPrimary) { session.stop(); session.returnToStart() }
            key("play.fill", lit: clock.transport.playing, tint: Hardware.ledGreen) { session.togglePlay() }
            Button { session.recordButton() } label: {
                ZStack {
                    ConsoleKeyCap(icon: "circle.fill", lit: session.takeInProgress, tint: Hardware.ledRed, iconSize: 1).opacity(session.isArmed ? 1 : 1)
                    Circle().fill(session.isArmed ? Hardware.shade(0.85) : Hardware.ledRed.opacity(0.85))
                        .overlay(Circle().stroke(Hardware.shade(0.5), lineWidth: 1))
                        .frame(width: 18, height: 18)
                        .shadow(color: session.isArmed && clock.transport.playing ? Hardware.ledRed : .clear, radius: 6)
                }
            }.buttonStyle(.plain)
            .dawContextMenu { Button("Capture as Recording (Shift-R)") { session.captureRecording() } }
            CaptureKey(live: session.flashbackLive) { ready in
                ZStack { RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Hardware.control); CaptureGlyph(ready: ready) }.frame(width: 46, height: 40)
            }
            key("stop.circle", lit: false, tint: Hardware.textPrimary) { session.stop() }
            key("repeat", lit: session.project.transport.loopEnabled, tint: Hardware.capAmber) { session.toggleLoop() }
                .labelPunchMenu(session)
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 7).fill(Hardware.shade(0.45)).overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Hardware.shade(0.7))))
    }

    private func key(_ icon: String, lit: Bool, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ConsoleKeyCap(icon: icon, lit: lit, tint: tint == Hardware.textPrimary ? Hardware.capAmber : tint)
        }
        .buttonStyle(.plain)
    }
}

/// Logic's LCD: bars · beats · division · ticks, time, tempo, signature, key, MIDI and CPU.
private struct LCDView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Binding var showTempo: Bool
    @Binding var tempoEntry: String
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock

    // Watches the display clock's small box only (UI/DisplayClock.swift), so only this view redraws.
    var body: some View { TransportReader(clock.position) { _ in clockedBody } }

    @ViewBuilder private var clockedBody: some View {
        let t = clock.transport
        let secs = t.positionSeconds
        let time = String(format: "%02d:%02d", Int(secs) / 60, Int(secs) % 60)
        HStack(spacing: 14) {
            Text(t.barsBeatsTicks).font(.system(size: 22, weight: .medium, design: .monospaced)).foregroundStyle(Hardware.amberInk.shadow(.drop(color: Hardware.amber.opacity(0.6), radius: 4)))
            Rectangle().fill(Hardware.hairline).frame(width: 1, height: 28)
            Text(time).font(.system(size: 18, weight: .medium, design: .monospaced)).foregroundStyle(Hardware.amberInk)
            Rectangle().fill(Hardware.hairline).frame(width: 1, height: 28)
            Button { tempoEntry = String(format: "%.0f", session.project.tempo); showTempo = true } label: {
                Text(String(format: "%.1f", session.project.tempo)).font(.system(size: 18, weight: .medium, design: .monospaced)).foregroundStyle(Hardware.amberInk)
            }.buttonStyle(.plain)
            VStack(spacing: 0) {
                Text("\(session.project.timeSignature.beatsPerBar)/\(session.project.timeSignature.beatUnit)").font(.system(size: 11, weight: .semibold, design: .monospaced))
                Menu {
                    ForEach(0..<12, id: \.self) { root in
                        Menu(MusicalKey.noteNames[root]) {
                            Button("\(MusicalKey.noteNames[root]) major") { session.setKey(root: root, minor: false) }
                            Button("\(MusicalKey.noteNames[root]) minor") { session.setKey(root: root, minor: true) }
                        }
                    }
                } label: {
                    Text(session.project.key.label).font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundStyle(Hardware.amberInk)
                }
            }
            .foregroundStyle(Hardware.amberInk)
            Rectangle().fill(Hardware.hairline).frame(width: 1, height: 28)
            VStack(spacing: 2) {
                HStack(spacing: 4) {
                    Text("In").font(.system(size: 9)).foregroundStyle(Hardware.textSecondary)
                    Text("Out").font(.system(size: 9)).foregroundStyle(Hardware.textSecondary)
                }
                Text("MIDI").font(.system(size: 8, weight: .semibold)).foregroundStyle(Hardware.textSecondary)
            }
            VStack(spacing: 2) {
                HealthReader(clock.engineHealth) { h in CPUBar(health: h) }
                Text("CPU").font(.system(size: 8, weight: .semibold)).foregroundStyle(Hardware.textSecondary)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 46)
        .modifier(LCDStyle())
    }
}

/// The LCD's glass: warm amber readouts, dark backlit panel.
private struct LCDStyle: ViewModifier {
    @PaletteWatch() private var paletteWatch: ColorPalette
    func body(content: Content) -> some View {
        LCDGlass { content }
    }
}

private struct CPUBar: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let health: EngineHealth
    var body: some View {
        ZStack(alignment: .leading) {
            Capsule().fill(Hardware.rail).frame(width: 70, height: 6)
            Capsule().fill(health.renderOverruns > 0 ? Hardware.ledRed : Hardware.ledGreen).frame(width: health.running ? 8 : 0, height: 6)
        }
    }
}

// (Logic's bottom pane is now Quick Track: UI/QuickTrackView.swift.)

/// Up to three of a built-in module's knobs on its Plug-ins tile.
private struct PluginTileKnobs: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let instance: UUID
    let tint: Color
    @EnvironmentObject var session: Session

    var body: some View {
        let d = session.project.allChannels.lazy.compactMap { $0.rack.slot(withInstance: instance)?.slot.descriptor }.first
        let specs = Array((d?.parameters ?? []).filter { !$0.isSwitch }.prefix(3))
        if !specs.isEmpty {
            HStack(spacing: 10) {
                ForEach(specs, id: \.id) { spec in
                    ParameterKnob(live: session.live(instance: instance, parameter: spec.id), spec: spec, cap: tint, size: 26,
                                  set: { session.setParameter(instance: instance, spec.id, value: $0) },
                                  begin: { session.beginGesture() }, end: { session.endGesture(label: spec.label) },
                                  machined: false)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }
}

private struct ModuleLevelLampRow: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var meter: ModuleMeter
    let tint: Color
    var body: some View {
        HStack(spacing: 2) {
            ForEach([-48.0, -36, -24, -18, -12, -6, -3, 0], id: \.self) { t in
                Rectangle().fill(tint.opacity(meter.outputDecibels >= t ? 1 : 0.15)).frame(height: 4)
            }
        }
    }
}

// MARK: - Bottom toolbar

private struct BottomToolbar: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session

    var body: some View {
        HStack(spacing: 6) {
            tool("music.note.list", lit: session.browserVisible, tint: Hardware.capAmber) { session.toggleBrowser() }
            tool("info.circle", lit: session.inspectorVisible, tint: Hardware.capAmber) { session.toggleInspector() }
            tool("powerplug", lit: session.pluginAreaOpen && !session.mixerPaneOpen && !session.editorOpen && !session.playSurfaceOpen, tint: Hardware.capAmber) {
                session.editorOpen = false; session.mixerPaneOpen = false; session.playSurfaceOpen = false; session.pluginAreaOpen.toggle()
            }
            Spacer()
            tool("pencil", lit: session.editorKeyLit, tint: Hardware.capGreen) { session.toggleEditor() }
            tool("pianokeys", lit: session.playSurfaceOpen, tint: Hardware.capGreen) { session.togglePlaySurface() }
            tool("slider.vertical.3", lit: session.mixerPaneOpen, tint: Hardware.capBlue) { session.toggleMixerPane() }
            Spacer()
        }
        .padding(.horizontal, 12)
        .frame(height: 52)
        .background(BrushedMetal(dark: true))
    }

    private func tool(_ icon: String, lit: Bool, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ConsoleKeyCap(icon: icon, lit: lit, tint: tint, width: 46, height: 38, iconSize: 16)
        }
        .buttonStyle(.plain)
    }
}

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
    @PaletteWatch() private var paletteWatch: ColorPalette
    let bubble: Session.ToolBubble
    let tools: [EditTool]
    @EnvironmentObject var session: Session

    /// The window's pointer tool (ringed in the pie).
    private var current: EditTool { session.tool(bubble.window) }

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
                        Text(t.rawValue).font(.system(size: 7.5, weight: .bold)).kerning(0.4)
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
                let i = ToolPieGeometry.slice(dx: v.location.x - R, dy: v.location.y - R, count: n, reach: R + 24)
                let t = i.map { tools[$0] }
                if session.toolPieHover != t { session.toolPieHover = t }
            }
            .onEnded { v in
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
struct RenderProgressCard: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let job: Session.RenderJob
    var body: some View {
        // A dark scrim and a popover-role card: bright regions behind never compete with the text.
        PaletteModalCard {
            VStack(spacing: 10) {
                Text(job.title.uppercased() + "…").font(Hardware.label(12)).kerning(1.5).foregroundStyle(Hardware.textPrimary)
                    .lineLimit(1).minimumScaleFactor(0.6)
                ProgressView(value: min(max(job.progress, 0), 1)).progressViewStyle(.linear).tint(Hardware.accent).frame(width: 260)
                Text("\(Int((min(max(job.progress, 0), 1) * 100).rounded())) %").font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Hardware.textSecondary)
            }
            .accessibilityElement(children: .combine)
        }
        .transition(.modalCard)
    }
}
