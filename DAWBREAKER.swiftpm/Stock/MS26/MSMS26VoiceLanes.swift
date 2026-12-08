// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from MS26. Renamed types: see Stock/MS26/PORT_NOTES.md.
import Foundation

// MARK: - Four voices at a time
//
// The audio-rate half of the MS26 voice: oscillators, mixer, DRIVE, both filters, the amplifier,
// PAN and FOLLOW, for up to four voices side by side in one SIMD4<Float> (one CPU instruction
// works on all four). Everything slower (envelopes, LFO, glide, pitch, cutoff, patch cords
// between control signals) runs once per 16-sample stretch in `MS26Voice.controlTick` and hands
// this loop a start value and a per-sample step for each moving control, so cutoff, PW, DRIVE,
// AMP and PAN glide smoothly from stretch to stretch instead of stepping.
//
// Cords from an audio-rate source (OSC A, OSC B, NOISE, FOLLOW's ESP OUT) into an audio-rate
// destination (PWM A / B, DRIVE, AMP, PAN) still act on every sample, inside this loop.
//
// The element-wise helpers below build on the vector comparison (`.<`, one instruction) and
// select with bit masks, never `?:` or the generic SIMD helpers (pointwiseMin / Max,
// `replacing(with:where:)`, rounding initialisers): those compile to branches or out-of-line
// calls, and the branches also stop the compiler from inlining the loop's stages. These compile
// to the processor's own vector min / max / compare instructions.

typealias MS26Lanes = SIMD4<Float>
typealias MS26LaneMask = SIMD4<Int32>

/// All ones in each lane where `a` < `b`, zero elsewhere.
@inline(__always) func laneLess(_ a: MS26Lanes, _ b: MS26Lanes) -> MS26LaneMask {
    unsafeBitCast(a .< b, to: MS26LaneMask.self)
}

/// `b` where the mask is set, `a` elsewhere.
@inline(__always) func laneSelect(_ mask: MS26LaneMask, _ a: MS26Lanes, _ b: MS26Lanes) -> MS26Lanes {
    unsafeBitCast((unsafeBitCast(a, to: MS26LaneMask.self) & ~mask) | (unsafeBitCast(b, to: MS26LaneMask.self) & mask),
                  to: MS26Lanes.self)
}

@inline(__always) func laneMax(_ a: MS26Lanes, _ b: MS26Lanes) -> MS26Lanes { laneSelect(laneLess(a, b), a, b) }

@inline(__always) func laneMin(_ a: MS26Lanes, _ b: MS26Lanes) -> MS26Lanes { laneSelect(laneLess(b, a), a, b) }

@inline(__always) func laneClamp(_ x: MS26Lanes, _ low: Float, _ high: Float) -> MS26Lanes {
    laneMin(laneMax(x, MS26Lanes(repeating: low)), MS26Lanes(repeating: high))
}

/// 1 where `x` > 0, else 0.
@inline(__always) func laneStep(_ x: MS26Lanes) -> MS26Lanes {
    unsafeBitCast(laneLess(.zero, x) & unsafeBitCast(MS26Lanes(repeating: 1), to: MS26LaneMask.self), to: MS26Lanes.self)
}

/// A phase that has just stepped past 1 (at most once) wrapped back into 0...1.
@inline(__always) func laneWrap(_ x: MS26Lanes) -> MS26Lanes {
    x - laneStep(x - 1)
}

@inline(__always) func laneAbs(_ x: MS26Lanes) -> MS26Lanes {
    unsafeBitCast(unsafeBitCast(x, to: MS26LaneMask.self) & MS26LaneMask(repeating: 0x7FFF_FFFF), to: MS26Lanes.self)
}

/// The voice's saturation curve: x (27 + x²) / (27 + 9x²), exactly ±1 from ±3 on.
@inline(__always) func laneTanh(_ x: MS26Lanes) -> MS26Lanes {
    let c = laneClamp(x, -3, 3)
    let c2 = c * c
    return c * (27 + c2) / (27 + 9 * c2)
}

/// polyBLEP: rounds a jump at phase 0 over the sample either side of it.
@inline(__always) func laneBLEP(_ t: MS26Lanes, _ inverseDt: MS26Lanes) -> MS26Lanes {
    let a = laneMax(.zero, 1 - t * inverseDt)
    let b = laneMax(.zero, 1 - (1 - t) * inverseDt)
    return b * b - a * a
}

