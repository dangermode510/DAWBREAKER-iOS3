// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Accelerate
import Combine
import QuartzCore
import SwiftUI

// MARK: - PRISM EQ face
//
// One big display: a live spectrum (before and after the EQ), every band's curve, the total
// curve and a numbered node per band. Double-tap the display to add a band where you tapped;
// drag a node to move it (left/right = frequency, up/down = gain, or Q for cuts, notches and
// band-passes); pinch anywhere to change the selected band's Q; double-tap a node to switch
// it off and on. The strip under the display edits the selected band.
//
// The mode bar under the header picks PHASE (ZERO LATENCY / LINEAR) and the LINEAR PHASE
// RESOLUTION (with the latency it adds) and the SIDECHAIN source; a dynamic band's KEY picks
// whether its detector hears its own input (IN) or the sidechain (EXT). The analyzer draws the
// sidechain key in orange while one is connected.

/// Where things sit on the display. Shared by drawing and gestures so they always agree.
struct PrismGeometry {
    static let fMin = 10.0, fMax = 30_000.0
    /// The spectrum's own scale (right edge): 0 dBFS at the top, −90 at the bottom.
    static let spectrumTop = 6.0, spectrumBottom = -96.0
    let size: CGSize
    let range: Double

    func x(_ f: Double) -> CGFloat {
        CGFloat(log(max(f, Self.fMin) / Self.fMin) / log(Self.fMax / Self.fMin)) * size.width
    }
    func frequency(_ x: CGFloat) -> Double {
        Self.fMin * pow(Self.fMax / Self.fMin, Double(min(max(x / max(size.width, 1), 0), 1)))
    }
    private var half: CGFloat { size.height / 2 }
    private var span: CGFloat { max(size.height / 2 - 14, 10) }
    func y(_ dB: Double) -> CGFloat { half - CGFloat(dB / range) * span }
    func gain(_ y: CGFloat) -> Double { Double((half - y) / span) * range }
    func spectrumY(_ dB: Double) -> CGFloat {
        let t = (Self.spectrumTop - dB) / (Self.spectrumTop - Self.spectrumBottom)
        return CGFloat(min(max(t, 0), 1.05)) * size.height
    }
}

enum PrismPalette {
    static let colors: [Color] = [
        Color(red: 0.98, green: 0.62, blue: 0.20), Color(red: 0.30, green: 0.80, blue: 0.95),
        Color(red: 0.62, green: 0.90, blue: 0.35), Color(red: 0.95, green: 0.38, blue: 0.55),
        Color(red: 0.70, green: 0.55, blue: 0.98), Color(red: 0.98, green: 0.86, blue: 0.30),
        Color(red: 0.35, green: 0.95, blue: 0.75), Color(red: 0.98, green: 0.45, blue: 0.30),
        Color(red: 0.45, green: 0.60, blue: 1.00), Color(red: 0.90, green: 0.55, blue: 0.90),
        Color(red: 0.75, green: 0.85, blue: 0.50), Color(red: 0.55, green: 0.85, blue: 0.98)
    ]
    static func color(_ band: Int) -> Color { colors[band % colors.count] }
    static let background = Color(red: 0.055, green: 0.06, blue: 0.075)
    static let grid = Color.white.opacity(0.07)
    static let gridText = Color.white.opacity(0.35)
    static let curve = Color(red: 0.96, green: 0.94, blue: 0.88)
}

// MARK: - Analyzer (main thread, measured from the audio tap)

final class PrismSpectrum: ObservableObject {
    static let points = 220
    /// Display frequencies, log-spaced across the display.
    static let frequencies: [Double] = (0..<points).map {
        PrismGeometry.fMin * pow(PrismGeometry.fMax / PrismGeometry.fMin, Double($0) / Double(points - 1))
    }

    @Published private(set) var pre: [Float] = []
    @Published private(set) var post: [Float] = []
    /// The sidechain key's spectrum (empty when none is connected or the analyzer is off).
    @Published private(set) var key: [Float] = []
    /// A sidechain key is arriving.
    @Published private(set) var keyLive = false
    @Published private(set) var dynamicGains: [Float] = Array(repeating: 0, count: PrismPatch.bandCount)
    /// Automated values the audio is running with (NaN = not automated), so automated nodes move.
    @Published private(set) var automated: [Double] = []
    private var automatedKey: [Double?] = []

    private let n = PrismAnalyzerTap.size
    private let fft = RealFFT(size: PrismAnalyzerTap.size)
    private var window: [Float]
    private var rawPre: [Float]
    private var rawPost: [Float]
    private var rawKey: [Float]
    private var work: [Float]
    private var re: [Float]
    private var im: [Float]
    private var mags: [Float]
    private var last = CACurrentMediaTime()

    init() {
        let size = PrismAnalyzerTap.size
        window = (0..<size).map { 0.5 - 0.5 * cosf(2 * Float.pi * Float($0) / Float(size)) }
        rawPre = [Float](repeating: 0, count: PrismAnalyzerTap.size)
        rawPost = rawPre
        rawKey = rawPre
        work = rawPre
        re = [Float](repeating: 0, count: PrismAnalyzerTap.size / 2)
        im = re
        mags = re
    }

    /// One display frame: copy the tap, transform, map to the display points, apply fall-back.
    func refresh(processor: PrismEQProcessor, mode: Int, dynamic: Bool) {
        let now = CACurrentMediaTime()
        let dt = Float(min(max(now - last, 0.001), 0.2))
        last = now
        if dynamic { dynamicGains = processor.mailbox.readDynamicGains() }
        let values = processor.mailbox.readAutomatedValues()
        let autoKey = values.map { $0.isNaN ? nil : $0 }
        if autoKey != automatedKey {
            automatedKey = autoKey
            automated = autoKey.allSatisfy({ $0 == nil }) ? [] : values
        }
        var live = false
        rawPre.withUnsafeMutableBufferPointer { p in
            rawPost.withUnsafeMutableBufferPointer { q in
                rawKey.withUnsafeMutableBufferPointer { k in
                    live = processor.tap.copy(pre: p.baseAddress!, post: q.baseAddress!, key: k.baseAddress!)
                }
            }
        }
        if live != keyLive { keyLive = live }
        guard mode != 0 else {
            if !pre.isEmpty || !post.isEmpty || !key.isEmpty { pre = []; post = []; key = [] }
            return
        }
        let rate = processor.tap.sampleRate
        pre = (mode == 1 || mode == 3) ? spectrum(rawPre, rate: rate, previous: pre, dt: dt) : []
        post = mode >= 2 ? spectrum(rawPost, rate: rate, previous: post, dt: dt) : []
        key = live ? spectrum(rawKey, rate: rate, previous: key, dt: dt) : []
    }

