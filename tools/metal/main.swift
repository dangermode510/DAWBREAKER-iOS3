// tools/metal: the shared Metal renderer's portable half (Graphics/DrawList.swift) and its
// shader arithmetic, checked on Linux. The coverage functions below are a line-for-line copy of
// Graphics/DrawShaders.metal (rule 7 fails if the .metal changes without this copy changing).
import Foundation

var pass = 0, fail = 0
func check(_ ok: Bool, _ what: String) {
    if ok { pass += 1 } else { fail += 1; print("  FAIL \(what)") }
}
let args = CommandLine.arguments
let app = args.count > 1 ? args[1] : "DAWBREAKER.swiftpm"
func source(_ rel: String) -> String { (try? String(contentsOfFile: app + "/" + rel, encoding: .utf8)) ?? "" }

// MARK: 1. Layouts shared with the shader

check(MemoryLayout<DrawPrim>.stride == 96, "DrawPrim is 96 bytes (DBPrim)")
check(MemoryLayout<DrawPrim>.offset(of: \DrawPrim.box) == 0 && MemoryLayout<DrawPrim>.offset(of: \DrawPrim.a) == 16
      && MemoryLayout<DrawPrim>.offset(of: \DrawPrim.b) == 32 && MemoryLayout<DrawPrim>.offset(of: \DrawPrim.clip) == 48
      && MemoryLayout<DrawPrim>.offset(of: \DrawPrim.kind) == 64 && MemoryLayout<DrawPrim>.offset(of: \DrawPrim.channel) == 68,
      "DrawPrim field offsets match DBPrim")
check(MemoryLayout<DBFrameData>.stride == 16, "DBFrameData is 16 bytes (DBFrame)")
check(MemoryLayout<DBPackData>.stride == 96 && MemoryLayout<DBPackData>.offset(of: \DBPackData.bounds) == 64
      && MemoryLayout<DBPackData>.offset(of: \DBPackData.count) == 80, "DBPackData matches DBPack (colors[4], bounds, count)")
let shader = source("Graphics/DrawShaders.metal")
check(shader.contains("struct DBPrim {\n    float4 box;\n    float4 a;\n    float4 b;\n    float4 clip;\n    uint kind;\n    uint channel;\n    uint pad0;\n    uint pad1;\n    float4 pad2;\n};"),
      "DBPrim fields in the .metal are in DrawPrim's order")
check(shader.contains("struct DBPack {\n    float4 colors[4];  // premultiplied\n    float4 bounds;     // points\n    uint count;\n};"),
      "DBPack fields in the .metal are in DBPackData's order")
check(shader.contains("case 0: cov = dbRect") && shader.contains("case 1: cov = dbTrapezoid") && shader.contains("default: cov = dbEllipse")
      && shader.contains("bool hit = p.kind == 2u ? dbInSegment")
      && DrawPrim.rect == 0 && DrawPrim.trapezoid == 1 && DrawPrim.segment == 2 && DrawPrim.ellipse == 3 && DrawPrim.quad == 4, "shape kinds agree")

// MARK: 2. The shader's arithmetic (copy of Graphics/DrawShaders.metal)

