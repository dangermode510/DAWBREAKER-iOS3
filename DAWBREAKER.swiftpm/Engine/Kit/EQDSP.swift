// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - TRUEPHASE EQ and MIRROR EQ (DSP)
//
// Both are linear-phase: the curve is turned into a symmetric FIR on the main thread
// (KitFIRDesign, 8191 taps) and run through the partitioned convolver (512-sample blocks).
// Every frequency is delayed by the same 4095 + 512 samples, so nothing smears or shifts in
// phase; the slot delays its dry path by the same amount. A new curve is crossfaded in over
// one block, so moving a band never clicks.

enum KitLinearPhase {
    static let taps = 8191
    static let block = 512
    static var latency: Int { (taps - 1) / 2 + block }
    static var partitions: Int { (taps + block - 1) / block }

    /// A straight wire at the FIR's delay (used until the first curve arrives).
    static func identity() -> KitKernel {
        var h = [Float](repeating: 0, count: taps)
        h[(taps - 1) / 2] = 1
        return KitKernel(impulse: h, block: block)
    }
}

/// The stereo convolver both EQs run (one kernel, both channels in one FFT).
final class KitLinearPhaseCore {
    private let conv = KitConvolver(block: KitLinearPhase.block, maxPartitions: KitLinearPhase.partitions)
    private var started = false
    /// OUTPUT, per sample (a knob that moves never steps the level).
    private var level = GainRamp()

    func prepare() {
        if !started {
            conv.setKernel(KitLinearPhase.identity())
            started = true
        }
        conv.reset()
        level.snap()
    }
    func reset() { conv.reset(); level.snap() }
    func take(_ k: KitKernel) { conv.setKernel(k) }

    @inline(__always) func process(_ block: StereoBlock, gain: Float) {
        level.set(gain); level.begin(frames: block.frames)
        for i in 0..<block.frames {
            let (l, r) = conv.process(block.left[i], block.right[i])
            let g = level.next()
            block.left[i] = l * g
            block.right[i] = r * g
        }
    }
}

// MARK: TRUEPHASE EQ

enum TruePhaseEQ {
    static let bandCount = 8
    static let kinds: [String] = ["LOW CUT", "LOW SHELF", "BELL", "BELL", "BELL", "BELL", "HIGH SHELF", "HIGH CUT"]
    static let defaultHz: [Double] = [30, 80, 200, 500, 1500, 4000, 10000, 18000]
    static let slopes = ["6", "12", "24", "36", "48"]

    static let params: [KitParam] = {
        var p: [KitParam] = []
        for b in 0..<bandCount {
            let n = b + 1
            p.append(.toggle("truephase.on\(n)", "\(n) ON", on: b != 0 && b != 7))
            p.append(.knob("truephase.freq\(n)", "\(n) FREQ", 20, 20000, defaultHz[b], .hertz, log: true))
            if b == 0 || b == 7 {
                p.append(.steps("truephase.gain\(n)", "\(n) SLOPE", slopes.map { "\($0) dB" }, 2))
                p.append(.knob("truephase.q\(n)", "\(n) Q", 0.3, 2, 0.71, log: true))
            } else {
                p.append(.knob("truephase.gain\(n)", "\(n) GAIN", -24, 24, 0, .decibels))
                p.append(.knob("truephase.q\(n)", "\(n) Q", 0.1, 12, b == 1 || b == 6 ? 0.71 : 1, log: true))
            }
        }
        p.append(.knob("truephase.output", "OUTPUT", -24, 24, 0, .decibels))
        p.append(.steps("truephase.view", "ANALYZER", ["OFF", "POST"], 1, auto: false))
        return p
    }()
    static let ix = KitIndex(params)
    static let output = ix["truephase.output"]

    /// The curve (dB) at `hz` for a set of values.
    static func db(at hz: Double, _ v: [Double], sampleRate: Double) -> Double {
        var total = 0.0
        for b in 0..<bandCount {
            let n = b + 1
            guard v[ix["truephase.on\(n)"]] >= 0.5 else { continue }
            let f = v[ix["truephase.freq\(n)"]], g = v[ix["truephase.gain\(n)"]], q = v[ix["truephase.q\(n)"]]
            total += bandDB(b, f: f, g: g, q: q, hz: hz, sampleRate: sampleRate)
        }
        return total
    }

