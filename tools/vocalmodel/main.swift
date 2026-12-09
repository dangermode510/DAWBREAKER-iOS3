import Foundation
// Linux test of Engine/VocalSeparation.swift: its settings, and its rolling chunked separation
// against a plain full-length version of the same steps (direct DFT, whole-song buffers), with a
// stand-in network, at small sizes, for long, short and very short sounds and several overlaps.

var failures = 0
func check(_ ok: Bool, _ what: String) { if !ok { failures += 1; print("  FAIL \(what)") } }

// Settings: overlap 8 by default; anything not offered reads as 8.
let suite = UserDefaults(suiteName: "vocalmodel-check-\(getpid())")!
check(VocalSplit.defaultOverlap == 8 && VocalSplit.overlap(suite) == 8, "R VOCAL: the default overlap must be 8")
suite.set(3, forKey: VocalSplit.overlapKey)
check(VocalSplit.overlap(suite) == 8, "R VOCAL: an overlap not offered must read as 8")
suite.set(16, forKey: VocalSplit.overlapKey)
check(VocalSplit.overlap(suite) == 16, "R VOCAL: a picked overlap must be used")
let fv4 = VocalSplit.Geometry.fv4
check(fv4.chunk == 352_800 && fv4.nfft == 2048 && fv4.hop == 441 && fv4.bins == 1025 && fv4.frames == 801,
      "R VOCAL: chunk 352 800, STFT 2048 / hop 441, 1025 bins × 801 frames")
let starts = VocalSplit.chunkStarts(padded: 1_000_000, chunk: fv4.chunk, overlap: 8)
check(starts.first == 0 && starts[1] == 44_100 && starts.last! < 1_000_000 && starts.last! + 44_100 >= 1_000_000,
      "R VOCAL: overlap 8 starts a chunk every 44 100 samples (1 s)")
check(VocalSplit.lead(count: 1_000_000, chunk: fv4.chunk, overlap: 8) == 308_700 && VocalSplit.lead(count: 600_000, chunk: fv4.chunk, overlap: 8) == 0,
      "R VOCAL: the song is reflect-padded by chunk − step only when longer than twice that")
let w = VocalSplit.chunkWindow(100)
check(w[0] == 0 && w[9] == 1 && w[50] == 1 && w[99] == 0 && abs(w[5] - 5.0 / 9) < 1e-6, "R VOCAL: chunk window fades over a tenth like torch.linspace")
check((0..<9).map { VocalSplit.reflectIndex($0 - 2, 4) } == [2, 1, 0, 1, 2, 3, 2, 1, 0], "R VOCAL: reflect padding must match numpy")
if let list = try? String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8), let b = VocalSplit.Bands(list) {
    check(b.bin.count == 1979 && b.width == 7916 && b.bandsPerBin.allSatisfy { $0 >= 1 && $0 <= 2 }, "R VOCAL: the FV4 bands cover every bin")
    print("  FV4 bands: \(b.bin.count) picks per channel, input \(b.width) floats per frame")
} else { check(false, "R VOCAL: the FV4 band list must parse") }
check(VocalSplit.Bands("0,1,2") == nil, "R VOCAL: a band list that misses bins is refused")

// Small sizes for the equivalence test.
let g = VocalSplit.Geometry(chunk: 2000, nfft: 64, hop: 16)
// 8 overlapping bands over the 33 bins.
var picks: [Int] = []
for band in 0..<8 { for k in max(0, band * 4 - 2)...min(32, band * 4 + 6) { picks.append(k) } }
let bands = VocalSplit.Bands(picks.map(String.init).joined(separator: ","), bins: g.bins)!

/// Stand-in network: a nonlinear complex mask from each input value and its frame.
func fakeMask(_ x: Float, _ y: Float, _ t: Int, _ j: Int) -> (Float, Float) {
    (0.5 + 0.4 * tanhf(3 * x) + 0.05 * sinf(Float(t + j)), 0.3 * tanhf(2 * y) - 0.1 * x)
}
let predict: VocalSplit.Predict = { input, mask in
    for t in 0..<g.frames {
        for p in 0..<(bands.width / 2) {
            let o = t * bands.width + p * 2
            let (r, i) = fakeMask(input[o], input[o + 1], t, p)
            mask[o] = r; mask[o + 1] = i
        }
    }
    return true
}

