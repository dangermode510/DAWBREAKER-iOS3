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
/// Other songs: `dull` (everything through a 2.5 kHz low-pass: no top), `swing` (quiet verses
/// and loud choruses, 8 s each: a wide loudness range), `squashed` (no ring, hard clipped and
/// levelled to about −18 LUFS: dense, nothing to tame).
/// `bright` (a loud hat and shaker: a full top, and a steady level).
struct Song { var dull = false, swing = false, squashed = false, bright = false, name = "the muddy mix" }
func makeMix(seconds: Double = 40, _ song: Song = Song()) -> (l: UnsafeMutablePointer<Float>, r: UnsafeMutablePointer<Float>, n: Int) {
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
        let hat = hp * hatEnv * (song.bright ? 0.5 : 0.06) + (song.bright ? hp * 0.05 : 0)
        // Ring.
        let ring = song.squashed ? 0 : Float(sin(2 * .pi * 3100 * t)) * 0.025
        var swell = Float(0.6 + 0.4 * sin(2 * .pi * t / 16))      // some movement in level
        if song.swing { swell = Int(t / 8) % 2 == 0 ? 0.12 : 1 }
        if song.squashed || song.bright { swell = 1 }
        l[i] = (kick + bassL + mud + hat + ring) * swell * 0.5
        r[i] = (kick + bassR + mud * 0.9 + hat + ring) * swell * 0.5
    }
    if song.dull {
        // Four poles at 2.5 kHz.
        let a = Float(1 - exp(-2 * Double.pi * 2500 / rate))
        for p in [l, r] {
            var s = [Float](repeating: 0, count: 4)
            for i in 0..<n {
                s[0] += a * (p[i] - s[0]); s[1] += a * (s[0] - s[1]); s[2] += a * (s[1] - s[2]); s[3] += a * (s[2] - s[3])
                p[i] = s[3]
            }
        }
    }
    if song.squashed {
        for p in [l, r] { for i in 0..<n { p[i] = tanhf(p[i] * 9) * 0.22 } }
    }
    return (l, r, n)
}

let finisherDefaults = KitIndex(Finisher.params).defaults

print("Insta-Master chain")
var shown: InstaMasterChain.Result?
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
    check(reported == result.stages.map(\.typeID) && reported.allSatisfy(InstaMasterChain.order.contains)
          && reported == InstaMasterChain.order.filter(reported.contains),
          "\(Finisher.characters[character]): every plug-in used reported as decided, in chain order")
    check(Set(reported).isDisjoint(with: result.passed.map(\.typeID)) && reported.count + result.passed.count == InstaMasterChain.order.count,
          "\(Finisher.characters[character]): every plug-in of the pool either used or left out with a reason")
    check(reported.suffix(2) == [InstaMasterChain.finisher, InstaMasterChain.lufsMeter], "\(Finisher.characters[character]): FINISHER and LUFS METER always last")
    check(result.stages.allSatisfy { !$0.moves.isEmpty && !$0.note.isEmpty }, "\(Finisher.characters[character]): every stage shows its moves and a line")
    check(v.loudnessOK, "\(Finisher.characters[character]): lands within 1 LU of the target")
    check(v.peakOK, "\(Finisher.characters[character]): true peak under the ceiling")
    check(v.truePeak <= -1 + 0.05, "\(Finisher.characters[character]): true peak at most −1 dBTP (streaming)")
    check(took < 40, "\(Finisher.characters[character]): the chain takes under a second per second of song")
    let console = result.stages.first { $0.typeID == InstaMasterChain.consoleE }?.values ?? [:]
    // WARM keeps its low mids (its balance leans fuller there); the others cut the mud.
    if character != 1 { check((console["cee.lmf"] ?? 0) < 0, "\(Finisher.characters[character]): CONSOLE E cuts the mud") }
    check(abs((console["cee.line"] ?? 0) - (-18 - result.heardLUFS)) <= 0.5, "\(Finisher.characters[character]): CONSOLE E stages the input to −18 LUFS")
    check((result.finisherValues[FinisherSuite.imgBand(0) + 2]) < 100, "\(Finisher.characters[character]): FINISHER narrows the wide bass")
    if character == 0 { shown = result }
}

