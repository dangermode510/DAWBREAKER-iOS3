// Insta-Master chain audit (tools/instamaster/check.sh).
import Foundation

var failures: [String] = []
func check(_ ok: Bool, _ what: String) {
    print((ok ? "  ok   " : "  FAIL ") + what)
    if !ok { failures.append(what) }
}

let rate = 48_000.0

/// A made-up mix, 40 s: a quiet four-on-the-floor kick, a wide detuned bass, a muddy pad
/// (400 Hz heavy), a hat, and a ringing tone at 3.1 kHz. About −26 LUFS.
func makeMix(seconds: Double = 40) -> (l: UnsafeMutablePointer<Float>, r: UnsafeMutablePointer<Float>, n: Int) {
    let n = Int(seconds * rate)
    let l = UnsafeMutablePointer<Float>.allocate(capacity: n), r = UnsafeMutablePointer<Float>.allocate(capacity: n)
    var seed: UInt32 = 1
    func noise() -> Float { seed = seed &* 1_664_525 &+ 1_013_904_223; return Float(Int32(bitPattern: seed)) / Float(Int32.max) }
    var lp1: Float = 0, lp2: Float = 0, hp: Float = 0, prev: Float = 0
    let beat = Int(rate * 0.5)
    for i in 0..<n {
        let t = Double(i) / rate
        let inBeat = i % beat, tb = Double(inBeat) / rate
        // Kick: falling sine.
        let kick = Float(sin(2 * .pi * (50 + 90 * exp(-tb * 30)) * tb) * exp(-tb * 6)) * 0.35
        // Bass: two detuned saws-ish sines, one per side (wide).
        let bassL = Float(sin(2 * .pi * 55 * t) + 0.3 * sin(2 * .pi * 110 * t)) * 0.10
        let bassR = Float(sin(2 * .pi * 55.7 * t + 1.1) + 0.3 * sin(2 * .pi * 111 * t)) * 0.10
        // Mud: noise low-passed twice around 450 Hz.
        let x = noise()
        lp1 += 0.06 * (x - lp1); lp2 += 0.06 * (lp1 - lp2)
        let mud = lp2 * 0.55
        // Hat: high-passed noise bursts on the off beat.
        hp = 0.85 * (hp + x - prev); prev = x
        let hatEnv = Float(exp(-Double((i + beat / 2) % beat) / rate * 40))
        let hat = hp * hatEnv * 0.06
        // Ring.
        let ring = Float(sin(2 * .pi * 3100 * t)) * 0.025
        let swell = Float(0.6 + 0.4 * sin(2 * .pi * t / 16))      // some movement in level
        l[i] = (kick + bassL + mud + hat + ring) * swell * 0.5
        r[i] = (kick + bassR + mud * 0.9 + hat + ring) * swell * 0.5
    }
    return (l, r, n)
}

let finisherDefaults = KitIndex(Finisher.params).defaults

print("Insta-Master chain")
for character in 0..<Finisher.characters.count {
    let mix = makeMix()
    defer { mix.l.deallocate(); mix.r.deallocate() }
    var fv = finisherDefaults
    fv[Finisher.character] = Double(character)
    var reported: [String] = []
    let started = Date()
    let result = InstaMasterChain.master(left: mix.l, right: mix.r, frames: mix.n, sampleRate: rate, finisherValues: fv,
                                         progress: { reported.append($0.typeID) })
    let took = Date().timeIntervalSince(started)
    guard let result else { check(false, "\(Finisher.characters[character]): mastered"); continue }
    print("\n  \(Finisher.characters[character]) · heard \(String(format: "%.1f", result.heardLUFS)) LUFS · \(String(format: "%.1f", took)) s for \(mix.n / Int(rate)) s of song")
    for s in result.stages {
        print("    \(s.name) — \(s.note)")
        print("      " + s.moves.map { "\($0.label) \($0.text)" }.joined(separator: " · "))
    }
    let v = result.verdict
    print(String(format: "    verdict: %.2f LUFS (aim %.0f) · TP %.2f dBTP (ceiling %.1f) · LRA %.1f LU", v.lufs, v.aim, v.truePeak, v.ceiling, v.range))
    check(reported == InstaMasterChain.order, "\(Finisher.characters[character]): all seven stages, in chain order")
    check(result.stages.allSatisfy { !$0.moves.isEmpty && !$0.note.isEmpty }, "\(Finisher.characters[character]): every stage shows its moves and a line")
    check(v.loudnessOK, "\(Finisher.characters[character]): lands within 1 LU of the target")
    check(v.peakOK, "\(Finisher.characters[character]): true peak under the ceiling")
    check(v.truePeak <= -1 + 0.05, "\(Finisher.characters[character]): true peak at most −1 dBTP (streaming)")
    check(took < 40, "\(Finisher.characters[character]): the chain takes under a second per second of song")
    let console = result.stages[0].values
    // WARM keeps its low mids (its balance leans fuller there); the others cut the mud.
    if character != 1 { check((console["cee.lmf"] ?? 0) < 0, "\(Finisher.characters[character]): CONSOLE E cuts the mud") }
    check(abs((console["cee.line"] ?? 0) - (-18 - result.heardLUFS)) <= 0.5, "\(Finisher.characters[character]): CONSOLE E stages the input to −18 LUFS")
    check((result.finisherValues[FinisherSuite.imgBand(0) + 2]) < 100, "\(Finisher.characters[character]): FINISHER narrows the wide bass")
}

