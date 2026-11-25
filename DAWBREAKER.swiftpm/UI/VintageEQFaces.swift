// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - The Vintage EQ faces: the hardware's own panels, every part moving like the real one
//
// VINTAGE TUBE EQ (the midrange unit racked above the program unit), VINTAGE GRAPHIC EQ and
// VINTAGE CONSOLE EQ draw their plate (UI/VintageEQArt.swift) and put each moving part on it:
// knobs turn about their own pivot (vertical drag, the app's heavy knob weight, Shift for fine),
// stepped selectors snap from detent to detent with a click under the finger, toggles throw,
// buttons press and light, lamps glow, faders slide along their slot, and the VU needles follow
// the DSP's own needle (rectifier and damped movement run on the audio side; the face only reads
// where the needle is, once a frame). Scales that the art printed wrongly are drawn live from the
// real detents, so every detent lands on a printed value. These hardware faces are never restyled
// by the shell theme. DSP: Engine/VintageEQDSP.swift.

extension FaceAccent {
    static let vintageTube = FaceAccent(light: Color(red: 0.62, green: 0.36, blue: 0.10), dark: Color(red: 0.95, green: 0.70, blue: 0.38))
    static let vintageGraphic = FaceAccent(light: Color(red: 0.10, green: 0.25, blue: 0.62), dark: Color(red: 0.42, green: 0.60, blue: 0.98))
    static let vintageConsole = FaceAccent(light: Color(red: 0.55, green: 0.14, blue: 0.12), dark: Color(red: 0.90, green: 0.42, blue: 0.36))
}

extension InstrumentFaces {
    @MainActor static func vintageTube(_ i: KitInstance) -> AnyView {
        AnyView(VintageFaceRoot(instance: i, art: VintageArtwork.tube, accent: .vintageTube) { VintageTubeFace(instance: i) })
    }
    @MainActor static func vintageGraphic(_ i: KitInstance) -> AnyView {
        AnyView(VintageFaceRoot(instance: i, art: VintageArtwork.graphic, accent: .vintageGraphic) { VintageGraphicFace(instance: i) })
    }
    @MainActor static func vintageConsole(_ i: KitInstance) -> AnyView {
        AnyView(VintageFaceRoot(instance: i, art: VintageArtwork.console, accent: .vintageConsole) { VintageConsoleFace(instance: i) })
    }
}

// MARK: Root: the panel at one uniform scale, centred, never scrolled

struct VintageFaceRoot<Content: View>: View {
    @PaletteWatch() private var palette: ColorPalette
    @StateObject private var face: FaceState
    let art: VintageArt
    let accent: FaceAccent
    let content: () -> Content
    private let tick = Timer.publish(every: 1.0 / 15.0, on: .main, in: .common).autoconnect()

    init(instance: KitInstance, art: VintageArt, accent: FaceAccent, @ViewBuilder content: @escaping () -> Content) {
        _face = StateObject(wrappedValue: FaceState(instance))
        self.art = art
        self.accent = accent
        self.content = content
    }

    var body: some View {
        GeometryReader { g in
            let s = max(0.05, min(g.size.width / art.size.width, g.size.height / art.size.height))
            ZStack(alignment: .topLeading) {
                VintagePicture(name: art.plate)
                    .frame(width: art.size.width, height: art.size.height)
                    .allowsHitTesting(false)
                content()
            }
            .frame(width: art.size.width, height: art.size.height, alignment: .topLeading)
            .coordinateSpace(name: "vintageplate")
            .scaleEffect(s, anchor: .topLeading)
            .frame(width: art.size.width * s, height: art.size.height * s, alignment: .topLeading)
            .frame(width: g.size.width, height: g.size.height)
        }
        .environmentObject(face)
        .environment(\.faceAccent, accent.color(palette))
        .environment(\.pluginFace, false)
        .onReceive(tick) { _ in face.pollAutomation() }
        .onDisappear { face.end() }
    }
}

/// One picture of the artwork at its own frame (decoded once, cached).
struct VintagePicture: View {
    let name: String
    var body: some View {
        if let ui = VintageImages.image(name) {
            Image(uiImage: ui).resizable().interpolation(.high)
        } else {
            Color.clear
        }
    }
}

/// Places a view so its frame is `rect` on the plate.
private extension View {
    func placed(_ rect: CGRect) -> some View {
        frame(width: rect.width, height: rect.height).position(x: rect.midX, y: rect.midY)
    }
}

/// Printed ink for the live scales.
enum VintageInk {
    static let cream = Color(red: 0.93, green: 0.90, blue: 0.82)
    static let dark = Color(red: 0.12, green: 0.11, blue: 0.10)
    static let lcd = Color(red: 0.10, green: 0.10, blue: 0.10)
}

// MARK: Knobs and selectors

