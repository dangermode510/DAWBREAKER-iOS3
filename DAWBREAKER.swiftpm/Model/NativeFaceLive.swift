// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - The live sound a native face draws
//
// The slot's input and output (KitFaceTap's rings, read on the main thread) folded into columns:
// each column is a slice of time with the peaks and loudness of both sides. A face draws the last
// few seconds from them (waveforms, gain reduction) without keeping every sample.

final class FaceHistory {
    struct Column {
        var inLow: Float = 0, inHigh: Float = 0, outLow: Float = 0, outHigh: Float = 0
        var inSquare: Float = 0, outSquare: Float = 0
    }

    let seconds: Double
    let count: Int
    private(set) var columns: [Column]
    /// The newest column's index; columns run oldest → newest from `head + 1`.
    private(set) var head = 0
    private var rate = 48_000.0
    private var perColumn = 1
    private var filled = 0
    private var building = Column()
    private var inSum: Float = 0, outSum: Float = 0
    /// Bumped whenever a column completes.
    private(set) var version = 0

    init(seconds: Double = 4, columns: Int = 320) {
        self.seconds = seconds
        self.count = columns
        self.columns = Array(repeating: Column(), count: columns)
        setRate(48_000)
    }

    func setRate(_ r: Double) {
        guard r > 0, r != rate || perColumn == 1 else { return }
        rate = r
        perColumn = max(1, Int(r * seconds / Double(count)))
    }

    /// Interleaved L R pairs of the input and the output, the same span of time (either may be
    /// empty: a missing side reads silent).
    func push(input: UnsafePointer<Float>?, inputPairs: Int, output: UnsafePointer<Float>?, outputPairs: Int) {
        let n = max(inputPairs, outputPairs)
        guard n > 0 else { return }
        for i in 0..<n {
            var a: Float = 0, b: Float = 0
            if let input, i < inputPairs { a = 0.5 * (input[2 * i] + input[2 * i + 1]) }
            if let output, i < outputPairs { b = 0.5 * (output[2 * i] + output[2 * i + 1]) }
            if filled == 0 {
                building = Column(inLow: a, inHigh: a, outLow: b, outHigh: b)
                inSum = 0; outSum = 0
            }
            building.inLow = min(building.inLow, a); building.inHigh = max(building.inHigh, a)
            building.outLow = min(building.outLow, b); building.outHigh = max(building.outHigh, b)
            inSum += a * a; outSum += b * b
            filled += 1
            if filled >= perColumn {
                building.inSquare = inSum / Float(filled)
                building.outSquare = outSum / Float(filled)
                head = (head + 1) % count
                columns[head] = building
                filled = 0
                version &+= 1
            }
        }
    }

    /// Column `i` counted from the oldest (0) to the newest (count − 1).
    @inline(__always) func at(_ i: Int) -> Column { columns[(head + 1 + i) % count] }

    /// Level in dB of a mean square (−120 for silence).
    @inline(__always) static func db(_ square: Float) -> Double {
        square <= 1e-12 ? -120 : 10 * log10(Double(square))
    }

    /// The gain change, out against in, of each column in dB (≤ 0 reduction), smoothed over a
    /// few columns so single-cycle wiggle doesn't read as gain; `offset` takes away the plug-in's
    /// own fixed gains (input, output, make-up) so only the dynamic part is left.
    func gainChange(offset: Double = 0, smoothing: Int = 3) -> [Double] {
        var out = [Double](repeating: 0, count: count)
        var inAcc: Float = 0, outAcc: Float = 0
        var q: [(Float, Float)] = []
        q.reserveCapacity(smoothing)
        for i in 0..<count {
            let c = at(i)
            q.append((c.inSquare, c.outSquare)); inAcc += c.inSquare; outAcc += c.outSquare
            if q.count > smoothing { let f = q.removeFirst(); inAcc -= f.0; outAcc -= f.1 }
            if inAcc <= 1e-9 { out[i] = 0; continue }
            let g = Self.db(outAcc) - Self.db(inAcc) - offset
            out[i] = min(0, max(-60, g))
        }
        return out
    }

