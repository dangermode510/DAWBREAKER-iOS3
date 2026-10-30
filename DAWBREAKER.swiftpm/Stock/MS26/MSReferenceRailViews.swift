// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from MS26. Renamed types: see Stock/MS26/PORT_NOTES.md.
import SwiftUI
import UIKit

// MARK: - Shared hardware pieces built from the faceplate art

/// The engraved scale printed around every MS26 knob.
struct MS26TickRing: View {
    let count: Int
    let innerRadius: CGFloat
    var length: CGFloat = 4.5
    var color: Color = MS26Palette.cream.opacity(0.78)

    var body: some View {
        Canvas { context, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let n = max(2, count)
            var path = Path()
            for i in 0..<n {
                let deg = -135.0 + 270.0 * Double(i) / Double(n - 1)
                let rad = deg * Double.pi / 180
                let ux = CGFloat(sin(rad)), uy = CGFloat(-cos(rad))
                path.move(to: CGPoint(x: c.x + ux * innerRadius, y: c.y + uy * innerRadius))
                path.addLine(to: CGPoint(x: c.x + ux * (innerRadius + length), y: c.y + uy * (innerRadius + length)))
            }
            context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
        }
        .allowsHitTesting(false)
    }
}

/// Turning behaviour shared by every art knob: drag up or right to turn up, double-tap to reset.
/// (The faceplate knobs in PatchHardwarePanel.swift click through detents instead.)
private struct KnobTurnGesture: ViewModifier {
    /// Current value, 0...1.
    let value: Double
    /// Points of finger travel for the full 0...1 range.
    let sensitivity: Double
    let onBegin: () -> Void
    let onChange: (Double) -> Void
    let onReset: (() -> Void)?

    @State private var start: Double?
    @State private var lastTap = Date.distantPast

    func body(content: Content) -> some View {
        content
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        let moved = abs(g.translation.width) + abs(g.translation.height)
                        if start == nil {
                            guard moved > 2.5 else { return }
                            start = value
                            onBegin()
                        }
                        let delta = Double(g.translation.width * 0.7 - g.translation.height) / sensitivity
                        onChange(min(max((start ?? value) + delta, 0), 1))
                    }
                    .onEnded { _ in
                        defer { start = nil }
                        guard start == nil else { return }       // it was a drag, not a tap
                        let now = Date()
                        if now.timeIntervalSince(lastTap) < 0.34, let onReset {
                            lastTap = .distantPast
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            onReset()
                        } else {
                            lastTap = now
                        }
                    }
            )
    }
}

/// A complete MS26 knob for pages that are not part of the main faceplate image
/// (sequencer, expanded patch router). The knob body is cut from the faceplate art.
struct MS26ArtKnob: View {
    /// 0...1
    let value: Double
    let diameter: CGFloat
    var tickCount = 11
    var sensitivity: Double = 170
    var onBegin: () -> Void = {}
    let onChange: (Double) -> Void
    var onReset: (() -> Void)? = nil

    var body: some View {
        ZStack {
            MS26TickRing(count: tickCount, innerRadius: diameter * 0.5 + 3.5, length: max(3.5, diameter * 0.08))
            Image("MS26KnobCap")
                .resizable()
                .interpolation(.high)
                .frame(width: diameter, height: diameter)
                .modifier(MS26TiltCapShadow())
            ReferenceKnobPointer(angle: -135 + min(max(value, 0), 1) * 270, diameter: diameter * 0.86)
                .animation(.interpolatingSpring(stiffness: 340, damping: 26), value: value)
                .allowsHitTesting(false)
        }
        .frame(width: diameter + 24, height: diameter + 24)
        .modifier(KnobTurnGesture(value: value, sensitivity: sensitivity, onBegin: onBegin, onChange: onChange, onReset: onReset))
    }
}

/// Pointer-only knob control for a knob that is already part of the art (OUTPUT).
struct ReferenceArtKnobControl: View {
    let value: Double
    let faceRadius: CGFloat
    var label: String
    let onChange: (Double) -> Void
    let onReset: () -> Void
    var onBegin: () -> Void = {}

