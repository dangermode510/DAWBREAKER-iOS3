// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - EQ · FILTER · DISTORTION · AMPS · IMAGING · UTILITY
//
// SCULPT (4-band parametric), HERITAGE (passive-style program EQ), FOLLOW (envelope filter),
// VOWEL (formant filter), EDGE (clipper), HEAT (tape), OVER (tube drive), CRUSH (bit/rate
// crusher), AMP ROOM (amp + cab), FIELD (stereo field), SPLIT (mid/side), TEST (test tone).

final class SculptModule: ModuleBase {
    enum I { static let lowF = 0, lowG = 1, lmF = 2, lmG = 3, lmQ = 4, hmF = 5, hmG = 6, hmQ = 7, highF = 8, highG = 9, hpf = 10 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.sculpt", displayName: "SCULPT", subtitle: "4-band parametric EQ", category: .eq,
        searchTags: ["eq", "parametric", "equalizer", "shelf", "bell"],
        parameters: [.hz("sculpt.lowf", "LOW F", 30, 500, 100), .db("sculpt.lowg", "LOW", -15, 15, 0),
                     .hz("sculpt.lmf", "LO MID F", 100, 2000, 400), .db("sculpt.lmg", "LO MID", -15, 15, 0), .num("sculpt.lmq", "LM Q", 0.3, 8, 1),
                     .hz("sculpt.hmf", "HI MID F", 800, 10000, 2500), .db("sculpt.hmg", "HI MID", -15, 15, 0), .num("sculpt.hmq", "HM Q", 0.3, 8, 1),
                     .hz("sculpt.highf", "HIGH F", 2000, 18000, 8000), .db("sculpt.highg", "HIGH", -15, 15, 0),
                     .hz("sculpt.hpf", "HPF", 10, 400, 10)],
        dryWetIsCorrelated: true, make: { SculptModule(descriptor: SculptModule.descriptor) })
    private var low = DAWStereoBiquad(), lm = DAWStereoBiquad(), hm = DAWStereoBiquad(), high = DAWStereoBiquad(), hpf = DAWStereoBiquad()
    override func update() {
        low.set(.lowShelf, frequency: Double(p(I.lowF)), q: 0.707, gainDB: Double(p(I.lowG)), sampleRate: sampleRate)
        lm.set(.peak, frequency: Double(p(I.lmF)), q: Double(p(I.lmQ)), gainDB: Double(p(I.lmG)), sampleRate: sampleRate)
        hm.set(.peak, frequency: Double(p(I.hmF)), q: Double(p(I.hmQ)), gainDB: Double(p(I.hmG)), sampleRate: sampleRate)
        high.set(.highShelf, frequency: Double(p(I.highF)), q: 0.707, gainDB: Double(p(I.highG)), sampleRate: sampleRate)
        hpf.set(.highpass, frequency: Double(p(I.hpf)), q: 0.707, sampleRate: sampleRate)
    }
    override func reset() { super.reset(); low.reset(); lm.reset(); hm.reset(); high.reset(); hpf.reset() }
    override func render(_ b: StereoBlock) {
        let useHPF = p(I.hpf) > 12
        for i in 0..<b.frames {
            var l = b.left[i], r = b.right[i]
            if useHPF { l = hpf.l.process(l); r = hpf.r.process(r) }
            l = high.l.process(hm.l.process(lm.l.process(low.l.process(l))))
            r = high.r.process(hm.r.process(lm.r.process(low.r.process(r))))
            b.left[i] = l; b.right[i] = r
        }
    }
}

