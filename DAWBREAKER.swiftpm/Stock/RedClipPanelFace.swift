// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - Red Clip's DAWBREAKER 500-series faceplate
//
// DAWBREAKER's own face for the built-in Red Clip (the Red Clip app and its AUv3 keep theirs).
// The panel art is fxface_redclip (793 × 1983). Every control drives Red Clip's own parameter
// store (RCParamStore), so presets, A/B, undo, LINK and the project's saved state are exactly
// as before. Meters and the CLIP readout come from Red Clip's MeterReader; the screen is Red
// Clip's own live waveform screen. DRIVE has no knob here and keeps its value (user's call);
// CEILING spans Red Clip's full −36 … 0 dB (user's call). Coordinates are the art's pixels.

struct RedClipPanelFace: View {
    @ObservedObject var face: FaceModel
    @ObservedObject var params: RCParamStore
    private let sync = Timer.publish(every: 0.1, on: .main, in: .common).autoconnect()

    static let size = CGSize(width: 793, height: 1983)
    /// How much bigger than "whole panel fits the height" the panel is drawn (user: "much
    /// bigger" text and knobs). The panel fills the width it is given and scrolls up/down.
    static let zoom: CGFloat = 2.2
    /// The zoom this copy is drawn at: the plug-in window uses `zoom`, the FX rack 1 (the
    /// whole panel scaled to fit its bay, same size as every other unit).
    var panelZoom: CGFloat = RedClipPanelFace.zoom

    var body: some View {
        GeometryReader { geo in
            let s = PanelZoom.scale(panel: Self.size, in: geo.size, zoom: panelZoom)
            ScrollView(.vertical, showsIndicators: true) {
                RCPanel(face: face, params: params)
                    .frame(width: Self.size.width, height: Self.size.height)
                    .scaleEffect(s, anchor: .topLeading)
                    .frame(width: Self.size.width * s, height: Self.size.height * s, alignment: .topLeading)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        // Values the host or a preset wrote straight into shared memory show on the face.
        .onReceive(sync) { _ in params.syncFromShared() }
    }
}

private struct RCPanel: View {
    @ObservedObject var face: FaceModel
    @ObservedObject var params: RCParamStore

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let art = RCPanelArt.panel {
                Image(uiImage: art).resizable().frame(width: 793, height: 1983)
            } else {
                Color(red: 0.55, green: 0.05, blue: 0.05)
            }
            // Screen: Red Clip's own live waveform, in the glass.
            ZStack {
                Color.black
                PlateWaveScreen(shared: face.shared, ceilingDB: params[.ceilingDB], zoom: face.meterZoom,
                                bypassed: params[.bypass] > 0.5 || !face.isPowered, isPlugin: true,
                                onZoom: { face.stepMeterZoom() }, layers: face.waveLayers, onToggle: { face.toggleLayer($0) })
            }
            .frame(width: 458, height: 311)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .position(x: 397, y: 296.5)

            ForEach(RCPanelLayout.knobs.indices, id: \.self) { i in
                RCPanelKnob(params: params, knob: RCPanelLayout.knobs[i])
            }
            ForEach(RCPanelLayout.readouts.indices, id: \.self) { i in
                let r = RCPanelLayout.readouts[i]
                RCPanelReadout(text: r.text(params)).frame(width: r.w, height: r.h).position(x: r.x, y: r.y)
            }
            ForEach(RCPanelLayout.buttons.indices, id: \.self) { i in
                RCPanelButton(params: params, button: RCPanelLayout.buttons[i])
            }
            // Meters and CLIP readout, from Red Clip's own meter reader (24 dB/s fall, hold).
            RestingTimeline(minimumInterval: 1.0 / 30, moving: { face.meters.update(Date()); return !face.meters.isResting }) { date in
                let _ = face.meters.update(date)
                let m = face.meters
                ZStack(alignment: .topLeading) {
                    RCPanelLadder(level: m.inL).position(x: 53, y: 322)
                    RCPanelLadder(level: m.inR).position(x: 93, y: 322)
                    RCPanelLadder(level: m.outL).position(x: 667, y: 322)
                    RCPanelLadder(level: m.outR).position(x: 707, y: 322)
                    RCPanelClipReadout(db: m.reduction, lit: m.clipLit).position(x: 395, y: 505)
                }
                .frame(width: 793, height: 1983, alignment: .topLeading)
            }
            .allowsHitTesting(false)
        }
        .frame(width: 793, height: 1983, alignment: .topLeading)
    }
}

// MARK: Art

