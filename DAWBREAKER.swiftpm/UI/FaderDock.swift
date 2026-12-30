// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - Fader dock (V) — the approved narrow selected-channel fader
//
// Dark charcoal face, narrow; S and M square keys, a metal pan knob, the R (arm) key, then the
// long fader: brushed-silver inset track with an engraved scale, recessed black slot, ribbed
// ivory cap. It edits the selected channel's own volume/pan/mute/solo (the same values the
// Mixer and track header edit, and the same automation) — never a second gain stage.
// Double-tap the cap for 0 dB; drag slowly near the cap for fine moves.
// Above the fader: the selected clip's moving waveform and the peak / clip light
// (UI/FaderDockScope.swift).
// While Quick Track shows the aux of a tapped send, its source send gain gets a second fader.
// The two faders share the same travel height; the return channel volume is not changed.

/// Reserve the continuous fader gesture and pinned level readout before giving the header space.
/// In compact heights all header controls remain accessible by scrolling the header only.
enum FaderDockHeightFit {
    static let fullMinimum: CGFloat = 570
    static let compactOverhead: CGFloat = 46 // 2×4pt gaps, bottom margins 8, labelled readout 30
    static let preferredFaderHeight: CGFloat = 126 // 26pt cap + 100pt continuous travel
    static let minimumHeaderHeight: CGFloat = 44

    static func headerHeight(_ height: CGFloat) -> CGFloat {
        let available = max(0, height - compactOverhead)
        return min(max(0, available - 44),
                   max(minimumHeaderHeight, available - preferredFaderHeight))
    }

    static func compactFaderHeight(_ height: CGFloat) -> CGFloat {
        max(0, height - compactOverhead - headerHeight(height))
    }
}

