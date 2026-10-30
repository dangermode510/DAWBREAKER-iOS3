// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from MS26. Renamed types: see Stock/MS26/PORT_NOTES.md.
import SwiftUI
import QuartzCore

// MARK: - Patch-cord colors (matched to the approved reference faceplate)

/// Red, blue, green, yellow, purple, orange, grey — the seven cord colors on the reference.
let ms26CableRGB: [(Double, Double, Double)] = [
    (0.80, 0.19, 0.15),
    (0.21, 0.43, 0.86),
    (0.25, 0.62, 0.25),
    (0.91, 0.69, 0.17),
    (0.56, 0.38, 0.82),
    (0.91, 0.49, 0.14),
    (0.44, 0.44, 0.43)
]
let ms26CableColorNames = ["Red", "Blue", "Green", "Yellow", "Purple", "Orange", "Grey"]
let ms26CableColors: [Color] = ms26CableRGB.map { Color(red: $0.0, green: $0.1, blue: $0.2) }

// MARK: - Rope simulation

/// Verlet rope physics for the patch cords.
///
/// Each cord is a chain of points pulled down by gravity, held at both jacks by the plug
/// barrels, constrained to its own length and stiffened slightly like real rubber. Long cords
/// settle on the router bed. The simulation only runs while something is moving (a new cord,
/// a cord being dragged, a cord falling away) and sleeps the rest of the time, so it costs
/// nothing while you play.
final class MS26CableRack: ObservableObject {
    enum End: Equatable {
        case jack(MS26Jack)
        case point(CGPoint)
        case loose
    }

    final class Rope {
        let id: UUID
        var colorIndex: Int
        var a: End
        var b: End
        var x: [CGFloat]
        var y: [CGFloat]
        var px: [CGFloat]
        var py: [CGFloat]
        var seg: CGFloat = 10
        var awake = true
        var quietFrames = 0
        var alpha: CGFloat = 1
        var falling = false
        var selected = false

        init(id: UUID, colorIndex: Int, a: End, b: End, from start: CGPoint, to end: CGPoint, count: Int) {
            self.id = id
            self.colorIndex = colorIndex
            self.a = a
            self.b = b
            let n = max(8, count)
            let xs: [CGFloat] = (0..<n).map { start.x + (end.x - start.x) * CGFloat($0) / CGFloat(n - 1) }
            let ys: [CGFloat] = (0..<n).map { i in
                let t = CGFloat(i) / CGFloat(n - 1)
                // Start a little slack so the cord visibly drops into place.
                return start.y + (end.y - start.y) * t + sin(t * .pi) * 6
            }
            x = xs
            y = ys
            px = xs
            py = ys
        }

        var count: Int { x.count }
    }

    // Tunables (panel coordinates; the faceplate is 1536 points wide).
    var cordWidth: CGFloat = 7.2
    var plugLength: CGFloat = 13
    var gravity: CGFloat = 1650
    var floorY: CGFloat = 626
    var jackPoint: (MS26Jack) -> CGPoint = { _ in .zero }
    /// Which way gravity points on the screen (MS26Tilt.swift): tilt the iPad and the cords
    /// swing toward the low side and their shadows follow the light.
    var tilt = MS26TiltState.rest {
        didSet {
            guard tilt != oldValue else { return }
            let moved = abs(tilt.gravity.dx - oldValue.gravity.dx) + abs(tilt.gravity.dy - oldValue.gravity.dy)
                + abs(tilt.jolt.dx) + abs(tilt.jolt.dy) + abs(oldValue.jolt.dx) + abs(oldValue.jolt.dy)
            if moved > 0.004 {
                for rope in ropes.values where !rope.falling { wake(rope) }
            }
            dirty = true
            startLinkIfNeeded()
        }
    }

    @Published private(set) var frame = 0

