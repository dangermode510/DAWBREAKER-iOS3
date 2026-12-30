// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Shared pieces of the shell bars
//
// The top bar (AltTopBar) and the bottom bar (AltViewBar) live in UI/AltShell.swift; this file
// holds what they share: the LCD position text, the bottom bar's measurements, the tempo
// slider and Tap Tempo, the DSP lamp and the project / count-in menus.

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

/// Clearance for bottom-floating window controls. Pure geometry: no navigation bar
/// is drawn and no height is taken from the tracks, mixer, piano roll or Projects.
/// When a keyboard is open, controls float ABOVE the playable surface.
enum FloatingControlClearance {
    // Keep glass controls close to the bottom edge or the top of a dock. The
    // home-indicator safe area is still respected on every device.
    static let edgeGap: CGFloat = 4

    static func bottom(homeInset: CGFloat, playSurfaceHeight: CGFloat = 0,
                       dockBarHeight: CGFloat = 0, quickTrackHeight: CGFloat = 0) -> CGFloat {
        // Quick Track is a true dock: the buttons should hover ABOVE its cards,
        // not cover the instrument or effect controls. A Mixer below Quick Track
        // is included in quickTrackHeight by the workspace layout.
        // Measured from the screen's very bottom edge (the row ignores the bottom safe area):
        // a dock already reaches that edge, so only a bare bottom adds the home-indicator strip.
        let aboveDocks = max(0, quickTrackHeight)
        if playSurfaceHeight > 0 {
            return aboveDocks + max(0, playSurfaceHeight) + max(0, dockBarHeight) + edgeGap
        }
        if aboveDocks > 0 { return aboveDocks + edgeGap }
        return max(0, homeInset) + edgeGap
    }
}

/// Where each group of floating window keys starts (x of its leading edge) in a row `width`
/// wide. Pure geometry (self-test R FLOATING NAV, tools/floatingnav). The groups rest where the
/// row's two flexible gaps put them; the left group slides right of the side panels
/// (`leftPanels`, 0 when none is open) and pushes the centre group only if it would reach it.
enum FloatingKeyLayout {
    struct Placement: Equatable {
        var left: CGFloat
        var center: CGFloat
        var right: CGFloat
    }

    static let minGap: CGFloat = 8

    /// Space required for all three groups with two clear gaps.
    static func requiredWidth(groupWidth: CGFloat, keyWidth: CGFloat, inset: CGFloat) -> CGFloat {
        2 * inset + 2 * groupWidth + keyWidth + 4 * minGap
    }

    static func fits(width: CGFloat, groupWidth: CGFloat, keyWidth: CGFloat,
                     inset: CGFloat, leftPanels: CGFloat) -> Bool {
        width - max(0, leftPanels) >= requiredWidth(groupWidth: groupWidth, keyWidth: keyWidth, inset: inset)
    }

    /// `groupWidth`: the left and centre groups (three keys each); `keyWidth`: the right key;
    /// `inset`: the row's side margin. Callers use a scrollable row when the clear workspace won't fit.
    static func place(width: CGFloat, groupWidth: CGFloat, keyWidth: CGFloat,
                      inset: CGFloat, leftPanels: CGFloat) -> Placement {
        let free: CGFloat = width - 2 * inset - 2 * groupWidth - keyWidth
        let gap: CGFloat = max(minGap, free / 2)
        let right: CGFloat = width - inset - keyWidth
        let farthestLeft = max(inset, right - 2 * groupWidth - 4 * minGap)
        let left: CGFloat = min(inset + max(0, leftPanels), farthestLeft)
        let resting: CGFloat = min(inset + groupWidth + gap, right - 2 * minGap - groupWidth)
        let pushed: CGFloat = max(resting, left + groupWidth + 2 * minGap)
        let center: CGFloat = min(pushed, right - 2 * minGap - groupWidth)
        return Placement(left: left, center: center, right: right)
    }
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

// MARK: - Tempo slider (in the BPM spot of the display)

/// The tempo's drag: each 2 pt of travel is 1 BPM (whole numbers while dragging; a decimal
/// tempo moves by whole BPM from where it was), so a short drag is fine control and a long one
/// sweeps the range. A touch that moves less than `tapSlop` points is a tap (Tap to Tempo).
enum TempoSlider {
    /// Movement (points) under which a touch is a tap, not a drag.
    static let tapSlop: CGFloat = 4
    /// Points of drag per BPM.
    static let pointsPerBPM: Double = 2

