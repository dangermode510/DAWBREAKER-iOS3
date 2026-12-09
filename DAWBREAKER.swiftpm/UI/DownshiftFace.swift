// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Combine
import SwiftUI

// MARK: - DOWNSHIFT's face (the plug-in window)
//
// DAWBREAKER's own flat plug-in face (dark in every palette and Alternate tone via
// `.pluginFace()`), top to bottom:
//
//   DOWNSHIFT · HALF-TIME                  GEAR  1.5× | 2× | 4×                 [ POWER ]
//   LOOP  1/16 | 1/8T | 1/8 | 1/4 | 1/2 | 1 BAR | 2 BARS | 4 BARS | 8 BARS | ALL
//   ┌ the loop: what came in (thin) and what plays slowed (filled), the loop's playhead ┐
//   │ IN  █ SLOWED                                                       EFFECT 100 %
//   FADE IN   FADE OUT  |  SMOOTH  PERC | SUSTAIN | SWELL | FX  |  BAND ───[▮====▮]─── 🎧  |  MIX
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
    private let tick = Timer.publish(every: 1.0 / 30.0, on: .main, in: .common).autoconnect()

    init(model: DownshiftModel, mailbox: DownshiftMailbox) {
        self.model = model
        self.mailbox = mailbox
    }

    var body: some View {
        // The patch as it plays: the face's settings with automated values over them.
        let p = DownshiftParam.applying(automated.values, to: model.patch)
        ScrollView(.vertical) {
            VStack(spacing: 12) {
                DSHeader(model: model, live: live, patch: p)
                    .stockHybridPlate(paletteWatch.panel, corner: 10)
                DSLoopRow(model: model, patch: p)
                HStack(spacing: 12) {
                    DSLoopDisplay(live: live, patch: p)
                        .frame(height: 166)
                        .padding(6)
                        .stockHybridWell(paletteWatch.well, corner: 10)
                    DownshiftGearGate(gear: p.gear) { i in model.set("GEAR") { $0.gear = i } }
                        .frame(width: 250, height: 178)
                }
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
            VStack(spacing: 4) {
                DSCaption("GEAR")
                DSSegments(options: DownshiftMath.gears.map(\.name), selected: patch.gear, minWidth: 54, height: 34, fontSize: 15) { i in
                    model.set("GEAR") { $0.gear = i }
                }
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

// MARK: - LOOP

private struct DSLoopRow: View {
    @ObservedObject var model: DownshiftModel
    let patch: DownshiftPatch

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            DSCaption("LOOP")
            DSSegments(options: DownshiftMath.loops.map(\.name), selected: patch.loop, minWidth: 0, height: 34, fontSize: 12,
                       fill: true) { i in
                model.set("LOOP") { $0.loop = i }
            }
        }
    }
}

// MARK: - The loop display

/// The current loop, left to right: what came into the band (thin bars) and what plays
/// slowed (filled bars), and the loop's playhead. Dimmed while the effect is faded out.
private struct DSLoopDisplay: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var live: DownshiftLive
    let patch: DownshiftPatch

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
                    let o = CGFloat(min(live.output[i], 1)) * h, inp = CGFloat(min(live.input[i], 1)) * h
                    ctx.fill(Path(CGRect(x: x + 1, y: mid - o, width: max(w - 2, 1), height: max(o * 2, 1))),
                             with: .color(accent.opacity(0.35 + 0.65 * amount)))
                    ctx.fill(Path(CGRect(x: x + w / 2 - 0.5, y: mid - inp, width: 1, height: max(inp * 2, 1))), with: .color(dim.opacity(0.8)))
                }
                // The loop's playhead.
                let px = CGFloat(min(max(live.phase, 0), 1)) * size.width
                ctx.fill(Path(CGRect(x: px - 1, y: 0, width: 2, height: size.height)), with: .color(Hardware.Face.textPrimary))
            }
            .background(RoundedRectangle(cornerRadius: 6).fill(Hardware.Face.well))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            // The legend sits under the display, not on it.
            HStack(spacing: 10) {
                Text("│ IN").foregroundStyle(dim)
                Text("█ SLOWED").foregroundStyle(accent)
                Spacer()
                Text(String(format: "EFFECT %.0f %%", amount * 100)).foregroundStyle(dim)
            }
            .font(.system(size: 9, weight: .bold)).kerning(0.8)
            .frame(height: 12)
        }
        .accessibilityElement()
        .accessibilityLabel("Loop display")
    }
}

// MARK: - Fades, SMOOTH, BAND, MIX

private struct DSControls: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var model: DownshiftModel
    let patch: DownshiftPatch

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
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