    private var ropes: [UUID: Rope] = [:]
    private var order: [UUID] = []
    private var dragRope: Rope?
    private var hiddenCable: UUID?
    private var pendingAdoption: (output: MS26Jack, input: MS26Jack, rope: Rope)?
    private var link: CADisplayLink?
    private var dirty = true
    private var weights: [CGFloat] = []

    deinit { link?.invalidate() }

    // MARK: sync with the engine's cables

    func sync(_ cables: [PanelCable], selected: UUID?) {
        let ids = Set(cables.map(\.id))
        // A preset change swaps several cords at once. Animating every old cord falling away
        // and every new cord dropping in costs a lot of main-thread time right when the
        // engine is reloading, so bulk changes snap: old cords vanish, new cords appear
        // already hanging and only settle for a moment.
        var removedCount = 0
        for id in order where !ids.contains(id) && !(ropes[id]?.falling ?? true) { removedCount += 1 }
        let addedCount = cables.filter { ropes[$0.id] == nil }.count
        let bulk = dragRope == nil && pendingAdoption == nil && (removedCount + addedCount >= 3 || (removedCount >= 1 && addedCount >= 1))
        if bulk {
            for id in order where !ids.contains(id) { ropes[id] = nil }
            order.removeAll { !ids.contains($0) }
            hiddenCable = nil
        }
        for id in order {
            guard let rope = ropes[id], !ids.contains(id), !rope.falling else { continue }
            if id == hiddenCable {
                // A lifted end was re-plugged elsewhere; the drag rope takes its place.
                remove(id)
            } else {
                drop(rope)
            }
        }
        for cable in cables {
            if let rope = ropes[cable.id], !rope.falling {
                rope.colorIndex = cable.colorIndex
                rope.selected = cable.id == selected
                let a = End.jack(cable.output), b = End.jack(cable.input)
                if rope.a != a || rope.b != b {
                    rope.a = a
                    rope.b = b
                    wake(rope)
                }
                continue
            }
            let rope: Rope
            if let adoption = pendingAdoption, adoption.output == cable.output, adoption.input == cable.input {
                rope = Rope(id: cable.id, colorIndex: cable.colorIndex, a: .jack(cable.output), b: .jack(cable.input),
                            from: .zero, to: .zero, count: adoption.rope.count)
                // The cord you just dragged is the cord that stays plugged in.
                let fromOutput = adoption.rope.a == .jack(cable.output)
                rope.x = fromOutput ? adoption.rope.x : Array(adoption.rope.x.reversed())
                rope.y = fromOutput ? adoption.rope.y : Array(adoption.rope.y.reversed())
                rope.px = fromOutput ? adoption.rope.px : Array(adoption.rope.px.reversed())
                rope.py = fromOutput ? adoption.rope.py : Array(adoption.rope.py.reversed())
                rope.seg = adoption.rope.seg
                pendingAdoption = nil
                kick(rope, nearEnd: true)
            } else {
                let start = exitPoint(for: .jack(cable.output), other: jackPoint(cable.input))
                let end = exitPoint(for: .jack(cable.input), other: jackPoint(cable.output))
                rope = Rope(id: cable.id, colorIndex: cable.colorIndex, a: .jack(cable.output), b: .jack(cable.input),
                            from: start, to: end, count: pointCount(start, end))
            }
            rope.selected = cable.id == selected
            rope.seg = targetSegment(rope)
            if bulk { preshape(rope) }
            ropes[cable.id] = rope
            order.append(cable.id)
        }
        if hiddenCable.map({ !ids.contains($0) }) ?? false { hiddenCable = nil }
        dirty = true
        startLinkIfNeeded()
    }

    // MARK: dragging a cord

