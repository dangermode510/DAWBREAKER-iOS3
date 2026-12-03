// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - STEREO SPREAD's field display: the sound it reads, and the arithmetic of the picture
//
// The audio thread copies each output block's L, R pairs into `StereoFieldRing` (two stores a
// sample, and nothing at all while no face is watching). The face's own display link takes
// the pairs that arrived since its last frame into a buffer it owns (`copyNew`, no allocation),
// then `StereoFieldMath` turns them into rays for the half-circle field and `StereoFieldMeters`
// into L / R / MID / SIDE levels and the correlation. Everything below the ring runs on the
// main thread and is plain arithmetic, so the Linux check (tools/stereofield) measures it.

// `StereoFieldRing` itself lives in Engine/KitDSP.swift beside `KitScopeRing` (every kit
// check compiles that file with the processor that writes it).

/// One ray of the field: its tip in a unit half-disc (x −1 … 1 left to right, y 0 … 1 up from
/// the centre) and whether it lies outside the speakers (more side than mid: phase trouble).
struct StereoFieldRay {
    var x: Float
    var y: Float
    var outside: Bool
}

enum StereoFieldMath {
    /// The field's level scale: its rim is 0 dBFS, its centre this many dB below.
    static let rangeDB: Float = 48
    /// Rays drawn per display frame at most: the loudest pair of each equal slice.
    static let maxRays: Int = 96
    /// A pair quieter than this draws nothing (−90 dBFS).
    static let floor: Float = 3.1622776e-5

    /// The direction of one pair: 0 in the middle, −π/4 the left speaker, +π/4 the right one,
    /// ±π/2 fully out of phase. A pair whose sum is negative is the same direction as its
    /// mirror, so it folds into the upper half.
    @inline(__always) static func angle(l: Float, r: Float) -> Float {
        var a: Float = l, b: Float = r
        if a + b < 0 { a = -a; b = -b }
        return atan2f(b - a, a + b)
    }

    /// 0 at the centre … 1 at the rim, for a peak level (linear).
    @inline(__always) static func radius(peak: Float) -> Float {
        guard peak > floor else { return 0 }
        let db: Float = 20 * log10f(peak)
        return min(1, max(0, (db + rangeDB) / rangeDB))
    }

    /// The rays for `count` pairs (interleaved in `pairs`): the pairs are cut into at most
    /// `maxRays` equal slices and each slice draws its loudest pair, so a transient is never
    /// thinned away. Writes into `out` (room for `maxRays`), returns how many.
    static func rays(_ pairs: UnsafePointer<Float>, count: Int, into out: UnsafeMutablePointer<StereoFieldRay>) -> Int {
        guard count > 0 else { return 0 }
        let slices: Int = min(maxRays, count)
        var made: Int = 0
        for s in 0..<slices {
            let from: Int = s * count / slices, to: Int = (s + 1) * count / slices
            var best: Int = from
            var bestPeak: Float = 0
            for k in from..<to {
                let p: Float = max(abs(pairs[2 * k]), abs(pairs[2 * k + 1]))
                if p > bestPeak { bestPeak = p; best = k }
            }
            let rad: Float = radius(peak: bestPeak)
            guard rad > 0 else { continue }
            let a: Float = angle(l: pairs[2 * best], r: pairs[2 * best + 1])
            out[made] = StereoFieldRay(x: sinf(a) * rad, y: cosf(a) * rad, outside: abs(a) > Float.pi / 4 + 1e-4)
            made += 1
        }
        return made
    }
}

/// The four bars (L, R, MID, SIDE) and the correlation, with their ballistics. Peaks rise at
/// once and fall `fallDBPerSecond`; each bar's peak mark holds `holdSeconds`, then falls too.
/// Lanes of a `SIMD4` are the bars in that order (no arrays: nothing is allocated per frame).
struct StereoFieldMeters {
    static let bars: Int = 4
    static let bottomDB: Float = -60
    static let topDB: Float = 6
    static let fallDBPerSecond: Float = 26
    static let holdSeconds: Float = 1.2
    /// The correlation's time constant: steady enough to read, quick enough to follow a chorus.
    static let correlationSeconds: Float = 0.12
    static let silentDB: Float = -120

    /// Shown levels (dB).
    private(set) var level = SIMD4<Float>(repeating: StereoFieldMeters.silentDB)
    /// Peak marks (dB) and how long each has held.
    private(set) var mark = SIMD4<Float>(repeating: StereoFieldMeters.silentDB)
    private var held = SIMD4<Float>(repeating: 0)
    /// The loudest peak (dB) each bar has seen since the last reset (the numbers under the bars).
    private(set) var maximum = SIMD4<Float>(repeating: StereoFieldMeters.silentDB)
    /// −1 opposed … +1 mono.
    private(set) var correlation: Float = 0
    private(set) var correlationValid = false
    /// The last frame had sound in it.
    private(set) var sounding: Bool = false

