// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
#if canImport(DAWNative)
import DAWNative
#endif

// MARK: - SATURATION and DISTORTION modules of the new lineup

// MARK: DIGITAL DISTORTION — gritty digital clipping and bit-crushing
//
// DRIVE (0 … +36 dB) into a digital clipper whose ceiling is CLIP (0 = clips at −24 dBFS,
// 10 = at 0 dBFS); SOFT rounds the corner (a cubic knee), HARD is a brick wall. Then the word
// length (BITS 4 … 16) and the sample-and-hold rate (RATE 1 … 48 kHz, no anti-alias filter, so
// the fold-over is part of the sound). TONE tilts the result ±12 dB about 1 kHz. OUTPUT −∞ … 0 dB.
// The LCD shows the drive in dB.

final class DigitalDistortionModule: FXModule {
    enum I { static let drive = 0, clip = 1, bits = 2, rate = 3, tone = 4, output = 5, mode = 6, bypass = 7 }
    override var bypassIndex: Int? { I.bypass }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.digitaldist", displayName: "DIGITAL DISTORTION", subtitle: "Digital clipping and bit-crushing",
        category: .saturation, searchTags: ["distortion", "digital", "clip", "bitcrush", "lofi", "grit"],
        parameters: [.dial("dd.drive", "DRIVE", 4), .dial("dd.clip", "CLIP", 6), .num("dd.bits", "BITS", 4, 16, 16),
                     .hz("dd.rate", "RATE", 1000, 48000, 48000), .db("dd.tone", "TONE", -12, 12, 0), .db("dd.output", "OUTPUT", -60, 0, -6),
                     .steps("dd.mode", label: "MODE", names: ["SOFT", "HARD"], defaultIndex: 0), .bypass("dd.bypass")],
        dryWetIsCorrelated: true, make: { DigitalDistortionModule(descriptor: DigitalDistortionModule.descriptor) })
    private var drive = Glide(1), ceiling = Glide(1), outG = Glide(0.5), levels = Glide(32768)
    private var tiltLo = DAWStereoBiquad(), tiltHi = DAWStereoBiquad()
    private var phase: Float = 0, step: Float = 1, holdL: Float = 0, holdR: Float = 0
    private var hard = false
    override func reset() { super.reset(); tiltLo.reset(); tiltHi.reset(); phase = 0; holdL = 0; holdR = 0 }
    override func update() {
        drive.target = Self.driveGain(p(I.drive))
        ceiling.target = Self.ceiling(p(I.clip))
        levels.target = powf(2, p(I.bits) - 1)
        step = min(1, p(I.rate) / Float(sampleRate))
        let t = Double(p(I.tone))
        tiltLo.set(.lowShelf, frequency: 1000, q: 0.5, gainDB: -t / 2, sampleRate: sampleRate)
        tiltHi.set(.highShelf, frequency: 1000, q: 0.5, gainDB: t / 2, sampleRate: sampleRate)
        outG.target = p(I.output) <= -59.9 ? 0 : dbToLin(p(I.output))
        hard = step(I.mode) == 1
        readoutValue = tenths(p(I.drive)) * 36
    }
    @inline(__always) private func clip(_ x: Float, _ c: Float) -> Float { Self.clip(x, c, hard: hard) }
    /// The clipper: flat at ±`c`, hard or with a cubic soft knee.
    @inline(__always) static func clip(_ x: Float, _ c: Float, hard: Bool) -> Float {
        if hard { return clampF(x, -c, c) }
        let u = clampF(x / (c * 1.5), -1, 1)
        return (u - u * u * u / 3) * c * 1.5     // cubic soft knee, flat at ±c
    }
    /// DRIVE (0…10) as gain, up to +36 dB; CLIP (0…10) as the ceiling, −24 … 0 dB.
    static func driveGain(_ v: Float) -> Float { dbToLin(tenths(v) * 36) }
    static func ceiling(_ v: Float) -> Float { dbToLin(-24 + tenths(v) * 24) }
    override func renderFX(_ b: StereoBlock) {
        for i in 0..<b.frames {
            let d = drive.next(), c = ceiling.next(), q = levels.next(), g = outG.next()
            var l = clip(b.left[i] * d, c) / c, r = clip(b.right[i] * d, c) / c
            l = (l * q).rounded() / q; r = (r * q).rounded() / q
            phase += step
            if phase >= 1 { phase -= 1; holdL = l; holdR = r }
            if step >= 1 { holdL = l; holdR = r }
            b.left[i] = tiltHi.l.process(tiltLo.l.process(holdL)) * g
            b.right[i] = tiltHi.r.process(tiltLo.r.process(holdR)) * g
        }
    }
}

// MARK: PHONOGRAPH — vintage record / gramophone degradation
//
// RPM picks the era: 78 is an acoustic gramophone (horn band of about 250 Hz – 4 kHz with its
// resonances, mono, loud surface), 45 and 33 are later vinyl (wider, quieter). AGE narrows the
// band further and adds groove wear (soft, level-dependent distortion). CRACKLE is dust and
// scratches (random clicks of random size, filtered like a stylus), NOISE the surface hiss and
// rumble, WOBBLE the off-centre warp at the record's turning rate (33⅓ rpm = 0.56 Hz).
// TONE tilts dark … bright. The record on the face turns at the selected speed.