/// polyBLAMP: rounds a corner (a sudden change of slope) at phase 0 the same way.
@inline(__always) func laneBLAMP(_ t: MS26Lanes, _ inverseDt: MS26Lanes) -> MS26Lanes {
    let a = laneMax(.zero, 1 - t * inverseDt)
    let b = laneMax(.zero, 1 - (1 - t) * inverseDt)
    return (a * a * a + b * b * b) * (1.0 / 3.0)
}

/// One oscillator wave, four voices at a time: phase `t` (0...1), `dt` the phase step, `pw` the
/// pulse width (already within 0.05 ... 0.95) with its reciprocals. `everyWave`: PW also shapes
/// the saw and the wavetables.
protocol MS26LaneWave {
    static func sample(t: MS26Lanes, dt: MS26Lanes, inverseDt: MS26Lanes, pw: MS26PulseLanes, everyWave: Bool) -> MS26Lanes
}

/// A pulse width and the divisions the waves take of it, worked out once per stretch while the
/// width holds still and per sample only while it moves (the same values either way).
struct MS26PulseLanes {
    let width, halfOverWidth, halfOverRest, overWidth, overRest: MS26Lanes

    @inline(__always)
    init(_ width: MS26Lanes) {
        self.width = width
        halfOverWidth = 0.5 / width
        halfOverRest = 0.5 / (1 - width)
        overWidth = 1 / width
        overRest = 1 / (1 - width)
    }
}

enum MS26SawLanes: MS26LaneWave {
    @inline(__always)
    static func sample(t: MS26Lanes, dt: MS26Lanes, inverseDt: MS26Lanes, pw: MS26PulseLanes, everyWave: Bool) -> MS26Lanes {
        2 * MS26WaveLanes.warped(t, pw, everyWave) - 1 - laneBLEP(t, inverseDt)
    }
}

enum MS26SquareLanes: MS26LaneWave {
    @inline(__always)
    static func sample(t: MS26Lanes, dt: MS26Lanes, inverseDt: MS26Lanes, pw: MS26PulseLanes, everyWave: Bool) -> MS26Lanes {
        let shifted = laneWrap(t - pw.width + 1)
        let level: MS26Lanes = 1 - 2 * laneStep(t - pw.width)
        return level + laneBLEP(t, inverseDt) - laneBLEP(shifted, inverseDt)
    }
}

enum MS26TriangleLanes: MS26LaneWave {
    /// Up from -1 to +1 over the first PW of the cycle, back down over the rest; the slope turns
    /// by 2 / (PW x (1 - PW)) at each corner and polyBLAMP rounds both.
    @inline(__always)
    static func sample(t: MS26Lanes, dt: MS26Lanes, inverseDt: MS26Lanes, pw: MS26PulseLanes, everyWave: Bool) -> MS26Lanes {
        let up = pw.overWidth
        let down = pw.overRest
        let rising: MS26Lanes = 2 * t * up - 1
        let falling: MS26Lanes = 1 - 2 * (t - pw.width) * down
        let shifted = laneWrap(t - pw.width + 1)
        let corners: MS26Lanes = laneBLAMP(t, inverseDt) - laneBLAMP(shifted, inverseDt)
        return laneMin(rising, falling) + up * down * dt * corners
    }
}

enum MS26ArcLanes: MS26LaneWave {
    @inline(__always)
    static func sample(t: MS26Lanes, dt: MS26Lanes, inverseDt: MS26Lanes, pw: MS26PulseLanes, everyWave: Bool) -> MS26Lanes {
        MS26WaveLanes.table(MS26WavetableBank.arcFloats, MS26WaveLanes.warped(t, pw, everyWave))
    }
}

enum MS26EdgeLanes: MS26LaneWave {
    @inline(__always)
    static func sample(t: MS26Lanes, dt: MS26Lanes, inverseDt: MS26Lanes, pw: MS26PulseLanes, everyWave: Bool) -> MS26Lanes {
        MS26WaveLanes.table(MS26WavetableBank.edgeFloats, MS26WaveLanes.warped(t, pw, everyWave))
    }
}

