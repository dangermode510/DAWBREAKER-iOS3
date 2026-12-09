// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Combine
import SwiftUI

// MARK: - DOWNSHIFT's face (the plug-in window)
//
// The Spatial face (UI/SpatialFX.swift), top to bottom:
//
//   DOWNSHIFT · HALF-TIME                                                        [ POWER ]
//   ┌ Speed: the speed as it runs, 50 %, −12 semitones ┐  ┌ Original: what came into the loop ┐
//   │                                                   │  ├ Slowed: what plays, the playhead   ┤
//   └ the gear gate: 1.5× / 2× / 4×                     ┘  └ Band: what gets slowed             ┘
//   LOOP  GEAR  FADE IN  FADE OUT | SMOOTH  PERC | SUSTAIN | SWELL | FX | BAND ─[▮==▮]─ SOLO | MIX
//
// Every knob is a virtual knob (VirtualKnob + KnobTurn); the band's two handles drag along a
// log frequency scale. One knob turn or drag is one undo step. The POWER key's ring shows how
// far the effect is faded in. Nothing sits over anything else: the playhead is drawn inside
// the display's Canvas and the fade ring inside the POWER key.

/// What the audio is doing, polled 30 times a second. Only the loop display and the POWER
/// ring watch it; the automated values (which change rarely) are their own box.
final class DownshiftLive: ObservableObject {
    @Published private(set) var phase: Float = 0
    @Published private(set) var amount: Float = 0
    @Published private(set) var input: [Float] = Array(repeating: 0, count: DownshiftLiveView.bins)
    @Published private(set) var output: [Float] = Array(repeating: 0, count: DownshiftLiveView.bins)

    func take(_ v: DownshiftLiveView) {
        if v.loopPhase != phase { phase = v.loopPhase }
        if v.amount != amount { amount = v.amount }
        if v.input != input { input = v.input }
        if v.output != output { output = v.output }
    }
}

/// Automated values the audio runs with (NaN = none), so automated controls move on the face.
final class DownshiftAutomated: ObservableObject {
    @Published private(set) var values: [Double] = []
    private var key: [Double?] = []

    func take(_ v: [Double]) {
        let k = v.map { $0.isNaN ? nil : $0 }
        guard k != key else { return }
        key = k
        values = k.allSatisfy { $0 == nil } ? [] : v
    }
}

struct DownshiftFace: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var model: DownshiftModel
    let mailbox: DownshiftMailbox
    @StateObject private var live = DownshiftLive()
    @StateObject private var automated = DownshiftAutomated()
    @StateObject private var speed = DSSpeedTrace()
    private let tick = Timer.publish(every: 1.0 / 30.0, on: .main, in: .common).autoconnect()

    init(model: DownshiftModel, mailbox: DownshiftMailbox) {
        self.model = model
        self.mailbox = mailbox
    }

    var body: some View {
        // The patch as it plays: the face's settings with automated values over them.
        let p = DownshiftParam.applying(automated.values, to: model.patch)
        ScrollView(.vertical) {
            VStack(spacing: 10) {
                DSHeader(model: model, live: live, patch: p)
                    .stockHybridPlate(paletteWatch.panel, corner: 10)
                HStack(spacing: 10) {
                    VStack(spacing: 10) {
                        SpatialFXWell(title: "Speed") { DSSpeed(live: live, speed: speed, patch: p) }
                        DownshiftGearGate(gear: p.gear, readout: false) { i in model.set("GEAR") { $0.gear = i } }
                            .frame(height: 190)
                    }
                    .frame(width: 330)
                    VStack(spacing: 10) {
                        SpatialFXWell(title: "Original") { DSLoopDisplay(live: live, patch: p, slowed: false) }
                        SpatialFXWell(title: "Slowed") { DSLoopDisplay(live: live, patch: p, slowed: true) }
                        SpatialFXWell(title: "Band") { DSBandPicture(patch: p) }
                    }
                }
                .frame(height: 430)
                DSControls(model: model, patch: p)
            }
            .padding(14)
        }
        .stillWhileKnobsTurn()
        .background(StockHybridBackdrop(accent: SpatialFXTint.copper.color))
        .environment(\.pluginFace, false)
        .environment(\.spatialFX, true)
        .environment(\.colorScheme, .dark)
        .environmentObject(model)
        .onDisappear { model.endGesture() }
        .onReceive(tick) { _ in
            let v = mailbox.read()
            live.take(v)
            automated.take(v.automated)
            let p = DownshiftParam.applying(automated.values, to: model.patch)
            speed.take(1 - Double(min(max(v.amount, 0), 1)) * (1 - DownshiftMath.rate(p.gear)))
        }
    }
}