    private func spectrum(_ input: [Float], rate: Double, previous: [Float], dt: Float) -> [Float] {
        vDSP_vmul(input, 1, window, 1, &work, 1, vDSP_Length(n))
        work.withUnsafeBufferPointer { w in
            re.withUnsafeMutableBufferPointer { r in
                im.withUnsafeMutableBufferPointer { i in
                    fft.forward(w.baseAddress!, realp: r.baseAddress!, imagp: i.baseAddress!)
                }
            }
        }
        let half = n / 2
        // Amplitude of a full-scale sine reads 0 dB (vDSP's ×2, the Hann window's ½).
        let scale = 2 / Float(n)
        for k in 0..<half {
            let a = k == 0 ? 0 : (re[k] * re[k] + im[k] * im[k]).squareRoot() * scale
            mags[k] = a
        }
        let binHz = rate / Double(n)
        let fall: Float = 48 * dt      // dB the trace may drop per frame
        var out = [Float](repeating: -120, count: Self.points)
        let fs = Self.frequencies
        for p in 0..<Self.points {
            let f = fs[p]
            guard f < rate * 0.5 else { break }
            let lo = p > 0 ? (fs[p - 1] * f).squareRoot() : f
            let hi = p < Self.points - 1 ? (fs[p + 1] * f).squareRoot() : f
            let k0 = max(1, Int((lo / binHz).rounded(.down))), k1 = min(half - 1, Int((hi / binHz).rounded(.up)))
            var a: Float = 0
            if k1 - k0 >= 2 {
                for k in k0...k1 where mags[k] > a { a = mags[k] }
            } else {
                // Fewer bins than display points down low: interpolate between neighbours.
                let pos = f / binHz
                let k = min(max(Int(pos), 1), half - 2)
                let t = Float(pos - Double(k))
                a = mags[k] + (mags[k + 1] - mags[k]) * min(max(t, 0), 1)
            }
            // +3 dB per octave around 1 kHz, so pink-ish music reads level.
            let tilt = Float(3 * log2(f / 1000))
            var dB = (a > 1e-7 ? 20 * log10f(a) : -140) + tilt
            if previous.count == Self.points { dB = max(dB, previous[p] - fall) }
            out[p] = dB
        }
        return out
    }
}

// MARK: - The face

/// Knob turns report their start and end here, so one turn is one undo step.
private struct PrismGestureKey: EnvironmentKey {
    static let defaultValue: (Bool) -> Void = { _ in }
}

extension EnvironmentValues {
    var prismGesture: (Bool) -> Void {
        get { self[PrismGestureKey.self] }
        set { self[PrismGestureKey.self] = newValue }
    }
}

struct PrismEQFace: View {
    @ObservedObject var model: PrismEQModel
    let processor: PrismEQProcessor
    /// The slot this face belongs to (the sidechain menu); nil = no menu.
    let instanceID: UUID?
    @StateObject private var spectrum = PrismSpectrum()
    private let tick = Timer.publish(every: 1.0 / 30.0, on: .main, in: .common).autoconnect()

    init(model: PrismEQModel, processor: PrismEQProcessor, instanceID: UUID? = nil) {
        self.model = model
        self.processor = processor
        self.instanceID = instanceID
    }

    var body: some View {
        VStack(spacing: 0) {
            PrismHeader(model: model)
            PrismModeBar(model: model, spectrum: spectrum, sampleRate: processor.tap.sampleRate, instanceID: instanceID)
            PrismDisplay(model: model, spectrum: spectrum, sampleRate: processor.tap.sampleRate)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 10)
            PrismBandChips(model: model)
            PrismBandEditor(model: model, keyLive: spectrum.keyLive)
        }
        .background(Hardware.Art.surround)
        .environment(\.prismGesture, { [model] began in if began { model.beginGesture() } else { model.endGesture() } })
        .onDisappear { model.endGesture() }
        .onReceive(tick) { _ in
            let p = model.patch
            let dynamic = p.bands.contains { $0.used && $0.dynamic && $0.enabled }
            spectrum.refresh(processor: processor, mode: p.analyzer, dynamic: dynamic)
        }
    }
}

// MARK: Header: analyzer, display range, scale, output, dynamics timing

private struct PrismHeader: View {
    @ObservedObject var model: PrismEQModel

