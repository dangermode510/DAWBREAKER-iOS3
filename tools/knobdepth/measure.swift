import Foundation
// How much each control changes the sound, in numbers a person hears: level (dB), tone (the
// largest 1/3-octave band change, dB), envelope (mean change of the 5 ms level contour, dB),
// width (side-to-mid change, dB), pitch wobble (cents, peak to peak, on a 1 kHz tone) and level
// wobble (dB, peak to peak, on the same tone). Shared by every knob-depth program.
enum KD {
    static let rate = 48_000.0, frames = 256, seconds = 2.0
    static var count: Int { Int(seconds * rate) }

    /// Program material: an A minor chord of bright tones, a noise hit every 375 ms with a
    /// 60 ms decay, and a low thump: tone, transients and stereo, about −12 dBFS RMS.
    static let music: ([Float], [Float]) = {
        var l = [Float](repeating: 0, count: count), r = l
        var seed: UInt32 = 0x5EED
        var ph: [Double] = [0, 0, 0, 0]
        let f: [Double] = [110, 220 * 1.189, 330, 440 * 1.335]
        for i in 0..<count {
            var tone = 0.0
            for k in 0..<4 {
                ph[k] += f[k] / rate
                if ph[k] >= 1 { ph[k] -= 1 }
                let saw: Double = (2 * ph[k] - 1) * 0.06
                let third: Double = sin(2 * Double.pi * ph[k] * 3) * 0.02
                tone += saw + third
            }
            seed = seed &* 1_664_525 &+ 1_013_904_223
            let n = Double(Int32(bitPattern: seed)) / Double(Int32.max)
            let t = Double(i % Int(0.375 * rate)) / rate
            let hit: Double = n * exp(-t / 0.06) * 0.35
            let thump: Double = sin(2 * Double.pi * 55 * t) * exp(-t / 0.12) * 0.3
            let air: Double = KD.k2(i) * 0.02
            l[i] = Float(tone + hit + thump)
            r[i] = Float(tone * 0.9 + hit * 0.7 + thump + air)
        }
        return (l, r)
    }()
    @inline(__always) static func k2(_ i: Int) -> Double { sin(Double(i) * 2 * .pi * 660 / rate) }

    /// 1 kHz at −12 dBFS, both sides.
    static let sine: ([Float], [Float]) = {
        let l = (0..<count).map { Float(sin(Double($0) * 2 * .pi * 1000 / rate) * 0.25) }
        return (l, l)
    }()

    struct Shot { var rms: Double; var bands: [Double]; var env: [Double]; var side: Double; var windows: [[Double]] = [] }
    struct Tone { var wobbleCents: Double; var amDB: Double; var floor = -100.0 }

    /// Instruments and drum kits count `moment` (one note or one drum changing); effects don't
    /// (a moving delay shifts the comb of dry + wet in every window, which is not depth).
    static var countMoments = false

    /// The other controls' settings to try a quiet control against: every other control at its
    /// ends (a selector at each position, up to six), and all the wet / depth controls up at once.
    static func contexts(_ specs: [ParameterSpec], except id: ParameterID, wet: [ParameterID: Double]) -> [(String, [ParameterID: Double])] {
        var out: [(String, [ParameterID: Double])] = []
        if !wet.isEmpty { out.append(("wet controls up", wet)) }
        for o in specs where o.id != id && !o.label.contains("BYPASS") {
            let values: [Double] = o.stepNames.count > 1 ? (0..<min(6, o.stepNames.count)).map { o.minimum + Double($0) } : [o.minimum, o.maximum]
            for v in values where abs(v - o.defaultValue) > 1e-9 {
                let name = o.stepNames.count > 1 ? o.stepNames[Int(v - o.minimum)] : (v == o.maximum ? "max" : "min")
                out.append(("\(o.label) \(name)", [o.id: v]))
            }
        }
        return out
    }

    static func db(_ x: Double) -> Double { 10 * log10(max(x, 1e-12)) }

    /// Measures a render of `music` (skips the first half second).
    static func shot(_ l: [Float], _ r: [Float], skip: Double = 0.5) -> Shot {
        let start = Int(skip * rate)
        var e = 0.0, s = 0.0, m = 0.0
        for i in start..<l.count { let a = Double(l[i]), b = Double(r[i]); e += (a * a + b * b) / 2; s += (a - b) * (a - b) / 4; m += (a + b) * (a + b) / 4 }
        let n = Double(l.count - start)
        var bands: [Double] = []
        var fc = 40.0
        while fc < 16_000 {
            var bq = KDBiquad(bandpass: fc, q: 4.3)
            var be = 0.0
            for i in 0..<l.count { let y = bq.run(Double(l[i] + r[i]) * 0.5); if i >= start { be += y * y } }
            bands.append(db(be / n)); fc *= pow(2, 1.0 / 3)
        }
        let w = Int(0.005 * rate)
        var env: [Double] = []
        var i = start
        while i + w <= l.count { var a = 0.0; for k in i..<(i + w) { a += Double(l[k] * l[k] + r[k] * r[k]) / 2 }; env.append(db(a / Double(w))); i += w }
        // Octave bands in 100 ms windows: a change that lives in one moment (one drum, one note,
        // an attack) is not averaged away.
        let win = Int(0.1 * rate)
        var octaves: [KDBiquad] = []
        var f = 62.5
        while f < 16_000 { octaves.append(KDBiquad(bandpass: f, q: 1.4)); f *= 2 }
        var windows: [[Double]] = []
        var acc = [Double](repeating: 0, count: octaves.count)
        for i in 0..<l.count {
            let x = Double(l[i] + r[i]) * 0.5
            for b in octaves.indices { let y = octaves[b].run(x); acc[b] += y * y }
            if (i + 1) % win == 0 {
                if i >= start { windows.append(acc.map { db($0 / Double(win)) }) }
                acc = [Double](repeating: 0, count: octaves.count)
            }
        }
        return Shot(rms: db(e / n), bands: bands, env: env, side: db(s / n) - db(m / n), windows: windows)
    }