    /// Whether anything above −80 dB arrived in the shown time.
    var hasSound: Bool { columns.contains { $0.inSquare > 1e-8 || $0.outSquare > 1e-8 } }
}

// MARK: - The live spectrum

/// The sound's spectrum on a log scale (20 Hz … 20 kHz), the way an analyzer behind an EQ curve
/// reads: a 2048-point Hann window every 512 samples, each display point the loudest bin in its
/// slice (bins shared between points at the bottom), tilted +4.5 dB per octave about 1 kHz so a
/// mix reads level, falling back 60 dB a second. Main thread only, from the slot's tap.
final class FaceSpectrum {
    static let size = 2048
    static let hop = 512
    /// Display points, evenly in octaves.
    let points: Int
    /// dB per point (about 0 for a loud full-band mix, −120 silence).
    private(set) var db: [Float]
    /// Bumped whenever a new window is read.
    private(set) var version = 0
    private var rate = 48_000.0
    /// PHANTOM needs channel energy, not a mono sum (which can hide wide/anti-phase input).
    /// Pack both channels into one complex FFT; keep the established tilted mono analyzer
    /// unchanged for the EQs and other faces. Set before the first sample.
    var stereoEnergy = false {
        didSet { if oldValue != stereoEnergy { clear() } }
    }
    private var ring = [Float](repeating: 0, count: FaceSpectrum.size)
    private var right: [Float] = []
    private var write = 0
    private var fresh = 0
    private let window: [Float]
    private let cosT: [Float], sinT: [Float]
    private let bitRev: [Int]
    private var re = [Float](repeating: 0, count: FaceSpectrum.size)
    private var im = [Float](repeating: 0, count: FaceSpectrum.size)
    private var power = [Float](repeating: 0, count: FaceSpectrum.size / 2 + 1)
    /// Per point: the bin span it takes the loudest of, or the two bins it lies between.
    private var spans: [(lo: Int, hi: Int, frac: Float)] = []
    private var tilt: [Float] = []