enum RCPanelArt {
    static let panel: UIImage? = ApprovedFaces.image("fxface_redclip")
    private static var crops: [String: UIImage] = [:]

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

struct RCPanelKnobSpec {
    enum Target { case param(Param), wet, dry }
    let target: Target
    let x: CGFloat, y: CGFloat, r: CGFloat
    let lo: Float, hi: Float
    /// The pointer's angle as printed in the art (degrees, 0 = up, clockwise).
    let printed: Double
    let name: String
}

struct RCPanelButtonSpec {
    enum Look { case plain, redText, bypass }
    let param: Param
    /// Lit when the parameter equals this value; `toggle` keys flip 0 / 1.
    let value: Float
    var toggle = false
    let x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat
    let label: String
    var icon: String? = nil
    var look: Look = .plain
}

struct RCPanelReadoutSpec {
    let x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat
    let text: @MainActor (RCParamStore) -> String
}

enum RCPanelLayout {
    /// Every knob sweeps ±135° (measured from the printed scales and pointers).
    static let sweep = 135.0

    static let knobs: [RCPanelKnobSpec] = [
        .init(target: .param(.inputDB), x: 148, y: 706, r: 70, lo: -12, hi: 12, printed: 30, name: "Input"),
        .init(target: .param(.ceilingDB), x: 397, y: 708, r: 70, lo: -36, hi: 0, printed: 146, name: "Ceiling"),
        .init(target: .param(.outputDB), x: 646, y: 706, r: 70, lo: -12, hi: 12, printed: 0, name: "Output"),
        .init(target: .wet, x: 281, y: 991, r: 55, lo: 0, hi: 100, printed: 138, name: "Wet"),
        .init(target: .dry, x: 510, y: 992, r: 55, lo: 0, hi: 100, printed: -133, name: "Dry"),
        .init(target: .param(.gold), x: 155, y: 1283, r: 50, lo: 0, hi: 100, printed: -129, name: "Red"),
        .init(target: .param(.alchemy), x: 398, y: 1285, r: 50, lo: 0, hi: 100, printed: -132, name: "Fire"),
        .init(target: .param(.broil), x: 641, y: 1283, r: 50, lo: 0, hi: 100, printed: -135, name: "Broil")
    ]

    static let buttons: [RCPanelButtonSpec] = [
        .init(param: .mixUnlink, value: 0, x: 296, y: 1133, w: 180, h: 50, label: "LINKED"),
        .init(param: .mixUnlink, value: 1, x: 496, y: 1133, w: 180, h: 50, label: "UNLINKED"),
        .init(param: .goldMode, value: 0, x: 135, y: 1395, w: 130, h: 40, label: "MODERN"),
        .init(param: .goldMode, value: 1, x: 273, y: 1395, w: 130, h: 40, label: "CLASSIC"),
        .init(param: .unity, value: 1, toggle: true, x: 203, y: 1446, w: 260, h: 40, label: "UNITY GAIN"),
        .init(param: .boxTone, value: 0, x: 133, y: 1553, w: 125, h: 44, label: "FLAT"),
        .init(param: .boxTone, value: 1, x: 267, y: 1553, w: 125, h: 44, label: "MODERN"),
        .init(param: .boxTone, value: 2, x: 400, y: 1553, w: 125, h: 44, label: "CLASSIC"),
        .init(param: .delta, value: 1, toggle: true, x: 634, y: 1553, w: 180, h: 48, label: "DELTA", icon: "triangle", look: .redText),
        .init(param: .clipMode, value: 0, x: 228, y: 1653, w: 160, h: 44, label: "HARD"),
        .init(param: .clipMode, value: 1, x: 397, y: 1653, w: 160, h: 44, label: "CLASSIC"),
        .init(param: .clipMode, value: 2, x: 566, y: 1653, w: 160, h: 44, label: "MODERN"),
        .init(param: .oversampling, value: 0, x: 238, y: 1754, w: 155, h: 44, label: "1X"),
        .init(param: .oversampling, value: 1, x: 396, y: 1754, w: 145, h: 44, label: "2X"),
        .init(param: .oversampling, value: 2, x: 554, y: 1754, w: 155, h: 44, label: "4X"),
        .init(param: .link, value: 1, toggle: true, x: 172, y: 1840, w: 210, h: 60, label: "LINK", icon: "link", look: .redText),
        .init(param: .bypass, value: 1, toggle: true, x: 618, y: 1840, w: 210, h: 60, label: "BYPASS", look: .bypass)
    ]

    private static func db(_ v: Float, signed: Bool = true) -> String {
        signed ? String(format: "%+.1f dB", v).replacingOccurrences(of: "+0.0", with: "0.0").replacingOccurrences(of: "-0.0", with: "0.0")
               : String(format: "%.1f dB", v)
    }
    static let readouts: [RCPanelReadoutSpec] = [
        .init(x: 149, y: 834, w: 108, h: 34) { db($0[.inputDB]) },
        .init(x: 399, y: 834, w: 108, h: 34) { db($0[.ceilingDB], signed: false) },
        .init(x: 648, y: 834, w: 108, h: 34) { db($0[.outputDB]) },
        .init(x: 284, y: 1081, w: 92, h: 28) { String(format: "%.0f %%", $0.mixerBinding(wet: true).wrappedValue) },
        .init(x: 513, y: 1081, w: 92, h: 28) { String(format: "%.0f %%", $0.mixerBinding(wet: false).wrappedValue) }
    ]

