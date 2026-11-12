// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - ARPEGGIATOR (stock MIDI FX): the face
//
// Soft (neumorphic) face on the stock plug-in kit's pieces, with its own cyan accent. The same
// engine and parameter map as the 500-series ARP (ArpModule.parameters); only the face differs.
//   Top      ARPEGGIATOR, a status line (MODE · RATE · OCTAVES · GATE), the LATCH key.
//   Middle   RATE keys, MODE keys, OCTAVES keys and the GATE knob, each value in its fixed place.
//   Bottom   PATTERN: the first 16 steps for a C–G–E chord (played in that order) at the
//            current MODE and OCTAVES, each step as long as the GATE. It comes from
//            ArpModule.pattern, the same order the engine plays.
// Nothing is drawn over anything else, and nothing here takes the trackpad's scroll.

enum MidiStockFaces {
    static let canvas = CGSize(width: 1020, height: 560)

    /// The face of a stock MIDI FX (`MidiProcessorDescriptor.stock`).
    @MainActor @ViewBuilder static func face(instanceID: UUID, descriptor: MidiProcessorDescriptor) -> some View {
        MidiStockFaceRoot(accent: .arpeggio) {
            ArpStockFace(instanceID: instanceID, parameters: descriptor.parameters)
        }
    }
}

extension FaceAccent {
    static let arpeggio = FaceAccent(light: Color(red: 0.04, green: 0.55, blue: 0.66), dark: Color(red: 0.22, green: 0.84, blue: 0.95))
}

/// Theme, accent and canvas for a stock MIDI FX face (they read and write through the session,
/// not a kit instance, so they skip InstrumentFaceRoot's FaceState).
private struct MidiStockFaceRoot<Content: View>: View {
    @PaletteWatch() private var palette: ColorPalette
    let accent: FaceAccent
    @ViewBuilder let content: () -> Content

    var body: some View {
        FaceCanvas(design: MidiStockFaces.canvas) {
            content().padding(KitFaceLayout.gap)
        }
        .environment(\.faceAccent, accent.color(palette))
        .environment(\.pluginFace, false)          // follows the shell's palette and theme
        .background(palette.panel)
    }
}

private struct ArpStockFace: View {
    @EnvironmentObject var session: Session
    let instanceID: UUID
    let parameters: [ParameterSpec]

    private func spec(_ id: ParameterID) -> ParameterSpec { parameters.first { $0.id == id }! }
    private func live(_ id: ParameterID) -> ParameterLive { session.live(instance: instanceID, parameter: id) }

    var body: some View {
        let rate = spec("arp.rate"), mode = spec("arp.mode"), octaves = spec("arp.octaves"), gate = spec("arp.gate"), latch = spec("arp.latch")
        VStack(spacing: KitFaceLayout.gap) {
            ArpStockHeader(mode: live(mode.id), rate: live(rate.id), octaves: live(octaves.id), gate: live(gate.id), latch: live(latch.id),
                           specs: (mode, rate, octaves, gate), latchSpec: latch, instanceID: instanceID)
                .frame(height: 58)
            HStack(spacing: KitFaceLayout.gap) {
                FacePlate(rate.label, rule: true) { ArpStockKeys(spec: rate, live: live(rate.id), instanceID: instanceID) }
                    .frame(maxWidth: .infinity)
                FacePlate(mode.label, rule: true) { ArpStockKeys(spec: mode, live: live(mode.id), instanceID: instanceID) }
                    .frame(maxWidth: .infinity)
            }
            .frame(height: 118)
            HStack(spacing: KitFaceLayout.gap) {
                FacePlate(octaves.label, rule: true) { ArpStockKeys(spec: octaves, live: live(octaves.id), instanceID: instanceID) }
                    .frame(maxWidth: .infinity)
                FacePlate(gate.label, rule: true) { ArpStockKnob(spec: gate, live: live(gate.id), instanceID: instanceID) }
                    .frame(width: 240)
            }
            .frame(height: 140)
            FacePlate("PATTERN", rule: true, fit: false) {
                ArpPatternStrip(mode: live(mode.id), octaves: live(octaves.id), gate: live(gate.id), gateSpec: gate)
            }
            .frame(maxHeight: .infinity)
        }
    }
}

/// NAME, the live status line and the LATCH key.
private struct ArpStockHeader: View {
    @EnvironmentObject var session: Session
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    @ObservedObject var mode: ParameterLive
    @ObservedObject var rate: ParameterLive
    @ObservedObject var octaves: ParameterLive
    @ObservedObject var gate: ParameterLive
    @ObservedObject var latch: ParameterLive
    let specs: (mode: ParameterSpec, rate: ParameterSpec, octaves: ParameterSpec, gate: ParameterSpec)
    let latchSpec: ParameterSpec
    let instanceID: UUID

    private var status: String {
        let octaveCount = Int(octaves.value.rounded()) + 1
        let octaveText = octaveCount == 1 ? "1 OCTAVE" : "\(octaveCount) OCTAVES"
        return [specs.mode.formatted(mode.value), specs.rate.formatted(rate.value), octaveText,
                "GATE " + specs.gate.formatted(gate.value)].joined(separator: "  ·  ")
    }

