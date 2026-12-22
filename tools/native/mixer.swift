// R NATIVE, mixer channel strip (Native/MixerStrip.cpp) against the Swift it replaced.
// The reference functions below are ChannelNode's per-sample loops exactly as they were in
// Engine/AudioGraph.swift before the move (input trim, the three fader/pan loops, the gliding
// send), working on the same SmoothedValue and ChannelTelemetry. They are frozen here as the
// definition of the sound: the C++ must give the same bits for every sample, meter sum and glide.
import Foundation

typealias ParameterID = String   // the one app type AudioProcessor.swift needs from Catalog/

// MARK: The Swift reference (verbatim loops, state passed in instead of read from the node)

private func balanceGainsRef(_ p: Float) -> (Float, Float) {
    guard p != 0 else { return (1, 1) }
    let distance = min(abs(p), 1)
    let far = sinf((1 - distance) * 0.25 * .pi) * 1.41421356
    return p < 0 ? (1, far) : (far, 1)
}

private func trimRef(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ frames: Int, _ trim: inout SmoothedValue) {
    for i in 0..<frames {
        let g = trim.step()
        l[i] *= g
        r[i] *= g
    }
}

/// A final class like ChannelNode, so the loops pay what they paid there (stored-property access
/// on an object every sample).
private final class StripRef {
    var fader = SmoothedValue(1), audible = SmoothedValue(1), pan = SmoothedValue(0), stereoWidth = SmoothedValue(1)
    var telemetry = ChannelTelemetry()

    func faderAndPan(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ frames: Int,
                     stereoPan: Bool, usePan: Bool, ramp: UnsafeMutablePointer<Float>, keep: Bool) {
        if stereoPan && usePan {
            for i in 0..<frames {
                telemetry.accumulatePre(l[i], r[i])
                let g = fader.step() * audible.step()
                if keep { ramp[i] = g }
                let p = pan.step(), w = stereoWidth.step()
                let pl = min(max(p - w, -1), 1), pr = min(max(p + w, -1), 1)
                let al = (pl + 1) * 0.25 * Float.pi, ar = (pr + 1) * 0.25 * Float.pi
                let x = l[i] * g, y = r[i] * g
                let a = x * cosf(al) + y * cosf(ar)
                let b = x * sinf(al) + y * sinf(ar)
                l[i] = a
                r[i] = b
                telemetry.accumulate(a, b)
            }
        } else if pan.isSettled || !usePan {
            let (gL, gR) = usePan ? balanceGainsRef(pan.current) : (Float(1), Float(1))
            for i in 0..<frames {
                telemetry.accumulatePre(l[i], r[i])
                let g = fader.step() * audible.step()
                if keep { ramp[i] = g }
                let a = l[i] * g * gL
                let b = r[i] * g * gR
                l[i] = a
                r[i] = b
                telemetry.accumulate(a, b)
            }
        } else {
            for i in 0..<frames {
                telemetry.accumulatePre(l[i], r[i])
                let g = fader.step() * audible.step()
                if keep { ramp[i] = g }
                let (gL, gR) = balanceGainsRef(pan.step())
                let a = l[i] * g * gL
                let b = r[i] * g * gR
                l[i] = a
                r[i] = b
                telemetry.accumulate(a, b)
            }
        }
    }
}

private func sendRef(_ l: UnsafePointer<Float>, _ r: UnsafePointer<Float>, _ tl: UnsafeMutablePointer<Float>, _ tr: UnsafeMutablePointer<Float>,
                     _ frames: Int, _ level: inout SmoothedValue, open: Float, ramp: UnsafePointer<Float>?, scale: Float) {
    if let ramp {
        for i in 0..<frames {
            let g = level.step() * open * ramp[i]
            tl[i] += l[i] * g
            tr[i] += r[i] * g
        }
    } else {
        for i in 0..<frames {
            let g = level.step() * open * scale
            tl[i] += l[i] * g
            tr[i] += r[i] * g
        }
    }
}

// MARK: The native calls, as ChannelNode makes them

private final class StripNative {
    var fader = SmoothedValue(1), audible = SmoothedValue(1), pan = SmoothedValue(0), stereoWidth = SmoothedValue(1)
    var telemetry = ChannelTelemetry()

