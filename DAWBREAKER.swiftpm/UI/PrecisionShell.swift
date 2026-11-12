// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Precision Dark (Settings › Appearance › Theme, UI/ShellTheme.swift)
//
// The Alternate layout drawn as an instrument display. Every piece below is the same view the
// Alternate theme uses, drawn another way when `ColorPalette.current.hud` is on, so there is
// one layout, one set of frames and one code path:
//
//   Precision Dark UI     charcoal, obsidian and slate surfaces (#121212 … #1E1E1E,
//                         `ColorPalette.precision`), so the accent curves pop.
//   Telemetry             the master's live analyser, vector scope and phase correlation in the
//                         top bar (`PrecisionTelemetry`, fed by Engine/Telemetry.swift ›
//                         MasterScope); automation lanes and the VUs are drawn as glowing curves.
//   Flat vector hardware  keys, wells and caps are crisp shapes with hairline edges and a short
//                         drop (UI/Neumorphism.swift); knobs are vector rings with a glowing
//                         value arc (UI/VirtualKnob.swift); faders and sends glow along their
//                         travel; lit keys glow in their own colour.
//   HUD                   hairline grids in the Tracks area and the ruler, monospaced numeric
//                         readouts, uppercase mono window titles, and a fixed HUD readout slot in
//                         the top bar for the value being changed (`PrecisionHUDSlot`), on a
//                         translucent plate (`PrecisionHUDPlate`, also the turning knob's tag).
//   Neon on matte         amber, cyan, magenta and emerald as functional colours: the accent
//                         (cyan / amber / emerald by palette), meters (emerald, amber, magenta
//                         over 0 dB), the analyser (cyan), the vector scope (emerald), the
//                         correlation (amber, magenta when out of phase).
//
// Cost: no view-modifier shadows, no hover effects, nothing added to any scrolling path. The
// telemetry draws at most 30 times a second and rests on the last picture when the master is
// silent (RestingTimeline); the audio thread copies the master's block only while it is shown.
// Plug-in faces and 500-series units never change (inside `.pluginFace()` everything draws
// the soft look).

enum PrecisionHUD {
    static let amberRGB = PaletteRGB(hex: 0xFFB000)
    static let cyanRGB = PaletteRGB(hex: 0x00E5FF)
    static let magentaRGB = PaletteRGB(hex: 0xFF2BD6)
    static let emeraldRGB = PaletteRGB(hex: 0x00E68A)
    /// The Red palette's accent in Precision Dark (bright enough for dark ink at 7:1).
    static let redRGB = PaletteRGB(hex: 0xFF7272)

    static var amber: Color { amberRGB.color }
    static var cyan: Color { cyanRGB.color }
    static var magenta: Color { magentaRGB.color }
    static var emerald: Color { emeraldRGB.color }

    /// True while Precision Dark draws the shell.
    static var isOn: Bool { ColorPalette.current.hud }

    /// The neon accent each palette picks in Precision Dark.
    static func accentRGB(_ id: PaletteID) -> PaletteRGB {
        switch id {
        case .studioBlack: return cyanRGB
        case .graphite: return amberRGB
        case .midnightBlue: return emeraldRGB
        case .red: return redRGB
        }
    }

    /// A vector key's crisp edge.
    static let edge = Color.white.opacity(0.12)
    /// A well's or a grid's faint hairline.
    static let hairline = Color.white.opacity(0.07)

    /// A numeric readout: monospaced in Precision Dark, `design` in the other themes.
    static func digits(_ size: CGFloat, _ weight: Font.Weight = .medium, otherwise design: Font.Design = .default) -> Font {
        .system(size: size, weight: weight, design: isOn ? .monospaced : design).monospacedDigit()
    }

    /// The segmented meters' colours: emerald to -6, amber to 0, magenta over (Precision Dark).
    static func meter(_ zone: MeterZone) -> Color {
        switch zone {
        case .low: return emerald
        case .high: return amber
        case .over: return magenta
        }
    }

    enum MeterZone { case low, high, over }

    /// The vector scope's point for one frame: side across, mid up (a mono sound is a vertical
    /// line, a wide one spreads, out-of-phase lies flat). -1 … 1 each way for a full-scale frame.
    static func scopePoint(left l: Float, right r: Float) -> (x: Double, y: Double) {
        let s = 0.7071067811865476
        return (Double(r - l) * s, Double(l + r) * s)
    }