// MARK: - Header: name, GEAR, POWER

private struct DSHeader: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var model: DownshiftModel
    let live: DownshiftLive
    let patch: DownshiftPatch

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text("DOWNSHIFT").font(.system(size: 20, weight: .heavy, design: .rounded)).kerning(3)
                    .foregroundStyle(Hardware.Face.textPrimary)
                Text("HALF-TIME · \(DownshiftMath.gears[patch.gear].name) · \(DownshiftMath.loops[patch.loop].name)")
                    .font(.system(size: 9, weight: .bold)).kerning(1).foregroundStyle(Hardware.Face.textSecondary)
            }
            Spacer(minLength: 8)
            DSPowerKey(model: model, live: live, on: patch.power)
        }
    }
}

/// POWER: lit when on; its ring fills as the effect fades in and empties as it fades out.
private struct DSPowerKey: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var model: DownshiftModel
    @ObservedObject var live: DownshiftLive
    let on: Bool

    var body: some View {
        Button { model.set("POWER") { $0.power.toggle() } } label: {
            ZStack {
                Circle().fill(on ? SpatialFXTint.copper.color : Hardware.Face.control)
                Circle().stroke(Hardware.Face.well, lineWidth: 4).padding(2)
                Circle().trim(from: 0, to: CGFloat(min(max(live.amount, 0), 1)))
                    .stroke(on ? SpatialFX.onAccent : SpatialFXTint.copper.color, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(2)
                Image(systemName: "power").font(.system(size: 22, weight: .bold))
                    .foregroundStyle(on ? SpatialFX.onAccent : Hardware.Face.textPrimary)
            }
            .frame(width: 58, height: 58)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Power")
        .accessibilityValue(on ? "On" : "Off")
    }
}

// MARK: - The loop display

/// The current loop, left to right: what came into the band (thin bars) and what plays
/// slowed (filled bars), and the loop's playhead. Dimmed while the effect is faded out.
private struct DSLoopDisplay: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var live: DownshiftLive
    let patch: DownshiftPatch
    /// The slowed lane (filled bars, the playhead); else what came in.
    let slowed: Bool

    var body: some View {
        let accent = SpatialFXTint.copper.color, dim = Hardware.Face.textSecondary, band = Hardware.ledGreen
        let amount = Double(min(max(live.amount, 0), 1))
        VStack(spacing: 4) {
            Canvas { ctx, size in
                let n = DownshiftLiveView.bins
                let w = size.width / CGFloat(n), mid = size.height / 2, h = size.height / 2 - 8
                // The part of each loop that gets played (slowed), tinted behind the bars (LOOP ALL: all of it).
                let used = DownshiftMath.isAll(patch.loop) ? 1 : CGFloat(DownshiftMath.rate(patch.gear))
                ctx.fill(Path(CGRect(x: 0, y: 4, width: size.width * used, height: size.height - 8)), with: .color(band.opacity(0.08)))
                for i in 0..<n {
                    let x = CGFloat(i) * w
                    if slowed {
                        let o = CGFloat(min(live.output[i], 1)) * h
                        ctx.fill(Path(CGRect(x: x + 1, y: mid - o, width: max(w - 2, 1), height: max(o * 2, 1))),
                                 with: .color(accent.opacity(0.35 + 0.65 * amount)))
                    } else {
                        let inp = CGFloat(min(live.input[i], 1)) * h
                        ctx.fill(Path(CGRect(x: x + 1, y: mid - inp, width: max(w - 2, 1), height: max(inp * 2, 1))),
                                 with: .color(dim.opacity(0.55)))
                    }
                }
                // The loop's playhead.
                let px = CGFloat(min(max(live.phase, 0), 1)) * size.width
                ctx.fill(Path(CGRect(x: px - 1, y: 0, width: 2, height: size.height)), with: .color(Hardware.Face.textPrimary))
            }
            if slowed {
                // The legend sits under the display, not on it.
                HStack(spacing: 10) {
                    Text(DownshiftMath.loops[patch.loop].name + " loop").foregroundStyle(dim)
                    Spacer()
                    Text(String(format: "EFFECT %.0f %%", amount * 100)).foregroundStyle(dim)
                }
                .font(.system(size: 9, weight: .bold)).kerning(0.8)
                .frame(height: 12)
            }
        }
        .accessibilityElement()
        .accessibilityLabel(slowed ? "Slowed loop" : "Original loop")
    }
}