/// The same steps written plainly: whole-song buffers, direct DFT, numpy-style padding.
func reference(_ x: [[Double]], overlap: Int) -> [[Double]] {
    let C = g.chunk, step = C / overlap, border = C - step, n0 = x[0].count, N = g.nfft, H = g.hop, T = g.frames, F = g.bins
    let fade = C / 10
    var win = [Double](repeating: 1, count: C)
    for i in 0..<fade { let v = Double(i) / Double(fade - 1); win[i] = v; win[C - 1 - i] = v }
    func refl(_ j: Int, _ n: Int) -> Int { VocalSplit.reflectIndex(j, n) }
    let padded = n0 > 2 * border && border > 0
    let m: [[Double]] = padded ? x.map { ch in (0..<(n0 + 2 * border)).map { ch[refl($0 - border, n0)] } } : x
    let M = m[0].count
    var res = [[Double]](repeating: [Double](repeating: 0, count: M), count: 2), cnt = [Double](repeating: 0, count: M)
    let hann = (0..<N).map { 0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(N)) }
    var i = 0
    while i < M {
        let n = min(C, M - i)
        let part: [[Double]] = m.map { ch in
            let seg = Array(ch[i..<(i + n)])
            return (0..<C).map { j in j < n ? seg[j] : (n > C / 2 ? seg[refl(j, n)] : 0) }
        }
        // STFT, pick, mask, average, iSTFT.
        var S = [[[(Double, Double)]]](repeating: [[(Double, Double)]](repeating: [(Double, Double)](repeating: (0, 0), count: T), count: F), count: 2)
        for c in 0..<2 { for t in 0..<T {
            let fr = (0..<N).map { part[c][refl(t * H - N / 2 + $0, C)] * hann[$0] }
            for k in 0..<F {
                var re = 0.0, im = 0.0
                for q in 0..<N { let a = -2 * Double.pi * Double(k * q) / Double(N); re += fr[q] * cos(a); im += fr[q] * sin(a) }
                S[c][k][t] = (re, im)
            }
        } }
        var Mr = [[[Double]]](repeating: [[Double]](repeating: [Double](repeating: 0, count: T), count: F), count: 2), Mi = Mr
        for t in 0..<T { for (p, k) in bands.bin.enumerated() { for c in 0..<2 {
            let s = S[c][k][t]
            let (r, q) = fakeMask(Float(s.0), Float(c == 0 && k == 0 ? 0 : s.1), t, p * 2 + c)
            Mr[c][k][t] += Double(r); Mi[c][k][t] += Double(q)
        } } }
        var out = [[Double]](repeating: [Double](repeating: 0, count: C), count: 2)
        for c in 0..<2 {
            var ola = [Double](repeating: 0, count: N + H * (T - 1)), env = ola
            for t in 0..<T {
                var Y = [(Double, Double)](repeating: (0, 0), count: F)
                for k in 1..<F {
                    let d = Double(bands.bandsPerBin[k]), mr = Mr[c][k][t] / d, mi = Mi[c][k][t] / d, s = S[c][k][t]
                    Y[k] = (s.0 * mr - s.1 * mi, s.0 * mi + s.1 * mr)
                }
                for q in 0..<N {   // irfft (imaginary parts of DC and Nyquist ignored)
                    var v = Y[0].0 + Y[F - 1].0 * (q % 2 == 0 ? 1 : -1)
                    for k in 1..<(F - 1) { let a = 2 * Double.pi * Double(k * q) / Double(N); v += 2 * (Y[k].0 * cos(a) - Y[k].1 * sin(a)) }
                    ola[t * H + q] += v / Double(N) * hann[q]; env[t * H + q] += hann[q] * hann[q]
                }
            }
            for j in 0..<C { let e = env[N / 2 + j]; out[c][j] = e > 1e-11 ? ola[N / 2 + j] / e : 0 }
        }
        let first = i == 0, last = i + step >= M
        for j in 0..<n {
            var wj = win[j]
            if first && j < fade { wj = 1 }
            if last && j >= C - fade { wj = 1 }
            res[0][i + j] += out[0][j] * wj; res[1][i + j] += out[1][j] * wj; cnt[i + j] += wj
        }
        i += step
    }
    return (0..<2).map { c in (0..<n0).map { j in let a = j + (padded ? border : 0); return res[c][a] / cnt[a] } }
}

for (length, overlap) in [(9000, 8), (9000, 2), (1500, 8), (700, 4)] {
    let L: [Float] = (0..<length).map { j in
        let x = Double(j), noise: Double = Double((j * 7919) % 101) / 101
        return Float(0.6 * sin(x * 0.07) + 0.3 * sin(x * 0.31 + 1) + 0.05 * noise)
    }
    let R: [Float] = (0..<length).map { j in
        let x = Double(j)
        return Float(0.5 * sin(x * 0.05 + 0.4) + 0.2 * cos(x * 0.43))
    }
    var vL: [Float] = [], vR: [Float] = [], iL: [Float] = [], iR: [Float] = []
    let done = L.withUnsafeBufferPointer { lp in R.withUnsafeBufferPointer { rp in
        VocalSplit.run(left: lp.baseAddress!, right: rp.baseAddress!, count: length, geometry: g, overlap: overlap, bands: bands, predict: predict,
                       write: { a, b, c, d, k in
                           vL += UnsafeBufferPointer(start: a, count: k); vR += UnsafeBufferPointer(start: b, count: k)
                           iL += UnsafeBufferPointer(start: c, count: k); iR += UnsafeBufferPointer(start: d, count: k)
                       })
    } }
    check(done == true && vL.count == length && iR.count == length, "R VOCAL: \(length) samples, overlap \(overlap): every sample written once")
    guard vL.count == length else { continue }
    let ref = reference([L.map(Double.init), R.map(Double.init)], overlap: overlap)
    var err = 0.0, peak = 0.0, sumErr = 0.0
    for j in 0..<length {
        err = max(err, abs(Double(vL[j]) - ref[0][j]), abs(Double(vR[j]) - ref[1][j]))
        peak = max(peak, abs(ref[0][j]), abs(ref[1][j]))
        sumErr = max(sumErr, abs(Double(vL[j] + iL[j] - L[j])), abs(Double(vR[j] + iR[j] - R[j])))
    }
    print(String(format: "  %5d samples, overlap %2d: max error %.2e of peak %.3f", length, overlap, err, peak))
    check(err < 1e-4 * max(peak, 1e-3), "R VOCAL: \(length) samples, overlap \(overlap): equals the plain full-length separation")
    check(sumErr < 1e-5, "R VOCAL: vocal + instrumental add back to the mix")
}

if failures == 0 { print("vocal separation: all checks passed") } else { print("vocal separation: \(failures) failed"); exit(1) }