final class PhonographModule: FXModule {
    enum I { static let age = 0, crackle = 1, noise = 2, wobble = 3, tone = 4, output = 5, rpm = 6, bypass = 7 }
    override var bypassIndex: Int? { I.bypass }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.phonograph", displayName: "PHONOGRAPH", subtitle: "Vintage record and gramophone",
        category: .saturation, searchTags: ["vinyl", "record", "gramophone", "crackle", "lofi", "old", "78"],
        parameters: [.dial("phono.age", "AGE", 4), .dial("phono.crackle", "CRACKLE", 3), .dial("phono.noise", "NOISE", 2),
                     .dial("phono.wobble", "WOBBLE", 2), .db("phono.tone", "TONE", -12, 12, 0), .db("phono.output", "OUTPUT", -24, 12, 0),
                     .steps("phono.rpm", label: "RPM", names: ["33", "45", "78"], defaultIndex: 0), .bypass("phono.bypass")],
        dryWetIsCorrelated: false, make: { PhonographModule(descriptor: PhonographModule.descriptor) })
    private var hp = DAWStereoBiquad(), lp1 = DAWStereoBiquad(), lp2 = DAWStereoBiquad(), horn1 = DAWStereoBiquad(), horn2 = DAWStereoBiquad()
    private var tilt = DAWStereoBiquad(), clickLP = DAWBiquad(), hissLP = DAWBiquad(), rumbleLP = DAWBiquad()
    private let dl = DelayLine(), dr = DelayLine()
    private var noise = AudioRandom(seed: 0x51F3_77A1)
    private var wob = LFO(), flutter = LFO()
    private var clickEnv: Float = 0, clickSign: Float = 1
    private var monoAmt = Glide(0), wear = Glide(0), crackle = Glide(0), hiss = Glide(0), wobDepth = Glide(0), outG = Glide(1)
    override func prepareFX() {
        dl.prepare(maxSeconds: 0.05, sampleRate: sampleRate); dr.prepare(maxSeconds: 0.05, sampleRate: sampleRate)
        wob.shape = .sine; flutter.shape = .triangle
    }
    override func reset() { super.reset(); hp.reset(); lp1.reset(); lp2.reset(); horn1.reset(); horn2.reset(); tilt.reset(); clickLP.reset(); hissLP.reset(); rumbleLP.reset(); dl.reset(); dr.reset(); clickEnv = 0 }
    // 78 RPM moves the whole voicing (band, horn, click and hiss colour). It glides there over
    // ~80 ms, block by block, so the RPM switch never clicks.
    private var m78: Double = -1, m78Target: Double = 0, ageNow: Double = 0
    private func setVoicing() {
        let fs = sampleRate, age = ageNow, k = m78
        func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * k }
        let lo = mix(40, 250) * (1 + age * 1.5)
        let hi = mix(15000, 4500) * (1 - age * 0.55)
        hp.set(.highpass, frequency: lo, q: 0.7, sampleRate: fs)
        lp1.set(.lowpass, frequency: hi, q: 0.8, sampleRate: fs)
        lp2.set(.lowpass, frequency: hi * 1.3, q: 0.6, sampleRate: fs)
        horn1.set(.peak, frequency: mix(2500, 900), q: 2, gainDB: mix(1.5 * age, 6), sampleRate: fs)
        horn2.set(.peak, frequency: mix(6000, 2400), q: 2.5, gainDB: mix(0, 4), sampleRate: fs)
        clickLP.set(.lowpass, frequency: mix(6000, 3000), q: 0.9, sampleRate: fs)
        hissLP.set(.bandpass, frequency: mix(5000, 2500), q: 0.5, sampleRate: fs)
    }
    override func update() {
        let fs = sampleRate, age = Double(tenths(p(I.age)))
        let rpm = step(I.rpm)
        let is78 = rpm == 2
        ageNow = age; m78Target = is78 ? 1 : 0
        if m78 < 0 { m78 = m78Target }
        setVoicing()
        let t = Double(p(I.tone))
        tilt.set(.highShelf, frequency: 1500, q: 0.6, gainDB: t, sampleRate: fs)
        rumbleLP.set(.lowpass, frequency: 30, q: 0.7, sampleRate: fs)
        let rot = [33.333 / 60, 45.0 / 60, 78.0 / 60][min(rpm, 2)]
        wob.set(rateHz: rot, sampleRate: fs)
        flutter.set(rateHz: rot * 7, sampleRate: fs)
        monoAmt.target = is78 ? 1 : Float(age) * 0.6
        wear.target = Float(age) * (is78 ? 2.5 : 1.2)
        crackle.target = tenths(p(I.crackle)) * (is78 ? 1.6 : 1)
        hiss.target = tenths(p(I.noise)) * (is78 ? 0.05 : 0.02)
        wobDepth.target = tenths(p(I.wobble)) * 0.0022 * Float(fs)          // up to ±2.2 ms pitch drift
        outG.target = dbToLin(p(I.output) + (is78 ? 3 : 0))
        readoutValue = Float(rot)
    }
    override func renderFX(_ b: StereoBlock) {
        if m78 != m78Target {
            m78 += (m78Target - m78) * 0.08
            if abs(m78 - m78Target) < 0.002 { m78 = m78Target }
            setVoicing()
        }
        for i in 0..<b.frames {
            let ma = monoAmt.next()
            var l = b.left[i], r = b.right[i]
            let m = (l + r) * 0.5
            l += (m - l) * ma; r += (m - r) * ma
            // Groove wear: level-dependent soft distortion.
            let w = wear.next()
            l = l + (Shaper.tanhFast(l * (1 + w)) / (1 + w * 0.6) - l) * min(1, w)
            r = r + (Shaper.tanhFast(r * (1 + w)) / (1 + w * 0.6) - r) * min(1, w)
            // Warp: delay modulated at the turning rate (and its wow harmonics).
            let depth = wobDepth.next()
            let mod = (wob.next() * 0.85 + flutter.next() * 0.15 + 1) * depth + 4
            dl.push(l); dr.push(r)
            l = dl.read(mod); r = dr.read(mod)
            l = horn2.l.process(horn1.l.process(lp2.l.process(lp1.l.process(hp.l.process(l)))))
            r = horn2.r.process(horn1.r.process(lp2.r.process(lp1.r.process(hp.r.process(r)))))
            // Crackle: random dust clicks of random size, plus the odd big scratch.
            let c = crackle.next()
            if c > 0 && noise.unit() < c * 0.0009 { clickEnv = 0.2 + noise.unit() * 0.8; clickSign = noise.bipolar() > 0 ? 1 : -1 }
            if c > 0 && noise.unit() < c * 0.00003 { clickEnv = 1.6; clickSign = -clickSign }
            let click = clickLP.process(clickEnv * clickSign * c * 0.25)
            clickEnv *= 0.55
            let h = hiss.next()
            let surf = hissLP.process(noise.bipolar()) * h + rumbleLP.process(noise.bipolar()) * h * 3
            let g = outG.next()
            b.left[i] = tilt.l.process(l + click + surf) * g
            b.right[i] = tilt.r.process(r + click * 0.9 + surf) * g
        }
    }
}

