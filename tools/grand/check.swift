import Foundation

// R GRAND: GRAND measured against a concert grand's behaviour (tools/grand/check.sh).
// Renders dry notes through the same host the app uses and measures them: partial stretch
// (inharmonicity), tuning, decay per register, two decay rates, beating unisons, brightness
// against velocity, dampers, sympathetic resonance with the pedal, every knob audible, levels,
// and the CPU of an 8-note chord.

enum GrandCheck {
    static let sr: Float = 48_000
    nonisolated(unsafe) static var passed = 0
    nonisolated(unsafe) static var failed: [String] = []

    static func check(_ ok: Bool, _ msg: String) {
        if ok { passed += 1 } else { failed.append(msg) }
        print((ok ? "  ok   " : "  FAIL ") + msg)
    }

    // MARK: Measuring

    /// Level (linear amplitude) at `hz` over `x[a..<b]`, Hann window (Goertzel).
    static func tone(_ x: [Float], _ hz: Double, _ a: Int, _ b: Int) -> Double {
        let n = b - a
        let w = 2 * Double.pi * hz / Double(sr)
        let c = 2 * cos(w)
        var s1 = 0.0, s2 = 0.0
        for i in 0..<n {
            let win = 0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(n - 1))
            let s0 = Double(x[a + i]) * win + c * s1 - s2
            s2 = s1; s1 = s0
        }
        let re = s1 - s2 * cos(w), im = s2 * sin(w)
        return sqrt(re * re + im * im) / Double(n) * 4
    }

    /// The loudest frequency within `span` Hz of `hz` (2 Hz steps, then 0.05 Hz).
    static func peak(_ x: [Float], near hz: Double, span: Double, _ a: Int, _ b: Int) -> (Double, Double) {
        var best = hz, bestL = 0.0
        var f = hz - span
        while f <= hz + span { let l = tone(x, f, a, b); if l > bestL { bestL = l; best = f }; f += 2 }
        var g = best - 2
        let top = best + 2
        while g <= top { let l = tone(x, g, a, b); if l > bestL { bestL = l; best = g }; g += 0.05 }
        return (best, bestL)
    }

    static func db(_ x: Double) -> Double { 20 * log10(max(x, 1e-12)) }

    static func rms(_ x: [Float], _ a: Int, _ b: Int) -> Double {
        var s = 0.0
        for i in a..<min(b, x.count) { s += Double(x[i]) * Double(x[i]) }
        return sqrt(s / Double(max(1, min(b, x.count) - a)))
    }

    static func dry(_ set: [String: Double] = [:]) -> [String: Double] {
        var s: [String: Double] = ["grand.room": 0, "grand.width": 0]
        for (k, v) in set { s[k] = v }
        return s
    }

    static func note(_ n: Int, vel: Int = 100, len: Double = 4, seconds: Double = 4.5, pedal: Bool = false, _ set: [String: Double] = [:]) -> [Float] {
        var t = GrandTake()
        if pedal { t.pedal(true, 0) }
        t.note(n, 0.01, len, vel)
        return GrandRender.run(t, seconds: seconds, set: dry(set)).0
    }

    /// Partial frequencies 1…k of key `n` (0.1 … 0.6 s), each found near where its neighbours
    /// put it.
    static func partials(_ x: [Float], _ f0: Double, _ k: Int) -> [Double] {
        let a = Int(0.1 * sr), b = Int(0.6 * sr)
        var out: [Double] = []
        for j in 1...k {
            var guess = f0
            if out.count >= 2 {
                // Extrapolate the stretch the partials so far show.
                let r = out[out.count - 1] / Double(out.count) / (out[out.count - 2] / Double(out.count - 1))
                guess = out[out.count - 1] / Double(out.count) * Double(j) * r
            } else if out.count == 1 { guess = out[0] * Double(j) }
            out.append(peak(x, near: guess, span: max(6, f0 * 0.06), a, b).0)
        }
        return out
    }

    /// B from f_k = k F √(1 + B k²): least squares on (f_k / k)² = F² + F² B k².
    static func fitB(_ f: [Double], skip: Set<Int> = []) -> Double {
        var sx = 0.0, sy = 0.0, sxx = 0.0, sxy = 0.0, n = 0.0
        for (i, fk) in f.enumerated() where !skip.contains(i + 1) {
            let k = Double(i + 1)
            let x = k * k, y = (fk / k) * (fk / k)
            sx += x; sy += y; sxx += x * x; sxy += x * y; n += 1
        }
        let slope = (n * sxy - sx * sy) / (n * sxx - sx * sx)
        let icpt = (sy - slope * sx) / n
        return slope / icpt
    }

    /// Fundamental decay: dB per second fitted over `from`…`to` seconds (50 ms windows).
    static func decaySlope(_ x: [Float], _ hz: Double, from: Double, to: Double) -> Double {
        var ts: [Double] = [], ls: [Double] = []
        var t = from
        while t + 0.1 < to {
            let a = Int(t * Double(sr))
            ls.append(db(tone(x, hz, a, a + Int(0.1 * Double(sr))))); ts.append(t)
            t += 0.05
        }
        let n = Double(ts.count)
        let mt = ts.reduce(0, +) / n, ml = ls.reduce(0, +) / n
        var num = 0.0, den = 0.0
        for i in ts.indices { num += (ts[i] - mt) * (ls[i] - ml); den += (ts[i] - mt) * (ts[i] - mt) }
        return num / den
    }

    // MARK: The checks

    static func run() {
        print("R GRAND")
        // Stiffness: partials stretched like a concert grand's (B within 35 %).
        for (n, k, skip) in [(36, 12, Set([8])), (48, 10, Set([8])), (60, 8, Set<Int>()), (72, 6, Set<Int>()), (84, 4, Set<Int>())] {
            let x = note(n, len: 1, seconds: 0.7)
            let f0 = Double(KitMath.midiHz(Float(n) + GrandPiano.stretchCents(n) / 100))
            let f = partials(x, f0, k)
            let b = fitB(f, skip: skip), want = Double(GrandPiano.inharmonicity(n))
            check(abs(b / want - 1) < 0.35, String(format: "STRETCH: key %d partials give B = %.2e (concert grand %.2e)", n, b, want))
        }
        // Tuning: the fundamental where a tuner puts it (octave stretch), within 3 cents.
        for n in [36, 48, 60, 72, 84, 96] {
            let x = note(n, len: 1, seconds: 0.7)
            let want = Double(KitMath.midiHz(Float(n) + GrandPiano.stretchCents(n) / 100))
            let got = peak(x, near: want, span: want * 0.02, Int(0.1 * sr), Int(0.6 * sr)).0
            let cents = 1200 * log2(got / want)
            check(abs(cents) < 3, String(format: "TUNING: key %d at %+.1f cents of the stretched pitch (stretch %+.1f)", n, cents, GrandPiano.stretchCents(n)))
        }
        // Decay per register: the aftersound's fundamental within 40 % of the published decay,
        // and every octave up shorter.
        var last = Double.infinity
        for n in [36, 48, 60, 72, 84] {
            let x = note(n, len: 6, seconds: 6.0)
            let hz = Double(KitMath.midiHz(Float(n) + GrandPiano.stretchCents(n) / 100))
            let slope = decaySlope(x, hz, from: 1.5, to: 5.8)
            let t60 = -60 / min(slope, -0.01)
            let want = Double(GrandPiano.decay(n))
            check(t60 > want * 0.6 && t60 < want * 1.4, String(format: "DECAY: key %d rings %.1f s to −60 dB (concert grand about %.1f s)", n, t60, want))
            check(t60 < last, "DECAY: key \(n) dies sooner than the octave below")
            last = t60
        }
        // Two decay rates: the first second falls faster than the aftersound (prompt + aftersound).
        do {
            let x = note(60, len: 6, seconds: 6.0, ["grand.unison": 0])
            let hz = Double(KitMath.midiHz(60))
            let early = decaySlope(x, hz, from: 0.05, to: 0.8), late = decaySlope(x, hz, from: 2.5, to: 5.5)
            check(early < late * 1.5, String(format: "TWO-STAGE DECAY: C4 falls %.1f dB/s at first, %.1f dB/s later", -early, -late))
        }
        // Beating unisons: with STRING DETUNE the aftersound swells and dips; with none it is smooth.
        do {
            func roughness(_ u: Double) -> Double {
                let x = note(60, len: 4, seconds: 4.0, ["grand.unison": u])
                var d: [Double] = []
                var t = 0.5
                while t < 3.8 { let a = Int(t * Double(sr)); d.append(db(rms(x, a, a + 2400))); t += 0.05 }
                var dev = 0.0
                for i in 1..<(d.count - 1) { dev = max(dev, abs(d[i] - (d[i - 1] + d[i + 1]) / 2)) }
                return dev
            }
            let flat = roughness(0), beating = roughness(3)
            check(beating > flat + 0.3, String(format: "UNISONS BEAT: envelope wobble %.2f dB with detune, %.2f dB without", beating, flat))
        }
        // Brightness follows the blow: upper partials gain on the lower ones from pp to ff.
        for n in [36, 60, 84] {
            func tilt(_ v: Int) -> Double {
                let x = note(n, vel: v, len: 1, seconds: 0.4)
                let f0 = Double(KitMath.midiHz(Float(n) + GrandPiano.stretchCents(n) / 100))
                let a = Int(0.02 * sr), b = Int(0.32 * sr)
                var lo = 0.0, hi = 0.0
                // Lower partials against upper: 1–3 / 6–12 in the bass, 1–3 / 4–9 in the middle,
                // 1 / 2–3 at the top.
                let top = n < 48 ? 12 : (n < 70 ? 9 : 3)
                let split = n < 70 ? 3 : 1
                let from = n < 48 ? 6 : split + 1
                for k in 1...top where k <= split || k >= from {
                    let fk = f0 * Double(k) * sqrt(1 + Double(GrandPiano.inharmonicity(n)) * Double(k * k))
                    let l = peak(x, near: fk, span: 3, a, b).1
                    if k <= split { lo += l * l } else { hi += l * l }
                }
                return 10 * log10(hi / lo)
            }
            let soft = tilt(30), hard = tilt(120)
            check(hard - soft > 6, String(format: "HAMMER: key %d upper partials %+.1f dB against the lower at pp, %+.1f at ff", n, soft, hard))
        }
        // Bass fundamentals radiate weakly (the soundboard), as on a real grand.
        do {
            let x = note(21, len: 1, seconds: 0.8)
            let f0 = Double(KitMath.midiHz(21 + GrandPiano.stretchCents(21) / 100))
            let a = Int(0.05 * sr), b = Int(0.75 * sr)
            let k1 = peak(x, near: f0, span: 1, a, b).1
            var top = 0.0
            for k in 2...8 { top = max(top, peak(x, near: f0 * Double(k) * 1.001, span: 1.5, a, b).1) }
            check(db(top) - db(k1) > 10, String(format: "BASS: A0's strongest partial is %.1f dB over its fundamental", db(top) - db(k1)))
        }
        // Dampers: released keys stop (the treble at once, the bass more slowly); the top keys
        // have none and ring on.
        do {
            func stop(_ n: Int) -> Double {
                let x = note(n, len: 0.5, seconds: 1.2)
                let at = Int(0.5 * sr)
                return db(rms(x, at + Int(0.25 * sr), at + Int(0.3 * sr))) - db(rms(x, at - 2400, at))
            }
            let mid = stop(60), bass = stop(28), top = stop(96)
            check(mid < -40, String(format: "DAMPERS: C4 down %.0f dB 0.25 s after release", -mid))
            check(bass > mid, String(format: "DAMPERS: the bass (%.0f dB) stops slower than the middle (%.0f dB)", -bass, -mid))
            check(top > -20, String(format: "DAMPERS: C7 has none (down only %.0f dB)", -top))
        }
        // Sustain pedal: the open strings ring along (at least −30 dB of the note).
        do {
            let held = note(60, len: 3, seconds: 2.5), ped = note(60, len: 3, seconds: 2.5, pedal: true)
            let a = Int(1.0 * sr), b = Int(2.0 * sr)
            var diff = [Float](repeating: 0, count: b - a)
            for i in 0..<(b - a) { diff[i] = ped[a + i] - held[a + i] }
            let rel = db(rms(diff, 0, diff.count)) - db(rms(held, a, b))
            check(rel > -30 && rel < -6, String(format: "PEDAL: sympathetic strings at %.1f dB of the note", rel))
        }
        // Every knob is audible across its range (min against max, log-spectral distance).
        do {
            var chord = GrandTake()
            chord.note(36, 0.01, 1.0, 90); chord.note(60, 0.01, 1.0, 90); chord.note(76, 0.01, 1.0, 90)
            func bands(_ x: [Float]) -> [Double] {
                var out: [Double] = []
                var hz = 60.0
                while hz < 12_000 { out.append(db(tone(x, hz, 0, x.count) + 1e-7)); hz *= 1.26 }
                return out
            }
            let skip: Set<String> = ["grand.voices", "grand.bend", "grand.glide", "grand.mono", "grand.volume"]
            for param in Grand.params where !skip.contains(param.spec.id.rawValue) {
                let p = param.spec
                // Notes released at 1 s, rendered to 1.6 s (RELEASE, the dampers, show up).
                var lo = dry(), hi = dry()
                lo[p.id.rawValue] = p.minimum; hi[p.id.rawValue] = p.maximum
                let a = GrandRender.run(chord, seconds: 1.6, set: lo).0, b = GrandRender.run(chord, seconds: 1.6, set: hi).0
                let ba = bands(a), bb = bands(b)
                var d = 0.0
                for i in ba.indices { d = max(d, abs(ba[i] - bb[i])) }
                check(d > 2, String(format: "KNOB: %@ min against max changes a band by %.1f dB", p.label, d))
            }
        }
        // Levels: a full-force 8-note chord stays under full scale (the hammer peaks eased);
        // ordinary playing (a 5-note chord at velocity 92) never reaches the easing (0.7).
        do {
            func peak(_ notes: [Int], _ vel: Int) -> (Float, Bool) {
                var t = GrandTake()
                for n in notes { t.note(n, 0.01, 2, vel) }
                let (l, r) = GrandRender.run(t, seconds: 2.5)
                var p: Float = 0, finite = true
                for i in l.indices { p = max(p, abs(l[i]), abs(r[i])); if !l[i].isFinite || !r[i].isFinite { finite = false } }
                return (p, finite)
            }
            let ff = peak([36, 48, 55, 60, 64, 67, 72, 76], 127), mf = peak([48, 60, 64, 67, 72], 92)
            check(ff.1 && ff.0 < 1, String(format: "LEVEL: a full-force 8-note chord peaks at %.2f", ff.0))
            check(mf.1 && mf.0 < 0.7 && mf.0 > 0.3, String(format: "LEVEL: a velocity-92 chord peaks at %.2f", mf.0))
        }
        // CPU: an 8-note chord, 48 kHz, 256-frame blocks (under 2 % of one core).
        do {
            var t = GrandTake()
            for n in [48, 52, 55, 59, 60, 64, 67, 71] { t.note(n, 0, 3.5, 100) }
            var best = Double.infinity
            for _ in 0..<3 {
                let t0 = DispatchTime.now().uptimeNanoseconds
                _ = GrandRender.run(t, seconds: 4)
                best = min(best, Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e9 / 4 * 100)
            }
            check(best < 2, String(format: "CPU: 8-note chord %.3f %% of one core (with render bookkeeping)", best))
        }
        print("grand: \(passed) passed, \(failed.count) failed")
        for f in failed { print("  FAIL " + f) }
        exit(failed.isEmpty ? 0 : 1)
    }
}
