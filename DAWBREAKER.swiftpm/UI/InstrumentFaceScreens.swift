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
//   STRIKE  (SUBLINE, GRAND, HORNLINE, PULSE)  the newest note from its first sample: the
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
            .background(
                shape.fill(LinearGradient(colors: [FaceGlass.top, FaceGlass.bottom], startPoint: .top, endPoint: .bottom)
                    .shadow(.inner(color: Color.black.opacity(0.7), radius: 5, x: 2, y: 3)))
            )
            .background(shape.fill(RadialGradient(colors: [accent.opacity(0.08 + 0.22 * Double(min(max(glow, 0), 1))), Color.clear],
                                                   center: .center, startRadius: 4, endRadius: 420)))
            .clipShape(shape)
            .padding(5)
            .neuInset(palette.well, corner: corner + 4, depth: 2)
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
    /// Also draw the live wave faintly across the screen (GRAND's strings).
    let strings: Bool

    init(instance: KitInstance, caption: String? = nil, right: String? = nil, center: String? = nil, note: Int = 48, seconds: Double = 2,
         hold: Double = 1.2, columns: Int = 320, strings: Bool = false) {
        _feed = StateObject(wrappedValue: FaceWaveFeed(instance: instance, mode: .strike(seconds: seconds, columns: columns)))
        self.caption = caption
        self.right = right
        self.center = center
        self.note = note
        self.seconds = seconds
        self.hold = hold
        self.columns = columns
        self.strings = strings
    }

    var body: some View {
        let live = feed.picture
        let ghost = preview.shot.envelope
        let color = accent
        let total = columns
        let strings = self.strings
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
                    if strings && live.live {
                        for k in 0..<3 {
                            let band = r.insetBy(dx: 0, dy: r.height * CGFloat(0.12 + 0.1 * Double(k)))
                            FaceWaveDraw.line(ctx, live.scope, in: band, color: color.opacity((0.22 - 0.05 * Double(k)) * (0.6 + Double(live.energy))),
                                              glow: false, width: 0.8)
                        }
                    }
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

/// When the newest note started and whether its key is still down, for the envelope and LFO
/// pictures. Ticks only while voices sound.
final class FaceNoteClock: ObservableObject {
    @Published private(set) var elapsed: Double = -1
    @Published private(set) var releasedAt: Double = -1
    private weak var instance: KitInstance?
    private var timer: Timer?
    private var notes: Float = -1
    private var started = Date.distantPast
    private var released: Date?

    init(_ instance: KitInstance) {
        self.instance = instance
        let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
    deinit { timer?.invalidate() }

    private func tick() {
        guard let m = instance?.mailbox.meters else { return }
        let count = m[KitFaceMeters.notes]
        let now = Date()
        if notes < 0 { notes = count }
        if count != notes {
            notes = count
            started = now
            released = nil
        }
        let sounding = m[KitFaceMeters.voices] > 0
        guard sounding else {
            if elapsed >= 0 { elapsed = -1; releasedAt = -1 }
            return
        }
        if m[KitFaceMeters.held] < 0.5 && released == nil { released = now }
        if m[KitFaceMeters.held] >= 0.5 { released = nil }
        elapsed = now.timeIntervalSince(started)
        releasedAt = released.map { $0.timeIntervalSince(started) } ?? -1
    }
}

/// An ADSR drawn from its knobs (times on a log-ish scale so short and long both read), with a
/// dot riding it while a note plays.
struct FaceEnvelopeCurve: View {
    @EnvironmentObject private var face: FaceState
    @Environment(\.faceAccent) private var accent
    @PaletteWatch() private var palette: ColorPalette
    @ObservedObject var clock: FaceNoteClock
    let a: String, d: String, s: String, r: String
    let sync: FaceEnvSync?

    init(clock: FaceNoteClock, a: String, d: String, s: String, r: String, sync: FaceEnvSync? = nil) {
        self.clock = clock
        self.a = a; self.d = d; self.s = s; self.r = r
        self.sync = sync
    }

    /// A stage's time in seconds: its knob, or its note value at the song tempo while synced.
    private func time(_ knob: String, _ division: String?, synced: Bool) -> Double {
        guard synced, let division else { return face.value(knob) }
        return TempoSync.seconds(tempo: ModuleClock.tempo, division: face.index(division))
    }

    var body: some View {
        let synced = sync.map { face.on($0.toggle) } ?? false
        let at = time(a, sync?.attack, synced: synced), dt = time(d, sync?.decay, synced: synced)
        let sl = face.value(s) / 100, rt = time(r, sync?.release, synced: synced)
        let elapsed = clock.elapsed, releasedAt = clock.releasedAt
        let color = accent
        let line = palette.textPrimary.opacity(0.15)
        Canvas { ctx, size in
            FaceEnvelopeCurve.draw(ctx, size, a: at, d: dt, s: sl, r: rt, elapsed: elapsed, releasedAt: releasedAt, color: color, base: line)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Display width of a stage: grows with its time, slowly.
    private static func span(_ t: Double) -> CGFloat { CGFloat(0.1 + log10(1 + max(t, 0) * 10)) }

    static func draw(_ ctx: GraphicsContext, _ size: CGSize, a: Double, d: Double, s: Double, r: Double,
                     elapsed: Double, releasedAt: Double, color: Color, base: Color) {
        let wa = span(a), wd = span(d), ws: CGFloat = 0.55, wr = span(r)
        let total = wa + wd + ws + wr
        let w = size.width, h = size.height - 4
        let x1 = w * wa / total, x2 = x1 + w * wd / total, x3 = x2 + w * ws / total
        let ys = 2 + h * CGFloat(1 - s)
        var p = Path()
        p.move(to: CGPoint(x: 0, y: h + 2))
        p.addLine(to: CGPoint(x: x1, y: 2))
        p.addQuadCurve(to: CGPoint(x: x2, y: ys), control: CGPoint(x: x1 + (x2 - x1) * 0.25, y: ys))
        p.addLine(to: CGPoint(x: x3, y: ys))
        p.addQuadCurve(to: CGPoint(x: w, y: h + 2), control: CGPoint(x: x3 + (w - x3) * 0.2, y: h + 2))
        var fill = p
        fill.closeSubpath()
        var floor = Path()
        floor.move(to: CGPoint(x: 0, y: h + 2)); floor.addLine(to: CGPoint(x: w, y: h + 2))
        ctx.stroke(floor, with: .color(base), lineWidth: 1)
        ctx.fill(fill, with: .linearGradient(Gradient(colors: [color.opacity(0.3), color.opacity(0.04)]),
                                             startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: 0, y: size.height)))
        ctx.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
        // The playing note's place on the curve.
        guard elapsed >= 0 else { return }
        var x: CGFloat, level: Double
        if releasedAt >= 0 && elapsed >= releasedAt {
            let held = min(releasedAt, a + d)
            let start = held < a ? held / max(a, 1e-4) : (held < a + d ? 1 - (1 - s) * ((held - a) / max(d, 1e-4)) : s)
            let f = min((elapsed - releasedAt) / max(r, 1e-4), 1)
            x = x3 + (w - x3) * CGFloat(f)
            level = start * (1 - f)
        } else if elapsed < a {
            let f = elapsed / max(a, 1e-4)
            x = x1 * CGFloat(f); level = f
        } else if elapsed < a + d {
            let f = (elapsed - a) / max(d, 1e-4)
            x = x1 + (x2 - x1) * CGFloat(f); level = 1 - (1 - s) * f
        } else {
            let f = min((elapsed - a - d) / 2, 1)
            x = x2 + (x3 - x2) * CGFloat(f); level = s
        }
        let y = 2 + h * CGFloat(1 - level)
        ctx.fill(Path(ellipseIn: CGRect(x: x - 6, y: y - 6, width: 12, height: 12)), with: .color(color.opacity(0.25)))
        ctx.fill(Path(ellipseIn: CGRect(x: x - 3.5, y: y - 3.5, width: 7, height: 7)), with: .color(color))
    }
}

/// An LFO's wave (two periods), moving at its rate while a note plays.
struct FaceLFOCurve: View {
    @EnvironmentObject private var face: FaceState
    @Environment(\.faceAccent) private var accent
    @ObservedObject var clock: FaceNoteClock
    let rate: String
    let depth: String?
    /// (SYNC key, note-value parameter): while on, the wave runs at the note value at the song tempo.
    let sync: (toggle: String, division: String)?

    init(clock: FaceNoteClock, rate: String, depth: String? = nil, sync: (toggle: String, division: String)? = nil) {
        self.clock = clock
        self.rate = rate
        self.depth = depth
        self.sync = sync
    }

    var body: some View {
        let hz = sync.flatMap { face.on($0.toggle) ? TempoSync.hz(tempo: ModuleClock.tempo, division: face.index($0.division)) : nil }
            ?? face.value(rate)
        let amount = depth.map { max(0.15, face.value($0) / 100) } ?? 1
        let phase = clock.elapsed >= 0 ? clock.elapsed * hz : 0
        let color = accent
        Canvas { ctx, size in
            var p = Path()
            let steps = 96
            for i in 0...steps {
                let t = Double(i) / Double(steps)
                let v = sin(2 * Double.pi * (t * 2 + phase))
                let pt = CGPoint(x: CGFloat(t) * size.width, y: size.height / 2 - CGFloat(v * amount) * (size.height / 2 - 3))
                if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
            }
            ctx.stroke(p, with: .color(color.opacity(0.2)), style: StrokeStyle(lineWidth: 5, lineCap: .round))
            ctx.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
