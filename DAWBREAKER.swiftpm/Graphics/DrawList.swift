// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - What a Metal-drawn view draws (Graphics/MetalCanvas.swift)
//
// A view builds a `DrawList`: layers in painting order, each one colour's shapes filled (or
// stroked) as one, exactly as one `GraphicsContext.fill(path)` would: shapes in a layer join
// into one coverage (no darker seams where they touch), and each layer is laid over the ones
// before it. `DrawBatch` turns the list into the GPU's instance data. Both are plain Swift, so
// tools/metal/check.sh tests them on Linux against a reference rasteriser.

/// One column of a band: a filled area between a top and a bottom edge. The edges run straight
/// from one point to the next; the band's ends are vertical.
struct DrawStripPoint: Equatable {
    var x: CGFloat
    var top: CGFloat
    var bottom: CGFloat
}

/// One colour's shapes, drawn as one.
struct DrawLayer<Paint> {
    enum Mode: Equatable {
        case fill
        /// Polylines `width` wide; `round`: round caps and joins, else butt caps.
        case stroke(width: CGFloat, round: Bool)
    }
    var paint: Paint
    var mode: Mode
    /// Nothing outside this rectangle is drawn (nil: the whole view).
    var clip: CGRect?
    var rects: [CGRect] = []
    var ellipses: [CGRect] = []
    var strips: [[DrawStripPoint]] = []
    var lines: [[CGPoint]] = []

    init(_ paint: Paint, _ mode: Mode = .fill, clip: CGRect? = nil) {
        self.paint = paint
        self.mode = mode
        self.clip = clip
    }

    var isEmpty: Bool {
        switch mode {
        case .fill: return rects.isEmpty && ellipses.isEmpty && !strips.contains { $0.count > 1 }
        case .stroke: return !lines.contains { $0.count > 1 }
        }
    }
}

/// A view's drawing: layers in painting order (empty layers are dropped).
struct DrawList<Paint> {
    private(set) var layers: [DrawLayer<Paint>] = []

    mutating func add(_ layer: DrawLayer<Paint>) {
        if !layer.isEmpty { layers.append(layer) }
    }

    /// One filled rectangle in its own layer.
    mutating func fill(_ rect: CGRect, _ paint: Paint) {
        var l = DrawLayer(paint)
        l.rects = [rect]
        add(l)
    }

    mutating func append(_ other: DrawList<Paint>) {
        layers.append(contentsOf: other.layers)
    }
}

// MARK: - GPU instance data

/// One shape for the GPU, laid out exactly as `DBPrim` in Graphics/DrawShaders.metal (96 bytes).
/// Units are points; the shader multiplies by the display scale.
struct DrawPrim: Equatable {
    /// The quad the shape is drawn on: x0, y0, x1, y1 (outset so every touched pixel is inside).
    var box: SIMD4<Float>
    /// Per kind: rect / ellipse = x0, y0, x1, y1; trapezoid = xa, xb, top at a, top at b;
    /// segment = x0, y0, x1, y1; quad = its first two corners.
    var a: SIMD4<Float>
    /// Trapezoid: bottom at a, bottom at b. Segment: half width, 1 round / 0 butt. Quad: its
    /// other two corners (a convex corner piece where two segments of a line meet).
    var b: SIMD4<Float>
    /// The clip: x0, y0, x1, y1.
    var clip: SIMD4<Float>
    var kind: UInt32
    /// Which of the pack's four coverage channels the shape adds to.
    var channel: UInt32
    var pad0: UInt32 = 0
    var pad1: UInt32 = 0
    var pad2: SIMD4<Float> = .zero

    static let rect: UInt32 = 0, trapezoid: UInt32 = 1, segment: UInt32 = 2, ellipse: UInt32 = 3, quad: UInt32 = 4
}

/// A run of a pack's instances drawn by one call: fills add their coverage (pieces that meet
/// join with no seam), strokes keep the larger (segments that overlap at a join don't double).
struct DrawRun: Equatable {
    var first: Int
    var count: Int
    var stroke: Bool
}

/// Up to four layers drawn by one coverage draw per run and one composite draw.
struct DrawPack: Equatable {
    var first: Int
    var count: Int
    var runs: [DrawRun] = []
    /// Premultiplied colours, one per channel (unused channels zero).
    var colors: [SIMD4<Float>]
    /// The pixels the pack touches (points): x0, y0, x1, y1.
    var bounds: SIMD4<Float>
}

