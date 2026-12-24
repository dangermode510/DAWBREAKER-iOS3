// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Q-Sampler's drawers: Pitch, Filter, Amp, LFO 1, LFO 2, Matrix
//
// The keys along the face's foot open one drawer under the waveform (the same key or its ✕
// closes it). Each drawer is a graph on the left and its controls on the right: ring knobs on
// top, value boxes, menus and switches under them. The graphs draw the voices' own laws
// (`QSGraph`), never a picture: the envelopes' linear attack and falling decay and release, the
// pitch envelope's fall, the filter's real response, the LFO's wave at its phase and amount.
// The envelope, pitch and filter graphs take a drag on their points, one undo step a drag.

enum QSDrawer: Int, CaseIterable, Identifiable {
    case pitch, filter, amp, lfo1, lfo2, matrix
    var id: Int { rawValue }
    var title: String { ["Pitch", "Filter", "Amp", "LFO 1", "LFO 2", "Matrix"][rawValue] }
    /// The key's underline: modulation is violet, the rest the wave's colour.
    var tint: Color { self == .lfo1 || self == .lfo2 || self == .matrix ? QSLook.mod : QSLook.wave }
}

/// The open drawer, with its title row (a power key where the section has one) and ✕.
struct QSDrawerPanel: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var sampler: QuickSamplerInstance
    let drawer: QSDrawer
    let close: () -> Void
    /// Filter: the graph shows the response (false) or the envelope (true).
    @State private var filterEnvelope = false

    var body: some View {
        let p = sampler.patch
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Hardware.Face.textPrimary)
                if let lfo = lfoPath {
                    let on = p[keyPath: lfo].on
                    Button { sampler.update("\(drawer.title) On", { $0[keyPath: lfo].on ? "ON" : "OFF" }) { $0[keyPath: lfo].on.toggle() } } label: {
                        Image(systemName: "power").font(.system(size: 14, weight: .bold))
                            .foregroundStyle(on ? QSLook.mod : Hardware.Face.textSecondary)
                            .frame(width: 44, height: 30).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(drawer.title) \(on ? "on" : "off")")
                }
                Spacer(minLength: 0)
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Hardware.Face.textSecondary)
                        .frame(width: 44, height: 30).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close \(drawer.title)")
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 16) {
                    graph.frame(minWidth: 280, maxWidth: 420).frame(height: 116)
                    controls.frame(maxWidth: .infinity, alignment: .leading)
                }
                VStack(alignment: .leading, spacing: 12) {
                    graph.frame(height: 110)
                    ScrollView(.horizontal, showsIndicators: false) { controls }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Hardware.Face.strip))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(QSLook.edge, lineWidth: 1))
        .environmentObject(sampler)
    }

    private var title: String {
        drawer == .filter && filterEnvelope ? "Filter Envelope" : drawer.title
    }

    private var lfoPath: WritableKeyPath<QSPatch, QSLFO>? {
        switch drawer {
        case .lfo1: return \QSPatch.lfo1
        case .lfo2: return \QSPatch.lfo2
        default: return nil
        }
    }

    @ViewBuilder private var graph: some View {
        let p = sampler.patch
        switch drawer {
        case .pitch: QSPitchGraph(sampler: sampler)
        case .filter:
            ZStack(alignment: .topTrailing) {
                if filterEnvelope {
                    QSEnvelopeGraph(sampler: sampler, path: \QSPatch.filterEnv, stages: QSAuto.filterStages, name: "Filter Env", tint: QSLook.wave)
                } else {
                    QSFilterGraph(sampler: sampler)
                }
                Button { filterEnvelope.toggle() } label: {
                    Text(filterEnvelope ? "Response" : "Envelope").font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Hardware.Face.textPrimary)
                        .padding(.horizontal, 10).frame(height: 26)
                        .background(Capsule().fill(Hardware.Face.control))
                        .padding(6).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(filterEnvelope ? "Show the filter's response" : "Show the filter envelope")
            }
            .opacity(p.filterOn ? 1 : 0.5)
        case .amp: QSEnvelopeGraph(sampler: sampler, path: \QSPatch.ampEnv, stages: QSAuto.ampStages, name: "Amp Env", tint: QSLook.cue)
        case .lfo1: QSLFOGraph(lfo: p.lfo1, tempo: sampler.engine.hostTempo).opacity(p.lfo1.on ? 1 : 0.45)
        case .lfo2: QSLFOGraph(lfo: p.lfo2, tempo: sampler.engine.hostTempo).opacity(p.lfo2.on ? 1 : 0.45)
        case .matrix: EmptyView()
        }
    }

    @ViewBuilder private var controls: some View {
        switch drawer {
        case .pitch: QSPitchControls(sampler: sampler)
        case .filter: QSFilterControls(sampler: sampler)
        case .amp: QSAmpControls(sampler: sampler)
        case .lfo1: QSLFODrawer(sampler: sampler, path: \QSPatch.lfo1, name: "LFO 1", rate: .lfo1Rate, amount: .lfo1Amount)
        case .lfo2: QSLFODrawer(sampler: sampler, path: \QSPatch.lfo2, name: "LFO 2", rate: .lfo2Rate, amount: .lfo2Amount)
        case .matrix: QSMatrixTable(sampler: sampler)
        }
    }
}

// MARK: - Graph frame

