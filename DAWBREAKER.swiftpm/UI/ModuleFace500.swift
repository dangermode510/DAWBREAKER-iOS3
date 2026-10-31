// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The 500-series module face
//
// Every stock module gets a front panel built from its descriptor: an engraved title strip
// in the category's colour, knobs for the continuous parameters (three to a row), switches
// and selectors underneath, the output lamp, and a gain-reduction meter on dynamics modules.
// One face for all of them means every knob is the same parameter map the engine uses —
// a knob here, a MIDI assignment and a preset all point at the same ParameterID.

struct ModuleFace500: View {
    let instanceID: UUID
    let parameters: [ParameterSpec]
    let categoryLabel: String
    let tint: Color
    let showsLevel: Bool
    let showsGR: Bool
    let showsPitch: Bool
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock

    init(instanceID: UUID, descriptor: ProcessorDescriptor) {
        self.instanceID = instanceID
        parameters = descriptor.parameters
        categoryLabel = descriptor.category.rawValue
        tint = ModuleFace500.tint(for: descriptor.category)
        showsLevel = true
        showsGR = descriptor.category == .dynamics
        showsPitch = descriptor.typeID == "danger.tune" || descriptor.typeID == "danger.tuner"
    }

    init(instanceID: UUID, midi descriptor: MidiProcessorDescriptor) {
        self.instanceID = instanceID
        parameters = descriptor.parameters
        categoryLabel = "MIDI FX · " + descriptor.category.rawValue
        tint = Hardware.capGreen
        showsLevel = false
        showsGR = false
        showsPitch = false
    }

    private var knobs: [ParameterSpec] { parameters.filter { !$0.isSwitch } }
    private var switches: [ParameterSpec] { parameters.filter { $0.isSwitch } }

