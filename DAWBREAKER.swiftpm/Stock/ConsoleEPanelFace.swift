// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - Console E's DAWBREAKER 500-series faceplate
//
// DAWBREAKER's own face for the built-in Console E (the Console E app and its AUv3 keep their
// own). The panel art is fxface_consolee (793 × 1983, the printed fader cap lifted out into
// fxface_consolee_cap). Every control drives Console E's own StripModel, so presets, A/B,
// undo and the project's saved state all stay exactly as before; meters come from the DSP's
// meter mailbox at 30 Hz. Coordinates are the art's pixels; the whole panel scales to fit.

struct ConsoleEPanelFace: View {
    @ObservedObject var model: StripModel
    let meters: MeterMailbox
    private let tick = Timer.publish(every: 1.0 / 30.0, on: .main, in: .common).autoconnect()

    static let size = CGSize(width: 793, height: 1983)
    /// Drawn this much bigger than "whole panel fits the height" (user: "much bigger" text and
    /// knobs); the panel fills the width it is given and scrolls up/down.
    static let zoom: CGFloat = 2.2
    /// The zoom this copy is drawn at: the plug-in window uses `zoom`, the FX rack 1 (the
    /// whole panel scaled to fit its bay, same size as every other unit).
    var panelZoom: CGFloat = ConsoleEPanelFace.zoom

    var body: some View {
        GeometryReader { geo in
            let s = PanelZoom.scale(panel: Self.size, in: geo.size, zoom: panelZoom)
            ScrollView(.vertical, showsIndicators: true) {
                CEPanel(model: model, scale: s)
                    .frame(width: Self.size.width, height: Self.size.height)
                    .scaleEffect(s, anchor: .topLeading)
                    .frame(width: Self.size.width * s, height: Self.size.height * s, alignment: .topLeading)
                    // The panel keeps still while one of its knobs turns (UI/KnobScrollGuard.swift).
                    .stillWhileKnobsTurn()
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .onReceive(tick) { _ in
            if let m = meters.read() {
                model.updateMeters(inputL: m.inputL, inputR: m.inputR, outputL: m.outputL, outputR: m.outputR,
                                   comp: m.comp, gate: m.gate, headroom: m.headroom)
            }
        }
    }
}

private struct CEPanel: View {
    @ObservedObject var model: StripModel
    let scale: CGFloat

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let art = CEPanelArt.panel {
                Image(uiImage: art).resizable().frame(width: 793, height: 1983)
            } else {
                Color(red: 0.08, green: 0.12, blue: 0.16)
            }
            ForEach(CEPanelLayout.knobs.indices, id: \.self) { i in
                CEPanelKnob(model: model, knob: CEPanelLayout.knobs[i])
            }
            ForEach(CEPanelLayout.buttons.indices, id: \.self) { i in
                CEPanelButton(model: model, button: CEPanelLayout.buttons[i])
            }
            ForEach(CEPanelLayout.lamps.indices, id: \.self) { i in
                let l = CEPanelLayout.lamps[i]
                CEPanelLamp(on: model.isOn(l.parameter), color: l.color, radius: 10).position(x: l.x, y: l.y)
            }
            // Only the lamps and ladders watch the meters (30 times a second while sound
            // passes); the knobs, buttons and fader redraw only when the model changes.
            CEPanelMeters(model: model, meterState: model.meterState)
            CEPanelFader(model: model)
        }
        .frame(width: 793, height: 1983, alignment: .topLeading)
    }

}

/// The panel's GATE / COMP lamps, HEADROOM lamp, L / R ladders and peak readouts.
private struct CEPanelMeters: View {
    @ObservedObject var model: StripModel
    @ObservedObject var meterState: StripMeterState

