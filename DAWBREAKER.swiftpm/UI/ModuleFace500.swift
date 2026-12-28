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
    @PaletteWatch() private var paletteWatch: ColorPalette
    let instanceID: UUID
    let parameters: [ParameterSpec]
    let categoryLabel: String
    let tint: Color
    let showsGR: Bool
    let showsPitch: Bool
    let typeID: String
    let reverbDescriptor: ProcessorDescriptor?
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock

    init(instanceID: UUID, descriptor: ProcessorDescriptor, approvedHeight: CGFloat = 420) {
        self.instanceID = instanceID
        self.approvedHeight = approvedHeight
        parameters = descriptor.parameters
        categoryLabel = descriptor.category.rawValue
        tint = ModuleFace500.tint(for: descriptor.category)
        showsGR = descriptor.category == .dynamics || descriptor.typeID == DeskModule.descriptor.typeID   // DESK: a channel strip with a compressor
        showsPitch = descriptor.typeID == "danger.tune" || descriptor.typeID == "danger.tuner"
        typeID = descriptor.typeID
        reverbDescriptor = descriptor.category == .reverb ? descriptor : nil
    }

    private var knobs: [ParameterSpec] { parameters.filter { !$0.isSwitch && !ModuleReverbReturn.isExtra($0) } }
    private var switches: [ParameterSpec] { parameters.filter { $0.isSwitch && !ModuleReverbReturn.isExtra($0) } }

    var body: some View {
        if let d = reverbDescriptor {
            VStack(spacing: 0) {
                face(height: max(1, approvedHeight - 36))
                ReverbExtraControls(instanceID: instanceID, descriptor: d)
            }
        } else { face(height: approvedHeight) }
    }

    @ViewBuilder private func face(height: CGFloat) -> some View {
        // Approved art exists for this module: the locked 1:1 faceplate, never the generic face.
        if let layout = ApprovedFaces.layout(for: typeID) {
            ApprovedFaceView(instanceID: instanceID, layout: layout, parameters: parameters, height: height)
                .pluginFace()
        } else if let d = EffectCatalog.descriptor(for: typeID) {
            // Every other audio module: its own hardware faceplate with working animation.
            GearFaceView(instanceID: instanceID, descriptor: d)
                .pluginFace()
        } else {
            genericBody.pluginFace()
        }
    }

    /// Height for approved faces: tall in the plug-in window, rack height in the drawer.
    let approvedHeight: CGFloat

    private var genericBody: some View {
        let meter = clock.meter(module: instanceID)
        return VStack(spacing: 6) {
            HStack(spacing: 6) {
                Rectangle().fill(tint).frame(width: 4, height: 14)
                Text(categoryLabel).font(Hardware.label(7)).kerning(1).foregroundStyle(Hardware.Face.textSecondary)
                Spacer()
                Text("DANGER AUDIO").font(Hardware.label(6)).kerning(1).foregroundStyle(Hardware.Face.textSecondary.opacity(0.7))
            }
            HStack(alignment: .top, spacing: 10) {
                VStack(spacing: 6) {
                    ModuleLevelLamp(meter: meter)
                    if showsGR { GainReductionLamp(meter: meter) }
                }
                VStack(spacing: 8) {
                    if showsPitch { PitchReadout(meter: meter) }
                    if typeID == "danger.reel" {
                        ReelFace(meter: meter, ips: Int(session.live(instance: instanceID, parameter: "reel.speed").value.rounded()))
                    }
                    if typeID == "danger.scope", let scope = session.engine.moduleNode(instanceID)?.processor as? ScopeModule {
                        ScopeFace(module: scope, mode: Int(session.live(instance: instanceID, parameter: "scope.mode").value.rounded()))
                    }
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
        case .distortion, .ampsAndPedals, .amps: return Hardware.capAmber
        case .saturation: return Color(red: 0.80, green: 0.42, blue: 0.20)
        case .channelStrip: return Color(red: 0.62, green: 0.62, blue: 0.66)
        case .delay: return Color(red: 0.55, green: 0.38, blue: 0.75)
        case .reverb: return Color(red: 0.30, green: 0.50, blue: 0.80)
        case .modulation: return Hardware.capGreen
        case .pitch: return Color(red: 0.85, green: 0.45, blue: 0.18)
        case .imaging: return Color(red: 0.75, green: 0.70, blue: 0.30)
        case .utility, .metering: return Hardware.Face.textSecondary
        }
    }
}

/// A stepped selector (ratio, mode, sync) that cycles with a tap and offers the list on long press.
struct ParameterSelector: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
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
    @PaletteWatch() private var paletteWatch: ColorPalette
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
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var meter: ModuleMeter
    var body: some View {
        let hz = meter.detectedHz
        let ref = meter.referenceHz > 0 ? meter.referenceHz : 440
        let midi = hz > 0 ? 69 + 12 * log2(hz / ref) : 0
        let nearest = Int(midi.rounded())
        let cents = hz > 0 ? Int(((midi - Double(nearest)) * 100).rounded()) : 0
        let name = hz > 0 ? "\(MusicalKey.noteNames[((nearest % 12) + 12) % 12])\(nearest / 12 - 1)" : "—"
        HStack(spacing: 10) {
            Text(name).font(.system(size: 22, weight: .black, design: .monospaced)).foregroundStyle(hz > 0 ? Hardware.ledGreen : Hardware.Face.textSecondary)
                .frame(width: 70, alignment: .leading)
            ZStack {
                Capsule().fill(Hardware.Art.rail).frame(height: 10)
                Rectangle().fill(Hardware.Face.textSecondary).frame(width: 1, height: 14)
                Circle().fill(abs(cents) <= 5 ? Hardware.ledGreen : Hardware.ledYellow).frame(width: 10, height: 10)
                    .offset(x: CGFloat(max(-50, min(50, cents))) * 1.2)
                    .opacity(hz > 0 ? 1 : 0)
            }
            .frame(width: 130)
            Text(hz > 0 ? String(format: "%+d¢  %.1f Hz", cents, hz) : "no signal").font(.system(size: 9, design: .monospaced)).foregroundStyle(Hardware.Face.textSecondary)
                .frame(width: 110, alignment: .leading)
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 4).fill(Hardware.Art.glass))
    }
}