enum DrawBatch {
    /// The corner piece where a square-ended line turns at `v` (from `a`, on to `b`): the vertex,
    /// the two outer edge points and the miter tip (or the vertex again for a bevel). nil: straight.
    static func miterJoin(_ a: CGPoint, _ v: CGPoint, _ b: CGPoint, halfWidth hw: Float)
        -> (SIMD2<Float>, SIMD2<Float>, SIMD2<Float>, SIMD2<Float>)? {
        let vp = SIMD2<Float>(Float(v.x), Float(v.y))
        var u1 = vp - SIMD2(Float(a.x), Float(a.y)), u2 = SIMD2(Float(b.x), Float(b.y)) - vp
        let l1 = (u1 * u1).sum().squareRoot(), l2 = (u2 * u2).sum().squareRoot()
        guard l1 > 0, l2 > 0 else { return nil }
        u1 /= l1; u2 /= l2
        let turn = u1.x * u2.y - u1.y * u2.x
        guard abs(turn) > 1e-6 else { return nil }
        let side: Float = turn > 0 ? -1 : 1                     // the outside of the corner
        let n1 = SIMD2(-u1.y, u1.x) * side, n2 = SIMD2(-u2.y, u2.x) * side
        let e1 = vp + n1 * hw, e2 = vp + n2 * hw
        let cosHalf = ((1 + (u1 * u2).sum()) / 2).squareRoot()
        guard cosHalf > 0, 1 / cosHalf <= 10 else { return (vp, e1, vp, e2) }
        let m = n1 + n2, ml = (m * m).sum().squareRoot()
        guard ml > 0 else { return (vp, e1, vp, e2) }
        return (vp, e1, vp + m / ml * (hw / cosHalf), e2)
    }

    /// No clip: far past any view.
    static let noClip = SIMD4<Float>(-1e7, -1e7, 1e7, 1e7)

