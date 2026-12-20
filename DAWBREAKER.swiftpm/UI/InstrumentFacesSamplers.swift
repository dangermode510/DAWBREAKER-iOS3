// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UniformTypeIdentifiers

// MARK: - MORPHEIND face
//
// The sample instrument, laid out after its approved face design. It takes sounds from IMPORT
// AUDIO (Files) or a drop from the Library onto its display (KitInstance.importAudio). The
// display is the sound itself with START, END and the cloud's POSITION as handles and the
// grains glowing where they read.

extension InstrumentFaces {
    @MainActor static func grain(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .grain) { GrainFace(instance: i) })
    }
}

/// IMPORT AUDIO (Files) and drops from the Library, for the sample instruments.
struct SampleImport: ViewModifier {
    let instance: KitInstance
    @Binding var importing: Bool

    func body(content: Content) -> some View {
        let d = instance.definition
        content
            .fileImporter(isPresented: $importing, allowedContentTypes: [.audio], allowsMultipleSelection: d.importLimit > 1) { result in
                if case .success(let urls) = result {
                    FileLoading.whenLocal(Array(urls.prefix(d.importLimit)), bookmark: nil) { ready in
                        for url in ready { instance.importAudio(url) }
                    }
                }
            }
    }
}

/// A view that takes sounds dropped from the Library.
struct SampleDrop: ViewModifier {
    let instance: KitInstance
    @State private var targeted = false

    func body(content: Content) -> some View {
        let d = instance.definition
        content.onDrop(of: DragPayload.types, isTargeted: $targeted) { providers in
            guard d.takesAudio else { return false }
            return DragPayload.load(from: providers) { payload in
                guard payload.kind == .sample else { return }
                for url in payload.sounds.prefix(d.importLimit) { payload.withScope { instance.importAudio(url, scope: payload.scopeBookmark) } }
            }
        }
    }
}

// MARK: MORPHEIND

private struct GrainFace: View {
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    let instance: KitInstance
    @State private var importing = false

    /// The loaded sample's name, on the slim bar beside Import audio.
    private var status: String {
        let file = face.model.extras.strings["file"] ?? ""
        if file.isEmpty { return "No sample loaded" }
        return face.model.status ?? face.model.extras.strings["name"] ?? ""
    }

    private static let sections: [FaceHUDSection] = [
        FaceHUDSection("Source", [
            .choice("grain.mode", "Mode"), .choice("grain.root", "Root", { NoteName.of($0) }),
            .ring("grain.start", "Start"), .ring("grain.end", "End"), .toggle("grain.loop", "Loop")]),
        FaceHUDSection("Grains", [
            .ring("grain.position", "Position"), .ring("grain.scan", "Scan"), .ring("grain.size", "Grain size"),
            .ring("grain.density", "Density"), .ring("grain.reverse", "Reverse")]),
        FaceHUDSection("Scatter", [
            .ring("grain.pitchScatter", "Pitch scatter", .units(1, "st")), .ring("grain.posScatter", "Pos scatter"),
            .ring("grain.spread", "Stereo spread"), .toggle("grain.keys", "Keys set pitch")]),
        FaceHUDSection("Filter", [.ring("grain.cutoff", "Cutoff"), .ring("grain.reso", "Resonance")]),
        .envelope("Amp envelope", ["grain.aA", "grain.aD", "grain.aS", "grain.aR"], times: .time, extra: [.ring("grain.velocity", "Velocity")]),
        .voice("grain", menus: true),
    ]

    var body: some View {
        FaceHUDLayout(sections: Self.sections,
                      trailing: AnyView(HStack(spacing: 8) {
                          Text(status).font(.system(size: 11, weight: .medium)).foregroundStyle(palette.textSecondary).lineLimit(1)
                          FaceHUDKey(title: "Import audio", symbol: "square.and.arrow.down") { importing = true }
                      })) {
            GrainWave(instance: instance)
                .modifier(SampleDrop(instance: instance))
        } below: {
            FacePiano(instance: instance, lowest: 36, whites: 36).frame(height: 116)
        }
        .modifier(SampleImport(instance: instance, importing: $importing))
    }
}

