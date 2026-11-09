// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - PRISM EQ: the DSP
//
// A 24-band parametric EQ. Every band is a cascade of zero-delay-feedback state-variable
// sections (the trapezoidal SVF), which stay clean while a band is being dragged or moved by
// its dynamic detector. The curve the face draws is computed from the very same sections
// (`PrismEQMath.magnitudeDB`), so what you see is what the audio gets.
//
// Real-time rules: everything is allocated in `init`. `process` copies new band settings from
// the mailbox with `tryLock` (never waits), works in 32-sample sub-blocks so moving bands and
// dynamic bands glide, and writes the analyzer tap and the dynamic gain readback with
// `tryLock` too. Nothing in `process` allocates, prints or touches the UI.
//
// Two phase modes: ZERO LATENCY (the SVF cascade above, minimum phase, no delay) and LINEAR
// PHASE (Engine/PrismLinearPhase.swift: one symmetric FIR from the same curves, delayed by the
// resolution's latency, which the slot reports so the mixer can line the track up). Switching
// fades out, swaps and fades back in.
//
// Sidechain: a dynamic band can listen to the slot's sidechain source (another track or aux,
// `RackSlot.sidechainSource`) instead of its own input: KEY EXT. The engine hands the key over
// before every block (`SidechainReceiver`); each band's detector filters it at the band's own
// frequency, exactly as it does the internal signal.

/// The shape of one band.
enum PrismShape: Int, Codable, CaseIterable {
    case bell, lowShelf, highShelf, lowCut, highCut, notch, bandPass, tiltShelf

    var label: String {
        switch self {
        case .bell: return "BELL"
        case .lowShelf: return "LOW SHELF"
        case .highShelf: return "HIGH SHELF"
        case .lowCut: return "LOW CUT"
        case .highCut: return "HIGH CUT"
        case .notch: return "NOTCH"
        case .bandPass: return "BAND PASS"
        case .tiltShelf: return "TILT"
        }
    }

    /// Shapes whose node moves up and down in dB (and that can be dynamic).
    var hasGain: Bool { self == .bell || self == .lowShelf || self == .highShelf || self == .tiltShelf }
    /// Shapes with a selectable slope.
    var hasSlope: Bool { self == .lowCut || self == .highCut }
}

/// Which part of the stereo signal a band works on.
enum PrismPlacement: Int, Codable, CaseIterable {
    case stereo, left, right, mid, side
    var short: String { ["ST", "L", "R", "M", "S"][rawValue] }
}

/// One band's settings. Plain values only (no references), so the audio thread can copy it.
struct PrismBand: Codable, Equatable {
    static let slopes = [6, 12, 18, 24, 36, 48, 72, 96]
    static let minFrequency = 10.0, maxFrequency = 30_000.0
    static let minQ = 0.1, maxQ = 40.0
    /// Band gain limit (±36 dB), matching the widest display range.
    static let maxGain = 36.0

    /// The band exists (a node on the display).
    var used = false
    var enabled = true
    var shape: PrismShape = .bell
    var frequency = 1000.0
    var gain = 0.0
    var q = 0.707
    /// dB per octave, cut shapes only.
    var slope = 24
    var placement: PrismPlacement = .stereo
    /// Dynamic EQ: the gain moves by up to `dynamicRange` dB while the band's own frequency
    /// range is louder than `threshold` (negative range = cut when loud, positive = lift).
    var dynamic = false
    var dynamicRange = -6.0
    var threshold = -30.0
    /// The dynamic detector listens to the slot's sidechain source (KEY EXT) instead of the
    /// band's own input (KEY IN).
    var externalKey = false

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = PrismBand()
        used = try c.decodeIfPresent(Bool.self, forKey: .used) ?? d.used
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? d.enabled
        shape = try c.decodeIfPresent(PrismShape.self, forKey: .shape) ?? d.shape
        frequency = try c.decodeIfPresent(Double.self, forKey: .frequency) ?? d.frequency
        gain = try c.decodeIfPresent(Double.self, forKey: .gain) ?? d.gain
        q = try c.decodeIfPresent(Double.self, forKey: .q) ?? d.q
        slope = try c.decodeIfPresent(Int.self, forKey: .slope) ?? d.slope
        placement = try c.decodeIfPresent(PrismPlacement.self, forKey: .placement) ?? d.placement
        dynamic = try c.decodeIfPresent(Bool.self, forKey: .dynamic) ?? d.dynamic
        dynamicRange = try c.decodeIfPresent(Double.self, forKey: .dynamicRange) ?? d.dynamicRange
        threshold = try c.decodeIfPresent(Double.self, forKey: .threshold) ?? d.threshold
        externalKey = try c.decodeIfPresent(Bool.self, forKey: .externalKey) ?? d.externalKey
        sanitize()
    }

    /// Keeps every value in range (loaded files, gestures).
    mutating func sanitize() {
        func fin(_ v: Double, _ fallback: Double) -> Double { v.isFinite ? v : fallback }
        frequency = min(max(fin(frequency, 1000), Self.minFrequency), Self.maxFrequency)
        gain = min(max(fin(gain, 0), -Self.maxGain), Self.maxGain)
        q = min(max(fin(q, 0.707), Self.minQ), Self.maxQ)
        if !Self.slopes.contains(slope) { slope = Self.slopes.min { abs($0 - slope) < abs($1 - slope) } ?? 24 }
        dynamicRange = min(max(fin(dynamicRange, -6), -24), 24)
        threshold = min(max(fin(threshold, -30), -80), 0)
    }

    /// Whether this band changes the sound at all.
    var isAudible: Bool { used && enabled }
}

/// The whole EQ: what the project saves.
struct PrismPatch: Codable, Equatable {
    static let bandCount = 24
    /// The display's ± dB grid ranges (RANGE key). Saved with the patch.
    static let displayRanges: [Double] = [3, 6, 12, 24, 30, 36]

    var bands = [PrismBand](repeating: PrismBand(), count: PrismPatch.bandCount)
    var outputGain = 0.0          // dB, −24 … +24
    var gainScale = 100.0         // % applied to every band's gain, 0 … 200
    var attackMs = 15.0           // dynamic bands
    var releaseMs = 150.0
    var analyzer = 3              // 0 off, 1 pre, 2 post, 3 pre + post
    var displayRange = 12.0       // ± dB shown
    /// PHASE: false = ZERO LATENCY (minimum phase), true = LINEAR PHASE.
    var linearPhase = false
    /// LINEAR PHASE resolution: 0 LOW, 1 MEDIUM, 2 HIGH, 3 MAX (PrismLinear.taps).
    var resolution = 1

    init() {}

    /// Samples this patch delays the audio by at `sampleRate`.
    func latency(sampleRate: Double) -> Int {
        linearPhase ? PrismLinear.latency(resolution: resolution, sampleRate: sampleRate) : 0
    }