// MARK: TAPE CASSETTE — consumer cassette deck saturation
//
// INPUT drives the record head; SATURATION sets how hard the tape is pushed (soft compression
// of peaks, the highs squashing first, as tape self-erases). TYPE is the tape formulation:
// I (ferric: darkest, saturates soonest, most hiss), II (chrome: brighter, quieter), IV (metal:
// most headroom and top). The playback has the cassette's head bump (~70 Hz) and top-end
// roll-off, WOW (slow pitch drift) and FLUTTER (fast, irregular) from the transport, and NOISE
// is the hiss. The reels on the face turn while audio plays.

final class TapeCassetteModule: FXModule {
    enum I { static let input = 0, saturation = 1, wow = 2, flutter = 3, noise = 4, output = 5, type = 6, bypass = 7 }
    override var bypassIndex: Int? { I.bypass }
    override var alignPanelBypassLatency: Bool { true }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.tapecassette", displayName: "TAPE CASSETTE", subtitle: "Cassette deck saturation",
        category: .saturation, searchTags: ["tape", "cassette", "lofi", "saturation", "wow", "flutter", "hiss", "warm"],
        parameters: [.db("tc.input", "INPUT", -12, 18, 0), .dial("tc.saturation", "SATURATION", 4), .dial("tc.wow", "WOW", 2),
                     .dial("tc.flutter", "FLUTTER", 2), .dial("tc.noise", "NOISE", 2), .db("tc.output", "OUTPUT", -24, 12, 0),
                     .steps("tc.type", label: "TYPE", names: ["TYPE I", "TYPE II", "TYPE IV"], defaultIndex: 1), .bypass("tc.bypass")],
        dryWetIsCorrelated: true, make: { TapeCassetteModule(descriptor: TapeCassetteModule.descriptor) })
    private let osL = Oversampler2x(), osR = Oversampler2x()
    private let innerL = Oversampler2x(), innerR = Oversampler2x()
    private var halfAlignL: Float = 0, halfAlignR: Float = 0
    private var preEmph = DAWStereoBiquad(), deEmph = DAWStereoBiquad(), bump = DAWStereoBiquad(), lp = DAWStereoBiquad(), lp2 = DAWStereoBiquad(), hp = DAWStereoBiquad()
    private var hissF = DAWStereoBiquad()
    private let dl = DelayLine(), dr = DelayLine()
    private var wow = LFO(), wow2 = LFO()
    private var flutterNoise = AudioRandom(seed: 0x7EE1_0042), hissNoise = AudioRandom(seed: 0x0BAD_C0DE)
    private var flutterLP = DAWOnePole()
    private var inG = Glide(1), drive = Glide(1), outG = Glide(1), wowD = Glide(0), flutD = Glide(0), hiss = Glide(0)
    override var latencySamples: Int { Oversampler2x.latency + (Oversampler2x.latency + 1) / 2 }
    override func prepareFX() {
        dl.prepare(maxSeconds: 0.05, sampleRate: sampleRate); dr.prepare(maxSeconds: 0.05, sampleRate: sampleRate)
        flutterLP.setLowpass(frequency: 12, sampleRate: sampleRate)
    }
    private func resetTapeWetState() {
        osL.reset(); osR.reset(); innerL.reset(); innerR.reset(); halfAlignL = 0; halfAlignR = 0
        preEmph.reset(); deEmph.reset(); bump.reset(); lp.reset(); lp2.reset(); hp.reset(); hissF.reset()
        dl.reset(); dr.reset()
    }
    override func reset() { super.reset(); resetTapeWetState() }
    override func resumeAlignedPanelFX() { resetTapeWetState() }
    override func update() {
        let fs = sampleRate, f2 = fs * 2
        let type = step(I.type)
        let (top, hd, hissDB): (Double, Float, Float) = [(9500, 0.8, -52), (13000, 1.0, -58), (15000, 1.4, -60)][min(type, 2)]
        headroomG.target = hd; topTarget = top
        // Record pre-emphasis / playback de-emphasis around the tape: the highs hit saturation first.
        preEmph.set(.highShelf, frequency: 3000, q: 0.7, gainDB: 8, sampleRate: f2)
        deEmph.set(.highShelf, frequency: 3000, q: 0.7, gainDB: -8, sampleRate: f2)
        bump.set(.peak, frequency: 70, q: 1.2, gainDB: 2.5, sampleRate: fs)
        if topNow == 0 { topNow = top; setTop() }
        hp.set(.highpass, frequency: 30, q: 0.7, sampleRate: fs)
        hissF.set(.highShelf, frequency: 4000, q: 0.7, gainDB: 6, sampleRate: fs)
        wow.set(rateHz: 0.6, sampleRate: fs); wow2.set(rateHz: 1.37, sampleRate: fs)
        inG.target = dbToLin(p(I.input))
        drive.target = 1.2 + tenths(p(I.saturation)) * 3.8
        outG.target = dbToLin(p(I.output))
        // WOW and FLUTTER bend on the dial (low numbers stay a healthy deck, 10 is a chewed tape):
        // about 105 cents peak to peak of slow wow and 85 of flutter at 10, about 12 cents
        // together at 2 / 2 (a healthy deck's few tenths of a percent).
        wowD.target = TapeWobble.deck(p(I.wow)) * 0.009 * Float(fs)
        flutD.target = TapeWobble.deck(p(I.flutter)) * 0.0008 * Float(fs)
        hiss.target = tenths(p(I.noise)) * dbToLin(hissDB + 20)
    }
    // TYPE changes glide: the tape top end moves over ~50 ms and the headroom per sample,
    // so switching tape types doesn't click.
    private var headroomG = Glide(1), topTarget: Double = 13000, topNow: Double = 0
    private func setTop() {
        lp.set(.lowpass, frequency: topNow, q: 0.8, sampleRate: sampleRate)
        lp2.set(.lowpass, frequency: topNow * 1.4, q: 0.6, sampleRate: sampleRate)
    }
    /// Per-frame SATURATION drive and headroom, read by the 2x tape stage.
    private let lanes = ChunkLanes(2)
    override func renderFX(_ b: StereoBlock) {
        if abs(topNow - topTarget) > 1 { topNow += (topTarget - topNow) * 0.12; setTop() }
        var done = 0
        while done < b.frames {
            let n = min(Oversampler2x.chunk, b.frames - done)
            let l0 = b.left + done, r0 = b.right + done
            let push = lanes[0], room = lanes[1]
            for i in 0..<n {
                let gi = inG.next()
                push[i] = drive.next(); room[i] = headroomG.next()
                l0[i] *= gi; r0[i] *= gi
            }
            // Tape transfer alone at 4x, pre-/de-emphasis still 2x. The inner FIR plus
            // one 2x sample aligns the host's integer 35-frame latency.
            Oversampler2x.oversampled(osL, l0, osR, r0, n) { wl, wr, _ in
                var nl = innerL.native, nr = innerR.native
                daw_tape_4x(&preEmph.l.native, &deEmph.l.native, &nl, &halfAlignL, push, room, wl, n)
                daw_tape_4x(&preEmph.r.native, &deEmph.r.native, &nr, &halfAlignR, push, room, wr, n)
                innerL.native = nl; innerR.native = nr
            }
            for i in 0..<n {
                var l = l0[i], r = r0[i]
                // Transport: slow wow and irregular flutter, same for both tracks.
                let fl = flutterLP.process(flutterNoise.bipolar()) * 8
                let mod = (wow.next() * 0.7 + wow2.next() * 0.3 + 1) * wowD.next(Glide.delayRate) + (fl + 1) * flutD.next(Glide.delayRate) + 3
                dl.push(l); dr.push(r)
                l = dl.read(mod); r = dr.read(mod)
                l = hp.l.process(lp2.l.process(lp.l.process(bump.l.process(l))))
                r = hp.r.process(lp2.r.process(lp.r.process(bump.r.process(r))))
                let h = hiss.next()
                let g = outG.next()
                l0[i] = (l + hissF.l.process(hissNoise.bipolar()) * h) * g
                r0[i] = (r + hissF.r.process(hissNoise.bipolar()) * h) * g
            }
            done += n
        }
        readoutValue = 1   // the reels turn while the module runs
    }
}