    /// Phase correlation of a stretch: +1 mono, 0 unrelated, -1 out of phase; 0 for silence.
    static func correlation(left l: [Float], right r: [Float]) -> Double {
        let n = min(l.count, r.count)
        var lr = 0.0, ll = 0.0, rr = 0.0
        for i in 0..<n {
            let a = Double(l[i]), b = Double(r[i])
            lr += a * b; ll += a * a; rr += b * b
        }
        let d = (ll * rr).squareRoot()
        return d > 1e-12 ? min(1, max(-1, lr / d)) : 0
    }

    /// The correlation's text: "+0.82", "-0.40", " 0.00".
    static func correlationText(_ c: Double) -> String {
        let v = (c * 100).rounded() / 100
        if v == 0 { return " 0.00" }
        return String(format: v > 0 ? "+%.2f" : "%.2f", v)
    }

    /// Degrees of hue between two colours (0 … 180), for telling the neon colours apart.
    static func hueGap(_ a: PaletteRGB, _ b: PaletteRGB) -> Double {
        func hue(_ c: PaletteRGB) -> Double {
            let mx = max(c.r, c.g, c.b), mn = min(c.r, c.g, c.b), d = mx - mn
            guard d > 1e-9 else { return 0 }
            var h: Double
            if mx == c.r { h = (c.g - c.b) / d } else if mx == c.g { h = 2 + (c.b - c.r) / d } else { h = 4 + (c.r - c.g) / d }
            h *= 60
            return h < 0 ? h + 360 : h
        }
        let g = abs(hue(a) - hue(b))
        return min(g, 360 - g)
    }

    /// A glowing stroke in a Canvas: a wide faint halo under a thin bright line (two strokes,
    /// no shadow pass).
    static func glow(_ ctx: GraphicsContext, _ path: Path, _ color: Color, width: CGFloat = 1.5) {
        ctx.stroke(path, with: .color(color.opacity(0.22)), style: StrokeStyle(lineWidth: width * 4, lineCap: .round, lineJoin: .round))
        ctx.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
    }
}

/// A glowing arc or line as a view: the halo under the line (knob value arcs, fader travel).
struct PrecisionGlow<S: Shape>: View {
    let shape: S
    let color: Color
    var width: CGFloat = 2

    var body: some View {
        ZStack {
            shape.stroke(color.opacity(0.22), style: StrokeStyle(lineWidth: width * 3.5, lineCap: .round))
            shape.stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round))
        }
    }
}

// MARK: - The HUD plate and readout slot

/// The translucent heads-up plate: the slate popover let through at 72 %, a hairline in the
/// accent and four corner ticks, like an aerospace display. Always the background of its own
/// view's frame (the HUD slot, a turning knob's value tag).
struct PrecisionHUDPlate: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    var corner: CGFloat = 4

    var body: some View {
        let p = paletteWatch
        ZStack {
            RoundedRectangle(cornerRadius: corner, style: .continuous).fill(p.popover.opacity(0.72))
            RoundedRectangle(cornerRadius: corner, style: .continuous).strokeBorder(p.accent.opacity(0.45), lineWidth: 1)
            PrecisionCornerTicks().stroke(p.accent, lineWidth: 1.5)
        }
    }
}

/// Four short corner brackets just inside a rectangle.
struct PrecisionCornerTicks: Shape {
    var length: CGFloat = 6
    func path(in r: CGRect) -> Path {
        var p = Path()
        let l = min(length, r.width / 3, r.height / 3)
        let i = r.insetBy(dx: 0.75, dy: 0.75)
        p.move(to: CGPoint(x: i.minX, y: i.minY + l)); p.addLine(to: CGPoint(x: i.minX, y: i.minY)); p.addLine(to: CGPoint(x: i.minX + l, y: i.minY))
        p.move(to: CGPoint(x: i.maxX - l, y: i.minY)); p.addLine(to: CGPoint(x: i.maxX, y: i.minY)); p.addLine(to: CGPoint(x: i.maxX, y: i.minY + l))
        p.move(to: CGPoint(x: i.maxX, y: i.maxY - l)); p.addLine(to: CGPoint(x: i.maxX, y: i.maxY)); p.addLine(to: CGPoint(x: i.maxX - l, y: i.maxY))
        p.move(to: CGPoint(x: i.minX + l, y: i.maxY)); p.addLine(to: CGPoint(x: i.minX, y: i.maxY)); p.addLine(to: CGPoint(x: i.minX, y: i.maxY - l))
        return p
    }
}