    var body: some View {
        let p = model.patch
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("PRISM EQ").font(.system(size: 17, weight: .heavy, design: .monospaced)).foregroundStyle(Hardware.cream).kerning(2)
                EngravedLabel(text: "\(model.usedBands.count) / \(PrismPatch.bandCount) BANDS", size: 8, color: Hardware.dim)
            }
            PrismSegment(title: "ANALYZER", options: ["OFF", "PRE", "POST", "BOTH"], selected: p.analyzer) { v in
                model.update { $0.analyzer = v }
            }
            PrismSegment(title: "RANGE", options: PrismEQModel.rangeLabels, selected: PrismPatch.displayRanges.firstIndex(of: p.displayRange) ?? 2) { v in
                model.update { $0.displayRange = PrismPatch.displayRanges[v] }
            }
            Spacer(minLength: 4)
            PrismDial(label: "ATTACK", value: p.attackMs, range: 0.5...500, logarithmic: true, defaultValue: 15,
                      format: { String(format: $0 < 10 ? "%.1f ms" : "%.0f ms", $0) }, color: Hardware.dim) { v in
                model.update { $0.attackMs = v }
                model.report?("ATTACK", String(format: "%.1f ms", v))
            }
            PrismDial(label: "RELEASE", value: p.releaseMs, range: 5...5000, logarithmic: true, defaultValue: 150,
                      format: { String(format: "%.0f ms", $0) }, color: Hardware.dim) { v in
                model.update { $0.releaseMs = v }
                model.report?("RELEASE", String(format: "%.0f ms", v))
            }
            PrismDial(label: "SCALE", value: p.gainScale, range: 0...200, logarithmic: false, defaultValue: 100,
                      format: { String(format: "%.0f %%", $0) }, color: Hardware.amber) { v in
                model.update { $0.gainScale = v }
                model.report?("SCALE", String(format: "%.0f %%", v))
            }
            PrismDial(label: "OUTPUT", value: p.outputGain, range: -24...24, logarithmic: false, defaultValue: 0,
                      format: { PrismEQModel.db($0) }, color: Hardware.amber) { v in
                model.update { $0.outputGain = v }
                model.report?("OUTPUT", PrismEQModel.db(v))
            }
            Menu {
                Button("Flat (remove every band)", role: .destructive) {
                    var flat = PrismPatch()
                    flat.analyzer = model.patch.analyzer
                    flat.linearPhase = model.patch.linearPhase; flat.resolution = model.patch.resolution
                    model.load(flat, label: "Flat EQ")
                }
                Button("Starter: low cut + presence + air") {
                    var s = PrismPatch()
                    s.analyzer = model.patch.analyzer
                    s.linearPhase = model.patch.linearPhase; s.resolution = model.patch.resolution
                    func band(_ shape: PrismShape, _ f: Double, _ g: Double, _ q: Double) -> PrismBand {
                        var b = PrismBand(); b.used = true; b.shape = shape; b.frequency = f; b.gain = g; b.q = q; return b
                    }
                    s.bands[0] = band(.lowCut, 40, 0, 0.707)
                    s.bands[1] = band(.bell, 300, -2, 1.2)
                    s.bands[2] = band(.bell, 3200, 1.5, 0.9)
                    s.bands[3] = band(.highShelf, 11_000, 2, 0.707)
                    model.load(s, label: "EQ starter")
                }
            } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 20, weight: .semibold)).foregroundStyle(Hardware.cream)
                    .frame(width: 40, height: 40)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
    }
}

// MARK: Mode bar: phase, resolution and latency, sidechain source

private struct PrismModeBar: View {
    @ObservedObject var model: PrismEQModel
    @ObservedObject var spectrum: PrismSpectrum
    let sampleRate: Double
    let instanceID: UUID?

    var body: some View {
        let p = model.patch
        HStack(spacing: 14) {
            PrismSegment(title: "PHASE", options: ["ZERO LATENCY", "LINEAR"], selected: p.linearPhase ? 1 : 0) { v in
                model.update(label: v == 1 ? "EQ linear phase" : "EQ zero latency") { $0.linearPhase = v == 1 }
                model.report?("PHASE", v == 1 ? "LINEAR" : "ZERO LATENCY")
            }
            PrismSegment(title: "RESOLUTION", options: PrismLinear.resolutions, selected: p.resolution) { v in
                model.update(label: "EQ resolution") { $0.resolution = v }
                model.report?("RESOLUTION", PrismLinear.resolutions[v] + " · " + PrismLinear.latencyText(resolution: v, sampleRate: sampleRate))
            }
            .opacity(p.linearPhase ? 1 : 0.45)
            .disabled(!p.linearPhase)
            VStack(alignment: .leading, spacing: 3) {
                EngravedLabel(text: "LATENCY", size: 7, color: Hardware.dim)
                Text(p.linearPhase ? PrismLinear.latencyText(resolution: p.resolution, sampleRate: sampleRate) : "0 SAMPLES")
                    .font(Hardware.readout(10)).foregroundStyle(p.linearPhase ? Hardware.amber : Hardware.cream)
                    .lineLimit(1)
            }
            .frame(width: 150, alignment: .leading)
            Spacer(minLength: 4)
            if let instanceID {
                PrismSidechainMenu(instanceID: instanceID, keyLive: spectrum.keyLive, usedByBands: p.usesSidechain)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 4)
        .frame(height: 44)
    }
}

/// SIDECHAIN: which track or aux the KEY EXT bands listen to.
private struct PrismSidechainMenu: View {
    @EnvironmentObject var session: Session
    let instanceID: UUID
    let keyLive: Bool
    let usedByBands: Bool

    var body: some View {
        let source = session.sidechainSource(instance: instanceID)
        let name = source.flatMap { id in session.project.allChannels.first { $0.id == id }?.name }
        VStack(alignment: .leading, spacing: 3) {
            EngravedLabel(text: "SIDECHAIN", size: 7, color: Hardware.dim)
            Menu {
                Button("None") { session.setSidechainSource(instance: instanceID, nil) }
                let choices = session.sidechainChoices(instance: instanceID)
                if !choices.isEmpty { Divider() }
                ForEach(choices, id: \.id) { c in
                    Button(c.name) { session.setSidechainSource(instance: instanceID, c.id) }
                }
            } label: {
                HStack(spacing: 6) {
                    // Lit while a key is arriving.
                    Circle().fill(keyLive ? Color(red: 1.0, green: 0.55, blue: 0.15) : Color.white.opacity(0.15)).frame(width: 8, height: 8)
                    Text(name?.uppercased() ?? "NONE").font(Hardware.label(10)).foregroundStyle(Hardware.cream).lineLimit(1)
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(Hardware.dim)
                }
                .padding(.horizontal, 8).padding(.vertical, 5)
                .frame(minWidth: 120, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 4).fill(Hardware.Art.glass))
            }
            EngravedLabel(text: usedByBands ? (name == nil ? "KEY EXT BANDS HEAR NOTHING" : "KEYS THE EXT BANDS") : "SET A BAND'S KEY TO EXT",
                          size: 6, color: usedByBands && name == nil ? Hardware.ledRed : Hardware.dim)
        }
    }
}

