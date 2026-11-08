// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - VECTOR: three oscillators, a vector pad and a mod matrix (DSP)
//
// Three oscillators (classic shapes, noise, or one of the table shapes), each with its own
// pitch. The VECTOR pad mixes them: the dot's distance to each corner of a triangle (1 at the
// top, 2 bottom left, 3 bottom right) is that oscillator's share. MOTION moves the dot by
// itself (circle, sweep from the dot to the opposite side, random walk) at MOTION RATE.
// OSC 1 can ring-modulate OSC 2. Two filters: a low pass and a multimode, in series or
// parallel. Four mod slots route a source to a target with an amount.

enum Vector {
    static let shapes = ["SAW", "SQUARE", "TRIANGLE", "SINE", "PULSE", "NOISE", "ORGAN", "VOX", "GLASS", "BELL", "HOLLOW", "METAL"]
    static let motions = ["STILL", "CIRCLE", "SWEEP", "RANDOM"]
    static let routing = ["SERIES", "PARALLEL"]
    static let modes2 = ["HIGH", "BAND", "NOTCH", "PEAK"]
    static let sources = ["OFF", "LFO 1", "LFO 2", "FILTER ENV", "AMP ENV", "VELOCITY", "MOD WHEEL", "KEY", "PRESSURE"]
    static let targets = ["PITCH", "CUTOFF 1", "CUTOFF 2", "RESONANCE", "OSC 1", "OSC 2", "OSC 3", "VECTOR X", "VECTOR Y", "PAN", "LEVEL", "PULSE WIDTH"]
    static let tableShapes = ["ORGAN", "VOX", "GLASS", "BELL", "HOLLOW", "METAL"]