    init(points: Int = 240) {
        self.points = points
        db = [Float](repeating: -120, count: points)
        let n = Self.size
        window = (0..<n).map { Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(n))) }
        cosT = (0..<n / 2).map { Float(cos(2 * Double.pi * Double($0) / Double(n))) }
        sinT = (0..<n / 2).map { Float(-sin(2 * Double.pi * Double($0) / Double(n))) }
        let bits = Int(log2(Double(n)))
        bitRev = (0..<n).map { i in
            var r = 0, x = i
            for _ in 0..<bits { r = (r << 1) | (x & 1); x >>= 1 }
            return r
        }
        setRate(48_000)
    }

    /// Frequency of display point `i`.
    func hz(_ i: Int) -> Double { 20 * pow(1000, Double(i) / Double(points - 1)) }

    /// The display point nearest `hz`.
    func point(_ hz: Double) -> Int {
        min(max(Int((log2(max(hz, 1) / 20) / log2(1000) * Double(points - 1)).rounded()), 0), points - 1)
    }

    func setRate(_ r: Double) {
        guard r > 0, r != rate || spans.isEmpty else { return }
        rate = r
        let n = Double(Self.size), top = Self.size / 2
        spans = (0..<points).map { i in
            let f = hz(i), edge = pow(2, 0.5 / Double(points - 1) * log2(1000))
            let lo = f / edge * n / r, hi = f * edge * n / r
            if hi - lo < 1 {
                let b = f * n / r
                let i0 = min(Int(b), top - 1)
                return (i0, i0 + 1, Float(b - Double(i0)))
            }
            return (min(Int(lo.rounded(.up)), top), min(max(Int(hi), Int(lo.rounded(.up))), top), -1)
        }
        tilt = (0..<points).map { Float(4.5 * log2(hz($0) / 1000)) }
    }

    /// Interleaved L R pairs.
    func push(_ pairs: UnsafePointer<Float>, count: Int) {
        guard count > 0 else { return }
        for i in 0..<count {
            if stereoEnergy {
                ring[write] = pairs[2 * i]
                right[write] = pairs[2 * i + 1]
            } else {
                ring[write] = 0.5 * (pairs[2 * i] + pairs[2 * i + 1])
            }
            write = (write + 1) % Self.size
        }
        fresh += count
        if fresh >= Self.hop {
            fresh = 0
            analyse(fall: Float(60 * Double(max(count, Self.hop)) / rate))
        }
    }

    /// A sleeping slot stops producing samples entirely. Clear its visible history on the
    /// main thread; don't pass manufactured silence through the audio path.
    func clear() {
        ring = [Float](repeating: 0, count: Self.size)
        right = stereoEnergy ? [Float](repeating: 0, count: Self.size) : []
        db = [Float](repeating: -120, count: points)
        write = 0; fresh = 0; version &+= 1
    }

    private func analyse(fall: Float) {
        let n = Self.size
        for i in 0..<n {
            let index = (write + i) % n
            re[bitRev[i]] = ring[index] * window[i]
            im[bitRev[i]] = stereoEnergy ? right[index] * window[i] : 0
        }
        var len = 2
        while len <= n {
            let half = len / 2, step = n / len
            var start = 0
            while start < n {
                for j in 0..<half {
                    let c = cosT[j * step], s = sinT[j * step]
                    let a = start + j, b = a + half
                    let tr = re[b] * c - im[b] * s, ti = re[b] * s + im[b] * c
                    re[b] = re[a] - tr; im[b] = im[a] - ti
                    re[a] += tr; im[a] += ti
                }
                start += len
            }
            len <<= 1
        }
        // A full-scale sine reads 0 dB: |X| = N/4 under a Hann window.
        let scale = 1 / Float(n * n / 16)
        for b in 0...(n / 2) {
            let a = re[b] * re[b] + im[b] * im[b]
            if stereoEnergy {
                // Mean of |FFT(L)|² and |FFT(R)|² from the packed spectrum:
                // (|Z[k]|² + |Z[-k]|²)/4, also valid at DC and Nyquist.
                let j = (n - b) % n
                power[b] = (a + re[j] * re[j] + im[j] * im[j]) * (scale * 0.25)
            } else {
                power[b] = a * scale
            }
        }
        for i in 0..<points {
            let sp = spans[i]
            var pw: Float
            if sp.frac >= 0 {
                pw = power[sp.lo] + (power[sp.hi] - power[sp.lo]) * sp.frac
            } else {
                pw = 0
                for b in sp.lo...sp.hi { pw = max(pw, power[b]) }
            }
            let d = (pw > 1e-14 ? 10 * log10(pw) : -140) + (stereoEnergy ? 0 : tilt[i])
            db[i] = max(d, db[i] - fall, -120)
        }
        version &+= 1
    }

    /// The spectrum smoothed over `octaves` (a vocal's envelope rather than its harmonics).
    func envelope(octaves: Double) -> [Float] {
        let reach = max(1, Int(octaves / log2(1000) * Double(points - 1) / 2))
        var out = [Float](repeating: -120, count: points)
        for i in 0..<points {
            var sum: Float = 0, w: Float = 0
            for j in max(0, i - reach)...min(points - 1, i + reach) {
                let q = 1 - Float(abs(j - i)) / Float(reach + 1)
                sum += db[j] * q; w += q
            }
            out[i] = sum / w
        }
        return out
    }

    var hasSound: Bool { db.contains { $0 > -100 } }
}

/// What a face that draws a live display is handed by its host each frame.
final class FaceFeed {
    let history = FaceHistory()
    let spectrum = FaceSpectrum()
    /// The plug-in's own numbers for its face (KitMailbox meters: cuts per band, levels).
    var meters: [Float] = []
    /// A curve the plug-in works out on the main thread (MIRROR EQ's match curve, dB per band).
    var curve: [Double] = []
    /// The plug-in's gain reduction now (dB, 0 or more).
    var reduction: Float = 0
    /// A line the plug-in shows on its face (FINISHER's reference name).
    var note: String?
    /// The spectrum reads the slot's input (what a reducer works on) instead of its output.
    var spectrumOfInput = false
    /// The slot's output as the suite faces' OUTPUT column reads it (measured by the host).
    var output = FaceOutput()
}

/// A face that draws from the live feed.
protocol FaceFed: AnyObject {
    var feed: FaceFeed? { get set }
}