/// MORPHEIND's display: the sound, START and END (handles), the cloud's POSITION (handle) with the
/// span its grains scatter over, the newest voice's play head and its grains as glowing dots.
/// Drag a handle to move it; drag anywhere else to move POSITION.
private struct GrainWave: View {
    /// A two-finger trackpad / mouse scroll passing over never takes this drag (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    let instance: KitInstance
    @StateObject private var heads: KitPoll<[Float]>
    @State private var target: String?

    init(instance: KitInstance) {
        self.instance = instance
        _heads = StateObject(wrappedValue: KitPoll([Float](), every: 1.0 / 60.0) { [weak instance] in
            guard let m = instance?.mailbox.readMeters() else { return [] }
            return Array(m[2..<(3 + Grain.maxGrains)]).map { ($0 * 500).rounded() / 500 }
        })
    }

    /// The drawing area inside the well (handles above and below).
    private static func area(_ size: CGSize) -> CGRect { CGRect(x: 34, y: 30, width: size.width - 68, height: size.height - 52) }

    var body: some View {
        let overview = instance.cache["overview"] as? [Float] ?? []
        let start = face.value("grain.start") / 100, end = face.value("grain.end") / 100
        let pos = face.value("grain.position") / 100, scatter = face.value("grain.posScatter") / 100
        let h = heads.value
        let color = accent
        let ink = palette.textPrimary
        GeometryReader { g in
            Canvas { ctx, size in
                GrainWave.draw(ctx, size, overview: overview, start: start, end: end, pos: pos, scatter: scatter, heads: h, color: color, ink: ink)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { gs in guard pressGate.admit(gs.startLocation) else { return }; drag(gs, size: g.size, start: start, end: end, pos: pos) }
                .onEnded { pressStep in
                    guard pressGate.end(pressStep.startLocation) else { return }
                    if target != nil { face.end() }
                    target = nil
                })
            .accessibilityElement()
            .accessibilityLabel("Sample: start, end and position")
            .accessibilityValue("Start \(Int(start * 100)) percent, end \(Int(end * 100)) percent, position \(Int(pos * 100)) percent")
        }
        .padding(4)
        .stockHybridWell(palette.well, corner: 14)
    }

    private func drag(_ gs: DragGesture.Value, size: CGSize, start: Double, end: Double, pos: Double) {
        let r = GrainWave.area(size)
        let f = Double(min(max((gs.location.x - r.minX) / max(r.width, 1), 0), 1))
        if target == nil {
            let x = gs.startLocation.x
            let near = { (v: Double) -> CGFloat in abs(x - (r.minX + CGFloat(v) * r.width)) }
            if near(start) < 18 && near(start) <= near(end) { target = "grain.start" }
            else if near(end) < 18 { target = "grain.end" }
            else { target = "grain.position" }
            face.begin()
        }
        if let id = target { face.set(id, f * 100) }
    }

