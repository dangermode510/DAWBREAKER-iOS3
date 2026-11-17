// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - DANGER CHOP: the face
//
// Soft (neumorphic) face on the stock plug-in kit's pieces, with its own lime accent.
//   Header    DANGER CHOP, what it is doing (loading, splitting, shifting), IMPORT AUDIO.
//   Info      the sound's BPM (½× / 2×), its KEY and KEY SHIFT (‹ › and MATCH KEY to the song),
//             SYNC with SPEED, and the stems' state.
//   Waveform  the whole sound coloured by where its energy sits (lows red … highs blue), every
//             pad's cue numbered, the selected pad's chop lit with START / END handles, the
//             playheads. Tap to cue the selected pad there; drag a handle to trim. Takes Library drops.
//   Stems     STEMS, then VOCALS, MELODY, BASS, DRUMS: each a switch and a level.
//   Pads      32 pads (4 rows of 8, pad 1 = C3), each coloured like its chop and lit while it
//             plays; touch plays it (and selects it). The selected pad's LEVEL, FILTER, ATTACK,
//             RELEASE, PITCH, REVERSE and OUTPUT beside them.
//   Chop      FIND (how many), RANDOM, SLICER (SLICES, SLICE LENGTH), CLEAR; MODE (PADS / KEYS)
//             with the pad KEYS plays, PLAY (TRIGGER / GATE / LOOP), CHOKE, VOLUME.
//   Outputs   OUT 2 … OUT 5, each to an aux of the song.
//   Keyboard  the pads' keys tinted.
// Every value sits in its own fixed slot; nothing is drawn over anything else. Knobs are the
// kit's virtual knobs. Nothing here takes the trackpad's two-finger scroll.

enum ChopFaces {
    static let canvas = CGSize(width: 1020, height: 830)
    @MainActor static func face(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .chop, design: canvas) { ChopFace(instance: i) })
    }
}

extension FaceAccent {
    static let chop = FaceAccent(light: ChopWork.accentLight, dark: ChopWork.accentDark)
}

/// The playheads and pad lights, polled 30 times a second (publishes only on change).
private final class ChopMeterPoll: ObservableObject {
    @Published private(set) var heads: [Float] = []
    @Published private(set) var pads: [Float] = Array(repeating: 0, count: Chop.padCount)
    private weak var instance: KitInstance?
    private var timer: Timer?

    init(_ instance: KitInstance) {
        self.instance = instance
        let t = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
    deinit { timer?.invalidate() }

    private func tick() {
        guard let m = instance?.mailbox.meters else { return }
        let h = (0..<ChopMeters.headCount).map { m[ChopMeters.heads + $0] }.filter { $0 >= 0 }.map { ($0 * 2000).rounded() / 2000 }
        let p = (0..<Chop.padCount).map { (m[ChopMeters.pads + $0] * 10).rounded() / 10 }
        if h != heads { heads = h }
        if p != pads { pads = p }
    }
}

private struct ChopFace: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance
    @ObservedObject private var work: ChopWork
    @StateObject private var meters: ChopMeterPoll
    @State private var importing = false

    init(instance: KitInstance) {
        self.instance = instance
        _work = ObservedObject(wrappedValue: ChopWork.of(instance))
        _meters = StateObject(wrappedValue: ChopMeterPoll(instance))
    }

    private var file: String { face.model.extras.strings["file"] ?? "" }

    private var status: String {
        if file.isEmpty { return "NO SOUND LOADED" }
        if let busy = work.busy { return busy }
        return (face.model.extras.strings["name"] ?? "").uppercased()
    }

