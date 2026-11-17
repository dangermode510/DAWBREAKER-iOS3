// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The shell bars from the analog handoff
//
// TOP: project name with a back chevron to ALL PROJECTS (title menu holds Save, Rename, New, Bounce,
// Import, Undo/Redo) · one transport (rewind, go to beginning, stop, play, record,
// fast-forward, cycle, PAT / SONG, Back to Arrangement) · navy LCD glass (position, BPM, signature, key, SHIFT) · metronome
// (hold: count-in, with its lamp on the key) · Settings gear.
// BOTTOM: exactly seven icon-only metal wells in three groups — Browser / Inspector / Fader,
// Editors / Plug-ins / Mixer, Play Surfaces. No labels, no Tracks button, no eighth icon.

struct TopBar: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Binding var showSettings: Bool
    @Binding var showOpen: Bool
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    @ObservedObject var history: UndoHistory

    var body: some View {
        HStack(spacing: 10) {
            // Project name · ALL PROJECTS
            HStack(spacing: 10) {
                Button { session.save(); showOpen = true } label: {
                    Image(systemName: "chevron.left").font(.system(size: 22, weight: .semibold)).foregroundStyle(Hardware.textPrimary)
                        .frame(width: 34, height: 44)
                }.buttonStyle(.plain).accessibilityLabel("All Projects")
                Menu {
                    ProjectMenuItems(history: history, showOpen: $showOpen)
                } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 4) {
                            Text(session.project.name).font(.system(size: 18, weight: .bold)).foregroundStyle(Hardware.textPrimary).lineLimit(1)
                            if session.lastSaveError != nil { Circle().fill(Analog.recordRed).frame(width: 7, height: 7) }
                        }
                        Text("ALL PROJECTS").font(.system(size: 10, weight: .semibold)).kerning(2).foregroundStyle(Hardware.textSecondary).lineLimit(1)
                    }
                }
            }
            .padding(.horizontal, 10).frame(height: 54)
            .background(GraphitePanel())
            .tourSpot(.projects)

            // Undo · Redo (user: "top bar needs undo and redo buttons"): the same history as
            // ⌘Z / ⇧⌘Z and the project menu; greyed out when there is nothing to undo or redo.
            HStack(spacing: 3) {
                historyKey("arrow.uturn.backward", enabled: history.canUndo, label: "Undo", detail: history.undoLabel) { session.undo() }
                historyKey("arrow.uturn.forward", enabled: history.canRedo, label: "Redo", detail: history.redoLabel) { session.redo() }
            }
            .padding(5).background(GraphitePanel())
            .tourSpot(.undo)

            // Transport
            HStack(spacing: 3) {
                key("backward.fill") { session.nudge(bars: -1) }
                key("backward.end.fill") { session.stop(); session.returnToStart() }
                key("stop.fill") { session.stop() }
                PlayStateReader(clock.state) { st in
                    key("play.fill", lit: st.playing, tint: Analog.playGreen, alwaysTint: true) { session.togglePlay() }
                }
                Button { session.recordButton() } label: {
                    ZStack {
                        TransportCap(lit: session.takeInProgress, tint: Analog.recordRed)
                        Circle().fill(Analog.recordRed).frame(width: 20, height: 20)
                            .shadow(color: session.isArmed ? Analog.recordRed : .clear, radius: 6)
                            .overlay(Circle().stroke(Hardware.shade(0.35)))
                    }
                }.buttonStyle(.plain).accessibilityLabel(session.isArmed ? "Record, armed" : "Record")
                .dawContextMenu { Button("Capture as Recording (Shift-R)") { session.captureRecording() } }
                .tourSpot(.record)
                CaptureKey(live: session.flashbackLive) { ready in
                    ZStack { TransportCap(lit: false, tint: Analog.recordRed); CaptureGlyph(ready: ready, size: 20) }
                }
                .tourSpot(.capture)
                key("forward.fill") { session.nudge(bars: 1) }
                key("repeat", lit: session.project.transport.loopEnabled, tint: Analog.vocalAmber) { session.toggleLoop() }
                    .labelPunchMenu(session)
                    .tourSpot(.cycle)
                // PAT / SONG and Back to Arrangement (Model/PlaybackModes.swift).
                ClassicPlaybackModeKeys()
            }
            .padding(5)
            .background(GraphitePanel())
            .tourSpot(.transport)

            // LCD. While a value changes (pan, volume, a send, any knob) the WHOLE display
            // shows just that value, centred, then the position, tempo, metre and key come back.
            ControlBarReadout(readout: session.readout) {
            HStack(spacing: 0) {
                // The whole BAR:BEAT:TICK always shows: one line at its full width, never "0…".
                // The position and time watch the clock's position box alone (UI/DisplayClock.swift),
                // so the top bar around them doesn't redraw every frame while playing.
                TransportReader(clock.position) { _ in
                // The glow is part of the text's own fill (one pass; it changes every tick while playing).
                Text(lcdPosition).font(.system(size: 22, weight: .medium, design: .monospaced))
                    .foregroundStyle(Analog.lcdCyan.shadow(.drop(color: Analog.lcdCyan.opacity(0.6), radius: 4)))
                    .lineLimit(1).fixedSize()
                    .padding(.horizontal, 10)
                }
                divider
                // The song time beside the bars, like the display (00:02, 1:02:15 past an hour).
                TransportReader(clock.position) { _ in
                Text(lcdTime).font(.system(size: 17, weight: .medium, design: .monospaced)).foregroundStyle(Analog.lcdCyan)
                    .lineLimit(1).fixedSize()
                    .padding(.horizontal, 8)
                }
                divider
                // BPM: a horizontal slider right in the display. Drag left / right to slow down /
                // speed up; tap it for the Tap to Tempo pop-up (2026-11-03).
                TempoSlider()
                    .padding(.horizontal, 6)
                divider
                // Metre over key, stacked, so both stay whole in a narrow column.
                VStack(spacing: 1) {
                    Text("\(session.project.timeSignature.beatsPerBar)/\(session.project.timeSignature.beatUnit)")
                        .font(.system(size: 14, weight: .medium, design: .monospaced)).foregroundStyle(Hardware.textPrimary)
                        .lineLimit(1).fixedSize()
                    Menu {
                        ForEach(0..<12, id: \.self) { root in
                            Menu(MusicalKey.noteNames[root]) {
                                ForEach(MusicScale.all) { sc in Button(sc.name) { session.setKey(root: root, scaleID: sc.id) } }
                            }
                        }
                    } label: {
                        Text("\(session.project.key.rootName) \(session.project.key.minor ? "MIN" : "MAJ")")
                            .font(.system(size: 14, weight: .medium, design: .monospaced)).foregroundStyle(Hardware.textPrimary)
                            .lineLimit(1).fixedSize()
                    }
                    .accessibilityLabel("Key")
                    // Shift is held (keyboard): drags copy. No Shift key on the bar, just this.
                    ShiftReadout(live: session.copyKey, lit: Analog.lcdCyan)
                }
                .padding(.horizontal, 8)
            }
            }
            // The display is never squeezed: it keeps the width its contents need (position,
            // song time, tempo slider, metre over key) and the project name gives way instead.
            .fixedSize(horizontal: true, vertical: false)
            .frame(height: 50)
            .background(RoundedRectangle(cornerRadius: 4).fill(Analog.navyGlass))   // recessed well: crisp, flat
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Hardware.edge, lineWidth: 2))
            .padding(4).background(GraphitePanel())
            .tourSpot(.display)
            .layoutPriority(1)

            // Metronome: tap turns it on / off; hold (or right-click) opens the count-in menu, the
            // same list as Settings › Project › Recording › Count-in (saved with the project). A
            // small lamp on the key shows the count-in is on.
            HStack(spacing: 4) {
                Menu {
                    Button { session.countInOn.toggle() } label: {
                        if session.countInOn { MenuCheckedLabel("Count In") } else { Text("Count In") }
                    }
                    Divider()
                    Button { session.setCountIn(.none) } label: {
                        if session.countIn.isNone { MenuCheckedLabel("None") } else { Text("None") }
                    }
                    CountInChoiceItems()
                } label: {
                    ZStack(alignment: .topTrailing) {
                        ZStack {
                            TransportCap(lit: session.metronomeOn, tint: Analog.vocalAmber)
                            Image(systemName: "metronome").font(.system(size: 20)).foregroundStyle(session.metronomeOn ? .black : Hardware.ink)
                        }
                        Circle().fill(session.countInOn ? Color(red: 1, green: 0.85, blue: 0.2) : Color(red: 0.25, green: 0.22, blue: 0.1))
                            .frame(width: 6, height: 6).shadow(color: session.countInOn ? .yellow : .clear, radius: 3)
                            .padding(4)
                    }
                } primaryAction: { session.toggleMetronome() }
                .accessibilityLabel("Metronome")
                .accessibilityValue((session.metronomeOn ? "On" : "Off") + (session.countInOn ? ", count-in " + session.countIn.label : ""))
                .accessibilityHint("Hold for count-in")
                .tourSpot(.metronome)
                // Musical typing (⌘T): letters play notes on the selected track; off = shortcuts.
                Button { session.editorTypingOn.toggle() } label: {
                    VStack(spacing: 3) {
                        Text("TYPING").font(.system(size: 9, weight: .semibold)).foregroundStyle(Hardware.textPrimary)
                        Circle().fill(session.editorTypingOn ? Analog.midiGreen : Color(red: 0.1, green: 0.22, blue: 0.12))
                            .frame(width: 9, height: 9).shadow(color: session.editorTypingOn ? .green : .clear, radius: 4)
                    }.frame(width: 50, height: 44)
                }.buttonStyle(.plain).accessibilityLabel("Musical typing").accessibilityValue(session.editorTypingOn ? "On" : "Off")
                .tourSpot(.typing)
                HealthReader(clock.engineHealth) { h in DSPLoadLamp(health: h) }
            }
            .padding(5).background(GraphitePanel())

            Spacer(minLength: 0)

            // The wrench: Settings (App Settings / Project Settings window, UI/SettingsWindow.swift).
            Button { showSettings = true } label: {
                Image(systemName: "wrench.and.screwdriver.fill").font(.system(size: 21)).foregroundStyle(Hardware.textPrimary).frame(width: 44, height: 48)
            }.buttonStyle(.plain).accessibilityLabel("Settings")
                .tourSpot(.settings)
                .padding(.trailing, 8)
        }
        .padding(.horizontal, 6)
        .frame(height: 66)
        .background(Hardware.panel)

    }

    /// BAR:BEAT:TICK, zero-padded like the approved LCD (009:01:000).
    private var lcdPosition: String {
        let t = clock.transport
        return ShellTopBarLCD.position(beats: t.positionBeats, beatsPerBar: t.beatsPerBar)
    }

    /// The song time at the playhead (00:02, or 1:02:15 past an hour).
    private var lcdTime: String { ShellTopBarLCD.time(seconds: clock.transport.positionSeconds) }

    private var divider: some View { Rectangle().fill(Hardware.wash(0.18)).frame(width: 1, height: 28) }

    private func historyKey(_ icon: String, enabled: Bool, label: String, detail: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack {
                TransportCap(lit: false, tint: Analog.vocalAmber)
                Image(systemName: icon).font(.system(size: 19, weight: .bold))
                    .foregroundStyle(enabled ? Hardware.textPrimary : Hardware.textDisabled)
                    .shadow(color: .black.opacity(0.5), radius: 1, y: 1)
            }
            .frame(width: TransportCap.width, height: 44)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(detail.isEmpty ? label : "\(label) \(detail)")
    }

    private func key(_ icon: String, lit: Bool = false, tint: Color = Analog.vocalAmber, alwaysTint: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack {
                TransportCap(lit: lit || alwaysTint, tint: tint, dimmed: alwaysTint && !lit)
                Image(systemName: icon).font(.system(size: 21, weight: .bold)).foregroundStyle(lit || alwaysTint ? Color.white : Hardware.ink)
                    .shadow(color: .black.opacity(0.5), radius: 1, y: 1)
            }
        }
        .buttonStyle(.plain)
    }
}

