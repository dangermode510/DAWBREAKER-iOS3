// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: DANGER FLUX (R FLUX)
//
// Real DSP in 128-frame blocks: every pedal changes the sound, the SLOT order really is the
// signal path, switching pedals, BYPASS and a new order never click, tempo sync follows the
// song, delay and reverb tails ring out and end, nothing blows up at any setting or sample rate,
// stereo behaves, the same state always sounds the same, the macros reach the sound, the
// generator keeps to its rules, and a saved state comes back exactly. Pure: also run on Linux
// by tools/flux/check.sh (`--cpu` prints the cost of each pedal and of all eight).

enum FluxSelfTest {
    static let block = 128

    /// Values with every pedal off, then `set` (ids).
    static func values(_ set: [String: Double], allOff: Bool = true) -> [Double] {
        var v = Flux.ix.defaults
        if allOff { for p in 0..<Flux.pedalCount { v[Flux.onIndex[p]] = 0 } }
        for (k, x) in set { v[Flux.ix[k]] = Flux.params[Flux.ix[k]].spec.clamped(x) }
        return v
    }

    /// Renders `seconds` of `signal` (frame → L, R); `changes` swap the values at given frames.
    static func render(_ v: [Double], seconds: Double, rate: Double = 48_000, dsp: FluxDSP = FluxDSP(),
                       changes: [(Int, [Double])] = [], signal: (Int) -> (Float, Float)) -> ([Float], [Float]) {
        let mailbox = KitMailbox(values: v)
        dsp.prepare(sampleRate: rate, maximumFrames: block)
        let total = Int(seconds * rate)
        var outL: [Float] = [], outR: [Float] = []
        outL.reserveCapacity(total); outR.reserveCapacity(total)
        let l = UnsafeMutablePointer<Float>.allocate(capacity: block), r = UnsafeMutablePointer<Float>.allocate(capacity: block)
        defer { l.deallocate(); r.deallocate() }
        var n = 0
        while n < total {
            let frames = min(block, total - n)
            for (at, vals) in changes where at >= n && at < n + frames { mailbox.publish(vals) }
            for i in 0..<frames { let s = signal(n + i); l[i] = s.0; r[i] = s.1 }
            let kv = mailbox.pull { dsp.take($0) }
            dsp.process(StereoBlock(left: l, right: r, frames: frames), kv)
            for i in 0..<frames { outL.append(l[i]); outR.append(r[i]) }
            n += frames
        }
        return (outL, outR)
    }

    /// Noise bursts over a 220 Hz tone (deterministic), a little different on each side.
    static func music(_ rate: Double = 48_000) -> (Int) -> (Float, Float) {
        { i in
            var x = UInt32(truncatingIfNeeded: i) &* 1_664_525 &+ 1_013_904_223
            x ^= x >> 13; x = x &* 1_274_126_177; x ^= x >> 16
            let noise = Float(x) / Float(UInt32.max) * 2 - 1
            let tone = 0.3 * Float(sin(2 * Double.pi * 220 * Double(i) / rate))
            let burst: Float = (i / Int(rate / 4)) % 2 == 0 ? 0.2 : 0.04
            return (tone + burst * noise, tone * 0.9 - burst * noise * 0.5)
        }
    }

    static func sine(_ hz: Double, _ amp: Float = 0.4, rate: Double = 48_000) -> (Int) -> (Float, Float) {
        { i in let s = amp * Float(sin(2 * Double.pi * hz * Double(i) / rate)); return (s, s) }
    }

    static func rms(_ x: ArraySlice<Float>) -> Float {
        guard !x.isEmpty else { return 0 }
        return sqrtf(x.reduce(0) { $0 + $1 * $1 } / Float(x.count))
    }

    /// RMS of a − b in dB below full scale.
    static func diffDB(_ a: [Float], _ b: [Float]) -> Float {
        var s: Float = 0
        for i in 0..<min(a.count, b.count) { let d = a[i] - b[i]; s += d * d }
        return 10 * log10f(max(s / Float(max(1, a.count)), 1e-30))
    }