struct FaderDock: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock

    var body: some View {
        let id = session.selectedChannelID
        let aux = session.faderDockAuxID.flatMap { session.project.track($0) != nil ? $0 : nil }
        VStack(spacing: 8) {
            if let id, session.project.track(id) != nil {
                DockBody(channelID: id, live: session.live(id), meter: clock.meter(id), sendAux: aux)
                    .id(id)
            } else {
                Spacer()
                Text("SELECT\nA TRACK").font(.system(size: 9, weight: .bold)).multilineTextAlignment(.center).foregroundStyle(Hardware.textSecondary)
                Spacer()
            }
        }
        .frame(maxHeight: .infinity)
        // Same single menu-glass body as Create New Track; the root supplies the rim.
        .background(MenuGlass(blursBackdrop: false))
    }

    private struct DockBody: View {
        @PaletteWatch() private var paletteWatch: ColorPalette
        let channelID: UUID
        @ObservedObject var live: ChannelLive
        /// Handed to the peak light and the fader's meter, which watch it themselves.
        let meter: ChannelMeter
        /// Destination identity of the selected source send; no second channel gain stage.
        let sendAux: UUID?
        @EnvironmentObject var session: Session
        @State private var showRouting = false

        private var width: CGFloat { FaderDockStrips.stripWidth }

        var body: some View {
            GeometryReader { geo in
                let compact = geo.size.height < FaderDockHeightFit.fullMinimum
                VStack(spacing: compact ? 4 : 8) {
                    // The two faders share a single header viewport so both still start and
                    // end together, even when the routing/monitoring/clip controls scroll.
                    if compact {
                        let visibleHeader = FaderDockHeightFit.headerHeight(geo.size.height)
                        ScrollView(.vertical, showsIndicators: true) {
                            headers(viewport: visibleHeader)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .coordinateSpace(name: "FaderDockHeader")
                        .frame(height: visibleHeader)
                        .accessibilityHint("Scroll for routing, pan, input monitoring and clip preview")
                    } else {
                        headers()
                    }
                    HStack(spacing: 0) {
                        DockFader(decibels: Binding(get: { live.faderDecibels }, set: { session.setFader(channelID, decibels: $0) }), meter: meter,
                                  controlName: "\(live.name) volume",
                                  onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Volume") })
                            .frame(width: width)
                        if let aux = sendAux {
                            DockFader(decibels: Binding(
                                get: { FaderDockStrips.sendDecibels(sendLevel(aux)) },
                                set: { session.setFaderDockSend(source: channelID, aux: aux, decibels: $0) }), meter: nil, maximumDecibels: 0, resetDecibels: -120,
                                      controlName: "Send level to \(session.project.track(aux)?.name ?? "aux")",
                                      onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Send") })
                                .frame(width: width)
                                .id(aux)
                        }
                    }
                    .padding(.bottom, 4)
                    HStack(spacing: 0) {
                        levelReadout(StripLevel.text(live.faderDecibels) + " dB", tint: Analog.cream,
                                     label: compact ? "TRACK" : nil)
                            .frame(width: width)
                        if let aux = sendAux {
                            levelReadout(SendLevel.text(sendLevel(aux)), tint: Hardware.capBlue,
                                         label: compact ? "SEND" : nil)
                                .frame(width: width)
                        }
                    }
                    .padding(.bottom, compact ? 4 : 14)
                }
                .frame(maxHeight: .infinity)
            }
            .frame(width: FaderDockStrips.width(withAux: sendAux != nil))
            .overlay(alignment: .leading) {
                if sendAux != nil {
                    Rectangle().fill(Hardware.shade(0.8)).frame(width: 1)
                        .offset(x: width - 0.5).allowsHitTesting(false)
                }
            }
        }

        private func headers(viewport: CGFloat? = nil) -> some View {
            HStack(alignment: .top, spacing: 0) {
                trackHeader(viewport: viewport).frame(width: width)
                if let aux = sendAux { sendHeader(aux).frame(width: width) }
            }
        }

        private func trackHeader(viewport: CGFloat?) -> some View {
            VStack(spacing: 8) {
                // Options: the channel's routing (Output, Bus, Pan Options, Sub Master Fader,
                // Remove Output Assignment), the channel strip menu.
                Button { showRouting = true } label: {
                    Image(systemName: "slider.horizontal.3").font(.system(size: 16)).foregroundStyle(showRouting ? Hardware.capBlue : Hardware.textPrimary).frame(width: 40, height: 30)
                        .background(RoundedRectangle(cornerRadius: 3).fill(showRouting ? Hardware.panelLight : Hardware.shade(0.4)))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Routing options for \(live.name)")
                .popover(isPresented: $showRouting, arrowEdge: .leading) {
                    TrackRoutingMenu(channelID: channelID) { showRouting = false }
                        .sessionScene(session)
                        .paletteScene(background: false)   // the menu draws its own glass
                }
                .padding(.top, 14)
                Text(live.name).font(.system(size: ShellType.caption, weight: .bold))
                    .foregroundStyle(Hardware.creamInk).lineLimit(1).frame(width: 56)
                    .accessibilityLabel(live.name)
                Button { session.pressSolo(channelID) } label: {
                    IlluminatedKey(title: "S", lit: live.solo, litColor: Analog.vocalAmber, width: 40, height: 34, dark: false)
                        .soloSafeMark(live.soloSafe, color: Hardware.creamInk)
                }.buttonStyle(.plain)
                .accessibilityLabel("Solo, \(live.name)")
                .accessibilityValue(live.solo ? "On" : "Off")
                Button { session.setMute(channelID, !live.mute) } label: {
                    IlluminatedKey(title: "M", lit: live.mute, litColor: Analog.audioBlue, width: 40, height: 34, dark: false)
                        .implicitMute(live.implicitMute && !live.mute, color: Analog.audioBlue, corner: 4)
                }.buttonStyle(.plain)
                .accessibilityLabel("Mute, \(live.name)")
                .accessibilityValue(live.mute ? "On" : (live.implicitMute ? "Silenced by solo" : "Off"))
                // I: input monitoring (audio tracks), the same key as the headers and mixer strips.
                if let t = session.project.track(channelID), t.kind == .audio, t.stackKind == nil {
                    MonitorKeyLamp(channelID: channelID, name: t.name, state: session.monitorKeyState(t), hold: session.monitorHold, width: 40, height: 34)
                }
                if live.immersivePlaced {
                    // Immersive project: the 3D puck in the pan knob's place (tap: the Immersive window).
                    ImmersivePuck(channelID: channelID, live: live, size: 34)
                    Text(ImmersiveAxis.x.text(live.immersive.x)).font(.system(size: 8, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Analog.engraving).frame(minWidth: 24)
                } else if live.panMode == .stereoPan {
                    // One stereo image: left/right moves its position, up/down changes its width.
                    // The green arc tracks the actual left and right pan positions in the DSP.
                    FaderStereoPan(
                        pan: Binding(get: { live.pan }, set: { session.setPan(channelID, $0) }),
                        width: Binding(get: { live.stereoWidth }, set: { session.setStereoWidth(channelID, $0) }),
                        onBegin: { session.beginGesture() },
                        onEnd: { session.endGesture(label: "Stereo Pan") }
                    )
                    .id(channelID)
                } else {
                    ColorKnob(value: Binding(get: { (live.pan + 1) / 2 }, set: { session.setPan(channelID, $0 * 2 - 1) }),
                              color: Color(red: 0.78, green: 0.78, blue: 0.76), size: CGFloat(HeaderMixKnobFit.standard),
                              onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Pan") },
                              name: "Pan", arc: PanArc.green, format: { PanReadout.text($0 * 2 - 1) })
                    PanValueText(pan: live.pan, size: 8)
                }
                if live.kind == .audio || live.kind == .midi {
                    Button { session.select(channelID); session.toggleRecord() } label: {
                        IlluminatedKey(title: "R", lit: live.armed, litColor: Analog.recordRed, width: 40, height: 28)
                    }.buttonStyle(.plain)
                    .accessibilityLabel("Record arm, \(live.name)")
                    .accessibilityValue(live.armed ? "On" : "Off")
                }
                // The selected clip's moving waveform, then the peak indicator / clip light,
                // centred over the fader: each in its own box, nothing laid over the fader.
                FaderHeaderPreview(channelID: channelID, meter: meter, viewport: viewport)
            }
        }

        @ViewBuilder private func sendHeader(_ aux: UUID) -> some View {
            if let i = session.faderDockSendIndex(source: channelID, aux: aux),
               let source = session.project.track(channelID), let bus = session.project.track(aux) {
                VStack(spacing: 8) {
                    Image(systemName: "arrow.turn.up.right").font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Hardware.capBlue).frame(width: 40, height: 30)
                        .padding(.top, 14)
                    Text("SEND \(source.sendSlots.firstIndex(of: i).map { $0 + 1 } ?? i + 1)")
                        .font(.system(size: 9, weight: .bold)).foregroundStyle(Hardware.capBlue)
                    Text(bus.name).font(.system(size: 9, weight: .semibold)).foregroundStyle(Hardware.textPrimary)
                        .lineLimit(2).minimumScaleFactor(0.8).multilineTextAlignment(.center)
                        .frame(width: 56).accessibilityLabel("Send to \(bus.name)")
                    SendModeButton(channelID: channelID, bus: i, mode: source.sendMode(i), size: 15, hit: 32)
                    Text(source.sendMode(i).title).font(.system(size: ShellType.small)).foregroundStyle(Hardware.textSecondary)
                        .lineLimit(2).multilineTextAlignment(.center).frame(width: 56)
                }
            }
        }

        private func sendLevel(_ aux: UUID) -> Double {
            guard let i = session.faderDockSendIndex(source: channelID, aux: aux),
                  live.sends.indices.contains(i) else { return 0 }
            return live.sends[i]
        }

        private func levelReadout(_ text: String, tint: Color, label: String? = nil) -> some View {
            VStack(spacing: 1) {
                if let label {
                    Text(label).font(.system(size: ShellType.caption, weight: .semibold))
                        .foregroundStyle(tint).frame(height: 11)
                }
                Text(text).font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.8)
                    .frame(width: 50, height: 18)
                    .background(RoundedRectangle(cornerRadius: 2).fill(Color.white.opacity(0.09)))
            }
            .accessibilityHidden(true) // the faders expose the same values and adjustable actions
        }

    }
}

/// Preserve the clip preview and peak indicator while the compact header scrolls. When they
/// are entirely outside that viewport, do not keep a display-clock or meter observer mounted.
private struct FaderHeaderPreview: View {
    let channelID: UUID
    let meter: ChannelMeter
    let viewport: CGFloat?

    // DockScopeView's 44pt canvas + 11pt label + 2pt gap, then the 18pt peak with 8pt spacing.
    private let height: CGFloat = 83

    var body: some View {
        if let viewport {
            GeometryReader { geo in
                let frame = geo.frame(in: .named("FaderDockHeader"))
                if frame.maxY > 0 && frame.minY < viewport {
                    preview
                } else {
                    Color.clear.accessibilityHidden(true)
                }
            }.frame(width: 56, height: height)
        } else {
            preview
        }
    }

    private var preview: some View {
        VStack(spacing: 8) {
            DockScopeView(channelID: channelID)
            DockPeakLight(meter: meter)
        }
    }
}

/// Brushed-silver inset track, recessed slot, scale, ribbed ivory cap; a thin meter beside it.
struct DockFader: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Binding var decibels: Double
    /// Only the meter bar beside the slot watches it.
    let meter: ChannelMeter?
    var maximumDecibels: Double = 6
    var resetDecibels: Double = 0
    var controlName = "Track level"
    var onBegin: () -> Void = {}
    var onEnd: () -> Void = {}
    @State private var start: Double? = nil

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let capH = AltFader.capHeight
            let travel = max(1, h - capH)
            let top = LongFader.position(forDecibels: maximumDecibels)
            let pos = CGFloat(LongFader.position(forDecibels: min(maximumDecibels, decibels)) / top)
            ZStack(alignment: .top) {
                // Recessed inset (palette well), crisp flat scale ticks
                RoundedRectangle(cornerRadius: 3)
                    .fill(paletteWatch.well.opacity(0.72))
                    .frame(width: 30)
                    .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Hardware.shade(0.6)))
                // Actual send dB marks, with unity at the top (the track's existing ticks stay).
                if meter == nil {
                    ForEach([0.0, -6, -12, -24, -36, -60], id: \.self) { mark in
                        Rectangle().fill(Hardware.textSecondary.opacity(0.65)).frame(width: 22, height: 1)
                            .offset(y: capH / 2 + travel * (1 - CGFloat(LongFader.position(forDecibels: mark) / top)))
                    }
                } else {
                    VStack(spacing: 0) {
                        ForEach(0..<18, id: \.self) { i in
                            Rectangle().fill(Hardware.textSecondary.opacity(0.55)).frame(width: i % 3 == 0 ? 22 : 12, height: 1)
                            Spacer(minLength: 0)
                        }
                    }
                    .frame(width: 30, height: max(0, h - 12)).padding(.top, 6)
                }
                // Recessed slot
                Capsule().fill(Color.black.opacity(0.24)).frame(width: 5, height: max(0, h - 16)).padding(.top, 8)
                // Cap
                RoundedRectangle(cornerRadius: 9)
                    .fill(paletteWatch.crayon ? paletteWatch.accent.opacity(0.8) : paletteWatch.control)
                    .crayonGrain(RoundedRectangle(cornerRadius: 9), active: paletteWatch.crayon && !paletteWatch.strongEdges)
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(paletteWatch.textSecondary.opacity(0.48), lineWidth: 1))
                    .overlay(Capsule().fill(paletteWatch.crayon ? paletteWatch.accentInk : paletteWatch.hud ? paletteWatch.accent : paletteWatch.textPrimary)
                        .frame(width: AltFader.capWidth * 0.56, height: paletteWatch.hud ? 2 : 3))
                    .frame(width: AltFader.capWidth, height: capH)
                    .offset(y: travel * (1 - pos))
                // Only the source track has a channel meter. A send gain is not an aux meter.
                if let meter {
                    HStack { Spacer(); MeterLEDStereoBar(meter: meter, segments: 20).frame(height: h) }
                        .frame(width: 52)
                }
            }
            .frame(width: geo.size.width)
            .contentShape(Rectangle())
            // Trackpad / mouse: the fader pointer (Intelligent Cursor).
            .cursorZone(.fader)
            .gesture(DragGesture(minimumDistance: 1)
                .onChanged { g in
                    guard PressDown.grabMayStart(started: start != nil) else { return }
                    if start == nil { start = LongFader.position(forDecibels: min(maximumDecibels, decibels)) / top; ToolCursor.shared.controlGrabbed(.fader); onBegin() }
                    let fine: Double = abs(g.translation.width) > 40 ? 0.25 : 1     // drag sideways for fine control
                    let p = min(1, max(0, (start ?? 0) - Double(g.translation.height / max(travel, 1)) * fine))
                    decibels = LongFader.decibels(forPosition: p * top)
                }
                .onEnded { _ in if start != nil { start = nil; onEnd() } })
            .onTapGesture(count: 2) { onBegin(); decibels = resetDecibels; onEnd() }
            .optionClickReset { onBegin(); decibels = resetDecibels; onEnd() }
            .onDisappear { if start != nil { start = nil; onEnd() } }
            .accessibilityElement()
            .accessibilityLabel(controlName)
            .accessibilityValue(decibels <= -119 ? "minus infinity" : String(format: "%.1f dB", decibels))
            .accessibilityAdjustableAction { direction in
                onBegin()
                switch direction {
                case .increment: decibels = min(maximumDecibels, decibels <= -119 ? -60 : decibels + 1)
                case .decrement: decibels = max(-120, decibels - 1)
                @unknown default: break
                }
                onEnd()
            }
        }
    }
}

