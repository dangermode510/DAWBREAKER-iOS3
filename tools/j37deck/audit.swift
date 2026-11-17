// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// The Projects deck's J37 tape, measured (tools/j37deck/check.sh): the engine (Engine/J37TapeDSP.swift)
// and the deck's knob rules (Model/DeckTape.swift).
import Foundation

var failures = 0
func check(_ ok: Bool, _ what: String, _ detail: String = "") {
    print((ok ? "PASS  " : "FAIL  ") + what + (detail.isEmpty ? "" : "  (" + detail + ")"))
    if !ok { failures += 1 }
}
func db(_ x: Double) -> Double { 20 * log10(max(x, 1e-30)) }

/// Runs `seconds` of a signal through an engine with deck settings; returns (left, right).
func run(_ s: DeckTapeSettings, rate: Double = 48000, seconds: Double = 2, bypassed: Bool = false,
         _ signal: (Int) -> (Float, Float)) -> ([Float], [Float]) {
    let e = J37TapeEngine()
    let v = s.engineValues
    for i in 0..<J37P.count { e.set(i, v[i]) }
    e.bypassed = bypassed
    e.prepare(sampleRate: rate, channels: 2)
    let n = Int(seconds * rate)
    var l = [Float](repeating: 0, count: n), r = l
    for i in 0..<n { (l[i], r[i]) = signal(i) }
    var ol = l, or = r
    l.withUnsafeBufferPointer { L in r.withUnsafeBufferPointer { R in ol.withUnsafeMutableBufferPointer { OL in or.withUnsafeMutableBufferPointer { OR in
        var i = 0
        while i < n { let f = min(512, n - i)
            e.process(inL: L.baseAddress! + i, inR: R.baseAddress! + i, outL: OL.baseAddress! + i, outR: OR.baseAddress! + i, frames: f); i += f }
    }}}}
    return (ol, or)
}
func rms(_ x: [Float], from a: Int) -> Double {
    var s = 0.0
    for i in a..<x.count { s += Double(x[i]) * Double(x[i]) }
    return (s / Double(x.count - a)).squareRoot()
}
func sine(_ hz: Double, _ dbfs: Double, _ rate: Double = 48000) -> (Int) -> (Float, Float) {
    let a = pow(10, dbfs / 20)
    return { i in let v = Float(a * sin(2 * .pi * hz * Double(i) / rate)); return (v, v) }
}
/// THD+N of a 1 kHz sine: residual after removing the best-fit fundamental.
func thd(_ x: [Float], hz: Double, rate: Double, from a: Int) -> Double {
    var s = 0.0, c = 0.0
    for i in a..<x.count { let w = 2 * .pi * hz * Double(i) / rate; s += Double(x[i]) * sin(w); c += Double(x[i]) * cos(w) }
    let n = Double(x.count - a)
    s *= 2 / n; c *= 2 / n
    var res = 0.0, tot = 0.0
    for i in a..<x.count { let w = 2 * .pi * hz * Double(i) / rate; let f = s * sin(w) + c * cos(w); let d = Double(x[i]) - f; res += d * d; tot += Double(x[i]) * Double(x[i]) }
    return 100 * (res / max(tot, 1e-30)).squareRoot()
}

var on = DeckTapeSettings(); on.on = true

// 1. OFF (bypass) is the plain tape, exactly, J37's latency later.
for rate in [44100.0, 48000, 96000] {
    let latency = J37TapeEngine.latency(oversampling: J37Switch.oversampling2x)
    let sig: (Int) -> (Float, Float) = { i in (Float(sin(Double(i) * 0.01) * 0.5), Float(cos(Double(i) * 0.013) * 0.4)) }
    let (l, r) = run(on, rate: rate, seconds: 0.5, bypassed: true, sig)
    var worst: Float = 0
    for i in latency..<l.count { let (a, b) = sig(i - latency); worst = max(worst, abs(l[i] - a), abs(r[i] - b)) }
    check(worst == 0, "J37 OFF plays the tape bit for bit, \(latency) samples later, at \(Int(rate)) Hz", "worst \(worst)")
}

// 2. ON at the defaults is level with the tape at the VU reference (−18 dBFS, 1 kHz).
do {
    let (l, _) = run(on, sine(1000, -18))
    let level = db(rms(l, from: 24000) * 2.squareRoot())
    check(abs(level + 18) < 1.0, "J37 ON at the defaults keeps a -18 dBFS tone level", String(format: "%.2f dBFS", level))
}

// 3. SAT: distortion rises at every step across the knob.
do {
    // Wow and flutter at 0, so the tone holds still for the measurement.
    let still = DeckKnob.flutter.setting(0, in: DeckKnob.wow.setting(0, in: on))
    var last = -1.0, rising = true, readings: [String] = []
    for p in stride(from: 0.0, through: 1.0, by: 0.25) {
        let s = DeckKnob.sat.setting(p, in: still)
        let (l, _) = run(s, seconds: 1, sine(1000, -12))
        let t = thd(l, hz: 1000, rate: 48000, from: 12000)
        if t <= last * 1.2 { rising = false }
        last = t
        readings.append(String(format: "%.2f%%", t))
    }
    check(rising, "SAT raises the distortion at every step", readings.joined(separator: " "))
}