typealias F4 = SIMD4<Float>
typealias F2 = SIMD2<Float>
func dbSpan(_ lo: Float, _ hi: Float, _ a: Float, _ b: Float) -> Float { max(0, min(hi, b) - max(lo, a)) }
func dbRect(_ c: F2, _ r: F4) -> Float { dbSpan(c.x - 0.5, c.x + 0.5, r.x, r.z) * dbSpan(c.y - 0.5, c.y + 0.5, r.y, r.w) }
func mix(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }
func dbClampedLine(_ xa: Float, _ xb: Float, _ ya: Float, _ yb: Float, _ lo: Float, _ hi: Float) -> Float {
    let w = xb - xa, d = yb - ya
    if w <= 0 { return 0 }
    if abs(d) < 1e-6 { return w * min(max(ya, lo), hi) }
    let t0 = min(max((lo - ya) / d, 0), 1), t1 = min(max((hi - ya) / d, 0), 1)
    let ta = min(t0, t1), tb = max(t0, t1)
    let inside = (tb - ta) * (ya + d * (ta + tb) * 0.5)
    return w * (ta * min(max(ya, lo), hi) + inside + (1 - tb) * min(max(yb, lo), hi))
}
func dbTrapezoid(_ c: F2, _ a: F4, _ b: F4) -> Float {
    let lo = max(c.x - 0.5, a.x), hi = min(c.x + 0.5, a.y)
    if hi <= lo || a.y <= a.x { return 0 }
    let t0 = (lo - a.x) / (a.y - a.x), t1 = (hi - a.x) / (a.y - a.x)
    let top0 = mix(a.z, a.w, t0), top1 = mix(a.z, a.w, t1)
    let bottom0 = mix(b.x, b.y, t0), bottom1 = mix(b.x, b.y, t1)
    let y0 = c.y - 0.5, y1 = c.y + 0.5
    return abs(dbClampedLine(lo, hi, bottom0, bottom1, y0, y1) - dbClampedLine(lo, hi, top0, top1, y0, y1))
}
func length(_ v: F2) -> Float { (v * v).sum().squareRoot() }
func dot(_ a: F2, _ b: F2) -> Float { (a * b).sum() }
func dbSample(_ k: UInt32) -> F2 {
    F2((Float(k) + 0.5) / 32 - 0.5, (Float((k &* 13) & 31) + 0.5) / 32 - 0.5)
}
func dbInSegment(_ q: F2, _ a: F4, _ hw: Float, _ round: Bool) -> Bool {
    let p0 = F2(a.x, a.y), d = F2(a.z, a.w) - p0
    let len = length(d)
    if len <= 0 { return false }
    let u = d / len
    let along = dot(q - p0, u)
    if round { return length(q - (p0 + u * min(max(along, 0), len))) <= hw }
    return along >= 0 && along <= len && abs(dot(q - p0, F2(-u.y, u.x))) <= hw
}
func dbInQuad(_ q: F2, _ a: F4, _ b: F4) -> Bool {
    let p = [F2(a.x, a.y), F2(a.z, a.w), F2(b.x, b.y), F2(b.z, b.w)]
    var side: Float = 0
    for i in 0..<4 {
        let e = p[(i + 1) % 4] - p[i]
        if length(e) <= 1e-6 { continue }
        let cr = e.x * (q.y - p[i].y) - e.y * (q.x - p[i].x)
        if cr == 0 { continue }
        if side == 0 { side = cr } else if (cr > 0) != (side > 0) { return false }
    }
    return side != 0
}
func dbEllipse(_ c: F2, _ r: F4) -> Float {
    let centre = (F2(r.x, r.y) + F2(r.z, r.w)) * 0.5
    let half = (F2(r.z, r.w) - F2(r.x, r.y)) * 0.5
    let radius = F2(max(half.x, 1e-4), max(half.y, 1e-4))
    let k = length((c - centre) / radius)
    let d = (k - 1) * min(radius.x, radius.y)
    return min(max(0.5 - d, 0), 1)
}

/// The GPU's picture of `list`: premultiplied RGBA per pixel.
func gpuRender(_ list: DrawList<F4>, w: Int, h: Int, scale: Float) -> [F4] {
    var prims: [DrawPrim] = [], packs: [DrawPack] = []
    DrawBatch.build(list, size: CGSize(width: CGFloat(Float(w) / scale), height: CGFloat(Float(h) / scale)), scale: CGFloat(scale),
                    color: { $0 }, into: &prims, packs: &packs)
    var out = [F4](repeating: .zero, count: w * h)
    var cov = [F4](repeating: .zero, count: w * h)
    var masks = [SIMD4<UInt32>](repeating: .zero, count: w * h)
    for pack in packs {
        for run in pack.runs { for p in prims[run.first..<(run.first + run.count)] {
            // The quad's pixels: centres inside box × scale.
            let x0 = max(0, Int((p.box.x * scale - 0.5).rounded(.up))), x1 = min(w - 1, Int((p.box.z * scale - 0.5).rounded(.down)))
            let y0 = max(0, Int((p.box.y * scale - 0.5).rounded(.up))), y1 = min(h - 1, Int((p.box.w * scale - 0.5).rounded(.down)))
            guard x1 >= x0, y1 >= y0 else { continue }
            for y in y0...y1 { for x in x0...x1 {
                let c = F2(Float(x) + 0.5, Float(y) + 0.5)
                let k = Int(p.channel)
                if run.stroke {
                    let a = p.a * scale, b = p.b * scale, clip = p.clip * scale
                    var m: UInt32 = 0
                    for s in 0..<UInt32(32) {
                        let q = c + dbSample(s)
                        if q.x < clip.x || q.x >= clip.z || q.y < clip.y || q.y >= clip.w { continue }
                        let hit = p.kind == 2 ? dbInSegment(q, a, b.x, p.b.y > 0.5) : dbInQuad(q, a, b)
                        if hit { m |= 1 << s }
                    }
                    masks[y * w + x][k] |= m
                    continue
                }
                var v: Float
                switch p.kind {
                case 0: v = dbRect(c, p.a * scale)
                case 1: v = dbTrapezoid(c, p.a * scale, p.b * scale)
                default: v = dbEllipse(c, p.a * scale)
                }
                v *= dbRect(c, p.clip * scale)
                cov[y * w + x][k] += v
            } }
        } }
        let b = pack.bounds * scale
        let x0 = max(0, Int((b.x - 0.5).rounded(.up))), x1 = min(w - 1, Int((b.z - 0.5).rounded(.down)))
        let y0 = max(0, Int((b.y - 0.5).rounded(.up))), y1 = min(h - 1, Int((b.w - 0.5).rounded(.down)))
        guard x1 >= x0, y1 >= y0 else { continue }
        for y in y0...y1 { for x in x0...x1 {
            var acc = F4.zero
            for k in 0..<pack.count {
                let cv = min(max(cov[y * w + x][k] + Float(masks[y * w + x][k].nonzeroBitCount) / 32, 0), 1)
                let c = pack.colors[k] * cv
                acc = c + acc * (1 - c.w)
            }
            out[y * w + x] = acc + out[y * w + x] * (1 - acc.w)
            cov[y * w + x] = .zero
            masks[y * w + x] = .zero
        } }
    }
    return out
}