// MARK: - Speed and band pictures

/// The speed as the audio runs it (the gear, faded in and out), kept while it changes.
final class DSSpeedTrace: ObservableObject {
    static let length = 220
    @Published private(set) var values: [Double] = []

    func take(_ v: Double) {
        // Held steady: nothing to add, nothing redraws.
        if let last = values.last, abs(last - v) < 0.0005, values.count >= 2 { return }
        values.append(v)
        if values.count > DSSpeedTrace.length { values.removeFirst(values.count - DSSpeedTrace.length) }
    }
}

private struct DSSpeed: View {
    @ObservedObject var live: DownshiftLive
    @ObservedObject var speed: DSSpeedTrace
    let patch: DownshiftPatch

    var body: some View {
        let now = speed.values.last ?? DownshiftMath.rate(patch.gear)
        let accent = SpatialFXTint.copper.color
        let trace = speed.values
        ZStack(alignment: .topLeading) {
            Canvas { c, s in
                for k in 1..<4 {
                    let y = s.height * CGFloat(k) / 4
                    c.stroke(Path { $0.move(to: CGPoint(x: 0, y: y)); $0.addLine(to: CGPoint(x: s.width, y: y)) },
                             with: .color(SpatialFX.grid), lineWidth: 1)
                }
                guard trace.count > 1 else { return }
                var line = Path()
                for (i, v) in trace.enumerated() {
                    let x = s.width - CGFloat(trace.count - 1 - i) / CGFloat(DSSpeedTrace.length) * s.width
                    let pt = CGPoint(x: x, y: s.height - CGFloat(v) * s.height * 0.85)
                    if i == 0 { line.move(to: pt) } else { line.addLine(to: pt) }
                }
                var body = line
                body.addLine(to: CGPoint(x: s.width, y: s.height))
                body.addLine(to: CGPoint(x: s.width - CGFloat(trace.count - 1) / CGFloat(DSSpeedTrace.length) * s.width, y: s.height))
                body.closeSubpath()
                c.fill(body, with: .color(accent.opacity(0.15)))
                c.stroke(line, with: .color(accent), lineWidth: 2)
            }
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(Int((now * 100).rounded()))%").font(.system(size: 34, weight: .bold)).monospacedDigit()
                        .foregroundStyle(SpatialFX.ink)
                    Text("speed").font(.system(size: 12, weight: .semibold)).foregroundStyle(SpatialFX.dim)
                }
                Spacer()
                Text(String(format: "%.0f semitones", 12 * log2(max(now, 0.01))).replacingOccurrences(of: "-", with: "−"))
                    .font(.system(size: 13, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(SpatialFXTint.ice.color)
            }
            .padding(.horizontal, 6)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Speed")
        .accessibilityValue("\(Int((now * 100).rounded())) percent")
    }
}

/// What gets slowed: the band between BAND's two handles on a 20 Hz to 20 kHz scale.
private struct DSBandPicture: View {
    let patch: DownshiftPatch

