// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - TIMEBOMB's face (fuse magenta, VOLUME in ice blue)
//
// Header (LENGTH keys; the status line names the slot's two patterns) · SLOT keys 1 … 12 (switch
// live; automate SLOT to switch on the grid) · the pattern screen: EDIT TIME / VOLUME, the
// factory banks (36 each) for the line being edited, SHAPE keys for the picked node, SNAP, CLEAR ·
// the grid, LENGTH long, with the TIME line (magenta, depth written in beats down the left) and
// the VOLUME line (ice blue, level in %) over each other, the one being edited in front with its
// nodes and handles, the playhead and the read depth from the audio · SCRATCH (the jog wheel:
// turn it back while touching it to pull the sound back, up to a LENGTH; let go and it returns) ·
// TIME (SMOOTH, TIME MIX) and VOLUME (ATTACK, RELEASE, TENSION, VOLUME MIX) plates.
//
// On the grid: drag a node to move it (ends move up and down only), drag a diamond to bend its
// segment (CURVE, S-CURVE) or set its steps (STAIRS), double-tap to add a node (double-tap a node
// to remove it), tap a node to pick it (SHAPE keys then set the shape of the segment that ends at
// it). Two-finger tap, right-click or Control-click: Add Point Here, the five shapes, Delete Point,
// Reset Line. Every drag and tap is one undo step. Editing a factory pattern makes it the slot's
// own (saved with the song). Follows the shell's palette and theme like every stock face; the
// screen is dark glass in every theme.

extension FaceAccent {
    /// Fuse magenta: no other stock plug-in uses it.
    static let timebomb = FaceAccent(light: Color(red: 0.80, green: 0.10, blue: 0.62), dark: Color(red: 1.0, green: 0.36, blue: 0.84))
}

extension InstrumentFaces {
    @MainActor static func timebomb(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .timebomb) { TimebombFace(instance: i) })
    }
}

/// Which line the screen edits.
enum TimebombLayer: Equatable {
    case time, volume
    var title: String { self == .time ? "TIME" : "VOLUME" }
}

/// The VOLUME line's colour on the glass (the TIME line uses the accent).
private let timebombVolumeInk = Color(red: 0.35, green: 0.85, blue: 1.0)

/// What a context menu opened over: a node (its index) or an empty spot (x, y 0…1).
final class TimebombMenuTarget: ObservableObject {
    @Published var node: Int? = nil
    @Published var spot = CGPoint(x: 0.5, y: 0.5)
}

/// The last tap on the grid (double-tap), kept out of the view's state so taps never redraw it.
final class TimebombTapMemory {
    var time: TimeInterval = -10
    var at = CGPoint.zero
}

private struct TimebombFace: View {
    @EnvironmentObject private var face: FaceState
    let instance: KitInstance
    /// Held, not watched: only the grid and the platter redraw as the audio moves (60 times a second).
    @StateObject private var meters: FaceHold<FaceMeterRow>
    @State private var layer: TimebombLayer = .time
    @State private var picked: Int? = nil

    init(instance: KitInstance) {
        self.instance = instance
        _meters = StateObject(wrappedValue: FaceHold(FaceMeterRow(instance, 0..<7, step: 0.0005)))
    }

