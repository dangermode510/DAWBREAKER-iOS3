// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - VOLT: four-engine synthesizer (DSP)
//
// ENGINE picks how the sound starts:
//   ANALOG  two band-limited oscillators (saw / square / pulse / triangle / sine), B detuned,
//           mixed by OSC MIX.
//   SYNC    oscillator B hard-synced to A; SYNC PITCH sets B above A, SYNC ENV sweeps it.
//   TABLE   a morphing wavetable (sixteen shapes); TABLE POS, moved by its envelope and the LFO.
//   FM      a sine carrier phase-modulated by a sine at FM RATIO; FM DEPTH, swept by its envelope.
// Then one filter (low / band / high pass, resonance, envelope, key tracking), an amp
// envelope, an LFO (vibrato, filter, shape), glide / legato and a chorus.

enum Volt {
    static let engines = ["ANALOG", "SYNC", "TABLE", "FM"]
    static let shapes = ["SAW", "SQUARE", "TRIANGLE", "SINE", "PULSE"]
    static let modes = ["LOW", "BAND", "HIGH"]
    static let lfoShapes = ["SINE", "TRI", "SQUARE", "SAW", "RANDOM"]
    static let tableNames = ["SINE", "TRIANGLE", "SAW", "SQUARE", "PULSE25", "PULSE10", "HOLLOW", "BRIGHT",
                             "ORGAN", "VOX", "FORMANT", "GLASS", "BELL", "METAL", "SUB", "SINE"]

    static let params: [KitParam] = KitCommon.params("volt", voices: 8, maxVoices: 16) + [
        .steps("volt.engine", "ENGINE", engines, 0),
        .steps("volt.shapeA", "OSC A", shapes, 0),
        .steps("volt.shapeB", "OSC B", shapes, 1),
        .knob("volt.detune", "B TUNE", -24, 24, 0),
        .knob("volt.fine", "B FINE", -50, 50, 7),
        .knob("volt.mix", "OSC MIX", 0, 100, 50, .percent),
        .knob("volt.width", "PULSE WIDTH", 5, 95, 30, .percent),
        .knob("volt.syncPitch", "SYNC PITCH", 0, 48, 12),
        .knob("volt.syncEnv", "SYNC ENV", -48, 48, 24),
        .knob("volt.table", "TABLE POS", 0, 15, 2),
        .knob("volt.tableEnv", "TABLE ENV", -15, 15, 4),
        .knob("volt.fmRatio", "FM RATIO", 0.5, 12, 2, log: true),
        .knob("volt.fmDepth", "FM DEPTH", 0, 10, 2),
        .knob("volt.fmEnv", "FM ENV", -10, 10, 3),
        .knob("volt.noise", "NOISE", 0, 100, 0, .percent),
        .steps("volt.mode", "FILTER", modes, 0),
        .knob("volt.cutoff", "CUTOFF", 30, 18000, 2500, .hertz, log: true),
        .knob("volt.reso", "RESONANCE", 0, 100, 20, .percent),
        .knob("volt.envAmt", "FILTER ENV", -100, 100, 40, .percent),
        .knob("volt.keyTrack", "KEY TRACK", 0, 100, 50, .percent),
        .knob("volt.fA", "F ATTACK", 0.001, 10, 0.005, log: true),
        .knob("volt.fD", "F DECAY", 0.005, 10, 0.4, log: true),
        .knob("volt.fS", "F SUSTAIN", 0, 100, 30, .percent),
        .knob("volt.fR", "F RELEASE", 0.005, 10, 0.4, log: true),
        .knob("volt.aA", "ATTACK", 0.001, 10, 0.003, log: true),
        .knob("volt.aD", "DECAY", 0.005, 10, 0.5, log: true),
        .knob("volt.aS", "SUSTAIN", 0, 100, 80, .percent),
        .knob("volt.aR", "RELEASE", 0.005, 10, 0.3, log: true),
        .knob("volt.velocity", "VELOCITY", 0, 100, 60, .percent),
        .steps("volt.lfoShape", "LFO SHAPE", lfoShapes, 0),
        .knob("volt.lfoRate", "LFO RATE", 0.05, 30, 5, .hertz, log: true),
        .knob("volt.vibrato", "VIBRATO", 0, 100, 0, .percent),
        .knob("volt.lfoFilter", "LFO › FILTER", 0, 100, 0, .percent),
        .knob("volt.lfoShape2", "LFO › SHAPE", 0, 100, 0, .percent),
        .knob("volt.wheel", "WHEEL › VIBRATO", 0, 100, 50, .percent),
        .knob("volt.chorus", "CHORUS", 0, 100, 0, .percent)
    ]
    static let ix = KitIndex(params)
    static let common = KitCommon(ix, prefix: "volt")
    static let engine = ix["volt.engine"], shapeA = ix["volt.shapeA"], shapeB = ix["volt.shapeB"], detune = ix["volt.detune"], fine = ix["volt.fine"]
    static let mix = ix["volt.mix"], width = ix["volt.width"], syncPitch = ix["volt.syncPitch"], syncEnv = ix["volt.syncEnv"]
    static let table = ix["volt.table"], tableEnv = ix["volt.tableEnv"], fmRatio = ix["volt.fmRatio"], fmDepth = ix["volt.fmDepth"], fmEnv = ix["volt.fmEnv"]
    static let noise = ix["volt.noise"], mode = ix["volt.mode"], cutoff = ix["volt.cutoff"], reso = ix["volt.reso"]
    static let envAmt = ix["volt.envAmt"], keyTrack = ix["volt.keyTrack"]
    static let fA = ix["volt.fA"], fD = ix["volt.fD"], fS = ix["volt.fS"], fR = ix["volt.fR"]
    static let aA = ix["volt.aA"], aD = ix["volt.aD"], aS = ix["volt.aS"], aR = ix["volt.aR"], velocity = ix["volt.velocity"]
    static let lfoShape = ix["volt.lfoShape"], lfoRate = ix["volt.lfoRate"], vibrato = ix["volt.vibrato"]
    static let lfoFilter = ix["volt.lfoFilter"], lfoShapeMod = ix["volt.lfoShape2"], wheel = ix["volt.wheel"], chorus = ix["volt.chorus"]