    static func sane(_ x: [Float], limit: Float = 8) -> Bool { x.allSatisfy { $0.isFinite && abs($0) < limit } }

    /// The biggest jump from one sample to the next (a click shows as a jump far above the signal's own).
    static func maxStep(_ x: [Float], from: Int = 0) -> Float {
        var m: Float = 0
        for i in max(from, 1)..<x.count { m = max(m, abs(x[i] - x[i - 1])) }
        return m
    }

    static func run(_ check: (Bool, String) -> Void) {
        let was = ModuleClock.host
        let host = HostClockBox()
        ModuleClock.host = host
        defer { ModuleClock.host = was }
        pedals(check)
        order(check)
        switching(check)
        sync(check, host)
        tails(check)
        safety(check)
        stereo(check)
        macros(check)
        generator(check)
        recall(check)
    }

    // MARK: Pedals

    static let pedalSettings: [[String: Double]] = [
        ["flux.sat.on": 1, "flux.sat.drive": 18],
        ["flux.lofi.on": 1, "flux.lofi.rate": 4000, "flux.lofi.bits": 6],
        ["flux.tape.on": 1, "flux.tape.wow": 60, "flux.tape.drive": 9],
        ["flux.chorus.on": 1, "flux.chorus.depth": 70],
        ["flux.trem.on": 1, "flux.trem.depth": 90],
        ["flux.rev.on": 1, "flux.rev.mix": 100],
        ["flux.delay.on": 1, "flux.delay.mix": 60],
        ["flux.verb.on": 1, "flux.verb.mix": 60],
    ]

    static func pedals(_ check: (Bool, String) -> Void) {
        let dry = render(values([:]), seconds: 1, signal: music())
        check(diffDB(dry.0, (0..<48_000).map { music()($0).0 }) < -40, "R FLUX: every pedal off passes the sound through (\(diffDB(dry.0, (0..<48_000).map { music()($0).0 })) dB)")
        for p in 0..<Flux.pedalCount {
            let out = render(values(pedalSettings[p]), seconds: 1, signal: music())
            let d = diffDB(out.0, dry.0)
            check(d > -30 && sane(out.0) && sane(out.1), "R FLUX: \(Flux.pedalNames[p]) changes the sound (\(String(format: "%.1f", d)) dB) and stays bounded")
        }
        check(FluxDSP().latencySamples == 0, "R FLUX: no latency to report")
    }

    // MARK: Order

    static func order(_ check: (Bool, String) -> Void) {
        // SATURATION then DELAY (clean echoes of a driven sound) vs DELAY then SATURATION.
        var a = values(["flux.sat.on": 1, "flux.sat.drive": 30, "flux.sat.type": 3, "flux.delay.on": 1, "flux.delay.mix": 70,
                        "flux.delay.feedback": 60])
        var b = a
        var order = Array(0..<Flux.pedalCount)
        Flux.setOrder(order, into: &a)
        order = Flux.moved(order, from: Flux.delay, to: 0)
        check(order[0] == Flux.delay && order[1] == Flux.saturation && Set(order).count == 8, "R FLUX: moving a pedal keeps all eight once")
        Flux.setOrder(order, into: &b)
        let ra = render(a, seconds: 1, signal: sine(330)), rb = render(b, seconds: 1, signal: sine(330))
        check(diffDB(ra.0, rb.0) > -30, "R FLUX: the SLOT order is the signal path (\(diffDB(ra.0, rb.0)) dB apart)")
        check(Flux.order(from: b) == order, "R FLUX: the order reads back from SLOT 1 … 8")
        var broken = a
        broken[Flux.slot1] = 3; broken[Flux.slot1 + 1] = 3
        check(Flux.order(from: broken) == nil, "R FLUX: a repeated pedal is not an order")
        let rx = render(broken, seconds: 0.3, signal: sine(330))
        check(sane(rx.0), "R FLUX: a broken order plays in the standard order, no crash")
        // Changing the order while playing: faded, no click, and then the new order plays.
        var c = values(["flux.sat.on": 1, "flux.sat.drive": 24, "flux.delay.on": 1, "flux.delay.mix": 70, "flux.delay.feedback": 0,
                        "flux.delay.timeL": 100, "flux.delay.timeR": 100])
        var d = c
        Flux.setOrder(Array(0..<Flux.pedalCount), into: &c)
        Flux.setOrder(order, into: &d)
        let sw = render(c, seconds: 1, changes: [(24_000, d)], signal: sine(220, 0.3))
        let rc = render(c, seconds: 1, signal: sine(220, 0.3)), rd = render(d, seconds: 1, signal: sine(220, 0.3))
        let jump = maxStep(sw.0, from: 23_000), normal = max(maxStep(rc.0, from: 23_000), maxStep(rd.0, from: 23_000))
        check(jump < normal * 1.6 + 0.02, "R FLUX: a new order while playing does not click (\(jump) vs \(normal))")
        let after = Array(sw.0[36_000...])
        check(diffDB(after, Array(rd.0[36_000...])) < diffDB(after, Array(rc.0[36_000...])) - 10,
              "R FLUX: after the swap the new order plays")
    }

