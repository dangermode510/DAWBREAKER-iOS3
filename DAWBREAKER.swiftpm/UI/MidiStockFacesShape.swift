// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Stock MIDI FX faces that reshape what is played: CONTROL, KEYMAP, VELOCITY, REMAP
//
//   CONTROL   the LFO's controller as a live waveform (the area under it lit, the head riding
//             the right edge), SHAPE keys with the shape drawn under them, CC · RATE · DEPTH · CENTER.
//   KEYMAP    SEMITONES · OCTAVE, SNAP, ROOT and SCALE keys; LIVE notes and a keyboard that
//             outlines the keys played and lights where they land (the scale dotted while SNAP is on).
//   VELOCITY  the CURVE on glass (in → out, MIN and MAX drawn, each played note flashing on the
//             curve where it lands), LIVE velocities, SCALE · OFFSET · CURVE · MIN · MAX.
//   REMAP     SOURCE keys, IN CC · OUT CC · ADD · SCALE, THRU; the MAP on glass (in → out, the
//             last value riding the line) and the LIVE controller in (dashed) and out (lit).
// The curves come from the same helpers the engine uses (Catalog/Modules/MidiModules.swift).

// MARK: CONTROL

struct ControlStockFace: View {
    @EnvironmentObject var ctx: MidiFaceContext

    var body: some View {
        let cc = ctx.index("control.cc")
        VStack(spacing: KitFaceLayout.gap) {
            MidiFaceHeader(status: status)
            MidiLiveScreen(trace: .controller(input: { !$0.out && $0.kind == 0xB0 && Int($0.data1) == cc ? Int($0.data2) : nil },
                                              output: { $0.out && $0.kind == 0xB0 && Int($0.data1) == cc ? Int($0.data2) : nil }),
                           caption: "LIVE · CC \(cc)", hint: "THE LFO RUNS WHILE THE TRACK PLAYS")
                .frame(maxHeight: .infinity)
            HStack(spacing: KitFaceLayout.gap) {
                FacePlate("SHAPE", rule: true, fit: false) {
                    VStack(spacing: 8) {
                        MidiKeys(id: "control.shape", height: 38, fontSize: 12)
                            .frame(height: 46)
                        ControlShapePreview()
                    }
                }
                .frame(width: 470)
                FacePlate("LFO", rule: true) {
                    HStack(alignment: .top, spacing: 6) {
                        MidiKnob(id: "control.cc", size: 64, format: .plain(0))
                        MidiKnob(id: "control.rate", size: 64)
                        MidiKnob(id: "control.depth", size: 64)
                        MidiKnob(id: "control.offset", size: 64, format: .plain(0))
                    }
                }
            }
            .frame(height: 220)
        }
    }

    private var status: String {
        ["CC \(ctx.index("control.cc"))", "RATE " + ctx.spec("control.rate").formatted(ctx.value("control.rate")),
         ctx.spec("control.shape").formatted(ctx.value("control.shape")),
         "DEPTH " + ctx.spec("control.depth").formatted(ctx.value("control.depth")),
         "CENTER \(ctx.index("control.offset"))"].joined(separator: "  ·  ")
    }
}

/// Two cycles of the SHAPE at DEPTH around CENTER, as controller values (0–127).
private struct ControlShapePreview: View {
    @EnvironmentObject var ctx: MidiFaceContext
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent

    /// The LFO's output (−1…1) at `phase` cycles for each SHAPE (RANDOM: fixed held steps).
    static func lfo(_ shape: Int, _ phase: Double) -> Float {
        let p = phase - floor(phase)
        switch shape {
        case 1: return Float(p < 0.5 ? p * 4 - 1 : 3 - p * 4)
        case 2: return p < 0.5 ? 1 : -1
        case 3: return Float(p * 2 - 1)
        case 4:
            let steps: [Float] = [0.6, -0.3, 0.9, -0.8, 0.1, -0.5, 0.7, -0.1]
            return steps[Int(phase * 4) & 7]
        default: return Float(sin(p * 2 * .pi))
        }
    }

