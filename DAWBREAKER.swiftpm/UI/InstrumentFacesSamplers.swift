// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UniformTypeIdentifiers

// MARK: - GRAIN and VAULT faces
//
// The two sample instruments, laid out after their approved face designs. Both take sounds
// from IMPORT AUDIO (Files) or a drop from the Library onto their display, exactly as before
// (KitInstance.importAudio). GRAIN's display is the sound itself with START, END and the
// cloud's POSITION as handles and the grains glowing where they read; VAULT's is the zone map
// (keys across, velocity up) where the zone a note plays lights up.

extension InstrumentFaces {
    @MainActor static func grain(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .grain) { GrainFace(instance: i) })
    }
    @MainActor static func vault(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .vault) { VaultFace(instance: i) })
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

// MARK: GRAIN

private struct GrainFace: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance
    @State private var importing = false

    private var file: String { face.model.extras.strings["file"] ?? "" }

    private var status: String {
        if file.isEmpty { return "NO SAMPLE LOADED" }
        return (face.model.status ?? face.model.extras.strings["name"] ?? "").uppercased()
    }

    var body: some View {
        VStack(spacing: KitFaceLayout.gap) {
            FaceHeader("GRAIN", "Sample resynthesis", status: status, lamp: !file.isEmpty) {
                FaceActionKey(title: "IMPORT AUDIO", symbol: "square.and.arrow.up", width: 178) { importing = true }
            }
            GrainWave(instance: instance)
                .frame(height: 120)
                .modifier(SampleDrop(instance: instance))
            HStack(spacing: KitFaceLayout.gap) {
                source.frame(width: 312)
                grains.frame(width: 380)
                scatter
            }
            .frame(height: 152)
            HStack(spacing: KitFaceLayout.gap) {
                FacePlate(padding: 10) {
                    HStack(alignment: .top, spacing: 12) {
                        FaceTitle("FILTER", size: 18)
                        KitFaceKnob("grain.cutoff", size: 70, label: "CUTOFF", top: true).frame(maxWidth: .infinity)
                        FaceDivider()
                        KitFaceKnob("grain.reso", size: 56, label: "RESONANCE", top: true).frame(maxWidth: .infinity)
                    }
                }
                .frame(width: 380)
                FacePlate(padding: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        FaceTitle("AMP ENVELOPE", size: 18)
                        HStack(alignment: .top, spacing: 6) {
                            KitFaceKnob("grain.aA", size: 54, label: "ATTACK", top: true, format: .time).frame(maxWidth: .infinity)
                            KitFaceKnob("grain.aD", size: 54, label: "DECAY", top: true, format: .time).frame(maxWidth: .infinity)
                            KitFaceKnob("grain.aS", size: 54, label: "SUSTAIN", top: true).frame(maxWidth: .infinity)
                            KitFaceKnob("grain.aR", size: 54, label: "RELEASE", top: true, format: .time).frame(maxWidth: .infinity)
                            FaceDivider()
                            KitFaceKnob("grain.velocity", size: 54, label: "VELOCITY", top: true).frame(maxWidth: .infinity)
                        }
                    }
                }
            }
            .frame(height: 118)
            FacePlate(padding: 10) {
                HStack(spacing: 14) {
                    FaceTitle("VOICE", size: 18).frame(width: 110, alignment: .leading)
                    FaceVoiceControls("grain", legato: .toggle, menus: true, knob: 46, volume: 52, spacing: 14)
                }
            }
            .frame(height: 80)
            FacePiano(instance: instance, lowest: 36, whites: 36)
        }
        .modifier(SampleImport(instance: instance, importing: $importing))
    }

    private var source: some View {
        FacePlate("SOURCE", titleSize: 18, padding: 10) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 5) {
                    FaceLabel("MODE", size: 10.5)
                    FaceKeys("grain.mode", height: 26, fontSize: 10.5, vertical: true)
                }
                .frame(width: 100)
                FaceDivider()
                VStack(alignment: .leading, spacing: 6) {
                    FaceLabel("ROOT KEY", size: 10.5)
                    FaceMenu("grain.root", width: 96) { NoteName.of($0) }
                    HStack(alignment: .top, spacing: 6) {
                        KitFaceKnob("grain.start", size: 42, label: "START", top: true, labelSize: 9.5)
                        KitFaceKnob("grain.end", size: 42, label: "END", top: true, labelSize: 9.5)
                    }
                }
                FaceDivider()
                VStack(spacing: 8) {
                    FaceLabel("LOOP", size: 10.5)
                    FaceSwitch("grain.loop")
                }
            }
        }
    }

    private var grains: some View {
        FacePlate("GRAINS", titleSize: 18, padding: 10) {
            HStack(alignment: .top, spacing: 8) {
                KitFaceKnob("grain.position", size: 74, label: "POSITION", top: true, labelSize: 10.5)
                FaceDivider()
                KitFaceKnob("grain.scan", size: 42, label: "SCAN", caption: "±200%", top: true, labelSize: 9.5).frame(maxWidth: .infinity)
                KitFaceKnob("grain.size", size: 42, label: "GRAIN SIZE", caption: "10 – 500 ms", top: true, labelSize: 9.5).frame(maxWidth: .infinity)
                KitFaceKnob("grain.density", size: 42, label: "DENSITY", caption: "2 – 120", top: true, format: .plain(0), labelSize: 9.5)
                    .frame(maxWidth: .infinity)
                KitFaceKnob("grain.reverse", size: 42, label: "REVERSE", top: true, labelSize: 9.5).frame(maxWidth: .infinity)
            }
        }
    }

    private var scatter: some View {
        FacePlate("SCATTER", titleSize: 18, padding: 10) {
            HStack(alignment: .top, spacing: 8) {
                KitFaceKnob("grain.pitchScatter", size: 46, label: "PITCH SCATTER", caption: "0 – 12 st", top: true,
                         format: .units(1, "st"), labelSize: 9.5).frame(maxWidth: .infinity)
                KitFaceKnob("grain.posScatter", size: 46, label: "POS SCATTER", top: true, labelSize: 9.5).frame(maxWidth: .infinity)
                KitFaceKnob("grain.spread", size: 46, label: "STEREO SPREAD", top: true, labelSize: 9.5).frame(maxWidth: .infinity)
                FaceDivider()
                VStack(spacing: 8) {
                    FaceLabel("KEYS SET PITCH", size: 9.5)
                    FaceSwitch("grain.keys")
                }
                .frame(width: 66)
            }
        }
    }
}