    var body: some View {
        VStack(spacing: KitFaceLayout.gap) {
            FaceHeader("DANGER CHOP", "Stem sampler", status: status, lamp: !file.isEmpty) {
                FaceActionKey(title: "IMPORT AUDIO", symbol: "square.and.arrow.up", width: 178) { importing = true }
            }
            ChopInfoStrip(instance: instance, work: work)
                .frame(height: 74)
            ChopWave(instance: instance, work: work, heads: meters.heads)
                .frame(height: 150)
                .modifier(SampleDrop(instance: instance))
            ChopStemsRow()
                .frame(height: 76)
            HStack(spacing: KitFaceLayout.gap) {
                ChopPadGrid(instance: instance, work: work, lights: meters.pads)
                    .frame(width: 560)
                ChopPadPanel()
            }
            .frame(height: 200)
            // Tall enough for the FIND / PAD steppers and the slice-length menu at full size
            // (drawn smaller, their touch areas shrank to ~20 pt).
            ChopToolsRow(instance: instance, work: work)
                .frame(height: 84)
            ChopOutputsRow(instance: instance)
                .frame(height: 50)
            FacePiano(instance: instance, lowest: 36, whites: 36, tinted: Chop.rootNote..<(Chop.rootNote + Chop.padCount))
        }
        .modifier(SampleImport(instance: instance, importing: $importing))
    }
}

// MARK: Info strip

private struct ChopInfoStrip: View {
    @EnvironmentObject private var face: FaceState
    @Environment(\.sessionHandle) private var handle
    let instance: KitInstance
    @ObservedObject var work: ChopWork

    private var bpmText: String {
        let b = work.bpm(instance)
        return b > 0 ? String(format: "%.1f", b) : "—"
    }

    private var keyText: String {
        guard let k = work.key else { return "—" }
        let shift = face.index("chop.key")
        let from = "\(MusicalKey.noteNames[k.root]) \(k.minor ? "MIN" : "MAJ")"
        guard shift != 0 else { return from }
        let to = "\(MusicalKey.noteNames[((k.root + shift) % 12 + 12) % 12]) \(k.minor ? "MIN" : "MAJ")"
        return "\(from) → \(to)"
    }

    private var stemsText: String {
        switch work.stems {
        case .none: return face.model.extras.strings["file"] == nil ? "—" : "WAITING"
        case .splitting(let f): return f >= 1 ? "READING…" : "SPLITTING \(Int(f * 100)) %"
        case .ready(let model): return model ? "READY · AI" : "READY"
        case .failed: return "COULDN'T SPLIT"
        }
    }

    var body: some View {
        FacePlate(padding: 10, fit: false) {
            HStack(spacing: 14) {
                readout("BPM", bpmText, width: 84)
                VStack(spacing: 4) {
                    small("½×") { work.scaleBPM(instance, by: 0.5) }
                    small("2×") { work.scaleBPM(instance, by: 2) }
                }
                FaceDivider()
                keySection
                FaceDivider()
                HStack(spacing: 14) {
                    VStack(spacing: 4) {
                        FaceLabel("SYNC", size: 9.5)
                        FaceSwitch("chop.sync")
                    }
                    FaceKeys("chop.speed", height: 28, fontSize: 11)
                        .frame(width: 150)
                }
                FaceDivider()
                readout("STEMS", stemsText, width: 128)
            }
        }
    }

    /// The sound's KEY, KEY SHIFT and MATCH KEY.
    private var keySection: some View {
        HStack(spacing: 14) {
            readout("KEY", keyText, width: 150)
            VStack(alignment: .leading, spacing: 3) {
                FaceLabel("KEY SHIFT", size: 9.5)
                FaceStepper(text: signed(face.index("chop.key")),
                            back: { face.tap("chop.key", Double(face.index("chop.key") - 1)) },
                            next: { face.tap("chop.key", Double(face.index("chop.key") + 1)) })
            }
            small("MATCH KEY", width: 92) {
                if let song = handle.session?.project.key { work.matchKey(instance, song: song) }
            }
        }
    }

    private func signed(_ n: Int) -> String { n > 0 ? "+\(n)" : "\(n)" }

    private func readout(_ title: String, _ value: String, width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            FaceLabel(title, size: 9.5, secondary: true)
            Text(value)
                .font(.system(size: 17, weight: .heavy))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(width: width, alignment: .leading)
    }

    private func small(_ title: String, width: CGFloat = 40, _ action: @escaping () -> Void) -> some View {
        ChopSmallKey(title: title, width: width, action: action)
    }
}

/// A small soft key that runs an action.
private struct ChopSmallKey: View {
    @PaletteWatch() private var palette: ColorPalette
    let title: String
    var width: CGFloat = 40
    var height: CGFloat = 24
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(palette.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: width, height: height)
                .neuRaised(palette.control, corner: 6, depth: 2)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

// MARK: Waveform

private struct ChopWave: View {
    /// A two-finger trackpad / mouse scroll passing over never takes this drag (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    let instance: KitInstance
    @ObservedObject var work: ChopWork
    let heads: [Float]
    @State private var dragging: String?
    @State private var moved = false