    static func bandDB(_ b: Int, f: Double, g: Double, q: Double, hz: Double, sampleRate: Double) -> Double {
        switch b {
        case 0, 7:
            // Slope: 6 dB/oct = one-pole, else stacked second-order sections (12 dB/oct each).
            let slope = [6, 12, 24, 36, 48][min(max(Int(g.rounded()), 0), 4)]
            let kind: DAWBiquad.Kind = b == 0 ? .highpass : .lowpass
            if slope == 6 {
                let ratio = b == 0 ? hz / f : f / hz
                return 10 * log10(ratio * ratio / (1 + ratio * ratio))
            }
            let sections = slope / 12
            var d = 0.0
            for s in 0..<sections {
                d += KitCurve.biquadDB(kind, frequency: f, q: s == sections - 1 ? q : 0.71, gainDB: 0, hz: hz, sampleRate: sampleRate)
            }
            return d
        case 1: return KitCurve.biquadDB(.lowShelf, frequency: f, q: q, gainDB: g, hz: hz, sampleRate: sampleRate)
        case 6: return KitCurve.biquadDB(.highShelf, frequency: f, q: q, gainDB: g, hz: hz, sampleRate: sampleRate)
        default: return KitCurve.biquadDB(.peak, frequency: f, q: q, gainDB: g, hz: hz, sampleRate: sampleRate)
        }
    }

    /// Main thread: the FIR for a curve.
    static func kernel(_ v: [Double], sampleRate: Double) -> KitKernel {
        // The curve on a fine log grid, then interpolated per FFT bin (fast for 32k bins).
        let grid = 512
        let dbs = (0..<grid).map { db(at: KitCurve.logHz($0, of: grid), v, sampleRate: sampleRate) }
        // Below 20 Hz the bands are worked out exactly (a low cut keeps cutting under the
        // grid instead of holding its 20 Hz level all the way down to DC).
        let h = KitFIRDesign.linearPhase(taps: KitLinearPhase.taps, sampleRate: sampleRate) { hz in
            pow(10, (hz < 20 ? db(at: max(hz, 1), v, sampleRate: sampleRate) : KitEQGrid.lookup(dbs, hz: hz)) / 20)
        }
        let k = KitKernel(impulse: h, block: KitLinearPhase.block)
        let real = KitFIRDesign.responseDB(h, sampleRate: sampleRate, points: grid)
        k.deviation = zip(real, dbs).map { $0 - $1 }
        return k
    }
}

/// Reading a log-spaced curve (20 Hz – 20 kHz) at any frequency.
enum KitEQGrid {
    static func lookup(_ dbs: [Double], hz: Double) -> Double {
        guard dbs.count > 1 else { return dbs.first ?? 0 }
        let t = log(max(hz, 20) / 20) / log(1000) * Double(dbs.count - 1)
        if t <= 0 { return dbs[0] }
        if t >= Double(dbs.count - 1) { return dbs[dbs.count - 1] }
        let i = Int(t), f = t - Double(i)
        return dbs[i] + (dbs[i + 1] - dbs[i]) * f
    }
}

final class TruePhaseDSP: KitEffectDSP {
    private let core = KitLinearPhaseCore()
    var latencySamples: Int { KitLinearPhase.latency }
    func prepare(sampleRate: Double, maximumFrames: Int) { core.prepare() }
    func reset() { core.reset() }
    func take(_ object: AnyObject) { if let k = object as? KitKernel { core.take(k) } }
    func process(_ block: StereoBlock, _ v: KitValues) {
        core.process(block, gain: KitMath.dbGain(v.f(TruePhaseEQ.output)))
    }
}

// MARK: MIRROR EQ

enum MirrorEQ {
    /// Spectra are kept on 1/12-octave bands from 20 Hz to 20 kHz.
    static let bands = 120