enum MS26WaveLanes {
    /// One sample of `wave` (the single-oscillator path; the voices' loop is specialised per wave).
    static func sample(_ wave: OscWave, t: MS26Lanes, dt: MS26Lanes, inverseDt: MS26Lanes,
                       pw: MS26PulseLanes, everyWave: Bool) -> MS26Lanes {
        switch wave {
        case .saw: return MS26SawLanes.sample(t: t, dt: dt, inverseDt: inverseDt, pw: pw, everyWave: everyWave)
        case .square: return MS26SquareLanes.sample(t: t, dt: dt, inverseDt: inverseDt, pw: pw, everyWave: everyWave)
        case .triangle: return MS26TriangleLanes.sample(t: t, dt: dt, inverseDt: inverseDt, pw: pw, everyWave: everyWave)
        case .arcTable: return MS26ArcLanes.sample(t: t, dt: dt, inverseDt: inverseDt, pw: pw, everyWave: everyWave)
        case .edgeTable: return MS26EdgeLanes.sample(t: t, dt: dt, inverseDt: inverseDt, pw: pw, everyWave: everyWave)
        }
    }

    /// PW on a saw or wavetable: the first PW of the cycle plays the first half of the wave, the
    /// rest the second half. PW 50% is the plain wave, exactly.
    @inline(__always)
    static func warped(_ t: MS26Lanes, _ pw: MS26PulseLanes, _ everyWave: Bool) -> MS26Lanes {
        guard everyWave else { return t }
        let first: MS26Lanes = t * pw.halfOverWidth
        let second: MS26Lanes = 0.5 + (t - pw.width) * pw.halfOverRest
        return first + laneStep(t - pw.width) * (second - first)
    }

    /// The wavetable at `t` (0...1), linearly interpolated. The whole part of the position comes
    /// from rounding through a float's mantissa (no conversion that could trap); at an exact
    /// sample it may land one below, where the interpolation still gives that sample.
    @inline(__always)
    static func table(_ samples: UnsafePointer<Float>, _ t: MS26Lanes) -> MS26Lanes {
        let position = t * 256
        let shifted = position + (8_388_608 - 0.5)
        let index = unsafeBitCast(shifted, to: SIMD4<UInt32>.self) & SIMD4<UInt32>(repeating: 255)
        let fraction = position - (shifted - 8_388_608)
        @inline(__always) func pair(_ i: UInt32) -> (Float, Float) {
            let i0 = Int(i)
            return (samples[i0], samples[(i0 &+ 1) & 255])
        }
        let p0 = pair(index[0]), p1 = pair(index[1]), p2 = pair(index[2]), p3 = pair(index[3])
        let s0 = MS26Lanes(p0.0, p1.0, p2.0, p3.0)
        let s1 = MS26Lanes(p0.1, p1.1, p2.1, p3.1)
        return s0 + (s1 - s0) * fraction
    }
}

/// Up to four voices' audio-rate state and this stretch's controls, one lane each. Built from
/// the voices at the start of each render call, handed back at the end.
struct MS26LaneGroup {
    static let width = 4

    // Running state.
    var phase1 = MS26Lanes(), phase2 = MS26Lanes()
    var hp1 = MS26Lanes(), hp2 = MS26Lanes(), lp1 = MS26Lanes(), lp2 = MS26Lanes()
    /// Last OSC A / OSC B samples (cords into PWM read the previous sample).
    var lastA = MS26Lanes(), lastB = MS26Lanes()
    var noise = SIMD4<UInt32>(1, 1, 1, 1)
    /// FOLLOW: what EXT IN hears (ESP OUT), how much it listens, its envelope, its loudest sample.
    var feedback = MS26Lanes(), listen = MS26Lanes(), follow = MS26Lanes(), peak = MS26Lanes()

    // This stretch: start values and per-sample steps (ramps), or held values.
    var dt1 = MS26Lanes(repeating: 0.01), dt2 = MS26Lanes(repeating: 0.01)
    var inverseDt1 = MS26Lanes(repeating: 100), inverseDt2 = MS26Lanes(repeating: 100)
    var pwA = MS26Lanes(repeating: 0.5), pwAStep = MS26Lanes(), pwB = MS26Lanes(repeating: 0.5), pwBStep = MS26Lanes()
    var drive = MS26Lanes(), driveStep = MS26Lanes()
    var amp = MS26Lanes(), ampStep = MS26Lanes()
    var pan = MS26Lanes(), panStep = MS26Lanes()
    var fade = MS26Lanes(repeating: 1), fadeStep = MS26Lanes()
    var hpG = MS26Lanes(), hpGStep = MS26Lanes(), hpA1 = MS26Lanes(repeating: 1), hpA1Step = MS26Lanes()
    var hpA2 = MS26Lanes(), hpA2Step = MS26Lanes(), hpK = MS26Lanes(repeating: 2)
    var hpDrive = MS26Lanes(repeating: 1), hpOut = MS26Lanes(repeating: 1)
    var lpG = MS26Lanes(), lpGStep = MS26Lanes(), lpA1 = MS26Lanes(repeating: 1), lpA1Step = MS26Lanes()
    var lpA2 = MS26Lanes(), lpA2Step = MS26Lanes(), lpK = MS26Lanes(repeating: 2)
    var lpDrive = MS26Lanes(repeating: 1), lpOut = MS26Lanes(repeating: 1)
    var level1 = MS26Lanes(), level2 = MS26Lanes(), ringLevel = MS26Lanes(), noiseLevel = MS26Lanes(), extLevel = MS26Lanes()
    /// MASTER VOLUME x velocity x 0.45.
    var gain = MS26Lanes()
    var velocity = MS26Lanes()
    var listenTarget = MS26Lanes(), listenGlide = MS26Lanes(), espGain = MS26Lanes(repeating: 1)
    var followScale = MS26Lanes(), followAttack = MS26Lanes(), followRelease = MS26Lanes()

