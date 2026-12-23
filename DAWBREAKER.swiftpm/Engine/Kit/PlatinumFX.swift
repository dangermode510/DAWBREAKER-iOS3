// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - PLATINUM SYNTH: the FX racks (after the voices are summed)
//
// Five racks (Main, A to D) of four slots. A slot's type is picked on the face; types that need
// delay memory (chorus, tape delay, plate) get it from the main side (`PlatinumFXMemory` inside
// `PlatinumAssets`) and pass the sound dry until it arrives. All state lives here; nothing
// allocates on the audio thread.

/// The plate's delay lines, laid out in one memory block.
enum PlatinumPlateLines {
    /// Diffusers (per channel) then four tank lines; lengths in ms at size 1.
    static let diffuse: [Double] = [4.77, 3.59, 12.73, 9.31]
    static let tank: [Double] = [67.3, 79.1, 91.7, 103.9]
    static func lengths(sampleRate: Double) -> [Int] {
        diffuse.map { Int($0 * 0.001 * sampleRate) + 2 } + diffuse.map { Int($0 * 1.07 * 0.001 * sampleRate) + 2 }
            + tank.map { Int($0 * 0.001 * sampleRate * 1.5) + 2 }
    }
    static func memory(sampleRate: Double) -> Int { lengths(sampleRate: sampleRate).reduce(0, +) + 8 }
}

/// One slot: whichever type it is, its state.
struct PlatinumFXSlotState {
    var type = 0
    var memory: UnsafeMutablePointer<Float>? = nil
    var memoryFrames = 0
    var memoryType = -1
    // smoothed knobs (0…1) and dry/wet
    var k1: Float = 0.5, k2: Float = 0.5, k3: Float = 0.5
    var lfo: Float = 0
    var w = 0
    // chorus / delay
    var delayL: Float = 0, delayR: Float = 0
    var fbL: Float = 0, fbR: Float = 0
    var toneL = KitSVF(), toneR = KitSVF()
    // plate (fixed-size vectors, not arrays: no copy-on-write checks per sample)
    var lens = SIMD16<Int>()
    var offs = SIMD16<Int>()
    var pos = SIMD16<Int>()
    var damp = SIMD4<Float>()
    // drive / tilt
    var lpL: Float = 0, lpR: Float = 0, hpL: Float = 0, hpR: Float = 0
    // phaser
    var apL = SIMD8<Float>(repeating: 0), apR = SIMD8<Float>(repeating: 0)
    var phFbL: Float = 0, phFbR: Float = 0
    var phA: Float = 0, phPrimed = false
    // compressor
    var comp = KitCompressor()
    var reduction: Float = 0
    // silence counter (the slot's tail)
    var quiet = 0

    mutating func clear() {
        if let memory { for i in 0..<memoryFrames { memory[i] = 0 } }
        fbL = 0; fbR = 0; lpL = 0; lpR = 0; hpL = 0; hpR = 0; w = 0
        apL = .init(repeating: 0); apR = .init(repeating: 0); phFbL = 0; phFbR = 0; phPrimed = false
        toneL.reset(); toneR.reset(); comp.reset()
        damp = .zero
        pos = .zero
    }

    /// Main side has handed new memory (or none): adopt it, silent.
    mutating func adopt(_ m: PlatinumFXMemory?, sampleRate: Double) {
        memory = m?.base
        memoryFrames = m?.frames ?? 0
        memoryType = m?.type ?? -1
        if m?.type == 3, let m {
            let l = PlatinumPlateLines.lengths(sampleRate: m.sampleRate)
            var o = 0
            for i in 0..<12 { lens[i] = l[i]; offs[i] = o; o += l[i] }
        }
        clear()
    }

    /// The type needs memory and has the right kind.
    var ready: Bool {
        switch type {
        case 1, 2, 3: return memory != nil && memoryType == type
        default: return true
        }
    }

