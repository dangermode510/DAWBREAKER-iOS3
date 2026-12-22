// R NATIVE, delays (Native/Delays.cpp): DIGITAL DELAY's, TAPE ECHO's, REVERSE's and ECHO's sample
// loops against the Swift loops they replaced, frozen below as they were (DigitalDelayModule,
// TapeEchoUnitModule, ReverseModule and EchoModule's render before the move, ReverseReader, on
// DelayLine, CrossfadeTap, DAWStereoBiquad, DAWBiquad, DAWOnePole, GainRamp and Glide). Both sides get the same settings, changing between uneven blocks (times
// jumping so the taps crossfade, feedback near the top, filters, wow and flutter); every output
// sample must match bit for bit.
import Foundation

// MARK: The Swift reference (as it was before the move)

private final class RefDigital {
    let dl = DelayLine(), dr = DelayLine()
    var lc = DAWStereoBiquad(), hc = DAWStereoBiquad()
    var tL = CrossfadeTap(), tR = CrossfadeTap(), fb = Glide(0.4), width = Glide(0.5), outG = Glide(1)
    let sampleRate: Double
    init(sampleRate: Double) {
        self.sampleRate = sampleRate
        dl.prepare(maxSeconds: 5.1, sampleRate: sampleRate); dr.prepare(maxSeconds: 5.1, sampleRate: sampleRate)
    }
    func render(_ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, _ n: Int) {
        for i in 0..<n {
            let a = tL.read(dl, sampleRate: sampleRate), c = tR.read(dr, sampleRate: sampleRate)
            let f = fb.next(), w = width.next() * 0.5, g = outG.next()
            let xl = left[i], xr = right[i]
            let rl = hc.l.process(lc.l.process(a)), rr = hc.r.process(lc.r.process(c))
            let ml = rl * (1 - w) + rr * w, mr = rr * (1 - w) + rl * w
            dl.push(xl + Shaper.tanhFast(ml * f))
            dr.push(xr + Shaper.tanhFast(mr * f))
            left[i] = (xl + a * 0.7) * g
            right[i] = (xr + c * 0.7) * g
        }
    }
}

private final class RefTape {
    let line = DelayLine()
    var time = Glide(18000)
    var fb = Glide(0.4), rec = Glide(1), wow = Glide(0), flut = Glide(0), echo = Glide(1), outG = Glide(1)
    var toneLP = DAWBiquad(), headBump = DAWBiquad(), loopHP = DAWBiquad()
    var wowPh: Float = 0, flPh: Float = 0, noise = AudioRandom(seed: 0x7E57), drift: Float = 0
    var last: Float = 0
    let sampleRate: Double
    init(sampleRate: Double) {
        self.sampleRate = sampleRate
        line.prepare(maxSeconds: 4.3, sampleRate: sampleRate)
        headBump.set(.peak, frequency: 110, q: 0.9, gainDB: 2.5, sampleRate: sampleRate)
        loopHP.set(.highpass, frequency: 90, q: 0.6, sampleRate: sampleRate)
    }
    func render(_ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, _ n: Int) {
        let fs = Float(sampleRate)
        let wowInc = 0.7 / fs, flInc = 6.5 / fs
        for i in 0..<n {
            let t = time.next(0.00012)
            wowPh += wowInc; if wowPh >= 1 { wowPh -= 1 }
            flPh += flInc; if flPh >= 1 { flPh -= 1 }
            drift += (noise.bipolar() - drift) * 0.0005
            let w = wow.next(), fl = flut.next()
            let mod = 1 + w * 0.006 * (sinf(wowPh * 2 * .pi) + drift * 2) + fl * 0.0015 * sinf(flPh * 2 * .pi)
            let play = line.read(t * mod)
            let r = rec.next(), f = fb.next(), e = echo.next(Glide.switchRate), g = outG.next()
            let xl = left[i], xr = right[i]
            let into = (xl + xr) * 0.5 * e + last * f
            let taped = Shaper.tanhFast(into * r) / r * 1.2
            line.push(taped)
            let played = toneLP.process(play)
            let out = headBump.process(played)
            last = loopHP.process(played)
            let wet = out * e
            left[i] = (xl + wet) * g
            right[i] = (xr + wet) * g
        }
    }
}


