// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

// MARK: - The pointer's shapes (UI/ToolCursor.swift turns them into the iPadOS pointer)
//
// Every shape is a set of polygons in points with the click point (hot spot) at (0, 0): an
// arrow's middle, a pencil's tip, a trim bracket's spine, a fade handle's corner. Each piece is
// wound clockwise so overlapping pieces fill as one under the non-zero rule. iPadOS fills the
// shape in the system pointer's own colour (it adapts to what is under it and follows the
// pointer colour chosen in Accessibility), so shapes stay small, solid and high contrast on
// light and dark themes alike. Pure (no UIKit), checked on Linux by tools/cursor/check.sh.

enum CursorGlyphs {
    /// The pieces of `kind`'s shape at `style`'s size (empty: the system pointer).
    static func polygons(_ kind: CursorKind, style: CursorStyle = .standard) -> [[CGPoint]] {
        let s = style.scale
        let base = raw(kind)
        guard s != 1 else { return base }
        return base.map { $0.map { CGPoint(x: $0.x * s, y: $0.y * s) } }
    }

    // MARK: The shapes

    private static func raw(_ kind: CursorKind) -> [[CGPoint]] {
        switch kind {
        case .select: return []
        case .move: return fourWay(arm: 11, shaft: 1.3, head: 4.5)
        case .moveNote: return fourWay(arm: 8.5, shaft: 1.1, head: 3.6)
        case .hand, .grab: return hand(open: true)
        case .grabbing: return hand(open: false)
        case .copy: return tool(.copy)
        case .resizeH, .resizeNote: return barArrow()
        case .resizeV: return rotate(barArrow(), by: .pi / 2)
        case .windowResize: return rotate(doubleArrow(half: 11, shaft: 1.4, head: 5), by: .pi / 4)
        case .trimLeft: return bracket(facingRight: true)
        case .trimRight: return bracket(facingRight: false)
        case .fadeIn: return fadeHandle(rising: true)
        case .fadeOut: return fadeHandle(rising: false)
        case .crossfade:
            // Two fades crossing on the hot spot (one rising, one falling) over a base line.
            return [bar(from: pt(-11, 8), to: pt(11, -8), width: 2.4), bar(from: pt(-11, -8), to: pt(11, 8), width: 2.4),
                    [pt(-12, 10), pt(12, 10), pt(12, 12), pt(-12, 12)]]
        case .razor: return tool(.scissors)
        case .stretch: return tool(.stretch)
        case .loop: return tool(.loop)
        case .fadeTool: return tool(.fade)
        case .clipGain: return tool(.gain)
        case .pencil: return tool(.pencil)
        case .paint: return tool(.paint)
        case .eraser: return tool(.eraser)
        case .stamp: return tool(.stamp)
        case .marquee: return tool(.marquee)
        case .automationPencil:
            // The pencil with a small automation node (a diamond) beside its tip.
            return tool(.pencil) + [[pt(-6, 3.5), pt(-3.5, 6), pt(-6, 8.5), pt(-8.5, 6)]]
        case .velocity:
            // A velocity stem with its dot on the hot spot, and up / down marks beside it.
            return [circle(centre: .zero, radius: 3.2),
                    [pt(-0.9, 2.6), pt(0.9, 2.6), pt(0.9, 13), pt(-0.9, 13)],
                    [pt(5, -2), pt(11, -2), pt(8, -7.5)],
                    [pt(5, 2), pt(8, 7.5), pt(11, 2)]]
        case .rotary:
            // A dot at the knob's centre under an arc with an arrowhead at each end.
            return [circle(centre: .zero, radius: 1.8)] + arcArrow(radius: 8.5, width: 2.4, from: .pi * 1.15, to: .pi * 1.85)
        case .fader:
            // A fader cap with an arrow above and below.
            return [[pt(-6.5, -2), pt(6.5, -2), pt(6.5, 2), pt(-6.5, 2)],
                    [pt(-4, -4.5), pt(4, -4.5), pt(0, -10)],
                    [pt(-4, 4.5), pt(0, 10), pt(4, 4.5)]]
        case .pan:
            // A centre dot with a pointer to each side.
            return [circle(centre: .zero, radius: 2.4),
                    [pt(-4.5, -4), pt(-4.5, 4), pt(-10.5, 0)],
                    [pt(4.5, -4), pt(10.5, 0), pt(4.5, 4)]]
        case .parameter:
            // A slider cap with a pointer to each side.
            return [[pt(-1.6, -6.5), pt(1.6, -6.5), pt(1.6, 6.5), pt(-1.6, 6.5)],
                    [pt(-4, -4), pt(-4, 4), pt(-10, 0)],
                    [pt(4, -4), pt(10, 0), pt(4, 4)]]
        case .jack:
            // A patch plug coming in from the lower right, its tip on the hot spot (the socket).
            return [circle(centre: .zero, radius: 2),
                    bar(from: pt(2.5, 2.5), to: pt(6.5, 6.5), width: 2.2),
                    bar(from: pt(6, 6), to: pt(12.5, 12.5), width: 5.5),
                    bar(from: pt(12, 12), to: pt(13, 17.5), width: 2)]
        case .toggle:
            // A switch lever on the hot spot with an arrow above and below (it flips up or down).
            return [circle(centre: .zero, radius: 3.2),
                    [pt(-3.5, -5.5), pt(3.5, -5.5), pt(0, -10.5)],
                    [pt(-3.5, 5.5), pt(0, 10.5), pt(3.5, 5.5)]]
        case .pad:
            // A tap: a dot on the hot spot with eight short strike marks round it.
            return [circle(centre: .zero, radius: 2.4)] + (0..<8).map { i in
                let a = Double(i) * .pi / 4
                let c = CGFloat(cos(a)), s = CGFloat(sin(a))
                return bar(from: pt(5 * c, 5 * s), to: pt(9.5 * c, 9.5 * s), width: 1.8)
            }
        }
    }