    /// The tempo a drag of `dx` points gives, starting from `start` (clamped, whole BPM steps).
    static func tempo(start: Double, dx: Double) -> Double {
        let steps = (dx / pointsPerBPM).rounded()
        return min(max(start + steps, Session.tempoRange.lowerBound), Session.tempoRange.upperBound)
    }
}

/// The tempo's one drag, on the top bar's BPM readout. One gesture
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
            .helpTag("Tempo")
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
/// a 20…400 rotary wheel, −1 / −0.1 / +0.1 / +1 nudges, ½× / 2×, and a field to type a tempo. Every change is one
/// undo step and the engine follows at once. Flat palette surfaces, no glow.
struct TapTempoPanel: View {
    /// A two-finger trackpad / mouse scroll passing over never takes this drag (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @State private var wheelGate = PressGate()
    @State private var wheelStart: Double?
    @State private var wheelLastAngle: Double?
    @State private var wheelDegrees = 0.0
    @State private var wheelDidEdit = false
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

    /// Whole-BPM wheel adjustment, clamped to 20…400 (also exercised by existing transport tests).
    static func sliderTempo(_ v: Double) -> Double {
        min(max(v.rounded(), Session.tempoRange.lowerBound), Session.tempoRange.upperBound)
    }

    var body: some View {
        let t = session.project.tempo
        VStack(spacing: 12) {
            // Edit the large LCD itself; the BPM label is not part of the input.
            HStack(alignment: .center, spacing: 6) {
                TextField("BPM", text: $entry)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .font(.system(size: 40, weight: .medium, design: .monospaced))
                    .foregroundStyle(Hardware.lcdInk)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 5).strokeBorder(Hardware.accent.opacity(entryFocused ? 0.9 : 0.35), lineWidth: 1))
                    .focused($entryFocused)
                    .submitLabel(.done)
                    .onSubmit(applyEntry)
                    .onChange(of: entry) { value in
                        let clean = Self.numericEntry(value)
                        if clean != value { entry = clean }
                        invalidEntry = false
                    }
                    .accessibilityLabel("Tempo in BPM")
                Text("BPM").font(.system(size: 14, weight: .semibold)).foregroundStyle(Hardware.textSecondary)
                HardwareKey(title: "SET", highlighted: entryFocused, width: 52, height: 44, tint: Hardware.accent, action: applyEntry)
                    .accessibilityLabel("Set typed tempo")
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 64)
            .background(RoundedRectangle(cornerRadius: 6).fill(Analog.navyGlass))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(invalidEntry ? Analog.recordRed : Color.clear, lineWidth: 1.5))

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