    /// Pitch and level wobble of a render of `sine`.
    static func tone(_ l: [Float], _ r: [Float]) -> Tone {
        let start = Int(0.5 * rate)
        let x = (0..<l.count).map { Double(l[$0] + r[$0]) * 0.5 }
        var crossings: [Double] = []
        for i in (start + 1)..<x.count where x[i - 1] < 0 && x[i] >= 0 { crossings.append(Double(i - 1) + x[i - 1] / (x[i - 1] - x[i])) }
        var cents: [Double] = []
        if crossings.count > 20 {
            // Frequency over 4-cycle windows (4 ms), so noise in single crossings averages out.
            for k in 4..<crossings.count { let f = 4 * rate / (crossings[k] - crossings[k - 4]); if f > 200 && f < 5000 { cents.append(1200 * log2(f / 1000)) } }
        }
        let w = Int(0.02 * rate)
        var lev: [Double] = []
        var i = start
        while i + w <= x.count { var a = 0.0; for k in i..<(i + w) { a += x[k] * x[k] }; lev.append(db(a / Double(w))); i += w }
        return Tone(wobbleCents: spread(cents), amDB: lev.allSatisfy { $0 < -100 } ? 0 : spread(lev))
    }
    /// What comes out with silence going in (dBFS RMS after the first half second, floored at −100).
    static func floor(_ l: [Float], _ r: [Float]) -> Double {
        let start = Int(0.5 * rate)
        var e = 0.0
        for i in start..<l.count { e += Double(l[i] * l[i] + r[i] * r[i]) / 2 }
        return max(-100, db(e / Double(l.count - start)))
    }
    static let silence: ([Float], [Float]) = ([Float](repeating: 0, count: count), [Float](repeating: 0, count: count))
    /// 5th to 95th percentile.
    static func spread(_ v: [Double]) -> Double {
        guard v.count > 4 else { return 0 }
        let s = v.sorted()
        return s[Int(Double(s.count - 1) * 0.95)] - s[Int(Double(s.count - 1) * 0.05)]
    }

    /// The change between two settings, one number per kind.
    struct Delta {
        var level = 0.0, tone = 0.0, envelope = 0.0, width = 0.0, wobble = 0.0, am = 0.0, floor = 0.0, moment = 0.0
        /// One "how much it changes" score: dB for the dB kinds, cents / 4 for pitch, a quarter
        /// of the change in what comes out with nothing going in (hiss, hum, self-oscillation).
        /// `moment`: the largest octave-band change in any 100 ms window (half weight).
        var score: Double { max(abs(level), tone, envelope, abs(width) * 0.5, wobble / 4, am, abs(floor) / 4, KD.countMoments ? moment / 2 : 0) }
        var text: String {
            var t = String(format: "lvl %+.1f  tone %.1f  env %.1f  moment %.1f dB", level, tone, envelope, moment)
            if abs(width) >= 0.5 { t += String(format: "  width %+.1f dB", width) }
            if wobble >= 0.5 { t += String(format: "  pitch %.1f ct", wobble) }
            if am >= 0.3 { t += String(format: "  AM %.1f dB", am) }
            if abs(floor) >= 0.5 { t += String(format: "  floor %+.1f dB", floor) }
            return t
        }
    }
    static func delta(_ a: (Shot, Tone), _ b: (Shot, Tone)) -> Delta {
        var d = Delta()
        d.level = b.0.rms - a.0.rms
        // Tone: the band shape with the level change taken out, so a gain knob counts once.
        let off = d.level
        d.tone = zip(a.0.bands, b.0.bands).map { abs(($1 - $0) - off) }.max() ?? 0
        let n = min(a.0.env.count, b.0.env.count)
        var ev = 0.0
        for k in 0..<n { ev += abs((b.0.env[k] - a.0.env[k]) - off) }
        d.envelope = n > 0 ? ev / Double(n) : 0
        d.width = b.0.side - a.0.side
        d.wobble = abs(b.1.wobbleCents - a.1.wobbleCents)
        d.am = abs(b.1.amDB - a.1.amDB)
        d.floor = b.1.floor - a.1.floor
        for (wa, wb) in zip(a.0.windows, b.0.windows) {
            for (x, y) in zip(wa, wb) where max(x, y) > -70 { d.moment = max(d.moment, abs(max(y, -90) - max(x, -90))) }
        }
        return d
    }
}

struct KDBiquad {
    var b0 = 0.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0, z1 = 0.0, z2 = 0.0
    init(bandpass f: Double, q: Double) {
        let w = 2 * Double.pi * f / KD.rate, al = sin(w) / (2 * q), a0 = 1 + al
        b0 = al / a0; b1 = 0; b2 = -al / a0; a1 = -2 * cos(w) / a0; a2 = (1 - al) / a0
    }
    mutating func run(_ x: Double) -> Double { let y = b0 * x + z1; z1 = b1 * x - a1 * y + z2; z2 = b2 * x - a2 * y; return y }
}
