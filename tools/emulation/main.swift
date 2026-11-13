import Foundation
// R EMULATION: measures every 500-series module against its circuit class (tools/emulation/
// targets.swift) and prints the tables docs/EMULATION_AUDIT.md is written from.

let only = ProcessInfo.processInfo.environment["EM_ONLY"]
var failed: [String] = []
var ranking: [(name: String, score: Double, off: [String])] = []

func fmt(_ v: Double) -> String {
    if v.isNaN { return "none" }
    if abs(v) >= 99 { return String(format: "%.0f", v) }
    if abs(v) >= 10 { return String(format: "%.1f", v) }
    return String(format: "%.2f", v)
}

/// How far outside its window a value sits, in window widths (0 inside).
func distance(_ v: Double, _ c: Check) -> Double {
    if v.isNaN { return 4 }
    if v >= c.lo && v <= c.hi { return 0 }
    let width = max(c.hi - c.lo, abs((c.lo + c.hi) / 2) * 0.2, 0.5)
    return v < c.lo ? (c.lo - v) / width : (v - c.hi) / width
}

let t0 = Date()
var measured = Set<String>()
for a in Targets.audits where only == nil || only == a.typeID {
    let d = D(a.typeID)
    measured.insert(a.typeID)
    print("\n### \(d.displayName) — \(a.circuit)\n")
    print("| Parameter | Expected | Measured | Verdict |")
    print("|---|---|---|---|")
    var score = 0.0
    var offs: [String] = []
    for c in a.checks {
        let v = c.measure()
        let dist = distance(v, c)
        let verdict = dist == 0 ? "MATCH" : (dist <= 0.5 ? "CLOSE" : "OFF")
        score += min(dist, 4)
        if dist > 0 { offs.append(c.name) }
        if dist > 0.5 && !c.known { failed.append("\(d.displayName): \(c.name) = \(fmt(v)) \(c.unit) (wants \(c.expected))") }
        print("| \(c.name) | \(c.expected) | \(fmt(v)) \(c.unit) | \(verdict)\(c.known && dist > 0 ? " (follow-up)" : "") |")
    }
    ranking.append((d.displayName, score, offs))
}

// Modules with no analog counterpart: sanity only (finite, silent in → silent out, no DC).
if only == nil {
    print("\n### Digital by design (no analog target): sanity\n")
    print("| Module | Noise floor | DC | Finite |")
    print("|---|---|---|---|")
    let modulators: Set<String> = ["danger.ammod", "danger.fmmod"]
    let noisy: Set<String> = ["danger.test", "danger.lofi", "danger.phonograph", "danger.digitaldist"]
    for d in EffectCatalog.all where !measured.contains(d.typeID) {
        let n = noisy.contains(d.typeID) ? Double.nan : M.noise(d, [:])
        // Ring and frequency modulators turn a steady tone into a spread of partials whose
        // one-second mean is not a DC reading: they are left out of the DC check.
        let dc = modulators.contains(d.typeID) ? -240 : M.dc(d, [:])
        let y = M.run(d, [:], M.sine(440, -12, 1))
        let finite = !y.l.contains { !$0.isFinite } && !y.r.contains { !$0.isFinite }
        print("| \(d.displayName) | \(noisy.contains(d.typeID) ? "has a noise control" : fmt(n) + " dBFS") | \(fmt(dc)) dBFS | \(finite ? "yes" : "NO") |")
        if !finite { failed.append("\(d.displayName): NaN / inf") }
        if !noisy.contains(d.typeID) && n > -90 && d.category != .reverb && d.category != .delay { failed.append("\(d.displayName): noise floor \(fmt(n)) dBFS") }
        if dc > -60 { failed.append("\(d.displayName): DC \(fmt(dc)) dBFS") }
    }
}

print("\n### Furthest from the circuit class (score = window widths outside, summed)\n")
for (i, r) in ranking.sorted(by: { $0.score > $1.score }).enumerated() where r.score > 0 {
    print("\(i + 1). \(r.name) — \(fmt(r.score)): \(r.off.joined(separator: "; "))")
}
print(String(format: "\nemulation: %d modules measured, %d failed (%.0f s)", measured.count, failed.count, Date().timeIntervalSince(t0)))
for f in failed { print("  FAIL " + f) }
exit(failed.isEmpty ? 0 : 1)
