// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
#if canImport(DAWNative)
import DAWNative
#endif

// MARK: - EQ · FILTER · DISTORTION · AMPS · IMAGING · UTILITY
//
// SCULPT (4-band parametric), HERITAGE (passive-style program EQ), FOLLOW (envelope filter),
// VOWEL (formant filter), EDGE (clipper), HEAT (tape), OVER (tube drive), CRUSH (bit/rate
// crusher), AMP ROOM (amp + cab), FIELD (stereo field), SPLIT (mid/side), TEST (test tone).


final class HeritageModule: ModuleBase {
    enum I { static let lowF = 0, lowBoost = 1, lowCut = 2, highF = 3, highBoost = 4, bandwidth = 5, highCut = 6 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.heritage", displayName: "HERITAGE", subtitle: "Passive program EQ", category: .eq,
        searchTags: ["passive", "program", "vintage", "eq", "low boost"],
        parameters: [.steps("heritage.lowf", label: "LOW F", names: ["20", "30", "60", "100"], defaultIndex: 2),
                     .num("heritage.lowboost", "LOW BOOST", 0, 10, 0), .num("heritage.lowcut", "LOW ATTEN", 0, 10, 0),
                     .steps("heritage.highf", label: "HIGH F", names: ["3K", "4K", "5K", "8K", "10K", "12K", "16K"], defaultIndex: 3),
                     .num("heritage.highboost", "HIGH BOOST", 0, 10, 0), .num("heritage.bandwidth", "BANDWIDTH", 0, 10, 5),
                     .num("heritage.highcut", "HIGH ATTEN", 0, 10, 0)],
        dryWetIsCorrelated: true, make: { HeritageModule(descriptor: HeritageModule.descriptor) })
    /// LOW BOOST, LOW ATTEN, HIGH BOOST, HIGH ATTEN in that order, run a block at a time in the
    /// native core.
    private let eq = DAWBiquadChain(count: 4)
    override func update() {
        let lf = [20.0, 30, 60, 100][step(I.lowF)]
        let hf = [3000.0, 4000, 5000, 8000, 10000, 12000, 16000][step(I.highF)]
        // The famous trick: boost and attenuate at once for the low-mid dip.
        eq[0].set(.lowShelf, frequency: lf * 1.4, q: 0.6, gainDB: Double(p(I.lowBoost)) * 1.4, sampleRate: sampleRate)
        eq[1].set(.lowShelf, frequency: lf * 2.6, q: 0.8, gainDB: -Double(p(I.lowCut)) * 1.2, sampleRate: sampleRate)
        let q = 0.4 + (10 - Double(p(I.bandwidth))) * 0.2
        eq[2].set(.peak, frequency: hf, q: q, gainDB: Double(p(I.highBoost)) * 1.5, sampleRate: sampleRate)
        eq[3].set(.highShelf, frequency: 10000, q: 0.7, gainDB: -Double(p(I.highCut)) * 1.6, sampleRate: sampleRate)
    }
    override func reset() { super.reset(); eq.reset() }
    override func render(_ b: StereoBlock) {
        eq.run(b.left, b.right, b.frames)
        for i in 0..<b.frames {
            // Output transformer: a whisper of tube.
            b.left[i] = Shaper.tube(b.left[i] * 0.7, bias: 0.03) / 0.7
            b.right[i] = Shaper.tube(b.right[i] * 0.7, bias: 0.03) / 0.7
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
    private var drive = GainRamp(), out = GainRamp(), softness = GainRamp()
    private let osL = Oversampler2x(), osR = Oversampler2x(), lanes = ChunkLanes(1)
    override var latencySamples: Int { Oversampler2x.latency }
    override func update() { drive.set(dbToLin(p(I.drive))); out.set(dbToLin(p(I.output))); softness.set(p(I.shape) / 100) }
    override func reset() { super.reset(); osL.reset(); osR.reset(); drive.snap(); out.snap(); softness.snap() }
    override func render(_ b: StereoBlock) {
        drive.begin(frames: b.frames); out.begin(frames: b.frames); softness.begin(frames: b.frames)
        var done = 0
        while done < b.frames {
            let n = min(Oversampler2x.chunk, b.frames - done)
            let l = b.left + done, r = b.right + done, soft = lanes[0]
            for i in 0..<n {
                let d = drive.next()
                l[i] *= d; r[i] *= d
                soft[i] = softness.next()
            }
            Oversampler2x.oversampled(osL, l, osR, r, n) { wl, wr, _ in
                daw_edge_2x(soft, wl, n); daw_edge_2x(soft, wr, n)
            }
            for i in 0..<n { let o = out.next(); l[i] *= o; r[i] *= o }
            done += n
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
    private var drive = GainRamp(), out = GainRamp(), biasRamp = GainRamp()
    override func update() {
        drive.set(dbToLin(p(I.drive))); out.set(dbToLin(p(I.output))); biasRamp.set((p(I.bias) - 50) / 100 * 0.3)
        tone.set(.lowpass, frequency: Double(p(I.tone)), q: 0.6, sampleRate: sampleRate)
        bump.set(.lowShelf, frequency: 90, q: 0.7, gainDB: 1.5 + Double(p(I.drive)) * 0.1, sampleRate: sampleRate)
    }
    override func reset() { super.reset(); tone.reset(); bump.reset(); dc.reset(); dc2.reset(); drive.snap(); out.snap(); biasRamp.snap() }
    override func render(_ b: StereoBlock) {
        drive.begin(frames: b.frames); out.begin(frames: b.frames); biasRamp.begin(frames: b.frames)
        for i in 0..<b.frames {
            let d = drive.next(), o = out.next(), bias = biasRamp.next()
            var l = bump.l.process(b.left[i]) * d, r = bump.r.process(b.right[i]) * d
            l = dc.process(Shaper.tape(l + bias)); r = dc2.process(Shaper.tape(r + bias))
            b.left[i] = tone.l.process(l) * o; b.right[i] = tone.r.process(r) * o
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
    private var gainRamp = GainRamp(), masterRamp = GainRamp()
    override func update() {
        gainRamp.set(1 + p(I.gain) * p(I.gain) * 0.9); masterRamp.set(p(I.master) / 10 * 0.8)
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
    override func reset() { super.reset(); pre.reset(); bass.reset(); mid.reset(); treble.reset(); presence.reset(); cabLow.reset(); cabHigh.reset(); cabBump.reset(); dc.reset(); dc2.reset(); gainRamp.snap(); masterRamp.snap() }
    override func render(_ b: StereoBlock) {
        gainRamp.begin(frames: b.frames); masterRamp.begin(frames: b.frames)
        for i in 0..<b.frames {
            let g = gainRamp.next(), m = masterRamp.next()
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
    private var width = GainRamp(), gainL = GainRamp(), gainR = GainRamp(), cosR = GainRamp(), sinR = GainRamp()
    override func update() {
        let bal = p(I.balance) / 100, ang = p(I.rotate) / 180 * Float.pi
        width.set(p(I.width) / 100); gainL.set(bal > 0 ? 1 - bal : 1); gainR.set(bal < 0 ? 1 + bal : 1)
        cosR.set(cosf(ang)); sinR.set(sinf(ang))
        lowL.set(.lowpass, frequency: Double(p(I.bassMono)), q: 0.707, sampleRate: sampleRate)
        lowR.set(.lowpass, frequency: Double(p(I.bassMono)), q: 0.707, sampleRate: sampleRate)   // own memory, no click
    }
    override func reset() { super.reset(); lowL.reset(); lowR.reset(); width.snap(); gainL.snap(); gainR.snap(); cosR.snap(); sinR.snap() }
    override func render(_ b: StereoBlock) {
        let monoOn = p(I.bassMono) > 25
        width.begin(frames: b.frames); gainL.begin(frames: b.frames); gainR.begin(frames: b.frames)
        cosR.begin(frames: b.frames); sinR.begin(frames: b.frames)
        for i in 0..<b.frames {
            let w = width.next(), gl = gainL.next(), gr = gainR.next(), c = cosR.next(), s = sinR.next()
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
    private var midRamp = GainRamp(), sideRamp = GainRamp()
    override func update() { midRamp.set(dbToLin(p(I.midGain))); sideRamp.set(dbToLin(p(I.sideGain))) }
    override func reset() { super.reset(); midRamp.snap(); sideRamp.snap() }
    override func render(_ b: StereoBlock) {
        let mode = step(I.mode)
        midRamp.begin(frames: b.frames); sideRamp.begin(frames: b.frames)
        for i in 0..<b.frames {
            let gm = midRamp.next(), gs = sideRamp.next()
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
    /// A generator: it sounds with nothing coming in, so it never sleeps.
    override var sleepsWhenSilent: Bool { false }
    private var rng = AudioRandom()
    override func render(_ b: StereoBlock) {
        let shape = step(I.shape), inc = Double(p(I.frequency)) / sampleRate, lvl = dbToLin(p(I.level)), replace = on(I.replace)
        for i in 0..<b.frames {
            var s: Float
            switch shape {
            case 1: s = phase < 0.5 ? 1 : -1
            case 2: s = Float.random(in: -1...1, using: &rng)
            case 3:
                let w = Float.random(in: -1...1, using: &rng)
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
