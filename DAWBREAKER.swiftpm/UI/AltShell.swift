// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The Alternate theme's shell (UI/ShellTheme.swift)
//
// TOP     // DAWBREAKER · ‹ project (tap: Projects; hold: Save, New, Bounce, Undo, Redo) ·
//         to start, stop, play, record, cycle · position BAR.BEAT.SIXTEENTH · BPM (drag; tap
//         for Tap to Tempo) · metre · key · undo, redo · metronome (hold: count-in) ·
//         automation · Settings.
// BOTTOM  Fader · Browser · Inspector on the left, Editors · Plug-ins · Mixer in the middle,
//         Play Surfaces on the right: the same seven views as the Classic rail, as flat keys.
//
// Everything here is flat: one fill and one hairline per key, rounded 8 pt, palette roles
// only. Fixed colours are the ones the design rules fix (play green, record red, the orange
// mark, meter thresholds).

enum AltShell {
    /// The // mark in front of the wordmark (the brand's fixed orange).
    static let brandOrange = Color(red: 1.0, green: 0.36, blue: 0.13)
    /// Play key fill (fixed, like Record red).
    static let playGreen = Color(red: 0.22, green: 0.82, blue: 0.36)
    /// Meter segments: mint to -6, amber to 0, red above (fixed thresholds).
    static let meterMint = Color(red: 0.36, green: 0.89, blue: 0.62)
    static let meterAmber = Color(red: 0.98, green: 0.68, blue: 0.20)
    static let meterRed = Color(red: 0.96, green: 0.27, blue: 0.22)
    /// The VU needle.
    static let needle = Color(red: 1.0, green: 0.42, blue: 0.18)
    /// The send sliders' fill.
    static let sendGreen = Color(red: 0.30, green: 0.86, blue: 0.42)

    static let corner: CGFloat = 8

    /// "F Minor", "C Major", "D Dorian": the project key the way the mockups read it.
    static func keyName(_ k: MusicalKey) -> String {
        let scale = k.scale
        let name: String
        switch scale.id {
        case "minor": name = "Minor"
        case "major": name = "Major"
        default: name = scale.name
        }
        return "\(k.rootName) \(name)"
    }

    /// The colour of segment `i` (0 = bottom) of a meter with `count` segments.
    static func meterColor(segment i: Int, of count: Int) -> Color {
        let t = Double(i + 1) / Double(max(count, 1))
        if t > 0.92 { return meterRed }
        if t > 0.72 { return meterAmber }
        return meterMint
    }

    static func meterColor(decibels: Double) -> Color {
        if decibels > 0 { return meterRed }
        if decibels > -6.5 { return meterAmber }
        return meterMint
    }
}

/// The segmented meter's printed scale: +6 at the top, -60 at the bottom, every label the same
/// distance apart (the mockup's ladder), levels in between interpolated linearly in dB.
enum AltMeterScale {
    static let marks: [Double] = [6, 3, 0, -3, -6, -12, -18, -24, -30, -36, -42, -48, -60]

    /// 0 (bottom, -60 and below) … 1 (top, +6 and above).
    static func fraction(_ dB: Double) -> Double {
        guard dB.isFinite else { return 0 }
        if dB >= marks[0] { return 1 }
        if dB <= marks[marks.count - 1] { return 0 }
        let step = 1.0 / Double(marks.count - 1)
        for i in 0..<(marks.count - 1) {
            let hi = marks[i], lo = marks[i + 1]
            if dB <= hi && dB >= lo {
                let t = (dB - lo) / (hi - lo)
                return 1 - Double(i + 1) * step + t * step
            }
        }
        return 0
    }
}

extension ShellTopBarLCD {
    /// BAR.BEAT.SIXTEENTH, the bar zero-padded (005.1.1), like the Alternate mockups.
    static func altPosition(beats: Double, beatsPerBar: Int) -> String {
        let b = max(0, beats.isFinite ? beats : 0)
        let bpb = Double(max(beatsPerBar, 1))
        let bar = Int(floor(b / bpb)) + 1
        let inBar = b - floor(b / bpb) * bpb
        let beat = Int(floor(inBar)) + 1
        let sixteenth = min(4, Int(floor((inBar - floor(inBar)) * 4 + 1e-9)) + 1)
        return String(format: "%03d.%d.%d", bar, beat, sixteenth)
    }
}