    func faderAndPan(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ frames: Int,
                     stereoPan: Bool, usePan: Bool, ramp: UnsafeMutablePointer<Float>, keep: Bool) {
        let mode: Int32 = !usePan ? Int32(DAW_PAN_NONE) : stereoPan ? Int32(DAW_PAN_STEREO)
            : pan.isSettled ? Int32(DAW_PAN_BALANCE_REST) : Int32(DAW_PAN_BALANCE_MOVING)
        var f = fader.glide, a = audible.glide, p = pan.glide, w = stereoWidth.glide
        var meter = telemetry.stripMeter
        daw_strip_fader_pan(l, r, frames, mode, &f, &a, &p, &w, keep ? ramp : nil, &meter)
        fader.glide = f; audible.glide = a; pan.glide = p; stereoWidth.glide = w
        telemetry.stripMeter = meter
    }
}

// MARK: Checks

private func same(_ a: SmoothedValue, _ b: SmoothedValue) -> Bool {
    let x = a.state, y = b.state
    return x.current.bitPattern == y.current.bitPattern && x.target.bitPattern == y.target.bitPattern
        && x.coefficient.bitPattern == y.coefficient.bitPattern && x.settled == y.settled
}

private func same(_ a: ChannelTelemetry, _ b: ChannelTelemetry) -> Bool {
    let x = a.stripMeter, y = b.stripMeter
    return [x.prePeakLeft, x.prePeakRight, x.peakLeft, x.peakRight, x.sumSquares, x.sumSquaresLeft, x.sumSquaresRight].map(\.bitPattern)
        == [y.prePeakLeft, y.prePeakRight, y.peakLeft, y.peakRight, y.sumSquares, y.sumSquaresLeft, y.sumSquaresRight].map(\.bitPattern)
        && x.sampleCount == y.sampleCount
}

private func bitsEqual(_ a: UnsafePointer<Float>, _ b: UnsafePointer<Float>, _ n: Int) -> Bool {
    for i in 0..<n where a[i].bitPattern != b[i].bitPattern { return false }
    return true
}

/// Moves on the fader, mute, pan and width every few blocks (glides start and land mid-block,
/// pan crosses the centre and goes past the hard sides), the same for both sides.
private struct Mover {
    var rng = AudioRandom(seed: 0xFADE)
    let pans: [Double] = [0, -0.3, 0.5, 1, -1, 0, 0.02, -1.4, 0.8, 0]
    var k = 0
    mutating func next() -> (fader: Double?, mute: Bool?, pan: Double?, width: Double?) {
        k += 1
        let f: Double? = k % 3 == 0 ? Double(rng.bipolar() + 1) : nil           // 0…2 (to +6 dB)
        let m: Bool? = k % 11 == 0 ? (k % 22 == 0) : nil
        let p: Double? = k % 5 == 0 ? pans[(k / 5) % pans.count] : nil
        let w: Double? = k % 7 == 0 ? Double(rng.bipolar()) : nil
        return (f, m, p, w)
    }
}

private func configure(_ v: inout SmoothedValue, _ seconds: Double) { v.configure(smoothingSeconds: seconds, sampleRate: 48_000) }

