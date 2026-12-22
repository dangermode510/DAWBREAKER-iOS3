// R NATIVE, amp room (Native/AmpRoom.cpp): CABINET's microphone chain, JAZZ AMP 120's preamp and
// spring + chorus loops, and SPRING REVERB's tanks against the Swift loops they replaced, frozen
// below as they were (CabinetModule.renderFX's mic part, JazzAmpModule.renderFX,
// SpringReverbModule.renderFX, SpringTank, BBDLine, Allpass1, LFO's triangle; on DelayLine,
// DAWStereoBiquad, DAWBiquad, DAWOnePole and Glide). Both sides get the same settings, changing
// between uneven blocks; every output sample must match bit for bit.
import Foundation

// MARK: The Swift reference (as it was before the move)

private struct RefAllpass1 {
    var a: Float = 0
    private var x1: Float = 0, y1: Float = 0
    mutating func set(frequency: Double, sampleRate: Double) {
        let t = tan(Double.pi * min(frequency, sampleRate * 0.49) / sampleRate)
        a = Float((t - 1) / (t + 1))
    }
    @inline(__always) mutating func process(_ x: Float) -> Float {
        let y = a * x + x1 - a * y1
        x1 = x; y1 = y
        return y
    }
}

private struct RefSpring {
    var disp: (RefAllpass1, RefAllpass1, RefAllpass1, RefAllpass1, RefAllpass1, RefAllpass1) = (RefAllpass1(), RefAllpass1(), RefAllpass1(), RefAllpass1(), RefAllpass1(), RefAllpass1())
    let a = DelayLine(), b = DelayLine()
    var lpA = DAWOnePole(), lpB = DAWOnePole(), inHP = DAWBiquad(), outHP = DAWBiquad()
    var lenA: Float = 1, lenB: Float = 1
    var fbA: Float = 0, fbB: Float = 0
    mutating func prepare(sampleRate fs: Double) {
        a.prepare(maxSeconds: 0.08, sampleRate: fs); b.prepare(maxSeconds: 0.08, sampleRate: fs)
        disp.0.set(frequency: 900, sampleRate: fs); disp.1.set(frequency: 1100, sampleRate: fs); disp.2.set(frequency: 1400, sampleRate: fs)
        disp.3.set(frequency: 1700, sampleRate: fs); disp.4.set(frequency: 2100, sampleRate: fs); disp.5.set(frequency: 2600, sampleRate: fs)
        lpA.setLowpass(frequency: 3800, sampleRate: fs); lpB.setLowpass(frequency: 3200, sampleRate: fs)
        inHP.set(.highpass, frequency: 280, q: 0.7, sampleRate: fs); outHP.set(.highpass, frequency: 200, q: 0.7, sampleRate: fs)
        lenA = Float(0.0337 * fs); lenB = Float(0.0413 * fs)
        fbA = 0.72; fbB = 0.68
    }
    @inline(__always) mutating func process(_ x: Float, mix: Float) -> (Float, Float) {
        var v = inHP.process(x * 0.5)
        v = disp.0.process(v); v = disp.1.process(v); v = disp.2.process(v)
        v = disp.3.process(v); v = disp.4.process(v); v = disp.5.process(v)
        let oa = a.read(lenA), ob = b.read(lenB)
        a.push(Shaper.tanhFast(v + lpA.process(oa) * fbA))
        b.push(Shaper.tanhFast(v + lpB.process(ob) * fbB))
        let wetA = outHP.process(oa - ob * 0.3)
        return (wetA * mix, (ob - oa * 0.3) * mix)
    }
}

private final class RefBBD {
    let line = DelayLine()
    var inLP = DAWBiquad(), outLP = DAWBiquad()
    func prepare(maxMs: Double, bandwidthHz: Double, sampleRate: Double) {
        line.prepare(maxSeconds: maxMs / 1000 + 0.01, sampleRate: sampleRate)
        inLP.set(.lowpass, frequency: bandwidthHz, q: 0.707, sampleRate: sampleRate)
        outLP.set(.lowpass, frequency: bandwidthHz, q: 0.707, sampleRate: sampleRate)
    }
    @inline(__always) func process(_ x: Float, delay: Float) -> Float {
        let v = Shaper.tanhFast(inLP.process(x) * 0.9) / 0.9
        line.push(v)
        return outLP.process(line.read(delay))
    }
}

