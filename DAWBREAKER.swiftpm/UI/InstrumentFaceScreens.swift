// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import Combine

// MARK: - The instrument faces' waveform screens
//
// Every waveform on a face is real sound, drawn so it reads at a glance:
//
//   SCOPE   (VOLT, SPECTRA's pad, VECTOR's pad)  a few periods of the output, started on an
//           upward zero crossing so a held note stands still: the timbre itself. Turn a knob
//           and the wave changes shape under your finger.
//   STRIKE  (HORNLINE)  the newest note from its first sample: the
//           write head draws it across the screen as it plays (attack, body, decay, a fall or
//           a swell), and it stays there after the note ends.
//
// While nothing plays, each screen shows what the patch WILL do: an offline render of one
// note with the face's values (Engine/Kit/KitPreview.swift), drawn dimmer as a ghost; it is
// remade only when a value changes (debounced, on a background queue). The live picture is
// drawn over the ghost, so a note shows how it compares to the patch's own shape.
//
// Cost: a screen polls the instrument's scope ring 60 times a second and only publishes when a
// new block arrived; the line's glow and the screen's backlight follow the level, so a hit flares; a sleeping instrument (two seconds after its last sound) writes nothing,
// so an idle face does no drawing. Only the screens redraw; the controls never move with them.

// MARK: Live feed

/// The live pictures one screen draws, read from the instrument's scope ring.
final class FaceWaveFeed: ObservableObject {
    enum Mode {
        /// `window` samples of the newest sound from an upward zero crossing.
        case scope(window: Int)
        /// The newest note: `columns` min / max columns over `seconds` from its onset.
        case strike(seconds: Double, columns: Int)
    }

    struct Picture: Equatable {
        /// SCOPE: 256 points, −1…1 before scaling (also filled in STRIKE mode for overlays).
        var scope: [Float] = []
        /// STRIKE: min / max pairs, `filled` of them written.
        var columns: [Float] = []
        var filled = 0
        /// Sound is coming out now.
        var live = false
        /// 0…1: how loud the newest sound is (the glow follows it).
        var energy: Float = 0
    }

    @Published private(set) var picture = Picture()
    private weak var instance: KitInstance?
    private let mode: Mode
    private var timer: Timer?
    private var lastWritten = -1
    private var mark = -1
    private var notes: Float = -1
    private var columns: [Float] = []
    private var filled = 0
    private var inColumn = 0
    private var lo: Float = 0, hi: Float = 0
    private var perColumn = 1