    /// A cord is being pulled from `jack` to `point`. Pass the cable being lifted (if any)
    /// so the plugged copy disappears while its loose end is in your hand.
    func drag(from jack: MS26Jack, to point: CGPoint, colorIndex: Int, lifting cable: UUID?) {
        hiddenCable = cable
        if let rope = dragRope {
            rope.b = .point(point)
            rope.colorIndex = colorIndex
            wake(rope)
        } else {
            let start = exitPoint(for: .jack(jack), other: point)
            let rope: Rope
            if let cable, let lifted = ropes[cable] {
                // Re-use the lifted cord's shape so it comes out of the socket in one piece.
                let keepA = lifted.a == .jack(jack)
                rope = Rope(id: UUID(), colorIndex: colorIndex, a: .jack(jack), b: .point(point), from: start, to: point, count: lifted.count)
                rope.x = keepA ? lifted.x : Array(lifted.x.reversed())
                rope.y = keepA ? lifted.y : Array(lifted.y.reversed())
                rope.px = rope.x
                rope.py = rope.y
            } else {
                rope = Rope(id: UUID(), colorIndex: colorIndex, a: .jack(jack), b: .point(point),
                            from: start, to: point, count: 22)
            }
            rope.seg = targetSegment(rope)
            dragRope = rope
        }
        dirty = true
        startLinkIfNeeded()
    }

    /// Finger released. If the cord was plugged into `connected`, the next sync adopts it;
    /// otherwise it falls away.
    func endDrag(connectedOutput output: MS26Jack?, input: MS26Jack?) {
        guard let rope = dragRope else { return }
        dragRope = nil
        if let output, let input {
            pendingAdoption = (output, input, rope)
        } else {
            ropes[rope.id] = rope
            order.append(rope.id)
            drop(rope)
        }
        dirty = true
        startLinkIfNeeded()
    }

    func cancelDrag() {
        dragRope = nil
        hiddenCable = nil
        dirty = true
        startLinkIfNeeded()
    }

    func wakeAll() {
        for rope in ropes.values { wake(rope) }
        startLinkIfNeeded()
    }

    /// The plugged-in cord passing nearest `point` (panel coordinates), if one is within
    /// `tolerance`: tapping a cord opens it in the PATCH ROUTER menu. Only reads the cords.
    func cable(near point: CGPoint, tolerance: CGFloat) -> UUID? {
        var best: (id: UUID, distance: CGFloat)?
        for id in order where id != hiddenCable {
            guard let rope = ropes[id], !rope.falling, rope.count > 1 else { continue }
            for i in 0..<(rope.count - 1) {
                let ax = rope.x[i], ay = rope.y[i]
                let dx = rope.x[i + 1] - ax, dy = rope.y[i + 1] - ay
                let length2 = dx * dx + dy * dy
                let t = length2 > 0 ? min(max(((point.x - ax) * dx + (point.y - ay) * dy) / length2, 0), 1) : 0
                let distance = hypot(point.x - (ax + t * dx), point.y - (ay + t * dy))
                if distance <= tolerance && distance < (best?.distance ?? .infinity) {
                    best = (id, distance)
                }
            }
        }
        return best?.id
    }

    // MARK: internals

    private func remove(_ id: UUID) {
        ropes[id] = nil
        order.removeAll { $0 == id }
    }

    private func drop(_ rope: Rope) {
        // An unplugged cord leaves both sockets and slides off the panel.
        rope.falling = true
        rope.a = .loose
        rope.b = .loose
        // A small upward flick, like a cable that was just pulled out.
        for i in 0..<rope.count { rope.py[i] = rope.y[i] + 2.5 }
        wake(rope)
    }

    private func wake(_ rope: Rope) {
        rope.awake = true
        rope.quietFrames = 0
    }

    private func kick(_ rope: Rope, nearEnd: Bool) {
        // The plug seating pushes a small wave through the cord.
        let n = rope.count
        for i in 0..<n {
            let t = CGFloat(i) / CGFloat(max(1, n - 1))
            let weight = nearEnd ? t * t : (1 - t) * (1 - t)
            rope.py[i] = rope.y[i] + 4.0 * weight
        }
        wake(rope)
    }