/// The Fader dock's pan knobs draw their actual value arc in this green. Balance fills from
/// 12 o'clock to the pan position; Stereo Pan draws the two endpoints of its stereo image.
enum PanArc {
    /// The knob turns ±135° from the top; the arc follows it.
    static func sweepDegrees(pan: Double) -> Double { min(max(pan, -1), 1) * 135 }
    static let green = Color(red: 0.30, green: 0.86, blue: 0.42)
}

// MARK: - Stereo Pan (position and spread in the same green ring)

/// The ring shows the engine's two actual positions: MixerStrip pans each input side to
/// clamp(pan - width) and clamp(pan + width). Neither the gesture nor drawing changes that law.
enum FaderStereoPanArc {
    static func clampedPan(_ pan: Double) -> Double { pan.isFinite ? min(max(pan, -1), 1) : 0 }
    static func clampedWidth(_ width: Double) -> Double { width.isFinite ? min(max(width, 0), 1) : 1 }
    static func normalized(_ pan: Double) -> Double { (clampedPan(pan) + 1) / 2 }

    static func bounds(pan: Double, width: Double) -> ClosedRange<Double> {
        let p = clampedPan(pan)
        let w = clampedWidth(width)
        return normalized(p - w)...normalized(p + w)
    }
}

/// Pure incremental gesture math. Choose the dominant axis once, after the same dead zone as
/// the other knobs. An incidental sideways movement therefore cannot pan a width adjustment.
/// Each sample starts at the last one, so reversing from either limit responds immediately.
struct FaderStereoPanDrag {
    enum Axis { case position, spread }
    enum Change: Equatable { case pan(Double), width(Double) }
    private(set) var axis: Axis?
    private var pan: Double
    private var width: Double
    private let slack: Double
    private let travel: Double
    private var previousX = 0.0
    private var previousY = 0.0