    var body: some View {
        let m = meterState.meters
        // GATE / COMP reduction: lights from the top, 1 · 3 · 6 · 10 · 15 · 20 dB.
        let steps: [Float] = [1, 3, 6, 10, 15, 20]
        let ys: [CGFloat] = [431, 457, 482, 507, 533, 557]
        ForEach(0..<6, id: \.self) { i in
            CEPanelLamp(on: m.gate >= steps[i], color: Color(red: 0.35, green: 1.0, blue: 0.3), radius: 8.5).position(x: 588, y: ys[i])
            CEPanelLamp(on: m.compressor >= steps[i], color: Color(red: 1.0, green: 0.6, blue: 0.1), radius: 8.5).position(x: 708, y: ys[i])
        }
        CEPanelLamp(on: m.headroom, color: Color(red: 1.0, green: 0.12, blue: 0.1), radius: 10).position(x: 707, y: 952)
        // L / R: ten LEDs (clip at the top), from the meter source IN or OUT.
        let input = model.isOn(.meterInput)
        let left = input ? m.inputL : m.outputL, right = input ? m.inputR : m.outputR
        CEPanelLadder(level: left, clip: m.clipL).position(x: 575, y: 1693)
        CEPanelLadder(level: right, clip: m.clipR).position(x: 705, y: 1693)
        CEPanelPeak(value: m.holdL).position(x: 577, y: 1861)
        CEPanelPeak(value: m.holdR).position(x: 707, y: 1861)
    }
}

// MARK: Art

enum CEPanelArt {
    static let panel: UIImage? = ApprovedFaces.image("fxface_consolee")
    static let cap: UIImage? = ApprovedFaces.image("fxface_consolee_cap")
    private static var crops: [String: UIImage] = [:]

    /// A knob cap cut out of the panel (pixel square around its centre), cached.
    static func crop(x: CGFloat, y: CGFloat, r: CGFloat) -> UIImage? {
        let key = "\(x),\(y),\(r)"
        if let c = crops[key] { return c }
        guard let p = panel, let cg = p.cgImage else { return nil }
        let k = p.scale
        guard let piece = cg.cropping(to: CGRect(x: (x - r) * k, y: (y - r) * k, width: 2 * r * k, height: 2 * r * k)) else { return nil }
        let img = UIImage(cgImage: piece, scale: k, orientation: .up)
        crops[key] = img
        return img
    }
}

// MARK: Layout (measured from the art)

struct CEPanelKnobSpec {
    let parameter: StripParameter
    let x: CGFloat, y: CGFloat, r: CGFloat
    /// Printed scale: (value, angle in degrees, 0 = up, clockwise). The first point may be an
    /// OUT detent (value 0) for the filters.
    let scale: [(Float, Double)]
    var outDetent = false
}

struct CEPanelButtonSpec {
    enum Look { case amber, red }
    let parameter: StripParameter
    /// Lit when the parameter equals this value (BROWN 02 = 0, BLACK 242 = 1, IN/OUT pairs).
    var litValue: Float = 1
    let x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat
    let label: String
    var icon: String? = nil
    var look: Look = .amber
}

struct CEPanelLampSpec { let parameter: StripParameter; let x: CGFloat; let y: CGFloat; let color: Color }

enum CEPanelLayout {
    static let gain: [(Float, Double)] = [(-18, -135), (-15, -120), (0, 0), (15, 120), (18, 135)]
    static let q: [(Float, Double)] = [(0.1, -90), (1, 0), (2, 55), (3.5, 90)]