    var body: some View {
        let meter = clock.meter(module: instanceID)
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Rectangle().fill(tint).frame(width: 4, height: 14)
                Text(categoryLabel).font(Hardware.label(7)).kerning(1).foregroundStyle(Hardware.dim)
                Spacer()
                Text("DANGER AUDIO").font(Hardware.label(6)).kerning(1).foregroundStyle(Hardware.dim.opacity(0.7))
            }
            HStack(alignment: .top, spacing: 10) {
                if showsLevel {
                    VStack(spacing: 6) {
                        ModuleLevelLamp(meter: meter)
                        if showsGR { GainReductionLamp(meter: meter) }
                    }
                }
                VStack(spacing: 8) {
                    if showsPitch { PitchReadout(meter: meter) }
                    let rows = stride(from: 0, to: knobs.count, by: 3).map { Array(knobs[$0..<min($0 + 3, knobs.count)]) }
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        HStack(spacing: 12) {
                            ForEach(row, id: \.id) { spec in knob(spec) }
                        }
                    }
                    if !switches.isEmpty {
                        let srows = stride(from: 0, to: switches.count, by: 2).map { Array(switches[$0..<min($0 + 2, switches.count)]) }
                        ForEach(Array(srows.enumerated()), id: \.offset) { _, row in
                            HStack(spacing: 6) {
                                ForEach(row, id: \.id) { spec in
                                    if spec.unit == .toggle { toggle(spec) } else { selector(spec) }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func knob(_ spec: ParameterSpec) -> some View {
        let live = session.live(instance: instanceID, parameter: spec.id)
        let size: CGFloat = knobs.count <= 3 ? 40 : (knobs.count <= 6 ? 34 : 28)
        return ParameterKnob(live: live, spec: spec, cap: knobs.first?.id == spec.id ? tint : Hardware.capBlack, size: size,
                             set: { session.setParameter(instance: instanceID, spec.id, value: $0) },
                             begin: { session.beginGesture() }, end: { session.endGesture(label: spec.label) })
    }

    private func toggle(_ spec: ParameterSpec) -> some View {
        let live = session.live(instance: instanceID, parameter: spec.id)
        return ParameterToggle(live: live, title: spec.label) { on in
            session.beginGesture()
            session.setParameter(instance: instanceID, spec.id, value: on ? 1 : 0)
            session.endGesture(label: spec.label)
        }
    }

    private func selector(_ spec: ParameterSpec) -> some View {
        let live = session.live(instance: instanceID, parameter: spec.id)
        return ParameterSelector(live: live, spec: spec, tint: tint) { v in
            session.beginGesture()
            session.setParameter(instance: instanceID, spec.id, value: v)
            session.endGesture(label: spec.label)
        }
    }

    static func tint(for category: EffectCategory) -> Color {
        switch category {
        case .dynamics: return Hardware.capRed
        case .eq: return Hardware.capBlue
        case .filter: return Color(red: 0.20, green: 0.60, blue: 0.62)
        case .distortion, .ampsAndPedals: return Hardware.capAmber
        case .delay: return Color(red: 0.55, green: 0.38, blue: 0.75)
        case .reverb: return Color(red: 0.30, green: 0.50, blue: 0.80)
        case .modulation: return Hardware.capGreen
        case .pitch: return Color(red: 0.85, green: 0.45, blue: 0.18)
        case .imaging: return Color(red: 0.75, green: 0.70, blue: 0.30)
        case .utility: return Hardware.dim
        }
    }
}

/// A stepped selector (ratio, mode, sync) that cycles with a tap and offers the list on long press.
struct ParameterSelector: View {
    @ObservedObject var live: ParameterLive
    let spec: ParameterSpec
    let tint: Color
    let set: (Double) -> Void

    var body: some View {
        let index = Int(live.value.rounded())
        let name = spec.stepNames.indices.contains(index) ? spec.stepNames[index] : "\(index)"
        Menu {
            ForEach(Array(spec.stepNames.enumerated()), id: \.offset) { i, n in
                Button(n) { set(Double(i)) }
            }
        } label: {
            VStack(spacing: 2) {
                Text(name).font(.system(size: 10, weight: .bold, design: .monospaced)).foregroundStyle(Color.black.opacity(0.85))
                    .frame(width: 58, height: 20).background(RoundedRectangle(cornerRadius: 3).fill(tint))
                EngravedLabel(text: spec.label, size: 7)
            }
        } primaryAction: {
            set(Double((index + 1) % max(1, spec.stepNames.count)))
        }
    }
}

/// Gain-reduction lamp column for dynamics modules (0 at the top, more reduction lights downward).
struct GainReductionLamp: View {
    @ObservedObject var meter: ModuleMeter
    private static let steps: [Double] = [1, 3, 6, 10, 15, 20]
    var body: some View {
        VStack(spacing: 2) {
            ForEach(GainReductionLamp.steps, id: \.self) { t in
                Rectangle().fill(Hardware.ledYellow.opacity(meter.gainReductionDecibels >= t ? 1 : 0.14)).frame(width: 8, height: 6)
            }
            EngravedLabel(text: "GR", size: 7)
        }
    }
}


/// Note name and cents from a pitch tracker's telemetry (TUNE, TUNER).
struct PitchReadout: View {
    @ObservedObject var meter: ModuleMeter
    var body: some View {
        let hz = meter.detectedHz
        let ref = meter.referenceHz > 0 ? meter.referenceHz : 440
        let midi = hz > 0 ? 69 + 12 * log2(hz / ref) : 0
        let nearest = Int(midi.rounded())
        let cents = hz > 0 ? Int(((midi - Double(nearest)) * 100).rounded()) : 0
        let name = hz > 0 ? "\(MusicalKey.noteNames[((nearest % 12) + 12) % 12])\(nearest / 12 - 1)" : "—"
        HStack(spacing: 10) {
            Text(name).font(.system(size: 22, weight: .black, design: .monospaced)).foregroundStyle(hz > 0 ? Hardware.ledGreen : Hardware.dim)
                .frame(width: 70, alignment: .leading)
            ZStack {
                Capsule().fill(Hardware.rail).frame(height: 10)
                Rectangle().fill(Hardware.dim).frame(width: 1, height: 14)
                Circle().fill(abs(cents) <= 5 ? Hardware.ledGreen : Hardware.ledYellow).frame(width: 10, height: 10)
                    .offset(x: CGFloat(max(-50, min(50, cents))) * 1.2)
                    .opacity(hz > 0 ? 1 : 0)
            }
            .frame(width: 130)
            Text(hz > 0 ? String(format: "%+d¢  %.1f Hz", cents, hz) : "no signal").font(.system(size: 9, design: .monospaced)).foregroundStyle(Hardware.dim)
                .frame(width: 110, alignment: .leading)
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 4).fill(Hardware.glass))
    }
}