// 4. FORMULA, SPEED and MODELED TRACKS each change the sound.
for (name, address, count) in [("FORMULA", J37P.formula, 3), ("SPEED", J37P.tapeSpeed, 3)] {
    var outs: [[Float]] = []
    for i in 0..<count { var s = on; s.set(address, Float(i)); s.set(J37P.saturation, 15); outs.append(run(s, seconds: 0.5, sine(220, -10)).0) }
    var minDiff = 1e9
    for a in 0..<count { for b in (a + 1)..<count { minDiff = min(minDiff, rms(zip(outs[a], outs[b]).map { $0 - $1 }, from: 12000)) } }
    check(minDiff > 1e-4, "\(name): every position sounds different", String(format: "smallest difference %.1f dB", db(minDiff)))
}
do {
    var s = on; s.set(J37P.tracks, Float(J37Switch.tracks2Plus3))
    let (l, r) = run(s, seconds: 0.5, sine(5000, -10))
    let diff = rms(zip(l, r).map { $0 - $1 }, from: 12000)
    check(diff > 1e-4, "MODELED TRACKS 2 + 3: left and right are different heads", String(format: "L-R %.1f dB", db(diff)))
}

// 5. NOISE: Off is silent; +0 dB hiss sits near -70 dBFS (+9 dB output); every step is heard.
do {
    let (l0, _) = run(on, seconds: 1) { _ in (0, 0) }
    check(rms(l0, from: 0) == 0, "NOISE Off: silence in, silence out")
    let s = DeckKnob.noise.setting(0.5, in: on)
    check(s.value(J37P.noiseOn) == 1 && s.value(J37P.noiseLevel) == 0, "NOISE at half is on at +0 dB", DeckKnob.noise.text(s))
    let (l, _) = run(s, seconds: 2) { _ in (0, 0) }
    let level = db(rms(l, from: 24000))
    check(level > -80 && level < -50, "NOISE +0 dB is heard as tape hiss", String(format: "%.1f dBFS", level))
    let low = DeckKnob.noise.setting(0.01, in: on), high = DeckKnob.noise.setting(1, in: on)
    let a = db(rms(run(low, seconds: 1) { _ in (0, 0) }.0, from: 12000)), b = db(rms(run(high, seconds: 1) { _ in (0, 0) }.0, from: 12000))
    check(b - a > 40, "NOISE 1 % to 100 % spans the whole range", String(format: "%.1f to %.1f dBFS", a, b))
}

// 6. WOW and FLUTTER move the pitch more as they rise.
func pitchWobble(_ s: DeckTapeSettings) -> Double {
    let (l, _) = run(s, seconds: 3, sine(1000, -12))
    var crossings: [Double] = []
    for i in 48000..<(l.count - 1) where l[i] <= 0 && l[i + 1] > 0 {
        crossings.append(Double(i) + Double(-l[i] / (l[i + 1] - l[i])))
    }
    var periods: [Double] = []
    for i in 1..<crossings.count { periods.append(crossings[i] - crossings[i - 1]) }
    let mean = periods.reduce(0, +) / Double(periods.count)
    return (periods.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(periods.count)).squareRoot() / mean * 100
}
for k in [DeckKnob.wow, .flutter] {
    var readings: [Double] = []
    for p in [0.0, 0.3, 1.0] {
        var s = DeckKnob.wow.setting(0, in: on); s = DeckKnob.flutter.setting(0, in: s)
        readings.append(pitchWobble(k.setting(p, in: s)))
    }
    check(readings[0] < readings[1] && readings[1] < readings[2], "\(k.label) 0 / 30 / 100 %: more pitch movement each time",
          readings.map { String(format: "%.3f%%", $0) }.joined(separator: " "))
}

