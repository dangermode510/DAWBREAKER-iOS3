// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: near-zero-latency stock plug-ins (R LATENCY)
//
// The zero-latency convolver must equal a plain convolution sample for sample from the very
// first sample (this is the check that proves vDSP's FFT scaling on the device), IR ROOM must
// answer the same block it is fed and report 0, REEL must stay under the Low Latency limit,
// and every plug-in that still delays (TUNE, VOXFORM) must report the delay it really has, so
// the slot's Dry/Wet lines up and its own MIX knob never combs.

@MainActor extension SelfTest {
    static func latencyRegressions(_ check: (Bool, String) -> Void) {
        convolverRegressions(check)
        stockLatencyRegressions(check)
        converoomImpulse(check)
    }

    /// CONVEROOM with its own impulse response (IR LOAD): a single echo 2400 samples late comes
    /// out 2400 samples after the dry, with no delay of its own; PRE DELAY moves it; a long
    /// impulse is cut at 6 s with a fade and scaled to unit energy; back to the rooms.
    static func converoomImpulse(_ check: (Bool, String) -> Void) {
        let rate = 48_000.0
        var ten = [Float](repeating: 0, count: Int(10 * rate))
        for i in ten.indices { ten[i] = Float(sin(Double(i) * 0.37)) * Float(exp(-Double(i) / rate)) }
        let cut = ConveroomModule.shaped(ten, ten, sampleRate: rate)
        let energy = cut.left.reduce(Float(0)) { $0 + $1 * $1 }
        check(cut.left.count == Int(6 * rate) && abs(cut.left.last ?? 1) < 1e-6 && abs(energy - 1) < 1e-3,
              "R LATENCY: CONVEROOM plays at most 6 s of an impulse, faded at the cut, at unit energy (\(cut.left.count), energy \(energy))")

        func run(_ pre: Double, kernels: Bool, clearAfter: Bool = false) -> [Float] {
            guard let d = EffectCatalog.descriptor(for: "danger.converoom"), let room = d.make() as? ConveroomModule else { return [] }
            room.prepare(sampleRate: rate, maximumFrames: 64)
            let params: [ParameterID: Double] = ["cr.predelay": pre, "cr.lowcut": 20, "cr.highcut": 20000]
            for spec in d.parameters { room.setParameter(spec.id, value: params[spec.id] ?? spec.defaultValue) }
            var echo = [Float](repeating: 0, count: 4800)
            echo[2400] = 1
            let k = ZeroLatencyKernel(impulse: echo)
            if kernels { room.useKernels((k, k), name: "echo") }
            room.reset()
            let l = UnsafeMutablePointer<Float>.allocate(capacity: 64), r = UnsafeMutablePointer<Float>.allocate(capacity: 64)
            defer { l.deallocate(); r.deallocate() }
            var out: [Float] = []
            var n = 0
            while n < 48_000 + 12_000 {
                if clearAfter && n == 6400 { room.useImpulse(file: nil) }
                for i in 0..<64 { let x: Float = n + i == 48_000 ? 1 : 0; l[i] = x; r[i] = x }
                room.process(StereoBlock(left: l, right: r, frames: 64))
                out.append(contentsOf: UnsafeBufferPointer(start: l, count: 64))
                n += 64
            }
            return out
        }
        func echoAt(_ out: [Float]) -> (at: Int, peak: Float, focus: Float) {
            guard out.count > 60_000 else { return (-1, 0, 0) }
            let wet = Array(out[48_100..<60_000])
            var at = 0
            for i in wet.indices where abs(wet[i]) > abs(wet[at]) { at = i }
            var inside: Float = 0, outside: Float = 0
            for i in wet.indices { if abs(i - at) <= 10 { inside += wet[i] * wet[i] } else { outside += wet[i] * wet[i] } }
            return (at + 100, wet[at], inside / max(inside + outside, 1e-12))
        }
        let plain = echoAt(run(0, kernels: true))
        check(abs(plain.at - 2400) <= 2 && abs(plain.peak) > 0.3 && plain.focus > 0.95,
              "R LATENCY: CONVEROOM's impulse plays its echo 2400 samples after the dry, on time (at \(plain.at), \(plain.peak), \(plain.focus) of the energy)")
        let late = echoAt(run(100, kernels: true))
        check(abs(late.at - 7200) <= 2, "R LATENCY: CONVEROOM's PRE DELAY 100 ms moves the impulse's echo 4800 samples (at \(late.at))")
        let rooms = echoAt(run(0, kernels: false))
        check(rooms.focus < 0.5, "R LATENCY: CONVEROOM without an impulse plays its room (spread, \(rooms.focus) in one place)")
        let back = echoAt(run(0, kernels: true, clearAfter: true))
        check(back.focus < 0.5, "R LATENCY: CONVEROOM goes back to its rooms when the impulse is cleared (\(back.focus) in one place)")
    }

