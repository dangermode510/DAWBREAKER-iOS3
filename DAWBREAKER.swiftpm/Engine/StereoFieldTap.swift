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

    mutating func resetMaximum() { maximum = SIMD4<Float>(repeating: Self.silentDB) }

    /// 0 … 1 up the bar for a level in dB.
    @inline(__always) static func fraction(_ db: Float) -> Float {
        min(1, max(0, (db - bottomDB) / (topDB - bottomDB)))
    }
}

// MARK: - The three vectorscope pictures
//
// Polar views (POLAR SAMPLE, POLAR LEVEL) draw into the upper half-disc: x −1 … 1 left to
// right, y 0 … 1 up, the arc at radius 1; mono stands straight up, a hard-panned sound lies on
// its speaker's 45° line, out of phase lies along the floor. LISSAJOUS draws into the diamond
// |x| + |y| ≤ 1: side across, mid up, not folded; its edges are full scale on one channel.
enum StereoFieldScopeMath {
    /// POLAR LEVEL's directions: one a degree, floor to floor.
    static let levelBins = 181

    /// POLAR SAMPLE: the pair turned 45° (side across, mid up) and folded into the upper half;
    /// full scale on one channel reaches the arc, anything louder stops on it.
    @inline(__always) static func polar(_ l: Float, _ r: Float) -> SIMD2<Float> {
        var x = (r - l) * 0.70710677, y = (l + r) * 0.70710677
        if y < 0 { x = -x; y = -y }
        let d = (x * x + y * y).squareRoot()
        if d > 1 { x /= d; y /= d }
        return SIMD2(x, y)
    }

    /// LISSAJOUS: side across, mid up; the diamond's edges are full scale on one channel
    /// (|L| = 1 or |R| = 1), anything louder stops on them.
    @inline(__always) static func lissajous(_ l: Float, _ r: Float) -> SIMD2<Float> {
        var x = (r - l) * 0.5, y = (l + r) * 0.5
        let d = abs(x) + abs(y)
        if d > 1 { x /= d; y /= d }
        return SIMD2(x, y)
    }

    @inline(__always) static func levelBin(_ l: Float, _ r: Float) -> Int {
        let a = StereoFieldMath.angle(l: l, r: r)
        return min(levelBins - 1, max(0, Int(((a + Float.pi / 2) * Float(levelBins - 1) / Float.pi).rounded())))
    }

    static func levelAngle(_ bin: Int) -> Float {
        Float(bin) * Float.pi / Float(levelBins - 1) - Float.pi / 2
    }

    static func balance(leftEnergy: Float, rightEnergy: Float) -> Float? {
        let energy = leftEnergy + rightEnergy
        guard energy.isFinite, energy > 1e-12 else { return nil }
        return min(1, max(-1, (rightEnergy - leftEnergy) / energy))
    }
}

/// POLAR LEVEL's shape: the level in every direction, a degree at a time, on its own 30 dB
/// scale. The fill is the level now: the energy of the frame's samples in that direction over
/// all the frame's samples (a direction holding a tenth of them reads 10 dB down), lifted
/// `lift` dB because a sound is never in one degree alone, falling 60 dB a second. The outline
/// holds each direction's fill and falls 8 dB a second, so it rides just outside the fill.
/// Only the next direction on each side shares a little of a bin's reach: the shape stays spiky.
struct StereoFieldLevelShape {
    static let bins = StereoFieldScopeMath.levelBins
    static let spread: Float = 0.5
    static let lift: Float = 16
    /// The shape's own scale: the arc is 0 dB, the centre this far down (shorter than the
    /// field's 48 dB, so the few samples that stray in a direction stay short spikes).
    static let rangeDB: Float = 30
    static let fillFall: Float = 60 / rangeDB
    static let peakFall: Float = 8 / rangeDB