// MARK: 3. The reference: the same shapes, filled the way a path fill is (32 x 32 samples a pixel)
//
// Each layer's shapes are set into a grid of samples (a sample is in if any shape holds it: one
// path, nonzero), then the layer's colour times the share of samples in is laid over the picture.
// Strokes are the old Canvas strokes: square ends, mitred corners (limit 10, else bevelled), or
// round ends and corners.

let sub = 32
func reference(_ list: DrawList<F4>, w: Int, h: Int, scale: Float) -> [F4] {
    var out = [F4](repeating: .zero, count: w * h)
    let gw = w * sub, gh = h * sub
    let k = Double(sub) * Double(scale)        // samples per point
    for layer in list.layers {
        var grid = [Bool](repeating: false, count: gw * gh)
        let clip = layer.clip.map { (Double($0.minX), Double($0.minY), Double($0.maxX), Double($0.maxY)) } ?? (-1e9, -1e9, 1e9, 1e9)
        /// Sets every sample in [x0, x1] x [y0, y1] (points) for which `test(x, y)` holds.
        func paint(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, _ test: (Double, Double) -> Bool) {
            let i0 = max(0, Int((max(x0, clip.0) * k).rounded(.down))), i1 = min(gw - 1, Int((min(x1, clip.2) * k).rounded(.up)))
            let j0 = max(0, Int((max(y0, clip.1) * k).rounded(.down))), j1 = min(gh - 1, Int((min(y1, clip.3) * k).rounded(.up)))
            guard i1 >= i0, j1 >= j0 else { return }
            for j in j0...j1 {
                let y = (Double(j) + 0.5) / k
                guard y >= clip.1, y < clip.3 else { continue }
                for i in i0...i1 {
                    let x = (Double(i) + 0.5) / k
                    if x >= clip.0, x < clip.2, test(x, y) { grid[j * gw + i] = true }
                }
            }
        }
        func convex(_ poly: [(Double, Double)]) {
            let xs = poly.map(\.0), ys = poly.map(\.1)
            paint(xs.min()!, ys.min()!, xs.max()!, ys.max()!) { x, y in
                var sign = 0.0
                for i in poly.indices {
                    let (ax, ay) = poly[i], (bx, by) = poly[(i + 1) % poly.count]
                    let cr = (bx - ax) * (y - ay) - (by - ay) * (x - ax)
                    if cr != 0 { if sign == 0 { sign = cr } else if (cr > 0) != (sign > 0) { return false } }
                }
                return true
            }
        }
        switch layer.mode {
        case .fill:
            for r in layer.rects {
                paint(Double(r.minX), Double(r.minY), Double(r.maxX), Double(r.maxY)) { x, y in
                    x >= Double(r.minX) && x < Double(r.maxX) && y >= Double(r.minY) && y < Double(r.maxY)
                }
            }
            for r in layer.ellipses {
                paint(Double(r.minX), Double(r.minY), Double(r.maxX), Double(r.maxY)) { x, y in
                    let dx = (x - Double(r.midX)) / Double(r.width / 2), dy = (y - Double(r.midY)) / Double(r.height / 2)
                    return dx * dx + dy * dy <= 1
                }
            }
            // The band as the old Canvas path: along the tops, back along the bottoms. Between two
            // points the edges are straight, so the band there is the area between two lines.
            for st in layer.strips where st.count > 1 {
                for i in 1..<st.count {
                    let p = st[i - 1], q = st[i]
                    guard q.x > p.x else { continue }
                    let ys = [p.top, p.bottom, q.top, q.bottom].map { Double($0) }
                    paint(Double(p.x), ys.min()!, Double(q.x), ys.max()!) { x, y in
                        guard x >= Double(p.x), x < Double(q.x) else { return false }
                        let t = (x - Double(p.x)) / Double(q.x - p.x)
                        let top = Double(p.top) + (Double(q.top) - Double(p.top)) * t
                        let bottom = Double(p.bottom) + (Double(q.bottom) - Double(p.bottom)) * t
                        return y >= min(top, bottom) && y <= max(top, bottom)
                    }
                }
            }
        case .stroke(let width, let round):
            let hw = Double(width) / 2
            for line in layer.lines where line.count > 1 {
                let pts = line.map { (Double($0.x), Double($0.y)) }
                for i in 1..<pts.count {
                    let (ax, ay) = pts[i - 1], (bx, by) = pts[i]
                    let dx = bx - ax, dy = by - ay, l2 = dx * dx + dy * dy
                    guard l2 > 0 else { continue }
                    paint(min(ax, bx) - hw, min(ay, by) - hw, max(ax, bx) + hw, max(ay, by) + hw) { x, y in
                        let t = ((x - ax) * dx + (y - ay) * dy) / l2
                        if !round && (t < 0 || t > 1) { return false }
                        let tc = min(max(t, 0), 1), px = ax + tc * dx - x, py = ay + tc * dy - y
                        return px * px + py * py <= hw * hw
                    }
                }
                guard !round, pts.count > 2 else { continue }
                for i in 1..<(pts.count - 1) {
                    let (ax, ay) = pts[i - 1], (vx, vy) = pts[i], (bx, by) = pts[i + 1]
                    var u1 = (vx - ax, vy - ay), u2 = (bx - vx, by - vy)
                    let l1 = (u1.0 * u1.0 + u1.1 * u1.1).squareRoot(), l2 = (u2.0 * u2.0 + u2.1 * u2.1).squareRoot()
                    guard l1 > 0, l2 > 0 else { continue }
                    u1 = (u1.0 / l1, u1.1 / l1); u2 = (u2.0 / l2, u2.1 / l2)
                    let turn = u1.0 * u2.1 - u1.1 * u2.0
                    guard abs(turn) > 1e-9 else { continue }
                    let side = turn > 0 ? -1.0 : 1.0
                    let n1 = (-u1.1 * side, u1.0 * side), n2 = (-u2.1 * side, u2.0 * side)
                    let a1 = (vx + n1.0 * hw, vy + n1.1 * hw), a2 = (vx + n2.0 * hw, vy + n2.1 * hw)
                    let cosHalf = ((1 + u1.0 * u2.0 + u1.1 * u2.1) / 2).squareRoot()
                    if cosHalf > 0, 1 / cosHalf <= 10 {
                        let m = (n1.0 + n2.0, n1.1 + n2.1), ml = (m.0 * m.0 + m.1 * m.1).squareRoot()
                        convex([(vx, vy), a1, (vx + m.0 / ml * hw / cosHalf, vy + m.1 / ml * hw / cosHalf), a2])
                    } else {
                        convex([(vx, vy), a1, a2])
                    }
                }
            }
        }
        var c = layer.paint
        c = F4(c.x * c.w, c.y * c.w, c.z * c.w, c.w)
        for y in 0..<h { for x in 0..<w {
            var hits = 0
            for j in 0..<sub { for i in 0..<sub where grid[(y * sub + j) * gw + x * sub + i] { hits += 1 } }
            guard hits > 0 else { continue }
            let s = c * (Float(hits) / Float(sub * sub))
            out[y * w + x] = s + out[y * w + x] * (1 - s.w)
        } }
    }
    return out
}