    static let knobs: [CEPanelKnobSpec] = [
        .init(parameter: .inputTrim, x: 104, y: 238, r: 40, scale: [(-20, -130), (-10, -72), (0, 0), (10, 72), (20, 130)]),
        .init(parameter: .micGain, x: 394, y: 242, r: 43, scale: [(0, -135), (50, 135)]),
        .init(parameter: .hpf, x: 542, y: 236, r: 41, scale: [(0, -125), (20, -37), (50, 0), (200, 45), (350, 125)], outDetent: true),
        .init(parameter: .lpf, x: 692, y: 236, r: 37, scale: [(0, -125), (3000, -38), (8000, 0), (12000, 43), (16000, 86), (22000, 125)], outDetent: true),
        .init(parameter: .compThreshold, x: 144, y: 566, r: 34, scale: [(-20, -135), (-10, -75), (0, 0), (10, 75)]),
        .init(parameter: .compRatio, x: 143, y: 694, r: 32, scale: [(1, -100), (2, -62), (4, 0), (10, 58), (20, 100)]),
        .init(parameter: .compRelease, x: 143, y: 816, r: 31, scale: [(0.1, -93), (0.5, -52), (1, 0), (2, 50), (4, 93)]),
        .init(parameter: .gateThreshold, x: 476, y: 566, r: 33, scale: [(-30, -135), (-20, -77), (-10, 0), (10, 77)]),
        .init(parameter: .gateRange, x: 476, y: 696, r: 32, scale: [(0, -95), (10, -56), (20, 0), (30, 56), (40, 95)]),
        .init(parameter: .gateRelease, x: 478, y: 818, r: 32, scale: [(0.1, -93), (0.2, -48), (0.5, 0), (1, 48), (4, 93)]),
        .init(parameter: .hfGain, x: 224, y: 1030, r: 32, scale: gain),
        .init(parameter: .hfFrequency, x: 444, y: 1033, r: 30, scale: [(1500, -120), (2500, 0), (4000, 38), (10000, 93), (16000, 120)]),
        .init(parameter: .hmfGain, x: 224, y: 1160, r: 34, scale: gain),
        .init(parameter: .hmfFrequency, x: 446, y: 1160, r: 31, scale: [(600, -90), (1000, -58), (1800, -22), (2500, 20), (4000, 58), (7000, 90)]),
        .init(parameter: .hmfQ, x: 654, y: 1160, r: 32, scale: q),
        .init(parameter: .lmfGain, x: 226, y: 1290, r: 34, scale: gain),
        .init(parameter: .lmfFrequency, x: 442, y: 1288, r: 30, scale: [(200, -135), (400, -90), (700, -50), (1000, 0), (1500, 50), (2500, 90)]),
        .init(parameter: .lmfQ, x: 654, y: 1290, r: 30, scale: q),
        .init(parameter: .lfGain, x: 226, y: 1414, r: 32, scale: gain),
        .init(parameter: .lfFrequency, x: 444, y: 1414, r: 32, scale: [(30, -90), (60, -55), (100, 0), (200, 50), (450, 90)]),
        .init(parameter: .width, x: 382, y: 1676, r: 40, scale: [(-1, 118), (0, 0), (1, -118)])
    ]

    static let buttons: [CEPanelButtonSpec] = [
        .init(parameter: .analog, x: 255, y: 188, w: 81, h: 47, label: "ANALOG"),
        .init(parameter: .pad, x: 255, y: 252, w: 81, h: 47, label: "−20 dB"),
        .init(parameter: .polarity, x: 255, y: 316, w: 81, h: 47, label: "Ø", look: .red),
        .init(parameter: .filterSplit, x: 613, y: 334, w: 96, h: 47, label: "SPLIT"),
        .init(parameter: .dynBypass, x: 330, y: 438, w: 94, h: 46, label: "BYP"),
        .init(parameter: .dynPostEQ, x: 452, y: 438, w: 99, h: 46, label: "CH.OUT"),
        .init(parameter: .compFast, x: 324, y: 813, w: 82, h: 53, label: "F.ATK"),
        .init(parameter: .gateFast, x: 707, y: 767, w: 80, h: 49, label: "F.ATK"),
        .init(parameter: .gateMode, x: 707, y: 831, w: 80, h: 53, label: "GATE"),
        .init(parameter: .eqType, litValue: 0, x: 330, y: 946, w: 102, h: 42, label: "BROWN 02"),
        .init(parameter: .eqType, litValue: 1, x: 452, y: 946, w: 103, h: 42, label: "BLACK 242"),
        .init(parameter: .eqSolo, x: 591, y: 947, w: 62, h: 44, label: "", icon: "speaker.wave.2.fill"),
        .init(parameter: .hfBell, x: 696, y: 1032, w: 83, h: 54, label: "BELL"),
        .init(parameter: .lfBell, x: 696, y: 1412, w: 83, h: 54, label: "BELL"),
        .init(parameter: .eqBypass, x: 405, y: 1501, w: 91, h: 43, label: "BYP"),
        .init(parameter: .eqSidechain, x: 529, y: 1501, w: 101, h: 43, label: "DYN SC"),
        .init(parameter: .meterInput, litValue: 1, x: 343, y: 1765, w: 84, h: 47, label: "IN"),
        .init(parameter: .meterInput, litValue: 0, x: 444, y: 1765, w: 85, h: 47, label: "OUT"),
        .init(parameter: .extraWide, x: 343, y: 1831, w: 84, h: 56, label: "EXTRA\nWIDE"),
        .init(parameter: .widthFilter, x: 444, y: 1831, w: 85, h: 56, label: "FILTER")
    ]