    private func pointCount(_ a: CGPoint, _ b: CGPoint) -> Int {
        let d = hypot(b.x - a.x, b.y - a.y)
        return min(28, max(12, Int(d / 16)))
    }

    /// Lays a new cord out in roughly its resting shape (a parabola with the cord's sag,
    /// lying on the bed where it is long enough) so it only needs a few frames to settle.
    private func preshape(_ rope: Rope) {
        let n = rope.count
        guard n >= 4 else { return }
        var w = [CGFloat](repeating: 1, count: n)
        pin(rope, weights: &w)
        let ax = rope.x[1], ay = rope.y[1]
        let bx = rope.x[n - 2], by = rope.y[n - 2]
        let d = max(24, hypot(bx - ax, by - ay))
        let sag = min(130, 18 + d * 0.17) * slackScale
        for i in 2..<(n - 2) {
            let t = CGFloat(i - 1) / CGFloat(n - 3)
            let px = ax + (bx - ax) * t
            let py = min(floorY, ay + (by - ay) * t + 4 * sag * t * (1 - t))
            rope.x[i] = px; rope.y[i] = py
            rope.px[i] = px; rope.py[i] = py
        }
        rope.quietFrames = 0
        rope.awake = true
    }

    /// The point where the cord leaves the plug barrel. Plugs lean toward the other end,
    /// like a real cord pulling on its jack.
    private func exitPoint(for end: End, other: CGPoint) -> CGPoint {
        guard case .jack(let jack) = end else {
            if case .point(let p) = end { return p }
            return other
        }
        let p = jackPoint(jack)
        let dir = exitDirection(at: p, toward: other)
        return CGPoint(x: p.x + dir.dx * plugLength, y: p.y + dir.dy * plugLength)
    }

    private func exitDirection(at p: CGPoint, toward other: CGPoint) -> CGVector {
        // The plug also leans a little toward the low side when the iPad is tilted.
        let lean = min(max((other.x - p.x) * 0.006 + tilt.gravity.dx * 0.3, -0.62), 0.62)
        let m = sqrt(lean * lean + 1)
        return CGVector(dx: lean / m, dy: 1 / m)
    }

    private func endPosition(_ end: End, rope: Rope, first: Bool) -> CGPoint {
        switch end {
        case .jack(let jack): return jackPoint(jack)
        case .point(let p): return p
        case .loose:
            let i = first ? 0 : rope.count - 1
            return CGPoint(x: rope.x[i], y: rope.y[i])
        }
    }

    private func targetSegment(_ rope: Rope) -> CGFloat {
        let pa = endPosition(rope.a, rope: rope, first: true)
        let pb = endPosition(rope.b, rope: rope, first: false)
        let ea = exitPointFor(rope.a, at: pa, other: pb)
        let eb = exitPointFor(rope.b, at: pb, other: pa)
        let d = max(24, hypot(eb.x - ea.x, eb.y - ea.y))
        let length: CGFloat
        switch (rope.a, rope.b) {
        case (.jack, .jack):
            // Real patch cords are longer than the gap: heavy sag, long cords rest on the bed.
            let sag = min(130, 18 + d * 0.17) * slackScale
            length = d + 8 * sag * sag / (3 * d)
        case (.jack, .point), (.point, .jack):
            length = d * 1.03 + 30
        default:
            return rope.seg
        }
        let inner = max(1, rope.count - 3)
        return length / CGFloat(inner)
    }

    /// How much of their slack the cords show: all of it with the screen standing up (and
    /// with tilt off), down to half lying flat, where the cords rest on the panel instead of
    /// hanging from it. The Magic Keyboard hinge moves between the two.
    private var slackScale: CGFloat {
        0.5 + 0.5 * min(max(tilt.gravity.dy, 0), 1)
    }

    private func exitPointFor(_ end: End, at p: CGPoint, other: CGPoint) -> CGPoint {
        if case .jack = end {
            let dir = exitDirection(at: p, toward: other)
            return CGPoint(x: p.x + dir.dx * plugLength, y: p.y + dir.dy * plugLength)
        }
        return p
    }

