// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - DOWNSHIFT: the stock half-time effect (DSP)
//
// LOOP ALL (the default) slows ALL the audio, nothing left out: GEAR 2× plays everything that
// comes in at half speed (twice as long, an octave down), 1.5× at 2/3 speed (a fifth down), 4×
// at quarter speed (two octaves down), one unbroken playback that falls further behind as it
// goes, like a tape running slow. It starts over (from what comes in at that moment) when the
// song starts or stops playing or jumps to another place, and, while the song is stopped,
// whenever everything still waiting to play is silence (so it never holds on to silence).
//
// The other LOOP lengths cut the audio into loops on the song's grid (1/16 to 8 bars). Each
// loop plays back the start of what came in during that loop, slower: 2× plays the first half
// of the loop at half speed, 1.5× the first two thirds, 4× the first quarter. Short loops keep
// the song's tempo and work like a pitch shifter, long ones slow the groove and stay on the grid.
//
// Where two loops meet, SMOOTH crossfades them (ms), the way its mode says:
//   PERC    the new loop starts at once (the drum hit's attack stays), the old one dies away.
//   SUSTAIN equal-power crossfade, no clicks or pops.
//   SWELL   the new loop swells in slowly over the old one.
//   FX      the old loop slows to a stop like tape while the new one comes in.
// BAND (two crossovers, Linkwitz-Riley 24 dB/oct) restricts the effect to the range between
// them; outside it the audio passes as it was. BAND SOLO plays only the slowed band.
// MIX blends the original with the effect. POWER turns the effect on and off through FADE IN /
// FADE OUT (FAST = 10 ms, up to 16 bars), so automating POWER makes beat drops.
//
// Nothing here allocates or waits on the audio thread: the face's patch arrives through
// `DownshiftMailbox` (tryLock), automation through `setParameter`.

/// The face's settings (also the state saved with the project). Ranges enforced by `sanitize`.
struct DownshiftPatch: Codable, Equatable {
    var power = true
    /// Index into `DownshiftMath.gears` (1.5×, 2×, 4×).
    var gear = 1
    /// Index into `DownshiftMath.loops` (ALL: the whole signal slowed, no loops).
    var loop = DownshiftMath.allAudio
    var smoothMs: Double = 10
    var smoothMode: DownshiftSmoothMode = .sustain
    /// Band edges in Hz. At their ends (20 Hz / 20 kHz) the edge is OFF.
    var bandLow: Double = DownshiftMath.bandMin
    var bandHigh: Double = DownshiftMath.bandMax
    var bandSolo = false
    /// 0…100 %.
    var mix: Double = 100
    /// Indices into `DownshiftMath.fades`.
    var fadeIn = 0
    var fadeOut = 0

    init() {}

    mutating func sanitize() {
        gear = min(max(gear, 0), DownshiftMath.gears.count - 1)
        loop = min(max(loop, 0), DownshiftMath.loops.count - 1)
        smoothMs = smoothMs.isFinite ? min(max(smoothMs, DownshiftMath.smoothMin), DownshiftMath.smoothMax) : 10
        bandLow = bandLow.isFinite ? min(max(bandLow, DownshiftMath.bandMin), DownshiftMath.bandMax) : DownshiftMath.bandMin
        bandHigh = bandHigh.isFinite ? min(max(bandHigh, DownshiftMath.bandMin), DownshiftMath.bandMax) : DownshiftMath.bandMax
        // The two edges never cross: a third of an octave apart at the least.
        if bandHigh < bandLow * DownshiftMath.bandGap {
            if bandLow * DownshiftMath.bandGap <= DownshiftMath.bandMax { bandHigh = bandLow * DownshiftMath.bandGap }
            else { bandLow = bandHigh / DownshiftMath.bandGap }
        }
        mix = mix.isFinite ? min(max(mix, 0), 100) : 100
        fadeIn = min(max(fadeIn, 0), DownshiftMath.fades.count - 1)
        fadeOut = min(max(fadeOut, 0), DownshiftMath.fades.count - 1)
    }

    private enum CodingKeys: String, CodingKey {
        case power, gear, loop, smoothMs, smoothMode, bandLow, bandHigh, bandSolo, mix, fadeIn, fadeOut
    }

    /// Every field optional, so a state saved by an older build still opens.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = DownshiftPatch()
        power = try c.decodeIfPresent(Bool.self, forKey: .power) ?? d.power
        gear = try c.decodeIfPresent(Int.self, forKey: .gear) ?? d.gear
        loop = try c.decodeIfPresent(Int.self, forKey: .loop) ?? d.loop
        smoothMs = try c.decodeIfPresent(Double.self, forKey: .smoothMs) ?? d.smoothMs
        smoothMode = try c.decodeIfPresent(DownshiftSmoothMode.self, forKey: .smoothMode) ?? d.smoothMode
        bandLow = try c.decodeIfPresent(Double.self, forKey: .bandLow) ?? d.bandLow
        bandHigh = try c.decodeIfPresent(Double.self, forKey: .bandHigh) ?? d.bandHigh
        bandSolo = try c.decodeIfPresent(Bool.self, forKey: .bandSolo) ?? d.bandSolo
        mix = try c.decodeIfPresent(Double.self, forKey: .mix) ?? d.mix
        fadeIn = try c.decodeIfPresent(Int.self, forKey: .fadeIn) ?? d.fadeIn
        fadeOut = try c.decodeIfPresent(Int.self, forKey: .fadeOut) ?? d.fadeOut
        sanitize()
    }
}

extension DownshiftPatch {
    /// One encoding everywhere, so the project's copy and the instance's compare equal.
    func encoded() -> Data? {
        let e = JSONEncoder()
        e.outputFormatting = .sortedKeys
        return try? e.encode(self)
    }

    /// The saved state, or a fresh patch when there is none.
    static func decoded(_ data: Data?) -> DownshiftPatch {
        guard let data, let p = try? JSONDecoder().decode(DownshiftPatch.self, from: data) else { return DownshiftPatch() }
        return p
    }
}