/// GRAIN's display: the sound, START and END (handles), the cloud's POSITION (handle) with the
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
        .neuInset(palette.well, corner: 14, depth: 2)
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

// MARK: VAULT

private struct VaultFace: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance
    @State private var importing = false
    @StateObject private var hits: FaceHits

    init(instance: KitInstance) {
        self.instance = instance
        _hits = StateObject(wrappedValue: FaceHits(instance))
    }

    private var zones: [VaultZone] { VaultZones.decode(face.model.extras) }

    private var status: String {
        let z = zones
        if z.isEmpty { return (face.model.status ?? "NO ZONES YET").uppercased() }
        let sel = min(max(face.index("vault.selected"), 1), z.count)
        if let s = face.model.status, s.hasPrefix("Loading") || s.hasPrefix("Missing") { return s.uppercased() }
        return "\(z.count) ZONE\(z.count == 1 ? "" : "S")  ·  ZONE \(sel) OF \(z.count)"
    }

    var body: some View {
        VStack(spacing: KitFaceLayout.gap) {
            FaceHeader("VAULT", "Multi-sampler", status: status) {
                FaceActionKey(title: "IMPORT AUDIO", symbol: "square.and.arrow.up", width: 178) { importing = true }
            }
            HStack(spacing: KitFaceLayout.gap) {
                VaultMapPlate(hits: hits)
                    .frame(width: 652)
                    .modifier(SampleDrop(instance: instance))
                VaultZonePlate()
            }
            .frame(height: 245)
            HStack(spacing: KitFaceLayout.gap) {
                FacePlate("PITCH", titleSize: 16, padding: 10) {
                    KitFaceKnob("vault.tune", size: 58, label: "TUNE", top: true, format: .semitones)
                }
                .frame(width: 112)
                FacePlate("FILTER", titleSize: 16, padding: 10) {
                    VStack(spacing: 6) {
                        HStack(spacing: 8) {
                            FaceLabel("MODE", size: 10)
                            FaceKeys("vault.mode", height: 24, fontSize: 10, lamp: false)
                        }
                        HStack(alignment: .top, spacing: 4) {
                            KitFaceKnob("vault.cutoff", size: 46, label: "CUTOFF", top: true, labelSize: 9.5).frame(maxWidth: .infinity)
                            KitFaceKnob("vault.reso", size: 46, label: "RESONANCE", top: true, labelSize: 9.5).frame(maxWidth: .infinity)
                            KitFaceKnob("vault.fEnv", size: 46, label: "FILTER ENV", top: true, labelSize: 9.5).frame(maxWidth: .infinity)
                            KitFaceKnob("vault.velCut", size: 46, label: "VEL › CUTOFF", top: true, labelSize: 9.5).frame(maxWidth: .infinity)
                        }
                    }
                }
                .frame(width: 330)
                FacePlate("FILTER ENVELOPE", titleSize: 16, padding: 10) {
                    HStack(alignment: .top, spacing: 6) {
                        KitFaceKnob("vault.fA", size: 54, label: "F ATTACK", top: true, format: .seconds).frame(maxWidth: .infinity)
                        KitFaceKnob("vault.fD", size: 54, label: "F DECAY", top: true, format: .seconds).frame(maxWidth: .infinity)
                    }
                }
                .frame(width: 176)
                FacePlate("AMP ENVELOPE", titleSize: 16, padding: 10) {
                    HStack(alignment: .top, spacing: 4) {
                        KitFaceKnob("vault.aA", size: 48, label: "ATTACK", top: true, format: .seconds).frame(maxWidth: .infinity)
                        KitFaceKnob("vault.aD", size: 48, label: "DECAY", top: true, format: .seconds).frame(maxWidth: .infinity)
                        KitFaceKnob("vault.aS", size: 48, label: "SUSTAIN", top: true).frame(maxWidth: .infinity)
                        KitFaceKnob("vault.aR", size: 48, label: "RELEASE", top: true, format: .seconds).frame(maxWidth: .infinity)
                        KitFaceKnob("vault.velocity", size: 48, label: "VELOCITY", top: true).frame(maxWidth: .infinity)
                    }
                }
            }
            .frame(height: 140)
            FacePlate(padding: 10) {
                HStack(spacing: 14) {
                    FaceTitle("VOICE", size: 18).frame(width: 110, alignment: .leading)
                    FaceVoiceControls("vault", legato: .keys, knob: 48, volume: 50, top: true, voicesUnit: "voices", spacing: 16)
                }
            }
            .frame(height: 92)
            FacePiano(instance: instance, lowest: 36, whites: 36)
        }
        .modifier(SampleImport(instance: instance, importing: $importing))
    }
}

