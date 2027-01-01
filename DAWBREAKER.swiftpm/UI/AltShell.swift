// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - The Alternate layout's shell (Spatial and Precision Dark; UI/ShellTheme.swift)
//
// TOP     ‹ project over ALL PROJECTS · undo, redo · transport · the backlit LCD (position,
//         song time, ‹ tempo ›, metre over key) · Low Latency, Count-in, Metronome, TYPING,
//         DSP · ••• · Settings. Never scrolls: what does not fit goes into •••.
// BOTTOM  Fader · Browser · Inspector on the left, Editors · Plug-ins · Mixer in the middle,
//         Play Surfaces on the right: the seven Play Surface views, as flat keys.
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

/// Flat press feedback: a quick ink change, no scale, elevation or movement.
struct ShellKeyPress: ButtonStyle {
    static let darken = -0.10
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let down = configuration.isPressed
        configuration.label
            .brightness(down ? Self.darken : 0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: down)
    }
}

extension View {
    /// The key press for shell keys: `ShellKeyPress`, in every theme.
    func shellKeyPress() -> some View { buttonStyle(ShellKeyPress()) }
}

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
    var labelUnderIcon = false
    var name: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            AltKeyFace(lit: lit, tint: tint, width: width, height: height, whiteInk: whiteInk) {
                if labelUnderIcon {
                    VStack(spacing: 1) {
                        Image(systemName: icon).font(.system(size: 14, weight: .semibold))
                        Text(name.hasPrefix("Follow playhead") ? "Follow" :
                             (name == "Wide track headers" ? "Headers" : name))
                            .font(.system(size: ShellType.floor, weight: .medium))
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 2)
                } else {
                    Image(systemName: icon).font(.system(size: iconSize, weight: .semibold))
                }
            }
        }
        .shellKeyPress()
        .accessibilityLabel(name)
        .accessibilityAddTraits(lit ? [.isButton, .isSelected] : .isButton)
        // The pointer resting on it says what it does (UI/HelpTip.swift).
        .helpTip(name)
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
                .shellKeyPress()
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

