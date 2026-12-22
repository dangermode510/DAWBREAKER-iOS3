// R NATIVE, reverb rooms (Native/Reverb.cpp): the early reflections and the eight-line FDN tail
// that every ReverbBase module (AMBIENCE, HALL, ROOM, STUDIO, DIGITAL, GATED, INVERSE, CONVEROOM)
// runs, against the Swift they replaced, frozen below as it was (FDNReverb and EarlyReflections
// from Catalog/Modules/FXKit2.swift before the move). Both get the same settings, changing between
// uneven blocks (size and pre-delay gliding, decay, diffusion, damping, modulation, freeze); every
// output sample must match bit for bit.
import Foundation

// MARK: The Swift reference (as it was before the move)

final class RefFDN {
    static let baseMs: [Double] = [29.7, 37.1, 41.1, 43.7, 53.3, 59.9, 67.1, 73.3]
    private static let diffMs: [Double] = [4.7, 3.6, 12.7, 9.3]
    // Everything lives in raw buffers allocated in prepare: the per-sample loop touches no
    // arrays of objects (no reference counting, no bounds checks on the audio thread).
    private var mem: UnsafeMutablePointer<Float>?
    private var memCount = 0
    // Line and diffuser positions in raw memory too (arrays cost a uniqueness check per write):
    // per line start, cap, wr (3 × 8), then per diffuser dStart, dLen, dIdx (3 × 4).
    private let pos: UnsafeMutablePointer<Int>
    private var start: UnsafeMutablePointer<Int> { pos }
    private var cap: UnsafeMutablePointer<Int> { pos + 8 }
    private var wr: UnsafeMutablePointer<Int> { pos + 16 }
    private var dStart: UnsafeMutablePointer<Int> { pos + 24 }
    private var dLen: UnsafeMutablePointer<Int> { pos + 28 }
    private var dIdx: UnsafeMutablePointer<Int> { pos + 32 }
    private var dFb: (Float, Float, Float, Float) = (0.43, 0.43, 0.36, 0.36)
    private let pre = DelayLine()
    private var st: UnsafeMutablePointer<Float>   // per line: lp, low, gHi, gLo, o, baseLen (6 × 8)
    private var fs: Float = 48000
    private var modPhase: Float = 0
    private var lowCoef: Float = 0.04
    // Settings (set from the module's update; glided where they move the sound).
    var size = Glide(1)          // 0.1 … 3 × the base lengths
    var preDelay = Glide(0)      // samples
    var dampCoef: Float = 0.3    // one-pole low-pass in the loop: 0 = open … 0.95 = dark
    var modDepth: Float = 0      // samples
    var modRate: Float = 0.5     // Hz
    var freeze = false
    private var rt60: Float = 2, lowMult: Float = 1

    init() {
        st = .allocate(capacity: 48); st.initialize(repeating: 0, count: 48)
        pos = .allocate(capacity: 36); pos.initialize(repeating: 0, count: 36)
        for i in 0..<8 { pos[8 + i] = 1 }
        for i in 0..<4 { pos[28 + i] = 1 }
    }
    deinit { mem?.deallocate(); st.deallocate(); pos.deallocate() }