private final class RefCabinetMic {
    var cabFade = Glide(0)
    var micDyn = DAWStereoBiquad(), micCond = DAWStereoBiquad(), micRib = DAWStereoBiquad(), mic2 = DAWStereoBiquad()
    var wDyn = Glide(1), wCond = Glide(0), wRib = Glide(0)
    var pos = DAWStereoBiquad(), prox = DAWStereoBiquad(), lc = DAWStereoBiquad(), hc = DAWStereoBiquad(), air = DAWStereoBiquad()
    let roomL = DelayLine(), roomR = DelayLine(), offAxis = DelayLine()
    var roomLP = DAWStereoBiquad()
    var level = Glide(1), roomMix = Glide(0), polarity = Glide(1), stereoMix = Glide(0), tapScale = Glide(1)
    static let tapsL: [(Float, Float)] = [(3.1, 0.62), (7.3, 0.45), (11.9, 0.36), (17.2, 0.28), (23.5, 0.21), (31.0, 0.15)]
    static let tapsR: [(Float, Float)] = [(3.7, 0.58), (8.4, 0.47), (13.3, 0.33), (19.0, 0.26), (25.1, 0.2), (33.4, 0.14)]
    let sampleRate: Double
    init(sampleRate: Double) {
        self.sampleRate = sampleRate
        roomL.prepare(maxSeconds: 0.12, sampleRate: sampleRate); roomR.prepare(maxSeconds: 0.12, sampleRate: sampleRate)
        offAxis.prepare(maxSeconds: 0.02, sampleRate: sampleRate)
    }
    func render(_ aL: UnsafePointer<Float>, _ aR: UnsafePointer<Float>, _ bL: UnsafePointer<Float>, _ bR: UnsafePointer<Float>,
                _ outL: UnsafeMutablePointer<Float>, _ outR: UnsafeMutablePointer<Float>, _ len: Int) {
        let offD = Float(sampleRate) * 0.0003 + 1
        for j in 0..<len {
            let f = cabFade.next(0.002)
            var l = aL[j] * (1 - f) + bL[j] * f
            var r = aR[j] * (1 - f) + bR[j] * f
            l = prox.l.process(l); r = prox.r.process(r)
            let a = wDyn.next(0.002), c = wCond.next(0.002), d = wRib.next(0.002)
            l = micDyn.l.process(l) * a + micCond.l.process(l) * c + micRib.l.process(l) * d
            r = micDyn.r.process(r) * a + micCond.r.process(r) * c + micRib.r.process(r) * d
            l = pos.l.process(l); r = pos.r.process(r)
            offAxis.push(r)
            let second = mic2.r.process(offAxis.read(offD))
            let sm = stereoMix.next(Glide.switchRate)
            r += (second - r) * sm
            l = air.l.process(l); r = air.r.process(r)
            roomL.push(l); roomR.push(r)
            let ts = tapScale.next(0.0005)
            var el: Float = 0, er: Float = 0
            for t in Self.tapsL { el += roomL.read(t.0 * ts) * t.1 }
            for t in Self.tapsR { er += roomR.read(t.0 * ts) * t.1 }
            el = roomLP.l.process(el); er = roomLP.r.process(er)
            let m = roomMix.next()
            l = l + (el - l * 0.3) * m; r = r + (er - r * 0.3) * m
            let g = level.next() * polarity.next(0.002) * 1.4
            outL[j] = hc.l.process(lc.l.process(l)) * g
            outR[j] = hc.r.process(lc.r.process(r)) * g
        }
    }
}