/// A graph's dark well with a faint grid.
private struct QSGraphWell: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    var columns = 6
    var rows = 4

    var body: some View {
        Canvas { ctx, size in
            let line = GraphicsContext.Shading.color(Hardware.Face.divider.opacity(0.6))
            for i in 1..<columns {
                let x = (size.width * CGFloat(i) / CGFloat(columns)).rounded()
                ctx.fill(Path(CGRect(x: x, y: 0, width: 1, height: size.height)), with: line)
            }
            for i in 1..<rows {
                let y = (size.height * CGFloat(i) / CGFloat(rows)).rounded()
                ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 1)), with: line)
            }
        }
        .background(RoundedRectangle(cornerRadius: 8).fill(Hardware.Face.glass))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(QSLook.edge, lineWidth: 1))
        .allowsHitTesting(false)
    }
}

// MARK: - Envelope (Amp, Filter): drag its points

/// Each stage of the drawing gets up to this share of the width, its time on a log scale
/// (0.5 ms … 10 s), so short and long stages both read; the sustain gets a fixed share.
enum QSEnvelopeLayout {
    static let stageShare: CGFloat = 0.27
    static let sustainShare: CGFloat = 0.16
    static let shortest = 0.0005, longest = 10.0

    static func width(_ t: Double) -> CGFloat {
        let x = log(1 + max(t, 0) / shortest) / log(1 + longest / shortest)
        return CGFloat(min(max(x, 0), 1)) * stageShare
    }
    static func time(_ w: CGFloat) -> Double {
        let x = Double(min(max(w / stageShare, 0), 1))
        return shortest * (exp(x * log(1 + longest / shortest)) - 1)
    }
}

struct QSEnvelopeGraph: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    /// A two-finger trackpad / mouse scroll passing over never takes this drag (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    @ObservedObject var sampler: QuickSamplerInstance
    let path: WritableKeyPath<QSPatch, QSEnvelope>
    let stages: QSAuto.Stages
    let name: String
    let tint: Color
    @State private var dragging: Point? = nil

    enum Point { case attack, decay, sustain, release }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let e = sampler.patch[keyPath: path]
            let pts = points(e, size)
            ZStack {
                QSGraphWell()
                Canvas { ctx, sz in
                    var line = Path()
                    let inset = pts.inset
                    line.move(to: CGPoint(x: inset, y: pts.bottom))
                    line.addLine(to: pts.a)
                    // Decay: falls toward the sustain level, the voice's curve.
                    let steps = 24
                    for i in 1...steps {
                        let f = Double(i) / Double(steps)
                        let level = QSGraph.decay(from: 1, to: e.sustain, t: f * e.decay, time: e.decay)
                        line.addLine(to: CGPoint(x: pts.a.x + (pts.d.x - pts.a.x) * CGFloat(f), y: pts.y(level)))
                    }
                    line.addLine(to: pts.s)
                    for i in 1...steps {
                        let f = Double(i) / Double(steps)
                        let level = QSGraph.decay(from: e.sustain, to: 0, t: f * e.release, time: e.release)
                        line.addLine(to: CGPoint(x: pts.s.x + (pts.r.x - pts.s.x) * CGFloat(f), y: pts.y(level)))
                    }
                    ctx.stroke(line, with: .color(tint), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
                    for (pt, which) in [(pts.a, Point.attack), (pts.d, .decay), (pts.s, .sustain)] {
                        let r: CGFloat = dragging == which ? 6 : 4.5
                        ctx.fill(Path(ellipseIn: CGRect(x: pt.x - r, y: pt.y - r, width: 2 * r, height: 2 * r)), with: .color(tint))
                    }
                    for (label, x) in [("A", (inset + pts.a.x) / 2), ("D", (pts.a.x + pts.d.x) / 2), ("S", (pts.d.x + pts.s.x) / 2), ("R", (pts.s.x + pts.r.x) / 2)] {
                        ctx.draw(Text(label).font(.system(size: 9, weight: .semibold)).foregroundColor(Hardware.Face.textSecondary),
                                 at: CGPoint(x: x, y: sz.height - 8))
                    }
                }
                .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { g in
                    guard pressGate.admit(g.startLocation) else { return }
                    if dragging == nil {
                        dragging = nearest(g.startLocation, pts)
                        sampler.beginGesture()
                    }
                    if let d = dragging { move(d, to: g.location, pts) }
                }
                .onEnded { g in
                    guard pressGate.end(g.startLocation) else { return }
                    dragging = nil
                    sampler.endGesture()
                })
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(name) graph")
            .accessibilityValue("Attack \(stages.attack.spec.formatted(e.attack)), decay \(stages.decay.spec.formatted(e.decay)), sustain \(stages.sustain.spec.formatted(e.sustain)), release \(stages.release.spec.formatted(e.release))")
            .frame(width: size.width, height: size.height)
        }
    }

    struct Points {
        var a, d, s, r: CGPoint
        var top, bottom, inset: CGFloat
        func y(_ level: Double) -> CGFloat { bottom - (bottom - top) * CGFloat(min(max(level, 0), 1)) }
    }

    private func points(_ e: QSEnvelope, _ size: CGSize) -> Points {
        let inset: CGFloat = 12, top: CGFloat = 12, bottom = size.height - 18
        let w = size.width - 2 * inset
        func y(_ l: Double) -> CGFloat { bottom - (bottom - top) * CGFloat(min(max(l, 0), 1)) }
        let ax = inset + QSEnvelopeLayout.width(e.attack) * w
        let dx = ax + QSEnvelopeLayout.width(e.decay) * w
        let sx = dx + QSEnvelopeLayout.sustainShare * w
        let rx = sx + QSEnvelopeLayout.width(e.release) * w
        return Points(a: CGPoint(x: ax, y: top), d: CGPoint(x: dx, y: y(e.sustain)), s: CGPoint(x: sx, y: y(e.sustain)),
                      r: CGPoint(x: rx, y: bottom), top: top, bottom: bottom, inset: inset)
    }

    private func nearest(_ p: CGPoint, _ pts: Points) -> Point {
        let all: [(Point, CGPoint)] = [(.attack, pts.a), (.decay, pts.d), (.sustain, pts.s), (.release, pts.r)]
        return all.min { hypot($0.1.x - p.x, $0.1.y - p.y) < hypot($1.1.x - p.x, $1.1.y - p.y) }!.0
    }

    private func move(_ point: Point, to p: CGPoint, _ pts: Points) {
        let path = self.path
        let env = sampler.patch[keyPath: path]
        // Points per unit of the layout's time width (the graph's x scale).
        let full = (pts.r.x - pts.inset) / max(QSEnvelopeLayout.width(env.attack) + QSEnvelopeLayout.width(env.decay)
                                             + QSEnvelopeLayout.sustainShare + QSEnvelopeLayout.width(env.release), 0.0001)
        let level = Double((pts.bottom - p.y) / max(pts.bottom - pts.top, 1))
        let s = stages
        func clamp(_ a: QSAuto, _ v: Double) -> Double { min(max(v, a.spec.minimum), a.spec.maximum) }
        switch point {
        case .attack:
            let t = clamp(s.attack, QSEnvelopeLayout.time((p.x - pts.inset) / full))
            sampler.update("\(name) Attack", { s.attack.spec.formatted($0[keyPath: path].attack) }) { $0[keyPath: path].attack = t }
        case .decay:
            let t = clamp(s.decay, QSEnvelopeLayout.time((p.x - pts.a.x) / full))
            let sus = min(max(level, 0), 1)
            sampler.update("\(name) Decay", { s.decay.spec.formatted($0[keyPath: path].decay) }) { $0[keyPath: path].decay = t; $0[keyPath: path].sustain = sus }
        case .sustain:
            let sus = min(max(level, 0), 1)
            sampler.update("\(name) Sustain", { s.sustain.spec.formatted($0[keyPath: path].sustain) }) { $0[keyPath: path].sustain = sus }
        case .release:
            let t = clamp(s.release, QSEnvelopeLayout.time((p.x - pts.s.x) / full))
            sampler.update("\(name) Release", { s.release.spec.formatted($0[keyPath: path].release) }) { $0[keyPath: path].release = t }
        }
    }
}