    @inline(__always) static func radius(_ level: Float) -> Float {
        guard level > StereoFieldMath.floor else { return 0 }
        return min(1, max(0, (20 * log10f(level) + rangeDB) / rangeDB))
    }
    /// Shown radii (0 … 1): the fill and the peak outline.
    private(set) var rms = [Float](repeating: 0, count: StereoFieldLevelShape.bins)
    private(set) var peak = [Float](repeating: 0, count: StereoFieldLevelShape.bins)
    private var sum = [Float](repeating: 0, count: StereoFieldLevelShape.bins)
    private var frame = [Float](repeating: 0, count: StereoFieldLevelShape.bins)

    var isEmpty: Bool { !peak.contains { $0 > 0 } }

    mutating func clear() {
        for i in 0..<Self.bins { rms[i] = 0; peak[i] = 0 }
    }

    /// One display frame: `n` new pairs and the time since the last frame.
    mutating func take(_ pairs: UnsafePointer<Float>, count n: Int, seconds dt: Float) {
        for i in 0..<Self.bins { sum[i] = 0 }
        for k in 0..<n {
            let l = pairs[2 * k], r = pairs[2 * k + 1]
            guard l.isFinite, r.isFinite, max(abs(l), abs(r)) > StereoFieldMath.floor else { continue }
            let b = StereoFieldScopeMath.levelBin(l, r)
            sum[b] += (l * l + r * r) * 0.5
        }
        let step = max(0, min(dt, 0.25))
        let total = Float(max(n, 1)), gain = powf(10, Self.lift / 20)
        for i in 0..<Self.bins { frame[i] = sum[i] > 0 ? Self.radius(sqrtf(sum[i] / total) * gain) : 0 }
        Self.blend(frame, into: &rms, fall: Self.fillFall * step)
        let fall = Self.peakFall * step
        for i in 0..<Self.bins { peak[i] = max(rms[i], peak[i] - fall) }
    }

    private static func blend(_ now: [Float], into shown: inout [Float], fall: Float) {
        for i in 0..<bins {
            var v = now[i]
            if i > 0 { v = max(v, now[i - 1] * spread) }
            if i + 1 < bins { v = max(v, now[i + 1] * spread) }
            shown[i] = max(v, shown[i] - fall)
        }
    }
}

/// POLAR SAMPLE's and LISSAJOUS's dots: a phosphor screen in pixels. Each sample adds light where
/// it lands (spread over the four pixels around it, so dots sit between pixels smoothly, and
/// overlapping dots add up), and the whole picture dims every frame, so dots linger a few
/// frames. Main thread only; only the lit rectangle is touched each frame.
final class StereoScopePhosphor {
    private(set) var width = 0, height = 0
    private var light = UnsafeMutablePointer<Float>.allocate(capacity: 1)
    /// RGBA, premultiplied, row by row (what `paint` fills).
    private(set) var rgba = UnsafeMutablePointer<UInt8>.allocate(capacity: 4)
    // The lit rectangle now, and the one last painted (both inclusive; empty when lo > hi).
    private var lit = (x0: Int.max, y0: Int.max, x1: -1, y1: -1)
    private var painted = (x0: Int.max, y0: Int.max, x1: -1, y1: -1)

    init() { light.initialize(to: 0); rgba.initialize(repeating: 0, count: 4) }
    deinit { light.deallocate(); rgba.deallocate() }

    var isDark: Bool { lit.x1 < lit.x0 }

    /// A new size (pixels): the picture starts dark.
    func resize(width w: Int, height h: Int) {
        let w = max(1, w), h = max(1, h)
        guard w != width || h != height else { return }
        light.deallocate(); rgba.deallocate()
        width = w; height = h
        light = .allocate(capacity: w * h); light.initialize(repeating: 0, count: w * h)
        rgba = .allocate(capacity: 4 * w * h); rgba.initialize(repeating: 0, count: 4 * w * h)
        lit = (Int.max, Int.max, -1, -1); painted = (0, 0, w - 1, h - 1)
    }

    func clear() {
        light.update(repeating: 0, count: width * height)
        if !isDark { painted = union(painted, lit) }
        lit = (Int.max, Int.max, -1, -1)
    }