/// Differences in 8-bit steps over the pixels either picture touches: mean, the share within 8
/// steps (3 %, about the reference's own rounding at an edge: 1/32 of a pixel per side) and within
/// 16, the largest, and the total ink (alpha) of the drawing against the reference's (1 = same).
func compare(_ a: [F4], _ b: [F4]) -> (mean: Double, within8: Double, within16: Double, worst: Float, ink: Double) {
    var sum = 0.0, close = 0, near = 0, n = 0, worst: Float = 0, inkA = 0.0, inkB = 0.0
    for i in a.indices where a[i].w > 0 || b[i].w > 0 {
        let d = (a[i] - b[i]) * 255
        let m = max(abs(d.x), abs(d.y), abs(d.z), abs(d.w))
        sum += Double(m); worst = max(worst, m); n += 1
        if m <= 8 { close += 1 }
        if m <= 16 { near += 1 }
        inkA += Double(a[i].w); inkB += Double(b[i].w)
    }
    let k = Double(max(n, 1))
    return (sum / k, Double(close) / k, Double(near) / k, worst, inkB > 0 ? inkA / inkB : 1)
}

// MARK: 4. Scenes like the moved views draw

struct Seeded: RandomNumberGenerator {
    var s: UInt64
    mutating func next() -> UInt64 { s = s &* 6364136223846793005 &+ 1442695040888963407; return s }
}
var seeded = Seeded(s: 0x5EED)
func rnd(_ lo: Double, _ hi: Double) -> CGFloat { CGFloat(Double.random(in: lo..<hi, using: &seeded)) }