// MARK: - Shared pieces

/// A flat rounded key face: the control fill, or lit in `tint` (the accent by default).
struct AltKeyFace<Label: View>: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    var lit = false
    var tint: Color? = nil
    var width: CGFloat? = nil
    var height: CGFloat = 40
    var corner: CGFloat = AltShell.corner
    /// Lit keys in a fixed colour (play, record) keep white glyphs; accent keys use the ink.
    var whiteInk = false
    let label: Label

    init(lit: Bool = false, tint: Color? = nil, width: CGFloat? = nil, height: CGFloat = 40, corner: CGFloat = AltShell.corner,
         whiteInk: Bool = false, @ViewBuilder label: () -> Label) {
        self.lit = lit; self.tint = tint; self.width = width; self.height = height; self.corner = corner
        self.whiteInk = whiteInk; self.label = label()
    }

    var body: some View {
        let fill = lit ? (tint ?? paletteWatch.accent) : paletteWatch.control
        label
            .foregroundStyle(lit ? (whiteInk ? Color.white : paletteWatch.accentInk) : paletteWatch.textPrimary)
            .padding(.horizontal, width == nil ? 14 : 0)
            .frame(width: width, height: height)
            .background(RoundedRectangle(cornerRadius: corner, style: .continuous).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: corner, style: .continuous).strokeBorder(paletteWatch.divider, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
    }
}

/// An SF Symbol key.
struct AltIconKey: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let icon: String
    var lit = false
    var tint: Color? = nil
    var width: CGFloat = 44
    var height: CGFloat = 40
    var iconSize: CGFloat = 17
    var whiteInk = false
    var name: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            AltKeyFace(lit: lit, tint: tint, width: width, height: height, whiteInk: whiteInk) {
                Image(systemName: icon).font(.system(size: iconSize, weight: .semibold))
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(lit ? [.isButton, .isSelected] : .isButton)
    }
}

/// Segmented tabs: the picked one filled with the accent (Mixer's Tracks / Returns …).
struct AltSegmented: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let options: [String]
    let selected: String
    var segmentWidth: CGFloat = 128
    var height: CGFloat = 40
    let pick: (String) -> Void

    var body: some View {
        HStack(spacing: 4) {
            ForEach(options, id: \.self) { o in
                let on = o == selected
                Button { pick(o) } label: {
                    Text(o).font(.system(size: 16, weight: .medium)).lineLimit(1).minimumScaleFactor(0.75)
                        .foregroundStyle(on ? Color.white : paletteWatch.textPrimary)
                        .frame(width: segmentWidth, height: height)
                        .background(RoundedRectangle(cornerRadius: AltShell.corner, style: .continuous).fill(on ? paletteWatch.accent : paletteWatch.control))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
            }
        }
    }
}

/// A dropdown's face: the value and a chevron on the control fill ("1/16 ⌄", "F Minor ⌄").
struct AltDropdownFace: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let text: String
    var width: CGFloat = 150
    var height: CGFloat = 40

    var body: some View {
        HStack(spacing: 8) {
            Text(text).font(.system(size: 16, weight: .medium)).foregroundStyle(paletteWatch.textPrimary).lineLimit(1).minimumScaleFactor(0.7)
            Spacer(minLength: 4)
            Image(systemName: "chevron.down").font(.system(size: 13, weight: .semibold)).foregroundStyle(paletteWatch.textPrimary)
        }
        .padding(.horizontal, 14)
        .frame(width: width, height: height)
        .background(RoundedRectangle(cornerRadius: AltShell.corner, style: .continuous).fill(paletteWatch.control))
        .overlay(RoundedRectangle(cornerRadius: AltShell.corner, style: .continuous).strokeBorder(paletteWatch.divider, lineWidth: 1))
        .contentShape(Rectangle())
    }
}

/// A window title in the Alternate theme ("Tracks", "Mixer", "Piano Roll").
struct AltWindowTitle: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let title: String
    var icon: String? = nil
    var body: some View {
        HStack(spacing: 10) {
            if let icon { Image(systemName: icon).font(.system(size: 20, weight: .medium)) }
            Text(title).font(.system(size: 26, weight: .bold)).lineLimit(1).fixedSize()
        }
        .foregroundStyle(paletteWatch.textPrimary)
        .accessibilityAddTraits(.isHeader)
    }
}