    init(instance: KitInstance, mode: Mode) {
        self.instance = instance
        self.mode = mode
        if case .strike(let seconds, let count) = mode {
            columns = [Float](repeating: 0, count: count * 2)
            perColumn = max(1, Int(seconds * instance.sampleRate) / max(count, 1))
            filled = count
        }
        let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    deinit { timer?.invalidate() }

    private func tick() {
        guard let instance else { return }
        let ring = instance.mailbox.scope
        let written = ring.written
        let fresh = written != lastWritten
        lastWritten = written
        switch mode {
        case .scope(let window):
            guard fresh else { return }
            publishScope(ring, window: window, into: nil)
        case .strike:
            strike(instance, ring)
        }
    }

    /// The newest sound as 256 points from an upward zero crossing (empty when silent).
    private static func scopePoints(_ ring: KitScopeRing, window: Int) -> [Float] {
        let x = ring.read(min(KitScopeRing.size, window * 2))
        guard KitPreview.peak(x, floor: 0) > 1e-4 else { return [] }
        let c = KitPreview.cycles(x, from: 1, count: window)
        guard !c.isEmpty else { return [] }
        let step = max(1, window / 256)
        return stride(from: 0, to: c.count, by: step).prefix(256).map { (c[$0] * 256).rounded() / 256 }
    }

    private func publishScope(_ ring: KitScopeRing, window: Int, into base: Picture?) {
        var p = base ?? picture
        p.scope = FaceWaveFeed.scopePoints(ring, window: window)
        p.live = !p.scope.isEmpty
        p.energy = FaceWaveFeed.energy(p.scope)
        if p != picture { picture = p }
    }

    private func strike(_ instance: KitInstance, _ ring: KitScopeRing) {
        let new = ring.readNew(since: &mark)
        let count = instance.mailbox.meters[KitFaceMeters.notes]
        var start = 0
        if notes < 0 {
            notes = count
        } else if count != notes {
            // A new note: start over from where it begins in this block.
            notes = count
            for i in columns.indices { columns[i] = 0 }
            filled = 0
            inColumn = 0
            lo = 0; hi = 0
            start = KitPreview.onset(new)
        }
        let total = columns.count / 2
        var changed = false
        if filled < total && start < new.count {
            for i in start..<new.count {
                let s = new[i]
                lo = min(lo, s); hi = max(hi, s)
                inColumn += 1
                if inColumn >= perColumn {
                    columns[filled * 2] = (lo * 512).rounded() / 512
                    columns[filled * 2 + 1] = (hi * 512).rounded() / 512
                    filled += 1
                    inColumn = 0
                    lo = 0; hi = 0
                    changed = true
                    if filled >= total { break }
                }
            }
        }
        var p = picture
        if changed {
            p.columns = columns
            p.filled = filled
        }
        if !new.isEmpty {
            p.scope = FaceWaveFeed.scopePoints(ring, window: 1024)
        } else if p.live {
            p.scope = []
        }
        p.live = !p.scope.isEmpty
        p.energy = FaceWaveFeed.energy(p.scope)
        if p != picture { picture = p }
    }

    /// The level that drives the glow: the wave's peak, shaped so quiet notes still glow a little.
    static func energy(_ points: [Float]) -> Float {
        guard !points.isEmpty else { return 0 }
        let peak = KitPreview.peak(points, floor: 0)
        return (min(sqrtf(peak * 1.4), 1) * 20).rounded() / 20
    }
}

// MARK: Preview (offline)

/// The patch's own shape, rendered offline when the face's values change.
final class FacePreview: ObservableObject {
    struct Shot: Equatable {
        /// A few periods after the attack, 256 points.
        var cycles: [Float] = []
        /// Min / max pairs of the whole note.
        var envelope: [Float] = []
    }

    @Published private(set) var shot = Shot()
    private static let queue = DispatchQueue(label: "DAWBREAKER.FacePreview", qos: .utility)
    private var generation = 0
    private var lastKey: [Double] = []
    private var pending: DispatchWorkItem?

