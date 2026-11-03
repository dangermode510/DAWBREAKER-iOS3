// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The shell bars from the analog handoff
//
// TOP: project name with a back chevron to ALL PROJECTS (title menu holds Save, New, Bounce,
// Import, Undo/Redo) · one transport (rewind, go to beginning, stop, play, record,
// fast-forward, cycle) · navy LCD glass (position, BPM, signature, key) · metronome · COUNT IN
// with its lamp · Settings gear.
// BOTTOM: exactly seven icon-only metal wells in three groups — Browser / Fader / Inspector,
// Editors / Plug-ins / Mixer, Play Surfaces. No labels, no Tracks button, no eighth icon.

struct TopBar: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Binding var showSettings: Bool
    @Binding var showOpen: Bool
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    @ObservedObject var history: UndoHistory
    @State private var showTempo = false
    @State private var tempoEntry = ""

    var body: some View {
        HStack(spacing: 10) {
            // Project name · ALL PROJECTS
            HStack(spacing: 10) {
                Button { session.save(); showOpen = true } label: {
                    Image(systemName: "chevron.left").font(.system(size: 22, weight: .semibold)).foregroundStyle(Hardware.textPrimary)
                        .frame(width: 34, height: 44)
                }.buttonStyle(.plain).accessibilityLabel("All Projects")
                Menu {
                    Button("Save") { session.save(); session.flash("SAVED") }
                    Button("New Project") { session.newProject() }
                    Button("All Projects…") { session.save(); showOpen = true }
                    Divider()
                    Button("Bounce Mix (WAV)") { session.bounceMix() }
                    Divider()
                    Button("Undo \(history.undoLabel)") { session.undo() }.disabled(!history.canUndo)
                    Button("Redo \(history.redoLabel)") { session.redo() }.disabled(!history.canRedo)
                } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 4) {
                            Text(session.project.name).font(.system(size: 18, weight: .bold)).foregroundStyle(Hardware.textPrimary).lineLimit(1)
                            if session.lastSaveError != nil { Circle().fill(Analog.recordRed).frame(width: 7, height: 7) }
                        }
                        Text("ALL PROJECTS").font(.system(size: 10, weight: .semibold)).kerning(2).foregroundStyle(Hardware.textSecondary)
                    }
                }
            }
            .padding(.horizontal, 10).frame(height: 54)
            .background(GraphitePanel())

            // Undo · Redo (user: "top bar needs undo and redo buttons"): the same history as
            // ⌘Z / ⇧⌘Z and the project menu; greyed out when there is nothing to undo or redo.
            HStack(spacing: 3) {
                historyKey("arrow.uturn.backward", enabled: history.canUndo, label: "Undo", detail: history.undoLabel) { session.undo() }
                historyKey("arrow.uturn.forward", enabled: history.canRedo, label: "Redo", detail: history.redoLabel) { session.redo() }
            }
            .padding(5).background(GraphitePanel(screws: false))

            // Transport
            HStack(spacing: 3) {
                key("backward.fill") { session.nudge(bars: -1) }
                key("backward.end.fill") { session.stop(); session.returnToStart() }
                key("stop.fill") { session.stop() }
                key("play.fill", lit: clock.transport.playing, tint: Analog.playGreen, alwaysTint: true) { session.togglePlay() }
                Button { session.recordButton() } label: {
                    ZStack {
                        TransportCap(lit: session.takeInProgress, tint: Analog.recordRed)
                        Circle().fill(Analog.recordRed).frame(width: 20, height: 20)
                            .shadow(color: session.isArmed ? Analog.recordRed : .clear, radius: 6)
                            .overlay(Circle().stroke(Color.black.opacity(0.35)))
                    }
                }.buttonStyle(.plain).accessibilityLabel(session.isArmed ? "Record, armed" : "Record")
                key("forward.fill") { session.nudge(bars: 1) }
                key("repeat", lit: session.project.transport.loopEnabled, tint: Analog.vocalAmber) { session.toggleLoop() }
            }
            .padding(5)
            .background(GraphitePanel(screws: false))

            // LCD. Logic: while a value changes (pan, volume, a send, any knob) the WHOLE display
            // shows just that value, centred, then the position, tempo, metre and key come back.
            ControlBarReadout(readout: session.readout) {
            HStack(spacing: 0) {
                Text(lcdPosition).font(.system(size: 26, weight: .medium, design: .monospaced)).foregroundStyle(Analog.lcdCyan)
                    .shadow(color: Analog.lcdCyan.opacity(0.6), radius: 4)
                    .padding(.horizontal, 12)
                divider
                // BPM: tap for the tempo panel (slider, TAP, ±, ½× / 2×, type a value).
                Button { tempoEntry = String(format: "%.1f", session.project.tempo); showTempo = true } label: {
                    Text(session.project.tempo.rounded() == session.project.tempo ? String(format: "%.0f BPM", session.project.tempo) : String(format: "%.1f BPM", session.project.tempo))
                        .font(.system(size: 17, weight: .medium, design: .monospaced)).foregroundStyle(Hardware.textPrimary)
                }.buttonStyle(.plain).padding(.horizontal, 10)
                .popover(isPresented: $showTempo, arrowEdge: .bottom) {
                    TopBarTempoPanel(entry: $tempoEntry).environmentObject(session).paletteScene()
                }
                divider
                Text("\(session.project.timeSignature.beatsPerBar)/\(session.project.timeSignature.beatUnit)").font(.system(size: 17, weight: .medium, design: .monospaced)).foregroundStyle(Hardware.textPrimary).padding(.horizontal, 10)
                divider
                Menu {
                    ForEach(0..<12, id: \.self) { root in
                        Menu(MusicalKey.noteNames[root]) {
                            ForEach(MusicScale.all) { sc in Button(sc.name) { session.setKey(root: root, scaleID: sc.id) } }
                        }
                    }
                } label: {
                    Text("\(session.project.key.rootName) \(session.project.key.minor ? "MIN" : "MAJ")").font(.system(size: 17, weight: .medium, design: .monospaced)).foregroundStyle(Hardware.textPrimary)
                }.padding(.horizontal, 10)
            }
            }
            .frame(height: 50)
            .background(RoundedRectangle(cornerRadius: 4).fill(Analog.navyGlass))   // recessed well: crisp, flat
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.black, lineWidth: 2))
            .padding(4).background(GraphitePanel(screws: false))

            // Metronome · COUNT IN
            HStack(spacing: 4) {
                Button { session.toggleMetronome() } label: {
                    ZStack {
                        TransportCap(lit: session.metronomeOn, tint: Analog.vocalAmber)
                        Image(systemName: "metronome").font(.system(size: 20)).foregroundStyle(session.metronomeOn ? .black : .white)
                    }
                }.buttonStyle(.plain).accessibilityLabel("Metronome")
                // COUNT IN: tap turns it on / off; hold (or right-click) picks 1, 2 or 4 bars.
                Menu {
                    Button { session.countInBars = 0 } label: {
                        if session.countInBars == 0 { Label("Off", systemImage: "checkmark") } else { Text("Off") }
                    }
                    ForEach(Session.countInChoices, id: \.self) { n in
                        Button { session.countInBars = n } label: {
                            if session.countInBars == n { Label("\(n) Bar\(n == 1 ? "" : "s")", systemImage: "checkmark") } else { Text("\(n) Bar\(n == 1 ? "" : "s")") }
                        }
                    }
                } label: {
                    VStack(spacing: 3) {
                        Text(session.countInBars > 1 ? "COUNT IN \(session.countInBars)" : "COUNT IN").font(.system(size: 9, weight: .semibold)).foregroundStyle(Hardware.textPrimary)
                        Circle().fill(session.countInOn ? Color(red: 1, green: 0.85, blue: 0.2) : Color(red: 0.25, green: 0.22, blue: 0.1))
                            .frame(width: 9, height: 9).shadow(color: session.countInOn ? .yellow : .clear, radius: 4)
                    }.frame(width: 74, height: 44)
                } primaryAction: { session.countInOn.toggle() }
                .accessibilityLabel("Count in")
                .accessibilityValue(session.countInOn ? "\(session.countInBars) bars" : "Off")
                // Musical typing (⌘T): letters play notes on the selected track; off = shortcuts.
                Button { session.editorTypingOn.toggle() } label: {
                    VStack(spacing: 3) {
                        Text("TYPING").font(.system(size: 9, weight: .semibold)).foregroundStyle(Hardware.textPrimary)
                        Circle().fill(session.editorTypingOn ? Analog.midiGreen : Color(red: 0.1, green: 0.22, blue: 0.12))
                            .frame(width: 9, height: 9).shadow(color: session.editorTypingOn ? .green : .clear, radius: 4)
                    }.frame(width: 56, height: 44)
                }.buttonStyle(.plain).accessibilityLabel("Musical typing").accessibilityValue(session.editorTypingOn ? "On" : "Off")
                DSPLoadLamp(health: clock.health)
            }
            .padding(5).background(GraphitePanel(screws: false))

            // A solo anywhere silences every other track; say so loudly, tap to clear all solos.
            if session.project.allChannels.contains(where: { $0.solo }) {
                Button { session.clearAllSolos() } label: {
                    VStack(spacing: 2) {
                        Text("SOLO").font(.system(size: 11, weight: .heavy)).foregroundStyle(.black)
                        Text("TAP TO CLEAR").font(.system(size: 6, weight: .bold)).foregroundStyle(.black.opacity(0.7))
                    }
                    .frame(width: 74, height: 40)
                    .background(RoundedRectangle(cornerRadius: 3).fill(Analog.vocalAmber))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Solo is on. Clear all solos")
            }

            Spacer(minLength: 0)

            Button { showSettings = true } label: {
                Image(systemName: "gearshape.fill").font(.system(size: 22)).foregroundStyle(Hardware.textPrimary).frame(width: 48, height: 48)
            }.buttonStyle(.plain).accessibilityLabel("Settings")
                .padding(.trailing, 8)
        }
        .padding(.horizontal, 6)
        .frame(height: 66)
        .background(Hardware.panel)

    }

    /// BAR:BEAT:TICK, zero-padded like the approved LCD (009:01:000).
    private var lcdPosition: String {
        let t = clock.transport
        let beats = t.positionBeats
        let bpb = Double(max(t.beatsPerBar, 1))
        let bar = Int(floor(beats / bpb)) + 1
        let beat = Int(floor(beats.truncatingRemainder(dividingBy: bpb))) + 1
        let tick = Int((beats - floor(beats)) * 960)
        return String(format: "%03d:%02d:%03d", bar, max(1, beat), max(0, tick))
    }

    private var divider: some View { Rectangle().fill(Color.white.opacity(0.18)).frame(width: 1, height: 28) }

    private func historyKey(_ icon: String, enabled: Bool, label: String, detail: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack {
                TransportCap(lit: false, tint: Analog.vocalAmber)
                Image(systemName: icon).font(.system(size: 19, weight: .bold))
                    .foregroundStyle(enabled ? Hardware.textPrimary : Hardware.textDisabled)
                    .shadow(color: .black.opacity(0.5), radius: 1, y: 1)
            }
            .frame(width: 52, height: 44)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(detail.isEmpty ? label : "\(label) \(detail)")
    }

    private func key(_ icon: String, lit: Bool = false, tint: Color = Analog.vocalAmber, alwaysTint: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack {
                TransportCap(lit: lit || alwaysTint, tint: tint, dimmed: alwaysTint && !lit)
                Image(systemName: icon).font(.system(size: 21, weight: .bold)).foregroundStyle(lit || alwaysTint ? .white : .white)
                    .shadow(color: .black.opacity(0.5), radius: 1, y: 1)
            }
        }
        .buttonStyle(.plain)
    }
}