    var body: some View {
        let lo = log(DownshiftMath.bandMin), hi = log(DownshiftMath.bandMax)
        let low = patch.bandLow, high = patch.bandHigh
        Canvas { c, s in
            func x(_ f: Double) -> CGFloat { CGFloat((log(f) - lo) / (hi - lo)) * s.width }
            let foot = s.height - 14
            for (f, name) in [(100.0, "100"), (1000.0, "1k"), (10_000.0, "10k")] {
                c.stroke(Path { $0.move(to: CGPoint(x: x(f), y: 0)); $0.addLine(to: CGPoint(x: x(f), y: foot)) },
                         with: .color(SpatialFX.grid), lineWidth: 1)
                SpatialFXDraw.label(c, name, x(f), s.height - 6, .center, size: 9)
            }
            // The band's response: flat inside, falling 12 dB per octave past each handle.
            var curve = Path()
            for k in 0...160 {
                let f = exp(lo + Double(k) / 160 * (hi - lo))
                var d = 0.0
                if f < low { d -= 12 * log2(low / f) }
                if f > high { d -= 12 * log2(f / high) }
                let pt = CGPoint(x: CGFloat(k) / 160 * s.width, y: 8 + CGFloat(min(-d, 36) / 36) * (foot - 8))
                if k == 0 { curve.move(to: pt) } else { curve.addLine(to: pt) }
            }
            var fill = curve
            fill.addLine(to: CGPoint(x: s.width, y: foot))
            fill.addLine(to: CGPoint(x: 0, y: foot))
            fill.closeSubpath()
            c.fill(fill, with: .color(SpatialFXTint.copper.color.opacity(0.18)))
            c.stroke(curve, with: .color(SpatialFXTint.copper.color), lineWidth: 2)
            SpatialFXDraw.label(c, DownshiftMath.lowText(low) + " – " + DownshiftMath.highText(high), s.width - 4, 10, .trailing,
                                size: 11, color: SpatialFX.ink, weight: .semibold)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Band")
        .accessibilityValue(DownshiftMath.lowText(low) + " to " + DownshiftMath.highText(high))
    }
}

// MARK: - Fades, SMOOTH, BAND, MIX

private struct DSControls: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var model: DownshiftModel
    let patch: DownshiftPatch

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            DSStepKnob(label: "LOOP", names: DownshiftMath.loops.map(\.name), index: patch.loop) { i in
                model.set("LOOP") { $0.loop = i }
            }
            DSStepKnob(label: "GEAR", names: DownshiftMath.gears.map(\.name), index: patch.gear) { i in
                model.set("GEAR") { $0.gear = i }
            }
            DSDivider()
            DSStepKnob(label: "FADE IN", names: DownshiftMath.fades.map(\.name), index: patch.fadeIn) { i in
                model.set("FADE IN") { $0.fadeIn = i }
            }
            DSStepKnob(label: "FADE OUT", names: DownshiftMath.fades.map(\.name), index: patch.fadeOut) { i in
                model.set("FADE OUT") { $0.fadeOut = i }
            }
            DSDivider()
            VStack(spacing: 6) {
                DSKnob(label: "SMOOTH", value: patch.smoothMs, range: DownshiftMath.smoothMin...DownshiftMath.smoothMax, defaultValue: 10,
                       curve: 3, format: DownshiftMath.smoothText) { v in model.set("SMOOTH") { $0.smoothMs = v } }
                DSSegments(options: DownshiftSmoothMode.allCases.map(\.label), selected: patch.smoothMode.rawValue,
                           minWidth: 0, height: 26, fontSize: 9) { i in
                    model.set("MODE") { $0.smoothMode = DownshiftSmoothMode(rawValue: i) ?? .sustain }
                }
                .frame(width: 236)
            }
            DSDivider()
            VStack(spacing: 6) {
                HStack {
                    DSCaption("BAND")
                    Spacer()
                    DSKey(title: "SOLO", icon: "headphones", on: patch.bandSolo) { model.set("BAND SOLO") { $0.bandSolo.toggle() } }
                }
                DSBandSlider(model: model, low: patch.bandLow, high: patch.bandHigh)
                    .frame(height: 44)
                HStack {
                    Text("LOW \(DownshiftMath.lowText(patch.bandLow))")
                    Spacer()
                    Text("HIGH \(DownshiftMath.highText(patch.bandHigh))")
                }
                .font(.system(size: 9, weight: .bold, design: .monospaced)).foregroundStyle(Hardware.Face.textSecondary)
            }
            .frame(minWidth: 220, maxWidth: .infinity)
            DSDivider()
            DSKnob(label: "MIX", value: patch.mix, range: 0...100, defaultValue: 100, diameter: 48,
                   format: { String(format: "%.0f %%", $0) }) { v in model.set("MIX") { $0.mix = v } }
        }
        .padding(12)
        .stockHybridPlate(paletteWatch.panel, corner: 8)
    }
}