    /// The drawing area inside the well.
    static func area(_ size: CGSize) -> CGRect { CGRect(x: 10, y: 22, width: size.width - 20, height: size.height - 30) }

    private var selected: Int { min(max(face.index("chop.pad") - 1, 0), Chop.padCount - 1) }

    var body: some View {
        let values = face.model.values
        let pad = selected
        let cues = (0..<Chop.padCount).compactMap { p -> (Int, Double, Double)? in
            Chop.isSet(values, pad: p) ? (p, values[Chop.padIndex(p, .start)], values[Chop.padIndex(p, .end)]) : nil
        }
        let picture = ChopWavePicture(overview: work.overview, cues: cues, selected: pad, heads: heads,
                                      accent: accent, ink: palette.textPrimary)
        GeometryReader { g in
            Canvas { ctx, size in picture.draw(ctx, size) }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { gs in guard pressGate.admit(gs.startLocation) else { return }; drag(gs, size: g.size) }
                    .onEnded { gs in guard pressGate.end(gs.startLocation) else { return }; end(gs, size: g.size) })
                .accessibilityElement()
                .accessibilityLabel("Waveform with the pads' cues")
                .accessibilityValue("Pad \(pad + 1) selected")
        }
        .padding(4)
        .neuInset(palette.well, corner: 14, depth: 2)
    }

    private func fraction(_ x: CGFloat, _ size: CGSize) -> Double {
        let r = ChopWave.area(size)
        return Double(min(max((x - r.minX) / max(r.width, 1), 0), 1))
    }

    private func drag(_ gs: DragGesture.Value, size: CGSize) {
        let r = ChopWave.area(size)
        let pad = selected
        let values = face.model.values
        if dragging == nil && !moved {
            moved = true
            guard Chop.isSet(values, pad: pad) else { return }
            let xs = r.minX + CGFloat(values[Chop.padIndex(pad, .start)]) * r.width
            let xe = r.minX + CGFloat(values[Chop.padIndex(pad, .end)]) * r.width
            let x = gs.startLocation.x
            if abs(x - xs) < 16 && abs(x - xs) <= abs(x - xe) { dragging = Chop.padID(pad, .start) }
            else if abs(x - xe) < 16 { dragging = Chop.padID(pad, .end) }
            if dragging != nil { face.begin() }
        }
        guard let id = dragging else { return }
        let f = fraction(gs.location.x, size)
        // START stays before END.
        let other = id.hasSuffix(".start") ? values[Chop.padIndex(pad, .end)] : values[Chop.padIndex(pad, .start)]
        let v = id.hasSuffix(".start") ? min(f, other - 0.0005) : max(f, other + 0.0005)
        face.set(id, v)
    }

    private func end(_ gs: DragGesture.Value, size: CGSize) {
        if dragging != nil {
            face.end()
        } else if abs(gs.translation.width) < 6 && abs(gs.translation.height) < 6 {
            // A tap cues the selected pad here.
            work.setCue(instance, pad: selected, at: fraction(gs.location.x, size))
        }
        dragging = nil
        moved = false
    }
}

/// The waveform's drawing, made from plain values (no view state).
private struct ChopWavePicture {
    let overview: ChopSlicer.Overview
    let cues: [(Int, Double, Double)]
    let selected: Int
    let heads: [Float]
    let accent: Color
    let ink: Color
    static let buckets = 24

    func draw(_ ctx: GraphicsContext, _ size: CGSize) {
        let r = ChopWave.area(size)
        var mid = Path()
        mid.move(to: CGPoint(x: r.minX, y: r.midY)); mid.addLine(to: CGPoint(x: r.maxX, y: r.midY))
        ctx.stroke(mid, with: .color(ink.opacity(0.25)), lineWidth: 1)
        if overview.isEmpty {
            let note = Text("IMPORT A SONG OR A LOOP, OR DROP ONE FROM THE LIBRARY").font(.system(size: 12, weight: .bold)).kerning(1.6)
            ctx.draw(note.foregroundColor(ink.opacity(0.6)), at: CGPoint(x: r.midX, y: r.midY + 20))
        } else {
            drawWave(ctx, r)
        }
        drawCues(ctx, r)
        for h in heads {
            let x = r.minX + CGFloat(h) * r.width
            var p = Path()
            p.move(to: CGPoint(x: x, y: r.minY)); p.addLine(to: CGPoint(x: x, y: r.maxY))
            ctx.stroke(p, with: .color(ink.opacity(0.85)), lineWidth: 1.5)
        }
    }