    static let params: [KitParam] = {
        var p = KitCommon.params("vector", voices: 8, maxVoices: 16)
        for o in 1...3 {
            p.append(.steps("vector.shape\(o)", "OSC \(o)", shapes, [0, 4, 2][o - 1]))
            p.append(.knob("vector.coarse\(o)", "OSC \(o) TUNE", -36, 36, [0, 0, 12][o - 1]))
            p.append(.knob("vector.fine\(o)", "OSC \(o) FINE", -50, 50, [0, 5, 0][o - 1]))
        }
        p += [
            .knob("vector.x", "VECTOR X", -1, 1, 0),
            .knob("vector.y", "VECTOR Y", -1, 1, 0),
            .steps("vector.motion", "MOTION", motions, 0),
            .knob("vector.motionRate", "MOTION RATE", 0.02, 10, 0.3, .hertz, log: true),
            .knob("vector.motionDepth", "MOTION DEPTH", 0, 100, 60, .percent),
            .knob("vector.ring", "RING 1×2", 0, 100, 0, .percent),
            .knob("vector.width", "PULSE WIDTH", 5, 95, 40, .percent),
            .steps("vector.routing", "FILTERS", routing, 0),
            .knob("vector.cut1", "CUTOFF 1", 30, 18000, 3000, .hertz, log: true),
            .knob("vector.res1", "RESO 1", 0, 100, 25, .percent),
            .steps("vector.mode2", "FILTER 2", modes2, 0),
            .knob("vector.cut2", "CUTOFF 2", 20, 18000, 60, .hertz, log: true),
            .knob("vector.res2", "RESO 2", 0, 100, 10, .percent),
            .knob("vector.blend", "FILTER BLEND", 0, 100, 50, .percent),
            .knob("vector.fEnv", "FILTER ENV", -100, 100, 35, .percent),
            .knob("vector.fA", "F ATTACK", 0.001, 10, 0.01, log: true),
            .knob("vector.fD", "F DECAY", 0.005, 10, 0.6, log: true),
            .knob("vector.fS", "F SUSTAIN", 0, 100, 40, .percent),
            .knob("vector.fR", "F RELEASE", 0.005, 10, 0.5, log: true),
            .knob("vector.aA", "ATTACK", 0.001, 10, 0.005, log: true),
            .knob("vector.aD", "DECAY", 0.005, 10, 0.6, log: true),
            .knob("vector.aS", "SUSTAIN", 0, 100, 85, .percent),
            .knob("vector.aR", "RELEASE", 0.005, 10, 0.4, log: true),
            .knob("vector.lfo1", "LFO 1 RATE", 0.05, 30, 4, .hertz, log: true),
            .knob("vector.lfo2", "LFO 2 RATE", 0.02, 10, 0.25, .hertz, log: true),
            .knob("vector.drive", "DRIVE", 0, 100, 10, .percent)
        ]
        let defaults: [(Int, Int, Double)] = [(6, 0, 30), (1, 1, 0), (3, 1, 0), (0, 0, 0)]
        for s in 1...4 {
            let d = defaults[s - 1]
            p.append(.steps("vector.src\(s)", "MOD \(s) FROM", sources, d.0))
            p.append(.steps("vector.dst\(s)", "MOD \(s) TO", targets, d.1))
            p.append(.knob("vector.amt\(s)", "MOD \(s) AMOUNT", -100, 100, d.2, .percent))
        }
        return p
    }()
    static let ix = KitIndex(params)
    static let common = KitCommon(ix, prefix: "vector")
    static let shape1 = ix["vector.shape1"], x = ix["vector.x"], y = ix["vector.y"], motion = ix["vector.motion"]
    static let motionRate = ix["vector.motionRate"], motionDepth = ix["vector.motionDepth"], ring = ix["vector.ring"], width = ix["vector.width"]
    static let routingI = ix["vector.routing"], cut1 = ix["vector.cut1"], res1 = ix["vector.res1"], mode2 = ix["vector.mode2"]
    static let cut2 = ix["vector.cut2"], res2 = ix["vector.res2"], blend = ix["vector.blend"], fEnv = ix["vector.fEnv"]
    static let fA = ix["vector.fA"], fD = ix["vector.fD"], fS = ix["vector.fS"], fR = ix["vector.fR"]
    static let aA = ix["vector.aA"], aD = ix["vector.aD"], aS = ix["vector.aS"], aR = ix["vector.aR"]
    static let lfo1 = ix["vector.lfo1"], lfo2 = ix["vector.lfo2"], drive = ix["vector.drive"], src1 = ix["vector.src1"]

    static let bank = KitWavetable.bank(tableShapes)

    /// The three oscillators' shares for a dot at (x, y) in −1…1 (corners: 1 top, 2 bottom
    /// left, 3 bottom right). Shares sum to 1.
    static func shares(x: Float, y: Float) -> (Float, Float, Float) {
        let d1 = max(0.02, hypotf(x, y - 1)), d2 = max(0.02, hypotf(x + 1, y + 1)), d3 = max(0.02, hypotf(x - 1, y + 1))
        let w1 = 1 / (d1 * d1), w2 = 1 / (d2 * d2), w3 = 1 / (d3 * d3)
        let s = w1 + w2 + w3
        return (w1 / s, w2 / s, w3 / s)
    }

    /// The dot after MOTION (phase 0…1 of the motion cycle, `rnd` a held random point).
    static func moved(x: Float, y: Float, motion: Int, phase: Float, depth: Float, rnd: (Float, Float)) -> (Float, Float) {
        switch motion {
        case 1: return (KitMath.clamp(x + cosf(phase * 2 * .pi) * depth, -1, 1), KitMath.clamp(y + sinf(phase * 2 * .pi) * depth, -1, 1))
        case 2:
            let t = phase < 0.5 ? phase * 2 : 2 - phase * 2
            return (x + (-x - x) * t * depth, y + (-y - y - 0.5) * t * depth)
        case 3: return (KitMath.clamp(x + rnd.0 * depth, -1, 1), KitMath.clamp(y + rnd.1 * depth, -1, 1))
        default: return (x, y)
        }
    }
}