    var body: some View {
        let slot = face.index("timebomb.slot") + 1
        let m = meters.value
        VStack(spacing: KitFaceLayout.gap) {
            FaceHeader("TIMEBOMB", "Time and volume patterns", status: status(slot)) {
                FaceKeys("timebomb.length", height: 30, fontSize: 11, look: .solid).frame(width: 380)
            }
            HStack(spacing: 10) {
                FaceTitle("SLOT", size: 13)
                FaceKeys("timebomb.slot", height: 32, fontSize: 13, look: .solid)
            }
            HStack(spacing: KitFaceLayout.gap) {
                VStack(spacing: 6) {
                    TimebombToolbar(slot: slot, layer: $layer, picked: $picked)
                    TimebombScreen(instance: instance, slot: slot, layer: layer, picked: $picked, meterRow: m)
                }
                FacePlate("SCRATCH", titleSize: 15, padding: 10, fit: false) {
                    TimebombJog(instance: instance, meterRow: m)
                }
                .frame(width: 150)
            }
            .frame(maxHeight: .infinity)
            HStack(spacing: KitFaceLayout.gap) {
                FacePlate("TIME", titleSize: 17, padding: 10) {
                    HStack(alignment: .top, spacing: 6) {
                        KitFaceKnob("timebomb.smooth", size: 66, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("timebomb.timemix", size: 78, top: true, labelSize: 11).frame(maxWidth: .infinity)
                    }
                }
                .frame(width: 300)
                FacePlate("VOLUME", titleSize: 17, padding: 10) {
                    HStack(alignment: .top, spacing: 6) {
                        KitFaceKnob("timebomb.attack", size: 66, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("timebomb.release", size: 66, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("timebomb.tension", size: 66, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("timebomb.volmix", size: 78, top: true, labelSize: 11).frame(maxWidth: .infinity)
                    }
                }
            }
            .frame(height: 150)
        }
    }

    /// SLOT 3 · TIME: Tape Stop · VOLUME: Own pattern.
    private func status(_ slot: Int) -> String {
        "SLOT \(slot)  ·  TIME: \(timebombPatternName(face, slot: slot, layer: .time))  ·  VOLUME: \(timebombPatternName(face, slot: slot, layer: .volume))"
    }
}

/// The name of what a slot's line plays: a factory pattern, its own, or flat.
private func timebombPatternName(_ face: FaceState, slot: Int, layer: TimebombLayer) -> String {
    let id = layer == .time ? Timebomb.timeID(slot) : Timebomb.volumeID(slot)
    let n = face.index(id)
    if n > 0 { return layer == .time ? TimebombFactory.time(n).name : TimebombFactory.volume(n).name }
    let key = layer == .time ? Timebomb.timeKey(slot) : Timebomb.volumeKey(slot)
    return face.model.extras.numbers[key] == nil ? "Flat" : "Own pattern"
}

/// The pattern a slot's line plays now (factory or its own).
private func timebombPattern(_ face: FaceState, slot: Int, layer: TimebombLayer) -> TimebombPattern {
    let p = Timebomb.patterns(slot: slot, values: { face.model.value($0) }, extras: face.model.extras)
    return layer == .time ? p.time : p.volume
}

/// One edit of a slot's line: the line becomes the slot's own (saved in the extras), one undo step.
private func timebombEdit(_ face: FaceState, slot: Int, layer: TimebombLayer, _ label: String, _ change: (inout TimebombPattern) -> Void) {
    var p = timebombPattern(face, slot: slot, layer: layer)
    change(&p)
    p.sanitize()
    let id = layer == .time ? Timebomb.timeID(slot) : Timebomb.volumeID(slot)
    let key = layer == .time ? Timebomb.timeKey(slot) : Timebomb.volumeKey(slot)
    let index = face.definition.i(id)
    let numbers = p.numbers
    face.model.setMany(label) { values, extras in
        values[index] = 0
        extras.numbers[key] = numbers
    }
}

// MARK: Toolbar

private struct TimebombToolbar: View {
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    let slot: Int
    @Binding var layer: TimebombLayer
    @Binding var picked: Int?

    var body: some View {
        let pattern = timebombPattern(face, slot: slot, layer: layer)
        let node: TimebombNode? = picked.flatMap { $0 > 0 && $0 < pattern.nodes.count ? pattern.nodes[$0] : nil }
        HStack(spacing: 8) {
            ForEach([TimebombLayer.time, .volume], id: \.title) { l in
                Button {
                    layer = l
                    picked = nil
                } label: {
                    Text(l.title)
                        .font(.system(size: 11, weight: .heavy))
                        .foregroundStyle(layer == l ? Color.white : palette.textPrimary)
                        .frame(width: 64, height: 30)
                        .faceKey(on: layer == l, accent: l == .time ? accent : timebombVolumeInk, look: .solid)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Edit the \(l.title.lowercased()) line")
            }
            TimebombBankMenu(slot: slot, layer: layer, picked: $picked)
            Spacer(minLength: 4)
            ForEach(TimebombShape.allCases, id: \.rawValue) { shape in
                let on = node?.shape == shape
                Button {
                    guard let k = picked, node != nil else { return }
                    face.begin()
                    timebombEdit(face, slot: slot, layer: layer, "\(layer.title.lowercased()) shape") { p in
                        p.nodes[k].shape = shape
                        p.nodes[k].amount = shape.startAmount
                    }
                    face.end()
                } label: {
                    Text(shape.name)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(palette.textPrimary.opacity(node == nil ? 0.4 : 1))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(width: 48, height: 30)
                        .faceKey(on: on, accent: accent)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Shape \(shape.name.lowercased())")
            }
            FaceMenu("timebomb.snap", width: 100) { "SNAP " + Timebomb.snaps[min(max($0, 0), Timebomb.snaps.count - 1)].name }
            Button {
                face.begin()
                timebombEdit(face, slot: slot, layer: layer, "reset \(layer.title.lowercased()) line") { $0 = .flat }
                face.end()
                picked = nil
            } label: {
                Text("CLEAR")
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundStyle(palette.textPrimary)
                    .frame(width: 52, height: 30)
                    .faceKey(on: false, accent: accent)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Clear the \(layer.title.lowercased()) line")
        }
        .frame(height: 30)
    }
}

/// The factory banks for the line being edited (36 in three pages), plus a flat line.
private struct TimebombBankMenu: View {
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    let slot: Int
    let layer: TimebombLayer
    @Binding var picked: Int?

    var body: some View {
        let id = layer == .time ? Timebomb.timeID(slot) : Timebomb.volumeID(slot)
        let current = face.index(id)
        Menu {
            Button { flat() } label: { Text("Flat Line") }
            ForEach(0..<3, id: \.self) { page in
                Menu("\(page * 12 + 1) – \(page * 12 + 12)") {
                    ForEach(Array((page * 12 + 1)...(page * 12 + 12)), id: \.self) { n in
                        Button {
                            face.tap(id, Double(n))
                            picked = nil
                        } label: {
                            if n == current { Label(name(n), systemImage: "checkmark") } else { Text(name(n)) }
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 8) {
                Text(timebombPatternName(face, slot: slot, layer: layer))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 2)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundStyle(palette.textPrimary)
            }
            .padding(.horizontal, 10)
            .frame(width: 160, height: 30)
            .neuRaised(palette.control, corner: 7, depth: 2)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("\(layer.title.lowercased()) patterns")
    }

    private func name(_ n: Int) -> String {
        "\(n)  " + (layer == .time ? TimebombFactory.time(n).name : TimebombFactory.volume(n).name)
    }

    private func flat() {
        face.begin()
        timebombEdit(face, slot: slot, layer: layer, "flat \(layer.title.lowercased()) line") { $0 = .flat }
        face.end()
        picked = nil
    }
}

// MARK: The grid

private enum TimebombDrag: Equatable {
    case idle
    case node(Int)
    case handle(Int, start: Double)
    case nothing
}

private struct TimebombScreen: View {
    /// A two-finger trackpad / mouse scroll passing over never takes this drag (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    @State private var taps = TimebombTapMemory()
    @StateObject private var menu = TimebombMenuTarget()
    @EnvironmentObject private var face: FaceState
    @Environment(\.faceAccent) private var accent
    let instance: KitInstance
    let slot: Int
    let layer: TimebombLayer
    @Binding var picked: Int?
    @ObservedObject var meterRow: FaceMeterRow
    @State private var drag: TimebombDrag = .idle

    private var meters: [Float] { meterRow.values }

    var body: some View {
        let time = timebombPattern(face, slot: slot, layer: .time)
        let volume = timebombPattern(face, slot: slot, layer: .volume)
        let lengthBeats = currentLength
        let snapBeats = Timebomb.snaps[min(max(face.index("timebomb.snap"), 0), Timebomb.snaps.count - 1)].beats
        let phase = meters.count > Timebomb.Meter.phase ? Double(meters[Timebomb.Meter.phase]) : 0
        let depth = meters.count > Timebomb.Meter.depth ? Double(meters[Timebomb.Meter.depth]) : 0
        let gain = meters.count > Timebomb.Meter.gain ? Double(meters[Timebomb.Meter.gain]) : 1
        let timeInk = accent
        FaceScreen(glow: Float(min(1, depth * 2))) {
            GeometryReader { g in
                Canvas { ctx, size in
                    let r = TimebombScreen.plot(size)
                    TimebombScreen.grid(ctx, r, lengthBeats: lengthBeats, snapBeats: snapBeats, layer: layer)
                    let front = layer == .time ? time : volume
                    let back = layer == .time ? volume : time
                    let frontInk = layer == .time ? timeInk : timebombVolumeInk
                    let backInk = layer == .time ? timebombVolumeInk : timeInk
                    TimebombScreen.curve(ctx, r, back, ink: backInk.opacity(0.35), width: 1.5)
                    TimebombScreen.curve(ctx, r, front, ink: frontInk, width: 2.2)
                    TimebombScreen.handles(ctx, r, front, ink: frontInk)
                    TimebombScreen.nodes(ctx, r, front, ink: frontInk, picked: picked)
                    // The playhead and where the audio is reading from right now.
                    let px = r.minX + CGFloat(phase) * r.width
                    var head = Path()
                    head.move(to: CGPoint(x: px, y: r.minY))
                    head.addLine(to: CGPoint(x: px, y: r.maxY))
                    ctx.stroke(head, with: .color(FaceGlass.ink.opacity(0.7)), lineWidth: 1)
                    let dy = r.minY + CGFloat(min(max(depth, 0), 1)) * r.height
                    ctx.fill(Path(ellipseIn: CGRect(x: px - 4, y: dy - 4, width: 8, height: 8)), with: .color(timeInk))
                    let gy = r.maxY - CGFloat(min(max(gain, 0), 1)) * r.height
                    ctx.fill(Path(ellipseIn: CGRect(x: px - 3, y: gy - 3, width: 6, height: 6)), with: .color(timebombVolumeInk))
                    let caption = layer == .time ? "TIME: HOW FAR BACK (BEATS)" : "VOLUME (%)"
                    ctx.draw(Text(caption).font(.system(size: 10.5, weight: .heavy)).foregroundColor(frontInk),
                             at: CGPoint(x: r.minX + 4, y: 9), anchor: .leading)
                    ctx.draw(Text(Timebomb.lengths[min(max(face.index("timebomb.length"), 0), Timebomb.lengths.count - 1)].name)
                                .font(.system(size: 10.5, weight: .bold)).foregroundColor(FaceGlass.ink),
                             at: CGPoint(x: r.maxX - 4, y: 9), anchor: .trailing)
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        guard pressGate.admit(v.startLocation) else { return }
                        changed(v, size: g.size, snapBeats: snapBeats, lengthBeats: lengthBeats)
                    }
                    .onEnded { v in
                        guard pressGate.end(v.startLocation) else { return }
                        ended(v, size: g.size, snapBeats: snapBeats, lengthBeats: lengthBeats)
                    })
                .dawContextMenu {
                    TimebombGridMenu(target: menu, slot: slot, layer: layer, picked: $picked, snap: { p in
                        TimebombScreen.snapped(p, snapBeats: snapBeats, lengthBeats: lengthBeats, layer: layer)
                    })
                }
                .onDAWContextMenuOpen { p in
                    let r = TimebombScreen.plot(g.size)
                    let pattern = timebombPattern(face, slot: slot, layer: layer)
                    menu.node = TimebombScreen.nodeHit(p, r, pattern)
                    menu.spot = TimebombScreen.unit(p, r)
                    if let k = menu.node { picked = k }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(layer.title.lowercased()) pattern of slot \(slot)")
    }

    /// LENGTH in beats: the audio's, else the face's setting in 4/4.
    private var currentLength: Double {
        if meters.count > Timebomb.Meter.lengthBeats, meters[Timebomb.Meter.lengthBeats] > 0 { return Double(meters[Timebomb.Meter.lengthBeats]) }
        return Timebomb.lengthBeats(face.index("timebomb.length"), beatsPerBar: 4)
    }

    // MARK: Geometry

    static func plot(_ size: CGSize) -> CGRect {
        CGRect(x: 40, y: 20, width: max(size.width - 52, 10), height: max(size.height - 34, 10))
    }

    static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = a.x - b.x, dy = a.y - b.y
        return (dx * dx + dy * dy).squareRoot()
    }

    static func point(_ n: TimebombNode, _ r: CGRect) -> CGPoint {
        CGPoint(x: r.minX + CGFloat(n.x) * r.width, y: r.maxY - CGFloat(n.y) * r.height)
    }

    /// A screen point as x, y 0…1 (clamped).
    static func unit(_ p: CGPoint, _ r: CGRect) -> CGPoint {
        CGPoint(x: min(max((p.x - r.minX) / r.width, 0), 1), y: min(max((r.maxY - p.y) / r.height, 0), 1))
    }

    /// Where a segment's handle sits: half way along, on the line.
    static func handlePoint(_ p: TimebombPattern, _ k: Int, _ r: CGRect) -> CGPoint {
        let a = p.nodes[k - 1], b = p.nodes[k]
        let x = (a.x + b.x) / 2
        let y = a.y + (b.y - a.y) * TimebombPattern.segment(b.shape, b.amount, 0.5)
        return CGPoint(x: r.minX + CGFloat(x) * r.width, y: r.maxY - CGFloat(y) * r.height)
    }

    static func nodeHit(_ p: CGPoint, _ r: CGRect, _ pattern: TimebombPattern) -> Int? {
        var best: Int? = nil
        var bestD: CGFloat = 18
        for (k, n) in pattern.nodes.enumerated() {
            let q = point(n, r)
            let d = TimebombScreen.distance(q, p)
            if d < bestD { bestD = d; best = k }
        }
        return best
    }

    static func handleHit(_ p: CGPoint, _ r: CGRect, _ pattern: TimebombPattern) -> Int? {
        for k in 1..<pattern.nodes.count where pattern.nodes[k].shape.hasHandle {
            let q = handlePoint(pattern, k, r)
            if TimebombScreen.distance(q, p) < 16 { return k }
        }
        return nil
    }

    /// x on the SNAP grid; y on beats of depth (TIME) or eighths of the level (VOLUME).
    static func snapped(_ u: CGPoint, snapBeats: Double, lengthBeats: Double, layer: TimebombLayer) -> CGPoint {
        guard snapBeats > 0, lengthBeats > 0 else { return u }
        let xs = snapBeats / lengthBeats
        let x = min(max((Double(u.x) / xs).rounded() * xs, 0), 1)
        let ys = layer == .time ? snapBeats / lengthBeats : 0.125
        let y = layer == .time ? 1 - min(max(((1 - Double(u.y)) / ys).rounded() * ys, 0), 1) : min(max((Double(u.y) / ys).rounded() * ys, 0), 1)
        return CGPoint(x: x, y: y)
    }

    // MARK: Drawing

    static func grid(_ ctx: GraphicsContext, _ r: CGRect, lengthBeats: Double, snapBeats: Double, layer: TimebombLayer) {
        let ink = FaceGlass.ink
        let step = snapBeats > 0 ? snapBeats : 0.25
        let count = Int((lengthBeats / step).rounded())
        if count > 0 && count <= 256 {
            for k in 0...count {
                let beats = Double(k) * step
                let onBeat = abs(beats - beats.rounded()) < 1e-9
                let x = r.minX + CGFloat(beats / lengthBeats) * r.width
                var p = Path()
                p.move(to: CGPoint(x: x, y: r.minY))
                p.addLine(to: CGPoint(x: x, y: r.maxY))
                ctx.stroke(p, with: .color(ink.opacity(onBeat ? 0.22 : 0.08)), lineWidth: onBeat ? 1 : 0.6)
                if onBeat && k < count {
                    ctx.draw(Text("\(Int(beats.rounded()) + 1)").font(.system(size: 9, weight: .bold)).foregroundColor(ink.opacity(0.6)),
                             at: CGPoint(x: x + 3, y: r.maxY + 7), anchor: .leading)
                }
            }
        }
        // Rows: beats back (TIME) or 25 % steps (VOLUME).
        let rows = layer == .time ? max(Int(lengthBeats.rounded()), 1) : 4
        for k in 0...rows {
            let y = r.minY + CGFloat(Double(k) / Double(rows)) * r.height
            var p = Path()
            p.move(to: CGPoint(x: r.minX, y: y))
            p.addLine(to: CGPoint(x: r.maxX, y: y))
            ctx.stroke(p, with: .color(ink.opacity(0.14)), lineWidth: 0.8)
            let label: String
            if layer == .time {
                let back = Double(k) / Double(rows) * lengthBeats
                label = k == 0 ? "0" : String(format: "-%g", (back * 100).rounded() / 100)
            } else {
                label = "\(100 - k * 25)"
            }
            ctx.draw(Text(label).font(.system(size: 9.5, weight: .bold)).monospacedDigit().foregroundColor(ink.opacity(0.7)),
                     at: CGPoint(x: r.minX - 6, y: y), anchor: .trailing)
        }
    }

    static func curve(_ ctx: GraphicsContext, _ r: CGRect, _ pattern: TimebombPattern, ink: Color, width: CGFloat) {
        var path = Path()
        let steps = max(Int(r.width / 2), 2)
        var cursor = 0
        pattern.nodes.withUnsafeBufferPointer { b in
            for i in 0...steps {
                let x = Double(i) / Double(steps)
                let y = TimebombPattern.value(b.baseAddress!, b.count, min(x, 0.999_999), cursor: &cursor)
                let pt = CGPoint(x: r.minX + CGFloat(x) * r.width, y: r.maxY - CGFloat(y) * r.height)
                if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
            }
        }
        ctx.stroke(path, with: .color(ink.opacity(0.25)), style: StrokeStyle(lineWidth: width + 4, lineJoin: .round))
        ctx.stroke(path, with: .color(ink), style: StrokeStyle(lineWidth: width, lineJoin: .round))
    }

    static func handles(_ ctx: GraphicsContext, _ r: CGRect, _ pattern: TimebombPattern, ink: Color) {
        guard pattern.nodes.count > 1 else { return }
        for k in 1..<pattern.nodes.count where pattern.nodes[k].shape.hasHandle {
            let q = handlePoint(pattern, k, r)
            var d = Path()
            d.move(to: CGPoint(x: q.x, y: q.y - 6))
            d.addLine(to: CGPoint(x: q.x + 6, y: q.y))
            d.addLine(to: CGPoint(x: q.x, y: q.y + 6))
            d.addLine(to: CGPoint(x: q.x - 6, y: q.y))
            d.closeSubpath()
            ctx.fill(d, with: .color(Color.black.opacity(0.5)))
            ctx.stroke(d, with: .color(ink), lineWidth: 1.4)
            if pattern.nodes[k].shape == .stairs {
                let n = TimebombPattern.stairs(pattern.nodes[k].amount)
                ctx.draw(Text("\(n)").font(.system(size: 9, weight: .heavy)).foregroundColor(FaceGlass.ink),
                         at: CGPoint(x: q.x + 9, y: q.y - 8), anchor: .leading)
            }
        }
    }

    static func nodes(_ ctx: GraphicsContext, _ r: CGRect, _ pattern: TimebombPattern, ink: Color, picked: Int?) {
        for (k, n) in pattern.nodes.enumerated() {
            let q = point(n, r)
            let on = picked == k
            let s: CGFloat = on ? 7 : 5.5
            let rect = CGRect(x: q.x - s, y: q.y - s, width: 2 * s, height: 2 * s)
            ctx.fill(Path(ellipseIn: rect), with: .color(on ? ink : FaceGlass.ink))
            ctx.stroke(Path(ellipseIn: rect), with: .color(on ? FaceGlass.ink : ink), lineWidth: 1.5)
        }
    }

    // MARK: Gestures

    private func changed(_ v: DragGesture.Value, size: CGSize, snapBeats: Double, lengthBeats: Double) {
        let r = TimebombScreen.plot(size)
        let pattern = timebombPattern(face, slot: slot, layer: layer)
        let moved = abs(v.translation.width) > 3 || abs(v.translation.height) > 3
        if drag == .idle {
            if let k = TimebombScreen.nodeHit(v.startLocation, r, pattern) {
                drag = .node(k)
                picked = k
            } else if let k = TimebombScreen.handleHit(v.startLocation, r, pattern) {
                drag = .handle(k, start: pattern.nodes[k].amount)
                picked = k
            } else {
                drag = .nothing
            }
            if drag != .nothing { face.begin() }
        }
        guard moved else { return }
        switch drag {
        case .node(let k):
            let u = TimebombScreen.snapped(TimebombScreen.unit(v.location, r), snapBeats: snapBeats, lengthBeats: lengthBeats, layer: layer)
            timebombEdit(face, slot: slot, layer: layer, "move \(layer.title.lowercased()) point") { p in
                guard k < p.nodes.count else { return }
                let last = p.nodes.count - 1
                if k > 0 && k < last {
                    p.nodes[k].x = min(max(Double(u.x), p.nodes[k - 1].x), p.nodes[k + 1].x)
                }
                p.nodes[k].y = Double(u.y)
            }
        case .handle(let k, start: let start):
            let shape = pattern.nodes[k].shape
            let span = shape == .stairs ? r.height : r.height / 2
            let amount = start - Double(v.translation.height / span)
            timebombEdit(face, slot: slot, layer: layer, shape == .stairs ? "stairs" : "bend") { p in
                guard k < p.nodes.count else { return }
                p.nodes[k].amount = amount
            }
        case .idle, .nothing:
            break
        }
    }

    private func ended(_ v: DragGesture.Value, size: CGSize, snapBeats: Double, lengthBeats: Double) {
        let was = drag
        drag = .idle
        if was != .nothing && was != .idle { face.end() }
        let moved = abs(v.translation.width) > 3 || abs(v.translation.height) > 3
        guard !moved else { return }
        // A tap: the second within 0.35 s near the first adds a node there (or removes the one tapped).
        let now = ProcessInfo.processInfo.systemUptime
        let double = now - taps.time < 0.35 && TimebombScreen.distance(taps.at, v.location) < 24
        taps.time = double ? -10 : now
        taps.at = v.location
        guard double else { return }
        let r = TimebombScreen.plot(size)
        let pattern = timebombPattern(face, slot: slot, layer: layer)
        if let k = TimebombScreen.nodeHit(v.location, r, pattern) {
            guard k > 0 && k < pattern.nodes.count - 1 else { return }
            face.begin()
            timebombEdit(face, slot: slot, layer: layer, "delete \(layer.title.lowercased()) point") { $0.nodes.remove(at: k) }
            face.end()
            picked = nil
        } else {
            let u = TimebombScreen.snapped(TimebombScreen.unit(v.location, r), snapBeats: snapBeats, lengthBeats: lengthBeats, layer: layer)
            picked = TimebombScreen.add(face, slot: slot, layer: layer, at: u)
        }
    }

    /// Adds a node (one undo step) and returns its index.
    static func add(_ face: FaceState, slot: Int, layer: TimebombLayer, at u: CGPoint) -> Int? {
        let pattern = timebombPattern(face, slot: slot, layer: layer)
        guard pattern.nodes.count < TimebombPattern.maxNodes else { return nil }
        let x = Double(u.x)
        let k = pattern.nodes.firstIndex { $0.x > x } ?? pattern.nodes.count - 1
        guard k > 0 else { return nil }
        face.begin()
        timebombEdit(face, slot: slot, layer: layer, "add \(layer.title.lowercased()) point") { p in
            p.nodes.insert(TimebombNode(x: x, y: Double(u.y)), at: k)
        }
        face.end()
        return k
    }
}

/// The grid's context menu: add a point, the shape of the segment ending at a point, delete it, reset.
private struct TimebombGridMenu: View {
    @EnvironmentObject private var face: FaceState
    @ObservedObject var target: TimebombMenuTarget
    let slot: Int
    let layer: TimebombLayer
    @Binding var picked: Int?
    let snap: (CGPoint) -> CGPoint

    var body: some View {
        let pattern = timebombPattern(face, slot: slot, layer: layer)
        if let k = target.node, k < pattern.nodes.count {
            if k > 0 {
                ForEach(TimebombShape.allCases, id: \.rawValue) { shape in
                    Button {
                        face.begin()
                        timebombEdit(face, slot: slot, layer: layer, "\(layer.title.lowercased()) shape") { p in
                            guard k < p.nodes.count else { return }
                            p.nodes[k].shape = shape
                            p.nodes[k].amount = shape.startAmount
                        }
                        face.end()
                    } label: {
                        if pattern.nodes[k].shape == shape { Label(shape.name.capitalized, systemImage: "checkmark") } else { Text(shape.name.capitalized) }
                    }
                }
            }
            if k > 0 && k < pattern.nodes.count - 1 {
                Divider()
                Button(role: .destructive) {
                    face.begin()
                    timebombEdit(face, slot: slot, layer: layer, "delete \(layer.title.lowercased()) point") { p in
                        if k < p.nodes.count - 1 { p.nodes.remove(at: k) }
                    }
                    face.end()
                    picked = nil
                } label: { Text("Delete Point") }
            }
        } else {
            Button {
                picked = TimebombScreen.add(face, slot: slot, layer: layer, at: snap(target.spot))
            } label: { Text("Add Point Here") }
        }
        Divider()
        Button {
            face.begin()
            timebombEdit(face, slot: slot, layer: layer, "reset \(layer.title.lowercased()) line") { $0 = .flat }
            face.end()
            picked = nil
        } label: { Text("Reset Line") }
    }
}

// MARK: Jog

/// SCRATCH: a platter. Touch it and turn it back (anticlockwise) to pull the sound back, a beat
/// per turn, up to a LENGTH; turn forward to come back; let go and it returns to the pattern.
private struct TimebombJog: View {
    @State private var pressGate = PressGate()
    @Environment(\.faceAccent) private var accent
    @PaletteWatch() private var palette: ColorPalette
    let instance: KitInstance
    @ObservedObject var meterRow: FaceMeterRow
    @State private var lastAngle: Double? = nil
    @State private var beatsBack = 0.0
    @State private var held = false

    private var meters: [Float] { meterRow.values }

    var body: some View {
        let jog = meters.count > Timebomb.Meter.jog ? Double(meters[Timebomb.Meter.jog]) : 0
        let length = meters.count > Timebomb.Meter.lengthBeats ? max(Double(meters[Timebomb.Meter.lengthBeats]), 1) : 4
        VStack(spacing: 8) {
            GeometryReader { g in
                let side = min(g.size.width, g.size.height)
                ZStack {
                    Circle().fill(FaceGlass.bottom)
                    Circle().stroke(palette.well, lineWidth: 6)
                    ForEach(0..<12, id: \.self) { k in
                        Rectangle()
                            .fill(FaceGlass.ink.opacity(k == 0 ? 0.9 : 0.25))
                            .frame(width: k == 0 ? 3 : 1.5, height: side * 0.16)
                            .offset(y: -side * 0.3)
                            .rotationEffect(.degrees(Double(k) * 30 - jog * 360))
                    }
                    Circle().fill(held ? accent : palette.control).frame(width: side * 0.26, height: side * 0.26)
                    Circle().trim(from: 0, to: CGFloat(min(jog / length, 1)))
                        .stroke(accent, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .frame(width: side * 0.92, height: side * 0.92)
                }
                .frame(width: side, height: side)
                .position(x: g.size.width / 2, y: g.size.height / 2)
                .contentShape(Circle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        guard pressGate.admit(v.startLocation) else { return }
                        turn(v.location, center: CGPoint(x: g.size.width / 2, y: g.size.height / 2), length: length)
                    }
                    .onEnded { v in
                        _ = pressGate.end(v.startLocation)
                        release()
                    })
            }
            Text(String(format: "%.2f BEATS BACK", jog))
                .font(.system(size: 11, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(palette.textPrimary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Scratch")
        .accessibilityValue(String(format: "%.2f beats back", jog))
        .onDisappear { release() }
    }

    private var dsp: TimebombDSP? { instance.processor?.dsp as? TimebombDSP }

    private func turn(_ p: CGPoint, center: CGPoint, length: Double) {
        let angle = atan2(Double(p.y - center.y), Double(p.x - center.x))
        if let last = lastAngle {
            var d = angle - last
            if d > .pi { d -= 2 * .pi }
            if d < -.pi { d += 2 * .pi }
            // Anticlockwise (negative on screen) pulls back: a whole turn is a beat.
            beatsBack = min(max(beatsBack - d / (2 * .pi), 0), length)
        } else {
            beatsBack = 0
        }
        lastAngle = angle
        held = true
        dsp?.jog[0] = beatsBack
        dsp?.jog[1] = 1
    }

    private func release() {
        lastAngle = nil
        beatsBack = 0
        held = false
        dsp?.jog[1] = 0
        dsp?.jog[0] = 0
    }
}
