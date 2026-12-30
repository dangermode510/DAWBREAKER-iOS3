// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Gear faces
//
// Every rack module without locked approved art gets a hardware faceplate in the spirit of
// the 500-series reference shots: its own painted or brushed metal, its own knob family
// (chicken-head, fluted, knurled silver, bakelite, coloured caps), screws, an engraved name
// and a working window (VU, tape reels, record, springs, tubes, LFO trace, tap lamps,
// gate lamp, pitch readout, scope). The look is original Danger Audio; the gear families it
// evokes are functional targets, not claimed clones.
//
// Motion rules (handoff §D/§F/§G):
//   • Everything moving is driven by engine telemetry or real parameter values.
//   • Phases advance by elapsed time (phase += ω·dt) and persist per instance in
//     `MotionPhase`, so closing and reopening the drawer never makes a reel jump.
//   • Reels follow the machine's running state and selected speed, never loudness.
//   • Reduce Motion freezes mechanical motion; meters and readouts keep working.

// MARK: Style table

enum GearKnobStyle { case chicken, fluted, knurled, bakelite, cap }

enum GearWindow {
    case vu(gr: Bool)
    case reels
    case tapeLoop
    case springs
    case tubes(driveID: String)
    case lfo(rateID: String, depthID: String?, syncID: String?)
    case taps
    case gate
    case pitch
    case scope
    case steps
    case field
    case transfer
    case envelope
    case decay
    case lamp
}

struct GearStyle {
    var plateTop: Color
    var plateBottom: Color
    var print: Color
    var knob: GearKnobStyle
    var knobColor: Color
    var accent: Color
    var window: GearWindow
    var brushed = true
    var nameFont: Font = .system(size: 18, weight: .heavy, design: .serif)

    static func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r, green: g, blue: b) }

    static func style(for typeID: String) -> GearStyle {
        switch typeID {
        case "danger.amproom":   // tweed-and-tolex amp head
            return GearStyle(plateTop: rgb(0.80, 0.70, 0.48), plateBottom: rgb(0.66, 0.56, 0.36), print: rgb(0.20, 0.13, 0.08),
                             knob: .chicken, knobColor: rgb(0.12, 0.10, 0.09), accent: rgb(0.95, 0.55, 0.20),
                             window: .tubes(driveID: "amp.gain"), brushed: false, nameFont: .system(size: 20, weight: .bold, design: .serif).italic())
        case "danger.echo":
            return GearStyle(plateTop: rgb(0.20, 0.27, 0.36), plateBottom: rgb(0.13, 0.18, 0.25), print: rgb(0.85, 0.88, 0.92),
                             knob: .knurled, knobColor: rgb(0.80, 0.80, 0.82), accent: rgb(0.40, 0.75, 1.0), window: .taps)
        case "danger.tapeecho":  // cream tape-echo cabinet
            return GearStyle(plateTop: rgb(0.86, 0.83, 0.74), plateBottom: rgb(0.74, 0.71, 0.62), print: rgb(0.16, 0.30, 0.20),
                             knob: .bakelite, knobColor: rgb(0.14, 0.13, 0.12), accent: rgb(0.95, 0.35, 0.20), window: .tapeLoop, brushed: false)
        case "danger.edge":
            return GearStyle(plateTop: rgb(0.13, 0.13, 0.14), plateBottom: rgb(0.08, 0.08, 0.09), print: rgb(0.98, 0.55, 0.18),
                             knob: .cap, knobColor: rgb(0.95, 0.50, 0.15), accent: rgb(0.98, 0.45, 0.15), window: .transfer)
        case "danger.heat":     // red tube saturator
            return GearStyle(plateTop: rgb(0.55, 0.12, 0.10), plateBottom: rgb(0.38, 0.07, 0.06), print: rgb(0.95, 0.88, 0.75),
                             knob: .fluted, knobColor: rgb(0.10, 0.09, 0.09), accent: rgb(1.0, 0.55, 0.20), window: .tubes(driveID: "heat.drive"))
        case "danger.bandpress":
            return GearStyle(plateTop: rgb(0.24, 0.25, 0.27), plateBottom: rgb(0.16, 0.17, 0.18), print: rgb(0.92, 0.90, 0.84),
                             knob: .cap, knobColor: rgb(0.20, 0.45, 0.80), accent: Hardware.amber, window: .vu(gr: true))
        case "danger.brick":
            return GearStyle(plateTop: rgb(0.10, 0.10, 0.11), plateBottom: rgb(0.05, 0.05, 0.06), print: rgb(0.95, 0.95, 0.95),
                             knob: .knurled, knobColor: rgb(0.78, 0.78, 0.80), accent: rgb(0.95, 0.25, 0.20), window: .vu(gr: true))
        case "danger.transient":
            return GearStyle(plateTop: rgb(0.30, 0.31, 0.33), plateBottom: rgb(0.20, 0.21, 0.22), print: rgb(0.95, 0.80, 0.40),
                             knob: .fluted, knobColor: rgb(0.10, 0.10, 0.11), accent: Hardware.amber, window: .envelope)
        case "danger.silence":
            return GearStyle(plateTop: rgb(0.22, 0.28, 0.24), plateBottom: rgb(0.14, 0.19, 0.16), print: rgb(0.88, 0.92, 0.86),
                             knob: .cap, knobColor: rgb(0.20, 0.55, 0.30), accent: Hardware.ledGreen, window: .gate)
        case "danger.master":
            return GearStyle(plateTop: rgb(0.78, 0.79, 0.80), plateBottom: rgb(0.62, 0.63, 0.65), print: rgb(0.10, 0.12, 0.16),
                             knob: .knurled, knobColor: rgb(0.85, 0.85, 0.87), accent: rgb(0.20, 0.40, 0.80), window: .vu(gr: true))
        case "danger.heritage":  // blue-grey passive program EQ, big black pointer knobs
            return GearStyle(plateTop: rgb(0.50, 0.58, 0.64), plateBottom: rgb(0.40, 0.47, 0.53), print: rgb(0.96, 0.96, 0.94),
                             knob: .chicken, knobColor: rgb(0.08, 0.08, 0.09), accent: Hardware.amber, window: .vu(gr: false), brushed: false)
        case "danger.field":
            return GearStyle(plateTop: rgb(0.10, 0.16, 0.30), plateBottom: rgb(0.06, 0.10, 0.20), print: rgb(0.70, 0.85, 1.0),
                             knob: .cap, knobColor: rgb(0.25, 0.50, 0.90), accent: rgb(0.40, 0.75, 1.0), window: .field)
        case "danger.split":
            return GearStyle(plateTop: rgb(0.34, 0.35, 0.36), plateBottom: rgb(0.24, 0.25, 0.26), print: rgb(0.95, 0.95, 0.92),
                             knob: .cap, knobColor: rgb(0.85, 0.85, 0.80), accent: Hardware.amber, window: .vu(gr: false))
        case "danger.test":
            return GearStyle(plateTop: rgb(0.62, 0.64, 0.60), plateBottom: rgb(0.50, 0.52, 0.48), print: rgb(0.10, 0.10, 0.10),
                             knob: .bakelite, knobColor: rgb(0.10, 0.10, 0.10), accent: Hardware.ledGreen, window: .scope, brushed: false)
        case "danger.tune":
            return GearStyle(plateTop: rgb(0.12, 0.12, 0.13), plateBottom: rgb(0.07, 0.07, 0.08), print: Hardware.amber,
                             knob: .cap, knobColor: rgb(0.15, 0.15, 0.16), accent: Hardware.amber, window: .pitch)
        case "danger.tuner":
            return GearStyle(plateTop: rgb(0.18, 0.18, 0.19), plateBottom: rgb(0.10, 0.10, 0.11), print: rgb(0.95, 0.90, 0.80),
                             knob: .cap, knobColor: rgb(0.15, 0.15, 0.16), accent: Hardware.amber, window: .pitch)
        case "danger.irroom":
            return GearStyle(plateTop: rgb(0.28, 0.19, 0.12), plateBottom: rgb(0.18, 0.11, 0.07), print: rgb(0.95, 0.85, 0.65),
                             knob: .fluted, knobColor: rgb(0.88, 0.84, 0.74), accent: Hardware.amber, window: .decay, brushed: false)
        case "danger.restore":
            return GearStyle(plateTop: rgb(0.20, 0.24, 0.27), plateBottom: rgb(0.13, 0.16, 0.18), print: rgb(0.80, 0.92, 0.95),
                             knob: .cap, knobColor: rgb(0.20, 0.55, 0.60), accent: Analog.lcdCyan, window: .lamp)
        case "danger.ensemble":  // blue chorus box
            return GearStyle(plateTop: rgb(0.22, 0.42, 0.72), plateBottom: rgb(0.14, 0.30, 0.56), print: rgb(0.95, 0.97, 1.0),
                             knob: .cap, knobColor: rgb(0.92, 0.92, 0.94), accent: rgb(0.55, 1.0, 0.85),
                             window: .lfo(rateID: "ensemble.rate", depthID: "ensemble.depth", syncID: nil), brushed: false)
        case "danger.motion":
            return GearStyle(plateTop: rgb(0.14, 0.14, 0.15), plateBottom: rgb(0.08, 0.08, 0.09), print: rgb(0.92, 0.92, 0.92),
                             knob: .bakelite, knobColor: rgb(0.85, 0.20, 0.15), accent: rgb(1.0, 0.30, 0.25),
                             window: .lfo(rateID: "motion.rate", depthID: "motion.depth", syncID: "motion.sync"))
        case "danger.pulsefx":
            return GearStyle(plateTop: rgb(0.16, 0.16, 0.20), plateBottom: rgb(0.09, 0.09, 0.12), print: rgb(0.80, 0.70, 1.0),
                             knob: .cap, knobColor: rgb(0.55, 0.40, 0.90), accent: rgb(0.75, 0.55, 1.0), window: .steps)
        case "danger.note", "danger.shift", "danger.voxform":
            return GearStyle(plateTop: rgb(0.28, 0.18, 0.34), plateBottom: rgb(0.18, 0.11, 0.23), print: rgb(0.95, 0.88, 1.0),
                             knob: .cap, knobColor: rgb(0.90, 0.88, 0.92), accent: rgb(0.85, 0.55, 1.0), window: .vu(gr: false))
        case "danger.reel":      // dark tape-deck panel with reel windows
            return GearStyle(plateTop: rgb(0.20, 0.20, 0.21), plateBottom: rgb(0.12, 0.12, 0.13), print: rgb(0.92, 0.88, 0.78),
                             knob: .knurled, knobColor: rgb(0.80, 0.80, 0.82), accent: Hardware.amber, window: .reels)
        case "danger.scope":
            return GearStyle(plateTop: rgb(0.14, 0.15, 0.15), plateBottom: rgb(0.08, 0.09, 0.09), print: rgb(0.70, 0.95, 0.70),
                             knob: .cap, knobColor: rgb(0.20, 0.22, 0.22), accent: Hardware.ledGreen, window: .scope)
        default:
            return GearStyle(plateTop: rgb(0.26, 0.27, 0.28), plateBottom: rgb(0.17, 0.18, 0.19), print: Hardware.cream,
                             knob: .cap, knobColor: Hardware.capBlack, accent: Hardware.amber, window: .vu(gr: false))
        }
    }
}