// MARK: The display

private struct PrismDisplay: View {
    @ObservedObject var model: PrismEQModel
    @ObservedObject var spectrum: PrismSpectrum
    let sampleRate: Double

    private enum DragTarget { case node(Int, PrismBand), empty }
    @State private var drag: DragTarget?
    @State private var lastTap: (time: CFTimeInterval, location: CGPoint)?
    @State private var pinchStartQ: Double?

    var body: some View {
        GeometryReader { g in
            let geo = PrismGeometry(size: g.size, range: model.patch.displayRange)
            Canvas { ctx, size in
                draw(&ctx, size: size, geo: geo)
            }
            .background(RoundedRectangle(cornerRadius: 6).fill(PrismPalette.background))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.white.opacity(0.08)))
            .overlay(alignment: .center) {
                if model.usedBands.isEmpty {
                    VStack(spacing: 6) {
                        Text("DOUBLE-TAP TO ADD A BAND").font(Hardware.label(13)).foregroundStyle(Hardware.cream.opacity(0.7)).kerning(1.5)
                        Text("Drag a node to move it · pinch for Q · double-tap a node to switch it off")
                            .font(.system(size: 11)).foregroundStyle(Hardware.dim)
                    }
                    .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .gesture(dragGesture(geo))
            .simultaneousGesture(pinchGesture)
        }
        .padding(.vertical, 6)
    }

    // MARK: Gestures

    /// The patch as it plays: the face's settings with automated values over them.
    private var shown: PrismPatch { PrismParam.applying(spectrum.automated, to: model.patch) }

    private func nodePoint(_ i: Int, _ b: PrismBand, _ geo: PrismGeometry, scale: Double) -> CGPoint {
        let gain = b.shape.hasGain ? b.gain * scale / 100 : 0
        return CGPoint(x: geo.x(b.frequency), y: min(max(geo.y(gain), 12), geo.size.height - 12))
    }

    private func hit(_ p: CGPoint, _ geo: PrismGeometry) -> Int? {
        var best: (Int, CGFloat)?
        let patch = shown
        for i in model.usedBands {
            let q = nodePoint(i, patch.bands[i], geo, scale: patch.gainScale)
            let d = hypot(q.x - p.x, q.y - p.y)
            if d < 34, d < (best?.1 ?? .infinity) { best = (i, d) }
        }
        return best?.0
    }

