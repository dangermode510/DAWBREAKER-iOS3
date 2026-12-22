// R NATIVE (tools/native/check.sh): the native C++ core against the Swift code that defines it.
// The shared EQ filters (Native/Filters.cpp) are checked in filters.swift.
// Oversampler2x.oversampled (the block path, now Native/Oversampler2x.cpp) must give exactly the
// samples of Oversampler2x.upsample / downsample (Swift, one sample at a time, still used by the
// effects that oversample per sample) on every test signal and every block size.
import Foundation

/// A waveshaper at the 2x rate, as the tube stages do.
let drive: (UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>, Int) -> Void = { l, r, n in
    for i in 0..<n { l[i] = tanhf(l[i] * 3); r[i] = tanhf(r[i] * 2.5) }
}

for (name, left, right) in signals() {
    // The native block path.
    let aL = Oversampler2x(), aR = Oversampler2x()
    var l = left, r = right
    l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
        var at = 0, k = 0
        while at < frames {
            let n = min(blockSizes[k % blockSizes.count], frames - at)
            Oversampler2x.oversampled(aL, lp.baseAddress! + at, aR, rp.baseAddress! + at, n, drive)
            at += n; k += 1
        }
    } }
    // The Swift reference, one sample at a time.
    let bL = Oversampler2x(), bR = Oversampler2x()
    var two = [Float](repeating: 0, count: 2), three = [Float](repeating: 0, count: 2)
    var same = true, firstDiff = -1
    for i in 0..<frames {
        (two[0], two[1]) = bL.upsample(left[i]); (three[0], three[1]) = bR.upsample(right[i])
        two.withUnsafeMutableBufferPointer { t in three.withUnsafeMutableBufferPointer { u in drive(t.baseAddress!, u.baseAddress!, 2) } }
        let yl = bL.downsample(two[0], two[1]), yr = bR.downsample(three[0], three[1])
        if yl.bitPattern != l[i].bitPattern || yr.bitPattern != r[i].bitPattern { same = false; if firstDiff < 0 { firstDiff = i } }
    }
    check(same, "Oversampler2x \(name): C++ block path bit-identical to the Swift reference" + (same ? "" : " (first difference at frame \(firstDiff))"))
}
/// % of one core at 48 kHz for 256-frame stereo blocks of noise through the 2x path around `body`.
func cost(_ body: (UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>, Int) -> Void) -> Double {
    let osL = Oversampler2x(), osR = Oversampler2x()
    let n = 256, reps = 40_000
    let l = UnsafeMutablePointer<Float>.allocate(capacity: n), r = UnsafeMutablePointer<Float>.allocate(capacity: n)
    var rng = AudioRandom(seed: 7)
    var best = Double.infinity
    for _ in 0..<3 {
        let t0 = DispatchTime.now().uptimeNanoseconds
        for _ in 0..<reps {
            for i in 0..<n { l[i] = rng.bipolar() * 0.5; r[i] = rng.bipolar() * 0.5 }
            Oversampler2x.oversampled(osL, l, osR, r, n, body)
        }
        best = min(best, Double(DispatchTime.now().uptimeNanoseconds - t0))
    }
    // % of one core at 48 kHz: seconds spent per second of audio.
    let audio = Double(reps * n) / 48_000
    return best / 1e9 / audio * 100
}
/// The same through the Swift reference, one sample at a time.
func swiftCost() -> Double {
    let osL = Oversampler2x(), osR = Oversampler2x()
    let n = 256, reps = 40_000
    let l = UnsafeMutablePointer<Float>.allocate(capacity: n), r = UnsafeMutablePointer<Float>.allocate(capacity: n)
    var rng = AudioRandom(seed: 7)
    var best = Double.infinity
    for _ in 0..<3 {
        let t0 = DispatchTime.now().uptimeNanoseconds
        for _ in 0..<reps {
            for i in 0..<n { l[i] = rng.bipolar() * 0.5; r[i] = rng.bipolar() * 0.5 }
            for i in 0..<n {
                let (a0, a1) = osL.upsample(l[i]), (b0, b1) = osR.upsample(r[i])
                l[i] = osL.downsample(a0, a1); r[i] = osR.downsample(b0, b1)
            }
        }
        best = min(best, Double(DispatchTime.now().uptimeNanoseconds - t0))
    }
    return best / 1e9 / (Double(reps * n) / 48_000) * 100
}
print(String(format: "Oversampler2x stereo up + down, 256-frame blocks, %% of one core at 48 kHz: Swift %.3f %%, C++ %.3f %%", swiftCost(), cost { _, _, _ in }))
filterChecks()   // filters.swift: Native/Filters.cpp
mixerChecks()
kitTimeChecks()   // kittime.swift: Native/KitTime.cpp
exit(failures == 0 ? 0 : 1)