// MARK: Persistent motion phase (per instance, survives drawer close/reopen)

final class MotionPhase {
    var phase: Double = 0          // degrees (reels) or cycles (LFO)
    var speedFactor: Double = 0    // eased 0…1 run state (motor spin-up / run-down)
    var last: Double?
    private static var store: [String: MotionPhase] = [:]

    static func of(_ id: UUID, _ key: String) -> MotionPhase {
        let k = id.uuidString + key
        if let p = store[k] { return p }
        let p = MotionPhase()
        store[k] = p
        return p
    }

    /// Advance with elapsed time. `target` is the run state; `tau` the motor's ease time.
    /// A long gap (drawer closed, app backgrounded) re-anchors without a jump.
    func advance(now: Double, speed: Double, target: Double, tau: Double = 0.45, wrap: Double = 360) -> Double {
        let dt = last.map { min(max(now - $0, 0), 0.1) } ?? 0
        last = now
        let a = exp(-dt / tau)
        speedFactor = target + a * (speedFactor - target)
        phase += speed * speedFactor * dt
        if wrap > 0 { phase = phase.truncatingRemainder(dividingBy: wrap) }
        return phase
    }
}

/// A machine face's animation (reels, rotors, discs, tape) runs while the machine runs and
/// for `runDown` seconds after it stops (the motor easing to rest), then pauses: a stopped,
/// silent machine costs nothing per display frame. `paused` goes to the face's TimelineView.
struct MotionGate<Content: View>: View {
    let running: Bool
    let reduce: Bool
    let runDown: Double
    let content: (Bool) -> Content
    @State private var coasting = false
    @State private var changes = 0

    init(running: Bool, reduce: Bool, runDown: Double = 3, @ViewBuilder content: @escaping (_ paused: Bool) -> Content) {
        self.running = running; self.reduce = reduce; self.runDown = runDown; self.content = content
    }

    var body: some View {
        content(reduce || (!running && !coasting))
            .onChange(of: running) { now in
                changes += 1
                guard !now else { coasting = false; return }
                coasting = true
                let mine = changes
                DispatchQueue.main.asyncAfter(deadline: .now() + runDown) { if changes == mine { coasting = false } }
            }
    }
}

/// `MotionGate` for a face screen that moves with the sound: it runs while the song plays or
/// signal passes the module (above -70 dB), coasts for the run-down, then rests; Reduce Motion
/// keeps it still. Only this small view watches the meter and the play state.
struct SignalMotionGate<Content: View>: View {
    @ObservedObject var meter: ModuleMeter
    @EnvironmentObject var clock: DisplayClock
    let content: (_ paused: Bool, _ running: Bool) -> Content

    init(meter: ModuleMeter, @ViewBuilder content: @escaping (_ paused: Bool, _ running: Bool) -> Content) {
        self.meter = meter
        self.content = content
    }