    @inline(__always) static func db(_ x: Float) -> Float { x > 1e-6 ? 20 * log10f(x) : silentDB }

    /// One display frame: `count` new pairs and the time since the last frame.
    mutating func take(_ pairs: UnsafePointer<Float>, count: Int, seconds dt: Float) {
        var peak = SIMD4<Float>(repeating: 0)
        var slr: Float = 0, sll: Float = 0, srr: Float = 0
        for k in 0..<count {
            let l: Float = pairs[2 * k], r: Float = pairs[2 * k + 1]
            let lanes = SIMD4<Float>(abs(l), abs(r), abs((l + r) * 0.5), abs((l - r) * 0.5))
            peak = pointwiseMax(peak, lanes)
            slr += l * r; sll += l * l; srr += r * r
        }
        let step: Float = max(0, min(dt, 0.25))
        let fall: Float = Self.fallDBPerSecond * step
        let now = SIMD4<Float>(Self.db(peak[0]), Self.db(peak[1]), Self.db(peak[2]), Self.db(peak[3]))
        level = pointwiseMax(now, level - fall)
        for i in 0..<Self.bars {
            if now[i] >= mark[i] {
                mark[i] = now[i]; held[i] = 0
            } else {
                held[i] += step
                if held[i] > Self.holdSeconds { mark[i] = max(now[i], mark[i] - fall) }
            }
        }
        maximum = pointwiseMax(maximum, now)
        sounding = count > 0 && max(peak[0], peak[1]) > StereoFieldMath.floor
        let energy: Float = sll * srr
        // Correlation is undefined for silence or a single active channel. Never leave a
        // stale +1/−1 on the display when the signal moves to one speaker or stops.
        if count > 0 {
            let valid = sounding && energy > 1e-18
            if valid {
                let c: Float = min(1, max(-1, slr / sqrtf(energy)))
                let k: Float = 1 - expf(-step / Self.correlationSeconds)
                correlation = correlationValid ? correlation + (c - correlation) * k : c
            } else {
                correlation = 0
            }
            correlationValid = valid
        } else if !sounding && settled {
            correlationValid = false
            correlation = 0
        }
    }

    /// Everything has fallen below the scale: the display may rest.
    var settled: Bool {
        !sounding && level.max() < Self.bottomDB && mark.max() < Self.bottomDB
    }

    mutating func invalidateCorrelation() { correlation = 0; correlationValid = false }

    mutating func resetMaximum() { maximum = SIMD4<Float>(repeating: Self.silentDB) }

    /// 0 … 1 up the bar for a level in dB.
    @inline(__always) static func fraction(_ db: Float) -> Float {
        min(1, max(0, (db - bottomDB) / (topDB - bottomDB)))
    }
}

// MARK: - The projections of the three live vectorscope modes
//
// Distance from the centre is level on the field's 48 dB scale (StereoFieldMath.radius: the rim
// is 0 dBFS, the centre −48 dB), never raw amplitude: a mix at −12 dBFS RMS sat in the bottom
// fifth of a linear field, and a centred (mono) mix drew a hair-thin line hidden under the
// grid's centre line, so the scope looked dead.
enum StereoFieldScopeMath {
    static let levelBins = 73
    static let clipBins = 144

    /// POLAR SAMPLE: the pair's direction (mono up, speakers at ±45°, out of phase flat) at its
    /// level's distance.
    static func polar(_ l: Float, _ r: Float) -> SIMD2<Float> {
        let a = StereoFieldMath.angle(l: l, r: r)
        let rad = StereoFieldMath.radius(peak: max(abs(l), abs(r)))
        return SIMD2(sinf(a) * rad, cosf(a) * rad)
    }

    /// LISSAJOUS: side across, mid up (mono stands upright, hard left / right on the diagonals),
    /// its diamond norm (|x| + |y|, which is the pair's peak) on the 48 dB scale; 0 dBFS and
    /// over sit on the diamond's edge.
    static func lissajous(_ l: Float, _ r: Float) -> SIMD2<Float> {
        let peak = max(abs(l), abs(r))
        guard peak > StereoFieldMath.floor else { return .zero }
        let k = StereoFieldMath.radius(peak: peak) / peak
        return SIMD2((r - l) * 0.5 * k, (l + r) * 0.5 * k)
    }