    /// The editing tools' shapes (the ⌘ / pie tool over empty space).
    static func tool(_ t: EditTool) -> [[CGPoint]] {
        switch t {
        case .pointer:
            return []
        case .marquee:
            // A thin crosshair.
            let a: CGFloat = 11, w: CGFloat = 1.2
            return [[pt(-w, -a), pt(w, -a), pt(w, -w), pt(a, -w), pt(a, w), pt(w, w), pt(w, a), pt(-w, a),
                     pt(-w, w), pt(-a, w), pt(-a, -w), pt(-w, -w)]]
        case .pencil:
            // Tip at the hot spot, the body running up and to the right.
            let d = CGPoint(x: 0.7071, y: -0.7071), n = CGPoint(x: 0.7071, y: 0.7071)
            func along(_ u: CGFloat, _ v: CGFloat) -> CGPoint { CGPoint(x: u * d.x + v * n.x, y: u * d.y + v * n.y) }
            return [[along(0, 0), along(6, 3.2), along(20, 3.2), along(22, 2), along(22, -2), along(20, -3.2), along(6, -3.2)],
                    [along(23, 3.2), along(26, 3.2), along(26, -3.2), along(23, -3.2)]]
        case .paint:
            // A brush: the bristles' tip at the hot spot, a ferrule band, the handle running up
            // and to the right (the Pencil's angle, so the two read as a pair).
            let d = CGPoint(x: 0.7071, y: -0.7071), n = CGPoint(x: 0.7071, y: 0.7071)
            func along(_ u: CGFloat, _ v: CGFloat) -> CGPoint { CGPoint(x: u * d.x + v * n.x, y: u * d.y + v * n.y) }
            return [[along(0, 0), along(3, 2.6), along(8, 4), along(10, 4), along(10, -4), along(8, -4), along(3, -2.6)],
                    [along(11, 3.4), along(14, 3.4), along(14, -3.4), along(11, -3.4)],
                    [along(15, 2), along(27, 1.4), along(28, 0), along(27, -1.4), along(15, -2)]]
        case .eraser:
            // Tilted rubber eraser, split into body and end cap. Hot spot is in the contact end.
            return [[pt(-5, -2), pt(-1, 2), pt(3, 2), pt(8, -3), pt(0, -11)],
                    [pt(1.5, -12.5), pt(6.5, -17.5), pt(9, -17.5), pt(15, -11.5), pt(15, -9), pt(9.5, -4.5)]]
        case .scissors:
            // Two blades crossing at the hot spot, tips up, handles below.
            func blade(from base: CGPoint, to tip: CGPoint, width: CGFloat) -> [CGPoint] {
                let dx = tip.x - base.x, dy = tip.y - base.y
                let len = max((dx * dx + dy * dy).squareRoot(), 0.001)
                let nx = -dy / len * width / 2, ny = dx / len * width / 2
                return [CGPoint(x: base.x + nx, y: base.y + ny), CGPoint(x: tip.x + nx * 0.25, y: tip.y + ny * 0.25),
                        CGPoint(x: tip.x - nx * 0.25, y: tip.y - ny * 0.25), CGPoint(x: base.x - nx, y: base.y - ny)]
            }
            return [blade(from: pt(-4.5, 7.5), to: pt(4.5, -13), width: 3),
                    blade(from: pt(4.5, 7.5), to: pt(-4.5, -13), width: 3),
                    circle(centre: pt(-6, 10.5), radius: 4),
                    circle(centre: pt(6, 10.5), radius: 4)]
        case .stamp:
            // A stacked chord: three note heads, the lowest (the root) on the hot spot, and a stem.
            return [circle(centre: pt(0, 0), radius: 3), circle(centre: pt(0, -6.5), radius: 3),
                    circle(centre: pt(0, -13), radius: 3), [pt(1.8, -13), pt(3.2, -13), pt(3.2, -24), pt(1.8, -24)]]
        case .gain:
            // A small fader: its slot, the cap on the hot spot, an arrow above and below.
            return [[pt(-0.8, -13), pt(0.8, -13), pt(0.8, 13), pt(-0.8, 13)],
                    [pt(-6, -2.2), pt(6, -2.2), pt(6, 2.2), pt(-6, 2.2)],
                    [pt(3.5, -6), pt(10.5, -6), pt(7, -11)],
                    [pt(3.5, 6), pt(7, 11), pt(10.5, 6)]]
        case .fade:
            // A falling ramp (the fade glyph) with a short stem marking the hot spot.
            return [[pt(-10, -9), pt(10, 7), pt(-10, 7)],
                    [pt(-1, -12), pt(1, -12), pt(1, 0), pt(-1, 0)]]
        case .loop:
            // A thick circular arrow.
            let ro: CGFloat = 9, ri: CGFloat = 5.8
            let a0 = -Double.pi * 0.15, a1 = Double.pi * 1.45
            var ring: [CGPoint] = []
            let steps = 20
            for i in 0...steps {
                let a = a0 + (a1 - a0) * Double(i) / Double(steps)
                ring.append(CGPoint(x: ro * CGFloat(cos(a)), y: ro * CGFloat(sin(a))))
            }
            for i in stride(from: steps, through: 0, by: -1) {
                let a = a0 + (a1 - a0) * Double(i) / Double(steps)
                ring.append(CGPoint(x: ri * CGFloat(cos(a)), y: ri * CGFloat(sin(a))))
            }
            // Arrowhead at the start of the arc, pointing back along it.
            let rm = (ro + ri) / 2, ca = CGFloat(cos(a0)), sa = CGFloat(sin(a0))
            let head = [CGPoint(x: (rm + 5) * ca, y: (rm + 5) * sa),
                        CGPoint(x: (rm - 5) * ca, y: (rm - 5) * sa),
                        CGPoint(x: rm * ca + 5 * sa, y: rm * sa - 5 * ca)]
            return [ring, head]
        case .stretch:
            // A double arrow with end bars.
            return [[pt(-11, 0), pt(-6, -5.5), pt(-6, -1.3), pt(6, -1.3), pt(6, -5.5), pt(11, 0),
                     pt(6, 5.5), pt(6, 1.3), pt(-6, 1.3), pt(-6, 5.5)],
                    [pt(-13.5, -7), pt(-12, -7), pt(-12, 7), pt(-13.5, 7)],
                    [pt(12, -7), pt(13.5, -7), pt(13.5, 7), pt(12, 7)]]
        case .copy:
            // A bold plus.
            let a: CGFloat = 9, w: CGFloat = 2.4
            return [[pt(-w, -a), pt(w, -a), pt(w, -w), pt(a, -w), pt(a, w), pt(w, w), pt(w, a), pt(-w, a),
                     pt(-w, w), pt(-a, w), pt(-a, -w), pt(-w, -w)]]
        }
    }