    var body: some View {
        PlayStateReader(clock.state) { _ in
            let running = clock.transport.playing || meter.outputDecibels > -70
            MotionGate(running: running, reduce: clock.reduceMotion) { paused in content(paused, running) }
        }
    }
}

// MARK: The faceplate

struct GearFaceView: View {
    @PaletteWatch() private var palette: ColorPalette
    let instanceID: UUID
    let descriptor: ProcessorDescriptor
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock

    private var style: GearStyle {
        var s = GearStyle.style(for: descriptor.typeID)
        if palette.crayon {
            s.plateTop = CrayonFaceArt.paper; s.plateBottom = CrayonFaceArt.paper
            s.print = CrayonFaceArt.ink; s.brushed = false
            s.nameFont = .custom("ChalkboardSE-Bold", size: 18)
        }
        return s
    }
    private var knobs: [ParameterSpec] { descriptor.parameters.filter { !$0.isSwitch && !ModuleReverbReturn.isExtra($0) } }
    private var switches: [ParameterSpec] { descriptor.parameters.filter { $0.isSwitch && !ModuleReverbReturn.isExtra($0) } }

    var body: some View {
        let s = style
        let meter = clock.meter(module: instanceID)
        VStack(spacing: 8) {
            // Engraved name strip
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(descriptor.displayName).font(s.nameFont).foregroundStyle(s.print)
                    .shadow(color: .black.opacity(0.35), radius: 0, x: 0, y: 1)
                Text(descriptor.subtitle.uppercased()).font(.system(size: 7, weight: .bold)).kerning(1)
                    .foregroundStyle(s.print.opacity(0.75)).lineLimit(1)
                Spacer(minLength: 4)
                Text("DANGER AUDIO").font(.system(size: 6, weight: .heavy)).kerning(1.5).foregroundStyle(s.print.opacity(0.6))
            }
            // Working window
            GearWindowView(instanceID: instanceID, descriptor: descriptor, style: s, meter: meter)
                .frame(maxWidth: .infinity)
                .frame(height: 96)
            // Knobs
            let rows = stride(from: 0, to: knobs.count, by: 4).map { Array(knobs[$0..<min($0 + 4, knobs.count)]) }
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 10) {
                    ForEach(row, id: \.id) { spec in knob(spec, s) }
                }
            }
            if !switches.isEmpty {
                HStack(spacing: 6) {
                    ForEach(switches, id: \.id) { spec in
                        if spec.unit == .toggle { toggle(spec) } else { selector(spec, s) }
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(GearPlate(style: s))
    }

    private func knob(_ spec: ParameterSpec, _ s: GearStyle) -> some View {
        let live = session.live(instance: instanceID, parameter: spec.id)
        let size: CGFloat = knobs.count <= 3 ? 46 : (knobs.count <= 6 ? 38 : 32)
        return GearKnob(live: live, spec: spec, style: s, diameter: size,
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

    private func selector(_ spec: ParameterSpec, _ s: GearStyle) -> some View {
        let live = session.live(instance: instanceID, parameter: spec.id)
        return ParameterSelector(live: live, spec: spec, tint: s.accent) { v in
            session.beginGesture()
            session.setParameter(instance: instanceID, spec.id, value: v)
            session.endGesture(label: spec.label)
        }
    }
}

/// Painted or brushed metal with corner screws and a bevel.
struct GearPlate: View {
    @PaletteWatch() private var palette: ColorPalette
    let style: GearStyle
    var body: some View {
        ZStack {
            if palette.crayon {
                CrayonFacePaper().clipShape(RoundedRectangle(cornerRadius: 4))
                CrayonFaceEdge(corner: 4).stroke(CrayonFaceArt.ink, lineWidth: 1)
            } else {
                RoundedRectangle(cornerRadius: 4)
                    .fill(LinearGradient(colors: [style.plateTop, style.plateBottom], startPoint: .top, endPoint: .bottom))
            }
            if style.brushed {
                Canvas { ctx, size in
                    var y: CGFloat = 0
                    var k = 0
                    while y < size.height {
                        let a = (k % 3 == 0) ? 0.05 : 0.025
                        ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 0.6)), with: .color(.white.opacity(a)))
                        y += 2.2; k += 1
                    }
                }
                .allowsHitTesting(false)
            }
            RoundedRectangle(cornerRadius: 4).strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
            RoundedRectangle(cornerRadius: 4).strokeBorder(Color.black.opacity(0.5), lineWidth: 0.5).padding(1)
            GeometryReader { g in
                ForEach(0..<4, id: \.self) { i in
                    GearScrew()
                        .position(x: i % 2 == 0 ? 8 : g.size.width - 8, y: i < 2 ? 8 : g.size.height - 8)
                }
            }
            .allowsHitTesting(false)
        }
    }
}

struct GearScrew: View {
    var body: some View {
        ZStack {
            Circle().fill(RadialGradient(colors: [Color(white: 0.85), Color(white: 0.45)], center: .topLeading, startRadius: 0, endRadius: 6))
            Rectangle().fill(Color.black.opacity(0.55)).frame(width: 6, height: 1.2).rotationEffect(.degrees(35))
        }
        .frame(width: 7, height: 7)
        .shadow(color: .black.opacity(0.5), radius: 0.5, x: 0.5, y: 0.5)
    }
}

// MARK: Knob families

struct GearKnob: View {
    @PaletteWatch() private var palette: ColorPalette
    @ObservedObject var live: ParameterLive
    let spec: ParameterSpec
    let style: GearStyle
    let diameter: CGFloat
    let set: (Double) -> Void
    let begin: () -> Void
    let end: () -> Void
    @State private var editing = false
    @State private var hovering = false

    private var normalized: Double { spec.normalized(live.value) }

    var body: some View {
        VStack(spacing: 3) {
            ZStack {
                // Printed scale on the panel
                ForEach(0..<11, id: \.self) { i in
                    Rectangle().fill(style.print.opacity(0.75))
                        .frame(width: 1, height: i % 5 == 0 ? 4 : 2.5)
                        .offset(y: -(diameter / 2 + 4))
                        .rotationEffect(.degrees(-135 + Double(i) * 27))
                }
                cap.rotationEffect(.degrees(-135 + normalized * 270))
            }
            .frame(width: diameter + 12, height: diameter + 12)
            .contentShape(Rectangle())
            // A virtual knob: click / touch and slide up / down, Shift for fine, double-tap for the default.
            .knobHover($hovering)
            .knobTurn(value: normalized, travel: 160,
                      onBegin: { editing = true; begin() },
                      onChange: { set(spec.denormalized($0)) },
                      onEnd: { editing = false; end() },
                      onDoubleTap: { begin(); set(spec.defaultValue); end() })
            .accessibilityElement()
            .accessibilityLabel(spec.label)
            .accessibilityValue(spec.formatted(live.value))
            .accessibilityAdjustableAction { dir in
                let step = (spec.maximum - spec.minimum) / 50
                begin(); set(spec.clamped(live.value + (dir == .increment ? step : -step))); end()
            }
            Text(editing || hovering ? spec.formatted(live.value) : spec.label)
                .font(.system(size: 7.5, weight: .heavy)).kerning(0.6)
                .foregroundStyle(editing || hovering ? style.accent : style.print)
                .lineLimit(1).minimumScaleFactor(0.6)
                .frame(width: diameter + 22, height: 10)
        }
    }

