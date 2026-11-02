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
                        .clipped()
                        .transition(.move(edge: .leading))
                    Grabber(axis: .vertical,
                            onDrag: { dx in session.dragLibraryBorder(dx: Double(dx), total: outer.size.width) },
                            onDoubleTap: { session.browserOpen = false })
                }
                if session.inspectorOpen && full == nil {
                    TrackInspectorPanel()
                        .frame(width: side.inspector)
                        .clipped()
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
                            EditorPaneView().frame(height: full == .editor ? fullHeight : (layout[.editor] ?? 0)).clipped().contentShape(Rectangle())
                                .transition(.move(edge: .bottom).combined(with: .opacity))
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
                                .frame(height: layout[.plugins] ?? 0).clipped().contentShape(Rectangle())
                            } else {
                                dockBar(title: "PLUG-INS", dock: .plugins, close: { session.pluginAreaOpen = false })
                                // The tabs always on top; the cards below scale to fit (never cut).
                                VStack(spacing: 0) {
                                    InspectorStrip()
                                    if session.pluginTab == 1 { SendsView() } else { PluginAreaView() }
                                }
                                .frame(height: layout[.plugins] ?? 0, alignment: .top).clipped().contentShape(Rectangle())
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                            }
                        }
                        // The mixer always docks LAST, right on top of the bottom buttons, so the
                        // faders sit at the bottom of the screen; the Plug-ins window always sits
                        // directly above it, and its FX rack opens above the strips.
                        if session.mixerPaneOpen && (full == nil || full == .mixer) {
                            dockBar(title: "MIXER", dock: .mixer, close: { session.mixerPaneOpen = false }, grabber: true)
                            MixerView().frame(height: full == .mixer ? fullHeight : (layout[.mixer] ?? 0)).clipped().contentShape(Rectangle())
                                .transition(.move(edge: .bottom).combined(with: .opacity))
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
                PlaySurfaceView().frame(height: session.playSurfaceHeight(screen: UIScreen.main.bounds.height)).clipped().contentShape(Rectangle())
                    .transition(.move(edge: .bottom))
            }
        }
        .animation(.easeInOut(duration: 0.25), value: session.playSurfaceOpen)
        .background(Hardware.surround.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .overlay(alignment: .bottom) {
            if let m = session.transientMessage {
                Text(m).font(Hardware.label(10)).kerning(1).foregroundStyle(Color.black.opacity(0.9))
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 3).fill(Hardware.capAmber))
                    .padding(.bottom, 60)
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
        .sheet(isPresented: $showSettings) { SettingsView() }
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
                    .background(Hardware.surround.ignoresSafeArea())
            }
        })
        // PROJECTS: the reel-to-reel project menu (‹ in the top bar, All Projects…, ⌘O).
        .background(Color.clear.fullScreenCover(isPresented: $showOpen) {
            ProjectsView(isPresented: $showOpen)
                .environmentObject(session)
                .environmentObject(clock)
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
        if session.pluginAreaOpen { h.append(CGFloat(session.openPluginWindows.isEmpty ? session.pluginHeight : session.pluginWindowHeight)) }
        return h
    }

    /// Strips plus, when a track's FX rack is open, the rack drawer stacked above them.
    private var mixerDockHeight: CGFloat {
        let rackOpen = session.openRackChannelID.flatMap { session.project.track($0) } != nil
        return CGFloat(session.mixerHeight) + (rackOpen ? CGFloat(session.rackDrawerHeight) + 14 : 0)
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
            .zIndex(2)          // above every dock's contents, so its ✕ can never be covered
    }

    private func dockBar(title: String, height: Binding<Double>, close: @escaping () -> Void, maxHeight: Double = 1100) -> some View {
        DockDragBar(title: title, onDrag: { dy in height.wrappedValue = min(max(height.wrappedValue - Double(dy), 120), maxHeight) }, onClose: close)
            .zIndex(2)
    }
}