/// The HUD readout slot in the top bar: the value being changed (a fader, a knob, pan, a send)
/// shows here, its parameter's name over its value on the translucent HUD plate, for as long as
/// the Classic display would show it; otherwise the slot rests on a dim "— —". A fixed box of
/// its own in the bar (Precision Dark, full bar only): nothing floats over anything, nothing in
/// the bar moves, and the position stays in its own display.
struct PrecisionHUDSlot: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var readout: ReadoutLive

    static let width: CGFloat = 156
    static let height: CGFloat = 44

    var body: some View {
        let title = readout.title
        VStack(alignment: .leading, spacing: 2) {
            Text((title ?? "VALUE").uppercased())
                .font(.system(size: 8, weight: .semibold, design: .monospaced)).kerning(1)
                .foregroundStyle(paletteWatch.textSecondary)
                .lineLimit(1).truncationMode(.head)
            Text(title == nil ? "— —" : readout.value)
                .font(.system(size: 15, weight: .semibold, design: .monospaced))
                .foregroundStyle(title == nil ? paletteWatch.textSecondary.opacity(0.5) : paletteWatch.accent)
                .lineLimit(1).minimumScaleFactor(0.6)
        }
        .padding(.horizontal, 9)
        .frame(width: PrecisionHUDSlot.width, height: PrecisionHUDSlot.height, alignment: .leading)
        .background(PrecisionHUDPlate())
        .animation(.easeOut(duration: 0.15), value: title)
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title.map { "\($0) \(readout.value)" } ?? "No value changing")
    }
}

// MARK: - Telemetry (top bar)

/// Main thread: reads the master's newest sound from `MasterScope`, runs the analyser, the
/// vector scope and the correlation. Not observed: the RestingTimeline redraw reads it.
final class PrecisionTelemetryFeed {
    static let bins = 64
    static let scopeFrames = 512

    private var analyzer: KitAnalyzer
    private var rate: Double
    private var lastWritten = -1
    private(set) var drawing = false
    private var left: [Float] = []
    private var right: [Float] = []
    private(set) var frame = FaceSpectrumFeed.Frame()
    private(set) var scopeLeft: [Float] = []
    private(set) var scopeRight: [Float] = []
    private(set) var correlation: Double = 0

    init() {
        rate = MasterScope.shared.sampleRate
        analyzer = KitAnalyzer(bins: PrecisionTelemetryFeed.bins, sampleRate: rate)
    }

    /// New sound since the last frame (cheap: one word compared).
    var hasNews: Bool { MasterScope.shared.written != lastWritten }

    /// One frame: read what is new and step the pictures. Returns true while there is something
    /// to draw.
    @discardableResult
    func step() -> Bool {
        let scope = MasterScope.shared
        if scope.sampleRate != rate {
            rate = scope.sampleRate
            analyzer = KitAnalyzer(bins: PrecisionTelemetryFeed.bins, sampleRate: rate)
        }
        let written = scope.written
        let fresh = written != lastWritten
        lastWritten = written
        guard fresh || drawing else { return false }
        var mono: [Float]? = nil
        if fresh {
            scope.read(KitAnalyzer.fftSize, left: &left, right: &right)
            var m = [Float](repeating: 0, count: left.count)
            for i in 0..<m.count { m[i] = (left[i] + right[i]) * 0.5 }
            mono = m
            let tail = min(PrecisionTelemetryFeed.scopeFrames, left.count)
            scopeLeft = Array(left.suffix(tail))
            scopeRight = Array(right.suffix(tail))
            correlation = PrecisionHUD.correlation(left: scopeLeft, right: scopeRight)
        } else {
            // Silence: the scope trace shrinks to the centre with the analyser's fall.
            for i in 0..<scopeLeft.count { scopeLeft[i] *= 0.6; scopeRight[i] *= 0.6 }
            correlation *= 0.8
        }
        drawing = analyzer.update(mono)
        frame = FaceSpectrumFeed.Frame(levels: analyzer.levels, peaks: analyzer.peaks, energy: analyzer.energy)
        return drawing
    }
}