enum DownshiftSmoothMode: Int, Codable, CaseIterable {
    case percussive = 0, sustain, swell, fx
    var label: String { ["PERC", "SUSTAIN", "SWELL", "FX"][rawValue] }
}

/// The numbers the DSP, the face and the self-tests share.
enum DownshiftMath {
    /// GEAR: name and playback speed.
    static let gears: [(name: String, rate: Double)] = [("1.5×", 2.0 / 3), ("2×", 0.5), ("4×", 0.25)]
    /// LOOP: name, length in beats (quarter notes), and whether it is counted in bars. ALL (last,
    /// so saved loop numbers keep their meaning) never loops: its length is infinite.
    static let loops: [(name: String, beats: Double, bars: Bool)] = [
        ("1/16", 0.25, false), ("1/8T", 1.0 / 3, false), ("1/8", 0.5, false), ("1/4", 1, false), ("1/2", 2, false),
        ("1 BAR", 1, true), ("2 BARS", 2, true), ("4 BARS", 4, true), ("8 BARS", 8, true), ("ALL", .infinity, false)
    ]
    /// LOOP ALL: every bit of the audio slowed, one unbroken playback.
    static let allAudio = 9
    /// The longest real loop (8 BARS).
    static let longestLoop = 8
    static func isAll(_ loop: Int) -> Bool { loop == allAudio }
    /// LOOP ALL: how far ahead of the slowed playback the history must reach before it grows,
    /// and the extra room it grows by (seconds).
    static let allMarginSeconds = 10.0, allGrowSeconds = 30.0
    /// LOOP ALL, song stopped: below this the input counts as silence (-80 dB).
    static let silence: Float = 1e-4
    /// FADE IN / FADE OUT: name, length in beats or bars (FAST = `fastSeconds`).
    static let fades: [(name: String, beats: Double, bars: Bool)] = [
        ("FAST", 0, false), ("1/16", 0.25, false), ("1/8", 0.5, false), ("1/4", 1, false), ("1/2", 2, false),
        ("1 BAR", 1, true), ("2 BARS", 2, true), ("4 BARS", 4, true), ("8 BARS", 8, true), ("16 BARS", 16, true)
    ]
    static let fastSeconds = 0.010
    static let smoothMin = 0.0, smoothMax = 500.0
    static let bandMin = 20.0, bandMax = 20_000.0
    static let bandGap = pow(2.0, 1.0 / 3)
    /// The history (frames) the longest real loop can read back at this tempo: 8 bars in this
    /// time signature, the oldest read being a whole loop back (4× with an FX tail running a
    /// quarter loop past the boundary), plus a second. Sized for a tempo a quarter slower
    /// than now, so a tempo drop is covered before the history grows to match it.
    static func historyFrames(tempo: Double, beatsPerBar: Double, sampleRate: Double) -> Int {
        let longest = loopBeats(longestLoop, beatsPerBar: beatsPerBar) * 60 / max(tempo * 0.75, 15) * sampleRate
        return Int(longest * 1.05 + sampleRate)
    }

    static func loopBeats(_ index: Int, beatsPerBar: Double) -> Double {
        let l = loops[min(max(index, 0), loops.count - 1)]
        return l.bars ? l.beats * max(beatsPerBar, 1) : l.beats
    }

    static func fadeSeconds(_ index: Int, tempo: Double, beatsPerBar: Double) -> Double {
        let f = fades[min(max(index, 0), fades.count - 1)]
        guard f.beats > 0 else { return fastSeconds }
        let beats = f.bars ? f.beats * max(beatsPerBar, 1) : f.beats
        return beats * 60 / max(tempo, 20)
    }

    static func rate(_ gear: Int) -> Double { gears[min(max(gear, 0), gears.count - 1)].rate }

    /// The crossfade lengths (samples) a loop change uses: how long the new loop takes to come
    /// in and the old one to go. Never longer than a quarter of the loop (half for SWELL's
    /// way in), never shorter than a click-free 32 samples (16 for PERC's attack).
    static func crossfade(mode: DownshiftSmoothMode, smoothMs: Double, sampleRate: Double, loopFrames: Double) -> (fadeIn: Int, fadeOut: Int) {
        let f = max(32, min(smoothMs * 0.001 * sampleRate, loopFrames / 4))
        switch mode {
        case .percussive: return (16, Int(f))
        case .sustain: return (Int(f), Int(f))
        case .swell: return (Int(max(32, min(2 * f, loopFrames / 2))), Int(f))
        case .fx: return (Int(max(16, f / 4)), Int(f))
        }
    }

    /// A loop's gain while it comes in (x = 0…1 of the way).
    @inline(__always) static func inGain(_ mode: DownshiftSmoothMode, _ x: Double) -> Double {
        let t = min(max(x, 0), 1)
        switch mode {
        case .percussive: return t
        case .sustain, .fx: return sin(t * .pi / 2)
        case .swell: return t * t
        }
    }

    /// A loop's gain while it goes (x = 0…1 of the way).
    @inline(__always) static func outGain(_ mode: DownshiftSmoothMode, _ x: Double) -> Double {
        let t = min(max(x, 0), 1)
        switch mode {
        case .percussive: return (1 - t) * (1 - t)
        case .sustain, .swell: return cos(t * .pi / 2)
        case .fx: return 1 - t
        }
    }

    static func hz(_ f: Double) -> String {
        f >= 1000 ? String(format: "%.1f kHz", f / 1000) : String(format: "%.0f Hz", f)
    }
    static func lowText(_ f: Double) -> String { f <= bandMin * 1.001 ? "OFF" : hz(f) }
    static func highText(_ f: Double) -> String { f >= bandMax * 0.999 ? "OFF" : hz(f) }
    static func smoothText(_ ms: Double) -> String {
        ms < 10 ? String(format: "%.1f ms", ms) : String(format: "%.0f ms", ms)
    }
}

// MARK: - The parameter map (automation)