/// The display's position text, kept out of the view so the self-test can check it.
enum ShellTopBarLCD {
    /// BAR:BEAT:TICK, zero-padded (009:01:000), 960 ticks per beat.
    static func position(beats: Double, beatsPerBar: Int) -> String {
        let bpb = Double(max(beatsPerBar, 1))
        let bar = Int(floor(beats / bpb)) + 1
        let beat = Int(floor(beats.truncatingRemainder(dividingBy: bpb))) + 1
        let tick = Int((beats - floor(beats)) * 960)
        return String(format: "%03d:%02d:%03d", bar, max(1, beat), max(0, tick))
    }

    /// MM:SS song time, H:MM:SS from an hour on (whole seconds, never negative).
    static func time(seconds: Double) -> String {
        let s = max(0, Int(seconds.isFinite ? seconds : 0))
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%02d:%02d", m, sec)
    }
}

/// A transport key cap: raised graphite, or lit in its colour.
struct TransportCap: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let lit: Bool
    let tint: Color
    var dimmed = false
    /// Cap width. Narrow enough that the top bar leaves the display room for the full position.
    static let width: CGFloat = 44
    var body: some View {
        // A soft key (UI/Neumorphism.swift): raised off, pressed in and filled when lit.
        NeuSurface(style: lit ? .lit : .raised, fill: lit ? (dimmed ? tint.darker(0.3) : tint) : paletteWatch.control, corner: 7)
            .frame(width: TransportCap.width, height: 46)
    }
}

