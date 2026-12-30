// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - OPTICAL: the blue tube optical compressor's face
//
// The bare plate (Resources/VintageComp/vcomp_optical_plate.png, rendered from the Optical model with
// every moving part, the needle and the glass taken out; transparent outside the panel and through
// its rack slots) with each moving part a separate picture placed by UI/OpticalPartArt.swift.
//
// Knobs: each knob is the whole assembly (cap, skirt and pointer) rendered every 10 degrees, so the
// light and the highlights stay where the studio light puts them; the face shows the frame nearest
// the knob's angle and turns it the last few degrees about the pivot. Its contact shadow stays put.
// Every knob reads the printed scale: the angle of each printed mark was measured on the model, so the
// pointer lands on the number the sound is at. THRESHOLD's "off" is its own detent counter-clockwise
// of +20 dBu.
//
// Selector levers (METER, ATTACK/RELEASE SELECT, BUS SELECT), the IN lever and the power switch are
// rendered at each of their positions with their own shadows: a lever is dragged through its
// positions (double-tap for the default); IN and power flip with a tap. The red lamp is lit while the unit
// has power. The VU needle is a rendered blade turned about its pivot below the window, driven by the
// DSP's own meter movement (OpticalDSP, read at 60 Hz); the dial is lit while the unit has power and
// the glass lies over both. Every turning control uses Console E's weight (450 pt per sweep).

enum OpticalFace {
    @MainActor static func face(_ i: KitInstance) -> AnyView { AnyView(OpticalFaceRoot(instance: i)) }

    /// A knob's printed scale: (value, angle) marks in order of angle (degrees clockwise from up).
    /// Values may rise or fall along the sweep (THRESHOLD falls).
    struct Scale {
        let marks: [(Double, Double)]
        var log = false

        private func key(_ v: Double) -> Double { log ? Foundation.log(max(v, 1e-9)) : v }

        func angle(_ value: Double) -> Double {
            guard let first = marks.first, let last = marks.last else { return 0 }
            let v = key(value), rising = key(last.0) >= key(first.0)
            if rising ? v <= key(first.0) : v >= key(first.0) { return first.1 }
            for i in 1..<marks.count {
                let a = marks[i - 1], b = marks[i]
                let ka = key(a.0), kb = key(b.0)
                if rising ? v <= kb : v >= kb {
                    return a.1 + (b.1 - a.1) * (v - ka) / (kb - ka == 0 ? 1e-12 : kb - ka)
                }
            }
            return last.1
        }

        func value(_ angle: Double) -> Double {
            guard let first = marks.first, let last = marks.last else { return 0 }
            if angle <= first.1 { return first.0 }
            for i in 1..<marks.count where angle <= marks[i].1 {
                let a = marks[i - 1], b = marks[i]
                let t = (angle - a.1) / max(b.1 - a.1, 1e-12)
                let k = key(a.0) + (key(b.0) - key(a.0)) * t
                return log ? exp(k) : k
            }
            return last.0
        }

        var sweep: (Double, Double) { (marks.first?.1 ?? -135, marks.last?.1 ?? 135) }
    }

    struct Knob {
        let id: String
        let part: String
        let scale: Scale
        var detent: ((Double) -> Double)? = nil
    }

    /// Printed marks measured on the model's plate.
    static let knobs: [Knob] = [
        Knob(id: "optical.gain", part: "gain",
             scale: Scale(marks: [(-30, -122.42), (-10, -86.75), (0, -56.84), (10, 0.67), (20, 43.99), (30, 122.15)])),
        Knob(id: "optical.ratio", part: "ratio", scale: Scale(marks: [(2, -123.69), (10, 122.91)], log: true)),
        // OFF, then +20 dBu just clockwise of it; the plate prints 0 … −40 dBu in 10 dB steps.
        Knob(id: "optical.threshold", part: "threshold",
             scale: Scale(marks: [(Optical.thresholdOff, -116.83), (20, -110), (0, -86.31), (-10, -56.31),
                                  (-20, 0), (-30, 45.47), (-40, 120.74)]),
             detent: { v in v > 20.5 ? Optical.thresholdOff : min(v, 20) }),
        Knob(id: "optical.attack", part: "attack", scale: Scale(marks: [(0.5, -120.4), (300, 120.74)], log: true)),
        Knob(id: "optical.release", part: "release", scale: Scale(marks: [(50, -122.52), (10_000, 121.79)], log: true)),
    ]

    /// The three lever selectors: parameter and rendered part.
    static let levers: [(id: String, part: String)] = [
        ("optical.meter", "meter_select"), ("optical.timing", "timing_select"), ("optical.bus", "sidechain_bus"),
    ]