    private func dragGesture(_ geo: PrismGeometry) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { v in
                if drag == nil {
                    if let i = hit(v.startLocation, geo) {
                        model.selected = i
                        model.beginGesture()
                        drag = .node(i, model.patch.bands[i])
                    } else {
                        drag = .empty
                    }
                }
                guard case .node(let i, let start)? = drag, hypot(v.translation.width, v.translation.height) > 2 else { return }
                let x0 = geo.x(start.frequency)
                let f = geo.frequency(x0 + v.translation.width)
                if start.shape.hasGain {
                    let scale = max(model.patch.gainScale / 100, 0.01)
                    let shown = start.gain * scale
                    let g = geo.gain(geo.y(shown) + v.translation.height) / scale
                    model.setBand(i, "FREQ") { $0.frequency = f; $0.gain = g }
                } else {
                    let q = start.q * pow(2, -Double(v.translation.height) / 70)
                    model.setBand(i, "FREQ") { $0.frequency = f; $0.q = q }
                }
            }
            .onEnded { v in
                let moved = hypot(v.translation.width, v.translation.height) > 4
                if !moved { tapped(at: v.location, geo) }
                if case .node? = drag { model.endGesture() }
                drag = nil
            }
    }

    /// A tap; two quick taps in one place add a band (or switch a node off and on).
    private func tapped(at p: CGPoint, _ geo: PrismGeometry) {
        let now = CACurrentMediaTime()
        let node = hit(p, geo)
        if let last = lastTap, now - last.time < 0.35, hypot(last.location.x - p.x, last.location.y - p.y) < 30 {
            lastTap = nil
            if let i = node {
                model.setBand(i, "ON") { $0.enabled.toggle() }
            } else {
                let gain = min(max(geo.gain(p.y), -PrismBand.maxGain), PrismBand.maxGain)
                let scale = max(model.patch.gainScale / 100, 0.01)
                model.addBand(frequency: geo.frequency(p.x), gain: gain / scale)
            }
            return
        }
        lastTap = (now, p)
        if let i = node { model.selected = i } else if model.selected != nil { model.selected = nil }
    }

    private var pinchGesture: some Gesture {
        MagnificationGesture()
            .onChanged { s in
                guard let i = model.selected else { return }
                if pinchStartQ == nil { pinchStartQ = model.patch.bands[i].q; model.beginGesture() }
                let q = (pinchStartQ ?? 1) * Double(s)
                model.setBand(i, "Q") { $0.q = q }
            }
            .onEnded { _ in
                if pinchStartQ != nil { model.endGesture() }
                pinchStartQ = nil
            }
    }

    // MARK: Drawing

    private func draw(_ ctx: inout GraphicsContext, size: CGSize, geo: PrismGeometry) {
        let p = shown
        let fs = PrismSpectrum.frequencies
        let nyquist = sampleRate * 0.49
        let xs = fs.map { geo.x($0) }

        // Grid: frequencies and dB.
        for f in [20.0, 50, 100, 200, 500, 1000, 2000, 5000, 10_000, 20_000] {
            let x = geo.x(f)
            var line = Path(); line.move(to: CGPoint(x: x, y: 0)); line.addLine(to: CGPoint(x: x, y: size.height))
            ctx.stroke(line, with: .color(PrismPalette.grid), lineWidth: 1)
            let label = f >= 1000 ? "\(Int(f / 1000))k" : "\(Int(f))"
            ctx.draw(Text(label).font(.system(size: 9, weight: .medium, design: .monospaced)).foregroundColor(PrismPalette.gridText),
                     at: CGPoint(x: x + 3, y: size.height - 8), anchor: .leading)
        }
        let step = p.displayRange <= 6 ? 1.0 : p.displayRange <= 12 ? 3 : 6
        var d = -p.displayRange
        while d <= p.displayRange + 0.001 {
            let y = geo.y(d)
            var line = Path(); line.move(to: CGPoint(x: 0, y: y)); line.addLine(to: CGPoint(x: size.width, y: y))
            ctx.stroke(line, with: .color(d == 0 ? Color.white.opacity(0.18) : PrismPalette.grid), lineWidth: d == 0 ? 1.2 : 1)
            ctx.draw(Text(d == 0 ? "0" : String(format: "%+.0f", d)).font(.system(size: 9, weight: .medium, design: .monospaced))
                        .foregroundColor(PrismPalette.gridText),
                     at: CGPoint(x: 4, y: y - 6), anchor: .leading)
            d += step
        }

        // Spectrum: before (grey) and after (blue) the EQ.
        func spectrumPath(_ values: [Float], closed: Bool) -> Path {
            var path = Path()
            var started = false
            var lastX: CGFloat = 0
            for k in 0..<min(values.count, xs.count) where fs[k] < sampleRate * 0.5 {
                let pt = CGPoint(x: xs[k], y: geo.spectrumY(Double(values[k])))
                if !started {
                    if closed { path.move(to: CGPoint(x: pt.x, y: size.height)); path.addLine(to: pt) } else { path.move(to: pt) }
                    started = true
                } else { path.addLine(to: pt) }
                lastX = pt.x
            }
            if closed && started { path.addLine(to: CGPoint(x: lastX, y: size.height)); path.closeSubpath() }
            return path
        }
        if !spectrum.pre.isEmpty {
            ctx.fill(spectrumPath(spectrum.pre, closed: true), with: .color(Color.white.opacity(0.07)))
        }
        if !spectrum.post.isEmpty {
            let fill = spectrumPath(spectrum.post, closed: true)
            ctx.fill(fill, with: .linearGradient(Gradient(colors: [Color(red: 0.25, green: 0.55, blue: 0.95).opacity(0.35),
                                                                   Color(red: 0.25, green: 0.55, blue: 0.95).opacity(0.04)]),
                                                 startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: 0, y: size.height)))
            ctx.stroke(spectrumPath(spectrum.post, closed: false), with: .color(Color(red: 0.45, green: 0.70, blue: 1.0).opacity(0.55)), lineWidth: 1)
        }
        if !spectrum.key.isEmpty {
            // The sidechain key (orange line).
            ctx.stroke(spectrumPath(spectrum.key, closed: false), with: .color(Color(red: 1.0, green: 0.55, blue: 0.15).opacity(0.75)), lineWidth: 1.2)
        }

        // Band curves and the total.
        var total = [Double](repeating: 0, count: fs.count)
        var liveTotal = [Double](repeating: 0, count: fs.count)
        var anyDynamic = false
        let used = model.usedBands
        for i in used {
            let b = p.bands[i]
            guard b.enabled else { continue }
            let g = PrismEQMath.staticGain(b, scale: p.gainScale)
            let c = PrismEQMath.curve(b, gainDB: g, frequencies: fs, sampleRate: sampleRate)
            var live = c
            if b.dynamic && b.shape.hasGain {
                anyDynamic = true
                live = PrismEQMath.curve(b, gainDB: g + Double(spectrum.dynamicGains[i]), frequencies: fs, sampleRate: sampleRate)
            }
            for k in 0..<fs.count { total[k] += c[k]; liveTotal[k] += live[k] }
            let color = PrismPalette.color(i)
            let isSel = model.selected == i
            func path(_ values: [Double], close: Bool) -> Path {
                var path = Path()
                let y0 = geo.y(0)
                for k in 0..<fs.count where fs[k] <= nyquist {
                    let pt = CGPoint(x: xs[k], y: geo.y(max(min(values[k], p.displayRange * 2), -p.displayRange * 2)))
                    if k == 0 { if close { path.move(to: CGPoint(x: pt.x, y: y0)); path.addLine(to: pt) } else { path.move(to: pt) } } else { path.addLine(to: pt) }
                }
                if close, let lastK = fs.lastIndex(where: { $0 <= nyquist }) { path.addLine(to: CGPoint(x: xs[lastK], y: y0)); path.closeSubpath() }
                return path
            }
            if isSel { ctx.fill(path(c, close: true), with: .color(color.opacity(0.18))) }
            ctx.stroke(path(c, close: false), with: .color(color.opacity(isSel ? 0.95 : 0.45)),
                       style: StrokeStyle(lineWidth: isSel ? 1.6 : 1, dash: b.placement == .stereo ? [] : [5, 3]))
            if b.dynamic && b.shape.hasGain {
                ctx.stroke(path(live, close: false), with: .color(color.opacity(0.9)), lineWidth: 1.4)
            }
        }
        if !used.isEmpty {
            var path = Path()
            for k in 0..<fs.count where fs[k] <= nyquist {
                let pt = CGPoint(x: xs[k], y: geo.y(max(min(total[k], p.displayRange * 2), -p.displayRange * 2)))
                if k == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
            }
            ctx.stroke(path, with: .color(PrismPalette.curve.opacity(anyDynamic ? 0.45 : 0.95)), lineWidth: 2.2)
            if anyDynamic {
                var live = Path()
                for k in 0..<fs.count where fs[k] <= nyquist {
                    let pt = CGPoint(x: xs[k], y: geo.y(max(min(liveTotal[k], p.displayRange * 2), -p.displayRange * 2)))
                    if k == 0 { live.move(to: pt) } else { live.addLine(to: pt) }
                }
                ctx.stroke(live, with: .color(PrismPalette.curve), lineWidth: 2.2)
            }
        }

        // Nodes.
        for i in used {
            let b = p.bands[i]
            let pt = nodePoint(i, b, geo, scale: p.gainScale)
            let color = PrismPalette.color(i)
            let isSel = model.selected == i
            let r: CGFloat = isSel ? 13 : 11
            let circle = Path(ellipseIn: CGRect(x: pt.x - r, y: pt.y - r, width: 2 * r, height: 2 * r))
            ctx.fill(circle, with: .color(b.enabled ? color.opacity(isSel ? 1 : 0.85) : Color.gray.opacity(0.35)))
            ctx.stroke(circle, with: .color(isSel ? Color.white : Color.black.opacity(0.6)), lineWidth: isSel ? 2 : 1)
            ctx.draw(Text("\(i + 1)").font(.system(size: 11, weight: .heavy, design: .rounded)).foregroundColor(Color.black.opacity(0.85)), at: pt)
            if b.placement != .stereo {
                ctx.draw(Text(b.placement.short).font(.system(size: 9, weight: .bold, design: .monospaced)).foregroundColor(color),
                         at: CGPoint(x: pt.x + r + 6, y: pt.y - r))
            }
            if b.dynamic && b.shape.hasGain && b.enabled {
                // The live dynamic movement as a bar from the node.
                let moved = geo.y(PrismEQMath.staticGain(b, scale: p.gainScale) + Double(spectrum.dynamicGains[i]))
                var bar = Path(); bar.move(to: CGPoint(x: pt.x, y: pt.y)); bar.addLine(to: CGPoint(x: pt.x, y: moved))
                ctx.stroke(bar, with: .color(color), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                let target = geo.y(PrismEQMath.staticGain(b, scale: p.gainScale) + b.dynamicRange)
                var mark = Path(); mark.move(to: CGPoint(x: pt.x - 7, y: target)); mark.addLine(to: CGPoint(x: pt.x + 7, y: target))
                ctx.stroke(mark, with: .color(color.opacity(0.7)), lineWidth: 1.5)
            }
            if model.soloBand == i {
                ctx.draw(Text("SOLO").font(.system(size: 9, weight: .heavy, design: .monospaced)).foregroundColor(Hardware.amber),
                         at: CGPoint(x: pt.x, y: pt.y + r + 9))
            }
        }
    }
}

