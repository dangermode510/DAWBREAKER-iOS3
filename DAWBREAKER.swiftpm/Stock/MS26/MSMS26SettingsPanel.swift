// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from MS26. Renamed types: see Stock/MS26/PORT_NOTES.md.
import SwiftUI
import UIKit

// MARK: - INSTRUMENT SETTINGS panel
//
// The ⚙ on the top bar floats this panel over the synth, inside MS26's own view (in a host,
// inside the plug-in's window only). It replaces the old system Form sheet. Every setting the
// sheet had is here, bound to the same state:
//
//   FACEPLATE     MS26Faceplate.storageKey (the one the whole synth reads)
//   TEXT SIZE     MS26TextSize.storageKey, its range, step and default
//   HELP BUBBLES  MS26Help.secondsKey, its range and default
//   MOTION        MS26Tilt.storageKey (tilt swings the cords and moves the knob shadows)
//   VOICE MODE    AudioEngineHost.isPolyphonic / setPolyphonic
//   PERFORMANCE   the engine's own CPU and memory readouts (its 4-second sampler; nothing
//                 new polls), and in the app the buffer, the actual I/O buffer, RESTART AUDIO
//   MIDI          MIDIManager.statusText; in the app also its inputs and RESCAN MIDI
//   PATCH CONTROLS, SAVED V2 MODULATION (only for presets that have it), ABOUT THIS BUILD
//   PANIC         AudioEngineHost.panic(), the same call as the top bar's PANIC key
//
// Changes are live (no Apply / Cancel). The panel is the same size and layout on both
// faceplates; only the finish changes (MS26RouterSkin, shared with the PATCH ROUTER menu, on
// the faceplate's own plate art). It holds no timers and no animation, and nothing here runs
// on the audio thread.

/// Put over a whole screen (outside its faceplate scaling). Draws nothing while it is shut.
struct MS26SettingsPanelHost: View {
    @Binding var isPresented: Bool
    let engine: AudioEngineHost
    let midi: MIDIManager

    var body: some View {
        ZStack {
            if isPresented {
                MS26SettingsPanel(isPresented: $isPresented, engine: engine, midi: midi)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.14), value: isPresented)
    }
}

struct MS26SettingsPanel: View {
    @Binding var isPresented: Bool
    @ObservedObject var engine: AudioEngineHost
    @ObservedObject var midi: MIDIManager
    @AppStorage(MS26Faceplate.storageKey) private var faceplate = MS26Faceplate.original
    @AppStorage(MS26TextSize.storageKey) private var textSize = MS26TextSize.standard
    @AppStorage(MS26Help.secondsKey) private var helpSeconds = MS26Help.defaultSeconds
    @AppStorage(MS26Tilt.storageKey) private var tiltEnabled = false
    @AccessibilityFocusState private var titleFocused: Bool
    /// The panel's own reading text follows the iPad's Dynamic Type (not Settings > Text size,
    /// which is for the faceplate).
    @ScaledMetric(relativeTo: .body) private var bodySize: CGFloat = 17

    /// The panel's largest size; smaller windows (a plug-in window, Split View) get a smaller
    /// panel with the same layout, and below `twoColumns` its sections stack and scroll.
    private static let maxWidth: CGFloat = 960
    private static let maxHeight: CGFloat = 740
    private static let twoColumns: CGFloat = 760
    private static let margin: CGFloat = 14

    private var skin: MS26RouterSkin { MS26RouterSkin(faceplate) }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                // Takes every touch outside the panel; only DONE (or the escape gesture) closes it.
                Color.black.opacity(0.42)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture {}
                    .accessibilityHidden(true)