    /// Some band listens to the sidechain.
    var usesSidechain: Bool { bands.contains { $0.used && $0.dynamic && $0.externalKey && $0.shape.hasGain } }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = PrismPatch()
        var b = try c.decodeIfPresent([PrismBand].self, forKey: .bands) ?? d.bands
        if b.count > Self.bandCount { b = Array(b.prefix(Self.bandCount)) }
        while b.count < Self.bandCount { b.append(PrismBand()) }
        bands = b
        outputGain = try c.decodeIfPresent(Double.self, forKey: .outputGain) ?? d.outputGain
        gainScale = try c.decodeIfPresent(Double.self, forKey: .gainScale) ?? d.gainScale
        attackMs = try c.decodeIfPresent(Double.self, forKey: .attackMs) ?? d.attackMs
        releaseMs = try c.decodeIfPresent(Double.self, forKey: .releaseMs) ?? d.releaseMs
        analyzer = try c.decodeIfPresent(Int.self, forKey: .analyzer) ?? d.analyzer
        displayRange = try c.decodeIfPresent(Double.self, forKey: .displayRange) ?? d.displayRange
        linearPhase = try c.decodeIfPresent(Bool.self, forKey: .linearPhase) ?? d.linearPhase
        resolution = try c.decodeIfPresent(Int.self, forKey: .resolution) ?? d.resolution
        sanitize()
    }

    mutating func sanitize() {
        func fin(_ v: Double, _ fallback: Double) -> Double { v.isFinite ? v : fallback }
        for i in bands.indices { bands[i].sanitize() }
        outputGain = min(max(fin(outputGain, 0), -24), 24)
        gainScale = min(max(fin(gainScale, 100), 0), 200)
        attackMs = min(max(fin(attackMs, 15), 0.5), 500)
        releaseMs = min(max(fin(releaseMs, 150), 5), 5000)
        analyzer = min(max(analyzer, 0), 3)
        displayRange = Self.displayRanges.contains(displayRange) ? displayRange : 12
        resolution = min(max(resolution, 0), PrismLinear.resolutions.count - 1)
    }
}

// MARK: - One filter section

/// One zero-delay-feedback section: a second-order SVF (or a first-order one-pole for odd
/// cut slopes). Output = m0·input + m1·band + m2·low.
struct PrismSection {
    var firstOrder = false
    var g: Float = 0.1
    var k: Float = 1.414
    var a1: Float = 0, a2: Float = 0, a3: Float = 0
    var m0: Float = 1, m1: Float = 0, m2: Float = 0

    /// A section that passes the signal unchanged.
    static let identity = PrismSection()

    static func second(g: Double, k: Double, m0: Double, m1: Double, m2: Double) -> PrismSection {
        var s = PrismSection()
        let a1 = 1 / (1 + g * (g + k))
        s.g = Float(g); s.k = Float(k)
        s.a1 = Float(a1); s.a2 = Float(g * a1); s.a3 = Float(g * g * a1)
        s.m0 = Float(m0); s.m1 = Float(m1); s.m2 = Float(m2)
        return s
    }

    static func first(g: Double, m0: Double, m2: Double) -> PrismSection {
        var s = PrismSection()
        s.firstOrder = true
        s.g = Float(g); s.k = 0
        s.a1 = Float(g / (1 + g))
        s.m0 = Float(m0); s.m1 = 0; s.m2 = Float(m2)
        return s
    }

    /// Filter memory for one channel of one section.
    struct Lane {
        var ic1: Float = 0
        var ic2: Float = 0
    }

    @inline(__always) func tick(_ x: Float, _ s: inout Lane) -> Float {
        if firstOrder {
            let v = (x - s.ic1) * a1
            let lp = v + s.ic1
            s.ic1 = lp + v
            return m0 * x + m2 * lp
        }
        let v3 = x - s.ic2
        let v1 = a1 * s.ic1 + a2 * v3
        let v2 = s.ic2 + a2 * s.ic1 + a3 * v3
        s.ic1 = 2 * v1 - s.ic1
        s.ic2 = 2 * v2 - s.ic2
        return m0 * x + m1 * v1 + m2 * v2
    }

    /// |H|² in dB at the pre-warped frequency `t = tan(π f / fs)`. Exact for the digital
    /// filter above (the SVF is the bilinear transform of this prototype).
    func magnitudeDB(tanW t: Double) -> Double {
        10 * log10(max(magnitudeSquared(tanW: t), 1e-30))
    }

    /// |H|² (linear) at the pre-warped frequency `t`: what LINEAR PHASE builds its FIR from.
    func magnitudeSquared(tanW t: Double) -> Double {
        let w = t / Double(max(g, 1e-9))
        let m0 = Double(self.m0), m1 = Double(self.m1), m2 = Double(self.m2)
        let nr: Double, ni: Double, d: Double
        if firstOrder {
            nr = m0 + m2; ni = m0 * w; d = 1 + w * w
        } else {
            let k = Double(self.k)
            nr = m0 * (1 - w * w) + m2
            ni = (m0 * k + m1) * w
            d = (1 - w * w) * (1 - w * w) + (k * w) * (k * w)
        }
        return (nr * nr + ni * ni) / max(d, 1e-30)
    }
}

// MARK: - Band design (shared by the DSP and the face)

enum PrismEQMath {
    /// Longest cascade a band can need: 96 dB/oct = 16th order = 8 second-order sections.
    static let maxSections = 8

    @inline(__always) static func prewarp(_ frequency: Double, _ sampleRate: Double) -> Double {
        let f = min(max(frequency, 5), sampleRate * 0.49)
        return tan(Double.pi * f / sampleRate)
    }

    /// Writes the band's sections into `out` and returns how many. `gainDB` is the gain to
    /// use (static gain × scale, plus any dynamic movement).
    static func design(shape: PrismShape, frequency: Double, gainDB: Double, q: Double, slope: Int,
                       sampleRate: Double, into out: UnsafeMutablePointer<PrismSection>) -> Int {
        let t = prewarp(frequency, sampleRate)
        let Q = min(max(q, PrismBand.minQ), PrismBand.maxQ)
        let A = pow(10, gainDB / 40)
        switch shape {
        case .bell:
            let k = 1 / (Q * A)
            out[0] = .second(g: t, k: k, m0: 1, m1: k * (A * A - 1), m2: 0)
            return 1
        case .lowShelf:
            let k = 1 / Q
            out[0] = .second(g: t / A.squareRoot(), k: k, m0: 1, m1: k * (A - 1), m2: A * A - 1)
            return 1
        case .highShelf, .tiltShelf:
            let k = 1 / Q
            // Tilt: a high shelf of the full gain, the whole curve lowered by half of it, so it
            // pivots around the frequency (−gain/2 at the bottom, +gain/2 at the top).
            let trim = shape == .tiltShelf ? 1 / A : 1
            out[0] = .second(g: t * A.squareRoot(), k: k, m0: A * A * trim, m1: k * (1 - A) * A * trim, m2: (1 - A * A) * trim)
            return 1
        case .notch:
            let k = 1 / Q
            out[0] = .second(g: t, k: k, m0: 1, m1: -k, m2: 0)
            return 1
        case .bandPass:
            let k = 1 / Q
            out[0] = .second(g: t, k: k, m0: 0, m1: k, m2: 0)
            return 1
        case .lowCut, .highCut:
            let hp = shape == .lowCut
            let order = max(1, min(slope / 6, 16))
            var n = 0
            if order % 2 == 1 {
                out[n] = hp ? PrismSection.first(g: t, m0: 1, m2: -1) : PrismSection.first(g: t, m0: 0, m2: 1)
                n += 1
            }
            let pairs = order / 2
            // Butterworth pole Qs; the band's Q adds resonance to the sharpest pair
            // (Q 0.707 = flat Butterworth).
            let resonance = Q / 0.7071
            for i in 0..<pairs {
                let theta = order % 2 == 0 ? Double.pi * Double(2 * i + 1) / Double(2 * order)
                                           : Double.pi * Double(i + 1) / Double(order)
                var sq = 1 / (2 * cos(theta))
                if i == pairs - 1 { sq *= resonance }
                let k = 1 / max(sq, 0.05)
                out[n] = hp ? PrismSection.second(g: t, k: k, m0: 1, m1: -k, m2: -1) : PrismSection.second(g: t, k: k, m0: 0, m1: 0, m2: 1)
                n += 1
            }
            return n
        }
    }