private final class RefReverseReader {
    let line = DelayLine()
    var posA: Float = 0, lenA: Float = 4800, posB: Float = 2400, lenB: Float = 4800
    var lengthTarget: Float = 4800
    var fade: Float = 0.25
    func prepare(maxSeconds: Double, sampleRate: Double) { line.prepare(maxSeconds: maxSeconds * 2 + 0.05, sampleRate: sampleRate) }
    func reset() { line.reset(); posA = 0; lenA = max(64, lengthTarget); lenB = lenA; posB = lenA * 0.5 }
    @inline(__always) private func w(_ p: Float, _ len: Float, _ f: Float) -> Float {
        let t = p / len
        return t < f ? t / f : (t > 1 - f ? (1 - t) / f : 1)
    }
    @inline(__always) func process(_ x: Float, frozen: Bool) -> Float {
        if !frozen { line.push(x) }
        posA += 1
        if posA >= lenA { posA = 0; lenA = max(64, lengthTarget) }
        posB += 1
        if posB >= lenB { posB = 0; lenB = max(64, lengthTarget) }
        let a = line.read(1 + 2 * posA), b = line.read(1 + 2 * posB)
        let f = max(0.02, fade)
        let wa = w(posA, lenA, f), wb = w(posB, lenB, f)
        return (a * wa + b * wb) / max(0.5, wa + wb)
    }
}

private final class RefReverse {
    let rl = RefReverseReader(), rr = RefReverseReader()
    var split = DAWOnePole(), splitR = DAWOnePole()
    var fb = Glide(0.25), lo = Glide(1), hi = Glide(1), outG = Glide(1)
    var lastL: Float = 0, lastR: Float = 0
    var freeze = false
    init(sampleRate: Double) {
        rl.prepare(maxSeconds: 4.1, sampleRate: sampleRate); rr.prepare(maxSeconds: 4.1, sampleRate: sampleRate)
        split.setLowpass(frequency: 900, sampleRate: sampleRate); splitR.setLowpass(frequency: 900, sampleRate: sampleRate)
        rl.reset(); rr.reset()
    }
    func render(_ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, _ n: Int) {
        for i in 0..<n {
            let f = fb.next(), l = lo.next(), h = hi.next(), g = outG.next()
            let xl = left[i], xr = right[i]
            var wl = rl.process(xl + lastL * f, frozen: freeze)
            var wr = rr.process(xr + lastR * f, frozen: freeze)
            lastL = wl; lastR = wr
            let al = split.process(wl), ar = splitR.process(wr)
            wl = al * l + (wl - al) * h; wr = ar * l + (wr - ar) * h
            left[i] = (xl + wl) * g
            right[i] = (xr + wr) * g
        }
    }
}

private final class RefEcho {
    let dl = DelayLine(), dr = DelayLine()
    var tone = DAWStereoBiquad()
    var tapL = CrossfadeTap(), tapR = CrossfadeTap(), fbRamp = GainRamp(), mixRamp = GainRamp()
    var pp = false
    let sampleRate: Double
    init(sampleRate: Double) {
        self.sampleRate = sampleRate
        dl.prepare(maxSeconds: 2.2, sampleRate: sampleRate); dr.prepare(maxSeconds: 2.2, sampleRate: sampleRate)
    }
    func render(_ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, _ n: Int) {
        fbRamp.begin(frames: n); mixRamp.begin(frames: n)
        for i in 0..<n {
            let fb = fbRamp.next(), mix = mixRamp.next()
            let tl = tone.l.process(tapL.read(dl, sampleRate: sampleRate)), tr = tone.r.process(tapR.read(dr, sampleRate: sampleRate))
            let l = left[i], r = right[i]
            if pp {
                dl.push((l + r) * 0.5 + tr * fb); dr.push(tl * fb)
            } else {
                dl.push(l + tl * fb); dr.push(r + tr * fb)
            }
            left[i] = lerp(l, tl, mix); right[i] = lerp(r, tr, mix)
        }
    }
}

// MARK: Checks

private func digitalState(_ fs: Double) -> DAWDigitalDelay {
    var d = DAWDigitalDelay(left: DAWDelay(), right: DAWDelay(), tapLeft: CrossfadeTap(), tapRight: CrossfadeTap(),
                            lowCut: DAWBiquadLanes(), highCut: DAWBiquadLanes(), feedback: DAWRamp(value: 0.4, target: 0.4),
                            width: DAWRamp(value: 0.5, target: 0.5), output: DAWRamp(value: 1, target: 1), fadeStep: CrossfadeTap.fadeStep(sampleRate: fs))
    d.left.prepare(maxSeconds: 5.1, sampleRate: fs); d.right.prepare(maxSeconds: 5.1, sampleRate: fs)
    return d
}