    /// Renders `note` (held `hold` of `seconds`) with `values` after a short pause (a turning
    /// knob makes one render when it rests, not one per step). Nothing happens when the values
    /// are the ones already shown.
    func request(_ make: @escaping () -> KitSynthDSP, values: [Double], note: Int, velocity: Int = 100,
                 seconds: Double, hold: Double, window: Int = 1024, columns: Int = 300, object: AnyObject? = nil) {
        let key = values + [Double(note), seconds, hold]
        guard key != lastKey else { return }
        lastKey = key
        generation += 1
        let generation = self.generation
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in
            FacePreview.queue.async {
                let rate = 48_000.0
                let x = KitPreview.render(make, values: values, note: note, velocity: velocity, seconds: seconds, hold: hold,
                                          sampleRate: rate, object: object)
                let c = KitPreview.cycles(x, from: Int(min(0.18, hold * 0.6) * rate), count: window)
                let step = max(1, window / 256)
                let cycles = stride(from: 0, to: c.count, by: step).prefix(256).map { c[$0] }
                let shot = Shot(cycles: cycles, envelope: KitPreview.envelope(x, columns: columns))
                DispatchQueue.main.async {
                    guard let self, self.generation == generation else { return }
                    if shot != self.shot { self.shot = shot }
                }
            }
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }
}

// MARK: Drawing

enum FaceWaveDraw {
    /// A line through `points` (−peak…peak fills the rect) with a soft glow under it.
    static func line(_ ctx: GraphicsContext, _ points: [Float], in r: CGRect, color: Color, peak: Float? = nil,
                     glow: Bool = true, width: CGFloat = 1.6, energy: Float = 0) {
        guard points.count > 1 else { return }
        let p = peak ?? KitPreview.peak(points, floor: 0.2)
        var path = Path()
        for (i, v) in points.enumerated() {
            let pt = CGPoint(x: r.minX + CGFloat(i) / CGFloat(points.count - 1) * r.width,
                             y: r.midY - CGFloat(v / p) * (r.height / 2) * 0.9)
            if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
        }
        if glow {
            // The glow flares with the level: wider and brighter on a hit.
            let e = CGFloat(min(max(energy, 0), 1))
            ctx.stroke(path, with: .color(color.opacity(0.14 + 0.22 * Double(e))), style: StrokeStyle(lineWidth: width * (5 + 5 * e), lineCap: .round, lineJoin: .round))
            ctx.stroke(path, with: .color(color.opacity(0.3 + 0.35 * Double(e))), style: StrokeStyle(lineWidth: width * (2.4 + 1.6 * e), lineCap: .round, lineJoin: .round))
        }
        ctx.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width * (1 + 0.35 * CGFloat(min(max(energy, 0), 1))), lineCap: .round, lineJoin: .round))
    }

    /// Min / max pairs as a mirrored filled shape with a glowing edge, `count` of them drawn
    /// over `total` columns from the left.
    static func envelope(_ ctx: GraphicsContext, _ pairs: [Float], count: Int, total: Int, in r: CGRect, color: Color,
                         peak: Float? = nil, fill: Double = 0.35, edge: Bool = true) {
        let n = min(count, pairs.count / 2)
        guard n > 1, total > 1 else { return }
        var p = peak ?? 0
        if peak == nil {
            for v in pairs.prefix(n * 2) { p = max(p, abs(v)) }
            p = max(p, 0.05)
        }
        let dx = r.width / CGFloat(total - 1)
        let scale = (r.height / 2) * 0.92 / CGFloat(p)
        var top = Path(), bottom = Path()
        for i in 0..<n {
            let x = r.minX + CGFloat(i) * dx
            let yTop = r.midY - CGFloat(pairs[i * 2 + 1]) * scale
            let yBottom = r.midY - CGFloat(pairs[i * 2]) * scale
            if i == 0 { top.move(to: CGPoint(x: x, y: yTop)); bottom.move(to: CGPoint(x: x, y: yBottom)) }
            else { top.addLine(to: CGPoint(x: x, y: yTop)); bottom.addLine(to: CGPoint(x: x, y: yBottom)) }
        }
        var area = top
        for i in stride(from: n - 1, through: 0, by: -1) {
            area.addLine(to: CGPoint(x: r.minX + CGFloat(i) * dx, y: r.midY - CGFloat(pairs[i * 2]) * scale))
        }
        area.closeSubpath()
        ctx.fill(area, with: .linearGradient(Gradient(colors: [color.opacity(fill), color.opacity(fill * 0.45), color.opacity(fill)]),
                                             startPoint: CGPoint(x: r.midX, y: r.minY), endPoint: CGPoint(x: r.midX, y: r.maxY)))
        if edge {
            for path in [top, bottom] {
                ctx.stroke(path, with: .color(color.opacity(0.25)), style: StrokeStyle(lineWidth: 4, lineJoin: .round))
                ctx.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 1.2, lineJoin: .round))
            }
        }
    }

    /// Faint guide lines: the centre and quarter heights.
    static func grid(_ ctx: GraphicsContext, in r: CGRect, color: Color) {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.midY)); p.addLine(to: CGPoint(x: r.maxX, y: r.midY))
        ctx.stroke(p, with: .color(color.opacity(0.22)), lineWidth: 1)
        var q = Path()
        for f in [0.25, 0.75] {
            let y = r.minY + r.height * CGFloat(f)
            q.move(to: CGPoint(x: r.minX, y: y)); q.addLine(to: CGPoint(x: r.maxX, y: y))
        }
        ctx.stroke(q, with: .color(color.opacity(0.08)), style: StrokeStyle(lineWidth: 1, dash: [3, 5]))
    }
}

