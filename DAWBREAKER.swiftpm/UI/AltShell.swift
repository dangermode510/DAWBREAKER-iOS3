// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The Alternate layout's shell (Spatial and Precision Dark; UI/ShellTheme.swift)
//
// TOP     ‹ project over ALL PROJECTS · undo, redo · transport · the backlit LCD (position,
//         song time, ‹ tempo ›, metre over key) · Low Latency, Count-in, Metronome, TYPING,
//         DSP · ••• · Settings. Never scrolls: what does not fit goes into •••.
// BOTTOM  Fader · Browser · Inspector on the left, Editors · Plug-ins · Mixer in the middle,
//         Play Surfaces on the right: the same seven views as the Classic rail, as flat keys.
//
// Keys, bars and plates draw through the shared surface kit (UI/Neumorphism.swift), so Spatial
// draws them as glass (UI/SpatialShell.swift) and Precision Dark as vector hardware; rounded
// 8 pt, palette roles only. Fixed colours are the ones the design rules fix (play green, record red, the orange
// mark, meter thresholds).

enum AltShell {
    /// The // mark in front of the wordmark (the brand's fixed orange).
    static let brandOrange = Color(red: 1.0, green: 0.36, blue: 0.13)
    /// Play key fill (fixed, like Record red).
    static let playGreen = Color(red: 0.22, green: 0.82, blue: 0.36)
    /// Meter segments: mint to -6, amber to 0, red above (fixed thresholds). Precision Dark:
    /// emerald, amber, magenta (UI/PrecisionShell.swift).
    static var meterMint: Color { PrecisionHUD.isOn ? PrecisionHUD.meter(.low) : Color(red: 0.36, green: 0.89, blue: 0.62) }
    static var meterAmber: Color { PrecisionHUD.isOn ? PrecisionHUD.meter(.high) : Color(red: 0.98, green: 0.68, blue: 0.20) }
    static var meterRed: Color { PrecisionHUD.isOn ? PrecisionHUD.meter(.over) : Color(red: 0.96, green: 0.27, blue: 0.22) }
    /// The VU needle.
    static let needle = Color(red: 1.0, green: 0.42, blue: 0.18)
    /// The send sliders' fill.
    static let sendGreen = Color(red: 0.30, green: 0.86, blue: 0.42)

    static let corner: CGFloat = 8
    /// The lit Count-in (1234) key, purple.
    static let countInPurple = Color(red: 0.55, green: 0.30, blue: 0.85)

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
        // Soft key (UI/Neumorphism.swift): raised off, pressed in and filled when lit.
        label
            .foregroundStyle(lit ? (whiteInk ? Color.white : paletteWatch.accentInk) : paletteWatch.textPrimary)
            .padding(.horizontal, width == nil ? 14 : 0)
            .frame(width: width, height: height)
            .neuKey(on: lit, fill: paletteWatch.control, onFill: tint ?? paletteWatch.accent, corner: corner)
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
                        .foregroundStyle(on ? (paletteWatch.hud ? paletteWatch.accentInk : Color.white) : paletteWatch.textPrimary)
                        .frame(width: segmentWidth, height: height)
                        .neuKey(on: on, fill: paletteWatch.control, onFill: paletteWatch.accent, corner: AltShell.corner)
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
        .neuRaised(paletteWatch.control, corner: AltShell.corner)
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
            if paletteWatch.hud {
                // Precision Dark: an accent index bar and the title in uppercase mono, like a HUD.
                Capsule().fill(paletteWatch.accent).frame(width: 3, height: 20)
                if let icon { Image(systemName: icon).font(.system(size: 17, weight: .regular)).foregroundStyle(paletteWatch.accent) }
                Text(title.uppercased()).font(.system(size: 20, weight: .semibold, design: .monospaced)).kerning(2.5).lineLimit(1).fixedSize()
            } else {
                if let icon { Image(systemName: icon).font(.system(size: 20, weight: .medium)) }
                Text(title).font(.system(size: 26, weight: .bold)).lineLimit(1).fixedSize()
            }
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

/// The Alternate control bar (2026-11-13): the console's layout on soft keys. ‹ Project name
/// over ALL PROJECTS · Undo, Redo · « to start, stop, play, record, capture » cycle · the LCD
/// (BAR:BEAT:TICK, song time, ‹ tempo ›, metre over key and SHIFT) · Low Latency, Count-in,
/// Metronome, TYPING, DSP · ••• · Settings.
///
/// It never scrolls (a sideways scroll put Settings out of reach of a mouse): every piece has a
/// fixed width (`AltBarFit`, UI/AltLCDModel.swift), the bar measures the window once and keeps
/// what fits, and the rest, least-used first, is in the ••• menu. Settings, Play and the
/// position are always on the bar, Settings at the right edge.
struct AltTopBar: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Binding var showSettings: Bool
    @Binding var showOpen: Bool
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    @ObservedObject var history: UndoHistory
    /// Low Latency Mode's key follows the app setting.
    @ObservedObject private var appSettings = AppSettings.shared

    private static let keyWidth = CGFloat(AltBarFit.key)
    private static let keyHeight = CGFloat(AltBarFit.keyHeight)
    private static let glyph = CGFloat(AltBarFit.glyph)

