// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Fader dock (V) — the approved narrow selected-channel fader
//
// Dark charcoal face, narrow; S and M square keys, a metal pan knob, the R (arm) key, then the
// long fader: brushed-silver inset track with an engraved scale, recessed black slot, ribbed
// ivory cap. It edits the selected channel's own volume/pan/mute/solo (the same values the
// Mixer and track header edit, and the same automation) — never a second gain stage.
// Double-tap the cap for 0 dB; drag slowly near the cap for fine moves.

struct FaderDock: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock

    var body: some View {
        let id = session.selectedChannelID
        VStack(spacing: 8) {
            if let id, session.project.track(id) != nil {
                DockBody(channelID: id, live: session.live(id), meter: clock.meter(id))
            } else {
                Spacer()
                Text("SELECT\nA TRACK").font(.system(size: 9, weight: .bold)).multilineTextAlignment(.center).foregroundStyle(Hardware.textSecondary)
                Spacer()
            }
        }
        .frame(maxHeight: .infinity)
        .background(
            ZStack {
                LinearGradient(colors: [Hardware.panel, Hardware.surround], startPoint: .top, endPoint: .bottom)
                VStack { HStack { ScrewHead(); Spacer(); ScrewHead() }; Spacer(); HStack { ScrewHead(); Spacer(); ScrewHead() } }.padding(3)
            }
        )
        .overlay(alignment: .trailing) { Rectangle().fill(Color.black.opacity(0.8)).frame(width: 1) }
    }

    private struct DockBody: View {
        @PaletteWatch() private var paletteWatch: ColorPalette
        let channelID: UUID
        @ObservedObject var live: ChannelLive
        @ObservedObject var meter: ChannelMeter
        @EnvironmentObject var session: Session

        var body: some View {
            VStack(spacing: 8) {
                Image(systemName: "slider.horizontal.3").font(.system(size: 16)).foregroundStyle(Hardware.textPrimary).frame(width: 40, height: 30)
                    .background(RoundedRectangle(cornerRadius: 3).fill(Color.black.opacity(0.4)))
                    .padding(.top, 14)
                Text(live.name).font(.system(size: 8, weight: .bold)).foregroundStyle(Analog.cream).lineLimit(1).frame(width: 56)
                Button { session.setSolo(channelID, !live.solo) } label: { IlluminatedKey(title: "S", lit: live.solo, litColor: Analog.vocalAmber, width: 40, height: 34, dark: false) }.buttonStyle(.plain)
                Button { session.setMute(channelID, !live.mute) } label: { IlluminatedKey(title: "M", lit: live.mute, litColor: Analog.audioBlue, width: 40, height: 34, dark: false) }.buttonStyle(.plain)
                ColorKnob(value: Binding(get: { (live.pan + 1) / 2 }, set: { session.setPan(channelID, $0 * 2 - 1) }),
                          color: Color(red: 0.78, green: 0.78, blue: 0.76), size: 34,
                          onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Pan") })
                    // Logic's pan ring: a green arc from the top (centre) to the pan position.
                    .overlay(PanArc(pan: live.pan, diameter: 44).allowsHitTesting(false))
                PanValueText(pan: live.pan, size: 8)
                if live.kind == .audio || live.kind == .midi {
                    Button { session.select(channelID); session.toggleRecord() } label: {
                        IlluminatedKey(title: "R", lit: live.armed, litColor: Analog.recordRed, width: 40, height: 28)
                    }.buttonStyle(.plain)
                }
                DockFader(decibels: Binding(get: { live.faderDecibels }, set: { session.setFader(channelID, decibels: $0) }), meter: meter,
                          onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Volume") })
                    .padding(.bottom, 4)
                Text(live.faderDecibels <= -119 ? "-∞" : String(format: "%.1f", live.faderDecibels))
                    .font(.system(size: 10, weight: .semibold, design: .monospaced)).foregroundStyle(Analog.cream)
                    .frame(width: 50, height: 18).background(RoundedRectangle(cornerRadius: 2).fill(Color.black.opacity(0.85)))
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
    @ObservedObject var meter: ChannelMeter
    var onBegin: () -> Void = {}
    var onEnd: () -> Void = {}
    @State private var start: Double? = nil

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let capH: CGFloat = 46
            let travel = h - capH
            let pos = CGFloat(LongFader.position(forDecibels: decibels))
            ZStack(alignment: .top) {
                // Recessed inset (palette well), crisp flat scale ticks
                RoundedRectangle(cornerRadius: 3)
                    .fill(Hardware.rail)
                    .frame(width: 30)
                    .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Color.black.opacity(0.6)))
                // Scale ticks
                VStack(spacing: 0) {
                    ForEach(0..<18, id: \.self) { i in
                        Rectangle().fill(Hardware.textSecondary.opacity(0.55)).frame(width: i % 3 == 0 ? 22 : 12, height: 1)
                        Spacer(minLength: 0)
                    }
                }
                .frame(width: 30, height: h - 12).padding(.top, 6)
                // Recessed slot
                Capsule().fill(Color.black).frame(width: 5, height: h - 16).padding(.top, 8)
                // Cap
                IvoryCap(width: 30, height: capH)
                    .offset(y: travel * (1 - pos))
                // Meter, to the right
                HStack { Spacer(); LEDBar(decibels: max(meter.leftDecibels, meter.rightDecibels), segments: 20, width: 3).frame(height: h) }
                    .frame(width: 52)
            }
            .frame(width: geo.size.width)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1)
                .onChanged { g in
                    if start == nil { start = LongFader.position(forDecibels: decibels); onBegin() }
                    let fine: Double = abs(g.translation.width) > 40 ? 0.25 : 1     // drag sideways for fine control
                    let p = min(1, max(0, (start ?? 0) - Double(g.translation.height / max(travel, 1)) * fine))
                    decibels = LongFader.decibels(forPosition: p)
                }
                .onEnded { _ in start = nil; onEnd() })
            .onTapGesture(count: 2) { onBegin(); decibels = 0; onEnd() }
        }
    }
}

/// The green ring around a pan knob: from 12 o'clock (centre) round to where the pan points,
/// left or right, so how far it is panned reads at a glance (Logic for iPad).
struct PanArc: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let pan: Double          // -1 … +1
    let diameter: CGFloat
    /// The knob turns ±135° from the top; the arc follows it.
    static func sweepDegrees(pan: Double) -> Double { min(max(pan, -1), 1) * 135 }

    var body: some View {
        let sweep = PanArc.sweepDegrees(pan: pan)
        ZStack {
            Circle().stroke(Color.black.opacity(0.55), lineWidth: 3)
            Path { p in
                p.addArc(center: CGPoint(x: diameter / 2, y: diameter / 2), radius: diameter / 2,
                         startAngle: .degrees(-90), endAngle: .degrees(-90 + sweep), clockwise: sweep < 0)
            }
            .stroke(Color(red: 0.30, green: 0.86, blue: 0.42), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            .shadow(color: Color(red: 0.30, green: 0.86, blue: 0.42).opacity(0.6), radius: 2)
        }
        .frame(width: diameter, height: diameter)
        .animation(.easeOut(duration: 0.08), value: pan)
        .accessibilityHidden(true)
    }
}