/// How a turning part maps its parameter to an angle.
struct VintageTravel {
    /// Pointer angle (degrees clockwise from up) at the parameter's minimum and maximum.
    var from: Double = -135
    var to: Double = 135
    /// Stepped: the angle of each step (index 0 … n−1).
    var detents: [Double] = []

    /// Evenly spread detents centred on straight up, `step` degrees apart (at most ±135°).
    static func stepped(_ count: Int, step: Double = 30) -> VintageTravel {
        let s = count > 1 ? min(step, 270 / Double(count - 1)) : 0
        let half = s * Double(count - 1) / 2
        return VintageTravel(from: -half, to: half, detents: (0..<count).map { -half + Double($0) * s })
    }
    static func sweep(_ degrees: Double) -> VintageTravel { VintageTravel(from: -degrees, to: degrees) }
}

/// A knob or selector drawn from the art: its shadow (fixed), the part turned to the value, and
/// a touch area that turns it. Steps snap with a small spring and a detent click.
struct VintageKnob: View {
    @EnvironmentObject private var face: FaceState
    let part: VintagePart
    let id: String
    var travel = VintageTravel()
    /// For a step parameter that only uses some of its values here (the midrange MAINS): the
    /// values each detent stands for.
    var values: [Double]? = nil
    var accessibility = ""

    private var spec: ParameterSpec { face.spec(id) }
    private var stepped: Bool { !travel.detents.isEmpty }

    /// 0…1 along the travel.
    private var normalized: Double {
        let v = face.value(id)
        if stepped {
            let n = travel.detents.count
            let i = detentIndex(v)
            return n > 1 ? Double(i) / Double(n - 1) : 0
        }
        let span = spec.maximum - spec.minimum
        return span > 0 ? (v - spec.minimum) / span : 0
    }

    private func detentIndex(_ v: Double) -> Int {
        if let values { return values.firstIndex(of: v.rounded()) ?? 0 }
        return min(max(Int(v.rounded() - spec.minimum), 0), travel.detents.count - 1)
    }

    private var angle: Double {
        if stepped {
            let i = detentIndex(face.value(id))
            return travel.detents[min(i, travel.detents.count - 1)]
        }
        return travel.from + (travel.to - travel.from) * normalized
    }

    var body: some View {
        let turn = angle - part.pictured
        let anchor = UnitPoint(x: part.pivot.x / part.rect.width, y: part.pivot.y / part.rect.height)
        ZStack {
            if let shadow = part.shadow {
                VintagePicture(name: shadow.image).placed(shadow.rect).allowsHitTesting(false)
            }
            VintagePicture(name: part.image)
                .frame(width: part.rect.width, height: part.rect.height)
                .rotationEffect(.degrees(turn), anchor: anchor)
                .animation(stepped ? .spring(response: 0.16, dampingFraction: 0.62) : nil, value: turn)
                .position(x: part.rect.midX, y: part.rect.midY)
                .allowsHitTesting(false)
            Circle()
                .fill(Color.white.opacity(0.001))
                .frame(width: part.radius * 2, height: part.radius * 2)
                .knobTurn(value: normalized, sweep: travel.to - travel.from,
                          onBegin: { face.begin() },
                          onChange: { set($0) },
                          onEnd: { face.end() },
                          onDoubleTap: { face.tap(id, spec.defaultValue) })
                .position(part.center)
                .accessibilityElement()
                .accessibilityLabel(accessibility.isEmpty ? spec.label : accessibility)
                .accessibilityValue(spec.formatted(face.value(id)))
                .accessibilityAdjustableAction { dir in
                    face.begin()
                    set(min(1, max(0, normalized + (dir == .increment ? 1 : -1) * (stepped ? 1 / Double(max(travel.detents.count - 1, 1)) : 0.02))))
                    face.end()
                }
        }
    }

    private func set(_ n: Double) {
        if stepped {
            let count = travel.detents.count
            let i = min(max(Int((n * Double(count - 1)).rounded()), 0), count - 1)
            let v = values?[i] ?? spec.minimum + Double(i)
            if v != face.value(id) {
                UISelectionFeedbackGenerator().selectionChanged()
                face.set(id, v)
            }
        } else {
            face.set(id, spec.minimum + (spec.maximum - spec.minimum) * min(max(n, 0), 1))
        }
    }
}

/// A scale drawn live around a knob: labels (and optional dots) at each angle.
struct VintageScale: View {
    let center: CGPoint
    let radius: CGFloat
    let marks: [(angle: Double, text: String)]
    var size: CGFloat = 21
    var ink: Color = VintageInk.cream
    var dots: CGFloat? = nil
    var lit: Int? = nil