/// VAULT's zone map: keys across (0 – 127), velocity up (1 – 127). Tap a zone to pick it; the
/// zone a note plays lights up and the note shows as a dot where it landed.
private struct VaultMapPlate: View {
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    @ObservedObject var hits: FaceHits

    private var zones: [VaultZone] { VaultZones.decode(face.model.extras) }
    private var selected: Int { face.index("vault.selected") - 1 }

    var body: some View {
        let zones = self.zones
        let sel = selected
        FacePlate(padding: 10, fit: false) {
            VStack(spacing: 4) {
                HStack {
                    FaceTitle("ZONE MAP", size: 18)
                    Spacer()
                    FaceLabel("SELECT ZONE", size: 11)
                    FaceStepper(text: zones.isEmpty ? "–" : "\(min(max(sel + 1, 1), zones.count)) OF \(zones.count)",
                                back: { step(-1, zones.count) }, next: { step(1, zones.count) })
                }
                chart(zones, sel)
            }
        }
    }

    private func step(_ by: Int, _ count: Int) {
        guard count > 0 else { return }
        let now = min(max(selected + 1, 1), count)
        face.tap("vault.selected", Double((now - 1 + by + count) % count + 1))
    }

    /// The chart's plotting area (axis labels outside it).
    private static func plot(_ size: CGSize) -> CGRect { CGRect(x: 52, y: 6, width: size.width - 66, height: size.height - 40) }