    /// The table bank, built once (main thread, first use).
    static let bank = KitWavetable.bank(tableNames)
}

struct VoltVoice: KitVoice {
    var oscA = KitOsc(), oscB = KitOsc()
    var mod = KitOperator(), car = KitOperator()
    var filter = KitSVF()
    var fEnv = KitADSR(), aEnv = KitADSR()
    var glide = KitGlide()
    var noise = KitNoise()
    var tablePhase: Float = 0
    var vel: Float = 1
    var lfo = LFO()
    var note = 60

    init() {}
    var active: Bool { aEnv.active }

    mutating func start(note n: Int, velocity: Float, legato: Bool, _ c: KitSynthContext, _ v: KitValues) {
        note = n
        glide.start(n, legato: legato, glide: c.glide, sampleRate: c.sampleRate, always: c.glide > 0 && aEnv.active)
        let sr = Double(c.sampleRate)
        fEnv.set(attack: v[Volt.fA], decay: v[Volt.fD], sustain: v[Volt.fS] / 100, release: v[Volt.fR], sampleRate: sr)
        aEnv.set(attack: v[Volt.aA], decay: v[Volt.aD], sustain: v[Volt.aS] / 100, release: v[Volt.aR], sampleRate: sr)
        if !legato {
            vel = kitVelocity(velocity, v.f(Volt.velocity) / 100)
            fEnv.start(); aEnv.start()
            oscA.reset(); oscB.reset(phase: 0.25); mod.reset(); car.reset(); filter.reset()
            tablePhase = 0
        }
    }

    mutating func release(_ c: KitSynthContext, _ v: KitValues) {
        let sr = Double(c.sampleRate)
        fEnv.set(attack: v[Volt.fA], decay: v[Volt.fD], sustain: v[Volt.fS] / 100, release: v[Volt.fR], sampleRate: sr)
        aEnv.set(attack: v[Volt.aA], decay: v[Volt.aD], sustain: v[Volt.aS] / 100, release: v[Volt.aR], sampleRate: sr)
        fEnv.gate(false); aEnv.gate(false)
    }

    mutating func kill() { aEnv.kill(); fEnv.kill() }