    var body: some View {
        ZStack {
            ForEach(Array(marks.enumerated()), id: \.offset) { i, m in
                let a = m.angle * .pi / 180
                Text(m.text)
                    .font(.system(size: size, weight: .bold))
                    .fontWidth(.condensed)
                    .foregroundStyle(ink.opacity(lit == nil || lit == i ? 1 : 0.86))
                    .shadow(color: .black.opacity(0.55), radius: 0.8, x: 0.8, y: 0.8)
                    .fixedSize()
                    .position(x: center.x + radius * CGFloat(sin(a)), y: center.y - radius * CGFloat(cos(a)))
                if let d = dots {
                    Circle().fill(ink)
                        .frame(width: 5, height: 5)
                        .position(x: center.x + d * CGFloat(sin(a)), y: center.y - d * CGFloat(cos(a)))
                }
            }
        }
        .allowsHitTesting(false)
    }

    /// Marks at a travel's detents with the given names.
    static func marks(_ travel: VintageTravel, _ names: [String]) -> [(angle: Double, text: String)] {
        zip(travel.detents, names).map { (angle: $0, text: $1) }
    }
    /// Marks for a continuous knob: `values` placed along from…to over min…max.
    static func marks(_ travel: VintageTravel, min lo: Double, max hi: Double, values: [Double], format: (Double) -> String) -> [(angle: Double, text: String)] {
        values.map { v in (angle: travel.from + (travel.to - travel.from) * (v - lo) / (hi - lo), text: format(v)) }
    }
}

// MARK: Switches, buttons, lamps

/// A toggle lever: the picture in the pose for the state (`onPose` names which picture shows ON).
struct VintageToggle: View {
    @EnvironmentObject private var face: FaceState
    let part: VintagePart
    let id: String
    /// true: the art's own pose is ON (the alternate is OFF); false: the other way round.
    var defaultIsOn = true

    var body: some View {
        let on = face.on(id)
        let showDefault = on == defaultIsOn
        let alt = part.states["alternate"] ?? part.image
        ZStack {
            VintagePicture(name: part.image).opacity(showDefault ? 1 : 0)
            VintagePicture(name: alt).opacity(showDefault ? 0 : 1)
        }
        .animation(.easeOut(duration: 0.07), value: showDefault)
        .placed(part.rect)
        .contentShape(Rectangle())
        .onTapGesture { UIImpactFeedbackGenerator(style: .rigid).impactOccurred(); face.tap(id, on ? 0 : 1) }
        .accessibilityElement()
        .accessibilityLabel(face.spec(id).label)
        .accessibilityValue(on ? "On" : "Off")
        .accessibilityAddTraits(.isButton)
    }
}

/// A push button with lit / unlit pictures; it sinks a little while pressed.
struct VintageButton: View {
    @EnvironmentObject private var face: FaceState
    let part: VintagePart
    let id: String
    @GestureState private var pressed = false

    var body: some View {
        let on = face.on(id)
        let lit = part.states["on"] ?? part.image, unlit = part.states["off"] ?? part.image
        ZStack {
            VintagePicture(name: unlit)
            VintagePicture(name: lit).opacity(on ? 1 : 0)
        }
        .scaleEffect(pressed ? 0.965 : 1)
        .animation(.easeOut(duration: 0.08), value: on)
        .animation(.spring(response: 0.18, dampingFraction: 0.7), value: pressed)
        .placed(part.rect)
        .contentShape(Rectangle())
        // A two-finger trackpad scroll passing over never shows the key pressed (PressDown, UI/ToolCursor.swift).
        .simultaneousGesture(DragGesture(minimumDistance: 0).updating($pressed) { _, s, _ in if PressDown.isDown { s = true } })
        .onTapGesture { UIImpactFeedbackGenerator(style: .medium).impactOccurred(); face.tap(id, on ? 0 : 1) }
        .accessibilityElement()
        .accessibilityLabel(face.spec(id).label)
        .accessibilityValue(on ? "On" : "Off")
        .accessibilityAddTraits(.isButton)
    }
}

/// A pilot / signal lamp: off and on pictures with its glow over the panel.
struct VintageLamp: View {
    let part: VintagePart
    let lit: Bool
    var body: some View {
        ZStack {
            VintagePicture(name: part.states["off"] ?? part.image).placed(part.rect)
            VintagePicture(name: part.states["on"] ?? part.image).placed(part.rect).opacity(lit ? 1 : 0)
            if let glow = part.glow {
                VintagePicture(name: glow.image).placed(glow.rect).opacity(lit ? 0.9 : 0).blendMode(.screen)
            }
        }
        .animation(.easeOut(duration: lit ? 0.05 : 0.35), value: lit)
        .allowsHitTesting(false)
    }
}

// MARK: Faders