final class HeritageModule: ModuleBase {
    enum I { static let lowF = 0, lowBoost = 1, lowCut = 2, highF = 3, highBoost = 4, bandwidth = 5, highCut = 6 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.heritage", displayName: "HERITAGE", subtitle: "Passive program EQ", category: .eq,
        searchTags: ["pultec", "passive", "program", "vintage", "eq", "low boost"],
        parameters: [.steps("heritage.lowf", label: "LOW F", names: ["20", "30", "60", "100"], defaultIndex: 2),
                     .num("heritage.lowboost", "LOW BOOST", 0, 10, 0), .num("heritage.lowcut", "LOW ATTEN", 0, 10, 0),
                     .steps("heritage.highf", label: "HIGH F", names: ["3K", "4K", "5K", "8K", "10K", "12K", "16K"], defaultIndex: 3),
                     .num("heritage.highboost", "HIGH BOOST", 0, 10, 0), .num("heritage.bandwidth", "BANDWIDTH", 0, 10, 5),
                     .num("heritage.highcut", "HIGH ATTEN", 0, 10, 0)],
        dryWetIsCorrelated: true, make: { HeritageModule(descriptor: HeritageModule.descriptor) })
    private var lowB = DAWStereoBiquad(), lowC = DAWStereoBiquad(), highB = DAWStereoBiquad(), highC = DAWStereoBiquad()
    override func update() {
        let lf = [20.0, 30, 60, 100][step(I.lowF)]
        let hf = [3000.0, 4000, 5000, 8000, 10000, 12000, 16000][step(I.highF)]
        // The famous trick: boost and attenuate at once for the low-mid dip.
        lowB.set(.lowShelf, frequency: lf * 1.4, q: 0.6, gainDB: Double(p(I.lowBoost)) * 1.4, sampleRate: sampleRate)
        lowC.set(.lowShelf, frequency: lf * 2.6, q: 0.8, gainDB: -Double(p(I.lowCut)) * 1.2, sampleRate: sampleRate)
        let q = 0.4 + (10 - Double(p(I.bandwidth))) * 0.2
        highB.set(.peak, frequency: hf, q: q, gainDB: Double(p(I.highBoost)) * 1.5, sampleRate: sampleRate)
        highC.set(.highShelf, frequency: 10000, q: 0.7, gainDB: -Double(p(I.highCut)) * 1.6, sampleRate: sampleRate)
    }
    override func reset() { super.reset(); lowB.reset(); lowC.reset(); highB.reset(); highC.reset() }
    override func render(_ b: StereoBlock) {
        for i in 0..<b.frames {
            var l = highC.l.process(highB.l.process(lowC.l.process(lowB.l.process(b.left[i]))))
            var r = highC.r.process(highB.r.process(lowC.r.process(lowB.r.process(b.right[i]))))
            // Output transformer: a whisper of tube.
            l = Shaper.tube(l * 0.7, bias: 0.03) / 0.7; r = Shaper.tube(r * 0.7, bias: 0.03) / 0.7
            b.left[i] = l; b.right[i] = r
        }
    }
}

final class FollowModule: ModuleBase {
    enum I { static let base = 0, range = 1, sensitivity = 2, resonance = 3, mode = 4, attack = 5, release = 6 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.follow", displayName: "FOLLOW", subtitle: "Envelope filter / auto-wah", category: .filter,
        searchTags: ["envelope", "filter", "auto wah", "funk", "touch"],
        parameters: [.hz("follow.base", "BASE", 40, 2000, 200), .num("follow.range", "RANGE", 0, 5, 3), .num("follow.sens", "SENS", 0, 10, 5),
                     .num("follow.res", "RESO", 0.5, 12, 4), .steps("follow.mode", label: "MODE", names: ["LP", "BP", "HP"], defaultIndex: 0),
                     .ms("follow.attack", "ATTACK", 1, 200, 10), .ms("follow.release", "RELEASE", 10, 1000, 150)],
        dryWetIsCorrelated: true, make: { FollowModule(descriptor: FollowModule.descriptor) })
    private var filt = DAWStereoBiquad()
    private var env = DAWEnvelopeFollower()
    private var lastF: Double = 0
    override func update() { env.set(attack: Double(p(I.attack)) / 1000, release: Double(p(I.release)) / 1000, sampleRate: sampleRate) }
    override func reset() { super.reset(); filt.reset(); env.reset() }
    override func render(_ b: StereoBlock) {
        let kind: DAWBiquad.Kind = [.lowpass, .bandpass, .highpass][step(I.mode)]
        let base = Double(p(I.base)), range = Double(p(I.range)), sens = Double(p(I.sensitivity))
        let q = Double(p(I.resonance))
        var i = 0
        while i < b.frames {
            // Coefficients every 16 samples: smooth enough, cheap enough.
            let n = min(16, b.frames - i)
            var pk: Float = 0
            for k in i..<(i + n) { pk = max(pk, abs(b.left[k]), abs(b.right[k])) }
            let e = Double(env.process(pk))
            let f = min(sampleRate * 0.45, base * pow(2, range * min(1, e * sens)))
            if abs(f - lastF) > 1 { filt.set(kind, frequency: f, q: q, sampleRate: sampleRate); lastF = f }
            for k in i..<(i + n) { b.left[k] = filt.l.process(b.left[k]); b.right[k] = filt.r.process(b.right[k]) }
            i += n
        }
    }
}