    /// Process frames `from ..< from + n` in place. `p` = the three knobs (0…1), `mixMod` added
    /// to the mix knob (FX mix modulation), `rate` the sample rate.
    mutating func process(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, n: Int,
                          p1: Float, p2: Float, p3: Float, mixMod: Float, driveMod: Float, rate: Float) {
        guard type != 0, ready else { return }
        // Knobs glide over the slice (no steps).
        let c: Float = 0.25
        k1 += (p1 - k1) * c; k2 += (p2 - k2) * c; k3 += (p3 - k3) * c
        let mix = MixLaw.wet(max(0, min(1, k3 + mixMod)))
        switch type {
        case 1: chorus(l, r, n, rate: 0.05 + k1 * k1 * 6, depth: k2, mix: mix, sr: rate)
        case 2: delay(l, r, n, time: 0.02 + k1 * k1 * 1.48, feedback: k2 * 0.95, mix: mix, sr: rate)
        case 3: plate(l, r, n, size: k1, damping: k2, mix: mix, sr: rate)
        case 4: drive(l, r, n, amount: max(0, min(1, k1 + driveMod)), tone: k2, mix: mix, sr: rate)
        case 5: phaser(l, r, n, rate: 0.03 + k1 * k1 * 4, depth: k2, mix: mix, sr: rate)
        case 6: compress(l, r, n, amount: k1, release: k2, mix: mix, sr: rate)
        case 7: tilt(l, r, n, tilt: k1 * 2 - 1, low: k2 * 2 - 1, high: k3 * 2 - 1, sr: rate)
        default: break
        }
    }

    // MARK: Types

    private mutating func chorus(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int,
                                 rate: Float, depth: Float, mix: Float, sr: Float) {
        guard let m = memory else { return }
        let len = memoryFrames / 2 - 2
        let bufL = m, bufR = m + len
        let inc = rate / sr
        for i in 0..<n {
            bufL[w] = l[i]; bufR[w] = r[i]
            lfo += inc; if lfo >= 1 { lfo -= 1 }
            let s1 = KitMath.fastSin(lfo), s2 = KitMath.fastSin(lfo < 0.75 ? lfo + 0.25 : lfo - 0.75)
            let dL = (0.010 + 0.006 * depth * (1 + s1)) * sr, dR = (0.010 + 0.006 * depth * (1 + s2)) * sr
            let yl = PlatinumFXSlotState.read(bufL, len, w, dL), yr = PlatinumFXSlotState.read(bufR, len, w, dR)
            l[i] = l[i] * (1 - 0.5 * mix) + yl * mix * 0.7
            r[i] = r[i] * (1 - 0.5 * mix) + yr * mix * 0.7
            w += 1; if w >= len { w = 0 }
        }
    }

    private mutating func delay(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int,
                                time: Float, feedback: Float, mix: Float, sr: Float) {
        guard let m = memory else { return }
        let len = memoryFrames / 2 - 2
        let bufL = m, bufR = m + len
        let target = min(time * sr, Float(len - 4))
        toneL.set(cutoff: 4200, resonance: 0, sampleRate: sr); toneR.set(cutoff: 4200, resonance: 0, sampleRate: sr)
        let inc = 0.6 / sr
        for i in 0..<n {
            // The time glides like tape (a pitch bend, no click).
            delayL += (target - delayL) * 0.0005
            lfo += inc; if lfo >= 1 { lfo -= 1 }
            let wow = KitMath.fastSin(lfo) * 0.0004 * sr
            let d = max(4, delayL + wow)
            let yl = PlatinumFXSlotState.read(bufL, len, w, d), yr = PlatinumFXSlotState.read(bufR, len, w, d * 1.003)
            let fl = Shaper.tanhFast(toneL.processFast(yl, .lowpass)) * feedback
            let fr = Shaper.tanhFast(toneR.processFast(yr, .lowpass)) * feedback
            bufL[w] = l[i] + fr * 0.3 + fl * 0.7
            bufR[w] = r[i] + fl * 0.3 + fr * 0.7
            l[i] += yl * mix; r[i] += yr * mix
            w += 1; if w >= len { w = 0 }
        }
        toneL.settle(); toneR.settle()
    }