// MARK: Screens

/// The dark glass every waveform sits in (a display: dark in every theme), in a soft well.
struct FaceScreen<Content: View>: View {
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    let corner: CGFloat
    /// 0…1: the backlight under the glass (follows the sound's level).
    let glow: Float
    let content: () -> Content

    init(corner: CGFloat = 12, glow: Float = 0, @ViewBuilder content: @escaping () -> Content) {
        self.corner = corner
        self.glow = glow
        self.content = content
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        content()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // A dark, glass-edged telemetry well. The real scope/meters remain
            // untouched; their existing DSP feeds still own every bright pixel.
            .background(StockHybridScreenSurface(accent: accent, corner: corner, glow: glow))
            .clipShape(shape)
            .padding(4)
            .stockHybridWell(palette.well, corner: corner + 4)
    }
}

/// The screens' glass and the writing on it (the same in every theme).
enum FaceGlass {
    static let top = Color(red: 0.15, green: 0.145, blue: 0.14)
    static let bottom = Color(red: 0.075, green: 0.07, blue: 0.07)
    static let ink = Color(white: 0.86)
}

/// A caption written on a screen's glass, top left (and optional top right).
struct FaceScreenCaption: View {
    @Environment(\.faceAccent) private var accent
    let left: String
    var right: String?
    var accentRight = true

    var body: some View {
        HStack {
            Text(left)
                .font(.system(size: 11.5, weight: .bold))
                .kerning(1.2)
                .foregroundStyle(FaceGlass.ink)
            Spacer()
            if let right {
                Text(right)
                    .font(.system(size: 11.5, weight: .bold))
                    .kerning(1.6)
                    .foregroundStyle(accentRight ? accent : FaceGlass.ink)
            }
        }
        .lineLimit(1)
        .padding(.horizontal, 14).padding(.top, 9)
        .frame(maxHeight: .infinity, alignment: .top)
        .allowsHitTesting(false)
    }
}

/// Keeps a screen's preview in step with the face's values.
private struct PreviewDriver: ViewModifier {
    @EnvironmentObject private var face: FaceState
    let preview: FacePreview
    let note: Int
    let seconds: Double
    let hold: Double
    let columns: Int

    func body(content: Content) -> some View {
        content.onReceive(face.model.$values) { values in
            guard let make = face.definition.makeSynth else { return }
            preview.request(make, values: values, note: note, seconds: seconds, hold: hold, columns: columns)
        }
    }
}

/// SCOPE: the output's waveform, standing still on a held note; the patch's own wave (ghost)
/// while nothing plays.
struct FaceScopeScreen: View {
    @Environment(\.faceAccent) private var accent
    @StateObject private var feed: FaceWaveFeed
    @StateObject private var preview = FacePreview()
    let caption: String?
    let note: Int

    init(instance: KitInstance, caption: String? = nil, note: Int = 48, window: Int = 1024) {
        _feed = StateObject(wrappedValue: FaceWaveFeed(instance: instance, mode: .scope(window: window)))
        self.caption = caption
        self.note = note
    }

    var body: some View {
        let live = feed.picture
        let ghost = preview.shot.cycles
        let color = accent
        FaceScreen(glow: live.energy) {
            ZStack {
                Canvas { ctx, size in
                    let r = CGRect(x: 10, y: caption == nil ? 8 : 26, width: size.width - 20, height: size.height - (caption == nil ? 16 : 32))
                    FaceWaveDraw.grid(ctx, in: r, color: FaceGlass.ink)
                    if live.live {
                        FaceWaveDraw.line(ctx, live.scope, in: r, color: color, width: 1.8, energy: live.energy)
                    } else {
                        FaceWaveDraw.line(ctx, ghost, in: r, color: color.opacity(0.75), width: 1.5)
                    }
                }
                if let caption { FaceScreenCaption(left: caption, right: live.live ? "LIVE" : "PREVIEW", accentRight: live.live) }
            }
        }
        .modifier(PreviewDriver(preview: preview, note: note, seconds: 0.45, hold: 0.45, columns: 64))
    }
}

