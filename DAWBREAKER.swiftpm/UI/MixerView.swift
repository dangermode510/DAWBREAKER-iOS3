// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Track inspector (tap the name)

struct TrackInspectorView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let channelID: UUID
    @EnvironmentObject var session: Session
    @State private var name = ""
    @State private var toneOn = false
    @State private var toneHz = 220.0
    @State private var toneDB = -18.0

    private static let trimSpec = ParameterSpec(id: "track.trim", label: "INPUT TRIM", minimum: -24, maximum: 24, defaultValue: 0, unit: .decibels)
    private static let hzSpec = ParameterSpec(id: "test.hz", label: "FREQ", minimum: 20, maximum: 20000, defaultValue: 220, unit: .hertz, taper: .logarithmic)
    private static let dbSpec = ParameterSpec(id: "test.level", label: "LEVEL", minimum: -60, maximum: 0, defaultValue: -18, unit: .decibels)

    var body: some View {
        let live = session.live(channelID)
        InspectorBody(channelID: channelID, live: live, name: $name, toneOn: $toneOn, toneHz: $toneHz, toneDB: $toneDB)
            .onAppear {
                if let t = session.project.track(channelID) {
                    name = t.name
                    toneOn = t.testSignal != nil
                    toneHz = t.testSignal?.frequencyHz ?? 220
                    toneDB = t.testSignal?.levelDecibels ?? -18
                }
            }
    }

    private struct InspectorBody: View {
        @PaletteWatch() private var paletteWatch: ColorPalette
        let channelID: UUID
        @ObservedObject var live: ChannelLive
        @Binding var name: String
        @Binding var toneOn: Bool
        @Binding var toneHz: Double
        @Binding var toneDB: Double
        @EnvironmentObject var session: Session

        var body: some View {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    EngravedLabel(text: "TRACK", size: 9, color: Hardware.textSecondary)
                    TextField("Name", text: $name, onCommit: { session.rename(channelID, name) })
                        .font(Hardware.readout(14))
                        .foregroundStyle(Hardware.textPrimary)
                        .textFieldStyle(.plain)
                        .padding(6)
                        .background(RoundedRectangle(cornerRadius: 3).fill(Hardware.glass))
                }
                // Knob beside the MONITOR keys when the panel is wide enough, above them when
                // it is narrow (the note wraps under both): the body never lays out wider than
                // the Inspector it sits in.
                VStack(alignment: .leading, spacing: 6) {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 18) { trimKnob; monitorKeys }
                        VStack(alignment: .leading, spacing: 10) { trimKnob; monitorKeys }
                    }
                    Text("AUTO hears the input while the track is armed; ON always; OFF never. The input plays through the track's plug-ins, sends and fader.")
                        .font(.system(size: 9)).foregroundStyle(Hardware.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Divider().background(Hardware.hairline)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        EngravedLabel(text: "TEST SIGNAL", size: 9, color: toneOn ? Hardware.amberInk : Hardware.textPrimary)
                        Spacer()
                        SquareSwitch(title: toneOn ? "ON" : "OFF", isOn: toneOn, onColor: Hardware.capAmber, width: 44) {
                            toneOn.toggle()
                            session.setTestSignal(channelID, toneOn ? TestSignal(frequencyHz: toneHz, levelDecibels: toneDB) : nil)
                        }
                    }
                    Text("A labelled sine for checking the signal path before recording exists. It is not a sound source for your mix and is saved as a test signal, nothing else.")
                        .font(.system(size: 9)).foregroundStyle(Hardware.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 18) {
                        HardwareKnob(value: Binding(get: { toneHz }, set: { toneHz = $0; pushTone() }), spec: TrackInspectorView.hzSpec, cap: Hardware.capAmber, diameter: CGFloat(HeaderMixKnobFit.standard),
                                     onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Test signal") })
                        HardwareKnob(value: Binding(get: { toneDB }, set: { toneDB = $0; pushTone() }), spec: TrackInspectorView.dbSpec, cap: Hardware.capAmber, diameter: CGFloat(HeaderMixKnobFit.standard),
                                     onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Test signal") })
                    }
                    .disabled(!toneOn)
                    .opacity(toneOn ? 1 : 0.5)
                }
                if live.kind == .audio || live.kind == .midi {
                    Divider().background(Hardware.hairline)
                    HardwareKey(title: "REMOVE TRACK", icon: "trash") {
                        session.removeTrack(channelID)
                    }
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 16)
            // Takes the Inspector's width (no fixed width: a fixed 320 pt body made the whole
            // Inspector lay out wider than its panel, centred and cut off on both sides).
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Hardware.panel)
        }

        private var trimKnob: some View {
            HardwareKnob(
                value: Binding(get: { live.trimDecibels }, set: { session.setTrim(channelID, decibels: $0) }),
                spec: TrackInspectorView.trimSpec, cap: Hardware.capBlack, diameter: CGFloat(HeaderMixKnobFit.standard),
                onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Input trim") }
            )
        }

        private var monitorKeys: some View {
            VStack(alignment: .leading, spacing: 4) {
                EngravedLabel(text: "MONITOR", size: 8)
                HStack(spacing: 3) {
                    ForEach(MonitorMode.allCases, id: \.self) { mode in
                        SquareSwitch(title: mode.rawValue, isOn: live.monitor == mode, onColor: Hardware.capGreen, width: 40) {
                            session.setMonitor(channelID, mode)
                        }
                    }
                }
            }
        }

        private func pushTone() {
            guard toneOn else { return }
            session.setTestSignalLive(channelID, TestSignal(frequencyHz: toneHz, levelDecibels: toneDB))
        }
    }
}

/// Shows `content` at its natural size, scaled down (never up) to fit `available` height.
/// Layout takes the scaled size, so neighbours and scroll views see the real footprint.
/// Scales its content down (never up) so its full natural height fits `available`: every
/// fader, meter and label stays on screen and keeps animating, just smaller.
/// The natural size is read straight from a GeometryReader (onAppear / onChange). The old
/// preference-key version didn't update inside the mixer's ScrollView, so the size stayed
/// zero, and a zero-size frame pushed the strips down under the bottom toolbar. There's no
/// lower limit now (it used to stop at 40 %, which let tall content spill out).
struct FitToHeight<Content: View>: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let available: CGFloat
    @ViewBuilder let content: Content
    @State private var natural: CGSize = .zero

    static func scale(natural: CGFloat, available: CGFloat) -> CGFloat {
        natural > 0 && available > 0 ? min(1, available / natural) : 1
    }

    var body: some View {
        let scale = Self.scale(natural: natural.height, available: available)
        content
            .fixedSize()
            .background(GeometryReader { g in
                Color.clear
                    .onAppear { natural = g.size }
                    .onChange(of: g.size) { natural = $0 }
            })
            .scaleEffect(scale, anchor: .topLeading)
            // Until it has been measured, don't squeeze it into a zero-size box.
            .frame(width: natural.width > 0 ? natural.width * scale : nil,
                   height: natural.height > 0 ? natural.height * scale : nil, alignment: .topLeading)
    }
}