    private static func rect(_ z: VaultZone, _ r: CGRect) -> CGRect {
        let x0 = r.minX + CGFloat(z.low) / 128 * r.width, x1 = r.minX + CGFloat(z.high + 1) / 128 * r.width
        let y0 = r.maxY - CGFloat(z.highVel) / 127 * r.height, y1 = r.maxY - CGFloat(max(z.lowVel - 1, 0)) / 127 * r.height
        return CGRect(x: x0, y: y0, width: max(x1 - x0, 3), height: max(y1 - y0, 3))
    }

    private func chart(_ zones: [VaultZone], _ sel: Int) -> some View {
        let color = accent
        let ink = palette.textPrimary
        let note = hits.note, vel = hits.velocity, sounding = hits.sounding, flash = hits.flash
        return GeometryReader { g in
            Canvas { ctx, size in
                VaultMapPlate.draw(ctx, size, zones: zones, selected: sel, note: note, velocity: vel, sounding: sounding,
                                   flash: flash != nil, color: color, ink: ink)
            }
            .contentShape(Rectangle())
            .onTapGesture { p in
                let r = VaultMapPlate.plot(g.size)
                var best: Int? = nil, bestArea = CGFloat.greatestFiniteMagnitude
                for (i, z) in zones.enumerated() {
                    let zr = VaultMapPlate.rect(z, r)
                    if zr.insetBy(dx: -3, dy: -3).contains(p), zr.width * zr.height < bestArea { best = i; bestArea = zr.width * zr.height }
                }
                if let best { face.tap("vault.selected", Double(best + 1)) }
            }
            .accessibilityElement()
            .accessibilityLabel("Zone map")
            .accessibilityValue(zones.isEmpty ? "No zones" : "\(zones.count) zones")
        }
    }

