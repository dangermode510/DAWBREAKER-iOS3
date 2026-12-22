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
// the same shapes in Swift for the single `Oscillator` (self-test and tools). Everything slower
// (envelopes, LFO, glide, pitch, cutoff, patch cords between control signals) runs once per
// 16-sample stretch in the native control tick (Native/MS26Control.cpp) and hands this loop a
// start value and a per-sample step for each moving control, so cutoff, PW, DRIVE,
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

enum MS26VoiceLanes {
    /// Voices rendered side by side (one SIMD4 lane each).
    static let width = 4
    /// Control ticks every this many samples (8 for voices whose cords sample the sound into
    /// pitch or a filter, see `MS26Voice.controlStretch`).
    static let subBlock = 16
    static let fineStretch = 8

    /// Renders frames `start..<end` of up to four voices (all with the same `laneShape`) and adds
    /// them into `left` / `right`: one call into the native core for the whole block
    /// (`daw_ms26_render`: control ticks, then each stretch's audio).
    static func render(_ voices: UnsafePointer<UnsafeMutablePointer<MS26Voice>>, count: Int,
                       start: Int, end: Int, panPatched: Bool,
                       left: UnsafeMutablePointer<Double>, right: UnsafeMutablePointer<Double>) {
        guard end > start, count > 0 else { return }
        @inline(__always) func core(_ lane: Int) -> UnsafeMutablePointer<DAWMS26Voice>? {
            lane < count ? (UnsafeMutableRawPointer(voices[lane]) + MS26Voice.coreOffset).assumingMemoryBound(to: DAWMS26Voice.self) : nil
        }
        var cores = (core(0), core(1), core(2), core(3))
        let stretch = voices[0].pointee.controlStretch
        withUnsafePointer(to: &cores) { table in
            table.withMemoryRebound(to: UnsafeMutablePointer<DAWMS26Voice>?.self, capacity: width) { list in
                daw_ms26_render(list, count, start, end, stretch, panPatched,
                                MS26WavetableBank.arcFloats, MS26WavetableBank.edgeFloats, left, right)
            }
        }
    }
}