// MARK: - Filter response: drag the cutoff point (sideways) and its resonance (up / down)

struct QSFilterGraph: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @State private var pressGate = PressGate()
    @ObservedObject var sampler: QuickSamplerInstance
    @State private var from: (cutoff: Double, resonance: Double)? = nil

    static let lowHz = 20.0, highHz = 20_000.0, topDB = 18.0, bottomDB = -36.0

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let p = sampler.patch
            let rate = sampler.currentSampleRate
            ZStack {
                QSGraphWell(columns: 3, rows: 3)
                Canvas { ctx, sz in
                    let n = 96
                    func x(_ hz: Double) -> CGFloat { CGFloat(log(hz / Self.lowHz) / log(Self.highHz / Self.lowHz)) * sz.width }
                    func y(_ db: Double) -> CGFloat {
                        let t = (min(max(db, Self.bottomDB), Self.topDB) - Self.topDB) / (Self.bottomDB - Self.topDB)
                        return 8 + CGFloat(t) * (sz.height - 26)
                    }
                    var curve = Path()
                    for i in 0...n {
                        let hz = Self.lowHz * pow(Self.highHz / Self.lowHz, Double(i) / Double(n))
                        let db = QSGraph.filterDB(p.filterType, cutoff: p.cutoff, resonance: p.resonance, hz: hz, sampleRate: rate)
                        let pt = CGPoint(x: x(hz), y: y(db))
                        if i == 0 { curve.move(to: pt) } else { curve.addLine(to: pt) }
                    }
                    var fill = curve
                    fill.addLine(to: CGPoint(x: sz.width, y: sz.height - 18)); fill.addLine(to: CGPoint(x: 0, y: sz.height - 18)); fill.closeSubpath()
                    ctx.fill(fill, with: .color(QSLook.wave.opacity(0.16)))
                    ctx.stroke(curve, with: .color(QSLook.wave), lineWidth: 2)
                    // The cutoff point, at its level on the curve.
                    let cdb = QSGraph.filterDB(p.filterType, cutoff: p.cutoff, resonance: p.resonance, hz: p.cutoff, sampleRate: rate)
                    let c = CGPoint(x: x(p.cutoff), y: y(cdb))
                    ctx.fill(Path(ellipseIn: CGRect(x: c.x - 5, y: c.y - 5, width: 10, height: 10)), with: .color(QSLook.wave))
                    ctx.stroke(Path(ellipseIn: CGRect(x: c.x - 5, y: c.y - 5, width: 10, height: 10)), with: .color(Hardware.Face.textPrimary), lineWidth: 1)
                    for (label, hz) in [("20", 20.0), ("100", 100.0), ("1k", 1000.0), ("10k", 10_000.0), ("20k", 20_000.0)] {
                        let lx = min(max(x(hz), 10), sz.width - 12)
                        ctx.draw(Text(label).font(.system(size: 9)).foregroundColor(Hardware.Face.textSecondary), at: CGPoint(x: lx, y: sz.height - 8))
                    }
                }
                .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1)
                .onChanged { g in
                    guard pressGate.admit(g.startLocation), size.width > 0 else { return }
                    if from == nil { from = (sampler.patch.cutoff, sampler.patch.resonance); sampler.beginGesture() }
                    guard let start = from else { return }
                    let octaves = log2(Self.highHz / Self.lowHz)
                    let cutoff = min(max(start.cutoff * pow(2, Double(g.translation.width / size.width) * octaves), 20), 20_000)
                    let res = min(max(start.resonance - Double(g.translation.height / max(size.height, 1)), 0), 1)
                    sampler.update("Cutoff", { QSAuto.cutoff.spec.formatted($0.cutoff) }) { $0.cutoff = cutoff; $0.resonance = res }
                }
                .onEnded { g in
                    guard pressGate.end(g.startLocation) else { return }
                    from = nil
                    sampler.endGesture()
                })
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Filter response")
            .accessibilityValue("\(p.filterType.title), cutoff \(QSAuto.cutoff.spec.formatted(p.cutoff)), resonance \(QSAuto.resonance.spec.formatted(p.resonance))")
        }
    }
}