/// A fader cap that slides along one axis. `position` maps the value to the cap's centre on the
/// plate; `value` maps a centre back. Drag moves it 1:1 under the finger; double-tap = default.
struct VintageFader: View {
    @EnvironmentObject private var face: FaceState
    let part: VintagePart
    let id: String
    let vertical: Bool
    let position: (Double) -> CGFloat
    let value: (CGFloat) -> Double
    @State private var start: CGFloat?
    @State private var holding = false

    var body: some View {
        let v = face.value(id)
        let c = position(v)
        let center = vertical ? CGPoint(x: part.center.x, y: c) : CGPoint(x: c, y: part.center.y)
        let dx = center.x - part.center.x, dy = center.y - part.center.y
        VintagePicture(name: part.image)
            .frame(width: part.rect.width, height: part.rect.height)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("vintageplate"))
                .onChanged { g in
                    guard PressDown.grabMayStart(started: start != nil) else { return }
                    if start == nil {
                        start = c; face.begin()
                        if !holding { holding = true; KnobTurnActivity.begin() }
                    }
                    let fine: CGFloat = KnobTurn.fineKeyDown ? 0.2 : 1
                    let moved = (vertical ? g.translation.height : g.translation.width) * fine
                    face.set(id, value((start ?? c) + moved))
                }
                .onEnded { _ in
                    if start != nil { start = nil; face.end() }
                    if holding { holding = false; KnobTurnActivity.end() }
                })
            .onTapGesture(count: 2) { face.tap(id, face.spec(id).defaultValue) }
            .cursorZone(.parameter)
            .position(x: part.rect.midX + dx, y: part.rect.midY + dy)
            .accessibilityElement()
            .accessibilityLabel(face.spec(id).label)
            .accessibilityValue(face.spec(id).formatted(v))
            .onDisappear { if holding { holding = false; KnobTurnActivity.end() } }
    }
}

// MARK: VU meter

/// One VU meter: the dial, the needle where the DSP's movement has it (read once a frame), the
/// glass. Silence parks the needle on its stop; a power-off face parks it too.
struct VintageVU: View {
    let instance: KitInstance
    let slot: Int
    let rect: CGRect
    let dial: VintageDial
    let glass: String
    var needle = Color(red: 0.15, green: 0.12, blue: 0.10)
    /// The needle's last reading, so the redraw rests while it is still (RestingTimeline).
    @State private var motion = VintageVUMotion()

    var body: some View {
        // The dial pictures are drawn at 2× the plate's meter size.
        let k = rect.width / (dial.pivotScaleWidth)
        ZStack(alignment: .topLeading) {
            VintagePicture(name: dial.image)
            RestingTimeline(minimumInterval: 1.0 / 60.0, moving: { motion.moved(Double(instance.mailbox.meters[slot])) }) { _ in
                let volts = Double(instance.mailbox.meters[slot])
                let a = dial.angle(volts.isFinite ? volts : 0) * .pi / 180
                Canvas { ctx, _ in
                    let p = CGPoint(x: dial.pivot.x * k, y: dial.pivot.y * k)
                    let tip = CGPoint(x: p.x + (dial.radius + 6) * k * CGFloat(sin(a)), y: p.y - (dial.radius + 6) * k * CGFloat(cos(a)))
                    var path = Path(); path.move(to: p); path.addLine(to: tip)
                    ctx.stroke(path.offsetBy(dx: 1.2, dy: 1.6), with: .color(.black.opacity(0.18)), lineWidth: 1.8)
                    ctx.stroke(path, with: .color(needle), lineWidth: 1.6)
                }
            }
            VintagePicture(name: glass)
        }
        .frame(width: rect.width, height: rect.height)
        .clipped()
        .position(x: rect.midX, y: rect.midY)
        .allowsHitTesting(false)
    }
}

/// Whether a VU needle moved since the last look: a parked needle (silence, power off) lets its
/// redraw rest instead of drawing the same picture 60 times a second.
final class VintageVUMotion {
    private var last = Double.nan

    func moved(_ volts: Double) -> Bool {
        let v = volts.isFinite ? volts : 0
        defer { last = v }
        return !(abs(v - last) < 1e-4)
    }
}

extension VintageDial {
    /// The width the dial's pixel coordinates were measured in (its picture at 1×).
    var pivotScaleWidth: CGFloat { pivot.x * 2 }
}

// MARK: - VINTAGE TUBE EQ