    var body: some View {
        let shape = ctx.index("control.shape"), depth = Float(ctx.value("control.depth")), center = Float(ctx.value("control.offset"))
        Canvas { gc, size in
            let well = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 8)
            gc.fill(well, with: .color(palette.well))
            var mid = Path(); mid.move(to: CGPoint(x: 0, y: size.height / 2)); mid.addLine(to: CGPoint(x: size.width, y: size.height / 2))
            gc.stroke(mid, with: .color(palette.textPrimary.opacity(0.15)), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
            var line = Path()
            let n = 200
            for i in 0...n {
                let v = ControlModule.value(Self.lfo(shape, Double(i) / Double(n) * 2), center: center, depth: depth)
                let pt = CGPoint(x: size.width * CGFloat(i) / CGFloat(n), y: 6 + (size.height - 12) * CGFloat(1 - Double(v) / 127))
                if i == 0 { line.move(to: pt) } else { line.addLine(to: pt) }
            }
            gc.stroke(line, with: .color(accent.opacity(0.3)), style: StrokeStyle(lineWidth: 6, lineJoin: .round))
            gc.stroke(line, with: .color(accent), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
        }
        .accessibilityElement()
        .accessibilityLabel("Shape preview")
    }
}

// MARK: KEYMAP

struct KeymapStockFace: View {
    @EnvironmentObject var ctx: MidiFaceContext

    var body: some View {
        let scale = MusicScale.all[max(0, min(ctx.index("keymap.scale"), MusicScale.all.count - 1))]
        let snap = ctx.on("keymap.snap")
        VStack(spacing: KitFaceLayout.gap) {
            MidiFaceHeader(status: status(scale), lamp: snap) {
                HStack(spacing: 8) {
                    MidiLatch(id: "keymap.follow", title: "PROJECT KEY", width: 140)
                    MidiLatch(id: "keymap.snap", title: "SNAP")
                }
            }
            HStack(spacing: KitFaceLayout.gap) {
                FacePlate("MOVE", rule: true) {
                    HStack(alignment: .top, spacing: 6) {
                        MidiKnob(id: "keymap.semitones", size: 70, format: .semitones)
                        MidiKnob(id: "keymap.octave", size: 70, format: .signed(0))
                    }
                }
                .frame(width: 280)
                FacePlate("ROOT", rule: true) { MidiKeys(id: "keymap.root", height: 34, fontSize: 12, rows: 2) }
                    .opacity(snap ? 1 : 0.5)
            }
            .frame(height: 140)
            FacePlate("SCALE", rule: true) { MidiKeys(id: "keymap.scale", height: 28, fontSize: 11, rows: 3) }
                .opacity(snap ? 1 : 0.5)
                .frame(height: 140)
            MidiLiveScreen(trace: .notes, hint: "PLAY NOTES: GHOSTS ARE WHAT YOU PLAYED")
                .frame(maxHeight: .infinity)
            FacePlate(padding: 8) {
                MidiKeyboard(low: 36, octaves: 4, marks: snap ? Set(scale.degrees.map { ($0 + ctx.index("keymap.root")) % 12 }) : [])
                    .frame(height: 76)
            }
            .frame(height: 92)
        }
    }

    private func status(_ scale: MusicScale) -> String {
        let move = ctx.index("keymap.semitones") + 12 * ctx.index("keymap.octave")
        let shift = move == 0 ? "NO MOVE" : String(format: "%+d SEMITONES", move)
        let snap = ctx.on("keymap.snap") ? "SNAP TO " + MusicalKey.noteNames[ctx.index("keymap.root") % 12] + " " + scale.name.uppercased() : "NO SNAP"
        return shift + "  ·  " + snap
    }
}

// MARK: VELOCITY

struct VelocityStockFace: View {
    @EnvironmentObject var ctx: MidiFaceContext

    var body: some View {
        VStack(spacing: KitFaceLayout.gap) {
            MidiFaceHeader(status: status)
            HStack(spacing: KitFaceLayout.gap) {
                VelocityCurveScreen()
                    .frame(width: 400)
                VStack(spacing: KitFaceLayout.gap) {
                    MidiLiveScreen(trace: .velocity, caption: "LIVE · GHOSTS IN, LIT OUT", hint: "PLAY NOTES")
                        .frame(maxHeight: .infinity)
                    FacePlate("SHAPE", rule: true) {
                        HStack(alignment: .top, spacing: 4) {
                            MidiKnob(id: "velocity.scale", size: 60)
                            MidiKnob(id: "velocity.offset", size: 60, format: .signed(0))
                            MidiKnob(id: "velocity.curve", size: 60, format: .signed(2))
                            MidiKnob(id: "velocity.min", size: 60, format: .plain(0))
                            MidiKnob(id: "velocity.max", size: 60, format: .plain(0))
                        }
                    }
                    .frame(height: 170)
                }
            }
            .frame(maxHeight: .infinity)
        }
    }