    init(pan: Double, width: Double, slack: Double = 6, travel: Double = 160) {
        self.pan = FaderStereoPanArc.clampedPan(pan)
        self.width = FaderStereoPanArc.clampedWidth(width)
        self.slack = slack
        self.travel = max(travel, 1)
    }

    mutating func move(x: Double, y: Double, fine: Bool = false) -> Change? {
        if axis == nil {
            guard max(abs(x), abs(y)) > slack else { return nil }
            axis = abs(x) > abs(y) ? .position : .spread
            // Count only the movement beyond breakaway, not the initial touch jitter.
            previousX = x >= 0 ? slack : -slack
            previousY = y >= 0 ? slack : -slack
        }
        let dx = x - previousX, dy = y - previousY
        previousX = x; previousY = y
        let gain = fine ? 0.2 : 1.0
        switch axis {
        case .position:
            let next = min(max(pan + 2 * dx * gain / travel, -1), 1)
            guard next != pan else { return nil }
            pan = next
            return .pan(pan)
        case .spread:
            let next = min(max(width - dy * gain / travel, 0), 1)
            guard next != width else { return nil }
            width = next
            return .width(width)
        case nil: return nil
        }
    }
}

/// One control shared by the Fader Dock and mixer. Modulation remains a separate, live
/// overlay for the mixer; the green base arc always depicts the actual pan endpoints.
struct FaderStereoPan: View {
    @Binding var pan: Double
    @Binding var width: Double
    var showsReadout = true
    var modulation: FaceModulation? = nil
    let onBegin: () -> Void
    let onEnd: () -> Void
    @PaletteWatch() private var paletteWatch: ColorPalette
    @State private var drag: FaderStereoPanDrag?
    @State private var touchStart: CGPoint?
    @State private var lastTap = Date.distantPast