    /// The gain this band runs at before any dynamic movement.
    static func staticGain(_ band: PrismBand, scale: Double) -> Double {
        band.shape.hasGain && band.enabled ? band.gain * scale / 100 : 0
    }

    /// The band's response in dB at `frequency`. Main thread (the face's curves).
    static func magnitudeDB(_ band: PrismBand, gainDB: Double, at frequency: Double, sampleRate: Double) -> Double {
        curve(band, gainDB: gainDB, frequencies: [frequency], sampleRate: sampleRate)[0]
    }

    /// One band's response sampled at many frequencies (designs once). Main thread.
    static func curve(_ band: PrismBand, gainDB: Double, frequencies: [Double], sampleRate: Double) -> [Double] {
        var sections = [PrismSection](repeating: .identity, count: maxSections)
        return sections.withUnsafeMutableBufferPointer { buf -> [Double] in
            let n = design(shape: band.shape, frequency: band.frequency, gainDB: gainDB, q: band.q, slope: band.slope,
                           sampleRate: sampleRate, into: buf.baseAddress!)
            return frequencies.map { f in
                let t = prewarp(f, sampleRate)
                var sum = 0.0
                for i in 0..<n { sum += buf[i].magnitudeDB(tanW: t) }
                return sum
            }
        }
    }
}

// MARK: - Automatable parameters

/// The EQ's automatable parameters: FREQ, GAIN, Q and ON of every band, plus OUTPUT and SCALE.
/// IDs look like "prismeq.3.gain" (band 3) and "prismeq.output". Each has a fixed index, so
/// the audio thread keeps automated values in a flat array.
enum PrismParam {
    enum Field: Int, CaseIterable { case freq = 0, gain, q, on }
    static let perBand = 4
    static let outputIndex = PrismPatch.bandCount * perBand
    static let scaleIndex = outputIndex + 1
    static let count = scaleIndex + 1
    static let output = ParameterID("prismeq.output")
    static let scale = ParameterID("prismeq.scale")

    static func name(_ f: Field) -> String { ["freq", "gain", "q", "on"][f.rawValue] }
    static func id(band: Int, _ f: Field) -> ParameterID { ParameterID("prismeq.\(band + 1).\(name(f))") }
    static func id(index: Int) -> ParameterID {
        if index == outputIndex { return output }
        if index == scaleIndex { return scale }
        return id(band: index / perBand, Field(rawValue: index % perBand) ?? .freq)
    }

    /// The parameter's slot, or nil when the ID is not one of the EQ's. Reads the bytes
    /// directly, so it never allocates (the audio thread calls it).
    static func index(of id: ParameterID) -> Int? {
        let prefix: StaticString = "prismeq."
        var it = id.rawValue.utf8.makeIterator()
        let prefixMatches = prefix.withUTF8Buffer { p -> Bool in
            for c in p { guard it.next() == c else { return false } }
            return true
        }
        guard prefixMatches, let first = it.next() else { return nil }
        if first >= 48 && first <= 57 {
            var n = Int(first - 48)
            var c = it.next()
            while let d = c, d >= 48 && d <= 57 { n = n * 10 + Int(d - 48); c = it.next() }
            guard c == 46, n >= 1, n <= PrismPatch.bandCount, let f = it.next() else { return nil }
            let field: Int
            switch f {
            case 102: field = Field.freq.rawValue      // f
            case 103: field = Field.gain.rawValue      // g
            case 113: field = Field.q.rawValue         // q
            case 111: field = Field.on.rawValue        // o
            default: return nil
            }
            return (n - 1) * perBand + field
        }
        switch first {
        case 111: return outputIndex                   // o
        case 115: return scaleIndex                    // s
        default: return nil
        }
    }

    /// The parameter's range, units and default (automation lanes, readouts).
    static func spec(_ id: ParameterID) -> ParameterSpec? {
        guard let i = index(of: id) else { return nil }
        if i == outputIndex { return ParameterSpec(id: id, label: "OUTPUT", minimum: -24, maximum: 24, defaultValue: 0, unit: .decibels) }
        if i == scaleIndex { return ParameterSpec(id: id, label: "SCALE", minimum: 0, maximum: 200, defaultValue: 100, unit: .percent) }
        let band = i / perBand + 1
        switch Field(rawValue: i % perBand) ?? .freq {
        case .freq:
            return ParameterSpec(id: id, label: "BAND \(band) FREQ", minimum: PrismBand.minFrequency, maximum: PrismBand.maxFrequency,
                                 defaultValue: 1000, unit: .hertz, taper: .logarithmic)
        case .gain:
            return ParameterSpec(id: id, label: "BAND \(band) GAIN", minimum: -PrismBand.maxGain, maximum: PrismBand.maxGain, defaultValue: 0, unit: .decibels)
        case .q:
            return ParameterSpec(id: id, label: "BAND \(band) Q", minimum: PrismBand.minQ, maximum: PrismBand.maxQ, defaultValue: 1,
                                 unit: .none, taper: .logarithmic)
        case .on:
            return .toggle(id, label: "BAND \(band) ON", defaultOn: true)
        }
    }

    /// What the patch itself says for this parameter (the line an empty lane draws).
    static func value(_ index: Int, in patch: PrismPatch) -> Double {
        if index == outputIndex { return patch.outputGain }
        if index == scaleIndex { return patch.gainScale }
        let b = patch.bands[index / perBand]
        switch Field(rawValue: index % perBand) ?? .freq {
        case .freq: return b.frequency
        case .gain: return b.gain
        case .q: return b.q
        case .on: return b.enabled ? 1 : 0
        }
    }