    /// Every pixel × `keep`; what falls under a trace goes dark.
    func dim(_ keep: Float) {
        guard !isDark else { return }
        var nx0 = Int.max, ny0 = Int.max, nx1 = -1, ny1 = -1
        for y in lit.y0...lit.y1 {
            let row = light + y * width
            var any = false
            for x in lit.x0...lit.x1 {
                var v = row[x] * keep
                if v < 0.004 { v = 0 } else {
                    any = true
                    if x < nx0 { nx0 = x }
                    if x > nx1 { nx1 = x }
                }
                row[x] = v
            }
            if any { if y < ny0 { ny0 = y }; ny1 = y }
        }
        painted = union(painted, lit)
        lit = (nx0, ny0, nx1, ny1)
    }

    /// Adds `amount` of light at (x, y) in pixels.
    @inline(__always) func dot(_ x: Float, _ y: Float, _ amount: Float) {
        let fx = x - 0.5, fy = y - 0.5
        let ix = Int(fx.rounded(.down)), iy = Int(fy.rounded(.down))
        guard ix >= 0, iy >= 0, ix + 1 < width, iy + 1 < height else { return }
        let ax = fx - Float(ix), ay = fy - Float(iy)
        let p = light + iy * width + ix
        p[0] += amount * (1 - ax) * (1 - ay); p[1] += amount * ax * (1 - ay)
        p[width] += amount * (1 - ax) * ay; p[width + 1] += amount * ax * ay
        if ix < lit.x0 { lit.x0 = ix }
        if ix + 1 > lit.x1 { lit.x1 = ix + 1 }
        if iy < lit.y0 { lit.y0 = iy }
        if iy + 1 > lit.y1 { lit.y1 = iy + 1 }
    }

    /// A faint line of light from one point to the next (pixels), a dot every pixel.
    func line(_ x0: Float, _ y0: Float, _ x1: Float, _ y1: Float, _ amount: Float) {
        let steps = min(64, Int(max(abs(x1 - x0), abs(y1 - y0)).rounded(.up)))
        guard steps > 1 else { return }
        let inv = 1 / Float(steps)
        for s in 1..<steps {
            let t = Float(s) * inv
            dot(x0 + (x1 - x0) * t, y0 + (y1 - y0) * t, amount)
        }
    }

    /// One frame of POLAR SAMPLE (a dot a sample) or LISSAJOUS (a dot a sample, each joined
    /// faintly to the one before): the picture dims for `seconds`, then the new pairs light it.
    /// `scale`: pixels per point of `layout.dotArea`.
    func take(_ pairs: UnsafePointer<Float>, count n: Int, seconds dt: Float, layout: StereoScopeLayout, scale s: Float) {
        let sample = layout.mode != .lissajous
        let keep = powf(sample ? StereoScopeStyle.sampleKeep : StereoScopeStyle.traceKeep, max(0, min(dt, 0.25)) * 60)
        dim(keep)
        let ox = Float(layout.dotArea.minX), oy = Float(layout.dotArea.minY)
        let cx = Float(layout.centre.x), cy = Float(layout.centre.y), rad = Float(layout.radius)
        var lastX: Float = .nan, lastY: Float = 0
        for k in 0..<n {
            let l = pairs[2 * k], r = pairs[2 * k + 1]
            guard l.isFinite, r.isFinite, max(abs(l), abs(r)) > StereoFieldMath.floor else { lastX = .nan; continue }
            let p = sample ? StereoFieldScopeMath.polar(l, r) : StereoFieldScopeMath.lissajous(l, r)
            let x = (cx + p.x * rad - ox) * s, y = (cy - p.y * rad - oy) * s
            if sample {
                dot(x, y, StereoScopeStyle.sampleLight)
            } else {
                if !lastX.isNaN { line(lastX, lastY, x, y, StereoScopeStyle.traceLineLight) }
                dot(x, y, StereoScopeStyle.traceLight)
                lastX = x; lastY = y
            }
        }
    }