/// The puller between docks: grip in the middle, title on the left, close on the right.
struct DockDragBar: View {
    let title: String
    let onDrag: (CGFloat) -> Void
    let onClose: () -> Void
    /// The full-screen grabber (Editor, Mixer): nil = none; true = this window is full screen.
    var fullScreen: Bool? = nil
    var onFullScreen: (() -> Void)? = nil
    @State private var last: CGFloat = 0
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.20, green: 0.21, blue: 0.23), Color(red: 0.11, green: 0.115, blue: 0.13)], startPoint: .top, endPoint: .bottom)
            HStack {
                Text(title).font(.system(size: 11, weight: .bold)).kerning(1).foregroundStyle(Color.white.opacity(0.75)).padding(.leading, 12)
                Spacer()
                // Grabber (Logic): tap for full screen, tap again to put every window back.
                if let isFull = fullScreen, let onFullScreen {
                    Button(action: onFullScreen) {
                        VStack(spacing: 3) {
                            Capsule().frame(width: 20, height: 2)
                            Capsule().frame(width: 20, height: 2)
                        }
                        .foregroundStyle(isFull ? Color.black.opacity(0.85) : Color.white.opacity(0.85))
                        .frame(width: 44, height: 24)
                        .background(RoundedRectangle(cornerRadius: 5).fill(isFull ? Hardware.capAmber : Color(red: 0.30, green: 0.31, blue: 0.34)))
                        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(isFull ? Hardware.amber : Color.black.opacity(0.6), lineWidth: 1))
                        .contentShape(Rectangle().inset(by: -8))
                    }
                    .buttonStyle(.plain)
                    .padding(.trailing, 4)
                    .accessibilityLabel(isFull ? "Exit full screen \(title)" : "Full screen \(title)")
                }
                // Close: a real finger-sized key, not a speck.
                Button(action: onClose) {
                    Image(systemName: "xmark").font(.system(size: 15, weight: .heavy)).foregroundStyle(Color.white.opacity(0.9))
                        .frame(width: 52, height: 26)
                        .background(RoundedRectangle(cornerRadius: 4).fill(Color(red: 0.30, green: 0.31, blue: 0.34)))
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
    enum Axis { case horizontal, vertical }
    let axis: Axis
    let onDrag: (CGFloat) -> Void
    let onDoubleTap: () -> Void
    @State private var last: CGFloat = 0

    var body: some View {
        ZStack {
            Rectangle().fill(Hardware.rail)
            Capsule().fill(Hardware.dim)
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
                    Text(session.project.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(Hardware.cream).lineLimit(1)
                    Image(systemName: "chevron.down.circle.fill").font(.system(size: 13)).foregroundStyle(Hardware.dim)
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
                barKey("square.and.arrow.up", lit: session.bounceProgress != nil, tint: Hardware.cream) { session.bounceMix() }
                UndoRedoKeys(history: session.history)
                barKey("square.and.arrow.down", lit: false, tint: Hardware.cream) { session.save(); session.flash("SAVED") }
                barKey("ellipsis.circle", lit: false, tint: Hardware.cream) { showSettings = true }
            }
            .padding(.trailing, 12)
        }
        .frame(height: 56)
        .background(BrushedMetal())
        .overlay(alignment: .topLeading) { ScrewHead().padding(6) }
        .overlay(alignment: .topTrailing) { ScrewHead().padding(6) }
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
            ConsoleKeyCap(icon: icon, lit: lit, tint: tint == Hardware.cream ? Hardware.capAmber : tint, width: 40, height: 36, iconSize: 15)
        }
        .buttonStyle(.plain)
    }
}

private struct UndoRedoKeys: View {
    @ObservedObject var history: UndoHistory
    @EnvironmentObject var session: Session
    var body: some View {
        HStack(spacing: 2) {
            Button { session.undo() } label: {
                Image(systemName: "arrow.uturn.backward.circle").font(.system(size: 18)).foregroundStyle(history.canUndo ? Hardware.cream : Hardware.dim).frame(width: 40, height: 36)
            }.buttonStyle(.plain).disabled(!history.canUndo)
            Button { session.redo() } label: {
                Image(systemName: "arrow.uturn.forward.circle").font(.system(size: 18)).foregroundStyle(history.canRedo ? Hardware.cream : Hardware.dim).frame(width: 40, height: 36)
            }.buttonStyle(.plain).disabled(!history.canRedo)
        }
    }
}

private struct TransportCluster: View {
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock

    var body: some View {
        HStack(spacing: 2) {
            key("backward.fill", lit: false, tint: Hardware.cream) { session.nudge(bars: -1) }
            key("forward.fill", lit: false, tint: Hardware.cream) { session.nudge(bars: 1) }
            key("backward.end.fill", lit: false, tint: Hardware.cream) { session.stop(); session.returnToStart() }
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
            key("stop.circle", lit: false, tint: Hardware.cream) { session.stop() }
            key("repeat", lit: session.project.transport.loopEnabled, tint: Hardware.capAmber) { session.toggleLoop() }
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.black.opacity(0.45)).overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.black.opacity(0.7))))
    }

    private func key(_ icon: String, lit: Bool, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ConsoleKeyCap(icon: icon, lit: lit, tint: tint == Hardware.cream ? Hardware.capAmber : tint)
        }
        .buttonStyle(.plain)
    }
}

