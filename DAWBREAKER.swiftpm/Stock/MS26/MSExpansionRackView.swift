// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from MS26. Renamed types: see Stock/MS26/PORT_NOTES.md.
import SwiftUI
import UIKit
import Foundation

private enum MS26ExpansionTheme {
    static let background = MS26Palette.background
    static let panel = MS26Palette.panel
    static let panelDeep = Color.black.opacity(0.34)
    static let line = MS26Palette.line
    static let text = MS26Palette.text
    static let dim = MS26Palette.dim
    static let accent = MS26Palette.teal
    static let led = MS26Palette.memoryRed
}

struct ExpansionRackView: View {
    @ObservedObject var engine: AudioEngineHost
    @Environment(\.dismiss) private var dismiss
    @State private var page: Int

    private let tabs = ["MOD / FOLLOW", "SEQUENCER", "TUNING"]

    init(engine: AudioEngineHost, initialPage: Int = 0) {
        self.engine = engine
        _page = State(initialValue: min(max(initialPage, 0), 2))
    }

    var body: some View {
        VStack(spacing: 0) {
            expansionHeader
            Rectangle().fill(MS26ExpansionTheme.line).frame(height: 1)

            Group {
                switch page {
                case 0: ModESPPage(engine: engine)
                case 1: SequencerPage(engine: engine)
                default: TuningPage(engine: engine)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(MS26ExpansionTheme.background.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .presentationDetents([.large])
        .presentationDragIndicator(.hidden)
    }

    private var expansionHeader: some View {
        GeometryReader { proxy in
            HStack(spacing: proxy.size.width < 720 ? 8 : 12) {
                Text("MS26")
                    .font(.system(size: proxy.size.width < 480 ? 21 : 26, weight: .black, design: .rounded))
                    .foregroundColor(MS26ExpansionTheme.text)

                Rectangle().fill(MS26ExpansionTheme.line).frame(width: 1, height: 30)

                if proxy.size.width >= 560 {
                    Text("EXPANSION")
                        .font(.system(size: 20, weight: .black, design: .monospaced))
                        .foregroundColor(MS26ExpansionTheme.dim)
                }

                Spacer(minLength: 4)

                if proxy.size.width >= 760 {
                    HStack(spacing: 4) {
                        ForEach(tabs.indices, id: \.self) { index in
                            expansionTab(index)
                        }
                    }
                } else {
                    Menu {
                        ForEach(tabs.indices, id: \.self) { index in
                            Button(tabs[index]) { page = index }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text(tabs[page])
                                .lineLimit(1)
                            Image(systemName: "chevron.up.chevron.down")
                        }
                        .font(.system(size: 15, weight: .black, design: .monospaced))
                        .foregroundColor(.black)
                        .padding(.horizontal, 10)
                        .frame(height: 36)
                        .background(MS26ExpansionTheme.accent)
                    }
                    .buttonStyle(.plain)
                }

                Button(proxy.size.width < 480 ? "X" : "DONE") { dismiss() }
                    .font(.system(size: 16, weight: .black, design: .monospaced))
                    .foregroundColor(MS26ExpansionTheme.text)
                    .padding(.horizontal, proxy.size.width < 480 ? 9 : 12)
                    .frame(height: 36)
                    .background(MS26ExpansionTheme.panel)
                    .overlay(Rectangle().stroke(MS26ExpansionTheme.line, lineWidth: 1))
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close expansion rack")
            }
            .padding(.horizontal, proxy.size.width < 480 ? 10 : 18)
        }
        .frame(height: 62)
        .background(Color.black.opacity(0.58))
    }

    private func expansionTab(_ index: Int) -> some View {
        Button {
            page = index
        } label: {
            Text(tabs[index])
                .font(.system(size: 17, weight: .bold, design: .monospaced))
                .lineLimit(1)
                .minimumScaleFactor(0.82)
                .foregroundColor(page == index ? .black : MS26ExpansionTheme.text)
                .padding(.horizontal, 10)
                .frame(height: 36)
                .background(page == index ? MS26ExpansionTheme.accent : MS26ExpansionTheme.panel)
                .overlay(Rectangle().stroke(MS26ExpansionTheme.line, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

private struct PanelSection<Content: View>: View {
    let title: String
    let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Rectangle().fill(MS26ExpansionTheme.accent).frame(width: 4, height: 18)
                Text(title)
                    .font(.system(size: 20, weight: .black, design: .monospaced))
                    .foregroundColor(MS26ExpansionTheme.text)
            }
            content
        }
        .padding(18)
        .background(MS26ExpansionTheme.panel)
        .overlay(Rectangle().stroke(MS26ExpansionTheme.line, lineWidth: 1))
    }
}

private struct HardwareToggleRow: View {
    let title: String
    let subtitle: String?
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color.black.opacity(0.75))
                        .frame(width: 38, height: 30)
                        .overlay(RoundedRectangle(cornerRadius: 2).stroke(Color.white.opacity(0.16)))
                    Circle()
                        .fill(isOn ? MS26ExpansionTheme.led : Color.black)
                        .frame(width: 8, height: 8)
                        
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 18, weight: .black, design: .monospaced))
                        .foregroundColor(MS26ExpansionTheme.text)
                    if let subtitle {
                        Text(subtitle)
                            .font(.system(size: 16, weight: .medium, design: .monospaced))
                            .foregroundColor(MS26ExpansionTheme.dim)
                    }
                }
                Spacer()
                Text(isOn ? "ON" : "OFF")
                    .font(.system(size: 16, weight: .black, design: .monospaced))
                    .foregroundColor(isOn ? MS26ExpansionTheme.accent : MS26ExpansionTheme.dim)
            }
        }
        .buttonStyle(.plain)
    }
}