    static func draw(_ ctx: GraphicsContext, _ size: CGSize, zones: [VaultZone], selected: Int, note: Int, velocity: Float,
                     sounding: Bool, flash: Bool, color: Color, ink: Color) {
        let r = plot(size)
        ctx.fill(Path(r), with: .color(color.opacity(0.05)))
        var grid = Path()
        for k in stride(from: 0, through: 120, by: 12) {
            let x = r.minX + CGFloat(k) / 128 * r.width
            grid.move(to: CGPoint(x: x, y: r.minY)); grid.addLine(to: CGPoint(x: x, y: r.maxY))
            ctx.draw(Text("\(k)").font(.system(size: 10, weight: .semibold)).foregroundColor(ink.opacity(0.8)),
                     at: CGPoint(x: x, y: r.maxY + 10))
        }
        ctx.draw(Text("127").font(.system(size: 10, weight: .semibold)).foregroundColor(ink.opacity(0.8)), at: CGPoint(x: r.maxX, y: r.maxY + 10))
        for v in [1, 16, 32, 48, 64, 80, 96, 112, 127] {
            let y = r.maxY - CGFloat(v) / 127 * r.height
            grid.move(to: CGPoint(x: r.minX, y: y)); grid.addLine(to: CGPoint(x: r.maxX, y: y))
            ctx.draw(Text("\(v)").font(.system(size: 10, weight: .semibold)).foregroundColor(ink.opacity(0.8)),
                     at: CGPoint(x: r.minX - 6, y: y), anchor: .trailing)
        }
        ctx.stroke(grid, with: .color(ink.opacity(0.07)), lineWidth: 1)
        var axes = Path()
        axes.move(to: CGPoint(x: r.minX, y: r.minY)); axes.addLine(to: CGPoint(x: r.minX, y: r.maxY)); axes.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        ctx.stroke(axes, with: .color(ink.opacity(0.5)), lineWidth: 1)
        ctx.draw(Text("KEY (MIDI NOTE NUMBER)").font(.system(size: 10, weight: .bold)).foregroundColor(ink.opacity(0.85)),
                 at: CGPoint(x: r.midX, y: size.height - 6))
        var side = ctx
        side.translateBy(x: 10, y: r.midY)
        side.rotate(by: .degrees(-90))
        side.draw(Text("VELOCITY").font(.system(size: 10, weight: .bold)).foregroundColor(ink.opacity(0.85)), at: .zero)
        if zones.isEmpty {
            ctx.draw(Text("IMPORT SOUNDS OR DROP THEM FROM THE LIBRARY · NOTE NAMES (C3, F#2) SET THE ROOT")
                        .font(.system(size: 10.5, weight: .bold)).foregroundColor(ink.opacity(0.6)), at: CGPoint(x: r.midX, y: r.midY))
        }
        // The zone the newest note plays (the smallest that holds it).
        let vel127 = Int((velocity * 127).rounded())
        var playing: Int? = nil, playingArea = CGFloat.greatestFiniteMagnitude
        if sounding {
            for (i, z) in zones.enumerated() where note >= z.low && note <= z.high && vel127 >= z.lowVel && vel127 <= z.highVel {
                let zr = rect(z, r)
                if zr.width * zr.height < playingArea { playing = i; playingArea = zr.width * zr.height }
            }
        }
        for (i, z) in zones.enumerated() {
            let zr = rect(z, r)
            let on = i == selected
            let lit = i == playing
            let shape = Path(roundedRect: zr, cornerRadius: 3)
            ctx.fill(shape, with: .color(color.opacity(lit ? (flash ? 0.7 : 0.5) : (on ? 0.38 : 0.2))))
            ctx.stroke(shape, with: .color(on ? ink.opacity(0.85) : color.opacity(0.7)), lineWidth: on ? 2 : 1)
            if zr.width > 44 && zr.height > 16 {
                ctx.draw(Text("ZONE \(i + 1)").font(.system(size: 11, weight: .heavy)).foregroundColor(ink.opacity(0.85)),
                         at: CGPoint(x: zr.midX, y: zr.midY))
            }
        }
        if sounding && note >= 0 {
            let p = CGPoint(x: r.minX + (CGFloat(note) + 0.5) / 128 * r.width, y: r.maxY - CGFloat(max(vel127, 1)) / 127 * r.height)
            ctx.fill(Path(ellipseIn: CGRect(x: p.x - 9, y: p.y - 9, width: 18, height: 18)), with: .color(color.opacity(0.3)))
            ctx.fill(Path(ellipseIn: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)), with: .color(color))
        }
    }
}

/// The picked zone's own settings.
private struct VaultZonePlate: View {
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent

    private var zones: [VaultZone] { VaultZones.decode(face.model.extras) }
    private var selected: Int { face.index("vault.selected") - 1 }