    /// The instances and packs for `list` in a view of `size` points at `scale` pixels per point.
    /// `color` resolves a paint to straight (not premultiplied) sRGB.
    static func build<P>(_ list: DrawList<P>, size: CGSize, scale: CGFloat,
                         color: (P) -> SIMD4<Float>, into prims: inout [DrawPrim], packs: inout [DrawPack]) {
        prims.removeAll(keepingCapacity: true)
        packs.removeAll(keepingCapacity: true)
        let px = Float(1 / max(scale, 1))
        let view = SIMD4<Float>(0, 0, Float(size.width), Float(size.height))
        var pack: DrawPack? = nil
        for layer in list.layers {
            if pack == nil || pack!.count == 4 {
                if let p = pack, p.first < prims.count { packs.append(p) }
                pack = DrawPack(first: prims.count, count: 0, colors: [], bounds: SIMD4(1e7, 1e7, -1e7, -1e7))
            }
            let channel = UInt32(pack!.count)
            let clip = layer.clip.map { SIMD4<Float>(Float($0.minX), Float($0.minY), Float($0.maxX), Float($0.maxY)) } ?? noClip
            let start = prims.count
            func put(_ box: SIMD4<Float>, _ a: SIMD4<Float>, _ b: SIMD4<Float>, _ kind: UInt32) {
                // Cut to the clip and the view; nothing off screen is sent.
                let x0 = max(box.x, clip.x - px, view.x - px), y0 = max(box.y, clip.y - px, view.y - px)
                let x1 = min(box.z, clip.z + px, view.z + px), y1 = min(box.w, clip.w + px, view.w + px)
                guard x1 > x0, y1 > y0 else { return }
                prims.append(DrawPrim(box: SIMD4(x0, y0, x1, y1), a: a, b: b, clip: clip, kind: kind, channel: channel))
            }
            switch layer.mode {
            case .fill:
                for r in layer.rects where r.width > 0 && r.height > 0 {
                    let v = SIMD4<Float>(Float(r.minX), Float(r.minY), Float(r.maxX), Float(r.maxY))
                    put(v + SIMD4(-px, -px, px, px), v, .zero, DrawPrim.rect)
                }
                for r in layer.ellipses where r.width > 0 && r.height > 0 {
                    let v = SIMD4<Float>(Float(r.minX), Float(r.minY), Float(r.maxX), Float(r.maxY))
                    put(v + SIMD4(-px, -px, px, px), v, .zero, DrawPrim.ellipse)
                }
                for strip in layer.strips where strip.count > 1 {
                    for i in 1..<strip.count {
                        let p = strip[i - 1], q = strip[i]
                        guard q.x > p.x else { continue }
                        let ys: [Float] = [Float(p.top), Float(q.top), Float(p.bottom), Float(q.bottom)]
                        let box = SIMD4<Float>(Float(p.x) - px, ys.min()! - px, Float(q.x) + px, ys.max()! + px)
                        put(box, SIMD4(Float(p.x), Float(q.x), Float(p.top), Float(q.top)),
                            SIMD4(Float(p.bottom), Float(q.bottom), 0, 0), DrawPrim.trapezoid)
                    }
                }
            case .stroke(let width, let round):
                let hw = Float(width / 2)
                for line in layer.lines where line.count > 1 {
                    for i in 1..<line.count {
                        let p = line[i - 1], q = line[i]
                        guard p != q else { continue }
                        let x0 = Float(p.x), y0 = Float(p.y), x1 = Float(q.x), y1 = Float(q.y)
                        let r = hw + px
                        let box = SIMD4<Float>(min(x0, x1) - r, min(y0, y1) - r, max(x0, x1) + r, max(y0, y1) + r)
                        put(box, SIMD4(x0, y0, x1, y1), SIMD4(hw, round ? 1 : 0, 0, 0), DrawPrim.segment)
                    }
                    // Square-ended lines join the way a path stroke does by default: a mitred corner,
                    // or a bevel where the miter would reach past ten times the width.
                    guard !round, line.count > 2 else { continue }
                    for i in 1..<(line.count - 1) {
                        guard let w = miterJoin(line[i - 1], line[i], line[i + 1], halfWidth: hw) else { continue }
                        let xs = [w.0.x, w.1.x, w.2.x, w.3.x], ys = [w.0.y, w.1.y, w.2.y, w.3.y]
                        let box = SIMD4<Float>(xs.min()! - px, ys.min()! - px, xs.max()! + px, ys.max()! + px)
                        put(box, SIMD4(w.0.x, w.0.y, w.1.x, w.1.y), SIMD4(w.2.x, w.2.y, w.3.x, w.3.y), DrawPrim.quad)
                    }
                }
            }
            guard prims.count > start else { continue }
            let stroke: Bool
            if case .stroke = layer.mode { stroke = true } else { stroke = false }
            if let last = pack!.runs.last, last.stroke == stroke {
                pack!.runs[pack!.runs.count - 1].count += prims.count - start
            } else {
                pack!.runs.append(DrawRun(first: start, count: prims.count - start, stroke: stroke))
            }
            var c = color(layer.paint)
            c = SIMD4(c.x * c.w, c.y * c.w, c.z * c.w, c.w)
            pack!.colors.append(c)
            pack!.count += 1
            for p in prims[start...] {
                pack!.bounds = SIMD4(min(pack!.bounds.x, p.box.x), min(pack!.bounds.y, p.box.y),
                                     max(pack!.bounds.z, p.box.z), max(pack!.bounds.w, p.box.w))
            }
        }
        if let p = pack, p.count > 0 { packs.append(p) }
        for i in packs.indices { while packs[i].colors.count < 4 { packs[i].colors.append(.zero) } }
    }
}

/// `DBFrame` in Graphics/DrawShaders.metal.
struct DBFrameData {
    var sizePx: SIMD2<Float>
    var scale: Float
    var pad: Float
}

/// `DBPack` in Graphics/DrawShaders.metal (four colours, bounds, count; 96 bytes).
struct DBPackData {
    var c0: SIMD4<Float>, c1: SIMD4<Float>, c2: SIMD4<Float>, c3: SIMD4<Float>
    var bounds: SIMD4<Float>
    var count: UInt32
    var pad: (UInt32, UInt32, UInt32) = (0, 0, 0)

    init(_ p: DrawPack) {
        c0 = p.colors[0]; c1 = p.colors[1]; c2 = p.colors[2]; c3 = p.colors[3]
        bounds = p.bounds
        count = UInt32(p.count)
    }
}