    @ViewBuilder private var cap: some View {
        let d = diameter
        if palette.crayon {
            ZStack {
                CrayonFacePaper().clipShape(Circle())
                Circle().strokeBorder(style.accent, lineWidth: max(2, d * 0.065))
                Circle().inset(by: 3).strokeBorder(CrayonFaceArt.ink.opacity(0.65), lineWidth: 0.8)
                Capsule().fill(CrayonFaceArt.ink).frame(width: 2.5, height: d * 0.34).offset(y: -d * 0.21)
            }.frame(width: d, height: d)
        } else { switch style.knob {
        case .chicken:
            ZStack {
                Circle().fill(RadialGradient(colors: [style.knobColor.opacity(0.9), .black], center: .topLeading, startRadius: 1, endRadius: d * 0.5))
                    .frame(width: d * 0.62, height: d * 0.62)
                // Pointer body of a chicken-head knob
                Capsule().fill(LinearGradient(colors: [style.knobColor.opacity(0.95), .black], startPoint: .leading, endPoint: .trailing))
                    .frame(width: d * 0.30, height: d * 0.98)
                Capsule().fill(Hardware.ivory).frame(width: 2.5, height: d * 0.32).offset(y: -d * 0.30)
            }
            .shadow(color: .black.opacity(0.6), radius: 2, x: 1.5, y: 2)
        case .fluted:
            ZStack {
                ForEach(0..<18, id: \.self) { i in
                    Capsule().fill(style.knobColor.opacity(i % 2 == 0 ? 1 : 0.7)).frame(width: d * 0.16, height: d * 0.12)
                        .offset(y: -d * 0.44).rotationEffect(.degrees(Double(i) * 20))
                }
                Circle().fill(RadialGradient(colors: [style.knobColor.opacity(0.85), style.knobColor], center: .topLeading, startRadius: 1, endRadius: d * 0.45))
                    .frame(width: d * 0.86, height: d * 0.86)
                Circle().fill(Color.white.opacity(0.08)).frame(width: d * 0.5, height: d * 0.5).offset(x: -d * 0.06, y: -d * 0.06)
                Capsule().fill(Hardware.ivory).frame(width: 2.5, height: d * 0.30).offset(y: -d * 0.24)
            }
            .shadow(color: .black.opacity(0.6), radius: 2, x: 1.5, y: 2)
        case .knurled:
            ZStack {
                Circle().fill(AngularGradient(colors: [Color(white: 0.92), Color(white: 0.55), Color(white: 0.85), Color(white: 0.5), Color(white: 0.92)], center: .center))
                    .frame(width: d, height: d)
                ForEach(0..<24, id: \.self) { i in
                    Rectangle().fill(Color.black.opacity(0.25)).frame(width: 1, height: d * 0.12)
                        .offset(y: -d * 0.44).rotationEffect(.degrees(Double(i) * 15))
                }
                Circle().fill(RadialGradient(colors: [Color(white: 0.95), Color(white: 0.6)], center: .topLeading, startRadius: 1, endRadius: d * 0.4))
                    .frame(width: d * 0.7, height: d * 0.7)
                Capsule().fill(Color.black.opacity(0.8)).frame(width: 2.5, height: d * 0.28).offset(y: -d * 0.2)
            }
            .shadow(color: .black.opacity(0.55), radius: 2, x: 1.5, y: 2)
        case .bakelite:
            ZStack {
                Circle().fill(RadialGradient(colors: [style.knobColor.opacity(0.75), style.knobColor], center: .topLeading, startRadius: 1, endRadius: d * 0.6))
                    .frame(width: d, height: d)
                Circle().strokeBorder(Color.black.opacity(0.4), lineWidth: 2).frame(width: d * 0.92, height: d * 0.92)
                Circle().fill(Color(white: 0.75)).frame(width: d * 0.42, height: d * 0.42)   // aluminium insert
                Capsule().fill(Color.white).frame(width: 2.5, height: d * 0.34).offset(y: -d * 0.3)
            }
            .shadow(color: .black.opacity(0.6), radius: 2, x: 1.5, y: 2)
        case .cap:
            ZStack {
                Circle().fill(Color.black.opacity(0.85)).frame(width: d, height: d)   // skirt
                Circle().fill(RadialGradient(colors: [style.knobColor.opacity(0.75), style.knobColor], center: .topLeading, startRadius: 1, endRadius: d * 0.45))
                    .frame(width: d * 0.74, height: d * 0.74)
                Capsule().fill(Hardware.ivory).frame(width: 2.5, height: d * 0.32).offset(y: -d * 0.32)
            }
            .shadow(color: .black.opacity(0.6), radius: 2, x: 1.5, y: 2)
        } }
    }
}

// MARK: Windows

struct GearWindowView: View {
    let instanceID: UUID
    let descriptor: ProcessorDescriptor
    let style: GearStyle
    @ObservedObject var meter: ModuleMeter
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock

    private func v(_ id: String) -> Double { session.live(instance: instanceID, parameter: ParameterID(stringLiteral: id)).value }

    // Watches the display clock's small box only (UI/DisplayClock.swift), so only this view redraws.
    var body: some View { PlayStateReader(clock.state) { _ in clockedBody } }