/// A window title ("Tracks", "Mixer", "Piano Roll").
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
        let _ = LagFinder.hit(.topBar)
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
                GlobalHelpKey(width: CGFloat(AltBarFit.edgeWidth(compactPosition: plan.compactPosition)), height: Self.keyHeight)
                AltIconKey(icon: "gearshape", width: CGFloat(AltBarFit.edgeWidth(compactPosition: plan.compactPosition)), height: Self.keyHeight, iconSize: 16, name: "Settings") { showSettings = true }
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
            Button { if !session.waitsForExport("OPENING PROJECTS") { showOpen = true } } label: {
                Image(systemName: "chevron.left").font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(paletteWatch.textPrimary)
                    .frame(width: CGFloat(AltBarFit.chevron), height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("All Projects")
            .helpTip("All Projects")
            if showName {
                Menu {
                    ProjectMenuItems(history: history, showOpen: $showOpen)
                } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 4) {
                            Text(session.project.name).font(.system(size: 16, weight: .bold)).foregroundStyle(paletteWatch.textPrimary).lineLimit(1)
                            if session.lastSaveError != nil { Circle().fill(Analog.recordRed).frame(width: 7, height: 7) }
                        }
                        Text("ALL PROJECTS").font(.system(size: ShellType.floor, weight: .semibold)).kerning(1.8)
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
                    // Right-click / two-finger tap / Control-click: the whole undo history (UI/UndoHistoryMenu.swift).
                    .dawContextMenu { UndoHistoryList(history: history) }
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
                .shellKeyPress()
                .accessibilityLabel(st.playing ? "Pause" : "Play")
                .helpTip(st.playing ? "Pause" : "Play")
            }
            // Publish the exact Play key bounds, independent of its playing/paused state.
            // This is geometry only; Add Track never calls togglePlay.
            .anchorPreference(key: NewTrackPlayAnchorKey.self, value: .bounds) { $0 }
            if plan.has(.record) {
                Button { session.recordButton() } label: {
                    AltKeyFace(lit: session.takeInProgress, tint: Analog.recordRed.opacity(0.35), width: Self.keyWidth, height: Self.keyHeight, whiteInk: true) {
                        Circle().fill(Analog.recordRed).frame(width: 14, height: 14)
                            .overlay(Circle().strokeBorder(Color.white.opacity(session.isArmed ? 0.9 : 0), lineWidth: 2))
                    }
                }
                .shellKeyPress()
                .accessibilityLabel(session.isArmed ? "Record, armed" : "Record")
                .helpTip("Record")
                .dawContextMenu { Button("Capture as Recording (Shift-R)") { session.captureRecording() } }
                .tourSpot(.record)
            }
            if plan.has(.capture) {
                CaptureKey(live: session.flashbackLive) { ready in
                    AltKeyFace(width: Self.keyWidth, height: Self.keyHeight) { CaptureGlyph(ready: ready, size: 16) }
                }
                .helpTip("Capture")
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
                    Text("MODE").font(.system(size: ShellType.floor, weight: .bold)).kerning(0.6).opacity(0.7).lineLimit(1).fixedSize()
                }
            }
        }
        .shellKeyPress()
        .accessibilityLabel("Playback mode")
        .accessibilityValue(mode.title)
        .helpTip("Playback mode")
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
                    TransportReader(clock.readoutPosition) { t in
                        let _ = LagFinder.hit(.lcd)
                        LCDSegmentText(text: ShellTopBarLCD.position(beats: t.positionBeats, beatsPerBar: t.beatsPerBar),
                                       template: "888:88:888", digitHeight: plan.compactPosition ? 17 : 23)
                    }
                }
                if plan.has(.lcdTime) {
                    LCDRule()
                    lcdField(.lcdTime, plan, legend: "TIME") {
                        TransportReader(clock.readoutPosition) { t in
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
            .helpTip("Key")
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
            if plan.has(.dsp) { HealthReader(clock.engineHealth) { h in DSPLoadLamp(health: h) }.helpTip("DSP load") }
        }
    }

    /// Low Latency Mode (Settings › App › Recording): lit while on. While an input is heard,
    /// the live processing path is used; the chosen buffer and plug-in states stay unchanged.
    private var lowLatencyKey: some View {
        let on = appSettings.lowLatencyMode
        return AltIconKey(icon: "gauge.with.dots.needle.67percent", lit: on, width: Self.keyWidth, height: Self.keyHeight, iconSize: Self.glyph,
                          name: "Low Latency Mode") { session.toggleLowLatencyMode() }
            .accessibilityValue(on ? "On" : "Off")
            .dawContextMenu { Text("Low Latency Mode: use live processing for played instruments and heard inputs; keep the chosen I/O buffer") }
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
        .helpTip("Count-in")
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
        .helpTip("Metronome")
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

    /// Musical typing: letters play notes on the selected track; off = shortcuts. TYPING over a
    /// lamp, like the console. The lamp shows the state; Caps Lock is the switch.
    private var typingKey: some View {
        let on = session.editorTypingOn
        return Button { session.typingKeyHint() } label: {
            AltKeyFace(width: CGFloat(AltBarFit.width(.typing)), height: Self.keyHeight) {
                VStack(spacing: 4) {
                    Text("TYPING").font(.system(size: ShellType.floor, weight: .bold)).kerning(0.6).lineLimit(1).fixedSize()
                    Circle().fill(on ? Analog.midiGreen : Analog.midiGreen.opacity(0.18)).frame(width: 7, height: 7)
                }
            }
        }
        .shellKeyPress()
        .accessibilityLabel("Musical typing")
        .accessibilityValue(on ? "On" : "Off")
        .helpTip("Musical typing")
        .tourSpot(.typing)
    }

    // MARK: ••• (what did not fit)

    private func overflowKey(_ plan: AltBarPlan) -> some View {
        Menu {
            overflowItems(plan)
        } label: {
            AltKeyFace(width: CGFloat(AltBarFit.edgeWidth(compactPosition: plan.compactPosition)), height: Self.keyHeight) {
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
        if hidden.contains(.capture) {
            Button("Capture as Recording") { session.captureRecording() }
            Button { session.toggleStepInput() } label: {
                if session.stepInputOn { MenuCheckedLabel("Step Recording") } else { Text("Step Recording") }
            }
        }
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
            Button { session.typingKeyHint() } label: {
                if session.editorTypingOn { MenuCheckedLabel("Musical Typing (Caps Lock)") } else { Text("Musical Typing (Caps Lock)") }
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
        .helpTip(name)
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

// MARK: - Floating window controls
//
// This is NOT a dock/bar: seven separate glass circles, with no full-width fill or
// reserved vertical space. RootView lays this on top of the full-bleed workspace; the
// Projects page has none. Each circle is the theme's own soft surface (`NeuCircle`): painted
// glass in Spatial, never a live blur, so the arrangement moving under it costs no frames.

// Only this small view observes navigation visibility. Pointer movement publishes
// only on a group boundary; keyboard changes publish only on down/up.
final class FloatingNavVisibility: ObservableObject {
    static let shared = FloatingNavVisibility()
    enum Group: CaseIterable { case left, center, right }
    @Published private(set) var hovered: Set<Group> = []
    @Published private(set) var held: Set<String> = []
    /// Groups a pop-up window overlaps: hidden, so the keys and handles sit behind windows.
    @Published private(set) var covered: Set<Group> = []
    @Published private(set) var touchGroup: Group?
    private var frames: [Group: CGRect] = [:]
    private var windowFrames: [CGRect] = []
    private var point: CGPoint?
    static let keys: Set<String> = ["y", "i", "v", "e", "b", "x", "p"]

    func frame(_ frame: CGRect, group: Group) {
        frames[group] = frame
        resolve()
    }
    func revealTouch(_ group: Group) {
        if touchGroup != group { touchGroup = group }
    }
    func dismissTouch() {
        if touchGroup != nil { touchGroup = nil }
    }
    /// The existing window-level touch probe observes this without consuming the press.
    func dismissTouchOutside(_ point: CGPoint) {
        guard let group = touchGroup else { return }
        if frames[group]?.contains(point) != true { dismissTouch() }
    }
    func moved(_ p: CGPoint?) {
        point = p
        resolve()
    }
    private func resolve() {
        let next = Set(frames.compactMap { group, frame in
            point.map { frame.insetBy(dx: -18, dy: -18).contains($0) } == true ? group : nil
        })
        if next != hovered { hovered = next }
        let under = Set(frames.compactMap { group, frame in
            windowFrames.contains { $0.intersects(frame) } ? group : nil
        })
        if under != covered { covered = under }
    }
    /// Where the pop-up windows are now (UI/FloatingWindowStack.swift), in global points.
    func windows(_ rects: [CGRect]) {
        guard rects != windowFrames else { return }
        windowFrames = rects
        resolve()
    }
    /// A key shown by its letter stays this long after the letter comes up.
    static let keyLinger: Double = 0.5
    /// Letters down now (`held` also keeps each one for `keyLinger` after it comes up).
    private var down: Set<String> = []
    private var lingerWork: [String: DispatchWorkItem] = [:]

    func keyDown(_ key: String) {
        guard Self.keys.contains(key) else { return }
        lingerWork.removeValue(forKey: key)?.cancel()
        down.insert(key)
        if !held.contains(key) { held.insert(key) }
    }
    /// The letter came up: its key hides `keyLinger` later (pressing it again keeps it shown).
    func keyUp(_ key: String) {
        guard down.remove(key) != nil else { return }
        lingerWork[key]?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.lingerWork[key] = nil
            if !self.down.contains(key), self.held.contains(key) { self.held.remove(key) }
        }
        lingerWork[key] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.keyLinger, execute: work)
    }
    /// The keyboard went away (focus lost, the app left the front): every letter counts as up.
    func clearKeys() {
        for key in down { keyUp(key) }
    }
    /// The keys left the screen: nothing stays shown.
    func reset() {
        lingerWork.values.forEach { $0.cancel() }
        lingerWork.removeAll()
        down.removeAll()
        if !held.isEmpty { held.removeAll() }
        frames.removeAll()
        dismissTouch()
        moved(nil)
    }
}

private struct FloatingNavFrame: ViewModifier {
    let group: FloatingNavVisibility.Group
    func body(content: Content) -> some View {
        content.background {
            GeometryReader { g in
                Color.clear
                    .onAppear { FloatingNavVisibility.shared.frame(g.frame(in: .global), group: group) }
                    .onChange(of: g.frame(in: .global)) { FloatingNavVisibility.shared.frame($0, group: group) }
            }
            .allowsHitTesting(false)
        }
    }
}

struct AltViewBar: View {
    @ObservedObject private var visibility = FloatingNavVisibility.shared
    @Environment(\.tourSpotShown) private var tourSpotShown
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session

    // An invisible 60 pt placement lane: the 54/48 pt circles sit on its floor, so their lower
    // edge is the clearance line (RootView), with no bar drawn and no hit target shrunk.
    static let height: CGFloat = 60
    static let buttonDiameter: CGFloat = 54
    static let compactDiameter: CGFloat = 48
    private static let revealDuration: Double = 0.10
    private static let hideDuration: Double = 0.05
    static let edgeGap: CGFloat = FloatingControlClearance.edgeGap

    /// The right edge of the side panels open on the left (Library or Inspector, then the Fader
    /// window; `Session.sidePanelsRight`), 0 when none is: the left keys sit just right of it.
    let leftPanels: CGFloat

    init(leftPanels: CGFloat = 0) {
        self.leftPanels = leftPanels
    }

    private var ink: Color { paletteWatch.textPrimary }
    private var litInk: Color { paletteWatch.accent }

    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.width < 760 ||
                !FloatingKeyLayout.fits(width: geometry.size.width, groupWidth: 3 * Self.buttonDiameter + 18,
                                        keyWidth: Self.buttonDiameter, inset: 18, leftPanels: leftPanels)
            let diameter = compact ? Self.compactDiameter : Self.buttonDiameter
            let keyGap: CGFloat = compact ? 5 : 9
            let groupWidth = 3 * diameter + 2 * keyGap
            let inset: CGFloat = compact ? 12 : 18
            let fitsClearWorkspace = FloatingKeyLayout.fits(width: geometry.size.width, groupWidth: groupWidth,
                                                             keyWidth: diameter, inset: inset, leftPanels: leftPanels)

            Group {
                if !fitsClearWorkspace {
                    // Compact workspace: put the seven keys in one scrollable lane across the
                    // window instead of stacking groups on one another beside the side panels.
                    // The lane stays icon-only; touch targets are never scaled.
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 16) {
                            leftKeys(diameter: diameter, gap: keyGap)
                            centerKeys(diameter: diameter, gap: keyGap)
                            playKey(diameter: diameter)
                        }
                        .padding(.horizontal, inset)
                        .frame(minWidth: geometry.size.width, alignment: .center)
                        .frame(height: Self.height, alignment: .bottom)
                    }
                } else {
                    // Each group placed by offset, so the left group sliding aside never resizes
                    // the row or moves the others, and the move animates on the GPU alone.
                    let place = FloatingKeyLayout.place(width: geometry.size.width,
                                                        groupWidth: 3 * diameter + 2 * keyGap,
                                                        keyWidth: diameter,
                                                        inset: compact ? 12 : 18,
                                                        leftPanels: leftPanels)
                    ZStack(alignment: .bottomLeading) {
                        leftKeys(diameter: diameter, gap: keyGap).offset(x: place.left)
                        centerKeys(diameter: diameter, gap: keyGap).offset(x: place.center)
                        playKey(diameter: diameter).offset(x: place.right)
                    }
                    // Circles sit on the lane's floor: their lower edge is the clearance line.
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                }
            }
        }
        .frame(height: Self.height)
        // Deliberately no background, material strip, rectangle, or hit-test surface
        // between the circles: touches there belong to the arrangement underneath.
        .accessibilityElement(children: .contain)
        .onDisappear { FloatingNavVisibility.shared.reset() }
    }

    private func leftKeys(diameter: CGFloat, gap: CGFloat) -> some View {
        HStack(spacing: gap) {
            key("folder", shortcut: "y", group: .left, lit: session.browserVisible, name: "Library", diameter: diameter, spot: .libraryKey) {
                session.toggleBrowser()
            }
            key("info.circle", shortcut: "i", group: .left, lit: session.inspectorVisible, name: "Inspector", diameter: diameter, spot: .inspectorKey) {
                session.toggleInspector()
            }
            key("slider.vertical.3", shortcut: "v", group: .left, lit: session.faderDockOpen, name: "Fader", diameter: diameter, spot: .faderKey) {
                session.faderDockOpen.toggle()
            }
        }
        .modifier(FloatingNavFrame(group: .left))
        .overlay(alignment: .center) { revealHandle(.left) }
    }

    private func centerKeys(diameter: CGFloat, gap: CGFloat) -> some View {
        HStack(spacing: gap) {
            key("square.grid.2x2", shortcut: "e", group: .center, lit: session.editorKeyLit, name: "Editors", diameter: diameter, spot: .editorsKey) {
                session.toggleEditor()
            }
            key("powerplug", shortcut: "b", group: .center, lit: session.pluginAreaOpen, name: "Plug-ins", diameter: diameter, spot: .pluginsKey) {
                session.togglePluginArea()
            }
            key("slider.vertical.3", shortcut: "x", group: .center, lit: session.mixerPaneOpen, name: "Mixer", diameter: diameter, spot: .mixerKey) {
                session.toggleMixerPane()
            }
        }
        .modifier(FloatingNavFrame(group: .center))
        .overlay(alignment: .center) { revealHandle(.center) }
    }

    private func playKey(diameter: CGFloat) -> some View {
        key("pianokeys", shortcut: "p", group: .right, lit: session.playSurfaceOpen, name: "Play Surfaces", diameter: diameter, spot: .playSurfaceKey) {
            session.togglePlaySurface()
        }
        .modifier(FloatingNavFrame(group: .right))
        .overlay(alignment: .center) { revealHandle(.right) }
    }

    private func groupVisible(_ group: FloatingNavVisibility.Group) -> Bool {
        tourSpotShown != nil || (!visibility.covered.contains(group) && (visibility.touchGroup == group || visibility.hovered.contains(group)))
    }

    /// A pop-up window overlaps the group: nothing of it draws or takes touches (the tour aside).
    private func underWindow(_ group: FloatingNavVisibility.Group) -> Bool {
        tourSpotShown == nil && visibility.covered.contains(group)
    }

    // Touch-only access: a small handle, not a transparent full-width hit target.
    // A tap reveals its group until a choice, another group, or an explicit dismiss.
    // No timer steals a touch or accessibility focus before a musician can select.
    @ViewBuilder private func revealHandle(_ group: FloatingNavVisibility.Group) -> some View {
        let keys: Set<String> = group == .left ? ["y", "i", "v"] : (group == .center ? ["e", "b", "x"] : ["p"])
        if !underWindow(group) && !groupVisible(group) && visibility.held.isDisjoint(with: keys) {
            Button {
                visibility.revealTouch(group)
            } label: {
                Capsule().fill(paletteWatch.textSecondary.opacity(0.5))
                    .frame(width: 22, height: 3)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Reveal \(group == .left ? "library controls" : group == .center ? "editor controls" : "play surfaces")")
        }
    }

    private func key(_ icon: String, shortcut: String, group: FloatingNavVisibility.Group, lit: Bool, name: String, diameter: CGFloat,
                     spot: TourSpot, action: @escaping () -> Void) -> some View {
        let visible = groupVisible(group) || (!underWindow(group) && visibility.held.contains(shortcut))
        return Button {
            action()
            visibility.dismissTouch()
        } label: {
            Image(systemName: icon)
                .font(.system(size: diameter <= Self.compactDiameter ? 19 : 21, weight: .regular))
                .foregroundStyle(lit ? litInk : ink)
                .frame(width: diameter, height: diameter)
                .background {
                    // A lit key is pressed in, with an accent ring; an unlit one floats raised.
                    NeuCircle(style: lit ? .inset : .raised, fill: paletteWatch.control, depth: 3)
                        .overlay {
                            if lit { Circle().strokeBorder(litInk.opacity(0.82), lineWidth: 1.5).padding(1.5) }
                        }
                }
                .contentShape(Circle())
        }
        .shellKeyPress()
        .hoverEffect(.lift)
        .accessibilityLabel(name)
        .accessibilityValue(lit ? "Shown" : "Hidden")
        .accessibilityAddTraits(lit ? .isSelected : [])
        .accessibilityAction(.escape) { visibility.dismissTouch() }
        .helpTip(name)
        .dawContextMenu { Text(name) }
        .tourSpot(spot)
        .opacity(visible ? 1 : 0)
        .allowsHitTesting(visible)
        .accessibilityHidden(!visible)
        .animation(reduceMotion ? nil : .easeOut(duration: visible ? Self.revealDuration : Self.hideDuration), value: visible)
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
    static let capHeight: CGFloat = 26
    static let capWidth: CGFloat = 26
    @State private var dragStart: Double? = nil

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let travel = max(1, h - AltFader.capHeight)
            let pos = CGFloat(LongFader.position(forDecibels: decibels))
            let hud = paletteWatch.hud
            ZStack(alignment: .top) {
                Capsule().fill(Color.black.opacity(0.24))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
                    .frame(width: hud ? 4 : 8)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity)
                if hud {
                    // Precision Dark: the travel below the cap glows in the accent.
                    AltFaderTravel(length: max(0, h - 6 - (travel * (1 - pos) + AltFader.capHeight / 2)), color: paletteWatch.accent)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, 6)
                }
                RoundedRectangle(cornerRadius: 9).fill(paletteWatch.crayon ? paletteWatch.accent.opacity(0.8) : paletteWatch.control)
                    .crayonGrain(RoundedRectangle(cornerRadius: 9), active: paletteWatch.crayon && !paletteWatch.strongEdges)
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(paletteWatch.textSecondary.opacity(0.48), lineWidth: 1))
                    .overlay(Capsule().fill(paletteWatch.crayon ? paletteWatch.accentInk : hud ? paletteWatch.accent : paletteWatch.textPrimary).frame(width: AltFader.capWidth * 0.56, height: hud ? 2 : 3))
                    .frame(width: AltFader.capWidth, height: AltFader.capHeight)
                    .offset(y: travel * (1 - pos))
            }
            .frame(width: geo.size.width, height: h)
            .contentShape(Rectangle())
            // Trackpad / mouse: the fader pointer (Intelligent Cursor).
            .cursorZone(.fader)
            .gesture(DragGesture(minimumDistance: 1)
                .onChanged { g in
                    guard PressDown.grabMayStart(started: dragStart != nil) else { return }
                    if dragStart == nil { dragStart = LongFader.position(forDecibels: decibels); ToolCursor.shared.controlGrabbed(.fader); onBegin() }
                    decibels = LongFader.decibels(forPosition: (dragStart ?? 0) - Double(g.translation.height / travel))
                }
                .onEnded { _ in if dragStart != nil { dragStart = nil; onEnd() } })
            .onTapGesture(count: 2) { onBegin(); decibels = 0; onEnd() }
            .optionClickReset { onBegin(); decibels = 0; onEnd() }
        }
        .frame(width: max(44, AltFader.capWidth + 4))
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