    static func convolverRegressions(_ check: (Bool, String) -> Void) {
        var seed: UInt32 = 0xC0FFEE
        func rnd() -> Float { seed = seed &* 1_664_525 &+ 1_013_904_223; return Float(Int32(bitPattern: seed)) / Float(Int32.max) }
        var worst: Float = 0
        for len in [1, 40, 63, 300, 511, 900, 3000] {
            let h = (0..<len).map { _ in rnd() * 0.3 }
            let z = ZeroLatencyConvolver()
            z.load(impulse: h, maximumFrames: 128)
            let total = 4000
            let x = (0..<total).map { _ in rnd() }
            var y = [Float](repeating: 0, count: total)
            var pos = 0, k = 0
            let sizes = [7, 128, 1, 300, 33, 512, 64]       // odd blocks and blocks above the bound
            while pos < total {
                let n = min(sizes[k % sizes.count], total - pos); k += 1
                x.withUnsafeBufferPointer { xp in y.withUnsafeMutableBufferPointer { yp in
                    z.process(xp.baseAddress! + pos, yp.baseAddress! + pos, count: n) } }
                pos += n
            }
            var err: Float = 0, peak: Float = 0
            for t in 0..<total {
                var r: Float = 0
                for m in 0..<min(len, t + 1) { r += h[m] * x[t - m] }
                err = max(err, abs(r - y[t])); peak = max(peak, abs(r))
            }
            worst = max(worst, err / max(peak, 1e-9))
        }
        check(worst < 1e-3, "R LATENCY: the zero-latency convolver must equal a plain convolution from sample 0 (off by \(worst))")

        let pc = PartitionedConvolver(partition: 64)
        pc.load(impulse: [1])
        var at = -1, value: Float = 0
        for i in 0..<200 { let v = pc.process(i == 0 ? 1 : 0); if at < 0 && abs(v) > 0.5 { at = i; value = v } }
        check(at == pc.latency && abs(value - 1) < 1e-3, "R LATENCY: a partitioned convolver must answer \(pc.latency) samples late at unit gain (got \(at), \(value))")
    }

    /// Runs an impulse through a stock module (48 kHz, 64-frame blocks); returns the left output.
    private static func impulseResponse(_ typeID: String, _ params: [ParameterID: Double], frames: Int,
                                        configure: (AudioProcessor) -> Void = { _ in }) -> (AudioProcessor, [Float])? {
        guard let d = EffectCatalog.descriptor(for: typeID) else { return nil }
        let p = d.make()
        p.prepare(sampleRate: 48_000, maximumFrames: 64)
        configure(p)
        for spec in d.parameters { p.setParameter(spec.id, value: params[spec.id] ?? spec.defaultValue) }
        p.reset()       // snap the knobs to their values (no glide from the defaults)
        let l = UnsafeMutablePointer<Float>.allocate(capacity: 64), r = UnsafeMutablePointer<Float>.allocate(capacity: 64)
        defer { l.deallocate(); r.deallocate() }
        var out: [Float] = []
        var n = 0
        while n < frames {
            for i in 0..<64 { let x: Float = n + i == 0 ? 1 : 0; l[i] = x; r[i] = x }
            p.process(StereoBlock(left: l, right: r, frames: 64))
            out.append(contentsOf: UnsafeBufferPointer(start: l, count: 64))
            n += 64
        }
        return (p, out)
    }