private final class RefJazz {
    let bbdL = RefBBD(), bbdR = RefBBD()
    var phase: Float = 0, increment: Float = 0
    var spring = RefSpring()
    var volume = Glide(1), depthMs = Glide(0), verb = Glide(0)
    var vibMix = Glide(0), drive: Float = 1
    let sampleRate: Double
    init(sampleRate: Double) {
        self.sampleRate = sampleRate
        bbdL.prepare(maxMs: 20, bandwidthHz: 9000, sampleRate: sampleRate); bbdR.prepare(maxMs: 20, bandwidthHz: 9000, sampleRate: sampleRate)
        spring.prepare(sampleRate: sampleRate)
    }
    func preamp(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int) {
        for i in 0..<n {
            let g = volume.next()
            l[i] = Shaper.tanhFast(l[i] * g * drive * 0.7) / 0.7; r[i] = Shaper.tanhFast(r[i] * g * drive * 0.7) / 0.7
        }
    }
    func chorus(_ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, _ n: Int) {
        let fs = Float(sampleRate)
        for i in 0..<n {
            var l = left[i], r = right[i]
            let (vl, vr) = spring.process(l + r, mix: verb.next())
            l += vl; r += vr
            let p = phase
            phase += increment
            if phase >= 1 { phase -= 1 }
            let mod = p < 0.5 ? (p * 4 - 1) : (3 - p * 4)
            let d = depthMs.next()
            let base: Float = 5.5
            let wl = bbdL.process(l, delay: (base + mod * d) * fs / 1000)
            let wr = bbdR.process(r, delay: (base + mod * d) * fs / 1000)
            let vm = vibMix.next(0.002)
            l += (wl - l) * vm
            left[i] = l; right[i] = wr
        }
    }
}

private final class RefSpringReverb {
    var t1 = RefSpring(), t2 = RefSpring(), t3 = RefSpring()
    var tone = DAWStereoBiquad(), dripHP = DAWBiquad()
    var dwell = Glide(1), g1 = Glide(1), g2 = Glide(1), g3 = Glide(1), drip = Glide(0)
    var len = Glide(1), fb: Float = 0.7
    let sampleRate: Double
    init(sampleRate: Double) {
        self.sampleRate = sampleRate
        t1.prepare(sampleRate: sampleRate); t2.prepare(sampleRate: sampleRate); t3.prepare(sampleRate: sampleRate)
        dripHP.set(.highpass, frequency: 1800, q: 0.7, sampleRate: sampleRate)
    }
    func render(_ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, _ n: Int) -> Float {
        let fs = Float(sampleRate)
        let lenK = min(1, 1 / (0.001 * fs))
        t1.fbA = fb; t1.fbB = fb * 0.95; t2.fbA = fb * 0.97; t2.fbB = fb * 0.93; t3.fbA = fb * 0.96; t3.fbB = fb * 0.94
        var pk: Float = 0
        for i in 0..<n {
            let L = len.next(lenK)
            t1.lenA = 0.0337 * fs * L; t1.lenB = 0.0413 * fs * L
            t2.lenA = 0.0291 * fs * L; t2.lenB = 0.0467 * fs * L
            t3.lenA = 0.0383 * fs * L; t3.lenB = 0.0521 * fs * L
            let xl = left[i], xr = right[i]
            let d = dwell.next(), dr = drip.next(Glide.switchRate)
            var x = Shaper.tanhFast((xl + xr) * 0.5 * d)
            x += dripHP.process(x) * dr * 1.5
            let (a1, b1) = t1.process(x, mix: 1), (a2, b2) = t2.process(x, mix: 1), (a3, b3) = t3.process(x, mix: 1)
            let k1 = g1.next(Glide.switchRate), k2 = g2.next(Glide.switchRate), k3 = g3.next(Glide.switchRate)
            let norm = 1 / sqrtf(max(1, k1 + k2 + k3))
            let wl = (a1 * k1 + a2 * k2 + b3 * k3) * norm, wr = (b1 * k1 + b2 * k2 + a3 * k3) * norm
            let tl = tone.l.process(wl), tr = tone.r.process(wr)
            pk = max(pk, abs(tl))
            left[i] = xl + tl * 0.8
            right[i] = xr + tr * 0.8
        }
        return pk
    }
}

// MARK: The native side, set up as the modules set it up