    // MARK: Switching

    static func switching(_ check: (Bool, String) -> Void) {
        let base = values(["flux.sat.on": 1, "flux.sat.drive": 20, "flux.delay.on": 1, "flux.delay.mix": 50])
        let steady = render(base, seconds: 1.2, signal: sine(220, 0.3))
        var changes: [(Int, [Double])] = []
        for k in 0..<20 {
            var v = base
            v[Flux.satOn] = Double(k % 2)
            v[Flux.delayOn] = Double((k / 2) % 2)
            changes.append((k * 2400 + 1000, v))
        }
        let flipped = render(base, seconds: 1.2, changes: changes, signal: sine(220, 0.3))
        let jump = maxStep(flipped.0), normal = maxStep(steady.0)
        check(jump < normal * 1.6 + 0.02, "R FLUX: rapid pedal switching does not click (\(jump) vs \(normal))")
        // A delay, reverse or reverb switched on mid-sound: its first echo fades in, never a step.
        let spaces: [(Int, [String: Double])] = [
            (Flux.delay, ["flux.delay.on": 1, "flux.delay.mix": 100, "flux.delay.timeL": 300, "flux.delay.timeR": 300]),
            (Flux.reverse, ["flux.rev.on": 1, "flux.rev.mix": 100]),
            (Flux.reverb, ["flux.verb.on": 1, "flux.verb.mix": 100]),
            (Flux.chorus, ["flux.chorus.on": 1, "flux.chorus.mix": 100]),
        ]
        for (pedal, set) in spaces {
            let onV = values(set)
            var offV = onV
            offV[Flux.onIndex[pedal]] = 0
            let x = render(offV, seconds: 1.5, changes: [(12_345, onV)], signal: sine(220, 0.3))
            let y = render(onV, seconds: 1.5, signal: sine(220, 0.3))
            let jump = maxStep(x.0, from: 12_000), normal = maxStep(y.0, from: 24_000)
            check(jump < normal * 1.6 + 0.02, "R FLUX: \(Flux.pedalNames[pedal]) switched on mid-sound starts without a click (\(jump) vs \(normal))")
        }
        // BYPASS: the input exactly, once faded.
        var by = base
        by[Flux.bypass] = 1
        let b = render(base, seconds: 0.6, changes: [(4800, by)], signal: sine(220, 0.3))
        let tail = Array(b.0[12_000...]), input = (12_000..<b.0.count).map { sine(220, 0.3)($0).0 }
        check(diffDB(tail, input) < -120, "R FLUX: BYPASS passes the input untouched")
        check(maxStep(b.0) < maxStep(steady.0) * 1.6 + 0.02, "R FLUX: BYPASS crossfades without a click")
        // Automation-speed knob moves: MIX and DRIVE jumping every block stay click-free.
        var moves: [(Int, [Double])] = []
        for k in 0..<200 {
            var v = base
            v[Flux.satDrive] = k % 2 == 0 ? 0 : 36
            v[Flux.mix] = k % 2 == 0 ? 20 : 100
            moves.append((k * 256, v))
        }
        let auto = render(base, seconds: 1.1, changes: moves, signal: sine(220, 0.3))
        check(sane(auto.0) && maxStep(auto.0) < 0.25, "R FLUX: knobs jumping every block glide without clicks (\(maxStep(auto.0)))")
    }