/// The band: two handles on a log scale from 20 Hz to 20 kHz; the green span between them is
/// what gets slowed. A handle at its end is OFF.
private struct DSBandSlider: View {
    /// A two-finger trackpad / mouse scroll passing over never takes this drag (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var model: DownshiftModel
    let low: Double
    let high: Double
    @State private var dragging: Int?

    private static let lo = log(DownshiftMath.bandMin), hi = log(DownshiftMath.bandMax)
    private func x(_ f: Double, _ w: CGFloat) -> CGFloat { CGFloat((log(f) - Self.lo) / (Self.hi - Self.lo)) * w }
    private func f(_ x: CGFloat, _ w: CGFloat) -> Double { exp(Self.lo + Double(min(max(x / max(w, 1), 0), 1)) * (Self.hi - Self.lo)) }

    var body: some View {
        GeometryReader { g in
            let inset: CGFloat = 12
            let w = g.size.width - inset * 2
            let xl = x(low, w) + inset, xh = x(high, w) + inset
            let trackY = g.size.height / 2
            ZStack(alignment: .topLeading) {
                Canvas { ctx, size in
                    ctx.fill(Path(roundedRect: CGRect(x: inset, y: trackY - 4, width: w, height: 8), cornerRadius: 4),
                             with: .color(Hardware.Face.well))
                    ctx.fill(Path(roundedRect: CGRect(x: xl, y: trackY - 4, width: max(xh - xl, 1), height: 8), cornerRadius: 4),
                             with: .color(Hardware.ledGreen))
                    // 100 Hz, 1 kHz, 10 kHz marks.
                    for mark in [100.0, 1000, 10_000] {
                        let mx = x(mark, w) + inset
                        ctx.fill(Path(CGRect(x: mx - 0.5, y: trackY + 7, width: 1, height: 5)), with: .color(Hardware.Face.textSecondary))
                    }
                    for (hx, i) in [(xl, 0), (xh, 1)] {
                        let r = CGRect(x: hx - 6, y: trackY - 13, width: 12, height: 26)
                        ctx.fill(Path(roundedRect: r, cornerRadius: 3), with: .color(dragging == i ? SpatialFXTint.copper.color : Hardware.Face.textPrimary))
                    }
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in
                    guard pressGate.admit(v.startLocation) else { return }
                    if dragging == nil {
                        // The nearer handle; on a tie (both at one place) the side you drag toward.
                        let dl = abs(v.startLocation.x - xl), dh = abs(v.startLocation.x - xh)
                        dragging = dl < dh ? 0 : dh < dl ? 1 : (v.location.x < v.startLocation.x ? 0 : 1)
                        model.beginGesture()
                    }
                    let freq = f(v.location.x - inset, w)
                    if dragging == 0 { model.set("BAND LOW") { $0.bandLow = min(freq, $0.bandHigh / DownshiftMath.bandGap) } }
                    else { model.set("BAND HIGH") { $0.bandHigh = max(freq, $0.bandLow * DownshiftMath.bandGap) } }
                }
                .onEnded { pressStep in guard pressGate.end(pressStep.startLocation) else { return }; dragging = nil; model.endGesture() })
            .accessibilityElement()
            .accessibilityLabel("Band")
            .accessibilityValue("\(DownshiftMath.lowText(low)) to \(DownshiftMath.highText(high))")
        }
    }
}