private func cabinetState(_ fs: Double) -> DAWCabinetMic {
    var m = DAWCabinetMic(prox: DAWBiquadLanes(), micDyn: DAWBiquadLanes(), micCond: DAWBiquadLanes(),
                          micRib: DAWBiquadLanes(), pos: DAWBiquadLanes(), air: DAWBiquadLanes(),
                          roomLP: DAWBiquadLanes(), lowCut: DAWBiquadLanes(), highCut: DAWBiquadLanes(),
                          mic2: daw_biquad(), roomL: DAWDelay(), roomR: DAWDelay(), offAxis: DAWDelay(),
                          cabFade: DAWRamp(0), wDyn: DAWRamp(1), wCond: DAWRamp(0), wRib: DAWRamp(0), stereoMix: DAWRamp(0),
                          tapScale: DAWRamp(1), roomMix: DAWRamp(0), level: DAWRamp(1), polarity: DAWRamp(1),
                          offAxisDelay: Float(fs) * 0.0003 + 1)
    m.roomL.prepare(maxSeconds: 0.12, sampleRate: fs); m.roomR.prepare(maxSeconds: 0.12, sampleRate: fs)
    m.offAxis.prepare(maxSeconds: 0.02, sampleRate: fs)
    return m
}

/// The fixed and moving settings of CABINET for block `k`, on both sides.
private func settleCabinet(_ k: Int, _ m: inout DAWCabinetMic, _ ref: RefCabinetMic, _ fs: Double) {
    if k == 0 {
        m.micDyn.set(.peak, frequency: 5500, q: 1.2, gainDB: 4, sampleRate: fs); ref.micDyn.set(.peak, frequency: 5500, q: 1.2, gainDB: 4, sampleRate: fs)
        m.micCond.set(.highShelf, frequency: 9000, q: 0.7, gainDB: 2, sampleRate: fs); ref.micCond.set(.highShelf, frequency: 9000, q: 0.7, gainDB: 2, sampleRate: fs)
        m.micRib.set(.highShelf, frequency: 4500, q: 0.6, gainDB: -6, sampleRate: fs); ref.micRib.set(.highShelf, frequency: 4500, q: 0.6, gainDB: -6, sampleRate: fs)
        m.mic2.set(.highShelf, frequency: 3000, q: 0.7, gainDB: -3, sampleRate: fs); ref.mic2.set(.highShelf, frequency: 3000, q: 0.7, gainDB: -3, sampleRate: fs)
        m.roomLP.set(.lowpass, frequency: 5000, q: 0.6, sampleRate: fs); ref.roomLP.set(.lowpass, frequency: 5000, q: 0.6, sampleRate: fs)
    }
    let kind = (k / 3) % 3, dist = [0.5, 1.7, 5][k % 3], position = [0.3, 0, 1][(k / 2) % 3]
    let w: (Float, Float, Float) = (kind == 0 ? 1 : 0, kind == 1 ? 1 : 0, kind == 2 ? 1 : 0)
    m.wDyn.target = w.0; ref.wDyn.target = w.0; m.wCond.target = w.1; ref.wCond.target = w.1; m.wRib.target = w.2; ref.wRib.target = w.2
    m.pos.set(.highShelf, frequency: 2500, q: 0.7, gainDB: 2 - position * 10, sampleRate: fs)
    ref.pos.set(.highShelf, frequency: 2500, q: 0.7, gainDB: 2 - position * 10, sampleRate: fs)
    let proxMax: Double = kind == 1 ? 1.5 : (kind == 2 ? 9 : 6)
    m.prox.set(.lowShelf, frequency: 180, q: 0.7, gainDB: proxMax * max(0, 1 - (dist - 0.5) / 1.5), sampleRate: fs)
    ref.prox.set(.lowShelf, frequency: 180, q: 0.7, gainDB: proxMax * max(0, 1 - (dist - 0.5) / 1.5), sampleRate: fs)
    m.air.set(.highShelf, frequency: 7000, q: 0.7, gainDB: -(dist - 0.5) * 1.2, sampleRate: fs)
    ref.air.set(.highShelf, frequency: 7000, q: 0.7, gainDB: -(dist - 0.5) * 1.2, sampleRate: fs)
    let lc = [20.0, 120, 200][k % 3], hc = [20_000.0, 5000, 9000][(k / 4) % 3]
    m.lowCut.set(.highpass, frequency: lc, q: 0.707, sampleRate: fs); ref.lc.set(.highpass, frequency: lc, q: 0.707, sampleRate: fs)
    m.highCut.set(.lowpass, frequency: hc, q: 0.707, sampleRate: fs); ref.hc.set(.lowpass, frequency: hc, q: 0.707, sampleRate: fs)
    let ts = Float(0.6 + dist * 0.35) * Float(fs / 1000)
    m.tapScale.target = ts; ref.tapScale.target = ts
    let room = Float([15, 100, 0][(k / 5) % 3]) / 100 * Float(0.5 + dist / 5 * 0.5)
    m.roomMix.target = room; ref.roomMix.target = room
    let lv = dbToLin([0, -12, 12][k % 3]); m.level.target = lv; ref.level.target = lv
    let pol: Float = k % 7 == 3 ? -1 : 1; m.polarity.target = pol; ref.polarity.target = pol
    let st: Float = (k / 6) % 2 == 1 ? 1 : 0; m.stereoMix.target = st; ref.stereoMix.target = st
    // A CAB change crossfades to the other slot.
    let fade: Float = (k / 8) % 2 == 1 ? 1 : 0; m.cabFade.target = fade; ref.cabFade.target = fade
}