    // MARK: Tempo sync

    static func sync(_ check: (Bool, String) -> Void, _ host: HostClockBox) {
        func echoAt(_ tempo: Double, _ rate: Double) -> Int {
            host.tempo = tempo
            let v = values(["flux.delay.on": 1, "flux.delay.sync": 1, "flux.delay.divL": 8, "flux.delay.divR": 8,
                            "flux.delay.feedback": 0, "flux.delay.mix": 100, "flux.delay.mod": 0, "flux.delay.lowcut": 20,
                            "flux.delay.highcut": 20_000])
            let out = render(v, seconds: 1.2, rate: rate) { i in i == 1000 ? (1, 1) : (0, 0) }
            var best = 0
            for i in 1200..<out.0.count where abs(out.0[i]) > abs(out.0[best]) { best = i }
            return best - 1000
        }
        for (tempo, rate) in [(120.0, 48_000.0), (90.0, 44_100.0), (140.0, 96_000.0), (100.0, 88_200.0)] {
            let at = echoAt(tempo, rate), want = Int(60 / tempo * rate)
            check(abs(at - want) <= Int(rate * 0.002), "R FLUX: DELAY 1/4 synced at \(Int(tempo)) BPM, \(Int(rate)) Hz lands at \(at) (want \(want))")
        }
        host.tempo = 120
        // TREMOLO synced while the song plays: its cycle follows the beat.
        host.playing = true
        host.beat = 0
        let v = values(["flux.trem.on": 1, "flux.trem.sync": 1, "flux.trem.div": 8, "flux.trem.depth": 100, "flux.trem.wave": 2])
        let out = render(v, seconds: 1.0, signal: sine(1000, 0.5))
        host.playing = false
        // 1/4 at 120 BPM = 2 Hz: loud first half of each beat, quiet second half.
        let early = rms(out.0[2000..<10_000]), late = rms(out.0[14_000..<22_000])
        check(early > late * 3 || late > early * 3, "R FLUX: TREMOLO synced keeps time with the beat (\(early) / \(late))")
        // REVERSE synced: its grain follows the tempo.
        let rv = values(["flux.rev.on": 1, "flux.rev.sync": 1, "flux.rev.div": 8, "flux.rev.mix": 100])
        let rev = render(rv, seconds: 1.5) { i in i == 100 ? (1, 1) : (0, 0) }
        check(sane(rev.0) && rms(rev.0[0...]) > 0, "R FLUX: REVERSE synced plays the hit back reversed")
    }

    // MARK: Tails