    /// Every parameter worth offering for this patch: the bands in use, then OUTPUT and SCALE.
    static func specs(for patch: PrismPatch) -> [ParameterSpec] {
        var out: [ParameterSpec] = []
        for (b, band) in patch.bands.enumerated() where band.used {
            for f in Field.allCases where f != .gain || band.shape.hasGain {
                if let s = spec(id(band: b, f)) { out.append(s) }
            }
        }
        if let o = spec(output) { out.append(o) }
        if let s = spec(scale) { out.append(s) }
        return out
    }

    /// The patch with automated values (NaN = not automated) laid over it.
    static func applying(_ values: [Double], to patch: PrismPatch) -> PrismPatch {
        guard values.count == count, values.contains(where: { !$0.isNaN }) else { return patch }
        var p = patch
        for b in 0..<PrismPatch.bandCount {
            let base = b * perBand
            if !values[base].isNaN { p.bands[b].frequency = values[base] }
            if !values[base + 1].isNaN { p.bands[b].gain = values[base + 1] }
            if !values[base + 2].isNaN { p.bands[b].q = values[base + 2] }
            if !values[base + 3].isNaN { p.bands[b].enabled = values[base + 3] >= 0.5 }
        }
        if !values[outputIndex].isNaN { p.outputGain = values[outputIndex] }
        if !values[scaleIndex].isNaN { p.gainScale = values[scaleIndex] }
        p.sanitize()
        return p
    }

    /// Which parameters changed between two patches, with their new values (latch writing).
    static func changes(from old: PrismPatch, to new: PrismPatch) -> [(ParameterID, Double)] {
        var out: [(ParameterID, Double)] = []
        for b in 0..<PrismPatch.bandCount where old.bands[b] != new.bands[b] && new.bands[b].used {
            for f in Field.allCases {
                let i = b * perBand + f.rawValue
                let v = value(i, in: new)
                if value(i, in: old) != v { out.append((id(index: i), v)) }
            }
        }
        if old.outputGain != new.outputGain { out.append((output, new.outputGain)) }
        if old.gainScale != new.gainScale { out.append((scale, new.gainScale)) }
        return out
    }
}

// MARK: - Mailbox (face → DSP) and readback (DSP → face)

/// Settings the audio thread runs with, apart from the bands.
struct PrismGlobals {
    var outputDB: Double = 0
    var gainScale: Double = 100
    var attackMs: Double = 15
    var releaseMs: Double = 150
    var soloBand = -1
    var analyzerPre = true
    var analyzerPost = true
    var linear = false
    var resolution = 1
}

final class PrismMailbox {
    private let lock = RealtimeLock()
    private let bands: UnsafeMutablePointer<PrismBand>
    private var globals = PrismGlobals()
    private var version: UInt64 = 1
    /// Which parameters have automation lanes (anything else drops its automated value).
    private let automated: UnsafeMutablePointer<Bool>
    /// Live dynamic movement (dB) of every band, written by the audio thread.
    private let dynamicGain: UnsafeMutablePointer<Float>
    /// The automated values the audio thread runs with (NaN = none), written by the audio thread.
    private let automatedValues: UnsafeMutablePointer<Double>
    /// LINEAR PHASE's convolver, made on the main thread the first time it is needed and handed
    /// to the audio thread here. Every one made is kept until the mailbox goes, so the audio
    /// thread never lets go of the last reference to one.
    private var linearEngine: PrismLinearEngine?
    private var retiredEngines: [PrismLinearEngine] = []

    init() {
        bands = .allocate(capacity: PrismPatch.bandCount)
        bands.initialize(repeating: PrismBand(), count: PrismPatch.bandCount)
        automated = .allocate(capacity: PrismParam.count)
        automated.initialize(repeating: false, count: PrismParam.count)
        dynamicGain = .allocate(capacity: PrismPatch.bandCount)
        dynamicGain.initialize(repeating: 0, count: PrismPatch.bandCount)
        automatedValues = .allocate(capacity: PrismParam.count)
        automatedValues.initialize(repeating: .nan, count: PrismParam.count)
    }

    deinit {
        bands.deinitialize(count: PrismPatch.bandCount); bands.deallocate()
        automated.deallocate()
        dynamicGain.deallocate()
        automatedValues.deallocate()
    }

    /// Main thread.
    func publish(_ patch: PrismPatch, solo: Int?) {
        lock.withLock {
            for i in 0..<PrismPatch.bandCount { bands[i] = i < patch.bands.count ? patch.bands[i] : PrismBand() }
            globals.outputDB = patch.outputGain
            globals.gainScale = patch.gainScale
            globals.attackMs = patch.attackMs
            globals.releaseMs = patch.releaseMs
            globals.soloBand = solo ?? -1
            globals.analyzerPre = patch.analyzer == 1 || patch.analyzer == 3
            globals.analyzerPost = patch.analyzer >= 2
            globals.linear = patch.linearPhase
            globals.resolution = patch.resolution
            version &+= 1
        }
    }

    /// Main thread: makes sure LINEAR PHASE has a convolver at `sampleRate` (allocated here,
    /// never on the audio thread).
    func ensureLinearEngine(sampleRate: Double) {
        if let e = linearEngine, e.sampleRate == sampleRate { return }
        let e = PrismLinearEngine(sampleRate: sampleRate)
        lock.withLock {
            if let old = linearEngine { retiredEngines.append(old) }
            linearEngine = e
            version &+= 1
        }
    }

    var hasLinearEngine: Bool { lock.withLock { linearEngine != nil } }

    /// Main thread: the parameters that have automation lanes on this slot's track.
    func setAutomated(_ ids: Set<ParameterID>) {
        var mask = [Bool](repeating: false, count: PrismParam.count)
        for id in ids { if let i = PrismParam.index(of: id) { mask[i] = true } }
        lock.withLock {
            var changed = false
            for i in 0..<PrismParam.count where automated[i] != mask[i] { automated[i] = mask[i]; changed = true }
            if changed { version &+= 1 }
        }
    }

    /// Main thread: each band's live dynamic movement in dB.
    func readDynamicGains() -> [Float] {
        lock.withLock { Array(UnsafeBufferPointer(start: dynamicGain, count: PrismPatch.bandCount)) }
    }

    /// Main thread: the automated value of every parameter (NaN = not automated).
    func readAutomatedValues() -> [Double] {
        lock.withLock { Array(UnsafeBufferPointer(start: automatedValues, count: PrismParam.count)) }
    }

    /// Audio thread. Copies new settings when there are any; writes the readback. Never waits.
    @inline(__always) func exchange(seen: inout UInt64, bands out: UnsafeMutablePointer<PrismBand>,
                                    globals g: inout PrismGlobals, automated mask: UnsafeMutablePointer<Bool>,
                                    dynamic: UnsafePointer<Float>, values: UnsafePointer<Double>,
                                    linear: inout PrismLinearEngine?) -> Bool {
        guard lock.tryLock() else { return false }
        var changed = false
        if version != seen {
            out.update(from: bands, count: PrismPatch.bandCount)
            mask.update(from: automated, count: PrismParam.count)
            g = globals
            if linear !== linearEngine { linear = linearEngine }
            seen = version
            changed = true
        }
        dynamicGain.update(from: dynamic, count: PrismPatch.bandCount)
        automatedValues.update(from: values, count: PrismParam.count)
        lock.unlock()
        return changed
    }
}