    static let amberLamp = Color(red: 1.0, green: 0.82, blue: 0.2)
    static let lamps: [CEPanelLampSpec] = [
        .init(parameter: .analog, x: 193, y: 189, color: amberLamp),
        .init(parameter: .pad, x: 193, y: 252, color: Color(red: 0.55, green: 1.0, blue: 0.3)),
        .init(parameter: .polarity, x: 193, y: 316, color: Color(red: 1.0, green: 0.15, blue: 0.1)),
        .init(parameter: .filterSplit, x: 530, y: 334, color: amberLamp),
        .init(parameter: .compFast, x: 258, y: 813, color: amberLamp),
        .init(parameter: .gateFast, x: 637, y: 767, color: amberLamp),
        .init(parameter: .gateMode, x: 637, y: 830, color: amberLamp),
        .init(parameter: .hfBell, x: 627, y: 1031, color: amberLamp),
        .init(parameter: .lfBell, x: 627, y: 1411, color: amberLamp)
    ]

    /// Fader: printed tick rows (dB → y), the cap's centre follows them.
    static func faderY(for db: Float) -> CGFloat {
        let s = CEPanelLayout.faderScale
        if db >= s[0].0 { return s[0].1 }
        for i in 1..<s.count where db >= s[i].0 {
            let t = CGFloat((db - s[i - 1].0) / (s[i].0 - s[i - 1].0))
            return s[i - 1].1 + (s[i].1 - s[i - 1].1) * t
        }
        return s.last!.1
    }
    static func faderDB(for y: CGFloat) -> Float {
        let s = CEPanelLayout.faderScale
        if y <= s[0].1 { return s[0].0 }
        for i in 1..<s.count where y <= s[i].1 {
            let t = Float((y - s[i - 1].1) / (s[i].1 - s[i - 1].1))
            return s[i - 1].0 + (s[i].0 - s[i - 1].0) * t
        }
        return s.last!.0
    }

    static let faderScale: [(Float, CGFloat)] = [(12, 1653), (6, 1685), (0, 1723), (-6, 1761), (-12, 1799), (-18, 1837), (-24, 1873), (-36, 1880), (-48, 1886)]
}

// MARK: Knob

private struct CEPanelKnob: View {
    @ObservedObject var model: StripModel
    let knob: CEPanelKnobSpec
    @State private var turning = false

    /// The knob, plus its value: a small tag under it, and a big one above it while it turns
    /// (user: every stock knob shows its value).
    var body: some View {
        Group {
            knobBody
            KnobValueTag(text: ConsoleEStock.text(knob.parameter, model.value(knob.parameter)), active: turning, fontSize: 26)
                .position(x: knob.x, y: turning ? knob.y - knob.r - 34 : knob.y + knob.r + 22)
        }
    }