/// A clip waveform as WaveformPainter builds it: body band, RMS band, outlines, clip marks.
func waveScene(x0: CGFloat, scale: CGFloat, width: CGFloat, mid: CGFloat, half: CGFloat, outlineOnly: Bool = false, noOutline: Bool = false) -> DrawList<F4> {
    let px = 1 / scale
    let colour = F4(0.55, 0.80, 0.95, 1)
    var xs: [CGFloat] = [], top: [CGFloat] = [], bot: [CGFloat] = [], rTop: [CGFloat] = [], rBot: [CGFloat] = []
    var clips = DrawLayer(F4(1, 0.27, 0.23, 1))
    let n = Int(((width - x0) * scale).rounded(.down))
    for i in 0..<n {
        let x = x0 + CGFloat(i) * px
        let env = abs(sin(Double(i) * 0.05)) * 0.9 + 0.05
        let hi = env * Double(rnd(0.6, 1.05)), lo = -env * Double(rnd(0.6, 1.05))
        xs.append(x)
        top.append(mid - min(half, CGFloat(hi) * half)); bot.append(mid - max(-half, CGFloat(lo) * half))
        let r = CGFloat(env * 0.45)
        rTop.append(max(top[i], mid - r * half)); rBot.append(min(bot[i], mid + r * half))
        if hi >= 0.99 { clips.rects.append(CGRect(x: x, y: mid - half, width: px, height: max(px * 2, 1.5))) }
    }
    func band(_ t: [CGFloat], _ b: [CGFloat]) -> [DrawStripPoint] {
        var s = [DrawStripPoint(x: xs[0], top: t[0], bottom: b[0])]
        for i in xs.indices { s.append(DrawStripPoint(x: xs[i] + px / 2, top: min(t[i], b[i] - px), bottom: b[i])) }
        s.append(DrawStripPoint(x: xs[xs.count - 1] + px, top: min(t[xs.count - 1], b[xs.count - 1] - px), bottom: b[xs.count - 1]))
        return s
    }
    func edge(_ ys: [CGFloat]) -> [CGPoint] {
        var l = [CGPoint(x: xs[0], y: ys[0])]
        for i in xs.indices { l.append(CGPoint(x: xs[i] + px / 2, y: ys[i])) }
        l.append(CGPoint(x: xs[xs.count - 1] + px, y: ys[xs.count - 1]))
        return l
    }
    var list = DrawList<F4>()
    list.fill(CGRect(x: 0, y: mid - px / 2, width: width, height: px), F4(0.55, 0.80, 0.95, 0.35))
    var envelope = DrawLayer(F4(0.55, 0.80, 0.95, 0.55)); envelope.strips = [band(top, bot)]
    var core = DrawLayer(colour); core.strips = [band(rTop, rBot)]
    var outline = DrawLayer(colour, .stroke(width: px, round: false)); outline.lines = [edge(top), edge(bot)]
    if outlineOnly { var only = DrawList<F4>(); only.add(outline); return only }
    list.add(envelope); list.add(core)
    if !noOutline { list.add(outline) }
    list.add(clips)
    return list
}