// MARK: CRUSHER — sample rate and bit depth reducer
//
// BITS 1 … 16, RATE 500 Hz … 48 kHz (sample-and-hold), JITTER randomises each hold (a dirty
// clock), DRIVE before (PRE) or after (POST) the crusher, TONE a low-pass after it (dark … open).
// HOLD keeps the hard sample-and-hold steps; off, the steps are smoothed into ramps (the gentler
// sound of an interpolating converter). The LED bar shows the output level.

final class CrusherModule: FXModule {
    enum I { static let bits = 0, rate = 1, drive = 2, jitter = 3, tone = 4, output = 5, hold = 6, prePost = 7, bypass = 8 }
    override var bypassIndex: Int? { I.bypass }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.crusher", displayName: "CRUSHER", subtitle: "Sample rate and bit depth reducer",
        category: .distortion, searchTags: ["bitcrusher", "decimator", "lofi", "digital", "sample rate", "bits"],
        parameters: [.num("crush.bits", "BITS", 1, 16, 8), .hz("crush.rate", "RATE", 500, 48000, 12000), .dial("crush.drive", "DRIVE", 2),
                     .pct("crush.jitter", "JITTER", 0), .dial("crush.tone", "TONE", 7), .db("crush.output", "OUTPUT", -24, 12, 0),
                     .toggle("crush.hold", label: "HOLD", defaultOn: true),
                     .steps("crush.prepost", label: "DRIVE", names: ["PRE", "POST"], defaultIndex: 0), .bypass("crush.bypass")],
        dryWetIsCorrelated: true, make: { CrusherModule(descriptor: CrusherModule.descriptor) })
    private var levels = Glide(128), drive = Glide(1), outG = Glide(1)
    private var step: Float = 1, jitter: Float = 0, phase: Float = 0, next: Float = 1
    private var hl: Float = 0, hr: Float = 0, pl: Float = 0, pr: Float = 0
    private var tone = DAWStereoBiquad()
    private var noise = AudioRandom(seed: 0x1357_9BDF)
    private var hold = true, pre = true
    override func reset() { super.reset(); tone.reset(); phase = 0; hl = 0; hr = 0; pl = 0; pr = 0 }
    override func update() {
        levels.target = powf(2, p(I.bits) - 1)
        step = min(1, p(I.rate) / Float(sampleRate))
        jitter = p(I.jitter) / 100
        drive.target = 1 + tenths(p(I.drive)) * tenths(p(I.drive)) * 15
        tone.set(.lowpass, frequency: 800 * pow(25, Double(tenths(p(I.tone)))), q: 0.7, sampleRate: sampleRate)
        outG.target = dbToLin(p(I.output))
        hold = on(I.hold); pre = step(I.prePost) == 0
    }
    @inline(__always) private func sat(_ x: Float, _ d: Float) -> Float { Shaper.tanhFast(x * d) / Shaper.tanhFast(min(d, 4)) }
    override func renderFX(_ b: StereoBlock) {
        var pk: Float = 0
        for i in 0..<b.frames {
            let q = levels.next(), d = drive.next()
            var l = b.left[i], r = b.right[i]
            if pre { l = sat(l, d); r = sat(r, d) }
            phase += step
            if phase >= next {
                phase -= next
                next = max(0.2, 1 + noise.bipolar() * jitter * 0.9)
                pl = hl; pr = hr
                hl = (l * q).rounded() / q; hr = (r * q).rounded() / q
            }
            if hold || step >= 1 { l = hl; r = hr }
            else { let t = clampF(phase / next, 0, 1); l = pl + (hl - pl) * t; r = pr + (hr - pr) * t }
            if !pre { l = sat(l, d); r = sat(r, d) }
            let g = outG.next()
            l = tone.l.process(l) * g; r = tone.r.process(r) * g
            b.left[i] = l; b.right[i] = r
            pk = max(pk, abs(l), abs(r))
        }
        readoutValue = pk
    }
}