    var body: some View {
        ReferenceKnobPointer(angle: -135 + min(max(value, 0), 1) * 270, diameter: faceRadius * 2, onFaceplate: true)
            .animation(.interpolatingSpring(stiffness: 340, damping: 26), value: value)
            .frame(width: faceRadius * 2 + 26, height: faceRadius * 2 + 26)
            .modifier(KnobTurnGesture(value: value, sensitivity: 180, onBegin: onBegin, onChange: onChange, onReset: onReset))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityValue(String(format: "%.0f percent", value * 100))
            .accessibilityAdjustableAction { direction in
                onBegin()
                onChange(min(max(value + (direction == .increment ? 0.05 : -0.05), 0), 1))
            }
    }
}

// MARK: - Bottom rail: live button lights, sequencer lamps, OUTPUT meter

/// Everything on the bottom rail that changes state. The art underneath is unlit and blank;
/// this layer prints the button legends, lights the active ones and drives the lamps.
///
/// This layer itself watches nothing. The parts that change on their own (sequencer lamps,
/// OUTPUT lamp and meter) are small subviews that each watch only what they show.
struct ReferenceRailStatusLayer: View {
    let engine: AudioEngineHost
    let meter: MS26OutputMeter
    let bankA: Bool
    let bankB: Bool
    let fxOpen: Bool
    let keyboardOn: Bool
    let learn: MS26MIDILearn
    @AppStorage(MS26Faceplate.storageKey) private var faceplate = MS26Faceplate.original

    var body: some View {
        ZStack(alignment: .topLeading) {
            RailButtonFace(title: "A", lit: bankA, size: 21).frame(width: 41, height: 53).position(x: 68, y: 39.5)
            RailButtonFace(title: "B", lit: bankB, size: 21).frame(width: 54, height: 53).position(x: 119.7, y: 39.5)
            RailButtonFace(title: "FX", lit: fxOpen, size: 21).frame(width: 64, height: 53).position(x: 181.7, y: 39.5)
            RailSequencerLamps(engine: engine, playhead: engine.playhead)
            // MEMORY lives on the top display only (tap the preset screen) and Settings on the ⚙ at
            // the top, so the rail has two keys here: KEYBOARD and MIDI LEARN. In the plug-in the
            // DAW plays MS26, so KEYBOARD gives way, and HOST SYNC sits in the well SETTINGS had.
            if !engine.isPlugin {
                RailButtonFace(title: "KEYBOARD", lit: keyboardOn, size: 17.5).frame(width: 160, height: 47).position(x: 615, y: 40.6)
            }
            RailMIDILearnFace(learn: learn).frame(width: 160, height: 47).position(x: 799, y: 40.6)
            if engine.isPlugin {
                // The original button well, cut from the rail art before SETTINGS was removed.
                Image(faceplate.railKeyWellArt)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 171, height: 68)
                    .position(x: 981.5, y: 41)
                RailHostSyncFace(engine: engine).frame(width: 160, height: 47).position(x: 983, y: 40.6)
            }

            RailOutputLamp(engine: engine, meter: meter)
                .position(x: 1100.7, y: 42.3)

            RailOutputMeter(meter: meter)
                .frame(width: 124, height: 34)
                .position(x: 1344, y: 51.2)
        }
        .frame(width: 1536, height: 94, alignment: .topLeading)
        .allowsHitTesting(false)
    }
}

/// HOST SYNC (plug-in only): lit while the sequencer follows the DAW's tempo and play / stop.
private struct RailHostSyncFace: View {
    @ObservedObject var engine: AudioEngineHost

    var body: some View {
        RailButtonFace(title: "HOST SYNC", lit: engine.hostSync, size: 17.5)
    }
}

/// MIDI LEARN: lit while learning. Its own view, so only this key redraws when it changes.
private struct RailMIDILearnFace: View {
    @ObservedObject var learn: MS26MIDILearn

    var body: some View {
        RailButtonFace(title: "MIDI LEARN", lit: learn.isActive, size: 17.5)
    }
}

/// The PLAY light and the 12 SEQUENCER step lamps.
private struct RailSequencerLamps: View {
    @ObservedObject var engine: AudioEngineHost
    @ObservedObject var playhead: MS26Playhead