    static func levelBin(_ l: Float, _ r: Float) -> Int {
        let a = StereoFieldMath.angle(l: l, r: r)
        return min(levelBins - 1, max(0, Int(((a + Float.pi / 2) * Float(levelBins - 1) / Float.pi).rounded())))
    }

    static func levelAngle(_ bin: Int) -> Float {
        Float(bin) * Float.pi / Float(levelBins - 1) - Float.pi / 2
    }

    static func rms(_ sumSquares: Float, count: Int) -> Float {
        count > 0 ? min(1, sqrtf(max(0, sumSquares) / Float(count))) : 0
    }

    static func clipBin(_ l: Float, _ r: Float) -> Int? {
        guard l.isFinite, r.isFinite, max(abs(l), abs(r)) >= 1 else { return nil }
        let a = atan2f(r - l, l + r)
        return max(0, Int(((a + Float.pi) * Float(clipBins) / (2 * Float.pi)).rounded()) % clipBins)
    }

    static func balance(leftEnergy: Float, rightEnergy: Float) -> Float? {
        let energy = leftEnergy + rightEnergy
        guard energy.isFinite, energy > 1e-12 else { return nil }
        return min(1, max(-1, (rightEnergy - leftEnergy) / energy))
    }
}

/// POLAR LEVEL's shape: the level in every direction (RMS and peak per angular bin, on the 48 dB
/// scale), spread to the neighbouring bins so a centred sound shows as a lobe rather than a
/// hair-thin line, held and falling 30 dB a second so it reads steadily between frames.
struct StereoFieldLevelShape {
    static let bins = StereoFieldScopeMath.levelBins
    /// How much of a bin's reach its neighbours get (1, 2, 3 … bins away).
    static let spread: [Float] = [0.86, 0.66, 0.44, 0.24, 0.1]
    static let fallPerSecond: Float = 30 / StereoFieldMath.rangeDB
    /// Shown radii (0 … 1): RMS (filled) and peak (outline).
    private(set) var rms = [Float](repeating: 0, count: StereoFieldLevelShape.bins)
    private(set) var peak = [Float](repeating: 0, count: StereoFieldLevelShape.bins)
    private var sum = [Float](repeating: 0, count: StereoFieldLevelShape.bins)
    private var count = [Int](repeating: 0, count: StereoFieldLevelShape.bins)
    private var top = [Float](repeating: 0, count: StereoFieldLevelShape.bins)
    private var frame = [Float](repeating: 0, count: StereoFieldLevelShape.bins)

    var isEmpty: Bool { !peak.contains { $0 > 0 } }

    mutating func clear() {
        for i in 0..<Self.bins { rms[i] = 0; peak[i] = 0 }
    }

    /// One display frame: `n` new pairs and the time since the last frame.
    mutating func take(_ pairs: UnsafePointer<Float>, count n: Int, seconds dt: Float) {
        for i in 0..<Self.bins { sum[i] = 0; count[i] = 0; top[i] = 0 }
        for k in 0..<n {
            let l = pairs[2 * k], r = pairs[2 * k + 1]
            guard l.isFinite, r.isFinite, max(abs(l), abs(r)) > StereoFieldMath.floor else { continue }
            let b = StereoFieldScopeMath.levelBin(l, r)
            sum[b] += (l * l + r * r) * 0.5
            count[b] += 1
            top[b] = max(top[b], max(abs(l), abs(r)))
        }
        let fall = Self.fallPerSecond * max(0, min(dt, 0.25))
        // RMS: each bin's level over all the frame's pairs (a direction that holds 10 % of the
        // samples reads 10 dB under one that holds them all), as its distance.
        let total = Float(max(n, 1))
        for i in 0..<Self.bins {
            frame[i] = count[i] > 0 ? StereoFieldMath.radius(peak: sqrtf(sum[i] / total)) : 0
        }
        Self.blend(frame, into: &rms, fall: fall)
        for i in 0..<Self.bins { frame[i] = StereoFieldMath.radius(peak: top[i]) }
        Self.blend(frame, into: &peak, fall: fall)
    }

    /// Spread each bin to its neighbours (the largest reach wins), then hold against `shown`.
    private static func blend(_ now: [Float], into shown: inout [Float], fall: Float) {
        for i in 0..<bins {
            var v = now[i]
            for (d, w) in spread.enumerated() {
                let j = d + 1
                if i - j >= 0 { v = max(v, now[i - j] * w) }
                if i + j < bins { v = max(v, now[i + j] * w) }
            }
            shown[i] = max(v, shown[i] - fall)
        }
    }
}