func mixerChecks() {
    let maxBlock = 1_024
    let ramp1 = UnsafeMutablePointer<Float>.allocate(capacity: maxBlock), ramp2 = UnsafeMutablePointer<Float>.allocate(capacity: maxBlock)
    let modes: [(String, Bool, Bool)] = [("Balance", false, true), ("Stereo Pan", true, true), ("pan bypassed", false, false)]
    for (name, left, right) in signals() {
        for (modeName, stereo, usePan) in modes {
            let ref = StripRef(), nat = StripNative()
            for s in [0.02, 0.01, 0.02, 0.02].enumerated() {
                switch s.offset {
                case 0: configure(&ref.fader, s.element); configure(&nat.fader, s.element)
                case 1: configure(&ref.audible, s.element); configure(&nat.audible, s.element)
                case 2: configure(&ref.pan, s.element); configure(&nat.pan, s.element)
                default: configure(&ref.stereoWidth, s.element); configure(&nat.stereoWidth, s.element)
                }
            }
            var trimRefV = SmoothedValue(1), trimNatV = SmoothedValue(1)
            configure(&trimRefV, 0.02); configure(&trimNatV, 0.02)
            var a = left, b = right, c = left, d = right
            var mover = Mover()
            var ok = true, firstDiff = -1, at = 0, k = 0
            a.withUnsafeMutableBufferPointer { ap in b.withUnsafeMutableBufferPointer { bp in
            c.withUnsafeMutableBufferPointer { cp in d.withUnsafeMutableBufferPointer { dp in
                while at < frames {
                    let n = min(blockSizes[k % blockSizes.count], frames - at)
                    let mv = mover.next()
                    if let f = mv.fader { ref.fader.set(f); nat.fader.set(f) }
                    if let m = mv.mute { ref.audible.set(m ? 0 : 1); nat.audible.set(m ? 0 : 1) }
                    if let p = mv.pan { ref.pan.set(p); nat.pan.set(p) }
                    if let w = mv.width { ref.stereoWidth.set(w); nat.stereoWidth.set(w) }
                    if k % 4 == 0 { let t = Double(k % 8 == 0 ? 2 : 0.5); trimRefV.set(t); trimNatV.set(t) }
                    let keep = k % 2 == 0
                    let l1 = ap.baseAddress! + at, r1 = bp.baseAddress! + at, l2 = cp.baseAddress! + at, r2 = dp.baseAddress! + at
                    trimRef(l1, r1, n, &trimRefV)
                    var g = trimNatV.glide; daw_strip_trim(l2, r2, n, &g); trimNatV.glide = g
                    ref.faderAndPan(l1, r1, n, stereoPan: stereo, usePan: usePan, ramp: ramp1, keep: keep)
                    nat.faderAndPan(l2, r2, n, stereoPan: stereo, usePan: usePan, ramp: ramp2, keep: keep)
                    let blockOK = bitsEqual(l1, l2, n) && bitsEqual(r1, r2, n) && (!keep || bitsEqual(ramp1, ramp2, n))
                        && same(ref.fader, nat.fader) && same(ref.audible, nat.audible) && same(ref.pan, nat.pan)
                        && same(ref.stereoWidth, nat.stereoWidth) && same(ref.telemetry, nat.telemetry) && same(trimRefV, trimNatV)
                    if !blockOK && ok { ok = false; firstDiff = at }
                    at += n; k += 1
                }
            } } } }
            check(ok, "mixer strip \(name), \(modeName): trim, fader, mute, pan, meters and glides bit-identical" + (ok ? "" : " (first difference in the block at frame \(firstDiff))"))
        }
        // Sends: a gliding level, at a fixed scale and following a fader ramp.
        for useRamp in [false, true] {
            var lvRef = SmoothedValue(0), lvNat = SmoothedValue(0)
            configure(&lvRef, 0.02); configure(&lvNat, 0.02)
            var t1L = [Float](repeating: 0, count: frames), t1R = t1L, t2L = t1L, t2R = t1L
            var rampVals = [Float](repeating: 0, count: maxBlock)
            var rng = AudioRandom(seed: 0x5E9D)
            var ok = true, at = 0, k = 0
            left.withUnsafeBufferPointer { lp in right.withUnsafeBufferPointer { rp in
            t1L.withUnsafeMutableBufferPointer { a in t1R.withUnsafeMutableBufferPointer { b in
            t2L.withUnsafeMutableBufferPointer { c in t2R.withUnsafeMutableBufferPointer { d in
            rampVals.withUnsafeMutableBufferPointer { rv in
                while at < frames {
                    let n = min(blockSizes[k % blockSizes.count], frames - at)
                    if k % 3 == 0 { let v = Double(rng.bipolar() + 1) / 2; lvRef.set(v); lvNat.set(v) }
                    for i in 0..<n { rv[i] = 0.5 + 0.5 * sinf(Float(at + i) * 0.001) }
                    let open: Float = k % 13 == 0 ? 0 : 1
                    let rp2: UnsafePointer<Float>? = useRamp ? UnsafePointer(rv.baseAddress!) : nil
                    sendRef(lp.baseAddress! + at, rp.baseAddress! + at, a.baseAddress! + at, b.baseAddress! + at, n, &lvRef, open: open, ramp: rp2, scale: 0.7)
                    var g = lvNat.glide
                    daw_send_add(lp.baseAddress! + at, rp.baseAddress! + at, c.baseAddress! + at, d.baseAddress! + at, n, &g, open, rp2, 0.7)
                    lvNat.glide = g
                    if !(bitsEqual(a.baseAddress! + at, c.baseAddress! + at, n) && bitsEqual(b.baseAddress! + at, d.baseAddress! + at, n) && same(lvRef, lvNat)) { ok = false }
                    at += n; k += 1
                }
            } } } } } } }
            check(ok, "send \(name), \(useRamp ? "following the fader" : "fixed scale"): bit-identical")
        }
    }
    mixerTimings()
}