    var body: some View {
        ZStack(alignment: .topLeading) {
            RailPlayLight(lit: engine.sequencerRunning).frame(width: 69, height: 53).position(x: 271.7, y: 40)
            ForEach(0..<12, id: \.self) { step in
                MS26Lamp(
                    color: Color(red: 1.0, green: 0.26, blue: 0.16),
                    lit: engine.sequencerRunning && playhead.step == step,
                    width: 8.5, height: 8.5, round: true
                )
                .position(x: 345 + CGFloat(step) * (148.0 / 11.0), y: 46)
            }
        }
        .frame(width: 1536, height: 94, alignment: .topLeading)
    }
}

/// OUTPUT lamp: green while the engine runs, red when the output clips.
private struct RailOutputLamp: View {
    @ObservedObject var engine: AudioEngineHost
    @ObservedObject var meter: MS26OutputMeter

    var body: some View {
        MS26Lamp(
            color: meter.clipping ? Color(red: 1.0, green: 0.2, blue: 0.12) : Color(red: 0.42, green: 0.95, blue: 0.26),
            lit: engine.isRunning,
            width: 8, height: 8, round: true
        )
    }
}

/// A lit-or-dark key label (the bottom rail's keys and the ? key on the top bar).
struct RailButtonFace: View {
    let title: String
    let lit: Bool
    let size: CGFloat
    @AppStorage(MS26Faceplate.storageKey) private var faceplate = MS26Faceplate.original
    @AppStorage(MS26TextSize.storageKey) private var textSize = MS26TextSize.standard

    private let red = Color(red: 1.0, green: 0.30, blue: 0.18)

    var body: some View {
        ZStack {
            if lit {
                RoundedRectangle(cornerRadius: 4)
                    .fill(red.opacity(0.10))
                RoundedRectangle(cornerRadius: 4)
                    .stroke(red.opacity(0.95), lineWidth: 1.6)
                    .shadow(color: red.opacity(0.9), radius: 5)
                    .shadow(color: red.opacity(0.5), radius: 10)
            }
            // Settings > Text size; a legend too big for its key shrinks back to fit it.
            Text(title)
                .font(.custom("AvenirNextCondensed-DemiBold", size: size * MS26TextSize.scale(textSize)))
                .tracking(0.6)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .foregroundColor(lit ? Color(red: 1.0, green: 0.36, blue: 0.24) : faceplate.keyLegend)
                .shadow(color: lit ? red.opacity(0.85) : faceplate.keyLegendShadow, radius: lit ? 4 : 0.5, y: lit ? 0 : 1)
        }
        .animation(.easeOut(duration: 0.15), value: lit)
    }
}

private struct RailPlayLight: View {
    let lit: Bool
    private let red = Color(red: 1.0, green: 0.30, blue: 0.18)

    var body: some View {
        ZStack {
            if lit {
                RoundedRectangle(cornerRadius: 4)
                    .stroke(red.opacity(0.95), lineWidth: 1.6)
                    .shadow(color: red.opacity(0.9), radius: 5)
                Path { p in
                    p.move(to: CGPoint(x: 28, y: 18))
                    p.addLine(to: CGPoint(x: 44, y: 27))
                    p.addLine(to: CGPoint(x: 28, y: 36))
                    p.closeSubpath()
                }
                .fill(Color(red: 1.0, green: 0.36, blue: 0.24))
                .shadow(color: red.opacity(0.9), radius: 4)
            }
        }
        .frame(width: 69, height: 53)
        .animation(.easeOut(duration: 0.12), value: lit)
    }
}

/// Two rows (L / R) of ten segments, matching the meter window printed on the rail.
private struct RailOutputMeter: View {
    @ObservedObject var meter: MS26OutputMeter

    private let thresholds: [Double] = [-48, -39, -31, -24, -18, -13, -9, -6, -3, -1]
    private let colors: [Color] = [
        Color(red: 0.36, green: 0.86, blue: 0.18), Color(red: 0.36, green: 0.86, blue: 0.18),
        Color(red: 0.36, green: 0.86, blue: 0.18), Color(red: 0.36, green: 0.86, blue: 0.18),
        Color(red: 0.42, green: 0.88, blue: 0.18), Color(red: 0.64, green: 0.90, blue: 0.18),
        Color(red: 0.98, green: 0.82, blue: 0.15), Color(red: 0.98, green: 0.82, blue: 0.15),
        Color(red: 1.00, green: 0.62, blue: 0.10), Color(red: 1.00, green: 0.25, blue: 0.12)
    ]