enum DownshiftParam {
    static let power = ParameterID("downshift.power")
    static let gear = ParameterID("downshift.gear")
    static let loop = ParameterID("downshift.loop")
    static let smooth = ParameterID("downshift.smooth")
    static let smoothMode = ParameterID("downshift.smoothmode")
    static let bandLow = ParameterID("downshift.bandlow")
    static let bandHigh = ParameterID("downshift.bandhigh")
    static let bandSolo = ParameterID("downshift.bandsolo")
    static let mix = ParameterID("downshift.mix")
    static let fadeIn = ParameterID("downshift.fadein")
    static let fadeOut = ParameterID("downshift.fadeout")
    /// In index order (the DSP's automation slots).
    static let all: [ParameterID] = [power, gear, loop, smooth, smoothMode, bandLow, bandHigh, bandSolo, mix, fadeIn, fadeOut]
    static let count = 11

    /// The parameter's slot, or nil. String compare only: never allocates.
    static func index(of id: ParameterID) -> Int? {
        for i in 0..<count where all[i] == id { return i }
        return nil
    }

    static let specs: [ParameterSpec] = [
        .toggle(power, label: "POWER", defaultOn: true),
        .steps(gear, label: "GEAR", names: DownshiftMath.gears.map(\.name), defaultIndex: 1),
        .steps(loop, label: "LOOP", names: DownshiftMath.loops.map(\.name), defaultIndex: DownshiftMath.allAudio),
        ParameterSpec(id: smooth, label: "SMOOTH", minimum: DownshiftMath.smoothMin, maximum: DownshiftMath.smoothMax,
                      defaultValue: 10, unit: .milliseconds),
        .steps(smoothMode, label: "SMOOTH MODE", names: DownshiftSmoothMode.allCases.map(\.label), defaultIndex: 1),
        ParameterSpec(id: bandLow, label: "BAND LOW", minimum: DownshiftMath.bandMin, maximum: DownshiftMath.bandMax,
                      defaultValue: DownshiftMath.bandMin, unit: .hertz, taper: .logarithmic),
        ParameterSpec(id: bandHigh, label: "BAND HIGH", minimum: DownshiftMath.bandMin, maximum: DownshiftMath.bandMax,
                      defaultValue: DownshiftMath.bandMax, unit: .hertz, taper: .logarithmic),
        .toggle(bandSolo, label: "BAND SOLO"),
        ParameterSpec(id: mix, label: "MIX", minimum: 0, maximum: 100, defaultValue: 100, unit: .percent),
        .steps(fadeIn, label: "FADE IN", names: DownshiftMath.fades.map(\.name), defaultIndex: 0),
        .steps(fadeOut, label: "FADE OUT", names: DownshiftMath.fades.map(\.name), defaultIndex: 0)
    ]

    static func spec(_ id: ParameterID) -> ParameterSpec? { index(of: id).map { specs[$0] } }

    /// What the patch itself says (an empty lane's flat line).
    static func value(_ index: Int, in p: DownshiftPatch) -> Double {
        switch index {
        case 0: return p.power ? 1 : 0
        case 1: return Double(p.gear)
        case 2: return Double(p.loop)
        case 3: return p.smoothMs
        case 4: return Double(p.smoothMode.rawValue)
        case 5: return p.bandLow
        case 6: return p.bandHigh
        case 7: return p.bandSolo ? 1 : 0
        case 8: return p.mix
        case 9: return Double(p.fadeIn)
        case 10: return Double(p.fadeOut)
        default: return 0
        }
    }

    /// The patch with automated values laid over it (NaN = not automated).
    static func applying(pointer values: UnsafePointer<Double>, to patch: DownshiftPatch) -> DownshiftPatch {
        var p = patch
        func v(_ i: Int) -> Double? { values[i].isNaN ? nil : values[i] }
        if let x = v(0) { p.power = x >= 0.5 }
        if let x = v(1) { p.gear = Int(x.rounded()) }
        if let x = v(2) { p.loop = Int(x.rounded()) }
        if let x = v(3) { p.smoothMs = x }
        if let x = v(4) { p.smoothMode = DownshiftSmoothMode(rawValue: Int(x.rounded())) ?? p.smoothMode }
        if let x = v(5) { p.bandLow = x }
        if let x = v(6) { p.bandHigh = x }
        if let x = v(7) { p.bandSolo = x >= 0.5 }
        if let x = v(8) { p.mix = x }
        if let x = v(9) { p.fadeIn = Int(x.rounded()) }
        if let x = v(10) { p.fadeOut = Int(x.rounded()) }
        p.sanitize()
        return p
    }

    static func applying(_ values: [Double], to patch: DownshiftPatch) -> DownshiftPatch {
        guard values.count == count else { return patch }
        return values.withUnsafeBufferPointer { applying(pointer: $0.baseAddress!, to: patch) }
    }

    /// The automatable parameters that differ between two patches (latch writing).
    static func changes(from a: DownshiftPatch, to b: DownshiftPatch) -> [(ParameterID, Double)] {
        (0..<count).compactMap { i in
            let x = value(i, in: a), y = value(i, in: b)
            return x == y ? nil : (all[i], y)
        }
    }
}

// MARK: - Mailbox (face → DSP) and live view (DSP → face)

/// What the face draws from the audio: where the loop is, how far the effect is faded in,
/// what automation is doing, and a picture of the loop (input and slowed output).
struct DownshiftLiveView {
    static let bins = 96
    var loopPhase: Float = 0
    var amount: Float = 0
    var automated: [Double] = Array(repeating: .nan, count: DownshiftParam.count)
    var input: [Float] = Array(repeating: 0, count: bins)
    var output: [Float] = Array(repeating: 0, count: bins)
}

final class DownshiftMailbox {
    private let lock = RealtimeLock()
    private var patch = DownshiftPatch()
    private var version: UInt64 = 1
    private let automated: UnsafeMutablePointer<Bool>
    // Written by the audio thread.
    private let autoValues: UnsafeMutablePointer<Double>
    private let inputBins: UnsafeMutablePointer<Float>
    private let outputBins: UnsafeMutablePointer<Float>
    private var loopPhase: Float = 0
    private var amount: Float = 0