// MARK: - Pitch envelope: drag the start (depth) and the end (time)

struct QSPitchGraph: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @State private var pressGate = PressGate()
    @ObservedObject var sampler: QuickSamplerInstance
    @State private var dragging: Bool? = nil     // true: depth, false: time

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let p = sampler.patch
            let g = geometry(size)
            ZStack {
                QSGraphWell(columns: 6, rows: 2)
                Canvas { ctx, sz in
                    var line = Path()
                    line.move(to: CGPoint(x: g.left, y: g.y(p.pitchEnvDepth)))
                    line.addLine(to: CGPoint(x: g.start, y: g.y(p.pitchEnvDepth)))
                    let steps = 32
                    for i in 1...steps {
                        let f = Double(i) / Double(steps)
                        let st = QSGraph.pitchEnvelope(depth: p.pitchEnvDepth, time: p.pitchEnvTime, t: f * p.pitchEnvTime)
                        line.addLine(to: CGPoint(x: g.start + (g.end - g.start) * CGFloat(f), y: g.y(st)))
                    }
                    line.addLine(to: CGPoint(x: sz.width - 12, y: g.y(0)))
                    ctx.stroke(line, with: .color(QSLook.wave), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
                    for (pt, lit) in [(CGPoint(x: g.start, y: g.y(p.pitchEnvDepth)), dragging == true), (CGPoint(x: g.end, y: g.y(0)), dragging == false)] {
                        let r: CGFloat = lit ? 6 : 4.5
                        ctx.fill(Path(ellipseIn: CGRect(x: pt.x - r, y: pt.y - r, width: 2 * r, height: 2 * r)), with: .color(QSLook.wave))
                    }
                    ctx.draw(Text("Depth").font(.system(size: 9)).foregroundColor(Hardware.Face.textSecondary), at: CGPoint(x: g.start + 4, y: sz.height - 8))
                    ctx.draw(Text("Time").font(.system(size: 9)).foregroundColor(Hardware.Face.textSecondary), at: CGPoint(x: g.end, y: sz.height - 8))
                }
                .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { d in
                    guard pressGate.admit(d.startLocation) else { return }
                    if dragging == nil {
                        let depthPt = CGPoint(x: g.start, y: g.y(p.pitchEnvDepth)), timePt = CGPoint(x: g.end, y: g.y(0))
                        dragging = hypot(d.startLocation.x - depthPt.x, d.startLocation.y - depthPt.y) <= hypot(d.startLocation.x - timePt.x, d.startLocation.y - timePt.y)
                        sampler.beginGesture()
                    }
                    if dragging == true {
                        let st = min(max(g.semitones(d.location.y).rounded(), -48), 48)
                        sampler.update("Pitch Env Depth", { QSAuto.pitchEnvDepth.spec.formatted($0.pitchEnvDepth) }) { $0.pitchEnvDepth = st }
                    } else {
                        let t = g.time(d.location.x)
                        sampler.update("Pitch Env Time", { QSAuto.pitchEnvTime.spec.formatted($0.pitchEnvTime) }) { $0.pitchEnvTime = t }
                    }
                }
                .onEnded { d in
                    guard pressGate.end(d.startLocation) else { return }
                    dragging = nil
                    sampler.endGesture()
                })
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Pitch envelope")
            .accessibilityValue("Depth \(QSAuto.pitchEnvDepth.spec.formatted(p.pitchEnvDepth)), time \(QSAuto.pitchEnvTime.spec.formatted(p.pitchEnvTime))")
        }
    }

    /// The drawing's frame: ±48 st up and down, the time on a log scale (1 ms … 5 s).
    struct Geometry {
        var left: CGFloat, start: CGFloat, end: CGFloat, mid: CGFloat, half: CGFloat, span: CGFloat
        func y(_ st: Double) -> CGFloat { mid - half * CGFloat(min(max(st, -48), 48) / 48) }
        func semitones(_ y: CGFloat) -> Double { Double((mid - y) / max(half, 1)) * 48 }
        func time(_ x: CGFloat) -> Double {
            let f = Double(min(max((x - start) / max(span, 1), 0), 1))
            return 0.001 * pow(5 / 0.001, f)
        }
    }

    private func geometry(_ size: CGSize) -> Geometry {
        let left: CGFloat = 12, start = left + size.width * 0.12, span = size.width * 0.72
        let f = log(max(sampler.patch.pitchEnvTime, 0.001) / 0.001) / log(5 / 0.001)
        let end = start + span * CGFloat(min(max(f, 0), 1))
        return Geometry(left: left, start: start, end: end, mid: (size.height - 16) / 2 + 4, half: (size.height - 32) / 2, span: span)
    }
}