    static func box(_ name: String) -> CGRect { OpticalPartArt.boxes[name] ?? .zero }
    static func pivot(_ name: String) -> CGPoint { OpticalPartArt.pivots[name] ?? .zero }

    /// The knob frame (degrees) nearest an angle.
    static func frame(_ angle: Double) -> Int {
        let frames = OpticalPartArt.knobFrames
        guard let lo = frames.first, let hi = frames.last else { return 0 }
        return min(max(Int((angle / 10).rounded()) * 10, lo), hi)
    }

    static func frameName(_ part: String, _ f: Int) -> String {
        "vcomp_optical_\(part)_" + (f >= 0 ? "p" : "m") + String(format: "%03d", abs(f))
    }
}

// MARK: The face

private struct OpticalFaceRoot: View {
    @StateObject private var face: FaceState
    let instance: KitInstance

    init(instance: KitInstance) {
        _face = StateObject(wrappedValue: FaceState(instance))
        self.instance = instance
    }

    var body: some View {
        let size = OpticalPartArt.plateSize
        GeometryReader { g in
            let s = min(g.size.width / size.width, g.size.height / size.height)
            ZStack(alignment: .topLeading) {
                OpticalImage(name: "vcomp_optical_plate")
                    .frame(width: size.width, height: size.height)
                    .allowsHitTesting(false)
                OpticalMeterView(instance: instance)
                OpticalLampView()
                OpticalToggleView()
                OpticalPowerView()
                ForEach(OpticalFace.levers.indices, id: \.self) { i in
                    OpticalLeverView(id: OpticalFace.levers[i].id, part: OpticalFace.levers[i].part, scale: s)
                }
                ForEach(OpticalFace.knobs.indices, id: \.self) { k in
                    OpticalKnobView(knob: OpticalFace.knobs[k], scale: s)
                }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .scaleEffect(s, anchor: .topLeading)
            .frame(width: size.width * s, height: size.height * s, alignment: .topLeading)
            .frame(width: g.size.width, height: g.size.height)
        }
        .environmentObject(face)
        .onReceive(FaceRefresh.automation.frames) { face.pollAutomation() }
        .onDisappear { face.end() }
    }
}

/// A face picture at its box on the plate, decoded once (ApprovedFaces' cache).
private struct OpticalImage: View {
    @PaletteWatch() private var palette: ColorPalette
    let name: String
    var body: some View {
        if let ui = palette.crayon ? ApprovedFaces.illustratedImage(name) : ApprovedFaces.image(name) {
            Image(uiImage: ui).resizable().interpolation(.high)
        } else {
            Color.clear
        }
    }
}

/// A still picture placed at its own box (plate pixels).
private struct OpticalPlaced: View {
    let name: String
    var body: some View {
        let b = OpticalFace.box(name)
        OpticalImage(name: name)
            .frame(width: b.width, height: b.height)
            .position(x: b.midX, y: b.midY)
            .allowsHitTesting(false)
    }
}

/// The value readout shown above a control while it is touched or hovered.
private struct OpticalReadout: View {
    let text: String
    let scale: CGFloat
    var body: some View {
        let k = 0.55 / max(scale, 0.2)
        Text(text)
            .font(.system(size: 13 * k, weight: .bold)).monospacedDigit()
            .foregroundStyle(Color(white: 0.95))
            .padding(.horizontal, 8 * k).padding(.vertical, 3 * k)
            .background(Capsule().fill(Color.black.opacity(0.78)))
            .fixedSize()
            .allowsHitTesting(false)
            .transition(.opacity)
    }
}

private func opticalReadout(_ p: ParameterSpec, _ v: Double) -> String {
    ParameterDisplay.text(p, v, context: nil) ?? p.formatted(v, context: nil)
}

// MARK: Knobs

private struct OpticalKnobView: View {
    @EnvironmentObject private var face: FaceState
    @Environment(\.sessionHandle) private var handle
    let knob: OpticalFace.Knob
    let scale: CGFloat
    @State private var turning = false
    @State private var hovering = false