    static let params: [KitParam] = [
        .steps("mirror.learn", "LEARN", ["OFF", "REFERENCE", "CURRENT"], 0, auto: false),
        .knob("mirror.amount", "APPLY", -100, 200, 100, .percent),
        .knob("mirror.smooth", "SMOOTHING", 0, 1, 0.4),
        .knob("mirror.range", "MAX GAIN", 3, 24, 12, .decibels),
        .knob("mirror.lowcut", "LOW LIMIT", 20, 500, 20, .hertz, log: true),
        .knob("mirror.highcut", "HIGH LIMIT", 2000, 20000, 20000, .hertz, log: true),
        .knob("mirror.output", "OUTPUT", -24, 24, 0, .decibels),
        .toggle("mirror.on", "MATCH", on: true)
    ]
    static let ix = KitIndex(params)
    static let learn = ix["mirror.learn"], output = ix["mirror.output"]

    static func bandHz(_ b: Int) -> Double { KitCurve.logHz(b, of: bands) }

    /// The match curve (dB per band) from a reference and a current spectrum (power per band).
    static func curve(reference: [Double], current: [Double], amount: Double, smoothing: Double, range: Double,
                      low: Double, high: Double) -> [Double] {
        guard reference.count == bands, current.count == bands else { return [Double](repeating: 0, count: bands) }
        // Each spectrum relative to its own average level, so loudness never becomes EQ.
        func norm(_ s: [Double]) -> [Double] {
            let db = s.map { 10 * log10(max($0, 1e-20)) }
            let mean = db.reduce(0, +) / Double(db.count)
            return db.map { $0 - mean }
        }
        let r = norm(reference), c = norm(current)
        var d = (0..<bands).map { r[$0] - c[$0] }
        // Smoothing: 0 = 1/12 octave … 1 = about one octave either side.
        let width = Int((smoothing * 12).rounded())
        if width > 0 {
            let src = d
            for i in 0..<bands {
                var s = 0.0, n = 0.0
                for k in max(0, i - width)...min(bands - 1, i + width) {
                    let w = 1 - Double(abs(k - i)) / Double(width + 1)
                    s += src[k] * w; n += w
                }
                d[i] = s / n
            }
        }
        for i in 0..<bands {
            let hz = bandHz(i)
            // Outside the limits the curve fades to flat over a third of an octave.
            var fade = 1.0
            if hz < low { fade = max(0, 1 - log2(low / hz) * 3) }
            if hz > high { fade = max(0, 1 - log2(hz / high) * 3) }
            d[i] = max(-range, min(range, d[i] * amount / 100)) * fade
        }
        return d
    }

    /// The curve the plug-in plays for its values (in parameter order) and its learned spectra:
    /// flat while ON is off or nothing is learned.
    static func curve(values v: [Double], extras: KitExtras) -> [Double] {
        guard v.count == ix.count, v[ix["mirror.on"]] >= 0.5 else { return [Double](repeating: 0, count: bands) }
        return curve(reference: extras.numbers["reference"] ?? [], current: extras.numbers["current"] ?? [],
                     amount: v[ix["mirror.amount"]], smoothing: v[ix["mirror.smooth"]], range: v[ix["mirror.range"]],
                     low: v[ix["mirror.lowcut"]], high: v[ix["mirror.highcut"]])
    }

    static func kernel(curve: [Double], sampleRate: Double) -> KitKernel {
        let h = KitFIRDesign.linearPhase(taps: KitLinearPhase.taps, sampleRate: sampleRate) { hz in
            pow(10, KitEQGrid.lookup(curve, hz: hz) / 20)
        }
        return KitKernel(impulse: h, block: KitLinearPhase.block)
    }

    /// Main thread: the average power per band of a whole recording (a reference file).
    static func spectrum(left: UnsafePointer<Float>, right: UnsafePointer<Float>, frames: Int, sampleRate: Double) -> [Double] {
        let analyser = MirrorAnalyser(sampleRate: sampleRate)
        var i = 0
        while i < frames {
            analyser.feed((left[i] + right[i]) * 0.5)
            i += 1
        }
        return analyser.average
    }
}

