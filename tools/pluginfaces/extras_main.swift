// The approved faces' drawn state (Model/PluginFaceExtras.swift) against the plug-ins' own saved
// form: what a face draws comes back to it unchanged, and the plug-in plays the same line.
import Foundation

var failed = 0
func ok(_ c: Bool, _ m: String) { if !c { failed += 1; print("FAIL " + m) } }
func near(_ a: [Double], _ b: [Double], _ e: Double = 1e-9) -> Bool { a.count == b.count && zip(a, b).allSatisfy { abs($0 - $1) <= e } }

// FRACTURE: a painted pattern saves as the plug-in's steps and reads back as painted.
do {
    var ex = KitExtras(), vals: [Double] = []
    var p: [Double] = []
    for i in 0..<16 {
        let shape = Double(i % 5)
        let amount = Double(10 + i * 5)
        let repeatCount = Double(1 + i % 4)
        p.append(contentsOf: [shape, amount, repeatCount])
    }
    PluginFaceExtras.write("danger.fracture", ["p2": p], index: { _ in nil }, values: &vals, extras: &ex)
    ok(ex.numbers[Fracture.patternKey(2)] != nil && ex.numbers[Fracture.patternKey(0)] == nil, "FRACTURE: only the edited pattern is saved")
    let back = PluginFaceExtras.read("danger.fracture", value: { _ in 0 }, extras: ex)
    ok(back?["p2"].map { near($0, p) } == true, "FRACTURE: the painted pattern reads back unchanged")
    ok(back?["p0"] == Fracture.numbers(Fracture.steps(nil, pattern: 0)), "FRACTURE: an unedited pattern reads as its factory one")
}

// PULSE: the face's curve plays as its points; the face gets its own nodes back.
do {
    var ex = KitExtras()
    var vals = Array(repeating: 3.0, count: Pulse.laneShapeIDs.count)
    let nodes: [Double] = [0, 0, 0, 0, 0.3, 1, 0.2, 1, 1, 0.2, 0, 0]
    let pts: [Double] = [0, 0, 0.1, 0.4, 0.3, 1, 0.6, 0.6, 1, 0.2]
    PluginFaceExtras.write("danger.pulsecurve", ["l1": nodes, "pts1": pts], index: { Pulse.laneShapeIDs.firstIndex(of: $0) },
                           values: &vals, extras: &ex)
    ok(vals == [3, 0, 3, 3], "PULSE: drawing lane 2 picks its drawn shape only \(vals)")
    let c = Pulse.Curve(ex.numbers[Pulse.curveKey(1)] ?? [])
    ok(c.count == 5 && near(c.x, [0, 0.1, 0.3, 0.6, 1]) && near(c.y, [0, 0.4, 1, 0.6, 0.2]), "PULSE: the plug-in plays the face's points")
    let back = PluginFaceExtras.read("danger.pulsecurve", value: { _ in 0 }, extras: ex)
    ok(back?["l1"] == nodes && back?["l0"] == nil, "PULSE: the face's own nodes come back; undrawn lanes stay the face's")
}