/// The analyzer's view of the audio: the last `size` samples before and after the EQ (mono
/// sum), and the sidechain key when one is connected. Written by the audio thread with `tryLock`
/// (a busy lock only skips one block of the picture), read by the face.
final class PrismAnalyzerTap {
    static let size = 4096
    private let lock = RealtimeLock()
    private let pre: UnsafeMutablePointer<Float>
    private let post: UnsafeMutablePointer<Float>
    private let key: UnsafeMutablePointer<Float>
    private var write = 0
    /// Blocks since the key last arrived (the face hides the key trace once it stops).
    private var keyAge = Int.max / 2
    private(set) var sampleRate: Double = 48_000

    init() {
        pre = .allocate(capacity: Self.size); pre.initialize(repeating: 0, count: Self.size)
        post = .allocate(capacity: Self.size); post.initialize(repeating: 0, count: Self.size)
        key = .allocate(capacity: Self.size); key.initialize(repeating: 0, count: Self.size)
    }

    deinit { pre.deallocate(); post.deallocate(); key.deallocate() }

    func setSampleRate(_ rate: Double) { sampleRate = rate }

    /// Audio thread. `keyL` / `keyR` nil = no sidechain this block.
    @inline(__always) func push(pre preMono: UnsafePointer<Float>, postL: UnsafePointer<Float>, postR: UnsafePointer<Float>,
                                keyL: UnsafePointer<Float>?, keyR: UnsafePointer<Float>?, frames: Int) {
        guard lock.tryLock() else { return }
        var w = write
        for i in 0..<frames {
            pre[w] = preMono[i]
            post[w] = 0.5 * (postL[i] + postR[i])
            if let keyL, let keyR { key[w] = 0.5 * (keyL[i] + keyR[i]) } else { key[w] = 0 }
            w += 1
            if w == Self.size { w = 0 }
        }
        write = w
        keyAge = keyL != nil ? 0 : min(keyAge + 1, Int.max / 2)
        lock.unlock()
    }

    /// Main thread: the latest window, oldest sample first. Returns true when the key is live
    /// (it arrived within the last few blocks) and was copied into `outKey`.
    @discardableResult
    func copy(pre outPre: UnsafeMutablePointer<Float>, post outPost: UnsafeMutablePointer<Float>,
              key outKey: UnsafeMutablePointer<Float>? = nil) -> Bool {
        lock.withLock {
            let head = Self.size - write
            outPre.update(from: pre + write, count: head)
            outPost.update(from: post + write, count: head)
            outKey?.update(from: key + write, count: head)
            if write > 0 {
                (outPre + head).update(from: pre, count: write)
                (outPost + head).update(from: post, count: write)
                (outKey.map { $0 + head })?.update(from: key, count: write)
            }
            return keyAge < 8
        }
    }
}

// MARK: - The processor

final class PrismEQProcessor: AudioProcessor, SidechainReceiver {
    let typeID = "danger.prismeq"
    let mailbox = PrismMailbox()
    let tap = PrismAnalyzerTap()

    private static let bands = PrismPatch.bandCount
    private static let subBlock = 32
    /// Samples a PHASE or RESOLUTION change fades out over, and back in over.
    private static let switchFade = 480

    /// Main thread: the delay the current patch adds (0 in ZERO LATENCY). The slot's dry path and
    /// the mixer's delay compensation read it when the graph is built.
    private(set) var reportedLatency = 0
    var latencySamples: Int { reportedLatency }
    /// Main thread: called when `latencySamples` changes, so the graph is rebuilt around it.
    var onLatencyChange: (() -> Void)?
    private var lastPatch = PrismPatch()

    private var sampleRate = 48_000.0
    private var seen: UInt64 = 0
    /// Settings as the face sent them, and as the audio runs them (automation laid over).
    private var mailGlobals = PrismGlobals()
    private var globals = PrismGlobals()
    /// Automation: which parameters have lanes, and their latest values (NaN = none).
    private let automatedMask: UnsafeMutablePointer<Bool>
    private let autoValues: UnsafeMutablePointer<Double>
    private var automationMoved = false
    /// Settings as last received.
    private let target: UnsafeMutablePointer<PrismBand>
    /// Settings the filters were last designed for (to spot structural changes).
    private let running: UnsafeMutablePointer<PrismBand>
    /// Smoothed values per band: log2 frequency, gain dB, log2 Q.
    private let curLogF: UnsafeMutablePointer<Double>
    private let curGain: UnsafeMutablePointer<Double>
    private let curLogQ: UnsafeMutablePointer<Double>
    private let needsDesign: UnsafeMutablePointer<Bool>
    private let live: UnsafeMutablePointer<Bool>
    private let sections: UnsafeMutablePointer<PrismSection>      // bands × maxSections
    private let sectionCount: UnsafeMutablePointer<Int>
    private let lanes: UnsafeMutablePointer<PrismSection.Lane>     // bands × maxSections × 2
    // Dynamic EQ detector per band: a band-pass at the band's frequency and an envelope.
    private let detector: UnsafeMutablePointer<PrismSection>
    private let detectorLanes: UnsafeMutablePointer<PrismSection.Lane>   // bands × 2
    private let envelope: UnsafeMutablePointer<Float>
    private let dynamicGain: UnsafeMutablePointer<Float>
    private var attackCoef: Float = 0.99
    private var releaseCoef: Float = 0.999
    // Solo (audition): a band-pass on the output at the soloed band.
    private var solo = PrismSection.identity
    private var soloL = PrismSection.Lane(), soloR = PrismSection.Lane()
    private var soloActive = -1
    private var output = SmoothedValue(1)
    private var preScratch: UnsafeMutablePointer<Float>
    private var preCapacity: Int
    private(set) var peakL: Float = 0
    private(set) var peakR: Float = 0
    // Sidechain key for the block being processed (set by the engine just before `process`).
    private var keyL: UnsafePointer<Float>?
    private var keyR: UnsafePointer<Float>?
    private var keyFrames = 0
    // LINEAR PHASE: the convolver (from the mailbox), the mode the audio is in now and the
    // fade between modes.
    private var linear: PrismLinearEngine?
    private var runningLinear = false
    private var runningResolution = 1
    private var fadeGain: Float = 1
    private var fadeStep: Float = 0
    private var linearChanged = true