    var body: some View {
        let p = face.spec(knob.id)
        let value = face.value(knob.id)
        let angle = knob.scale.angle(value)
        let (a0, a1) = knob.scale.sweep
        let travel = (angle - a0) / max(a1 - a0, 1e-9)
        let f = OpticalFace.frame(angle)
        let name = OpticalFace.frameName(knob.part, f)
        let b = OpticalFace.box(name)
        let pv = OpticalFace.pivot("vcomp_optical_" + knob.part)
        let r = CGRect(x: pv.x - 66, y: pv.y - 66, width: 132, height: 132)
        let modulation = handle.session?.faceModulation(instance: face.instance.slotInstanceID, parameter: p.id)
        ZStack(alignment: .topLeading) {
            OpticalPlaced(name: "vcomp_optical_\(knob.part)_shadow")
            // The frame nearest the knob's angle, turned the remaining degrees about the pivot.
            OpticalImage(name: name)
                .frame(width: b.width, height: b.height)
                .rotationEffect(.degrees(angle - Double(f)),
                                anchor: UnitPoint(x: (pv.x - b.minX) / max(b.width, 1), y: (pv.y - b.minY) / max(b.height, 1)))
                .position(x: b.midX, y: b.midY)
                .allowsHitTesting(false)
            Circle().fill(Color.clear)
                .frame(width: r.width, height: r.height)
                .contentShape(Circle())
                .overlay { if let m = modulation { ModulationRing(session: m.session, channel: m.channel, target: m.target, diameter: r.width, tint: ColorPalette.face.accent) } }
                .modifier(KnobModulation(modulation: modulation))
                .knobTurn(value: travel, feel: .vintage, screenTravel: true,
                          onBegin: { turning = true; face.begin() },
                          onChange: { t in face.set(knob.id, target(t)) },
                          onEnd: { turning = false; face.end() },
                          onDoubleTap: { face.begin(); face.set(knob.id, p.defaultValue); face.end() })
                .knobHover($hovering)
                .overlay(alignment: .top) {
                    if turning || hovering {
                        OpticalReadout(text: opticalReadout(p, value), scale: scale).offset(y: -30 / max(scale, 0.2) * 0.55)
                    }
                }
                .position(x: r.midX, y: r.midY)
                .accessibilityElement()
                .accessibilityLabel(p.label)
                .accessibilityValue(opticalReadout(p, value))
                .accessibilityAdjustableAction { direction in
                    face.begin()
                    face.set(knob.id, target(min(max(travel + (direction == .increment ? 0.02 : -0.02), 0), 1)))
                    face.end()
                }
        }
    }

    /// The value for a travel 0 … 1 along the printed sweep.
    private func target(_ t: Double) -> Double {
        let (a0, a1) = knob.scale.sweep
        let v = knob.scale.value(a0 + (a1 - a0) * min(max(t, 0), 1))
        return knob.detent?(v) ?? v
    }
}

// MARK: Levers and switches

/// A three-position lever: drag through its positions (it clicks from one to the next), double-tap
/// for the default.
private struct OpticalLeverView: View {
    @EnvironmentObject private var face: FaceState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let id: String
    let part: String
    let scale: CGFloat
    @State private var turning = false
    @State private var hovering = false

    var body: some View {
        let p = face.spec(id)
        let names = p.stepNames
        let last = max(names.count - 1, 1)
        let i = min(max(face.index(id), 0), last)
        let pv = OpticalFace.pivot("vcomp_optical_" + part)
        let r = CGRect(x: pv.x - 60, y: pv.y - 72, width: 120, height: 144)
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                OpticalPlaced(name: "vcomp_optical_\(part)_\(i)_shadow")
                OpticalPlaced(name: "vcomp_optical_\(part)_\(i)")
            }
            .id(i)
            .transition(.opacity)
            Rectangle().fill(Color.clear)
                .frame(width: r.width, height: r.height)
                .contentShape(Rectangle())
                .knobTurn(value: Double(i) / Double(last),
                          onBegin: { turning = true; face.begin() },
                          onChange: { t in face.set(id, (min(max(t, 0), 1) * Double(last)).rounded()) },
                          onEnd: { turning = false; face.end() },
                          onDoubleTap: { face.begin(); face.set(id, p.defaultValue); face.end() })
                .knobHover($hovering)
                .overlay(alignment: .top) {
                    if turning || hovering {
                        OpticalReadout(text: names.isEmpty ? "" : names[i], scale: scale).offset(y: -26 / max(scale, 0.2) * 0.55)
                    }
                }
                .position(x: r.midX, y: r.midY)
                .accessibilityElement()
                .accessibilityLabel(p.label)
                .accessibilityValue(names.isEmpty ? "" : names[i])
                .accessibilityAdjustableAction { d in
                    face.begin(); face.set(id, Double(min(max(i + (d == .increment ? 1 : -1), 0), last))); face.end()
                }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.07), value: i)
    }
}