private struct VintageTubeFace: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance
    private let art = VintageArtwork.tube

    private static let lowPeakTravel = VintageTravel.stepped(5)
    private static let dipTravel = VintageTravel.stepped(11, step: 27)
    private static let highPeakTravel = VintageTravel.stepped(5)
    private static let lowFreqTravel = VintageTravel.stepped(4, step: 32)
    private static let highFreqTravel = VintageTravel.stepped(7, step: 26)
    private static let attenTravel = VintageTravel.stepped(3, step: 34)
    private static let mainsTravel = VintageTravel.stepped(3, step: 40)
    private static let midMainsTravel = VintageTravel.stepped(2, step: 44)
    private static let gainTravel = VintageTravel.sweep(135)

    private func gainMarks() -> [(angle: Double, text: String)] {
        VintageScale.marks(Self.gainTravel, min: -18, max: 18, values: [-18, -12, -6, 0, 6, 12, 18]) { v in v > 0 ? "+\(Int(v))" : "\(Int(v))" }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Group {
                // Midrange unit (top rack): its live scales first, then the parts.
                selectorScale("low_peak_frequency", Self.lowPeakTravel, ["200", "300", "500", "700", "1k"])
                selectorScale("dip_frequency", Self.dipTravel, ["200", "300", "500", "700", "1k", "1.5", "2", "3", "4", "5", "7"], size: 19)
                selectorScale("high_peak_frequency", Self.highPeakTravel, ["1.5", "2", "3", "4", "5"])
                VintageScale(center: art["mid_gain"].center, radius: art["mid_gain"].radius + 20, marks: gainMarks(), size: 19)
                selectorScale("mid_mains", Self.midMainsTravel, ["60 Hz", "50 Hz"], size: 17, extra: 18)
            }
            Group {
                // Program unit.
                selectorScale("low_frequency", Self.lowFreqTravel, ["20", "30", "60", "100"])
                selectorScale("high_frequency", Self.highFreqTravel, ["3", "4", "5", "8", "10", "12", "16"], extra: 4)
                selectorScale("attenuation_frequency", Self.attenTravel, ["5", "10", "20"])
                selectorScale("program_mains", Self.mainsTravel, ["OFF", "60 Hz", "50 Hz"], size: 17, extra: 18)
                VintageScale(center: art["program_gain"].center, radius: art["program_gain"].radius + 20, marks: gainMarks(), size: 19)
            }

            Group {
                VintageToggle(part: art["mid_in"], id: "vtube.midin")
                VintageLamp(part: art["mid_power_lamp"], lit: face.on("vtube.midin"))
                VintageKnob(part: art["low_peak_frequency"], id: "vtube.peaklowfreq", travel: Self.lowPeakTravel)
                VintageKnob(part: art["low_peak"], id: "vtube.peaklow")
                VintageKnob(part: art["dip_frequency"], id: "vtube.dipfreq", travel: Self.dipTravel)
                VintageKnob(part: art["dip"], id: "vtube.dip")
                VintageKnob(part: art["high_peak_frequency"], id: "vtube.peakhighfreq", travel: Self.highPeakTravel)
                VintageKnob(part: art["high_peak"], id: "vtube.peakhigh")
                VintageKnob(part: art["mid_gain"], id: "vtube.midgain", travel: Self.gainTravel)
                VintageKnob(part: art["mid_mains"], id: "vtube.mains", travel: Self.midMainsTravel, values: [1, 2], accessibility: "MAINS")
            }

            Group {
                VintageToggle(part: art["program_in"], id: "vtube.in")
                VintageLamp(part: art["program_power_lamp"], lit: face.on("vtube.in"))
                VintageKnob(part: art["low_boost"], id: "vtube.lowboost")
                VintageKnob(part: art["low_attenuation"], id: "vtube.lowatten")
                VintageKnob(part: art["high_boost"], id: "vtube.highboost")
                VintageKnob(part: art["high_attenuation"], id: "vtube.highatten")
                VintageKnob(part: art["attenuation_frequency"], id: "vtube.attensel", travel: Self.attenTravel)
                VintageKnob(part: art["low_frequency"], id: "vtube.lowfreq", travel: Self.lowFreqTravel)
            }
            Group {
                VintageKnob(part: art["bandwidth"], id: "vtube.bandwidth")
                VintageKnob(part: art["high_frequency"], id: "vtube.highfreq", travel: Self.highFreqTravel)
                VintageKnob(part: art["program_mains"], id: "vtube.mains", travel: Self.mainsTravel)
                VintageKnob(part: art["program_gain"], id: "vtube.gain", travel: Self.gainTravel)
            }

            Group {
                if let r = art.meters["mid_vu"] {
                    VintageVU(instance: instance, slot: VintageTubeEQ.Meter.midNeedle, rect: r, dial: VintageArtwork.tubeMidDial,
                              glass: "veq_tube_mid_vu_glass", needle: Color(red: 0.62, green: 0.10, blue: 0.07))
                }
                if let r = art.meters["program_vu"] {
                    VintageVU(instance: instance, slot: VintageTubeEQ.Meter.programNeedle, rect: r, dial: VintageArtwork.tubeProgramDial,
                              glass: "veq_tube_program_vu_glass", needle: Color(red: 0.62, green: 0.10, blue: 0.07))
                }
            }
        }
        .frame(width: art.size.width, height: art.size.height, alignment: .topLeading)
    }

    private func selectorScale(_ partID: String, _ travel: VintageTravel, _ names: [String], size: CGFloat = 21, extra: CGFloat = 0) -> VintageScale {
        let p = art[partID]
        return VintageScale(center: p.center, radius: p.radius + 26 + extra, marks: VintageScale.marks(travel, names), size: size)
    }
}