    var body: some View {
        // Segment centers measured on the rail art, relative to this view's origin (1282, 34.2).
        ZStack(alignment: .topLeading) {
            ForEach(0..<10, id: \.self) { i in
                MS26Lamp(color: colors[i], lit: meter.leftDB > thresholds[i], width: 6, height: 10)
                    .position(x: 8.7 + CGFloat(i) * 11.85, y: 8.1)
                MS26Lamp(color: colors[i], lit: meter.rightDB > thresholds[i], width: 6, height: 10)
                    .position(x: 8.7 + CGFloat(i) * 11.85, y: 25.8)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Output level")
        .accessibilityValue(String(format: "%.0f dB", max(meter.leftDB, meter.rightDB)))
    }
}

// MARK: - Expanded Patch Router

/// Tap the PATCH ROUTER title to open this. It is the same router art and the same cords,
/// shown large, with the MOD AMOUNT strip (a depth knob under every destination), and the
/// synth's own keyboard along the bottom, so you can play while you patch. It is its own page:
/// the router keeps the size it always had and the keyboard takes the space below it.
struct ExpandedPatchRouterView: View {
    @ObservedObject var engine: AudioEngineHost
    let midi: MIDIManager
    @ObservedObject var history: MS26UndoHistory
    @Environment(\.dismiss) private var dismiss
    /// ROUTER MEMORY (the 20 cord setups) is open over the router.
    @State private var routerMemoryOpen = false
    /// The PATCH ROUTER menu (tap a jack or a cord), over this page.
    @State private var patchMenu = MS26PatchMenu()
    @AppStorage(MS26Faceplate.storageKey) private var faceplate = MS26Faceplate.original

    /// The router area of the faceplate, in faceplate coordinates.
    private let crop = CGRect(x: 376, y: 532, width: 1160, height: 188)
    /// The MOD AMOUNT strip grows a row for every extra cord stacked in one jack.
    private var railHeight: CGFloat { ExpandedAmountRail.height(for: engine.panelCables) }
    private let headerHeight: CGFloat = 64

    var body: some View {
        GeometryReader { geo in
            let designW = crop.width
            let designH = crop.height + railHeight
            // The keyboard is 1536 faceplate points wide, shown full width: the same keys, wheels
            // and OCTAVE buttons as on the main screen, at the standard height.
            let keyboardScale = geo.size.width / 1536
            // The router at full width; the keyboard grows into whatever height is left.
            let routerFullH = designH * geo.size.width / designW
            // (The plug-in has no keyboard: the DAW plays it, and the router gets the room.)
            let keyboardDesignH = engine.isPlugin ? 0 : min(max((geo.size.height - headerHeight - routerFullH - 12) / keyboardScale,
                                                                MS26Keybed.standardHeight), MS26ScreenLayout.keyboardMaximum)
            let keyboardH = keyboardDesignH * keyboardScale
            let contentH = max(1, geo.size.height - headerHeight - keyboardH)
            let scale = max(0.2, min(geo.size.width / designW, (contentH - 12) / designH))
            let memoryScale = min(geo.size.width / MemoryPanelMetrics.designSize.width,
                                  contentH / MemoryPanelMetrics.designSize.height)
            VStack(spacing: 0) {
                header
                    .frame(height: headerHeight)
                ZStack(alignment: .top) {
                    VStack(spacing: 0) {
                        Spacer(minLength: 0)
                        VStack(spacing: 0) {
                            ZStack(alignment: .topLeading) {
                                MS26FaceplateArt()
                                    .offset(x: -crop.minX, y: -crop.minY)
                                PatchHardwarePanel(
                                    engine: engine,
                                    midi: midi,
                                    menu: patchMenu,
                                    cableSagLimit: 627,
                                    routerOnly: true
                                )
                                .frame(width: 1536, height: 650)
                                .offset(x: -crop.minX, y: 90 - crop.minY)
                            }
                            .frame(width: designW, height: crop.height, alignment: .topLeading)
                            .clipped()

                            ExpandedAmountRail(engine: engine, learn: midi.learn, originX: crop.minX)
                                .frame(width: designW, height: railHeight)
                        }
                        .frame(width: designW, height: designH)
                        .scaleEffect(scale, anchor: .topLeading)
                        .frame(width: designW * scale, height: designH * scale, alignment: .topLeading)
                        Spacer(minLength: 0)
                    }
                    .frame(width: geo.size.width, height: contentH)

                    if routerMemoryOpen {
                        // Same size and scale as PATCH MEMORY on the main screen.
                        RouterMemoryPanel(engine: engine, cables: engine.panelCables) {
                            withAnimation(.easeOut(duration: 0.16)) { routerMemoryOpen = false }
                        }
                        .frame(width: MemoryPanelMetrics.designSize.width, height: MemoryPanelMetrics.designSize.height)
                        .scaleEffect(memoryScale, anchor: .topLeading)
                        .frame(width: MemoryPanelMetrics.designSize.width * memoryScale,
                               height: MemoryPanelMetrics.designSize.height * memoryScale, alignment: .topLeading)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                        .zIndex(10)
                    }
                }
                .frame(width: geo.size.width, height: contentH, alignment: .top)
                .clipped()

                if !engine.isPlugin {
                    RouterPageKeyboard(engine: engine, height: keyboardDesignH)
                        .frame(width: 1536, height: keyboardDesignH)
                        .scaleEffect(keyboardScale, anchor: .topLeading)
                        .frame(width: geo.size.width, height: keyboardH, alignment: .topLeading)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .overlay { MS26PatchRouterMenuHost(menu: patchMenu, engine: engine, midi: midi) }
        .ignoresSafeArea()      // edge to edge, like the main screen
        .background(Color(red: 0.02, green: 0.02, blue: 0.018).ignoresSafeArea())
        .preferredColorScheme(.dark)
    }

    private var header: some View {
        let current = MS26RouterPreset.matching(engine.panelCables)
        let count = engine.panelCables.count
        let groupText = current?.group.rawValue ?? (count == 0 ? "EMPTY" : "CUSTOM")
        return HStack(spacing: 14) {
            Button { dismiss() } label: {
                Text("PATCH ROUTER")
                    .font(.custom("AvenirNextCondensed-DemiBold", size: 26))
                    .tracking(1.2)
                    .foregroundColor(MS26Palette.cream)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Closes the expanded patch router")

            Spacer(minLength: 8)

            // Same control as the preset display on the main screen: ◀ ▶ step through the
            // 70 router setups, tapping the display opens ROUTER MEMORY.
            MemoryDisplayStrip(
                topLine: "ROUTER  >  " + groupText + "  ·  \(count) CORD" + (count == 1 ? "" : "S"),
                matrixText: current.map { $0.slotText + "  " + $0.title } ?? (count == 0 ? "RTR --  NO CORDS" : "RTR --  CUSTOM"),
                isOpen: routerMemoryOpen,
                onPrevious: { engine.loadRouterPreset(.stepping(from: current, by: -1)) },
                onNext: { engine.loadRouterPreset(.stepping(from: current, by: 1)) },
                onTap: {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    withAnimation(.easeOut(duration: 0.16)) { routerMemoryOpen.toggle() }
                }
            )

            Spacer(minLength: 8)

            ExpandedRailButton(title: "UNDO", enabled: history.canUndo) { engine.undo() }
            ExpandedRailButton(title: "REDO", enabled: history.canRedo) { engine.redo() }
            ExpandedRailButton(title: "CLOSE", enabled: true) { dismiss() }
        }
        .padding(.horizontal, 22)
        .background(
            Image("MS26BlankPlate")
                .resizable(capInsets: EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12), resizingMode: .stretch)
        )
    }
}

/// The synth's keyboard (the same keys, wheels, OCTAVE buttons and touch surface as the main
/// screen) on the expanded Patch Router page. Only its keys watch the sounding notes, so
/// patching or turning a cord AMOUNT never redraws it, and a key press never redraws the router.
private struct RouterPageKeyboard: View {
    let engine: AudioEngineHost
    let height: CGFloat
    /// Shared with the main screen, so both keyboards play the same octave.
    @AppStorage("MS26.KeyboardBaseNote.v1") private var keyboardBaseNote = 48

    var body: some View {
        MS26Keybed(engine: engine, notes: engine.notes, baseNote: $keyboardBaseNote, height: height)
            // The typing keyboard plays on this page too, in the same octave.
            #if !MS26_PLUGIN
            .background {
                if !MS26Keybed.drawingOffscreen {
                    MS26ComputerKeyboard(engine: engine, baseNote: $keyboardBaseNote, active: true)
                        .frame(width: 0, height: 0)
                }
            }
            #endif
    }
}

struct ExpandedRailButton: View {
    let title: String
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.custom("AvenirNextCondensed-DemiBold", size: 17))
                .tracking(0.8)
                .foregroundColor(enabled ? Color(red: 0.90, green: 0.86, blue: 0.77) : MS26Palette.dim.opacity(0.5))
                .padding(.horizontal, 16)
                .frame(height: 40)
                .background(
                    RoundedRectangle(cornerRadius: 4)
                        .fill(LinearGradient(colors: [Color(white: 0.13), Color(white: 0.06)], startPoint: .top, endPoint: .bottom))
                )
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.black, lineWidth: 1.2))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color(white: 0.30).opacity(0.6), lineWidth: 0.6).padding(1.2))
                .shadow(color: .black.opacity(0.7), radius: 2, y: 2)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}