// A stage's latency must not move the song (DEFUSE and SCORCH report latency): the lag where
// output and input line up best must be 0.
do {
    let n = 48_000
    let l = UnsafeMutablePointer<Float>.allocate(capacity: n), r = UnsafeMutablePointer<Float>.allocate(capacity: n)
    let x = UnsafeMutablePointer<Float>.allocate(capacity: n)
    defer { l.deallocate(); r.deallocate(); x.deallocate() }
    var seed: UInt32 = 7
    for i in 0..<n { seed = seed &* 1_664_525 &+ 1_013_904_223; x[i] = Float(Int32(bitPattern: seed)) / Float(Int32.max) * 0.1 }
    for id in [InstaMasterChain.consoleE, InstaMasterChain.defuse, InstaMasterChain.busComp, InstaMasterChain.tubeEQ, InstaMasterChain.scorch, InstaMasterChain.finisher] {
        l.update(from: x, count: n); r.update(from: x, count: n)
        // SCORCH dry (MIX 0): its wet bands are minimum-phase crossovers, which smear rather than
        // delay; the dry path is held back by exactly the latency it reports.
        let set: [String: Double] = id == InstaMasterChain.scorch ? ["scorch.mix": 0] : [:]
        InstaMasterChain.run(id, InstaMasterChain.values(id, set), left: l, right: r, frames: n, sampleRate: rate)
        var bestLag = 0, best = -Double.infinity
        for lag in -80...80 {
            var c = 0.0
            for i in 10_000..<40_000 { c += Double(l[i]) * Double(x[i - lag]) }
            if c > best { best = c; bestLag = lag }
        }
        check(bestLag == 0, "\(id): latency taken back out (lines up at lag \(bestLag))")
    }
}

// The tube EQ's boosts are measured, not guessed: the knob found lands near the asked boost.
do {
    for (hz, want, make) in [(60.0, 2.0, { (k: Double) -> [String: Double] in ["vtube.lowfreq": 2, "vtube.lowboost": k] }),
                             (10_000.0, 2.0, { (k: Double) -> [String: Double] in ["vtube.highfreq": 4, "vtube.highboost": k, "vtube.bandwidth": 5] })] {
        let got = InstaMasterChain.tubeKnob(for: want, hz: hz, sampleRate: rate, make)
        print(String(format: "  tube EQ at %.0f Hz: %.1f dB asked → knob %.1f gives %+.2f dB", hz, want, got.knob, got.db))
        check(abs(got.db - want) < 1, "tube EQ boost at \(Int(hz)) Hz within 1 dB of what was asked")
    }
}

// SCORCH as the chain sets it keeps the tone: quiet sines at the crossovers and between come out
// within 1 dB of what went in (no dips where its bands meet).
do {
    let n = 48_000
    let l = UnsafeMutablePointer<Float>.allocate(capacity: n), r = UnsafeMutablePointer<Float>.allocate(capacity: n)
    defer { l.deallocate(); r.deallocate() }
    let fake = makeMix(seconds: 10)
    let set = InstaMasterChain.scorchStage(Finisher.hear(left: fake.l, right: fake.r, frames: fake.n, sampleRate: rate), character: 1).values
    fake.l.deallocate(); fake.r.deallocate()
    var worst = 0.0
    for hz in [60.0, 120, 400, 1000, 3000, 6000, 10_000] {
        for i in 0..<n { let x = Float(sin(2 * .pi * hz * Double(i) / rate)) * 0.003; l[i] = x; r[i] = x }
        InstaMasterChain.run(InstaMasterChain.scorch, InstaMasterChain.values(InstaMasterChain.scorch, set), left: l, right: r, frames: n, sampleRate: rate)
        var e = 0.0
        for i in (n / 2)..<n { e += Double(l[i]) * Double(l[i]) }
        let db = 10 * log10(e / Double(n / 2) / (0.003 * 0.003 / 2))
        worst = max(worst, abs(db))
    }
    print(String(format: "  SCORCH (WARM, as set): widest tone change on quiet sines %.2f dB", worst))
    check(worst < 1, "SCORCH as the chain sets it keeps the tone flat within 1 dB")
}

// Silence is refused.
do {
    let n = 480_000
    let l = UnsafeMutablePointer<Float>.allocate(capacity: n), r = UnsafeMutablePointer<Float>.allocate(capacity: n)
    defer { l.deallocate(); r.deallocate() }
    l.initialize(repeating: 0, count: n); r.initialize(repeating: 0, count: n)
    check(InstaMasterChain.master(left: l, right: r, frames: n, sampleRate: rate, finisherValues: finisherDefaults) == nil,
          "a silent song is refused")
}

print(failures.isEmpty ? "\nINSTA-MASTER CHAIN: all checks passed" : "\nINSTA-MASTER CHAIN: \(failures.count) FAILED")
exit(failures.isEmpty ? 0 : 1)