// MARK: - LFO wave

/// Two cycles of the LFO at its phase: the shape faint at full depth, bright at its amount, the
/// fade-in rising across it when it is shorter than the two cycles.
struct QSLFOGraph: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let lfo: QSLFO
    let tempo: Double

    var body: some View {
        ZStack {
            QSGraphWell(columns: 8, rows: 2)
            Canvas { ctx, size in
                let left: CGFloat = 12, right = size.width - 12, mid = size.height / 2, half = size.height / 2 - 14
                let rate = lfo.sync ? 1 / max(QSDivision.beats(lfo.division) * 60 / max(tempo, 1), 0.0001) : lfo.rateHz
                let seconds = 2 / max(rate, 0.0001)
                let n = 240
                func shape(_ depth: Double) -> Path {
                    var path = Path()
                    for i in 0...n {
                        let f = Double(i) / Double(n)
                        let phase = f * 2 + lfo.phase / 360
                        let step = Int(floor(phase * (lfo.wave == .noise ? 16 : 1)))
                        let hold = Self.random(step)
                        let fade = lfo.fadeIn > 0 ? min(f * seconds / lfo.fadeIn, 1) : 1
                        let v = QSGraph.lfo(lfo.wave, phase: phase, hold: hold) * depth * fade
                        let pt = CGPoint(x: left + (right - left) * CGFloat(f), y: mid - half * CGFloat(v))
                        if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
                    }
                    return path
                }
                ctx.stroke(shape(1), with: .color(QSLook.mod.opacity(0.28)), lineWidth: 1.5)
                ctx.stroke(shape(lfo.amount), with: .color(QSLook.mod), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
                ctx.draw(Text("+1").font(.system(size: 9)).foregroundColor(Hardware.Face.textSecondary), at: CGPoint(x: left + 6, y: 10))
                ctx.draw(Text("−1").font(.system(size: 9)).foregroundColor(Hardware.Face.textSecondary), at: CGPoint(x: left + 6, y: size.height - 10))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("LFO wave")
        .accessibilityValue("\(lfo.wave.title), amount \(Int((lfo.amount * 100).rounded())) %")
    }

    /// A fixed run of steps for Sample & Hold and Noise (the drawing stays still between redraws).
    static func random(_ i: Int) -> Double {
        var x = UInt64(bitPattern: Int64(i &* 2_654_435_761 &+ 97))
        x ^= x >> 33; x &*= 0xff51afd7ed558ccd; x ^= x >> 33
        return Double(x % 2001) / 1000 - 1
    }
}

// MARK: - Controls

private struct QSPitchControls: View {
    @ObservedObject var sampler: QuickSamplerInstance

    var body: some View {
        let p = sampler.patch
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 18) {
                QSRing(.coarse, label: "Coarse", value: p.coarse, bipolar: true, whole: true) { v in
                    sampler.update("Coarse", { QSAuto.coarse.spec.formatted($0.coarse) }) { $0.coarse = v }
                }
                QSRing(.fine, label: "Fine", value: p.fine, bipolar: true) { v in
                    sampler.update("Fine", { QSAuto.fine.spec.formatted($0.fine) }) { $0.fine = v }
                }
                QSRing(.glide, label: "Glide", value: p.glide) { v in
                    sampler.update("Glide", { QSAuto.glide.spec.formatted($0.glide) }) { $0.glide = v }
                }
                QSRing(.pitchEnvDepth, label: "Depth", value: p.pitchEnvDepth, bipolar: true) { v in
                    sampler.update("Pitch Env Depth", { QSAuto.pitchEnvDepth.spec.formatted($0.pitchEnvDepth) }) { $0.pitchEnvDepth = v }
                }
                QSRing(.pitchEnvTime, label: "Env time", value: p.pitchEnvTime) { v in
                    sampler.update("Pitch Env Time", { QSAuto.pitchEnvTime.spec.formatted($0.pitchEnvTime) }) { $0.pitchEnvTime = v }
                }
            }
            HStack(spacing: 8) {
                Menu {
                    ForEach(0...24, id: \.self) { n in
                        Button { sampler.update("Bend Range", { "\(Int($0.bendRange))" }) { $0.bendRange = Double(n) } } label: {
                            if Int(p.bendRange) == n { MenuCheckedLabel("\(n) st") } else { Text("\(n) st") }
                        }
                    }
                } label: {
                    QSPageKey(title: "Bend range \(Int(p.bendRange))", on: false, minWidth: 110) {}
                        .allowsHitTesting(false)
                }
                .accessibilityLabel("Bend range")
                .accessibilityValue("\(Int(p.bendRange)) semitones")
                QSSmallKey(title: "Key tracking", on: p.keyTracking) {
                    sampler.update("Key Tracking", { $0.keyTracking ? "ON" : "OFF" }) { $0.keyTracking.toggle() }
                }
            }
        }
    }
}