    static func tails(_ check: (Bool, String) -> Void) {
        let dv = values(["flux.delay.on": 1, "flux.delay.feedback": 50, "flux.delay.mix": 100, "flux.delay.timeL": 250,
                         "flux.delay.timeR": 250, "flux.delay.mod": 0])
        let d = render(dv, seconds: 3, signal: { i in i < 2400 ? sine(440)(i) : (0, 0) })
        let e1 = rms(d.0[12_000..<14_400]), e3 = rms(d.0[36_000..<38_400]), last = rms(d.0[132_000...])
        check(e1 > 0.05 && e3 > 0.005 && e3 < e1 && last < e1 * 0.01, "R FLUX: DELAY echoes ring on after the sound and die away (\(e1) → \(e3) → \(last))")
        let rv = values(["flux.verb.on": 1, "flux.verb.decay": 2, "flux.verb.mix": 100])
        let r = render(rv, seconds: 6, signal: { i in i < 2400 ? sine(440)(i) : (0, 0) })
        let at05 = rms(r.0[24_000..<28_800]), at3 = rms(r.0[144_000..<148_800]), at55 = rms(r.0[264_000...])
        check(at05 > 1e-3 && at3 < at05 * 0.01 && at55 < 1e-5, "R FLUX: REVERB tail decays by its DECAY (\(at05) → \(at3) → \(at55))")
        // Noise rides the signal: an idle track goes fully silent (so the slot can sleep).
        let nv = values(["flux.tape.on": 1, "flux.tape.hiss": 100, "flux.lofi.on": 1, "flux.lofi.noise": 100])
        let nz = render(nv, seconds: 4, signal: { i in i < 24_000 ? music()(i) : (0, 0) })
        check(rms(nz.0[0..<24_000]) > 0.01 && rms(nz.0[150_000...]) < 1e-6, "R FLUX: HISS and NOISE stop when the sound stops (\(rms(nz.0[150_000...])))")
        check(Flux.tailSeconds >= Flux.maxDelayMs / 1000, "R FLUX: the slot waits at least a full delay time before sleeping")
    }

    // MARK: Safety

    static func safety(_ check: (Bool, String) -> Void) {
        // Everything on and pushed to the edge, at every sample rate.
        var hot: [String: Double] = [:]
        for p in 0..<Flux.pedalCount { hot[Flux.params[Flux.onIndex[p]].spec.id.rawValue] = 1 }
        hot["flux.chorus.feedback"] = 90; hot["flux.delay.feedback"] = 95; hot["flux.rev.feedback"] = 90
        hot["flux.verb.decay"] = 20; hot["flux.sat.drive"] = 36; hot["flux.input"] = 24
        hot["flux.warmth"] = 100; hot["flux.movement"] = 100; hot["flux.age"] = 100; hot["flux.space"] = 100; hot["flux.chaos"] = 100
        for rate in [44_100.0, 48_000.0, 88_200.0, 96_000.0] {
            let out = render(values(hot), seconds: 2, rate: rate, signal: music(rate))
            check(sane(out.0, limit: 16) && sane(out.1, limit: 16), "R FLUX: all eight at their limits stay finite and bounded at \(Int(rate)) Hz")
        }
        // Random settings: bounded, every time.
        var rng = FluxRandom(seed: 77)
        var ok = true
        for _ in 0..<12 {
            var v = Flux.ix.defaults
            for i in v.indices where i >= Flux.satOn || i < Flux.slot1 {
                let s = Flux.params[i].spec
                v[i] = s.clamped(s.minimum + (s.maximum - s.minimum) * Double(rng.unit()))
            }
            v[Flux.bypass] = 0
            let out = render(v, seconds: 0.5, signal: music())
            ok = ok && sane(out.0, limit: 16) && sane(out.1, limit: 16)
        }
        check(ok, "R FLUX: random settings never blow up")
        // DC: heavy bias leaves no offset.
        let dc = render(values(["flux.sat.on": 1, "flux.sat.bias": 100, "flux.sat.drive": 24]), seconds: 2, signal: sine(100))
        let mean = dc.0[48_000...].reduce(0, +) / Float(dc.0.count - 48_000)
        check(abs(mean) < 0.003, "R FLUX: SATURATION BIAS leaves no DC offset (\(mean))")
        // Silence in, silence out (nothing on but defaults): no noise or DC from nothing.
        let quiet = render(Flux.ix.defaults, seconds: 1, signal: { _ in (0, 0) })
        check(quiet.0.allSatisfy { abs($0) < 1e-6 }, "R FLUX: silence in is silence out")
    }

    // MARK: Stereo