private func reverseState(_ fs: Double) -> DAWReverse {
    var v = DAWReverse(l: ReverseReader(), r: ReverseReader(), splitL: daw_onepole(), splitR: daw_onepole(),
                       feedback: DAWRamp(0.25), low: DAWRamp(1), high: DAWRamp(1), output: DAWRamp(1), lastL: 0, lastR: 0, freeze: false)
    v.l.prepare(maxSeconds: 4.1, sampleRate: fs); v.r.prepare(maxSeconds: 4.1, sampleRate: fs)
    v.splitL.setLowpass(frequency: 900, sampleRate: fs); v.splitR.setLowpass(frequency: 900, sampleRate: fs)
    v.l.reset(); v.r.reset()
    return v
}

private func settleReverse(_ k: Int, _ v: inout DAWReverse, _ ref: RefReverse, _ fs: Double) {
    let len = Float([0.25, 0.06, 1.2, 0.0005][(k / 3) % 4] * fs)
    v.l.lengthTarget = len; v.r.lengthTarget = len; ref.rl.lengthTarget = len; ref.rr.lengthTarget = len
    let f = Float([0.25, 0, 0.5][k % 3]) * 0.5
    v.l.fade = f; v.r.fade = f; ref.rl.fade = f; ref.rr.fade = f
    let fb = Float([0.25, 1, 0][k % 3]) * 0.9
    v.feedback.target = fb; ref.fb.target = fb
    let t = Float([0, 12, -12, 5][k % 4]) / 12
    v.low.target = dbToLin(-t * 6); ref.lo.target = dbToLin(-t * 6); v.high.target = dbToLin(t * 6); ref.hi.target = dbToLin(t * 6)
    let g = dbToLin([0, -12, 12][(k / 2) % 3]); v.output.target = g; ref.outG.target = g
    let frz = (k / 7) % 2 == 1; v.freeze = frz; ref.freeze = frz
}

private func echoState(_ fs: Double) -> DAWEcho {
    var e = DAWEcho(left: DAWDelay(), right: DAWDelay(), tapLeft: CrossfadeTap(), tapRight: CrossfadeTap(),
                    tone: daw_stereo_biquad(), feedback: GainRamp(), mix: GainRamp(), fadeStep: CrossfadeTap.fadeStep(sampleRate: fs), pingPong: false)
    e.left.prepare(maxSeconds: 2.2, sampleRate: fs); e.right.prepare(maxSeconds: 2.2, sampleRate: fs)
    return e
}

private func settleEcho(_ k: Int, _ e: inout DAWEcho, _ ref: RefEcho, _ fs: Double) {
    let d = Float(min(2.0, [0.375, 0.001, 2, 0.5][(k / 2) % 4]) * fs)
    e.tapLeft.set(d, sampleRate: fs); e.tapRight.set(d, sampleRate: fs); ref.tapL.set(d, sampleRate: fs); ref.tapR.set(d, sampleRate: fs)
    let fb = Float([0.35, 0.95, 0][k % 3]), mix = MixLaw.wet(Float([0.35, 1, 0][(k / 3) % 3]))
    e.feedback.set(fb); ref.fbRamp.set(fb); e.mix.set(mix); ref.mixRamp.set(mix)
    let tone = [6000.0, 500, 20_000][k % 3]
    e.tone.set(.lowpass, frequency: tone, q: 0.6, sampleRate: fs); ref.tone.set(.lowpass, frequency: tone, q: 0.6, sampleRate: fs)
    let pp = (k / 5) % 2 == 1; e.pingPong = pp; ref.pp = pp
}

private func tapeState(_ fs: Double) -> DAWTapeEcho {
    var t = DAWTapeEcho(line: DAWDelay(), tone: daw_biquad(), headBump: daw_biquad(), loopHP: daw_biquad(),
                        time: DAWRamp(value: 18000, target: 18000), feedback: DAWRamp(value: 0.4, target: 0.4),
                        record: DAWRamp(value: 1, target: 1), wow: DAWRamp(value: 0, target: 0), flutter: DAWRamp(value: 0, target: 0),
                        echo: DAWRamp(value: 1, target: 1), output: DAWRamp(value: 1, target: 1),
                        wowPhase: 0, flutterPhase: 0, drift: 0, last: 0, wowStep: 0.7 / Float(fs), flutterStep: 6.5 / Float(fs),
                        noise: AudioRandom(seed: 0x7E57).state)
    t.line.prepare(maxSeconds: 4.3, sampleRate: fs)
    t.headBump.set(.peak, frequency: 110, q: 0.9, gainDB: 2.5, sampleRate: fs)
    t.loopHP.set(.highpass, frequency: 90, q: 0.6, sampleRate: fs)
    return t
}