private struct QSFilterControls: View {
    @ObservedObject var sampler: QuickSamplerInstance

    var body: some View {
        let p = sampler.patch
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 18) {
                QSRing(.cutoff, label: "Cutoff", value: p.cutoff) { v in
                    sampler.update("Cutoff", { QSAuto.cutoff.spec.formatted($0.cutoff) }) { $0.cutoff = v }
                }
                QSRing(.resonance, label: "Resonance", value: p.resonance) { v in
                    sampler.update("Resonance", { QSAuto.resonance.spec.formatted($0.resonance) }) { $0.resonance = v }
                }
                QSRing(.drive, label: "Drive", value: p.drive) { v in
                    sampler.update("Drive", { QSAuto.drive.spec.formatted($0.drive) }) { $0.drive = v }
                }
                QSRing(.filterKeyTracking, label: "Key track", value: p.filterKeyTracking) { v in
                    sampler.update("Filter Key Track", { QSAuto.filterKeyTracking.spec.formatted($0.filterKeyTracking) }) { $0.filterKeyTracking = v }
                }
                QSRing(.filterEnvDepth, label: "Env depth", value: p.filterEnvDepth, bipolar: true) { v in
                    sampler.update("Filter Env Depth", { QSAuto.filterEnvDepth.spec.formatted($0.filterEnvDepth) }) { $0.filterEnvDepth = v }
                }
            }
            .opacity(p.filterOn ? 1 : 0.5)
            HStack(alignment: .bottom, spacing: 8) {
                QSStageBoxes(sampler: sampler, path: \QSPatch.filterEnv, stages: QSAuto.filterStages, name: "Filter Env")
                Menu {
                    ForEach(QSFilterType.allCases, id: \.rawValue) { t in
                        Button { sampler.update("Filter Type", { $0.filterType.title }) { $0.filterType = t } } label: {
                            if p.filterType == t { MenuCheckedLabel(t.title) } else { Text(t.title) }
                        }
                    }
                } label: {
                    QSPageKey(title: p.filterType.title + " ⌄", on: true, minWidth: 116) {}.allowsHitTesting(false)
                }
                .accessibilityLabel("Filter type")
                .accessibilityValue(p.filterType.title)
                QSSmallKey(title: p.filterOn ? "Power On" : "Power Off", on: p.filterOn) {
                    sampler.update("Filter", { $0.filterOn ? "ON" : "OFF" }) { $0.filterOn.toggle() }
                }
            }
        }
    }
}

private struct QSAmpControls: View {
    @ObservedObject var sampler: QuickSamplerInstance

    var body: some View {
        let p = sampler.patch
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 18) {
                QSRing(.volume, label: "Volume", value: p.volume, tint: QSLook.cue) { v in
                    sampler.update("Volume", { QSAuto.volume.spec.formatted($0.volume) }) { $0.volume = v }
                }
                QSRing(.pan, label: "Pan", value: p.pan, bipolar: true, tint: QSLook.cue) { v in
                    sampler.update("Pan", { QSAuto.pan.spec.formatted($0.pan) }) { $0.pan = v }
                }
                QSRing(.velocitySensitivity, label: "Velocity", value: p.velocitySensitivity, tint: QSLook.cue) { v in
                    sampler.update("Velocity", { QSAuto.velocitySensitivity.spec.formatted($0.velocitySensitivity) }) { $0.velocitySensitivity = v }
                }
                QSRing(label: "Voices", text: p.voices == 1 ? "Mono" : "\(p.voices)", normalized: Double(p.voices - 1) / 31, tint: QSLook.cue,
                       defaultNormalized: 15.0 / 31, step: 1.0 / 31) { n in
                    let v = Int((n * 31).rounded()) + 1
                    sampler.update("Voices", { $0.voices == 1 ? "MONO" : "\($0.voices)" }) { $0.voices = v }
                }
            }
            QSStageBoxes(sampler: sampler, path: \QSPatch.ampEnv, stages: QSAuto.ampStages, name: "Amp Env")
        }
    }
}

/// An envelope's Attack · Decay · Sustain · Release as four drag boxes.
private struct QSStageBoxes: View {
    @ObservedObject var sampler: QuickSamplerInstance
    let path: WritableKeyPath<QSPatch, QSEnvelope>
    let stages: QSAuto.Stages
    let name: String