final class VowelModule: ModuleBase {
    enum I { static let vowel = 0, resonance = 1, mix = 2 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.vowel", displayName: "VOWEL", subtitle: "Formant filter", category: .filter,
        searchTags: ["formant", "vowel", "talk", "filter", "vocal"],
        parameters: [.num("vowel.vowel", "VOWEL", 0, 4, 0), .num("vowel.res", "RESO", 1, 20, 8), .pct("vowel.mix", "MIX", 100)],
        dryWetIsCorrelated: true, make: { VowelModule(descriptor: VowelModule.descriptor) })
    // A E I O U formants (F1, F2, F3)
    private static let table: [[Double]] = [[730, 1090, 2440], [530, 1840, 2480], [390, 1990, 2550], [570, 840, 2410], [440, 1020, 2240]]
    private var f1 = DAWStereoBiquad(), f2 = DAWStereoBiquad(), f3 = DAWStereoBiquad()
    override func update() {
        let v = Double(p(I.vowel))
        let a = Int(floor(v)), bIdx = min(4, a + 1), t = v - Double(a)
        func f(_ k: Int) -> Double { VowelModule.table[a][k] + (VowelModule.table[bIdx][k] - VowelModule.table[a][k]) * t }
        let q = Double(p(I.resonance))
        f1.set(.bandpass, frequency: f(0), q: q, sampleRate: sampleRate)
        f2.set(.bandpass, frequency: f(1), q: q, sampleRate: sampleRate)
        f3.set(.bandpass, frequency: f(2), q: q, sampleRate: sampleRate)
    }
    override func reset() { super.reset(); f1.reset(); f2.reset(); f3.reset() }
    override func render(_ b: StereoBlock) {
        let mix = p(I.mix) / 100
        for i in 0..<b.frames {
            let l = b.left[i], r = b.right[i]
            let wl = (f1.l.process(l) + f2.l.process(l) * 0.7 + f3.l.process(l) * 0.4) * 2
            let wr = (f1.r.process(r) + f2.r.process(r) * 0.7 + f3.r.process(r) * 0.4) * 2
            b.left[i] = lerp(l, wl, mix); b.right[i] = lerp(r, wr, mix)
        }
    }
}

final class EdgeModule: ModuleBase {
    enum I { static let drive = 0, shape = 1, output = 2 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.edge", displayName: "EDGE", subtitle: "Clipper", category: .distortion,
        searchTags: ["clip", "clipper", "hard", "loud", "edge"],
        parameters: [.db("edge.drive", "DRIVE", 0, 30, 6), .pct("edge.shape", "SOFT", 30), .db("edge.output", "OUTPUT", -24, 0, -6)],
        dryWetIsCorrelated: true, make: { EdgeModule(descriptor: EdgeModule.descriptor) })
    override func render(_ b: StereoBlock) {
        let d = dbToLin(p(I.drive)), o = dbToLin(p(I.output)), soft = p(I.shape) / 100
        for i in 0..<b.frames {
            let l = b.left[i] * d, r = b.right[i] * d
            b.left[i] = lerp(max(-1, min(1, l)), Shaper.tanhFast(l), soft) * o
            b.right[i] = lerp(max(-1, min(1, r)), Shaper.tanhFast(r), soft) * o
        }
    }
}

final class HeatModule: ModuleBase {
    enum I { static let drive = 0, bias = 1, tone = 2, output = 3 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.heat", displayName: "HEAT", subtitle: "Tape saturation", category: .distortion,
        searchTags: ["tape", "saturation", "warm", "heat", "reel"],
        parameters: [.db("heat.drive", "DRIVE", 0, 24, 6), .pct("heat.bias", "BIAS", 50), .hz("heat.tone", "TONE", 2000, 20000, 12000), .db("heat.output", "OUTPUT", -24, 12, -3)],
        dryWetIsCorrelated: true, make: { HeatModule(descriptor: HeatModule.descriptor) })
    private var tone = DAWStereoBiquad(), bump = DAWStereoBiquad()
    private var dc = DCBlocker(), dc2 = DCBlocker()
    override func update() {
        tone.set(.lowpass, frequency: Double(p(I.tone)), q: 0.6, sampleRate: sampleRate)
        bump.set(.lowShelf, frequency: 90, q: 0.7, gainDB: 1.5 + Double(p(I.drive)) * 0.1, sampleRate: sampleRate)
    }
    override func reset() { super.reset(); tone.reset(); bump.reset(); dc.reset(); dc2.reset() }
    override func render(_ b: StereoBlock) {
        let d = dbToLin(p(I.drive)), o = dbToLin(p(I.output)), bias = (p(I.bias) - 50) / 100 * 0.3
        for i in 0..<b.frames {
            var l = bump.l.process(b.left[i]) * d, r = bump.r.process(b.right[i]) * d
            l = dc.process(Shaper.tape(l + bias)); r = dc2.process(Shaper.tape(r + bias))
            b.left[i] = tone.l.process(l) * o; b.right[i] = tone.r.process(r) * o
        }
    }
}