    /// One bar per point across, coloured by its hue; bars of one colour are filled together.
    private func drawWave(_ ctx: GraphicsContext, _ r: CGRect) {
        let n = overview.peaks.count
        let columns = max(1, Int(r.width))
        let peak = max(overview.peaks.max() ?? 1, 0.01)
        var paths = [Path](repeating: Path(), count: ChopWavePicture.buckets)
        for c in 0..<columns {
            let a = c * n / columns, b = max(a + 1, (c + 1) * n / columns)
            var pk: Float = 0, hue: Float = 0, w: Float = 0
            for i in a..<min(b, n) {
                pk = max(pk, overview.peaks[i])
                hue += overview.hues[i] * overview.peaks[i]
                w += overview.peaks[i]
            }
            let h = CGFloat(pk / peak) * (r.height / 2 - 2)
            let bucket = w > 0 ? min(Int(hue / w * Float(ChopWavePicture.buckets)), ChopWavePicture.buckets - 1) : 0
            paths[bucket].addRect(CGRect(x: r.minX + CGFloat(c), y: r.midY - h, width: 1, height: max(1, h * 2)))
        }
        for (k, p) in paths.enumerated() where !p.isEmpty {
            let rgb = ChopSlicer.rgb((Float(k) + 0.5) / Float(ChopWavePicture.buckets))
            ctx.fill(p, with: .color(Color(red: rgb.0, green: rgb.1, blue: rgb.2)))
        }
    }

    private func drawCues(_ ctx: GraphicsContext, _ r: CGRect) {
        for (p, s, e) in cues {
            let x = r.minX + CGFloat(s) * r.width
            let on = p == selected
            if on {
                let xe = r.minX + CGFloat(e) * r.width
                ctx.fill(Path(CGRect(x: x, y: r.minY, width: max(1, xe - x), height: r.height)), with: .color(accent.opacity(0.18)))
                var end = Path()
                end.move(to: CGPoint(x: xe, y: r.minY - 4)); end.addLine(to: CGPoint(x: xe, y: r.maxY))
                ctx.stroke(end, with: .color(accent), lineWidth: 2)
                ctx.fill(Path(roundedRect: CGRect(x: xe - 5, y: r.maxY - 10, width: 10, height: 10), cornerRadius: 2), with: .color(accent))
            }
            var line = Path()
            line.move(to: CGPoint(x: x, y: r.minY - 4)); line.addLine(to: CGPoint(x: x, y: r.maxY))
            ctx.stroke(line, with: .color(on ? accent : ink.opacity(0.55)), lineWidth: on ? 2 : 1)
            let tag = CGRect(x: x - 9, y: r.minY - 20, width: 18, height: 14)
            ctx.fill(Path(roundedRect: tag, cornerRadius: 4), with: .color(on ? accent : ink.opacity(0.18)))
            ctx.draw(Text("\(p + 1)").font(.system(size: 9, weight: .heavy)).foregroundColor(on ? .black : ink),
                     at: CGPoint(x: tag.midX, y: tag.midY))
        }
    }
}

// MARK: Stems

private struct ChopStemsRow: View {
    @EnvironmentObject private var face: FaceState

    var body: some View {
        FacePlate(padding: 10, fit: false) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 5) {
                    FaceTitle("STEMS", size: 16, rule: true)
                    FaceSwitch("chop.stems")
                }
                .frame(width: 92, alignment: .leading)
                ForEach(Array(Chop.stemKeys.enumerated()), id: \.offset) { i, k in
                    FaceDivider()
                    HStack(spacing: 8) {
                        FaceLatch("chop.\(k)On", title: Chop.stemNames[i], width: 96)
                        KitFaceKnob("chop.\(k)", size: 46, label: "")
                    }
                    .opacity(face.on("chop.stems") ? 1 : 0.45)
                }
            }
        }
    }
}