    var body: some View {
        let e = sampler.patch[keyPath: path]
        let path = self.path
        let s = stages
        HStack(spacing: 8) {
            QSStageBox(s.attack, caption: "A", value: e.attack) { v in
                sampler.update("\(name) Attack", { s.attack.spec.formatted($0[keyPath: path].attack) }) { $0[keyPath: path].attack = v }
            }
            QSStageBox(s.decay, caption: "D", value: e.decay) { v in
                sampler.update("\(name) Decay", { s.decay.spec.formatted($0[keyPath: path].decay) }) { $0[keyPath: path].decay = v }
            }
            QSStageBox(s.sustain, caption: "S", value: e.sustain) { v in
                sampler.update("\(name) Sustain", { s.sustain.spec.formatted($0[keyPath: path].sustain) }) { $0[keyPath: path].sustain = v }
            }
            QSStageBox(s.release, caption: "R", value: e.release) { v in
                sampler.update("\(name) Release", { s.release.spec.formatted($0[keyPath: path].release) }) { $0[keyPath: path].release = v }
            }
        }
        .frame(minWidth: 320)
    }
}

private struct QSLFODrawer: View {
    @ObservedObject var sampler: QuickSamplerInstance
    let path: WritableKeyPath<QSPatch, QSLFO>
    let name: String
    let rate: QSAuto
    let amount: QSAuto

    var body: some View {
        let l = sampler.patch[keyPath: path]
        let last = Double(QSDivision.names.count - 1)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 18) {
                if l.sync {
                    // Synced: the ring steps through the note values, slowest on the left.
                    QSRing(label: "Rate", text: QSDivision.names[l.division], normalized: Double(l.division) / last, tint: QSLook.mod,
                           defaultNormalized: 9 / last, step: 1 / last) { n in
                        let i = Int((n * last).rounded())
                        edit("Rate", { QSDivision.names[$0.division] }) { $0.division = i }
                    }
                } else {
                    QSRing(rate, label: "Rate", value: l.rateHz, tint: QSLook.mod) { v in
                        edit("Rate", { rate.spec.formatted($0.rateHz) }) { $0.rateHz = v }
                    }
                }
                QSRing(label: "Fade in", text: QSFormat.time(l.fadeIn), normalized: Self.fadeNorm(l.fadeIn), tint: QSLook.mod, defaultNormalized: 0) { n in
                    let v = Self.fadeTime(n)
                    edit("Fade In", { QSFormat.time($0.fadeIn) }) { $0.fadeIn = v }
                }
                QSRing(label: "Phase", text: QSFormat.degrees(l.phase), normalized: l.phase / 360, tint: QSLook.mod, defaultNormalized: 0) { n in
                    edit("Phase", { QSFormat.degrees($0.phase) }) { $0.phase = (n * 360).rounded() }
                }
                QSRing(amount, label: "Amount", value: l.amount, bipolar: true, tint: QSLook.mod) { v in
                    edit("Amount", { amount.spec.formatted($0.amount) }) { $0.amount = v }
                }
            }
            HStack(alignment: .bottom, spacing: 8) {
                QSMenuField(caption: "Wave", value: l.wave.title, width: 118) {
                    ForEach(QSWave.allCases, id: \.rawValue) { w in
                        Button { edit("Waveform", { $0.wave.title }) { $0.wave = w } } label: {
                            if l.wave == w { MenuCheckedLabel(w.title) } else { Text(w.title) }
                        }
                    }
                }
                QSMenuField(caption: "Via", value: l.via == .none ? "—" : l.via.title, width: 118) {
                    ForEach(QSVia.allCases, id: \.rawValue) { v in
                        Button { edit("Via", { $0.via.title }) { $0.via = v } } label: {
                            if l.via == v { MenuCheckedLabel(v.title) } else { Text(v.title) }
                        }
                    }
                }
                // Sample Start is a Mod Matrix target; the LFO's own target list is the voice's.
                QSMenuField(caption: "Target", value: l.target == .none ? "—" : l.target.title, width: 118) {
                    ForEach(QSModTarget.allCases.filter { $0 != .sampleStart }, id: \.rawValue) { t in
                        Button { edit("Target", { $0.target.title }) { $0.target = t } } label: {
                            if l.target == t { MenuCheckedLabel(t.title) } else { Text(t.title) }
                        }
                    }
                }
                QSSmallKey(title: "Sync", on: l.sync, tint: QSLook.mod) { edit("Sync", { $0.sync ? "ON" : "OFF" }) { $0.sync.toggle() } }
                QSSmallKey(title: l.poly ? "Poly" : "Mono", on: true, tint: QSLook.mod) { edit("Voices", { $0.poly ? "POLY" : "MONO" }) { $0.poly.toggle() } }
                QSSmallKey(title: "Key trigger", on: l.keyTrigger, tint: QSLook.mod) { edit("Key Trigger", { $0.keyTrigger ? "ON" : "OFF" }) { $0.keyTrigger.toggle() } }
            }
        }
        .opacity(l.on ? 1 : 0.55)
    }

    /// Fade In 0 … 10 s on a square-law ring (fine near 0).
    static func fadeNorm(_ s: Double) -> Double { (min(max(s, 0), 10) / 10).squareRoot() }
    static func fadeTime(_ n: Double) -> Double { (min(max(n, 0), 1) * min(max(n, 0), 1) * 10 * 100).rounded() / 100 }

    private func edit(_ control: String, _ value: @escaping (QSLFO) -> String, _ body: (inout QSLFO) -> Void) {
        let path = self.path
        sampler.update("\(name) \(control)", { value($0[keyPath: path]) }) { body(&$0[keyPath: path]) }
    }
}