// MARK: - REEL: two reels that turn with the transport

struct ReelFace: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var clock: DisplayClock
    @ObservedObject var meter: ModuleMeter
    let ips: Int
    // Watches the display clock's small box only (UI/DisplayClock.swift), so only this view redraws.
    var body: some View { PlayStateReader(clock.state) { _ in clockedBody } }

    @ViewBuilder private var clockedBody: some View {
        // 60 frames a second, like the other machine faces (the reels never need 120).
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !clock.transport.playing)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            let speed = [0.35, 0.7, 1.4][max(0, min(2, ips))]
            HStack(spacing: 18) {
                reel(angle: t * 120 * speed, fill: 0.72)
                VStack(spacing: 3) {
                    Rectangle().fill(Hardware.Face.textSecondary).frame(width: 46, height: 2)
                    Text(clock.transport.playing ? "ROLLING" : "STOP").font(Hardware.label(7)).kerning(1).foregroundStyle(clock.transport.playing ? Hardware.ledGreen : Hardware.Face.textSecondary)
                    Rectangle().fill(Hardware.Face.textSecondary).frame(width: 46, height: 2)
                }
                reel(angle: t * 120 * speed * 1.25, fill: 0.5)
            }
            .padding(.vertical, 4)
        }
    }
    private func reel(angle: Double, fill: CGFloat) -> some View {
        ZStack {
            Circle().fill(Color(red: 0.32, green: 0.25, blue: 0.18)).frame(width: 54 * fill + 14, height: 54 * fill + 14)   // tape pack
            Circle().fill(Hardware.capBlack).frame(width: 54, height: 54).opacity(0.001)
            ZStack {
                Circle().stroke(Hardware.Face.textSecondary, lineWidth: 2).frame(width: 54, height: 54)
                ForEach(0..<3, id: \.self) { k in
                    Capsule().fill(Hardware.Face.textPrimary).frame(width: 6, height: 20).offset(y: -16).rotationEffect(.degrees(Double(k) * 120))
                }
                Circle().fill(Hardware.Face.textPrimary).frame(width: 10, height: 10)
            }
            .rotationEffect(.degrees(angle))
        }
        .frame(width: 60, height: 60)
    }
}

// MARK: - SCOPE: waveform / spectrum / Lissajous from the module's buffer