private func jazzState(_ fs: Double) -> DAWJazzAmp {
    var j = DAWJazzAmp(spring: SpringTank(), bbdL: DAWBBD(), bbdR: DAWBBD(), volume: DAWRamp(1), depthMs: DAWRamp(0),
                       verb: DAWRamp(0), vibMix: DAWRamp(0), drive: 1, lfoPhase: 0, lfoStep: 0, sampleRate: Float(fs))
    j.bbdL.prepare(maxMs: 20, bandwidthHz: 9000, sampleRate: fs); j.bbdR.prepare(maxMs: 20, bandwidthHz: 9000, sampleRate: fs)
    j.spring.prepare(sampleRate: fs)
    return j
}

private func settleJazz(_ k: Int, _ j: inout DAWJazzAmp, _ ref: RefJazz, _ fs: Double) {
    let rate = Float([0.3, 1, 0, 0.7][k % 4])
    let inc = Float(0.1 * pow(80, Double(rate)) / fs)
    j.lfoStep = inc; ref.increment = inc
    let depth = Float([0.5, 1, 0][k % 3]) * 3.2, verb = Float([0.2, 1, 0][(k / 2) % 3]) * 0.6
    j.depthMs.target = depth; ref.depthMs.target = depth; j.verb.target = verb; ref.verb.target = verb
    let v = Float([0.5, 1, 0.1][(k / 3) % 3])
    j.volume.target = dbToLin(v * 30 - 18); ref.volume.target = dbToLin(v * 30 - 18)
    j.drive = 1 + v * v * 1.5; ref.drive = 1 + v * v * 1.5
    let vib: Float = (k / 5) % 2 == 1 ? 1 : 0
    j.vibMix.target = vib; ref.vibMix.target = vib
}

private func springState(_ fs: Double) -> DAWSpringReverb {
    var s = DAWSpringReverb(t1: SpringTank(), t2: SpringTank(), t3: SpringTank(), tone: daw_stereo_biquad(), dripHP: daw_biquad(),
                            dwell: DAWRamp(1), g1: DAWRamp(1), g2: DAWRamp(1), g3: DAWRamp(1), drip: DAWRamp(0), len: DAWRamp(1),
                            lenK: min(1, 1 / (0.001 * Float(fs))), sampleRate: Float(fs))
    s.t1.prepare(sampleRate: fs); s.t2.prepare(sampleRate: fs); s.t3.prepare(sampleRate: fs)
    s.dripHP.set(.highpass, frequency: 1800, q: 0.7, sampleRate: fs)
    return s
}