final class OverModule: ModuleBase {
    enum I { static let drive = 0, tone = 1, mode = 2, output = 3 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.over", displayName: "OVER", subtitle: "Tube overdrive / fuzz", category: .distortion,
        searchTags: ["overdrive", "tube", "fuzz", "distortion", "guitar"],
        parameters: [.num("over.drive", "DRIVE", 0, 10, 4), .hz("over.tone", "TONE", 500, 10000, 3000),
                     .steps("over.mode", label: "MODE", names: ["TUBE", "FUZZ"], defaultIndex: 0), .db("over.output", "OUTPUT", -24, 12, -6)],
        dryWetIsCorrelated: true, make: { OverModule(descriptor: OverModule.descriptor) })
    private var tone = DAWStereoBiquad(), pre = DAWStereoBiquad()
    private var dc = DCBlocker(), dc2 = DCBlocker()
    override func update() {
        tone.set(.lowpass, frequency: Double(p(I.tone)), q: 0.7, sampleRate: sampleRate)
        pre.set(.highpass, frequency: 80, q: 0.7, sampleRate: sampleRate)
    }
    override func reset() { super.reset(); tone.reset(); pre.reset(); dc.reset(); dc2.reset() }
    override func render(_ b: StereoBlock) {
        let d = 1 + p(I.drive) * p(I.drive) * 0.8, o = dbToLin(p(I.output)), fuzz = step(I.mode) == 1
        for i in 0..<b.frames {
            var l = pre.l.process(b.left[i]) * d, r = pre.r.process(b.right[i]) * d
            if fuzz { l = Shaper.fuzz(l); r = Shaper.fuzz(r) } else { l = Shaper.tube(l, bias: 0.15); r = Shaper.tube(r, bias: 0.15) }
            b.left[i] = tone.l.process(dc.process(l)) * o; b.right[i] = tone.r.process(dc2.process(r)) * o
        }
    }
}

final class CrushModule: ModuleBase {
    enum I { static let bits = 0, rate = 1, mix = 2 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.crush", displayName: "CRUSH", subtitle: "Bit & rate crusher", category: .distortion,
        searchTags: ["bitcrusher", "lofi", "crush", "sample rate", "8 bit"],
        parameters: [.num("crush.bits", "BITS", 2, 16, 12), .hz("crush.rate", "RATE", 500, 48000, 24000), .pct("crush.mix", "MIX", 100)],
        dryWetIsCorrelated: true, make: { CrushModule(descriptor: CrushModule.descriptor) })
    private var phase: Double = 0
    private var holdL: Float = 0, holdR: Float = 0
    override func render(_ b: StereoBlock) {
        let steps = powf(2, p(I.bits) - 1), inc = Double(p(I.rate)) / sampleRate, mix = p(I.mix) / 100
        for i in 0..<b.frames {
            phase += inc
            if phase >= 1 {
                phase -= 1
                holdL = (b.left[i] * steps).rounded() / steps
                holdR = (b.right[i] * steps).rounded() / steps
            }
            b.left[i] = lerp(b.left[i], holdL, mix); b.right[i] = lerp(b.right[i], holdR, mix)
        }
    }
}