            // Relative rotary jog wheel. Crossing the ±180° seam does not jump the tempo.
            // It only writes when the displayed value changes; one undo on release.
            HStack(spacing: 14) {
                Text("20").font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Hardware.textSecondary)
                Spacer(minLength: 0)
                ZStack {
                    Circle().fill(Hardware.textSecondary.opacity(0.12))
                    Circle().strokeBorder(Hardware.textSecondary.opacity(0.28), lineWidth: 1)
                    ForEach(0..<36, id: \.self) { i in
                        Capsule()
                            .fill(i % 3 == 0 ? Hardware.textSecondary.opacity(0.75) : Hardware.textSecondary.opacity(0.35))
                            .frame(width: 1.5, height: i % 3 == 0 ? 7 : 4)
                            .offset(y: -43)
                            .rotationEffect(.degrees(Double(i) * 10))
                    }
                    Circle().fill(Analog.navyGlass).padding(15)
                    Circle().strokeBorder(Hardware.textSecondary.opacity(0.25), lineWidth: 1).padding(15)
                    Image(systemName: "dial.medium")
                        .font(.system(size: 25, weight: .medium))
                        .foregroundStyle(Hardware.textSecondary)
                        .accessibilityHidden(true)
                    Capsule().fill(Hardware.accent)
                        .frame(width: 4, height: 12)
                        .offset(y: -35)
                        .rotationEffect(.degrees(-135 + (t - 20) / 380 * 270))
                }
                .frame(width: 100, height: 100)
                .contentShape(Circle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        guard wheelGate.admit(g.startLocation) else { return }
                        let dx = Double(g.location.x - 50)
                        let dy = Double(g.location.y - 50)
                        // The center has no useful angle; re-anchor after crossing it.
                        guard dx * dx + dy * dy >= 100 else { wheelLastAngle = nil; return }
                        let angle = atan2(dy, dx) * 180 / Double.pi
                        if wheelStart == nil {
                            if entryFocused { applyEntry() }
                            guard !entryFocused else { return }
                            wheelStart = session.project.tempo
                            wheelDegrees = 0
                            wheelDidEdit = false
                            wheelLastAngle = angle
                            return
                        }
                        guard let previous = wheelLastAngle, let start = wheelStart else {
                            wheelLastAngle = angle
                            return
                        }
                        var delta = angle - previous
                        if delta > 180 { delta -= 360 }
                        if delta < -180 { delta += 360 }
                        wheelLastAngle = angle
                        wheelDegrees += delta
                        // Six degrees per BPM; clamp accumulated travel at the endpoints.
                        wheelDegrees = min((Session.tempoRange.upperBound - start) * 6,
                                           max((Session.tempoRange.lowerBound - start) * 6, wheelDegrees))
                        let offset = (wheelDegrees / 6).rounded()
                        let target = start + offset
                        let next = start == start.rounded()
                            ? Self.sliderTempo(target)
                            : min(max(target, Session.tempoRange.lowerBound), Session.tempoRange.upperBound)
                        if next != session.project.tempo {
                            wheelDidEdit = true
                            session.setTempoLive(next, commit: false, announce: false)
                        }
                    }
                    .onEnded { g in
                        guard wheelGate.end(g.startLocation) else { return }
                        finishWheel()
                    })
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Tempo wheel")
                .accessibilityValue(Session.tempoText(t))
                .accessibilityHint("Turn clockwise to increase tempo, counterclockwise to decrease.")
                .accessibilityAdjustableAction { direction in
                    set(session.project.tempo + (direction == .increment ? 1 : -1))
                }
                Spacer(minLength: 0)
                Text("400").font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Hardware.textSecondary)
            }
            Text("TURN TO ADJUST BPM")
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(Hardware.textSecondary)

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

        }
        .padding(16)
        .frame(width: TapTempoPanel.width)
        .background(Hardware.popover.ignoresSafeArea())
        // Whatever moved the tempo (tap, wheel, nudge, the display's drag, undo), the typed field
        // follows, unless you are typing in it right now.
        .onChange(of: session.project.tempo) { newTempo in
            if !entryFocused { entry = Self.entryText(newTempo) }
        }
        .onAppear { entry = Self.entryText(session.project.tempo); session.resetTapTempo() }
        .onDisappear {
            finishWheel()
            session.resetTapTempo()
        }
    }

    private func finishWheel() {
        guard wheelStart != nil else { return }
        wheelStart = nil
        wheelLastAngle = nil
        wheelDegrees = 0
        if wheelDidEdit {
            session.setTempoLive(session.project.tempo, commit: true, announce: false)
        }
        wheelDidEdit = false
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
        entryFocused = false
        if session.tapTempo(announce: false) != nil { entry = Self.entryText(session.project.tempo) }
        taps = session.tapCount()
    }

    private func set(_ bpm: Double) {
        entryFocused = false
        session.setTempo(bpm, announce: false)
        entry = Self.entryText(session.project.tempo)
    }

    private func applyEntry() {
        guard let v = Session.parseTempo(entry) else { invalidEntry = true; return }
        invalidEntry = false
        if v == session.project.tempo {
            entryFocused = false
            entry = Self.entryText(session.project.tempo)
            return
        }
        set(v)
        entryFocused = false
    }

    // Accept only ASCII digits and one decimal separator, including pasted input.
    static func numericEntry(_ text: String) -> String {
        var result = ""
        var decimal = false
        for c in text {
            if "0123456789".contains(c) { result.append(c) }
            else if (c == "." || c == ",") && !decimal { result.append("."); decimal = true }
        }
        return String(result.prefix(8))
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
            Text(health.bufferFrames == health.requestedBufferFrames ? "\(health.bufferFrames) FR" : "\(health.bufferFrames)/\(health.requestedBufferFrames) FR")
                .font(.system(size: ShellType.floor, weight: .semibold, design: .monospaced)).foregroundStyle(health.dspOverloads > 0 ? Analog.recordRed : Hardware.ink.opacity(0.6))
        }
        .frame(width: 62, height: 44)
        .accessibilityLabel("DSP load")
        .accessibilityValue(String(format: "%.1f percent at %d frames, %d missed buffers", pct, health.bufferFrames, health.dspOverloads))
    }
}