    /// Audio-rate cords: how much of OSC A, OSC B, NOISE and ESP OUT reaches each audio-rate
    /// destination (PWM already scaled by its 0.45).
    var cords = MS26AudioCordLanes()

    // The same for every lane of a group (voices are grouped by them).
    var wave1 = OscWave.saw, wave2 = OscWave.square
    var noiseWave1 = false, ring2 = false, everyWave = false
    // On if any lane needs it this call.
    var noiseOn = false, cordsOn = false, driveOn = false, espOn = false, panOn = false, fadeOn = false

}

/// The 5 audio-rate destinations x 4 audio-rate sources, one lane per voice.
struct MS26AudioCordLanes {
    var pwmA = (MS26Lanes(), MS26Lanes(), MS26Lanes(), MS26Lanes())
    var pwmB = (MS26Lanes(), MS26Lanes(), MS26Lanes(), MS26Lanes())
    var drive = (MS26Lanes(), MS26Lanes(), MS26Lanes(), MS26Lanes())
    var amp = (MS26Lanes(), MS26Lanes(), MS26Lanes(), MS26Lanes())
    var pan = (MS26Lanes(), MS26Lanes(), MS26Lanes(), MS26Lanes())
}

/// One voice's audio-rate cords, as `MS26Voice.setRouting` works them out.
struct MS26AudioCords: Equatable {
    /// [destination * 4 + source]: destinations PWM A, PWM B, DRIVE, AMP, PAN; sources OSC A,
    /// OSC B, NOISE, ESP OUT.
    var amounts = [Float](repeating: 0, count: 20)
    var any = false
    var usesNoise = false

    static let destinations: [MS26Jack] = [.pwmA, .pwmB, .driveIn, .initialGain, .panIn]
    static let sources: [MS26Jack] = [.oscAOut, .oscBOut, .whiteNoise, .espAmp]

    static func isAudioSource(_ jack: Int) -> Bool {
        jack == MS26Jack.oscAOut.rawValue || jack == MS26Jack.oscBOut.rawValue
            || jack == MS26Jack.whiteNoise.rawValue || jack == MS26Jack.espAmp.rawValue
    }

    static func isAudioDestination(_ jack: Int) -> Bool {
        jack == MS26Jack.pwmA.rawValue || jack == MS26Jack.pwmB.rawValue || jack == MS26Jack.driveIn.rawValue
            || jack == MS26Jack.initialGain.rawValue || jack == MS26Jack.panIn.rawValue
    }

    /// Recomputed in place (no allocation) from the routing's cord table.
    mutating func update(from routing: PanelRouting) {
        var index = 0
        while index < amounts.count { amounts[index] = 0; index += 1 }
        any = false
        usesNoise = false
        var d = 0
        while d < Self.destinations.count {
            let row = Self.destinations[d].rawValue * PanelRouting.cordsPerInput
            let scale: Float = d < 2 ? 0.45 : 1
            var slot = 0
            while slot < PanelRouting.cordsPerInput {
                let source = routing.sources[row + slot]
                if source < 0 { break }
                var s = 0
                while s < Self.sources.count {
                    if Self.sources[s].rawValue == source {
                        amounts[d * 4 + s] += Float(routing.amounts[row + slot]) * scale
                        any = true
                        if s == 2 { usesNoise = true }
                    }
                    s += 1
                }
                slot += 1
            }
            d += 1
        }
    }
}