/// Averages the power spectrum of what it is fed, on 1/12-octave bands (2048-point FFT, 50 %
/// overlap). No allocation after init: safe on the audio thread.
final class MirrorAnalyser {
    private let fft = KitFFT(size: 2048)
    private var buf: [Float]
    private var re: [Float], im: [Float]
    private var window: [Float]
    private var fill = 0
    private let sums: UnsafeMutablePointer<Double>
    private(set) var frames = 0
    private let binOf: [Int]

    init(sampleRate: Double) {
        let n = 2048
        buf = [Float](repeating: 0, count: n)
        re = buf; im = buf
        window = (0..<n).map { Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(n - 1))) }
        sums = .allocate(capacity: MirrorEQ.bands)
        sums.initialize(repeating: 0, count: MirrorEQ.bands)
        binOf = (0..<(n / 2)).map { k in
            let hz = Double(k) * sampleRate / Double(n)
            guard hz >= 20 else { return -1 }
            return min(MirrorEQ.bands - 1, Int((log(hz / 20) / log(1000) * Double(MirrorEQ.bands - 1)).rounded()))
        }
    }

    deinit { sums.deallocate() }

    func clear() { for i in 0..<MirrorEQ.bands { sums[i] = 0 }; frames = 0; fill = 0 }

    @inline(__always) func feed(_ x: Float) {
        buf[fill] = x
        fill += 1
        if fill == buf.count {
            analyse()
            // Keep the newer half (50 % overlap).
            let h = buf.count / 2
            for i in 0..<h { buf[i] = buf[i + h] }
            fill = h
        }
    }

    private func analyse() {
        let n = buf.count
        for i in 0..<n { re[i] = buf[i] * window[i]; im[i] = 0 }
        re.withUnsafeMutableBufferPointer { r in im.withUnsafeMutableBufferPointer { i in fft.transform(r.baseAddress!, i.baseAddress!, inverse: false) } }
        // Bands wider than one bin sum their bins; narrow low bands share one bin (filled below).
        for k in 1..<(n / 2) {
            let b = binOf[k]
            guard b >= 0 else { continue }
            sums[b] += Double(re[k] * re[k] + im[k] * im[k])
        }
        frames += 1
    }

    /// The average per band; empty low bands take their neighbour's level.
    var average: [Double] {
        guard frames > 0 else { return [] }
        var a = (0..<MirrorEQ.bands).map { sums[$0] / Double(frames) }
        // Power per band relative to its width (bins per band grow with frequency).
        var counts = [Double](repeating: 0, count: MirrorEQ.bands)
        for b in binOf where b >= 0 { counts[b] += 1 }
        for i in a.indices where counts[i] > 0 { a[i] /= counts[i] }
        // Bands no bin landed on (the lowest ones) take the next band up's level.
        for i in stride(from: a.count - 2, through: 0, by: -1) where counts[i] == 0 { a[i] = a[i + 1] }
        return a
    }
}

final class MirrorDSP: KitEffectDSP {
    private let core = KitLinearPhaseCore()
    private(set) var analyser = MirrorAnalyser(sampleRate: 48_000)
    private var rate = 48_000.0
    /// What the analyser is learning right now (0 off, 1 reference, 2 current), as the face reads it.
    private(set) var learning = 0
    var latencySamples: Int { KitLinearPhase.latency }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        if sampleRate != rate { rate = sampleRate; analyser = MirrorAnalyser(sampleRate: sampleRate) }
        core.prepare()
    }
    func reset() { core.reset() }
    func take(_ object: AnyObject) { if let k = object as? KitKernel { core.take(k) } }

    func process(_ block: StereoBlock, _ v: KitValues) {
        let mode = v.int(MirrorEQ.learn)
        if mode != learning {
            learning = mode
            if mode != 0 { analyser.clear() }
        }
        if mode != 0 {
            for i in 0..<block.frames { analyser.feed((block.left[i] + block.right[i]) * 0.5) }
        }
        core.process(block, gain: KitMath.dbGain(v.f(MirrorEQ.output)))
    }

    var readout: Float { Float(analyser.frames) }
}