// Each song gets its own chain: what the songs measure decides which plug-ins are used.
print("\nOne chain per song")
var chains: [String: [String]] = [:]
for song in [Song(bright: true, name: "a bright steady mix"), Song(dull: true, swing: true, name: "a dull song with quiet verses"),
             Song(squashed: true, bright: true, name: "a squashed loud mix")] {
    let mix = makeMix(song)
    defer { mix.l.deallocate(); mix.r.deallocate() }
    let d = Finisher.hear(left: mix.l, right: mix.r, frames: mix.n, sampleRate: rate).dynamics
    print(String(format: "  %@ (%.1f LUFS, range %.1f LU, peaks %.1f dB over loudness)", song.name, d.lufs, d.lra, d.peakDB - d.lufs))
    guard let result = InstaMasterChain.master(left: mix.l, right: mix.r, frames: mix.n, sampleRate: rate, finisherValues: finisherDefaults) else {
        check(false, "\(song.name): mastered"); continue
    }
    let used = result.stages.map(\.name)
    chains[song.name] = used
    print("  \(song.name): " + used.joined(separator: " → "))
    for p in result.stages { print("      \(p.name): \(p.note)") }
    for p in result.passed { print("      left out \(p.name): \(p.note)") }
    check(result.verdict.ready, "\(song.name): on target with peaks under the ceiling")
    if song.dull {
        check(used.contains("OPTO"), "\(song.name): OPTO levels the wide swings")
        check(used.contains("EXCITER"), "\(song.name): EXCITER adds the missing top")
    }
    if song.squashed {
        check(!used.contains("BUS COMP") && !used.contains("OPTO"), "\(song.name): no more compression on a squashed mix")
        check(!used.contains("EXCITER"), "\(song.name): no exciter on a bright mix")
        check(!used.contains("DEFUSE"), "\(song.name): nothing for DEFUSE with no rings")
    }
    if song.bright && !song.squashed {
        check(!used.contains("OPTO") && !used.contains("EXCITER"), "\(song.name): no leveler or exciter: steady, with a full top")
    }
}
check(Set(chains.values.map { $0.joined(separator: ",") }).count == chains.count, "the three songs get three different chains")

// The show (Model/InstaMasterPerformance.swift): every plug-in, from its defaults (a new slot) and
// FINISHER from where it was, is worked to exactly what the chain set, a control at a time.
if let result = shown {
    print("\nThe show")
    var total = 0.0
    for stage in result.stages {
        let specs = InstaMasterChain.params(stage.typeID).map(\.spec)
        let isFinisher = stage.typeID == InstaMasterChain.finisher
        let to = stage.full
        check(to == (isFinisher ? result.finisherValues : InstaMasterChain.values(stage.typeID, stage.values)),
              "\(stage.name): the values put on the master are the ones run over the song")
        let from = isFinisher ? finisherDefaults : InstaMasterChain.values(stage.typeID, [:])
        let plan = InstaMasterPerformance(specs: specs, from: from, to: to)
        let wanted = to.indices.filter { specs[$0].clamped(from[$0]) != specs[$0].clamped(to[$0]) }
        let length = plan.length, ids = plan.turns.map { specs[$0.index].id.rawValue }
        total += 0.6 + (plan.turns.isEmpty ? 1.2 : length + 0.55)
        print(String(format: "  %@: %d controls in %.2f s · ", stage.name, plan.turns.count, length) + ids.joined(separator: " "))
        check(plan.turns.map(\.index) == wanted, "\(stage.name): turns exactly the controls that change, in the face's order")
        check(plan.values(at: 0) == plan.from, "\(stage.name): starts where the plug-in was")
        check(plan.values(at: length) == plan.to && plan.values(at: length + 1) == plan.to, "\(stage.name): ends exactly on the setting")
        check(length <= InstaMasterPerformance.reach + InstaMasterPerformance.turn + 1e-9, "\(stage.name): worked within \(InstaMasterPerformance.reach + InstaMasterPerformance.turn) s however many controls")
        // Every knob travels one way only (a hand that overshoots or wobbles reads as a glitch),
        // every switch clicks once, and every value on the way is one the control can hold.
        var steady = true, legal = true, onTheHand = true
        var last = plan.from
        for f in 1...240 {
            let t = length * Double(f) / 240, v = plan.values(at: t)
            for turn in plan.turns {
                let i = turn.index, s = specs[i]
                let up = s.normalized(plan.to[i]) >= s.normalized(plan.from[i])
                let a = s.normalized(last[i]), b = s.normalized(v[i])
                if up ? b < a - 1e-9 : b > a + 1e-9 { steady = false }
                if s.clamped(v[i]) != v[i] { legal = false }
            }
            if let k = plan.touching(at: t), !(plan.turns.contains { $0.index == k && t >= $0.start }) { onTheHand = false }
            last = v
        }
        check(steady, "\(stage.name): every control moves one way, no overshoot")
        check(legal, "\(stage.name): every value on the way is one the control can hold")
        check(onTheHand, "\(stage.name): the hand is on a control it has reached")
        check(plan.touching(at: length) == nil, "\(stage.name): the hand lets go when the plug-in is set")
    }
    print(String(format: "  whole show %.1f s", total))
    check(total < 30, "the whole show runs under 30 s")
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