/// The lit segments of `AltSegmentMeter`: layer-drawn (UI/LayerMeters.swift, SegmentLadderView),
/// so a meter tick moves the segments' layers and never redraws SwiftUI. Rebuilt only for a new
/// theme or meter.
private struct AltMeterLadder: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let meter: ChannelMeter
    let segments: Int

    var body: some View {
        SegmentLadder(meter: meter, segments: segments,
                      mint: paletteWatch.crayon ? Color(red: 0.03, green: 0.49, blue: 0.19) : AltShell.meterMint,
                      amber: paletteWatch.crayon ? Color(red: 0.87, green: 0.47, blue: 0.02) : AltShell.meterAmber,
                      red: paletteWatch.crayon ? Color(red: 0.78, green: 0.10, blue: 0.15) : AltShell.meterRed)
    }
}

/// The red clip lamp on top of a ladder (tap to clear). Watches only the meter's clip light,
/// which changes when it comes on or is cleared, never with the level.
private struct AltClipLamp: View {
    let meter: ChannelMeter

    var body: some View { AltClipLampBody(light: meter.clipLight, meter: meter) }
}

private struct AltClipLampBody: View {
    @ObservedObject var light: ClipLightBox
    let meter: ChannelMeter

    var body: some View {
        if light.on {
            Capsule().fill(AltShell.meterRed).frame(width: 22, height: 4).padding(.top, 1)
                .onTapGesture { meter.resetClip() }
                .accessibilityLabel("Clipped. Tap to clear")
        }
    }
}