    var body: some View {
        GeometryReader { g in
            bar(AltBarFit.plan(width: Double(g.size.width), hud: paletteWatch.hud))
        }
        .frame(height: CGFloat(AltBarFit.barHeight))
        .background(NeuBar(fill: paletteWatch.canvas))
    }

    private func bar(_ plan: AltBarPlan) -> some View {
        HStack(spacing: CGFloat(AltBarFit.groupGap)) {
            projectBlock(showName: plan.has(.projectName))
            if plan.has(.undo) || plan.has(.redo) { historyKeys(plan) }
            transport(plan)
            if plan.has(.lcdPosition) { lcd(plan) }
            if plan.has(.hudSlot) { PrecisionHUDSlot(readout: session.readout) }
            if plan.has(.telemetry) { PrecisionTelemetry() }
            if AltBarItem.allCases.contains(where: { $0.group == .right && plan.has($0) }) { rightKeys(plan) }
            HStack(spacing: CGFloat(AltBarFit.gap)) {
                if plan.overflow { overflowKey(plan) }
                AltIconKey(icon: "gearshape", width: CGFloat(AltBarFit.edgeKey), height: Self.keyHeight, iconSize: 16, name: "Settings") { showSettings = true }
                    .tourSpot(.settings)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, CGFloat(AltBarFit.padding))
        .frame(height: CGFloat(AltBarFit.barHeight))
    }

    // MARK: Project

    /// ‹ goes to All Projects; the name (over ALL PROJECTS) opens the project menu.
    private func projectBlock(showName: Bool) -> some View {
        HStack(spacing: CGFloat(AltBarFit.gap)) {
            Button { session.save(); showOpen = true } label: {
                Image(systemName: "chevron.left").font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(paletteWatch.textPrimary)
                    .frame(width: CGFloat(AltBarFit.chevron), height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("All Projects")
            if showName {
                Menu {
                    ProjectMenuItems(history: history, showOpen: $showOpen)
                } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 4) {
                            Text(session.project.name).font(.system(size: 16, weight: .bold)).foregroundStyle(paletteWatch.textPrimary).lineLimit(1)
                            if session.lastSaveError != nil { Circle().fill(Analog.recordRed).frame(width: 7, height: 7) }
                        }
                        Text("ALL PROJECTS").font(.system(size: 8.5, weight: .semibold)).kerning(1.8)
                            .foregroundStyle(paletteWatch.textSecondary).lineLimit(1)
                    }
                    .frame(minWidth: CGFloat(AltBarFit.width(.projectName)), maxWidth: 220, alignment: .leading)
                    .frame(height: 44)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel("\(session.project.name). Project menu")
            }
        }
        .tourSpot(.projects)
    }

    // MARK: Undo · Redo

    private func historyKeys(_ plan: AltBarPlan) -> some View {
        HStack(spacing: CGFloat(AltBarFit.gap)) {
            if plan.has(.undo) {
                AltIconKey(icon: "arrow.uturn.backward", width: Self.keyWidth, height: Self.keyHeight, iconSize: Self.glyph,
                           name: history.canUndo ? "Undo \(history.undoLabel)" : "Undo") { session.undo() }
                    .disabled(!history.canUndo).opacity(history.canUndo ? 1 : 0.45)
            }
            if plan.has(.redo) {
                AltIconKey(icon: "arrow.uturn.forward", width: Self.keyWidth, height: Self.keyHeight, iconSize: Self.glyph,
                           name: history.canRedo ? "Redo \(history.redoLabel)" : "Redo") { session.redo() }
                    .disabled(!history.canRedo).opacity(history.canRedo ? 1 : 0.45)
            }
        }
        .tourSpot(.undo)
    }

    // MARK: Transport

    private func transport(_ plan: AltBarPlan) -> some View {
        HStack(spacing: CGFloat(AltBarFit.gap)) {
            if plan.has(.back) { key("backward.fill", name: "Back one bar") { session.nudge(bars: -1) } }
            if plan.has(.start) { key("backward.end.fill", name: "Go to beginning") { session.stop(); session.returnToStart() } }
            if plan.has(.stop) { key("stop.fill", name: "Stop") { session.stop() } }
            // Play is always green; while playing it is the lit green, stopped a step darker.
            PlayStateReader(clock.state) { st in
                Button { session.togglePlay() } label: {
                    AltKeyFace(lit: true, tint: st.playing ? AltShell.playGreen : AltShell.playGreen.darker(0.12),
                               width: CGFloat(AltBarFit.playKey), height: Self.keyHeight, whiteInk: true) {
                        Image(systemName: "play.fill").font(.system(size: 17, weight: .bold)).foregroundStyle(Color.black.opacity(0.85))
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(st.playing ? "Pause" : "Play")
            }
            if plan.has(.record) {
                Button { session.recordButton() } label: {
                    AltKeyFace(lit: session.takeInProgress, tint: Analog.recordRed.opacity(0.35), width: Self.keyWidth, height: Self.keyHeight, whiteInk: true) {
                        Circle().fill(Analog.recordRed).frame(width: 14, height: 14)
                            .overlay(Circle().strokeBorder(Color.white.opacity(session.isArmed ? 0.9 : 0), lineWidth: 2))
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(session.isArmed ? "Record, armed" : "Record")
                .dawContextMenu { Button("Capture as Recording (Shift-R)") { session.captureRecording() } }
                .tourSpot(.record)
            }
            if plan.has(.capture) {
                CaptureKey(live: session.flashbackLive) { ready in
                    AltKeyFace(width: Self.keyWidth, height: Self.keyHeight) { CaptureGlyph(ready: ready, size: 16) }
                }
                .tourSpot(.capture)
            }
            if plan.has(.forward) { key("forward.fill", name: "Forward one bar") { session.nudge(bars: 1) } }
            if plan.has(.cycle) {
                key("repeat", lit: session.project.transport.loopEnabled, name: "Cycle") { session.toggleLoop() }
                    .labelPunchMenu(session)
                    .tourSpot(.cycle)
            }
            if plan.has(.playMode) { playModeKey }
            if plan.has(.backToArrangement) { backToArrangementKey }
        }
        .tourSpot(.transport)
    }

    /// PAT / SONG (Model/PlaybackModes.swift): tap switches Pattern Mode and Song Mode (Shift-P);
    /// lit amber in Pattern Mode. Hold or right-click: both modes and Back to Arrangement.
    private var playModeKey: some View {
        let mode = session.project.playbackMode
        return Button { session.togglePlaybackMode() } label: {
            AltKeyFace(lit: mode == .pattern, tint: PlaybackModeLook.amber, width: CGFloat(AltBarFit.width(.playMode)), height: Self.keyHeight, whiteInk: true) {
                VStack(spacing: 3) {
                    Text(mode.short).font(.system(size: 10, weight: .heavy)).kerning(0.5).lineLimit(1).fixedSize()
                    Text("MODE").font(.system(size: 6.5, weight: .bold)).kerning(0.6).opacity(0.7).lineLimit(1).fixedSize()
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Playback mode")
        .accessibilityValue(mode.title)
        .dawContextMenu { PlaybackModeMenuItems(session: session) }
    }

    /// Back to Arrangement: lit while a sequencer lane plays its pattern over the arrangement or
    /// Pattern Mode is on; every track goes back to its clips (Shift-B).
    private var backToArrangementKey: some View {
        let lit = session.project.arrangementBypassed
        return AltIconKey(icon: "arrow.uturn.backward.circle", lit: lit, tint: PlaybackModeLook.amber, width: Self.keyWidth, height: Self.keyHeight,
                          iconSize: Self.glyph, whiteInk: true, name: "Back to Arrangement") { session.backToArrangement() }
            .opacity(lit ? 1 : 0.55)
    }

    private func key(_ icon: String, lit: Bool = false, name: String, action: @escaping () -> Void) -> some View {
        AltIconKey(icon: icon, lit: lit, width: Self.keyWidth, height: Self.keyHeight, iconSize: Self.glyph, name: name, action: action)
    }

    // MARK: The LCD

    /// Position, song time, tempo, metre over key: fixed fields on the backlit glass.
    private func lcd(_ plan: AltBarPlan) -> some View {
        LCDReadoutSwap(readout: session.readout, keepsPosition: plan.has(.hudSlot)) {
            HStack(spacing: 0) {
                lcdField(.lcdPosition, plan, legend: "BAR   BEAT   TICK") {
                    TransportReader(clock.position) { t in
                        LCDSegmentText(text: ShellTopBarLCD.position(beats: t.positionBeats, beatsPerBar: t.beatsPerBar),
                                       template: "888:88:888", digitHeight: plan.compactPosition ? 17 : 23)
                    }
                }
                if plan.has(.lcdTime) {
                    LCDRule()
                    lcdField(.lcdTime, plan, legend: "TIME") {
                        TransportReader(clock.position) { t in
                            LCDSegmentText(text: ShellTopBarLCD.time(seconds: t.positionSeconds), template: "8:88:88", digitHeight: 15)
                        }
                    }
                }
                if plan.has(.lcdTempo) {
                    LCDRule()
                    lcdField(.lcdTempo, plan, legend: "BPM") { AltLCDTempo() }
                }
                if plan.has(.lcdSigKey) {
                    LCDRule()
                    lcdField(.lcdSigKey, plan, legend: nil) { lcdSigKey }
                }
            }
        }
        .padding(.horizontal, CGFloat(AltBarFit.lcdBezel / 2))
        .frame(height: CGFloat(AltBarFit.lcdHeight))
        .background(AltLCDGlass())
        .overlay(AltLCDGlare())
        .tourSpot(.display)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Display")
    }

    /// One field of the LCD at its fixed width: the printed legend over its digits.
    private func lcdField<C: View>(_ item: AltBarItem, _ plan: AltBarPlan, legend: String?, @ViewBuilder _ content: () -> C) -> some View {
        VStack(spacing: 3) {
            if let legend { LCDLegend(text: legend) }
            content()
        }
        .frame(width: CGFloat(AltBarFit.width(item, compactPosition: plan.compactPosition)), height: CGFloat(AltBarFit.lcdHeight) - 8)
    }

    /// Metre over key (tap the key for the key menu), SHIFT under them while Shift is held.
    private var lcdSigKey: some View {
        let ts = session.project.timeSignature
        let k = session.project.key
        return VStack(spacing: 3) {
            LCDMatrixText(text: "\(ts.beatsPerBar)/\(ts.beatUnit)", columns: 6)
                .accessibilityLabel("Time signature \(ts.beatsPerBar)/\(ts.beatUnit)")
            Menu {
                KeyRootMenuItems(key: k)
            } label: {
                LCDMatrixText(text: LCDGlyphs.keyText(rootName: k.rootName, scaleID: k.scale.id, scaleName: k.scale.name), columns: 6)
                    .frame(width: CGFloat(AltBarFit.width(.lcdSigKey)), height: 14)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Key")
            .accessibilityValue(AltShell.keyName(k))
            // Shift is held (keyboard): drags copy. Printed on the glass, lit while held.
            ShiftReadout(live: session.copyKey, lit: AltLCD.ink(paletteWatch), size: 6)
        }
    }

    // MARK: Right of the display

    private func rightKeys(_ plan: AltBarPlan) -> some View {
        HStack(spacing: CGFloat(AltBarFit.gap)) {
            if plan.has(.lowLatency) { lowLatencyKey }
            if plan.has(.countIn) { countInKey }
            if plan.has(.metronome) { metronome }
            if plan.has(.typing) { typingKey }
            if plan.has(.dsp) { HealthReader(clock.engineHealth) { h in DSPLoadLamp(health: h) } }
        }
    }

    /// Low Latency Mode (Settings › App › Recording): lit while on. While an input is heard,
    /// plug-ins slower than the limit are bypassed and the buffer drops to 64.
    private var lowLatencyKey: some View {
        let on = appSettings.lowLatencyMode
        return AltIconKey(icon: "gauge.with.dots.needle.67percent", lit: on, width: Self.keyWidth, height: Self.keyHeight, iconSize: Self.glyph,
                          name: "Low Latency Mode") { session.toggleLowLatencyMode() }
            .accessibilityValue(on ? "On" : "Off")
            .dawContextMenu { Text("Low Latency Mode: plug-ins that add latency are bypassed while you monitor an input") }
    }

    /// Count-in (1234): tap turns it off and back on at the last length; hold picks the length.
    private var countInKey: some View {
        Menu {
            countInItems
        } label: {
            AltKeyFace(lit: session.countInOn, tint: AltShell.countInPurple, width: CGFloat(AltBarFit.width(.countIn)), height: Self.keyHeight, whiteInk: true) {
                Text("1234").font(.system(size: 14, weight: .semibold, design: .rounded).monospacedDigit())
            }
        } primaryAction: { session.toggleCountIn() }
        .accessibilityLabel("Count-in")
        .accessibilityValue(session.countInOn ? session.countIn.label : "Off")
    }

    @ViewBuilder private var countInItems: some View {
        Button { session.toggleCountIn() } label: {
            if session.countInOn { MenuCheckedLabel("Count-in") } else { Text("Count-in") }
        }
        Divider()
        CountInChoiceItems()
    }

    /// Metronome: tap toggles; hold opens the menu: Simple Mode, Click While Recording,
    /// …only During Count-in, Click While Playing, Metronome Settings….
    private var metronome: some View {
        Menu {
            metronomeItems
        } label: {
            AltKeyFace(lit: session.metronomeOn, width: Self.keyWidth, height: Self.keyHeight) {
                Image(systemName: "metronome").font(.system(size: 16, weight: .semibold))
            }
        } primaryAction: { session.toggleMetronome() }
        .accessibilityLabel("Metronome")
        .accessibilityValue(session.metronomeOn ? "On" : "Off")
        .tourSpot(.metronome)
    }

    @ViewBuilder private var metronomeItems: some View {
        let m = session.project.settings.metronome
        Section("Metronome") {
            Button { session.setMetronomeMode(simple: !m.simpleMode) } label: {
                if m.simpleMode { MenuCheckedLabel("Simple Mode") } else { Text("Simple Mode") }
            }
        }
        Section {
            Button { session.setMetronomeMode(whileRecording: !m.clickWhileRecording) } label: {
                if m.clickWhileRecording { MenuCheckedLabel("Click While Recording") } else { Text("Click While Recording") }
            }
            Button { session.setMetronomeMode(onlyCountIn: !m.onlyDuringCountIn) } label: {
                if m.onlyDuringCountIn { MenuCheckedLabel("…only During Count-in") } else { Text("…only During Count-in") }
            }
            Button { session.setMetronomeMode(whilePlaying: !m.clickWhilePlaying) } label: {
                if m.clickWhilePlaying { MenuCheckedLabel("Click While Playing") } else { Text("Click While Playing") }
            }
        }
        Section {
            Button("Metronome Settings…") {
                session.settingsRequestedPage = "project.metronome"
                showSettings = true
            }
        }
    }

    /// Musical typing (⌘T): letters play notes on the selected track; off = shortcuts. TYPING
    /// over a lamp, like the console.
    private var typingKey: some View {
        let on = session.editorTypingOn
        return Button { session.editorTypingOn.toggle() } label: {
            AltKeyFace(width: CGFloat(AltBarFit.width(.typing)), height: Self.keyHeight) {
                VStack(spacing: 4) {
                    Text("TYPING").font(.system(size: 7.5, weight: .bold)).kerning(0.6).lineLimit(1).fixedSize()
                    Circle().fill(on ? Analog.midiGreen : Analog.midiGreen.opacity(0.18)).frame(width: 7, height: 7)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Musical typing")
        .accessibilityValue(on ? "On" : "Off")
        .tourSpot(.typing)
    }

    // MARK: ••• (what did not fit)

    private func overflowKey(_ plan: AltBarPlan) -> some View {
        Menu {
            overflowItems(plan)
        } label: {
            AltKeyFace(width: CGFloat(AltBarFit.edgeKey), height: Self.keyHeight) {
                Image(systemName: "ellipsis").font(.system(size: 16, weight: .bold))
            }
        }
        .accessibilityLabel("More controls")
    }

    @ViewBuilder private func overflowItems(_ plan: AltBarPlan) -> some View {
        let hidden = Set(plan.hidden)
        if hidden.contains(.projectName) {
            Menu("Project") { ProjectMenuItems(history: history, showOpen: $showOpen) }
        }
        if hidden.contains(.undo) {
            Button("Undo") { session.undo() }.disabled(!history.canUndo)
        }
        if hidden.contains(.redo) {
            Button("Redo") { session.redo() }.disabled(!history.canRedo)
        }
        if hidden.contains(.back) || hidden.contains(.start) || hidden.contains(.stop) || hidden.contains(.forward) {
            Section("Transport") {
                if hidden.contains(.start) { Button("Go to Beginning") { session.stop(); session.returnToStart() } }
                if hidden.contains(.back) { Button("Back One Bar") { session.nudge(bars: -1) } }
                if hidden.contains(.forward) { Button("Forward One Bar") { session.nudge(bars: 1) } }
                if hidden.contains(.stop) { Button("Stop") { session.stop() } }
            }
        }
        if hidden.contains(.record) { Button(session.isArmed ? "Record (Armed)" : "Record") { session.recordButton() } }
        if hidden.contains(.capture) { Button("Capture as Recording") { session.captureRecording() } }
        if hidden.contains(.cycle) {
            Button { session.toggleLoop() } label: {
                if session.project.transport.loopEnabled { MenuCheckedLabel("Cycle") } else { Text("Cycle") }
            }
        }
        if hidden.contains(.playMode) || hidden.contains(.backToArrangement) {
            Section("Playback") { PlaybackModeMenuItems(session: session) }
        }
        if hidden.contains(.lcdTempo) {
            let t = session.project.tempo
            Menu("Tempo \(Session.tempoText(t))") {
                Button("+1 BPM") { session.setTempo(t + 1) }
                Button("−1 BPM") { session.setTempo(t - 1) }
            }
        }
        if hidden.contains(.lcdSigKey) {
            Menu("Key: \(AltShell.keyName(session.project.key))") { KeyRootMenuItems(key: session.project.key) }
        }
        if hidden.contains(.lowLatency) {
            Button { session.toggleLowLatencyMode() } label: {
                if appSettings.lowLatencyMode { MenuCheckedLabel("Low Latency Mode") } else { Text("Low Latency Mode") }
            }
        }
        if hidden.contains(.countIn) {
            Menu("Count-in") { countInItems }
        }
        if hidden.contains(.metronome) {
            Button { session.toggleMetronome() } label: {
                if session.metronomeOn { MenuCheckedLabel("Metronome") } else { Text("Metronome") }
            }
            Menu("Metronome Options") { metronomeItems }
        }
        if hidden.contains(.typing) {
            Button { session.editorTypingOn.toggle() } label: {
                if session.editorTypingOn { MenuCheckedLabel("Musical Typing") } else { Text("Musical Typing") }
            }
        }
    }
}

/// ‹ 120.0 › on the LCD: tap ‹ or › for a BPM down or up; drag the digits left or right to
/// sweep it (2 pt per BPM); tap the digits for Tap to Tempo. Letting go is one undo step.
struct AltLCDTempo: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @State private var dragStart: Double? = nil

    var body: some View {
        let t = session.project.tempo
        let ink = AltLCD.ink(paletteWatch)
        HStack(spacing: 0) {
            nudge("chevron.left", ink: ink, name: "Tempo down") { session.setTempo(t - 1) }
            LCDSegmentText(text: LCDGlyphs.tempoText(t), template: "888.8", digitHeight: 20)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .tempoDrag(session, dragStart: $dragStart, value: Session.tempoText(t))
            nudge("chevron.right", ink: ink, name: "Tempo up") { session.setTempo(t + 1) }
        }
        .frame(height: 22)
    }

    private func nudge(_ icon: String, ink: Color, name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 9, weight: .heavy)).foregroundStyle(ink.opacity(0.75))
                .frame(width: 16, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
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
            KeyRootMenuItems(key: key)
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

// MARK: - Bottom bar

struct AltViewBar: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    /// The key band (`BottomBar.band`); the home-indicator strip goes under it.
    static let height: CGFloat = BottomBar.band
    /// The home-indicator strip under the keys (0 when Play Surfaces sit under the bar).
    var homeInset: CGFloat = 0
    /// Library · Inspector · Fader keys sit shoulder to shoulder at the left.
    static let pairKeyWidth: CGFloat = 56
    static let pairGap: CGFloat = 2
    /// On the Projects page: the bar in that page's fixed colours (`DeckLook`); a key there
    /// also leaves the page (`onPick`) so the view it opens is seen.
    var deckLook = false
    var onPick: (() -> Void)? = nil

    private var barFill: Color { deckLook ? DeckLook.bar : paletteWatch.panel }
    private var keyFill: Color { deckLook ? DeckLook.control : paletteWatch.control }
    private var lineColor: Color { deckLook ? DeckLook.divider : paletteWatch.divider }
    private var ink: Color { deckLook ? DeckLook.text : paletteWatch.textPrimary }
    private var litInk: Color { deckLook ? DeckLook.accent : paletteWatch.accent }

    var body: some View {
        ZStack {
            HStack(spacing: 8) {
                // The order: Library and Inspector first, side by side (they are
                // the two pages of one slot), then the channel strip (Fader).
                HStack(spacing: AltViewBar.pairGap) {
                    key("folder", lit: session.browserVisible, name: "Library", tile: false, width: AltViewBar.pairKeyWidth, spot: .libraryKey) { session.toggleBrowser() }
                    key("info.circle", lit: session.inspectorVisible, name: "Inspector", tile: false, width: AltViewBar.pairKeyWidth, spot: .inspectorKey) { session.toggleInspector() }
                    key("slider.vertical.3", lit: session.faderDockOpen, name: "Fader", tile: false, width: AltViewBar.pairKeyWidth, spot: .faderKey) { session.faderDockOpen.toggle() }
                }
                Spacer()
                key("pianokeys", lit: session.playSurfaceOpen, name: "Play Surfaces", tile: false, spot: .playSurfaceKey) { session.togglePlaySurface() }
            }
            HStack(spacing: 10) {
                key("square.grid.2x2", lit: session.editorKeyLit, name: "Editors", tile: true, spot: .editorsKey) { session.toggleEditor() }
                key("powerplug", lit: session.pluginAreaOpen, name: "Plug-ins", tile: true, spot: .pluginsKey) { session.togglePluginArea() }
                key("slider.vertical.3", lit: session.mixerPaneOpen, name: "Mixer", tile: true, spot: .mixerKey) { session.toggleMixerPane() }
            }
        }
        .padding(.horizontal, 16)
        .frame(height: AltViewBar.height)
        // The home-indicator strip: the bar's own surface runs on under the keys to the edge.
        .padding(.bottom, max(0, homeInset))
        .background { if deckLook { barFill } else { NeuBar(fill: barFill) } }
        .overlay(alignment: .top) { if deckLook { Rectangle().fill(lineColor).frame(height: 1) } }
    }

    /// Side keys are bare glyphs that get a tile when lit; the middle three always sit on tiles.
    private func key(_ icon: String, lit: Bool, name: String, tile: Bool, width: CGFloat? = nil, spot: TourSpot, action: @escaping () -> Void) -> some View {
        Button {
            action()
            onPick?()
        } label: {
            Image(systemName: icon).font(.system(size: 22, weight: .regular))
                .foregroundStyle(lit ? litInk : ink)
                .frame(width: width ?? (tile ? 104 : 84), height: 46)
                .background {
                    // Soft keys: tiles stand out, a lit key is pressed in; bare glyphs stay bare.
                    if lit { NeuSurface(style: .inset, fill: keyFill, corner: AltShell.corner) }
                    else if tile { NeuSurface(style: .raised, fill: keyFill, corner: AltShell.corner) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityValue(lit ? "Shown" : "Hidden")
        .accessibilityAddTraits(lit ? .isSelected : [])
        .dawContextMenu { Text(name) }
        .tourSpot(spot)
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
            let hud = paletteWatch.hud
            ZStack(alignment: .top) {
                NeuCapsule(style: .inset, fill: paletteWatch.well)
                    .frame(width: hud ? 4 : 8)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity)
                if hud {
                    // Precision Dark: the travel below the cap glows in the accent.
                    AltFaderTravel(length: max(0, h - 6 - (travel * (1 - pos) + AltFader.capHeight / 2)), color: paletteWatch.accent)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, 6)
                }
                NeuSurface(style: .raised, fill: paletteWatch.control, corner: 9)
                    .overlay(Capsule().fill(hud ? paletteWatch.accent : paletteWatch.textPrimary).frame(width: AltFader.capWidth * 0.56, height: hud ? 2 : 3))
                    .frame(width: AltFader.capWidth, height: AltFader.capHeight)
                    .offset(y: travel * (1 - pos))
            }
            .frame(width: geo.size.width, height: h)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1)
                .onChanged { g in
                    guard PressDown.grabMayStart(started: dragStart != nil) else { return }
                    if dragStart == nil { dragStart = LongFader.position(forDecibels: decibels); onBegin() }
                    decibels = LongFader.decibels(forPosition: (dragStart ?? 0) - Double(g.translation.height / travel))
                }
                .onEnded { _ in if dragStart != nil { dragStart = nil; onEnd() } })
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

/// Precision Dark: a fader's or slider's travel as a glowing line (a faint halo under a thin
/// bright core, two fills: no shadow pass).
private struct AltFaderTravel: View {
    let length: CGFloat
    let color: Color
    var horizontal = false

    var body: some View {
        ZStack {
            Capsule().fill(color.opacity(0.22)).frame(width: horizontal ? length : 7, height: horizontal ? 7 : length)
            Capsule().fill(color).frame(width: horizontal ? length : 2, height: horizontal ? 2 : length)
        }
        .allowsHitTesting(false)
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

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let run = max(1, w - thumb)
            let v = CGFloat(min(max(value, 0), 1))
            let hud = paletteWatch.hud
            ZStack(alignment: .leading) {
                NeuCapsule(style: .inset, fill: paletteWatch.well, depth: 1).frame(height: hud ? 4 : 6)
                if hud {
                    AltFaderTravel(length: thumb / 2 + run * v, color: fill, horizontal: true)
                } else {
                    Capsule().fill(fill).frame(width: thumb / 2 + run * v, height: 5)
                }
                NeuCircle(style: .raised, fill: paletteWatch.control, depth: 1.5)
                    .overlay { if hud { Circle().strokeBorder(fill, lineWidth: 1.5) } }
                    .frame(width: thumb, height: thumb)
                    .offset(x: run * v)
            }
            .frame(height: geo.size.height)
            .contentShape(Rectangle())
            .sliderDrag(position: value, run: run, defaultPosition: defaultValue, onBegin: onBegin, onChange: onChange, onEnd: onEnd)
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
///
/// Performance (the Alternate lag, 2026-11-06): this view does not observe the meter. The well,
/// the printed scale and the layout are built once; only `AltMeterLadder` (one Canvas, one draw
/// per tick instead of 40 shape views) and the clip lamp redraw with the meter.
struct AltSegmentMeter: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let meter: ChannelMeter
    var segments = 40
    var showScale = true

    var body: some View {
        HStack(alignment: .top, spacing: 4) {
            AltMeterLadder(meter: meter, segments: segments)
                .frame(width: 12)
            if showScale {
                GeometryReader { geo in
                    let n = AltMeterScale.marks.count
                    ForEach(Array(AltMeterScale.marks.enumerated()), id: \.offset) { i, m in
                        Text("\(Int(m))")
                            .font(PrecisionHUD.digits(11))
                            .foregroundStyle(paletteWatch.textPrimary)
                            .fixedSize()
                            .position(x: geo.size.width / 2, y: geo.size.height * CGFloat(i) / CGFloat(n - 1))
                    }
                }
                .frame(width: 24)
                .padding(.vertical, 6)
                .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 6).padding(.vertical, 6)
        .neuInset(paletteWatch.well, corner: 6, depth: 2)
        .overlay(alignment: .top) { AltClipLamp(meter: meter) }
        .accessibilityElement(children: .contain)
    }

    /// The colour of the ladder where it reads `f` (0 bottom … 1 top).
    static func color(atFraction f: Double) -> Color {
        if f > AltMeterScale.fraction(0) { return AltShell.meterRed }
        if f > AltMeterScale.fraction(-6.5) { return AltShell.meterAmber }
        return AltShell.meterMint
    }

    /// Segment `i` (0 = bottom) is lit: the level reaches into it.
    static func segmentLit(_ i: Int, of segments: Int, litFraction: Double) -> Bool {
        litFraction > Double(i) / Double(max(segments, 1)) + 1e-9
    }

    /// Segment `i` (0 = bottom) holds the peak-hold mark.
    static func segmentHolds(_ i: Int, of segments: Int, holdFraction: Double) -> Bool {
        let n = Double(max(segments, 1))
        return holdFraction > Double(i) / n && holdFraction <= Double(i + 1) / n && holdFraction > 0
    }
}

/// The lit segments of `AltSegmentMeter`, drawn in one Canvas. The only part of the ladder that
/// observes the meter.
private struct AltMeterLadder: View {
    @ObservedObject var meter: ChannelMeter
    let segments: Int

    var body: some View {
        let level = max(meter.leftDecibels, meter.rightDecibels)
        let litFraction = AltMeterScale.fraction(level)
        let holdFraction = AltMeterScale.fraction(max(meter.holdLeft, meter.holdRight))
        let n = max(segments, 1)
        Canvas { ctx, size in
            let gap: CGFloat = 2
            let segH = max(1, (size.height - gap * CGFloat(n - 1)) / CGFloat(n))
            for i in 0..<n {
                let on = AltSegmentMeter.segmentLit(i, of: n, litFraction: litFraction)
                    || AltSegmentMeter.segmentHolds(i, of: n, holdFraction: holdFraction)
                let mid = (Double(i) + 0.5) / Double(n)
                // Segment 0 is the bottom one.
                let rect = CGRect(x: 0, y: CGFloat(n - 1 - i) * (segH + gap), width: size.width, height: segH)
                ctx.fill(Path(roundedRect: rect, cornerRadius: 1),
                         with: .color(AltSegmentMeter.color(atFraction: mid).opacity(on ? 1 : 0.13)))
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Level")
        .accessibilityValue(String(format: "%.0f dB", level))
    }
}

/// The red clip lamp on top of a ladder (tap to clear). Observes the meter on its own.
private struct AltClipLamp: View {
    @ObservedObject var meter: ChannelMeter

    var body: some View {
        if meter.clipped {
            Capsule().fill(AltShell.meterRed).frame(width: 22, height: 4).padding(.top, 1)
                .onTapGesture { meter.resetClip() }
                .accessibilityLabel("Clipped. Tap to clear")
        }
    }
}

/// An arc VU on dark glass: -60 … +6 printed round the arc, mint up to 0, amber over, and the
/// orange needle. The needle reads the channel's VU-ballistics level (RMS), never a timer.
///
/// Performance (2026-11-06): the arc, its 46 ticks and its printed marks are built once and
/// never observe the meter; only the needle (`AltVUNeedle`, one Canvas) redraws per tick.
struct AltArcVU: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let meter: ChannelMeter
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

    /// The arc's pivot (below the face) and radius for a face of `size`.
    static func geometry(_ size: CGSize) -> (pivot: CGPoint, radius: CGFloat) {
        (CGPoint(x: size.width * 0.55, y: size.height * 1.25), min(size.width * 0.6, size.height * 1.05))
    }

    /// The point `r` (in radii) from the pivot along the angle `degrees`.
    static func point(_ g: (pivot: CGPoint, radius: CGFloat), degrees: Double, r: CGFloat) -> CGPoint {
        let a = degrees * .pi / 180
        return CGPoint(x: g.pivot.x + CGFloat(sin(a)) * g.radius * r, y: g.pivot.y - CGFloat(cos(a)) * g.radius * r)
    }

    var body: some View {
        GeometryReader { geo in
            let g = AltArcVU.geometry(geo.size)
            ZStack {
                // Ticks round the arc: a long one at each printed mark, short ones between.
                Canvas { ctx, _ in
                    let overFrom = (AltArcVU.angle(0) + AltArcVU.sweep / 2) / AltArcVU.sweep
                    for i in 0..<46 {
                        let t = Double(i) / 45
                        let deg = -AltArcVU.sweep / 2 + t * AltArcVU.sweep
                        let long = i % 5 == 0
                        var p = Path()
                        p.move(to: AltArcVU.point(g, degrees: deg, r: long ? 0.86 : 0.9))
                        p.addLine(to: AltArcVU.point(g, degrees: deg, r: 0.97))
                        ctx.stroke(p, with: .color(t > overFrom ? AltShell.meterAmber : AltShell.meterMint), lineWidth: long ? 2 : 1.2)
                    }
                }
                .accessibilityHidden(true)
                ForEach(AltArcVU.marks, id: \.self) { m in
                    Text(m > 0 ? "+\(Int(m))" : "\(Int(m))")
                        .font(PrecisionHUD.digits(11, .semibold))
                        .foregroundStyle(paletteWatch.textPrimary)
                        .fixedSize()
                        .position(AltArcVU.point(g, degrees: AltArcVU.angle(m), r: 1.1))
                        .accessibilityHidden(true)
                }
                // Drawn in the same order as before: arc, marks, needle, caption.
                AltVUNeedle(meter: meter, caption: caption, hud: paletteWatch.hud)
                Text(caption).font(.system(size: 20, weight: .semibold)).foregroundStyle(paletteWatch.textPrimary)
                    .position(x: 18, y: 18)
                    .accessibilityHidden(true)
            }
        }
        .clipped()
    }
}

/// The VU needle: the only part of `AltArcVU` that observes the meter.
private struct AltVUNeedle: View {
    @ObservedObject var meter: ChannelMeter
    let caption: String
    /// Precision Dark: a glowing arc along the scale up to the level, and a short tip.
    var hud = false

    var body: some View {
        let level = caption == "L" ? meter.vuLeftDecibels : caption == "R" ? meter.vuRightDecibels : meter.vuDecibels
        let hud = self.hud
        Canvas { ctx, size in
            let g = AltArcVU.geometry(size)
            let deg = AltArcVU.angle(level)
            if hud {
                let start = -AltArcVU.sweep / 2
                var arc = Path()
                let steps = 24
                for i in 0...steps {
                    let p = AltArcVU.point(g, degrees: start + (deg - start) * Double(i) / Double(steps), r: 0.8)
                    if i == 0 { arc.move(to: p) } else { arc.addLine(to: p) }
                }
                let color = AltShell.meterColor(decibels: level)
                PrecisionHUD.glow(ctx, arc, color, width: 2)
                var tip = Path()
                tip.move(to: AltArcVU.point(g, degrees: deg, r: 0.72))
                tip.addLine(to: AltArcVU.point(g, degrees: deg, r: 1.0))
                ctx.stroke(tip, with: .color(color), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            } else {
                var p = Path()
                p.move(to: AltArcVU.point(g, degrees: deg, r: 0.25))
                p.addLine(to: AltArcVU.point(g, degrees: deg, r: 1.0))
                ctx.stroke(p, with: .color(AltShell.needle), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Meter \(caption)")
        .accessibilityValue(String(format: "%.0f dB", level))
    }
}