/// The thin vertical rule between groups.
struct AltRule: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    var height: CGFloat = 34
    var body: some View { Rectangle().fill(paletteWatch.textSecondary.opacity(0.35)).frame(width: 1, height: height) }
}

/// A track's icon: its Change Icon pick, else the kind's glyph (shared by the headers and strips).
enum AltTrackIcon {
    static func name(_ t: Track) -> String {
        if let i = t.icon { return i }
        switch t.stackKind {
        case .folder: return "folder"
        case .summing: return "sum"
        default: break
        }
        switch t.kind {
        case .midi: return "pianokeys"
        case .audio: return "waveform"
        case .bus: return "arrow.triangle.branch"
        case .master: return "speaker.wave.2"
        }
    }
}

// MARK: - Top bar

struct AltTopBar: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Binding var showSettings: Bool
    @Binding var showOpen: Bool
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    @ObservedObject var history: UndoHistory

    /// Every key of the Classic top bar is here too (Tyrone, 2026-11-04): « and » (a bar back /
    /// on), the song time, musical typing and the DSP load. Narrower windows drop the wordmark and
    /// the song time first; narrower still, the bar scrolls sideways.
    var body: some View {
        ViewThatFits(in: .horizontal) {
            bar(compact: false)
            bar(compact: true)
            ScrollView(.horizontal, showsIndicators: false) { bar(compact: true) }
        }
        .frame(height: 62)
        .background(paletteWatch.canvas)
        .overlay(alignment: .bottom) { Rectangle().fill(paletteWatch.divider).frame(height: 1) }
    }

    private func bar(compact: Bool) -> some View {
        HStack(spacing: compact ? 6 : 10) {
            if !compact {
                AltWordmark()
                AltRule()
            }
            projectButton
            AltRule()
            transport(compact: compact)
            AltRule()
            // The position; while a value changes (pan, volume, a knob) it shows that value.
            ControlBarReadout(readout: session.readout) {
                TransportReader(clock.position) { t in
                    Text(ShellTopBarLCD.altPosition(beats: t.positionBeats, beatsPerBar: t.beatsPerBar))
                        .font(.system(size: 28, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(paletteWatch.textPrimary)
                        .lineLimit(1).fixedSize()
                        .frame(minWidth: 118)
                }
            }
            .fixedSize()
            .layoutPriority(2)
            if !compact {
                TransportReader(clock.position) { t in
                    Text(ShellTopBarLCD.time(seconds: t.positionSeconds))
                        .font(.system(size: 16, weight: .medium).monospacedDigit()).foregroundStyle(paletteWatch.textSecondary)
                        .lineLimit(1).fixedSize()
                        .accessibilityLabel("Song time")
                }
            }
            AltRule()
            AltTempoReadout()
            AltRule()
            Text("\(session.project.timeSignature.beatsPerBar)/\(session.project.timeSignature.beatUnit)")
                .font(.system(size: 17, weight: .medium)).foregroundStyle(paletteWatch.textPrimary).fixedSize()
                .accessibilityLabel("Time signature")
            AltRule()
            AltKeyMenu(face: false)
            if session.project.allChannels.contains(where: { $0.solo }) {
                Button { session.clearAllSolos() } label: {
                    AltKeyFace(lit: true, tint: AltShell.meterAmber, height: 34) {
                        Text("SOLO").font(.system(size: 12, weight: .heavy))
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Solo is on. Clear all solos")
            }
            Spacer(minLength: 4)
            HStack(spacing: 6) {
                AltIconKey(icon: "arrow.uturn.backward", width: 40, name: history.canUndo ? "Undo \(history.undoLabel)" : "Undo") { session.undo() }
                    .disabled(!history.canUndo).opacity(history.canUndo ? 1 : 0.45)
                AltIconKey(icon: "arrow.uturn.forward", width: 40, name: history.canRedo ? "Redo \(history.redoLabel)" : "Redo") { session.redo() }
                    .disabled(!history.canRedo).opacity(history.canRedo ? 1 : 0.45)
                metronome
                AltIconKey(icon: "keyboard", lit: session.editorTypingOn, width: 44, name: "Musical typing") { session.editorTypingOn.toggle() }
                    .accessibilityValue(session.editorTypingOn ? "On" : "Off")
                AltIconKey(icon: "point.topleft.down.to.point.bottomright.curvepath", lit: session.automationView, width: 44, name: "Automation") {
                    session.automationView.toggle()
                }
                HealthReader(clock.engineHealth) { h in DSPLoadLamp(health: h) }
                AltIconKey(icon: "gearshape", width: 44, iconSize: 19, name: "Settings") { showSettings = true }
            }
        }
        .padding(.horizontal, compact ? 8 : 12)
        .frame(height: 62)
    }

    /// ‹ Project name: tap for Projects; hold for the project menu.
    private var projectButton: some View {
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
            HStack(spacing: 8) {
                Image(systemName: "chevron.left").font(.system(size: 18, weight: .semibold))
                Text(session.project.name).font(.system(size: 18, weight: .medium)).lineLimit(1)
                if session.lastSaveError != nil { Circle().fill(Analog.recordRed).frame(width: 7, height: 7) }
            }
            .foregroundStyle(paletteWatch.textPrimary)
            .frame(maxWidth: 190, alignment: .leading)
            .frame(height: 44)
            .contentShape(Rectangle())
        } primaryAction: { session.save(); showOpen = true }
        .layoutPriority(-1)
        .accessibilityLabel("\(session.project.name). All Projects")
    }

    private func transport(compact: Bool) -> some View {
        HStack(spacing: compact ? 4 : 6) {
            AltIconKey(icon: "backward.fill", width: compact ? 40 : 44, name: "Back one bar") { session.nudge(bars: -1) }
            AltIconKey(icon: "backward.end.fill", width: 48, name: "Go to beginning") { session.stop(); session.returnToStart() }
            AltIconKey(icon: "stop.fill", width: 48, name: "Stop") { session.stop() }
            // Play is always green; while playing it is the lit green, stopped a step darker.
            PlayStateReader(clock.state) { st in
                Button { session.togglePlay() } label: {
                    AltKeyFace(lit: true, tint: st.playing ? AltShell.playGreen : AltShell.playGreen.darker(0.12), width: 52, height: 40, whiteInk: true) {
                        Image(systemName: "play.fill").font(.system(size: 19, weight: .bold)).foregroundStyle(Color.black.opacity(0.85))
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(st.playing ? "Pause" : "Play")
            }
            Button { session.recordButton() } label: {
                AltKeyFace(lit: session.takeInProgress, tint: Analog.recordRed.opacity(0.35), width: 48, height: 40, whiteInk: true) {
                    Circle().fill(Analog.recordRed).frame(width: 16, height: 16)
                        .overlay(Circle().strokeBorder(Color.white.opacity(session.isArmed ? 0.9 : 0), lineWidth: 2))
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(session.isArmed ? "Record, armed" : "Record")
            .dawContextMenu { Button("Capture as Recording (Shift-R)") { session.captureRecording() } }
            AltIconKey(icon: "forward.fill", width: compact ? 40 : 44, name: "Forward one bar") { session.nudge(bars: 1) }
            AltIconKey(icon: "repeat", lit: session.project.transport.loopEnabled, width: 48, name: "Cycle") { session.toggleLoop() }
        }
    }

    /// Metronome: tap toggles; hold picks the count-in (the same list as Settings).
    private var metronome: some View {
        Menu {
            Button { session.setCountIn(.none) } label: {
                if session.countIn.isNone { MenuCheckedLabel("Count-in: None") } else { Text("Count-in: None") }
            }
            ForEach(CountIn.barChoices, id: \.self) { c in
                Button { session.setCountIn(c) } label: {
                    if session.countIn == c { MenuCheckedLabel("Count-in: \(c.label)") } else { Text("Count-in: \(c.label)") }
                }
            }
            Menu("Count-in Beats") {
                ForEach(CountIn.beatChoices, id: \.self) { c in
                    Button { session.setCountIn(c) } label: {
                        if session.countIn == c { MenuCheckedLabel(c.label) } else { Text(c.label) }
                    }
                }
            }
        } label: {
            AltKeyFace(lit: session.metronomeOn, width: 44, height: 40) {
                Image(systemName: "metronome").font(.system(size: 18, weight: .semibold))
            }
        } primaryAction: { session.toggleMetronome() }
        .accessibilityLabel("Metronome")
        .accessibilityValue(session.metronomeOn ? "On" : "Off")
    }
}

/// // DAWBREAKER: the orange double slash and the wordmark.
struct AltWordmark: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    var size: CGFloat = 24
    var body: some View {
        HStack(spacing: 8) {
            Text("//").font(.system(size: size, weight: .black)).italic().foregroundStyle(AltShell.brandOrange)
            Text("DAWBREAKER").font(.system(size: size, weight: .heavy)).foregroundStyle(paletteWatch.textPrimary)
                .lineLimit(1).fixedSize()
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("DAWBREAKER")
    }
}

/// The key menu: every root, each with every scale. `face` draws it as a dropdown key.
struct AltKeyMenu: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    var face = true
    var width: CGFloat = 160

    var body: some View {
        let key = session.project.key
        Menu {
            ForEach(0..<12, id: \.self) { root in
                Menu(MusicalKey.noteNames[root]) {
                    ForEach(MusicScale.all) { sc in
                        Button { session.setKey(root: root, scaleID: sc.id) } label: {
                            if key.root == root && key.scale.id == sc.id { MenuCheckedLabel(sc.name) } else { Text(sc.name) }
                        }
                    }
                }
            }
        } label: {
            if face {
                AltDropdownFace(text: AltShell.keyName(key), width: width)
            } else {
                Text(AltShell.keyName(key)).font(.system(size: 17, weight: .medium)).foregroundStyle(paletteWatch.textPrimary)
                    .lineLimit(1).fixedSize()
                    .frame(height: 44).contentShape(Rectangle())
            }
        }
        .accessibilityLabel("Key")
        .accessibilityValue(AltShell.keyName(key))
    }
}

/// "92 BPM": drag left / right to change it (2 pt per BPM, like the Classic slider); tap for
/// the Tap to Tempo pop-up. Letting go is one undo step.
struct AltTempoReadout: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @State private var dragStart: Double? = nil
    @State private var showTapTempo = false

    var body: some View {
        let t = session.project.tempo
        Text("\(Session.tempoText(t)) BPM")
            .font(.system(size: 17, weight: .medium).monospacedDigit())
            .foregroundStyle(dragStart == nil ? paletteWatch.textPrimary : paletteWatch.accent)
            .lineLimit(1).fixedSize()
            .frame(height: 44)
            .padding(.horizontal, 4)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { g in
                    if dragStart == nil {
                        guard abs(g.translation.width) >= TempoSlider.tapSlop || abs(g.translation.height) >= TempoSlider.tapSlop else { return }
                        dragStart = t
                    }
                    guard let start = dragStart else { return }
                    let next = TempoSlider.tempo(start: start, dx: Double(g.translation.width))
                    if next != session.project.tempo { session.setTempoLive(next, commit: false, announce: false) }
                }
                .onEnded { _ in
                    if dragStart == nil { showTapTempo = true; return }
                    dragStart = nil
                    session.setTempoLive(session.project.tempo, commit: true, announce: false)
                })
            .popover(isPresented: $showTapTempo, arrowEdge: .bottom) {
                TapTempoPanel().environmentObject(session).paletteScene()
            }
            .accessibilityElement()
            .accessibilityLabel("Tempo")
            .accessibilityValue("\(Session.tempoText(t)) BPM")
            .accessibilityHint("Drag to change. Double-tap for Tap to Tempo.")
            .accessibilityAction { showTapTempo = true }
            .accessibilityAdjustableAction { dir in session.setTempo(t + (dir == .increment ? 1 : -1)) }
    }
}

// MARK: - Bottom bar

struct AltViewBar: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    static let height: CGFloat = 56
    /// Library · Inspector · Fader keys sit shoulder to shoulder at the left, as in Logic.
    static let pairKeyWidth: CGFloat = 56
    static let pairGap: CGFloat = 2

    var body: some View {
        ZStack {
            HStack(spacing: 8) {
                // Logic Pro for iPad's order: Library and Inspector first, side by side (they are
                // the two pages of one slot), then the channel strip (Fader).
                HStack(spacing: AltViewBar.pairGap) {
                    key("folder", lit: session.browserVisible, name: "Library", tile: false, width: AltViewBar.pairKeyWidth) { session.toggleBrowser() }
                    key("info.circle", lit: session.inspectorVisible, name: "Inspector", tile: false, width: AltViewBar.pairKeyWidth) { session.toggleInspector() }
                    key("slider.vertical.3", lit: session.faderDockOpen, name: "Fader", tile: false, width: AltViewBar.pairKeyWidth) { session.faderDockOpen.toggle() }
                }
                Spacer()
                key("square.grid.2x2", lit: session.editorOpen, name: "Editors", tile: false) { session.toggleEditor() }
            }
            HStack(spacing: 10) {
                key("pianokeys", lit: session.playSurfaceOpen, name: "Play Surfaces", tile: true) { session.togglePlaySurface() }
                key("powerplug", lit: session.pluginAreaOpen, name: "Plug-ins", tile: true) { session.togglePluginArea() }
                key("slider.vertical.3", lit: session.mixerPaneOpen, name: "Mixer", tile: true) { session.toggleMixerPane() }
            }
        }
        .padding(.horizontal, 16)
        .frame(height: AltViewBar.height)
        .background(paletteWatch.panel)
        .overlay(alignment: .top) { Rectangle().fill(paletteWatch.divider).frame(height: 1) }
    }

    /// Side keys are bare glyphs that get a tile when lit; the middle three always sit on tiles.
    private func key(_ icon: String, lit: Bool, name: String, tile: Bool, width: CGFloat? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 22, weight: .regular))
                .foregroundStyle(lit ? paletteWatch.accent : paletteWatch.textPrimary)
                .frame(width: width ?? (tile ? 104 : 84), height: 46)
                .background(RoundedRectangle(cornerRadius: AltShell.corner, style: .continuous)
                    .fill(tile || lit ? paletteWatch.control : Color.clear))
                .overlay(RoundedRectangle(cornerRadius: AltShell.corner, style: .continuous)
                    .strokeBorder(tile || lit ? paletteWatch.divider : Color.clear, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityValue(lit ? "Shown" : "Hidden")
        .accessibilityAddTraits(lit ? .isSelected : [])
        .dawContextMenu { Text(name) }
    }
}

// MARK: - Faders, sliders and meters

/// A long fader: a recessed slot and a rounded cap with one white index line. Uses the same
/// travel law as every fader in the app (`LongFader.position`), drag to move, double-tap 0 dB.
struct AltFader: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Binding var decibels: Double
    var onBegin: () -> Void = {}
    var onEnd: () -> Void = {}
    var name = "Fader"
    static let capHeight: CGFloat = 52
    static let capWidth: CGFloat = 52
    @State private var dragStart: Double? = nil

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let travel = max(1, h - AltFader.capHeight)
            let pos = CGFloat(LongFader.position(forDecibels: decibels))
            ZStack(alignment: .top) {
                Capsule().fill(paletteWatch.well)
                    .frame(width: 6)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity)
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(paletteWatch.control)
                    .overlay(Capsule().fill(paletteWatch.textPrimary).frame(width: AltFader.capWidth * 0.56, height: 3))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(paletteWatch.divider, lineWidth: 1))
                    .frame(width: AltFader.capWidth, height: AltFader.capHeight)
                    .offset(y: travel * (1 - pos))
            }
            .frame(width: geo.size.width, height: h)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1)
                .onChanged { g in
                    if dragStart == nil { dragStart = LongFader.position(forDecibels: decibels); onBegin() }
                    decibels = LongFader.decibels(forPosition: (dragStart ?? 0) - Double(g.translation.height / travel))
                }
                .onEnded { _ in dragStart = nil; onEnd() })
            .onTapGesture(count: 2) { onBegin(); decibels = 0; onEnd() }
        }
        .frame(width: AltFader.capWidth + 4)
        .accessibilityElement()
        .accessibilityLabel(name)
        .accessibilityValue(decibels <= -119 ? "minus infinity" : String(format: "%.1f dB", decibels))
        .accessibilityAdjustableAction { dir in
            onBegin(); decibels = min(6, max(-120, decibels + (dir == .increment ? 1 : -1))); onEnd()
        }
    }
}