    func prepare(sampleRate: Double, maxSize: Double = 3) {
        fs = Float(sampleRate)
        var total = 0
        for i in 0..<8 { start[i] = total; cap[i] = Int(RefFDN.baseMs[i] / 1000 * maxSize * sampleRate) + 8; wr[i] = 0; total += cap[i] }
        for i in 0..<4 { dStart[i] = total; dLen[i] = max(1, Int(RefFDN.diffMs[i] / 1000 * sampleRate)); dIdx[i] = 0; total += dLen[i] }
        mem?.deallocate()
        mem = .allocate(capacity: total); memCount = total
        mem!.initialize(repeating: 0, count: total)
        for i in 0..<8 { st[40 + i] = Float(RefFDN.baseMs[i] / 1000) * fs }
        pre.prepare(maxSeconds: 0.6, sampleRate: sampleRate)
        lowCoef = Float(1 - exp(-2 * Double.pi * 300 / sampleRate))
        setDecay(rt60: 2, lowMultiplier: 1)
        setDiffusion(0.6)
    }
    func reset() {
        mem?.update(repeating: 0, count: memCount); pre.reset()
        for k in 0..<8 { st[k] = 0; st[8 + k] = 0; st[32 + k] = 0 }
    }
    func setDiffusion(_ d: Float) { let c = clampF(d, 0, 1); dFb = (c * 0.72, c * 0.72, c * 0.6, c * 0.6) }
    /// RT60 in seconds for the mids; `lowMultiplier` scales it below ~300 Hz.
    func setDecay(rt60 t: Float, lowMultiplier m: Float) { rt60 = max(t, 0.05); lowMult = max(m, 0.1); refreshGains(scale: size.value) }
    private func refreshGains(scale: Float) {
        for i in 0..<8 {
            let lenS = Float(RefFDN.baseMs[i] / 1000) * scale
            st[16 + i] = powf(10, -3 * lenS / rt60)
            st[24 + i] = powf(10, -3 * lenS / (rt60 * lowMult))
        }
    }
    @inline(__always) private func diffuse(_ x: Float, _ k: Int, _ fb: Float, _ m: UnsafeMutablePointer<Float>) -> Float {
        let at = dStart[k] + dIdx[k]
        let b = m[at]
        m[at] = x + b * fb
        dIdx[k] += 1; if dIdx[k] >= dLen[k] { dIdx[k] = 0 }
        return -x + b
    }

    /// One stereo sample in → (wetL, wetR).
    @inline(__always) func process(_ inL: Float, _ inR: Float) -> (Float, Float) {
        guard let m = mem else { return (0, 0) }
        let sz = size.next(0.0004)
        let pd = preDelay.next(0.0008)
        pre.push((inL + inR) * 0.5)
        var x = pd >= 1 ? pre.read(pd) : (inL + inR) * 0.5
        if freeze { x = 0 }
        x = diffuse(x, 0, dFb.0, m); x = diffuse(x, 1, dFb.1, m); x = diffuse(x, 2, dFb.2, m); x = diffuse(x, 3, dFb.3, m)
        modPhase += modRate / fs
        if modPhase >= 1 { modPhase -= 1 }
        let md = modDepth > 0 ? sinf(modPhase * 2 * .pi) * modDepth : 0
        var sum: Float = 0
        let damp = dampCoef, lc = lowCoef, frz = freeze
        for i in 0..<8 {
            // Read the line (linear interpolation) at its current length.
            var d = st[40 + i] * sz + (i == 1 ? md : (i == 5 ? -md : 0))
            d = min(max(d, 1), Float(cap[i] - 2))
            let di = Int(d), f = d - Float(di)
            var i0 = wr[i] - di; if i0 < 0 { i0 += cap[i] }
            var i1 = i0 - 1; if i1 < 0 { i1 += cap[i] }
            let v = m[start[i] + i0] + (m[start[i] + i1] - m[start[i] + i0]) * f
            // Two-band decay: lows and highs lose energy at their own rates; damping darkens.
            st[8 + i] += lc * (v - st[8 + i])
            let lo = st[8 + i]
            let shaped = frz ? v : (lo * st[24 + i] + (v - lo) * st[16 + i])
            let y = frz ? shaped : shaped + damp * (st[i] - shaped)
            st[i] = y; st[32 + i] = y
            sum += y
        }
        let h = sum * 0.25          // Householder: o − (2/N)·Σo
        let inject: Float = x * 0.35
        for i in 0..<8 {
            m[start[i] + wr[i]] = st[32 + i] - h + (i & 1 == 0 ? inject : -inject)
            wr[i] += 1; if wr[i] >= cap[i] { wr[i] = 0 }
        }
        let o = st + 32
        let l = o[0] - o[2] + o[4] - o[6] + 0.5 * (o[1] - o[7])
        let r = o[1] - o[3] + o[5] - o[7] + 0.5 * (o[2] - o[4])
        return (l * 0.5, r * 0.5)
    }
    /// Recompute the per-line gains for the current size (call per block while SIZE glides).
    func blockUpdate() { refreshGains(scale: size.value) }
}