/// MOD AMOUNT: the utility strip under the router. One knob under every destination sets how
/// much of the cord in it gets through (-100% ... +100%, center = none, left of center = upside
/// down). The knobs are real parameters (`MS26ModAmount`): the host can automate them, MIDI LEARN
/// can turn them, and with no cord in the jack the knob waits at its setting for the next one.
/// A jack can take several cords (they add together): each cord after the first gets its own
/// smaller knob, stacked under the jack's knob, and the strip grows to fit.
struct ExpandedAmountRail: View {
    @ObservedObject var engine: AudioEngineHost
    @ObservedObject var learn: MS26MIDILearn
    let originX: CGFloat

    private static let knobY: CGFloat = 86
    private static let baseHeight: CGFloat = 150
    private static let rowHeight: CGFloat = 62

    /// Rows of stacked-cord knobs needed: the most cords in any one jack, minus the first.
    static func extraRows(for cables: [PanelCable]) -> Int {
        let counts = Dictionary(grouping: cables, by: \.input).values.map(\.count)
        return max(0, min((counts.max() ?? 0) - 1, PanelRouting.cordsPerInput - 1))
    }

    static func height(for cables: [PanelCable]) -> CGFloat {
        baseHeight + rowHeight * CGFloat(extraRows(for: cables))
    }