    var body: some View {
        let zones = self.zones
        let sel = selected
        FacePlate("SELECTED ZONE", titleSize: 17, padding: 10) {
            if zones.indices.contains(sel) {
                let z = zones[sel]
                VStack(spacing: 6) {
                    HStack(alignment: .top, spacing: 2) {
                        intKnob("ROOT", z.root, 0, 127, note: true) { $0.root = $1 }
                        intKnob("LOW KEY", z.low, 0, 127, note: true) { $0.low = $1; $0.high = max($0.high, $1) }
                        intKnob("HIGH KEY", z.high, 0, 127, note: true) { $0.high = $1; $0.low = min($0.low, $1) }
                        intKnob("LOW VEL", z.lowVel, 1, 127) { $0.lowVel = $1; $0.highVel = max($0.highVel, $1) }
                    }
                    HStack(alignment: .top, spacing: 2) {
                        intKnob("HIGH VEL", z.highVel, 1, 127) { $0.highVel = $1; $0.lowVel = min($0.lowVel, $1) }
                        doubleKnob("TUNE", z.tune, -100, 100, FaceFormat.signedInt(z.tune), "ct") { $0.tune = $1 }
                        doubleKnob("GAIN", z.gain, -24, 12, String(format: "%.1f", z.gain), "dB") { $0.gain = $1 }
                        doubleKnob("PAN", z.pan, -1, 1, PanReadout.text(z.pan), nil) { $0.pan = $1 }
                    }
                    HStack(spacing: 8) {
                        zoneKey("LOOP", z.loop) { $0.loop.toggle() }
                        zoneKey("ONE SHOT", z.oneShot) { $0.oneShot.toggle() }
                        Button { remove() } label: {
                            Text("REMOVE").font(.system(size: 11.5, weight: .bold)).foregroundStyle(palette.textPrimary)
                                .frame(maxWidth: .infinity, minHeight: 32)
                                .faceKey(on: false, accent: accent)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove this zone")
                    }
                }
            } else {
                Text(zones.isEmpty ? "NO ZONES YET\nIMPORT AUDIO OR DROP SOUNDS ON THE MAP" : "TAP A ZONE ON THE MAP")
                    .font(.system(size: 11, weight: .bold))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(palette.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: 160)
            }
        }
    }

    private func edit(_ label: String, _ change: (inout VaultZone) -> Void) {
        var zones = self.zones
        guard zones.indices.contains(selected) else { return }
        change(&zones[selected])
        face.model.setMany(label) { _, x in x.strings["zones"] = VaultZones.encode(zones) }
    }

    private func remove() {
        var zones = self.zones
        let sel = selected
        guard zones.indices.contains(sel) else { return }
        zones.remove(at: sel)
        let pick = min(sel + 1, max(zones.count, 1))
        face.model.setMany("remove zone") { v, x in
            x.strings["zones"] = VaultZones.encode(zones)
            v[Vault.ix["vault.selected"]] = Double(pick)
        }
    }

    private func intKnob(_ label: String, _ value: Int, _ lo: Int, _ hi: Int, note: Bool = false,
                         _ set: @escaping (inout VaultZone, Int) -> Void) -> some View {
        let span = Double(hi - lo)
        let state = face
        return FaceValueKnob(normalized: Double(value - lo) / span, value: note ? NoteName.of(value) : "\(value)",
                             label: label, size: 46, top: true, labelSize: 9.5,
                             onBegin: { state.begin() },
                             onChange: { n in
                                 let v = lo + Int((n * span).rounded())
                                 edit(label.lowercased()) { set(&$0, v) }
                             },
                             onEnd: { state.end() })
            .frame(maxWidth: .infinity)
    }

    private func doubleKnob(_ label: String, _ value: Double, _ lo: Double, _ hi: Double, _ text: String, _ unit: String?,
                            _ set: @escaping (inout VaultZone, Double) -> Void) -> some View {
        let state = face
        let zero = (0 - lo) / (hi - lo)
        return FaceValueKnob(normalized: (value - lo) / (hi - lo), value: text, unit: unit, label: label, size: 46, top: true,
                             labelSize: 9.5, origin: lo < 0 && hi > 0 && abs(lo + hi) < 1e-9 ? 0.5 : 0, defaultNormalized: zero,
                             onBegin: { state.begin() },
                             onChange: { n in edit(label.lowercased()) { set(&$0, lo + n * (hi - lo)) } },
                             onEnd: { state.end() })
            .frame(maxWidth: .infinity)
    }

    private func zoneKey(_ label: String, _ on: Bool, _ flip: @escaping (inout VaultZone) -> Void) -> some View {
        Button { edit(label.lowercased(), flip) } label: {
            HStack(spacing: 6) {
                Circle().fill(on ? accent : palette.textDisabled).frame(width: 8, height: 8)
                Text(label).font(.system(size: 11.5, weight: .bold)).foregroundStyle(palette.textPrimary)
            }
            .frame(maxWidth: .infinity, minHeight: 32)
            .faceKey(on: on, accent: accent)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(on ? "On" : "Off")
    }
}