    // MARK: Pieces

    /// A straight bar of `width` between two points.
    private static func bar(from a: CGPoint, to b: CGPoint, width: CGFloat) -> [CGPoint] {
        let dx = b.x - a.x, dy = b.y - a.y
        let len = max((dx * dx + dy * dy).squareRoot(), 0.001)
        let nx = -dy / len * width / 2, ny = dx / len * width / 2
        return [CGPoint(x: a.x + nx, y: a.y + ny), CGPoint(x: b.x + nx, y: b.y + ny),
                CGPoint(x: b.x - nx, y: b.y - ny), CGPoint(x: a.x - nx, y: a.y - ny)]
    }

    /// A bar with an arrow out to each side (|↔|): the loop-point, panel border and note trim pointer.
    static func barArrow() -> [[CGPoint]] {
        [[pt(-12, 0), pt(-6.5, -5.5), pt(-6.5, -1.6), pt(6.5, -1.6), pt(6.5, -5.5), pt(12, 0),
          pt(6.5, 5.5), pt(6.5, 1.6), pt(-6.5, 1.6), pt(-6.5, 5.5)],
         [pt(-1.2, -9), pt(1.2, -9), pt(1.2, 9), pt(-1.2, 9)]]
    }

    private static func doubleArrow(half a: CGFloat, shaft w: CGFloat, head h: CGFloat) -> [[CGPoint]] {
        [[pt(-a, 0), pt(-a + h, -h), pt(-a + h, -w), pt(a - h, -w), pt(a - h, -h), pt(a, 0),
          pt(a - h, h), pt(a - h, w), pt(-a + h, w), pt(-a + h, h)]]
    }