    var body: some View {
        let height = Self.height(for: engine.panelCables)
        ZStack(alignment: .topLeading) {
            Image("MS26BlankPlate")
                .resizable(capInsets: EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14), resizingMode: .stretch)
                .frame(width: 1160, height: height)

            Text("MOD AMOUNT")
                .font(.custom("AvenirNextCondensed-DemiBold", size: 19))
                .tracking(1)
                .foregroundColor(MS26Palette.cream)
                .position(x: 300, y: 28)

            Text("How much of each source reaches its destination. Center is none, left turns it upside down. Double-tap to return to the preset. Several cords in one jack add together, and each one gets its own knob below.")
                .font(.custom("AvenirNextCondensed-Medium", size: 15))
                .foregroundColor(MS26Palette.dim)
                .frame(width: 520, alignment: .leading)
                .position(x: 290, y: 84)

            ForEach(MS26Jack.faceplateDestinations, id: \.self) { input in
                if let parameter = MS26ModAmount.parameter(for: input), let id = MS26ParamID(rawValue: parameter) {
                    let cords = engine.panelCables.filter { $0.input == input }
                    let x = CGFloat(PanelLayout.shared.jack(input).x) - originX
                    ModAmountKnob(engine: engine, box: engine.knobs[id], id: id, input: input, cable: cords.first)
                        .position(x: x, y: Self.knobY)
                    ForEach(Array(cords.dropFirst().enumerated()), id: \.element.id) { row, cord in
                        StackedCordKnob(engine: engine, cable: cord)
                            .position(x: x, y: Self.knobY + Self.rowHeight * CGFloat(row + 1))
                    }
                }
            }

            if learn.isActive {
                MS26MIDILearnLayer(learn: learn, controls: learnSpots)
            }
        }
        .frame(width: 1160, height: height, alignment: .topLeading)
    }

    /// The MOD AMOUNT knobs where this strip draws them, for MIDI LEARN's touch spots.
    private var learnSpots: [PanelKnobSpec] {
        PanelLayout.shared.knobs.compactMap { spec in
            guard let jack = MS26ModAmount.destination(ofParameter: spec.parameter) else { return nil }
            return spec.placed(x: PanelLayout.shared.jack(jack).x - Double(originX), y: Double(Self.knobY))
        }
    }
}

