// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
#if canImport(DAWNative)
import DAWNative
#endif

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
    case bell, lowShelf, highShelf, lowCut, highCut, notch, bandPass, tiltShelf, flatTilt, allPass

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
        case .flatTilt: return "FLAT TILT"
        case .allPass: return "ALL PASS"
        }
    }

    /// Shapes whose node moves up and down in dB (and that can be dynamic).
    var hasGain: Bool { self == .bell || self == .lowShelf || self == .highShelf || self == .tiltShelf || self == .flatTilt }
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
    /// Cut slopes in dB/oct. `brickwall` (192) is a wall at the frequency (PrismEQMath.brickwall).
    static let slopes = [6, 12, 18, 24, 36, 48, 72, 96, 192]
    static let brickwall = 192
    static func slopeLabel(_ s: Int) -> String { s == brickwall ? "BRICKWALL" : "\(s) dB/oct" }
    static let minFrequency = 10.0, maxFrequency = 30_000.0
    static let minQ = 0.1, maxQ = 40.0
    /// User-created bands start here; keep the legacy decoded / unused slot Q unchanged.
    static let newBandQ = 0.75
    /// Band gain limit (±36 dB), matching the widest display range.
    static let maxGain = 36.0
    /// Dynamic RANGE limit (±30 dB).
    static let maxRange = 30.0

    /// The band's attack and release in ms: 50 % is automatic for its frequency (about three
    /// cycles to react, a slower let-go), each 50 % away scales it ten times.
    var attackMs: Double {
        let auto = min(max(3000 / frequency, 1), 100)
        return min(max(auto * pow(10, (attack - 50) / 50), 0.1), 1000)
    }
    var releaseMs: Double {
        let auto = min(max(8 * min(max(3000 / frequency, 1), 100) + 40, 40), 600)
        return min(max(auto * pow(10, (release - 50) / 50), 5), 6000)
    }
    /// The threshold's soft knee (dB): the 2:1 movement eases in from half of it under the threshold.
    static let knee: Float = 6
    /// dB over the threshold → dB of movement (2:1, soft knee), before RANGE.
    @inline(__always) static func dynamicMove(over x: Float) -> Float {
        let h = knee / 2
        if x <= -h { return 0 }
        if x < h { return (x + h) * (x + h) / (4 * knee) }
        return x * 0.5
    }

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
    /// SPECTRAL dynamics: instead of moving the whole band, every frequency inside the band moves
    /// on its own level (Engine/PrismSpectral.swift). Adds the spectral stage's latency.
    var spectral = false
    /// Optional manually targeted resonance mode within the existing spectral stage.
    /// Old patches keep their ordinary spectral response.
    var resonance = false
    /// DENSITY: how selective a spectral band is. 100 % = every frequency on its own, narrow and
    /// specific; lower values let a loud frequency trigger a wider range around it.
    /// In RESONANCE it sets how narrow a ringing peak must be to be caught.
    var spectralDensity = 50.0
    /// How fast this band's dynamics react and let go (whole-band and spectral), in %: 50 % is
    /// the band's automatic time for its frequency, lower is faster (0 % = a tenth), higher is
    /// slower (100 % = ten times). See `attackMs` / `releaseMs`.
    var attack = 50.0
    var release = 50.0
    /// THRESHOLD at its top (A): the threshold follows the band's own trigger level.
    var autoThreshold = false
    /// TRIGGERING: BAND listens to the band's own range; FREE listens between `triggerLow` and
    /// `triggerHigh` (12 dB/oct cuts), on the input or the side chain.
    var triggerFree = false
    var triggerLow = 20.0
    var triggerHigh = 20_000.0
    /// SPECTRAL TILT: the detector hears the input tilted up 3 dB per octave (0 dB at 1 kHz), so
    /// highs trigger a little sooner than lows, as a full mix's falling spectrum needs. On by default.
    var spectralTilt = true

    init() {}

    /// The band runs as a whole-band dynamic EQ (detector + moving gain).
    var wholeBandDynamic: Bool { dynamic && !spectral && shape.hasGain }
    /// The band runs in the spectral stage.
    var spectralDynamic: Bool { used && enabled && dynamic && spectral && shape.hasGain }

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
        spectral = try c.decodeIfPresent(Bool.self, forKey: .spectral) ?? d.spectral
        resonance = try c.decodeIfPresent(Bool.self, forKey: .resonance) ?? d.resonance
        spectralDensity = try c.decodeIfPresent(Double.self, forKey: .spectralDensity) ?? d.spectralDensity
        attack = try c.decodeIfPresent(Double.self, forKey: .attack) ?? d.attack
        release = try c.decodeIfPresent(Double.self, forKey: .release) ?? d.release
        autoThreshold = try c.decodeIfPresent(Bool.self, forKey: .autoThreshold) ?? d.autoThreshold
        triggerFree = try c.decodeIfPresent(Bool.self, forKey: .triggerFree) ?? d.triggerFree
        triggerLow = try c.decodeIfPresent(Double.self, forKey: .triggerLow) ?? d.triggerLow
        triggerHigh = try c.decodeIfPresent(Double.self, forKey: .triggerHigh) ?? d.triggerHigh
        spectralTilt = try c.decodeIfPresent(Bool.self, forKey: .spectralTilt) ?? d.spectralTilt
        sanitize()
    }

    /// Keeps every value in range (loaded files, gestures).
    mutating func sanitize() {
        func fin(_ v: Double, _ fallback: Double) -> Double { v.isFinite ? v : fallback }
        frequency = min(max(fin(frequency, 1000), Self.minFrequency), Self.maxFrequency)
        gain = min(max(fin(gain, 0), -Self.maxGain), Self.maxGain)
        q = min(max(fin(q, 0.707), Self.minQ), Self.maxQ)
        if !Self.slopes.contains(slope) { slope = Self.slopes.min { abs($0 - slope) < abs($1 - slope) } ?? 24 }
        dynamicRange = min(max(fin(dynamicRange, -6), -Self.maxRange), Self.maxRange)
        threshold = min(max(fin(threshold, -30), -80), 0)
        spectralDensity = min(max(fin(spectralDensity, 50), 0), 100)
        attack = min(max(fin(attack, 50), 0), 100)
        release = min(max(fin(release, 50), 0), 100)
        triggerLow = min(max(fin(triggerLow, 20), Self.minFrequency), Self.maxFrequency)
        triggerHigh = min(max(fin(triggerHigh, 20_000), Self.minFrequency), Self.maxFrequency)
        if triggerHigh < triggerLow * 1.1 { triggerHigh = min(triggerLow * 1.1, Self.maxFrequency); triggerLow = triggerHigh / 1.1 }
        if resonance { dynamicRange = -abs(dynamicRange) }
    }

    /// Whether this band changes the sound at all.
}

/// The whole EQ: what the project saves.
struct PrismPatch: Codable, Equatable {
    static let bandCount = 24
    /// The display's ± dB grid ranges (RANGE key). Saved with the patch.
    static let displayRanges: [Double] = [3, 6, 12, 24, 30, 36]

    var bands = [PrismBand](repeating: PrismBand(), count: PrismPatch.bandCount)
    var outputGain = 0.0          // dB, −24 … +24
    var gainScale = 100.0         // % applied to every band's gain, 0 … 200
    var analyzer = 3              // 0 off, 1 pre, 2 post, 3 pre + post
    var displayRange = 12.0       // ± dB shown
    /// PHASE: false = ZERO LATENCY (minimum phase), true = LINEAR PHASE.
    var linearPhase = false
    /// LINEAR PHASE resolution: 0 LOW, 1 MEDIUM, 2 HIGH, 3 MAX (PrismLinear.taps).
    var resolution = 1
    /// NATURAL PHASE (when not LINEAR): every section matched to its analog response (no
    /// cramping near the top), still with no latency.
    var naturalPhase = false
    /// CHARACTER: 0 CLEAN, 1 SUBTLE, 2 WARM (saturation in each working band; ZERO LATENCY and NATURAL).
    var character = 0
    /// GAIN-Q: bells narrow as their gain grows.
    var gainQ = false
    /// AUTO GAIN: the output follows the curve's loudness change (pink-weighted), so A/B is fair.
    var autoGain = false
    /// Output balance, −1 (left) … +1 (right), and polarity.
    var outputPan = 0.0
    var invert = false
    /// Display: the piano strip and note names.
    var piano = false
    /// Analyzer: RESOLUTION 0…3 (1024…8192 points), SPEED 0…4 (fall rate), RANGE 0…2 (60/90/120 dB),
    /// TILT 0…4 (0, 1.5, 3, 4.5, 6 dB/oct).
    var analyzerResolution = 2
    var analyzerSpeed = 3
    var analyzerRange = 1
    var analyzerTilt = 2
    /// A/B compare: which side is showing, and the other side's whole patch (encoded).
    var compareB = false
    var compareOther: Data?

    static let characters = ["CLEAN", "SUBTLE", "WARM"]
    static let analyzerResolutions = ["LOW", "MEDIUM", "HIGH", "MAX"]
    static let analyzerSizes = [1024, 2048, 4096, 8192]
    static let analyzerSpeeds = ["VERY SLOW", "SLOW", "MEDIUM", "FAST", "VERY FAST"]
    static let analyzerFall: [Float] = [6, 12, 24, 48, 96]
    static let analyzerRanges = ["60 dB", "90 dB", "120 dB"]
    static let analyzerBottoms = [-60.0, -90.0, -120.0]
    static let analyzerTilts = ["0", "1.5", "3", "4.5", "6"]
    static let analyzerTiltValues: [Float] = [0, 1.5, 3, 4.5, 6]

    init() {}

    /// A saved state (nil or unreadable: a fresh, flat EQ).
    static func decoded(_ data: Data?) -> PrismPatch {
        guard let data, let p = try? JSONDecoder().decode(PrismPatch.self, from: data) else { return PrismPatch() }
        return p
    }

    /// One encoding everywhere (sorted keys), so the project's copy and the instance's compare equal.
    func encodedSorted() -> Data? {
        let e = JSONEncoder()
        e.outputFormatting = .sortedKeys
        return try? e.encode(self)
    }

    /// The patch with only what A/B swaps (everything but the compare slot itself).
    var withoutCompare: PrismPatch { var p = self; p.compareOther = nil; p.compareB = false; return p }

    /// Some band runs in the spectral stage.
    var usesSpectral: Bool { bands.contains { $0.spectralDynamic } }

    /// Samples this patch delays the audio by at `sampleRate`.
    func latency(sampleRate: Double) -> Int {
        (linearPhase ? PrismLinear.latency(resolution: resolution, sampleRate: sampleRate) : 0)
            + (usesSpectral ? PrismSpectral.latency(sampleRate: sampleRate, resolution: resolution) : 0)
    }