                panel
                    .frame(width: min(Self.maxWidth, max(0, geo.size.width - Self.margin * 2)),
                           height: min(Self.maxHeight, max(0, geo.size.height - Self.margin * 2)))
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .onAppear {
            // After the fade-in, so VoiceOver lands on the title rather than the screen behind.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { titleFocused = true }
        }
    }

    private func close() { isPresented = false }

    // MARK: Frame

    private var panel: some View {
        VStack(spacing: 0) {
            header
            groove
            GeometryReader { room in
                ScrollView(.vertical) {
                    VStack(spacing: 14) {
                        if room.size.width >= Self.twoColumns {
                            HStack(alignment: .top, spacing: 14) {
                                leftColumn.frame(maxWidth: .infinity, alignment: .top)
                                rightColumn.frame(maxWidth: .infinity, alignment: .top)
                            }
                        } else {
                            leftColumn
                            rightColumn
                        }
                        patchControls
                        if engine.hasLegacyModulation { legacyModulation }
                        about
                    }
                    .padding(.horizontal, 22)
                    .padding(.vertical, 16)
                    .frame(width: room.size.width)
                }
                .scrollIndicators(.visible)
            }
            groove
            footer
        }
        .background(plate)
        .overlay(alignment: .topLeading) { RouterScrew(skin: skin).padding(10) }
        .overlay(alignment: .topTrailing) { RouterScrew(skin: skin).padding(10) }
        .overlay(alignment: .bottomLeading) { RouterScrew(skin: skin).padding(10) }
        .overlay(alignment: .bottomTrailing) { RouterScrew(skin: skin).padding(10) }
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(skin.bevelLight, lineWidth: 1.5).padding(1.5).allowsHitTesting(false))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(skin.panelEdge, lineWidth: 2).allowsHitTesting(false))
        .shadow(color: .black.opacity(0.65), radius: 22, y: 12)
        .contentShape(RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { close() }
    }

    private var plate: some View {
        Image(skin.plateArt)
            .resizable(capInsets: EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14), resizingMode: .stretch)
            .overlay(skin.plateTint)
    }

    private var groove: some View {
        VStack(spacing: 0) {
            skin.grooveDark.frame(height: 1)
            skin.grooveLight.frame(height: 1)
        }
        .padding(.horizontal, 6)
        .accessibilityHidden(true)
    }

    private var header: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 0) {
                Text("MS26")
                    .font(.custom("AvenirNextCondensed-Bold", size: 34))
                    .tracking(1.6)
                    .accessibilityHidden(true)
                Text("INSTRUMENT SETTINGS")
                    .font(.custom("AvenirNextCondensed-DemiBold", size: 19))
                    .tracking(1.2)
                    .accessibilityLabel("MS26 instrument settings")
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityFocused($titleFocused)
            }
            .foregroundStyle(skin.ink)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            Spacer(minLength: 0)
            Button(action: close) {
                RouterKeyLabel(title: "DONE", lens: nil, ink: skin.keyInk, size: 20)
            }
            .buttonStyle(RouterKeyStyle(skin: skin))
            .frame(width: 96, height: 48)
            .accessibilityLabel("Done")
            .accessibilityHint("Closes instrument settings")
        }
        .padding(.leading, 34)
        .padding(.trailing, 30)
        .padding(.top, 18)
        .padding(.bottom, 12)
    }

    private var footer: some View {
        HStack(spacing: 16) {
            Button { engine.panic() } label: {
                RouterKeyLabel(title: "PANIC", lens: true, ink: skin.alert, size: 21, bold: true)
            }
            .buttonStyle(RouterKeyStyle(skin: skin))
            .frame(width: 150, height: 50)
            .accessibilityLabel("Panic: stop the sequencer and all notes")
            Text("STOP SEQUENCER + ALL NOTES")
                .font(.custom("AvenirNextCondensed-DemiBold", size: 17))
                .tracking(1)
                .foregroundStyle(skin.caption)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .accessibilityHidden(true)
            Spacer(minLength: 0)
        }
        .padding(.leading, 34)
        .padding(.trailing, 30)
        .padding(.vertical, 12)
    }

    // MARK: Columns

    private var leftColumn: some View {
        VStack(spacing: 14) {
            faceplateSection
            textSizeSection
            helpSection
            motionSection
        }
    }

    private var rightColumn: some View {
        VStack(spacing: 14) {
            voiceModeSection
            performanceSection
            midiSection
        }
    }

    // MARK: FACEPLATE

    private var faceplateSection: some View {
        MS26SettingsSection(title: "FACEPLATE", skin: skin) {
            // Two keys a row, every finish the same size and place (more finishes add rows).
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(MS26Faceplate.allCases) { finish in
                    let on = finish == faceplate
                    Button {
                        guard !on else { return }
                        UISelectionFeedbackGenerator().selectionChanged()
                        faceplate = finish
                    } label: {
                        RouterKeyLabel(title: finish.rawValue.uppercased(), lens: on, ink: on ? skin.alert : skin.keyInk, size: 20)
                    }
                    .buttonStyle(RouterKeyStyle(skin: skin, latched: on))
                    .frame(height: 52)
                    .accessibilityLabel(finish.title)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            reading("Platinum is a free add-on: a brushed platinum panel with chrome knobs. The layout and every control stay the same.")
        }
    }

    // MARK: TEXT SIZE

    private var textSizeSection: some View {
        MS26SettingsSection(title: "TEXT SIZE", skin: skin) {
            HStack(spacing: 10) {
                Text("A")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(skin.ink)
                    .accessibilityHidden(true)
                MS26SettingsFader(value: $textSize, bounds: MS26TextSize.range, step: MS26TextSize.step,
                                  mark: MS26TextSize.standard, skin: skin,
                                  label: "Text size", valueText: MS26TextSize.percentText)
                Text("A")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(skin.ink)
                    .accessibilityHidden(true)
                glassReadout(MS26TextSize.percentText(textSize))
                    .frame(width: 92)
                    .accessibilityHidden(true)
            }

            MS26TextSizePreview()

            // Always shown (dimmed at 100%), so the panel doesn't jump while the fader moves.
            Button { textSize = MS26TextSize.standard } label: {
                RouterKeyLabel(title: "BACK TO 100%", lens: nil, ink: skin.keyInk, size: 18)
            }
            .buttonStyle(RouterKeyStyle(skin: skin))
            .frame(width: 170, height: 44)
            .disabled(MS26TextSize.isStandard(textSize))

            reading(MS26TextSize.helpText)
        }
    }

    // MARK: HELP BUBBLES

    private var helpSection: some View {
        MS26SettingsSection(title: "HELP BUBBLES", skin: skin) {
            HStack(spacing: 10) {
                MS26SettingsFader(value: $helpSeconds, bounds: MS26Help.secondsRange, step: 0.5,
                                  mark: MS26Help.defaultSeconds, skin: skin,
                                  label: "Show each help tip for", valueText: Self.secondsText)
                glassReadout(Self.secondsText(helpSeconds))
                    .frame(width: 92)
                    .accessibilityHidden(true)
            }
            reading("With ? lit (right of REDO), touching a control shows what it does for this long. The control still turns while the bubble is up.")
        }
    }

    private static func secondsText(_ seconds: Double) -> String {
        String(format: "%.1f s", seconds)
    }

    // MARK: MOTION

    private var motionSection: some View {
        MS26SettingsSection(title: "MOTION", skin: skin) {
            HStack(spacing: 10) {
                tiltKey("TILT ON", on: true)
                tiltKey("TILT OFF", on: false)
            }
            reading(UIAccessibility.isReduceMotionEnabled
                    ? "Off while Reduce Motion is on in the iPad's Accessibility settings."
                    : "Tilt the iPad and the patch cords swing toward the low side and the knob shadows follow the light. Lean the screen back on the keyboard hinge and the cords lie down and the shadows pull in; move the iPad and the cords wiggle. The motion sensor only runs while the faceplate is on screen.")
        }
    }

    private func tiltKey(_ title: String, on value: Bool) -> some View {
        let on = tiltEnabled == value
        return Button {
            guard !on else { return }
            UISelectionFeedbackGenerator().selectionChanged()
            tiltEnabled = value
            MS26Tilt.shared.refresh()
        } label: {
            RouterKeyLabel(title: title, lens: on, ink: on ? skin.alert : skin.keyInk, size: 20)
        }
        .buttonStyle(RouterKeyStyle(skin: skin, latched: on))
        .frame(height: 52)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: VOICE MODE

    private var voiceModeSection: some View {
        MS26SettingsSection(title: "VOICE MODE", skin: skin) {
            HStack(spacing: 10) {
                voiceKey("MONO", poly: false)
                voiceKey("POLY", poly: true)
            }
            reading(engine.isPolyphonic
                    ? "POLY mode gives MS26 six independent voices for chords and layered performance."
                    : "MONO mode uses a focused single-note, highest-note-priority response.")
        }
    }

    private func voiceKey(_ title: String, poly: Bool) -> some View {
        let on = engine.isPolyphonic == poly
        return Button {
            guard !on else { return }
            UISelectionFeedbackGenerator().selectionChanged()
            engine.setPolyphonic(poly)
        } label: {
            RouterKeyLabel(title: title, lens: on, ink: on ? skin.alert : skin.keyInk, size: 20)
        }
        .buttonStyle(RouterKeyStyle(skin: skin, latched: on))
        .frame(height: 52)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: PERFORMANCE

    private var performanceSection: some View {
        MS26SettingsSection(title: "PERFORMANCE", skin: skin) {
            // The engine's own readouts: the standalone app's process; built into a host, MS26's
            // own audio work (% of one core). "—" until there is a reading.
            metric("CPU", engine.cpuSampled ? AudioEngineHost.cpuText(engine.cpuPercent) : "—")
            metric("MEMORY", engine.memoryMegabytes > 0 ? "\(Int(engine.memoryMegabytes.rounded())) MB" : "—")

            if engine.isPlugin {
                reading("CPU is MS26's own sound work, as a share of one core. MEMORY is the whole app's. The host sets the buffer (and so the latency).")
            } else {
                metric("ACTUAL I/O BUFFER",
                       "\(engine.actualBufferFrames) frames · \(String(format: "%.1f", engine.actualBufferMilliseconds)) ms")

                Text("BUFFER")
                    .font(.custom("AvenirNextCondensed-DemiBold", size: 18))
                    .tracking(1)
                    .foregroundStyle(skin.ink)
                    .accessibilityAddTraits(.isHeader)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    bufferKey(128, "128 · ULTRA LOW")
                    bufferKey(256, "256 · LOW LATENCY")
                    bufferKey(512, "512 · BALANCED")
                    bufferKey(1024, "1024 · STABLE")
                }
                reading("The buffer is the delay between touching a key and hearing it. Swift Playgrounds runs an unoptimised build, so 512 is the safe choice there. TestFlight and App Store builds run several times faster and play cleanly at 256 or 128.")

                Button { engine.restartAudio() } label: {
                    RouterKeyLabel(title: "RESTART AUDIO", lens: nil, ink: skin.keyInk, size: 18)
                }
                .buttonStyle(RouterKeyStyle(skin: skin))
                .frame(width: 190, height: 44)
            }
        }
    }

    private func bufferKey(_ frames: Int, _ title: String) -> some View {
        let on = engine.preferredBufferFrames == frames
        return Button {
            guard !on else { return }
            UISelectionFeedbackGenerator().selectionChanged()
            engine.setPreferredBufferFrames(frames)
        } label: {
            RouterKeyLabel(title: title, lens: on, ink: on ? skin.alert : skin.keyInk, size: 17)
        }
        .buttonStyle(RouterKeyStyle(skin: skin, latched: on))
        .frame(height: 48)
        .accessibilityLabel("Buffer " + title)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: MIDI

    private var midiSection: some View {
        MS26SettingsSection(title: "MIDI", skin: skin) {
            if engine.isPlugin {
                // In the plug-in, MIDI comes with the host's track.
                glassReadout("HOST TRACK")
                reading(midi.statusText)
            } else {
                glassReadout(midi.statusText)
                ForEach(midi.sourceNames, id: \.self) { name in
                    Text(name)
                        .font(.custom("AvenirNextCondensed-DemiBold", size: bodySize))
                        .foregroundStyle(skin.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button { midi.refresh() } label: {
                    RouterKeyLabel(title: "RESCAN MIDI", lens: nil, ink: skin.keyInk, size: 18)
                }
                .buttonStyle(RouterKeyStyle(skin: skin))
                .frame(width: 170, height: 44)
            }
        }
    }

    // MARK: PATCH CONTROLS, SAVED V2 MODULATION, ABOUT

    private var patchControls: some View {
        MS26SettingsSection(title: "PATCH CONTROLS", skin: skin) {
            reading("Patch Router: tap a jack for the PATCH ROUTER menu (JACKS: connect or unplug), or tap a cord for CABLES (unplug, color, controller patch learn). You can also drag directly from source to destination; compatible targets highlight as you move.")
            reading("Drag an occupied input away from its socket to lift that end of the cable. Drop it on another compatible input to move it, or release off the panel to unplug. An output can feed several inputs, and an input takes up to four cables (drag from the output to add one); they add together, and each has its own depth knob on the expanded router.")
            reading("Double-tap any knob or switch to turn it back to the loaded preset position. Tap the PATCH ROUTER title for the expanded router with a depth knob for every cord.")
            reading("UNDO and REDO (right of the gear) step back and forward through knob, switch, cord, sequencer and preset changes.")
            reading("? (right of REDO) turns HELP on: touch any knob, switch, jack or button, or point at it with a trackpad, and a bubble says what it does while it still works. Tap ? again to turn HELP off.")
        }
    }

    private var legacyModulation: some View {
        MS26SettingsSection(title: "SAVED V2 MODULATION", skin: skin) {
            reading("This older preset also has its original modulation matrix. These routes are preserved separately from the hardware patch sockets.")
            ForEach(engine.legacyRouteDescriptions, id: \.self) { route in
                Text(route)
                    .font(.custom("AvenirNextCondensed-Medium", size: bodySize * 0.85))
                    .foregroundStyle(skin.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button { engine.clearLegacyModulation() } label: {
                RouterKeyLabel(title: "REMOVE V2 MODULATION", lens: nil, ink: skin.keyInk, size: 18)
            }
            .buttonStyle(RouterKeyStyle(skin: skin))
            .frame(width: 250, height: 44)
        }
    }

    private var about: some View {
        MS26SettingsSection(title: "ABOUT THIS BUILD", skin: skin) {
            reading("MS26 0.7.6 Beta (build 53) for iPad (iPadOS 16 or later) · low-latency realtime audio · dual-oscillator PWM · MONO / POLY · 3×12 sequencer · external input follower · microtuning · 200 hand-built factory patches (100 ANALOG + 100 WEST COAST) · ROUTER MEMORY with 20 Patch Router setups · PATCH MEMORY with user banks, favorites, import and export · UNDO / REDO · multi-touch keybed with slides and touch velocity.")
        }
    }

    // MARK: Parts

    /// A paragraph of help on the plate.
    private func reading(_ text: String) -> some View {
        Text(text)
            .font(.custom("AvenirNextCondensed-Medium", size: bodySize))
            .foregroundStyle(skin.caption)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// A name on the plate and its value in a black glass window.
    private func metric(_ title: String, _ value: String) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.custom("AvenirNextCondensed-DemiBold", size: 18))
                .tracking(1)
                .foregroundStyle(skin.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Spacer(minLength: 4)
            glassReadout(value)
                .fixedSize()   // the window hugs its value (RouterGlass is full width otherwise)
        }
        .accessibilityElement(children: .combine)
    }

    /// Red lettering in a recessed black glass window, like the top bar's displays.
    private func glassReadout(_ value: String) -> some View {
        RouterGlass(radius: 4) {
            Text(value)
                .font(.system(size: 19, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(skin.alertOnGlass)
                .shadow(color: MS26Palette.memoryRed.opacity(0.45), radius: 3)
                .lineLimit(2)
                .minimumScaleFactor(0.6)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
        }
    }
}

// MARK: - Section

/// An inset area of the plate: its title, then its controls and help.
private struct MS26SettingsSection<Content: View>: View {
    let title: String
    let skin: MS26RouterSkin
    let content: Content

    init(title: String, skin: MS26RouterSkin, @ViewBuilder content: () -> Content) {
        self.title = title
        self.skin = skin
        self.content = content()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8)
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.custom("AvenirNextCondensed-DemiBold", size: 21))
                .tracking(1.1)
                .foregroundStyle(skin.ink)
                .accessibilityAddTraits(.isHeader)
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(shape.fill(LinearGradient(colors: [skin.trayTop.opacity(0.55), skin.trayBottom.opacity(0.45)],
                                              startPoint: .top, endPoint: .bottom)))
        .overlay(shape.stroke(LinearGradient(colors: [skin.grooveDark, skin.grooveLight], startPoint: .top, endPoint: .bottom),
                              lineWidth: 1)
            .allowsHitTesting(false))
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Fader

/// A horizontal fader: a recessed slot, a metal cap, and a tick at `mark`. A drag moves the cap
/// by how far the finger moved (no jump to the touch point), snapped to `step`. Only a sideways
/// drag moves it, so the settings still scroll up and down over it.
private struct MS26SettingsFader: View {
    /// A two-finger trackpad / mouse scroll passing over never takes this drag (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    @Binding var value: Double
    let bounds: ClosedRange<Double>
    let step: Double
    let mark: Double
    let skin: MS26RouterSkin
    /// What VoiceOver calls the fader, and how it reads a value.
    let label: String
    let valueText: (Double) -> String
    @State private var dragStart: Double?
    @State private var dragIgnored = false

    private static let capWidth: CGFloat = 26

    private var span: Double { max(bounds.upperBound - bounds.lowerBound, 0.0001) }

    private func fraction(_ v: Double) -> CGFloat {
        CGFloat(min(max((v - bounds.lowerBound) / span, 0), 1))
    }

    var body: some View {
        GeometryReader { track in
            let travel = max(track.size.width - Self.capWidth, 1)
            ZStack(alignment: .leading) {
                // The slot.
                Capsule()
                    .fill(LinearGradient(colors: [Color(white: 0.01), Color(white: 0.09)], startPoint: .top, endPoint: .bottom))
                    .overlay(Capsule().stroke(skin.grooveLight, lineWidth: 1).offset(y: 1).mask(Capsule()))
                    .frame(height: 8)
                    .padding(.horizontal, Self.capWidth / 2)
                Capsule()
                    .fill(skin.alertOnGlass.opacity(0.85))
                    .frame(width: travel * fraction(value), height: 3)
                    .offset(x: Self.capWidth / 2)
                // The tick at the default (100% for text size).
                Rectangle()
                    .fill(skin.ink.opacity(0.6))
                    .frame(width: 1.5, height: 26)
                    .offset(x: Self.capWidth / 2 + travel * fraction(mark) - 0.75)
                // The cap.
                RoundedRectangle(cornerRadius: 4)
                    .fill(LinearGradient(colors: [skin.keyTop, skin.keyBottom], startPoint: .top, endPoint: .bottom))
                    .overlay(RoundedRectangle(cornerRadius: 4).inset(by: 1.5).stroke(skin.keyLight, lineWidth: 1))
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(skin.keyEdge, lineWidth: 1.2))
                    .overlay(Rectangle().fill(skin.keyInk).frame(width: 2, height: 18))
                    .frame(width: Self.capWidth, height: 36)
                    .shadow(color: .black.opacity(0.55), radius: 2.5, y: 2)
                    .offset(x: travel * fraction(value))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .simultaneousGesture(
                DragGesture(minimumDistance: 6)
                    .onChanged { drag in
                        guard pressGate.admit(drag.startLocation) else { return }
                        if dragStart == nil && !dragIgnored {
                            // Decide once per drag: sideways moves the fader, up/down is a scroll.
                            if abs(drag.translation.width) > abs(drag.translation.height) {
                                dragStart = value
                            } else {
                                dragIgnored = true
                            }
                        }
                        guard let start = dragStart else { return }
                        set(start + Double(drag.translation.width / travel) * span)
                    }
                    .onEnded { pressStep in
                        guard pressGate.end(pressStep.startLocation) else { return }
                        dragStart = nil
                        dragIgnored = false
                    }
            )
        }
        .frame(minWidth: 80, minHeight: 44)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(valueText(value))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: set(value + step)
            case .decrement: set(value - step)
            @unknown default: break
            }
        }
    }

    private func set(_ proposed: Double) {
        guard proposed.isFinite else { return }
        let clamped = min(max(proposed, bounds.lowerBound), bounds.upperBound)
        let snapped = bounds.lowerBound + ((clamped - bounds.lowerBound) / step).rounded() * step
        let result = min(max(snapped, bounds.lowerBound), bounds.upperBound)
        if abs(result - value) > 0.0001 { value = result }
    }
}