/// One MOD AMOUNT knob. Watches only its own value.
private struct ModAmountKnob: View {
    let engine: AudioEngineHost
    @ObservedObject var box: MS26ParameterBox
    let id: MS26ParamID
    let input: MS26Jack
    let cable: PanelCable?

    var body: some View {
        let label = PanelLayout.shared.jack(input).label
        VStack(spacing: 2) {
            HStack(spacing: 3) {
                if let cable {
                    Circle()
                        .fill(ms26CableColors[cable.colorIndex % ms26CableColors.count])
                        .frame(width: 7, height: 7)
                }
                Text(cable.map { PanelLayout.shared.jack($0.output).label } ?? "—")
                    .font(.custom("AvenirNextCondensed-DemiBold", size: 11))
                    .foregroundColor(cable == nil ? MS26Palette.dim.opacity(0.6) : MS26Palette.cream)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .frame(width: 44)
            MS26ArtKnob(
                value: (Double(box.value) + 1) / 2,
                diameter: 30,
                tickCount: 11,
                onBegin: { engine.recordUndoPoint() },
                onChange: { n in
                    var v = n * 2 - 1
                    if abs(v) < 0.03 { v = 0 }
                    engine.setModAmount(input, Float(v))
                    engine.showReadout(label + "  " + String(format: "%+.0f%%", v * 100))
                },
                onReset: { engine.glideParameterToPresetInitial(id) }
            )
            .opacity(cable == nil ? 0.55 : 1)
            Text(String(format: "%+.0f%%", box.value * 100))
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundColor(MS26Palette.dim)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label + " mod amount")
        .accessibilityValue(String(format: "%+.0f percent", box.value * 100))
    }
}

/// The knob for a cord stacked in a jack that already has one (the second, third or fourth
/// cord). Its depth lives on the cord, so it saves with the preset and the router setup.
private struct StackedCordKnob: View {
    let engine: AudioEngineHost
    let cable: PanelCable

    var body: some View {
        let source = PanelLayout.shared.jack(cable.output).label
        let destination = PanelLayout.shared.jack(cable.input).label
        VStack(spacing: 1) {
            HStack(spacing: 3) {
                Circle()
                    .fill(ms26CableColors[cable.colorIndex % ms26CableColors.count])
                    .frame(width: 7, height: 7)
                Text(source)
                    .font(.custom("AvenirNextCondensed-DemiBold", size: 11))
                    .foregroundColor(MS26Palette.cream)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .frame(width: 44)
            MS26ArtKnob(
                value: (Double(cable.amount) + 1) / 2,
                diameter: 26,
                tickCount: 11,
                onBegin: { engine.recordUndoPoint() },
                onChange: { n in
                    var v = n * 2 - 1
                    if abs(v) < 0.03 { v = 0 }
                    engine.setCableAmount(cable.id, Float(v))
                    engine.showReadout(source + " > " + destination + "  " + String(format: "%+.0f%%", v * 100))
                },
                onReset: {
                    engine.recordUndoPoint()
                    engine.setCableAmount(cable.id, MS26ModAmount.defaultAmount)
                }
            )
            Text(String(format: "%+.0f%%", cable.amount * 100))
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundColor(MS26Palette.dim)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(source + " to " + destination + " mod amount")
        .accessibilityValue(String(format: "%+.0f percent", cable.amount * 100))
        .accessibilityAdjustableAction { direction in
            engine.recordUndoPoint()
            let step: Float = direction == .increment ? 0.1 : -0.1
            engine.setCableAmount(cable.id, cable.amount + step)
        }
    }
}