    /// How the bands are designed for this patch (ZERO LATENCY / NATURAL, GAIN-Q).
    var designOptions: PrismDesignOptions { PrismDesignOptions(natural: naturalPhase && !linearPhase, gainQ: gainQ) }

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
        analyzer = try c.decodeIfPresent(Int.self, forKey: .analyzer) ?? d.analyzer
        displayRange = try c.decodeIfPresent(Double.self, forKey: .displayRange) ?? d.displayRange
        linearPhase = try c.decodeIfPresent(Bool.self, forKey: .linearPhase) ?? d.linearPhase
        resolution = try c.decodeIfPresent(Int.self, forKey: .resolution) ?? d.resolution
        naturalPhase = try c.decodeIfPresent(Bool.self, forKey: .naturalPhase) ?? d.naturalPhase
        character = try c.decodeIfPresent(Int.self, forKey: .character) ?? d.character
        gainQ = try c.decodeIfPresent(Bool.self, forKey: .gainQ) ?? d.gainQ
        autoGain = try c.decodeIfPresent(Bool.self, forKey: .autoGain) ?? d.autoGain
        outputPan = try c.decodeIfPresent(Double.self, forKey: .outputPan) ?? d.outputPan
        invert = try c.decodeIfPresent(Bool.self, forKey: .invert) ?? d.invert
        piano = try c.decodeIfPresent(Bool.self, forKey: .piano) ?? d.piano
        analyzerResolution = try c.decodeIfPresent(Int.self, forKey: .analyzerResolution) ?? d.analyzerResolution
        analyzerSpeed = try c.decodeIfPresent(Int.self, forKey: .analyzerSpeed) ?? d.analyzerSpeed
        analyzerRange = try c.decodeIfPresent(Int.self, forKey: .analyzerRange) ?? d.analyzerRange
        analyzerTilt = try c.decodeIfPresent(Int.self, forKey: .analyzerTilt) ?? d.analyzerTilt
        compareB = try c.decodeIfPresent(Bool.self, forKey: .compareB) ?? d.compareB
        compareOther = try c.decodeIfPresent(Data.self, forKey: .compareOther) ?? d.compareOther
        sanitize()
    }

    mutating func sanitize() {
        func fin(_ v: Double, _ fallback: Double) -> Double { v.isFinite ? v : fallback }
        for i in bands.indices { bands[i].sanitize() }
        outputGain = min(max(fin(outputGain, 0), -24), 24)
        gainScale = min(max(fin(gainScale, 100), 0), 200)
        analyzer = min(max(analyzer, 0), 3)
        displayRange = Self.displayRanges.contains(displayRange) ? displayRange : 12
        resolution = min(max(resolution, 0), PrismLinear.resolutions.count - 1)
        character = min(max(character, 0), Self.characters.count - 1)
        outputPan = min(max(fin(outputPan, 0), -1), 1)
        analyzerResolution = min(max(analyzerResolution, 0), Self.analyzerSizes.count - 1)
        analyzerSpeed = min(max(analyzerSpeed, 0), Self.analyzerFall.count - 1)
        analyzerRange = min(max(analyzerRange, 0), Self.analyzerBottoms.count - 1)
        analyzerTilt = min(max(analyzerTilt, 0), Self.analyzerTiltValues.count - 1)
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
        let v2 = s.ic2 + g * v1
        s.ic1 = 2 * v1 - s.ic1
        s.ic2 = 2 * v2 - s.ic2
        return m0 * x + m1 * v1 + m2 * v2
    }

    /// Both channels at once (two lanes of a SIMD pair).
    @inline(__always) func run2(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int,
                                _ a: UnsafeMutablePointer<Lane>, _ b: UnsafeMutablePointer<Lane>) {
        var ic1 = SIMD2<Float>(a.pointee.ic1, b.pointee.ic1), ic2 = SIMD2<Float>(a.pointee.ic2, b.pointee.ic2)
        if firstOrder {
            for i in 0..<n {
                let xi = SIMD2<Float>(l[i], r[i])
                let v = (xi - ic1) * a1
                let lp = v + ic1
                ic1 = lp + v
                let y = m0 * xi + m2 * lp
                l[i] = y.x; r[i] = y.y
            }
        } else {
            for i in 0..<n {
                let xi = SIMD2<Float>(l[i], r[i])
                let v3 = xi - ic2
                let v1 = a1 * ic1 + a2 * v3
                let v2 = ic2 + g * v1           // = ic2 + a2·ic1 + a3·v3
                ic1 = 2 * v1 - ic1
                ic2 = 2 * v2 - ic2
                let y = m0 * xi + m1 * v1 + m2 * v2
                l[i] = y.x; r[i] = y.y
            }
        }
        a.pointee.ic1 = ic1.x; b.pointee.ic1 = ic1.y
        a.pointee.ic2 = ic2.x; b.pointee.ic2 = ic2.y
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

    /// The analog prototype's |H|² at `x` = Ω / Ωc (s normalised to the section's cutoff).
    func analogMagnitudeSquared(_ x: Double) -> Double {
        let m0 = Double(self.m0), m1 = Double(self.m1), m2 = Double(self.m2)
        if firstOrder {
            let a = m0 + m2, b = m0 * x
            return (a * a + b * b) / (1 + x * x)
        }
        let k = Double(self.k)
        let nr = (m0 + m2) - m0 * x * x, ni = (m0 * k + m1) * x
        let dr = 1 - x * x, di = k * x
        return (nr * nr + ni * ni) / max(dr * dr + di * di, 1e-30)
    }

    /// NATURAL PHASE: the same analog section, made digital by matching (poles by impulse
    /// invariance, the numerator so the magnitude equals the analog one at DC, at the section's
    /// frequency and at Nyquist). No cramping near the top. `cutoffHz` is the analog cutoff the
    /// section stands for. Sections too close to Nyquist keep their bilinear form.
    func matched(cutoffHz: Double, sampleRate: Double) -> PrismSection {
        let w = 2 * Double.pi * cutoffHz / sampleRate
        guard w > 1e-5, w < 0.85 * Double.pi else { return self }
        let nyquistX = Double.pi / w
        if firstOrder {
            let pole = exp(-w), a1 = -pole
            let B0 = analogMagnitudeSquared(0) * (1 + a1) * (1 + a1)
            let B1 = analogMagnitudeSquared(nyquistX) * (1 - a1) * (1 - a1)
            let s0 = B0.squareRoot(), s1 = B1.squareRoot()
            let b0 = 0.5 * (s0 + s1), b1 = 0.5 * (s0 - s1)
            return PrismSection.fromFirstOrder(b0: b0, b1: b1, a1: a1)
        }
        let zeta = Double(k) / 2
        let a1: Double
        if zeta < 1 { a1 = -2 * exp(-zeta * w) * cos(w * (1 - zeta * zeta).squareRoot()) }
        else { a1 = -2 * exp(-zeta * w) * cosh(w * (zeta * zeta - 1).squareRoot()) }
        let a2 = exp(-2 * zeta * w)
        let A0 = (1 + a1 + a2) * (1 + a1 + a2), A1 = (1 - a1 + a2) * (1 - a1 + a2), A2 = -4 * a2
        let B0 = analogMagnitudeSquared(0) * A0
        let B1 = analogMagnitudeSquared(nyquistX) * A1
        let ph1 = sin(w / 2) * sin(w / 2), ph0 = 1 - ph1, ph2 = 4 * ph0 * ph1
        let D = A0 * ph0 + A1 * ph1 + A2 * ph2
        let B2 = (analogMagnitudeSquared(1) * D - B0 * ph0 - B1 * ph1) / max(ph2, 1e-12)
        let s0 = B0.squareRoot(), s1 = B1.squareRoot()
        let W = 0.5 * (s0 + s1), b1 = 0.5 * (s0 - s1)
        let disc = max(W * W + B2, 0)
        let b0 = 0.5 * (W + disc.squareRoot()), b2 = W - b0
        return PrismSection.fromBiquad(b0: b0, b1: b1, b2: b2, a1: a1, a2: a2) ?? self
    }

    /// A normalised biquad (a0 = 1) as an SVF section (same transfer function).
    static func fromBiquad(b0: Double, b1: Double, b2: Double, a1: Double, a2: Double) -> PrismSection? {
        let dp = 1 - a1 + a2, dn = 1 + a1 + a2
        guard dp > 1e-12, dn > 1e-15 else { return nil }
        let g = (dn / dp).squareRoot()
        let D0 = 4 / dp
        let gk = D0 - 1 - g * g
        guard g > 0, gk > 0 else { return nil }
        let k = gk / g
        let m0 = D0 * (b0 - b1 + b2) / 4
        let m2 = (D0 * b1 - m0 * (2 * g * g - 2)) / (2 * g * g)
        let m1 = (D0 * b0 - m0 * D0 - m2 * g * g) / g
        return .second(g: g, k: k, m0: m0, m1: m1, m2: m2)
    }

    /// A first-order digital filter (b0 + b1 z⁻¹) / (1 + a1 z⁻¹) as a one-pole SVF section.
    static func fromFirstOrder(b0: Double, b1: Double, a1: Double) -> PrismSection {
        let g = (1 + a1) / max(1 - a1, 1e-12)
        let m0 = (b0 - b1) * (1 + g) / 2
        let m2 = (b0 * (1 + g) - m0 * (1 + g)) / max(g, 1e-12)
        return .first(g: g, m0: m0, m2: m2)
    }

    /// A first-order section as its digital coefficients (b0, b1, a1).
    var firstOrderCoefficients: (b0: Double, b1: Double, a1: Double) {
        let g = Double(self.g), m0 = Double(self.m0), m2 = Double(self.m2)
        let d = 1 + g
        return ((m0 * (1 + g) + m2 * g) / d, (m0 * (g - 1) + m2 * g) / d, (g - 1) / d)
    }

    /// Two first-order sections as one second-order section (same response), or nil.
    static func pair(_ a: PrismSection, _ b: PrismSection) -> PrismSection? {
        guard a.firstOrder, b.firstOrder else { return nil }
        let x = a.firstOrderCoefficients, y = b.firstOrderCoefficients
        return fromBiquad(b0: x.b0 * y.b0, b1: x.b0 * y.b1 + x.b1 * y.b0, b2: x.b1 * y.b1,
                          a1: x.a1 + y.a1, a2: x.a1 * y.a1)
    }

    /// Scales the section's output (a gain trim folded into its mix).
    func scaled(_ s: Double) -> PrismSection {
        var c = self
        c.m0 = Float(Double(m0) * s); c.m1 = Float(Double(m1) * s); c.m2 = Float(Double(m2) * s)
        return c
    }
}

/// How bands are turned into sections: NATURAL PHASE matching and GAIN-Q interaction.
struct PrismDesignOptions: Equatable {
    var natural = false
    var gainQ = false
    static let plain = PrismDesignOptions()
}

// MARK: - Band design (shared by the DSP and the face)

enum PrismEQMath {
    /// Longest cascade a band can need: 96 dB/oct = 16th order = 8 second-order sections
    /// (BRICKWALL uses 7, FLAT TILT 6).
    static let maxSections = 8
    /// FLAT TILT: first-order steps spread over 20 Hz … 20 kHz (run in pairs).
    static let flatTiltSteps = 12

    /// GAIN-Q: a bell's Q doubles for every 18 dB of gain.
    @inline(__always) static func effectiveQ(_ q: Double, shape: PrismShape, gainDB: Double, options: PrismDesignOptions) -> Double {
        guard options.gainQ, shape == .bell else { return q }
        return min(q * exp2(abs(gainDB) / 18), PrismBand.maxQ)
    }

    @inline(__always) static func prewarp(_ frequency: Double, _ sampleRate: Double) -> Double {
        let f = min(max(frequency, 5), sampleRate * 0.49)
        return tan(Double.pi * f / sampleRate)
    }

    /// Writes the band's sections into `out` and returns how many. `gainDB` is the gain to
    /// use (static gain × scale, plus any dynamic movement).
    static func design(shape: PrismShape, frequency: Double, gainDB: Double, q: Double, slope: Int,
                       sampleRate: Double, into out: UnsafeMutablePointer<PrismSection>,
                       options: PrismDesignOptions = .plain) -> Int {
        if shape == .flatTilt {
            return flatTilt(frequency: frequency, gainDB: gainDB, sampleRate: sampleRate, into: out, natural: options.natural)
        }
        let n = bilinear(shape: shape, frequency: frequency, gainDB: gainDB,
                         q: effectiveQ(q, shape: shape, gainDB: gainDB, options: options), slope: slope, sampleRate: sampleRate, into: out)
        // An all-pass has nothing to match (its magnitude is flat); it keeps its bilinear phase.
        guard options.natural, shape != .allPass else { return n }
        // NATURAL: each section matched to the analog section it stands for (same cutoff ratio
        // to the band's frequency as in the bilinear design).
        let t = prewarp(frequency, sampleRate)
        let f = min(max(frequency, 5), sampleRate * 0.49)
        for i in 0..<n {
            let ratio = Double(out[i].g) / max(t, 1e-12)
            out[i] = out[i].matched(cutoffHz: f * ratio, sampleRate: sampleRate)
        }
        return n
    }