    mutating func render(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, from: Int, to: Int,
                         _ c: KitSynthContext, _ v: KitValues) {
        let sr = c.sampleRate
        let engine = v.int(Volt.engine)
        let shapeA = KitOsc.Shape(rawValue: v.int(Volt.shapeA)) ?? .saw
        let shapeB = KitOsc.Shape(rawValue: v.int(Volt.shapeB)) ?? .square
        let width = v.f(Volt.width) / 100
        let mix = v.f(Volt.mix) / 100
        let bOffset = v.f(Volt.detune) + v.f(Volt.fine) / 100
        let mode = KitSVF.mode(min(v.int(Volt.mode), 2))
        let reso = v.f(Volt.reso) / 100 * 0.96
        let baseCut = v.f(Volt.cutoff)
        let envAmt = v.f(Volt.envAmt) / 100
        let key = v.f(Volt.keyTrack) / 100
        let noiseAmt = v.f(Volt.noise) / 100
        lfo.shape = LFO.Shape(rawValue: v.int(Volt.lfoShape)) ?? .sine
        lfo.set(rateHz: v[Volt.lfoRate], sampleRate: Double(sr))
        let vib = (v.f(Volt.vibrato) / 100 + c.mod * v.f(Volt.wheel) / 100) * 0.5
        let lfoCut = v.f(Volt.lfoFilter) / 100
        let lfoShapeAmt = v.f(Volt.lfoShapeMod) / 100
        let syncPitch = v.f(Volt.syncPitch), syncEnv = v.f(Volt.syncEnv)
        let tablePos = v.f(Volt.table), tableEnv = v.f(Volt.tableEnv)
        let ratio = v.f(Volt.fmRatio), depth = v.f(Volt.fmDepth), fmEnv = v.f(Volt.fmEnv)
        let bank = Volt.bank
        var i = from
        while i < to {
            let lf = lfo.next()
            let n = glide.next() + c.bend + lf * vib
            let hz = KitMath.midiHz(n)
            let inc = hz / sr
            let fe = fEnv.next()
            let ae = aEnv.next()
            var s: Float
            switch engine {
            case 1:
                let a = oscA.next(shapeA, inc: inc, width: width)
                if oscA.wrapped { oscB.sync() }
                let slave = KitMath.midiHz(n + max(0, syncPitch + syncEnv * fe)) / sr
                let b = oscB.next(.saw, inc: slave)
                s = a * (1 - mix) * 0.6 + b * (0.4 + mix * 0.6)
            case 2:
                let pos = max(0, min(15, tablePos + tableEnv * fe + lf * lfoShapeAmt * 4))
                let lvl = KitWavetable.level(inc)
                s = bank.read(pos: pos, phase: tablePhase, level: lvl)
                tablePhase += inc
                if tablePhase >= 1 { tablePhase -= 1 }
            case 3:
                let index = max(0, depth + fmEnv * fe + lf * lfoShapeAmt * 3)
                let m = mod.next(inc: inc * ratio, pm: 0) * index * 0.16
                s = car.next(inc: inc, pm: m)
            default:
                let w = max(0.05, min(0.95, width + lf * lfoShapeAmt * 0.4))
                let a = oscA.next(shapeA, inc: inc, width: w)
                let b = oscB.next(shapeB, inc: KitMath.midiHz(n + bOffset) / sr, width: w)
                s = a * (1 - mix) + b * mix
            }
            if noiseAmt > 0 { s += noise.white() * noiseAmt * 0.5 }
            if i & 7 == 0 || i == from {
                let oct = envAmt * fe * 6 + lfoCut * lf * 2 + key * (n - 60) / 12
                filter.set(cutoff: baseCut * powf(2, oct), resonance: reso, sampleRate: sr)
            }
            let y = filter.process(s, mode) * ae * vel * 0.35
            l[i] += y
            r[i] += y
            i += 1
        }
    }
}

final class VoltSynth: KitPolySynth<VoltVoice> {
    private let chorus = KitChorus()
    init() { super.init(maxVoices: 16, common: Volt.common) }
    override func prepareShared(sampleRate: Double, maximumFrames: Int) {
        chorus.prepare(sampleRate: sampleRate)
        _ = Volt.bank          // built here (main thread), never on the audio thread
    }
    override func post(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, from: Int, to: Int, _ v: KitValues) {
        chorus.process(l, r, from: from, to: to, amount: v.f(Volt.chorus) / 100)
    }
}