    private mutating func plate(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int,
                                size: Float, damping: Float, mix: Float, sr: Float) {
        guard let m = memory else { return }
        let decay = 0.55 + 0.42 * size
        let d = 0.05 + damping * 0.6
        let scale = 0.55 + 0.45 * size
        // Line state in locals for the block: read and written through `self` per sample, the
        // positions went back to memory after every line.
        let ln = lens, of = offs
        var p = pos, dm = damp
        var taps = SIMD4<Int>()
        for k in 0..<4 { taps[k] = max(2, min(ln[8 + k] - 1, Int(Float(ln[8 + k] - 1) * scale))) }
        for i in 0..<n {
            var xl = l[i], xr = r[i]
            // Diffusers: four allpasses per channel.
            for k in 0..<4 {
                xl = PlatinumFXSlotState.allpass(m, of, ln, &p, k, xl, 0.62)
                xr = PlatinumFXSlotState.allpass(m, of, ln, &p, k + 4, xr, 0.62)
            }
            // Tank: four lines, Hadamard mixed, damped.
            var y0 = PlatinumFXSlotState.tap(m, of, ln, p, 8, taps[0]), y1 = PlatinumFXSlotState.tap(m, of, ln, p, 9, taps[1])
            var y2 = PlatinumFXSlotState.tap(m, of, ln, p, 10, taps[2]), y3 = PlatinumFXSlotState.tap(m, of, ln, p, 11, taps[3])
            dm[0] += (y0 - dm[0]) * (1 - d); y0 = dm[0]
            dm[1] += (y1 - dm[1]) * (1 - d); y1 = dm[1]
            dm[2] += (y2 - dm[2]) * (1 - d); y2 = dm[2]
            dm[3] += (y3 - dm[3]) * (1 - d); y3 = dm[3]
            let h0 = (y0 + y1 + y2 + y3) * 0.5, h1 = (y0 - y1 + y2 - y3) * 0.5
            let h2 = (y0 + y1 - y2 - y3) * 0.5, h3 = (y0 - y1 - y2 + y3) * 0.5
            PlatinumFXSlotState.push(m, of, ln, &p, 8, h0 * decay + xl * 0.5)
            PlatinumFXSlotState.push(m, of, ln, &p, 9, h1 * decay + xr * 0.5)
            PlatinumFXSlotState.push(m, of, ln, &p, 10, h2 * decay + xl * 0.5)
            PlatinumFXSlotState.push(m, of, ln, &p, 11, h3 * decay + xr * 0.5)
            l[i] += (y0 + y2) * 0.6 * mix
            r[i] += (y1 + y3) * 0.6 * mix
        }
        pos = p; damp = dm
    }

    @inline(__always) private static func allpass(_ m: UnsafeMutablePointer<Float>, _ of: SIMD16<Int>, _ ln: SIMD16<Int>,
                                                  _ pos: inout SIMD16<Int>, _ k: Int, _ x: Float, _ g: Float) -> Float {
        let b = m + of[k]
        let p = pos[k]
        let delayed = b[p]
        let v = x + g * delayed
        b[p] = v
        pos[k] = p + 1 >= ln[k] ? 0 : p + 1
        return delayed - g * v
    }

    @inline(__always) private static func tap(_ m: UnsafeMutablePointer<Float>, _ of: SIMD16<Int>, _ ln: SIMD16<Int>,
                                              _ pos: SIMD16<Int>, _ k: Int, _ d: Int) -> Float {
        var j = pos[k] - d
        if j < 0 { j += ln[k] }
        return m[of[k] + j]
    }

    @inline(__always) private static func push(_ m: UnsafeMutablePointer<Float>, _ of: SIMD16<Int>, _ ln: SIMD16<Int>,
                                               _ pos: inout SIMD16<Int>, _ k: Int, _ x: Float) {
        let p = pos[k]
        m[of[k] + p] = x
        pos[k] = p + 1 >= ln[k] ? 0 : p + 1
    }