/// A short horizontal slider (sends, track volume): a slot filled in `fill` up to the value
/// and a round thumb. 0…1; double-tap for `defaultValue`.
struct AltHSlider: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let value: Double
    let onChange: (Double) -> Void
    var fill: Color = AltShell.sendGreen
    var defaultValue: Double = 0
    var thumb: CGFloat = 18
    var name: String
    var valueText: (Double) -> String = { String(format: "%.0f %%", $0 * 100) }
    var onBegin: () -> Void = {}
    var onEnd: () -> Void = {}
    @State private var start: Double? = nil

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let run = max(1, w - thumb)
            let v = CGFloat(min(max(value, 0), 1))
            ZStack(alignment: .leading) {
                Capsule().fill(paletteWatch.well).frame(height: 5)
                Capsule().fill(fill).frame(width: thumb / 2 + run * v, height: 5)
                Circle().fill(paletteWatch.control)
                    .overlay(Circle().strokeBorder(paletteWatch.divider, lineWidth: 1))
                    .frame(width: thumb, height: thumb)
                    .offset(x: run * v)
            }
            .frame(height: geo.size.height)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1)
                .onChanged { g in
                    if start == nil { start = value; onBegin() }
                    onChange(min(1, max(0, (start ?? 0) + Double(g.translation.width / run))))
                }
                .onEnded { _ in start = nil; onEnd() })
            .onTapGesture(count: 2) { onBegin(); onChange(defaultValue); onEnd() }
        }
        .frame(height: 28)
        .accessibilityElement()
        .accessibilityLabel(name)
        .accessibilityValue(valueText(value))
        .accessibilityAdjustableAction { dir in
            onBegin(); onChange(min(1, max(0, value + (dir == .increment ? 0.02 : -0.02)))); onEnd()
        }
    }
}

