// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Pictures drawn for single Spatial faces
//
// CONSOLE E's two screens (the hardware plate, and the Advanced pages), DOWNSHIFT's gear gate and
// FLANGER's turbine.

// MARK: CONSOLE E: Basic (the hardware plate) and Advanced

/// CONSOLE E opens on its hardware plate, unchanged. ADVANCED, in the empty panel under OVERLOAD,
/// turns to the Spatial pages (every control, live waveform, spectrum and stereo field, the
/// strip's meters); BASIC there turns back. The choice is kept while the plug-in is loaded.
struct ConsoleEFaces: View {
    let instance: KitInstance
    @State private var advanced: Bool

    private static let key = "consoleE.advanced"
    /// Where ADVANCED sits on the plate (plate pixels): the free panel under OVERLOAD.
    static let advancedKey = CGRect(x: 352, y: 1196, width: 212, height: 64)

    init(instance: KitInstance) {
        self.instance = instance
        _advanced = State(initialValue: instance.cache[ConsoleEFaces.key] as? Bool ?? false)
    }

    var body: some View {
        if advanced {
            InstrumentFaceRoot(instance: instance, accent: .consoleEChannel, design: ConsoleEFaceArt.size) {
                SpatialFXConsoleFace(instance: instance) { show(false) }
            }
        } else {
            InstrumentFaces.consoleEHardware(instance)
                .overlay { advancedKey }
        }
    }

    private func show(_ on: Bool) {
        instance.cache[ConsoleEFaces.key] = on
        advanced = on
    }

    /// Placed the way VintageFaceRoot places the plate: fitted and centred.
    private var advancedKey: some View {
        GeometryReader { g in
            let size = ConsoleEFaceArt.size
            let s = max(0.05, min(g.size.width / size.width, g.size.height / size.height))
            let ox = (g.size.width - size.width * s) / 2, oy = (g.size.height - size.height * s) / 2
            let r = ConsoleEFaces.advancedKey
            Button { show(true) } label: {
                ConsoleEAdvancedKeyArt(scale: s)
                    .frame(width: r.width * s, height: r.height * s)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .position(x: ox + r.midX * s, y: oy + r.midY * s)
            .accessibilityLabel("Advanced")
            .accessibilityHint("Shows every CONSOLE E control on three pages with live displays")
        }
    }
}

/// A black panel key like the plate's own, with its legend in the plate's cream print.
private struct ConsoleEAdvancedKeyArt: View {
    let scale: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 7 * scale, style: .continuous)
        ZStack {
            shape.fill(LinearGradient(colors: [StockHybrid.tone(0x3A3D42), StockHybrid.tone(0x1C1E21), StockHybrid.tone(0x111214)],
                                      startPoint: .top, endPoint: .bottom))
                .shadow(color: Color.black.opacity(0.7), radius: 3 * scale, x: 0, y: 2 * scale)
            shape.strokeBorder(LinearGradient(colors: [Color.white.opacity(0.35), Color.black.opacity(0.6)],
                                              startPoint: .top, endPoint: .bottom), lineWidth: max(1, 1.5 * scale))
            Text("ADVANCED")
                .font(.system(size: 21 * scale, weight: .bold))
                .kerning(2 * scale)
                .foregroundStyle(Color(red: 0.92, green: 0.89, blue: 0.80))
        }
    }
}

// MARK: DOWNSHIFT: the gear gate

/// A shifter gate: 1.5× at the top, 2× and 4× at the foot. Tap a gear, or drag the knob into
/// one; the knob springs into its slot. The speed and the pitch drop are printed beside it.
struct DownshiftGearGate: View {
    let gear: Int
    /// Print the speed and the pitch drop in the gate's corner (off where the face shows them).
    var readout = true
    let pick: (Int) -> Void
    @State private var drag: CGPoint?
    /// A two-finger trackpad scroll passing over never moves the gear (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()

    private static let accent = SpatialFXTint.copper.color

    private static func slots(_ s: CGSize) -> [CGPoint] {
        let top = s.height * 0.3, foot = s.height * 0.86, cx = s.width / 2, side = s.width * 0.28
        return [CGPoint(x: cx, y: top), CGPoint(x: cx - side, y: foot), CGPoint(x: cx + side, y: foot)]
    }