/// The IN lever: up is IN (compressing), down is OUT (hard bypass, click-free in the DSP).
private struct OpticalToggleView: View {
    @EnvironmentObject private var face: FaceState
    var body: some View {
        let on = face.on("optical.in")
        let state = on ? "in" : "out"
        let b = OpticalFace.box("vcomp_optical_in_in").union(OpticalFace.box("vcomp_optical_in_out"))
        let r = b.insetBy(dx: -18, dy: -14)
        ZStack(alignment: .topLeading) {
            OpticalPlaced(name: "vcomp_optical_in_\(state)_shadow")
            OpticalPlaced(name: "vcomp_optical_in_\(state)")
            Rectangle().fill(Color.clear)
                .frame(width: r.width, height: r.height)
                .contentShape(Rectangle())
                .onTapGesture { face.tap("optical.in", on ? 0 : 1) }
                .position(x: r.midX, y: r.midY)
                .accessibilityElement()
                .accessibilityLabel("In")
                .accessibilityValue(on ? "In" : "Out")
                .accessibilityAddTraits(.isButton)
        }
        .animation(.easeOut(duration: 0.05), value: on)
    }
}

/// The rotary power switch, OFF and ON.
private struct OpticalPowerView: View {
    @EnvironmentObject private var face: FaceState
    var body: some View {
        let on = face.on("optical.power")
        let state = on ? "on" : "off"
        let pv = OpticalFace.pivot("vcomp_optical_power")
        let r = CGRect(x: pv.x - 52, y: pv.y - 52, width: 104, height: 104)
        ZStack(alignment: .topLeading) {
            OpticalPlaced(name: "vcomp_optical_power_\(state)_shadow")
            OpticalPlaced(name: "vcomp_optical_power_\(state)")
            Circle().fill(Color.clear)
                .frame(width: r.width, height: r.height)
                .contentShape(Circle())
                .onTapGesture { face.tap("optical.power", on ? 0 : 1) }
                .position(x: r.midX, y: r.midY)
                .accessibilityElement()
                .accessibilityLabel("Power")
                .accessibilityValue(on ? "On" : "Off")
                .accessibilityAddTraits(.isButton)
        }
        .animation(.easeOut(duration: 0.06), value: on)
    }
}

/// The red pilot lamp: lit while the unit has power.
private struct OpticalLampView: View {
    @EnvironmentObject private var face: FaceState
    var body: some View {
        let on = face.on("optical.power")
        ZStack(alignment: .topLeading) {
            OpticalPlaced(name: "vcomp_optical_lamp_off")
            OpticalPlaced(name: "vcomp_optical_lamp_on").opacity(on ? 1 : 0)
        }
        .animation(.easeOut(duration: 0.12), value: on)
        .accessibilityHidden(true)
    }
}

// MARK: The VU meter

/// The dial (lit with power, dim without), the needle turned about its pivot below the window and seen
/// only through the window, its shadow on the card, and the glass over both. Redraws only itself.
private struct OpticalMeterView: View {
    @StateObject private var row: FaceMeterRow

    init(instance: KitInstance) {
        _row = StateObject(wrappedValue: FaceMeterRow(instance, 0..<(OpticalMeterSlot.power + 1), step: 0.05))
    }

    var body: some View {
        let v = row.values
        let angle = Double(v.indices.contains(OpticalMeterSlot.needle) ? v[OpticalMeterSlot.needle] : Optical.meterSweep.0)
        let lit = (v.indices.contains(OpticalMeterSlot.power) ? v[OpticalMeterSlot.power] : 1) >= 0.5
        let d = OpticalFace.box("vcomp_optical_vu_dial")
        let n = OpticalFace.box("vcomp_optical_vu_needle")
        let pv = OpticalFace.pivot("vcomp_optical_vu_needle")
        ZStack(alignment: .topLeading) {
            OpticalImage(name: lit ? "vcomp_optical_vu_dial" : "vcomp_optical_vu_dim")
                .frame(width: d.width, height: d.height)
            ZStack(alignment: .topLeading) {
                OpticalImage(name: "vcomp_optical_vu_needle")
                    .frame(width: n.width, height: n.height)
                    .rotationEffect(.degrees(angle),
                                    anchor: UnitPoint(x: (pv.x - n.minX) / max(n.width, 1), y: (pv.y - n.minY) / max(n.height, 1)))
                    .position(x: n.midX - d.minX, y: n.midY - d.minY)
            }
            .frame(width: d.width, height: d.height, alignment: .topLeading)
            // The needle stands a little off the card: its shadow falls down and right of it.
            .shadow(color: .black.opacity(0.3), radius: 1.2, x: 1.4, y: 2.2)
            // Seen only through the window: the lit card's own outline.
            .mask(OpticalImage(name: "vcomp_optical_vu_dial").frame(width: d.width, height: d.height))
            OpticalImage(name: "vcomp_optical_vu_glass")
                .frame(width: d.width, height: d.height)
        }
        .frame(width: d.width, height: d.height, alignment: .topLeading)
        .clipped()
        .position(x: d.midX, y: d.midY)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