    // Knob value ↔ angle (linear over the sweep).
    static func angle(_ v: Float, _ k: RCPanelKnobSpec) -> Double {
        let t = Double((min(max(v, k.lo), k.hi) - k.lo) / (k.hi - k.lo))
        return -sweep + 2 * sweep * t
    }
    static func value(_ a: Double, _ k: RCPanelKnobSpec) -> Float {
        let t = (min(max(a, -sweep), sweep) + sweep) / (2 * sweep)
        return k.lo + (k.hi - k.lo) * Float(t)
    }

    /// LED ladders: Red Clip's own scale (0, −6, −12, −24, −36, −60 dB evenly spaced, printed
    /// beside the columns from y 180 to 471).
    static let ladderMarks: [(Float, CGFloat)] = [(0, 180), (-6, 237), (-12, 295), (-24, 353), (-36, 411), (-60, 471)]
    static func ladderY(for db: Float) -> CGFloat {
        let m = ladderMarks
        if db >= m[0].0 { return m[0].1 }
        for i in 1..<m.count where db >= m[i].0 {
            let t = CGFloat((db - m[i - 1].0) / (m[i].0 - m[i - 1].0))
            return m[i - 1].1 + (m[i].1 - m[i - 1].1) * t
        }
        return m.last!.1
    }
    static func ladderDB(at y: CGFloat) -> Float {
        let m = ladderMarks
        if y <= m[0].1 { return m[0].0 }
        for i in 1..<m.count where y <= m[i].1 {
            let t = Float((y - m[i - 1].1) / (m[i].1 - m[i - 1].1))
            return m[i - 1].0 + (m[i].0 - m[i - 1].0) * t
        }
        return m.last!.0
    }
}

// MARK: Knob

private struct RCPanelKnob: View {
    @ObservedObject var params: RCParamStore
    let knob: RCPanelKnobSpec
    @State private var turning = false

    private var binding: Binding<Float> {
        switch knob.target {
        case .param(let p): return params.binding(p)
        case .wet: return params.mixerBinding(wet: true)
        case .dry: return params.mixerBinding(wet: false)
        }
    }
    private var defaultValue: Float {
        switch knob.target {
        case .param(let p): return p.defaultValue
        case .wet: return 100
        case .dry: return 0
        }
    }

    /// The knob, plus its value: a small tag under it, and a big one above it while it turns
    /// (user: every stock knob shows its value).
    var body: some View {
        let v = binding.wrappedValue
        let text: String = {
            switch knob.target {
            case .param(let p): return RedClipStock.text(p, v)
            case .wet: return String(format: "%.0f%% WET", v)
            case .dry: return String(format: "%.0f%% DRY", v)
            }
        }()
        Group {
            knobBody
            KnobValueTag(text: text, active: turning, fontSize: 26)
                .position(x: knob.x, y: turning ? knob.y - knob.r - 34 : knob.y + knob.r + 22)
        }
    }

    @ViewBuilder private var knobBody: some View {
        let v = binding.wrappedValue
        let angle = RCPanelLayout.angle(v, knob)
        let d = knob.r * 2
        Group {
            if let cap = RCPanelArt.crop(x: knob.x, y: knob.y, r: knob.r) {
                Image(uiImage: cap).resizable().frame(width: d, height: d).clipShape(Circle())
                    .rotationEffect(.degrees(angle - knob.printed))
            } else {
                Circle().fill(Color.black).frame(width: d, height: d)
            }
        }
        .contentShape(Circle().inset(by: -12))
        // A virtual knob on the printed 270° arc: click / touch and slide up / down, Shift for fine,
        // double-tap for the default (KnobTurn). ~245 points of drag cover the whole sweep.
        .knobTurn(value: (angle + RCPanelLayout.sweep) / (2 * RCPanelLayout.sweep),
                  travel: 2 * RCPanelLayout.sweep / 1.1, sweep: 2 * RCPanelLayout.sweep,
                  onBegin: { turning = true },
                  onChange: { binding.wrappedValue = RCPanelLayout.value(-RCPanelLayout.sweep + $0 * 2 * RCPanelLayout.sweep, knob) },
                  onEnd: { turning = false },
                  onDoubleTap: { binding.wrappedValue = defaultValue })
        .position(x: knob.x, y: knob.y)
        .accessibilityLabel(knob.name)
        .accessibilityValue(String(format: "%.1f", v))
    }
}

// MARK: Keys, readouts, meters

private struct RCPanelButton: View {
    @ObservedObject var params: RCParamStore
    let button: RCPanelButtonSpec