/// Zoomed in: a round stroke through the samples, clipped to its segment, with a dot on each.
func lineScene() -> DrawList<F4> {
    var list = DrawList<F4>()
    var pts: [CGPoint] = [], dots = DrawLayer(F4(1, 0.8, 0.4, 1))
    for k in 0..<14 {
        let p = CGPoint(x: -3 + CGFloat(k) * 5.3, y: 20 + 14 * sin(CGFloat(k) * 0.9))
        pts.append(p)
        dots.ellipses.append(CGRect(x: p.x - 1.75, y: p.y - 1.75, width: 3.5, height: 3.5))
    }
    var line = DrawLayer(F4(1, 0.8, 0.4, 1), .stroke(width: 1.25, round: true), clip: CGRect(x: 2.3, y: 2, width: 55.4, height: 36))
    line.lines = [pts]
    list.add(line); list.add(dots)
    return list
}

/// MIDI clip notes: rectangles at fractional positions, played and muted.
func notesScene() -> DrawList<F4> {
    var list = DrawList<F4>()
    var played = DrawLayer(F4(0.9, 0.6, 1, 1)), muted = DrawLayer(F4(0.9, 0.6, 1, 0.3))
    // Rows of notes one after another, some touching (legato), at fractional positions.
    for row in 0..<9 {
        var x = rnd(0, 4)
        var i = 0
        while x < 58 {
            let w = max(1, rnd(0.3, 9))
            let r = CGRect(x: x, y: 12 + CGFloat(row) * 2.9, width: w, height: 1.9)
            if (row + i) % 5 == 0 { muted.rects.append(r) } else { played.rects.append(r) }
            x += w + (i % 2 == 0 ? 0 : rnd(0, 3))
            i += 1
        }
    }
    list.add(played); list.add(muted)
    return list
}

// Fills (bands, notes, marks) are exact areas and must match to the reference's own precision.
// Strokes are 32-sample masks: each pixel's coverage moves in steps of 1/32 (8 of 255), so a
// pixel may be a step or two off, but the line's weight (its total ink) must be the same.
let scenes: [(String, DrawList<F4>, Bool)] = [
    ("clip waveform body, aligned", waveScene(x0: 0, scale: 2, width: 60, mid: 20, half: 18, noOutline: true), false),
    ("clip waveform body, 0.3 px into a pixel", waveScene(x0: 0.15, scale: 2, width: 60, mid: 20.2, half: 17.6, noOutline: true), false),
    ("MIDI clip notes", notesScene(), false),
    ("waveform peak outline (1 px, mitred)", waveScene(x0: 0, scale: 2, width: 60, mid: 20, half: 18, outlineOnly: true), true),
    ("whole clip waveform", waveScene(x0: 0.15, scale: 2, width: 60, mid: 20.2, half: 17.6), true),
    ("zoomed-in line with dots, clipped", lineScene(), true),
]
print("  scene                                       mean   within 8   within 16   worst   ink (8-bit steps, touched pixels)")
for (name, list, stroke) in scenes {
    let gpu = gpuRender(list, w: 120, h: 80, scale: 2)
    let ref = reference(list, w: 120, h: 80, scale: 2)
    let d = compare(gpu, ref)
    print("  " + name.padding(toLength: 42, withPad: " ", startingAt: 0) + String(format: " %5.2f   %6.2f %%  %6.2f %%  %5.1f   %.3f", d.mean, d.within8 * 100, d.within16 * 100, d.worst, d.ink))
    if stroke {
        check(d.mean < 5 && d.within16 >= 0.98 && d.worst <= 40 && abs(d.ink - 1) < 0.02,
              "\(name): mean under 5 steps, 98 % within 16, none past 40, same weight within 2 % (\(d))")
    } else {
        check(d.mean < 1 && d.within8 >= 0.995 && d.worst <= 16, "\(name): mean under 1 step, 99.5 % within 8, none past 16 (\(d))")
    }
}