/// The master's telemetry in the top bar: a live analyser (cyan, held peaks above), a vector
/// scope (emerald) and the phase correlation (amber; magenta when out of phase) on a hairline
/// grid. Draws at most 30 times a second while sound flows, rests on the last picture when the
/// master is silent, and the audio thread copies the master only while this is on screen.
struct PrecisionTelemetry: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    /// false: a still copy (the top bar's measuring copies, see AltTopBar).
    var live = true
    @State private var feed = PrecisionTelemetryFeed()

    static let width: CGFloat = 214
    static let height: CGFloat = 44

    var body: some View {
        Group {
            if live {
                RestingTimeline(minimumInterval: 1.0 / 30.0, moving: { feed.hasNews || feed.drawing }) { _ in
                    // Step the feed, then draw what it holds for this frame.
                    let _ = feed.step()
                    readings
                }
                .onAppear { MasterScope.shared.listening = true }
                .onDisappear { MasterScope.shared.listening = false }
            } else {
                readings
            }
        }
        .padding(4)
        .frame(width: PrecisionTelemetry.width, height: PrecisionTelemetry.height)
        .neuInset(paletteWatch.well, corner: 4, depth: 1.5)
        .accessibilityElement()
        .accessibilityLabel("Master telemetry")
        .accessibilityValue("Phase correlation \(PrecisionHUD.correlationText(feed.correlation))")
    }

    /// The three readings side by side, from what the feed holds now.
    private var readings: some View {
        let f = feed.frame
        let l = feed.scopeLeft, r = feed.scopeRight
        let corr = feed.correlation
        return HStack(spacing: 5) {
            Canvas { ctx, size in PrecisionTelemetry.drawAnalyser(ctx, f, size) }
                .frame(width: 118)
            Canvas { ctx, size in PrecisionTelemetry.drawScope(ctx, l, r, size) }
                .frame(width: 36)
            VStack(spacing: 2) {
                Text("CORR").font(.system(size: 7, weight: .semibold, design: .monospaced)).kerning(0.8)
                    .foregroundStyle(paletteWatch.textSecondary)
                Text(PrecisionHUD.correlationText(corr)).font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(corr < 0 ? PrecisionHUD.magenta : PrecisionHUD.amber)
                    .lineLimit(1).fixedSize()
                Canvas { ctx, size in PrecisionTelemetry.drawCorrelation(ctx, corr, size) }
                    .frame(height: 4)
            }
            .frame(width: 42)
        }
        .allowsHitTesting(false)
    }

    /// The analyser on its hairline grid (100 Hz, 1 kHz, 10 kHz; -24 / -48 dB).
    static func drawAnalyser(_ ctx: GraphicsContext, _ f: FaceSpectrumFeed.Frame, _ size: CGSize) {
        let rect = CGRect(origin: .zero, size: size)
        var grid = Path()
        for hz in [100.0, 1000.0, 10000.0] {
            let x = CGFloat(log(hz / 20) / log(1000)) * size.width
            grid.move(to: CGPoint(x: x, y: 0)); grid.addLine(to: CGPoint(x: x, y: size.height))
        }
        for t in [1.0 / 3, 2.0 / 3] {
            let y = CGFloat(t) * size.height
            grid.move(to: CGPoint(x: 0, y: y)); grid.addLine(to: CGPoint(x: size.width, y: y))
        }
        ctx.stroke(grid, with: .color(PrecisionHUD.hairline), lineWidth: 0.5)
        FaceSpectrumDraw.draw(ctx, f, in: rect, color: PrecisionHUD.cyan, top: -6, bottom: -78, strength: 0.9)
    }

    /// The vector scope: L and R diagonals in hairline, the trace in emerald.
    static func drawScope(_ ctx: GraphicsContext, _ l: [Float], _ r: [Float], _ size: CGSize) {
        let c = CGPoint(x: size.width / 2, y: size.height / 2)
        let half = min(size.width, size.height) / 2
        var axes = Path()
        axes.move(to: CGPoint(x: c.x - half, y: c.y - half)); axes.addLine(to: CGPoint(x: c.x + half, y: c.y + half))
        axes.move(to: CGPoint(x: c.x + half, y: c.y - half)); axes.addLine(to: CGPoint(x: c.x - half, y: c.y + half))
        axes.move(to: CGPoint(x: c.x, y: c.y - half)); axes.addLine(to: CGPoint(x: c.x, y: c.y + half))
        ctx.stroke(axes, with: .color(PrecisionHUD.hairline), lineWidth: 0.5)
        let n = min(l.count, r.count)
        guard n > 1 else { return }
        var trace = Path()
        for i in 0..<n {
            let s = PrecisionHUD.scopePoint(left: l[i], right: r[i])
            let p = CGPoint(x: c.x + CGFloat(max(-1, min(1, s.x))) * half, y: c.y - CGFloat(max(-1, min(1, s.y))) * half)
            if i == 0 { trace.move(to: p) } else { trace.addLine(to: p) }
        }
        ctx.stroke(trace, with: .color(PrecisionHUD.emerald.opacity(0.85)), lineWidth: 0.7)
    }

    /// The correlation bar: -1 … +1, the centre marked, the reading as a glowing tick.
    static func drawCorrelation(_ ctx: GraphicsContext, _ corr: Double, _ size: CGSize) {
        ctx.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 1), with: .color(PrecisionHUD.hairline))
        let x = (CGFloat(corr) + 1) / 2 * size.width
        ctx.fill(Path(CGRect(x: size.width / 2 - 0.25, y: 0, width: 0.5, height: size.height)), with: .color(Color.white.opacity(0.35)))
        var tick = Path()
        tick.move(to: CGPoint(x: x, y: 0)); tick.addLine(to: CGPoint(x: x, y: size.height))
        PrecisionHUD.glow(ctx, tick, corr < 0 ? PrecisionHUD.magenta : PrecisionHUD.amber, width: 1.5)
    }
}

