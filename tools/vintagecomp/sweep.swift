// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// Every control of the five compressors, swept across its whole travel on a program signal (a
// low and a mid tone, the level jumping between quiet and loud every 120 ms): each step of each
// knob must change the sound or the meter (no dead values), and no control may leave another one
// doing nothing, except the hardware's own in / out switches, which take the unit out of circuit.

struct SweepUnit {
    let name: String
    let params: [KitParam]
    let make: () -> KitEffectDSP
    /// Settings that put the unit to work on the program (it is compressing).
    let working: [String: Double]
    /// Controls that take the whole unit out of circuit at these values (POWER, IN, MIX fully
    /// dry): the other controls then rightly do nothing to the sound.
    let outOfCircuit: [String: Double]
    /// A section's own switch, or a setting that sends the compressor nothing to work on, and the
    /// controls that then have nothing to do (a section's knobs with its switch out; attack and
    /// release with no signal over the threshold). Listed with the reason; nothing else may go silent.
    var allowed: [(String, Double, Set<String>, String)] = []
    /// Extra settings while one control is swept on its own (AUTO FADE in for its RATE).
    var sweepWith: [String: [String: Double]] = [:]
    /// A side-chain key patched in (VCA's PULL/SC listens to it).
    var keyed = false
}

/// The key a side chain hears in the sweep: a 200 Hz tone, loud while the program is quiet.
let sweepKey: [Float] = program.indices.map { i in
    let t = Double(i) / rate
    let loud = (Int(t / 0.12) % 2) == 0
    return Float(pow(10, (loud ? -6.0 : -40.0) / 20) * 2.0.squareRoot() * sin(2 * .pi * 200 * t))
}

let program: [Float] = {
    let n = Int(1.6 * rate)
    return (0..<n).map { i in
        let t = Double(i) / rate
        let loud = (Int(t / 0.12) % 2) == 1
        let a = pow(10, (loud ? -1.0 : -30.0) / 20) * 2.0.squareRoot() / 2
        return Float(a * (sin(2 * .pi * 80 * t) + sin(2 * .pi * 1000 * t)))
    }
}()

/// What the unit did: output level per 10 ms and every meter, read after each block.
func fingerprint(_ u: SweepUnit, _ values: [String: Double]) -> [Double] {
    let rig = Rig(u.make(), u.params)
    for (k, v) in values { rig.set(k, v) }
    var l = program, r = program
    var meters: [Double] = []
    if u.keyed, let side = rig.dsp as? KitSidechainDSP {
        rig.values.withUnsafeBufferPointer { vp in
            let v = KitValues(base: vp.baseAddress!)
            sweepKey.withUnsafeBufferPointer { kp in
                l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
                    var i = 0
                    while i < lp.count {
                        let m = min(480, lp.count - i)
                        side.setSidechain(left: kp.baseAddress! + i, right: kp.baseAddress! + i, frames: m)
                        rig.dsp.process(StereoBlock(left: lp.baseAddress! + i, right: rp.baseAddress! + i, frames: m), v)
                        rig.dsp.meter(rig.meters)
                        for s in 0..<8 { meters.append(Double(rig.meters[s])) }
                        i += m
                    }
                } }
            }
        }
    } else {
        rig.run(&l, &r, block: 480) { _ in for s in 0..<8 { meters.append(Double(rig.meters[s])) } }
    }
    var out: [Double] = []
    var i = 0
    while i + 480 <= l.count { out.append(rmsDB(l[i..<(i + 480)])); i += 480 }
    return out + meters.map { $0 * 1000 }   // meters scaled so 0.001 of a reading counts like 1 dB/1000
}

func differs(_ a: [Double], _ b: [Double]) -> Bool {
    zip(a, b).contains { abs($0 - $1) > 0.005 }
}

/// The values a control is swept through: 41 points along a knob's travel (its own taper), every
/// step of a switch.
func travel(_ p: KitParam) -> [Double] {
    let s = p.spec
    // FET ATTACK: OFF is a detent at the end, then 1 … 7 (the face snaps between OFF and 1).
    if s.id.rawValue == "fet.attack" { return [0] + (0...36).map { 1 + 6 * Double($0) / 36 } }
    if s.unit == .steps || s.stepNames.count > 0 { return (0..<max(s.stepNames.count, 2)).map(Double.init) }
    return (0...40).map { s.denormalized(Double($0) / 40) }
}

func sweepAudit(_ units: [SweepUnit]) {
    print("Every control swept across its travel (no dead values, no control silencing another):")
    for u in units {
        var base: [String: Double] = [:]
        for p in u.params { base[p.spec.id.rawValue] = p.spec.defaultValue }
        for (k, v) in u.working { base[k] = v }
        // 1. Each control alone: every step changes the sound or the meter.
        var dead: [String] = []
        for p in u.params {
            let id = p.spec.id.rawValue
            let pts = travel(p)
            var prev: [Double]? = nil
            var flat: [String] = []
            for v in pts {
                var vals = base; vals[id] = v
                for (k, w) in u.sweepWith[id] ?? [:] { vals[k] = w }
                let f = fingerprint(u, vals)
                if let prev, !differs(prev, f) { flat.append(ParameterDisplay.text(p.spec, v, context: nil) ?? p.spec.formatted(v, context: nil)) }
                prev = f
            }
            if !flat.isEmpty { dead.append("\(p.spec.label) no change at \(flat.joined(separator: ", "))") }
        }
        line(dead.isEmpty, "\(u.name): every step of all \(u.params.count) controls changes the sound or its meter" + (dead.isEmpty ? "" : ": " + dead.joined(separator: "; ")))
        // 2. Every control at each end of every other control: it still does something.
        var silenced: [String] = []
        var pairs = 0
        for a in u.params {
            let aid = a.spec.id.rawValue
            let ends = travel(a)
            for av in [ends.first!, ends.last!] {
                if let off = u.outOfCircuit[aid], off == av { continue }
                for b in u.params where b.spec.id != a.spec.id {
                    let bid = b.spec.id.rawValue
                    let bp = travel(b)
                    let picks = bp.count <= 6 ? bp : stride(from: 0, to: bp.count, by: bp.count / 6).map { bp[$0] } + [bp.last!]
                    var vals = base
                    for (k, w) in u.sweepWith[bid] ?? [:] { vals[k] = w }
                    vals[aid] = av
                    var fs: [[Double]] = []
                    for v in picks { vals[bid] = v; fs.append(fingerprint(u, vals)) }
                    pairs += 1
                    if !zip(fs, fs.dropFirst()).contains(where: { differs($0, $1) }),
                       !u.allowed.contains(where: { $0.0 == aid && $0.1 == av && $0.2.contains(bid) }) {
                        silenced.append("\(a.spec.label) at \(ParameterDisplay.text(a.spec, av, context: nil) ?? a.spec.formatted(av, context: nil)) silences \(b.spec.label)")
                    }
                }
            }
        }
        line(silenced.isEmpty, "\(u.name): \(pairs) control pairs, none silences another" + (silenced.isEmpty ? "" : ": " + silenced.joined(separator: "; ")))
        for a in u.allowed { print("        by design: \(a.3)") }
    }
}
