// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Fader dock (V) — the approved narrow selected-channel fader
//
// Dark charcoal face, narrow; S and M square keys, a metal pan knob, the R (arm) key, then the
// long fader: brushed-silver inset track with an engraved scale, recessed black slot, ribbed
// ivory cap. It edits the selected channel's own volume/pan/mute/solo (the same values the
// Mixer and track header edit, and the same automation) — never a second gain stage.
// Double-tap the cap for 0 dB; drag slowly near the cap for fine moves.
// Above the fader: the selected clip's moving waveform and the peak / clip light
// (UI/FaderDockScope.swift).
// While Quick Track shows the aux of a tapped send, that one aux gets a full strip beside it, its
// name lit, and the window widens by one strip (Model/FaderDockStrips.swift).

struct FaderDock: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock

    var body: some View {
        let id = session.selectedChannelID
        let aux = session.faderDockAuxID.flatMap { session.project.track($0) != nil ? $0 : nil }
        VStack(spacing: 8) {
            if let id, session.project.track(id) != nil {
                HStack(spacing: 0) {
                    DockBody(channelID: id, live: session.live(id), meter: clock.meter(id))
                        .frame(width: FaderDockStrips.stripWidth)
                    if let aux {
                        // The tapped send's aux, its own strip; another send's aux swaps it in place.
                        Rectangle().fill(Hardware.shade(0.8)).frame(width: 1)
                        DockBody(channelID: aux, live: session.live(aux), meter: clock.meter(aux), lit: true)
                            .frame(width: FaderDockStrips.stripWidth - 1)
                            .id(aux)
                            .transition(.opacity)
                    }
                }
            } else {
                Spacer()
                Text("SELECT\nA TRACK").font(.system(size: 9, weight: .bold)).multilineTextAlignment(.center).foregroundStyle(Hardware.textSecondary)
                Spacer()
            }
        }
        .frame(maxHeight: .infinity)
        // Match the arrangement toolbar, including the outer gutter in RootView.
        .background(Hardware.arrangementChrome.opacity(0.42))
    }

    private struct DockBody: View {
        @PaletteWatch() private var paletteWatch: ColorPalette
        let channelID: UUID
        @ObservedObject var live: ChannelLive
        /// Handed to the peak light and the fader's meter, which watch it themselves.
        let meter: ChannelMeter
        /// The aux of the tapped send: its name is lit.
        var lit = false
        @EnvironmentObject var session: Session
        @State private var showRouting = false

        var body: some View {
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
                Text(live.name).font(.system(size: 8, weight: .bold)).foregroundStyle(lit ? Hardware.capBlue : Hardware.creamInk).lineLimit(1).frame(width: 56)
                Button { session.pressSolo(channelID) } label: {
                    IlluminatedKey(title: "S", lit: live.solo, litColor: Analog.vocalAmber, width: 40, height: 34, dark: false)
                        .soloSafeMark(live.soloSafe, color: Hardware.creamInk)
                }.buttonStyle(.plain)
                Button { session.setMute(channelID, !live.mute) } label: {
                    IlluminatedKey(title: "M", lit: live.mute, litColor: Analog.audioBlue, width: 40, height: 34, dark: false)
                        .implicitMute(live.implicitMute && !live.mute, color: Analog.audioBlue, corner: 4)
                }.buttonStyle(.plain)
                // I: input monitoring (audio tracks), the same key as the headers and mixer strips.
                if let t = session.project.track(channelID), t.kind == .audio, t.stackKind == nil {
                    MonitorKeyLamp(channelID: channelID, name: t.name, state: session.monitorKeyState(t), hold: session.monitorHold, width: 40, height: 34)
                }
                if live.immersivePlaced {
                    // Immersive project: the 3D puck in the pan knob's place (tap: the Immersive window).
                    ImmersivePuck(channelID: channelID, live: live, size: 34)
                    Text(ImmersiveAxis.x.text(live.immersive.x)).font(.system(size: 8, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Analog.engraving).frame(minWidth: 24)
                } else {
                    ColorKnob(value: Binding(get: { (live.pan + 1) / 2 }, set: { session.setPan(channelID, $0 * 2 - 1) }),
                              color: Color(red: 0.78, green: 0.78, blue: 0.76), size: CGFloat(HeaderMixKnobFit.standard),
                              onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Pan") },
                              name: "Pan", arc: PanArc.green, format: { PanReadout.text($0 * 2 - 1) })
                        // The pan ring: the knob's own value arc, green, from the top (centre) to
                        // the pan position (it used to be a ring laid over the knob).
                    PanValueText(pan: live.pan, size: 8)
                }
                if live.panMode == .stereoPan && !live.immersivePlaced {
                    // Pan Options › Stereo Pan: the spread of the stereo image, in its own box.
                    ColorKnob(value: Binding(get: { live.stereoWidth }, set: { session.setStereoWidth(channelID, $0) }),
                              color: Color(red: 0.78, green: 0.78, blue: 0.76), size: CGFloat(HeaderMixKnobFit.standard), bipolar: false,
                              onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Spread") },
                              defaultValue: 1, name: "Spread", arc: PanArc.green,
                              format: { "\(Int(($0 * 100).rounded()))%" })
                    Text("SPREAD").font(.system(size: 7, weight: .bold)).foregroundStyle(Analog.engraving)
                }
                if live.kind == .audio || live.kind == .midi {
                    Button { session.select(channelID); session.toggleRecord() } label: {
                        IlluminatedKey(title: "R", lit: live.armed, litColor: Analog.recordRed, width: 40, height: 28)
                    }.buttonStyle(.plain)
                }
                // The selected clip's moving waveform, then the peak indicator / clip light,
                // centred over the fader: each in its own box, nothing laid over the fader.
                DockScopeView(channelID: channelID)
                DockPeakLight(meter: meter)
                DockFader(decibels: Binding(get: { live.faderDecibels }, set: { session.setFader(channelID, decibels: $0) }), meter: meter,
                          onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Volume") })
                    .padding(.bottom, 4)
                Text(StripLevel.text(live.faderDecibels) + " dB")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced)).foregroundStyle(Analog.cream)
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .frame(width: 50, height: 18).background(RoundedRectangle(cornerRadius: 2).fill(Color.white.opacity(0.09)))
                    .padding(.bottom, 14)
            }
            .frame(maxWidth: .infinity)
        }
    }
}

/// Brushed-silver inset track, recessed slot, scale, ribbed ivory cap; a thin meter beside it.
struct DockFader: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Binding var decibels: Double
    /// Only the meter bar beside the slot watches it.
    let meter: ChannelMeter
    var onBegin: () -> Void = {}
    var onEnd: () -> Void = {}
    @State private var start: Double? = nil

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let capH = AltFader.capHeight
            let travel = max(1, h - capH)
            let pos = CGFloat(LongFader.position(forDecibels: decibels))
            ZStack(alignment: .top) {
                // Recessed inset (palette well), crisp flat scale ticks
                RoundedRectangle(cornerRadius: 3)
                    .fill(LinearGradient(colors: [Color.white.opacity(0.10), Color.black.opacity(0.16)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 30)
                    .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Hardware.shade(0.6)))
                // Scale ticks
                VStack(spacing: 0) {
                    ForEach(0..<18, id: \.self) { i in
                        Rectangle().fill(Hardware.textSecondary.opacity(0.55)).frame(width: i % 3 == 0 ? 22 : 12, height: 1)
                        Spacer(minLength: 0)
                    }
                }
                .frame(width: 30, height: h - 12).padding(.top, 6)
                // Recessed slot
                Capsule().fill(Color.black.opacity(0.24)).frame(width: 5, height: h - 16).padding(.top, 8)
                // Cap
                RoundedRectangle(cornerRadius: 9)
                    .fill(LinearGradient(colors: [Color.white.opacity(0.32), Color.white.opacity(0.08)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.white.opacity(0.35), lineWidth: 1))
                    .overlay(Capsule().fill(paletteWatch.hud ? paletteWatch.accent : paletteWatch.textPrimary)
                        .frame(width: AltFader.capWidth * 0.56, height: paletteWatch.hud ? 2 : 3))
                    .frame(width: AltFader.capWidth, height: capH)
                    .offset(y: travel * (1 - pos))
                // Meter, to the right
                HStack { Spacer(); MeterLEDStereoBar(meter: meter, segments: 20).frame(height: h) }
                    .frame(width: 52)
            }
            .frame(width: geo.size.width)
            .contentShape(Rectangle())
            // Trackpad / mouse: the fader pointer (Intelligent Cursor).
            .cursorZone(.fader)
            .gesture(DragGesture(minimumDistance: 1)
                .onChanged { g in
                    guard PressDown.grabMayStart(started: start != nil) else { return }
                    if start == nil { start = LongFader.position(forDecibels: decibels); ToolCursor.shared.controlGrabbed(.fader); onBegin() }
                    let fine: Double = abs(g.translation.width) > 40 ? 0.25 : 1     // drag sideways for fine control
                    let p = min(1, max(0, (start ?? 0) - Double(g.translation.height / max(travel, 1)) * fine))
                    decibels = LongFader.decibels(forPosition: p)
                }
                .onEnded { _ in if start != nil { start = nil; onEnd() } })
            .onTapGesture(count: 2) { onBegin(); decibels = 0; onEnd() }
            .optionClickReset { onBegin(); decibels = 0; onEnd() }
        }
    }
}

/// The green ring of a pan knob: the Fader dock's pan knob draws its value arc
/// in this green, from 12 o'clock (centre) round to where the pan points, left or right, so how
/// far it is panned reads at a glance. It is the knob's own arc (UI/VirtualKnob.swift).
enum PanArc {
    /// The knob turns ±135° from the top; the arc follows it.
    static func sweepDegrees(pan: Double) -> Double { min(max(pan, -1), 1) * 135 }
    static let green = Color(red: 0.30, green: 0.86, blue: 0.42)
}
