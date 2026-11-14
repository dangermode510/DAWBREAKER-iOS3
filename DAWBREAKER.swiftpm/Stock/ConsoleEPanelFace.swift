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

    /// The panel is the 500-series bay's own 1 : 3 shape, laid out for the bay
    /// (fxface_consolee_big, made from the original art's labels, plate and knob caps): fewer
    /// controls a row, so the knobs are about 1.6x and the keys about 1.7x the original's, the
    /// labels 1.2–1.45x, and a fader a third longer (Tyrone, 2026-11-08: "the console e buttons
    /// and knobs can be much bigger"). Printed scale numbers gave way to dot rings; each knob's
    /// value shows on its tag.
    static let size = CGSize(width: 793, height: 2379)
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
                Image(uiImage: art).resizable().frame(width: 793, height: 2379)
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
        .frame(width: 793, height: 2379, alignment: .topLeading)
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
        let xs: [CGFloat] = [318, 363, 408, 453, 498, 543]
        // GR: a row of six LEDs beside each section name, 1 dB at the left to 20 dB at the right.
        ForEach(0..<6, id: \.self) { i in
            CEPanelLamp(on: m.compressor >= steps[i], color: Color(red: 1.0, green: 0.6, blue: 0.1), radius: 12).position(x: xs[i], y: 640)
            CEPanelLamp(on: m.gate >= steps[i], color: Color(red: 0.35, green: 1.0, blue: 0.3), radius: 12).position(x: xs[i], y: 880)
        }
        CEPanelLamp(on: m.headroom, color: Color(red: 1.0, green: 0.12, blue: 0.1), radius: 13).position(x: 708, y: 1186)
        // L / R: ten LEDs (clip at the top), from the meter source IN or OUT.
        let input = model.isOn(.meterInput)
        let left = input ? m.inputL : m.outputL, right = input ? m.inputR : m.outputR
        CEPanelLadder(level: left, clip: m.clipL).position(x: 620, y: CEPanelLadder.centre)
        CEPanelLadder(level: right, clip: m.clipR).position(x: 720, y: CEPanelLadder.centre)
        CEPanelPeak(value: m.holdL).position(x: 620, y: 2232)
        CEPanelPeak(value: m.holdR).position(x: 720, y: 2232)
    }
}

// MARK: Art