// MARK: Band chips (select, add)

private struct PrismBandChips: View {
    @ObservedObject var model: PrismEQModel

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(model.usedBands, id: \.self) { i in
                    let b = model.patch.bands[i]
                    let sel = model.selected == i
                    Button { model.selected = i } label: {
                        HStack(spacing: 5) {
                            Text("\(i + 1)").font(.system(size: 11, weight: .heavy, design: .rounded))
                                .foregroundStyle(Color.black.opacity(0.85))
                                .frame(width: 20, height: 20)
                                .background(Circle().fill(b.enabled ? PrismPalette.color(i) : Color.gray.opacity(0.4)))
                            PrismShapeIcon(shape: b.shape).stroke(Hardware.cream, lineWidth: 1.4).frame(width: 22, height: 12)
                            Text(PrismEQModel.hz(b.frequency)).font(Hardware.readout(10)).foregroundStyle(Hardware.cream)
                            if b.dynamic && b.shape.hasGain { Text("DYN").font(Hardware.label(8)).foregroundStyle(Hardware.amber) }
                        }
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 5).fill(sel ? Hardware.Art.panelLight : Hardware.Art.panel))
                        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(sel ? PrismPalette.color(i) : Color.clear, lineWidth: 1.5))
                    }
                    .buttonStyle(.plain)
                }
                Button {
                    // A new bell where the existing bands leave the most room.
                    let used = model.usedBands.map { log2(model.patch.bands[$0].frequency) }.sorted()
                    var f = 1000.0
                    if !used.isEmpty {
                        let edges = [log2(30.0)] + used + [log2(16_000.0)]
                        var best = (gap: 0.0, at: log2(1000.0))
                        for k in 0..<(edges.count - 1) where edges[k + 1] - edges[k] > best.gap {
                            best = (edges[k + 1] - edges[k], (edges[k] + edges[k + 1]) / 2)
                        }
                        f = exp2(best.at)
                    }
                    model.addBand(frequency: min(max(f, 100), 8000), gain: 0)
                } label: {
                    Label("ADD BAND", systemImage: "plus").font(Hardware.label(10)).foregroundStyle(Hardware.cream)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 5).strokeBorder(Hardware.dim, style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
                }
                .buttonStyle(.plain)
                .disabled(model.usedBands.count >= PrismPatch.bandCount)
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
        }
        .frame(height: 42)
    }
}

// MARK: Band editor

private struct PrismBandEditor: View {
    @ObservedObject var model: PrismEQModel
    let keyLive: Bool

    var body: some View {
        Group {
            if let i = model.selected, model.patch.bands.indices.contains(i), model.patch.bands[i].used {
                editor(i, model.patch.bands[i])
            } else {
                HStack {
                    Text("Select a band to edit it. Double-tap the display to add one.")
                        .font(.system(size: 12)).foregroundStyle(Hardware.dim)
                    Spacer()
                }
                .padding(.horizontal, 14)
            }
        }
        .frame(height: 104)
        .frame(maxWidth: .infinity)
        .background(Hardware.Art.panel)
    }