    private var status: String {
        ["SCALE " + ctx.spec("velocity.scale").formatted(ctx.value("velocity.scale")),
         String(format: "OFFSET %+d", ctx.index("velocity.offset")), String(format: "CURVE %+.2f", ctx.value("velocity.curve")),
         "LIMITS \(ctx.index("velocity.min"))–\(ctx.index("velocity.max"))"].joined(separator: "  ·  ")
    }
}

/// In (across) to out (up) through every setting, MIN and MAX as dashed lines, and each note
/// played in the last second and a half flashing on the curve where it landed.
private struct VelocityCurveScreen: View {
    @EnvironmentObject var ctx: MidiFaceContext
    @Environment(\.faceAccent) private var accent

    var body: some View {
        let scale = Float(ctx.value("velocity.scale")), offset = Float(ctx.value("velocity.offset")), curve = Float(ctx.value("velocity.curve"))
        let lo = ctx.index("velocity.min"), hi = ctx.index("velocity.max")
        let map = { (v: Int) in Int(VelocityModule.mapped(v, scale: scale, offset: offset, curve: curve, min: lo, max: hi)) }
        MidiGlassPlot(caption: "CURVE", note: "IN → OUT") { frame, gc, size, accent in
            func pt(_ i: Int, _ o: Int) -> CGPoint { CGPoint(x: size.width * CGFloat(i) / 127, y: size.height * CGFloat(1 - Double(o) / 127)) }
            var diagonal = Path(); diagonal.move(to: pt(0, 0)); diagonal.addLine(to: pt(127, 127))
            gc.stroke(diagonal, with: .color(FaceGlass.ink.opacity(0.18)), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
            var limits = Path()
            for l in [lo, hi] { limits.move(to: pt(0, l)); limits.addLine(to: pt(127, l)) }
            gc.stroke(limits, with: .color(accent.opacity(0.45)), style: StrokeStyle(lineWidth: 1, dash: [6, 4]))
            var line = Path()
            for v in 1...127 { if v == 1 { line.move(to: pt(v, map(v))) } else { line.addLine(to: pt(v, map(v))) } }
            gc.stroke(line, with: .color(accent.opacity(0.3)), style: StrokeStyle(lineWidth: 7, lineJoin: .round))
            gc.stroke(line, with: .color(accent), style: StrokeStyle(lineWidth: 2.5, lineJoin: .round))
            for e in frame.events where !e.out && e.isNoteOn {
                let a = frame.age(e.frame)
                guard a < 1.5 else { continue }
                let p = pt(Int(e.data2), map(Int(e.data2)))
                let t = 1 - a / 1.5
                let r = CGFloat(4 + 8 * (1 - t))
                gc.fill(Path(ellipseIn: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)), with: .color(Color.white.opacity(t)))
                gc.stroke(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)), with: .color(accent.opacity(t)), lineWidth: 2)
            }
        }
    }
}

// MARK: REMAP

struct RemapStockFace: View {
    @EnvironmentObject var ctx: MidiFaceContext

    var body: some View {
        let source = ctx.index("remap.source"), inCC = ctx.index("remap.in"), outCC = ctx.index("remap.out")
        let pickIn = { (e: MidiActivity.Event) -> Int? in RemapStockFace.sourceValue(e, source: source, inCC: inCC) }
        VStack(spacing: KitFaceLayout.gap) {
            MidiFaceHeader(status: status, lamp: ctx.on("remap.thru")) { MidiLatch(id: "remap.thru", title: "THRU") }
            HStack(spacing: KitFaceLayout.gap) {
                FacePlate("SOURCE", rule: true) { MidiKeys(id: "remap.source", fontSize: 12) }
                    .frame(width: 420)
                FacePlate("MAP", rule: true) {
                    HStack(alignment: .top, spacing: 4) {
                        MidiKnob(id: "remap.in", size: 60, format: .plain(0), dim: source != 0)
                        MidiKnob(id: "remap.out", size: 60, format: .plain(0))
                        MidiKnob(id: "remap.add", size: 60, format: .signed(0))
                        MidiKnob(id: "remap.scale", size: 60)
                    }
                }
            }
            .frame(height: 160)
            HStack(spacing: KitFaceLayout.gap) {
                RemapTransferScreen(pickIn: pickIn)
                    .frame(width: 340)
                MidiLiveScreen(trace: .controller(input: { $0.out ? nil : pickIn($0) },
                                                  output: { $0.out && $0.kind == 0xB0 && Int($0.data1) == outCC ? Int($0.data2) : nil }),
                               caption: "LIVE · DASHED IN, LIT OUT", hint: "MOVE THE SOURCE CONTROLLER")
            }
            .frame(maxHeight: .infinity)
        }
    }

