// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - What an approved face draws that lives in the song's extras, not in a parameter
//
// FRACTURE's four painted patterns, PULSE's drawn curves and TIMEBOMB's twelve slots of TIME and
// VOLUME lines are saved in the plug-in's `KitExtras` (Engine/Kit/FractureDSP.swift,
// PulseDSP.swift, TimebombDSP.swift). Their approved faces keep the same things in their own
// state (dbface_host.js `EXT`): `read` gives the face what plays, `write` saves what the face drew
// (UI/PluginFaceSources.swift calls it inside the touch, so it is one undo step).
//
// The face's own points are kept beside the plug-in's (`face.*` keys) so a line comes back to the
// face exactly as it was drawn; the plug-in plays its own form of it:
//   FRACTURE  the same three numbers a step (move, chance, ratchet).
//   PULSE     the face's curve as up to 32 points (straight between them).
//   TIMEBOMB  the face's nodes as the plug-in's nodes. TIME's height is upside down between the two
//             (the face draws how far back from the top; the plug-in has "now" at the top) and the
//             bends are matched shape for shape (CURVE, S-CURVE, STAIRS, HOLD).

enum PluginFaceExtras {
    /// What the face of `typeID` draws from the song: nil for a face that has none.
    static func read(_ typeID: String, value: (String) -> Double, extras: KitExtras) -> [String: [Double]]? {
        switch typeID {
        case "danger.fracture":
            var x: [String: [Double]] = [:]
            for q in 0..<4 { x["p\(q)"] = Fracture.numbers(Fracture.steps(extras.numbers[Fracture.patternKey(q)], pattern: q)) }
            return x
        case "danger.pulsecurve":
            var x: [String: [Double]] = [:]
            for lane in 0..<4 {
                if let own = extras.numbers[pulseFaceKey(lane)], own.count >= 8, own.count % 4 == 0 {
                    x["l\(lane)"] = own
                } else if let flat = extras.numbers[Pulse.curveKey(lane)], flat.count >= 8 {
                    let c = Pulse.Curve(flat)
                    x["l\(lane)"] = (0..<c.count).flatMap { [c.x[$0], c.y[$0], 0, 0] }
                }
            }
            return x
        case Timebomb.typeID:
            var x: [String: [Double]] = [:]
            for s in 1...Timebomb.slotCount {
                for time in [true, false] {
                    let factory = Int(value(time ? Timebomb.timeID(s) : Timebomb.volumeID(s)).rounded())
                    let own = extras.numbers[timebombFaceKey(s, time: time)]
                    let key = (time ? "t" : "v") + "\(s - 1)"
                    if factory == 0, let own, own.count >= 8, own.count % 4 == 0 {
                        x[key] = own
                    } else {
                        let p = Timebomb.patterns(slot: s, values: value, extras: extras)
                        x[key] = faceNodes(time ? p.time : p.volume, time: time)
                    }
                }
            }
            return x
        default:
            return nil
        }
    }

    /// A face edit: only the keys the face changed. `index` finds a parameter's place in `values`.
    static func write(_ typeID: String, _ x: [String: [Double]], index: (String) -> Int?,
                      values: inout [Double], extras: inout KitExtras) {
        switch typeID {
        case "danger.fracture":
            for q in 0..<4 {
                guard let a = x["p\(q)"], a.count == Fracture.maxSteps * 3 else { continue }
                extras.numbers[Fracture.patternKey(q)] = Fracture.numbers(Fracture.steps(a, pattern: q))
            }
        case "danger.pulsecurve":
            for lane in 0..<4 {
                guard let nodes = x["l\(lane)"], nodes.count >= 8, nodes.count % 4 == 0,
                      let pts = x["pts\(lane)"], pts.count >= 4, pts.count % 2 == 0 else { continue }
                let pairs = stride(from: 0, to: min(pts.count, 2 * Pulse.maxPoints), by: 2).map { (pts[$0], pts[$0 + 1]) }
                extras.numbers[Pulse.curveKey(lane)] = Pulse.Curve(points: pairs).flat
                extras.numbers[pulseFaceKey(lane)] = nodes
                if let i = index(Pulse.laneShapeIDs[lane]) { values[i] = 0 }
            }
        case Timebomb.typeID:
            for s in 1...Timebomb.slotCount {
                for time in [true, false] {
                    guard let nodes = x[(time ? "t" : "v") + "\(s - 1)"], nodes.count >= 8, nodes.count % 4 == 0 else { continue }
                    extras.numbers[time ? Timebomb.timeKey(s) : Timebomb.volumeKey(s)] = pattern(nodes, time: time).numbers
                    extras.numbers[timebombFaceKey(s, time: time)] = nodes
                    // A drawn line is the slot's own: its factory pattern number goes back to 0.
                    if let i = index(time ? Timebomb.timeID(s) : Timebomb.volumeID(s)) { values[i] = 0 }
                }
            }
        default:
            break
        }
    }