    @ViewBuilder private var knobBody: some View {
        let v = model.value(knob.parameter)
        let angle = CEPanelScale.angle(for: v, knob)
        let d = knob.r * 2
        Group {
            if let cap = CEPanelArt.crop(x: knob.x, y: knob.y, r: knob.r) {
                Image(uiImage: cap).resizable().frame(width: d, height: d).clipShape(Circle())
                    .rotationEffect(.degrees(angle))
            } else {
                Circle().fill(Color.gray).frame(width: d, height: d)
            }
        }
        .contentShape(Circle().inset(by: -12))
        // A virtual knob on the printed arc: click / touch and slide up / down, Shift for fine,
        // double-tap for the default (KnobTurn). ~240 points of drag cover the whole sweep.
        .knobTurn(value: CEPanelScale.position(angle, knob), travel: CEPanelScale.sweep(knob) / 1.1,
                  sweep: CEPanelScale.sweep(knob),
                  onBegin: {
                      turning = true; model.beginEditing()
                      // EQ SOLO auditions the band being worked on, as on the Console E app's
                      // own face: touching a band's FREQ or Q picks it.
                      if let band = CEPanelScale.soloBand(for: knob.parameter) { model.set(.soloBand, band) }
                  },
                  onChange: { model.set(knob.parameter, CEPanelScale.value(for: CEPanelScale.angle(atPosition: $0, knob), knob)) },
                  onEnd: { turning = false; model.endEditing() },
                  onDoubleTap: { model.reset(knob.parameter) })
        .position(x: knob.x, y: knob.y)
        .accessibilityLabel(knob.parameter.spec.name)
        .accessibilityValue(knob.parameter.spec.formatted(v))
    }
}

enum CEPanelScale {
    /// The band EQ SOLO auditions when this knob is touched (HF 0 · HMF 1 · LMF 2 · LF 3).
    static func soloBand(for p: StripParameter) -> Float? {
        switch p {
        case .hfFrequency: return 0
        case .hmfFrequency, .hmfQ: return 1
        case .lmfFrequency, .lmfQ: return 2
        case .lfFrequency: return 3
        default: return nil
        }
    }

    /// The printed arc: its first and last angle, and the degrees between.
    static func range(_ k: CEPanelKnobSpec) -> (lo: Double, hi: Double) {
        let angles = k.scale.map { $0.1 }
        return (angles.min() ?? -135, angles.max() ?? 135)
    }
    static func sweep(_ k: CEPanelKnobSpec) -> Double { max(range(k).hi - range(k).lo, 1) }
    /// An angle as a 0…1 position along the printed arc, and back.
    static func position(_ angle: Double, _ k: CEPanelKnobSpec) -> Double {
        min(max((angle - range(k).lo) / sweep(k), 0), 1)
    }
    static func angle(atPosition t: Double, _ k: CEPanelKnobSpec) -> Double {
        range(k).lo + min(max(t, 0), 1) * sweep(k)
    }

    private static func interp(_ a: Float, _ b: Float, _ t: Double, log: Bool) -> Float {
        if log && a > 0 && b > 0 { return a * pow(b / a, Float(t)) }
        return a + (b - a) * Float(t)
    }
    private static func fraction(_ v: Float, _ a: Float, _ b: Float, log: Bool) -> Double {
        if log && a > 0 && b > 0 && v > 0 { return Double(Foundation.log(v / a) / Foundation.log(b / a)) }
        return Double((v - a) / (b - a))
    }

    static func angle(for value: Float, _ k: CEPanelKnobSpec) -> Double {
        let pts = k.scale.sorted { $0.0 < $1.0 }
        let log = k.parameter.spec.logarithmic
        if k.outDetent, value <= 0 { return k.scale[0].1 }
        if k.outDetent, value < k.scale[1].0 { return k.scale[1].1 }
        if value <= pts.first!.0 { return pts.first!.1 }
        if value >= pts.last!.0 { return pts.last!.1 }
        for i in 1..<pts.count where value <= pts[i].0 {
            let t = fraction(value, pts[i - 1].0, pts[i].0, log: log)
            return pts[i - 1].1 + (pts[i].1 - pts[i - 1].1) * t
        }
        return pts.last!.1
    }

