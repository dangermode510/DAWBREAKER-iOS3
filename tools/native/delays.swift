// R NATIVE, delays (Native/Delays.cpp): DIGITAL DELAY's and TAPE ECHO's sample loops against the
// Swift loops they replaced, frozen below as they were (DigitalDelayModule.renderFX and
// TapeEchoUnitModule.renderFX before the move, on DelayLine, CrossfadeTap, DAWStereoBiquad,
// DAWBiquad and Glide). Both sides get the same settings, changing between uneven blocks (times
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

// MARK: Checks

/// Runs `native` and `reference` over the signal in uneven blocks, `settle(k)` before block `k`;
/// the first frame where they differ, or −1.
private func agree(_ left: [Float], _ right: [Float], settle: (Int) -> Void,
                   native: (UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>, Int) -> Void,
                   reference: (UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>, Int) -> Void) -> Int {
    var l = left, r = right, rl = left, rr = right
    var at = 0, k = 0
    while at < left.count {
        let n = min(blockSizes[k % blockSizes.count], left.count - at)
        settle(k)
        l.withUnsafeMutableBufferPointer { a in r.withUnsafeMutableBufferPointer { b in native(a.baseAddress! + at, b.baseAddress! + at, n) } }
        rl.withUnsafeMutableBufferPointer { a in rr.withUnsafeMutableBufferPointer { b in reference(a.baseAddress! + at, b.baseAddress! + at, n) } }
        for i in at..<(at + n) where l[i].bitPattern != rl[i].bitPattern || r[i].bitPattern != rr[i].bitPattern { return i }
        at += n; k += 1
    }
    return -1
}

private func digitalState(_ fs: Double) -> DAWDigitalDelay {
    var d = DAWDigitalDelay(left: DAWDelay(), right: DAWDelay(), tapLeft: CrossfadeTap(), tapRight: CrossfadeTap(),
                            lowCut: DAWBiquadLanes(), highCut: DAWBiquadLanes(), feedback: DAWRamp(value: 0.4, target: 0.4),
                            width: DAWRamp(value: 0.5, target: 0.5), output: DAWRamp(value: 1, target: 1), fadeStep: CrossfadeTap.fadeStep(sampleRate: fs))
    d.left.prepare(maxSeconds: 5.1, sampleRate: fs); d.right.prepare(maxSeconds: 5.1, sampleRate: fs)
    return d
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
            let at = agree(left, right, settle: { k in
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
            let at2 = agree(left, right, settle: { k in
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
        }
    }

    // Timings: 256-frame blocks of noise, the two sides racing in turns (best of seven each).
    func race(_ a: (UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>, Int) -> Void,
              _ b: (UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>, Int) -> Void) -> (Double, Double) {
        let n = 256, reps = 4_000
        let l = UnsafeMutablePointer<Float>.allocate(capacity: n), r = UnsafeMutablePointer<Float>.allocate(capacity: n)
        defer { l.deallocate(); r.deallocate() }
        var best = (Double.infinity, Double.infinity)
        for round in 0..<14 {
            var rng = AudioRandom(seed: 41)
            let t0 = DispatchTime.now().uptimeNanoseconds
            for _ in 0..<reps {
                for i in 0..<n { l[i] = rng.bipolar() * 0.5; r[i] = rng.bipolar() * 0.5 }
                if round % 2 == 0 { a(l, r, n) } else { b(l, r, n) }
            }
            let t = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e9 / (Double(reps * n) / 48_000) * 100
            if round % 2 == 0 { best.0 = min(best.0, t) } else { best.1 = min(best.1, t) }
        }
        return best
    }
    var d = digitalState(48_000)
    let ref = RefDigital(sampleRate: 48_000)
    d.tapLeft.set(18_000, sampleRate: 48_000); ref.tL.set(18_000, sampleRate: 48_000)
    d.tapRight.set(24_000, sampleRate: 48_000); ref.tR.set(24_000, sampleRate: 48_000)
    d.lowCut.set(.highpass, frequency: 80, q: 0.707, sampleRate: 48_000); ref.lc.set(.highpass, frequency: 80, q: 0.707, sampleRate: 48_000)
    d.highCut.set(.lowpass, frequency: 8000, q: 0.707, sampleRate: 48_000); ref.hc.set(.lowpass, frequency: 8000, q: 0.707, sampleRate: 48_000)
    let (ds, dn) = race({ l, r, n in ref.render(l, r, n) }, { l, r, n in daw_digital_delay_run(&d, l, r, n) })
    print(String(format: "DIGITAL DELAY loop, %% of one core at 48 kHz: Swift %.3f %%, C++ %.3f %%", ds, dn))
    check(dn <= ds * 1.02, "DIGITAL DELAY: C++ no slower than the Swift it replaces")
    var t = tapeState(48_000)
    let rt = RefTape(sampleRate: 48_000)
    t.wow.target = 0.2; rt.wow.target = 0.2; t.flutter.target = 0.2; rt.flut.target = 0.2
    t.tone.set(.lowpass, frequency: 6000, q: 0.6, sampleRate: 48_000); rt.toneLP.set(.lowpass, frequency: 6000, q: 0.6, sampleRate: 48_000)
    let (ts, tn) = race({ l, r, n in rt.render(l, r, n) }, { l, r, n in daw_tape_echo_run(&t, l, r, n) })
    print(String(format: "TAPE ECHO loop, %% of one core at 48 kHz: Swift %.3f %%, C++ %.3f %%", ts, tn))
    check(tn <= ts * 1.02, "TAPE ECHO: C++ no slower than the Swift it replaces")
}
