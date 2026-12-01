// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// FINISHER reference matching audit: every line prints what it measured and the limit; any miss
// fails the check.

var failures = 0
func line(_ ok: Bool, _ text: String) {
    print((ok ? "  ok    " : "  FAIL  ") + text)
    if !ok { failures += 1 }
}
setvbuf(stdout, nil, _IOLBF, 0)
typealias P = Finisher
let rate = 48_000.0

var seed: UInt64 = 0xF1A1
func white() -> Float {
    seed = seed &* 6364136223846793005 &+ 1442695040888963407
    return Float(Int64(bitPattern: seed >> 11) % 2_000_000) / 1_000_000 - 1
}
/// A song: hits every quarter second (decaying noise, a kick-like sine every other one), a bass
/// line and a pad; 8 s loud, 8 s quieter by `verseDB`, `seconds` long.
func song(seconds: Double, level: Float, verseDB: Float = -8, s: UInt64) -> ([Float], [Float]) {
    seed = s
    let n = Int(seconds * rate)
    var l = [Float](repeating: 0, count: n), r = l
    let verse = powf(10, verseDB / 20)
    var lp: Float = 0
    for i in 0..<n {
        let t = Double(i) / rate
        let section: Float = Int(t / 8) % 2 == 0 ? 1 : verse
        let beat = t.truncatingRemainder(dividingBy: 0.25), beatN = Int(t / 0.25)
        let hitEnv = Float(exp(-beat / 0.04))
        lp += 0.3 * (white() - lp)
        var x = 0.5 * hitEnv * (beatN % 2 == 0 ? Float(sin(2 * Double.pi * 55 * beat * (1 + 2 * exp(-beat / 0.02)))) : lp + 0.4 * white())
        x += 0.25 * Float(sin(2 * Double.pi * [55.0, 65.4, 73.4, 49.0][Int(t / 2) % 4] * t))
        let pad = 0.08 * Float(sin(2 * Double.pi * 220 * t) + sin(2 * Double.pi * 277.2 * t) + sin(2 * Double.pi * 329.6 * t))
        l[i] = level * section * (x + pad + 0.02 * white()); r[i] = level * section * (x + 0.9 * pad + 0.02 * white())
    }
    return (l, r)
}
/// A loud, dense master of a song: a high shelf of +4 dB at 5 kHz, `driveDB` into a fast compressor
/// (4:1 from −24 dB, 2 ms / 60 ms), `makeupDB`, and a hard clip at −0.3 dBFS.
func master(_ x: ([Float], [Float]), driveDB: Float, makeupDB: Float = 0) -> ([Float], [Float]) {
    var shelf = DAWStereoBiquad()
    shelf.set(.highShelf, frequency: 5000, q: 0.7, gainDB: 4, sampleRate: rate)
    var env: Float = 0
    let att = Float(exp(-1 / (0.002 * rate))), rel = Float(exp(-1 / (0.06 * rate)))
    let make = powf(10, makeupDB / 20), drive = powf(10, driveDB / 20), clip = powf(10, -0.3 / 20)
    var l = x.0, r = x.1
    for i in l.indices {
        let a = shelf.l.process(l[i]) * drive, b = shelf.r.process(r[i]) * drive
        let p = max(abs(a), abs(b))
        env = p > env ? p + att * (env - p) : p + rel * (env - p)
        let db = 20 * log10f(max(env, 1e-6)), over = max(0, db + 24)
        let g = powf(10, (-over * 0.75) / 20) * make
        l[i] = max(-clip, min(clip, a * g)); r[i] = max(-clip, min(clip, b * g))
    }
    return (l, r)
}
func run(_ set: [String: Double], _ x: ([Float], [Float]), dsp given: FinisherDSP? = nil) -> ([Float], [Float]) {
    let dsp = given ?? FinisherDSP()
    if given == nil { dsp.prepare(sampleRate: rate, maximumFrames: 256) }
    var values = P.ix.defaults
    for (k, v) in set { values[P.ix[k]] = v }
    var outL = [Float](repeating: 0, count: x.0.count), outR = outL
    let l = UnsafeMutablePointer<Float>.allocate(capacity: 256), r = UnsafeMutablePointer<Float>.allocate(capacity: 256)
    defer { l.deallocate(); r.deallocate() }
    var at = 0
    while at < x.0.count {
        let n = min(256, x.0.count - at)
        for i in 0..<n { l[i] = x.0[at + i]; r[i] = x.1[at + i] }
        values.withUnsafeBufferPointer { dsp.process(StereoBlock(left: l, right: r, frames: n), KitValues(base: $0.baseAddress!)) }
        for i in 0..<n { outL[at + i] = l[i]; outR[at + i] = r[i] }
        at += n
    }
    return (outL, outR)
}
func envelope(_ x: ([Float], [Float])) -> P.Envelope {
    x.0.withUnsafeBufferPointer { l in x.1.withUnsafeBufferPointer { r in P.envelope(left: l.baseAddress!, right: r.baseAddress!, frames: x.0.count, sampleRate: rate) } }
}
func spectrum(_ x: ([Float], [Float])) -> [Double] {
    x.0.withUnsafeBufferPointer { l in x.1.withUnsafeBufferPointer { r in MirrorEQ.spectrum(left: l.baseAddress!, right: r.baseAddress!, frames: x.0.count, sampleRate: rate) } }
}
/// Tone difference: the RMS of the band-level differences 100 Hz–10 kHz, each spectrum's mean taken off (dB).
func toneGap(_ a: [Double], _ b: [Double]) -> Double {
    var d: [Double] = []
    for k in 0..<MirrorEQ.bands where MirrorEQ.bandHz(k) >= 100 && MirrorEQ.bandHz(k) <= 10_000 {
        d.append(10 * log10(max(a[k], 1e-20)) - 10 * log10(max(b[k], 1e-20)))
    }
    let m = d.reduce(0, +) / Double(d.count)
    return (d.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(d.count)).squareRoot()
}
/// LISTEN over a sound: what FINISHER heard.
func listen(_ x: ([Float], [Float])) -> (spectrum: [Double], envelope: P.Envelope, dsp: FinisherDSP) {
    let dsp = FinisherDSP(); dsp.prepare(sampleRate: rate, maximumFrames: 256)
    _ = run(["finisher.analyze": 1, "finisher.on": 0], x, dsp: dsp)
    return (dsp.heard().spectrum, dsp.heardEnvelope(), dsp)
}
func settings(_ m: P.Match, ceiling: Double = -1) -> [String: Double] {
    var s: [String: Double] = ["finisher.glue": m.glue, "finisher.gain": m.gain, "finisher.ceiling": ceiling, "finisher.character": 0]
    for i in 0..<6 { s["finisher.eq\(i + 1)"] = m.eq[i] }
    return s
}