/// The bottom bar's measurements in every theme (Classic, Alternate) for
/// iPad: a 57 pt key band with the glyphs centred in it, and under the band the home-indicator
/// strip, filled with the bar's own surface, so the home indicator never draws over a key.
enum BottomBar {
    /// The key band, above the home-indicator strip.
    static let band: CGFloat = 57

    /// The whole bar: the band plus the strip under it (`homeInset` is the screen's bottom
    /// safe-area inset where the bar is the bottom-most thing on screen, 0 otherwise).
    static func height(homeInset: CGFloat) -> CGFloat { band + max(0, homeInset) }
}

/// Measures the bottom safe-area inset (the home-indicator strip) under the view it is on and
/// writes it to `inset`. The view should reach the screen's bottom edge (it ignores the bottom
/// container safe area); while the on-screen keyboard is up the view ends at the keyboard and
/// the inset reads 0. Only writes when the value changes, so it costs nothing per frame.
struct HomeInsetReader: ViewModifier {
    @Binding var inset: CGFloat
    func body(content: Content) -> some View {
        content.background(GeometryReader { g in
            Color.clear
                .onAppear { if inset != g.safeAreaInsets.bottom { inset = g.safeAreaInsets.bottom } }
                .onChange(of: g.safeAreaInsets.bottom) { v in if inset != v { inset = v } }
        })
    }
}