// MARK: - Menus both control bars share

/// The project name's menu (both themes): Save, Save As…, Save as Template…, Rename…, New,
/// Templates, All Projects, Export Mix, Immersive, Undo / Redo.
struct ProjectMenuItems: View {
    @EnvironmentObject var session: Session
    @ObservedObject var history: UndoHistory
    @Binding var showOpen: Bool

    var body: some View {
        Button("Save") { if session.save(offerCopyOnRefusal: true) { session.flash("SAVED") } }
        Button("Save As…") { session.savingProjectAs = true }
        Button("Save as Template…") { session.templateWindowOpen = true }
        Button("Rename…") { session.renamingProject = true }
        Button("Save Version…") { session.savingVersion = true }
        Button("Versions…") { session.save(); session.versionsWindowOpen = true }
        Button("New Project") { session.newProject() }
        TemplateMenu()
        Button("All Projects…") { if session.saveBeforeLeaving(offerCopyOnRefusal: true) { showOpen = true } }
        // The guided tour (Model/Session+GetStarted.swift): picks up where it was left.
        Button("Get Started…") { session.startGetStarted(resume: true) }
        Button("DAWBREAKER LIVE…") { session.showLiveLAN() }
        Divider()
        Button("Export Mix…") { session.bounceMix() }
        Button("Collect and Save") { session.collectAndSave() }
        Button("Export Project Package…") { session.exportProjectPackage() }
        ImmersiveMenuItems()
        Divider()
        Button("Undo \(history.undoLabel)") { session.undo() }.disabled(!history.canUndo)
        Button("Redo \(history.redoLabel)") { session.redo() }.disabled(!history.canRedo)
    }
}

/// Templates (Model/ProjectTemplates.swift): a new project from any template, which one new
/// projects start from (one at a time, or none), and deleting one (asks first).
struct TemplateMenu: View {
    @EnvironmentObject var session: Session

    var body: some View {
        let _ = session.templatesVersion
        let store = session.templates
        let names = store.names()
        let current = store.defaultName
        Menu("Templates") {
            Section("New Project From") {
                Button("Empty Project") { session.newProject(template: "") }
                ForEach(names, id: \.self) { name in
                    Button(name) { session.newProject(template: name) }
                }
            }
            Section("Default for New Projects") {
                Button { session.setDefaultTemplate(nil) } label: {
                    MenuCheckedRowLabel(checked: current == nil) { Text("None (Empty Project)") }
                }
                ForEach(names, id: \.self) { name in
                    Button { session.setDefaultTemplate(name) } label: {
                        MenuCheckedRowLabel(checked: current == name) { Text(name) }
                    }
                }
            }
            if !names.isEmpty {
                Menu("Delete Template") {
                    ForEach(names, id: \.self) { name in
                        Button(name, role: .destructive) { session.templatePendingDelete = name }
                    }
                }
            }
            Button("Save as Template…") { session.templateWindowOpen = true }
        }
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