/// Early reflections: a multi-tap delay (L and R taps differ) scaled by room size.
final class RefEarly {
    private let line = DelayLine()
    private static let tapsL: [(Float, Float)] = [(4.3, 0.84), (9.7, 0.66), (15.1, 0.58), (21.9, 0.47), (29.3, 0.36), (37.9, 0.27)]
    private static let tapsR: [(Float, Float)] = [(5.9, 0.8), (11.3, 0.63), (17.6, 0.55), (24.2, 0.44), (32.8, 0.33), (41.5, 0.24)]
    private var fs: Float = 48000
    var size = Glide(1)
    func prepare(sampleRate: Double) { fs = Float(sampleRate); line.prepare(maxSeconds: 0.2, sampleRate: sampleRate) }
    func reset() { line.reset() }
    @inline(__always) func process(_ x: Float) -> (Float, Float) {
        let k = size.next(0.0004) * fs / 1000
        line.push(x)
        var l: Float = 0, r: Float = 0
        for t in RefEarly.tapsL { l += line.read(t.0 * k) * t.1 }
        for t in RefEarly.tapsR { r += line.read(t.0 * k) * t.1 }
        return (l * 0.45, r * 0.45)
    }
}


// MARK: Checks

/// The settings for block `k` (one of several rooms, freeze now and then).
private func settings(_ k: Int) -> (size: Float, pre: Float, damp: Float, depth: Float, rate: Float, rt60: Float, low: Float, diff: Float, freeze: Bool, early: Float) {
    let rooms: [(Float, Float, Float, Float, Float, Float, Float, Float)] = [
        (0.4, 240, 0.3, 0, 0.5, 0.8, 1, 0.7), (1.7, 960, 0.3, 4, 0.8, 2.4, 1.3, 0.8), (0.7, 0, 0.08, 12, 2.5, 6, 0.6, 0.95),
        (2.9, 9_000, 0.6, 1, 0.2, 14, 2, 0.4), (0.15, 30, 0.9, 0, 0.5, 0.2, 0.5, 0.1)]
    let r = rooms[(k / 3) % rooms.count]
    return (r.0, r.1, r.2, r.3, r.4, r.5, r.6, r.7, k % 11 == 7, 0.5 + r.0)
}

private func roomAgrees(_ left: [Float], _ right: [Float], sampleRate: Double) -> (Bool, Int) {
    let fdn = FDNReverb(), er = EarlyReflections(), rf = RefFDN(), re = RefEarly()
    fdn.prepare(sampleRate: sampleRate); er.prepare(sampleRate: sampleRate); rf.prepare(sampleRate: sampleRate); re.prepare(sampleRate: sampleRate)
    var el = [Float](repeating: 0, count: 1_024), er2 = el, tl = el, tr = el
    var at = 0, k = 0, firstDiff = -1
    while at < left.count && firstDiff < 0 {
        let n = min(blockSizes[k % blockSizes.count], left.count - at)
        let s = settings(k)
        fdn.size.target = s.size; rf.size.target = s.size; er.size.target = s.early; re.size.target = s.early
        fdn.preDelay.target = s.pre; rf.preDelay.target = s.pre
        fdn.dampCoef = s.damp; rf.dampCoef = s.damp; fdn.modDepth = s.depth; rf.modDepth = s.depth; fdn.modRate = s.rate; rf.modRate = s.rate
        fdn.setDecay(rt60: s.rt60, lowMultiplier: s.low); rf.setDecay(rt60: s.rt60, lowMultiplier: s.low)
        fdn.setDiffusion(s.diff); rf.setDiffusion(s.diff); fdn.freeze = s.freeze; rf.freeze = s.freeze
        fdn.blockUpdate(); rf.blockUpdate()
        left.withUnsafeBufferPointer { lp in right.withUnsafeBufferPointer { rp in
            el.withUnsafeMutableBufferPointer { a in er2.withUnsafeMutableBufferPointer { b in
                tl.withUnsafeMutableBufferPointer { c in tr.withUnsafeMutableBufferPointer { d in
                    daw_room_run(&er.state, &fdn.state, lp.baseAddress! + at, rp.baseAddress! + at, a.baseAddress!, b.baseAddress!, c.baseAddress!, d.baseAddress!, n)
                } }
            } }
        } }
        for j in 0..<n {
            let i = at + j
            let (a, b) = re.process((left[i] + right[i]) * 0.5)
            let (c, d) = rf.process(left[i], right[i])
            if a.bitPattern != el[j].bitPattern || b.bitPattern != er2[j].bitPattern || c.bitPattern != tl[j].bitPattern || d.bitPattern != tr[j].bitPattern {
                firstDiff = i; break
            }
        }
        at += n; k += 1
    }
    return (firstDiff < 0, firstDiff)
}

func reverbChecks() {
    for (name, left, right) in signals() {
        for rate in [44_100.0, 48_000, 96_000] {
            let (ok, at) = roomAgrees(left, right, sampleRate: rate)
            check(ok, "reverb room \(name) at \(Int(rate)) Hz, settings moving: C++ early reflections and tail bit-identical to the Swift" + (ok ? "" : " (first difference at frame \(at))"))
        }
    }
    // Timing: a hall with modulation, 256-frame blocks of noise; the two sides race in turns.
    let fdn = FDNReverb(), er = EarlyReflections(), rf = RefFDN(), re = RefEarly()
    fdn.prepare(sampleRate: 48_000); er.prepare(sampleRate: 48_000); rf.prepare(sampleRate: 48_000); re.prepare(sampleRate: 48_000)
    fdn.size.target = 1.7; rf.size.target = 1.7; fdn.modDepth = 4; rf.modDepth = 4; fdn.modRate = 0.8; rf.modRate = 0.8
    fdn.preDelay.target = 960; rf.preDelay.target = 960; er.size.target = 2.2; re.size.target = 2.2
    let n = 256, reps = 4_000
    let l = UnsafeMutablePointer<Float>.allocate(capacity: n), r = UnsafeMutablePointer<Float>.allocate(capacity: n)
    let out = UnsafeMutablePointer<Float>.allocate(capacity: 4 * n)
    defer { l.deallocate(); r.deallocate(); out.deallocate() }
    var best = (Double.infinity, Double.infinity)
    for round in 0..<14 {
        var rng = AudioRandom(seed: 31)
        let t0 = DispatchTime.now().uptimeNanoseconds
        for _ in 0..<reps {
            for i in 0..<n { l[i] = rng.bipolar() * 0.5; r[i] = rng.bipolar() * 0.5 }
            if round % 2 == 0 {
                for i in 0..<n {
                    let (a, b) = re.process((l[i] + r[i]) * 0.5), (c, d) = rf.process(l[i], r[i])
                    out[i] = a; out[n + i] = b; out[2 * n + i] = c; out[3 * n + i] = d
                }
            } else {
                daw_room_run(&er.state, &fdn.state, l, r, out, out + n, out + 2 * n, out + 3 * n, n)
            }
        }
        let t = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e9 / (Double(reps * n) / 48_000) * 100
        if round % 2 == 0 { best.0 = min(best.0, t) } else { best.1 = min(best.1, t) }
    }
    print(String(format: "Reverb room (early reflections + 8-line tail, modulated), %% of one core at 48 kHz: Swift %.3f %%, C++ %.3f %%", best.0, best.1))
    check(best.1 <= best.0 * 1.02, "reverb room: C++ no slower than the Swift it replaces")
}