private struct ModESPPage: View {
    @ObservedObject var engine: AudioEngineHost

    private var eg1Mode: Binding<Int> {
        Binding(
            get: { engine.eg1LoopEnabled ? 2 : (engine.eg1TriggerMode ? 1 : 0) },
            set: { value in engine.setEG1Mode(loop: value == 2, trigger: value == 1) }
        )
    }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 330), spacing: 14)], spacing: 14) {
                PanelSection("ENVELOPE GENERATORS") {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("EG1 MODE")
                            .font(.system(size: 16, weight: .black, design: .monospaced))
                            .foregroundColor(MS26ExpansionTheme.dim)
                        Picker("EG1 mode", selection: eg1Mode) {
                            Text("GATE").tag(0)
                            Text("TRIGGER").tag(1)
                            Text("LOOP").tag(2)
                        }
                        .pickerStyle(.segmented)
                        .font(.system(size: 17, weight: .bold, design: .monospaced))

                        HardwareToggleRow(
                            title: "EG2 SNAPPY",
                            subtitle: "Fast transient contour for plucks, drums and bass",
                            isOn: engine.eg2SnappyEnabled,
                            action: { engine.setEG2Snappy(!engine.eg2SnappyEnabled) }
                        )

                        Text("LOOP turns EG1 into a repeating modulation envelope while a gate is held. TRIGGER retriggers the contour on each note.")
                            .font(.system(size: 18))
                            .foregroundColor(MS26ExpansionTheme.dim)
                    }
                }

                PanelSection("FOLLOW / INPUT") {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("LISTENS TO THE SYNTH ITSELF")
                            .font(.system(size: 17, weight: .black, design: .monospaced))
                            .foregroundColor(.green)

                        Text("EXT IN · FOLLOW · GATE")
                            .font(.system(size: 16, weight: .black, design: .monospaced))
                            .foregroundColor(MS26ExpansionTheme.accent)

                        Text("MS26's own output is patched back into its input, so FOLLOW hears every note you play. Patch EXT IN or FOLLOW anywhere, turn EXT IN up in the mixer to feed the sound back into the filter, or switch GATE on to restart the envelopes each time the sound swells. Let go of the key and FOLLOW lets go too, so it can never hold a note on.")
                            .font(.system(size: 18))
                            .foregroundColor(MS26ExpansionTheme.dim)
                    }
                }

                PanelSection("VOICE EXPANSION") {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(spacing: 8) {
                            voiceButton("MONO", active: !engine.isPolyphonic) { engine.setPolyphonic(false) }
                            voiceButton("POLY", active: engine.isPolyphonic) { engine.setPolyphonic(true) }
                        }
                        Text(engine.isPolyphonic
                             ? "Six independent voices for chords and layered sequencer playback."
                             : "Single voice with highest-note priority for focused MS26 mono behavior.")
                            .font(.system(size: 16, weight: .black, design: .monospaced))
                            .foregroundColor(MS26ExpansionTheme.dim)
                    }
                }

                PanelSection("PATCH ROUTER") {
                    VStack(alignment: .leading, spacing: 10) {
                        patchLine("cable.connector", "MS26 SIGNAL ROUTING STAYS ACTIVE")
                        patchLine("arrow.triangle.branch", "UP TO 4 CABLES PER INPUT · OUTPUTS CAN MULT")
                        patchLine("arrow.uturn.backward", "NORMALLED PATHS RETURN WHEN UNPLUGGED")
                        Text("Expansion features add modulation and sequencing without replacing the front-panel Patch Router.")
                            .font(.system(size: 18))
                            .foregroundColor(MS26ExpansionTheme.dim)
                    }
                }
            }
            .padding(14)
        }
    }

    private func patchLine(_ icon: String, _ text: String) -> some View {
        Label(text, systemImage: icon)
            .font(.system(size: 17, weight: .bold, design: .monospaced))
            .foregroundColor(MS26ExpansionTheme.text)
    }

    private func voiceButton(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 18, weight: .black, design: .monospaced))
                .foregroundColor(active ? .black : MS26ExpansionTheme.text)
                .padding(.horizontal, 13)
                .frame(height: 38)
                .background(active ? MS26ExpansionTheme.accent : MS26ExpansionTheme.panelDeep)
                .overlay(Rectangle().stroke(MS26ExpansionTheme.line, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

/// The analog sequencer, built from the same hardware as the faceplate: plate art, MS26 knobs,
/// red step lamps and toggle switches. 12 steps × 3 CV rows (A pitch, B filter, C motion) + gates.
private struct SequencerPage: View {
    @ObservedObject var engine: AudioEngineHost

    private let designSize = CGSize(width: 1240, height: 600)

    var body: some View {
        GeometryReader { proxy in
            let scale = max(0.3, min(proxy.size.width / designSize.width, proxy.size.height / designSize.height))
            ZStack(alignment: .topLeading) {
                SequencerFaceplate(engine: engine)
                    .frame(width: designSize.width, height: designSize.height)
            }
            .frame(width: designSize.width, height: designSize.height, alignment: .topLeading)
            .scaleEffect(scale, anchor: .topLeading)
            .frame(width: designSize.width * scale, height: designSize.height * scale, alignment: .topLeading)
            .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
        }
        .background(Color(red: 0.03, green: 0.028, blue: 0.025))
    }
}

/// The analog sequencer on its own full screen, opened from the SEQUENCER section of the bottom
/// rail the same way the PATCH ROUTER title opens the expanded router. The faceplate scales up to
/// fill the screen; tap the title or CLOSE to go back to the synth.
struct ExpandedSequencerView: View {
    @ObservedObject var engine: AudioEngineHost
    @Environment(\.dismiss) private var dismiss

    private let designSize = CGSize(width: 1240, height: 600)

    var body: some View {
        GeometryReader { geo in
            let headerH: CGFloat = 64
            let availableW = geo.size.width - 16
            let availableH = geo.size.height - headerH - 16
            let scale = max(0.3, min(availableW / designSize.width, availableH / designSize.height))
            VStack(spacing: 0) {
                header
                    .frame(height: headerH)
                Spacer(minLength: 0)
                SequencerFaceplate(engine: engine)
                    .frame(width: designSize.width, height: designSize.height)
                    .scaleEffect(scale, anchor: .topLeading)
                    .frame(width: designSize.width * scale, height: designSize.height * scale, alignment: .topLeading)
                Spacer(minLength: 0)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .background(Color(red: 0.03, green: 0.028, blue: 0.025).ignoresSafeArea())
        .preferredColorScheme(.dark)
    }

    private var header: some View {
        HStack(spacing: 14) {
            Button { dismiss() } label: {
                Text("SEQUENCER")
                    .font(.custom("AvenirNextCondensed-DemiBold", size: 26))
                    .tracking(1.2)
                    .foregroundColor(MS26Palette.cream)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Closes the expanded sequencer")

            SequencerStepText(engine: engine, playhead: engine.playhead)

            Spacer()

            ExpandedRailButton(title: engine.sequencerRunning ? "STOP" : "RUN", enabled: true) {
                engine.setSequencerRunning(!engine.sequencerRunning)
            }
            ExpandedRailButton(title: "CLOSE", enabled: true) { dismiss() }
        }
        .padding(.horizontal, 22)
        .background(
            Image("MS26BlankPlate")
                .resizable(capInsets: EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12), resizingMode: .stretch)
        )
    }
}

private struct SequencerFaceplate: View {
    @ObservedObject var engine: AudioEngineHost

    private let stepX0: CGFloat = 362
    private let stepPitch: CGFloat = 72
    private let rowA: CGFloat = 196
    private let rowB: CGFloat = 300
    private let rowC: CGFloat = 404
    private let rowGate: CGFloat = 500

    var body: some View {
        ZStack(alignment: .topLeading) {
            // Plates, cut from the faceplate art.
            plate(x: 10, y: 10, w: 1220, h: 580)
            plate(x: 22, y: 64, w: 262, h: 512)

            SeqLabel("ANALOG SEQUENCER", size: 26).position(x: 140, y: 38)
            SeqLabel("12 STEP  ·  3 × CV  ·  GATE", size: 15, dim: true).position(x: 470, y: 38)

            // Transport
            SeqRailButton(title: engine.sequencerRunning ? "STOP" : "RUN", lit: engine.sequencerRunning) {
                engine.setSequencerRunning(!engine.sequencerRunning)
            }
            .frame(width: 104, height: 52).position(x: 92, y: 112)

            SeqRailButton(title: "RESET", lit: false) { engine.resetSequencer() }
                .frame(width: 104, height: 52).position(x: 214, y: 112)

            // TEMPO with its red matrix readout.
            SeqMatrix(text: "\(Int(engine.sequencerTempo.rounded())) BPM").frame(width: 112, height: 30).position(x: 92, y: 186)
            MS26ArtKnob(
                value: (engine.sequencerTempo - 40) / 200,
                diameter: 58,
                onBegin: { engine.recordUndoPoint() },
                onChange: { engine.setSequencerTempo(40 + ($0 * 200).rounded()) },
                onReset: { engine.resetSequencerTempo() }
            )
            .position(x: 92, y: 262)
            SeqLabel("TEMPO").position(x: 92, y: 312)

            SeqMatrix(text: noteName(engine.sequencerBaseNote)).frame(width: 82, height: 30).position(x: 214, y: 186)
            MS26ArtKnob(
                value: (Double(engine.sequencerBaseNote) - 24) / 60,
                diameter: 58,
                tickCount: 6,
                onBegin: { engine.recordUndoPoint() },
                onChange: { engine.sequencerBaseNote = UInt8(min(max(24 + Int(($0 * 60).rounded()), 24), 84)) },
                onReset: { engine.resetSequencerBaseNote() }
            )
            .position(x: 214, y: 262)
            SeqLabel("BASE NOTE").position(x: 214, y: 312)

            SeqRailButton(title: "VARIATION", lit: false) { engine.randomizeSequencer() }
                .frame(width: 226, height: 48).position(x: 153, y: 380)

            VStack(alignment: .leading, spacing: 8) {
                SeqLabel("DRAG A KNOB TO TURN IT", size: 13, dim: true)
                SeqLabel("DOUBLE-TAP: BACK TO PRESET", size: 13, dim: true)
                SeqLabel("TAP A GATE TO SKIP A STEP", size: 13, dim: true)
            }
            .position(x: 153, y: 490)

            // Row legends
            rowLegend("A", "PITCH", y: rowA)
            rowLegend("B", "FILTER", y: rowB)
            rowLegend("C", "MOTION", y: rowC)
            rowLegend("", "GATE", y: rowGate)

            // Step columns
            ForEach(0..<12, id: \.self) { step in
                SeqStepColumn(engine: engine, step: step)
                    .frame(width: 70, height: 600)
                    .position(x: stepX0 + stepPitch * CGFloat(step), y: 300)
            }
        }
        .frame(width: 1240, height: 600, alignment: .topLeading)
    }

    private func plate(x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat) -> some View {
        Image("MS26BlankPlate")
            .resizable(capInsets: EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14), resizingMode: .stretch)
            .frame(width: w, height: h)
            .position(x: x + w / 2, y: y + h / 2)
    }

    private func rowLegend(_ letter: String, _ name: String, y: CGFloat) -> some View {
        VStack(spacing: 0) {
            if !letter.isEmpty { SeqLabel(letter, size: 20) }
            SeqLabel(name, size: 13, dim: true)
        }
        .position(x: 308, y: y)
    }
}

/// "STEP 4 / 12" in the sequencer header. Watches only the playhead.
private struct SequencerStepText: View {
    @ObservedObject var engine: AudioEngineHost
    @ObservedObject var playhead: MS26Playhead

    var body: some View {
        Text(engine.sequencerRunning ? "STEP \(playhead.step + 1) / 12" : "STOPPED")
            .font(.custom("AvenirNextCondensed-Medium", size: 18))
            .foregroundColor(MS26Palette.dim)
            .monospacedDigit()
    }
}

/// Step number and red lamp of one column. Only these redraw on every step, not the knobs.
private struct SeqStepLamp: View {
    @ObservedObject var engine: AudioEngineHost
    @ObservedObject var playhead: MS26Playhead
    let step: Int

    var body: some View {
        let active = engine.sequencerRunning && playhead.step == step
        ZStack(alignment: .topLeading) {
            SeqLabel(String(format: "%02d", step + 1), size: 15, dim: !active)
                .position(x: 35, y: 96)
            MS26Lamp(color: Color(red: 1.0, green: 0.26, blue: 0.16), lit: active, width: 10, height: 10, round: true)
                .position(x: 35, y: 122)
        }
        .frame(width: 70, height: 600, alignment: .topLeading)
    }
}

private struct SeqStepColumn: View {
    @ObservedObject var engine: AudioEngineHost
    let step: Int

    var body: some View {
        ZStack(alignment: .topLeading) {
            SeqStepLamp(engine: engine, playhead: engine.playhead, step: step)

            cvKnob(channel: 0, values: engine.sequencerChannelA).position(x: 35, y: 196)
            Text(pitchText).font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundColor(MS26Palette.dim).position(x: 35, y: 238)

            cvKnob(channel: 1, values: engine.sequencerChannelB).position(x: 35, y: 300)
            cvKnob(channel: 2, values: engine.sequencerChannelC).position(x: 35, y: 404)

            SeqGateSwitch(isOn: engine.sequencerGates[step]) {
                engine.toggleSequencerGate(step: step)
            }
            .position(x: 35, y: 500)
        }
        .frame(width: 70, height: 600, alignment: .topLeading)
    }

    private var pitchText: String {
        let semis = Int((engine.sequencerChannelA[step] * 12).rounded())
        return semis == 0 ? "0" : String(format: "%+d", semis)
    }

    private func cvKnob(channel: Int, values: [Double]) -> some View {
        let v = values.indices.contains(step) ? values[step] : 0
        return MS26ArtKnob(
            value: (v + 1) / 2,
            diameter: 44,
            onBegin: { engine.recordUndoPoint() },
            onChange: { n in
                var cv = n * 2 - 1
                if channel == 0 {
                    // Pitch row clicks in semitone detents, like a quantized CV row.
                    cv = (cv * 12).rounded() / 12
                } else if abs(cv) < 0.025 {
                    cv = 0
                }
                if cv != v { UISelectionFeedbackGenerator().selectionChanged() }
                engine.setSequencerValue(channel: channel, step: step, value: cv)
            },
            onReset: { engine.resetSequencerValue(channel: channel, step: step) }
        )
    }
}

/// Vertical two-position toggle in the faceplate style (up = gate on).
private struct SeqGateSwitch: View {
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button {
            action()
            UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: 0.7)
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 11)
                    .fill(LinearGradient(colors: [Color.black, Color(white: 0.08)], startPoint: .top, endPoint: .bottom))
                    .overlay(RoundedRectangle(cornerRadius: 11).stroke(Color(red: 0.45, green: 0.39, blue: 0.29).opacity(0.9), lineWidth: 1.2))
                    .frame(width: 23, height: 44)
                Circle()
                    .fill(RadialGradient(
                        colors: [Color(white: 0.97), Color(red: 0.76, green: 0.72, blue: 0.64), Color(red: 0.30, green: 0.27, blue: 0.22)],
                        center: UnitPoint(x: 0.36, y: 0.30), startRadius: 0.5, endRadius: 13))
                    .frame(width: 17, height: 17)
                    .shadow(color: .black.opacity(0.85), radius: 2, y: 2)
                    .offset(y: isOn ? -10 : 10)
                    .animation(.interpolatingSpring(stiffness: 520, damping: 21), value: isOn)
            }
            .frame(width: 50, height: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Gate")
        .accessibilityValue(isOn ? "On" : "Off")
    }
}

private struct SeqLabel: View {
    let text: String
    var size: CGFloat = 15
    var dim = false

    init(_ text: String, size: CGFloat = 15, dim: Bool = false) {
        self.text = text
        self.size = size
        self.dim = dim
    }

    var body: some View {
        Text(text)
            .font(.custom("AvenirNextCondensed-DemiBold", size: size))
            .tracking(0.8)
            .foregroundColor(dim ? MS26Palette.dim : MS26Palette.cream)
            .fixedSize()
    }
}

/// Small red matrix readout, like the preset display.
private struct SeqMatrix: View {
    let text: String

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 3).fill(Color(red: 0.018, green: 0.017, blue: 0.015))
                .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.black, lineWidth: 1.5))
            MatrixDisplayText(text: text, pixelSize: 2.0, spacing: 0.6)
                .padding(.horizontal, 8)
        }
    }
}

