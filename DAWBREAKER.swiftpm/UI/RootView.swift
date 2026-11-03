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
//   Docks stack like Logic for iPad: Tracks · Editor (E) · Plug-ins (B, or a plug-in's own window)
//   · Mixer (X) · bottom buttons · Play Surfaces (P) at the very bottom; all can be open at once,
//   each resizes from its own drag bar, and opening one shrinks the others to make room
//   Bottom toolbar  browser, mixer, inspector · editor, metronome, mixer · play surface

struct RootView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    @State private var showSettings = false
    @State private var showOpen = false

    var body: some View {
        VStack(spacing: 0) {
            TopBar(showSettings: $showSettings, showOpen: $showOpen, history: session.history)
            GeometryReader { outer in
            // Left side: Library · Inspector · Fader/VU, side by side, all open at once if
            // wanted, together never wider than 45 % of the screen; the Tracks area keeps the rest.
            let side = session.leftWidths(total: outer.size.width)
            // A window made full screen by its grabber covers the side panels and the Tracks
            // area too; they keep their state and come back when the grabber is tapped again.
            let full = session.fullScreenDock
            HStack(spacing: 0) {
                if session.browserOpen && full == nil {
                    BrowserPanel(registry: session.plugins)
                        .frame(width: side.browser)
                        .clipped().contentShape(Rectangle()).dawMenuClip()
                        .transition(.move(edge: .leading))
                    Grabber(axis: .vertical,
                            onDrag: { dx in session.dragLibraryBorder(dx: Double(dx), total: outer.size.width) },
                            onDoubleTap: { session.browserOpen = false })
                }
                if session.inspectorOpen && full == nil {
                    TrackInspectorPanel()
                        .frame(width: side.inspector)
                        .clipped().contentShape(Rectangle()).dawMenuClip()
                        .transition(.move(edge: .leading))
                    Grabber(axis: .vertical,
                            onDrag: { dx in session.inspectorWidth = Session.clampSide(session.inspectorWidth + Double(dx), minimum: 200, others: side.browser + side.fader, total: outer.size.width) },
                            onDoubleTap: { session.inspectorOpen = false })
                }
                if session.faderDockOpen && full == nil {
                    FaderDock().frame(width: side.fader).transition(.move(edge: .leading))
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
                        if session.editorOpen && (full == nil || full == .editor) {
                            dockBar(title: editorTitle, dock: .editor, close: { session.editorOpen = false }, grabber: true)
                            EditorPaneView().frame(height: full == .editor ? fullHeight : (layout[.editor] ?? 0)).clipped().dawMenuClip().contentShape(Rectangle())
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                                .zIndex(1)
                        }
                        if session.pluginAreaOpen && full == nil {
                            if let win = session.openPluginWindows.last {
                                // A plug-in's own window (AUv3, BreakBoss, MS26, a module) takes
                                // over the Plug-ins dock, Logic-style; ‹ PLUG-INS goes back.
                                dockBar(title: "PLUG-IN", dock: .plugins, close: { session.closePluginWindow(win) })
                                Group {
                                    if session.pluginWindowFullScreen {
                                        // Showing full screen; the dock keeps its place.
                                        VStack(spacing: 10) {
                                            Text("PLUG-IN IS FULL SCREEN").font(Hardware.label(11)).foregroundStyle(Hardware.amber)
                                            HardwareKey(title: "BRING IT BACK HERE", icon: "arrow.down.right.and.arrow.up.left", height: 30) {
                                                session.togglePluginWindowFullScreen()
                                            }
                                        }
                                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                                        .background(Hardware.surround)
                                    } else {
                                        PluginWindowView(instanceID: win).id(win)
                                    }
                                }
                                .frame(height: layout[.plugins] ?? 0).clipped().dawMenuClip().contentShape(Rectangle())
                                .zIndex(2)
                            } else {
                                // Quick Track (B): one size, no drag bar (Logic); swipe its header
                                // down to hide it. It slides away behind the windows below it.
                                QuickTrackArea()
                                    .frame(height: layout[.plugins] ?? 0, alignment: .top).clipped().dawMenuClip().contentShape(Rectangle())
                                    .transition(.move(edge: .bottom).combined(with: .opacity))
                                    .zIndex(2)
                            }
                        }
                        // The mixer always docks LAST, right on top of the bottom buttons, so the
                        // faders sit at the bottom of the screen; the Plug-ins window always sits
                        // directly above it, and its FX rack opens above the strips.
                        if session.mixerPaneOpen && (full == nil || full == .mixer) {
                            dockBar(title: "MIXER", dock: .mixer, close: { session.mixerPaneOpen = false }, grabber: true)
                            MixerView().frame(height: full == .mixer ? fullHeight : (layout[.mixer] ?? 0)).clipped().dawMenuClip().contentShape(Rectangle())
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                                .zIndex(3)
                        }
                    }
                    // Windows slide up from the bottom edge and back down behind the ones below.
                    .animation(.easeInOut(duration: 0.25), value: session.openDocks)
                    .animation(.easeInOut(duration: 0.25), value: session.fullScreenDock)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            ViewBar()
            // Play Surfaces always dock at the very bottom, under the button rail (Logic for
            // iPad): 364 pt alone, ~31 % of the screen while another window is open.
            if session.playSurfaceOpen {
                dockBar(title: "PLAY SURFACES", height: $session.playHeight, close: { session.playSurfaceOpen = false }, maxHeight: 520)
                PlaySurfaceView().frame(height: session.playSurfaceHeight(screen: UIScreen.main.bounds.height)).clipped().dawMenuClip().contentShape(Rectangle())
                    .transition(.move(edge: .bottom))
            }
        }
        .animation(.easeInOut(duration: 0.25), value: session.playSurfaceOpen)
        .background(Hardware.surround.ignoresSafeArea())
        // The Efx Rack: its own floating window over every other window (drag, resize, ≡, ✕).
        .overlay { RackPopupWindow() }
        // Freeze / Bounce / Join / Bounce Mix render in the background: the screen keeps moving
        // and this card shows how far it is. It takes the touches meanwhile, because an edit
        // mid-render would change what is being rendered.
        .overlay {
            if let job = session.renderJob { RenderProgressCard(job: job) }
        }
        .overlay(alignment: .bottom) {
            if let m = session.transientMessage {
                Text(m).font(Hardware.label(10)).kerning(1).foregroundStyle(Hardware.accentInk)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 3).fill(Hardware.accent))
                    .padding(.bottom, 60)
                    .allowsHitTesting(false)      // a toast never eats a tap on what is under it
                    .transition(.opacity)
            }
        }
        // The tool bubble: next to the pointer while ⌘ is held, or where two fingers were held.
        .overlay {
            if let b = session.toolBubble {
                GeometryReader { g in
                    let o = g.frame(in: .global).origin
                    ZStack(alignment: .topLeading) {
                        if b.touch {
                            Color.black.opacity(0.001).onTapGesture { session.toolBubble = nil }
                        }
                        ToolBubbleView(bubble: b)
                            .position(x: min(max(b.point.x - o.x + 110, 120), g.size.width - 120),
                                      y: min(max(b.point.y - o.y - 40, 40), g.size.height - 40))
                    }
                }
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.12), value: session.toolBubble)
        .background(ShortcutLayer(showSettings: $showSettings, showOpen: $showOpen))
        .sheet(isPresented: $showSettings) { SettingsView().environmentObject(session).environmentObject(clock).paletteScene() }
        // The system share sheet keeps its native look (OS presentation).
        .sheet(item: Binding(get: { session.exportURL.map { ShareItem(url: $0) } }, set: { if $0 == nil { session.exportURL = nil } })) { item in
            DAWShareSheet(items: [item.url])
        }
        .confirmationDialog("BreakBoss is on this track", isPresented: Binding(get: { session.instrumentChoice != nil }, set: { if !$0 { session.instrumentChoice = nil } }), titleVisibility: .visible) {
            Button("Open Step Sequencer") { if let id = session.instrumentChoice { session.openStepSequencer(id) }; session.instrumentChoice = nil }
            Button("Open BreakBoss") {
                if let id = session.instrumentChoice, let inst = session.project.track(id)?.instrument { session.openPluginWindow(inst.instanceID) }
                session.instrumentChoice = nil
            }
            Button("Later", role: .cancel) { session.instrumentChoice = nil }
        } message: { Text("Program the kit in the Step Sequencer (E on this track) or open BreakBoss's own face.") }
        // ⤢ in a plug-in window: the same window, full screen; ⤡ (or closing it) returns.
        .background(Color.clear.fullScreenCover(isPresented: Binding(
            get: { session.pluginWindowFullScreen && !session.openPluginWindows.isEmpty },
            set: { if !$0 { session.pluginWindowFullScreen = false } })) {
            if let win = session.openPluginWindows.last {
                PluginWindowView(instanceID: win, fullScreen: true)
                    .id(win)
                    .environmentObject(session)
                    .environmentObject(clock)
                    .paletteScene()
            }
        })
        // PROJECTS: the reel-to-reel project menu (‹ in the top bar, All Projects…, ⌘O).
        .background(Color.clear.fullScreenCover(isPresented: $showOpen) {
            ProjectsView(isPresented: $showOpen)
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

    private var editorTitle: String {
        guard let id = session.selectedChannelID, let t = session.project.track(id) else { return "EDITOR" }
        if t.kind == .audio { return "AUDIO EDITOR" }
        return session.stepSequencerTracks.contains(id) ? "STEP SEQUENCER" : "MIDI WINDOW · PIANO ROLL"
    }

    /// A dock's drag bar: drag up/down to resize, double-tap or ✕ to close.
    /// A lower dock's drag bar: the shared border with the window above it (see
    /// Session.dragDockBorder): one grows exactly as the other shrinks.
    private func dockBar(title: String, dock: Session.Dock, close: @escaping () -> Void, grabber: Bool = false) -> some View {
        let isFull = session.fullScreenDock == dock
        return DockDragBar(title: title,
                           onDrag: { dy in if !isFull { session.dragDockBorder(above: dock, dy: Double(dy)) } },
                           onClose: close,
                           fullScreen: grabber ? isFull : nil,
                           onFullScreen: grabber ? { session.toggleMaximize(dock) } : nil)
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
    /// The full-screen grabber (Editor, Mixer): nil = none; true = this window is full screen.
    var fullScreen: Bool? = nil
    var onFullScreen: (() -> Void)? = nil
    @State private var last: CGFloat = 0
    var body: some View {
        ZStack {
            LinearGradient(colors: [paletteWatch.barTop, paletteWatch.barBottom], startPoint: .top, endPoint: .bottom)
            HStack {
                Text(title).font(.system(size: 11, weight: .bold)).kerning(1).foregroundStyle(Hardware.textSecondary).padding(.leading, 12)
                Spacer()
                // Grabber (Logic): tap for full screen, tap again to put every window back.
                if let isFull = fullScreen, let onFullScreen {
                    Button(action: onFullScreen) {
                        VStack(spacing: 3) {
                            Capsule().frame(width: 20, height: 2)
                            Capsule().frame(width: 20, height: 2)
                        }
                        .foregroundStyle(isFull ? Hardware.accentInk : Hardware.textPrimary)
                        .frame(width: 44, height: 24)
                        .background(RoundedRectangle(cornerRadius: 5).fill(isFull ? Hardware.accent : Hardware.control))
                        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(isFull ? Hardware.accent : Color.black.opacity(0.6), lineWidth: 1))
                        .frame(minHeight: 44)
                        .contentShape(Rectangle().inset(by: -8))
                    }
                    .buttonStyle(.plain)
                    .padding(.trailing, 4)
                    .accessibilityLabel(isFull ? "Exit full screen \(title)" : "Full screen \(title)")
                    .accessibilityAddTraits(isFull ? .isSelected : [])
                }
                // Close: a real finger-sized key, not a speck.
                Button(action: onClose) {
                    Image(systemName: "xmark").font(.system(size: 15, weight: .heavy)).foregroundStyle(Hardware.textPrimary)
                        .frame(width: 52, height: 26)
                        .background(RoundedRectangle(cornerRadius: 4).fill(Hardware.control))
                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.black.opacity(0.6), lineWidth: 1))
                        .contentShape(Rectangle().inset(by: -8))
                }
                .buttonStyle(.plain)
                .padding(.trailing, 6)
                .accessibilityLabel("Close \(title)")
            }
            Capsule().fill(Color.white.opacity(0.45)).frame(width: 60, height: 5)
        }
        .frame(height: 32)
        .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1) }
        .overlay(alignment: .bottom) { Rectangle().fill(Color.black).frame(height: 1) }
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
                    Image(systemName: "chevron.left").font(.system(size: 15, weight: .semibold)).foregroundStyle(Hardware.amber)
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
                barKey("123.rectangle.fill", lit: false, tint: Hardware.capAmber) { session.flash("COUNT-IN — NOT BUILT YET (MILESTONE 4)") }
            }
            .padding(4)
            .background(RoundedRectangle(cornerRadius: 6).fill(Hardware.rail))

            // LCD
            LCDView(showTempo: $showTempo, tempoEntry: $tempoEntry)

            barKey("tuningfork", lit: false, tint: Hardware.capAmber) { session.flash("TUNER — NOT BUILT YET") }
                .padding(4).background(RoundedRectangle(cornerRadius: 6).fill(Hardware.rail))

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

    var body: some View {
        HStack(spacing: 2) {
            key("backward.fill", lit: false, tint: Hardware.textPrimary) { session.nudge(bars: -1) }
            key("forward.fill", lit: false, tint: Hardware.textPrimary) { session.nudge(bars: 1) }
            key("backward.end.fill", lit: false, tint: Hardware.textPrimary) { session.stop(); session.returnToStart() }
            key("play.fill", lit: clock.transport.playing, tint: Hardware.ledGreen) { session.togglePlay() }
            Button { session.recordButton() } label: {
                ZStack {
                    ConsoleKeyCap(icon: "circle.fill", lit: session.takeInProgress, tint: Hardware.ledRed, iconSize: 1).opacity(session.isArmed ? 1 : 1)
                    Circle().fill(session.isArmed ? Color.black.opacity(0.85) : Hardware.ledRed.opacity(0.85))
                        .overlay(Circle().stroke(Color.black.opacity(0.5), lineWidth: 1))
                        .frame(width: 18, height: 18)
                        .shadow(color: session.isArmed && clock.transport.playing ? Hardware.ledRed : .clear, radius: 6)
                }
            }.buttonStyle(.plain)
            key("stop.circle", lit: false, tint: Hardware.textPrimary) { session.stop() }
            key("repeat", lit: session.project.transport.loopEnabled, tint: Hardware.capAmber) { session.toggleLoop() }
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.black.opacity(0.45)).overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.black.opacity(0.7))))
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

    var body: some View {
        let t = clock.transport
        let secs = t.positionSeconds
        let time = String(format: "%02d:%02d", Int(secs) / 60, Int(secs) % 60)
        HStack(spacing: 14) {
            Text(t.barsBeatsTicks).font(.system(size: 22, weight: .medium, design: .monospaced)).foregroundStyle(Hardware.amber).shadow(color: Hardware.amber.opacity(0.6), radius: 4)
            Rectangle().fill(Hardware.seam).frame(width: 1, height: 28)
            Text(time).font(.system(size: 18, weight: .medium, design: .monospaced)).foregroundStyle(Hardware.amber)
            Rectangle().fill(Hardware.seam).frame(width: 1, height: 28)
            Button { tempoEntry = String(format: "%.0f", session.project.tempo); showTempo = true } label: {
                Text(String(format: "%.1f", session.project.tempo)).font(.system(size: 18, weight: .medium, design: .monospaced)).foregroundStyle(Hardware.amber)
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
                    Text(session.project.key.label).font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundStyle(Hardware.amber)
                }
            }
            .foregroundStyle(Hardware.amber)
            Rectangle().fill(Hardware.seam).frame(width: 1, height: 28)
            VStack(spacing: 2) {
                HStack(spacing: 4) {
                    Text("In").font(.system(size: 9)).foregroundStyle(Hardware.textSecondary)
                    Text("Out").font(.system(size: 9)).foregroundStyle(Hardware.textSecondary)
                }
                Text("MIDI").font(.system(size: 8, weight: .semibold)).foregroundStyle(Hardware.textSecondary)
            }
            VStack(spacing: 2) {
                CPUBar(health: clock.health)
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
                                  begin: { session.beginGesture() }, end: { session.endGesture(label: spec.label) })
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
            tool("pencil", lit: session.editorOpen, tint: Hardware.capGreen) { session.toggleEditor() }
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

// MARK: - Settings (audio status)

private struct SettingsView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    @Environment(\.dismiss) private var dismiss
    @State private var bufferChoice = AudioEngine.defaultBufferFrames
    @State private var selfTest: SelfTest.Report? = nil
    @State private var selfTestRunning = false
    @AppStorage(KnobValueTag.alwaysKey) private var knobValuesAlways = true

    var body: some View {
        let h = clock.health
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("AUDIO").font(.system(size: 16, weight: .bold, design: .monospaced)).kerning(2).foregroundStyle(Hardware.textPrimary)
                Spacer()
                Button("Done") { dismiss() }.font(Hardware.label(11)).foregroundStyle(Hardware.accent).frame(minWidth: 44, minHeight: 44)
            }
            .padding(.horizontal, 20).padding(.top, 20).padding(.bottom, 8)
            // One scrolling column: every row keeps its natural height, so nothing is squeezed
            // into its neighbour when the sheet is shorter than the settings.
            ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 16) {
            // Settings › Appearance › Color Palette: live; recolours every window at once.
            ColorPalettePicker()
            Divider().background(Hardware.seam)
            Group {
                statusRow("STATUS", h.statusText)
                statusRow("SAMPLE RATE", String(format: "%.0f Hz", h.sampleRate))
                statusRow("BUFFER (ACTUAL)", "\(h.bufferFrames) frames · \(String(format: "%.2f", h.bufferMilliseconds)) ms")
                statusRow("BUFFER (REQUESTED)", "\(h.requestedBufferFrames) frames")
                statusRow("RENDER OVERRUNS", "\(h.renderOverruns)")
                statusRow("DSP LOAD", String(format: "%.1f %% (peak %.1f %%)", h.dspLoad * 100, h.dspPeak * 100))
                statusRow("MISSED BUFFERS", "\(h.dspOverloads)\(h.dspOverloads > 0 ? " · heard as clicks / static" : "")")
                statusRow("DISPLAY DROPS", "\(clock.renderDrops)\(clock.reducedRate ? " · running at 30 Hz" : "")")
                statusRow("GRAPH GENERATION", "\(h.snapshotGeneration)")
            }
            Text("The buffer size is the audio I/O block, not the whole microphone-to-headphone delay. Round-trip latency is measured on the device in a later milestone and shown here when it is.")
                .font(.system(size: 10)).foregroundStyle(Hardware.textSecondary)
            VStack(alignment: .leading, spacing: 6) {
                EngravedLabel(text: "REQUESTED BUFFER", size: 9)
                HStack(spacing: 4) {
                    ForEach(AudioEngine.bufferFrameChoices, id: \.self) { n in
                        SquareSwitch(title: "\(n)", isOn: bufferChoice == n, onColor: Hardware.accent, width: 54) {
                            bufferChoice = n
                            session.engine.preferredBufferFrames = n
                        }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                EngravedLabel(text: "KNOB VALUES", size: 9)
                HStack(spacing: 4) {
                    SquareSwitch(title: "ALWAYS", isOn: knobValuesAlways, onColor: Hardware.accent, width: 76) { knobValuesAlways = true }
                    SquareSwitch(title: "WHILE TURNING", isOn: !knobValuesAlways, onColor: Hardware.accent, width: 110) { knobValuesAlways = false }
                }
            }
            selfTestSection
            Group {
            Divider().background(Hardware.seam)
            EngravedLabel(text: "PROJECT", size: 9)
            HStack {
                HardwareKey(title: "NEW PROJECT", icon: "doc") { session.newProject(); dismiss() }
                Menu {
                    let urls = session.store.listProjects()
                    if urls.isEmpty { Text("No saved projects") }
                    ForEach(urls, id: \.self) { url in
                        Button(url.deletingPathExtension().lastPathComponent) { session.open(url); dismiss() }
                    }
                } label: {
                    HardwareKeyLabel(title: "OPEN…", icon: "folder")
                }
            }
            Text("Projects are saved in Files › On My iPad › DAWBREAKER.").font(.system(size: 10)).foregroundStyle(Hardware.textSecondary)
            }
            Group {
            Divider().background(Hardware.seam)
            MIDIStatusRows(midi: session.engine.midiInput, registry: session.plugins)
            Divider().background(Hardware.seam)
            EngravedLabel(text: "KEYBOARD SHORTCUTS", size: 9)
            ShortcutListView()
            }
            }
            .padding(.horizontal, 20).padding(.bottom, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(width: 520)
        .background(Hardware.popover.ignoresSafeArea())
        .onAppear { bufferChoice = session.engine.preferredBufferFrames }
    }

    private struct MIDIStatusRows: View {
        @PaletteWatch() private var paletteWatch: ColorPalette
        @ObservedObject var midi: MIDIInput
        @ObservedObject var registry: PluginRegistry
        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    EngravedLabel(text: "MIDI INPUT", size: 9, color: Hardware.textSecondary).frame(width: 150, alignment: .leading)
                    Text(midi.statusText).font(Hardware.readout(12)).foregroundStyle(Hardware.textPrimary)
                    Spacer()
                }
                HStack {
                    EngravedLabel(text: "AUv3 ON THIS iPAD", size: 9, color: Hardware.textSecondary).frame(width: 150, alignment: .leading)
                    Text("\(registry.totalCount) extensions · \(registry.instruments.count + registry.midiEffects.count + registry.audioEffects.count) company groups")
                        .font(Hardware.readout(12)).foregroundStyle(Hardware.textPrimary)
                    Spacer()
                }
                Text("MIDI keyboards play the armed track's instrument, or the selected track's when none is armed.")
                    .font(.system(size: 10)).foregroundStyle(Hardware.textSecondary)
            }
        }
    }

    // SELF-TEST: every automatic check (rack rules, save/restore, engine levels and one
    // regression check per bug fixed), plus the list of things a person checks on the iPad.
    @ViewBuilder private var selfTestSection: some View {
        Divider().background(Hardware.seam)
        HStack(spacing: 10) {
            EngravedLabel(text: "SELF-TEST", size: 9)
            Spacer()
            if selfTestRunning {
                Text("RUNNING…").font(Hardware.label(10)).foregroundStyle(Hardware.accent)
            } else if let r = selfTest {
                Text(r.summary).font(Hardware.label(10)).foregroundStyle(r.failures.isEmpty ? Hardware.ledGreen : Color.red)
            }
            HardwareKey(title: "RUN SELF-TEST", icon: "checkmark.seal", height: 26) {
                selfTestRunning = true
                // Next run-loop turn, so RUNNING… shows while the checks render audio.
                DispatchQueue.main.async {
                    selfTest = MainActor.assumeIsolated { SelfTest.runReport() }
                    selfTestRunning = false
                }
            }
        }
        if let r = selfTest {
            // Inline (the whole sheet scrolls): no nested scroll view squeezing the list.
            Group {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(r.failures, id: \.self) { f in
                        Text("✕ " + f).font(.system(size: 10, design: .monospaced)).foregroundStyle(Color.red)
                    }
                    Text("CHECK BY HAND ON THE iPAD:").font(Hardware.label(8)).foregroundStyle(Hardware.textSecondary).padding(.top, 4)
                    ForEach(SelfTest.manualChecks, id: \.self) { m in
                        Text("☐ " + m).font(.system(size: 10)).foregroundStyle(Hardware.textPrimary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func statusRow(_ label: String, _ value: String) -> some View {
        HStack {
            EngravedLabel(text: label, size: 9, color: Hardware.textSecondary).frame(width: 150, alignment: .leading)
            Text(value).font(Hardware.readout(12)).foregroundStyle(Hardware.textPrimary)
            Spacer()
        }
    }
}


private struct ShareItem: Identifiable { let url: URL; var id: URL { url } }

/// The system share sheet (Files, AirDrop, Mail…) for a bounced mix.
private struct DAWShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}


// MARK: - Tool bubble (⌘ held, or two-finger touch-and-hold)

struct ToolBubbleView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let bubble: Session.ToolBubble
    @EnvironmentObject var session: Session

    var body: some View {
        let tools = (bubble.touch ? [EditTool.pointer] : []) + bubble.window.cmdTools
        let current = bubble.touch ? (bubble.window == .tracks ? session.tracksTouchTool : session.rollTouchTool) : session.cmdTool(bubble.window)
        HStack(spacing: 4) {
            if !bubble.touch {
                Text("⌘").font(.system(size: 15, weight: .bold)).foregroundStyle(Hardware.textSecondary).padding(.horizontal, 4)
            }
            ForEach(tools, id: \.self) { t in
                Button { session.pickTool(t) } label: {
                    VStack(spacing: 2) {
                        Image(systemName: t.symbol).font(.system(size: 17, weight: .semibold))
                        Text(t.rawValue).font(.system(size: 8, weight: .bold)).kerning(0.5)
                    }
                    .foregroundStyle(t == current ? Hardware.accentInk : Hardware.textPrimary)
                    .frame(width: 58, height: 44)
                    .background(RoundedRectangle(cornerRadius: 7).fill(t == current ? Hardware.accent : Hardware.control))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(t.rawValue)
                .accessibilityAddTraits(t == current ? .isSelected : [])
            }
        }
        .padding(5)
        .background(RoundedRectangle(cornerRadius: 11).fill(Hardware.popover).shadow(color: .black.opacity(0.6), radius: 10, y: 4))
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Color.white.opacity(0.12)))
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
        .transition(.opacity)
    }
}