    /// The light into `rgba` in `colour` (0 … 1 each): sparse light is faint, piled-up light
    /// full colour, lifting toward white where it is densest.
    func paint(_ colour: SIMD3<Float>) {
        let area = union(painted, lit)
        painted = lit
        guard area.x1 >= area.x0 else { return }
        let lift = SIMD3<Float>(repeating: 1) - colour
        for y in area.y0...area.y1 {
            let row = light + y * width, out = rgba + 4 * y * width
            for x in area.x0...area.x1 {
                let v = row[x]
                let o = out + 4 * x
                guard v > 0 else { o[0] = 0; o[1] = 0; o[2] = 0; o[3] = 0; continue }
                let a = v / (v + 0.55)
                let hot = max(0, a - 0.72) * 1.2
                let c = (colour + lift * hot) * a
                o[0] = UInt8(min(255, c.x * 255)); o[1] = UInt8(min(255, c.y * 255))
                o[2] = UInt8(min(255, c.z * 255)); o[3] = UInt8(min(255, a * 255))
            }
        }
    }

    private func union(_ a: (x0: Int, y0: Int, x1: Int, y1: Int), _ b: (x0: Int, y0: Int, x1: Int, y1: Int)) -> (x0: Int, y0: Int, x1: Int, y1: Int) {
        if a.x1 < a.x0 { return b }
        if b.x1 < b.x0 { return a }
        return (min(a.x0, b.x0), min(a.y0, b.y0), max(a.x1, b.x1), max(a.y1, b.y1))
    }
}

/// The vectorscope's look: colours (0 … 1 RGBA) and where everything sits for a view size. The
/// iPad view and the Linux picture check (tools/stereofield/render.swift) both draw from it.
enum StereoScopeMode: Int, CaseIterable {
    case level, sample, lissajous
    var title: String { ["Polar Level", "Polar Sample", "Lissajous"][rawValue] }
}

enum StereoScopeStyle {
    static let field = SIMD4<Float>(0.078, 0.090, 0.110, 1)
    static let trace = SIMD3<Float>(0.0, 0.69, 0.86)
    /// The suite faces' emerald (FINISHER, STEREO SPREAD).
    static let suiteTraceRGB = SIMD3<Float>(0.094, 0.894, 0.612)
    static let suiteTrace = SIMD4<Float>(0.094, 0.894, 0.612, 1)
    static let grid = SIMD4<Float>(0.62, 0.66, 0.72, 0.32)
    static let label = SIMD4<Float>(0.86, 0.88, 0.91, 0.82)
    static let keyFill = SIMD4<Float>(0.62, 0.66, 0.72, 0.30)
    static let keyEdge = SIMD4<Float>(0.62, 0.66, 0.72, 0.45)
    static let marker = SIMD4<Float>(1, 1, 1, 1)
    /// Dots: light per sample, and how much stays each 60th of a second.
    static let sampleLight: Float = 1.1, sampleKeep: Float = 0.86
    static let traceLight: Float = 0.6, traceLineLight: Float = 0.3, traceKeep: Float = 0.72
}

struct StereoScopeLayout {
    let size: CGSize
    let mode: StereoScopeMode
    /// The suite faces' field (FINISHER, STEREO SPREAD): no keys, meter or words of its own (the
    /// face draws its mode keys, correlation and balance), rings and spokes in the grid.
    let chromeless: Bool
    /// The three mode keys, left to right in `StereoScopeMode` order.
    let keys: [CGRect]
    let keysFrame: CGRect
    let title: CGPoint
    /// Polar: the middle of the floor, the arc's radius. LISSAJOUS: the diamond's middle and its
    /// half-diagonal.
    let centre: CGPoint
    let radius: CGFloat
    /// The floor line (polar) or the balance line under the diamond.
    let floor: (CGPoint, CGPoint)
    let leftLabel: CGPoint, rightLabel: CGPoint
    /// The correlation meter's line: x, top (+1) and bottom (−1).
    let meterX: CGFloat, meterTop: CGFloat, meterBottom: CGFloat
    /// Where dots can land.
    let dotArea: CGRect