// MARK: DISTORTION — heavy solid-state hard-clipping pedal
//
// The classic op-amp distortion pedal: DRIVE sets the op-amp's gain (up to ~67 dB), and with it
// the op-amp's own bandwidth falls (gain–bandwidth limit), which is why it gets darker and
// thicker as it goes. Then a pair of clipping diodes to ground: HARD (silicon, sharp) or SOFT
// (LEDs: more headroom, rounder). BIAS shifts the clipping point for asymmetric, gated grit.
// LOW CUT / HIGH CUT and TONE (the pedal's passive filter) shape it, OUTPUT sets the level.
// EFFECT IN is the footswitch (crossfaded).

final class DistortionModule: FXModule {
    enum I { static let drive = 0, tone = 1, lowCut = 2, highCut = 3, bias = 4, output = 5, mode = 6, effectIn = 7, bypass = 8 }
    override var bypassIndex: Int? { I.bypass }
    override var latencySamples: Int { Oversampler2x.latency }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.distortion", displayName: "DISTORTION", subtitle: "Solid-state hard-clipping pedal",
        category: .distortion, searchTags: ["distortion", "pedal", "fuzz", "hard clip", "guitar"],
        parameters: [.dial("dist.drive", "DRIVE", 6), .dial("dist.tone", "TONE", 5), .hz("dist.lowcut", "LOW CUT", 20, 500, 60),
                     .hz("dist.highcut", "HIGH CUT", 2000, 20000, 12000), .num("dist.bias", "BIAS", -1, 1, 0), .db("dist.output", "OUTPUT", -30, 6, -12),
                     .steps("dist.mode", label: "CLIP", names: ["SOFT", "HARD"], defaultIndex: 1), .toggle("dist.in", label: "EFFECT IN", defaultOn: true),
                     .bypass("dist.bypass")],
        dryWetIsCorrelated: true, make: { DistortionModule(descriptor: DistortionModule.descriptor) })
    final class Chan {
        let os = Oversampler2x()
        var inHP = DAWOnePole(), gbw = DAWOnePole(), tone = DAWOnePole(), lc = DAWBiquad(), hc = DAWBiquad(), dc = DCBlocker()
        func reset() { os.reset(); inHP.reset(); gbw.reset(); tone.reset(); lc.reset(); hc.reset(); dc.reset() }
    }
    private let chans: [Chan] = [Chan(), Chan()]
    private var hard = true
    /// DRIVE and BIAS ramp per sample (they set the stage's gain and clipping point).
    private var gainRamp = GainRamp(10), biasRamp = GainRamp(0)
    private var outG = Glide(0.25), fx = Glide(1)
    override func reset() { super.reset(); for c in chans { c.reset() }; gainRamp.snap(); biasRamp.snap() }
    override func update() {
        let f2 = sampleRate * 2
        let d = tenths(p(I.drive))
        let target = Self.driveGain(d)
        gainRamp.set(target)
        let bw = min(f2 * 0.24, 1_000_000 / Double(target))         // LM308-style GBW: 1 MHz / gain
        // TONE: the pedal's passive low-pass, 32 kHz (open) … 475 Hz (closed), reversed as printed.
        let toneHz = 475 * pow(67, Double(tenths(p(I.tone))))
        for c in chans {
            c.inHP.setLowpass(frequency: 60, sampleRate: f2)
            c.gbw.setLowpass(frequency: max(bw, 3000), sampleRate: f2)
            c.tone.setLowpass(frequency: min(toneHz, f2 * 0.45), sampleRate: f2)
            c.lc.set(.highpass, frequency: Double(p(I.lowCut)), q: 0.707, sampleRate: sampleRate)
            c.hc.set(.lowpass, frequency: Double(p(I.highCut)), q: 0.707, sampleRate: sampleRate)
        }
        // BIAS shifts the clipping point against the op-amp's swing, so one half-wave clips
        // sooner and longer than the other: the waveform loses its symmetry and gains even
        // harmonics (and a DC step, which the output coupling takes out).
        biasRamp.set(Self.biasShift(p(I.bias)))
        hard = step(I.mode) == 1
        outG.target = dbToLin(p(I.output))
        fx.target = on(I.effectIn) ? 1 : 0
    }
    /// DRIVE (0…1) as the stage's gain, ~1 … 2200 (≈ 67 dB); BIAS as the clipping point's shift.
    static func driveGain(_ d: Float) -> Float { powf(10, d * 3.35 * 0.98 + 0.05) }
    static func biasShift(_ b: Float) -> Float { b * 3.5 }
    /// Per-frame DRIVE gain and BIAS for the 2x stage, and the clean input (EFFECT IN off).
    private let lanes = ChunkLanes(4)
    override func renderFX(_ b: StereoBlock) {
        let lat = Float(Oversampler2x.latency)
        gainRamp.begin(frames: b.frames); biasRamp.begin(frames: b.frames)
        let cl = chans[0], cr = chans[1]
        let hard: Int32 = self.hard ? 1 : 0
        var done = 0
        while done < b.frames {
            let n = min(Oversampler2x.chunk, b.frames - done)
            let l0 = b.left + done, r0 = b.right + done
            let gain = lanes[0], bias = lanes[1], xl = lanes[2], xr = lanes[3]
            for i in 0..<n { gain[i] = gainRamp.next(); bias[i] = biasRamp.next() }
            xl.update(from: l0, count: n); xr.update(from: r0, count: n)
            // The op-amp stage at twice the rate (Native/Saturation.cpp): input coupling, gain
            // into the gain-bandwidth pole, the rails, the diodes shifted by BIAS, then TONE.
            Oversampler2x.oversampled(cl.os, l0, cr.os, r0, n) { wl, wr, _ in
                daw_distortion_2x(&cl.inHP.native, &cl.gbw.native, &cl.tone.native, gain, bias, hard, wl, n)
                daw_distortion_2x(&cr.inHP.native, &cr.gbw.native, &cr.tone.native, gain, bias, hard, wr, n)
            }
            for i in 0..<n {
                let g = outG.next(), m = fx.next(Glide.switchRate)
                let l = cl.dc.process(cl.hc.process(cl.lc.process(l0[i]))) * g
                let r = cr.dc.process(cr.hc.process(cr.lc.process(r0[i]))) * g
                // EFFECT IN off: the clean signal, time-aligned with the processed path.
                cleanL.push(xl[i]); cleanR.push(xr[i])
                let dl = cleanL.read(lat + 1), dr = cleanR.read(lat + 1)
                l0[i] = dl + (l - dl) * m
                r0[i] = dr + (r - dr) * m
            }
            done += n
        }
    }
    private let cleanL = DelayLine(), cleanR = DelayLine()
    override func prepareFX() { cleanL.prepare(maxSeconds: 0.01, sampleRate: sampleRate); cleanR.prepare(maxSeconds: 0.01, sampleRate: sampleRate) }
}