// MARK: - Small controls

private struct DSCaption: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.system(size: 9, weight: .bold)).kerning(1).foregroundStyle(Hardware.Face.textSecondary)
    }
}

private struct DSDivider: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    var body: some View { Rectangle().fill(Hardware.Face.divider).frame(width: 1, height: 84) }
}

/// A row of keys, one lit.
private struct DSSegments: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let options: [String]
    let selected: Int
    var minWidth: CGFloat = 0
    var height: CGFloat = 30
    var fontSize: CGFloat = 11
    var fill = false
    let onSelect: (Int) -> Void

    var body: some View {
        HStack(spacing: 4) {
            ForEach(options.indices, id: \.self) { i in
                let on = i == selected
                Button { onSelect(i) } label: {
                    Text(options[i]).font(.system(size: fontSize, weight: .bold)).lineLimit(1).minimumScaleFactor(0.7)
                        .foregroundStyle(on ? SpatialFX.onAccent : Hardware.Face.textPrimary)
                        .padding(.horizontal, 6)
                        .frame(minWidth: minWidth, maxWidth: fill ? .infinity : nil, minHeight: height)
                        .background(RoundedRectangle(cornerRadius: 5).fill(on ? SpatialFXTint.copper.color : Hardware.Face.control))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

private struct DSKey: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let title: String
    let icon: String
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 11, weight: .bold))
                Text(title).font(.system(size: 10, weight: .bold))
            }
            .foregroundStyle(on ? SpatialFX.onAccent : Hardware.Face.textPrimary)
            .padding(.horizontal, 8)
            .frame(minHeight: 26)
            .background(RoundedRectangle(cornerRadius: 5).fill(on ? SpatialFXTint.copper.color : Hardware.Face.control))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A virtual knob over one value. `curve` > 1 gives the low end more travel (SMOOTH's ms).
private struct DSKnob: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject private var model: DownshiftModel
    let label: String
    let value: Double
    let range: ClosedRange<Double>
    let defaultValue: Double
    var curve: Double = 1
    var diameter: CGFloat = 40
    let format: (Double) -> String
    let set: (Double) -> Void

    private func norm(_ v: Double) -> Double {
        let t = (min(max(v, range.lowerBound), range.upperBound) - range.lowerBound) / (range.upperBound - range.lowerBound)
        return pow(t, 1 / curve)
    }
    private func denorm(_ n: Double) -> Double { range.lowerBound + pow(min(max(n, 0), 1), curve) * (range.upperBound - range.lowerBound) }

    var body: some View {
        VirtualKnob(normalized: norm(value), onChange: { set(denorm($0)) },
                    label: label, valueText: format(value), name: label,
                    cap: Hardware.Face.control, fill: SpatialFXTint.copper.color, diameter: diameter,
                    defaultNormalized: norm(defaultValue),
                    onBegin: { model.beginGesture() }, onEnd: { model.endGesture() })
            .frame(minWidth: 64)
    }
}

/// A virtual knob that clicks through named steps (FADE IN / FADE OUT).
private struct DSStepKnob: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject private var model: DownshiftModel
    let label: String
    let names: [String]
    let index: Int
    let set: (Int) -> Void

    var body: some View {
        let last = Double(max(names.count - 1, 1))
        VirtualKnob(normalized: Double(index) / last, onChange: { set(Int(($0 * last).rounded())) },
                    label: label, valueText: names[min(max(index, 0), names.count - 1)], name: label,
                    cap: Hardware.Face.control, fill: SpatialFXTint.copper.color, diameter: 40,
                    ticks: VirtualKnobStyle.tickCount(steps: names.count),
                    defaultNormalized: 0,
                    onBegin: { model.beginGesture() }, onEnd: { model.endGesture() })
            .frame(minWidth: 64)
    }
}