print("FINISHER reference matching audit (48 kHz)")
let mix = song(seconds: 48, level: 0.7, s: 0xA11)
let reference = master(song(seconds: 48, level: 0.7, s: 0xB22), driveDB: 8)
let refDyn = P.dynamics(of: envelope(reference)), refSpec = spectrum(reference)
let heard = listen(mix)
let mixDyn = P.dynamics(of: heard.envelope)
print(String(format: "  mix: %.1f LUFS, spread %.1f LU, LRA %.1f LU · reference: %.1f LUFS, spread %.1f LU, LRA %.1f LU",
             mixDyn.lufs, mixDyn.spread, mixDyn.lra, refDyn.lufs, refDyn.spread, refDyn.lra))
let t0 = DispatchTime.now().uptimeNanoseconds
let match = P.match(heardSpectrum: heard.spectrum, heard: heard.envelope, referenceSpectrum: refSpec, reference: refDyn, ceilingDB: -1, eqAmount: 1)
let matchSeconds = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e9
guard let match else { line(false, "MATCH found settings"); exit(1) }
print(String(format: "  match: GLUE %.0f, GAIN %+.1f dB, EQ %@", match.glue, match.gain, match.eq.map { String(format: "%+.1f", $0) }.joined(separator: " ")))
do {
    let out = run(settings(match), mix)
    let outDyn = P.dynamics(of: envelope(out))
    line(abs(outDyn.lufs - refDyn.lufs) < 1, String(format: "through the real chain the master lands at %.2f LUFS (reference %.2f, ±1)", outDyn.lufs, refDyn.lufs))
    line(abs(match.predicted.lufs - outDyn.lufs) < 0.7 && abs(match.predicted.spread - outDyn.spread) < 1,
         String(format: "the prediction holds: %.2f LUFS and spread %.2f LU predicted, %.2f and %.2f measured (±0.7, ±1)",
                match.predicted.lufs, match.predicted.spread, outDyn.lufs, outDyn.spread))
    // Loudness alone (GLUE off, the gain that reaches the same loudness), for comparison.
    var plain = settings(match); plain["finisher.glue"] = 0
    var lo = 0.0, hi = 24.0
    for _ in 0..<10 {
        plain["finisher.gain"] = (lo + hi) / 2
        if P.dynamics(of: envelope(run(plain, mix))).lufs < refDyn.lufs { lo = (lo + hi) / 2 } else { hi = (lo + hi) / 2 }
    }
    let plainDyn = P.dynamics(of: envelope(run(plain, mix)))
    let gapMatch = abs(outDyn.spread - refDyn.spread) + 0.5 * abs(outDyn.lra - refDyn.lra)
    let gapPlain = abs(plainDyn.spread - refDyn.spread) + 0.5 * abs(plainDyn.lra - refDyn.lra)
    line(match.glue > 0 && gapMatch < 0.6 * gapPlain,
         String(format: "dynamics move toward the reference: spread %.1f / LRA %.1f LU matched, %.1f / %.1f with loudness alone, reference %.1f / %.1f (gap %.2f vs %.2f; under 60 %%)",
                outDyn.spread, outDyn.lra, plainDyn.spread, plainDyn.lra, refDyn.spread, refDyn.lra, gapMatch, gapPlain))
    let before = toneGap(spectrum(mix), refSpec), after = toneGap(spectrum(out), refSpec)
    line(after < 0.6 * before, String(format: "tone moves toward the reference: %.2f dB apart before, %.2f after (under 60 %%)", before, after))
}
do {
    // A loud reference (as most finished masters are): the limiter has work to do too.
    let loud = master(song(seconds: 48, level: 0.7, s: 0xC33), driveDB: 8, makeupDB: 14)
    let ld = P.dynamics(of: envelope(loud))
    guard let m = P.match(heardSpectrum: heard.spectrum, heard: heard.envelope, referenceSpectrum: spectrum(loud), reference: ld, ceilingDB: -1, eqAmount: 1) else {
        line(false, "MATCH on a loud reference"); exit(1)
    }
    let out = P.dynamics(of: envelope(run(settings(m), mix)))
    let gap = abs(out.spread - ld.spread) + 0.5 * abs(out.lra - ld.lra), was = abs(mixDyn.spread - ld.spread) + 0.5 * abs(mixDyn.lra - ld.lra)
    line(abs(out.lufs - ld.lufs) < 1 && abs(m.predicted.lufs - out.lufs) < 0.7 && gap < 0.6 * was,
         String(format: "a loud reference (%.1f LUFS, spread %.1f, LRA %.1f): GLUE %.0f, GAIN %+.1f dB give %.1f LUFS (predicted %.1f), spread %.1f, LRA %.1f",
                ld.lufs, ld.spread, ld.lra, m.glue, m.gain, out.lufs, m.predicted.lufs, out.spread, out.lra))
}
do {
    // The mix as its own reference: nothing to change.
    let own = P.match(heardSpectrum: heard.spectrum, heard: heard.envelope, referenceSpectrum: heard.spectrum, reference: mixDyn, ceilingDB: 0, eqAmount: 1)!
    line(own.eq.allSatisfy { abs($0) <= 0.5 } && own.glue <= 10 && own.gain <= 0.5,
         String(format: "the mix as its own reference: EQ within ±0.5 dB, GLUE %.0f (≤ 10), GAIN %+.1f dB (≤ 0.5)", own.glue, own.gain))
    // A reference more open than the mix (the mix itself mastered dense, the raw song as reference).
    let dense = master(mix, driveDB: 8)
    let d = listen(dense)
    let open = P.match(heardSpectrum: d.spectrum, heard: d.envelope, referenceSpectrum: spectrum(mix), reference: P.dynamics(of: envelope(mix)), ceilingDB: -1, eqAmount: 1)!
    line(open.glue == 0, String(format: "a reference more open than the mix leaves GLUE off (GLUE %.0f)", open.glue))
}
do {
    // LISTEN's 10 ms steps equal the same steps worked out offline.
    let offline = envelope(mix), live = heard.envelope
    var worst: Float = 0
    for j in 0..<min(offline.count, live.count) {
        worst = max(worst, abs(offline.peak[j] - live.peak[j]) / max(offline.peak[j], 1e-6), abs(offline.power[j] - live.power[j]) / max(offline.power[j], 1e-9),
                    abs(offline.level[j] - live.level[j]) / max(offline.level[j], 1e-6))
    }
    line(abs(offline.count - live.count) <= 1 && worst < 1e-3, String(format: "LISTEN's steps equal the offline ones: %d / %d steps, within %.1e", live.count, offline.count, worst))
}
do {
    // Time to match three minutes heard, and FINISHER's CPU with LISTEN on.
    let c = heard.envelope.count
    let long = P.Envelope(peak: (0..<18_000).map { heard.envelope.peak[$0 % c] }, power: (0..<18_000).map { heard.envelope.power[$0 % c] },
                          level: (0..<18_000).map { heard.envelope.level[$0 % c] })
    let t1 = DispatchTime.now().uptimeNanoseconds
    _ = P.match(heardSpectrum: heard.spectrum, heard: long, referenceSpectrum: refSpec, reference: refDyn, ceilingDB: -1, eqAmount: 1)
    let s3 = Double(DispatchTime.now().uptimeNanoseconds - t1) / 1e9
    line(s3 < 3, String(format: "matching three minutes heard takes %.2f s off the main thread (48 s: %.2f s; under 3)", s3, matchSeconds))
    let dsp = FinisherDSP(); dsp.prepare(sampleRate: rate, maximumFrames: 256)
    let ten = (Array(mix.0[0..<Int(10 * rate)]), Array(mix.1[0..<Int(10 * rate)]))
    var set = settings(match); set["finisher.analyze"] = 1
    _ = run(set, ten, dsp: dsp)
    let t2 = DispatchTime.now().uptimeNanoseconds
    _ = run(set, ten, dsp: dsp)
    let pct = Double(DispatchTime.now().uptimeNanoseconds - t2) / 1e9 / 10 * 100
    line(pct < 2, String(format: "CPU, LISTEN on, GLUE and the limiter working: %.2f %% of one core (< 2)", pct))
}
print(failures == 0 ? "FINISHER MATCH: all lines pass" : "FINISHER MATCH: \(failures) line(s) fail")
exit(failures == 0 ? 0 : 1)
