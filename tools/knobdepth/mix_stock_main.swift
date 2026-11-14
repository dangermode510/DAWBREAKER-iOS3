import Foundation
// The stock plug-ins' mix knobs (TAPGRID, HALO, QUADPRESS, MANGLE, DOWNSHIFT): each written the way the host writes it
// (StockStateWriter) and rendered by the plug-in DSP check's rigs, swept by MixSweep. A knob that
// leaves the sound unchanged with the rig's settings is swept with one other control at an end.
let only = ProcessInfo.processInfo.environment["KD_ONLY"]
AudioRandom.fixedSeed = 0x5EED_DA7A
let mixWords = ["MIX", "BLEND", "WET", "DRY"]
/// Instruments' MIX-named controls balance two sources (VOLT's OSC MIX, VECTOR's FILTER BLEND), not
/// dry against wet. PITCHLINE's MIX scales its pitch move on one voice (no dry blend): it is swept
/// by tools/pitchline/check.sh (the pull at every step, no two-voice beating).
let notDryWet: Set<String> = ["volt.mix", "vector.blend", "pitchline.mix"]
var failed: [String] = []
var swept = 0
for rig in PluginDSPSelfTest.rigs where only == nil || rig.name == only {
    let frames = Int(rig.seconds * KD.rate)
    MixSweep.skip = min(Int(0.5 * KD.rate), frames / 4)
    for s in rig.params where s.stepNames.isEmpty && !notDryWet.contains(s.id.rawValue) && mixWords.contains(where: { s.label.uppercased().contains($0) }) {
        func write(_ values: [ParameterID: Double]) -> Data? {
            var st = rig.base
            for (k, v) in values { st = StockStateWriter.write(typeID: rig.typeID, k, v, into: st) ?? st }
            return st
        }
        func render(_ extra: [ParameterID: Double], _ x: Double) -> ([Float], [Float]) {
            var v = extra
            v[s.id] = s.minimum + x * (s.maximum - s.minimum)
            let out = rig.render(write(v), nil)
            return (stride(from: 0, to: out.count, by: 2).map { out[$0] }, stride(from: 1, to: out.count, by: 2).map { out[$0] })
        }
        var r = MixSweep.run { render([:], $0) }
        var ctx = ""
        if r.silent {
            for (label, extra) in KD.contexts(rig.params, except: s.id, wet: [:]) {
                let alt = MixSweep.run { render(extra, $0) }
                if alt.swingDB > r.swingDB { r = alt; ctx = " (with \(label))" }
                if !r.silent && r.swingDB > -30 { break }
            }
        }
        let name = "\(rig.name) \(s.label) [\(s.id.rawValue)]"
        swept += 1
        if r.silent { print("  n/a  \(name): passes the sound unchanged at every setting tried"); continue }
        print("  \(r.problems.isEmpty ? "ok  " : "FAIL") \(name)\(ctx)  \(r.line)")
        for p in r.problems { print("         \(p)") }
        if !r.problems.isEmpty { failed.append(name) }
    }
}
print("R MIX KNOBS (stock plug-ins): \(swept) swept, \(failed.isEmpty ? "pass" : "FAIL: " + failed.joined(separator: ", "))")
if !failed.isEmpty { exit(1) }