private func settleSpring(_ k: Int, _ s: inout DAWSpringReverb, _ ref: RefSpringReverb, _ fs: Double) {
    let dwell = 0.3 + Float([0.5, 1, 0][k % 3]) * 2.5
    s.dwell.target = dwell; ref.dwell.target = dwell
    let fb = 0.6 + Float([0.5, 1, 0.2][(k / 2) % 3]) * 0.37
    s.t1.fbA = fb; s.t1.fbB = fb * 0.95; s.t2.fbA = fb * 0.97; s.t2.fbB = fb * 0.93; s.t3.fbA = fb * 0.96; s.t3.fbB = fb * 0.94
    ref.fb = fb
    let len = 1.3 - Float([0.5, 1, 0][(k / 3) % 3]) * 0.6
    s.len.target = len; ref.len.target = len
    let n = (k / 4) % 3
    s.g2.target = n >= 1 ? 1 : 0; ref.g2.target = n >= 1 ? 1 : 0; s.g3.target = n >= 2 ? 1 : 0; ref.g3.target = n >= 2 ? 1 : 0
    let drip: Float = k % 5 == 2 ? 1 : 0; s.drip.target = drip; ref.drip.target = drip
    let tone = Double((Float([0.5, 1, 0][k % 3]) - 0.5) * 18)
    s.tone.set(.highShelf, frequency: 2500, q: 0.7, gainDB: tone, sampleRate: fs); ref.tone.set(.highShelf, frequency: 2500, q: 0.7, gainDB: tone, sampleRate: fs)
}

// MARK: Checks