    static func stereo(_ check: (Bool, String) -> Void) {
        let mono = sine(300, 0.3)
        let ch = render(values(["flux.chorus.on": 1, "flux.chorus.spread": 100, "flux.chorus.mix": 100]), seconds: 1, signal: mono)
        check(diffDB(ch.0, ch.1) > -40, "R FLUX: CHORUS SPREAD makes a mono source stereo")
        let narrow = render(values(["flux.delay.on": 1, "flux.delay.width": 0, "flux.delay.mix": 100, "flux.delay.timeL": 100,
                                    "flux.delay.timeR": 300]), seconds: 1, signal: mono)
        check(diffDB(narrow.0, narrow.1) < -100, "R FLUX: DELAY WIDTH 0 is mono")
        let tr = render(values(["flux.trem.on": 1, "flux.trem.phase": 180, "flux.trem.depth": 100, "flux.trem.rate": 2]), seconds: 1,
                        signal: sine(1000, 0.5))
        let lFirst = rms(tr.0[3000..<9000]), rFirst = rms(tr.1[3000..<9000])
        check(abs(lFirst - rFirst) > 0.1, "R FLUX: TREMOLO STEREO PHASE 180° moves the sides in opposition (\(lFirst) / \(rFirst))")
        let pan = render(values(["flux.trem.on": 1, "flux.trem.pan": 100, "flux.trem.depth": 100, "flux.trem.rate": 2]), seconds: 1,
                         signal: sine(1000, 0.5))
        // Power over 10 ms windows: steady while the sound moves from side to side.
        var powers: [Float] = []
        var balance: [Float] = []
        for w in stride(from: 4800, to: pan.0.count - 480, by: 480) {
            let pl = rms(pan.0[w..<w + 480]), pr = rms(pan.1[w..<w + 480])
            powers.append(pl * pl + pr * pr)
            balance.append(pl - pr)
        }
        let pMin = powers.min() ?? 0, pMax = powers.max() ?? 0
        let swing = (balance.max() ?? 0) - (balance.min() ?? 0)
        check(pMax < pMin * 1.6 && swing > 0.2, "R FLUX: AUTO-PAN moves the sound across at steady power (\(pMin)…\(pMax), swing \(swing))")
    }

    // MARK: Macros

    static func macros(_ check: (Bool, String) -> Void) {
        var all: [String: Double] = [:]
        for p in 0..<Flux.pedalCount { all[Flux.params[Flux.onIndex[p]].spec.id.rawValue] = 1 }
        let base = render(values(all), seconds: 1, signal: music())
        for m in ["warmth", "movement", "age", "space", "chaos"] {
            var v = all
            v["flux.\(m)"] = 100
            let out = render(values(v), seconds: 1, signal: music())
            check(diffDB(out.0, base.0) > -40 && sane(out.0), "R FLUX: \(m.uppercased()) changes the sound (\(diffDB(out.0, base.0)) dB)")
        }
        // AGE also works with no pedal on (it narrows the whole chain).
        let aged = render(values(["flux.age": 100]), seconds: 1, signal: music())
        let clean = render(values([:]), seconds: 1, signal: music())
        check(diffDB(aged.0, clean.0) > -30, "R FLUX: AGE narrows the sound even with every pedal off")
        // Same state, same sound (CHAOS and every noise come from SEED).
        var c = all
        c["flux.chaos"] = 100; c["flux.tape.hiss"] = 60; c["flux.lofi.noise"] = 60; c["flux.seed"] = 4242
        let a = render(values(c), seconds: 1, signal: music()), b = render(values(c), seconds: 1, signal: music())
        check(diffDB(a.0, b.0) < -200, "R FLUX: the same state plays back the same (CHAOS is seeded)")
        c["flux.seed"] = 4243
        let other = render(values(c), seconds: 1, signal: music())
        check(diffDB(a.0, other.0) > -60, "R FLUX: another SEED is another CHAOS")
    }

    // MARK: Generator