// Control: the test sees a wrong drawing. A peak outline a quarter of a device pixel too wide,
// and a waveform body half a device pixel too low, both fail the same thresholds.
do {
    let right = waveScene(x0: 0, scale: 2, width: 60, mid: 20, half: 18, outlineOnly: true)
    var wide = DrawList<F4>()
    for var l in right.layers { l.mode = .stroke(width: 0.625, round: false); wide.add(l) }
    let d = compare(gpuRender(wide, w: 120, h: 80, scale: 2), reference(right, w: 120, h: 80, scale: 2))
    check(!(d.mean < 5 && d.within16 >= 0.98 && d.worst <= 40 && abs(d.ink - 1) < 0.02), "control: a too-wide outline fails (\(d))")
    seeded = Seeded(s: 7)
    let body = waveScene(x0: 0, scale: 2, width: 60, mid: 20, half: 18, noOutline: true)
    seeded = Seeded(s: 7)                    // the same sound, drawn a quarter point lower
    let low = waveScene(x0: 0, scale: 2, width: 60, mid: 20.25, half: 18, noOutline: true)
    let e = compare(gpuRender(low, w: 120, h: 80, scale: 2), reference(body, w: 120, h: 80, scale: 2))
    check(!(e.mean < 1 && e.within8 >= 0.995 && e.worst <= 16), "control: a body half a pixel low fails (\(e))")
}

// MARK: 5. Shapes in one layer meet with no seam; layers lay over in order

do {
    // Two translucent halves meeting inside a pixel = one rectangle.
    var halves = DrawLayer(F4(0.2, 0.4, 0.9, 0.55)); halves.rects = [CGRect(x: 1, y: 1, width: 7.37, height: 6), CGRect(x: 8.37, y: 1, width: 5.63, height: 6)]
    var whole = DrawLayer(F4(0.2, 0.4, 0.9, 0.55)); whole.rects = [CGRect(x: 1, y: 1, width: 13, height: 6)]
    var a = DrawList<F4>(); a.add(halves)
    var b = DrawList<F4>(); b.add(whole)
    let d = compare(gpuRender(a, w: 32, h: 16, scale: 2), gpuRender(b, w: 32, h: 16, scale: 2))
    check(d.worst < 0.01, "R NO SEAM: two shapes in one layer meeting mid-pixel draw as one (worst \(d.worst))")
    // Order: red over blue differs from blue over red, and matches the reference both ways.
    var redBlue = DrawList<F4>()
    redBlue.fill(CGRect(x: 0, y: 0, width: 10, height: 10), F4(0, 0, 1, 0.6))
    redBlue.fill(CGRect(x: 0, y: 0, width: 10, height: 10), F4(1, 0, 0, 0.6))
    let g = gpuRender(redBlue, w: 20, h: 20, scale: 2)
    check(abs(g[0].x - 0.6) < 1e-5 && abs(g[0].z - 0.24) < 1e-5 && abs(g[0].w - 0.84) < 1e-5, "R LAYER ORDER: later layers lay over earlier ones (\(g[0]))")
}

// MARK: 6. DrawBatch: packs of four, empty layers dropped, off-screen shapes not sent

do {
    var list = DrawList<F4>()
    for i in 0..<6 { list.fill(CGRect(x: CGFloat(i) * 3, y: 1, width: 2, height: 2), F4(1, 1, 1, 0.5)) }
    list.add(DrawLayer(F4(1, 0, 0, 1)))                                    // empty: dropped
    list.fill(CGRect(x: 500, y: 1, width: 2, height: 2), F4(0, 1, 0, 1))   // off screen
    var prims: [DrawPrim] = [], packs: [DrawPack] = []
    DrawBatch.build(list, size: CGSize(width: 40, height: 10), scale: 2, color: { $0 }, into: &prims, packs: &packs)
    check(list.layers.count == 7, "empty layers are never added (\(list.layers.count))")
    check(prims.count == 6, "off-screen shapes are not sent to the GPU (\(prims.count))")
    check(packs.count == 2 && packs[0].count == 4 && packs[1].count == 2, "layers go in packs of four (\(packs.map(\.count)))")
    check(prims.map(\.channel) == [0, 1, 2, 3, 0, 1], "each layer has its own channel in its pack")
    check(packs.allSatisfy { $0.colors.count == 4 } && packs[0].colors[0] == F4(0.5, 0.5, 0.5, 0.5), "colours are premultiplied, four per pack")
    let tall = DrawLayer<F4>(F4(1, 1, 1, 1), .stroke(width: 1, round: true))
    check(tall.isEmpty, "a stroke layer with no line is empty")
}