// MARK: - VINTAGE GRAPHIC EQ

private struct VintageGraphicFace: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance
    private let art = VintageArtwork.graphic
    @StateObject private var overload = VintageOverload()

    /// Slider centre on the plate for a band's dB, and back (−12 … 0 … +12 printed at these x).
    private static let xLow: CGFloat = 222 - 75, xMid: CGFloat = 323 - 75, xHigh: CGFloat = 428 - 75
    static func x(_ db: Double, band: Int) -> CGFloat {
        let t = CGFloat(VintageGraphicEQ.travel(dB: db, band: band))
        return t < 0 ? xMid + t * (xMid - xLow) : xMid + t * (xHigh - xMid)
    }
    static func db(_ x: CGFloat, band: Int) -> Double {
        let t = x < xMid ? (x - xMid) / (xMid - xLow) : (x - xMid) / (xHigh - xMid)
        let d = min(max(VintageGraphicEQ.dB(travel: Double(min(max(t, -1), 1)), band: band), -VintageGraphicEQ.range), VintageGraphicEQ.range)
        return abs(d) < 0.15 ? 0 : d   // the centre detent catches
    }
    private static let bandParts = ["band_31", "band_63", "band_125", "band_250", "band_500", "band_1k", "band_2k", "band_4k", "band_8k", "band_16k"]

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(0..<10, id: \.self) { i in
                VintageFader(part: art[Self.bandParts[i]], id: "vgraphic.band\(i)", vertical: false,
                             position: { Self.x($0, band: i) }, value: { Self.db($0, band: i) })
            }
            Group {
                VintageButton(part: art["polarity"], id: "vgraphic.polarity")
                VintageToggle(part: art["analog"], id: "vgraphic.analog")
                VintageKnob(part: art["output"], id: "vgraphic.output", travel: .sweep(126))
                VintageButton(part: art["eq_in"], id: "vgraphic.in")
                VintageLamp(part: art["in_lamp"], lit: face.on("vgraphic.in"))
                VintageLamp(part: art["meter_lamp"], lit: overload.lit)
            }
            readout
            Group {
                if let r = art.meters["left_vu"] {
                    VintageVU(instance: instance, slot: VintageGraphicEQ.Meter.left, rect: r, dial: VintageArtwork.graphicDial, glass: "veq_graphic_left_vu_glass")
                }
                if let r = art.meters["right_vu"] {
                    VintageVU(instance: instance, slot: VintageGraphicEQ.Meter.right, rect: r, dial: VintageArtwork.graphicDial, glass: "veq_graphic_right_vu_glass")
                }
            }
        }
        .frame(width: art.size.width, height: art.size.height, alignment: .topLeading)
        .onAppear { overload.follow(instance) }
    }

    /// OUTPUT's window (the art's blank display) with the value written in.
    private var readout: some View {
        let r = CGRect(x: 666 - 75, y: 858 - 22, width: 105, height: 39)
        let v = face.value("vgraphic.output")
        return ZStack {
            VintagePicture(name: "veq_graphic_display")
            Text(String(format: "%+.1f dB", v).replacingOccurrences(of: "+0.0", with: "0.0"))
                .font(.system(size: 21, weight: .semibold).monospacedDigit())
                .foregroundStyle(VintageInk.lcd)
        }
        .placed(r)
        .allowsHitTesting(false)
    }
}

/// The graphic's overload lamp: lit while the output peaks above −1 dBFS, held 150 ms.
final class VintageOverload: ObservableObject {
    @Published private(set) var lit = false
    private var timer: Timer?
    private var heldUntil = Date.distantPast
    func follow(_ instance: KitInstance) {
        timer?.invalidate()
        let t = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self, weak instance] _ in
            guard let self, let m = instance?.mailbox.meters else { return }
            let now = Date()
            if m[VintageGraphicEQ.Meter.overload] > 0.891 { self.heldUntil = now.addingTimeInterval(0.15) }
            let on = now < self.heldUntil
            if on != self.lit { self.lit = on }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
    deinit { timer?.invalidate() }
}

// MARK: - VINTAGE CONSOLE EQ