    static func value(for angle: Double, _ k: CEPanelKnobSpec) -> Float {
        let pts = k.scale.sorted { $0.1 < $1.1 }      // by angle
        let a = min(max(angle, pts.first!.1), pts.last!.1)
        let log = k.parameter.spec.logarithmic
        if k.outDetent {
            let out = k.scale[0], first = k.scale[1]
            if a <= first.1 { return a < (out.1 + first.1) / 2 ? 0 : first.0 }
        }
        for i in 1..<pts.count where a <= pts[i].1 {
            let t = (a - pts[i - 1].1) / max(pts[i].1 - pts[i - 1].1, 0.0001)
            return interp(pts[i - 1].0, pts[i].0, t, log: log)
        }
        return pts.last!.0
    }
}

// MARK: Buttons and lamps

private struct CEPanelButton: View {
    @ObservedObject var model: StripModel
    let button: CEPanelButtonSpec

    var body: some View {
        let lit = abs(model.value(button.parameter) - button.litValue) < 0.5
        let w = button.w - 8, h = button.h - 8
        let shape = RoundedRectangle(cornerRadius: 3, style: .continuous)
        ZStack {
            if button.look == .red {
                shape.fill(LinearGradient(colors: lit ? [Color(red: 0.98, green: 0.22, blue: 0.2), Color(red: 0.78, green: 0.04, blue: 0.06)]
                                                      : [Color(red: 0.72, green: 0.72, blue: 0.72), Color(red: 0.52, green: 0.52, blue: 0.53)],
                                          startPoint: .top, endPoint: .bottom))
            } else if lit {
                shape.fill(RadialGradient(colors: [Color(red: 1.0, green: 0.97, blue: 0.82), Color(red: 1.0, green: 0.85, blue: 0.52), Color(red: 0.96, green: 0.62, blue: 0.22)],
                                          center: .center, startRadius: 1, endRadius: max(w, h) * 0.62))
            } else {
                shape.fill(LinearGradient(colors: [Color(red: 0.80, green: 0.80, blue: 0.80), Color(red: 0.58, green: 0.58, blue: 0.59)],
                                          startPoint: .top, endPoint: .bottom))
            }
            shape.strokeBorder(Color.black.opacity(0.35), lineWidth: 1)
            let ink: Color = button.look == .red ? (lit ? .white : Color(white: 0.12))
                : (lit ? Color(red: 0.62, green: 0.1, blue: 0.02) : Color(white: 0.13))
            if let icon = button.icon {
                Image(systemName: icon).font(.system(size: h * 0.45, weight: .bold)).foregroundStyle(ink)
            } else {
                Text(button.label)
                    .font(.system(size: button.label.contains("\n") ? h * 0.32 : (button.look == .red ? h * 0.62 : h * 0.42), weight: .heavy))
                    .multilineTextAlignment(.center).lineSpacing(-2)
                    .minimumScaleFactor(0.5).lineLimit(2)
                    .foregroundStyle(ink)
                    .padding(.horizontal, 3)
            }
        }
        .frame(width: w, height: h)
        .shadow(color: lit && button.look == .amber ? Color(red: 1.0, green: 0.7, blue: 0.2).opacity(0.55) : .clear, radius: 6)
        .contentShape(Rectangle().inset(by: -6))
        .onTapGesture {
            // Paired keys (BROWN 02 / BLACK 242, IN / OUT) select; the rest toggle.
            if button.parameter == .eqType || button.parameter == .meterInput { model.set(button.parameter, button.litValue) }
            else { model.toggle(button.parameter) }
        }
        .position(x: button.x, y: button.y)
        .accessibilityLabel(button.label.isEmpty ? button.parameter.spec.name : button.label.replacingOccurrences(of: "\n", with: " "))
        .accessibilityAddTraits(lit ? [.isButton, .isSelected] : .isButton)
    }
}

/// An LED: lit with a glow, or a dark lens.
struct CEPanelLamp: View {
    let on: Bool
    let color: Color
    let radius: CGFloat