    @ViewBuilder
    private func editor(_ i: Int, _ b: PrismBand) -> some View {
        let color = PrismPalette.color(i)
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .center, spacing: 14) {
                VStack(spacing: 6) {
                    Text("\(i + 1)").font(.system(size: 15, weight: .heavy, design: .rounded)).foregroundStyle(Color.black.opacity(0.85))
                        .frame(width: 30, height: 30).background(Circle().fill(b.enabled ? color : Color.gray.opacity(0.4)))
                    PrismToggle(title: "ON", on: b.enabled, color: color) { model.setBand(i, "ON") { $0.enabled.toggle() } }
                }
                VStack(alignment: .leading, spacing: 6) {
                    Menu {
                        ForEach(PrismShape.allCases, id: \.self) { s in
                            Button(s.label) { model.setBand(i, "SHAPE") { $0.shape = s } }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            PrismShapeIcon(shape: b.shape).stroke(color, lineWidth: 1.6).frame(width: 30, height: 16)
                            Text(b.shape.label).font(Hardware.label(10)).foregroundStyle(Hardware.cream)
                            Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(Hardware.dim)
                        }
                        .padding(.horizontal, 8).padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 4).fill(Hardware.Art.glass))
                    }
                    if b.shape.hasSlope {
                        Menu {
                            ForEach(PrismBand.slopes, id: \.self) { s in
                                Button("\(s) dB/oct") { model.setBand(i, "SLOPE") { $0.slope = s } }
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Text("\(b.slope) dB/oct").font(Hardware.label(10)).foregroundStyle(Hardware.cream)
                                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(Hardware.dim)
                            }
                            .padding(.horizontal, 8).padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 4).fill(Hardware.Art.glass))
                        }
                    }
                    PrismSegment(title: nil, options: PrismPlacement.allCases.map(\.short), selected: b.placement.rawValue) { v in
                        model.setBand(i, "PLACE") { $0.placement = PrismPlacement(rawValue: v) ?? .stereo }
                    }
                }
                PrismDial(label: "FREQ", value: b.frequency, range: PrismBand.minFrequency...PrismBand.maxFrequency, logarithmic: true,
                          defaultValue: 1000, format: PrismEQModel.hz, color: color) { v in model.setBand(i, "FREQ") { $0.frequency = v } }
                if b.shape.hasGain {
                    PrismDial(label: "GAIN", value: b.gain, range: -PrismBand.maxGain...PrismBand.maxGain, logarithmic: false,
                              defaultValue: 0, format: PrismEQModel.db, color: color) { v in model.setBand(i, "GAIN") { $0.gain = v } }
                }
                PrismDial(label: b.shape.hasSlope ? "RESO" : "Q", value: b.q, range: PrismBand.minQ...PrismBand.maxQ, logarithmic: true,
                          defaultValue: b.shape == .bell || b.shape == .notch || b.shape == .bandPass ? 1 : 0.707,
                          format: PrismEQModel.q, color: color) { v in model.setBand(i, "Q") { $0.q = v } }
                if b.shape.hasGain {
                    Divider().frame(height: 70).overlay(Hardware.seam)
                    VStack(spacing: 6) {
                        PrismToggle(title: "DYNAMIC", on: b.dynamic, color: Hardware.amber) { model.setBand(i, "DYN") { $0.dynamic.toggle() } }
                        EngravedLabel(text: b.dynamicRange < 0 ? "CUTS WHEN LOUD" : "LIFTS WHEN LOUD", size: 7, color: Hardware.dim)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        // What the detector hears: the band's own input or the sidechain.
                        PrismSegment(title: "KEY", options: ["IN", "EXT"], selected: b.externalKey ? 1 : 0) { v in
                            model.setBand(i, "KEY") { $0.externalKey = v == 1 }
                        }
                        EngravedLabel(text: !b.externalKey ? "OWN SIGNAL" : (keyLive ? "SIDECHAIN" : "NO KEY YET"), size: 7,
                                      color: b.externalKey && !keyLive ? Hardware.ledRed : Hardware.dim)
                    }
                    .opacity(b.dynamic ? 1 : 0.45)
                    PrismDial(label: "THRESH", value: b.threshold, range: -80...0, logarithmic: false, defaultValue: -30,
                              format: { String(format: "%.1f dB", $0) }, color: b.dynamic ? Hardware.amber : Hardware.dim) { v in
                        model.setBand(i, "THRESH") { $0.threshold = v }
                    }
                    .opacity(b.dynamic ? 1 : 0.45)
                    PrismDial(label: "RANGE", value: b.dynamicRange, range: -24...24, logarithmic: false, defaultValue: -6,
                              format: PrismEQModel.db, color: b.dynamic ? Hardware.amber : Hardware.dim) { v in
                        model.setBand(i, "RANGE") { $0.dynamicRange = v }
                    }
                    .opacity(b.dynamic ? 1 : 0.45)
                }
                Divider().frame(height: 70).overlay(Hardware.seam)
                PrismSoloButton(model: model, band: i)
                Button { model.removeBand(i) } label: {
                    VStack(spacing: 3) {
                        Image(systemName: "trash").font(.system(size: 16, weight: .semibold))
                        Text("DELETE").font(Hardware.label(8))
                    }
                    .foregroundStyle(Hardware.ledRed)
                    .frame(width: 56, height: 52)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Hardware.Art.glass))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
        }
    }
}

/// Hold to hear only this band's frequency range.
private struct PrismSoloButton: View {
    @ObservedObject var model: PrismEQModel
    let band: Int
    var body: some View {
        let on = model.soloBand == band
        VStack(spacing: 3) {
            Image(systemName: "headphones").font(.system(size: 16, weight: .semibold))
            Text("HOLD SOLO").font(Hardware.label(8))
        }
        .foregroundStyle(on ? Color.black : Hardware.amber)
        .frame(width: 66, height: 52)
        .background(RoundedRectangle(cornerRadius: 5).fill(on ? Hardware.amber : Hardware.Art.glass))
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { _ in model.setSolo(band) }
            .onEnded { _ in model.setSolo(nil) })
        .onDisappear { if model.soloBand == band { model.setSolo(nil) } }
    }
}

// MARK: - Small controls

/// A knob: drag up/down or round it (slow for fine), double-tap for the default.
struct PrismDial: View {
    let label: String
    let value: Double
    let range: ClosedRange<Double>
    let logarithmic: Bool
    let defaultValue: Double
    let format: (Double) -> String
    var color: Color = Hardware.amber
    let onChange: (Double) -> Void
    @Environment(\.prismGesture) private var gesture

    private func norm(_ v: Double) -> Double {
        let c = min(max(v, range.lowerBound), range.upperBound)
        if logarithmic { return log(c / range.lowerBound) / log(range.upperBound / range.lowerBound) }
        return (c - range.lowerBound) / (range.upperBound - range.lowerBound)
    }
    private func denorm(_ t: Double) -> Double {
        let u = min(max(t, 0), 1)
        if logarithmic { return range.lowerBound * pow(range.upperBound / range.lowerBound, u) }
        return range.lowerBound + u * (range.upperBound - range.lowerBound)
    }