    init() {
        automated = .allocate(capacity: DownshiftParam.count); automated.initialize(repeating: false, count: DownshiftParam.count)
        autoValues = .allocate(capacity: DownshiftParam.count); autoValues.initialize(repeating: .nan, count: DownshiftParam.count)
        inputBins = .allocate(capacity: DownshiftLiveView.bins); inputBins.initialize(repeating: 0, count: DownshiftLiveView.bins)
        outputBins = .allocate(capacity: DownshiftLiveView.bins); outputBins.initialize(repeating: 0, count: DownshiftLiveView.bins)
    }

    deinit {
        automated.deallocate(); autoValues.deallocate(); inputBins.deallocate(); outputBins.deallocate()
    }

    /// Main thread.
    func publish(_ p: DownshiftPatch) {
        lock.withLock { patch = p; version &+= 1 }
    }

    /// Main thread: the parameters that have automation lanes on this slot's track.
    func setAutomated(_ ids: Set<ParameterID>) {
        lock.withLock {
            var changed = false
            for i in 0..<DownshiftParam.count {
                let on = ids.contains(DownshiftParam.all[i])
                if automated[i] != on { automated[i] = on; changed = true }
            }
            if changed { version &+= 1 }
        }
    }

    /// Main thread: the settings as last published, and their version (prepare starts from them).
    func current() -> (DownshiftPatch, UInt64) {
        lock.withLock { (patch, version) }
    }

    /// Main thread: the latest live view.
    func read() -> DownshiftLiveView {
        lock.withLock {
            var v = DownshiftLiveView()
            v.loopPhase = loopPhase
            v.amount = amount
            v.automated = Array(UnsafeBufferPointer(start: autoValues, count: DownshiftParam.count))
            v.input = Array(UnsafeBufferPointer(start: inputBins, count: DownshiftLiveView.bins))
            v.output = Array(UnsafeBufferPointer(start: outputBins, count: DownshiftLiveView.bins))
            return v
        }
    }

    /// Audio thread. New settings when there are any; writes the live view. Never waits.
    @inline(__always) func exchange(seen: inout UInt64, patch out: inout DownshiftPatch, mask: UnsafeMutablePointer<Bool>,
                                    values: UnsafePointer<Double>, input: UnsafePointer<Float>, output: UnsafePointer<Float>,
                                    phase: Float, amount a: Float) -> Bool {
        guard lock.tryLock() else { return false }
        var changed = false
        if version != seen {
            out = patch
            mask.update(from: automated, count: DownshiftParam.count)
            seen = version
            changed = true
        }
        autoValues.update(from: values, count: DownshiftParam.count)
        inputBins.update(from: input, count: DownshiftLiveView.bins)
        outputBins.update(from: output, count: DownshiftLiveView.bins)
        loopPhase = phase
        amount = a
        lock.unlock()
        return changed
    }
}

// MARK: - Crossover filters

/// One biquad section (transposed direct form II), its coefficients shared by both channels.
struct DownshiftBiquad {
    var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0

    /// Butterworth (Q 0.7071) low- or high-pass; two in a row make a Linkwitz-Riley 24 dB/oct.
    static func butterworth(lowPass: Bool, frequency: Double, sampleRate: Double) -> DownshiftBiquad {
        let f = min(max(frequency, 1), sampleRate * 0.49)
        let w = 2 * Double.pi * f / sampleRate
        let cw = cos(w), alpha = sin(w) / (2 * 0.70710678118654752)
        let a0 = 1 + alpha
        var q = DownshiftBiquad()
        if lowPass {
            q.b0 = (1 - cw) / 2 / a0; q.b1 = (1 - cw) / a0; q.b2 = q.b0
        } else {
            q.b0 = (1 + cw) / 2 / a0; q.b1 = -(1 + cw) / a0; q.b2 = q.b0
        }
        q.a1 = -2 * cw / a0
        q.a2 = (1 - alpha) / a0
        return q
    }

    @inline(__always) func run(_ x: Float, _ z1: inout Double, _ z2: inout Double) -> Float {
        let xd = Double(x)
        let y = b0 * xd + z1
        z1 = b1 * xd - a1 * y + z2
        z2 = b2 * xd - a2 * y
        return Float(y)
    }
}

/// The band split for one channel: low | band | high, Linkwitz-Riley, with the low band passed
/// through the upper crossover's all-pass so the three always add back to a flat response.
struct DownshiftSplitter {
    /// Filter memories: 8 sections × (z1, z2).
    private var z = [Double](repeating: 0, count: 16)

    mutating func reset() { for i in z.indices { z[i] = 0 } }

    /// Returns (low, band, high).
    @inline(__always) mutating func split(_ x: Float, lowLP: DownshiftBiquad, lowHP: DownshiftBiquad,
                                          highLP: DownshiftBiquad, highHP: DownshiftBiquad) -> (Float, Float, Float) {
        // z is fixed-size and never reallocates; withUnsafeMutableBufferPointer keeps it off the heap path.
        z.withUnsafeMutableBufferPointer { m -> (Float, Float, Float) in
            var low = lowLP.run(x, &m[0], &m[1]); low = lowLP.run(low, &m[2], &m[3])
            var rest = lowHP.run(x, &m[4], &m[5]); rest = lowHP.run(rest, &m[6], &m[7])
            var band = highLP.run(rest, &m[8], &m[9]); band = highLP.run(band, &m[10], &m[11])
            var high = highHP.run(rest, &m[12], &m[13]); high = highHP.run(high, &m[14], &m[15])
            return (low, band, high)
        }
    }
}