// MARK: LO-FI — retro degradation (sampler-style)
//
// The old-sampler chain: DRIVE into a soft clipper, BITS (4 … 16) and RATE (2 … 48 kHz),
// TONE (a low-pass that closes from open to telephone), WOW and FLUTTER from a tired transport,
// NOISE (hiss and hum). MONO sums to one channel. LO-FI IN switches the whole chain in.

final class LoFiModule: FXModule {
    enum I { static let bits = 0, rate = 1, wow = 2, flutter = 3, noise = 4, tone = 5, drive = 6, output = 7, mono = 8, lofiIn = 9, bypass = 10 }
    override var bypassIndex: Int? { I.bypass }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.lofi", displayName: "LO-FI", subtitle: "Retro sampler degradation",
        category: .distortion, searchTags: ["lofi", "lo-fi", "sampler", "bitcrush", "wow", "flutter", "vintage", "hiphop"],
        parameters: [.num("lofi.bits", "BITS", 4, 16, 12), .hz("lofi.rate", "RATE", 2000, 48000, 26000), .dial("lofi.wow", "WOW", 2),
                     .dial("lofi.flutter", "FLUTTER", 2), .dial("lofi.noise", "NOISE", 2), .dial("lofi.tone", "TONE", 6),
                     .dial("lofi.drive", "DRIVE", 3), .db("lofi.output", "OUTPUT", -24, 12, 0),
                     .toggle("lofi.mono", label: "MONO"), .toggle("lofi.in", label: "LO-FI IN", defaultOn: true), .bypass("lofi.bypass")],
        dryWetIsCorrelated: true, make: { LoFiModule(descriptor: LoFiModule.descriptor) })
    private var levels = Glide(2048), drive = Glide(1), outG = Glide(1), wowD = Glide(0), flutD = Glide(0), hiss = Glide(0), mono = Glide(0), mix = Glide(1)
    private var step: Float = 1, phase: Float = 0, hl: Float = 0, hr: Float = 0
    private var aa = DAWStereoBiquad(), tone = DAWStereoBiquad(), hissBP = DAWBiquad()
    private let dl = DelayLine(), dr = DelayLine()
    private var wow = LFO(), noise = AudioRandom(seed: 0x2468_ACE0), flutLP = DAWOnePole()
    private var hum = LFO()
    override func prepareFX() {
        dl.prepare(maxSeconds: 0.05, sampleRate: sampleRate); dr.prepare(maxSeconds: 0.05, sampleRate: sampleRate)
        flutLP.setLowpass(frequency: 10, sampleRate: sampleRate); hum.set(rateHz: 60, sampleRate: sampleRate)
    }
    override func reset() { super.reset(); aa.reset(); tone.reset(); hissBP.reset(); dl.reset(); dr.reset(); phase = 0 }
    override func update() {
        let fs = sampleRate
        levels.target = powf(2, p(I.bits) - 1)
        step = min(1, p(I.rate) / Float(fs))
        aa.set(.lowpass, frequency: Double(p(I.rate)) * 0.45, q: 0.7, sampleRate: fs)          // the sampler's input filter
        tone.set(.lowpass, frequency: 2500 * pow(7, Double(tenths(p(I.tone)))), q: 0.8, sampleRate: fs)
        hissBP.set(.bandpass, frequency: 4000, q: 0.4, sampleRate: fs)
        wow.set(rateHz: 0.5, sampleRate: fs)
        drive.target = 1 + tenths(p(I.drive)) * 5
        outG.target = dbToLin(p(I.output))
        // Same bend as TAPE CASSETTE: about 110 cents of wow and 70 of flutter at 10 (36 and 34 before).
        wowD.target = TapeWobble.dial(p(I.wow)) * 0.012 * Float(fs)
        flutD.target = TapeWobble.dial(p(I.flutter)) * 0.001 * Float(fs)
        hiss.target = tenths(p(I.noise)) * 0.03
        mono.target = on(I.mono) ? 1 : 0
        mix.target = on(I.lofiIn) ? 1 : 0
    }
    override func renderFX(_ b: StereoBlock) {
        for i in 0..<b.frames {
            let xl = b.left[i], xr = b.right[i]
            var l = xl, r = xr
            let mo = mono.next(Glide.switchRate), m = (l + r) * 0.5
            l += (m - l) * mo; r += (m - r) * mo
            let d = drive.next()
            l = Shaper.tanhFast(l * d) / Shaper.tanhFast(min(d, 3)); r = Shaper.tanhFast(r * d) / Shaper.tanhFast(min(d, 3))
            l = aa.l.process(l); r = aa.r.process(r)
            let q = levels.next()
            phase += step
            if phase >= 1 || step >= 1 { phase -= floorf(phase); hl = (l * q).rounded() / q; hr = (r * q).rounded() / q }
            l = hl; r = hr
            let mod = (wow.next() + 1) * wowD.next(Glide.delayRate) + (flutLP.process(noise.bipolar()) * 6 + 1) * flutD.next(Glide.delayRate) + 3
            dl.push(l); dr.push(r)
            l = dl.read(mod); r = dr.read(mod)
            let h = hiss.next()
            let n = hissBP.process(noise.bipolar()) * h + hum.next() * h * 0.15
            l = tone.l.process(l + n); r = tone.r.process(r + n)
            let g = outG.next(), mx = mix.next(Glide.switchRate)
            b.left[i] = (xl + (l * g - xl) * mx)
            b.right[i] = (xr + (r * g - xr) * mx)
        }
    }
}