    private let diameter = CGFloat(HeaderMixKnobFit.standard)
    private var widthText: String { "\(Int((FaderStereoPanArc.clampedWidth(width) * 100).rounded()))%" }

    init(pan: Binding<Double>, width: Binding<Double>, showsReadout: Bool = true,
         modulation: FaceModulation? = nil, onBegin: @escaping () -> Void, onEnd: @escaping () -> Void) {
        _pan = pan
        _width = width
        self.showsReadout = showsReadout
        self.modulation = modulation
        self.onBegin = onBegin
        self.onEnd = onEnd
    }

    var body: some View {
        VStack(spacing: 8) {
            VirtualKnobDial(normalized: FaderStereoPanArc.normalized(pan), origin: 0.5,
                            cap: Color(red: 0.78, green: 0.78, blue: 0.76), fill: PanArc.green,
                            diameter: diameter, turning: drag?.axis != nil,
                            stereoRange: FaderStereoPanArc.bounds(pan: pan, width: width))
                .overlay {
                    if let m = modulation {
                        ModulationRing(session: m.session, channel: m.channel, target: m.target,
                                       diameter: diameter, tint: paletteWatch.accent)
                    }
                }
                .contentShape(Rectangle())
                .cursorZone(.pan)
                .gesture(gesture)
                .modifier(KnobModulation(modulation: modulation))

            // The mixer supplies its own value line to keep every strip aligned.
            if showsReadout {
                HStack(spacing: 4) {
                    Text(PanReadout.text(pan))
                    Text(widthText)
                }
                .font(.system(size: ShellType.caption, weight: .semibold, design: .monospaced))
                .foregroundStyle(Analog.engraving)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(width: 56)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Stereo Pan")
        .accessibilityValue("\(PanReadout.text(pan)), spread \(widthText)")
        .accessibilityHint("Drag left or right to pan. Drag up to spread or down to narrow.")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: adjustPan(0.04)
            case .decrement: adjustPan(-0.04)
            @unknown default: break
            }
        }
        .accessibilityAction(named: Text("Widen Stereo Image")) { adjustWidth(0.05) }
        .accessibilityAction(named: Text("Narrow Stereo Image")) { adjustWidth(-0.05) }
        .accessibilityAction(named: Text("Reset Stereo Pan")) { reset() }
        .onDisappear {
            close()
            lastTap = .distantPast
        }
    }