    /// The 0–127 value `e` carries when it is the SOURCE (the same rule as RemapModule).
    static func sourceValue(_ e: MidiActivity.Event, source: Int, inCC: Int) -> Int? {
        switch (source, e.kind) {
        case (0, 0xB0) where Int(e.data1) == inCC: return Int(e.data2)
        case (1, 0xD0): return Int(e.data1)
        case (2, 0xE0): return Int(e.data2)
        default: return nil
        }
    }

    private var status: String {
        let from = ["CC \(ctx.index("remap.in"))", "AFTERTOUCH", "PITCH BEND"][max(0, min(2, ctx.index("remap.source")))]
        return [from + " → CC \(ctx.index("remap.out"))", String(format: "ADD %+d", ctx.index("remap.add")),
                "SCALE " + ctx.spec("remap.scale").formatted(ctx.value("remap.scale")),
                ctx.on("remap.thru") ? "ORIGINAL KEPT" : "ORIGINAL REPLACED"].joined(separator: "  ·  ")
    }
}

/// In (across) to out (up) after ADD and SCALE, the last value in riding the line.
private struct RemapTransferScreen: View {
    @EnvironmentObject var ctx: MidiFaceContext
    let pickIn: (MidiActivity.Event) -> Int?

    var body: some View {
        let add = Float(ctx.value("remap.add")), scale = Float(ctx.value("remap.scale"))
        let pickIn = self.pickIn
        MidiGlassPlot(caption: "MAP", note: "IN → OUT") { frame, gc, size, accent in
            func pt(_ i: Int, _ o: Int) -> CGPoint { CGPoint(x: size.width * CGFloat(i) / 127, y: size.height * CGFloat(1 - Double(o) / 127)) }
            var diagonal = Path(); diagonal.move(to: pt(0, 0)); diagonal.addLine(to: pt(127, 127))
            gc.stroke(diagonal, with: .color(FaceGlass.ink.opacity(0.18)), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
            var line = Path()
            for v in 0...127 {
                let p = pt(v, Int(RemapModule.mapped(v, add: add, scale: scale)))
                if v == 0 { line.move(to: p) } else { line.addLine(to: p) }
            }
            gc.stroke(line, with: .color(accent.opacity(0.3)), style: StrokeStyle(lineWidth: 7, lineJoin: .round))
            gc.stroke(line, with: .color(accent), style: StrokeStyle(lineWidth: 2.5, lineJoin: .round))
            if let last = frame.events.last(where: { !$0.out && pickIn($0) != nil }), let v = pickIn(last) {
                let p = pt(v, Int(RemapModule.mapped(v, add: add, scale: scale)))
                let t = max(0, 1 - frame.age(last.frame) / 2)
                var guide = Path()
                guide.move(to: CGPoint(x: p.x, y: size.height)); guide.addLine(to: p); guide.addLine(to: CGPoint(x: 0, y: p.y))
                gc.stroke(guide, with: .color(accent.opacity(0.25 + 0.5 * t)), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
                gc.fill(Path(ellipseIn: CGRect(x: p.x - 6, y: p.y - 6, width: 12, height: 12)), with: .color(accent.opacity(0.4 + 0.6 * t)))
                gc.fill(Path(ellipseIn: CGRect(x: p.x - 2.5, y: p.y - 2.5, width: 5, height: 5)), with: .color(.white))
            }
        }
    }
}

// MARK: Plot on glass

/// A square-ish plot on the screen glass, redrawn at the display's rate while the MIDI FX is
/// busy and resting after (its picture still follows the knobs: they redraw the face).
struct MidiGlassPlot: View {
    @EnvironmentObject var ctx: MidiFaceContext
    @Environment(\.faceAccent) private var accent
    let caption: String
    var note: String?
    let draw: (MidiFrame, GraphicsContext, CGSize, Color) -> Void

    var body: some View {
        let feed = ctx.feed, accent = self.accent, draw = self.draw
        RestingTimeline(settle: 2, moving: { feed.moving() }) { _ in
            let frame = MidiFrame(feed.source)
            FaceScreen {
                ZStack {
                    Canvas { gc, size in draw(frame, gc, size, accent) }
                        .padding(EdgeInsets(top: 34, leading: 14, bottom: 14, trailing: 14))
                    FaceScreenCaption(left: caption, right: note)
                }
            }
        }
    }
}