/// An arc VU on dark glass: -60 … +6 printed round the arc, mint up to 0, amber over, and the
/// orange needle. The needle reads the channel's VU-ballistics level (RMS), never a timer.
///
/// Performance: the arc, its 46 ticks and its printed marks are built once and never observe
/// the meter; the needle is a shape layer the meter moves directly (`LayerVUNeedle`), so a tick
/// never re-runs SwiftUI.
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
                        let ink = paletteWatch.crayon ? (t > overFrom ? Color(red: 0.75, green: 0.22, blue: 0.10) : Color(red: 0.08, green: 0.48, blue: 0.23)) : (t > overFrom ? AltShell.meterAmber : AltShell.meterMint)
                        ctx.stroke(p, with: .color(ink), style: StrokeStyle(lineWidth: long ? 2 : 1.2, lineCap: paletteWatch.crayon ? .round : .butt))
                    }
                }
                .accessibilityHidden(true)
                ForEach(AltArcVU.marks, id: \.self) { m in
                    Text(m > 0 ? "+\(Int(m))" : "\(Int(m))")
                        .font(paletteWatch.crayon ? CrayonShell.lettering(11) : PrecisionHUD.digits(11, .semibold))
                        .foregroundStyle(paletteWatch.textPrimary)
                        .fixedSize()
                        .position(AltArcVU.point(g, degrees: AltArcVU.angle(m), r: 1.1))
                        .accessibilityHidden(true)
                }
                // Drawn in the same order as before: arc, marks, needle, caption.
                // The needle is a shape layer the meter moves itself (UI/LayerNeedles.swift).
                LayerVUNeedle(meter: meter, caption: caption, look: paletteWatch.hud ? .hud : .arc)
                Text(caption).font(.system(size: 20, weight: .semibold)).foregroundStyle(paletteWatch.textPrimary)
                    .position(x: 18, y: 18)
                    .accessibilityHidden(true)
            }
        }
        .clipped()
    }
}