    static let litTop = Color(red: 1.0, green: 0.32, blue: 0.28), litBottom = Color(red: 0.86, green: 0.08, blue: 0.08)
    static let darkTop = Color(white: 0.16), darkBottom = Color(white: 0.07)
    static let red = Color(red: 1.0, green: 0.2, blue: 0.18)

    var body: some View {
        let lit = abs(params[button.param] - button.value) < 0.5
        let w = button.w - 8, h = button.h - 8
        let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
        let litFill = lit && button.look != .bypass
        ZStack {
            shape.fill(LinearGradient(colors: litFill ? [Self.litTop, Self.litBottom] : [Self.darkTop, Self.darkBottom], startPoint: .top, endPoint: .bottom))
            shape.strokeBorder(Color.black.opacity(0.6), lineWidth: 1)
            let ink: Color = litFill ? Color(red: 0.25, green: 0.0, blue: 0.0)
                : (button.look == .redText ? Self.red : Color(white: 0.88))
            HStack(spacing: 8) {
                if button.look == .bypass {
                    Circle().fill(lit ? Self.red : Color(white: 0.3))
                        .frame(width: h * 0.42, height: h * 0.42)
                        .shadow(color: lit ? Self.red : .clear, radius: 5)
                }
                if let icon = button.icon {
                    Image(systemName: icon).font(.system(size: h * 0.48, weight: .semibold))
                }
                Text(button.label).font(.system(size: h * (button.look == .plain ? 0.46 : 0.5), weight: .medium)).kerning(1.5)
                    .lineLimit(1).minimumScaleFactor(0.5)
            }
            .foregroundStyle(ink)
        }
        .frame(width: w, height: h)
        .shadow(color: litFill ? Self.red.opacity(0.5) : .clear, radius: 6)
        .contentShape(Rectangle().inset(by: -6))
        .onTapGesture {
            if button.toggle { params[button.param] = params[button.param] > 0.5 ? 0 : 1 }
            else { params[button.param] = button.value }
        }
        .position(x: button.x, y: button.y)
        .accessibilityLabel(button.label)
        .accessibilityAddTraits(lit ? [.isButton, .isSelected] : .isButton)
    }
}

private struct RCPanelReadout: View {
    let text: String
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 3).fill(Color(white: 0.05))
            Text(text).font(.system(size: 24, weight: .regular, design: .default)).monospacedDigit()
                .foregroundStyle(Color(white: 0.95)).minimumScaleFactor(0.5).lineLimit(1)
        }
        .allowsHitTesting(false)
    }
}

private struct RCPanelLadder: View {
    let level: Float              // linear peak
    static let top: CGFloat = 175, bottom: CGFloat = 470, pitch: CGFloat = 12.85

    var body: some View {
        let db = level > 0 ? 20 * log10(level) : -100
        let count = Int(((Self.bottom - Self.top) / Self.pitch).rounded()) + 1
        ZStack {
            RoundedRectangle(cornerRadius: 3).fill(Color(red: 0.08, green: 0.02, blue: 0.02))
            ForEach(0..<count, id: \.self) { i in
                let y = Self.top + CGFloat(i) * Self.pitch
                let threshold = RCPanelLayout.ladderDB(at: y)
                let on = db >= threshold
                let c: Color = threshold > -6 ? Color(red: 1, green: 0.12, blue: 0.1)
                    : threshold > -12 ? Color(red: 1, green: 0.35, blue: 0.08)
                    : threshold > -24 ? Color(red: 1, green: 0.62, blue: 0.1) : Color(red: 1, green: 0.82, blue: 0.15)
                RoundedRectangle(cornerRadius: 2)
                    .fill(on ? c : c.opacity(0.13))
                    .frame(width: 20, height: 8.5)
                    .shadow(color: on ? c.opacity(0.8) : .clear, radius: 3)
                    .offset(y: y - 322)
            }
        }
        .frame(width: 28, height: 306)
    }
}

private struct RCPanelClipReadout: View {
    let db: Float
    let lit: Bool
    var body: some View {
        let red = Color(red: 1.0, green: 0.2, blue: 0.18)
        ZStack {
            RoundedRectangle(cornerRadius: 4).fill(Color(white: 0.04))
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text("CLIP").font(.system(size: 22, weight: .medium)).kerning(2).foregroundStyle(red.opacity(0.85))
                Text(String(format: "%.1f", max(0, db))).font(.system(size: 42, weight: .medium)).monospacedDigit()
                    .foregroundStyle(red).shadow(color: red.opacity(lit ? 0.9 : 0.4), radius: lit ? 8 : 3)
                Text("dB").font(.system(size: 22, weight: .medium)).foregroundStyle(red.opacity(0.85))
            }
        }
        .frame(width: 282, height: 56)
    }
}
