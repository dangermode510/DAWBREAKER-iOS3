// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
let rate = 48_000.0, block = 256
let count = 48_000
func run(_ dsp: KitEffectDSP, _ index: KitIndex, settings: [String: Double] = [:], keyAmplitude: Float?, keySignal: ((Int) -> Float)? = nil) -> Double {
    var values = index.defaults
    for (k,v) in settings { values[index[k]] = v }
    let p = KitEffectProcessor(typeID: "danger.sidechain-test", index: index, dsp: dsp, mailbox: KitMailbox(values: values))
    p.prepare(sampleRate: rate, maximumFrames: block); p.reset()
    let l = UnsafeMutablePointer<Float>.allocate(capacity: block), r = UnsafeMutablePointer<Float>.allocate(capacity: block)
    let kl = UnsafeMutablePointer<Float>.allocate(capacity: block), kr = UnsafeMutablePointer<Float>.allocate(capacity: block)
    defer { l.deallocate(); r.deallocate(); kl.deallocate(); kr.deallocate() }
    var sum = 0.0, nsum = 0
    for off in stride(from: 0, to: count, by: block) {
        let n = min(block, count-off)
        for i in 0..<n {
            l[i] = 0.05*Float(sin(2*Double.pi*1800*Double(i+off)/rate)); r[i] = l[i]
            kl[i] = keySignal?(i+off) ?? ((keyAmplitude ?? 0)*Float(sin(2*Double.pi*110*Double(i+off)/rate))); kr[i] = -kl[i]
        }
        if keyAmplitude != nil || keySignal != nil { p.setSidechain(left: UnsafePointer(kl), right: UnsafePointer(kr), frames: n) }
        p.process(StereoBlock(left: l, right: r, frames: n))
        for i in 0..<n where off+i >= 36_000 { sum += Double(l[i])*Double(l[i]); nsum += 1 }
    }
    return sqrt(sum / Double(nsum))
}
let mangle: [String: Double] = ["mangle.cutoff":300, "mangle.envamt":100, "mangle.reso":0, "mangle.amount":0, "mangle.squash":0, "mangle.mix":100]
let a = run(MangleDSP(), Mangle.ix, settings: mangle, keyAmplitude: 0)
let b = run(MangleDSP(), Mangle.ix, settings: mangle, keyAmplitude: 0.8)
print("MANGLE actual KitEffectProcessor low/high key RMS: \(a) / \(b)")
let unkeyed = KitEffectProcessor(typeID: "danger.quadpress", index: QuadPress.ix, dsp: QuadPressDSP(), mailbox: KitMailbox(values: QuadPress.ix.defaults))
print("QUADPRESS incorrectly advertises a key? \(unkeyed.acceptsSidechain)")
var ok = a.isFinite && b.isFinite && a > 0 && b > 2*a && !unkeyed.acceptsSidechain
let comps: [(String, () -> KitEffectDSP, KitIndex, [String:Double])] = [
    ("OPTO", { CompOptoDSP() }, CompOpto.ix, ["opto.peak": 80]),
    ("FET", { CompFetDSP() }, CompFet.ix, [:]),
    ("VCA", { CompVcaDSP() }, CompVca.ix, ["vca.sc":1]),
    ("BUS COMP", { CompBusDSP() }, CompBus.ix, ["buscomp.threshold": -15]),
    ("RED COMP", { CompRedDSP() }, CompRed.ix, ["redcomp.threshold": -18]),
    ("OPTICAL", { OpticalDSP() }, Optical.ix, ["optical.threshold": -18])
]
for (name, make, index, set) in comps {
    let off = run(make(), index, settings: set, keyAmplitude: 0)
    let on = run(make(), index, settings: set, keyAmplitude: 0.8)
    let passes = off > 0 && off.isFinite && on.isFinite && on < off * 0.85
    print("\(name) external detector quiet/keyed RMS \(off) / \(on): \(passes ? "PASS" : "FAIL")")
    ok = ok && passes
}
let detGate: [String: Double] = ["det.filter.on":0, "det.drive.on":0, "det.pan.on":0, "det.gate.on":1, "det.gate.length":2, "det.gate.rate":2, "det.gate.glide":0, "det.gate.s1":100, "det.gate.s2":0]
let detNoHits = run(DetonatorDSP(), Detonator.ix, settings: detGate, keyAmplitude: 0)
let detHits = run(DetonatorDSP(), Detonator.ix, settings: detGate, keyAmplitude: nil, keySignal: { i in i >= 36_000 && (i - 36_000) % 3000 < 20 ? 0.8 : 0 })
print("DETONATOR external triggers preserve gate 1 through retrigger: \(detNoHits) / \(detHits)")
ok = ok && detNoHits > 0 && detHits > 1.25 * detNoHits
// Both real KitEffectProcessor routes exercise the same source contract as the
// module receivers. Wet-only tests avoid dry mixing hiding a failed detector.
for (name,ix,make) in [("halo",Halo.ix,{ HaloDSP() as KitEffectDSP }), ("al",Afterlife.ix,{ AfterlifeDSP() as KitEffectDSP })] {
    let params = [name + ".duck":24.0,name + ".duckThreshold":-36,name + ".duckRelease":100,name + ".mix":100]
    let p = KitEffectProcessor(typeID:"danger.sidechain-test", index:ix, dsp:make(), mailbox:KitMailbox(values:ix.defaults))
    let q = run(make(),ix,settings:params,keyAmplitude:0)
    let louder = run(make(),ix,settings:params,keyAmplitude:0.8)
    let neutral = run(make(),ix,settings:params.merging([name+".duck":0]) { _,v in v },keyAmplitude:nil)
    let dry = params.merging([name+".mix":0]) { _,v in v }
    let dry0 = run(make(),ix,settings:dry,keyAmplitude:0)
    let dry1 = run(make(),ix,settings:dry,keyAmplitude:0.8)
    let pass = p.acceptsSidechain && q > 0 && abs(neutral-q) < 1e-8 &&
        louder.isFinite && louder < q * 0.1 && dry0 == dry1
    print("\(name) real host keyed wet ratio \(louder/max(1e-12,q)); dry equality \(dry0==dry1): \(pass ? "PASS" : "FAIL")")
    ok = ok && pass
}
exit(ok ? 0 : 1)