// TIMEBOMB: a drawn line becomes the slot's own (factory number 0) and plays as drawn.
do {
    var ex = KitExtras()
    let ids = (1...Timebomb.slotCount).flatMap { [Timebomb.timeID($0), Timebomb.volumeID($0)] }
    var vals = Array(repeating: 5.0, count: ids.count)
    let t: [Double] = [0, 0, 0, 0, 0.5, 0.8, 0.4, 1, 0.75, 0.3, -0.5, 2, 1, 0, 0.6, 3]
    PluginFaceExtras.write(Timebomb.typeID, ["t3": t], index: { ids.firstIndex(of: $0) }, values: &vals, extras: &ex)
    ok(vals[ids.firstIndex(of: Timebomb.timeID(4))!] == 0 && vals.filter { $0 == 0 }.count == 1, "TIMEBOMB: the drawn slot's TIME pattern goes to 0, nothing else")
    let value: (String) -> Double = { id in ids.firstIndex(of: id).map { vals[$0] } ?? 0 }
    let played = Timebomb.patterns(slot: 4, values: value, extras: ex).time
    ok(played.nodes.count == 4 && abs(played.nodes[1].y - 0.2) < 1e-9 && played.nodes[2].shape == .sCurve && played.nodes[3].shape == .stairs,
       "TIMEBOMB: the plug-in plays the drawn TIME line (height upside down, shapes kept)")
    let back = PluginFaceExtras.read(Timebomb.typeID, value: value, extras: ex)
    ok(back?["t3"] == t, "TIMEBOMB: the drawn line comes back to the face unchanged")
    let f = Timebomb.patterns(slot: 1, values: value, extras: ex).volume
    ok(back?["v0"].map { near($0, PluginFaceExtras.faceNodes(f, time: false)) } == true, "TIMEBOMB: a factory pattern reads as its own nodes")
    // Every factory pattern: the line the face draws (its own law, dbface_f8.js `cev`) against the
    // line the plug-in plays (TimebombPattern.segment), and back through the face unchanged.
    func drawn(_ f: [Double], _ u: Double) -> Double {
        var i = 0; let n = f.count / 4
        while i < n - 2 && u > f[4 * (i + 1)] { i += 1 }
        let a = 4 * i, b = 4 * (i + 1), t = min(max((u - f[a]) / max(1e-6, f[b] - f[a]), 0), 1), s = Int(f[b + 3]), c = f[b + 2]
        var k = t
        switch s {
        case 1: k = pow(t, pow(2, -c * 3))
        case 2: let e = pow(2, 1 + abs(c) * 2); k = t < 0.5 ? 0.5 * pow(2 * t, e) : 1 - 0.5 * pow(2 - 2 * t, e)
        case 3: let m = max(2, (5 + c * 4).rounded()); k = min(max((t * m).rounded(.down) / (m - 1), 0), 1)
        case 4: k = t < 0.999 ? 0 : 1
        default: break
        }
        return f[a + 1] + (f[b + 1] - f[a + 1]) * k
    }
    func plays(_ p: TimebombPattern, _ u: Double) -> Double {
        var i = 0
        while i < p.nodes.count - 2 && u > p.nodes[i + 1].x { i += 1 }
        let a = p.nodes[i], b = p.nodes[i + 1], t = (u - a.x) / max(1e-6, b.x - a.x)
        return a.y + (b.y - a.y) * TimebombPattern.segment(b.shape, b.amount, t)
    }
    var worst = 0.0, worstAt = "", trip = 0.0
    for k in 1...36 {
        for time in [true, false] {
            let p = time ? TimebombFactory.time(k).pattern : TimebombFactory.volume(k).pattern
            let f = PluginFaceExtras.faceNodes(p, time: time)
            for q in 0..<400 {
                let u = (Double(q) + 0.5) / 400, d = drawn(f, u), y = time ? 1 - d : d
                if abs(y - plays(p, u)) > worst { worst = abs(y - plays(p, u)); worstAt = "\(time ? "TIME" : "VOLUME") \(k) at \(u)" }
            }
            let back = PluginFaceExtras.faceNodes(PluginFaceExtras.pattern(f, time: time), time: time)
            trip = max(trip, zip(f, back).map { abs($0 - $1) }.max() ?? 0)
            ok(f.count == back.count, "TIMEBOMB: factory \(k) node count")
        }
    }
    print(String(format: "TIMEBOMB face vs plug-in: worst %.3f of full height (%@); face → plug-in → face %.1e", worst, worstAt, trip))
    ok(worst < 1e-6, "TIMEBOMB: the face draws the line the plug-in plays (worst \(worst), \(worstAt))")
    ok(trip < 1e-9, "TIMEBOMB: factory patterns come back through the plug-in unchanged (worst \(trip))")
}

print(failed == 0 ? "pluginfaces extras: passed" : "pluginfaces extras: \(failed) failed")
exit(failed == 0 ? 0 : 1)