    @ViewBuilder private var clockedBody: some View {
        HStack(spacing: 8) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(RoundedRectangle(cornerRadius: 3).fill(Color.black.opacity(0.82)))
                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Color.black, lineWidth: 1.5))
                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Color.white.opacity(0.10), lineWidth: 0.5).padding(-1))
                .clipShape(RoundedRectangle(cornerRadius: 3))
            if !isVU { GearVU(meter: meter, gr: false, caption: "OUT").frame(width: 78) }
        }
    }

    private var isVU: Bool { if case .vu = style.window { return true }; return false }

    @ViewBuilder private var content: some View {
        switch style.window {
        case .vu(let gr):
            HStack(spacing: 6) {
                GearVU(meter: meter, gr: gr, caption: gr ? "GAIN REDUCTION" : "OUTPUT")
                if gr { GearVU(meter: meter, gr: false, caption: "OUTPUT") }
            }
            .padding(4)
        case .reels:
            ReelDeckView(instanceID: instanceID, meter: meter,
                         speedIndex: Int(v("reel.speed").rounded()), vinyl: v("reel.type") >= 0.5, wow: v("reel.wow") / 100)
        case .tapeLoop:
            TapeLoopView(instanceID: instanceID, meter: meter,
                         timeMs: tapeEchoTimeMs, feedback: v("tape.feedback") / 100)
        case .springs:
            SpringTankView(instanceID: instanceID, meter: meter)
        case .tubes(let driveID):
            let spec = descriptor.spec(ParameterID(stringLiteral: driveID))
            TubeGlowView(meter: meter, drive: spec.map { $0.normalized(v(driveID)) } ?? 0.5, glow: style.accent)
        case .lfo(let rateID, let depthID, let syncID):
            LFOTraceView(instanceID: instanceID, rateHz: lfoRate(rateID, syncID), depth: depthID.map { lfoDepth($0) } ?? 0.6, color: style.accent, meter: meter)
        case .taps:
            TapLampsView(meter: meter, timeMs: echoTimeMs, feedback: v("echo.feedback") / 100, color: style.accent)
        case .gate:
            GateLampView(meter: meter)
        case .pitch:
            PitchReadout(meter: meter).scaleEffect(0.85)
        case .scope:
            if let scope = session.engine.moduleNode(instanceID)?.processor as? ScopeModule {
                ScopeFace(module: scope, mode: Int(v("scope.mode").rounded()))
            } else {
                ModuleLevelTrace(meter: meter, color: style.accent)
            }
        case .steps:
            PulseStepsView(pattern: pulsePattern, divisionBeats: pulseDivision, color: style.accent)
        case .field:
            FieldShapeView(width: v("field.width") / 100, color: style.accent)
        case .transfer:
            TransferCurveView(driveDB: v("edge.drive"), shape: v("edge.shape") / 100, meter: meter, color: style.accent)
        case .envelope:
            EnvelopeShapeView(attack: v("transient.attack") / 100, sustain: v("transient.sustain") / 100, color: style.accent)
        case .decay:
            DecayView(space: Int(v("irroom.space").rounded()), predelayMs: v("irroom.predelay"), meter: meter, color: style.accent)
        case .lamp:
            ModuleLevelTrace(meter: meter, color: style.accent)
        }
    }

    private var echoTimeMs: Double {
        let sync = Int(v("echo.sync").rounded())
        return sync == 0 || !syncDivisions.indices.contains(sync) ? v("echo.time") : syncDivisions[sync].1 * 60000 / max(clock.transport.tempo, 1)
    }
    private var tapeEchoTimeMs: Double {
        let sync = Int(v("tape.sync").rounded())
        return sync == 0 || !syncDivisions.indices.contains(sync) ? v("tape.time") : syncDivisions[sync].1 * 60000 / max(clock.transport.tempo, 1)
    }
    private func lfoRate(_ rateID: String, _ syncID: String?) -> Double {
        if let syncID {
            let sync = Int(v(syncID).rounded())
            if sync > 0, syncDivisions.indices.contains(sync), syncDivisions[sync].1 > 0 {
                return clock.transport.tempo / 60 / syncDivisions[sync].1
            }
        }
        return v(rateID)
    }
    private func lfoDepth(_ id: String) -> Double {
        guard let spec = descriptor.spec(ParameterID(stringLiteral: id)) else { return 0.6 }
        return spec.normalized(v(id))
    }
    private var pulsePattern: String {
        guard let spec = descriptor.spec("pulse.pattern") else { return "X.X." }
        let i = Int(v("pulse.pattern").rounded())
        return spec.stepNames.indices.contains(i) ? spec.stepNames[i] : "X.X."
    }
    private var pulseDivision: Double {
        guard let spec = descriptor.spec("pulse.sync") else { return 0.25 }
        let i = Int(v("pulse.sync").rounded())
        let name = spec.stepNames.indices.contains(i) ? spec.stepNames[i] : "1/16"
        return syncDivisions.first { $0.0 == name }?.1 ?? 0.25
    }
}

/// Cream VU with a pivot and needle, moving like a real VU (`ModuleMeter.vu` / `grNeedle`).
/// Output mode: -20 … +3 VU, 0 VU = -18 dBFS sine, on a VU's voltage law; the red arc starts
/// at 0 VU. GR mode rests at 0 and swings left with the gain reduction (0 … 20 dB).
struct GearVU: View {
    @ObservedObject var meter: ModuleMeter
    let gr: Bool
    let caption: String

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            let pivot = CGPoint(x: w / 2, y: h * 1.02)
            let r = min(w * 0.55, h * 0.95)
            ZStack {
                RoundedRectangle(cornerRadius: 2).fill(LinearGradient(colors: [Hardware.vuFace, Hardware.vuFace.opacity(0.82)], startPoint: .top, endPoint: .bottom))
                Path { p in p.addArc(center: pivot, radius: r * 0.82, startAngle: .degrees(-132), endAngle: .degrees(-48), clockwise: false) }
                    .stroke(Color.black.opacity(0.7), lineWidth: 1)
                Path { p in p.addArc(center: pivot, radius: r * 0.82, startAngle: .degrees(-90 + GearVU.angle(vu: 0)), endAngle: .degrees(-48), clockwise: false) }
                    .stroke(Color.red.opacity(0.8), lineWidth: 2.5)
                Text(gr ? "GR" : "VU").font(.system(size: 9, weight: .bold, design: .serif)).foregroundStyle(.black.opacity(0.75))
                    .position(x: w / 2, y: h * 0.62)
                Text(caption).font(.system(size: 5.5, weight: .heavy)).kerning(0.8).foregroundStyle(.black.opacity(0.6))
                    .position(x: w / 2, y: h * 0.84)
                Rectangle().fill(Color.black.opacity(0.85)).frame(width: 1.3, height: r * 0.9)
                    .offset(y: -r * 0.45)
                    .rotationEffect(.degrees(angle))
                    .position(pivot)
            }
            .clipShape(RoundedRectangle(cornerRadius: 2))
        }
        .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(Color.black.opacity(0.6), lineWidth: 1))
    }

    /// The red zone starts at 0 VU (path angles: -90 is straight up).
    static let redFrom = -90 + VUScale.angle(forVU: 0)

    /// Needle angle from straight up (degrees): -42 left stop … +42 right stop. VU mode reads the
    /// module's output on the VU law (AES17 RMS with VU ballistics, 0 VU = -18 dBFS); GR mode the
    /// reduction (instant attack, 30 dB/s release). The meter supplies the ballistics, so the
    /// needle is not animated on top of them.
    private var angle: Double {
        if gr {
            let g = min(max(meter.grNeedle, 0), 20)
            return 42 - g / 20 * 84
        }
        return GearVU.angle(vu: meter.vu)
    }

    /// -20 VU at -42°, +3 VU at +42°, linear in amplitude (0 VU at about +17°).
    static func angle(vu: Double) -> Double {
        let lo = pow(10, -20.0 / 20), hi = pow(10, 3.0 / 20)
        let f = (pow(10, min(max(vu, -20), 3) / 20) - lo) / (hi - lo)
        return -42 + f * 84
    }
}

/// Output level as a short scrolling bar trace (fallback window).
struct ModuleLevelTrace: View {
    @ObservedObject var meter: ModuleMeter
    let color: Color
    var body: some View {
        GeometryReader { g in
            let level = max(0, min(1, (meter.outputDecibels + 60) / 60))
            ZStack(alignment: .leading) {
                Rectangle().fill(color.opacity(0.12))
                Rectangle().fill(color.opacity(0.8)).frame(width: g.size.width * level)
            }
            .frame(height: 10).frame(maxHeight: .infinity)
            .padding(.horizontal, 10)
        }
    }
}

// MARK: REEL — open reels (TAPE) or a record (VINYL)