/// The mod matrix's sums per target for one sample (no allocation).
struct VectorMods {
    var pitch: Float = 0, cut1: Float = 0, cut2: Float = 0, res: Float = 0, o1: Float = 0, o2: Float = 0, o3: Float = 0
    var vx: Float = 0, vy: Float = 0, pan: Float = 0, level: Float = 0, pw: Float = 0

    @inline(__always) mutating func add(_ d: Int, _ value: Float) {
        switch d {
        case 0: pitch += value
        case 1: cut1 += value
        case 2: cut2 += value
        case 3: res += value
        case 4: o1 += value
        case 5: o2 += value
        case 6: o3 += value
        case 7: vx += value
        case 8: vy += value
        case 9: pan += value
        case 10: level += value
        default: pw += value
        }
    }

    @inline(__always) static func source(_ s: Int, _ l1: Float, _ l2: Float, _ fe: Float, _ ae: Float, _ vel: Float,
                                         _ mod: Float, _ key: Float, _ pressure: Float) -> Float {
        switch s {
        case 1: return l1
        case 2: return l2
        case 3: return fe
        case 4: return ae
        case 5: return vel
        case 6: return mod
        case 7: return key
        case 8: return pressure
        default: return 0
        }
    }
}

struct VectorVoice: KitVoice {
    var osc0 = KitOsc(), osc1 = KitOsc(), osc2 = KitOsc()
    /// Controls (LFOs, the filter envelope, the mod matrix, the vector dot, pitch, filters)
    /// update every `sub` samples; the amp envelope and the oscillators run every sample.
    static let sub = 16
    var tablePh: (Float, Float, Float) = (0, 0, 0)
    var f1 = KitSVF(), f2 = KitSVF()
    var fEnv = KitADSR(), aEnv = KitADSR()
    var glide = KitGlide()
    var noise = KitNoise()
    var lfo1 = LFO(), lfo2 = LFO()
    var vel: Float = 1
    var note = 60
    var motionPhase: Float = 0
    var rnd: (Float, Float) = (0, 0)
    var rndTarget: (Float, Float) = (0, 0)
    var drift = KitNoise()

    init() {}
    var active: Bool { aEnv.active }

    mutating func envs(_ c: KitSynthContext, _ v: KitValues) {
        let sr = Double(c.sampleRate)
        fEnv.set(attack: v[Vector.fA], decay: v[Vector.fD], sustain: v[Vector.fS] / 100, release: v[Vector.fR], sampleRate: sr)
        aEnv.set(attack: v[Vector.aA], decay: v[Vector.aD], sustain: v[Vector.aS] / 100, release: v[Vector.aR], sampleRate: sr)
    }

    mutating func start(note n: Int, velocity: Float, legato: Bool, _ c: KitSynthContext, _ v: KitValues) {
        note = n
        glide.start(n, legato: legato, glide: c.glide, sampleRate: c.sampleRate, always: c.glide > 0 && aEnv.active)
        envs(c, v)
        if !legato {
            vel = velocity
            fEnv.start(); aEnv.start()
            osc0.reset(phase: 0); osc1.reset(phase: 0.31); osc2.reset(phase: 0.62)
            f1.reset(); f2.reset()
            motionPhase = 0
            lfo1.reset(); lfo2.reset(phase: 0.25)
        }
    }

    mutating func release(_ c: KitSynthContext, _ v: KitValues) { envs(c, v); fEnv.gate(false); aEnv.gate(false) }
    mutating func kill() { aEnv.kill(); fEnv.kill() }