    /// Four arrows out from the hot spot (move).
    private static func fourWay(arm a: CGFloat, shaft w: CGFloat, head h: CGFloat) -> [[CGPoint]] {
        doubleArrow(half: a, shaft: w, head: h) + rotate(doubleArrow(half: a, shaft: w, head: h), by: .pi / 2)
    }

    /// A trim bracket: the spine on the hot spot, serifs toward the clip, an arrow each way.
    private static func bracket(facingRight r: Bool) -> [[CGPoint]] {
        let f: CGFloat = r ? 1 : -1
        let spine = [pt(-1.2, -10), pt(1.2, -10), pt(1.2, 10), pt(-1.2, 10)]
        let top = [pt(0, -10), pt(5 * f, -10), pt(5 * f, -8), pt(0, -8)]
        let bottom = [pt(0, 8), pt(5 * f, 8), pt(5 * f, 10), pt(0, 10)]
        // The arrow points out of the clip (the way the edge opens) and back in.
        let arrow = [pt(-11 * f, 0), pt(-6.5 * f, -4.5), pt(-6.5 * f, -1.2), pt(9 * f, -1.2), pt(9 * f, 1.2),
                     pt(-6.5 * f, 1.2), pt(-6.5 * f, 4.5)]
        return [spine, top, bottom, arrow]
    }

    /// A fade handle: a small square on the hot spot and the fade's ramp beside it.
    private static func fadeHandle(rising: Bool) -> [[CGPoint]] {
        let f: CGFloat = rising ? 1 : -1
        let square = [pt(-2.5, -2.5), pt(2.5, -2.5), pt(2.5, 2.5), pt(-2.5, 2.5)]
        let ramp = [pt(-13 * f, 13), pt(-3 * f, 4.5), pt(-3 * f, 13)]
        return [square, ramp]
    }

    /// An open hand (palm and four fingers and a thumb) or a closed one (knuckles only).
    private static func hand(open: Bool) -> [[CGPoint]] {
        var out: [[CGPoint]] = [roundedRect(x: -6, y: -1, w: 12, h: 10, r: 3)]
        let fingers: [(CGFloat, CGFloat)] = [(-5.2, open ? -9 : -3.5), (-1.8, open ? -11 : -4.5), (1.6, open ? -10.5 : -4.5), (5, open ? -8 : -3.5)]
        for (x, top) in fingers { out.append(roundedRect(x: x - 1.5, y: top, w: 3, h: 2 - top, r: 1.5)) }
        // The thumb, out to the left.
        out.append(open ? [pt(-6, 2), pt(-10.5, -2.5), pt(-8.6, -4), pt(-4.5, 0)] : [pt(-6, 2), pt(-8, 0), pt(-6.5, -1.5), pt(-4.5, 0)])
        return out
    }