private struct VintageConsoleFace: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance
    private let art = VintageArtwork.console

    private static let lineTravel = VintageTravel.stepped(7, step: 45)
    private static let micTravel = VintageTravel.stepped(13, step: 22.5)
    private static let midTravel = VintageTravel.stepped(7, step: 45)
    private static let lowTravel = VintageTravel.stepped(5, step: 45)
    private static let hpfTravel = VintageTravel.stepped(5, step: 45)
    private static let hfTravel = VintageTravel.sweep(135)

    /// The channel fader's printed scale (cap centre y on the plate for each mark).
    private static let faderMarks: [(db: Double, y: CGFloat)] = [(10, 360), (5, 431), (0, 501), (-5, 572), (-10, 641),
                                                                  (-20, 706), (-30, 764), (-40, 821), (VintageConsoleEQ.faderFloor, 887)]
    static func faderY(_ db: Double) -> CGFloat {
        let d = min(max(db, VintageConsoleEQ.faderFloor), 10)
        for i in 1..<faderMarks.count where d >= faderMarks[i].db {
            let a = faderMarks[i - 1], b = faderMarks[i]
            return b.y + (a.y - b.y) * CGFloat((d - b.db) / (a.db - b.db))
        }
        return faderMarks.last!.y
    }
    static func faderDB(_ y: CGFloat) -> Double {
        let yy = min(max(y, faderMarks.first!.y), faderMarks.last!.y)
        for i in 1..<faderMarks.count where yy <= faderMarks[i].y {
            let a = faderMarks[i - 1], b = faderMarks[i]
            let d = a.db + (b.db - a.db) * Double((yy - a.y) / (b.y - a.y))
            return abs(d) < 0.3 ? 0 : d    // the 0 dB mark catches
        }
        return VintageConsoleEQ.faderFloor
    }

    var body: some View {
        let mic = face.on("vconsole.mic")
        ZStack(alignment: .topLeading) {
            Group {
                bandTitles
                gainScale(mic)
                VintageScale(center: art["hf"].center, radius: art["hf"].radius + 26,
                             marks: VintageScale.marks(Self.hfTravel, min: -16, max: 16, values: [-16, -8, 0, 8, 16]) { v in v > 0 ? "+\(Int(v))" : "\(Int(v))" },
                             size: 18, dots: art["hf"].radius + 9)
                VintageScale(center: art["hmf"].center, radius: art["hmf"].radius + 31,
                             marks: VintageScale.marks(Self.midTravel, ["OFF", ".36", ".7", "1.6", "3.2", "4.8", "7.2"]), size: 17, dots: art["hmf"].radius + 13)
                VintageScale(center: art["lmf"].center, radius: art["lmf"].radius + 31,
                             marks: VintageScale.marks(Self.lowTravel, ["OFF", "35", "60", "110", "220"]), size: 17, dots: art["lmf"].radius + 13)
                VintageScale(center: art["lf"].center, radius: art["lf"].radius + 27,
                             marks: VintageScale.marks(Self.hpfTravel, ["OFF", "50", "80", "160", "300"]), size: 17, dots: art["lf"].radius + 9)
            }

            Group {
                VintageToggle(part: art["line_mic"], id: "vconsole.mic", defaultIsOn: true)
                VintageToggle(part: art["pad"], id: "vconsole.pad", defaultIsOn: true)
                if mic {
                    VintageKnob(part: art["eq_gain"], id: "vconsole.micgain", travel: Self.micTravel, accessibility: "MIC GAIN")
                } else {
                    VintageKnob(part: art["eq_gain"], id: "vconsole.linegain", travel: Self.lineTravel, accessibility: "LINE GAIN")
                }
                VintageKnob(part: art["hf"], id: "vconsole.hf", travel: Self.hfTravel)
            }
            Group {
                VintageConcentric(part: art["hmf"], freqID: "vconsole.midfreq", gainID: "vconsole.mid", freqTravel: Self.midTravel)
                VintageConcentric(part: art["lmf"], freqID: "vconsole.lowfreq", gainID: "vconsole.low", freqTravel: Self.lowTravel)
                VintageKnob(part: art["lf"], id: "vconsole.hpf", travel: Self.hpfTravel)
                VintageFader(part: art["channel_fader"], id: "vconsole.fader", vertical: true,
                             position: { Self.faderY($0) }, value: { Self.faderDB($0) })
                VintageKnob(part: art["output"], id: "vconsole.output", travel: .sweep(126))
                VintageButton(part: art["eq"], id: "vconsole.eq")
                VintageButton(part: art["phase"], id: "vconsole.phase")
                VintageToggle(part: art["power"], id: "vconsole.power")
                VintageLamp(part: art["power_lamp"], lit: face.on("vconsole.power"))
            }
        }
        .frame(width: art.size.width, height: art.size.height, alignment: .topLeading)
    }

    /// The red GAIN knob's ring: LINE −10 … +20 or MIC 20 … 80, by the LINE / MIC switch.
    private func gainScale(_ mic: Bool) -> some View {
        let p = art["eq_gain"]
        let marks: [(angle: Double, text: String)]
        if mic {
            let names = VintageConsoleEQ.micSteps.enumerated().map { $0.offset % 2 == 0 ? String(Int($0.element)) : "" }
            marks = VintageScale.marks(Self.micTravel, names)
        } else {
            marks = VintageScale.marks(Self.lineTravel, VintageConsoleEQ.lineSteps.map { $0 > 0 ? "+\(Int($0))" : "\(Int($0))" })
        }
        return VintageScale(center: p.center, radius: p.radius + 24, marks: marks, size: 17, dots: p.radius + 7)
            .animation(.easeInOut(duration: 0.18), value: mic)
    }

    /// The band names down the left of the knobs.
    private var bandTitles: some View {
        let x: CGFloat = 255 - 120
        let rows: [(String, String, String)] = [("eq_gain", "GAIN", "dB"), ("hf", "HF", "12k"), ("hmf", "MID", "kHz"), ("lmf", "LOW", "Hz"), ("lf", "HPF", "Hz")]
        return ZStack(alignment: .topLeading) {
            ForEach(rows, id: \.1) { row in
                let c = art[row.0].center
                VStack(spacing: 3) {
                    Text(row.1).font(.system(size: 21, weight: .bold)).fontWidth(.condensed)
                    Text(row.2).font(.system(size: 14, weight: .semibold)).fontWidth(.condensed).opacity(0.8)
                }
                .foregroundStyle(VintageInk.cream)
                .shadow(color: .black.opacity(0.55), radius: 0.8, x: 0.8, y: 0.8)
                .fixedSize()
                .position(x: x, y: c.y)
            }
        }
        .allowsHitTesting(false)
    }
}