/// The all-pass that keeps the low band in phase with the other two (LP4 + HP4 at the upper edge).
struct DownshiftAllpass {
    private var z = [Double](repeating: 0, count: 8)
    mutating func reset() { for i in z.indices { z[i] = 0 } }
    @inline(__always) mutating func run(_ x: Float, lp: DownshiftBiquad, hp: DownshiftBiquad) -> Float {
        z.withUnsafeMutableBufferPointer { m -> Float in
            var a = lp.run(x, &m[0], &m[1]); a = lp.run(a, &m[2], &m[3])
            var b = hp.run(x, &m[4], &m[5]); b = hp.run(b, &m[6], &m[7])
            return a + b
        }
    }
}

// MARK: - The processor

final class DownshiftProcessor: AudioProcessor {
    /// The open face's live input (UI/PluginWebFace.swift); nil where no face can open.
    let faceTap: FaceInputTap?
    var transportClock = ModuleClock.host
    static let stockTypeID = "danger.downshift"
    let typeID = DownshiftProcessor.stockTypeID
    let latencySamples = 0
    let mailbox = DownshiftMailbox()
    /// Never sleeps: it plays back held history at half speed, so it can be silent for a long
    /// stretch and then sound again with no new input.
    var sleepsWhenSilent: Bool { false }

    /// One playback of a loop: where it started in the history, how far it has read.
    private struct Voice {
        var active = false
        var start: Int64 = 0
        var phase: Double = 0
        var rate: Double = 0.5
        var startRate: Double = 0.5
        /// Samples since this voice started coming in / started going.
        var t = 0
        var fadeIn = 32
        var fadeOut = 32
        var going = false
        var mode: DownshiftSmoothMode = .sustain
    }

    private var sampleRate = 48_000.0
    private var seen: UInt64 = 0
    private var mailPatch = DownshiftPatch()
    /// The patch as the audio runs it (automation laid over).
    private var patch = DownshiftPatch()
    private let automatedMask: UnsafeMutablePointer<Bool>
    private let autoValues: UnsafeMutablePointer<Double>
    private var automationMoved = false

    // History of the band being slowed.
    private var histL: UnsafeMutablePointer<Float>
    private var histR: UnsafeMutablePointer<Float>
    private var capacity: Int
    private var written: Int64 = 0
    /// How many loops had to restart early because the history was too short (never, once
    /// the history has grown for the tempo; the self-test checks it).
    private(set) var earlyRestarts = 0
    /// How far (frames) the playing loop's read is behind the newest sample; the main thread
    /// reads it to grow the history while LOOP ALL falls further behind.
    private(set) var lagFrames: Int64 = 0
    /// The newest sample of the band that was not silence (LOOP ALL's catch-up while stopped).
    private var lastLoud: Int64 = -1
    /// The song was playing in the last block (LOOP ALL starts over on Play, Stop and jumps).
    private var wasPlaying = false
    /// The live view wraps (LOOP ALL shows the last bar going by).
    private var viewWraps = false

    // Growing the history without the audio thread allocating: the main thread makes the bigger
    // buffer and copies what it can; the audio thread copies the last few blocks and swaps.
    private let swapLock = RealtimeLock()
    private var pendingL: UnsafeMutablePointer<Float>?
    private var pendingR: UnsafeMutablePointer<Float>?
    private var pendingCapacity = 0
    private var pendingFrom: Int64 = 0
    private var retiredL: UnsafeMutablePointer<Float>?
    private var retiredR: UnsafeMutablePointer<Float>?
    /// The main thread's view of the history (the buffer it last handed over).
    private var mainL: UnsafeMutablePointer<Float>
    private var mainR: UnsafeMutablePointer<Float>
    private var mainCapacity: Int

    private var current = Voice()
    private var tail = Voice()
    private var segment: Int64 = .min
    private var segmentBeats: Double = 0
    private var freeBeat: Double = 0
    private var segmentFrames: Double = 1
    private var segmentT = 0

    // Band split.
    private var splitL = DownshiftSplitter(), splitR = DownshiftSplitter()
    private var apL = DownshiftAllpass(), apR = DownshiftAllpass()
    private var lowLP = DownshiftBiquad(), lowHP = DownshiftBiquad(), highLP = DownshiftBiquad(), highHP = DownshiftBiquad()
    private var curLow = log2(DownshiftMath.bandMin), curHigh = log2(DownshiftMath.bandMax)
    private var designedLow = -1.0, designedHigh = -1.0

    private var mix = SmoothedValue(1)
    private var solo = SmoothedValue(0)
    /// How far the effect is faded in (0 = off, the input passes untouched).
    private(set) var amount: Double = 1
    private var idle = false

    // Live view.
    private let inBins: UnsafeMutablePointer<Float>
    private let outBins: UnsafeMutablePointer<Float>
    private var lastBin = -1
    private var peakL: Float = 0, peakR: Float = 0

    init(faceTap: FaceInputTap? = nil) {
        self.faceTap = faceTap
        automatedMask = .allocate(capacity: DownshiftParam.count); automatedMask.initialize(repeating: false, count: DownshiftParam.count)
        autoValues = .allocate(capacity: DownshiftParam.count); autoValues.initialize(repeating: .nan, count: DownshiftParam.count)
        inBins = .allocate(capacity: DownshiftLiveView.bins); inBins.initialize(repeating: 0, count: DownshiftLiveView.bins)
        outBins = .allocate(capacity: DownshiftLiveView.bins); outBins.initialize(repeating: 0, count: DownshiftLiveView.bins)
        capacity = 16
        histL = .allocate(capacity: capacity); histL.initialize(repeating: 0, count: capacity)
        histR = .allocate(capacity: capacity); histR.initialize(repeating: 0, count: capacity)
        mainL = histL; mainR = histR; mainCapacity = capacity
        // Static tables are made on first use: make them here, never on the audio thread.
        _ = DownshiftParam.all.count + DownshiftParam.specs.count + DownshiftMath.gears.count
            + DownshiftMath.loops.count + DownshiftMath.fades.count
        _ = DownshiftMath.bandGap
    }

    deinit {
        automatedMask.deallocate(); autoValues.deallocate(); inBins.deallocate(); outBins.deallocate()
        histL.deallocate(); histR.deallocate()
        freeSpares()
    }

