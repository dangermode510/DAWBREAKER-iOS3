// R STOCK POINTER: MS26's and BreaKing's own pointer rules (Stock/MS26/MSPointerRule.swift,
// Stock/BreakBoss/BBPointerRule.swift) on their real faceplate layouts.
import Foundation

var passed = 0, failed: [String] = []
func check(_ ok: Bool, _ msg: @autoclosure () -> String) { if ok { passed += 1 } else { failed.append(msg()) } }
let args = CommandLine.arguments
func json(_ path: String) -> Any { try! JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: path))) }
func d(_ v: Any?) -> Double { (v as? NSNumber)?.doubleValue ?? 0 }

// MARK: MS26
let switchIDs: Set<String> = ["oscAPWMSrc", "oscBPWMSrc", "lfoShape", "lfoRetrig", "lfoSync", "followGateSwitch"]
let ms = json(args[1]) as! [String: Any]
let rawKnobs = (ms["knobs"] as! [[String: Any]]).filter { d($0["x"]) >= 0 }
let knobs = rawKnobs.filter { !switchIDs.contains($0["id"] as! String) }.map { MS26PointerRule.Knob(x: d($0["x"]), y: d($0["y"]), radius: d($0["radius"])) }
let switches = rawKnobs.filter { switchIDs.contains($0["id"] as! String) }.map { MS26PointerRule.Switch(id: $0["id"] as! String, x: d($0["x"]), y: d($0["y"])) }
let jacks = (ms["jacks"] as! [[String: Any]]).filter { d($0["x"]) >= 0 }.map { MS26PointerRule.Jack(x: d($0["x"]), y: d($0["y"])) }
let router = CGRect(x: 376, y: 442, width: 1160, height: 188)
check(knobs.count > 20 && switches.count == switchIDs.count && jacks.count > 10, "MS26 layout read (\(knobs.count) knobs, \(switches.count) switches, \(jacks.count) jacks)")
func ms26(_ x: Double, _ y: Double, routerOnly: Bool = false, cord: Bool = false) -> MS26PointerShape? {
    MS26PointerRule.shape(at: CGPoint(x: x, y: y), knobs: knobs, switches: switches, jacks: jacks, routerArea: router,
                          routerOnly: routerOnly) { _ in cord }
}
for j in jacks {
    check(ms26(j.x, j.y) == .jack, "MS26 jack at \(j.x),\(j.y) shows the plug")
    check(ms26(j.x + 23, j.y) == .jack, "MS26 jack grip reaches 7 pt past the socket")
    check(ms26(j.x, j.y, routerOnly: true) == .jack, "MS26 jacks answer in the expanded router too")
}
var coveredKnobs = 0
for k in knobs where !router.contains(CGPoint(x: k.x, y: k.y)) {
    let s = ms26(k.x, k.y)
    if s == .knob { passed += 1 } else { coveredKnobs += 1 }
    check(ms26(k.x, k.y, routerOnly: true) == nil, "MS26 expanded router: no knob at \(k.x),\(k.y)")
}
check(coveredKnobs == 0, "every MS26 knob shows the rotary pointer at its centre (\(coveredKnobs) covered)")
for s in switches {
    check(ms26(s.x, s.y) == .toggle, "MS26 switch \(s.id) shows the lever")
    let g = MS26PointerRule.switchGrip(id: s.id)
    check(ms26(s.x + Double(g.width) / 2 - 0.5, s.y) == .toggle && ms26(s.x, s.y + Double(g.height) / 2 - 0.5) != nil,
          "MS26 switch \(s.id): its whole touch frame answers")
}
check(MS26PointerRule.switchGrip(id: "lfoSync").width > MS26PointerRule.switchGrip(id: "lfoSync").height, "the lying switch's frame lies too")
check(MS26PointerRule.switchGrip(id: "lfoRetrig") == CGSize(width: 47, height: 57), "a standing switch: slot 23 × 41 plus 24 × 16")
check(MS26PointerRule.knobGrip(radius: 10) == 29 && MS26PointerRule.knobGrip(radius: 40) == 43, "knob grip: max(58, 2.15 r) across")
// The router: a cord under the pointer = the hand; bare router = nothing (the knob below never takes it).
let inRouter = (x: 900.0, y: 600.0)
if !jacks.contains(where: { hypot($0.x - inRouter.x, $0.y - inRouter.y) <= MS26PointerRule.jackGrip }) {
    check(ms26(inRouter.x, inRouter.y, cord: true) == .cord, "MS26 cord in the router shows the hand")
    check(ms26(inRouter.x, inRouter.y, cord: false) == nil, "MS26 bare router shows nothing")
}
check(ms26(-500, -500) == nil, "MS26 off the panel: nothing")

// MARK: BreaKing
let bb = json(args[2]) as! [String: Any]
let order = ["pitch", "tune", "bounce", "velocity", "filter", "clipDrive", "output", "boost", "punch", "analogEQ", "grit", "shine", "tighten", "noise"]
for (face, any) in bb {
    let L = any as! [String: Any]
    let ks = L["knobs"] as! [String: [String: Any]]
    let bk = order.compactMap { ks[$0] }.map { BBPointerRule.Knob(x: d($0["x"]), y: d($0["y"]), r: d($0["r"])) }
    let pads = (L["pads"] as! [[Any]]).map { $0.map { d($0) } }
    let bpm = (L["bpmBox"] as! [Any]).map { d($0) }
    func at(_ x: Double, _ y: Double) -> BBPointerShape? { BBPointerRule.shape(at: CGPoint(x: x, y: y), pads: pads, bpmBox: bpm, knobs: bk) }
    check(bk.count == 14 && pads.count == 12, "\(face): 14 knobs and 12 pads")
    for p in pads {
        check(at((p[0] + p[2]) / 2, (p[1] + p[3]) / 2) == .pad, "\(face): pad centre shows the tap")
        check(at(p[0] + 0.5, p[1] + 0.5) == .pad && at(p[2] - 0.5, p[3] - 0.5) == .pad, "\(face): pad corners show the tap")
    }
    for k in bk {
        check(at(k.x, k.y) == .knob, "\(face): knob at \(k.x),\(k.y) shows the rotary pointer")
        check(at(k.x + k.r * 1.55, k.y) == .knob, "\(face): the knob's grip reaches 1.6 r")
    }
    check(at((bpm[0] + bpm[2]) / 2, (bpm[1] + bpm[3]) / 2) == .tempo, "\(face): BPM window shows up / down")
    check(at(-10, -10) == nil, "\(face): off the face: nothing")
}

// MARK: Cost: one hover step (main thread, per pointer move; never the audio thread)
let t0 = DispatchTime.now().uptimeNanoseconds
var hits = 0
for i in 0..<100_000 {
    let x = Double(i % 1600), y = Double((i * 7) % 800)
    if ms26(x, y) != nil { hits += 1 }
}
let us = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e3 / 100_000
print(String(format: "stockpointer CPU: one MS26 hover step: %.3f µs [%d]", us, hits))
check(us < 20, "an MS26 hover step costs under 20 µs (\(us))")

print("stockpointer: \(passed) passed, \(failed.count) failed")
for f in failed.prefix(40) { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }
