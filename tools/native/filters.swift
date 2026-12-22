// R NATIVE, shared EQ filters (Native/Filters.cpp) against the Swift code that defines them:
// - DAWBiquadChain (SCULPT, DESK, HERITAGE, FINISHER's ASSIST EQ) against DAWBiquadPair.process
//   and DAWStereoBiquad (two scalar DAWBiquads, what DESK and HERITAGE ran before) one sample at a
//   time, with sections switched in and out by the mask and coefficients moving between blocks;
// - daw_svf_cascade / daw_svf_cascade2 (PRISM EQ's bands) against PrismSection.tick, first- and
//   second-order sections, 1 to 11 sections (more than one native pass);
// then timings against the Swift loops they replace.
import Foundation

/// The six filter settings a chain section can take; `glide` moves the frequency between blocks.
private func design(_ s: Int, glide: Double) -> (DAWBiquad.Kind, Double, Double, Double) {
    switch s % 6 {
    case 0: return (.peak, 200 * glide, 1.0, 9)
    case 1: return (.lowShelf, 100 * glide, 0.7, -6)
    case 2: return (.highShelf, 8_000 * glide, 0.7, 4)
    case 3: return (.lowpass, 12_000 * glide, 0.707, 0)
    case 4: return (.highpass, 40 * glide, 1.0, 0)
    default: return (.notch, 3_000 * glide, 2.5, 0)
    }
}

/// Runs `left` / `right` through a 6-section chain three ways and says whether all three agree
/// bit for bit: the native chain in uneven blocks, DAWBiquadPair.process and DAWStereoBiquad.
private func chainAgrees(_ left: [Float], _ right: [Float], mask: UInt, gliding: Bool) -> (Bool, Int) {
    let count = 6
    let chain = DAWBiquadChain(count: count)
    var pairs = [DAWBiquadPair](repeating: DAWBiquadPair(), count: count)
    var scalars = [DAWStereoBiquad](repeating: DAWStereoBiquad(), count: count)
    var l = left, r = right
    var at = 0, k = 0, firstDiff = -1
    while at < frames {
        let n = min(blockSizes[k % blockSizes.count], frames - at)
        let glide = gliding ? 1 + 0.5 * sin(Double(k) * 0.37) : 1
        for s in 0..<count {
            let (kind, f, q, g) = design(s, glide: glide)
            chain[s].set(kind, frequency: f, q: q, gainDB: g, sampleRate: 48_000)
            pairs[s].set(kind, frequency: f, q: q, gainDB: g, sampleRate: 48_000)
            scalars[s].set(kind, frequency: f, q: q, gainDB: g, sampleRate: 48_000)
        }
        l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
            chain.run(lp.baseAddress! + at, rp.baseAddress! + at, n, mask: mask)
        } }
        for i in at..<(at + n) {
            var x = SIMD2<Float>(left[i], right[i])
            var yl = left[i], yr = right[i]
            for s in 0..<count where mask & (1 << UInt(s)) != 0 {
                x = pairs[s].process(x)
                yl = scalars[s].l.process(yl); yr = scalars[s].r.process(yr)
            }
            let same = [x.x, yl, l[i]].allSatisfy { $0.bitPattern == l[i].bitPattern }
                && [x.y, yr, r[i]].allSatisfy { $0.bitPattern == r[i].bitPattern }
            if !same && firstDiff < 0 { firstDiff = i }
        }
        at += n; k += 1
    }
    return (firstDiff < 0, firstDiff)
}

/// A cascade of `count` PRISM sections, first- and second-order mixed, as the band designs make.
private func sections(_ count: Int, glide: Double) -> [PrismSection] {
    (0..<count).map { s in
        let g = tan(Double.pi * (60 + 900 * Double(s)) * glide / 48_000)
        switch s % 4 {
        case 0: return .second(g: g, k: 0.7, m0: 1, m1: 0.9, m2: 0)          // bell-like
        case 1: return .first(g: g, m0: 0, m2: 1)                            // one-pole low-pass
        case 2: return .second(g: g, k: 1.414, m0: 1, m1: -1.414, m2: -1)    // high-pass
        default: return .second(g: g, k: 0.3, m0: 1.2, m1: -0.4, m2: 0.25)
        }
    }
}

/// The native cascade (stereo and mono) in uneven blocks against PrismSection.tick per sample.
private func svfAgrees(_ left: [Float], _ right: [Float], count: Int) -> (Bool, Int) {
    var laneA = [PrismSection.Lane](repeating: .init(), count: count)
    var laneB = laneA, laneM = laneA
    var refA = laneA, refB = laneA, refM = laneA
    var l = left, r = right, m = left
    var at = 0, k = 0, firstDiff = -1
    while at < frames {
        let n = min(blockSizes[k % blockSizes.count], frames - at)
        let secs = sections(count, glide: 1 + 0.3 * sin(Double(k) * 0.21))
        secs.withUnsafeBufferPointer { c in
            l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in m.withUnsafeMutableBufferPointer { mp in
                laneA.withUnsafeMutableBufferPointer { a in laneB.withUnsafeMutableBufferPointer { b in laneM.withUnsafeMutableBufferPointer { lm in
                    daw_svf_cascade2(c.baseAddress!, count, lp.baseAddress! + at, rp.baseAddress! + at, n, a.baseAddress!, b.baseAddress!)
                    daw_svf_cascade(c.baseAddress!, count, mp.baseAddress! + at, n, lm.baseAddress!)
                } } }
            } } }
        }
        for i in at..<(at + n) {
            var yl = left[i], yr = right[i], ym = left[i]
            for s in 0..<count {
                yl = secs[s].tick(yl, &refA[s]); yr = secs[s].tick(yr, &refB[s]); ym = secs[s].tick(ym, &refM[s])
            }
            if (yl.bitPattern != l[i].bitPattern || yr.bitPattern != r[i].bitPattern || ym.bitPattern != m[i].bitPattern) && firstDiff < 0 { firstDiff = i }
        }
        at += n; k += 1
    }
    return (firstDiff < 0, firstDiff)
}

/// % of one core at 48 kHz for `body` over 256-frame stereo blocks of noise (best of three).
private func timing(_ body: (UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>, Int) -> Void) -> Double {
    let n = 256, reps = 20_000
    let l = UnsafeMutablePointer<Float>.allocate(capacity: n), r = UnsafeMutablePointer<Float>.allocate(capacity: n)
    defer { l.deallocate(); r.deallocate() }
    var rng = AudioRandom(seed: 11)
    var best = Double.infinity
    for _ in 0..<3 {
        let t0 = DispatchTime.now().uptimeNanoseconds
        for _ in 0..<reps {
            for i in 0..<n { l[i] = rng.bipolar() * 0.5; r[i] = rng.bipolar() * 0.5 }
            body(l, r, n)
        }
        best = min(best, Double(DispatchTime.now().uptimeNanoseconds - t0))
    }
    return best / 1e9 / (Double(reps * n) / 48_000) * 100
}

func filterChecks() {
    check(MemoryLayout<DAWBiquadPair>.stride == 72 && MemoryLayout<DAWBiquad>.stride == 36
          && MemoryLayout<PrismSection>.stride == 36 && MemoryLayout<PrismSection.Lane>.stride == 8,
          "filter memory layouts match Native/Filters.cpp (DAWBiquad 36, DAWBiquadPair 72, PrismSection 36, Lane 8 bytes)")
    let masks: [(String, UInt)] = [("all six", 0b111111), ("sections 1 3 4 6", 0b101101), ("one", 0b000100), ("none", 0)]
    for (name, left, right) in signals() {
        for (mname, mask) in masks {
            let (ok, at) = chainAgrees(left, right, mask: mask, gliding: true)
            check(ok, "DAWBiquadChain \(name), \(mname), gliding: C++ bit-identical to DAWBiquadPair and DAWStereoBiquad" + (ok ? "" : " (first difference at frame \(at))"))
        }
        let (ok, at) = chainAgrees(left, right, mask: 0b111111, gliding: false)
        check(ok, "DAWBiquadChain \(name), still: C++ bit-identical" + (ok ? "" : " (first difference at frame \(at))"))
        for count in [1, 2, 3, 5, 8, 11] {
            let (ok, at) = svfAgrees(left, right, count: count)
            check(ok, "PRISM sections \(name), \(count) section(s): C++ stereo and mono bit-identical to PrismSection.tick" + (ok ? "" : " (first difference at frame \(at))"))
        }
    }

    // Timings: each replaced Swift loop against its native call, same filters.
    let four = DAWBiquadChain(count: 4), six = DAWBiquadChain(count: 6)
    var fourPairs = [DAWBiquadPair](repeating: DAWBiquadPair(), count: 4)
    var sixScalars = [DAWStereoBiquad](repeating: DAWStereoBiquad(), count: 6)
    for s in 0..<6 {
        let (kind, f, q, g) = design(s, glide: 1)
        if s < 4 { four[s].set(kind, frequency: f, q: q, gainDB: g, sampleRate: 48_000); fourPairs[s].set(kind, frequency: f, q: q, gainDB: g, sampleRate: 48_000) }
        six[s].set(kind, frequency: f, q: q, gainDB: g, sampleRate: 48_000); sixScalars[s].set(kind, frequency: f, q: q, gainDB: g, sampleRate: 48_000)
    }
    let sculptSwift = timing { l, r, n in
        for i in 0..<n {
            var x = SIMD2<Float>(l[i], r[i])
            x = fourPairs[0].process(x); x = fourPairs[1].process(x); x = fourPairs[2].process(x); x = fourPairs[3].process(x)
            l[i] = x.x; r[i] = x.y
        }
    }
    let sculptNative = timing { l, r, n in four.run(l, r, n) }
    print(String(format: "4-band stereo EQ (SCULPT), %% of one core at 48 kHz: Swift SIMD2 %.3f %%, C++ %.3f %%", sculptSwift, sculptNative))
    check(sculptNative <= sculptSwift * 1.02, "4-band stereo EQ: C++ no slower than the Swift it replaces")
    let deskSwift = timing { l, r, n in
        for i in 0..<n {
            var a = l[i], b = r[i]
            for s in 0..<6 { a = sixScalars[s].l.process(a); b = sixScalars[s].r.process(b) }
            l[i] = a; r[i] = b
        }
    }
    let deskNative = timing { l, r, n in six.run(l, r, n) }
    print(String(format: "6-section stereo EQ (DESK, FINISHER), %% of one core at 48 kHz: Swift %.3f %%, C++ %.3f %%", deskSwift, deskNative))
    check(deskNative <= deskSwift * 1.02, "6-section stereo EQ: C++ no slower than the Swift it replaces")
    // PRISM: 4 bands of 2 sections each (a 24 dB/oct cut is 2), run section by section in Swift.
    let secs = sections(8, glide: 1)
    var la = [PrismSection.Lane](repeating: .init(), count: 8), lb = la, sa = la, sb = la
    let prismSwift = timing { l, r, n in
        sa.withUnsafeMutableBufferPointer { a in sb.withUnsafeMutableBufferPointer { b in
            for band in 0..<4 { for s in (band * 2)..<(band * 2 + 2) { secs[s].run2(l, r, n, a.baseAddress! + s, b.baseAddress! + s) } }
        } }
    }
    let prismNative = timing { l, r, n in
        secs.withUnsafeBufferPointer { c in la.withUnsafeMutableBufferPointer { a in lb.withUnsafeMutableBufferPointer { b in
            for band in 0..<4 { daw_svf_cascade2(c.baseAddress! + band * 2, 2, l, r, n, a.baseAddress! + band * 2, b.baseAddress! + band * 2) }
        } } }
    }
    print(String(format: "PRISM EQ 4 stereo bands × 2 sections, %% of one core at 48 kHz: Swift %.3f %%, C++ %.3f %%", prismSwift, prismNative))
    check(prismNative <= prismSwift * 1.02, "PRISM EQ bands: C++ no slower than the Swift it replaces")
}