    /// FLAT TILT: a straight line in dB over log frequency through 0 dB at the band's frequency,
    /// `gainDB` across 20 Hz … 20 kHz (gain / 10 dB per octave), flat outside.
    private static func flatTilt(frequency: Double, gainDB: Double, sampleRate: Double, into out: UnsafeMutablePointer<PrismSection>,
                                 natural: Bool) -> Int {
        let steps = flatTiltSteps
        let stepDB = gainDB / Double(steps)
        let r = pow(10, stepDB / 20)
        func step(_ k: Int) -> PrismSection {
            let c = 20 * pow(1000, (Double(k) + 0.5) / Double(steps))
            let zero = c / r.squareRoot(), pole = c * r.squareRoot()
            let tp = prewarp(pole, sampleRate), tz = prewarp(zero, sampleRate)
            if natural {
                return PrismSection.first(g: tp, m0: 1, m2: zero / pole - 1).matched(cutoffHz: pole, sampleRate: sampleRate)
            }
            return PrismSection.first(g: tp, m0: 1, m2: tz / tp - 1)
        }
        // Pairs of one-pole steps run as one two-pole section (half the work).
        var count = 0
        var k = 0
        while k + 1 < steps {
            let a = step(k), b = step(k + 1)
            out[count] = PrismSection.pair(a, b) ?? a
            count += 1
            k += 2
        }
        // Trim so the band's frequency sits at 0 dB.
        let tf = prewarp(frequency, sampleRate)
        var at = 0.0
        for c in 0..<count { at += out[c].magnitudeDB(tanW: tf) }
        out[0] = out[0].scaled(pow(10, -at / 20))
        return count
    }