enum CEPanelArt {
    static let panel: UIImage? = ApprovedFaces.image("fxface_consolee_big")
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
    /// OUT detent (value 0) for the filters; the second is then the frequency right beside it
    /// (HPF: its lowest, LPF: its highest).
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
        .init(parameter: .inputTrim, x: 112, y: 262, r: 64, scale: [(-20, -130), (-10, -72), (0, 0), (10, 72), (20, 130)]),
        .init(parameter: .micGain, x: 304, y: 262, r: 64, scale: [(0, -135), (50, 135)]),
        .init(parameter: .hpf, x: 492, y: 262, r: 64, scale: [(0, -125), (20, -37), (50, 0), (200, 45), (350, 125)], outDetent: true),
        // LPF: fully left is OUT (the filter open), right beside it 22 kHz; turning clockwise
        // sweeps the cutoff down to 3 kHz fully right (Tyrone, 2026-11-10).
        .init(parameter: .lpf, x: 682, y: 262, r: 64, scale: [(0, -125), (22000, -100), (16000, -64), (12000, -32), (8000, 14), (5000, 67), (3000, 125)], outDetent: true),
        .init(parameter: .compThreshold, x: 112, y: 738, r: 58, scale: [(-20, -135), (-10, -75), (0, 0), (10, 75)]),
        .init(parameter: .compRatio, x: 304, y: 738, r: 58, scale: [(1, -100), (2, -62), (4, 0), (10, 58), (20, 100)]),
        .init(parameter: .compRelease, x: 496, y: 738, r: 58, scale: [(0.1, -93), (0.5, -52), (1, 0), (2, 50), (4, 93)]),
        .init(parameter: .gateThreshold, x: 112, y: 978, r: 58, scale: [(-30, -135), (-20, -77), (-10, 0), (10, 77)]),
        .init(parameter: .gateRange, x: 304, y: 978, r: 58, scale: [(0, -95), (10, -56), (20, 0), (30, 56), (40, 95)]),
        .init(parameter: .gateRelease, x: 496, y: 978, r: 58, scale: [(0.1, -93), (0.2, -48), (0.5, 0), (1, 48), (4, 93)]),
        .init(parameter: .hfGain, x: 205, y: 1385, r: 46, scale: gain),
        .init(parameter: .hfFrequency, x: 395, y: 1385, r: 46, scale: [(1500, -120), (2500, 0), (4000, 38), (10000, 93), (16000, 120)]),
        .init(parameter: .hmfGain, x: 205, y: 1500, r: 46, scale: gain),
        .init(parameter: .hmfFrequency, x: 395, y: 1500, r: 46, scale: [(600, -90), (1000, -58), (1800, -22), (2500, 20), (4000, 58), (7000, 90)]),
        .init(parameter: .hmfQ, x: 585, y: 1500, r: 46, scale: q),
        .init(parameter: .lmfGain, x: 205, y: 1615, r: 46, scale: gain),
        .init(parameter: .lmfFrequency, x: 395, y: 1615, r: 46, scale: [(200, -135), (400, -90), (700, -50), (1000, 0), (1500, 50), (2500, 90)]),
        .init(parameter: .lmfQ, x: 585, y: 1615, r: 46, scale: q),
        .init(parameter: .lfGain, x: 205, y: 1730, r: 46, scale: gain),
        .init(parameter: .lfFrequency, x: 395, y: 1730, r: 46, scale: [(30, -90), (60, -55), (100, 0), (200, 50), (450, 90)]),
        .init(parameter: .width, x: 410, y: 2022, r: 50, scale: [(-1, 118), (0, 0), (1, -118)])
    ]

    static let buttons: [CEPanelButtonSpec] = [
        .init(parameter: .analog, x: 112, y: 452, w: 160, h: 70, label: "ANALOG"),
        .init(parameter: .pad, x: 304, y: 452, w: 160, h: 70, label: "−20 dB"),
        .init(parameter: .polarity, x: 492, y: 452, w: 160, h: 70, label: "Ø", look: .red),
        .init(parameter: .filterSplit, x: 682, y: 452, w: 160, h: 70, label: "SPLIT"),
        .init(parameter: .dynBypass, x: 548, y: 568, w: 120, h: 60, label: "BYP"),
        .init(parameter: .dynPostEQ, x: 690, y: 568, w: 140, h: 60, label: "CH.OUT"),
        .init(parameter: .compFast, x: 682, y: 738, w: 130, h: 64, label: "F.ATK"),
        .init(parameter: .gateFast, x: 682, y: 940, w: 130, h: 62, label: "F.ATK"),
        .init(parameter: .gateMode, x: 682, y: 1030, w: 130, h: 62, label: "GATE"),
        .init(parameter: .eqSolo, x: 588, y: 1168, w: 100, h: 50, label: "", icon: "speaker.wave.2.fill"),
        .init(parameter: .eqType, litValue: 0, x: 330, y: 1240, w: 175, h: 56, label: "BROWN 02"),
        .init(parameter: .eqType, litValue: 1, x: 530, y: 1240, w: 175, h: 56, label: "BLACK 242"),
        .init(parameter: .hfBell, x: 690, y: 1385, w: 120, h: 58, label: "BELL"),
        .init(parameter: .lfBell, x: 690, y: 1730, w: 120, h: 58, label: "BELL"),
        .init(parameter: .eqBypass, x: 360, y: 1825, w: 140, h: 56, label: "BYP"),
        .init(parameter: .eqSidechain, x: 540, y: 1825, w: 160, h: 56, label: "DYN SC"),
        .init(parameter: .meterInput, litValue: 1, x: 340, y: 2140, w: 128, h: 60, label: "IN"),
        .init(parameter: .meterInput, litValue: 0, x: 480, y: 2140, w: 128, h: 60, label: "OUT"),
        .init(parameter: .extraWide, x: 340, y: 2222, w: 128, h: 70, label: "EXTRA\nWIDE"),
        .init(parameter: .widthFilter, x: 480, y: 2222, w: 128, h: 70, label: "FILTER")
    ]

    static let amberLamp = Color(red: 1.0, green: 0.82, blue: 0.2)
    /// No separate lamps: on this panel every key lights itself.
    static let lamps: [CEPanelLampSpec] = []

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

    static let faderScale: [(Float, CGFloat)] = [(12, 1995), (6, 2037), (0, 2078), (-6, 2120), (-12, 2162), (-18, 2203), (-24, 2245), (-36, 2255), (-48, 2265)]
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
            if LitKnobCap.exists("knobcap_consolee_\(knob.parameter)") {
                // The cap from the art, under a fixed light: the sheen stays put as it turns.
                LitKnobCap(name: "knobcap_consolee_\(knob.parameter)", diameter: d, restAngle: 0, angle: angle)
            } else if let cap = CEPanelArt.crop(x: knob.x, y: knob.y, r: knob.r) {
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
        // Above OUT but under the lowest frequency, the pointer rests on that lowest mark,
        // where the engine plays it.
        if k.outDetent, let low = pts.first(where: { $0.0 > 0 }), value < low.0 { return low.1 }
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
    // Top → bottom, ten rows in the printed housing (y 1947 … 2176).
    static let ys: [CGFloat] = (0..<10).map { 1947 + CGFloat($0) * 25.5 }
    static let centre: CGFloat = 1947 + 4.5 * 25.5
    static let thresholds: [Float] = [0, -3, -6, -9, -12, -18, -24, -30, -40, -48]
    static let colors: [Color] = [Color(red: 1, green: 0.1, blue: 0.08), Color(red: 1, green: 0.45, blue: 0.08),
                                  Color(red: 1, green: 0.78, blue: 0.1), Color(red: 1, green: 0.85, blue: 0.12), Color(red: 0.95, green: 0.95, blue: 0.15)]
        + Array(repeating: Color(red: 0.35, green: 1.0, blue: 0.25), count: 5)

    var body: some View {
        ZStack {
            ForEach(0..<10, id: \.self) { i in
                let on = i == 0 ? (clip || level >= 0) : level >= Self.thresholds[i]
                CEPanelLamp(on: on, color: Self.colors[i], radius: 10.5)
                    .offset(y: Self.ys[i] - Self.centre)
            }
        }
        .frame(width: 26, height: 260)
        .allowsHitTesting(false)
    }
}