    private func pin(_ rope: Rope, weights w: inout [CGFloat]) {
        let n = rope.count
        let pa = endPosition(rope.a, rope: rope, first: true)
        let pb = endPosition(rope.b, rope: rope, first: false)
        for i in 0..<n { w[i] = 1 }
        let ends: [(End, CGPoint, CGPoint, Int, Int)] = [
            (rope.a, pa, pb, 0, 1),
            (rope.b, pb, pa, n - 1, n - 2)
        ]
        for (end, p, other, i0, i1) in ends {
            switch end {
            case .jack:
                let dir = exitDirection(at: p, toward: other)
                rope.x[i0] = p.x; rope.y[i0] = p.y; rope.px[i0] = p.x; rope.py[i0] = p.y
                let ex = p.x + dir.dx * plugLength
                let ey = p.y + dir.dy * plugLength
                rope.x[i1] = ex; rope.y[i1] = ey; rope.px[i1] = ex; rope.py[i1] = ey
                w[i0] = 0
                w[i1] = 0
            case .point(let q):
                rope.x[i0] = q.x; rope.y[i0] = q.y; rope.px[i0] = q.x; rope.py[i0] = q.y
                w[i0] = 0
            case .loose:
                break
            }
        }
    }

    @discardableResult
    private func step(_ rope: Rope, dt: CGFloat) -> CGFloat {
        let n = rope.count
        if weights.count != n { weights = [CGFloat](repeating: 1, count: n) }
        pin(rope, weights: &weights)
        let w = weights
        if !rope.falling {
            let target = targetSegment(rope)
            rope.seg += (target - rope.seg) * 0.10
        }
        // Straight down with tilt off. Sideways tilt pulls the cords sideways; laying the iPad
        // flat or tipping it back only lightens the drop a little, so cords never float.
        let down = min(max(tilt.gravity.dy, -1), 1)
        let side = min(max(tilt.gravity.dx, -1), 1)
        // Moving the iPad pushes the cords the other way for a moment (they lag behind the
        // jacks), so they wiggle and settle.
        let g = gravity * (0.85 + 0.15 * down - 2.6 * tilt.jolt.dy) * dt * dt
        let gx = gravity * (0.85 * side - 2.6 * tilt.jolt.dx) * dt * dt
        let damping: CGFloat = 0.986
        var motion: CGFloat = 0
        for i in 0..<n where w[i] > 0 {
            let vx = (rope.x[i] - rope.px[i]) * damping
            let vy = (rope.y[i] - rope.py[i]) * damping
            rope.px[i] = rope.x[i]
            rope.py[i] = rope.y[i]
            rope.x[i] += vx + gx
            rope.y[i] += vy + g
            motion += abs(vx) + abs(vy)
        }
        let seg = rope.seg
        for _ in 0..<10 {
            for i in 0..<(n - 1) {
                let wa = w[i], wb = w[i + 1]
                let ws = wa + wb
                if ws == 0 { continue }
                let dx = rope.x[i + 1] - rope.x[i]
                let dy = rope.y[i + 1] - rope.y[i]
                let d = max(0.0001, sqrt(dx * dx + dy * dy))
                var f = (d - seg) / d
                if f < 0 { f *= 0.32 }          // rubber resists bunching a little, not fully
                f /= ws
                rope.x[i] += dx * f * wa
                rope.y[i] += dy * f * wa
                rope.x[i + 1] -= dx * f * wb
                rope.y[i + 1] -= dy * f * wb
            }
        }
        // Bending stiffness: the cord keeps a smooth curve instead of folding.
        for i in 1..<(n - 1) where w[i] > 0 {
            rope.x[i] += ((rope.x[i - 1] + rope.x[i + 1]) * 0.5 - rope.x[i]) * 0.07
            rope.y[i] += ((rope.y[i - 1] + rope.y[i + 1]) * 0.5 - rope.y[i]) * 0.07
        }
        // The router bed: cords lie on it and drag a little when they touch it.
        if !rope.falling {
            for i in 0..<n where w[i] > 0 && rope.y[i] > floorY {
                rope.y[i] = floorY
                rope.px[i] = rope.x[i] - (rope.x[i] - rope.px[i]) * 0.55
                rope.py[i] = floorY
            }
        }
        return motion
    }