    var body: some View {
        GeometryReader { g in
            let s = g.size
            let slots = DownshiftGearGate.slots(s)
            let at = slots[min(max(gear, 0), 2)]
            let knob = drag ?? at
            let mid = (slots[0].y + slots[1].y) / 2
            let rate = DownshiftMath.gears[min(max(gear, 0), DownshiftMath.gears.count - 1)].rate
            ZStack(alignment: .topLeading) {
                Canvas { c, _ in
                    var gate = Path()
                    gate.move(to: CGPoint(x: slots[1].x, y: mid))
                    gate.addLine(to: CGPoint(x: slots[2].x, y: mid))
                    for p in slots {
                        gate.move(to: p)
                        gate.addLine(to: CGPoint(x: p.x, y: mid))
                    }
                    c.stroke(gate, with: .color(Color.white.opacity(0.22)), style: StrokeStyle(lineWidth: 27, lineCap: .round))
                    c.stroke(gate, with: .color(StockHybrid.tone(0x050608)), style: StrokeStyle(lineWidth: 24, lineCap: .round))
                    for (i, p) in slots.enumerated() {
                        let x = p.x + (i == 1 ? -40 : 40)
                        SpatialFXDraw.label(c, DownshiftMath.gears[i].name, x, p.y, .center, size: 19,
                                            color: i == gear ? DownshiftGearGate.accent : SpatialFX.dim, weight: .bold)
                    }
                }
                if readout {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(Int((rate * 100).rounded()))% speed")
                        Text(String(format: "%.0f semitones", 12 * log2(rate)).replacingOccurrences(of: "-", with: "−"))
                            .foregroundStyle(DownshiftGearGate.accent)
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(SpatialFX.ink)
                    .padding(10)
                }
                SpatialFXKnobArt(normalized: 0.5, origin: 0.5, diameter: 50, accent: DownshiftGearGate.accent, turning: drag != nil)
                    .position(knob)
                    .animation(drag == nil ? .spring(response: 0.32, dampingFraction: 0.72) : nil, value: knob)
            }
            .frame(width: s.width, height: s.height)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in
                    guard pressGate.admit(v.startLocation) else { return }
                    guard v.translation != .zero || drag != nil else { return }
                    drag = CGPoint(x: min(max(v.location.x, 0), s.width), y: min(max(v.location.y, 0), s.height))
                }
                .onEnded { v in
                    drag = nil
                    guard pressGate.end(v.startLocation) else { return }
                    let near = slots.indices.min { hypot(slots[$0].x - v.location.x, slots[$0].y - v.location.y) < hypot(slots[$1].x - v.location.x, slots[$1].y - v.location.y) } ?? gear
                    if near != gear { pick(near) }
                })
        }
        .padding(6)
        .stockHybridPlate(StockHybrid.tone(0x2A2E34), corner: 10)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Gear")
        .accessibilityValue(DownshiftMath.gears[min(max(gear, 0), 2)].name)
        .accessibilityAdjustableAction { d in
            switch d {
            case .increment: pick(min(gear + 1, 2))
            case .decrement: pick(max(gear - 1, 0))
            @unknown default: break
            }
        }
    }
}

// MARK: FLANGER: the turbine

/// A jet engine head-on: the blades turn at the sweep's rate, the comb's notches sweep through as
/// rings (how deep they are is the feedback), and the rim flares with the output. It moves while
/// there is sound and rests after it, like every live display.
struct FlangerTurbine: View {
    @EnvironmentObject private var feed: SpatialFXFeed
    @Environment(\.faceAccent) private var accent
    /// Sweep rate in Hz (the tempo's when synced).
    let rate: Double
    /// DEPTH 0 to 1, DELAY 0 to 1 along its knob, FEEDBACK −1 to 1.
    let depth: Double
    let delay: Double
    let feedback: Double

    var body: some View {
        let feed = self.feed, accent = self.accent
        let rate = self.rate, depth = self.depth, delay = self.delay, feedback = self.feedback
        SpatialFXWell(title: "Turbine") {
            SpatialFXLive(feed: feed) { c, s in
                FlangerTurbine.draw(c, s, feed, accent, rate: rate, depth: depth, delay: delay, feedback: feedback)
            }
        }
    }

    private static let blades = 22