// MARK: - Self-test

enum PrecisionSelfTest {
    @MainActor static func failures() -> [String] {
        var f: [String] = []
        // The theme and its palette.
        let store = PaletteStore.shared
        let before = store.theme
        store.selectTheme(.precision)
        if !ShellTheme.isPrecision || !ShellTheme.isAlternate || !PrecisionHUD.isOn { f.append("Precision: selecting it must draw the Alternate layout in Precision Dark") }
        if ColorPalette.current.canvasRGB != PaletteRGB(hex: 0x121212) || ColorPalette.current.popoverRGB != PaletteRGB(hex: 0x1E1E1E) { f.append("Precision: the shell must be #121212 … #1E1E1E") }
        if ColorPalette.current.accentRGB != PrecisionHUD.accentRGB(store.paletteID) { f.append("Precision: the palette picks the neon accent") }
        if ColorPalette.face.hud || ColorPalette.face.canvasRGB == PaletteRGB(hex: 0x121212) { f.append("Precision: plug-in faces must keep their own palette") }
        store.selectTheme(.alternate)
        if PrecisionHUD.isOn || ShellTheme.isPrecision || !ShellTheme.isAlternate { f.append("Precision: Alternate must not draw the HUD") }
        store.selectTheme(before)
        // Neon: four distinct, high-saturation colours that read on the matte canvas.
        let neon = [PrecisionHUD.amberRGB, PrecisionHUD.cyanRGB, PrecisionHUD.magentaRGB, PrecisionHUD.emeraldRGB]
        for (i, a) in neon.enumerated() {
            if PaletteRGB.contrast(a, PaletteRGB(hex: 0x1E1E1E)) < 4.5 { f.append("Precision: neon colour \(i) must read on slate (4.5:1)") }
            for b in neon[(i + 1)...] where PrecisionHUD.hueGap(a, b) < 25 { f.append("Precision: neon colours must be told apart at a glance (25° of hue)") }
        }
        // Vector scope and correlation maths.
        let mono = PrecisionHUD.scopePoint(left: 0.5, right: 0.5)
        if abs(mono.x) > 1e-9 || !(mono.y > 0.7) { f.append("Precision: a mono frame must stand straight up on the vector scope") }
        let anti = PrecisionHUD.scopePoint(left: 0.5, right: -0.5)
        if abs(anti.y) > 1e-9 || !(abs(anti.x) > 0.7) { f.append("Precision: an out-of-phase frame must lie flat") }
        let sine = (0..<480).map { Float(sin(Double($0) * 0.13)) }
        if abs(PrecisionHUD.correlation(left: sine, right: sine) - 1) > 1e-6 { f.append("Precision: identical sides correlate +1") }
        if abs(PrecisionHUD.correlation(left: sine, right: sine.map { -$0 }) + 1) > 1e-6 { f.append("Precision: inverted sides correlate -1") }
        if PrecisionHUD.correlation(left: [0, 0], right: [0, 0]) != 0 { f.append("Precision: silence correlates 0") }
        if PrecisionHUD.correlationText(0.823) != "+0.82" || PrecisionHUD.correlationText(-0.4) != "-0.40" || PrecisionHUD.correlationText(0) != " 0.00" { f.append("Precision: correlation reads +0.82 / -0.40 / 0.00") }
        // The master tap copies only while listening, and reads back what it wrote.
        let tap = MasterScope()
        var l = [Float](repeating: 0.25, count: 64), r = [Float](repeating: -0.25, count: 64)
        l.withUnsafeBufferPointer { lp in r.withUnsafeBufferPointer { rp in tap.write(lp.baseAddress!, rp.baseAddress!, frames: 64) } }
        if tap.written != 0 { f.append("Precision: the master tap must copy nothing while nobody listens") }
        tap.listening = true
        l.withUnsafeBufferPointer { lp in r.withUnsafeBufferPointer { rp in tap.write(lp.baseAddress!, rp.baseAddress!, frames: 64) } }
        tap.read(64, left: &l, right: &r)
        if tap.written != 64 || l.contains(where: { $0 != 0.25 }) || r.contains(where: { $0 != -0.25 }) { f.append("Precision: the master tap must read back the newest frames, sides apart") }
        return f
    }
}