// MARK: OVERSCREAM — green overdrive pedal
//
// The circuit's signature, stage by stage: in the op-amp's feedback leg a 720 Hz high-pass
// (4.7 kΩ + 0.047 µF), so only the mids and highs get the gain and the lows stay clean, which is
// the "mid hump"; the gain is 1 + (51 kΩ + DRIVE 500 kΩ) / 4.7 kΩ; two diodes in the feedback loop
// clip softly and symmetrically, and the clean signal is summed back in (the op-amp's unity
// path); a 51 pF cap rolls the top off, lower as DRIVE rises. Then the TONE network (a 723 Hz
// shelf, blended dark … bright) and LEVEL. EFFECT IN is the footswitch.

final class OverscreamModule: FXModule {
    enum I { static let drive = 0, tone = 1, level = 2, effectIn = 3 }
    override var latencySamples: Int { Oversampler2x.latency }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.overscream", displayName: "OVERSCREAM", subtitle: "Green overdrive pedal",
        category: .distortion, searchTags: ["overdrive", "pedal", "mid hump", "guitar", "boost"],
        parameters: [.dial("os.drive", "DRIVE", 5), .dial("os.tone", "TONE", 5), .dial("os.level", "LEVEL", 5),
                     .toggle("os.in", label: "EFFECT IN", defaultOn: true)],
        dryWetIsCorrelated: true, make: { OverscreamModule(descriptor: OverscreamModule.descriptor) })
    final class Chan {
        let os = Oversampler2x()
        var hp720 = DAWOnePole(), fbLP = DAWOnePole(), toneLP = DAWOnePole(), inHP = DAWOnePole(), outHP = DAWOnePole()
        let clean = DelayLine()
        func reset() { os.reset(); hp720.reset(); fbLP.reset(); toneLP.reset(); inHP.reset(); outHP.reset(); clean.reset() }
    }
    private let chans: [Chan] = [Chan(), Chan()]
    private var gainRamp = GainRamp(10), toneMix = Glide(0.5), level = Glide(1), fx = Glide(1)
    override func prepareFX() { for c in chans { c.clean.prepare(maxSeconds: 0.01, sampleRate: sampleRate) } }
    override func reset() { super.reset(); for c in chans { c.reset() }; gainRamp.snap() }
    override func update() {
        let f2 = sampleRate * 2
        let d = tenths(p(I.drive))
        let pot = d * d * 500_000                                       // audio-taper 500 k
        gainRamp.set(1 + (51_000 + pot) / 4_700)
        let fbHz = 1 / (2 * Double.pi * (51_000 + Double(pot)) * 51e-12)   // 51 pF across the feedback
        for c in chans {
            c.inHP.setLowpass(frequency: 20, sampleRate: f2)
            c.hp720.setLowpass(frequency: 720, sampleRate: f2)
            c.fbLP.setLowpass(frequency: min(fbHz, f2 * 0.24), sampleRate: f2)
            c.toneLP.setLowpass(frequency: 723, sampleRate: sampleRate)
            c.outHP.setLowpass(frequency: 15, sampleRate: sampleRate)
        }
        toneMix.target = tenths(p(I.tone))
        level.target = dbToLin(-30 + tenths(p(I.level)) * 30) * 1.8
        fx.target = on(I.effectIn) ? 1 : 0
    }
    /// Per-frame DRIVE gain for the 2x clipper, and the clean input (EFFECT IN off).
    private let lanes = ChunkLanes(3)
    override func renderFX(_ b: StereoBlock) {
        let lat = Float(Oversampler2x.latency)
        var drive: Float = 0
        gainRamp.begin(frames: b.frames)
        let cl = chans[0], cr = chans[1]
        var done = 0
        while done < b.frames {
            let n = min(Oversampler2x.chunk, b.frames - done)
            let l0 = b.left + done, r0 = b.right + done
            let gain = lanes[0], xl = lanes[1], xr = lanes[2]
            for i in 0..<n { gain[i] = gainRamp.next() }
            xl.update(from: l0, count: n); xr.update(from: r0, count: n)
            // The clipper at twice the rate (Native/Saturation.cpp): gain only above 720 Hz,
            // diodes in the feedback (the clipped part is the op-amp's excess), the 51 pF
            // roll-off, the clean path summed back.
            Oversampler2x.oversampled(cl.os, l0, cr.os, r0, n) { wl, wr, _ in
                daw_overscream_2x(&cl.inHP.native, &cl.hp720.native, &cl.fbLP.native, gain, wl, n)
                daw_overscream_2x(&cr.inHP.native, &cr.hp720.native, &cr.fbLP.native, gain, wr, n)
            }
            for i in 0..<n {
                var l = l0[i], r = r0[i]
                drive = max(drive, abs(l))
                // TONE: dark (low-passed) … bright (the high part lifted), the pedal's blend network.
                let t = toneMix.next()
                let lpl = cl.toneLP.process(l), lpr = cr.toneLP.process(r)
                l = lpl + (l - lpl) * (t * 1.6); r = lpr + (r - lpr) * (t * 1.6)
                let g = level.next()
                l = cl.outHP.highpass(l) * g; r = cr.outHP.highpass(r) * g
                // EFFECT IN: buffered bypass, time-aligned with the processed path.
                cl.clean.push(xl[i]); cr.clean.push(xr[i])
                let m = fx.next(Glide.switchRate)
                let dl = cl.clean.read(lat + 1), dr = cr.clean.read(lat + 1)
                l0[i] = dl + (l - dl) * m
                r0[i] = dr + (r - dr) * m
            }
            done += n
        }
        readoutValue = linToDb(max(drive, 1e-6))
    }
}