/// Logic's LCD: bars · beats · division · ticks, time, tempo, signature, key, MIDI and CPU.
private struct LCDView: View {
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
                    Text("In").font(.system(size: 9)).foregroundStyle(Hardware.dim)
                    Text("Out").font(.system(size: 9)).foregroundStyle(Hardware.dim)
                }
                Text("MIDI").font(.system(size: 8, weight: .semibold)).foregroundStyle(Hardware.dim)
            }
            VStack(spacing: 2) {
                CPUBar(health: clock.health)
                Text("CPU").font(.system(size: 8, weight: .semibold)).foregroundStyle(Hardware.dim)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 46)
        .modifier(LCDStyle())
    }
}

/// The LCD's glass: warm amber readouts, dark backlit panel.
private struct LCDStyle: ViewModifier {
    func body(content: Content) -> some View {
        LCDGlass { content }
    }
}

private struct CPUBar: View {
    let health: EngineHealth
    var body: some View {
        ZStack(alignment: .leading) {
            Capsule().fill(Hardware.rail).frame(width: 70, height: 6)
            Capsule().fill(health.renderOverruns > 0 ? Hardware.ledRed : Hardware.ledGreen).frame(width: health.running ? 8 : 0, height: 6)
        }
    }
}

// MARK: - Inspector strip and plug-in area (Logic's bottom pane)

private struct InspectorStrip: View {
    @EnvironmentObject var session: Session
    private var tab: Int { session.pluginTab }

    var body: some View {
        let name = session.selectedChannelID.flatMap { session.project.track($0)?.name } ?? "—"
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Track").font(.system(size: 12)).foregroundStyle(Hardware.dim)
                Text(name).font(.system(size: 15, weight: .semibold)).foregroundStyle(Hardware.cream).lineLimit(1)
            }
            .frame(width: 180, alignment: .leading)
            Spacer()
            HStack(spacing: 2) {
                ForEach(Array(["Track", "Sends", "Output"].enumerated()), id: \.offset) { i, title in
                    Button { session.pluginTab = i; if i == 2 { session.flash("OUTPUT: ALL CHANNELS FEED THE STEREO MASTER (ROUTING MILESTONE 5)") } } label: {
                        Text(title).font(.system(size: 14, weight: .medium))
                            .foregroundStyle(tab == i ? Color.black.opacity(0.85) : Hardware.cream)
                            .padding(.horizontal, 12).frame(height: 32)
                            .background(RoundedRectangle(cornerRadius: 5).fill(tab == i ? Hardware.capAmber : Hardware.panelLight))
                    }.buttonStyle(.plain)
                }
            }
            Spacer()
            HStack(spacing: 10) {
                Image(systemName: "pencil").font(.system(size: 15)).foregroundStyle(Hardware.cream)
                    .frame(width: 40, height: 32).background(RoundedRectangle(cornerRadius: 5).fill(Hardware.panelLight))
                let mode = session.selectedChannelID.flatMap { session.project.track($0)?.automationMode } ?? .read
                Menu {
                    ForEach(AutomationMode.allCases, id: \.self) { m in
                        Button(m.rawValue.capitalized) { if let id = session.selectedChannelID { session.setAutomationMode(id, m) } }
                    }
                    Divider()
                    Button(session.automationView ? "Hide automation lanes" : "Show automation lanes") { session.automationView.toggle() }
                } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Automation").font(.system(size: 12)).foregroundStyle(Hardware.dim)
                        HStack(spacing: 3) {
                            Text(mode.rawValue.capitalized).font(.system(size: 14, weight: .medium))
                                .foregroundStyle(mode == .latch ? Hardware.ledRed : (mode == .off ? Hardware.dim : Hardware.ledGreen))
                            Image(systemName: "chevron.up.chevron.down").font(.system(size: 9)).foregroundStyle(Hardware.dim)
                        }
                    }
                }
            }
            .padding(.trailing, 12)
        }
        .padding(.horizontal, 12)
        .frame(height: 56)
        .background(Hardware.panel)
        .overlay(alignment: .bottom) { Rectangle().fill(Hardware.seam).frame(height: 1) }
    }
}

