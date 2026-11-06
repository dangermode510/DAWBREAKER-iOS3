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
    private static func impulseResponse(_ typeID: String, _ params: [ParameterID: Double], frames: Int) -> (AudioProcessor, [Float])? {
        guard let d = EffectCatalog.descriptor(for: typeID) else { return nil }
        let p = d.make()
        p.prepare(sampleRate: 48_000, maximumFrames: 64)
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

        // VOXFORM at FORMANT 0, MIX 50: dry and shifted paths line up.
        if let (p, out) = impulseResponse("danger.voxform", ["voxform.formant": 0, "voxform.mix": 50], frames: 2048) {
            let at = loudest(out)
            let elsewhere = out.indices.filter { abs($0 - at) > 2 }.map { abs(out[$0]) }.max() ?? 0
            check(at == p.latencySamples && elsewhere < 0.05,
                  "R LATENCY: VOXFORM must answer once, at its reported \(p.latencySamples) (peak at \(at), stray \(elsewhere))")
        } else { check(false, "R LATENCY: VOXFORM missing from the catalog") }
    }
}