struct ReelDeckView: View {
    let instanceID: UUID
    @ObservedObject var meter: ModuleMeter
    let speedIndex: Int
    let vinyl: Bool
    let wow: Double
    @EnvironmentObject var clock: DisplayClock

    // Steady-state reel model (continuous insert, no finite tape position):
    // 10.5" reel, supply pack r = 4.0 in, take-up pack r = 2.6 in; ω = v / r.
    private static let ips: [Double] = [7.5, 15, 30]
    private static let rpm: [Double] = [33.333, 45, 78]

    // Watches the display clock's small box only (UI/DisplayClock.swift), so only this view redraws.
    var body: some View { PlayStateReader(clock.state) { _ in clockedBody } }

    @ViewBuilder private var clockedBody: some View {
        // Machine runs while the transport rolls or audio is actually passing through it.
        let running = clock.transport.playing || meter.outputDecibels > -70
        let reduce = clock.reduceMotion
        MotionGate(running: running, reduce: reduce) { paused in
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: paused)) { tl in
            let now = tl.date.timeIntervalSinceReferenceDate
            let idx = max(0, min(2, speedIndex))
            let wowMod = 1 + wow * 0.03 * sin(now * 2 * .pi * 0.55)
            if vinyl {
                let degPerSec = ReelDeckView.rpm[idx] * 6 * wowMod
                let ph = MotionPhase.of(instanceID, "disc").advance(now: now, speed: degPerSec, target: running && !reduce ? 1 : 0, tau: 0.6)
                HStack(spacing: 10) {
                    record(angle: ph)
                    status(running: running, label: ["33⅓", "45", "78"][idx] + " RPM")
                }
            } else {
                let v = ReelDeckView.ips[idx]
                let supplyDeg = v / 4.0 * 180 / .pi * wowMod
                let takeDeg = v / 2.6 * 180 / .pi * wowMod
                // Both reels are driven by one linear tape speed and the same motor ease, so
                // their angular speeds stay in the ratio of their pack radii.
                let target: Double = running && !reduce ? 1 : 0
                let a = MotionPhase.of(instanceID, "reelA").advance(now: now, speed: supplyDeg, target: target)
                let b = MotionPhase.of(instanceID, "reelB").advance(now: now, speed: takeDeg, target: target)
                HStack(spacing: 6) {
                    reel(angle: a, pack: 0.76)
                    status(running: running, label: ["7½", "15", "30"][idx] + " IPS")
                    reel(angle: b, pack: 0.50)
                }
            }
        }
        }
        .padding(.horizontal, 6)
    }

    private func status(running: Bool, label: String) -> some View {
        VStack(spacing: 4) {
            Rectangle().fill(Color(white: 0.35)).frame(width: 34, height: 1.5)       // tape path
            Text(running ? "ROLLING" : "STOP").font(.system(size: 6.5, weight: .heavy)).kerning(1)
                .foregroundStyle(running ? Hardware.ledGreen : Hardware.dim)
            Text(label).font(.system(size: 8, weight: .bold, design: .monospaced)).foregroundStyle(Hardware.amber)
            Rectangle().fill(Color(white: 0.35)).frame(width: 34, height: 1.5)
        }
    }

    private func reel(angle: Double, pack: CGFloat) -> some View {
        let d: CGFloat = 76
        return ZStack {
            Circle().fill(Color(red: 0.24, green: 0.17, blue: 0.11)).frame(width: d * pack, height: d * pack)   // tape pack (static radius)
            ZStack {
                Circle().strokeBorder(LinearGradient(colors: [Color(white: 0.85), Color(white: 0.45)], startPoint: .top, endPoint: .bottom), lineWidth: 2)
                    .frame(width: d, height: d)
                ForEach(0..<3, id: \.self) { k in
                    // Flange cut-outs
                    Circle().fill(Color.black.opacity(0.55)).frame(width: d * 0.24, height: d * 0.24)
                        .offset(y: -d * 0.31).rotationEffect(.degrees(Double(k) * 120 + 60))
                    Capsule().fill(Color(white: 0.78)).frame(width: 4, height: d * 0.2).offset(y: -d * 0.16).rotationEffect(.degrees(Double(k) * 120))
                }
                Circle().fill(RadialGradient(colors: [Color(white: 0.9), Color(white: 0.5)], center: .topLeading, startRadius: 0, endRadius: 10)).frame(width: 14, height: 14)
            }
            .rotationEffect(.degrees(angle))
        }
        .frame(width: d, height: d)
    }

    private func record(angle: Double) -> some View {
        let d: CGFloat = 84
        return ZStack {
            Circle().fill(Color(white: 0.06)).frame(width: d, height: d)
            ForEach(1..<9, id: \.self) { k in
                Circle().stroke(Color.white.opacity(0.05 + Double(k % 2) * 0.03), lineWidth: 0.6).frame(width: d * (0.42 + CGFloat(k) * 0.07), height: d * (0.42 + CGFloat(k) * 0.07))
            }
            ZStack {
                // Sheen and label rotate with the disc so the motion reads.
                Circle().fill(Hardware.capRed).frame(width: d * 0.36, height: d * 0.36)
                Text("DANGER").font(.system(size: 5, weight: .heavy)).foregroundStyle(Hardware.ivory).offset(y: -d * 0.07)
                Rectangle().fill(Color.white.opacity(0.08)).frame(width: 2, height: d * 0.28).offset(y: -d * 0.33)
                Circle().fill(Color(white: 0.8)).frame(width: 4, height: 4)
            }
            .rotationEffect(.degrees(angle))
            // Tonearm rests (no song position is invented).
            Capsule().fill(Color(white: 0.75)).frame(width: 3, height: d * 0.5)
                .rotationEffect(.degrees(28)).offset(x: d * 0.40, y: -d * 0.12)
        }
        .frame(width: d + 20, height: d)
    }
}

// MARK: TAPE ECHO — tape loop, capstan, heads lit by the echo's own output

struct TapeLoopView: View {
    let instanceID: UUID
    @ObservedObject var meter: ModuleMeter
    let timeMs: Double
    let feedback: Double
    @EnvironmentObject var clock: DisplayClock

    // Watches the display clock's small box only (UI/DisplayClock.swift), so only this view redraws.
    var body: some View { PlayStateReader(clock.state) { _ in clockedBody } }