// 7. The echo: LEVEL 0 is off; with LEVEL up an impulse comes back at DELAY L / R; LINK and SYNC.
do {
    var s = DeckKnob.level.setting(0.5, in: on)
    check(s.value(J37P.delayOn) == 1 && DeckKnob.level.text(s) == "50 %", "LEVEL 50 % turns the delay on at half the power")
    check(DeckKnob.level.setting(0, in: s).value(J37P.delayOn) == 0, "LEVEL 0 % turns the delay off")
    s.set(J37P.delayMode, Float(J37Switch.delayFeedback))
    s = DeckKnob.delayL.setting(Double(250 - 1) / 1999, in: s)
    check(s.value(J37P.delayTimeL) == 250 && s.value(J37P.delayTimeR) == 250, "LINK lit: DELAY L moves DELAY R with it", "\(s.value(J37P.delayTimeR)) ms")
    s = DeckSwitch.toggled(J37P.delayLink, s)
    s = DeckKnob.delayR.setting(Double(400 - 1) / 1999, in: s)
    check(s.value(J37P.delayTimeL) == 250 && s.value(J37P.delayTimeR) == 400, "LINK off: each side has its own time")
    let (l, r) = run(s, seconds: 1) { i in i == 2400 ? (0.8, 0.8) : (0, 0) }
    func peak(_ x: [Float], near ms: Double) -> Float {
        let c = 2400 + Int(ms * 48)
        return (c - 200..<c + 200).map { abs(x[$0]) }.max() ?? 0
    }
    check(peak(l, near: 250) > 0.05 && peak(r, near: 400) > 0.05 && peak(l, near: 400) < peak(l, near: 250) / 4,
          "the echo comes back at 250 ms left and 400 ms right")
    var synced = DeckSwitch.toggled(J37P.delaySync, s)
    synced = DeckKnob.delayL.setting(9.0 / 12, in: synced)
    check(DeckKnob.delayL.text(synced) == "1/4", "SYNC lit: DELAY L reads note values", DeckKnob.delayL.text(synced))
    for (i, _) in DeckSwitch.modes.enumerated() {
        var m = s; m.set(J37P.delayMode, Float(i))
        let (ml, _) = run(m, seconds: 0.6) { j in j == 2400 ? (0.8, 0.8) : (0, 0) }
        check(peak(ml, near: 250) > 0.01 || i == J37Switch.delayPingPong, "MODE \(DeckSwitch.modes[i]): echoes come back")
    }
}

// 8. FDBK: more repeats the higher it goes.
do {
    var s = DeckKnob.level.setting(0.6, in: on)
    s.set(J37P.delayMode, Float(J37Switch.delayFeedback))
    s = DeckKnob.delayL.setting(Double(100 - 1) / 1999, in: s)
    var tails: [Double] = []
    for p in [0.1, 0.5, 0.9] {
        let (l, _) = run(DeckKnob.feedback.setting(p, in: s), seconds: 1.5) { i in i == 0 ? (0.8, 0.8) : (0, 0) }
        tails.append(db(rms(l, from: 48000)))
    }
    check(tails[0] < tails[1] && tails[1] < tails[2], "FDBK 10 / 50 / 90 %: the tail lasts longer each time",
          tails.map { String(format: "%.1f dB", $0) }.joined(separator: " "))
}

// 9. The deck's rules.
do {
    var s = on
    check(DeckSwitch.trackLit(2, s) && DeckSwitch.trackLit(3, s), "MODELED TRACKS start at 2 + 3")
    s = DeckSwitch.pressTrack(2, s)
    check(!DeckSwitch.trackLit(2, s) && DeckSwitch.trackLit(3, s), "TRACK 2 off leaves Track 3")
    s = DeckSwitch.pressTrack(3, s)
    check(DeckSwitch.trackLit(3, s), "the last lit track can't be turned off")
    check(s.engineValues[J37P.mix] == 100 && DeckKnob.mix.setting(0.25, in: s).dryWet == 0.25, "MIX blends on the deck, J37 runs fully wet")
    for k in DeckKnob.allCases {
        let a = k.setting(0.37, in: on)
        check(abs(k.position(a) - k.snapped(0.37, on)) < 1e-6, "\(k.label): the knob sits where it was turned", k.text(a))
    }
    let encoded = try! JSONEncoder().encode(DeckKnob.sat.setting(0.4, in: on))
    check(try! JSONDecoder().decode(DeckTapeSettings.self, from: encoded) == DeckKnob.sat.setting(0.4, in: on), "settings save and load back the same")
}

// 10. CPU: one second of stereo through J37 at the defaults (best of 5).
do {
    let e = J37TapeEngine()
    let v = on.engineValues
    for i in 0..<J37P.count { e.set(i, v[i]) }
    e.prepare(sampleRate: 48000, channels: 2)
    var l = [Float](repeating: 0, count: 512), r = l
    for i in 0..<512 { l[i] = Float(sin(Double(i) * 0.05) * 0.3); r[i] = l[i] }
    var best = 1e9
    for _ in 0..<5 {
        let t0 = DispatchTime.now().uptimeNanoseconds
        for _ in 0..<(48000 / 512) {
            l.withUnsafeMutableBufferPointer { L in r.withUnsafeMutableBufferPointer { R in
                e.process(inL: L.baseAddress!, inR: R.baseAddress!, outL: L.baseAddress!, outR: R.baseAddress!, frames: 512)
            } }
        }
        best = min(best, Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e9)
    }
    print(String(format: "INFO  J37 on the deck: %.2f %% of one core (48 kHz stereo, 2x oversampling)", best * 100))
}

print(failures == 0 ? "J37 DECK: all checks passed" : "J37 DECK: \(failures) FAILED")
exit(failures == 0 ? 0 : 1)