    static func generator(_ check: (Bool, String) -> Void) {
        let drums = 12, master = 13
        var inRange = true, orders = true, cores = true, styled = true, same = true
        for cat in 0..<Flux.categories.count {
            for seed in [1, 7, 99, 1234] {
                for intensity in [0.0, 50, 100] {
                    let g = FluxGenerator.generate(category: cat, intensity: intensity, seed: seed)
                    same = same && g == FluxGenerator.generate(category: cat, intensity: intensity, seed: seed)
                    let v = Flux.ix.values(from: g)
                    for (i, p) in Flux.params.enumerated() where abs(p.spec.clamped(v[i]) - v[i]) > 1e-9 { inRange = false }
                    orders = orders && Flux.order(from: v) != nil
                    for p in FluxGenerator.recipes[cat].core where v[Flux.onIndex[p]] < 0.5 { cores = false }
                    if cat == drums { styled = styled && [Flux.chorus, Flux.reverse, Flux.tremolo].allSatisfy { v[Flux.onIndex[$0]] < 0.5 } }
                    if cat == master {
                        styled = styled && [Flux.delay, Flux.reverse, Flux.tremolo, Flux.resampler].allSatisfy { v[Flux.onIndex[$0]] < 0.5 }
                    }
                    if v[Flux.delayOn] > 0.5 && v[Flux.verbOn] > 0.5 { styled = styled && v[Flux.delayMix] + v[Flux.verbMix] <= 80.001 }
                }
            }
        }
        check(same, "R FLUX GENERATOR: the same CATEGORY, INTENSITY and SEED give the same chain")
        check(inRange, "R FLUX GENERATOR: every generated value is inside its knob's range")
        check(orders, "R FLUX GENERATOR: every generated order has each pedal once")
        check(cores, "R FLUX GENERATOR: each style's core pedals are always on")
        check(styled, "R FLUX GENERATOR: style rules hold (no wobble on drums, gentle master, space under 80 %)")
        // INTENSITY pushes the amounts.
        var low = 0.0, high = 0.0
        for seed in 0..<20 {
            low += FluxGenerator.generate(category: 0, intensity: 0, seed: seed)["flux.sat.drive"] ?? 0
            high += FluxGenerator.generate(category: 0, intensity: 100, seed: seed)["flux.sat.drive"] ?? 0
        }
        check(high > low * 1.3, "R FLUX GENERATOR: more INTENSITY, more drive (\(low / 20) → \(high / 20) dB)")
        // Seeds vary the sound.
        let s1 = FluxGenerator.generate(category: 7, intensity: 50, seed: 1), s2 = FluxGenerator.generate(category: 7, intensity: 50, seed: 2)
        check(s1 != s2, "R FLUX GENERATOR: another SEED is another chain")
        // RANDOMIZE keeps the pedals on and their order.
        let cur = FluxGenerator.generate(category: 4, intensity: 60, seed: 5)
        let rnd = FluxGenerator.randomize(cur, category: 4, intensity: 60, seed: 6)
        let keepsOn = (0..<Flux.pedalCount).allSatisfy { p in
            let id = Flux.params[Flux.onIndex[p]].spec.id.rawValue
            return cur[id] == rnd[id]
        }
        let keepsOrder = (1...8).allSatisfy { cur["flux.slot\($0)"] == rnd["flux.slot\($0)"] }
        check(keepsOn && keepsOrder && cur != rnd, "R FLUX GENERATOR: RANDOMIZE keeps the pedals and order, changes the values")
        // The factory bank: 3 per style, unique names, each plays clean.
        let names = Set(FluxGenerator.factory.map(\.name))
        check(FluxGenerator.factory.count == Flux.categories.count * 3 && names.count == FluxGenerator.factory.count,
              "R FLUX GENERATOR: \(FluxGenerator.factory.count) factory chains, three per style, every name different")
        var clean = true
        for i in FluxGenerator.factory.indices {
            let v = Flux.ix.values(from: FluxGenerator.factoryValues(i))
            let out = render(v, seconds: 0.4, signal: music())
            clean = clean && sane(out.0, limit: 4) && sane(out.1, limit: 4) && rms(out.0[0...]) > 0.01
        }
        check(clean, "R FLUX GENERATOR: every factory chain plays, bounded")
        check(FluxGenerator.factoryValues(5)["flux.preset"] == 6, "R FLUX GENERATOR: a factory chain names itself in PRESET")
        let reset = FluxGenerator.initValues(keeping: ["flux.gencat": 3, "flux.intensity": 80, "flux.sat.drive": 30])
        check(reset["flux.gencat"] == 3 && reset["flux.sat.drive"] == 6, "R FLUX GENERATOR: RESET goes back to the defaults, keeps the style")
    }