// MARK: 7. Source rules

let canvas = source("Graphics/MetalCanvas.swift")
check(canvas.contains("presentsWithTransaction = true") && canvas.contains("waitUntilScheduled()"),
      "drawings are presented with the Core Animation transaction that moves the view")
check(canvas.contains("storageMode = .memoryless"), "the coverage target is memoryless (tile memory only)")
check(!canvas.contains("makeLibrary(source"), "shaders are compiled when the app is built, never at run time")
check(canvas.contains("inFlight.wait(timeout: .now())"), "the main thread never waits for the GPU to free a buffer")
check(canvas.contains("static let shared: MetalCore?"), "one device, queue and pipeline pair for the app")
// The drawing view is a UIView: a stored property named like a UIView or UIResponder member
// overrides it on the iPad compiler (build 25 failed on `next`), which Linux never sees.
let inherited = ["next", "layer", "window", "bounds", "frame", "center", "tag", "alpha", "superview", "subviews", "transform"]
let viewBody = canvas.components(separatedBy: "final class MetalDrawView").last ?? ""
let clashes = inherited.filter { name in
    viewBody.range(of: "(?m)^    (private |fileprivate )?(var|let) \(name)\\b", options: .regularExpression) != nil
}
check(clashes.isEmpty, "the drawing view declares no property UIKit already has \(clashes)")
let painter = source("UI/WaveformPainter.swift")
check(!painter.contains("GraphicsContext") && !painter.contains("Path()"), "the waveform painter only builds layers (no CPU path drawing left)")
let region = source("UI/TracksRegionView.swift")
for name in ["struct RegionWaveformView", "struct MiniNotesView"] {
    if let r = region.range(of: name) {
        let body = region[r.lowerBound...].prefix(1500)
        check(body.contains("MetalDrawing {"), "\(name) draws through MetalDrawing")
    } else { check(false, "\(name) found") }
}
check(source("Editors/AudioEditorView.swift").contains("MetalDrawing { size in waveDrawing("), "the audio editor's wave draws through MetalDrawing")
check(source("UI/LiveTakeViews.swift").contains("MetalDrawing { size in liveWave("), "the take being recorded draws through MetalDrawing")
check(source("UI/QuickSamplerFace.swift").components(separatedBy: "MetalDrawing {").count == 3, "both Q-Sampler waves draw through MetalDrawing")
// The .metal's coverage functions and this copy change together.
for f in ["static float dbSpan", "static float dbRect", "static float dbTrapezoid", "static bool dbInSegment", "static bool dbInQuad", "static float dbEllipse",
          "static float dbClampedLine", "return w * (ta * clamp(ya, lo, hi) + inside + (1.0 - tb) * clamp(yb, lo, hi));",
          "return abs(dbClampedLine(lo, hi, bottom0, bottom1, y0, y1) - dbClampedLine(lo, hi, top0, top1, y0, y1));",
          "return float2((float(k) + 0.5) / 32.0 - 0.5, (float((k * 13u) & 31u) + 0.5) / 32.0 - 0.5);",
          "if (round) return length(q - (p0 + u * clamp(along, 0.0, len))) <= hw;",
          "return along >= 0.0 && along <= len && abs(dot(q - p0, float2(-u.y, u.x))) <= hw;",
          "if (side == 0.0) side = cr; else if ((cr > 0.0) != (side > 0.0)) return false;",
          "bool hit = p.kind == 2u ? dbInSegment(q, a, b.x, p.b.y > 0.5) : dbInQuad(q, a, b);",
          "float cov = saturate(coverage[k] + float(popcount(masks[k])) / 32.0);",
          "float d = (k - 1.0) * min(radius.x, radius.y);", "acc = c + acc * (1.0 - c.a);"] {
    check(shader.contains(f), "DrawShaders.metal still has `\(f)` (update tools/metal/main.swift with it)")
}
// The Xcode build compiles the shaders; Package.swift's target picks them up as a resource.
let generate = (try? String(contentsOfFile: (args.count > 2 ? args[2] : "tools") + "/../xcode/generate.py", encoding: .utf8)) ?? ""
check(generate.contains("\".metal\""), "xcode/generate.py copies Graphics/*.metal into the app's sources")

print("tools/metal: \(pass) passed, \(fail) failed")
exit(fail == 0 ? 0 : 1)
