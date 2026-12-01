// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - PULSE: the work behind the face (Engine/Kit/PulseDSP.swift)
//
// Main thread. A lane's drawn curve lives in the song (`KitExtras.numbers`, `Pulse.curveKey`);
// on every change of the plug-in's state the four drawn curves are turned into tables and handed
// to the DSP whenever they differ from the last hand-over (undo, a song opening, an edit).
// The face edits curves through `PulseCurveEdit`: one undo step per drag.

enum PulseWork {
    /// The curve a lane plays now: its SHAPE, or its drawn curve (a lane never drawn starts from
    /// the SHAPE it had, so DRAWN never sounds empty).
    static func curve(_ model: KitModel, lane: Int) -> Pulse.Curve {
        let shape = Int(model.value(Pulse.laneShapeIDs[lane]).rounded())
        if shape != 0 { return Pulse.shape(shape) }
        return drawn(model.extras, lane: lane)
    }

    static func drawn(_ extras: KitExtras, lane: Int) -> Pulse.Curve {
        if let flat = extras.numbers[Pulse.curveKey(lane)], flat.count >= 8 { return Pulse.Curve(flat) }
        return Pulse.shape([1, 8, 5, 7][lane])
    }

    static func update(_ inst: KitInstance) {
        let curves = (0..<4).map { drawn(inst.model.extras, lane: $0) }
        let key = curves.map { "\($0.flat.hashValue)" }.joined(separator: ",")
        guard inst.cache["pulseCurvesKey"] as? String != key else { return }
        inst.cache["pulseCurvesKey"] = key
        inst.hand(PulseCurves(curves))
    }
}

/// Editing one lane's curve from the face: picking up a point or a bend, moving it, adding and
/// removing points. Each call is one change of the song (inside a drag, one undo step).
enum PulseCurveEdit {
    enum Grab: Equatable { case point(Int), bend(Int) }

    /// What is under `at` (0–1 in both axes; `reach` in the same units), points first.
    static func grab(_ c: Pulse.Curve, at: (Double, Double), reach: (Double, Double)) -> Grab? {
        func near(_ x: Double, _ y: Double) -> Double {
            let dx = (x - at.0) / reach.0, dy = (y - at.1) / reach.1
            return dx * dx + dy * dy
        }
        var best: (Grab, Double)?
        for k in 0..<c.count {
            let d = near(c.x[k], c.y[k])
            if d <= 1, d < (best?.1 ?? .infinity) { best = (.point(k), d) }
        }
        if let best { return best.0 }
        for k in 0..<(c.count - 1) where c.x[k + 1] > c.x[k] {
            let (hx, hy) = handle(c, k)
            let d = near(hx, hy)
            if d <= 1, d < (best?.1 ?? .infinity) { best = (.bend(k), d) }
        }
        return best?.0
    }

    /// Where a segment's bend handle is drawn: the curve's middle (u = ½), which a drag moves.
    static func handle(_ c: Pulse.Curve, _ k: Int) -> (Double, Double) {
        (0.25 * c.x[k] + 0.5 * c.cx[k] + 0.25 * c.x[k + 1], 0.25 * c.y[k] + 0.5 * c.cy[k] + 0.25 * c.y[k + 1])
    }

    /// Moves what was grabbed to `to`. Points keep their order in time; the ends stay at 0 and 1.
    static func move(_ c: inout Pulse.Curve, _ g: Grab, to: (Double, Double)) {
        let x = min(max(to.0, 0), 1), y = min(max(to.1, 0), 1)
        switch g {
        case .point(let k):
            // Moving a point keeps each neighbouring bend where it sat relative to its segment.
            let before = k > 0 ? relative(c, k - 1) : nil, after = k < c.count - 1 ? relative(c, k) : nil
            if k > 0 && k < c.count - 1 { c.x[k] = min(max(x, c.x[k - 1]), c.x[k + 1]) }
            c.y[k] = y
            if let before { restore(&c, k - 1, before) }
            if let after { restore(&c, k, after) }
        case .bend(let k):
            // The handle at the curve's middle: the control is twice as far from the chord.
            c.cx[k] = 2 * x - 0.5 * (c.x[k] + c.x[k + 1])
            c.cy[k] = 2 * y - 0.5 * (c.y[k] + c.y[k + 1])
        }
        c.normalise()
    }

    /// Adds a point on the curve at time `x` (on its line, so nothing moves until it is dragged).
    /// Returns its index.
    static func add(_ c: inout Pulse.Curve, x: Double) -> Int? {
        guard c.count < Pulse.maxPoints else { return nil }
        let x = min(max(x, 0.001), 0.999)
        guard let k = (0..<(c.count - 1)).last(where: { c.x[$0] <= x && c.x[$0 + 1] > x }) else { return nil }
        let y = c.value(x)
        c.x.insert(x, at: k + 1); c.y.insert(y, at: k + 1); c.cx.insert(0, at: k + 1); c.cy.insert(0, at: k + 1)
        c.straighten(k); c.straighten(k + 1)
        c.normalise()
        return k + 1
    }

    /// Removes a point (never the ends); its two segments become one straight one.
    static func remove(_ c: inout Pulse.Curve, _ k: Int) {
        guard k > 0, k < c.count - 1 else { return }
        c.x.remove(at: k); c.y.remove(at: k); c.cx.remove(at: k); c.cy.remove(at: k)
        c.straighten(k - 1)
        c.normalise()
    }

    /// Writes `curve` as the lane's drawn curve and switches the lane to DRAWN.
    static func save(_ model: KitModel, lane: Int, _ curve: Pulse.Curve, label: String) {
        let shapeIndex = Pulse.ix[Pulse.laneShapeIDs[lane]]
        model.setMany(label) { values, extras in
            values[shapeIndex] = 0
            extras.numbers[Pulse.curveKey(lane)] = curve.flat
        }
    }

    private static func relative(_ c: Pulse.Curve, _ k: Int) -> (Double, Double) {
        let w = c.x[k + 1] - c.x[k], h = c.y[k + 1] - c.y[k]
        return (w > 0 ? (c.cx[k] - c.x[k]) / w : 0.5, abs(h) > 1e-9 ? (c.cy[k] - c.y[k]) / h : .nan)
    }
    private static func restore(_ c: inout Pulse.Curve, _ k: Int, _ r: (Double, Double)) {
        c.cx[k] = c.x[k] + r.0 * (c.x[k + 1] - c.x[k])
        c.cy[k] = r.1.isNaN ? c.cy[k] : c.y[k] + r.1 * (c.y[k + 1] - c.y[k])
    }
}