/// Bottom-rail style hardware button: cream legend, red legend and glow when lit.
private struct SeqRailButton: View {
    let title: String
    let lit: Bool
    let action: () -> Void
    private let red = Color(red: 1.0, green: 0.30, blue: 0.18)

    var body: some View {
        Button {
            action()
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 4)
                    .fill(LinearGradient(colors: [Color(white: 0.13), Color(white: 0.055)], startPoint: .top, endPoint: .bottom))
                RoundedRectangle(cornerRadius: 4)
                    .stroke(lit ? red : Color.black, lineWidth: lit ? 1.6 : 1.2)
                    .shadow(color: lit ? red.opacity(0.85) : .clear, radius: 5)
                RoundedRectangle(cornerRadius: 3.5)
                    .stroke(Color(white: 0.32).opacity(lit ? 0 : 0.55), lineWidth: 0.6)
                    .padding(1.4)
                Text(title)
                    .font(.custom("AvenirNextCondensed-DemiBold", size: 18))
                    .tracking(0.8)
                    .foregroundColor(lit ? Color(red: 1.0, green: 0.36, blue: 0.24) : Color(red: 0.90, green: 0.86, blue: 0.77))
                    .shadow(color: lit ? red.opacity(0.85) : .clear, radius: 4)
            }
            .shadow(color: .black.opacity(0.7), radius: 2, y: 2)
        }
        .buttonStyle(.plain)
    }
}