final class AmpRoomModule: ModuleBase {
    enum I { static let gain = 0, bass = 1, mid = 2, treble = 3, presence = 4, cab = 5, master = 6 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.amproom", displayName: "AMP ROOM", subtitle: "Amp head + cabinet", category: .ampsAndPedals,
        searchTags: ["amp", "guitar", "cabinet", "cab", "bass amp", "pedal"],
        parameters: [.num("amp.gain", "GAIN", 0, 10, 5), .num("amp.bass", "BASS", 0, 10, 5), .num("amp.mid", "MID", 0, 10, 5),
                     .num("amp.treble", "TREBLE", 0, 10, 5), .num("amp.presence", "PRESENCE", 0, 10, 5),
                     .steps("amp.cab", label: "CAB", names: ["1x12", "2x12", "4x12", "BASS 8x10", "NONE"], defaultIndex: 2), .num("amp.master", "MASTER", 0, 10, 5)],
        dryWetIsCorrelated: true, make: { AmpRoomModule(descriptor: AmpRoomModule.descriptor) })
    private var pre = DAWStereoBiquad(), bass = DAWStereoBiquad(), mid = DAWStereoBiquad(), treble = DAWStereoBiquad(), presence = DAWStereoBiquad()
    private var cabLow = DAWStereoBiquad(), cabHigh = DAWStereoBiquad(), cabBump = DAWStereoBiquad()
    private var dc = DCBlocker(), dc2 = DCBlocker()
    override func update() {
        pre.set(.highpass, frequency: 70, q: 0.7, sampleRate: sampleRate)
        bass.set(.lowShelf, frequency: 120, q: 0.7, gainDB: Double(p(I.bass) - 5) * 2.4, sampleRate: sampleRate)
        mid.set(.peak, frequency: 700, q: 0.8, gainDB: Double(p(I.mid) - 5) * 2.4, sampleRate: sampleRate)
        treble.set(.highShelf, frequency: 2500, q: 0.7, gainDB: Double(p(I.treble) - 5) * 2.4, sampleRate: sampleRate)
        presence.set(.peak, frequency: 4500, q: 1.0, gainDB: Double(p(I.presence) - 5) * 1.6, sampleRate: sampleRate)
        let cab = step(I.cab)
        let lows: [Double] = [90, 80, 70, 40, 10], highs: [Double] = [5200, 4800, 4200, 3200, 20000], bumps: [Double] = [160, 140, 110, 70, 100]
        cabLow.set(.highpass, frequency: lows[cab], q: 0.8, sampleRate: sampleRate)
        cabHigh.set(.lowpass, frequency: highs[cab], q: 1.1, sampleRate: sampleRate)
        cabBump.set(.peak, frequency: bumps[cab], q: 1.2, gainDB: cab == 4 ? 0 : 3, sampleRate: sampleRate)
    }
    override func reset() { super.reset(); pre.reset(); bass.reset(); mid.reset(); treble.reset(); presence.reset(); cabLow.reset(); cabHigh.reset(); cabBump.reset(); dc.reset(); dc2.reset() }
    override func render(_ b: StereoBlock) {
        let g = 1 + p(I.gain) * p(I.gain) * 0.9, m = p(I.master) / 10 * 0.8
        for i in 0..<b.frames {
            var l = pre.l.process(b.left[i]) * g, r = pre.r.process(b.right[i]) * g
            l = Shaper.tube(l, bias: 0.2); r = Shaper.tube(r, bias: 0.2)                 // preamp stage
            l = treble.l.process(mid.l.process(bass.l.process(l))); r = treble.r.process(mid.r.process(bass.r.process(r)))
            l = Shaper.tanhFast(l * 1.5) ; r = Shaper.tanhFast(r * 1.5)                 // power stage
            l = presence.l.process(l); r = presence.r.process(r)
            l = cabBump.l.process(cabHigh.l.process(cabLow.l.process(l))); r = cabBump.r.process(cabHigh.r.process(cabLow.r.process(r)))
            b.left[i] = dc.process(l) * m; b.right[i] = dc2.process(r) * m
        }
    }
}

final class FieldModule: ModuleBase {
    enum I { static let width = 0, bassMono = 1, balance = 2, rotate = 3 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.field", displayName: "FIELD", subtitle: "Stereo field: width, bass mono, balance", category: .imaging,
        searchTags: ["stereo", "width", "imaging", "mono", "bass mono", "balance"],
        parameters: [.pct("field.width", "WIDTH", 100, 0, 200), .hz("field.bassmono", "BASS MONO", 20, 400, 20), .pct("field.balance", "BALANCE", 0, -100, 100), .num("field.rotate", "ROTATE", -45, 45, 0)],
        dryWetIsCorrelated: true, make: { FieldModule(descriptor: FieldModule.descriptor) })
    private var lowL = DAWBiquad(), lowR = DAWBiquad()
    override func update() { lowL.set(.lowpass, frequency: Double(p(I.bassMono)), q: 0.707, sampleRate: sampleRate); lowR = lowL }
    override func reset() { super.reset(); lowL.reset(); lowR.reset() }
    override func render(_ b: StereoBlock) {
        let w = p(I.width) / 100, monoOn = p(I.bassMono) > 25, bal = p(I.balance) / 100
        let ang = p(I.rotate) / 180 * Float.pi, c = cosf(ang), s = sinf(ang)
        let gl = bal > 0 ? 1 - bal : 1, gr = bal < 0 ? 1 + bal : 1
        for i in 0..<b.frames {
            var l = b.left[i], r = b.right[i]
            if monoOn {
                let bl = lowL.process(l), br = lowR.process(r), bm = (bl + br) * 0.5
                l = l - bl + bm; r = r - br + bm
            }
            let m = (l + r) * 0.5, sd = (l - r) * 0.5 * w
            l = m + sd; r = m - sd
            let rl = l * c - r * s, rr = l * s + r * c
            b.left[i] = rl * gl; b.right[i] = rr * gr
        }
    }
}