/// Measures the height of the view it is on (the workspace, which reaches the window's top and
/// bottom) and writes it to `height`: the window's own height, wherever the window is and however
/// big (Stage Manager, an external display, Split View), never the iPad screen's. Only writes when
/// the value changes, so it costs nothing per frame.
struct WindowHeightReader: ViewModifier {
    @Binding var height: CGFloat
    func body(content: Content) -> some View {
        content.background(GeometryReader { g in
            Color.clear
                .onAppear { if height != g.size.height { height = g.size.height } }
                .onChange(of: g.size.height) { v in if height != v { height = v } }
        })
    }
}

extension View {
    /// See `HomeInsetReader`.
    func readHomeInset(_ inset: Binding<CGFloat>) -> some View { modifier(HomeInsetReader(inset: inset)) }
    /// See `WindowHeightReader`.
    func readWindowHeight(_ height: Binding<CGFloat>) -> some View { modifier(WindowHeightReader(height: height)) }
}

/// Bottom view control bar: seven wells, three groups.
struct ViewBar: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    /// The home-indicator strip under the keys (0 when Play Surfaces sit under the bar).
    var homeInset: CGFloat = 0
    /// The key band (`BottomBar.band`). The keys are bare glyphs (no tiles); each touch area is
    /// the full band height, the glyphs centred in it, the home-indicator strip below.
    static let height: CGFloat = BottomBar.band
    static let keyWidth: CGFloat = 55
    static let iconSize: CGFloat = 21
    /// The drawn glyphs (Inspector, Fader) grow with the symbols.
    static let glyphScale: CGFloat = 1.15

    var body: some View {
        ZStack {
            HStack(spacing: 4) {
                well("folder", lit: session.browserVisible, name: "Browser", spot: .libraryKey) { session.toggleBrowser() }
                // Library · Inspector · Fader: Inspector always in the middle, as in the Alternate theme.
                well("slider.horizontal.2.square", lit: session.inspectorVisible, name: "Inspector", custom: AnyView(TwoSliderGlyph()), spot: .inspectorKey) { session.toggleInspector() }
                well("slider.vertical.3", lit: session.faderDockOpen, name: "Fader", custom: AnyView(SingleSliderGlyph()), spot: .faderKey) { session.faderDockOpen.toggle() }
                Spacer()
                well("pianokeys", lit: session.playSurfaceOpen, name: "Play Surfaces", spot: .playSurfaceKey) { session.togglePlaySurface() }
            }
            HStack(spacing: 4) {
                well("square.grid.2x2", lit: session.editorKeyLit, name: "Editors", spot: .editorsKey) { session.toggleEditor() }
                well("powerplug", lit: session.pluginAreaOpen, name: "Plug-ins", spot: .pluginsKey) { session.togglePluginArea() }
                well("slider.vertical.3", lit: session.mixerPaneOpen, name: "Mixer", spot: .mixerKey) { session.toggleMixerPane() }
            }
        }
        .padding(.horizontal, 10)
        .frame(height: ViewBar.height)
        // The home-indicator strip: the bar's own surface runs on under the keys to the edge.
        .padding(.bottom, max(0, homeInset))
        .background(GraphitePanel())
    }

    private func well(_ icon: String, lit: Bool, name: String, custom: AnyView? = nil, spot: TourSpot, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if let custom {
                GlyphKey(lit: lit, width: ViewBar.keyWidth, height: ViewBar.height) { custom.scaleEffect(ViewBar.glyphScale) }
            } else {
                GlyphKey(icon: icon, lit: lit, width: ViewBar.keyWidth, height: ViewBar.height, iconSize: ViewBar.iconSize)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityValue(lit ? "Shown" : "Hidden")
        .accessibilityAddTraits(lit ? .isSelected : [])
        .dawContextMenu { Text(name) }
        .tourSpot(spot)
    }
}