/// % of one core at 48 kHz, 256-frame stereo blocks with everything gliding (the case these
/// paths run in). The Swift side is the reference above on an object, as it ran on ChannelNode.
private func mixerTimings() {
    let n = 256, reps = 40_000
    let l = UnsafeMutablePointer<Float>.allocate(capacity: n), r = UnsafeMutablePointer<Float>.allocate(capacity: n)
    let tl = UnsafeMutablePointer<Float>.allocate(capacity: n), tr = UnsafeMutablePointer<Float>.allocate(capacity: n)
    let ramp = UnsafeMutablePointer<Float>.allocate(capacity: n)
    tl.initialize(repeating: 0, count: n); tr.initialize(repeating: 0, count: n)
    var rng = AudioRandom(seed: 3)
    let srcL = (0..<n).map { _ in rng.bipolar() * 0.5 }, srcR = (0..<n).map { _ in rng.bipolar() * 0.5 }
    /// Best of seven rounds each, the two sides taking turns (so a busy moment on the machine
    /// hits both alike).
    func race(_ a: (Int) -> Void, _ b: (Int) -> Void) -> (Double, Double) {
        var best = (Double.infinity, Double.infinity)
        for _ in 0..<7 {
            for side in 0..<2 {
                let t0 = DispatchTime.now().uptimeNanoseconds
                for k in 0..<reps {
                    l.update(from: srcL, count: n); r.update(from: srcR, count: n)
                    if side == 0 { a(k) } else { b(k) }
                }
                let t = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e9 / (Double(reps * n) / 48_000) * 100
                if side == 0 { best.0 = min(best.0, t) } else { best.1 = min(best.1, t) }
            }
        }
        return best
    }
    /// A new target every block: the glide never lands (automation, a hand on the fader).
    func glides(_ fader: inout SmoothedValue, _ pan: inout SmoothedValue, _ width: inout SmoothedValue, _ k: Int, _ panMoves: Bool) {
        fader.set(k % 2 == 0 ? 0.5 : 1.5)
        if panMoves || k == 0 { pan.set(k % 2 == 0 ? -0.4 : 0.4) }
        width.set(k % 2 == 0 ? 0.3 : 0.9)
    }
    for (name, stereo, panMoves) in [("Balance, fader moving (automation)", false, false), ("Balance, fader and pan moving", false, true),
                                     ("Stereo Pan, fader, pan and width moving", true, true)] {
        let ref = StripRef(), nat = StripNative()
        for v in [\StripRef.fader, \StripRef.pan, \StripRef.stereoWidth, \StripRef.audible] { configure(&ref[keyPath: v], 0.02) }
        for v in [\StripNative.fader, \StripNative.pan, \StripNative.stereoWidth, \StripNative.audible] { configure(&nat[keyPath: v], 0.02) }
        let (sw, cc) = race({ k in
            glides(&ref.fader, &ref.pan, &ref.stereoWidth, k, panMoves)
            ref.faderAndPan(l, r, n, stereoPan: stereo, usePan: true, ramp: ramp, keep: true)
        }, { k in
            glides(&nat.fader, &nat.pan, &nat.stereoWidth, k, panMoves)
            nat.faderAndPan(l, r, n, stereoPan: stereo, usePan: true, ramp: ramp, keep: true)
        })
        print(String(format: "Mixer strip %@, %% of one core at 48 kHz: Swift %.3f %%, C++ %.3f %%", name, sw, cc))
        check(cc <= sw * 1.05, "mixer strip \(name): C++ no slower than Swift")
    }
    var lvRef = SmoothedValue(0), lvNat = SmoothedValue(0)
    configure(&lvRef, 0.02); configure(&lvNat, 0.02)
    for i in 0..<n { ramp[i] = 0.9 }
    let (sw, cc) = race({ k in lvRef.set(k % 2 == 0 ? 0.2 : 0.8); sendRef(l, r, tl, tr, n, &lvRef, open: 1, ramp: ramp, scale: 1) }, { k in
        lvNat.set(k % 2 == 0 ? 0.2 : 0.8)
        var g = lvNat.glide; daw_send_add(l, r, tl, tr, n, &g, 1, ramp, 1); lvNat.glide = g
    })
    print(String(format: "Gliding Post Fader send, %% of one core at 48 kHz: Swift %.3f %%, C++ %.3f %%", sw, cc))
    check(cc <= sw * 1.05, "gliding send: C++ no slower than Swift")
}