    private mutating func drive(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int,
                                amount: Float, tone: Float, mix: Float, sr: Float) {
        let g = 1 + amount * amount * 30
        let comp = 1 / (1 + amount * 2.5)
        let a = 1 - expf(-2 * .pi * (600 + tone * tone * 17_000) / sr)
        for i in 0..<n {
            let yl = Shaper.tanhFast(l[i] * g) * comp, yr = Shaper.tanhFast(r[i] * g) * comp
            lpL += (yl - lpL) * a; lpR += (yr - lpR) * a
            l[i] += (lpL - l[i]) * mix; r[i] += (lpR - r[i]) * mix
        }
    }

    private mutating func phaser(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int,
                                 rate: Float, depth: Float, mix: Float, sr: Float) {
        // The sweep (an LFO under 10 Hz) is worked out every 16 samples and glided between: the
        // allpass coefficient's pow and tan per sample were most of the phaser's cost.
        let inc = rate / sr
        var i = 0
        while i < n {
            let m = min(16, n - i)
            lfo += inc * Float(m); if lfo >= 1 { lfo -= floorf(lfo) }
            let s = 0.5 + 0.5 * KitMath.fastSin(lfo)
            let hz = 200 * powf(20, s * (0.3 + 0.7 * depth))
            let t = tanf(min(Float.pi * hz / sr, 1.5))
            let target = (t - 1) / (t + 1)
            if !phPrimed { phA = target; phPrimed = true }
            let step = (target - phA) / Float(m)
            for j in i..<(i + m) {
                phA += step
                let a = phA
                var xl = l[j] + phFbL * 0.5 * depth, xr = r[j] + phFbR * 0.5 * depth
                for k in 0..<6 {
                    let yl = a * xl + apL[k]; apL[k] = xl - a * yl; xl = yl
                    let yr = a * xr + apR[k]; apR[k] = xr - a * yr; xr = yr
                }
                phFbL = xl; phFbR = xr
                l[j] += (xl - l[j]) * mix * 0.5; r[j] += (xr - r[j]) * mix * 0.5
            }
            phA = target
            i += m
        }
        if !(phFbL + phFbR).isFinite { apL = .init(repeating: 0); apR = .init(repeating: 0); phFbL = 0; phFbR = 0 }
    }

    private mutating func compress(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int,
                                   amount: Float, release: Float, mix: Float, sr: Float) {
        comp.set(attackMs: 3, releaseMs: Double(30 + release * 770), sampleRate: Double(sr))
        let threshold = -amount * 36
        let makeup = KitMath.dbGain(amount * 14)
        var most: Float = 0
        for i in 0..<n {
            let g = comp.gain(level: max(abs(l[i]), abs(r[i])), thresholdDB: threshold, ratio: 4) * makeup
            l[i] += (l[i] * g - l[i]) * mix; r[i] += (r[i] * g - r[i]) * mix
            most = max(most, comp.reductionDB)
        }
        reduction = most
    }

    private mutating func tilt(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int,
                               tilt: Float, low: Float, high: Float, sr: Float) {
        let aLow = 1 - expf(-2 * .pi * 250 / sr), aHigh = 1 - expf(-2 * .pi * 4500 / sr)
        let gLow = KitMath.dbGain(low * 12 - tilt * 6) - 1, gHigh = KitMath.dbGain(high * 12 + tilt * 6) - 1
        for i in 0..<n {
            lpL += (l[i] - lpL) * aLow; lpR += (r[i] - lpR) * aLow
            hpL += (l[i] - hpL) * aHigh; hpR += (r[i] - hpR) * aHigh
            l[i] += lpL * gLow + (l[i] - hpL) * gHigh
            r[i] += lpR * gLow + (r[i] - hpR) * gHigh
        }
    }

    /// Linear read `d` samples behind the write position.
    @inline(__always) static func read(_ b: UnsafeMutablePointer<Float>, _ len: Int, _ w: Int, _ d: Float) -> Float {
        var p = Float(w) - d
        if p < 0 { p += Float(len) }
        let i = Int(p), f = p - Float(i)
        let j = i + 1 >= len ? 0 : i + 1
        return b[i] + (b[j] - b[i]) * f
    }
}