    var body: some View {
        Circle()
            .fill(on ? AnyShapeStyle(RadialGradient(colors: [Color.white.opacity(0.95), color, color.opacity(0.75)], center: UnitPoint(x: 0.4, y: 0.35), startRadius: 0, endRadius: radius))
                     : AnyShapeStyle(RadialGradient(colors: [color.opacity(0.28), Color.black.opacity(0.9)], center: UnitPoint(x: 0.4, y: 0.35), startRadius: 0, endRadius: radius)))
            .overlay(Circle().strokeBorder(Color.black.opacity(0.6), lineWidth: 1))
            .frame(width: radius * 2, height: radius * 2)
            .shadow(color: on ? color.opacity(0.8) : .clear, radius: radius * 0.8)
            .allowsHitTesting(false)
    }
}

// MARK: Meters

private struct CEPanelLadder: View {
    let level: Float
    let clip: Bool
    // Top → bottom, at the printed LED rows (y 1588 … 1798).
    static let ys: [CGFloat] = [1588, 1616, 1639, 1661, 1683, 1707, 1730, 1753, 1775, 1798]
    static let thresholds: [Float] = [0, -3, -6, -9, -12, -18, -24, -30, -40, -48]
    static let colors: [Color] = [Color(red: 1, green: 0.1, blue: 0.08), Color(red: 1, green: 0.45, blue: 0.08),
                                  Color(red: 1, green: 0.78, blue: 0.1), Color(red: 1, green: 0.85, blue: 0.12), Color(red: 0.95, green: 0.95, blue: 0.15)]
        + Array(repeating: Color(red: 0.35, green: 1.0, blue: 0.25), count: 5)

    var body: some View {
        ZStack {
            ForEach(0..<10, id: \.self) { i in
                let on = i == 0 ? (clip || level >= 0) : level >= Self.thresholds[i]
                CEPanelLamp(on: on, color: Self.colors[i], radius: 9)
                    .offset(y: Self.ys[i] - 1693)
            }
        }
        .frame(width: 24, height: 230)
        .allowsHitTesting(false)
    }
}

private struct CEPanelPeak: View {
    let value: Float
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 2).fill(Color(red: 0.06, green: 0.02, blue: 0.02))
            Text(value <= -60 ? "-∞" : String(format: "%.1f", value))
                .font(.system(size: 25, weight: .bold, design: .monospaced)).italic()
                .foregroundStyle(Color(red: 1.0, green: 0.15, blue: 0.1))
                .shadow(color: Color.red.opacity(0.8), radius: 3)
                .minimumScaleFactor(0.5).lineLimit(1)
        }
        .frame(width: 66, height: 34)
        .allowsHitTesting(false)
    }
}

// MARK: Fader

private struct CEPanelFader: View {
    @ObservedObject var model: StripModel
    @State private var startY: CGFloat? = nil

    var body: some View {
        let y = CEPanelLayout.faderY(for: model.value(.outputGain))
        Group {
            if let cap = CEPanelArt.cap {
                Image(uiImage: cap).resizable().frame(width: 48, height: 126)
            } else {
                RoundedRectangle(cornerRadius: 3).fill(Color(white: 0.8)).frame(width: 48, height: 126)
            }
        }
        .shadow(color: .black.opacity(0.7), radius: 4, x: 3, y: 5)
        .contentShape(Rectangle().inset(by: -10))
        .gesture(DragGesture(minimumDistance: 1)
            .onChanged { g in
                if startY == nil { startY = y; model.beginEditing() }
                // The gesture reports panel units (before the panel's scale), so the cap follows the finger.
                model.set(.outputGain, CEPanelLayout.faderDB(for: (startY ?? y) + g.translation.height))
            }
            .onEnded { _ in startY = nil; model.endEditing() })
        .onTapGesture(count: 2) { model.reset(.outputGain) }
        .position(x: 145, y: y)
        .accessibilityLabel("Output fader")
        .accessibilityValue(StripParameter.outputGain.spec.formatted(model.value(.outputGain)))
    }
}
