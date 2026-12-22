// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from MS26. Renamed types: see Stock/MS26/PORT_NOTES.md.
import Foundation
#if canImport(DAWNative)
import DAWNative
#endif

// MARK: - Four voices at a time
//
// The audio-rate half of the MS26 voice: oscillators, mixer, DRIVE, both filters, the amplifier,
// PAN and FOLLOW, for up to four voices side by side in one SIMD4<Float> (one CPU instruction
// works on all four). That loop runs in the native core (Native/MS26Voices.cpp, `daw_ms26_run`,
// one call per stretch, the group's memory shared as `DAWMS26Group`); the wave helpers below are
// the same shapes in Swift for the single `Oscillator` (self-test and tools). Everything slower (envelopes, LFO, glide, pitch, cutoff, patch cords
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
/// the voices at the start of each render call, handed back at the end. The layout is the native
/// core's (`DAWMS26Group`, Native/DAWNative.h), which renders it (Native/MS26Voices.cpp).
typealias MS26LaneGroup = DAWMS26Group

/// The 5 audio-rate destinations x 4 audio-rate sources, one lane per voice.
typealias MS26AudioCordLanes = DAWMS26Cords

extension DAWMS26Group {
    static let width = 4

    /// A group at rest: oscillators at a 1 % step, 50 % pulse widths, open filters, no fade.
    static func fresh() -> DAWMS26Group {
        var g = DAWMS26Group()
        g.noise = SIMD4<UInt32>(1, 1, 1, 1)
        g.dt1 = MS26Lanes(repeating: 0.01); g.dt2 = MS26Lanes(repeating: 0.01)
        g.inverseDt1 = MS26Lanes(repeating: 100); g.inverseDt2 = MS26Lanes(repeating: 100)
        g.pwA = MS26Lanes(repeating: 0.5); g.pwB = MS26Lanes(repeating: 0.5)
        g.fade = MS26Lanes(repeating: 1)
        g.hpA1 = MS26Lanes(repeating: 1); g.hpK = MS26Lanes(repeating: 2)
        g.hpDrive = MS26Lanes(repeating: 1); g.hpOut = MS26Lanes(repeating: 1)
        g.lpA1 = MS26Lanes(repeating: 1); g.lpK = MS26Lanes(repeating: 2)
        g.lpDrive = MS26Lanes(repeating: 1); g.lpOut = MS26Lanes(repeating: 1)
        g.espGain = MS26Lanes(repeating: 1)
        g.wave1 = .saw; g.wave2 = .square
        return g
    }

    // The same for every lane of a group (voices are grouped by them).
    var wave1: OscWave {
        get { OscWave(rawValue: wave1Index) ?? .saw }
        set { wave1Index = newValue.rawValue }
    }
    var wave2: OscWave {
        get { OscWave(rawValue: wave2Index) ?? .square }
        set { wave2Index = newValue.rawValue }
    }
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
        var group = MS26LaneGroup.fresh()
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
        let stretch = first.controlStretch
        let arc = MS26WavetableBank.arcFloats, edge = MS26WavetableBank.edgeFloats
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
            // The native core: n samples of the group, summed into the output.
            daw_ms26_run(&group, n, arc, edge, left + position, right + position)
            position += n
        }
        lane = 0
        while lane < count {
            voices[lane].pointee.scatter(from: group, lane: lane)
            lane += 1
        }
    }
}