    /// Main thread: buffers handed over but not taken, and buffers the audio thread let go.
    private func freeSpares() {
        swapLock.withLock {
            pendingL?.deallocate(); pendingR?.deallocate(); pendingL = nil; pendingR = nil
            retiredL?.deallocate(); retiredR?.deallocate(); retiredL = nil; retiredR = nil
        }
    }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        self.sampleRate = sampleRate > 0 ? sampleRate : 48_000
        faceTap?.sampleRate = self.sampleRate
        freeSpares()
        let wanted = DownshiftMath.historyFrames(tempo: max(20, transportClock?.tempo ?? 120), beatsPerBar: transportClock?.beatsPerBar ?? 4,
                                                 sampleRate: self.sampleRate)
        if wanted != capacity {
            histL.deallocate(); histR.deallocate()
            capacity = wanted
            histL = .allocate(capacity: capacity); histL.initialize(repeating: 0, count: capacity)
            histR = .allocate(capacity: capacity); histR.initialize(repeating: 0, count: capacity)
        }
        mainL = histL; mainR = histR; mainCapacity = capacity
        mix.configure(smoothingSeconds: ControlGlide.seconds, sampleRate: self.sampleRate)
        solo.configure(smoothingSeconds: 0.01, sampleRate: self.sampleRate)
        designedLow = -1; designedHigh = -1
        // Start from the face's settings (a saved POWER off stays silent from the first block).
        let (p, v) = mailbox.current()
        mailPatch = p
        seen = v
        adopt()
        reset()
    }

    /// Main thread, a few times a second (and on demand): when the song's tempo or time
    /// signature now needs more history than there is, or LOOP ALL's playback has fallen
    /// behind to within `allMarginSeconds` of the oldest audio kept, makes a bigger one and
    /// hands it over. Never shrinks while the plug-in is loaded.
    func ensureHistory(tempo: Double, beatsPerBar: Double) {
        let busy: Bool = swapLock.withLock {
            retiredL?.deallocate(); retiredR?.deallocate(); retiredL = nil; retiredR = nil
            return pendingL != nil
        }
        var need = DownshiftMath.historyFrames(tempo: tempo, beatsPerBar: beatsPerBar, sampleRate: sampleRate)
        let lag = Double(lagFrames)
        if lag + DownshiftMath.allMarginSeconds * sampleRate > Double(mainCapacity) {
            need = max(need, Int(lag * 1.5 + DownshiftMath.allGrowSeconds * sampleRate))
        }
        guard !busy, need > mainCapacity else { return }
        let newL = UnsafeMutablePointer<Float>.allocate(capacity: need); newL.initialize(repeating: 0, count: need)
        let newR = UnsafeMutablePointer<Float>.allocate(capacity: need); newR.initialize(repeating: 0, count: need)
        // Copy what is there now. The audio thread keeps writing while this runs, over the
        // oldest audio only, so the oldest second is left out; it copies the rest itself.
        let snap = written
        let oldCap = Int64(mainCapacity), newCap = Int64(need)
        let from = max(0, snap - oldCap + Int64(sampleRate))
        Self.copyRing(mainL, oldCap, into: newL, newCap, from: from, to: snap)
        Self.copyRing(mainR, oldCap, into: newR, newCap, from: from, to: snap)
        swapLock.withLock {
            pendingL = newL; pendingR = newR; pendingCapacity = need; pendingFrom = snap
        }
        mainL = newL; mainR = newR; mainCapacity = need
    }

    /// Audio thread: takes a bigger history when one is waiting (copies only the blocks
    /// written since the main thread's copy). Never waits.
    @inline(__always) private func takeHistory() {
        guard swapLock.tryLock() else { return }
        if let nl = pendingL, let nr = pendingR {
            let newCap = Int64(pendingCapacity), oldCap = Int64(capacity)
            let from = max(pendingFrom, written - oldCap + 1, 0)
            Self.copyRing(histL, oldCap, into: nl, newCap, from: from, to: written)
            Self.copyRing(histR, oldCap, into: nr, newCap, from: from, to: written)
            retiredL = histL; retiredR = histR
            histL = nl; histR = nr
            capacity = pendingCapacity
            pendingL = nil; pendingR = nil
        }
        swapLock.unlock()
    }

    /// Copies the absolute frames `a..<b` from one history ring to another in whole runs (a
    /// long LOOP ALL history is copied quickly, not sample by sample).
    @inline(__always) private static func copyRing(_ src: UnsafeMutablePointer<Float>, _ srcCap: Int64,
                                                   into dst: UnsafeMutablePointer<Float>, _ dstCap: Int64, from a: Int64, to b: Int64) {
        var a = a
        while a < b {
            let s = a % srcCap, d = a % dstCap
            let run = min(b - a, srcCap - s, dstCap - d)
            (dst + Int(d)).update(from: src + Int(s), count: Int(run))
            a += run
        }
    }

    func reset() {
        histL.update(repeating: 0, count: capacity)
        histR.update(repeating: 0, count: capacity)
        written = 0
        lagFrames = 0
        lastLoud = -1
        wasPlaying = false
        current = Voice(); tail = Voice()
        segment = .min
        segmentT = 0
        splitL.reset(); splitR.reset(); apL.reset(); apR.reset()
        curLow = log2(patch.bandLow); curHigh = log2(patch.bandHigh)
        designFilters(force: true)
        mix.set(MixLaw.wet(patch.mix / 100)); mix.snap()
        solo.set(patch.bandSolo ? 1 : 0); solo.snap()
        amount = patch.power ? 1 : 0
        idle = !patch.power
        lastBin = -1
    }

    /// Audio thread: automation. The value rides over the face's setting until its lane goes.
    func setParameter(_ id: ParameterID, value: Double) {
        guard let i = DownshiftParam.index(of: id), value.isFinite else { return }
        autoValues[i] = DownshiftParam.specs[i].clamped(value)
        automationMoved = true
    }

    private func adopt() {
        for i in 0..<DownshiftParam.count where !automatedMask[i] { autoValues[i] = .nan }
        patch = DownshiftParam.applying(pointer: UnsafePointer(autoValues), to: mailPatch)
        mix.set(MixLaw.wet(patch.mix / 100))
        solo.set(patch.bandSolo ? 1 : 0)
    }

    /// The band edges glide (in octaves) and the crossovers are redesigned once a block when
    /// they moved. The ends of the range switch an edge off (far outside the audio).
    private func designFilters(force: Bool = false, frames: Int = 0) {
        let tl = log2(patch.bandLow), th = log2(patch.bandHigh)
        if force {
            curLow = tl; curHigh = th
        } else {
            let k = 1 - exp(-Double(frames) / (0.03 * sampleRate))
            curLow += (tl - curLow) * k
            curHigh += (th - curHigh) * k
            if abs(curLow - tl) < 1e-4 { curLow = tl }
            if abs(curHigh - th) < 1e-4 { curHigh = th }
        }
        guard force || curLow != designedLow || curHigh != designedHigh else { return }
        designedLow = curLow; designedHigh = curHigh
        let lowOff = curLow <= log2(DownshiftMath.bandMin) + 1e-3
        let highOff = curHigh >= log2(DownshiftMath.bandMax) - 1e-3
        let lf = lowOff ? 4.0 : pow(2, curLow)
        let hf = highOff ? sampleRate * 0.49 : pow(2, curHigh)
        lowLP = .butterworth(lowPass: true, frequency: lf, sampleRate: sampleRate)
        lowHP = .butterworth(lowPass: false, frequency: lf, sampleRate: sampleRate)
        highLP = .butterworth(lowPass: true, frequency: hf, sampleRate: sampleRate)
        highHP = .butterworth(lowPass: false, frequency: hf, sampleRate: sampleRate)
    }

    /// 4-point Hermite read from the history at an absolute (fractional) position.
    @inline(__always) private func read(_ h: UnsafeMutablePointer<Float>, _ pos: Double) -> Float {
        let newest = written - 1
        let oldest = max(0, written - Int64(capacity) + 1)
        let i = Int64(pos.rounded(.down))
        let f = Float(pos - Double(i))
        @inline(__always) func at(_ k: Int64) -> Float {
            let c = min(max(k, oldest), newest)
            return c < 0 ? 0 : h[Int(c % Int64(capacity))]
        }
        let xm1 = at(i - 1), x0 = at(i), x1 = at(i + 1), x2 = at(i + 2)
        let c1 = 0.5 * (x1 - xm1)
        let c2 = xm1 - 2.5 * x0 + 2 * x1 - 0.5 * x2
        let c3 = 0.5 * (x2 - xm1) + 1.5 * (x0 - x1)
        return ((c3 * f + c2) * f + c1) * f + x0
    }

    /// A new loop starts at the sample just written; the playing one becomes the tail.
    /// `viewFrames`: the live view's length (the loop, or a bar for LOOP ALL).
    private func startSegment(loopFrames: Double, viewFrames: Double) {
        let fades = DownshiftMath.crossfade(mode: patch.smoothMode, smoothMs: patch.smoothMs, sampleRate: sampleRate, loopFrames: loopFrames)
        if current.active {
            tail = current
            tail.going = true
            tail.t = 0
            tail.fadeOut = fades.fadeOut
            tail.mode = patch.smoothMode
            tail.startRate = tail.rate
        }
        var v = Voice()
        v.active = true
        v.start = written - 1
        v.phase = 0
        v.rate = DownshiftMath.rate(patch.gear)
        v.startRate = v.rate
        v.t = 0
        // The very first loop after silence or a reset comes in with the same short fade.
        v.fadeIn = current.active ? fades.fadeIn : 32
        v.mode = patch.smoothMode
        current = v
        segmentFrames = max(viewFrames, 1)
        viewWraps = !loopFrames.isFinite
        segmentT = 0
    }

    /// How far (frames) the playing loop's read is behind the newest sample.
    @inline(__always) private var currentLag: Int64 {
        current.active ? (written - 1 - current.start) - Int64(current.phase) : 0
    }

    /// Where the live view's playhead is (0…1): through the loop, or through the bar going by (LOOP ALL).
    private var viewPhase: Double {
        let t = viewWraps ? Double(segmentT).truncatingRemainder(dividingBy: segmentFrames) : Double(segmentT)
        return min(t / segmentFrames, 1)
    }

    @inline(__always) private func voiceGain(_ v: Voice) -> Double {
        if v.going { return DownshiftMath.outGain(v.mode, Double(v.t) / Double(max(v.fadeOut, 1))) }
        return v.t >= v.fadeIn ? 1 : DownshiftMath.inGain(v.mode, Double(v.t) / Double(max(v.fadeIn, 1)))
    }

    func process(_ block: StereoBlock) {
        guard block.frames > 0 else { return }
        faceTap?.writeInput(block)
        render(block)
        // The face draws what came out beside what went in.
        faceTap?.writeOutput(block)
    }

    private func render(_ block: StereoBlock) {
        let n = block.frames
        if mailbox.exchange(seen: &seen, patch: &mailPatch, mask: automatedMask, values: UnsafePointer(autoValues),
                            input: UnsafePointer(inBins), output: UnsafePointer(outBins),
                            phase: Float(viewPhase), amount: Float(amount)) || automationMoved {
            automationMoved = false
            adopt()
        }

        let host = transportClock
        let tempo = max(20, transportClock?.tempo ?? 120)
        let bpb = host?.beatsPerBar ?? 4
        let framesPerBeat = sampleRate * 60 / tempo
        let playing = host?.playing ?? false
        let beat0 = playing ? (host?.beat ?? 0) : freeBeat
        let loopBeats = DownshiftMath.loopBeats(patch.loop, beatsPerBar: bpb)
        let loopFrames = loopBeats * framesPerBeat

        // Power and its fades.
        let target: Double = patch.power ? 1 : 0
        let fadeSeconds = DownshiftMath.fadeSeconds(patch.power ? patch.fadeIn : patch.fadeOut, tempo: tempo, beatsPerBar: bpb)
        let step = 1 / max(fadeSeconds * sampleRate, 1)

        // Off and faded out: the input passes untouched and nothing runs.
        if target == 0 && amount <= 0 {
            amount = 0
            if !idle { idle = true; current.active = false; tail.active = false; segment = .min; lagFrames = 0 }
            wasPlaying = playing
            freeBeat = beat0 + Double(n) / framesPerBeat
            if freeBeat > 1e6 { freeBeat = 0 }
            peaks(block)
            return
        }
        if idle {
            // Waking up: the history and filters start fresh from here.
            idle = false
            splitL.reset(); splitR.reset(); apL.reset(); apR.reset()
            segment = .min
        }

        // LOOP ALL starts over (from what comes in now) when the song starts or stops playing
        // or jumps somewhere else; the loops follow the grid by themselves.
        let all = DownshiftMath.isAll(patch.loop)
        if all && (playing != wasPlaying || (playing && abs(beat0 - freeBeat) > 0.1)) { segment = .min }
        wasPlaying = playing
        let viewFrames = all ? max(bpb, 1) * framesPerBeat : loopFrames
        let catchUp = all && !playing

        takeHistory()
        designFilters(frames: n)
        let rate = DownshiftMath.rate(patch.gear)
        let limit = Int64(capacity - 8)

        for i in 0..<n {
            let xl = block.left[i], xr = block.right[i]
            let (ll, bl, hl) = splitL.split(xl, lowLP: lowLP, lowHP: lowHP, highLP: highLP, highHP: highHP)
            let (lr, br, hr) = splitR.split(xr, lowLP: lowLP, lowHP: lowHP, highLP: highLP, highHP: highHP)
            let lowL = apL.run(ll, lp: highLP, hp: highHP), lowR = apR.run(lr, lp: highLP, hp: highHP)

            // The band goes into the history.
            let w = Int(written % Int64(capacity))
            histL[w] = bl; histR[w] = br
            if abs(bl) > DownshiftMath.silence || abs(br) > DownshiftMath.silence { lastLoud = written }
            written += 1

            // The song grid: a new loop at every loop boundary (or when the length changes).
            let beat = beat0 + Double(i) / framesPerBeat
            let seg = Int64((beat / loopBeats).rounded(.down))
            let lag = currentLag
            let tooOld = lag > limit
            if tooOld { earlyRestarts += 1 }
            // LOOP ALL with the song stopped: when everything still to play is silence, start
            // over from now (heard the same, and the history never fills up with silence).
            let caughtUp = catchUp && lag > Int64(sampleRate) && Int64(current.phase) + current.start > lastLoud + 2
            if seg != segment || loopBeats != segmentBeats || !current.active || tooOld || caughtUp {
                segment = seg
                segmentBeats = loopBeats
                startSegment(loopFrames: loopFrames, viewFrames: viewFrames)
            }

            // The slowed band: the playing loop plus the one going away.
            var wl: Float = 0, wr: Float = 0
            if current.active {
                current.rate = rate
                let g = Float(voiceGain(current))
                let pos = Double(current.start) + current.phase
                wl += g * read(histL, pos); wr += g * read(histR, pos)
                current.phase += current.rate
                current.t += 1
            }
            if tail.active {
                let x = Double(tail.t) / Double(max(tail.fadeOut, 1))
                if x >= 1 || (written - 1 - tail.start) - Int64(tail.phase) > limit {
                    tail.active = false
                } else {
                    let g = Float(voiceGain(tail))
                    let pos = Double(tail.start) + tail.phase
                    wl += g * read(histL, pos); wr += g * read(histR, pos)
                    // FX: the old loop slows to a stop, like tape.
                    tail.phase += tail.mode == .fx ? tail.startRate * (1 - x) : tail.rate
                    tail.t += 1
                }
            }
            segmentT += 1

            // Mix: original (the three bands added back) against the effect.
            // BAND SOLO: only the band, its original against its slowed copy.
            let m = mix.step(), s = solo.step()
            let originalL = lowL + bl + hl, originalR = lowR + br + hr
            let effectL = lowL + wl + hl, effectR = lowR + wr + hr
            let dryL = originalL + s * (bl - originalL), dryR = originalR + s * (br - originalR)
            let wetL = effectL + s * (wl - effectL), wetR = effectR + s * (wr - effectR)
            let mixedL = dryL + m * (wetL - dryL)
            let mixedR = dryR + m * (wetR - dryR)

            // Power: the effect fades in and out over the input.
            if amount != target {
                amount = target > amount ? min(target, amount + step) : max(target, amount - step)
            }
            let a = Float(amount)
            block.left[i] = xl + a * (mixedL - xl)
            block.right[i] = xr + a * (mixedR - xr)

            // The live picture: the loop's input and its slowed output, bin by bin.
            let bin = min(DownshiftLiveView.bins - 1, Int(viewPhase * Double(DownshiftLiveView.bins)))
            if bin != lastBin {
                lastBin = bin
                inBins[bin] = 0; outBins[bin] = 0
            }
            let ia = max(abs(bl), abs(br)), oa = max(abs(wl), abs(wr))
            if ia > inBins[bin] { inBins[bin] = ia }
            if oa > outBins[bin] { outBins[bin] = oa }
        }

        lagFrames = currentLag
        freeBeat = beat0 + Double(n) / framesPerBeat
        if freeBeat > 1e6 { freeBeat = 0; segment = .min }
        peaks(block)
    }

    @inline(__always) private func peaks(_ block: StereoBlock) {
        var pl = peakL, pr = peakR
        for i in 0..<block.frames {
            let l = abs(block.left[i]), r = abs(block.right[i])
            if l > pl { pl = l }
            if r > pr { pr = r }
        }
        peakL = pl; peakR = pr
    }

    func publishTelemetry(into slot: inout ModuleTelemetry) {
        slot.peakLeft = peakL
        slot.peakRight = peakR
        slot.readout = Float(amount)
        peakL = 0; peakR = 0
    }
}