    @ViewBuilder private var clockedBody: some View {
        // Fixed record→playback head spacing (1.6 in): shorter delay = faster tape.
        let ips = 1.6 / max(timeMs / 1000, 0.02)
        let capstanDeg = ips / 0.12 * 180 / .pi            // 0.12 in capstan radius
        let reelDeg = ips / 1.1 * 180 / .pi
        let reduce = clock.reduceMotion
        // The tape runs while the song plays or echoes are sounding, and rests otherwise.
        let running = clock.transport.playing || meter.outputDecibels > -70
        MotionGate(running: running, reduce: reduce) { paused in
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: paused)) { tl in
            let now = tl.date.timeIntervalSinceReferenceDate
            let box = MotionPhase.of(instanceID, "loop")
            let a = box.advance(now: now, speed: reelDeg, target: running && !reduce ? 1 : 0, tau: 0.8)
            let cap = (a * capstanDeg / max(reelDeg, 0.001)).truncatingRemainder(dividingBy: 360)
            let lit = max(0, min(1, (meter.outputDecibels + 50) / 44))
            ZStack {
                // Tape loop path
                RoundedRectangle(cornerRadius: 26).stroke(Color(red: 0.35, green: 0.24, blue: 0.14), lineWidth: 3)
                    .frame(width: 150, height: 56)
                HStack(spacing: 92) {
                    spool(angle: a)
                    spool(angle: a)
                }
                // Heads: record + three playback heads; brightness from delayed-output energy.
                HStack(spacing: 10) {
                    head(lit: 0.4, tint: Hardware.ledRed)
                    ForEach(0..<3, id: \.self) { k in head(lit: lit * pow(max(feedback, 0.2), Double(k)), tint: Hardware.amber) }
                }
                .offset(y: 26)
                // Capstan
                ZStack {
                    Circle().fill(Color(white: 0.7)).frame(width: 9, height: 9)
                    Rectangle().fill(Color.black.opacity(0.6)).frame(width: 1, height: 9)
                }
                .rotationEffect(.degrees(cap))
                .offset(x: 62, y: 22)
                Text(String(format: "%.0f ms · %.1f IPS", timeMs, ips)).font(.system(size: 7, weight: .bold, design: .monospaced))
                    .foregroundStyle(Hardware.amber).offset(y: -38)
            }
        }
        }
    }

    private func spool(angle: Double) -> some View {
        ZStack {
            Circle().fill(Color(red: 0.25, green: 0.17, blue: 0.10)).frame(width: 30, height: 30)
            ZStack {
                Circle().strokeBorder(Color(white: 0.8), lineWidth: 1.5).frame(width: 34, height: 34)
                ForEach(0..<3, id: \.self) { k in
                    Capsule().fill(Color(white: 0.8)).frame(width: 3, height: 12).offset(y: -8).rotationEffect(.degrees(Double(k) * 120))
                }
            }
            .rotationEffect(.degrees(angle))
        }
    }

    private func head(lit: Double, tint: Color) -> some View {
        RoundedRectangle(cornerRadius: 1.5).fill(Color(white: 0.55))
            .frame(width: 12, height: 9)
            .overlay(Circle().fill(tint.opacity(0.15 + 0.85 * lit)).frame(width: 4, height: 4))
    }
}

// MARK: Spring tank (illustrative: excitation follows the module's output)

struct SpringTankView: View {
    let instanceID: UUID
    @ObservedObject var meter: ModuleMeter
    @EnvironmentObject var clock: DisplayClock
    var body: some View {
        let energy = max(0, min(1, (meter.outputDecibels + 60) / 54))
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: clock.reduceMotion || energy < 0.01)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                for s in 0..<3 {
                    let y = size.height * (0.3 + CGFloat(s) * 0.2)
                    var p = Path()
                    let coils = 40
                    for i in 0...coils {
                        let x = 12 + (size.width - 24) * CGFloat(i) / CGFloat(coils)
                        let wobble = sin(t * (9 + Double(s) * 2.3) + Double(i) * 0.5) * energy * 3
                        let yy = y + (i % 2 == 0 ? -3 : 3) + CGFloat(wobble)
                        if i == 0 { p.move(to: CGPoint(x: x, y: yy)) } else { p.addLine(to: CGPoint(x: x, y: yy)) }
                    }
                    ctx.stroke(p, with: .color(Color(white: 0.75)), lineWidth: 1)
                }
                ctx.draw(Text("ILLUSTRATIVE").font(.system(size: 5, weight: .bold)).foregroundColor(Color(white: 0.4)), at: CGPoint(x: size.width - 30, y: size.height - 6))
            }
        }
    }
}

// MARK: Tubes — glow from the drive setting, brightening with real output

struct TubeGlowView: View {
    @ObservedObject var meter: ModuleMeter
    let drive: Double
    let glow: Color
    var body: some View {
        let level = max(0, min(1, (meter.outputDecibels + 50) / 44))
        let heat = 0.25 + 0.45 * drive + 0.3 * level
        HStack(spacing: 18) {
            ForEach(0..<2, id: \.self) { _ in
                ZStack {
                    Capsule().fill(Color.white.opacity(0.06)).frame(width: 30, height: 66)
                    Capsule().stroke(Color.white.opacity(0.25), lineWidth: 1).frame(width: 30, height: 66)
                    RoundedRectangle(cornerRadius: 2).fill(Color(white: 0.35)).frame(width: 14, height: 26).offset(y: 4)
                    Ellipse().fill(RadialGradient(colors: [glow.opacity(heat), glow.opacity(0)], center: .center, startRadius: 0, endRadius: 18))
                        .frame(width: 30, height: 40).offset(y: 10)
                        .animation(.easeOut(duration: 0.25), value: heat)
                }
            }
        }
    }
}

// MARK: LFO trace — shape and speed from the module's rate/depth (or tempo sync)

struct LFOTraceView: View {
    let instanceID: UUID
    let rateHz: Double
    let depth: Double
    let color: Color
    let meter: ModuleMeter
    // Moves while sound passes the module or the song plays; still at rest (SignalMotionGate).
    var body: some View {
        SignalMotionGate(meter: meter) { paused, running in
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: paused)) { tl in
            let now = tl.date.timeIntervalSinceReferenceDate
            let ph = MotionPhase.of(instanceID, "lfo").advance(now: now, speed: rateHz, target: running ? 1 : 0, tau: 0.05, wrap: 1)
            Canvas { ctx, size in
                for (k, off) in [0.0, 0.25].enumerated() {
                    var p = Path()
                    for i in 0...80 {
                        let x = CGFloat(i) / 80 * size.width
                        let cyc = Double(i) / 80 * 2 + ph + off
                        let y = size.height / 2 - CGFloat(sin(cyc * 2 * .pi) * depth) * size.height * 0.38
                        if i == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
                    }
                    ctx.stroke(p, with: .color(color.opacity(k == 0 ? 0.95 : 0.4)), lineWidth: 1.4)
                }
                let lamp = 0.5 + 0.5 * sin(ph * 2 * .pi)
                ctx.fill(Path(ellipseIn: CGRect(x: size.width - 14, y: 6, width: 8, height: 8)), with: .color(color.opacity(0.2 + 0.8 * lamp)))
                ctx.draw(Text(String(format: "%.2f Hz", rateHz)).font(.system(size: 7, design: .monospaced)).foregroundColor(color), at: CGPoint(x: 26, y: 9))
            }
        }
        }
    }
}

// MARK: ECHO tap lamps — taps at real times, brightness from the delayed output