    /// The phosphor's pixels per point on a screen of `screen` pixels per point: the screen's
    /// own, unless that passes `maxPixels`.
    static let maxPixels: CGFloat = 420_000
    func phosphorScale(screen: CGFloat) -> CGFloat {
        max(1, min(screen, (Self.maxPixels / max(dotArea.width * dotArea.height, 1)).squareRoot()))
    }

    /// Room for the longest mode name ("Polar Sample", 14 pt semibold) and the gap kept around it.
    static let titleWidth: CGFloat = 104
    static let titleGap: CGFloat = 8
    /// The mode keys never shrink below this (an icon and its margins).
    static let minKeyWidth: CGFloat = 36

    init(size: CGSize, mode: StereoScopeMode, chromeless: Bool = false) {
        self.size = size
        self.mode = mode
        self.chromeless = chromeless
        let w = size.width, h = size.height
        if chromeless {
            keys = []; keysFrame = .zero; title = .zero
            meterX = w; meterTop = 0; meterBottom = 0
            if mode == .lissajous {
                let r = max(1, min(w / 2 - 60, h / 2 - 24))
                centre = CGPoint(x: w / 2, y: h / 2 + 6)
                radius = r
                dotArea = CGRect(x: centre.x - r - 2, y: centre.y - r - 2, width: 2 * r + 4, height: 2 * r + 4)
            } else {
                let floorY = h - 22
                let r = max(1, min((w - 90) / 2, floorY - 30))
                centre = CGPoint(x: w / 2, y: floorY)
                radius = r
                dotArea = CGRect(x: centre.x - r - 2, y: floorY - r - 2, width: 2 * r + 4, height: r + 4)
            }
            floor = (CGPoint(x: centre.x - radius, y: centre.y), CGPoint(x: centre.x + radius, y: centre.y))
            leftLabel = .zero; rightLabel = .zero
            return
        }
        // The keys keep their full width down to a narrow screen, then share what is left.
        let key = CGSize(width: max(Self.minKeyWidth, min(50, (w - 20) / 3)), height: 32)
        keysFrame = CGRect(x: 10, y: 6, width: key.width * 3, height: key.height)
        keys = (0..<3).map { CGRect(x: 10 + CGFloat($0) * key.width, y: 6, width: key.width, height: key.height) }
        meterX = w - 34
        let fieldMinX: CGFloat = 26, fieldMaxX = meterX - 26
        let midX = (fieldMinX + fieldMaxX) / 2
        // The mode's name sits centred on the field, level with the keys, when it fits there
        // clear of the keys and the meter; slid right of the keys when the centre would touch
        // them; on its own line under the keys (the field a line lower) when the row is too narrow.
        let besideMin = keysFrame.maxX + Self.titleGap + Self.titleWidth / 2
        let besideMax = meterX - Self.titleGap - Self.titleWidth / 2
        let top: CGFloat
        if besideMin <= besideMax {
            title = CGPoint(x: min(max(midX, besideMin), besideMax), y: keysFrame.midY)
            top = 44
        } else {
            title = CGPoint(x: min(max(midX, 10 + Self.titleWidth / 2), max(10 + Self.titleWidth / 2, w - 10 - Self.titleWidth / 2)),
                            y: keysFrame.maxY + 12)
            top = keysFrame.maxY + 28
        }
        let floorY = h - 20
        meterTop = top - 2; meterBottom = floorY
        if mode == .lissajous {
            let half = max(1, min((floorY - top) / 2, (fieldMaxX - fieldMinX) / 2))
            centre = CGPoint(x: midX, y: floorY - half)
            radius = half
            floor = (CGPoint(x: fieldMinX, y: floorY), CGPoint(x: fieldMaxX, y: floorY))
            dotArea = CGRect(x: midX - half - 2, y: floorY - 2 * half - 2, width: 2 * half + 4, height: 2 * half + 4)
        } else {
            let r = max(1, min((fieldMaxX - fieldMinX) / 2, floorY - top))
            centre = CGPoint(x: midX, y: floorY)
            radius = r
            floor = (CGPoint(x: midX - r, y: floorY), CGPoint(x: midX + r, y: floorY))
            dotArea = CGRect(x: midX - r - 2, y: floorY - r - 2, width: 2 * r + 4, height: r + 4)
        }
        leftLabel = CGPoint(x: floor.0.x - 12, y: floorY)
        rightLabel = CGPoint(x: floor.1.x + 12, y: floorY)
    }