// MARK: Pads

private struct ChopPadGrid: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance
    @ObservedObject var work: ChopWork
    let lights: [Float]

    var body: some View {
        let values = face.model.values
        let selected = face.index("chop.pad") - 1
        FacePlate(padding: 8, fit: false) {
            VStack(spacing: 6) {
                ForEach(0..<4, id: \.self) { row in
                    HStack(spacing: 6) {
                        ForEach(0..<8, id: \.self) { col in
                            let p = (3 - row) * 8 + col          // pad 1 bottom left, like a pad controller
                            ChopPad(number: p + 1, set: Chop.isSet(values, pad: p), selected: p == selected,
                                    light: p < lights.count ? lights[p] : 0,
                                    hue: work.hue(start: values[Chop.padIndex(p, .start)], end: values[Chop.padIndex(p, .end)]),
                                    press: { press(p) }, release: { instance.noteOff(Chop.rootNote + p) })
                        }
                    }
                }
            }
        }
    }

    private func press(_ p: Int) {
        if face.index("chop.pad") != p + 1 { face.tap("chop.pad", Double(p + 1)) }
        instance.noteOn(Chop.rootNote + p, velocity: 112)
    }
}

private struct ChopPad: View {
    /// A two-finger trackpad / mouse scroll passing over never takes this drag (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    let number: Int
    let set: Bool
    let selected: Bool
    let light: Float
    let hue: Float?
    let press: () -> Void
    let release: () -> Void
    @State private var down = false

    var body: some View {
        let tint: Color = hue.map { h in let c = ChopSlicer.rgb(h); return Color(red: c.0, green: c.1, blue: c.2) } ?? accent
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.clear)
                .background(NeuSurface(style: down ? .inset : .raised, fill: palette.control, corner: 8, depth: 2))
            if set {
                RoundedRectangle(cornerRadius: 8).fill(tint.opacity(0.22 + 0.6 * Double(light)))
                Rectangle().fill(tint).frame(height: 3).padding(.horizontal, 8).padding(.top, 5)
            }
            Text("\(number)")
                .font(.system(size: 12, weight: .heavy))
                .monospacedDigit()
                .foregroundStyle(set ? palette.textPrimary : palette.textDisabled)
                .padding(.leading, 8).padding(.top, 11)
            if selected {
                RoundedRectangle(cornerRadius: 8).strokeBorder(accent, lineWidth: 2)
            }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { pressStep in
                guard pressGate.admit(pressStep.startLocation) else { return }
                guard !down else { return }
                down = true
                press()
            }
            .onEnded { pressStep in
                guard pressGate.end(pressStep.startLocation) else { return }
                down = false
                release()
            })
        .accessibilityElement()
        .accessibilityLabel("Pad \(number)")
        .accessibilityValue(set ? (selected ? "Selected" : "Has a chop") : "Empty")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { press(); release() }
    }
}

/// The selected pad's settings.
private struct ChopPadPanel: View {
    @EnvironmentObject private var face: FaceState

    var body: some View {
        let pad = min(max(face.index("chop.pad") - 1, 0), Chop.padCount - 1)
        FacePlate("PAD \(pad + 1)", rule: true, titleSize: 16, padding: 10, fit: false) {
            VStack(spacing: 8) {
                HStack(alignment: .top, spacing: 6) {
                    KitFaceKnob(Chop.padID(pad, .level), size: 50, label: "LEVEL", top: true).frame(maxWidth: .infinity)
                    KitFaceKnob(Chop.padID(pad, .filter), size: 50, label: "FILTER", caption: "LP · HP", top: true).frame(maxWidth: .infinity)
                    KitFaceKnob(Chop.padID(pad, .attack), size: 50, label: "ATTACK", top: true).frame(maxWidth: .infinity)
                    KitFaceKnob(Chop.padID(pad, .release), size: 50, label: "RELEASE", top: true).frame(maxWidth: .infinity)
                    KitFaceKnob(Chop.padID(pad, .pitch), size: 50, label: "PITCH", top: true, format: .plain(0)).frame(maxWidth: .infinity)
                }
                HStack(spacing: 8) {
                    FaceLatch(Chop.padID(pad, .reverse), title: "REVERSE", width: 92)
                    FaceKeys(Chop.padID(pad, .output), names: ["MAIN", "2", "3", "4", "5"], height: 30, fontSize: 11, lamp: false)
                }
            }
        }
    }
}