/// The handoff's Fader icon: one vertical slider.
private struct SingleSliderGlyph: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    var body: some View {
        ZStack {
            Rectangle().frame(width: 2, height: 18)
            RoundedRectangle(cornerRadius: 1.5).frame(width: 9, height: 5).offset(y: 1)
        }
    }
}

/// The handoff's Inspector icon: two horizontal sliders.
private struct TwoSliderGlyph: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    var body: some View {
        VStack(spacing: 5) {
            ZStack { Rectangle().frame(width: 20, height: 2); RoundedRectangle(cornerRadius: 1.5).frame(width: 5, height: 8).offset(x: 4.5) }
            ZStack { Rectangle().frame(width: 20, height: 2); RoundedRectangle(cornerRadius: 1.5).frame(width: 5, height: 8).offset(x: -4.5) }
        }
    }
}


// MARK: - Tempo slider (in the BPM spot of the display)

/// The tempo as a horizontal slider: drag back and forth anywhere on it. Each 2 pt of travel is
/// 1 BPM (whole numbers while dragging; a decimal tempo moves by whole BPM from where it was),
/// so a short drag is fine control and a long one sweeps the range. The engine follows while it
/// moves; letting go is one undo step. The bar under the number shows where the tempo sits in
/// 20…400 BPM. A tap without moving (less than `tapSlop` points) opens the Tap to Tempo pop-up
/// below the display; the display itself keeps its size.
struct TempoSlider: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @State private var dragStart: Double? = nil

    /// Movement (points) under which a touch is a tap, not a drag.
    static let tapSlop: CGFloat = 4

    static let width: CGFloat = 88
    /// Points of drag per BPM.
    static let pointsPerBPM: Double = 2

    /// The tempo a drag of `dx` points gives, starting from `start` (clamped, whole BPM steps).
    static func tempo(start: Double, dx: Double) -> Double {
        let steps = (dx / pointsPerBPM).rounded()
        return min(max(start + steps, Session.tempoRange.lowerBound), Session.tempoRange.upperBound)
    }

    var body: some View {
        let t = session.project.tempo
        let range = Session.tempoRange
        let fraction = (t - range.lowerBound) / (range.upperBound - range.lowerBound)
        VStack(spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: "chevron.left").font(.system(size: 9, weight: .bold)).foregroundStyle(Hardware.textSecondary)
                Text(Session.tempoText(t))
                    .font(.system(size: 17, weight: .medium, design: .monospaced)).foregroundStyle(Hardware.lcdInk)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity)
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(Hardware.textSecondary)
            }
            // The track: where the tempo sits in its range.
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Hardware.wash(0.16))
                    Capsule().fill(Hardware.lcdInk).frame(width: max(4, g.size.width * CGFloat(min(max(fraction, 0), 1))))
                }
            }
            .frame(height: 4)
        }
        .frame(width: TempoSlider.width, height: 40)
        .background(RoundedRectangle(cornerRadius: 4).fill(dragStart == nil ? Color.clear : Hardware.wash(0.08)))
        .contentShape(Rectangle())
        .tempoDrag(session, dragStart: $dragStart, value: Session.tempoText(t))
    }
}