    /// A unit-field point (x −1 … 1, y up) in view coordinates.
    func point(_ p: SIMD2<Float>) -> CGPoint {
        CGPoint(x: centre.x + CGFloat(p.x) * radius, y: centre.y - CGFloat(p.y) * radius)
    }

    func polar(angle a: Float, radius r: Float) -> CGPoint { point(SIMD2(sinf(a) * r, cosf(a) * r)) }

    /// The grid as polylines: the arc, the floor and the two speaker lines (polar), or the
    /// diamond, its cross (the L and R axes) and the line under it (LISSAJOUS).
    var grid: [[CGPoint]] {
        if chromeless {
            // Rings at a quarter, a half, three quarters and the rim; spokes between the speakers.
            if mode == .lissajous {
                var g = [0.25, 0.5, 0.75, 1].map { k in
                    (0...96).map { i -> CGPoint in
                        let a = Float(i) / 96 * 2 * Float.pi
                        return point(SIMD2(sinf(a) * Float(k), cosf(a) * Float(k)))
                    }
                }
                g.append([point(SIMD2(-1, 0)), point(SIMD2(1, 0))])
                g.append([point(SIMD2(0, -1)), point(SIMD2(0, 1))])
                return g
            }
            var g = [0.25, 0.5, 0.75, 1].map { k in
                (0...72).map { i in polar(angle: Float(i) / 72 * Float.pi - Float.pi / 2, radius: Float(k)) }
            }
            for a in [-67.5, -22.5, 0, 22.5, 67.5] as [Float] {
                g.append([polar(angle: a * Float.pi / 180, radius: 0.25), polar(angle: a * Float.pi / 180, radius: 1)])
            }
            return g
        }
        if mode == .lissajous {
            return [[point(SIMD2(0, 1)), point(SIMD2(1, 0)), point(SIMD2(0, -1)), point(SIMD2(-1, 0)), point(SIMD2(0, 1))],
                    [point(SIMD2(-0.5, 0.5)), point(SIMD2(0.5, -0.5))],
                    [point(SIMD2(0.5, 0.5)), point(SIMD2(-0.5, -0.5))],
                    [floor.0, floor.1]]
        }
        let arc = (0...120).map { polar(angle: Float($0) / 120 * Float.pi - Float.pi / 2, radius: 1) }
        return [arc, [floor.0, floor.1],
                [centre, polar(angle: -Float.pi / 4, radius: 1)], [centre, polar(angle: Float.pi / 4, radius: 1)]]
    }

    /// The speakers' lines (drawn dashed): ±45° from the centre (polar), both diagonals (LISSAJOUS).
    var speakers: [(CGPoint, CGPoint)] {
        if mode == .lissajous {
            let d: Float = 0.70710677
            return [(point(SIMD2(-d, d)), point(SIMD2(d, -d))), (point(SIMD2(d, d)), point(SIMD2(-d, -d)))]
        }
        return [(centre, polar(angle: -Float.pi / 4, radius: 1)), (centre, polar(angle: Float.pi / 4, radius: 1))]
    }

    /// The field's words: M up, L and R at the speakers, −S and +S across.
    var labels: [(String, CGPoint)] {
        let r = radius
        if mode == .lissajous {
            let d: Float = 0.78
            return [("M", CGPoint(x: centre.x, y: centre.y - r - 10)),
                    ("L", point(SIMD2(-d, d))), ("R", point(SIMD2(d, d))),
                    ("−S", CGPoint(x: centre.x - r - 16, y: centre.y)), ("+S", CGPoint(x: centre.x + r + 16, y: centre.y))]
        }
        return [("M", CGPoint(x: centre.x, y: centre.y - r - 10)),
                ("L", polar(angle: -Float.pi / 4, radius: 1.09)), ("R", polar(angle: Float.pi / 4, radius: 1.09)),
                ("−S", CGPoint(x: centre.x - r - 16, y: centre.y)), ("+S", CGPoint(x: centre.x + r + 16, y: centre.y))]
    }