    private static func bilinear(shape: PrismShape, frequency: Double, gainDB: Double, q: Double, slope: Int,
                                 sampleRate: Double, into out: UnsafeMutablePointer<PrismSection>) -> Int {
        let t = prewarp(frequency, sampleRate)
        let Q = min(max(q, PrismBand.minQ), PrismBand.maxQ)
        let A = pow(10, gainDB / 40)
        switch shape {
        case .flatTilt:
            return flatTilt(frequency: frequency, gainDB: gainDB, sampleRate: sampleRate, into: out, natural: false)
        case .allPass:
            let k = 1 / Q
            out[0] = .second(g: t, k: k, m0: 1, m1: -2 * k, m2: 0)
            return 1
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
            if slope == PrismBand.brickwall { return brickwall(highPass: hp, t: t, into: out) }
            let order = max(1, min(slope / 6, 2 * maxSections))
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

    /// BRICKWALL: a 14th-order inverse Chebyshev cut (seven sections). The pass band is maximally
    /// flat down to −3 dB at the band's frequency; past it the response drops to −100 dB within
    /// half an octave and stays there (zeros on the stop band). Steeper than a 32nd-order
    /// Butterworth at under half the work.
    static let brickwallOrder = 14
    static let brickwallStopDB = 100.0
    private static func brickwall(highPass: Bool, t: Double, into out: UnsafeMutablePointer<PrismSection>) -> Int {
        let N = brickwallOrder
        let eps = 1 / (pow(10, brickwallStopDB / 10) - 1).squareRoot()
        let mu = asinh(1 / eps) / Double(N)
        // Stop-band edge over the −3 dB point.
        let r = cosh(acosh(1 / eps) / Double(N))
        var n = 0
        for i in 0..<(N / 2) {
            let theta = Double.pi * Double(2 * i + 1) / Double(2 * N)
            // Chebyshev I pole (stop band edge 1), inverted for type II.
            let pr = -sinh(mu) * sin(theta), pi = cosh(mu) * cos(theta)
            let mag2 = pr * pr + pi * pi
            let qr = pr / mag2              // 1 / p (its imaginary part's sign does not matter)
            let radius = 1 / mag2.squareRoot()
            let k = -2 * qr / radius
            let zero = 1 / cos(theta)       // zero at j / cos θ
            if highPass {
                // s → 1 / s: poles and zeros invert; stop band edge at t / r.
                let edge = t / r
                let w0 = edge / radius, wz = edge / zero
                let z2 = (wz / w0) * (wz / w0)
                out[n] = .second(g: w0, k: k, m0: 1, m1: -k, m2: z2 - 1)
            } else {
                let edge = t * r
                let w0 = edge * radius, wz = edge * zero
                let c = (w0 / wz) * (w0 / wz)
                out[n] = .second(g: w0, k: k, m0: c, m1: -c * k, m2: 1 - c)
            }
            n += 1
        }
        return n
    }

    /// The gain this band runs at before any dynamic movement.
    static func staticGain(_ band: PrismBand, scale: Double) -> Double {
        band.shape.hasGain && band.enabled ? band.gain * scale / 100 : 0
    }

    /// The band's response in dB at `frequency`. Main thread (the face's curves).
    static func magnitudeDB(_ band: PrismBand, gainDB: Double, at frequency: Double, sampleRate: Double,
                            options: PrismDesignOptions = .plain) -> Double {
        curve(band, gainDB: gainDB, frequencies: [frequency], sampleRate: sampleRate, options: options)[0]
    }

    /// One band's response sampled at many frequencies (designs once). Main thread.
    static func curve(_ band: PrismBand, gainDB: Double, frequencies: [Double], sampleRate: Double,
                      options: PrismDesignOptions = .plain) -> [Double] {
        var sections = [PrismSection](repeating: .identity, count: maxSections)
        return sections.withUnsafeMutableBufferPointer { buf -> [Double] in
            let n = design(shape: band.shape, frequency: band.frequency, gainDB: gainDB, q: band.q, slope: band.slope,
                           sampleRate: sampleRate, into: buf.baseAddress!, options: options)
            return frequencies.map { f in
                let t = prewarp(f, sampleRate)
                var sum = 0.0
                for i in 0..<n { sum += buf[i].magnitudeDB(tanW: t) }
                return sum
            }
        }
    }
}

extension PrismEQMath {
    /// Frequencies AUTO GAIN weighs: 40 points, evenly per octave from 20 Hz to 20 kHz (pink).
    static let autoGainFrequencies: [Double] = (0..<40).map { 20 * pow(1000, (Double($0) + 0.5) / 40) }

    /// AUTO GAIN: the output trim (dB) that keeps the static curve's pink-noise loudness where it
    /// was. Bands on one side or on Mid / Side count half (they shape half the signal). Dynamic
    /// movement is left out, as on a hardware EQ's auto gain. `scratch` holds maxSections sections.
    static func autoGainDB(bands: UnsafePointer<PrismBand>, count: Int, scale: Double, options: PrismDesignOptions,
                           sampleRate: Double, scratch: UnsafeMutablePointer<PrismSection>) -> Double {
        var sum = 0.0, points = 0.0
        for f in autoGainFrequencies where f < sampleRate * 0.45 {
            let t = prewarp(f, sampleRate)
            var power = 1.0
            for b in 0..<count {
                let band = bands[b]
                guard band.used, band.enabled, band.shape != .allPass else { continue }
                let g = band.shape.hasGain ? staticGain(band, scale: scale) : 0
                if band.shape.hasGain && g == 0 { continue }
                let n = design(shape: band.shape, frequency: band.frequency, gainDB: g, q: band.q, slope: band.slope,
                               sampleRate: sampleRate, into: scratch, options: options)
                var p = 1.0
                for s in 0..<n { p *= scratch[s].magnitudeSquared(tanW: t) }
                power *= band.placement == .stereo ? p : 0.5 * (p + 1)
            }
            sum += power; points += 1
        }
        guard points > 0, sum > 1e-12 else { return 0 }
        return min(max(-10 * log10(sum / points), -24), 24)
    }
}

// MARK: - Automatable parameters

/// The EQ's automatable (and learnable) parameters: every control of every band (FREQ, GAIN,
/// Q, ON, SHAPE, SLOPE, placement, DYNAMIC, RANGE, THRESHOLD, KEY EXT), plus OUTPUT, SCALE and
/// PAN. IDs look like "prismeq.3.gain" (band 3) and "prismeq.output". Each has a fixed index,
/// so the audio thread keeps automated values in a flat array. SPECTRAL is not one: it adds
/// latency, which only a change on the face may do.
enum PrismParam {
    enum Field: Int, CaseIterable { case freq = 0, gain, q, on, shape, slope, place, dyn, range, thresh, key }
    static let perBand = 11
    static let outputIndex = PrismPatch.bandCount * perBand
    static let scaleIndex = outputIndex + 1
    static let panIndex = scaleIndex + 1
    static let count = panIndex + 1
    static let output = ParameterID("prismeq.output")
    static let scale = ParameterID("prismeq.scale")
    static let pan = ParameterID("prismeq.pan")
    static let placementNames = ["STEREO", "LEFT", "RIGHT", "MID", "SIDE"]

    /// The field's word in the ID ("prismeq.3.thresh"). Static text, so reading it never allocates.
    static func word(_ f: Field) -> StaticString {
        switch f {
        case .freq: return "freq"
        case .gain: return "gain"
        case .q: return "q"
        case .on: return "on"
        case .shape: return "shape"
        case .slope: return "slope"
        case .place: return "place"
        case .dyn: return "dyn"
        case .range: return "range"
        case .thresh: return "thresh"
        case .key: return "key"
        }
    }
    static func name(_ f: Field) -> String { word(f).description }
    static func id(band: Int, _ f: Field) -> ParameterID { ParameterID("prismeq.\(band + 1).\(name(f))") }
    static func id(index: Int) -> ParameterID {
        if index == outputIndex { return output }
        if index == scaleIndex { return scale }
        if index == panIndex { return pan }
        return id(band: index / perBand, Field(rawValue: index % perBand) ?? .freq)
    }

    /// Up to eight bytes packed into one number (0 = more than eight).
    private static func pack(_ s: StaticString) -> UInt64 {
        s.withUTF8Buffer { b in
            guard b.count <= 8 else { return 0 }
            var v: UInt64 = 0
            for c in b { v = v << 8 | UInt64(c) }
            return v
        }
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
        guard prefixMatches else { return nil }
        var band = 0
        var c = it.next()
        while let d = c, d >= 48 && d <= 57 { band = band * 10 + Int(d - 48); c = it.next(); if band > 999 { return nil } }
        if band > 0 {
            guard c == 46, band <= PrismPatch.bandCount else { return nil }
            c = it.next()
        }
        // The rest of the ID, packed (no field name is longer than eight bytes).
        var rest: UInt64 = 0, length = 0
        while let d = c {
            length += 1
            guard length <= 8 else { return nil }
            rest = rest << 8 | UInt64(d)
            c = it.next()
        }
        guard length > 0 else { return nil }
        if band == 0 {
            if rest == pack("output") { return outputIndex }
            if rest == pack("scale") { return scaleIndex }
            if rest == pack("pan") { return panIndex }
            return nil
        }
        for r in 0..<perBand {
            if let f = Field(rawValue: r), pack(word(f)) == rest { return (band - 1) * perBand + r }
        }
        return nil
    }

    /// The parameter's range, units and default (automation lanes, readouts, cards).
    static func spec(_ id: ParameterID) -> ParameterSpec? {
        guard let i = index(of: id) else { return nil }
        if i == outputIndex { return ParameterSpec(id: id, label: "OUTPUT", minimum: -24, maximum: 24, defaultValue: 0, unit: .decibels) }
        if i == scaleIndex { return ParameterSpec(id: id, label: "SCALE", minimum: 0, maximum: 200, defaultValue: 100, unit: .percent) }
        if i == panIndex { return ParameterSpec(id: id, label: "OUTPUT PAN", minimum: -1, maximum: 1, defaultValue: 0, unit: .pan) }
        let band = "BAND \(i / perBand + 1)"
        switch Field(rawValue: i % perBand) ?? .freq {
        case .freq:
            return ParameterSpec(id: id, label: "\(band) FREQ", minimum: PrismBand.minFrequency, maximum: PrismBand.maxFrequency,
                                 defaultValue: 1000, unit: .hertz, taper: .logarithmic)
        case .gain:
            return ParameterSpec(id: id, label: "\(band) GAIN", minimum: -PrismBand.maxGain, maximum: PrismBand.maxGain, defaultValue: 0, unit: .decibels)
        case .q:
            return ParameterSpec(id: id, label: "\(band) Q", minimum: PrismBand.minQ, maximum: PrismBand.maxQ, defaultValue: 1,
                                 unit: .none, taper: .logarithmic)
        case .on:
            return .toggle(id, label: "\(band) ON", defaultOn: true)
        case .shape:
            return .steps(id, label: "\(band) SHAPE", names: PrismShape.allCases.map(\.label))
        case .slope:
            return .steps(id, label: "\(band) SLOPE", names: PrismBand.slopes.map(PrismBand.slopeLabel),
                          defaultIndex: PrismBand.slopes.firstIndex(of: 24) ?? 0)
        case .place:
            return .steps(id, label: "\(band) PLACEMENT", names: placementNames)
        case .dyn:
            return .toggle(id, label: "\(band) DYNAMIC")
        case .range:
            return ParameterSpec(id: id, label: "\(band) RANGE", minimum: -30, maximum: 30, defaultValue: -6, unit: .decibels)
        case .thresh:
            return ParameterSpec(id: id, label: "\(band) THRESHOLD", minimum: -80, maximum: 0, defaultValue: -30, unit: .decibels)
        case .key:
            return .toggle(id, label: "\(band) KEY EXT")
        }
    }

    /// A value brought into the parameter's range (switches to a whole step). Never allocates.
    static func clamped(_ index: Int, _ v: Double) -> Double {
        if index == outputIndex { return min(max(v, -24), 24) }
        if index == scaleIndex { return min(max(v, 0), 200) }
        if index == panIndex { return min(max(v, -1), 1) }
        switch Field(rawValue: index % perBand) ?? .freq {
        case .freq: return min(max(v, PrismBand.minFrequency), PrismBand.maxFrequency)
        case .gain: return min(max(v, -PrismBand.maxGain), PrismBand.maxGain)
        case .q: return min(max(v, PrismBand.minQ), PrismBand.maxQ)
        case .on, .dyn, .key: return v >= 0.5 ? 1 : 0
        case .shape: return min(max(v.rounded(), 0), Double(PrismShape.allCases.count - 1))
        case .slope: return min(max(v.rounded(), 0), Double(PrismBand.slopes.count - 1))
        case .place: return min(max(v.rounded(), 0), Double(PrismPlacement.allCases.count - 1))
        case .range: return min(max(v, -30), 30)
        case .thresh: return min(max(v, -80), 0)
        }
    }

    /// One field of a band set to an in-range value (the inverse of `value(_:in:)`).
    @inline(__always) static func apply(_ f: Field, _ v: Double, to b: inout PrismBand) {
        switch f {
        case .freq: b.frequency = v
        case .gain: b.gain = v
        case .q: b.q = v
        case .on: b.enabled = v >= 0.5
        case .shape: b.shape = PrismShape(rawValue: Int(v)) ?? b.shape
        case .slope: if PrismBand.slopes.indices.contains(Int(v)) { b.slope = PrismBand.slopes[Int(v)] }
        case .place: b.placement = PrismPlacement(rawValue: Int(v)) ?? b.placement
        case .dyn: b.dynamic = v >= 0.5
        case .range: b.dynamicRange = v
        case .thresh: b.threshold = v
        case .key: b.externalKey = v >= 0.5
        }
    }

    /// A band with the automated values (NaN = none) starting at `values[base]` laid over it.
    @inline(__always) static func apply(_ values: UnsafePointer<Double>, to b: inout PrismBand) {
        for r in 0..<perBand {
            let v = values[r]
            if !v.isNaN, let f = Field(rawValue: r) { apply(f, v, to: &b) }
        }
    }

    /// One field of a band as a parameter value.
    static func value(_ f: Field, of b: PrismBand) -> Double {
        switch f {
        case .freq: return b.frequency
        case .gain: return b.gain
        case .q: return b.q
        case .on: return b.enabled ? 1 : 0
        case .shape: return Double(b.shape.rawValue)
        case .slope: return Double(PrismBand.slopes.firstIndex(of: b.slope) ?? 3)
        case .place: return Double(b.placement.rawValue)
        case .dyn: return b.dynamic ? 1 : 0
        case .range: return b.dynamicRange
        case .thresh: return b.threshold
        case .key: return b.externalKey ? 1 : 0
        }
    }

    /// What the patch itself says for this parameter (the line an empty lane draws).
    static func value(_ index: Int, in patch: PrismPatch) -> Double {
        if index == outputIndex { return patch.outputGain }
        if index == scaleIndex { return patch.gainScale }
        if index == panIndex { return patch.outputPan }
        return value(Field(rawValue: index % perBand) ?? .freq, of: patch.bands[index / perBand])
    }

    /// Sets one parameter in a patch (MIDI Learn, cards, the saved state).
    static func set(_ index: Int, _ v: Double, in patch: inout PrismPatch) {
        guard v.isFinite, index >= 0, index < count else { return }
        let c = clamped(index, v)
        if index == outputIndex { patch.outputGain = c; return }
        if index == scaleIndex { patch.gainScale = c; return }
        if index == panIndex { patch.outputPan = c; return }
        let b = index / perBand
        guard patch.bands.indices.contains(b) else { return }
        apply(Field(rawValue: index % perBand) ?? .freq, c, to: &patch.bands[b])
    }

    /// The fields a band in this shape offers (GAIN and the dynamics need a gain, SLOPE a cut).
    static func offers(_ f: Field, _ shape: PrismShape) -> Bool {
        switch f {
        case .gain, .dyn, .range, .thresh, .key: return shape.hasGain
        case .slope: return shape.hasSlope
        default: return true
        }
    }

    /// Every parameter worth offering for this patch: the bands in use, then OUTPUT, SCALE and PAN.
    static func specs(for patch: PrismPatch) -> [ParameterSpec] {
        var out: [ParameterSpec] = []
        for (b, band) in patch.bands.enumerated() where band.used {
            for f in Field.allCases where offers(f, band.shape) {
                if let s = spec(id(band: b, f)) { out.append(s) }
            }
        }
        for g in [output, scale, pan] { if let s = spec(g) { out.append(s) } }
        return out
    }

    /// The patch with automated values (NaN = not automated) laid over it.
    static func applying(_ values: [Double], to patch: PrismPatch) -> PrismPatch {
        guard values.count == count, values.contains(where: { !$0.isNaN }) else { return patch }
        var p = patch
        values.withUnsafeBufferPointer { v in
            for b in 0..<PrismPatch.bandCount { apply(v.baseAddress! + b * perBand, to: &p.bands[b]) }
        }
        if !values[outputIndex].isNaN { p.outputGain = values[outputIndex] }
        if !values[scaleIndex].isNaN { p.gainScale = values[scaleIndex] }
        if !values[panIndex].isNaN { p.outputPan = values[panIndex] }
        p.sanitize()
        return p
    }

    /// Which parameters changed between two patches, with their new values (latch writing, Learn).
    static func changes(from old: PrismPatch, to new: PrismPatch) -> [(ParameterID, Double)] {
        var out: [(ParameterID, Double)] = []
        for b in 0..<PrismPatch.bandCount where old.bands[b] != new.bands[b] && new.bands[b].used {
            for f in Field.allCases {
                let v = value(f, of: new.bands[b])
                if value(f, of: old.bands[b]) != v { out.append((id(band: b, f), v)) }
            }
        }
        if old.outputGain != new.outputGain { out.append((output, new.outputGain)) }
        if old.gainScale != new.gainScale { out.append((scale, new.gainScale)) }
        if old.outputPan != new.outputPan { out.append((pan, new.outputPan)) }
        return out
    }
}

// MARK: - Mailbox (face → DSP) and readback (DSP → face)

/// Settings the audio thread runs with, apart from the bands.
struct PrismGlobals {
    var outputDB: Double = 0
    var gainScale: Double = 100
    var soloBand = -1
    var analyzerPre = true
    var analyzerPost = true
    var linear = false
    var resolution = 1
    var options = PrismDesignOptions.plain
    var character = 0
    var autoGain = false
    var pan: Double = 0
    var invert = false
    var spectral = false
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
    /// What every dynamic band's detector hears now (dB, the level its THRESHOLD is set against),
    /// written by the audio thread; −120 for a band that isn't dynamic.
    private let levels: UnsafeMutablePointer<Float>
    /// The automated values the audio thread runs with (NaN = none), written by the audio thread.
    private let automatedValues: UnsafeMutablePointer<Double>
    /// The spectral stage's live movement per FFT bin (dB), and how many bins are live (0 = none).
    private let spectralCurve: UnsafeMutablePointer<Float>
    private var spectralBins = 0
    /// Successful render exchanges advance this even during silence. The display can discard
    /// stale movement when the slot stops rendering without reading the audio clock from DSP.
    private var movementRevision: UInt64 = 0
    /// AUTO GAIN as the audio runs it (dB).
    private var autoGainDB: Float = 0
    /// LINEAR PHASE's convolver and the spectral stage, made on the main thread the first time
    /// they are needed and handed to the audio thread here. Every one made is kept until the
    /// mailbox goes, so the audio thread never lets go of the last reference to one.
    private var linearEngine: PrismLinearEngine?
    private var retiredEngines: [PrismLinearEngine] = []
    private var spectralStage: PrismSpectralStage?
    private var retiredStages: [PrismSpectralStage] = []

    init() {
        bands = .allocate(capacity: PrismPatch.bandCount)
        bands.initialize(repeating: PrismBand(), count: PrismPatch.bandCount)
        automated = .allocate(capacity: PrismParam.count)
        automated.initialize(repeating: false, count: PrismParam.count)
        dynamicGain = .allocate(capacity: PrismPatch.bandCount)
        dynamicGain.initialize(repeating: 0, count: PrismPatch.bandCount)
        levels = .allocate(capacity: PrismPatch.bandCount)
        levels.initialize(repeating: -120, count: PrismPatch.bandCount)
        automatedValues = .allocate(capacity: PrismParam.count)
        automatedValues.initialize(repeating: .nan, count: PrismParam.count)
        spectralCurve = .allocate(capacity: PrismSpectral.maxBins)
        spectralCurve.initialize(repeating: 0, count: PrismSpectral.maxBins)
    }

    deinit {
        bands.deinitialize(count: PrismPatch.bandCount); bands.deallocate()
        automated.deallocate()
        dynamicGain.deallocate()
        levels.deallocate()
        automatedValues.deallocate()
        spectralCurve.deallocate()
    }

    /// Main thread.
    func publish(_ patch: PrismPatch, solo: Int?) {
        lock.withLock {
            for i in 0..<PrismPatch.bandCount { bands[i] = i < patch.bands.count ? patch.bands[i] : PrismBand() }
            globals.outputDB = patch.outputGain
            globals.gainScale = patch.gainScale
            globals.soloBand = solo ?? -1
            globals.analyzerPre = patch.analyzer == 1 || patch.analyzer == 3
            globals.analyzerPost = patch.analyzer >= 2
            globals.linear = patch.linearPhase
            globals.resolution = patch.resolution
            globals.options = patch.designOptions
            globals.character = patch.character
            globals.autoGain = patch.autoGain
            globals.pan = patch.outputPan
            globals.invert = patch.invert
            globals.spectral = patch.usesSpectral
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

    /// Main thread: the same for the spectral stage.
    func ensureSpectralStage(sampleRate: Double, resolution: Int) {
        let size = PrismSpectral.fftSize(sampleRate: sampleRate, resolution: resolution)
        if let s = spectralStage, s.sampleRate == sampleRate, s.n == size { return }
        let s = PrismSpectralStage(sampleRate: sampleRate, resolution: resolution)
        lock.withLock {
            if let old = spectralStage { retiredStages.append(old) }
            spectralStage = s
            version &+= 1
        }
    }

    var hasLinearEngine: Bool { lock.withLock { linearEngine != nil } }
    var hasSpectralStage: Bool { lock.withLock { spectralStage != nil } }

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

    /// Main thread: what each band's detector hears now (dB; −120 = not dynamic).
    func readLevels() -> [Float] {
        lock.withLock { Array(UnsafeBufferPointer(start: levels, count: PrismPatch.bandCount)) }
    }

    /// Main thread: the spectral stage's live movement per FFT bin (empty when it is not running).
    func readSpectralCurve() -> [Float] {
        lock.withLock { spectralBins > 0 ? Array(UnsafeBufferPointer(start: spectralCurve, count: spectralBins)) : [] }
    }

    /// Main thread: one coherent face readback under the same lock as the bounded exchange.
    func readFaceMovement() -> (revision: UInt64, moves: [Float], levels: [Float], spectral: [Float]) {
        lock.withLock {
            (movementRevision, Array(UnsafeBufferPointer(start: dynamicGain, count: PrismPatch.bandCount)),
             Array(UnsafeBufferPointer(start: levels, count: PrismPatch.bandCount)),
             spectralBins > 0 ? Array(UnsafeBufferPointer(start: spectralCurve, count: spectralBins)) : [])
        }
    }

    /// Main thread: AUTO GAIN's trim as the audio runs it.
    func readAutoGain() -> Float { lock.withLock { autoGainDB } }

    /// Audio thread. Copies new settings when there are any; writes the readback. Never waits.
    @inline(__always) func exchange(seen: inout UInt64, bands out: UnsafeMutablePointer<PrismBand>,
                                    globals g: inout PrismGlobals, automated mask: UnsafeMutablePointer<Bool>,
                                    dynamic: UnsafePointer<Float>, levels heard: UnsafePointer<Float>, values: UnsafePointer<Double>,
                                    linear: inout PrismLinearEngine?, spectral: inout PrismSpectralStage?,
                                    curve: UnsafePointer<Float>?, curveBins: Int, autoGain: Float) -> Bool {
        guard lock.tryLock() else { return false }
        var changed = false
        if version != seen {
            out.update(from: bands, count: PrismPatch.bandCount)
            mask.update(from: automated, count: PrismParam.count)
            g = globals
            if linear !== linearEngine { linear = linearEngine }
            if spectral !== spectralStage { spectral = spectralStage }
            seen = version
            changed = true
        }
        dynamicGain.update(from: dynamic, count: PrismPatch.bandCount)
        levels.update(from: heard, count: PrismPatch.bandCount)
        automatedValues.update(from: values, count: PrismParam.count)
        if let curve, curveBins > 0 {
            spectralCurve.update(from: curve, count: min(curveBins, PrismSpectral.maxBins))
            spectralBins = min(curveBins, PrismSpectral.maxBins)
        } else {
            spectralBins = 0
        }
        autoGainDB = autoGain
        movementRevision &+= 1
        lock.unlock()
        return changed
    }
}

/// Stereo PRE and POST history for an open analyzer. Channel powers are combined by the
/// reader, never by summing waveforms (which would cancel opposite-polarity stereo).
/// The audio thread only copies into preallocated buffers under tryLock.
final class PrismAnalyzerTap {
    static let size = 8192
    private let lock = RealtimeLock()
    private let lPre: UnsafeMutablePointer<Float>
    private let rPre: UnsafeMutablePointer<Float>
    private let lPost: UnsafeMutablePointer<Float>
    private let rPost: UnsafeMutablePointer<Float>
    private let key: UnsafeMutablePointer<Float>
    private var write = 0
    private var watchers = 0
    private var revision: UInt64 = 0
    private var publishedAt: UInt64 = 0
    private var keyAge = Int.max / 2
    private(set) var sampleRate: Double = 48_000

    private static func buffer() -> UnsafeMutablePointer<Float> {
        let p = UnsafeMutablePointer<Float>.allocate(capacity: size)
        p.initialize(repeating: 0, count: size); return p
    }
    init() { lPre = Self.buffer(); rPre = Self.buffer(); lPost = Self.buffer(); rPost = Self.buffer(); key = Self.buffer() }
    deinit { lPre.deallocate(); rPre.deallocate(); lPost.deallocate(); rPost.deallocate(); key.deallocate() }

    func startWatching() {
        lock.withLock {
            if watchers == 0 {
                for p in [lPre, rPre, lPost, rPost, key] { p.update(repeating: 0, count: Self.size) }
                write = 0; revision = 0; publishedAt = 0; keyAge = Int.max / 2
            }
            watchers += 1
        }
    }
    func stopWatching() { lock.withLock { watchers = max(0, watchers - 1) } }
    @inline(__always) func hasWatchers() -> Bool {
        guard lock.tryLock() else { return false }; defer { lock.unlock() }; return watchers > 0
    }
    func setSampleRate(_ rate: Double) { sampleRate = rate }

    @inline(__always) func push(preL: UnsafePointer<Float>, preR: UnsafePointer<Float>, postL: UnsafePointer<Float>, postR: UnsafePointer<Float>,
                                keyL: UnsafePointer<Float>?, keyR: UnsafePointer<Float>?, frames: Int) {
        guard lock.tryLock() else { return }
        guard watchers > 0 else { lock.unlock(); return }
        revision &+= 1
        publishedAt = DispatchTime.now().uptimeNanoseconds
        var w = write
        for i in 0..<frames {
            lPre[w] = preL[i]; rPre[w] = preR[i]
            lPost[w] = postL[i]; rPost[w] = postR[i]
            if let keyL, let keyR { key[w] = 0.5 * (keyL[i] + keyR[i]) } else { key[w] = 0 }
            w += 1
            if w == Self.size { w = 0 }
        }
        write = w
        keyAge = keyL != nil ? 0 : min(keyAge + 1, Int.max / 2)
        lock.unlock()
    }

    @discardableResult
    func copy(preL outPreL: UnsafeMutablePointer<Float>, preR outPreR: UnsafeMutablePointer<Float>,
              postL outPostL: UnsafeMutablePointer<Float>, postR outPostR: UnsafeMutablePointer<Float>,
              key outKey: UnsafeMutablePointer<Float>? = nil, count: Int = PrismAnalyzerTap.size,
              revision outRevision: UnsafeMutablePointer<UInt64>? = nil, publishedAt outTime: UnsafeMutablePointer<UInt64>? = nil) -> Bool {
        let n = min(max(count, 1), Self.size)
        return lock.withLock {
            outRevision?.pointee = revision
            outTime?.pointee = publishedAt
            let start = (write - n + Self.size) % Self.size
            let head = min(n, Self.size - start)
            func copyRing(_ source: UnsafePointer<Float>, _ out: UnsafeMutablePointer<Float>) {
                out.update(from: source + start, count: head)
                if head < n { (out + head).update(from: source, count: n - head) }
            }
            copyRing(lPre, outPreL); copyRing(rPre, outPreR)
            copyRing(lPost, outPostL); copyRing(rPost, outPostR)
            if let outKey { copyRing(key, outKey) }
            return keyAge < 8
        }
    }
}

// MARK: - The processor

final class PrismEQProcessor: AudioProcessor, SidechainReceiver {
    /// The stock catalog's type (Stock/PrismEQStock.swift).
    static let stockTypeID = "danger.prismeq"
    let typeID = PrismEQProcessor.stockTypeID
    /// The open face's live input (UI/PluginWebFace.swift); nil where no face can open.
    let faceTap: FaceInputTap?
    let mailbox = PrismMailbox()
    let tap = PrismAnalyzerTap()

    private static let bands = PrismPatch.bandCount
    private static let subBlock = 32
    /// Samples a PHASE, RESOLUTION or SPECTRAL change fades out over, and back in over.
    private static let switchFade = 480
    /// Samples between AUTO GAIN updates while settings move.
    private static let autoGainEvery = 2048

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
    /// Smoothed values per band: log2 frequency, gain dB, log2 Q. In LINEAR PHASE `curGain`
    /// holds the dynamic movement filter's gain instead (the FIR has the static gain).
    private let curLogF: UnsafeMutablePointer<Double>
    private let curGain: UnsafeMutablePointer<Double>
    private let curLogQ: UnsafeMutablePointer<Double>
    private let needsDesign: UnsafeMutablePointer<Bool>
    /// log2 of each band's target frequency and Q (set when settings arrive), and the gain its
    /// sections were last designed at.
    private let targetLogF: UnsafeMutablePointer<Double>
    private let targetLogQ: UnsafeMutablePointer<Double>
    private let designedGain: UnsafeMutablePointer<Double>
    private let live: UnsafeMutablePointer<Bool>
    private let sections: UnsafeMutablePointer<PrismSection>      // bands × maxSections
    private let sectionCount: UnsafeMutablePointer<Int>
    private let lanes: UnsafeMutablePointer<PrismSection.Lane>     // bands × maxSections × 2
    // Dynamic EQ detector per band: a band-pass at the band's frequency and an envelope.
    private let detector: UnsafeMutablePointer<PrismSection>
    private let detectorLanes: UnsafeMutablePointer<PrismSection.Lane>   // bands × 2
    // TRIGGERING FREE: the detector is a high-pass at the band's low cut (`detector`) then a
    // low-pass at its high cut (`detector2`); BAND uses `detector` alone (a band-pass).
    private let detector2: UnsafeMutablePointer<PrismSection>
    private let detectorLanes2: UnsafeMutablePointer<PrismSection.Lane>  // bands × 2
    /// AUTO THRESHOLD: each band's slow average trigger level (dB).
    private let autoLevel: UnsafeMutablePointer<Float>
    private let envelope: UnsafeMutablePointer<Float>
    /// The movement the audio applies now (readback, gain reduction), and what the detector
    /// asks for (the same except in LINEAR PHASE, where it is applied one latency later).
    private let dynamicGain: UnsafeMutablePointer<Float>
    private let detectGain: UnsafeMutablePointer<Float>
    /// What each dynamic band's detector hears (dB), for the face's threshold meter.
    private let heard: UnsafeMutablePointer<Float>
    /// Each band's detector attack and release coefficients (from its ATTACK / RELEASE).
    private let attackCoef: UnsafeMutablePointer<Float>
    private let releaseCoef: UnsafeMutablePointer<Float>
    // CHARACTER: a DC blocker per band and channel after the band's colour (WARM is asymmetric).
    private let dcIn: UnsafeMutablePointer<Float>       // bands × 2
    private let dcOut: UnsafeMutablePointer<Float>      // bands × 2
    private let colorL: UnsafeMutablePointer<Float>     // one sub-block of a band's input
    private let colorR: UnsafeMutablePointer<Float>
    private let work: UnsafeMutablePointer<Float>       // one sub-block of mid or side
    // Solo (audition): a band-pass on the output at the soloed band.
    private var solo = PrismSection.identity
    private var soloL = PrismSection.Lane(), soloR = PrismSection.Lane()
    private var solo2 = PrismSection.identity
    private var solo2L = PrismSection.Lane(), solo2R = PrismSection.Lane()
    private var soloActive = -1
    private var output = SmoothedValue(1)
    private var panL = SmoothedValue(1)
    private var panR = SmoothedValue(1)
    private var runningOutputDB = 0.0
    private var runningPan = 0.0
    // AUTO GAIN.
    private let autoScratch: UnsafeMutablePointer<PrismSection>
    private var autoGainDB = 0.0
    private var autoGainDirty = true
    private var autoGainWait = 0
    private var preScratch: UnsafeMutablePointer<Float>
    private var preScratchR: UnsafeMutablePointer<Float>
    private var preCapacity: Int
    private(set) var peakL: Float = 0
    private(set) var peakR: Float = 0
    // Sidechain key for the block being processed (set by the engine just before `process`).
    private var keyL: UnsafePointer<Float>?
    private var keyR: UnsafePointer<Float>?
    private var keyFrames = 0
    // LINEAR PHASE: the convolver (from the mailbox), the mode the audio is in now and the
    // fade between modes. SPECTRAL: the stage (from the mailbox) and whether it is running.
    private var linear: PrismLinearEngine?
    private var spectralStage: PrismSpectralStage?
    private var runningLinear = false
    private var runningResolution = 1
    private var runningSpectral = false
    private var fadeGain: Float = 1
    private var fadeStep: Float = 0
    private var linearChanged = true
    /// Samples processed since the last reset (LINEAR PHASE's movement delay line).
    private var clock = 0

    init(faceTap: FaceInputTap? = nil) {
        self.faceTap = faceTap
        let n = Self.bands, m = PrismEQMath.maxSections
        target = .allocate(capacity: n); target.initialize(repeating: PrismBand(), count: n)
        running = .allocate(capacity: n); running.initialize(repeating: PrismBand(), count: n)
        curLogF = .allocate(capacity: n); curLogF.initialize(repeating: log2(1000), count: n)
        curGain = .allocate(capacity: n); curGain.initialize(repeating: 0, count: n)
        curLogQ = .allocate(capacity: n); curLogQ.initialize(repeating: log2(0.707), count: n)
        needsDesign = .allocate(capacity: n); needsDesign.initialize(repeating: true, count: n)
        targetLogF = .allocate(capacity: n); targetLogF.initialize(repeating: log2(1000), count: n)
        targetLogQ = .allocate(capacity: n); targetLogQ.initialize(repeating: log2(0.707), count: n)
        designedGain = .allocate(capacity: n); designedGain.initialize(repeating: .nan, count: n)
        live = .allocate(capacity: n); live.initialize(repeating: false, count: n)
        sections = .allocate(capacity: n * m); sections.initialize(repeating: .identity, count: n * m)
        sectionCount = .allocate(capacity: n); sectionCount.initialize(repeating: 0, count: n)
        lanes = .allocate(capacity: n * m * 2); lanes.initialize(repeating: PrismSection.Lane(), count: n * m * 2)
        detector = .allocate(capacity: n); detector.initialize(repeating: .identity, count: n)
        detectorLanes = .allocate(capacity: n * 2); detectorLanes.initialize(repeating: PrismSection.Lane(), count: n * 2)
        detector2 = .allocate(capacity: n); detector2.initialize(repeating: .identity, count: n)
        detectorLanes2 = .allocate(capacity: n * 2); detectorLanes2.initialize(repeating: PrismSection.Lane(), count: n * 2)
        autoLevel = .allocate(capacity: n); autoLevel.initialize(repeating: -60, count: n)
        envelope = .allocate(capacity: n); envelope.initialize(repeating: 0, count: n)
        dynamicGain = .allocate(capacity: n); dynamicGain.initialize(repeating: 0, count: n)
        detectGain = .allocate(capacity: n); detectGain.initialize(repeating: 0, count: n)
        heard = .allocate(capacity: n); heard.initialize(repeating: -120, count: n)
        attackCoef = .allocate(capacity: n); attackCoef.initialize(repeating: 0.99, count: n)
        releaseCoef = .allocate(capacity: n); releaseCoef.initialize(repeating: 0.999, count: n)
        dcIn = .allocate(capacity: n * 2); dcIn.initialize(repeating: 0, count: n * 2)
        dcOut = .allocate(capacity: n * 2); dcOut.initialize(repeating: 0, count: n * 2)
        colorL = .allocate(capacity: Self.subBlock); colorL.initialize(repeating: 0, count: Self.subBlock)
        colorR = .allocate(capacity: Self.subBlock); colorR.initialize(repeating: 0, count: Self.subBlock)
        work = .allocate(capacity: Self.subBlock); work.initialize(repeating: 0, count: Self.subBlock)
        autoScratch = .allocate(capacity: m); autoScratch.initialize(repeating: .identity, count: m)
        automatedMask = .allocate(capacity: PrismParam.count); automatedMask.initialize(repeating: false, count: PrismParam.count)
        autoValues = .allocate(capacity: PrismParam.count); autoValues.initialize(repeating: .nan, count: PrismParam.count)
        let scratch = 4096
        preCapacity = scratch
        preScratch = .allocate(capacity: scratch); preScratch.initialize(repeating: 0, count: scratch)
        preScratchR = .allocate(capacity: scratch); preScratchR.initialize(repeating: 0, count: scratch)
    }

    deinit {
        let n = Self.bands
        target.deinitialize(count: n); target.deallocate()
        running.deinitialize(count: n); running.deallocate()
        curLogF.deallocate(); curGain.deallocate(); curLogQ.deallocate()
        needsDesign.deallocate(); live.deallocate(); targetLogF.deallocate(); targetLogQ.deallocate(); designedGain.deallocate()
        sections.deallocate(); sectionCount.deallocate(); lanes.deallocate()
        detector.deallocate(); detectorLanes.deallocate(); detector2.deallocate(); detectorLanes2.deallocate(); autoLevel.deallocate()
        envelope.deallocate(); dynamicGain.deallocate(); detectGain.deallocate(); heard.deallocate()
        attackCoef.deallocate(); releaseCoef.deallocate()
        dcIn.deallocate(); dcOut.deallocate(); colorL.deallocate(); colorR.deallocate(); work.deallocate(); autoScratch.deallocate()
        preScratch.deallocate(); preScratchR.deallocate()
        automatedMask.deallocate(); autoValues.deallocate()
    }

    /// Bytes this instance holds for its audio (bands, filters, analyzer tap, and the LINEAR /
    /// SPECTRAL engines when they exist), for the memory check.
    var memoryBytes: Int {
        let n = Self.bands, m = PrismEQMath.maxSections
        var bytes = 2 * n * MemoryLayout<PrismBand>.stride + n * m * MemoryLayout<PrismSection>.stride
            + n * m * 2 * MemoryLayout<PrismSection.Lane>.stride + n * (MemoryLayout<PrismSection>.stride + 2 * MemoryLayout<PrismSection.Lane>.stride)
            + n * (3 * 8 + 2 + 8) + n * 5 * 4 + n * 2 * 2 * 4 + 2 * Self.subBlock * 4 + m * MemoryLayout<PrismSection>.stride
            + 2 * PrismParam.count * 9 + preCapacity * 8 + 5 * PrismAnalyzerTap.size * 4
        bytes += PrismSpectral.maxBins * 4 + PrismPatch.bandCount * 4 + PrismPatch.bandCount * MemoryLayout<PrismBand>.stride + PrismParam.count * 10   // mailbox
        if let linear { bytes += linear.memoryBytes }
        if let spectralStage { bytes += spectralStage.memoryBytes }
        return bytes
    }

    /// Main thread: every new patch from the face (or the project). Posts it to the audio thread,
    /// makes LINEAR PHASE's convolver and the spectral stage the first time they are wanted, and
    /// reports a latency change.
    func publish(_ patch: PrismPatch, solo: Int?) {
        lastPatch = patch
        if patch.linearPhase { mailbox.ensureLinearEngine(sampleRate: sampleRate) }
        if patch.usesSpectral { mailbox.ensureSpectralStage(sampleRate: sampleRate, resolution: patch.resolution) }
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
        faceTap?.sampleRate = self.sampleRate
        tap.setSampleRate(self.sampleRate)
        if maximumFrames > preCapacity {
            preScratch.deallocate(); preScratchR.deallocate()
            preCapacity = maximumFrames
            preScratch = .allocate(capacity: preCapacity)
            preScratch.initialize(repeating: 0, count: preCapacity)
            preScratchR = .allocate(capacity: preCapacity); preScratchR.initialize(repeating: 0, count: preCapacity)
        }
        output.configure(smoothingSeconds: ControlGlide.seconds, sampleRate: self.sampleRate)
        panL.configure(smoothingSeconds: ControlGlide.seconds, sampleRate: self.sampleRate)
        panR.configure(smoothingSeconds: ControlGlide.seconds, sampleRate: self.sampleRate)
        updateDetectorTimes()
        for b in 0..<Self.bands { needsDesign[b] = true }
        // A convolver or stage made at another rate is replaced (main thread, before the audio sees it).
        if lastPatch.linearPhase || mailbox.hasLinearEngine { mailbox.ensureLinearEngine(sampleRate: self.sampleRate) }
        if lastPatch.usesSpectral || mailbox.hasSpectralStage { mailbox.ensureSpectralStage(sampleRate: self.sampleRate, resolution: lastPatch.resolution) }
        updateLatency()
        reset()
    }

    func reset() {
        let n = Self.bands
        lanes.update(repeating: PrismSection.Lane(), count: n * PrismEQMath.maxSections * 2)
        detectorLanes.update(repeating: PrismSection.Lane(), count: n * 2)
        detectorLanes2.update(repeating: PrismSection.Lane(), count: n * 2)
        autoLevel.update(repeating: -60, count: n)
        envelope.update(repeating: 0, count: n)
        dynamicGain.update(repeating: 0, count: n)
        heard.update(repeating: -120, count: n)
        detectGain.update(repeating: 0, count: n)
        dcIn.update(repeating: 0, count: n * 2); dcOut.update(repeating: 0, count: n * 2)
        soloL = PrismSection.Lane(); soloR = PrismSection.Lane()
        runningLinear = globals.linear && linear != nil
        runningResolution = globals.resolution
        runningSpectral = globals.spectral && spectralStage != nil
        // Jump straight to the settings (no glide after a reset).
        for b in 0..<n { snap(b, effectiveBand(b)) }
        output.snap(); panL.snap(); panR.snap()
        if runningLinear { linear?.reset(resolution: runningResolution) }
        spectralStage?.reset()
        linearChanged = true
        fadeGain = 1; fadeStep = 0
        clock = 0
        autoGainDirty = true; autoGainWait = 0
    }

    /// Audio thread, right before `process`: this block's sidechain key (nil = none).
    func setSidechain(left: UnsafePointer<Float>?, right: UnsafePointer<Float>?, frames: Int) {
        keyL = left; keyR = right; keyFrames = frames
    }

    /// Audio thread: automation. The value rides over the face's setting until the lane goes
    /// away (the engine tells the mailbox which parameters have lanes).
    func setParameter(_ id: ParameterID, value: Double) {
        guard let i = PrismParam.index(of: id), value.isFinite else { return }
        let v = PrismParam.clamped(i, value)
        autoValues[i] = v
        automationMoved = true
    }

    /// A band as the audio runs it: the face's setting with any automated value over it.
    @inline(__always) private func effectiveBand(_ b: Int) -> PrismBand {
        var t = target[b]
        PrismParam.apply(UnsafePointer(autoValues + b * PrismParam.perBand), to: &t)
        return t
    }

    /// Every band's detector times from its own ATTACK / RELEASE (after `running` changes).
    private func updateDetectorTimes() {
        for b in 0..<Self.bands {
            let t = running[b]
            attackCoef[b] = Float(exp(-1 / (max(t.attackMs, 0.5) * 0.001 * sampleRate)))
            releaseCoef[b] = Float(exp(-1 / (max(t.releaseMs, 5) * 0.001 * sampleRate)))
        }
    }

    private func snap(_ b: Int, _ t: PrismBand) {
        targetLogF[b] = log2(t.frequency); targetLogQ[b] = log2(t.q)
        curLogF[b] = log2(t.frequency)
        curGain[b] = runningLinear ? 0 : PrismEQMath.staticGain(t, scale: globals.gainScale)
        curLogQ[b] = log2(t.q)
        needsDesign[b] = true
    }

    /// Takes new settings. Structural changes (shape, slope, placement, band added) clear
    /// that band's memory; value changes glide.
    private func adopt() {
        let oldOptions = globals.options, oldScale = globals.gainScale
        globals = mailGlobals
        let ao = autoValues[PrismParam.outputIndex], asc = autoValues[PrismParam.scaleIndex], ap = autoValues[PrismParam.panIndex]
        if !ao.isNaN { globals.outputDB = ao }
        if !asc.isNaN { globals.gainScale = asc }
        if !ap.isNaN { globals.pan = ap }
        if globals.options != oldOptions || globals.gainScale != oldScale { autoGainDirty = true }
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
            if t.dynamic != r.dynamic || t.externalKey != r.externalKey || t.spectral != r.spectral {
                envelope[b] = 0; dynamicGain[b] = 0; detectGain[b] = 0; autoLevel[b] = -60; heard[b] = -120
                (detectorLanes + b * 2).update(repeating: PrismSection.Lane(), count: 2)
                (detectorLanes2 + b * 2).update(repeating: PrismSection.Lane(), count: 2)
            }
            if t != r { autoGainDirty = true }
            targetLogF[b] = log2(t.frequency); targetLogQ[b] = log2(t.q)
            running[b] = t
            needsDesign[b] = true
        }
        updateDetectorTimes()
        linearChanged = true
    }

    private func clear(_ b: Int) {
        let m = PrismEQMath.maxSections
        (lanes + b * m * 2).update(repeating: PrismSection.Lane(), count: m * 2)
        (detectorLanes + b * 2).update(repeating: PrismSection.Lane(), count: 2)
        (detectorLanes2 + b * 2).update(repeating: PrismSection.Lane(), count: 2)
        dcIn[b * 2] = 0; dcIn[b * 2 + 1] = 0; dcOut[b * 2] = 0; dcOut[b * 2 + 1] = 0
    }

    /// The modes the face asks for (each only once its engine has arrived).
    private var wantsLinear: Bool { globals.linear && linear != nil }
    private var wantsSpectral: Bool { globals.spectral && spectralStage != nil }

    func process(_ block: StereoBlock) {
        let frames = block.frames
        guard frames > 0 else { keyL = nil; keyR = nil; return }
        faceTap?.writeInput(block)
        let stage = runningSpectral ? spectralStage : nil
        let received = mailbox.exchange(seen: &seen, bands: target, globals: &mailGlobals, automated: automatedMask,
                                        dynamic: dynamicGain, levels: heard, values: autoValues, linear: &linear, spectral: &spectralStage,
                                        curve: stage?.curvePointer, curveBins: stage?.bins ?? 0, autoGain: Float(globals.autoGain ? autoGainDB : 0))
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
        let tapOn = tap.hasWatchers()
        if tapOn {
            let n = min(frames, preCapacity)
            preScratch.update(from: L, count: n); preScratchR.update(from: R, count: n)
        }

        // PHASE / RESOLUTION / SPECTRAL change: fade out in the old mode, swap at silence, fade back in.
        let modeWanted = wantsLinear, resWanted = globals.resolution, spectralWanted = wantsSpectral
        let modeDiffers = modeWanted != runningLinear || (runningLinear && resWanted != runningResolution) || spectralWanted != runningSpectral
        if modeDiffers && fadeStep >= 0 {
            if fadeGain <= 0 {
                if runningLinear != modeWanted {
                    // The filters' memory means something else in the other mode: start clean.
                    for b in 0..<Self.bands { clear(b); snap(b, running[b]); dynamicGain[b] = 0; detectGain[b] = 0 }
                    if !modeWanted { for b in 0..<Self.bands { curGain[b] = PrismEQMath.staticGain(running[b], scale: globals.gainScale) } }
                }
                runningLinear = modeWanted
                runningResolution = resWanted
                if runningLinear { linear?.reset(resolution: runningResolution) }
                if spectralWanted != runningSpectral { spectralStage?.reset() }
                runningSpectral = spectralWanted
                linearChanged = true
                fadeStep = 1 / Float(Self.switchFade)
                if runningLinear { for b in 0..<Self.bands { curGain[b] = 0 } }
            } else {
                fadeStep = -1 / Float(Self.switchFade)
            }
        }

        // AUTO GAIN follows the static curve (at most every few thousand samples while it moves).
        if globals.autoGain {
            autoGainWait -= frames
            if autoGainDirty && autoGainWait <= 0 {
                autoGainDB = PrismEQMath.autoGainDB(bands: running, count: Self.bands, scale: globals.gainScale, options: globals.options,
                                                    sampleRate: sampleRate, scratch: autoScratch)
                autoGainDirty = false
                autoGainWait = Self.autoGainEvery
            }
        }
        let outDB = globals.outputDB + (globals.autoGain ? autoGainDB : 0)
        if outDB != runningOutputDB {
            runningOutputDB = outDB
            output.set(Double(Gain.linear(fromDecibels: Float(outDB))))
        }

        let glide = exp(-Double(Self.subBlock) / (0.025 * sampleRate))
        let isLinear = runningLinear, soloOnInput = !runningLinear && !runningSpectral
        let options = globals.options, scale = globals.gainScale
        var start = 0
        while start < frames {
            let n = min(Self.subBlock, frames - start)
            let kl = keyL.map { $0 + start }, kr = keyR.map { $0 + start }
            for b in 0..<Self.bands {
                let t = running[b]
                guard t.used else { live[b] = false; continue }
                if isLinear {
                    // The FIR has the static curve; only whole-band dynamic detectors run here.
                    guard t.wholeBandDynamic && t.enabled else { continue }
                    glideDetector(b, t, glide: glide)
                    runDetector(b, t, L + start, R + start, kl, kr, n, delayed: true)
                    linear?.pushMovement(band: b, at: clock + start, frames: n, value: detectGain[b])
                } else {
                    prepareBand(b, t, glide: glide, options: options, scale: scale)
                    guard live[b] else { continue }
                    runBand(b, t, L + start, R + start, kl, kr, n)
                }
            }
            if soloOnInput { runSoloIfAny(L + start, R + start, n) }
            start += n
        }
        if runningLinear, let linear {
            // The whole block through the FIR (static curve; settings go to the designer), then each
            // dynamic band's movement, one latency late so it lines up with the delayed audio.
            linear.submit(bands: running, scale: globals.gainScale, gainQ: globals.options.gainQ, changed: linearChanged)
            linearChanged = false
            linear.process(L, R, frames: frames)
            var s = 0
            while s < frames {
                let n = min(Self.subBlock, frames - s)
                for b in 0..<Self.bands {
                    let t = running[b]
                    guard t.used, t.wholeBandDynamic, t.enabled else { continue }
                    let move = linear.delayedMovement(band: b, at: clock + s)
                    dynamicGain[b] = move
                    runMovement(b, t, Double(move), L + s, R + s, n)
                }
                if !runningSpectral { runSoloIfAny(L + s, R + s, n) }
                s += n
            }
        }
        if runningSpectral, let spectralStage {
            spectralStage.process(L, R, keyL: keyL, keyR: keyR, frames: frames, bands: running, options: globals.options)
            for b in 0..<Self.bands where running[b].spectralDynamic {
                dynamicGain[b] = spectralStage.movement(band: b)
                heard[b] = spectralStage.level(band: b)
            }
            var s = 0
            while s < frames {
                let n = min(Self.subBlock, frames - s)
                runSoloIfAny(L + s, R + s, n)
                s += n
            }
        }
        // Output gain, pan, polarity, the mode-switch fade and peaks.
        let pan = globals.pan
        if pan != runningPan {
            runningPan = pan
            panL.set(pan > 0 ? 1 - pan : 1)
            panR.set(pan < 0 ? 1 + pan : 1)
        }
        let polarity: Float = globals.invert ? -1 : 1
        var pl: Float = peakL, pr: Float = peakR
        let fading = fadeStep != 0
        let panning = pan != 0 || panL.current != 1 || panR.current != 1
        // Locals in the loop (no per-sample access to the instance's state).
        var out = output, gl = panL, gr = panR, fg = fadeGain
        let step = fadeStep
        for i in 0..<frames {
            var g = out.step() * polarity
            if fading {
                fg = min(max(fg + step, 0), 1)
                g *= fg
            }
            var l = L[i] * g, r = R[i] * g
            if panning { l *= gl.step(); r *= gr.step() }
            L[i] = l; R[i] = r
            let al = abs(l), ar = abs(r)
            if al > pl { pl = al }
            if ar > pr { pr = ar }
        }
        output = out; panL = gl; panR = gr; fadeGain = fg
        if fadeStep > 0 && fadeGain >= 1 { fadeStep = 0 }
        if fadeStep < 0 && fadeGain <= 0 { fadeStep = 0 }       // the swap happens next block
        peakL = pl; peakR = pr
        if tapOn {
            let n = min(frames, preCapacity)
            tap.push(preL: preScratch, preR: preScratchR, postL: L, postR: R, keyL: keyL, keyR: keyR, frames: n)
        }
        clock &+= frames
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
    @inline(__always) private func prepareBand(_ b: Int, _ t: PrismBand, glide: Double, options: PrismDesignOptions, scale: Double) {
        let tf = targetLogF[b], tq = targetLogQ[b]
        var tg = PrismEQMath.staticGain(t, scale: scale)
        let dyn = t.wholeBandDynamic && t.enabled
        if dyn { tg += Double(dynamicGain[b]) }
        var tuned = needsDesign[b]
        if curLogF[b] != tf {
            let v = tf + glide * (curLogF[b] - tf)
            curLogF[b] = abs(v - tf) < 1e-4 ? tf : v; tuned = true
        }
        if curLogQ[b] != tq {
            let v = tq + glide * (curLogQ[b] - tq)
            curLogQ[b] = abs(v - tq) < 1e-4 ? tq : v; tuned = true
        }
        if curGain[b] != tg {
            let v = tg + glide * (curGain[b] - tg)
            curGain[b] = abs(v - tg) < 1e-3 ? tg : v
        }
        // A gain shape at 0 dB (or a disabled cut / notch / band-pass / all-pass) is a straight wire: skip it.
        let audible = t.shape.hasGain ? (curGain[b] != 0 || dyn) : t.enabled
        live[b] = audible
        guard audible else { return }
        // Gain alone moving (a dynamic band breathing) redesigns only once it has moved 0.01 dB,
        // or when it lands on its target.
        let dg = abs(curGain[b] - designedGain[b])
        let regain = dg > 0.01 || (dg > 0 && curGain[b] == tg)
        if tuned || regain {
            let f = exp2(curLogF[b]), q = exp2(curLogQ[b])
            sectionCount[b] = PrismEQMath.design(shape: t.shape, frequency: f, gainDB: curGain[b], q: q, slope: t.slope,
                                                 sampleRate: sampleRate, into: sections + b * PrismEQMath.maxSections,
                                                 options: options)
            designedGain[b] = curGain[b]
            if dyn && tuned { designDetector(b, t, frequency: f, q: q) }
            needsDesign[b] = false
        }
    }

    /// The detector's filters: BAND = a band-pass at the band; FREE = 12 dB/oct high-pass at the
    /// low cut, then 12 dB/oct low-pass at the high cut.
    @inline(__always) private func designDetector(_ b: Int, _ t: PrismBand, frequency f: Double, q: Double) {
        if t.triggerFree {
            let r = 2.0.squareRoot(), top = sampleRate * 0.45
            detector[b] = .second(g: PrismEQMath.prewarp(min(t.triggerLow, top), sampleRate), k: r, m0: 1, m1: -r, m2: -1)
            detector2[b] = .second(g: PrismEQMath.prewarp(min(t.triggerHigh, top), sampleRate), k: r, m0: 0, m1: 0, m2: 1)
        } else {
            let k = 1 / max(q, 0.3)
            detector[b] = .second(g: PrismEQMath.prewarp(f, sampleRate), k: k, m0: 0, m1: k, m2: 0)
        }
    }

    /// LINEAR PHASE: glides the band's frequency and Q and keeps its detector in tune.
    @inline(__always) private func glideDetector(_ b: Int, _ t: PrismBand, glide: Double) {
        let tf = targetLogF[b], tq = targetLogQ[b]
        var moved = needsDesign[b]
        if curLogF[b] != tf {
            let v = tf + glide * (curLogF[b] - tf)
            curLogF[b] = abs(v - tf) < 1e-4 ? tf : v; moved = true
        }
        if curLogQ[b] != tq {
            let v = tq + glide * (curLogQ[b] - tq)
            curLogQ[b] = abs(v - tq) < 1e-4 ? tq : v; moved = true
        }
        if moved {
            designDetector(b, t, frequency: exp2(curLogF[b]), q: exp2(curLogQ[b]))
            needsDesign[b] = false
            curGain[b] = .nan        // the movement filter is redesigned too
        }
    }

    /// LINEAR PHASE: a dynamic band's movement as a filter of the band's shape at `move` dB, on
    /// the delayed audio. At 0 dB it is a straight wire and is skipped.
    @inline(__always) private func runMovement(_ b: Int, _ t: PrismBand, _ move: Double, _ L: UnsafeMutablePointer<Float>,
                                               _ R: UnsafeMutablePointer<Float>, _ n: Int) {
        let cur = curGain[b]
        if cur == 0 && move == 0 { return }
        if cur.isNaN || abs(cur - move) > 0.005 || (move == 0 && cur != 0) {
            curGain[b] = move
            sectionCount[b] = PrismEQMath.design(shape: t.shape, frequency: exp2(curLogF[b]), gainDB: move, q: exp2(curLogQ[b]),
                                                 slope: t.slope, sampleRate: sampleRate, into: sections + b * PrismEQMath.maxSections,
                                                 options: PrismDesignOptions(natural: false, gainQ: globals.options.gainQ))
        }
        if move == 0 { return }
        runChain(b, t.placement, L, R, n)
    }

    /// Above the threshold the gain moves at 2:1 until it reaches the range.
    @inline(__always) private func updateDynamicGain(_ b: Int, _ t: PrismBand, _ env: Float, frames: Int, delayed: Bool) {
        envelope[b] = env
        let levelDB = env > 1e-6 ? 20 * log10f(env) : -120
        heard[b] = levelDB
        var threshold = Float(t.threshold)
        if t.autoThreshold {
            // AUTO: the threshold rides 3 dB over the band's own trigger level averaged over ~2 s,
            // so only what stands out of it moves the band.
            let c = 1 - expf(-Float(frames) / Float(2 * sampleRate))
            autoLevel[b] += (max(levelDB, -90) - autoLevel[b]) * c
            threshold = autoLevel[b] + 3
        }
        let span = Float(abs(t.dynamicRange))
        let move = min(PrismBand.dynamicMove(over: levelDB - threshold), span)
        let g = t.dynamicRange < 0 ? -move : move
        detectGain[b] = g
        if !delayed { dynamicGain[b] = g }
    }

    /// The detector's input for one sample: the band's own signal (KEY IN) or the sidechain (KEY EXT,
    /// silence when no key is connected), on the band's placement.
    @inline(__always) private func keySample(_ t: PrismBand, _ l: Float, _ r: Float, _ kl: UnsafePointer<Float>?, _ kr: UnsafePointer<Float>?,
                                              _ i: Int) -> (Float, Float) {
        guard t.externalKey else { return (l, r) }
        guard let kl, let kr else { return (0, 0) }
        return (kl[i], kr[i])
    }

    /// The dynamic detector over `n` samples (in LINEAR PHASE it is all that runs before the FIR).
    @inline(__always) private func runDetector(_ b: Int, _ t: PrismBand, _ L: UnsafeMutablePointer<Float>, _ R: UnsafeMutablePointer<Float>,
                                               _ kl: UnsafePointer<Float>?, _ kr: UnsafePointer<Float>?, _ n: Int, delayed: Bool) {
        let det = detector[b], det2 = detector2[b], free = t.triggerFree
        var env = envelope[b]
        let att = attackCoef[b], rel = releaseCoef[b]
        @inline(__always) func follow(_ level: Float) {
            env = level > env ? level + att * (env - level) : level + rel * (env - level)
        }
        @inline(__always) func hear(_ x: Float, _ lane: Int) -> Float {
            let y = det.tick(x, &detectorLanes[lane])
            return free ? det2.tick(y, &detectorLanes2[lane]) : y
        }
        for i in 0..<n {
            let (l, r) = keySample(t, L[i], R[i], kl, kr, i)
            switch t.placement {
            case .stereo: follow(max(abs(hear(l, b * 2)), abs(hear(r, b * 2 + 1))))
            case .left: follow(abs(hear(l, b * 2)))
            case .right: follow(abs(hear(r, b * 2)))
            case .mid: follow(abs(hear(0.5 * (l + r), b * 2)))
            case .side: follow(abs(hear(0.5 * (l - r), b * 2)))
            }
        }
        updateDynamicGain(b, t, env, frames: n, delayed: delayed)
    }

    /// CHARACTER: the band's own contribution (output − input) through a soft saturator, so a band
    /// colours in proportion to how hard it works. SUBTLE is symmetric (odd harmonics) and gentle;
    /// WARM drives harder and leans (even harmonics), with a DC blocker after it.
    @inline(__always) private static func tanhish(_ x: Float) -> Float {
        // Cubic soft clip: x − x³ / 6.75, flat (±1) from ±1.5. No division.
        let c = min(max(x, -1.5), 1.5)
        return c - c * c * c * 0.148_148_15
    }

    /// One sample of colour: SUBTLE = soft clip of the band's contribution; WARM = driven harder,
    /// with an even (asymmetric) term and a DC blocker after it (one pole, about 7 Hz at 48 kHz).
    @inline(__always) private static func colorStep(_ x: Float, _ y: Float, _ warm: Bool, _ dIn: inout Float, _ dOut: inout Float) -> Float {
        let d = y - x
        if !warm { return x + tanhish(d * 1.2) * (1 / 1.2) }
        let u = tanhish(d * 2)
        let w = (u + 0.2 * u * u) * 0.5
        let o = w - dIn + 0.999 * dOut
        dIn = w; dOut = o
        return x + o
    }

    @inline(__always) private static func colorStep2(_ x: SIMD2<Float>, _ y: SIMD2<Float>, _ warm: Bool,
                                                     _ dIn: inout SIMD2<Float>, _ dOut: inout SIMD2<Float>) -> SIMD2<Float> {
        let d = y - x
        if !warm {
            let c = (d * 1.2).clamped(lowerBound: SIMD2(repeating: -1.5), upperBound: SIMD2(repeating: 1.5))
            return x + (c - c * c * c * 0.148_148_15) * (1 / 1.2)
        }
        let c = (d * 2).clamped(lowerBound: SIMD2(repeating: -1.5), upperBound: SIMD2(repeating: 1.5))
        let u = c - c * c * c * 0.148_148_15
        let w = (u + 0.2 * u * u) * 0.5
        let o = w - dIn + 0.999 * dOut
        dIn = w; dOut = o
        return x + o
    }

    /// CHARACTER after a band ran on `n` samples: `colorL` / `colorR` hold its input.
    private func applyColor(_ b: Int, _ placement: PrismPlacement, _ L: UnsafeMutablePointer<Float>, _ R: UnsafeMutablePointer<Float>, _ n: Int,
                            warm: Bool) {
        let i0 = b * 2
        let xl = colorL, xr = colorR
        switch placement {
        case .stereo:
            var dIn = SIMD2<Float>(dcIn[i0], dcIn[i0 + 1]), dOut = SIMD2<Float>(dcOut[i0], dcOut[i0 + 1])
            for i in 0..<n {
                let o = Self.colorStep2(SIMD2(xl[i], xr[i]), SIMD2(L[i], R[i]), warm, &dIn, &dOut)
                L[i] = o.x; R[i] = o.y
            }
            dcIn[i0] = dIn.x; dcIn[i0 + 1] = dIn.y; dcOut[i0] = dOut.x; dcOut[i0 + 1] = dOut.y
        case .left, .right:
            let ch = placement == .left ? 0 : 1
            let y = placement == .left ? L : R, x = placement == .left ? xl : xr
            var dIn = dcIn[i0 + ch], dOut = dcOut[i0 + ch]
            for i in 0..<n { y[i] = Self.colorStep(x[i], y[i], warm, &dIn, &dOut) }
            dcIn[i0 + ch] = dIn; dcOut[i0 + ch] = dOut
        case .mid, .side:
            let mid = placement == .mid
            var dIn = dcIn[i0], dOut = dcOut[i0]
            for i in 0..<n {
                let mm = 0.5 * (xl[i] + xr[i]), ss = 0.5 * (xl[i] - xr[i])
                if mid {
                    let y = Self.colorStep(mm, 0.5 * (L[i] + R[i]), warm, &dIn, &dOut)
                    L[i] = y + ss; R[i] = y - ss
                } else {
                    let y = Self.colorStep(ss, 0.5 * (L[i] - R[i]), warm, &dIn, &dOut)
                    L[i] = mm + y; R[i] = mm - y
                }
            }
            dcIn[i0] = dIn; dcOut[i0] = dOut
        }
    }

    /// Runs band `b`'s sections over `n` samples on its placement, in one native call
    /// (Native/Filters.cpp, bit-identical to `PrismSection.run` / `run2` section by section;
    /// stereo bands run both channels together). `work` holds the mid or side.
    @inline(__always) private func runChain(_ b: Int, _ placement: PrismPlacement, _ L: UnsafeMutablePointer<Float>,
                                            _ R: UnsafeMutablePointer<Float>, _ n: Int) {
        let m = PrismEQMath.maxSections
        let secs = sections + b * m
        let count = sectionCount[b]
        let laneA = lanes + b * m * 2       // first channel (L, M or S)
        let laneB = laneA + m               // second channel (R)
        switch placement {
        case .stereo: daw_svf_cascade2(secs, count, L, R, n, laneA, laneB)
        case .left: daw_svf_cascade(secs, count, L, n, laneA)
        case .right: daw_svf_cascade(secs, count, R, n, laneB)
        case .mid, .side:
            let mid = placement == .mid
            for i in 0..<n { work[i] = mid ? 0.5 * (L[i] + R[i]) : 0.5 * (L[i] - R[i]) }
            daw_svf_cascade(secs, count, work, n, laneA)
            for i in 0..<n {
                let mm = 0.5 * (L[i] + R[i]), ss = 0.5 * (L[i] - R[i])
                let y = work[i]
                if mid { L[i] = y + ss; R[i] = y - ss } else { L[i] = mm + y; R[i] = mm - y }
            }
        }
    }

    @inline(__always) private func runBand(_ b: Int, _ t: PrismBand, _ L: UnsafeMutablePointer<Float>, _ R: UnsafeMutablePointer<Float>,
                                           _ kl: UnsafePointer<Float>?, _ kr: UnsafePointer<Float>?, _ n: Int) {
        let dyn = t.wholeBandDynamic && t.enabled
        if dyn {
            // The detector hears the band's input (or the key) before the band works on it.
            if t.externalKey { runDetector(b, t, L, R, kl, kr, n, delayed: false) }
            else { runDetector(b, t, L, R, nil, nil, n, delayed: false) }
        }
        let character = globals.character
        let colored = character > 0 && t.shape.hasGain
        if colored {
            colorL.update(from: L, count: n)
            colorR.update(from: R, count: n)
        }
        runChain(b, t.placement, L, R, n)
        if colored { applyColor(b, t.placement, L, R, n, warm: character == 2) }
        if !dyn && dynamicGain[b] != 0 && !t.spectralDynamic {
            dynamicGain[b] = 0; detectGain[b] = 0
        }
    }

    /// Audition: only the soloed band's frequency range is heard.
    private func runSolo(_ b: Int, _ L: UnsafeMutablePointer<Float>, _ R: UnsafeMutablePointer<Float>, _ n: Int) {
        let t = running[b]
        if soloActive != b {
            soloActive = b
            soloL = PrismSection.Lane(); soloR = PrismSection.Lane(); solo2L = PrismSection.Lane(); solo2R = PrismSection.Lane()
        }
        if t.dynamic && t.triggerFree {
            // Listening to a FREE band plays what its detector hears: the low and high cuts.
            let r = 2.0.squareRoot(), top = sampleRate * 0.45
            solo = .second(g: PrismEQMath.prewarp(min(t.triggerLow, top), sampleRate), k: r, m0: 1, m1: -r, m2: -1)
            solo2 = .second(g: PrismEQMath.prewarp(min(t.triggerHigh, top), sampleRate), k: r, m0: 0, m1: 0, m2: 1)
            for i in 0..<n {
                L[i] = solo2.tick(solo.tick(L[i], &soloL), &solo2L)
                R[i] = solo2.tick(solo.tick(R[i], &soloR), &solo2R)
            }
            return
        }
        let f = exp2(curLogF[b])
        let q: Double
        switch t.shape {
        case .bell, .notch, .bandPass, .allPass: q = max(exp2(curLogQ[b]), 0.3)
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