/// The selected track's chain as cards: MIDI FX + | instrument | Audio FX … | Audio FX +.
private struct PluginAreaView: View {
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    @State private var browserKind: PluginKind? = nil

    var body: some View {
        let _ = session.structureVersion
        Group {
            if let id = session.selectedChannelID, let track = session.project.track(id) {
                GeometryReader { g in
                ScrollView(.horizontal, showsIndicators: false) {
                    // The cards shrink to the slim strip's height, so nothing is cut off.
                    FitToHeight(available: g.size.height) {
                    HStack(alignment: .top, spacing: 16) {
                        if track.supportsInstrument {
                            addCard("MIDI FX") { browserKind = .midiEffect }
                            ForEach(Array(track.midiRack.loaded.enumerated()), id: \.element.id) { _, m in
                                card(name: m.displayName, company: m.source.companyName, tint: Hardware.capGreen, bypassed: m.bypassed,
                                     instance: m.instanceID, isExternal: m.source.isExternal,
                                     onBypass: { if let i = track.midiRack.slot(withInstance: m.instanceID)?.index { session.setMidiBypass(channelID: id, at: i, !m.bypassed) } },
                                     onRemove: { if let i = track.midiRack.slot(withInstance: m.instanceID)?.index { session.removeMidiEffect(channelID: id, at: i) } })
                            }
                            Rectangle().fill(Hardware.seam).frame(width: 1, height: 160)
                            if let inst = track.instrument {
                                card(name: inst.displayName, company: inst.source.companyName, tint: Hardware.capAmber, bypassed: false,
                                     instance: inst.instanceID, isExternal: inst.source.isExternal,
                                     onBypass: nil, onRemove: { session.setInstrument(nil, channelID: id) })
                            } else {
                                // Logic's instrument slot menu: stock instruments, then every AUv3
                                // instrument on the iPad, one submenu per manufacturer.
                                Menu {
                                    Section("Danger Audio") {
                                        ForEach(StockCatalog.all.filter { $0.kind == .instrument }, id: \.typeID) { d in
                                            Button(d.displayName) { session.setInstrument(.internalModule(typeID: d.typeID), channelID: id) }
                                        }
                                    }
                                    Menu("AUv3 Instruments") {
                                        if session.plugins.instruments.isEmpty { Text("None found on this iPad") }
                                        ForEach(session.plugins.instruments) { company in
                                            Menu(company.name) {
                                                ForEach(company.plugins) { p in
                                                    Button(p.component.name) { session.setInstrument(.auv3(p.component), channelID: id) }
                                                }
                                            }
                                        }
                                    }
                                    Divider()
                                    Button("Browse all…") { browserKind = .instrument }
                                } label: {
                                    VStack(spacing: 10) {
                                        Image(systemName: "plus").font(.system(size: 28, weight: .light)).foregroundStyle(Hardware.cream)
                                        Text("INSTRUMENT").font(.system(size: 14)).foregroundStyle(Hardware.cream)
                                    }
                                    .frame(width: 150, height: 160)
                                }
                            }
                            Rectangle().fill(Hardware.seam).frame(width: 1, height: 160)
                        }
                        ForEach(Array(track.rack.loaded.enumerated()), id: \.element.id) { _, s in
                            card(name: s.displayName, company: s.source.companyName, tint: Hardware.capBlue, bypassed: s.bypassed,
                                 instance: s.instanceID, isExternal: s.source.isExternal || s.isStock,
                                 onBypass: { if let i = track.rack.slot(withInstance: s.instanceID)?.index { session.setBypass(channelID: id, at: i, !s.bypassed) } },
                                 onRemove: { if let i = track.rack.slot(withInstance: s.instanceID)?.index { session.removeEffect(channelID: id, at: i) } })
                        }
                        if !track.rack.isFull { addCard("AUDIO FX") { browserKind = .audioEffect } }
                        VStack(spacing: 8) {
                            HardwareKey(title: "RACK \(track.rack.loadedCount)/8", icon: "slider.vertical.3", height: 28, tint: Hardware.capBlue) {
                                session.toggleMixerPane(); session.openRack(id, section: .audioEffect)
                            }
                            HardwareKey(title: "SMART CONTROLS", icon: "dial.medium", height: 28, tint: Hardware.capAmber) {
                                session.flash("SMART CONTROLS (MACRO KNOBS) — NOT BUILT YET (MILESTONE 3)")
                            }
                        }
                        .padding(.top, 50)
                    }
                    .padding(16)
                    }
                }
                }
            } else {
                Text("Select a track to see its plug-ins.").font(.system(size: 13)).foregroundStyle(Hardware.dim)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Hardware.surround)
        .sheet(item: Binding(get: { browserKind.map { KindBox(kind: $0) } }, set: { if $0 == nil { browserKind = nil } })) { box in
            EffectBrowserView(kind: box.kind) { source in
                if let id = session.selectedChannelID { session.flash(session.addToSelectedTrack(source, kind: box.kind)); _ = id }
                browserKind = nil
            }
            .environmentObject(session)
        }
    }

    private struct KindBox: Identifiable { let kind: PluginKind; var id: String { kind.rawValue } }

    private func addCard(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 10) {
                Image(systemName: "plus").font(.system(size: 28, weight: .light)).foregroundStyle(Hardware.cream)
                Text(title).font(.system(size: 14)).foregroundStyle(Hardware.cream)
            }
            .frame(width: 150, height: 160)
        }
        .buttonStyle(.plain)
    }

    private func card(name: String, company: String, tint: Color, bypassed: Bool, instance: UUID, isExternal: Bool,
                      onBypass: (() -> Void)?, onRemove: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if let onBypass {
                    Button(action: onBypass) {
                        Image(systemName: "power").font(.system(size: 13, weight: .bold))
                            .foregroundStyle(bypassed ? Hardware.dim : Color.black.opacity(0.85))
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(bypassed ? Hardware.panelLight : tint))
                    }.buttonStyle(.plain)
                }
                Text(name).font(.system(size: 15, weight: .semibold)).foregroundStyle(Hardware.cream).lineLimit(1)
            }
            Text(company).font(.system(size: 11)).foregroundStyle(Hardware.dim)
            Spacer(minLength: 0)
            // Plug-in tile: the module's first controls, adjustable right here; double-tap the
            // tile for the full interface.
            PluginTileKnobs(instance: instance, tint: tint)
            ModuleLevelLampRow(meter: clock.meter(module: instance), tint: tint)
            HStack {
                Button { session.openPluginWindow(instance) } label: {
                    Text(isExternal ? "Open" : "Edit").font(.system(size: 13, weight: .medium)).foregroundStyle(Hardware.amber)
                }.buttonStyle(.plain)
                Spacer()
                Button(action: onRemove) {
                    Image(systemName: "trash").font(.system(size: 12)).foregroundStyle(Hardware.dim)
                }.buttonStyle(.plain)
            }
        }
        .padding(12)
        .frame(width: 240, height: 200)
        .background(RoundedRectangle(cornerRadius: 10).fill(Hardware.panel).overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(tint.opacity(0.5))))
        .opacity(bypassed ? 0.6 : 1)
        // Double-tap anywhere on the card opens the plug-in: the AUv3's own interface, or the
        // Danger Audio instrument / effect page.
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .onTapGesture(count: 2) { session.openPluginWindow(instance) }
    }
}