    @inline(__always) mutating func oscillator(_ k: Int, _ shape: Int, inc: Float, width: Float, level: Int,
                                               _ bank: KitWavetable) -> Float {
        switch shape {
        case 0...4:
            let sh = KitOsc.Shape(rawValue: shape) ?? .saw
            switch k {
            case 0: return osc0.next(sh, inc: inc, width: width)
            case 1: return osc1.next(sh, inc: inc, width: width)
            default: return osc2.next(sh, inc: inc, width: width)
            }
        case 5: return noise.fast()
        default:
            let frame = Float(shape - 6)
            var ph: Float
            switch k { case 0: ph = tablePh.0; case 1: ph = tablePh.1; default: ph = tablePh.2 }
            let s = bank.read(pos: frame, phase: ph, level: level)
            ph += inc
            if ph >= 1 { ph -= 1 }
            switch k { case 0: tablePh.0 = ph; case 1: tablePh.1 = ph; default: tablePh.2 = ph }
            return s
        }
    }

    mutating func render(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, from: Int, to: Int,
                         _ c: KitSynthContext, _ v: KitValues) {
        let sr = c.sampleRate
        let sub = VectorVoice.sub
        lfo1.set(rateHz: v[Vector.lfo1] * Double(sub), sampleRate: Double(sr))
        lfo2.set(rateHz: v[Vector.lfo2] * Double(sub), sampleRate: Double(sr))
        lfo2.shape = .triangle
        var shapes = (0, 0, 0), pitch: (Float, Float, Float) = (0, 0, 0)
        shapes.0 = v.int(Vector.shape1); shapes.1 = v.int(Vector.shape1 + 3); shapes.2 = v.int(Vector.shape1 + 6)
        pitch.0 = v.f(Vector.shape1 + 1) + v.f(Vector.shape1 + 2) / 100
        pitch.1 = v.f(Vector.shape1 + 4) + v.f(Vector.shape1 + 5) / 100
        pitch.2 = v.f(Vector.shape1 + 7) + v.f(Vector.shape1 + 8) / 100
        let motion = v.int(Vector.motion), mDepth = v.f(Vector.motionDepth) / 100
        let ring = v.f(Vector.ring) / 100
        let parallel = v.int(Vector.routingI) == 1
        let mode2: KitSVF.Mode = KitSVF.mode(Int(KitMath.pick(v.int(Vector.mode2), 2, 1, 3, 4, 4)))
        let blend = v.f(Vector.blend) / 100
        let envAmt = v.f(Vector.fEnv) / 100
        let drive = 1 + v.f(Vector.drive) / 100 * 6
        let driveNorm = 1 / max(1, drive * 0.5)
        let x0 = v.f(Vector.x), y0 = v.f(Vector.y), width0 = v.f(Vector.width) / 100
        let cut1 = v.f(Vector.cut1), res1 = v.f(Vector.res1) / 100, cut2 = v.f(Vector.cut2), res2 = v.f(Vector.res2) / 100 * 0.95
        let velGain = kitVelocity(vel, 0.6) * 0.3 * 1.41
        let bank = Vector.bank
        // Mod slots, read once per block.
        var src = (0, 0, 0, 0), dst = (0, 0, 0, 0), amt: (Float, Float, Float, Float) = (0, 0, 0, 0)
        src.0 = v.int(Vector.src1); dst.0 = v.int(Vector.src1 + 1); amt.0 = v.f(Vector.src1 + 2) / 100
        src.1 = v.int(Vector.src1 + 3); dst.1 = v.int(Vector.src1 + 4); amt.1 = v.f(Vector.src1 + 5) / 100
        src.2 = v.int(Vector.src1 + 6); dst.2 = v.int(Vector.src1 + 7); amt.2 = v.f(Vector.src1 + 8) / 100
        src.3 = v.int(Vector.src1 + 9); dst.3 = v.int(Vector.src1 + 10); amt.3 = v.f(Vector.src1 + 11) / 100
        let keyNorm = Float(note - 60) / 36
        var i = from
        while i < to {
            let n = min(sub, to - i)
            // Controls for this stretch.
            let l1 = lfo1.next(), l2 = lfo2.next()
            var fe: Float = 0
            for _ in 0..<n { fe = fEnv.next() }
            var gl: Float = 0
            for _ in 0..<n { gl = glide.next() }
            let ae = aEnv.value
            var m = VectorMods()
            if src.0 > 0 { m.add(dst.0, VectorMods.source(src.0, l1, l2, fe, ae, vel, c.mod, keyNorm, c.pressure) * amt.0) }
            if src.1 > 0 { m.add(dst.1, VectorMods.source(src.1, l1, l2, fe, ae, vel, c.mod, keyNorm, c.pressure) * amt.1) }
            if src.2 > 0 { m.add(dst.2, VectorMods.source(src.2, l1, l2, fe, ae, vel, c.mod, keyNorm, c.pressure) * amt.2) }
            if src.3 > 0 { m.add(dst.3, VectorMods.source(src.3, l1, l2, fe, ae, vel, c.mod, keyNorm, c.pressure) * amt.3) }
            // Motion.
            motionPhase += v.f(Vector.motionRate) / sr * Float(n)
            if motionPhase >= 1 {
                motionPhase -= motionPhase.rounded(.down)
                rndTarget = (drift.white(), drift.white())
            }
            let glideK = 1 - powf(1 - 0.0005, Float(n))
            rnd.0 += (rndTarget.0 - rnd.0) * glideK
            rnd.1 += (rndTarget.1 - rnd.1) * glideK
            let dot = Vector.moved(x: x0, y: y0, motion: motion, phase: motionPhase, depth: mDepth, rnd: rnd)
            let (s1, s2, s3) = Vector.shares(x: KitMath.clamp(dot.0 + m.vx, -1, 1), y: KitMath.clamp(dot.1 + m.vy, -1, 1))
            let g1 = s1 * (1 + m.o1), g2 = s2 * (1 + m.o2), g3 = s3 * (1 + m.o3)
            let nn = gl + c.bend + m.pitch * 12
            let width = KitMath.clamp(width0 + m.pw * 0.4, 0.05, 0.95)
            let inc1 = KitMath.midiHz(nn + pitch.0) / sr, inc2 = KitMath.midiHz(nn + pitch.1) / sr, inc3 = KitMath.midiHz(nn + pitch.2) / sr
            let lv1 = KitWavetable.level(inc1), lv2 = KitWavetable.level(inc2), lv3 = KitWavetable.level(inc3)
            f1.set(cutoff: cut1 * powf(2, envAmt * fe * 6 + m.cut1 * 4 + keyNorm * 1.5),
                   resonance: KitMath.clamp(res1 + m.res, 0, 0.97), sampleRate: sr)
            f2.set(cutoff: cut2 * powf(2, m.cut2 * 4), resonance: res2, sampleRate: sr)
            let (pl, pr) = KitMath.pan(m.pan)
            let gain = velGain * (1 + m.level)
            let gL = gain * pl, gR = gain * pr
            for k in 0..<n {
                let o1 = oscillator(0, shapes.0, inc: inc1, width: width, level: lv1, bank)
                var o2 = oscillator(1, shapes.1, inc: inc2, width: width, level: lv2, bank)
                let o3 = oscillator(2, shapes.2, inc: inc3, width: width, level: lv3, bank)
                o2 = o2 * (1 - ring) + o1 * o2 * ring
                var s = o1 * g1 + o2 * g2 + o3 * g3
                s = Shaper.tanhFast(s * drive) * driveNorm
                let y: Float
                if parallel {
                    y = f1.processFast(s, .lowpass) * (1 - blend) + f2.processFast(s, mode2) * blend
                } else {
                    y = f2.processFast(f1.processFast(s, .lowpass), mode2)
                }
                let out = y * aEnv.next()
                l[i + k] += out * gL
                r[i + k] += out * gR
            }
            f1.settle(); f2.settle()
            i += n
        }
    }
}

final class VectorSynth: KitPolySynth<VectorVoice> {
    init() { super.init(maxVoices: 16, common: Vector.common) }
    override func prepareShared(sampleRate: Double, maximumFrames: Int) { _ = Vector.bank }
}