    var body: some View {
        let on = latch.value >= 0.5
        FaceHeader("ARPEGGIATOR", "Stock MIDI FX · Danger Audio", status: status, lamp: on) {
            Button {
                session.beginGesture()
                session.setParameter(instance: instanceID, latchSpec.id, value: on ? 0 : 1)
                session.endGesture(label: latchSpec.label)
            } label: {
                Text(latchSpec.label)
                    .font(.system(size: 12, weight: .heavy))
                    .kerning(1.2)
                    .foregroundStyle(palette.textPrimary)
                    .frame(width: 96, height: 34)
                    .faceKey(on: on, accent: accent)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(latchSpec.label)
            .accessibilityValue(on ? "On" : "Off")
        }
    }
}

/// A step parameter as a row of keys, the picked one lit.
private struct ArpStockKeys: View {
    @EnvironmentObject var session: Session
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    let spec: ParameterSpec
    @ObservedObject var live: ParameterLive
    let instanceID: UUID

    var body: some View {
        let picked = Int(live.value.rounded())
        HStack(spacing: 8) {
            ForEach(Array(spec.stepNames.enumerated()), id: \.offset) { i, name in
                Button {
                    guard i != picked else { return }
                    session.beginGesture()
                    session.setParameter(instance: instanceID, spec.id, value: Double(i))
                    session.endGesture(label: spec.label)
                } label: {
                    Text(name)
                        .font(.system(size: 13, weight: .heavy))
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .faceKey(on: i == picked, accent: accent)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(spec.label) \(name)")
                .accessibilityAddTraits(i == picked ? .isSelected : [])
            }
        }
        .padding(.vertical, 4)
    }
}

/// A continuous parameter on the kit's virtual knob (up / down, Shift = fine, double-tap = default).
private struct ArpStockKnob: View {
    @EnvironmentObject var session: Session
    let spec: ParameterSpec
    @ObservedObject var live: ParameterLive
    let instanceID: UUID

    var body: some View {
        let spec = self.spec, session = self.session, instanceID = self.instanceID, id = spec.id
        let format = FaceFormat.auto.parts(live.value, spec)
        FaceValueKnob(normalized: spec.normalized(live.value), value: format.value, unit: format.unit, label: "", size: 78,
                      defaultNormalized: spec.normalized(spec.defaultValue), accessibilityValue: spec.formatted(live.value),
                      onBegin: { session.beginGesture() },
                      onChange: { session.setParameter(instance: instanceID, id, value: spec.denormalized($0)) },
                      onEnd: { session.endGesture(label: spec.label) })
            .frame(maxWidth: .infinity)
    }
}

/// The first 16 steps for a C–G–E chord at the current MODE and OCTAVES; each bar is as long
/// as the GATE and sits as high as its note. RANDOM shows that there is no fixed order.
private struct ArpPatternStrip: View {
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    @ObservedObject var mode: ParameterLive
    @ObservedObject var octaves: ParameterLive
    @ObservedObject var gate: ParameterLive
    let gateSpec: ParameterSpec
    static let steps = 16
    static let chord = [0, 7, 4]           // C, G, E as played

    var body: some View {
        let octaveCount = Int(octaves.value.rounded()) + 1
        let pitches = ArpModule.pattern(mode: Int(mode.value.rounded()), octaves: octaveCount, played: Self.chord, steps: Self.steps)
        let top = Double(12 * octaveCount - 1)
        let gateFraction = CGFloat(min(max(gate.value / max(gateSpec.maximum, 1), 0.05), 1))
        GeometryReader { g in
            let cell = g.size.width / CGFloat(Self.steps)
            let barH: CGFloat = 12
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.well)
                ForEach(0..<Self.steps, id: \.self) { s in
                    Rectangle().fill(palette.textPrimary.opacity(s % 4 == 0 ? 0.22 : 0.08))
                        .frame(width: 1, height: g.size.height)
                        .offset(x: CGFloat(s) * cell)
                }
                if let pitches {
                    ForEach(Array(pitches.enumerated()), id: \.offset) { s, p in
                        let y = (g.size.height - barH - 12) * CGFloat(1 - Double(p) / max(top, 1)) + 6
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(accent)
                            .frame(width: max(4, (cell - 4) * gateFraction), height: barH)
                            .offset(x: CGFloat(s) * cell + 2, y: y)
                    }
                } else {
                    Text("RANDOM: EACH STEP PICKS ANY HELD NOTE")
                        .font(.system(size: 13, weight: .heavy))
                        .kerning(1.2)
                        .foregroundStyle(palette.textSecondary)
                        .frame(width: g.size.width, height: g.size.height)
                }
            }
            .animation(.easeOut(duration: 0.18), value: pitches ?? [])
        }
        .accessibilityElement()
        .accessibilityLabel("Pattern preview")
    }
}