    init() {
        let n = Self.bands, m = PrismEQMath.maxSections
        target = .allocate(capacity: n); target.initialize(repeating: PrismBand(), count: n)
        running = .allocate(capacity: n); running.initialize(repeating: PrismBand(), count: n)
        curLogF = .allocate(capacity: n); curLogF.initialize(repeating: log2(1000), count: n)
        curGain = .allocate(capacity: n); curGain.initialize(repeating: 0, count: n)
        curLogQ = .allocate(capacity: n); curLogQ.initialize(repeating: log2(0.707), count: n)
        needsDesign = .allocate(capacity: n); needsDesign.initialize(repeating: true, count: n)
        live = .allocate(capacity: n); live.initialize(repeating: false, count: n)
        sections = .allocate(capacity: n * m); sections.initialize(repeating: .identity, count: n * m)
        sectionCount = .allocate(capacity: n); sectionCount.initialize(repeating: 0, count: n)
        lanes = .allocate(capacity: n * m * 2); lanes.initialize(repeating: PrismSection.Lane(), count: n * m * 2)
        detector = .allocate(capacity: n); detector.initialize(repeating: .identity, count: n)
        detectorLanes = .allocate(capacity: n * 2); detectorLanes.initialize(repeating: PrismSection.Lane(), count: n * 2)
        envelope = .allocate(capacity: n); envelope.initialize(repeating: 0, count: n)
        dynamicGain = .allocate(capacity: n); dynamicGain.initialize(repeating: 0, count: n)
        automatedMask = .allocate(capacity: PrismParam.count); automatedMask.initialize(repeating: false, count: PrismParam.count)
        autoValues = .allocate(capacity: PrismParam.count); autoValues.initialize(repeating: .nan, count: PrismParam.count)
        let scratch = 4096
        preCapacity = scratch
        preScratch = .allocate(capacity: scratch); preScratch.initialize(repeating: 0, count: scratch)
    }

    deinit {
        let n = Self.bands
        target.deinitialize(count: n); target.deallocate()
        running.deinitialize(count: n); running.deallocate()
        curLogF.deallocate(); curGain.deallocate(); curLogQ.deallocate()
        needsDesign.deallocate(); live.deallocate()
        sections.deallocate(); sectionCount.deallocate(); lanes.deallocate()
        detector.deallocate(); detectorLanes.deallocate(); envelope.deallocate(); dynamicGain.deallocate()
        preScratch.deallocate()
        automatedMask.deallocate(); autoValues.deallocate()
    }

    /// Main thread: every new patch from the face (or the project). Posts it to the audio thread,
    /// makes LINEAR PHASE's convolver the first time it is wanted, and reports a latency change.
    func publish(_ patch: PrismPatch, solo: Int?) {
        lastPatch = patch
        if patch.linearPhase { mailbox.ensureLinearEngine(sampleRate: sampleRate) }
        mailbox.publish(patch, solo: solo)
        updateLatency()
    }