/// The segmented ladder with its printed scale (+6 … -60): lit by the channel's real peaks.
struct AltSegmentMeter: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var meter: ChannelMeter
    var segments = 40
    var showScale = true

    var body: some View {
        let level = max(meter.leftDecibels, meter.rightDecibels)
        let hold = max(meter.holdLeft, meter.holdRight)
        HStack(alignment: .top, spacing: 4) {
            GeometryReader { geo in
                let gap: CGFloat = 2
                let segH = max(1, (geo.size.height - gap * CGFloat(segments - 1)) / CGFloat(segments))
                let litFraction = AltMeterScale.fraction(level)
                let holdFraction = AltMeterScale.fraction(hold)
                VStack(spacing: gap) {
                    ForEach((0..<segments).reversed(), id: \.self) { i in
                        let top = Double(i + 1) / Double(segments)
                        let bottom = Double(i) / Double(segments)
                        let lit = litFraction > bottom + 1e-9
                        let isHold = holdFraction > bottom && holdFraction <= top && holdFraction > 0
                        RoundedRectangle(cornerRadius: 1)
                            .fill(color(atFraction: (top + bottom) / 2).opacity(lit || isHold ? 1 : 0.13))
                            .frame(height: segH)
                    }
                }
            }
            .frame(width: 12)
            if showScale {
                GeometryReader { geo in
                    let n = AltMeterScale.marks.count
                    ForEach(Array(AltMeterScale.marks.enumerated()), id: \.offset) { i, m in
                        Text(m > 0 ? "\(Int(m))" : "\(Int(m))")
                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                            .foregroundStyle(paletteWatch.textPrimary)
                            .fixedSize()
                            .position(x: geo.size.width / 2, y: geo.size.height * CGFloat(i) / CGFloat(n - 1))
                    }
                }
                .frame(width: 24)
                .padding(.vertical, 6)
            }
        }
        .padding(.horizontal, 6).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(paletteWatch.well))
        .overlay(alignment: .top) {
            if meter.clipped {
                Capsule().fill(AltShell.meterRed).frame(width: 22, height: 4).padding(.top, 1)
                    .onTapGesture { meter.resetClip() }
                    .accessibilityLabel("Clipped. Tap to clear")
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Level")
        .accessibilityValue(String(format: "%.0f dB", level))
    }

    /// The colour of the ladder where it reads `f` (0 bottom … 1 top).
    private func color(atFraction f: Double) -> Color {
        if f > AltMeterScale.fraction(0) { return AltShell.meterRed }
        if f > AltMeterScale.fraction(-6.5) { return AltShell.meterAmber }
        return AltShell.meterMint
    }
}