/// Up to three of a built-in module's knobs on its Plug-ins tile.
private struct PluginTileKnobs: View {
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
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    @Environment(\.dismiss) private var dismiss
    @State private var bufferChoice = AudioEngine.defaultBufferFrames
    @State private var selfTest: SelfTest.Report? = nil
    @State private var selfTestRunning = false

    var body: some View {
        let h = clock.health
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("AUDIO").font(.system(size: 16, weight: .bold, design: .monospaced)).kerning(2).foregroundStyle(Hardware.cream)
                Spacer()
                Button("Done") { dismiss() }.font(Hardware.label(11)).foregroundStyle(Hardware.amber)
            }
            Group {
                statusRow("STATUS", h.statusText)
                statusRow("SAMPLE RATE", String(format: "%.0f Hz", h.sampleRate))
                statusRow("BUFFER (ACTUAL)", "\(h.bufferFrames) frames · \(String(format: "%.2f", h.bufferMilliseconds)) ms")
                statusRow("BUFFER (REQUESTED)", "\(h.requestedBufferFrames) frames")
                statusRow("RENDER OVERRUNS", "\(h.renderOverruns)")
                statusRow("DISPLAY DROPS", "\(clock.renderDrops)\(clock.reducedRate ? " · running at 30 Hz" : "")")
                statusRow("GRAPH GENERATION", "\(h.snapshotGeneration)")
            }
            Text("The buffer size is the audio I/O block, not the whole microphone-to-headphone delay. Round-trip latency is measured on the device in a later milestone and shown here when it is.")
                .font(.system(size: 10)).foregroundStyle(Hardware.dim)
            VStack(alignment: .leading, spacing: 6) {
                EngravedLabel(text: "REQUESTED BUFFER", size: 9)
                HStack(spacing: 4) {
                    ForEach(AudioEngine.bufferFrameChoices, id: \.self) { n in
                        SquareSwitch(title: "\(n)", isOn: bufferChoice == n, onColor: Hardware.capAmber, width: 54) {
                            bufferChoice = n
                            session.engine.preferredBufferFrames = n
                        }
                    }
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
            Text("Projects are saved in Files › On My iPad › DAWBREAKER.").font(.system(size: 10)).foregroundStyle(Hardware.dim)
            }
            Group {
            Divider().background(Hardware.seam)
            MIDIStatusRows(midi: session.engine.midiInput, registry: session.plugins)
            Divider().background(Hardware.seam)
            EngravedLabel(text: "KEYBOARD SHORTCUTS", size: 9)
            ScrollView { ShortcutListView() }
            }
        }
        .padding(20)
        .frame(width: 520)
        .background(Hardware.surround)
        .preferredColorScheme(.dark)
        .onAppear { bufferChoice = session.engine.preferredBufferFrames }
    }

    private struct MIDIStatusRows: View {
        @ObservedObject var midi: MIDIInput
        @ObservedObject var registry: PluginRegistry
        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    EngravedLabel(text: "MIDI INPUT", size: 9, color: Hardware.dim).frame(width: 150, alignment: .leading)
                    Text(midi.statusText).font(Hardware.readout(12)).foregroundStyle(Hardware.cream)
                    Spacer()
                }
                HStack {
                    EngravedLabel(text: "AUv3 ON THIS iPAD", size: 9, color: Hardware.dim).frame(width: 150, alignment: .leading)
                    Text("\(registry.totalCount) extensions · \(registry.instruments.count + registry.midiEffects.count + registry.audioEffects.count) company groups")
                        .font(Hardware.readout(12)).foregroundStyle(Hardware.cream)
                    Spacer()
                }
                Text("MIDI keyboards play the armed track's instrument, or the selected track's when none is armed.")
                    .font(.system(size: 10)).foregroundStyle(Hardware.dim)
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
                Text("RUNNING…").font(Hardware.label(10)).foregroundStyle(Hardware.amber)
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
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(r.failures, id: \.self) { f in
                        Text("✕ " + f).font(.system(size: 10, design: .monospaced)).foregroundStyle(Color.red)
                    }
                    Text("CHECK BY HAND ON THE iPAD:").font(Hardware.label(8)).foregroundStyle(Hardware.dim).padding(.top, 4)
                    ForEach(SelfTest.manualChecks, id: \.self) { m in
                        Text("☐ " + m).font(.system(size: 10)).foregroundStyle(Hardware.cream)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 150)
        }
    }

    private func statusRow(_ label: String, _ value: String) -> some View {
        HStack {
            EngravedLabel(text: label, size: 9, color: Hardware.dim).frame(width: 150, alignment: .leading)
            Text(value).font(Hardware.readout(12)).foregroundStyle(Hardware.cream)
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
    let bubble: Session.ToolBubble
    @EnvironmentObject var session: Session

    var body: some View {
        let tools = (bubble.touch ? [EditTool.pointer] : []) + bubble.window.cmdTools
        let current = bubble.touch ? (bubble.window == .tracks ? session.tracksTouchTool : session.rollTouchTool) : session.cmdTool(bubble.window)
        HStack(spacing: 4) {
            if !bubble.touch {
                Text("⌘").font(.system(size: 15, weight: .bold)).foregroundStyle(Hardware.dim).padding(.horizontal, 4)
            }
            ForEach(tools, id: \.self) { t in
                Button { session.pickTool(t) } label: {
                    VStack(spacing: 2) {
                        Image(systemName: t.symbol).font(.system(size: 17, weight: .semibold))
                        Text(t.rawValue).font(.system(size: 8, weight: .bold)).kerning(0.5)
                    }
                    .foregroundStyle(t == current ? Color.black.opacity(0.85) : Hardware.cream)
                    .frame(width: 58, height: 44)
                    .background(RoundedRectangle(cornerRadius: 7).fill(t == current ? Hardware.capAmber : Color.white.opacity(0.06)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(t.rawValue)
            }
        }
        .padding(5)
        .background(RoundedRectangle(cornerRadius: 11).fill(Color(white: 0.12)).shadow(color: .black.opacity(0.6), radius: 10, y: 4))
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Color.white.opacity(0.12)))
    }
}