private struct CEPanelPeak: View {
    let value: Float
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 2).fill(Color(red: 0.06, green: 0.02, blue: 0.02))
            Text(value <= -60 ? "-∞" : String(format: "%.1f", value))
                .font(.system(size: 30, weight: .bold, design: .monospaced)).italic()
                .foregroundStyle(Color(red: 1.0, green: 0.15, blue: 0.1))
                .shadow(color: Color.red.opacity(0.8), radius: 3)
                .minimumScaleFactor(0.5).lineLimit(1)
        }
        .frame(width: 80, height: 40)
        .allowsHitTesting(false)
    }
}

// MARK: Fader

private struct CEPanelFader: View {
    /// A two-finger trackpad / mouse scroll passing over never takes this drag (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    @ObservedObject var model: StripModel
    @State private var startY: CGFloat? = nil

    var body: some View {
        let y = CEPanelLayout.faderY(for: model.value(.outputGain))
        Group {
            if let cap = CEPanelArt.cap {
                Image(uiImage: cap).resizable().frame(width: 54, height: 104)
            } else {
                RoundedRectangle(cornerRadius: 3).fill(Color(white: 0.8)).frame(width: 54, height: 104)
            }
        }
        .shadow(color: .black.opacity(0.7), radius: 4, x: 3, y: 5)
        .contentShape(Rectangle().inset(by: -10))
        .gesture(DragGesture(minimumDistance: 1)
            .onChanged { g in
                guard pressGate.admit(g.startLocation) else { return }
                if startY == nil { startY = y; model.beginEditing() }
                // The gesture reports panel units (before the panel's scale), so the cap follows the finger.
                model.set(.outputGain, CEPanelLayout.faderDB(for: (startY ?? y) + g.translation.height))
            }
            .onEnded { pressStep in guard pressGate.end(pressStep.startLocation) else { return }; startY = nil; model.endEditing() })
        .onTapGesture(count: 2) { model.reset(.outputGain) }
        .position(x: 140, y: y)
        .accessibilityLabel("Output fader")
        .accessibilityValue(StripParameter.outputGain.spec.formatted(model.value(.outputGain)))
    }
}