struct TapLampsView: View {
    @ObservedObject var meter: ModuleMeter
    let timeMs: Double
    let feedback: Double
    let color: Color
    var body: some View {
        let lit = max(0, min(1, (meter.outputDecibels + 50) / 44))
        GeometryReader { g in
            let span = max(timeMs * 4, 1)
            ZStack(alignment: .bottomLeading) {
                ForEach(0..<4, id: \.self) { k in
                    let gain = pow(max(feedback, 0.05), Double(k))
                    let x = CGFloat(Double(k + 1) * timeMs / span) * (g.size.width - 24)
                    RoundedRectangle(cornerRadius: 1.5).fill(color.opacity(0.2 + 0.8 * lit * gain))
                        .frame(width: 10, height: max(6, (g.size.height - 22) * CGFloat(gain)))
                        .offset(x: x, y: -8)
                }
                Text(String(format: "%.0f ms", timeMs)).font(.system(size: 7, design: .monospaced)).foregroundStyle(color)
                    .offset(x: 6, y: -g.size.height + 14)
            }
            .padding(.leading, 6)
        }
    }
}

// MARK: Gate lamp — open/closed from the gate's actual gain

struct GateLampView: View {
    @ObservedObject var meter: ModuleMeter
    var body: some View {
        let open = meter.gainReductionDecibels < 1 && meter.outputDecibels > -80
        HStack(spacing: 14) {
            Circle().fill(open ? Hardware.ledGreen : Hardware.ledRed.opacity(0.85)).frame(width: 14, height: 14)
                .shadow(color: (open ? Hardware.ledGreen : Hardware.ledRed).opacity(0.7), radius: 5)
            Text(open ? "GATE OPEN" : "GATE CLOSED").font(.system(size: 10, weight: .heavy, design: .monospaced))
                .foregroundStyle(open ? Hardware.ledGreen : Hardware.dim)
            Text(String(format: "%.1f dB", -meter.gainReductionDecibels)).font(.system(size: 9, design: .monospaced)).foregroundStyle(Hardware.amber)
        }
    }
}

// MARK: PULSE FX steps — current step from the song position

struct PulseStepsView: View {
    let pattern: String
    let divisionBeats: Double
    let color: Color
    @EnvironmentObject var clock: DisplayClock
    // Watches the display clock's small box only (UI/DisplayClock.swift), so only this view redraws.
    var body: some View { TransportReader(clock.position) { t in clockedBody(t) } }

    @ViewBuilder private func clockedBody(_ t: TransportTelemetry) -> some View {
        let chars = Array(pattern.isEmpty ? "X.X." : pattern)
        let step = t.playing ? Int(floor(t.positionBeats / max(divisionBeats, 0.0625))) % 16 : -1
        HStack(spacing: 3) {
            ForEach(0..<16, id: \.self) { i in
                let on = chars[i % chars.count] == "X"
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(on ? color.opacity(i == step ? 1 : 0.45) : Color.white.opacity(i == step ? 0.35 : 0.08))
                    .frame(height: on ? 34 : 14)
            }
        }
        .padding(.horizontal, 8)
    }
}

// MARK: FIELD — stereo width shape from the WIDTH control

struct FieldShapeView: View {
    let width: Double
    let color: Color
    var body: some View {
        ZStack {
            Rectangle().fill(Color.white.opacity(0.15)).frame(width: 1, height: 70)
            Ellipse().stroke(color, lineWidth: 1.5)
                .frame(width: 18 + 90 * CGFloat(min(width, 2)) / 2, height: 62)
            Text(String(format: "WIDTH %.0f%%", width * 100)).font(.system(size: 7, design: .monospaced)).foregroundStyle(color).offset(y: -38)
        }
    }
}

// MARK: EDGE — transfer curve from DRIVE / SHAPE, with the live output level

struct TransferCurveView: View {
    let driveDB: Double
    let shape: Double
    @ObservedObject var meter: ModuleMeter
    let color: Color
    var body: some View {
        Canvas { ctx, size in
            let g = pow(10, driveDB / 20)
            var p = Path()
            for i in 0...60 {
                let x = Double(i) / 60 * 2 - 1
                let hard = max(-1, min(1, x * g))
                let soft = tanh(x * g)
                let y = hard * (1 - shape) + soft * shape
                let pt = CGPoint(x: CGFloat((x + 1) / 2) * size.width, y: size.height / 2 - CGFloat(y) * size.height * 0.42)
                if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
            }
            ctx.stroke(Path { $0.move(to: CGPoint(x: 0, y: size.height * 0.08)); $0.addLine(to: CGPoint(x: size.width, y: size.height * 0.08)) },
                       with: .color(Hardware.ledRed.opacity(0.6)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            ctx.stroke(p, with: .color(color), lineWidth: 1.6)
            let lv = max(0, min(1, (meter.outputDecibels + 40) / 40))
            ctx.fill(Path(CGRect(x: 4, y: size.height * (1 - lv), width: 4, height: size.height * lv)), with: .color(color.opacity(0.7)))
        }
    }
}

// MARK: TRANSIENT — attack/sustain envelope shape from the controls

struct EnvelopeShapeView: View {
    let attack: Double
    let sustain: Double
    let color: Color
    var body: some View {
        Canvas { ctx, size in
            var p = Path()
            let peak = 0.55 + 0.4 * attack
            let tail = 0.25 + 0.2 * sustain
            for i in 0...80 {
                let t = Double(i) / 80
                let env = t < 0.08 ? t / 0.08 * peak : peak * exp(-(t - 0.08) * (4 - 2.5 * (tail + 0.2))) + tail * 0.4 * (1 - t)
                let pt = CGPoint(x: CGFloat(t) * size.width, y: size.height * 0.92 - CGFloat(min(1, env)) * size.height * 0.8)
                if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
            }
            ctx.stroke(p, with: .color(color), lineWidth: 1.6)
        }
    }
}

// MARK: IR ROOM — impulse decay of the selected space, live energy beside it

struct DecayView: View {
    let space: Int
    let predelayMs: Double
    @ObservedObject var meter: ModuleMeter
    let color: Color
    private static let names = ["BOOTH", "STUDIO", "CHAMBER", "CHURCH"]
    private static let rt60 = [0.25, 0.8, 1.6, 3.8]
    var body: some View {
        Canvas { ctx, size in
            let rt = DecayView.rt60[max(0, min(3, space))]
            let pre = predelayMs / 1000
            let span = rt + pre + 0.2
            for i in 0..<90 {
                let t = Double(i) / 90 * span
                guard t >= pre else { continue }
                let a = exp(-6.9 * (t - pre) / rt) * (0.7 + 0.3 * abs(sin(Double(i) * 12.9898)))
                let x = CGFloat(t / span) * size.width
                let h = CGFloat(a) * size.height * 0.8
                ctx.fill(Path(CGRect(x: x, y: size.height * 0.9 - h, width: 1.4, height: h)), with: .color(color.opacity(0.85)))
            }
            ctx.draw(Text(DecayView.names[max(0, min(3, space))] + String(format: " · %.1fs", rt)).font(.system(size: 7, design: .monospaced)).foregroundColor(color),
                     at: CGPoint(x: size.width - 48, y: 9))
            let lv = max(0, min(1, (meter.outputDecibels + 60) / 60))
            ctx.fill(Path(CGRect(x: size.width - 6, y: size.height * (1 - lv), width: 4, height: size.height * lv)), with: .color(color.opacity(0.6)))
        }
    }
}