enum MS26VoiceLanes {
    /// Control ticks every this many samples (8 for voices whose cords sample the sound into
    /// pitch or a filter, see `MS26Voice.controlStretch`).
    static let subBlock = 16
    static let fineStretch = 8

    /// Renders frames `start..<end` of up to four voices (all with the same `laneShape`) and adds
    /// them into `left` / `right`.
    static func render(_ voices: UnsafePointer<UnsafeMutablePointer<MS26Voice>>, count: Int,
                       start: Int, end: Int, panPatched: Bool,
                       left: UnsafeMutablePointer<Double>, right: UnsafeMutablePointer<Double>) {
        guard end > start, count > 0 else { return }
        var group = MS26LaneGroup()
        let first = voices[0].pointee
        group.wave1 = first.vco1Wave
        group.wave2 = first.vco2Wave
        group.noiseWave1 = first.vco1Noise
        group.ring2 = first.vco2Ring
        group.everyWave = first.vco1.shapesEveryWave
        group.panOn = panPatched
        var lane = 0
        while lane < count {
            voices[lane].pointee.gather(into: &group, lane: lane)
            lane += 1
        }
        withUnsafeTemporaryAllocation(of: MS26Lanes.self, capacity: 2 * subBlock) { scratch in
            let outL = scratch.baseAddress!
            let outR = outL + subBlock
            let stretch = first.controlStretch
            var position = start
            while position < end {
                let n = end - position < stretch ? end - position : stretch
                group.noiseOn = false
                group.driveOn = false
                group.fadeOn = false
                group.espOn = false
                lane = 0
                while lane < count {
                    voices[lane].pointee.controlTick(n, &group, lane)
                    lane += 1
                }
                run(&group, n, outL, outR)
                var i = 0
                if panPatched {
                    while i < n {
                        let l = outL[i], r = outR[i]
                        left[position + i] += Double(l[0] + l[1] + l[2] + l[3])
                        right[position + i] += Double(r[0] + r[1] + r[2] + r[3])
                        i += 1
                    }
                } else {
                    while i < n {
                        let o = outL[i]
                        let sum = Double(o[0] + o[1] + o[2] + o[3])
                        left[position + i] += sum
                        right[position + i] += sum
                        i += 1
                    }
                }
                position += n
            }
        }
        lane = 0
        while lane < count {
            voices[lane].pointee.scatter(from: group, lane: lane)
            lane += 1
        }
    }

    /// What four cords into one destination add up to.
    @inline(__always)
    /// Whether any cord into one destination is turned up in any lane (a cord at zero adds exactly
    /// nothing, so a destination with none skips its sum).
    static func any(_ c: (MS26Lanes, MS26Lanes, MS26Lanes, MS26Lanes)) -> Bool {
        c.0 != .zero || c.1 != .zero || c.2 != .zero || c.3 != .zero
    }

    static func sum(_ c: (MS26Lanes, MS26Lanes, MS26Lanes, MS26Lanes),
                            _ a: MS26Lanes, _ b: MS26Lanes, _ n: MS26Lanes, _ f: MS26Lanes) -> MS26Lanes {
        var total = c.0 * a
        total += c.1 * b
        total += c.2 * n
        total += c.3 * f
        return total
    }

    /// `n` samples of the whole group into `outL` (and `outR` when PAN is patched), through a
    /// loop made for the group's two waves.
    private static func run(_ g: inout MS26LaneGroup, _ n: Int,
                            _ outL: UnsafeMutablePointer<MS26Lanes>, _ outR: UnsafeMutablePointer<MS26Lanes>) {
        switch g.wave1 {
        case .saw: run(MS26SawLanes.self, &g, n, outL, outR)
        case .square: run(MS26SquareLanes.self, &g, n, outL, outR)
        case .triangle: run(MS26TriangleLanes.self, &g, n, outL, outR)
        case .arcTable: run(MS26ArcLanes.self, &g, n, outL, outR)
        case .edgeTable: run(MS26EdgeLanes.self, &g, n, outL, outR)
        }
    }

    private static func run<A: MS26LaneWave>(_ a: A.Type, _ g: inout MS26LaneGroup, _ n: Int,
                                             _ outL: UnsafeMutablePointer<MS26Lanes>, _ outR: UnsafeMutablePointer<MS26Lanes>) {
        switch g.wave2 {
        case .saw: run(A.self, MS26SawLanes.self, &g, n, outL, outR)
        case .square: run(A.self, MS26SquareLanes.self, &g, n, outL, outR)
        case .triangle: run(A.self, MS26TriangleLanes.self, &g, n, outL, outR)
        case .arcTable: run(A.self, MS26ArcLanes.self, &g, n, outL, outR)
        case .edgeTable: run(A.self, MS26EdgeLanes.self, &g, n, outL, outR)
        }
    }