/// A transport key cap: raised graphite, or lit in its colour.
struct TransportCap: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let lit: Bool
    let tint: Color
    var dimmed = false
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4)
                .fill(LinearGradient(colors: lit ? [tint.lighter(0.15), tint.darker(dimmed ? 0.45 : 0.15)] : [paletteWatch.controlTop, paletteWatch.controlBottom],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .opacity(dimmed ? 0.75 : 1)
            RoundedRectangle(cornerRadius: 4).strokeBorder(LinearGradient(colors: [paletteWatch.highlight, .black.opacity(0.7)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
            if lit && !dimmed { RoundedRectangle(cornerRadius: 4).fill(tint.opacity(0.35)).blur(radius: 6) }
        }
        .frame(width: 52, height: 46)
        .shadow(color: .black.opacity(0.6), radius: 1.5, x: 1, y: 1.5)
    }
}

/// Bottom view control bar: seven wells, three groups.
struct ViewBar: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session

    var body: some View {
        ZStack {
            HStack(spacing: 10) {
                well("folder", lit: session.browserVisible, name: "Browser") { session.toggleBrowser() }
                well("slider.vertical.3", lit: session.faderDockOpen, name: "Fader", custom: AnyView(SingleSliderGlyph())) { session.faderDockOpen.toggle() }
                well("slider.horizontal.2.square", lit: session.inspectorVisible, name: "Inspector", custom: AnyView(TwoSliderGlyph())) { session.toggleInspector() }
                Spacer()
                well("pianokeys", lit: session.playSurfaceOpen, name: "Play Surfaces") { session.togglePlaySurface() }
            }
            HStack(spacing: 10) {
                well("pencil", lit: session.editorOpen, name: "Editors") { session.toggleEditor() }
                well("powerplug", lit: session.pluginAreaOpen, name: "Plug-ins") { session.togglePluginArea() }
                well("slider.vertical.3", lit: session.mixerPaneOpen, name: "Mixer") { session.toggleMixerPane() }
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 70)
        .background(GraphitePanel())
    }

    private func well(_ icon: String, lit: Bool, name: String, custom: AnyView? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack {
                MetalWell(icon: custom == nil ? icon : "", lit: lit, size: 64)
                if let custom { custom.foregroundStyle(lit ? Hardware.accentInk : Hardware.textPrimary) }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityValue(lit ? "Shown" : "Hidden")
        .accessibilityAddTraits(lit ? .isSelected : [])
        .contextMenu { Text(name) }
    }
}

/// The handoff's Fader icon: one vertical slider.
private struct SingleSliderGlyph: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    var body: some View {
        ZStack {
            Rectangle().frame(width: 2.5, height: 26)
            RoundedRectangle(cornerRadius: 1.5).frame(width: 12, height: 7).offset(y: 2)
        }
    }
}

/// The handoff's Inspector icon: two horizontal sliders.
private struct TwoSliderGlyph: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    var body: some View {
        VStack(spacing: 7) {
            ZStack { Rectangle().frame(width: 28, height: 2.5); RoundedRectangle(cornerRadius: 1.5).frame(width: 7, height: 10).offset(x: 6) }
            ZStack { Rectangle().frame(width: 28, height: 2.5); RoundedRectangle(cornerRadius: 1.5).frame(width: 7, height: 10).offset(x: -6) }
        }
    }
}


// MARK: - Tempo panel (from the BPM readout)

struct TopBarTempoPanel: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Binding var entry: String
    @EnvironmentObject var session: Session
    @State private var dragging = false
    @State private var tapFlash = false
    @FocusState private var entryFocused: Bool

    var body: some View {
        let t = session.project.tempo
        VStack(spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(String(format: "%.1f", t)).font(.system(size: 44, weight: .medium, design: .monospaced)).foregroundStyle(Analog.lcdCyan)
                    .shadow(color: Analog.lcdCyan.opacity(0.6), radius: 4)
                Text("BPM").font(.system(size: 14, weight: .semibold)).foregroundStyle(Hardware.textSecondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 6).fill(Hardware.glass))

            // Slider: the engine follows while it moves; one undo step when it lets go.
            HStack(spacing: 8) {
                Text("20").font(.system(size: 10, design: .monospaced)).foregroundStyle(Hardware.textSecondary)
                Slider(value: Binding(get: { t }, set: { session.setTempoLive($0, commit: false) }),
                       in: Session.tempoRange, step: 0.5,
                       onEditingChanged: { editing in if !editing { session.setTempoLive(session.project.tempo, commit: true) } })
                    .tint(Hardware.accent)
                Text("400").font(.system(size: 10, design: .monospaced)).foregroundStyle(Hardware.textSecondary)
            }

            HStack(spacing: 8) {
                step("−1") { session.setTempo(t - 1) }
                step("−0.1") { session.setTempo(t - 0.1) }
                step("+0.1") { session.setTempo(t + 0.1) }
                step("+1") { session.setTempo(t + 1) }
                step("½×") { session.setTempo(t / 2) }
                step("2×") { session.setTempo(t * 2) }
            }

            // TAP: tap in time; the average of your last taps becomes the tempo.
            Button {
                session.tapTempo()
                entry = String(format: "%.1f", session.project.tempo)
                tapFlash = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { tapFlash = false }
            } label: {
                Text("TAP").font(.system(size: 22, weight: .heavy)).kerning(3)
                    .foregroundStyle(Hardware.accentInk)
                    .frame(maxWidth: .infinity, minHeight: 64)
                    .background(RoundedRectangle(cornerRadius: 8).fill(tapFlash ? Color.white : Hardware.accent))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Tap tempo")

            HStack(spacing: 8) {
                TextField("BPM", text: $entry).keyboardType(.decimalPad)
                    .font(.system(size: 15, design: .monospaced)).padding(8)
                    .foregroundStyle(Hardware.textPrimary)
                    .frame(minHeight: 44)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Hardware.glass))
                    .focused($entryFocused)
                    .paletteFocusRing(entryFocused, corner: 5)
                    .onSubmit { if let v = Double(entry) { session.setTempo(v) } }
                HardwareKey(title: "SET", highlighted: true, height: 44, tint: Hardware.accent) { if let v = Double(entry) { session.setTempo(v) } }
            }
        }
        .padding(18)
        .frame(width: 380)
        .background(Hardware.popover.ignoresSafeArea())
    }

    private func step(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 13, weight: .semibold, design: .monospaced)).foregroundStyle(Hardware.textPrimary)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(PaletteRaised(corner: 5))
        }
        .buttonStyle(.plain)
    }
}


/// The control-bar display: the position normally; the changed value while one is changing.
struct ControlBarReadout<Position: View>: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var readout: ReadoutLive
    @ViewBuilder let position: () -> Position

    var body: some View {
        // The display keeps its size, so nothing in the bar moves; its contents hide and the
        // value shows alone in the middle, letter-spaced like Logic's.
        let showing = readout.title != nil
        position()
            .opacity(showing ? 0 : 1)
            .allowsHitTesting(!showing)
            .overlay {
                if showing {
                    Text(readout.value)
                        .font(.system(size: 26, weight: .medium, design: .monospaced)).kerning(6)
                        .foregroundStyle(Analog.lcdCyan).shadow(color: Analog.lcdCyan.opacity(0.6), radius: 4)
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
                .font(.system(size: 8, weight: .semibold, design: .monospaced)).foregroundStyle(health.dspOverloads > 0 ? Analog.recordRed : Color.white.opacity(0.6))
        }
        .frame(width: 70, height: 44)
        .accessibilityLabel("DSP load")
        .accessibilityValue(String(format: "%.1f percent at %d frames, %d missed buffers", pct, health.bufferFrames, health.dspOverloads))
    }
}