func delayChecks() {
    for (name, left, right) in signals() {
        for fs in [44_100.0, 48_000, 96_000] {
            var d = digitalState(fs)
            let ref = RefDigital(sampleRate: fs)
            let at = agreeStereo(left, right, settle: { k in
                // Times jump every few blocks (crossfades, some landing while a newer time waits).
                let tl = Float([0.02, 0.375, 0.5, 0.021, 1.2][(k / 2) % 5] * fs), tr = Float([0.5, 0.02, 0.75, 0.3][(k / 3) % 4] * fs)
                d.tapLeft.set(tl, sampleRate: fs); ref.tL.set(tl, sampleRate: fs)
                d.tapRight.set(tr, sampleRate: fs); ref.tR.set(tr, sampleRate: fs)
                let f = [0.98, 0.4, 0.9][k % 3], w = [0.5, 1, 0][k % 3], g = k % 7 == 3 ? 0 : 1.2
                d.feedback.target = Float(f); ref.fb.target = Float(f)
                d.width.target = Float(w); ref.width.target = Float(w)
                d.output.target = Float(g); ref.outG.target = Float(g)
                let lc = [80.0, 640, 20][k % 3], hc = [8000.0, 1000, 20000][k % 3]
                d.lowCut.set(.highpass, frequency: lc, q: 0.707, sampleRate: fs); ref.lc.set(.highpass, frequency: lc, q: 0.707, sampleRate: fs)
                d.highCut.set(.lowpass, frequency: hc, q: 0.707, sampleRate: fs); ref.hc.set(.lowpass, frequency: hc, q: 0.707, sampleRate: fs)
            }, native: { l, r, n in daw_digital_delay_run(&d, l, r, n) }, reference: { l, r, n in ref.render(l, r, n) })
            check(at < 0, "DIGITAL DELAY \(name) at \(Int(fs)) Hz, times jumping, filters and feedback moving: C++ bit-identical to the Swift" + (at < 0 ? "" : " (first difference at frame \(at))"))
            d.left.free(); d.right.free()

            var t = tapeState(fs)
            let rt = RefTape(sampleRate: fs)
            let at2 = agreeStereo(left, right, settle: { k in
                let time = Float([0.375, 0.06, 2.4, 4][(k / 4) % 4] * fs)
                t.time.target = time; rt.time.target = time
                let f = [0.4, 0.95, 0.7][k % 3], rec = [1.0, 3, 0.4][k % 3], w = [0.2, 1, 0][k % 3], fl = [0.2, 0, 1][k % 3]
                t.feedback.target = Float(f); rt.fb.target = Float(f)
                t.record.target = Float(rec); rt.rec.target = Float(rec)
                t.wow.target = Float(w); rt.wow.target = Float(w); t.flutter.target = Float(fl); rt.flut.target = Float(fl)
                let echo: Float = k % 9 == 4 ? 0 : 1
                t.echo.target = echo; rt.echo.target = echo
                let tone = 1500 * pow(8, Double(k % 5) / 4)
                t.tone.set(.lowpass, frequency: tone, q: 0.6, sampleRate: fs); rt.toneLP.set(.lowpass, frequency: tone, q: 0.6, sampleRate: fs)
            }, native: { l, r, n in daw_tape_echo_run(&t, l, r, n) }, reference: { l, r, n in rt.render(l, r, n) })
            check(at2 < 0, "TAPE ECHO \(name) at \(Int(fs)) Hz, time, feedback, record, wow, flutter, tone and echo moving: C++ bit-identical to the Swift" + (at2 < 0 ? "" : " (first difference at frame \(at2))"))
            t.line.free()

            var v = reverseState(fs)
            let rv = RefReverse(sampleRate: fs)
            var progressAgrees = true
            let at3 = agreeStereo(left, right, settle: { k in settleReverse(k, &v, rv, fs) },
                                  native: { l, r, n in daw_reverse_run(&v, l, r, n) },
                                  reference: { l, r, n in
                                      rv.render(l, r, n)
                                      if v.l.progress.bitPattern != (rv.rl.posA / max(rv.rl.lenA, 1)).bitPattern { progressAgrees = false }
                                  })
            check(at3 < 0 && progressAgrees, "REVERSE \(name) at \(Int(fs)) Hz, window, crossfade, feedback, tone, output and freeze moving: C++ bit-identical to the Swift, play head too" + (at3 < 0 ? "" : " (first difference at frame \(at3))"))
            v.l.free(); v.r.free()

            var e = echoState(fs)
            let re = RefEcho(sampleRate: fs)
            let at4 = agreeStereo(left, right, settle: { k in settleEcho(k, &e, re, fs) },
                                  native: { l, r, n in e.feedback.begin(frames: n); e.mix.begin(frames: n); daw_echo_run(&e, l, r, n) },
                                  reference: { l, r, n in re.render(l, r, n) })
            check(at4 < 0, "ECHO \(name) at \(Int(fs)) Hz, time jumping, feedback, mix, tone and ping pong moving: C++ bit-identical to the Swift" + (at4 < 0 ? "" : " (first difference at frame \(at4))"))
            e.left.free(); e.right.free()
        }
    }

    var d = digitalState(48_000)
    let ref = RefDigital(sampleRate: 48_000)
    d.tapLeft.set(18_000, sampleRate: 48_000); ref.tL.set(18_000, sampleRate: 48_000)
    d.tapRight.set(24_000, sampleRate: 48_000); ref.tR.set(24_000, sampleRate: 48_000)
    d.lowCut.set(.highpass, frequency: 80, q: 0.707, sampleRate: 48_000); ref.lc.set(.highpass, frequency: 80, q: 0.707, sampleRate: 48_000)
    d.highCut.set(.lowpass, frequency: 8000, q: 0.707, sampleRate: 48_000); ref.hc.set(.lowpass, frequency: 8000, q: 0.707, sampleRate: 48_000)
    let (ds, dn) = raceStereo({ l, r, n in ref.render(l, r, n) }, { l, r, n in daw_digital_delay_run(&d, l, r, n) })
    print(String(format: "DIGITAL DELAY loop, %% of one core at 48 kHz: Swift %.3f %%, C++ %.3f %%", ds, dn))
    check(dn <= ds * 1.02, "DIGITAL DELAY: C++ no slower than the Swift it replaces")
    var t = tapeState(48_000)
    let rt = RefTape(sampleRate: 48_000)
    t.wow.target = 0.2; rt.wow.target = 0.2; t.flutter.target = 0.2; rt.flut.target = 0.2
    t.tone.set(.lowpass, frequency: 6000, q: 0.6, sampleRate: 48_000); rt.toneLP.set(.lowpass, frequency: 6000, q: 0.6, sampleRate: 48_000)
    let (ts, tn) = raceStereo({ l, r, n in rt.render(l, r, n) }, { l, r, n in daw_tape_echo_run(&t, l, r, n) })
    print(String(format: "TAPE ECHO loop, %% of one core at 48 kHz: Swift %.3f %%, C++ %.3f %%", ts, tn))
    check(tn <= ts * 1.02, "TAPE ECHO: C++ no slower than the Swift it replaces")
    var v = reverseState(48_000)
    let rv = RefReverse(sampleRate: 48_000)
    settleReverse(0, &v, rv, 48_000)
    let (vs, vn) = raceStereo({ l, r, n in rv.render(l, r, n) }, { l, r, n in daw_reverse_run(&v, l, r, n) })
    print(String(format: "REVERSE loop, %% of one core at 48 kHz: Swift %.3f %%, C++ %.3f %%", vs, vn))
    check(vn <= vs * 1.02, "REVERSE: C++ no slower than the Swift it replaces")
    var e = echoState(48_000)
    let re = RefEcho(sampleRate: 48_000)
    settleEcho(0, &e, re, 48_000)
    let (es, en) = raceStereo({ l, r, n in re.render(l, r, n) },
                              { l, r, n in e.feedback.begin(frames: n); e.mix.begin(frames: n); daw_echo_run(&e, l, r, n) })
    print(String(format: "ECHO loop, %% of one core at 48 kHz: Swift %.3f %%, C++ %.3f %%", es, en))
    check(en <= es * 1.02, "ECHO: C++ no slower than the Swift it replaces")
}