/// The tempo's one drag, shared by the Classic slider and the Alternate readout. One gesture
/// decides tap vs drag, so the two never fight: a touch that never travels `tapSlop` points is a
/// tap (the Tap to Tempo pop-up); past that it drags the tempo live, and letting go is one undo step.
private struct TempoDrag: ViewModifier {
    /// A two-finger trackpad / mouse scroll passing over never takes this drag (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    let session: Session
    @Binding var dragStart: Double?
    let value: String
    @State private var showTapTempo = false

    func body(content: Content) -> some View {
        let t = session.project.tempo
        content
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { g in
                    guard pressGate.admit(g.startLocation) else { return }
                    if dragStart == nil {
                        guard abs(g.translation.width) >= TempoSlider.tapSlop || abs(g.translation.height) >= TempoSlider.tapSlop else { return }
                        dragStart = t
                    }
                    guard let start = dragStart else { return }
                    let next = TempoSlider.tempo(start: start, dx: Double(g.translation.width))
                    if next != session.project.tempo { session.setTempoLive(next, commit: false, announce: false) }
                }
                .onEnded { pressStep in
                    guard pressGate.end(pressStep.startLocation) else { return }
                    if dragStart == nil { showTapTempo = true; return }
                    dragStart = nil
                    session.setTempoLive(session.project.tempo, commit: true, announce: false)
                })
            .popover(isPresented: $showTapTempo, attachmentAnchor: .rect(.bounds), arrowEdge: TapTempoPanel.arrowEdge) {
                TapTempoPanel().sessionScene(session).paletteScene()
            }
            .accessibilityElement()
            .accessibilityLabel("Tempo")
            .accessibilityValue(value)
            .accessibilityHint("Drag to change. Double-tap for Tap to Tempo.")
            .accessibilityAction { showTapTempo = true }
            .accessibilityAdjustableAction { dir in session.setTempo(t + (dir == .increment ? 1 : -1)) }
    }
}

extension View {
    /// Drag left / right to change the tempo, tap for Tap to Tempo (`TempoDrag`).
    func tempoDrag(_ session: Session, dragStart: Binding<Double?>, value: String) -> some View {
        modifier(TempoDrag(session: session, dragStart: dragStart, value: value))
    }
}


// MARK: - Tap to Tempo pop-up (tap the BPM in the display)

/// The tempo pop-up: the tempo large, a big Tap to Tempo pad (tap in time;
/// the average of the last eight gaps becomes the tempo, a 2 s pause starts a new count),
/// a 20…400 slider, −1 / −0.1 / +0.1 / +1 nudges, ½× / 2×, and a field to type a tempo. Every change is one
/// undo step and the engine follows at once. Flat palette surfaces, no glow.
struct TapTempoPanel: View {
    /// A two-finger trackpad / mouse scroll passing over never takes this drag (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @State private var entry = ""
    @State private var taps = 0
    @State private var padLit = false
    @State private var invalidEntry = false
    @FocusState private var entryFocused: Bool

    static let width: CGFloat = 340
    /// The pop-up drops DOWN from the BPM display: its arrow sits on the panel's top edge, so
    /// the panel opens below the LCD and stays on screen (with the arrow on the bottom edge it
    /// opened upward, off the top of the screen).
    static let arrowEdge: Edge = .top

    /// The tempo a slider position gives: whole BPM, clamped to 20…400.
    static func sliderTempo(_ v: Double) -> Double {
        min(max(v.rounded(), Session.tempoRange.lowerBound), Session.tempoRange.upperBound)
    }