private struct TuningPage: View {
    @ObservedObject var engine: AudioEngineHost
    private let names = ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                PanelSection("MICROTUNING") {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 10) {
                            tuningButton("12-TET") { engine.resetTuning() }
                            tuningButton("JUST / C") { engine.loadJustIntonation() }
                            Spacer()
                            Text(engine.tuningName)
                                .font(.system(size: 17, weight: .black, design: .monospaced))
                                .foregroundColor(MS26ExpansionTheme.accent)
                        }
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 10) {
                                tuningButton("12-TET") { engine.resetTuning() }
                                tuningButton("JUST / C") { engine.loadJustIntonation() }
                            }
                            Text(engine.tuningName)
                                .font(.system(size: 17, weight: .black, design: .monospaced))
                                .foregroundColor(MS26ExpansionTheme.accent)
                        }
                    }
                    Text("Per-note pitch offsets feed the oscillator pitch path before MONO / POLY voice allocation.")
                        .font(.system(size: 18))
                        .foregroundColor(MS26ExpansionTheme.dim)
                }

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 12)], spacing: 12) {
                    ForEach(0..<12, id: \.self) { i in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(names[i])
                                    .font(.system(size: 18, weight: .black, design: .monospaced))
                                Spacer()
                                Text(String(format: "%+.1f¢", engine.tuningCents[i]))
                                    .font(.system(size: 16, weight: .black, design: .monospaced))
                                    .foregroundColor(MS26ExpansionTheme.accent)
                            }
                            Slider(value: Binding(
                                get: { engine.tuningCents[i] },
                                set: { engine.setTuningCent(noteClass: i, cents: $0) }
                            ), in: -100...100, step: 0.1)
                            .tint(MS26ExpansionTheme.accent)
                        }
                        .padding(12)
                        .background(MS26ExpansionTheme.panel)
                        .overlay(Rectangle().stroke(MS26ExpansionTheme.line))
                    }
                }

                PanelSection("MTS-ESP") {
                    Text(engine.mtsESPStatus.uppercased())
                        .font(.system(size: 17, weight: .black, design: .monospaced))
                        .foregroundColor(MS26ExpansionTheme.accent)
                    Text("The local tuning path is already separated from oscillator DSP. A true MTS-ESP client still requires the native client library in the future AUv3 / Xcode target.")
                        .font(.system(size: 18))
                        .foregroundColor(MS26ExpansionTheme.dim)
                }
            }
            .padding(14)
        }
        .foregroundColor(MS26ExpansionTheme.text)
    }

    private func tuningButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 17, weight: .black, design: .monospaced))
                .foregroundColor(MS26ExpansionTheme.text)
                .padding(.horizontal, 12)
                .frame(height: 36)
                .background(MS26ExpansionTheme.panelDeep)
                .overlay(Rectangle().stroke(MS26ExpansionTheme.line))
        }
        .buttonStyle(.plain)
    }
}