    /// One loop per pair of waves, each its own function (kept out of line so every one is
    /// compiled with all its stages inlined).
    @inline(never)
    private static func run<A: MS26LaneWave, B: MS26LaneWave>(_ a: A.Type, _ b: B.Type, _ g: inout MS26LaneGroup, _ n: Int,
                                                              _ outL: UnsafeMutablePointer<MS26Lanes>, _ outR: UnsafeMutablePointer<MS26Lanes>) {
        let panOn = g.panOn
        var sources = MS26SourceStage<A, B>(g)
        var filters = MS26FilterStage(g)
        var amplifier = MS26OutputStage(g)
        var feedback = g.feedback
        var i = 0
        while i < n {
            let s = sources.next(feedback: feedback)
            let filtered = filters.next(s.mixed)
            amplifier.next(filtered, s, &feedback, outL + i, outR + i, panOn)
            i += 1
        }
        sources.store(into: &g)
        filters.store(into: &g)
        amplifier.store(into: &g)
        g.feedback = feedback
    }
}

/// One sample out of the sources: the mixer's output (after DRIVE), and what the cords need.
struct MS26SourceSample {
    var mixed: MS26Lanes
    var vco1: MS26Lanes
    var vco2: MS26Lanes
    var noise: MS26Lanes
}

/// Noise, both oscillators (with PWM), the mixer and DRIVE.
struct MS26SourceStage<A: MS26LaneWave, B: MS26LaneWave> {
    var phase1, phase2, lastA, lastB: MS26Lanes
    var noiseState: SIMD4<UInt32>
    var pwA, pwB, drive: MS26Lanes
    let dt1, dt2, inverseDt1, inverseDt2, pwAStep, pwBStep, driveStep: MS26Lanes
    let level1, level2, ringLevel, noiseLevel, extLevel: MS26Lanes
    let cordsPWMA, cordsPWMB, cordsDrive: (MS26Lanes, MS26Lanes, MS26Lanes, MS26Lanes)
    let everyWave, noiseWave1, ring2, noiseOn, cordsOn, cordsDriveOn, driveOn, extOn: Bool
    /// Each pulse width with its divisions, kept for the whole stretch while nothing moves it.
    let steadyA, steadyB: MS26PulseLanes?

    @inline(__always)
    init(_ g: MS26LaneGroup) {
        phase1 = g.phase1; phase2 = g.phase2; lastA = g.lastA; lastB = g.lastB; noiseState = g.noise
        pwA = g.pwA; pwB = g.pwB; drive = g.drive
        dt1 = g.dt1; dt2 = g.dt2; inverseDt1 = g.inverseDt1; inverseDt2 = g.inverseDt2
        pwAStep = g.pwAStep; pwBStep = g.pwBStep; driveStep = g.driveStep
        level1 = g.level1; level2 = g.level2; ringLevel = g.ringLevel; noiseLevel = g.noiseLevel; extLevel = g.extLevel
        cordsPWMA = g.cords.pwmA; cordsPWMB = g.cords.pwmB; cordsDrive = g.cords.drive
        everyWave = g.everyWave; noiseWave1 = g.noiseWave1; ring2 = g.ring2
        noiseOn = g.noiseOn; cordsOn = g.cordsOn; driveOn = g.driveOn; extOn = g.espOn
        cordsDriveOn = g.cordsOn && MS26VoiceLanes.any(g.cords.drive)
        steadyA = Self.steady(g.pwA, g.pwAStep, g.cordsOn ? g.cords.pwmA : nil)
        steadyB = Self.steady(g.pwB, g.pwBStep, g.cordsOn ? g.cords.pwmB : nil)
    }

    @inline(__always)
    func store(into g: inout MS26LaneGroup) {
        g.phase1 = phase1; g.phase2 = phase2; g.lastA = lastA; g.lastB = lastB; g.noise = noiseState
    }