/// An arc VU on dark glass: -60 … +6 printed round the arc, mint up to 0, amber over, and the
/// orange needle. The needle reads the channel's VU-ballistics level (RMS), never a timer.
struct AltArcVU: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var meter: ChannelMeter
    let caption: String
    static let marks: [Double] = [-60, -48, -36, -24, -12, -6, -3, 0, 3, 6]
    static let sweep: Double = 100

    /// The needle's angle (degrees from straight up) for a level: the printed marks are evenly
    /// spaced round the arc, levels between them interpolated in dB.
    static func angle(_ dB: Double) -> Double {
        let m = marks
        let v = min(max(dB.isFinite ? dB : -60, m.first!), m.last!)
        var t = 0.0
        for i in 0..<(m.count - 1) where v >= m[i] && v <= m[i + 1] {
            t = (Double(i) + (v - m[i]) / (m[i + 1] - m[i])) / Double(m.count - 1)
            break
        }
        if v >= m.last! { t = 1 }
        return -sweep / 2 + t * sweep
    }

    var body: some View {
        let level = caption == "L" ? meter.vuLeftDecibels : caption == "R" ? meter.vuRightDecibels : meter.vuDecibels
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let pivot = CGPoint(x: w * 0.55, y: h * 1.25)
            let radius = min(w * 0.6, h * 1.05)
            ZStack {
                // Ticks round the arc: a long one at each printed mark, short ones between.
                ForEach(0..<46, id: \.self) { i in
                    let t = Double(i) / 45
                    let a = (-AltArcVU.sweep / 2 + t * AltArcVU.sweep) * .pi / 180
                    let long = i % 5 == 0
                    let over = t > (AltArcVU.angle(0) + AltArcVU.sweep / 2) / AltArcVU.sweep
                    Path { p in
                        let r1 = radius * (long ? 0.86 : 0.9), r2 = radius * 0.97
                        p.move(to: CGPoint(x: pivot.x + CGFloat(sin(a)) * r1, y: pivot.y - CGFloat(cos(a)) * r1))
                        p.addLine(to: CGPoint(x: pivot.x + CGFloat(sin(a)) * r2, y: pivot.y - CGFloat(cos(a)) * r2))
                    }
                    .stroke(over ? AltShell.meterAmber : AltShell.meterMint, lineWidth: long ? 2 : 1.2)
                }
                ForEach(AltArcVU.marks, id: \.self) { m in
                    let a = AltArcVU.angle(m) * .pi / 180
                    Text(m > 0 ? "+\(Int(m))" : "\(Int(m))")
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundStyle(paletteWatch.textPrimary)
                        .fixedSize()
                        .position(x: pivot.x + CGFloat(sin(a)) * radius * 1.1, y: pivot.y - CGFloat(cos(a)) * radius * 1.1)
                }
                Path { p in
                    let a = AltArcVU.angle(level) * .pi / 180
                    p.move(to: CGPoint(x: pivot.x + CGFloat(sin(a)) * radius * 0.25, y: pivot.y - CGFloat(cos(a)) * radius * 0.25))
                    p.addLine(to: CGPoint(x: pivot.x + CGFloat(sin(a)) * radius * 1.0, y: pivot.y - CGFloat(cos(a)) * radius * 1.0))
                }
                .stroke(AltShell.needle, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                Text(caption).font(.system(size: 20, weight: .semibold)).foregroundStyle(paletteWatch.textPrimary)
                    .position(x: 18, y: 18)
            }
        }
        .clipped()
        .accessibilityElement()
        .accessibilityLabel("Meter \(caption)")
        .accessibilityValue(String(format: "%.0f dB", level))
    }
}