    var body: some View {
        let t = session.project.tempo
        VStack(spacing: 12) {
            // The tempo, large.
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(t.rounded() == t ? String(format: "%.0f", t) : String(format: "%.1f", t))
                    .font(.system(size: 40, weight: .medium, design: .monospaced)).foregroundStyle(Hardware.lcdInk)
                    .lineLimit(1).fixedSize()
                Text("BPM").font(.system(size: 14, weight: .semibold)).foregroundStyle(Hardware.textSecondary)
            }
            .frame(maxWidth: .infinity, minHeight: 64)
            .background(RoundedRectangle(cornerRadius: 6).fill(Analog.navyGlass))
            .accessibilityElement(children: .combine)

            // The pad. Fires on touch-down so the tap lands where the finger hits, not on lift.
            VStack(spacing: 4) {
                Text("TAP TO TEMPO").font(.system(size: 20, weight: .heavy)).kerning(2)
                Text(tapHint).font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .opacity(0.75)
            }
            .foregroundStyle(padLit ? Hardware.accent : Hardware.accentInk)
            .frame(maxWidth: .infinity)
            .frame(height: 120)
            .background(RoundedRectangle(cornerRadius: 8).fill(padLit ? Hardware.accentInk : Hardware.accent))
            .contentShape(RoundedRectangle(cornerRadius: 8))
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { pressStep in guard pressGate.admit(pressStep.startLocation) else { return }; if !padLit { tap() } }
                .onEnded { pressStep in guard pressGate.end(pressStep.startLocation) else { return }; padLit = false })
            .accessibilityElement()
            .accessibilityLabel("Tap to Tempo")
            .accessibilityValue(tapHint)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { tap(); padLit = false }

            // The slider: 20…400 in whole BPM. The engine follows while it moves (no undo step
            // per notch); letting go is one undo step. Tap, slider and the typed value stay in step.
            HStack(spacing: 8) {
                Text("20").font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundStyle(Hardware.textSecondary)
                    .frame(width: 26, alignment: .leading)
                Slider(value: Binding(get: { t },
                                      set: { session.setTempoLive(TapTempoPanel.sliderTempo($0), commit: false, announce: false) }),
                       in: Session.tempoRange, step: 1,
                       onEditingChanged: { editing in
                           if !editing { session.setTempoLive(session.project.tempo, commit: true, announce: false) }
                       })
                    .tint(Hardware.accent)
                    .accessibilityLabel("Tempo slider")
                    .accessibilityValue(Session.tempoText(t))
                Text("400").font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundStyle(Hardware.textSecondary)
                    .frame(width: 30, alignment: .trailing)
            }
            .frame(height: 44)

            // Nudges.
            HStack(spacing: 6) {
                step("−1") { set(t - 1) }
                step("−0.1") { set(t - 0.1) }
                step("+0.1") { set(t + 0.1) }
                step("+1") { set(t + 1) }
            }
            HStack(spacing: 6) {
                step("½×") { set(t / 2) }
                step("2×") { set(t * 2) }
            }