    static func pulseFaceKey(_ lane: Int) -> String { "face." + Pulse.curveKey(lane) }
    static func timebombFaceKey(_ slot: Int, time: Bool) -> String { "face." + (time ? Timebomb.timeKey(slot) : Timebomb.volumeKey(slot)) }

    // MARK: TIMEBOMB's nodes, face ↔ plug-in

    /// The face's nodes ([x, height, bend −1…1, shape] each) as the plug-in plays them.
    static func pattern(_ face: [Double], time: Bool) -> TimebombPattern {
        var nodes: [TimebombNode] = []
        for k in stride(from: 0, to: face.count - 3, by: 4) {
            let shape = TimebombShape(rawValue: Int(face[k + 3].rounded())) ?? .line
            let y = time ? 1 - face[k + 1] : face[k + 1]
            nodes.append(TimebombNode(x: face[k], y: y, shape: shape, amount: amount(shape, bend: face[k + 2])))
        }
        return TimebombPattern(nodes: nodes)
    }

    /// The plug-in's pattern as face nodes.
    /// An S-CURVE the face can't draw (softer than its power 2, the factory's straight ones) shows as
    /// the LINE it plays as.
    static func faceNodes(_ p: TimebombPattern, time: Bool) -> [Double] {
        p.nodes.flatMap { n -> [Double] in
            let shape: TimebombShape = n.shape == .sCurve && abs(n.amount) < 0.1 ? .line : n.shape
            return [n.x, time ? 1 - n.y : n.y, bend(shape, amount: n.amount), Double(shape.rawValue)]
        }
    }

    /// The face bends a CURVE as t^(2^(−3·bend)), an S-CURVE with power 2^(1 + 2·|bend|) on each
    /// half and draws round(5 + 4·bend) STAIRS; the plug-in's amounts for the same shapes
    /// (TimebombPattern.segment): t^(1 + 5a) or 1 − (1 − t)^(1 + 5|a|), power 1 + 5|a|, 2 + 30a steps.
    static func amount(_ shape: TimebombShape, bend c: Double) -> Double {
        let c = min(max(c.isFinite ? c : 0, -1), 1)
        switch shape {
        case .curve:
            let e = pow(2, -3 * c)
            return e >= 1 ? min((e - 1) / 5, 1) : -min((1 / e - 1) / 5, 1)
        case .sCurve:
            return min((pow(2, 1 + 2 * abs(c)) - 1) / 5, 1)
        case .stairs:
            let n = max(2, (5 + c * 4).rounded())
            return min(max((n - 2) / 30, 0), 1)
        case .line, .hold:
            return 0
        }
    }

    static func bend(_ shape: TimebombShape, amount a: Double) -> Double {
        switch shape {
        case .curve:
            let k = 1 + 5 * abs(a)
            return min(max(a >= 0 ? -log2(k) / 3 : log2(k) / 3, -1), 1)
        case .sCurve:
            return min(max((log2(1 + 5 * abs(a)) - 1) / 2, 0), 1)
        case .stairs:
            return min(max((Double(TimebombPattern.stairs(a)) - 5) / 4, -1), 1)
        case .line, .hold:
            return 0
        }
    }
}