    private static func loudest(_ x: [Float]) -> Int {
        var at = 0
        for i in x.indices where abs(x[i]) > abs(x[at]) { at = i }
        return at
    }

    static func stockLatencyRegressions(_ check: (Bool, String) -> Void) {
        // IR ROOM, all wet, no pre-delay: the early reflections arrive before the old 512-sample
        // convolver would have said anything, and the module reports no latency.
        if let (p, out) = impulseResponse("danger.irroom", ["irroom.mix": 100, "irroom.predelay": 0], frames: 1024) {
            let early = out[0..<500].reduce(Float(0)) { $0 + abs($1) }
            check(p.latencySamples == 0 && early > 1e-3, "R LATENCY: IR ROOM must report 0 and answer within the first block (early energy \(early))")
            check(!LowLatency.bypasses(latencySamples: p.latencySamples, limitMilliseconds: 5, sampleRate: 48_000),
                  "R LATENCY: Low Latency Mode must keep IR ROOM")
        } else { check(false, "R LATENCY: IR ROOM missing from the catalog") }

        // REEL with WOW and HISS off is a plain delay of exactly what it reports, under 5 ms.
        if let (p, out) = impulseResponse("danger.reel", ["reel.wow": 0, "reel.hiss": 0], frames: 512) {
            let at = loudest(out)
            check(p.latencySamples < 96 && abs(at - p.latencySamples) <= 4,
                  "R LATENCY: REEL must delay by what it reports, under 2 ms (reports \(p.latencySamples), peak at \(at))")
            check(!LowLatency.bypasses(latencySamples: p.latencySamples, limitMilliseconds: 5, sampleRate: 48_000),
                  "R LATENCY: Low Latency Mode must keep REEL")
        } else { check(false, "R LATENCY: REEL missing from the catalog") }

        // TUNE with nothing to correct: the shifted path and the MIX blend both land exactly at
        // the reported delay (a 50 % MIX is one impulse, not two).
        for mix in [100.0, 50.0] {
            if let (p, out) = impulseResponse("danger.tune", ["tune.amount": 0, "tune.mix": mix], frames: 2048) {
                let at = loudest(out)
                let elsewhere = out.indices.filter { abs($0 - at) > 2 }.map { abs(out[$0]) }.max() ?? 0
                check(at == p.latencySamples && p.latencySamples <= 520 && elsewhere < 0.05,
                      "R LATENCY: TUNE (MIX \(Int(mix))) must answer once, at its reported \(p.latencySamples) (peak at \(at), stray \(elsewhere))")
            } else { check(false, "R LATENCY: TUNE missing from the catalog") }
        }

        // TUNE's low-latency path (LATENCY LOW): with nothing to correct it is one impulse at
        // its reported delay, well inside Low Latency Mode's 5 ms, so monitoring keeps it.
        let low: (AudioProcessor) -> Void = { ($0 as? TuneModule)?.latencyChoice = 1 }
        for mix in [100.0, 50.0] {
            if let (p, out) = impulseResponse("danger.tune", ["tune.amount": 0, "tune.mix": mix], frames: 1024, configure: low) {
                let at = loudest(out)
                let elsewhere = out.indices.filter { abs($0 - at) > 2 }.map { abs(out[$0]) }.max() ?? 0
                check(at == p.latencySamples && elsewhere < 0.05,
                      "R LATENCY: TUNE LOW (MIX \(Int(mix))) must answer once, at its reported \(p.latencySamples) (peak at \(at), stray \(elsewhere))")
                check(!LowLatency.bypasses(latencySamples: p.latencySamples, limitMilliseconds: 5, sampleRate: 48_000),
                      "R LATENCY: Low Latency Mode must keep TUNE LOW (reports \(p.latencySamples))")
            } else { check(false, "R LATENCY: TUNE missing from the catalog") }
        }
        // AUTO follows monitoring: low while the track is monitored with Low Latency Mode on,
        // the studio path otherwise; STUDIO stays studio even when monitored.
        if let d = EffectCatalog.descriptor(for: "danger.tune"), let t = d.make() as? TuneModule {
            t.prepare(sampleRate: 48_000, maximumFrames: 64)
            let studio = t.latencySamples
            t.lowLatencyWanted = true
            let auto = t.latencySamples
            t.latencyChoice = 2
            let forced = t.latencySamples
            check(auto < 48 && studio > 240 && forced == studio,
                  "R LATENCY: TUNE AUTO must go low only while monitored (studio \(studio), monitored \(auto), STUDIO \(forced))")
        }
        tuneLowCorrection(check)

        // VOXFORM at FORMANT 0, MIX 50: dry and shifted paths line up.
        if let (p, out) = impulseResponse("danger.voxform", ["voxform.formant": 0, "voxform.mix": 50], frames: 2048) {
            let at = loudest(out)
            let elsewhere = out.indices.filter { abs($0 - at) > 2 }.map { abs(out[$0]) }.max() ?? 0
            check(at == p.latencySamples && elsewhere < 0.05,
                  "R LATENCY: VOXFORM must answer once, at its reported \(p.latencySamples) (peak at \(at), stray \(elsewhere))")
        } else { check(false, "R LATENCY: VOXFORM missing from the catalog") }
    }
    /// TUNE LOW corrects in 64-frame blocks: a voice-like tone 40 cents sharp or flat of A4
    /// (C major, hard tune) comes out at 440 Hz and the level holds.
    static func tuneLowCorrection(_ check: (Bool, String) -> Void) {
        for off: Float in [40, -40] { tuneLowCorrection(cents: off, check) }
    }