    /// POLAR LEVEL's outline through `radii` (one a bin, floor to floor), from the centre and
    /// back, its corners rounded twice (each corner cut a quarter of the way along both sides),
    /// so the spikes read as one drawn line instead of a saw.
    func levelOutline(_ radii: [Float]) -> [CGPoint] {
        var pts = radii.indices.map { polar(angle: StereoFieldScopeMath.levelAngle($0), radius: radii[$0]) }
        for _ in 0..<2 {
            var next: [CGPoint] = [pts[0]]
            for i in 0..<(pts.count - 1) {
                let a = pts[i], b = pts[i + 1]
                next.append(CGPoint(x: a.x * 0.75 + b.x * 0.25, y: a.y * 0.75 + b.y * 0.25))
                next.append(CGPoint(x: a.x * 0.25 + b.x * 0.75, y: a.y * 0.25 + b.y * 0.75))
            }
            next.append(pts[pts.count - 1])
            pts = next
        }
        return [centre] + pts + [centre]
    }

    /// The balance mark under the floor: −1 left … +1 right.
    func balanceMark(_ balance: Float) -> CGRect {
        let span = (floor.1.x - floor.0.x) / 2, mid = (floor.0.x + floor.1.x) / 2
        return CGRect(x: mid + CGFloat(balance) * span - 2, y: floor.0.y + 3, width: 4, height: 4)
    }

    /// The correlation mark beside the meter's line: +1 at the top, −1 at the bottom.
    func correlationMark(_ c: Float) -> CGRect {
        let y = (meterTop + meterBottom) / 2 - CGFloat(c) * (meterBottom - meterTop) / 2
        return CGRect(x: meterX + 3, y: y - 1.5, width: 6, height: 3)
    }

    /// A mode key's icon in the key's own box: lines, and dots.
    static func icon(_ m: StereoScopeMode, in r: CGRect) -> (lines: [[CGPoint]], dots: [CGPoint]) {
        let c = CGPoint(x: r.midX, y: r.midY + 6), rad = min(r.width * 0.32, r.height * 0.5)
        func at(_ a: CGFloat, _ k: CGFloat) -> CGPoint { CGPoint(x: c.x + sin(a) * rad * k, y: c.y - cos(a) * rad * k) }
        let arc = (0...24).map { at(CGFloat($0) / 24 * .pi - .pi / 2, 1) } + [at(.pi / 2, 1), at(-.pi / 2, 1)]
        switch m {
        case .level:
            return ([arc, [c, at(-0.18, 0.95), c, at(0.12, 0.8), c, at(-0.95, 0.55), c, at(0.9, 0.6)]], [])
        case .sample:
            let dots = [(-0.6, 0.5), (-0.3, 0.75), (0, 0.55), (0.25, 0.8), (0.55, 0.45), (-0.1, 0.3), (0.2, 0.35), (-0.4, 0.25), (0.45, 0.2)]
                .map { at(CGFloat($0.0), CGFloat($0.1)) }
            return ([arc], dots)
        case .lissajous:
            let d = CGPoint(x: r.midX, y: r.midY), k = min(r.width, r.height) * 0.36
            let diamond = [CGPoint(x: d.x, y: d.y - k), CGPoint(x: d.x + k, y: d.y), CGPoint(x: d.x, y: d.y + k), CGPoint(x: d.x - k, y: d.y), CGPoint(x: d.x, y: d.y - k)]
            let dots = [(-0.3, 0.1), (0.1, -0.3), (0.2, 0.2), (-0.1, 0.35), (0.35, -0.05), (0, 0)].map { CGPoint(x: d.x + CGFloat($0.0) * k, y: d.y + CGFloat($0.1) * k) }
            return ([diamond], dots)
        }
    }
}