    private func updateLatency() {
        let l = lastPatch.latency(sampleRate: sampleRate)
        guard l != reportedLatency else { return }
        reportedLatency = l
        onLatencyChange?()
    }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        self.sampleRate = sampleRate > 0 ? sampleRate : 48_000
        tap.setSampleRate(self.sampleRate)
        if maximumFrames > preCapacity {
            preScratch.deallocate()
            preCapacity = maximumFrames
            preScratch = .allocate(capacity: preCapacity)
            preScratch.initialize(repeating: 0, count: preCapacity)
        }
        output.configure(smoothingSeconds: 0.02, sampleRate: self.sampleRate)
        updateDetectorTimes()
        for b in 0..<Self.bands { needsDesign[b] = true }
        // A convolver made at another rate is replaced (main thread, before the audio sees it).
        if lastPatch.linearPhase || mailbox.hasLinearEngine { mailbox.ensureLinearEngine(sampleRate: self.sampleRate) }
        updateLatency()
        reset()
    }

    func reset() {
        let n = Self.bands
        lanes.update(repeating: PrismSection.Lane(), count: n * PrismEQMath.maxSections * 2)
        detectorLanes.update(repeating: PrismSection.Lane(), count: n * 2)
        envelope.update(repeating: 0, count: n)
        dynamicGain.update(repeating: 0, count: n)
        soloL = PrismSection.Lane(); soloR = PrismSection.Lane()
        // Jump straight to the settings (no glide after a reset).
        for b in 0..<n { snap(b, effectiveBand(b)) }
        output.snap()
        runningLinear = globals.linear && linear != nil
        runningResolution = globals.resolution
        if runningLinear { linear?.reset(resolution: runningResolution) }
        linearChanged = true
        fadeGain = 1; fadeStep = 0
    }

    /// Audio thread, right before `process`: this block's sidechain key (nil = none).
    func setSidechain(left: UnsafePointer<Float>?, right: UnsafePointer<Float>?, frames: Int) {
        keyL = left; keyR = right; keyFrames = frames
    }

    /// Audio thread: automation. The value rides over the face's setting until the lane goes
    /// away (the engine tells the mailbox which parameters have lanes).
    func setParameter(_ id: ParameterID, value: Double) {
        guard let i = PrismParam.index(of: id), value.isFinite else { return }
        let v: Double
        if i == PrismParam.outputIndex {
            v = min(max(value, -24), 24)
        } else if i == PrismParam.scaleIndex {
            v = min(max(value, 0), 200)
        } else {
            switch PrismParam.Field(rawValue: i % PrismParam.perBand) ?? .freq {
            case .freq: v = min(max(value, PrismBand.minFrequency), PrismBand.maxFrequency)
            case .gain: v = min(max(value, -PrismBand.maxGain), PrismBand.maxGain)
            case .q: v = min(max(value, PrismBand.minQ), PrismBand.maxQ)
            case .on: v = value >= 0.5 ? 1 : 0
            }
        }
        autoValues[i] = v
        automationMoved = true
    }

    /// A band as the audio runs it: the face's setting with any automated value over it.
    @inline(__always) private func effectiveBand(_ b: Int) -> PrismBand {
        var t = target[b]
        let base = b * PrismParam.perBand
        let f = autoValues[base], g = autoValues[base + 1], q = autoValues[base + 2], on = autoValues[base + 3]
        if !f.isNaN { t.frequency = f }
        if !g.isNaN { t.gain = g }
        if !q.isNaN { t.q = q }
        if !on.isNaN { t.enabled = on >= 0.5 }
        return t
    }

    private func updateDetectorTimes() {
        attackCoef = Float(exp(-1 / (max(globals.attackMs, 0.5) * 0.001 * sampleRate)))
        releaseCoef = Float(exp(-1 / (max(globals.releaseMs, 5) * 0.001 * sampleRate)))
    }

    private func snap(_ b: Int, _ t: PrismBand) {
        curLogF[b] = log2(t.frequency)
        curGain[b] = PrismEQMath.staticGain(t, scale: globals.gainScale)
        curLogQ[b] = log2(t.q)
        needsDesign[b] = true
    }

    /// Takes new settings. Structural changes (shape, slope, placement, band added) clear
    /// that band's memory; value changes glide.
    private func adopt() {
        globals = mailGlobals
        let ao = autoValues[PrismParam.outputIndex], asc = autoValues[PrismParam.scaleIndex]
        if !ao.isNaN { globals.outputDB = ao }
        if !asc.isNaN { globals.gainScale = asc }
        output.set(Double(Gain.linear(fromDecibels: Float(globals.outputDB))))
        updateDetectorTimes()
        for b in 0..<Self.bands {
            let t = effectiveBand(b), r = running[b]
            if t.used != r.used || t.shape != r.shape || t.slope != r.slope || t.placement != r.placement
                || (t.shape.hasGain ? false : t.enabled != r.enabled) {
                clear(b)
                snap(b, t)
                if !r.used || !r.enabled {
                    // A new band starts flat and glides to its gain.
                    curGain[b] = 0
                }
            }
            if t.dynamic != r.dynamic || t.externalKey != r.externalKey {
                envelope[b] = 0; dynamicGain[b] = 0
                (detectorLanes + b * 2).update(repeating: PrismSection.Lane(), count: 2)
            }
            running[b] = t
            needsDesign[b] = true
        }
        linearChanged = true
    }

    private func clear(_ b: Int) {
        let m = PrismEQMath.maxSections
        (lanes + b * m * 2).update(repeating: PrismSection.Lane(), count: m * 2)
        (detectorLanes + b * 2).update(repeating: PrismSection.Lane(), count: 2)
    }

    /// The mode the face asks for (LINEAR PHASE only once its convolver has arrived).
    private var wantsLinear: Bool { globals.linear && linear != nil }

    func process(_ block: StereoBlock) {
        let frames = block.frames
        guard frames > 0 else { keyL = nil; keyR = nil; return }
        let received = mailbox.exchange(seen: &seen, bands: target, globals: &mailGlobals, automated: automatedMask,
                                        dynamic: dynamicGain, values: autoValues, linear: &linear)
        if received {
            // A lane that went away hands the parameter back to the face.
            for i in 0..<PrismParam.count where !automatedMask[i] { autoValues[i] = .nan }
        }
        if received || automationMoved {
            automationMoved = false
            adopt()
        }
        // The key is only used when it covers the whole block.
        if keyFrames < frames { keyL = nil; keyR = nil }
        let L = block.left, R = block.right
        let tapOn = globals.analyzerPre || globals.analyzerPost
        if tapOn {
            let n = min(frames, preCapacity)
            for i in 0..<n { preScratch[i] = 0.5 * (L[i] + R[i]) }
        }

        // PHASE / RESOLUTION change: fade out in the old mode, swap at silence, fade back in.
        let modeWanted = wantsLinear, resWanted = globals.resolution
        if (modeWanted != runningLinear || (runningLinear && resWanted != runningResolution)) && fadeStep >= 0 {
            if fadeGain <= 0 {
                if runningLinear && !modeWanted {
                    // Back to ZERO LATENCY: start the SVFs clean.
                    for b in 0..<Self.bands { clear(b); needsDesign[b] = true }
                }
                runningLinear = modeWanted
                runningResolution = resWanted
                if runningLinear { linear?.reset(resolution: runningResolution) }
                linearChanged = true
                fadeStep = 1 / Float(Self.switchFade)
            } else {
                fadeStep = -1 / Float(Self.switchFade)
            }
        }

        let glide = exp(-Double(Self.subBlock) / (0.025 * sampleRate))
        var start = 0
        while start < frames {
            let n = min(Self.subBlock, frames - start)
            let kl = keyL.map { $0 + start }, kr = keyR.map { $0 + start }
            for b in 0..<Self.bands {
                let t = running[b]
                guard t.used else { live[b] = false; continue }
                prepareBand(b, t, glide: glide)
                guard live[b] else { continue }
                if runningLinear {
                    if t.dynamic && t.shape.hasGain && t.enabled { runDetector(b, t, L + start, R + start, kl, kr, n) }
                } else {
                    runBand(b, t, L + start, R + start, kl, kr, n)
                }
            }
            if !runningLinear { runSoloIfAny(L + start, R + start, n) }
            start += n
        }
        if runningLinear, let linear {
            // The whole block through the FIR; settings and dynamic movement go to the designer.
            linear.submit(bands: running, dynamic: dynamicGain, scale: globals.gainScale, changed: linearChanged)
            linearChanged = false
            linear.process(L, R, frames: frames)
            var s = 0
            while s < frames {
                let n = min(Self.subBlock, frames - s)
                runSoloIfAny(L + s, R + s, n)
                s += n
            }
        }
        // Output gain, the mode-switch fade and peaks.
        var pl: Float = peakL, pr: Float = peakR
        let fading = fadeStep != 0
        for i in 0..<frames {
            var g = output.step()
            if fading {
                fadeGain = min(max(fadeGain + fadeStep, 0), 1)
                g *= fadeGain
            }
            let l = L[i] * g, r = R[i] * g
            L[i] = l; R[i] = r
            let al = abs(l), ar = abs(r)
            if al > pl { pl = al }
            if ar > pr { pr = ar }
        }
        if fadeStep > 0 && fadeGain >= 1 { fadeStep = 0 }
        if fadeStep < 0 && fadeGain <= 0 { fadeStep = 0 }       // the swap happens next block
        peakL = pl; peakR = pr
        if tapOn {
            let n = min(frames, preCapacity)
            tap.push(pre: preScratch, postL: L, postR: R, keyL: keyL, keyR: keyR, frames: n)
        }
        // The pointers are only good for this block.
        keyL = nil; keyR = nil; keyFrames = 0
    }

    private func runSoloIfAny(_ L: UnsafeMutablePointer<Float>, _ R: UnsafeMutablePointer<Float>, _ n: Int) {
        if globals.soloBand >= 0 && globals.soloBand < Self.bands && running[globals.soloBand].used {
            runSolo(globals.soloBand, L, R, n)
        } else if soloActive >= 0 {
            soloActive = -1
        }
    }

    /// Glides the band toward its settings and redesigns its filters when anything moved.
    @inline(__always) private func prepareBand(_ b: Int, _ t: PrismBand, glide: Double) {
        let tf = log2(t.frequency), tq = log2(t.q)
        var tg = PrismEQMath.staticGain(t, scale: globals.gainScale)
        if t.dynamic && t.shape.hasGain && t.enabled { tg += Double(dynamicGain[b]) }
        var moved = needsDesign[b]
        if curLogF[b] != tf {
            let v = tf + glide * (curLogF[b] - tf)
            curLogF[b] = abs(v - tf) < 1e-4 ? tf : v; moved = true
        }
        if curLogQ[b] != tq {
            let v = tq + glide * (curLogQ[b] - tq)
            curLogQ[b] = abs(v - tq) < 1e-4 ? tq : v; moved = true
        }
        if curGain[b] != tg {
            let v = tg + glide * (curGain[b] - tg)
            curGain[b] = abs(v - tg) < 1e-3 ? tg : v; moved = true
        }
        // A gain shape at 0 dB (or a disabled cut / notch / band-pass) is a straight wire: skip it.
        let audible = t.shape.hasGain ? (curGain[b] != 0 || (t.enabled && t.dynamic)) : t.enabled
        live[b] = audible
        guard audible else { return }
        if moved {
            let f = exp2(curLogF[b]), q = exp2(curLogQ[b])
            sectionCount[b] = PrismEQMath.design(shape: t.shape, frequency: f, gainDB: curGain[b], q: q, slope: t.slope,
                                                 sampleRate: sampleRate, into: sections + b * PrismEQMath.maxSections)
            if t.dynamic && t.shape.hasGain {
                let tw = PrismEQMath.prewarp(f, sampleRate), k = 1 / max(q, 0.3)
                detector[b] = .second(g: tw, k: k, m0: 0, m1: k, m2: 0)
            }
            needsDesign[b] = false
        }
    }

    /// Above the threshold the gain moves at 2:1 until it reaches the range.
    @inline(__always) private func updateDynamicGain(_ b: Int, _ t: PrismBand, _ env: Float) {
        envelope[b] = env
        let levelDB = env > 1e-6 ? 20 * log10f(env) : -120
        let over = max(0, levelDB - Float(t.threshold))
        let span = Float(abs(t.dynamicRange))
        let move = min(over * 0.5, span)
        dynamicGain[b] = t.dynamicRange < 0 ? -move : move
    }

    /// The detector's input for one sample: the band's own signal (KEY IN) or the sidechain (KEY EXT,
    /// silence when no key is connected), on the band's placement.
    @inline(__always) private func keySample(_ t: PrismBand, _ l: Float, _ r: Float, _ kl: UnsafePointer<Float>?, _ kr: UnsafePointer<Float>?,
                                              _ i: Int) -> (Float, Float) {
        guard t.externalKey else { return (l, r) }
        guard let kl, let kr else { return (0, 0) }
        return (kl[i], kr[i])
    }

    /// LINEAR PHASE: only the dynamic detector runs here (the FIR does the filtering).
    @inline(__always) private func runDetector(_ b: Int, _ t: PrismBand, _ L: UnsafeMutablePointer<Float>, _ R: UnsafeMutablePointer<Float>,
                                               _ kl: UnsafePointer<Float>?, _ kr: UnsafePointer<Float>?, _ n: Int) {
        let det = detector[b]
        var env = envelope[b]
        let att = attackCoef, rel = releaseCoef
        @inline(__always) func follow(_ level: Float) {
            env = level > env ? level + att * (env - level) : level + rel * (env - level)
        }
        for i in 0..<n {
            let (l, r) = keySample(t, L[i], R[i], kl, kr, i)
            switch t.placement {
            case .stereo:
                let dl = det.tick(l, &detectorLanes[b * 2]), dr = det.tick(r, &detectorLanes[b * 2 + 1])
                follow(max(abs(dl), abs(dr)))
            case .left: follow(abs(det.tick(l, &detectorLanes[b * 2])))
            case .right: follow(abs(det.tick(r, &detectorLanes[b * 2])))
            case .mid: follow(abs(det.tick(0.5 * (l + r), &detectorLanes[b * 2])))
            case .side: follow(abs(det.tick(0.5 * (l - r), &detectorLanes[b * 2])))
            }
        }
        updateDynamicGain(b, t, env)
    }

    @inline(__always) private func runBand(_ b: Int, _ t: PrismBand, _ L: UnsafeMutablePointer<Float>, _ R: UnsafeMutablePointer<Float>,
                                           _ kl: UnsafePointer<Float>?, _ kr: UnsafePointer<Float>?, _ n: Int) {
        let m = PrismEQMath.maxSections
        let secs = sections + b * m
        let count = sectionCount[b]
        let laneA = lanes + b * m * 2       // first channel (L, M or S)
        let laneB = laneA + m               // second channel (R)
        let dyn = t.dynamic && t.shape.hasGain && t.enabled
        let ext = dyn && t.externalKey
        let det = detector[b]
        var env = envelope[b]
        let att = attackCoef, rel = releaseCoef

        @inline(__always) func chain(_ x: Float, _ lane: UnsafeMutablePointer<PrismSection.Lane>) -> Float {
            var y = x
            for s in 0..<count { y = secs[s].tick(y, &lane[s]) }
            return y
        }
        @inline(__always) func follow(_ level: Float) {
            env = level > env ? level + att * (env - level) : level + rel * (env - level)
        }

        switch t.placement {
        case .stereo:
            for i in 0..<n {
                let l = L[i], r = R[i]
                if dyn {
                    let (dl0, dr0) = ext ? keySample(t, l, r, kl, kr, i) : (l, r)
                    let dl = det.tick(dl0, &detectorLanes[b * 2]), dr = det.tick(dr0, &detectorLanes[b * 2 + 1])
                    follow(max(abs(dl), abs(dr)))
                }
                L[i] = chain(l, laneA)
                R[i] = chain(r, laneB)
            }
        case .left:
            for i in 0..<n {
                let l = L[i]
                if dyn { follow(abs(det.tick(ext ? keySample(t, l, R[i], kl, kr, i).0 : l, &detectorLanes[b * 2]))) }
                L[i] = chain(l, laneA)
            }
        case .right:
            for i in 0..<n {
                let r = R[i]
                if dyn { follow(abs(det.tick(ext ? keySample(t, L[i], r, kl, kr, i).1 : r, &detectorLanes[b * 2]))) }
                R[i] = chain(r, laneB)
            }
        case .mid, .side:
            let mid = t.placement == .mid
            for i in 0..<n {
                let l = L[i], r = R[i]
                let mm = 0.5 * (l + r), ss = 0.5 * (l - r)
                let x = mid ? mm : ss
                if dyn {
                    if ext {
                        let (a, c) = keySample(t, l, r, kl, kr, i)
                        follow(abs(det.tick(mid ? 0.5 * (a + c) : 0.5 * (a - c), &detectorLanes[b * 2])))
                    } else {
                        follow(abs(det.tick(x, &detectorLanes[b * 2])))
                    }
                }
                let y = chain(x, laneA)
                if mid { L[i] = y + ss; R[i] = y - ss } else { L[i] = mm + y; R[i] = mm - y }
            }
        }

        if dyn {
            updateDynamicGain(b, t, env)
        } else if dynamicGain[b] != 0 {
            dynamicGain[b] = 0
        }
    }

    /// Audition: only the soloed band's frequency range is heard.
    private func runSolo(_ b: Int, _ L: UnsafeMutablePointer<Float>, _ R: UnsafeMutablePointer<Float>, _ n: Int) {
        let t = running[b]
        if soloActive != b {
            soloActive = b
            soloL = PrismSection.Lane(); soloR = PrismSection.Lane()
        }
        let f = exp2(curLogF[b])
        let q: Double
        switch t.shape {
        case .bell, .notch, .bandPass: q = max(exp2(curLogQ[b]), 0.3)
        default: q = 0.5
        }
        let k = 1 / q
        solo = .second(g: PrismEQMath.prewarp(f, sampleRate), k: k, m0: 0, m1: k, m2: 0)
        for i in 0..<n {
            L[i] = solo.tick(L[i], &soloL)
            R[i] = solo.tick(R[i], &soloR)
        }
    }

    func publishTelemetry(into slot: inout ModuleTelemetry) {
        slot.peakLeft = peakL
        slot.peakRight = peakR
        var most: Float = 0
        for b in 0..<Self.bands where dynamicGain[b] < most { most = dynamicGain[b] }
        slot.gainReductionDecibels = -most
        peakL = 0; peakR = 0
    }
}