    /// An arc of `width` between two angles, with an arrowhead at each end.
    private static func arcArrow(radius r: CGFloat, width w: CGFloat, from a0: Double, to a1: Double) -> [[CGPoint]] {
        let steps = 14
        var ring: [CGPoint] = []
        for i in 0...steps {
            let a = a0 + (a1 - a0) * Double(i) / Double(steps)
            ring.append(CGPoint(x: (r + w / 2) * CGFloat(cos(a)), y: (r + w / 2) * CGFloat(sin(a))))
        }
        for i in stride(from: steps, through: 0, by: -1) {
            let a = a0 + (a1 - a0) * Double(i) / Double(steps)
            ring.append(CGPoint(x: (r - w / 2) * CGFloat(cos(a)), y: (r - w / 2) * CGFloat(sin(a))))
        }
        func head(at a: Double, dir: CGFloat) -> [CGPoint] {
            let c = CGFloat(cos(a)), s = CGFloat(sin(a))
            // Tangent along the arc, pointing away from it.
            let tx = -s * dir, ty = c * dir
            return [CGPoint(x: (r + 4) * c, y: (r + 4) * s), CGPoint(x: r * c + 4.5 * tx, y: r * s + 4.5 * ty),
                    CGPoint(x: (r - 4) * c, y: (r - 4) * s)]
        }
        return [ring, head(at: a0, dir: -1), head(at: a1, dir: 1)]
    }

    // MARK: Geometry

    private static func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

    static func circle(centre c: CGPoint, radius r: CGFloat) -> [CGPoint] {
        (0..<20).map { i in
            let a = Double(i) / 20 * 2 * .pi
            return CGPoint(x: c.x + r * CGFloat(cos(a)), y: c.y + r * CGFloat(sin(a)))
        }
    }

    private static func roundedRect(x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat, r: CGFloat) -> [CGPoint] {
        var out: [CGPoint] = []
        let corners = [(x + w - r, y + r, -Double.pi / 2), (x + w - r, y + h - r, 0.0), (x + r, y + h - r, Double.pi / 2), (x + r, y + r, Double.pi)]
        for (cx, cy, start) in corners {
            for i in 0...4 {
                let a = start + Double(i) / 4 * .pi / 2
                out.append(CGPoint(x: cx + r * CGFloat(cos(a)), y: cy + r * CGFloat(sin(a))))
            }
        }
        return out
    }

    private static func rotate(_ polys: [[CGPoint]], by a: Double) -> [[CGPoint]] {
        let c = CGFloat(cos(a)), s = CGFloat(sin(a))
        return polys.map { $0.map { CGPoint(x: $0.x * c - $0.y * s, y: $0.x * s + $0.y * c) } }
    }

    /// Twice the polygon's signed area, y down: positive = clockwise on screen.
    static func signedArea(_ poly: [CGPoint]) -> CGFloat {
        guard poly.count > 2 else { return 0 }
        var s: CGFloat = 0
        for i in poly.indices {
            let a = poly[i], b = poly[(i + 1) % poly.count]
            s += a.x * b.y - b.x * a.y
        }
        return s
    }

    /// Every piece clockwise, so overlaps add up under the non-zero fill rule.
    static func clockwise(_ poly: [CGPoint]) -> [CGPoint] { signedArea(poly) < 0 ? Array(poly.reversed()) : poly }

    /// The shape's bounds (for the check: every shape stays small and holds its hot spot).
    static func bounds(_ polys: [[CGPoint]]) -> CGRect {
        let all = polys.flatMap { $0 }
        guard let f = all.first else { return .zero }
        var r = CGRect(origin: f, size: .zero)
        for p in all.dropFirst() { r = r.union(CGRect(origin: p, size: .zero)) }
        return r
    }
}