            // Type a tempo.
            HStack(spacing: 6) {
                TextField("BPM", text: $entry)
                    .keyboardType(.decimalPad)
                    .font(.system(size: 15, design: .monospaced)).foregroundStyle(Hardware.textPrimary)
                    .padding(.horizontal, 10)
                    .frame(height: 44)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Hardware.glass))
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(invalidEntry ? Analog.recordRed : Color.clear, lineWidth: 1.5))
                    .focused($entryFocused)
                    .paletteFocusRing(entryFocused, corner: 5)
                    .onSubmit(applyEntry)
                    .onChange(of: entry) { _ in invalidEntry = false }
                    .accessibilityLabel("Type a tempo")
                HardwareKey(title: "SET", highlighted: true, width: 72, height: 44, tint: Hardware.accent, action: applyEntry)
            }
        }
        .padding(16)
        .frame(width: TapTempoPanel.width)
        .background(Hardware.popover.ignoresSafeArea())
        // Whatever moved the tempo (tap, slider, nudge, the display's drag, undo), the typed field
        // follows, unless you are typing in it right now.
        .onChange(of: session.project.tempo) { newTempo in
            if !entryFocused { entry = Self.entryText(newTempo) }
        }
        .onAppear { entry = Self.entryText(session.project.tempo); session.resetTapTempo() }
        .onDisappear { session.resetTapTempo() }
    }

    /// "TAP IN TIME", "TAP AGAIN…", then "8 TAPS".
    private var tapHint: String {
        switch taps {
        case 0: return "TAP IN TIME"
        case 1: return "TAP AGAIN…"
        default: return "\(taps) TAPS"
        }
    }

    private func tap() {
        padLit = true
        if session.tapTempo(announce: false) != nil { entry = Self.entryText(session.project.tempo) }
        taps = session.tapCount()
    }

    private func set(_ bpm: Double) {
        session.setTempo(bpm, announce: false)
        entry = Self.entryText(session.project.tempo)
    }

    private func applyEntry() {
        guard let v = Session.parseTempo(entry) else { invalidEntry = true; return }
        set(v)
        entryFocused = false
    }

    /// The field's text for a tempo: "120" or "97.3".
    static func entryText(_ t: Double) -> String {
        t.rounded() == t ? String(format: "%.0f", t) : String(format: "%.1f", t)
    }

    private func step(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 14, weight: .semibold, design: .monospaced)).foregroundStyle(Hardware.textPrimary)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(PaletteRaised(corner: 5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}


/// The control-bar display: the position normally; the changed value while one is changing.
struct ControlBarReadout<Position: View>: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var readout: ReadoutLive
    /// true: the value shows in a slot of its own beside the display (Precision Dark's HUD slot),
    /// so the position stays.
    var keepsPosition = false
    @ViewBuilder let position: () -> Position

    var body: some View {
        // The display keeps its size, so nothing in the bar moves; its contents hide and the
        // value shows alone in the middle, letter-spaced.
        let showing = readout.title != nil && !keepsPosition
        position()
            .opacity(showing ? 0 : 1)
            .allowsHitTesting(!showing)
            .overlay {
                if showing {
                    Text(readout.value)
                        .font(.system(size: 26, weight: .medium, design: .monospaced)).kerning(6)
                        .foregroundStyle(Hardware.lcdInk.shadow(.drop(color: Hardware.lcdInk.opacity(0.6), radius: 4)))
                        .lineLimit(1).minimumScaleFactor(0.5)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .transition(.opacity)
                        .accessibilityLabel("\(readout.title ?? "") \(readout.value)")
                }
            }
        .animation(.easeOut(duration: 0.15), value: readout.title)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - DSP load (top bar)

/// The audio thread's load at the current buffer ("DSP 2 %"), green / amber / red, and the
/// buffer size under it. Red, or a count of missed buffers, means clicks or static.
struct DSPLoadLamp: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let health: EngineHealth
    var body: some View {
        let pct = health.dspLoad * 100
        let color: Color = health.dspPeak >= 0.9 || pct >= 70 ? Analog.recordRed : pct >= 40 ? Analog.vocalAmber : Analog.midiGreen
        VStack(spacing: 2) {
            Text(String(format: pct < 10 ? "DSP %.1f%%" : "DSP %.0f%%", pct)).font(.system(size: 9, weight: .semibold, design: .monospaced)).foregroundStyle(color)
            Text(health.dspOverloads > 0 ? "\(health.bufferFrames) · \(health.dspOverloads)✕" : "\(health.bufferFrames) FR")
                .font(.system(size: ShellType.floor, weight: .semibold, design: .monospaced)).foregroundStyle(health.dspOverloads > 0 ? Analog.recordRed : Hardware.ink.opacity(0.6))
        }
        .frame(width: 62, height: 44)
        .accessibilityLabel("DSP load")
        .accessibilityValue(String(format: "%.1f percent at %d frames, %d missed buffers", pct, health.bufferFrames, health.dspOverloads))
    }
}

// MARK: - Menus both control bars share

/// The project name's menu (both themes): Save, Rename…, New, All Projects, Export Mix, Immersive, Undo / Redo.
struct ProjectMenuItems: View {
    @EnvironmentObject var session: Session
    @ObservedObject var history: UndoHistory
    @Binding var showOpen: Bool

    var body: some View {
        Button("Save") { session.save(); session.flash("SAVED") }
        Button("Rename…") { session.renamingProject = true }
        Button("New Project") { session.newProject() }
        Button("All Projects…") { session.save(); showOpen = true }
        // The guided tour (Model/Session+GetStarted.swift): picks up where it was left.
        Button("Get Started…") { session.startGetStarted(resume: true) }
        Divider()
        Button("Export Mix…") { session.bounceMix() }
        ImmersiveMenuItems()
        Divider()
        Button("Undo \(history.undoLabel)") { session.undo() }.disabled(!history.canUndo)
        Button("Redo \(history.redoLabel)") { session.redo() }.disabled(!history.canRedo)
    }
}

/// The count-in lengths (bars, then a Beats submenu), ticked at the project's choice.
struct CountInChoiceItems: View {
    @EnvironmentObject var session: Session

    var body: some View {
        ForEach(CountIn.barChoices, id: \.self) { c in choice(c) }
        Menu("Beats") {
            ForEach(CountIn.beatChoices, id: \.self) { c in choice(c) }
        }
    }

    private func choice(_ c: CountIn) -> some View {
        Button { session.setCountIn(c) } label: {
            if session.countIn == c { MenuCheckedLabel(c.label) } else { Text(c.label) }
        }
    }
}