    private func startLinkIfNeeded() {
        guard link == nil else { return }
        let proxy = MS26CableLinkProxy(rack: self)
        let displayLink = CADisplayLink(target: proxy, selector: #selector(MS26CableLinkProxy.tick(_:)))
        displayLink.preferredFramesPerSecond = 60
        displayLink.add(to: .main, forMode: .common)
        link = displayLink
    }

    fileprivate func tick() {
        var anything = dirty
        dirty = false
        var finished: [UUID] = []
        var all = order.compactMap { ropes[$0] }
        if let dragRope { all.append(dragRope) }
        for rope in all {
            if rope.falling {
                rope.alpha -= 0.03
                if rope.alpha <= 0 { finished.append(rope.id); continue }
                rope.awake = true
            }
            guard rope.awake else { continue }
            anything = true
            var motion: CGFloat = 0
            motion += step(rope, dt: 1.0 / 120.0)
            motion += step(rope, dt: 1.0 / 120.0)
            let isDragged = rope === dragRope
            if !isDragged && !rope.falling && motion < 0.004 * CGFloat(rope.count) {
                rope.quietFrames += 1
                if rope.quietFrames > 24 { rope.awake = false }
            } else {
                rope.quietFrames = 0
            }
        }
        for id in finished { remove(id) }
        if anything {
            frame &+= 1
        } else {
            link?.invalidate()
            link = nil
        }
    }

    // MARK: drawing

    func draw(in context: inout GraphicsContext) {
        var visible = order.compactMap { ropes[$0] }.filter { $0.id != hiddenCable }
        visible.sort { ($0.selected ? 1 : 0) < ($1.selected ? 1 : 0) }
        if let dragRope { visible.append(dragRope) }

        for rope in visible { drawCord(rope, in: &context) }
        for rope in visible { drawPlugs(rope, in: &context) }
    }

    private func path(_ rope: Rope, dx: CGFloat = 0, dy: CGFloat = 0) -> Path {
        var p = Path()
        let n = rope.count
        p.move(to: CGPoint(x: rope.x[0] + dx, y: rope.y[0] + dy))
        for i in 1..<(n - 1) {
            let mid = CGPoint(x: (rope.x[i] + rope.x[i + 1]) * 0.5 + dx, y: (rope.y[i] + rope.y[i + 1]) * 0.5 + dy)
            p.addQuadCurve(to: mid, control: CGPoint(x: rope.x[i] + dx, y: rope.y[i] + dy))
        }
        p.addLine(to: CGPoint(x: rope.x[n - 1] + dx, y: rope.y[n - 1] + dy))
        return p
    }

    private func shades(_ index: Int) -> (dark: Color, base: Color, light: Color) {
        let c = ms26CableRGB[((index % ms26CableRGB.count) + ms26CableRGB.count) % ms26CableRGB.count]
        let dark = Color(red: c.0 * 0.40, green: c.1 * 0.40, blue: c.2 * 0.40)
        let base = Color(red: c.0 * 0.93, green: c.1 * 0.93, blue: c.2 * 0.93)
        let light = Color(red: c.0 + (1 - c.0) * 0.48, green: c.1 + (1 - c.1) * 0.48, blue: c.2 + (1 - c.2) * 0.48)
        return (dark, base, light)
    }

    private func drawCord(_ rope: Rope, in context: inout GraphicsContext) {
        var ctx = context
        ctx.opacity = Double(rope.alpha)
        let w = cordWidth
        let (dark, base, light) = shades(rope.colorIndex)
        let round = StrokeStyle(lineWidth: w, lineCap: .round, lineJoin: .round)

        // Contact shadow on the panel, softer and further away the more the cord sags. It
        // slides with the light when the iPad is tilted: long with the screen upright, tucked
        // under the cord lying flat (exactly as before at rest).
        let shift = tilt.light
        ctx.stroke(path(rope, dx: 2.4 + shift.dx * 7, dy: 6.0 + shift.dy * 4.5), with: .color(.black.opacity(0.22)),
                   style: StrokeStyle(lineWidth: w * 1.9, lineCap: .round, lineJoin: .round))
        ctx.stroke(path(rope, dx: 1.2 + shift.dx * 3, dy: 2.8 + shift.dy * 2), with: .color(.black.opacity(0.38)),
                   style: StrokeStyle(lineWidth: w * 1.2, lineCap: .round, lineJoin: .round))
        if rope.selected {
            ctx.stroke(path(rope), with: .color(MS26Palette.cream.opacity(0.42)),
                       style: StrokeStyle(lineWidth: w + 2.6, lineCap: .round, lineJoin: .round))
        }
        // Rubber body: dark rim, base color, then a soft lit band and a narrow sheen.
        ctx.stroke(path(rope), with: .color(dark), style: round)
        ctx.stroke(path(rope), with: .color(base),
                   style: StrokeStyle(lineWidth: w * 0.74, lineCap: .round, lineJoin: .round))
        ctx.stroke(path(rope, dx: -w * 0.10, dy: -w * 0.20), with: .color(light.opacity(0.62)),
                   style: StrokeStyle(lineWidth: w * 0.26, lineCap: .round, lineJoin: .round))
        ctx.stroke(path(rope, dx: -w * 0.15, dy: -w * 0.27), with: .color(.white.opacity(0.30)),
                   style: StrokeStyle(lineWidth: w * 0.09, lineCap: .round, lineJoin: .round))
    }

    private func drawPlugs(_ rope: Rope, in context: inout GraphicsContext) {
        var ctx = context
        ctx.opacity = Double(rope.alpha)
        let n = rope.count
        drawPlug(at: CGPoint(x: rope.x[0], y: rope.y[0]),
                 toward: CGPoint(x: rope.x[1], y: rope.y[1]),
                 seated: isSeated(rope.a),
                 colorIndex: rope.colorIndex, in: &ctx)
        drawPlug(at: CGPoint(x: rope.x[n - 1], y: rope.y[n - 1]),
                 toward: CGPoint(x: rope.x[n - 2], y: rope.y[n - 2]),
                 seated: isSeated(rope.b),
                 colorIndex: rope.colorIndex, in: &ctx)
    }

    private func isSeated(_ end: End) -> Bool {
        if case .jack = end { return true }
        return false
    }

    /// A molded jack plug: colored barrel with grip ribs and a metal collar.
    /// Seated plugs sit in the socket nut; loose plugs show the metal tip.
    private func drawPlug(at p: CGPoint, toward q: CGPoint, seated: Bool, colorIndex: Int, in ctx: inout GraphicsContext) {
        let (dark, base, light) = shades(colorIndex)
        var dx = q.x - p.x, dy = q.y - p.y
        let m = max(0.001, sqrt(dx * dx + dy * dy))
        dx /= m; dy /= m
        let nx = -dy, ny = dx
        let barrelLength: CGFloat = seated ? plugLength + 2 : 16
        let barrelWidth: CGFloat = 10.6
        let start = seated ? p : CGPoint(x: p.x - dx * 2, y: p.y - dy * 2)
        let end = CGPoint(x: start.x + dx * barrelLength, y: start.y + dy * barrelLength)

        var barrel = Path()
        barrel.move(to: start)
        barrel.addLine(to: end)
        ctx.stroke(barrel, with: .color(.black.opacity(0.45)),
                   style: StrokeStyle(lineWidth: barrelWidth + 2.4, lineCap: .round))
        ctx.stroke(barrel, with: .color(dark), style: StrokeStyle(lineWidth: barrelWidth, lineCap: .round))
        ctx.stroke(barrel, with: .color(base), style: StrokeStyle(lineWidth: barrelWidth * 0.72, lineCap: .round))
        var sheen = Path()
        sheen.move(to: CGPoint(x: start.x + nx * barrelWidth * 0.18 - 0.6, y: start.y + ny * barrelWidth * 0.18 - 0.6))
        sheen.addLine(to: CGPoint(x: end.x + nx * barrelWidth * 0.18 - 0.6, y: end.y + ny * barrelWidth * 0.18 - 0.6))
        ctx.stroke(sheen, with: .color(light.opacity(0.55)), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))

        // Grip ribs on the strain relief.
        for k in 0..<3 {
            let t = barrelLength * (0.55 + CGFloat(k) * 0.14)
            let c = CGPoint(x: start.x + dx * t, y: start.y + dy * t)
            var rib = Path()
            rib.move(to: CGPoint(x: c.x + nx * barrelWidth * 0.36, y: c.y + ny * barrelWidth * 0.36))
            rib.addLine(to: CGPoint(x: c.x - nx * barrelWidth * 0.36, y: c.y - ny * barrelWidth * 0.36))
            ctx.stroke(rib, with: .color(dark.opacity(0.85)), lineWidth: 0.9)
        }

        if seated {
            // Plug body seen end-on inside the socket nut.
            let r: CGFloat = 8.4
            let head = Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
            ctx.fill(head, with: .radialGradient(
                Gradient(colors: [light, base, dark]),
                center: CGPoint(x: p.x - r * 0.35, y: p.y - r * 0.40),
                startRadius: 0.5, endRadius: r * 1.25))
            ctx.stroke(head, with: .color(.black.opacity(0.55)), lineWidth: 1.0)
            let core: CGFloat = 3.0
            ctx.fill(Path(ellipseIn: CGRect(x: p.x - core, y: p.y - core, width: core * 2, height: core * 2)),
                     with: .color(dark.opacity(0.9)))
        } else {
            // Metal collar and tip of a plug held in the hand.
            var collar = Path()
            collar.move(to: start)
            collar.addLine(to: CGPoint(x: start.x - dx * 3, y: start.y - dy * 3))
            ctx.stroke(collar, with: .color(Color(white: 0.72)), style: StrokeStyle(lineWidth: barrelWidth * 0.8, lineCap: .butt))
            var tip = Path()
            tip.move(to: CGPoint(x: start.x - dx * 3, y: start.y - dy * 3))
            tip.addLine(to: CGPoint(x: start.x - dx * 12, y: start.y - dy * 12))
            ctx.stroke(tip, with: .color(Color(white: 0.30)), style: StrokeStyle(lineWidth: 4.6, lineCap: .round))
            ctx.stroke(tip, with: .color(Color(white: 0.82)), style: StrokeStyle(lineWidth: 3.2, lineCap: .round))
        }
    }
}

private final class MS26CableLinkProxy: NSObject {
    weak var rack: MS26CableRack?
    init(rack: MS26CableRack) { self.rack = rack }
    @objc func tick(_ link: CADisplayLink) {
        guard let rack else { link.invalidate(); return }
        rack.tick()
    }
}

/// Draws every cord of a rack. Only this view redraws while cords move.
struct MS26CableRackCanvas: View {
    @ObservedObject var rack: MS26CableRack

    var body: some View {
        MS26CableRackFrame(frame: rack.frame, rack: rack)
            .allowsHitTesting(false)
    }
}

private struct MS26CableRackFrame: View {
    let frame: Int
    let rack: MS26CableRack

    var body: some View {
        Canvas { context, _ in
            rack.draw(in: &context)
        }
    }
}