/// The console's dual-concentric band knob: the outer collar picks the frequency (stepped, with
/// its own pointer), the knob inside sets the gain. Drag on the collar for frequency, on the knob
/// for gain; a gain readout shows under the knob while it is not 0.
struct VintageConcentric: View {
    @EnvironmentObject private var face: FaceState
    let part: VintagePart
    let freqID: String
    let gainID: String
    let freqTravel: VintageTravel

    var body: some View {
        let r = part.radius
        let i = min(max(face.index(freqID), 0), freqTravel.detents.count - 1)
        let collar = freqTravel.detents[i]
        ZStack {
            // The collar: a ring a little wider than the knob, with a cream pointer.
            Circle()
                .stroke(Color(red: 0.20, green: 0.21, blue: 0.23), lineWidth: 12)
                .frame(width: r * 2 + 10, height: r * 2 + 10)
                .shadow(color: .black.opacity(0.5), radius: 3, y: 2)
                .position(part.center)
                .allowsHitTesting(false)
            Capsule()
                .fill(VintageInk.cream)
                .frame(width: 5, height: 13)
                .offset(y: -(r + 5))
                .rotationEffect(.degrees(collar))
                .animation(.spring(response: 0.16, dampingFraction: 0.62), value: collar)
                .position(part.center)
                .allowsHitTesting(false)
            // Frequency: the collar ring's touch area (under the knob's own).
            Circle()
                .fill(Color.white.opacity(0.001))
                .frame(width: r * 2 + 34, height: r * 2 + 34)
                .knobTurn(value: freqTravel.detents.count > 1 ? Double(i) / Double(freqTravel.detents.count - 1) : 0,
                          sweep: freqTravel.to - freqTravel.from,
                          onBegin: { face.begin() },
                          onChange: { n in
                              let count = freqTravel.detents.count
                              let k = Double(min(max(Int((n * Double(count - 1)).rounded()), 0), count - 1))
                              if k != face.value(freqID) { UISelectionFeedbackGenerator().selectionChanged(); face.set(freqID, k) }
                          },
                          onEnd: { face.end() },
                          onDoubleTap: { face.tap(freqID, face.spec(freqID).defaultValue) })
                .position(part.center)
                .accessibilityElement()
                .accessibilityLabel(face.spec(freqID).label)
                .accessibilityValue(face.spec(freqID).formatted(face.value(freqID)))
            // Gain: the knob itself.
            VintageKnob(part: part, id: gainID, travel: .sweep(135))
            let g = face.value(gainID)
            if abs(g) >= 0.05 {
                Text(String(format: "%+.1f dB", g))
                    .font(.system(size: 15, weight: .bold).monospacedDigit())
                    .foregroundStyle(VintageInk.cream.opacity(0.9))
                    .fixedSize()
                    .position(x: part.center.x, y: part.center.y + r + 22)
                    .allowsHitTesting(false)
            }
        }
    }
}