    static func draw(_ ctx: GraphicsContext, _ size: CGSize, overview: [Float], start: Double, end: Double, pos: Double,
                     scatter: Double, heads: [Float], color: Color, ink: Color) {
        let r = area(size)
        let xs = r.minX + CGFloat(start) * r.width, xe = r.minX + CGFloat(end) * r.width
        let xp = r.minX + CGFloat(pos) * r.width
        // Outside START…END dimmed.
        ctx.fill(Path(CGRect(x: r.minX, y: r.minY, width: max(0, xs - r.minX), height: r.height)), with: .color(ink.opacity(0.05)))
        ctx.fill(Path(CGRect(x: xe, y: r.minY, width: max(0, r.maxX - xe), height: r.height)), with: .color(ink.opacity(0.05)))
        var mid = Path()
        mid.move(to: CGPoint(x: r.minX, y: r.midY)); mid.addLine(to: CGPoint(x: r.maxX, y: r.midY))
        ctx.stroke(mid, with: .color(ink.opacity(0.3)), lineWidth: 1)
        if overview.isEmpty {
            ctx.draw(Text("IMPORT A SOUND OR DROP ONE FROM THE LIBRARY").font(.system(size: 12, weight: .bold)).kerning(1.6)
                        .foregroundColor(ink.opacity(0.6)), at: CGPoint(x: r.midX, y: r.midY + 22))
        } else {
            let peak = max(overview.max() ?? 1, 0.01)
            let w = r.width / CGFloat(overview.count)
            var bars = Path()
            var inside = Path()
            for (i, v) in overview.enumerated() {
                let x = r.minX + CGFloat(i) * w
                let hgt = CGFloat(v / peak) * (r.height / 2 - 4)
                let bar = CGRect(x: x, y: r.midY - hgt, width: max(1, w - 0.6), height: max(1, hgt * 2))
                if x >= xs && x <= xe { inside.addRect(bar) } else { bars.addRect(bar) }
            }
            ctx.fill(bars, with: .color(ink.opacity(0.25)))
            ctx.fill(inside, with: .color(ink.opacity(0.55)))
        }
        // The span the grains scatter over.
        let half = CGFloat(scatter) * (xe - xs) / 2
        if half > 2 {
            var br = Path()
            for (x, dir) in [(xp - half, CGFloat(1)), (xp + half, CGFloat(-1))] {
                br.move(to: CGPoint(x: x + 6 * dir, y: r.midY - 14)); br.addLine(to: CGPoint(x: x, y: r.midY - 14))
                br.addLine(to: CGPoint(x: x, y: r.midY + 14)); br.addLine(to: CGPoint(x: x + 6 * dir, y: r.midY + 14))
            }
            ctx.stroke(br, with: .color(ink.opacity(0.75)), lineWidth: 1.5)
        }
        // START and END: line, tag on top, square handle at the bottom.
        for (x, name) in [(xs, "START"), (xe, "END")] {
            var l = Path()
            l.move(to: CGPoint(x: x, y: r.minY - 6)); l.addLine(to: CGPoint(x: x, y: r.maxY + 6))
            ctx.stroke(l, with: .color(color), lineWidth: 2)
            tag(ctx, name, at: CGPoint(x: x, y: 14), fill: nil, ink: ink)
            let box = CGRect(x: x - 6, y: r.maxY + 4, width: 12, height: 12)
            ctx.fill(Path(roundedRect: box, cornerRadius: 2), with: .color(Color.white))
            ctx.stroke(Path(roundedRect: box, cornerRadius: 2), with: .color(color), lineWidth: 1.5)
        }
        // The play head of the newest voice.
        if let head = heads.first, head >= 0 {
            let x = r.minX + CGFloat(head) * r.width
            var hl = Path()
            hl.move(to: CGPoint(x: x, y: r.minY)); hl.addLine(to: CGPoint(x: x, y: r.maxY))
            ctx.stroke(hl, with: .color(ink.opacity(0.7)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
        }
        // Grains, each where it reads, glowing.
        for (k, g) in heads.dropFirst().enumerated() where g >= 0 {
            let x = r.minX + CGFloat(g) * r.width
            let y = r.minY + r.height * (0.18 + 0.64 * CGFloat(k % 8) / 7)
            ctx.fill(Path(ellipseIn: CGRect(x: x - 7, y: y - 7, width: 14, height: 14)), with: .color(color.opacity(0.25)))
            ctx.fill(Path(ellipseIn: CGRect(x: x - 3.5, y: y - 3.5, width: 7, height: 7)), with: .color(color))
        }
        // POSITION: filled tag, stem, dot on the centre line.
        var stem = Path()
        stem.move(to: CGPoint(x: xp, y: 22)); stem.addLine(to: CGPoint(x: xp, y: r.midY))
        ctx.stroke(stem, with: .color(color), lineWidth: 2)
        ctx.fill(Path(ellipseIn: CGRect(x: xp - 6, y: r.midY - 6, width: 12, height: 12)), with: .color(color))
        tag(ctx, "POSITION", at: CGPoint(x: xp, y: 14), fill: color, ink: ink)
    }

    private static func tag(_ ctx: GraphicsContext, _ text: String, at p: CGPoint, fill: Color?, ink: Color) {
        let w = CGFloat(text.count) * 7.2 + 16
        let box = CGRect(x: p.x - w / 2, y: p.y - 10, width: w, height: 20)
        ctx.fill(Path(roundedRect: box, cornerRadius: 10), with: .color(fill ?? Color.white.opacity(0.9)))
        ctx.stroke(Path(roundedRect: box, cornerRadius: 10), with: .color(Color.black.opacity(0.12)), lineWidth: 1)
        ctx.draw(Text(text).font(.system(size: 10, weight: .bold)).foregroundColor(fill == nil ? Color.black.opacity(0.75) : Color.white), at: p)
    }
}