    // MARK: Recall

    static func recall(_ check: (Bool, String) -> Void) {
        var g = FluxGenerator.generate(category: 2, intensity: 70, seed: 31)
        g["flux.slot1"] = Double(Flux.reverb); g["flux.slot8"] = Double(Flux.saturation)
        var state = KitState(values: g)
        state.extras.strings["userPreset"] = "Mine"
        let back = KitState.decoded(state.encoded())
        check(back == state, "R FLUX: the saved state reads back exactly")
        let a = render(Flux.ix.values(from: state.values), seconds: 0.5, signal: music())
        let b = render(Flux.ix.values(from: back?.values ?? [:]), seconds: 0.5, signal: music())
        check(diffDB(a.0, b.0) < -200, "R FLUX: a reopened song sounds exactly the same")
        // An older state missing new values loads with defaults (no crash, every value in range).
        let old = Flux.ix.values(from: ["flux.sat.drive": 12])
        check(old[Flux.satDrive] == 12 && old[Flux.verbMix] == 15, "R FLUX: missing values fall back to their defaults")
    }

    // MARK: CPU

    /// Percent of one core (48 kHz, 256-frame blocks): each pedal alone at MIX 100, all eight,
    /// and all eight with every macro up.
    static func cpu(seconds: Double = 4) -> [(String, Double)] {
        var rows: [(String, [String: Double])] = []
        for p in 0..<Flux.pedalCount {
            var s = pedalSettings[p]
            s["flux.\(Flux.pedalKeys[p]).mix"] = 100
            if p == Flux.chorus { s["flux.chorus.voices"] = 4 }
            rows.append((Flux.pedalNames[p], s))
        }
        var all: [String: Double] = ["flux.chorus.voices": 4]
        for p in 0..<Flux.pedalCount { all[Flux.params[Flux.onIndex[p]].spec.id.rawValue] = 1 }
        rows.append(("ALL EIGHT", all))
        var macros = all
        for m in ["warmth", "movement", "age", "space", "chaos"] { macros["flux.\(m)"] = 60 }
        rows.append(("ALL + MACROS", macros))
        rows.append(("ALL OFF", [:]))
        var out: [(String, Double)] = []
        let frames = 256, rate = 48_000.0
        let l = UnsafeMutablePointer<Float>.allocate(capacity: frames), r = UnsafeMutablePointer<Float>.allocate(capacity: frames)
        defer { l.deallocate(); r.deallocate() }
        for (name, set) in rows {
            var best = Double.infinity
            for _ in 0..<3 {
                let dsp = FluxDSP()
                let mailbox = KitMailbox(values: values(set))
                dsp.prepare(sampleRate: rate, maximumFrames: frames)
                let blocks = Int(seconds * rate) / frames
                var spent: UInt64 = 0
                var noise = UInt32(3)
                for _ in 0..<blocks {
                    for i in 0..<frames {
                        noise = noise &* 1_664_525 &+ 1_013_904_223
                        let x = Float(Int32(bitPattern: noise)) / Float(Int32.max) * 0.3
                        l[i] = x; r[i] = x * 0.8
                    }
                    let t0 = DispatchTime.now().uptimeNanoseconds
                    let kv = mailbox.pull { dsp.take($0) }
                    dsp.process(StereoBlock(left: l, right: r, frames: frames), kv)
                    spent += DispatchTime.now().uptimeNanoseconds - t0
                }
                best = min(best, Double(spent) / 1e9 / (Double(blocks * frames) / rate) * 100)
            }
            out.append((name, best))
        }
        return out
    }
}