    private static func tuneLowCorrection(cents off: Float, _ check: (Bool, String) -> Void) {
        guard let d = EffectCatalog.descriptor(for: "danger.tune") else { return }
        let p = d.make()
        p.prepare(sampleRate: 48_000, maximumFrames: 64)
        (p as? TuneModule)?.latencyChoice = 1
        for spec in d.parameters { p.setParameter(spec.id, value: spec.defaultValue) }
        p.setParameter("tune.speed", value: 0); p.setParameter("tune.followkey", value: 0)
        p.reset()
        let rate: Float = 48_000, hz: Float = 440 * powf(2, off / 1200)
        let total = 48_000
        var input = [Float](repeating: 0, count: total), out = [Float](repeating: 0, count: total)
        for i in 0..<total {
            let ph = 2 * Float.pi * hz * Float(i) / rate
            input[i] = 0.4 * sinf(ph) + 0.15 * sinf(2 * ph) + 0.08 * sinf(3 * ph)
        }
        let l = UnsafeMutablePointer<Float>.allocate(capacity: 64), r = UnsafeMutablePointer<Float>.allocate(capacity: 64)
        defer { l.deallocate(); r.deallocate() }
        var n = 0
        while n < total {
            for i in 0..<64 { l[i] = input[n + i]; r[i] = input[n + i] }
            p.process(StereoBlock(left: l, right: r, frames: 64))
            for i in 0..<64 { out[n + i] = l[i] }
            n += 64
        }
        // Average pitch over the last half second from the fundamental's rising zero crossings
        // (the fundamental dominates this tone), interpolated between samples.
        func pitch(_ x: [Float], from: Int) -> Float {
            var first: Float = -1, last: Float = 0, count = 0
            for i in max(1, from)..<x.count where x[i - 1] < 0 && x[i] >= 0 {
                let t = Float(i - 1) + x[i - 1] / (x[i - 1] - x[i])
                if first < 0 { first = t } else { count += 1 }
                last = t
            }
            return count > 0 ? Float(count) / ((last - first) / rate) : 0
        }
        let got = pitch(out, from: total / 2)
        let cents = 1200 * log2f(max(got, 1) / 440)
        let rms = { (x: ArraySlice<Float>) -> Float in sqrtf(x.reduce(0) { $0 + $1 * $1 } / Float(x.count)) }
        let gain = rms(out[(total / 2)...]) / rms(input[(total / 2)...])
        check(abs(cents) < 5, "R LATENCY: TUNE LOW must land an A \(Int(off)) cents out on 440 Hz in 64-frame blocks (got \(got) Hz, \(cents) cents)")
        check(gain > 0.85 && gain < 1.15, "R LATENCY: TUNE LOW must keep the level (gain \(gain))")
    }
}