    private var gesture: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .onChanged { g in
                // A new press after a system cancellation must finish the prior undo step.
                if drag != nil, touchStart != g.startLocation { close() }
                guard PressDown.grabMayStart(started: drag != nil) else { return }
                if drag == nil {
                    touchStart = g.startLocation
                    drag = FaderStereoPanDrag(pan: pan, width: width, slack: Double(KnobTurn.slack))
                    KnobTurnActivity.begin()
                    ToolCursor.shared.controlGrabbed(.pan)
                }
                guard var turn = drag else { return }
                let wasTurning = turn.axis != nil
                let change = turn.move(x: Double(g.translation.width), y: Double(g.translation.height),
                                       fine: KnobTurn.fineKeyDown)
                drag = turn
                if !wasTurning, turn.axis != nil {
                    lastTap = .distantPast
                    onBegin()
                }
                // Only the selected dimension updates its existing live project/engine value.
                if let change {
                    switch change {
                    case .pan(let value): pan = value
                    case .width(let value): width = value
                    }
                }
            }
            .onEnded { g in
                guard drag != nil else { return }
                let wasTurning = drag?.axis != nil
                close()
                guard !wasTurning else { return }
                if OptionClick.claim() || g.time.timeIntervalSince(lastTap) < KnobTurn.doubleTapWindow {
                    lastTap = .distantPast
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    reset()
                } else {
                    lastTap = g.time
                }
            }
    }

    private func close() {
        guard let turn = drag else { return }
        drag = nil
        touchStart = nil
        KnobTurnActivity.end()
        if turn.axis != nil { onEnd() }
    }

    private func reset() {
        onBegin()
        pan = 0
        width = 1
        onEnd()
    }

    private func adjustPan(_ delta: Double) {
        onBegin()
        pan = min(max(pan + delta, -1), 1)
        onEnd()
    }

    private func adjustWidth(_ delta: Double) {
        onBegin()
        width = min(max(width + delta, 0), 1)
        onEnd()
    }
}