final class SplitModule: ModuleBase {
    enum I { static let mode = 0, midGain = 1, sideGain = 2 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.split", displayName: "SPLIT", subtitle: "Mid / side encode, decode, solo", category: .utility,
        searchTags: ["mid side", "m/s", "encode", "decode", "solo"],
        parameters: [.steps("split.mode", label: "MODE", names: ["M/S GAIN", "ENCODE", "DECODE", "SOLO MID", "SOLO SIDE"], defaultIndex: 0),
                     .db("split.mid", "MID", -24, 12, 0), .db("split.side", "SIDE", -24, 12, 0)],
        dryWetIsCorrelated: true, make: { SplitModule(descriptor: SplitModule.descriptor) })
    override func render(_ b: StereoBlock) {
        let mode = step(I.mode), gm = dbToLin(p(I.midGain)), gs = dbToLin(p(I.sideGain))
        for i in 0..<b.frames {
            let l = b.left[i], r = b.right[i]
            let m = (l + r) * 0.5 * gm, s = (l - r) * 0.5 * gs
            switch mode {
            case 1: b.left[i] = m; b.right[i] = s                      // L = mid, R = side
            case 2: b.left[i] = (l + r) * gm; b.right[i] = (l - r) * gs // from an encoded pair
            case 3: b.left[i] = m; b.right[i] = m
            case 4: b.left[i] = s; b.right[i] = -s
            default: b.left[i] = m + s; b.right[i] = m - s
            }
        }
    }
}

final class TestModule: ModuleBase {
    enum I { static let shape = 0, frequency = 1, level = 2, replace = 3 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.test", displayName: "TEST", subtitle: "Test tone / noise generator", category: .utility,
        searchTags: ["test", "tone", "sine", "noise", "pink", "generator", "calibration"],
        parameters: [.steps("test.shape", label: "SIGNAL", names: ["SINE", "SQUARE", "WHITE", "PINK"], defaultIndex: 0),
                     .hz("test.frequency", "FREQ", 20, 20000, 1000), .db("test.level", "LEVEL", -60, 0, -18), .toggle("test.replace", label: "REPLACE", defaultOn: true)],
        dryWetIsCorrelated: false, make: { TestModule(descriptor: TestModule.descriptor) })
    private var phase: Double = 0
    private var pink: [Float] = [0, 0, 0, 0, 0, 0, 0]
    override func render(_ b: StereoBlock) {
        let shape = step(I.shape), inc = Double(p(I.frequency)) / sampleRate, lvl = dbToLin(p(I.level)), replace = on(I.replace)
        for i in 0..<b.frames {
            var s: Float
            switch shape {
            case 1: s = phase < 0.5 ? 1 : -1
            case 2: s = Float.random(in: -1...1)
            case 3:
                let w = Float.random(in: -1...1)
                pink[0] = 0.99886 * pink[0] + w * 0.0555179; pink[1] = 0.99332 * pink[1] + w * 0.0750759
                pink[2] = 0.96900 * pink[2] + w * 0.1538520; pink[3] = 0.86650 * pink[3] + w * 0.3104856
                pink[4] = 0.55000 * pink[4] + w * 0.5329522; pink[5] = -0.7616 * pink[5] - w * 0.0168980
                s = (pink[0] + pink[1] + pink[2] + pink[3] + pink[4] + pink[5] + pink[6] + w * 0.5362) * 0.11
                pink[6] = w * 0.115926
            default: s = Float(sin(phase * 2 * .pi))
            }
            phase += inc; if phase >= 1 { phase -= 1 }
            s *= lvl
            if replace { b.left[i] = s; b.right[i] = s } else { b.left[i] += s; b.right[i] += s }
        }
    }
}