// MARK: Chop tools, mode and voice

private struct ChopToolsRow: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance
    @ObservedObject var work: ChopWork

    var body: some View {
        FacePlate(padding: 10, fit: false) {
            HStack(spacing: 12) {
                VStack(spacing: 4) {
                    FaceActionKey(title: "FIND", width: 82) { work.findSamples(instance) }
                    FaceStepper(text: "\(face.index("chop.find"))",
                                back: { face.tap("chop.find", Double(face.index("chop.find") - 1)) },
                                next: { face.tap("chop.find", Double(face.index("chop.find") + 1)) })
                        .frame(height: 28)
                }
                FaceActionKey(title: "RANDOM", width: 96) { work.randomChops(instance) }
                FaceDivider()
                FaceActionKey(title: "SLICER", width: 90) { work.slice(instance) }
                VStack(alignment: .leading, spacing: 3) {
                    FaceKeys("chop.slices", height: 22, fontSize: 10, lamp: false).frame(width: 150)
                    FaceMenu("chop.sliceLen", width: 150) { Chop.sliceLengths[min(max($0, 0), Chop.sliceLengths.count - 1)] }
                        .frame(height: 30)
                }
                ChopSmallKey(title: "CLEAR", width: 56, height: 30) { work.clearPads(instance) }
                FaceDivider()
                VStack(spacing: 4) {
                    FaceKeys("chop.mode", height: 24, fontSize: 10.5).frame(width: 120)
                    FaceStepper(text: "PAD \(face.index("chop.keysPad"))",
                                back: { face.tap("chop.keysPad", Double(face.index("chop.keysPad") - 1)) },
                                next: { face.tap("chop.keysPad", Double(face.index("chop.keysPad") + 1)) })
                        .frame(height: 28)
                        .opacity(face.index("chop.mode") == 1 ? 1 : 0.4)
                }
                VStack(spacing: 4) {
                    FaceKeys("chop.play", height: 24, fontSize: 10, lamp: false).frame(width: 190)
                    FaceLatch("chop.choke", width: 90)
                }
                KitFaceKnob("chop.volume", size: 52, label: "VOLUME", inside: true)
            }
        }
    }
}

// MARK: Outputs

private struct ChopOutputsRow: View {
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.sessionHandle) private var handle
    let instance: KitInstance

    var body: some View {
        let routes = Chop.auxRoutes(face.model.extras)
        FacePlate(padding: 8, fit: false) {
            HStack(spacing: 12) {
                FaceTitle("OUTPUTS", size: 14, rule: true)
                ForEach(0..<Chop.auxOutputs, id: \.self) { k in
                    HStack(spacing: 6) {
                        FaceLabel("OUT \(k + 2)", size: 10)
                        menu(k, current: routes[k])
                    }
                }
            }
        }
    }

    private func name(_ id: String) -> String {
        guard !id.isEmpty else { return "OFF" }
        return handle.session?.project.buses.first { $0.id.uuidString == id }?.name ?? "OFF"
    }

    private func menu(_ k: Int, current: String) -> some View {
        Menu {
            Button { route(k, "") } label: { Text("Off") }
            ForEach(handle.session?.project.buses ?? [], id: \.id) { aux in
                Button { route(k, aux.id.uuidString) } label: {
                    if aux.id.uuidString == current { Label(aux.name, systemImage: "checkmark") } else { Text(aux.name) }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(name(current))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 2)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .heavy)).foregroundStyle(palette.textPrimary)
            }
            .padding(.horizontal, 8)
            .frame(width: 140, height: 28)
            .neuRaised(palette.control, corner: 7, depth: 2)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("Out \(k + 2) to")
        .accessibilityValue(name(current))
    }

    private func route(_ k: Int, _ id: String) {
        instance.model.setMany("Output \(k + 2)") { _, x in
            if id.isEmpty { x.strings.removeValue(forKey: "out\(k + 2)") } else { x.strings["out\(k + 2)"] = id }
        }
    }
}