    /// The stretch's pulse width when it holds still: no glide, and no cord turned up into PWM
    /// (a cord at zero adds exactly nothing).
    private static func steady(_ width: MS26Lanes, _ step: MS26Lanes,
                               _ cords: (MS26Lanes, MS26Lanes, MS26Lanes, MS26Lanes)?) -> MS26PulseLanes? {
        guard step == .zero else { return nil }
        if let c = cords, MS26VoiceLanes.any(c) { return nil }
        return MS26PulseLanes(laneClamp(width, 0.05, 0.95))
    }

    /// A moving pulse width this sample; cords into PWM hear the oscillators' previous sample.
    @inline(__always)
    private func pulse(_ width: MS26Lanes, _ cords: (MS26Lanes, MS26Lanes, MS26Lanes, MS26Lanes),
                       _ noise: MS26Lanes, _ feedback: MS26Lanes) -> MS26PulseLanes {
        var width = width
        if cordsOn { width += MS26VoiceLanes.sum(cords, lastA, lastB, noise, feedback) }
        return MS26PulseLanes(laneClamp(width, 0.05, 0.95))
    }

    @inline(__always)
    mutating func next(feedback: MS26Lanes) -> MS26SourceSample {
        var noise = MS26Lanes()
        if noiseOn {
            var x = noiseState
            x ^= x &<< 13
            x ^= x &>> 17
            x ^= x &<< 5
            noiseState = x
            // The top 23 bits as a float's mantissa: 1 ..< 2, then -1 ..< 1.
            let unit = unsafeBitCast((x &>> 9) | SIMD4<UInt32>(repeating: 0x3F80_0000), to: MS26Lanes.self)
            noise = unit * 2 - 3
        }
        pwA += pwAStep
        pwB += pwBStep
        phase1 = laneWrap(phase1 + dt1)
        phase2 = laneWrap(phase2 + dt2)
        let pulseA = steadyA ?? pulse(pwA, cordsPWMA, noise, feedback)
        let pulseB = steadyB ?? pulse(pwB, cordsPWMB, noise, feedback)
        let a = A.sample(t: phase1, dt: dt1, inverseDt: inverseDt1, pw: pulseA, everyWave: everyWave)
        let b = B.sample(t: phase2, dt: dt2, inverseDt: inverseDt2, pw: pulseB, everyWave: everyWave)
        let vco1 = noiseWave1 ? noise : a
        let vco2 = ring2 ? 1 - 2 * laneStep(-(a * b)) : b
        lastA = vco1
        lastB = vco2

        var mixed: MS26Lanes = level1 * vco1
        mixed += level2 * vco2
        mixed += ringLevel * (a * b)
        mixed += noiseLevel * noise
        if extOn { mixed += extLevel * feedback }
        if driveOn {
            drive += driveStep
            var amount = drive
            if cordsDriveOn { amount += MS26VoiceLanes.sum(cordsDrive, vco1, vco2, noise, feedback) }
            amount = laneClamp(amount, 0, 1.5)
            let push: MS26Lanes = 1 + amount * 6
            let makeup: MS26Lanes = 0.92 + 0.08 / (1 + amount)
            let driven = laneTanh(mixed * push) * makeup
            mixed += laneStep(amount - 0.001) * (driven - mixed)
        }
        return MS26SourceSample(mixed: mixed, vco1: vco1, vco2: vco2, noise: noise)
    }
}

/// The high-pass, then the low-pass, each a state-variable filter with its saturation.
struct MS26FilterStage {
    var hp1, hp2, lp1, lp2: MS26Lanes
    var hpG, hpA1, hpA2, lpG, lpA1, lpA2: MS26Lanes
    let hpGStep, hpA1Step, hpA2Step, hpK, hpDrive, hpOut: MS26Lanes
    let lpGStep, lpA1Step, lpA2Step, lpK, lpDrive, lpOut: MS26Lanes

    @inline(__always)
    init(_ g: MS26LaneGroup) {
        hp1 = g.hp1; hp2 = g.hp2; lp1 = g.lp1; lp2 = g.lp2
        hpG = g.hpG; hpA1 = g.hpA1; hpA2 = g.hpA2; lpG = g.lpG; lpA1 = g.lpA1; lpA2 = g.lpA2
        hpGStep = g.hpGStep; hpA1Step = g.hpA1Step; hpA2Step = g.hpA2Step; hpK = g.hpK; hpDrive = g.hpDrive; hpOut = g.hpOut
        lpGStep = g.lpGStep; lpA1Step = g.lpA1Step; lpA2Step = g.lpA2Step; lpK = g.lpK; lpDrive = g.lpDrive; lpOut = g.lpOut
    }