// MARK: SAT-X — multi-band saturation and harmonic generator
//
// Three bands split at LOW XOVER (60 … 600 Hz) and HIGH XOVER (1.5 … 12 kHz) with
// Linkwitz–Riley filters (they sum back flat), each with its own DRIVE into the chosen MODE:
// TUBE (asymmetric, even harmonics), TAPE (soft, compressing, highs round off), TRANS(istor)
// (harder, odd harmonics). LINK keeps the level steady as the drives rise. The three LED bars
// show each band's drive; the needle the output.

final class SatXModule: FXModule {
    enum I { static let lowDrive = 0, midDrive = 1, highDrive = 2, output = 3, lowX = 4, highX = 5, mode = 6, link = 7, bypass = 8 }
    override var bypassIndex: Int? { I.bypass }
    override var latencySamples: Int { Oversampler2x.latency }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.satx", displayName: "SAT-X", subtitle: "Multi-band saturation",
        category: .distortion, searchTags: ["saturation", "multiband", "harmonics", "tube", "tape", "transistor", "exciter", "warmth"],
        parameters: [.dial("satx.low", "LOW DRIVE", 3), .dial("satx.mid", "MID DRIVE", 3), .dial("satx.high", "HIGH DRIVE", 2),
                     .db("satx.output", "OUTPUT", -18, 6, 0), .hz("satx.lowx", "LOW XOVER", 60, 600, 200), .hz("satx.highx", "HIGH XOVER", 1500, 12000, 4000),
                     .steps("satx.mode", label: "MODE", names: ["TUBE", "TAPE", "TRANS"], defaultIndex: 0),
                     .toggle("satx.link", label: "LINK", defaultOn: true), .bypass("satx.bypass")],
        dryWetIsCorrelated: true, make: { SatXModule(descriptor: SatXModule.descriptor) })
    final class Chan {
        let os = Oversampler2x()
        var x1 = LR4(), x2 = LR4(), ap = LR4Allpass(), dcL = DCBlocker(), dcM = DCBlocker(), dcH = DCBlocker()
        /// The same filters as the native core reads them, copied in and out around each chunk:
        /// x1, x2, the allpass (four biquads each), then the low, mid and high DC blockers.
        private let bq = UnsafeMutablePointer<daw_biquad>.allocate(capacity: 12)
        private let dc = UnsafeMutablePointer<daw_dcblock>.allocate(capacity: 3)
        deinit { bq.deallocate(); dc.deallocate() }
        func reset() { os.reset(); x1.reset(); x2.reset(); ap.reset(); dcL.reset(); dcM.reset(); dcH.reset() }
        /// The three bands at twice the rate (Native/Saturation.cpp), `x2r`: 2 × `n` samples in place.
        func run(_ x2r: UnsafeMutablePointer<Float>, _ n: Int, _ lanes: ChunkLanes, mode: Int) {
            x1.save(bq); x2.save(bq + 4); ap.lp.save(bq + 8)
            dc[0] = dcL.native; dc[1] = dcM.native; dc[2] = dcH.native
            daw_satx_2x(bq, bq + 4, bq + 8, dc, lanes[0], lanes[1], lanes[2], Int32(mode), SatXModule.tubeBias, SatXModule.tubeBiasLevel, x2r, n)
            x1.load(bq); x2.load(bq + 4); ap.lp.load(bq + 8)
            dcL.native = dc[0]; dcM.native = dc[1]; dcH.native = dc[2]
        }
    }
    private let chans: [Chan] = [Chan(), Chan()]
    private var dLo = Glide(1), dMid = Glide(1), dHi = Glide(1), outG = Glide(1), comp = Glide(1)
    private var mode = 0
    private static let tubeBias: Float = 0.35, tubeBiasLevel = Tube.triode(tubeBias)
    override func reset() { super.reset(); for c in chans { c.reset() } }
    override func update() {
        let f2 = sampleRate * 2
        for c in chans {
            c.x1.set(frequency: Double(p(I.lowX)), sampleRate: f2)
            c.x2.set(frequency: Double(p(I.highX)), sampleRate: f2)
            c.ap.set(frequency: Double(p(I.highX)), sampleRate: f2)
        }
        let a = tenths(p(I.lowDrive)), m = tenths(p(I.midDrive)), h = tenths(p(I.highDrive))
        dLo.target = 1 + a * a * 15; dMid.target = 1 + m * m * 15; dHi.target = 1 + h * h * 15
        mode = step(I.mode)
        outG.target = dbToLin(p(I.output))
        // LINK: drive raises harmonics, not volume (compensate the average drive).
        comp.target = on(I.link) ? 1 / (1 + (a + m + h) / 3 * 1.6) : 1
        readoutValue = (a + m + h) / 3
    }
    /// Per-frame LOW / MID / HIGH drive for the 2x bands, and the output gain.
    private let lanes = ChunkLanes(4)
    // The MODE curves (Native/Saturation.cpp): TUBE is a class-A triode biased off centre, so it
    // stays even-harmonic as it is driven (centred, both sides of the curve flattened alike and
    // it turned odd), 1 / 0.887 restoring the small-signal gain the bias point takes; TAPE the
    // soft cubic knee; TRANS a harder odd-harmonic knee. Each tamed by max(1, drive / 2).
    override func renderFX(_ b: StereoBlock) {
        let cl = chans[0], cr = chans[1]
        var done = 0
        while done < b.frames {
            let n = min(Oversampler2x.chunk, b.frames - done)
            let l0 = b.left + done, r0 = b.right + done
            let lo = lanes[0], mid = lanes[1], hi = lanes[2], gain = lanes[3]
            for i in 0..<n { lo[i] = dLo.next(); mid[i] = dMid.next(); hi[i] = dHi.next(); gain[i] = outG.next() * comp.next() }
            Oversampler2x.oversampled(cl.os, l0, cr.os, r0, n) { wl, wr, _ in
                cl.run(wl, n, lanes, mode: mode); cr.run(wr, n, lanes, mode: mode)
            }
            for i in 0..<n { l0[i] = l0[i] * gain[i] * 1.5; r0[i] = r0[i] * gain[i] * 1.5 }
            done += n
        }
    }
}