struct ScopeFace: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let module: ScopeModule
    let mode: Int
    @EnvironmentObject var clock: DisplayClock
    /// Refilled inside the Canvas each drawn frame (a reference: no view state changes, so
    /// nothing but this Canvas redraws). 30 frames a second is a steady scope.
    @State private var scratch = ScopeScratch()

    var body: some View {
        RestingTimeline(minimumInterval: 1.0 / 30, moving: { scratch.moving(module) }) { _ in
            Canvas { ctx, size in
                let a = scratch.refresh(from: module)
                let spectrum = mode == 1 ? ScopeFace.bands(a, sampleRate: clock.transport.sampleRate) : []
                ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Hardware.Art.glass))
                // Graticule
                for k in 1..<4 {
                    let y = size.height * CGFloat(k) / 4, x = size.width * CGFloat(k) / 4
                    ctx.stroke(Path { $0.move(to: CGPoint(x: 0, y: y)); $0.addLine(to: CGPoint(x: size.width, y: y)) }, with: .color(Hardware.Face.textSecondary.opacity(0.25)), lineWidth: 0.5)
                    ctx.stroke(Path { $0.move(to: CGPoint(x: x, y: 0)); $0.addLine(to: CGPoint(x: x, y: size.height)) }, with: .color(Hardware.Face.textSecondary.opacity(0.25)), lineWidth: 0.5)
                }
                switch mode {
                case 1:
                    let n = spectrum.count
                    let w = size.width / CGFloat(n)
                    for i in 0..<n {
                        let db = max(-60, 20 * log10(Double(spectrum[i]) + 1e-6))
                        let h = CGFloat((db + 60) / 60) * size.height
                        ctx.fill(Path(CGRect(x: CGFloat(i) * w + 1, y: size.height - h, width: w - 2, height: h)), with: .color(Hardware.ledGreen.opacity(0.85)))
                    }
                case 2:
                    ScopeLissajous.draw(a, gain: 1, in: &ctx, size: size, color: Hardware.ledGreen)
                default:
                    var path = Path()
                    let n = ScopeBuffer.size
                    let start = ScopeFace.trigger(a)
                    let count = n - start
                    for i in 0..<count {
                        let x = CGFloat(i) / CGFloat(max(1, count - 1)) * size.width
                        let y = size.height / 2 - CGFloat(max(-1, min(1, a[start + i]))) * size.height * 0.48
                        if i == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
                    }
                    ctx.stroke(path, with: .color(Hardware.ledGreen), lineWidth: 1.2)
                }
            }
            .frame(width: 260, height: 90)
        }
    }

    /// Rising zero crossing in the first quarter so the wave holds still.
    private static func trigger(_ a: [Float]) -> Int {
        let limit = a.count / 4
        var i = 1
        while i < limit { if a[i - 1] <= 0 && a[i] > 0 { return i }; i += 1 }
        return 0
    }

    /// 64 log-spaced bands from a plain DFT of the last 1024 samples (main thread, ~65k mults).
    private static func bands(_ a: [Float], sampleRate: Double) -> [Float] {
        let n = 1024
        let offset = a.count - n
        var out = [Float](repeating: 0, count: 64)
        let fMin = 40.0, fMax = min(sampleRate / 2, 18000)
        for k in 0..<64 {
            let f = fMin * pow(fMax / fMin, Double(k) / 63)
            let w = Float(2 * Double.pi * f / sampleRate)
            var re: Float = 0, im: Float = 0
            var i = 0
            while i < n {
                let s = a[offset + i] * Float(0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(n)))
                re += s * cosf(w * Float(i)); im -= s * sinf(w * Float(i))
                i += 2    // every other sample: half the cost, fine for a display
            }
            out[k] = sqrtf(re * re + im * im) / Float(n / 4)
        }
        return out
    }
}

/// A compact contextual controls popover below the approved 500-series reverb face in each host. Its
/// controls use the same parameter/undo/automation binding as Quick Tracks. No plate pixels or
/// existing controls are moved, and the reserved footer never overlays a hardware knob.
private struct ReverbExtraControls: View {
    @State private var open = false
    let instanceID: UUID
    let descriptor: ProcessorDescriptor
    var body: some View {
        Button {
            open.toggle()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "slider.horizontal.3")
                Text("REVERB").lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 9))
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Hardware.textPrimary)
            .frame(maxWidth: .infinity, minHeight: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Reverb ducking, tempo sync and equalizer controls")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            if #available(iOS 16.4, *) {
                controls.presentationCompactAdaptation(.popover)
            } else {
                controls
            }
        }
    }

    private var controls: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 100, maximum: 132), spacing: 8)], spacing: 8) {
                ForEach(descriptor.parameters.filter(ModuleReverbReturn.isExtra), id: \.id) { spec in
                    PluginControlCell(instance: instanceID, spec: spec, tint: ModuleFace500.tint(for: .reverb),
                                      diameter: 40, width: 100, showsValue: true)
                }
            }.padding(10)
        }
        .frame(idealWidth: 336, idealHeight: 230)
        .background(Hardware.panel)
    }
}