func ampRoomChecks() {
    let fresh = DAWStereoBiquad()
    for (name, left, right) in signals() {
        for fs in [44_100.0, 48_000, 96_000] {
            // CABINET: slot A is the input, slot B the input through another speaker-like filter.
            var m = cabinetState(fs)
            let ref = RefCabinetMic(sampleRate: fs)
            var other = fresh
            other.set(.lowpass, frequency: 3000, q: 0.9, sampleRate: fs)
            let bL = left.map { other.l.process($0) }, bR = right.map { other.r.process($0) }
            var outN = [Float](repeating: 0, count: left.count), outNR = outN, outS = outN, outSR = outN
            var at = 0, k = 0, first = -1
            while at < left.count && first < 0 {
                let n = min(blockSizes[k % blockSizes.count], left.count - at)
                settleCabinet(k, &m, ref, fs)
                left.withUnsafeBufferPointer { aL in right.withUnsafeBufferPointer { aR in bL.withUnsafeBufferPointer { b1 in bR.withUnsafeBufferPointer { b2 in
                    outN.withUnsafeMutableBufferPointer { o1 in outNR.withUnsafeMutableBufferPointer { o2 in
                        daw_cabinet_mic_run(&m, aL.baseAddress! + at, aR.baseAddress! + at, b1.baseAddress! + at, b2.baseAddress! + at,
                                            o1.baseAddress! + at, o2.baseAddress! + at, n)
                    } }
                    outS.withUnsafeMutableBufferPointer { o1 in outSR.withUnsafeMutableBufferPointer { o2 in
                        ref.render(aL.baseAddress! + at, aR.baseAddress! + at, b1.baseAddress! + at, b2.baseAddress! + at,
                                   o1.baseAddress! + at, o2.baseAddress! + at, n)
                    } }
                } } } }
                for i in at..<(at + n) where outN[i].bitPattern != outS[i].bitPattern || outNR[i].bitPattern != outSR[i].bitPattern { first = i; break }
                at += n; k += 1
            }
            check(first < 0, "CABINET mic chain \(name) at \(Int(fs)) Hz, mics, distance, room, stereo, polarity and slot fade moving: C++ bit-identical to the Swift" + (first < 0 ? "" : " (first difference at frame \(first))"))
            m.roomL.free(); m.roomR.free(); m.offAxis.free()

            // JAZZ AMP: preamp, then (the EQ is a biquad chain, checked with the filters) the chorus.
            for (gname, gain) in [("", Float(1)), (" ×8", Float(8))] {
                var j = jazzState(fs)
                let rj = RefJazz(sampleRate: fs)
                let at2 = agreeStereo(left.map { $0 * gain }, right.map { $0 * gain }, settle: { k in settleJazz(k, &j, rj, fs) },
                                      native: { l, r, n in daw_jazz_preamp_run(&j, l, r, n); daw_jazz_chorus_run(&j, l, r, n) },
                                      reference: { l, r, n in rj.preamp(l, r, n); rj.chorus(l, r, n) })
                check(at2 < 0, "JAZZ AMP 120 \(name)\(gname) at \(Int(fs)) Hz, volume, chorus, vibrato and spring moving: C++ bit-identical to the Swift" + (at2 < 0 ? "" : " (first difference at frame \(at2))"))
                j.spring.free(); j.bbdL.free(); j.bbdR.free()
            }

            // SPRING REVERB, with the block's peak.
            var s = springState(fs)
            let rs = RefSpringReverb(sampleRate: fs)
            var peaksAgree = true
            let at3 = agreeStereo(left, right, settle: { k in settleSpring(k, &s, rs, fs) },
                                  native: { l, r, n in
                                      // The reference runs second and compares its peak with this one.
                                      lastPeak = daw_spring_reverb_run(&s, l, r, n)
                                  },
                                  reference: { l, r, n in if rs.render(l, r, n).bitPattern != lastPeak.bitPattern { peaksAgree = false } })
            check(at3 < 0 && peaksAgree, "SPRING REVERB \(name) at \(Int(fs)) Hz, dwell, decay, tension, springs, drip and tone moving: C++ bit-identical to the Swift, peaks too" + (at3 < 0 ? "" : " (first difference at frame \(at3))"))
            s.t1.free(); s.t2.free(); s.t3.free()
        }
    }

    // Timings at 48 kHz, settings mid-travel.
    var m = cabinetState(48_000)
    let ref = RefCabinetMic(sampleRate: 48_000)
    settleCabinet(0, &m, ref, 48_000); settleCabinet(7, &m, ref, 48_000)
    let slotB = UnsafeMutablePointer<Float>.allocate(capacity: 512)
    slotB.initialize(repeating: 0.1, count: 512)
    let out = UnsafeMutablePointer<Float>.allocate(capacity: 512)
    let (cs, cn) = raceStereo({ l, r, n in ref.render(l, r, slotB, slotB + 256, out, out + 256, n) },
                              { l, r, n in daw_cabinet_mic_run(&m, l, r, slotB, slotB + 256, out, out + 256, n) })
    print(String(format: "CABINET mic chain, %% of one core at 48 kHz: Swift %.3f %%, C++ %.3f %%", cs, cn))
    check(cn <= cs * 1.02, "CABINET mic chain: C++ no slower than the Swift it replaces")
    var j = jazzState(48_000)
    let rj = RefJazz(sampleRate: 48_000)
    settleJazz(0, &j, rj, 48_000)
    let (js, jn) = raceStereo({ l, r, n in rj.preamp(l, r, n); rj.chorus(l, r, n) },
                              { l, r, n in daw_jazz_preamp_run(&j, l, r, n); daw_jazz_chorus_run(&j, l, r, n) })
    print(String(format: "JAZZ AMP 120 loops, %% of one core at 48 kHz: Swift %.3f %%, C++ %.3f %%", js, jn))
    check(jn <= js * 1.02, "JAZZ AMP 120: C++ no slower than the Swift it replaces")
    var s = springState(48_000)
    let rs = RefSpringReverb(sampleRate: 48_000)
    settleSpring(4, &s, rs, 48_000)
    let (ss, sn) = raceStereo({ l, r, n in _ = rs.render(l, r, n) }, { l, r, n in _ = daw_spring_reverb_run(&s, l, r, n) })
    print(String(format: "SPRING REVERB, three springs, %% of one core at 48 kHz: Swift %.3f %%, C++ %.3f %%", ss, sn))
    check(sn <= ss * 1.02, "SPRING REVERB: C++ no slower than the Swift it replaces")
}

/// The native side's last block peak (SPRING REVERB), compared when the reference renders.
private var lastPeak: Float = 0