/// STRIKE: the newest note drawn from its onset across the screen (write head while it plays),
/// over the patch's own note as a ghost.
struct FaceStrikeScreen: View {
    @Environment(\.faceAccent) private var accent
    @StateObject private var feed: FaceWaveFeed
    @StateObject private var preview = FacePreview()
    let caption: String?
    let right: String?
    let center: String?
    let note: Int
    let seconds: Double
    let hold: Double
    let columns: Int

    init(instance: KitInstance, caption: String? = nil, right: String? = nil, center: String? = nil, note: Int = 48, seconds: Double = 2,
         hold: Double = 1.2, columns: Int = 320) {
        _feed = StateObject(wrappedValue: FaceWaveFeed(instance: instance, mode: .strike(seconds: seconds, columns: columns)))
        self.caption = caption
        self.right = right
        self.center = center
        self.note = note
        self.seconds = seconds
        self.hold = hold
        self.columns = columns
    }

    var body: some View {
        let live = feed.picture
        let ghost = preview.shot.envelope
        let color = accent
        let total = columns
        let hasCaption = caption != nil || right != nil || center != nil
        FaceScreen(glow: live.energy) {
            ZStack {
                Canvas { ctx, size in
                    let r = CGRect(x: 12, y: hasCaption ? 26 : 10, width: size.width - 24, height: size.height - (hasCaption ? 34 : 20))
                    FaceWaveDraw.grid(ctx, in: r, color: FaceGlass.ink)
                    // One scale for ghost and live, so a note compares with the patch's shape.
                    var peak = KitPreview.peak(ghost, floor: 0.05)
                    if live.filled > 1 { peak = max(peak, KitPreview.peak(Array(live.columns.prefix(live.filled * 2)), floor: 0.05)) }
                    FaceWaveDraw.envelope(ctx, ghost, count: ghost.count / 2, total: ghost.count / 2, in: r, color: color,
                                          peak: peak, fill: live.filled > 1 ? 0.10 : 0.22, edge: live.filled <= 1)
                    if live.filled > 1 {
                        FaceWaveDraw.envelope(ctx, live.columns, count: live.filled, total: total, in: r, color: color, peak: peak,
                                              fill: 0.42 + 0.3 * Double(live.energy))
                        if live.filled < total {
                            // The write head: a bright bar that flares with the level.
                            let x = r.minX + CGFloat(live.filled - 1) / CGFloat(total - 1) * r.width
                            var head = Path()
                            head.move(to: CGPoint(x: x, y: r.minY)); head.addLine(to: CGPoint(x: x, y: r.maxY))
                            let e = Double(live.energy)
                            ctx.stroke(head, with: .color(color.opacity(0.2 + 0.3 * e)), lineWidth: 5 + 6 * e)
                            ctx.stroke(head, with: .color(color.opacity(0.7 + 0.3 * e)), lineWidth: 1.2)
                        }
                    }
                }
                if caption != nil || right != nil { FaceScreenCaption(left: caption ?? "", right: right) }
                if let center {
                    Text(center)
                        .font(.system(size: 12, weight: .bold))
                        .kerning(3.2)
                        .foregroundStyle(FaceGlass.ink)
                        .lineLimit(1)
                        .padding(.top, 9)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .allowsHitTesting(false)
                }
            }
        }
        .modifier(PreviewDriver(preview: preview, note: note, seconds: seconds, hold: hold, columns: columns))
    }
}

// MARK: Envelope and LFO pictures (live)