    static func draw(_ c: GraphicsContext, _ s: CGSize, _ f: SpatialFXFeed, _ accent: Color,
                     rate: Double, depth: Double, delay: Double, feedback: Double) {
        let r = max(min(s.width, s.height) / 2 - 2, 10)
        let o = CGPoint(x: s.width / 2, y: s.height / 2)
        let now = CFAbsoluteTimeGetCurrent()
        let turn = (now * rate * 4).truncatingRemainder(dividingBy: 2 * Double.pi)
        let lfo = sin((now * rate).truncatingRemainder(dividingBy: 1) * 2 * Double.pi)
        func at(_ a: Double, _ k: CGFloat) -> CGPoint { CGPoint(x: o.x + CGFloat(cos(a)) * k, y: o.y + CGFloat(sin(a)) * k) }

        // Housing.
        c.fill(Path(ellipseIn: CGRect(x: o.x - r, y: o.y - r, width: r * 2, height: r * 2)),
               with: .radialGradient(Gradient(colors: [StockHybrid.tone(0x3A4048), StockHybrid.tone(0x1A1D21), StockHybrid.tone(0x08090B)]),
                                     center: o, startRadius: 0, endRadius: r))
        // Blades, each a curved vane shaded by where it faces.
        for i in 0..<blades {
            let a = Double(i) / Double(blades) * 2 * Double.pi + turn
            var p = Path()
            for q in 0...14 {
                let k = r * (0.16 + 0.78 * CGFloat(q) / 14), b = a + Double(q) * 0.05
                if q == 0 { p.move(to: at(b, k)) } else { p.addLine(to: at(b, k)) }
            }
            for q in stride(from: 14, through: 0, by: -1) {
                p.addLine(to: at(a + Double(q) * 0.05 + 0.17, r * (0.16 + 0.78 * CGFloat(q) / 14)))
            }
            p.closeSubpath()
            let light = 0.5 + 0.5 * sin(a * 2)
            c.fill(p, with: .color(Color(white: 0.2 + 0.55 * light).opacity(0.92)))
        }
        // The comb's notches as rings, sweeping with the delay.
        let spacing = (0.15 + delay) * (1 + lfo * 0.8 * depth)
        let deep = min(abs(feedback) * 0.9, 0.85)
        var ring = CGFloat(4)
        while ring < r * 0.94 {
            let v = 0.5 + 0.5 * cos(Double(ring) * spacing * 0.22)
            if v < 0.5 {
                c.stroke(Path(ellipseIn: CGRect(x: o.x - ring, y: o.y - ring, width: ring * 2, height: ring * 2)),
                         with: .color(Color.black.opacity((1 - v) * deep)), lineWidth: 3)
            }
            ring += 4
        }
        // Bezel, and the rim flaring with the output's last half second.
        c.stroke(Path(ellipseIn: CGRect(x: o.x - r * 0.97, y: o.y - r * 0.97, width: r * 1.94, height: r * 1.94)),
                 with: .color(Color.white.opacity(0.28)), lineWidth: 1.5)
        var flare = Path()
        for i in 0..<60 {
            let a = Double(i) / 60 * 2 * Double.pi - Double.pi / 2
            let e = CGFloat(min(f.outputPeak(i), 1))
            flare.move(to: at(a, r * 0.95))
            flare.addLine(to: at(a, r * (0.95 - 0.18 * e)))
        }
        c.stroke(flare, with: .color(accent), style: StrokeStyle(lineWidth: 4, lineCap: .round))
        // Hub with its spiral.
        let hub = r * 0.18
        c.fill(Path(ellipseIn: CGRect(x: o.x - hub, y: o.y - hub, width: hub * 2, height: hub * 2)),
               with: .radialGradient(Gradient(colors: [StockHybrid.tone(0xF0F1F2), StockHybrid.tone(0x5F646B)]),
                                     center: CGPoint(x: o.x - hub * 0.35, y: o.y - hub * 0.35), startRadius: 0, endRadius: hub * 1.3))
        var spiral = Path()
        for k in 0...50 {
            let u = Double(k) / 50, t = u * 3 * Double.pi + turn
            let pt = at(t, CGFloat(u) * hub * 0.9)
            if k == 0 { spiral.move(to: pt) } else { spiral.addLine(to: pt) }
        }
        c.stroke(spiral, with: .color(accent), style: StrokeStyle(lineWidth: 3, lineCap: .round))
    }
}