/// The four Mod Matrix slots: Source, Via, Target, and a bipolar Amount bar.
private struct QSMatrixTable: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var sampler: QuickSamplerInstance

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 10) {
                QSLook.caption("#").frame(width: 18)
                QSLook.caption("Source").frame(maxWidth: .infinity, alignment: .leading)
                QSLook.caption("Via").frame(maxWidth: .infinity, alignment: .leading)
                QSLook.caption("Target").frame(maxWidth: .infinity, alignment: .leading)
                QSLook.caption("Amount").frame(maxWidth: .infinity, alignment: .leading)
                Spacer().frame(width: 48)
            }
            ForEach(0..<QSPatch.modSlots, id: \.self) { i in
                let m = sampler.patch.mods[i]
                HStack(spacing: 10) {
                    Text("\(i + 1)").font(.system(size: 12, weight: .semibold, design: .monospaced)).foregroundStyle(Hardware.Face.textSecondary).frame(width: 18)
                    menu(m.source == .off ? "—" : m.source.title, label: "Slot \(i + 1) source") {
                        ForEach(QSModSource.allCases, id: \.rawValue) { s in
                            Button { edit(i, "Source", { $0.source.title }) { $0.source = s } } label: {
                                if m.source == s { MenuCheckedLabel(s.title) } else { Text(s.title) }
                            }
                        }
                    }
                    menu(m.via == .none ? "—" : m.via.title, label: "Slot \(i + 1) via") {
                        ForEach(QSVia.allCases, id: \.rawValue) { v in
                            Button { edit(i, "Via", { $0.via.title }) { $0.via = v } } label: {
                                if m.via == v { MenuCheckedLabel(v.title) } else { Text(v.title) }
                            }
                        }
                    }
                    menu(m.target == .none ? "—" : m.target.title, label: "Slot \(i + 1) target") {
                        ForEach(QSModTarget.allCases, id: \.rawValue) { t in
                            Button { edit(i, "Target", { $0.target.title }) { $0.target = t } } label: {
                                if m.target == t { MenuCheckedLabel(t.title) } else { Text(t.title) }
                            }
                        }
                    }
                    QSAmountBar(sampler: sampler, slot: i).frame(maxWidth: .infinity)
                    Text(QSAuto.modAmounts[i].spec.formatted(m.amount)).font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Hardware.Face.textPrimary).frame(width: 48, alignment: .trailing)
                }
                .frame(minHeight: 36)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func menu<Items: View>(_ value: String, label: String, @ViewBuilder _ items: () -> Items) -> some View {
        Menu { items() } label: {
            HStack(spacing: 4) {
                Text(value).font(.system(size: 12)).foregroundStyle(Hardware.Face.textPrimary).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(Hardware.Face.textSecondary)
            }
            .frame(maxWidth: .infinity, minHeight: 32)
            .background(RoundedRectangle(cornerRadius: 6).fill(QSLook.box))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(QSLook.edge, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .frame(maxWidth: .infinity)
        .accessibilityLabel(label)
        .accessibilityValue(value)
    }

    private func edit(_ i: Int, _ control: String, _ value: @escaping (QSModSlot) -> String, _ body: (inout QSModSlot) -> Void) {
        sampler.update("Mod \(i + 1) \(control)", { value($0.mods[i]) }) { body(&$0.mods[i]) }
    }
}

/// A slot's Amount: a bar from the centre, dragged sideways (−100 … +100 %), double-tap for 0.
private struct QSAmountBar: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @State private var pressGate = PressGate()
    @ObservedObject var sampler: QuickSamplerInstance
    let slot: Int
    @State private var from: Double? = nil

    var body: some View {
        let a = QSAuto.modAmounts[slot]
        let v = sampler.patch.mods[slot].amount
        GeometryReader { geo in
            let w = geo.size.width, mid = w / 2
            ZStack(alignment: .leading) {
                Capsule().fill(Hardware.Face.control).frame(height: 4)
                Rectangle().fill(QSLook.mod).frame(width: abs(CGFloat(v)) * mid, height: 4)
                    .offset(x: v >= 0 ? mid : mid - abs(CGFloat(v)) * mid)
                Rectangle().fill(Hardware.Face.textSecondary).frame(width: 1, height: 14).offset(x: mid)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { g in
                    guard pressGate.admit(g.startLocation), w > 0 else { return }
                    if from == nil { from = v; sampler.beginGesture() }
                    let nv = min(max((from ?? 0) + Double(g.translation.width / mid), -1), 1)
                    sampler.update("Mod \(slot + 1) Amount", { a.spec.formatted($0.mods[slot].amount) }) { $0.mods[slot].amount = nv }
                }
                .onEnded { g in
                    guard pressGate.end(g.startLocation) else { return }
                    from = nil
                    sampler.endGesture()
                })
            .simultaneousGesture(TapGesture(count: 2).onEnded {
                sampler.update("Mod \(slot + 1) Amount", { a.spec.formatted($0.mods[slot].amount) }) { $0.mods[slot].amount = 0 }
            })
        }
        .frame(height: 32)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Slot \(slot + 1) amount")
        .accessibilityValue(a.spec.formatted(v))
        .accessibilityAdjustableAction { dir in
            let nv = min(max(v + (dir == .increment ? 0.02 : -0.02), -1), 1)
            sampler.update("Mod \(slot + 1) Amount", { a.spec.formatted($0.mods[slot].amount) }) { $0.mods[slot].amount = nv }
        }
    }
}