    var body: some View {
        let t = norm(value)
        VStack(spacing: 3) {
            ZStack {
                Circle().fill(Hardware.Art.glass)
                Circle().trim(from: 0.125, to: 0.875).stroke(Color.white.opacity(0.12), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(90))
                Circle().trim(from: 0.125, to: 0.125 + 0.75 * t).stroke(color, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(90))
                Capsule().fill(Hardware.cream).frame(width: 2.5, height: 12).offset(y: -9)
                    .rotationEffect(.degrees(-135 + 270 * t))
            }
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            // A virtual knob: click / touch and slide up / down, Shift for fine, double-tap for the default.
            .knobTurn(value: t, travel: 220,
                      onBegin: { gesture(true) },
                      onChange: { onChange(denorm($0)) },
                      onEnd: { gesture(false) },
                      onDoubleTap: { gesture(false); onChange(defaultValue) })
            EngravedLabel(text: label, size: 8, color: Hardware.dim)
            Text(format(value)).font(Hardware.readout(10)).foregroundStyle(Hardware.cream).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(width: 66)
    }
}

private struct PrismSegment: View {
    let title: String?
    let options: [String]
    let selected: Int
    let onSelect: (Int) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let title { EngravedLabel(text: title, size: 7, color: Hardware.dim) }
            HStack(spacing: 2) {
                ForEach(options.indices, id: \.self) { k in
                    Button { onSelect(k) } label: {
                        Text(options[k]).font(Hardware.label(9))
                            .foregroundStyle(k == selected ? Color.black.opacity(0.85) : Hardware.cream)
                            .frame(minWidth: 26).padding(.horizontal, 5).padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 3).fill(k == selected ? Hardware.amber : Hardware.Art.glass))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

private struct PrismToggle: View {
    let title: String
    let on: Bool
    let color: Color
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Circle().fill(on ? color : color.opacity(0.15)).frame(width: 8, height: 8)
                Text(title).font(Hardware.label(9)).foregroundStyle(Hardware.cream)
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 4).fill(Hardware.Art.glass))
        }
        .buttonStyle(.plain)
    }
}

/// A small drawing of each filter shape (for menus and chips).
struct PrismShapeIcon: Shape {
    let shape: PrismShape
    func path(in r: CGRect) -> Path {
        var p = Path()
        let w = r.width, h = r.height, x0 = r.minX, y0 = r.minY
        let mid = y0 + h * 0.6, top = y0 + h * 0.1, bottom = y0 + h * 0.95
        switch shape {
        case .bell:
            p.move(to: CGPoint(x: x0, y: mid))
            p.addCurve(to: CGPoint(x: x0 + w / 2, y: top), control1: CGPoint(x: x0 + w * 0.3, y: mid), control2: CGPoint(x: x0 + w * 0.38, y: top))
            p.addCurve(to: CGPoint(x: x0 + w, y: mid), control1: CGPoint(x: x0 + w * 0.62, y: top), control2: CGPoint(x: x0 + w * 0.7, y: mid))
        case .lowShelf:
            p.move(to: CGPoint(x: x0, y: top))
            p.addLine(to: CGPoint(x: x0 + w * 0.3, y: top))
            p.addCurve(to: CGPoint(x: x0 + w * 0.7, y: mid), control1: CGPoint(x: x0 + w * 0.5, y: top), control2: CGPoint(x: x0 + w * 0.5, y: mid))
            p.addLine(to: CGPoint(x: x0 + w, y: mid))
        case .highShelf:
            p.move(to: CGPoint(x: x0, y: mid))
            p.addLine(to: CGPoint(x: x0 + w * 0.3, y: mid))
            p.addCurve(to: CGPoint(x: x0 + w * 0.7, y: top), control1: CGPoint(x: x0 + w * 0.5, y: mid), control2: CGPoint(x: x0 + w * 0.5, y: top))
            p.addLine(to: CGPoint(x: x0 + w, y: top))
        case .lowCut:
            p.move(to: CGPoint(x: x0 + w * 0.1, y: bottom))
            p.addCurve(to: CGPoint(x: x0 + w * 0.5, y: mid), control1: CGPoint(x: x0 + w * 0.3, y: mid), control2: CGPoint(x: x0 + w * 0.35, y: mid))
            p.addLine(to: CGPoint(x: x0 + w, y: mid))
        case .highCut:
            p.move(to: CGPoint(x: x0, y: mid))
            p.addLine(to: CGPoint(x: x0 + w * 0.5, y: mid))
            p.addCurve(to: CGPoint(x: x0 + w * 0.9, y: bottom), control1: CGPoint(x: x0 + w * 0.65, y: mid), control2: CGPoint(x: x0 + w * 0.7, y: mid))
        case .notch:
            p.move(to: CGPoint(x: x0, y: top + h * 0.2))
            p.addLine(to: CGPoint(x: x0 + w * 0.4, y: top + h * 0.2))
            p.addLine(to: CGPoint(x: x0 + w * 0.5, y: bottom))
            p.addLine(to: CGPoint(x: x0 + w * 0.6, y: top + h * 0.2))
            p.addLine(to: CGPoint(x: x0 + w, y: top + h * 0.2))
        case .bandPass:
            p.move(to: CGPoint(x: x0, y: bottom))
            p.addCurve(to: CGPoint(x: x0 + w / 2, y: top), control1: CGPoint(x: x0 + w * 0.35, y: bottom), control2: CGPoint(x: x0 + w * 0.4, y: top))
            p.addCurve(to: CGPoint(x: x0 + w, y: bottom), control1: CGPoint(x: x0 + w * 0.6, y: top), control2: CGPoint(x: x0 + w * 0.65, y: bottom))
        case .tiltShelf:
            p.move(to: CGPoint(x: x0, y: bottom - h * 0.1))
            p.addLine(to: CGPoint(x: x0 + w, y: top))
        }
        return p
    }
}