    @inline(__always)
    func store(into g: inout MS26LaneGroup) {
        g.hp1 = hp1; g.hp2 = hp2; g.lp1 = lp1; g.lp2 = lp2
    }

    @inline(__always)
    mutating func next(_ x: MS26Lanes) -> MS26Lanes {
        hpG += hpGStep; hpA1 += hpA1Step; hpA2 += hpA2Step
        let hv1: MS26Lanes = hpA1 * hp1 + hpA2 * (x - hp2)
        let hv2: MS26Lanes = hp2 + hpG * hv1
        let high: MS26Lanes = x - hpK * hv1 - hv2
        hp1 = hv1
        hp2 = hv2
        let afterHigh = laneTanh(high * hpDrive) * hpOut

        lpG += lpGStep; lpA1 += lpA1Step; lpA2 += lpA2Step
        let lv1: MS26Lanes = lpA1 * lp1 + lpA2 * (afterHigh - lp2)
        let lv2: MS26Lanes = lp2 + lpG * lv1
        lp1 = lv1
        lp2 = lv2
        return laneTanh(lv2 * lpDrive) * lpOut
    }
}

/// The amplifier (ENV 1 and AMP cords), the steal fade, FOLLOW listening, and PAN.
struct MS26OutputStage {
    var amp, pan, fade, listen, follow, peak: MS26Lanes
    let ampStep, panStep, fadeStep, gain, velocity: MS26Lanes
    let listenTarget, listenGlide, espGain, followScale, followAttack, followRelease: MS26Lanes
    let cordsAmp, cordsPan: (MS26Lanes, MS26Lanes, MS26Lanes, MS26Lanes)
    let cordsAmpOn, cordsPanOn, fadeOn, espOn: Bool

    @inline(__always)
    init(_ g: MS26LaneGroup) {
        amp = g.amp; pan = g.pan; fade = g.fade; listen = g.listen; follow = g.follow; peak = g.peak
        ampStep = g.ampStep; panStep = g.panStep; fadeStep = g.fadeStep; gain = g.gain; velocity = g.velocity
        listenTarget = g.listenTarget; listenGlide = g.listenGlide; espGain = g.espGain
        followScale = g.followScale; followAttack = g.followAttack; followRelease = g.followRelease
        cordsAmp = g.cords.amp; cordsPan = g.cords.pan
        cordsAmpOn = g.cordsOn && MS26VoiceLanes.any(g.cords.amp)
        cordsPanOn = g.cordsOn && MS26VoiceLanes.any(g.cords.pan)
        fadeOn = g.fadeOn; espOn = g.espOn
    }

    @inline(__always)
    func store(into g: inout MS26LaneGroup) {
        g.listen = listen; g.follow = follow; g.peak = peak
    }

    @inline(__always)
    mutating func next(_ filtered: MS26Lanes, _ s: MS26SourceSample, _ feedback: inout MS26Lanes,
                       _ left: UnsafeMutablePointer<MS26Lanes>, _ right: UnsafeMutablePointer<MS26Lanes>, _ panOn: Bool) {
        amp += ampStep
        var level = amp
        if cordsAmpOn { level += MS26VoiceLanes.sum(cordsAmp, s.vco1, s.vco2, s.noise, feedback) }
        level = laneClamp(level, 0, 1)
        var voiceGain = gain
        if fadeOn {
            fade += fadeStep
            voiceGain *= laneMax(fade, .zero)
        }
        let output = laneClamp(filtered * level * voiceGain, -1, 1)
        if espOn {
            // FOLLOW hears this note after the filter and amplifier, only while it is held.
            listen += (listenTarget - listen) * listenGlide
            let heard: MS26Lanes = filtered * level * (velocity * listen)
            feedback = laneTanh(heard * espGain)
            let magnitude = laneAbs(feedback)
            peak = laneMax(peak, magnitude)
            let target = magnitude * followScale
            let rate: MS26Lanes = followRelease + laneStep(target - follow) * (followAttack - followRelease)
            follow += (target - follow) * rate
        }
        if panOn {
            pan += panStep
            var position = pan
            if cordsPanOn { position += MS26VoiceLanes.sum(cordsPan, s.vco1, s.vco2, s.noise, feedback) }
            position = laneClamp(position, -1, 1)
            left.pointee = output * laneMin(MS26Lanes(repeating: 1), 1 - position)
            right.pointee = output * laneMin(MS26Lanes(repeating: 1), 1 + position)
        } else {
            left.pointee = output
        }
    }
}
