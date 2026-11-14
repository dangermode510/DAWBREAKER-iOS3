// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - DELAY modules of the new lineup
//
// All three pass the dry signal straight through and add their echoes on top (as an insert
// delay on a channel), so none adds latency. Delay-time changes glide (a short pitch sweep, the
// way hardware does it) instead of jumping, so turning TIME never clicks.

/// Taps from a parameter that flips on each press: the time between the last two presses.
struct TapTempo {
    private var last: Float = -1
    private var since = 0
    private(set) var seconds: Double = 0
    /// Call from `update()` with the TAP parameter's value; true when a new time was tapped.
    mutating func check(_ value: Float, sampleRate: Double) -> Bool {
        defer { last = value }
        guard last >= 0, value != last else { return false }
        let s = Double(since) / sampleRate
        since = 0
        guard s > 0.06, s < 5 else { return false }
        seconds = s
        return true
    }
    /// Call from `renderFX` with the block length.
    mutating func advance(_ frames: Int) { if since < 1 << 30 { since += frames } }
}

// MARK: DIGITAL DELAY — rack digital delays
//
// Clean stereo delay: TIME L / TIME R (20 ms … 5 s), FEEDBACK, WIDTH (cross-feed: 0 keeps each
// side to itself, 100 ping-pongs fully), LOW CUT and HIGH CUT inside the feedback loop so the
// repeats thin and darken. SYNC snaps both times to note values at the host tempo, LINK makes
// TIME R follow TIME L, TAP sets the time from the last two presses (until a TIME knob moves).
// The TIME display shows the left time in ms; the lamp by TAP flashes at that time.

final class DigitalDelayModule: FXModule {
    enum I { static let timeL = 0, timeR = 1, feedback = 2, width = 3, lowCut = 4, highCut = 5, output = 6, sync = 7, link = 8, tap = 9, bypass = 10 }
    override var bypassIndex: Int? { I.bypass }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.digidelay", displayName: "DIGITAL DELAY", subtitle: "Rack digital delays",
        category: .delay, searchTags: ["delay", "echo", "digital", "stereo", "ping pong", "tap", "sync"],
        parameters: [.ms("dd.timel", "TIME L", 20, 5000, 375).instant, .ms("dd.timer", "TIME R", 20, 5000, 500).instant,
                     .dial("dd.feedback", "FEEDBACK", 4), .pct("dd.width", "WIDTH", 50),
                     .hz("dd.lowcut", "LOW CUT", 20, 640, 80), .hz("dd.highcut", "HIGH CUT", 1000, 20000, 8000),
                     .db("dd.output", "OUTPUT", -60, 12, 0), .toggle("dd.sync", label: "SYNC"), .toggle("dd.link", label: "LINK"),
                     .toggle("dd.tap", label: "TAP"), .bypass("dd.bypass")],
        dryWetIsCorrelated: true, make: { DigitalDelayModule(descriptor: DigitalDelayModule.descriptor) })
    private let dl = DelayLine(), dr = DelayLine()
    private var lc = DAWStereoBiquad(), hc = DAWStereoBiquad()
    /// A new time crossfades to the new tap in 5 ms (a rack digital delay's jump, no pitch sweep).
    private var tL = CrossfadeTap(), tR = CrossfadeTap(), fb = Glide(0.4), width = Glide(0.5), outG = Glide(1)
    private var tap = TapTempo()
    private var tapTime: Double = 0          // seconds, 0 = knobs rule
    private var knobsAtTap: (Float, Float) = (0, 0)
    private var lastLC: Float = 0, lastHC: Float = 0
    /// The longest echo: the rack keeps it awake this long after the input stops (no cut echoes).
    override var silentTailSeconds: Double { 5.1 }
    override func prepareFX() {
        dl.prepare(maxSeconds: silentTailSeconds, sampleRate: sampleRate); dr.prepare(maxSeconds: silentTailSeconds, sampleRate: sampleRate)
        lastLC = 0; lastHC = 0
    }
    override func reset() { super.reset(); dl.reset(); dr.reset(); lc.reset(); hc.reset(); tL.snap(); tR.snap() }
    /// A TIME knob's position as a note value from syncDivisions (skipping FREE).
    private func synced(_ ms: Float) -> Double {
        let k = log(Double(ms) / 20) / log(250)
        let i = 1 + min(syncDivisions.count - 2, max(0, Int(k * Double(syncDivisions.count - 1))))
        return syncDivisions[i].1 * 60 / ModuleClock.tempo
    }
    override func update() {
        let fs = sampleRate
        if tap.check(p(I.tap) >= 0.5 ? 1 : 0, sampleRate: fs) { tapTime = tap.seconds; knobsAtTap = (p(I.timeL), p(I.timeR)) }
        if tapTime > 0 && (abs(p(I.timeL) - knobsAtTap.0) > 1 || abs(p(I.timeR) - knobsAtTap.1) > 1) { tapTime = 0 }
        let sync = on(I.sync), link = on(I.link)
        var sl = on(I.sync) ? synced(p(I.timeL)) : Double(p(I.timeL)) / 1000
        var sr = link ? sl : (sync ? synced(p(I.timeR)) : Double(p(I.timeR)) / 1000)
        if tapTime > 0 { let r = sr / max(sl, 0.001); sl = tapTime; sr = link ? tapTime : tapTime * r }
        tL.set(Float(min(5, sl) * fs), sampleRate: fs); tR.set(Float(min(5, sr) * fs), sampleRate: fs)
        fb.target = tenths(p(I.feedback)) * 0.98
        width.target = p(I.width) / 100
        outG.target = p(I.output) <= -59.5 ? 0 : dbToLin(p(I.output))
        if p(I.lowCut) != lastLC { lastLC = p(I.lowCut); lc.set(.highpass, frequency: Double(lastLC), q: 0.707, sampleRate: fs) }
        if p(I.highCut) != lastHC { lastHC = p(I.highCut); hc.set(.lowpass, frequency: Double(lastHC), q: 0.707, sampleRate: fs) }
    }
    override func renderFX(_ b: StereoBlock) {
        tap.advance(b.frames)
        for i in 0..<b.frames {
            let a = tL.read(dl, sampleRate: sampleRate), c = tR.read(dr, sampleRate: sampleRate)
            let f = fb.next(), w = width.next() * 0.5, g = outG.next()
            let xl = b.left[i], xr = b.right[i]
            // The loop: filtered repeats, cross-fed by WIDTH, softly limited so 10 never runs away.
            let rl = hc.l.process(lc.l.process(a)), rr = hc.r.process(lc.r.process(c))
            let ml = rl * (1 - w) + rr * w, mr = rr * (1 - w) + rl * w
            dl.push(xl + Shaper.tanhFast(ml * f))
            dr.push(xr + Shaper.tanhFast(mr * f))
            b.left[i] = (xl + a * 0.7) * g
            b.right[i] = (xr + c * 0.7) * g
        }
        readoutValue = tL.delay / Float(sampleRate) * 1000      // ms: the TIME display and the TAP lamp's flash
    }
}

// MARK: REVERSE — reverse delay
//
// Each window of the input is played backwards (two heads, crossfaded so the seams never click)
// and added to the dry signal. TIME picks the note value (with SYNC at the host tempo, without
// it at 120 BPM); WINDOW is how much of that time each backwards slice lasts; CROSSFADE how
// soft the seams are; FEEDBACK sends the reversed signal back in for cascading swells. FREEZE
// stops recording so the current slice repeats. TONE tilts dark (−) or bright (+). The screen
// shows the play head running backwards through the window.

final class ReverseModule: FXModule {
    enum I { static let time = 0, feedback = 1, window = 2, crossfade = 3, tone = 4, output = 5, sync = 6, freeze = 7, bypass = 8 }
    override var bypassIndex: Int? { I.bypass }
    static let names = ["1/32", "1/16", "1/8", "1/4", "1/2"]
    static let beats: [Double] = [0.125, 0.25, 0.5, 1, 2]
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.reverse", displayName: "REVERSE", subtitle: "Reverse delay with freeze",
        category: .delay, searchTags: ["reverse", "backwards", "delay", "swell", "freeze"],
        parameters: [.steps("rv.time", label: "TIME", names: ReverseModule.names, defaultIndex: 2), .pct("rv.feedback", "FEEDBACK", 25),
                     .pct("rv.window", "WINDOW", 90, 10, 100), .pct("rv.crossfade", "CROSSFADE", 25),
                     .db("rv.tone", "TONE", -12, 12, 0), .db("rv.output", "OUTPUT", -12, 12, 0),
                     .toggle("rv.sync", label: "SYNC", defaultOn: true), .toggle("rv.freeze", label: "FREEZE"), .bypass("rv.bypass")],
        dryWetIsCorrelated: true, make: { ReverseModule(descriptor: ReverseModule.descriptor) })
    private let rl = ReverseReader(), rr = ReverseReader()
    private var split = DAWOnePole()
    private var splitR = DAWOnePole()
    private var fb = Glide(0.25), lo = Glide(1), hi = Glide(1), outG = Glide(1)
    private var lastL: Float = 0, lastR: Float = 0
    private var freeze = false
    /// The longest echo: the rack keeps it awake this long after the input stops (no cut echoes).
    override var silentTailSeconds: Double { 4.1 }
    override func prepareFX() {
        rl.prepare(maxSeconds: silentTailSeconds, sampleRate: sampleRate); rr.prepare(maxSeconds: silentTailSeconds, sampleRate: sampleRate)
        split.setLowpass(frequency: 900, sampleRate: sampleRate); splitR.setLowpass(frequency: 900, sampleRate: sampleRate)
    }
    override func reset() { super.reset(); rl.reset(); rr.reset(); split.reset(); splitR.reset(); lastL = 0; lastR = 0 }
    override func update() {
        let bpm = on(I.sync) ? ModuleClock.tempo : 120
        let sec = ReverseModule.beats[min(4, max(0, step(I.time)))] * 60 / bpm
        let len = Float(min(4, sec * Double(p(I.window)) / 100) * sampleRate)
        rl.lengthTarget = len; rr.lengthTarget = len
        let f = p(I.crossfade) / 100 * 0.5
        rl.fade = f; rr.fade = f
        fb.target = p(I.feedback) / 100 * 0.9
        let t = p(I.tone) / 12          // tilt: −1 dark … +1 bright, about ±6 dB at the ends
        lo.target = dbToLin(-t * 6); hi.target = dbToLin(t * 6)
        outG.target = dbToLin(p(I.output))
        freeze = on(I.freeze)
    }
    override func renderFX(_ b: StereoBlock) {
        for i in 0..<b.frames {
            let f = fb.next(), l = lo.next(), h = hi.next(), g = outG.next()
            let xl = b.left[i], xr = b.right[i]
            var wl = rl.process(xl + lastL * f, frozen: freeze)
            var wr = rr.process(xr + lastR * f, frozen: freeze)
            lastL = wl; lastR = wr
            let al = split.process(wl), ar = splitR.process(wr)
            wl = al * l + (wl - al) * h; wr = ar * l + (wr - ar) * h
            b.left[i] = (xl + wl) * g
            b.right[i] = (xr + wr) * g
        }
        readoutValue = rl.progress     // 0 … 1 through the window: the screen's play head
    }
}

// MARK: TAPE ECHO — tape-loop echo units
//
// A loop of tape past a record head and a playback head: TIME (60 ms … 4 s) is the motor speed,
// so turning it bends the pitch of the repeats as the tape speeds up or slows down. RECORD LEVEL
// drives the record head into tape saturation, FEEDBACK sends playback back to the record head
// (past about 90 it builds into the runaway oscillation), TONE darkens the playback, WOW and
// FLUTTER wobble the speed slowly and quickly. ECHO ON brings the echoes in and out; TAP sets
// the time from two presses. The reels turn at the tape's speed; the meter reads OUTPUT.

final class TapeEchoUnitModule: FXModule {
    enum I { static let time = 0, feedback = 1, record = 2, tone = 3, wow = 4, flutter = 5, output = 6, echoOn = 7, tap = 8, bypass = 9 }
    override var bypassIndex: Int? { I.bypass }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.tapeechounit", displayName: "TAPE ECHO", subtitle: "Tape-loop echo units",
        category: .delay, searchTags: ["tape", "echo", "delay", "wow", "flutter", "vintage", "space"],
        parameters: [.ms("te.time", "TIME", 60, 4000, 375), .pct("te.feedback", "FEEDBACK", 40), .dial("te.record", "RECORD LEVEL", 5),
                     .dial("te.tone", "TONE", 6), .dial("te.wow", "WOW", 2), .dial("te.flutter", "FLUTTER", 2),
                     .db("te.output", "OUTPUT", -60, 6, 0), .toggle("te.echo", label: "ECHO ON", defaultOn: true),
                     .toggle("te.tap", label: "TAP"), .bypass("te.bypass")],
        dryWetIsCorrelated: true, make: { TapeEchoUnitModule(descriptor: TapeEchoUnitModule.descriptor) })
    private let line = DelayLine()
    private var time = Glide(18000)
    private var fb = Glide(0.4), rec = Glide(1), wow = Glide(0), flut = Glide(0), echo = Glide(1), outG = Glide(1)
    private var toneLP = DAWBiquad(), headBump = DAWBiquad(), loopHP = DAWBiquad()
    private var wowPh: Float = 0, flPh: Float = 0, noise = AudioRandom(seed: 0x7E57), drift: Float = 0
    private var tap = TapTempo()
    private var tapTime: Double = 0, knobAtTap: Float = 0, lastTone: Float = -1
    private var last: Float = 0
    /// The longest echo: the rack keeps it awake this long after the input stops (no cut echoes).
    override var silentTailSeconds: Double { 4.3 }
    override func prepareFX() {
        line.prepare(maxSeconds: silentTailSeconds, sampleRate: sampleRate)
        headBump.set(.peak, frequency: 110, q: 0.9, gainDB: 2.5, sampleRate: sampleRate)
        loopHP.set(.highpass, frequency: 90, q: 0.6, sampleRate: sampleRate)
        lastTone = -1
    }
    override func reset() { super.reset(); line.reset(); toneLP.reset(); headBump.reset(); loopHP.reset(); last = 0; time.snap() }
    override func update() {
        let fs = sampleRate
        if tap.check(p(I.tap) >= 0.5 ? 1 : 0, sampleRate: fs) { tapTime = min(4, max(0.06, tap.seconds)); knobAtTap = p(I.time) }
        if tapTime > 0 && abs(p(I.time) - knobAtTap) > 1 { tapTime = 0 }
        let sec = tapTime > 0 ? tapTime : Double(p(I.time)) / 1000
        time.target = Float(sec * fs)
        fb.target = p(I.feedback) / 100 * 0.95            // at 100 the repeats ring on for many seconds
        rec.target = 0.4 + tenths(p(I.record)) * 2.6
        wow.target = tenths(p(I.wow)); flut.target = tenths(p(I.flutter))
        echo.target = on(I.echoOn) ? 1 : 0
        outG.target = p(I.output) <= -59.5 ? 0 : dbToLin(p(I.output))
        if p(I.tone) != lastTone {
            lastTone = p(I.tone)
            toneLP.set(.lowpass, frequency: Double(1500 * powf(8, tenths(lastTone))), q: 0.6, sampleRate: fs)  // 1.5 … 12 kHz
        }
    }
    override func renderFX(_ b: StereoBlock) {
        tap.advance(b.frames)
        let fs = Float(sampleRate)
        let wowInc = 0.7 / fs, flInc = 6.5 / fs
        for i in 0..<b.frames {
            // The motor: speed changes take a moment (the tape has inertia).
            let t = time.next(0.00012)
            wowPh += wowInc; if wowPh >= 1 { wowPh -= 1 }
            flPh += flInc; if flPh >= 1 { flPh -= 1 }
            drift += (noise.bipolar() - drift) * 0.0005
            let w = wow.next(), fl = flut.next()
            let mod = 1 + w * 0.006 * (sinf(wowPh * 2 * .pi) + drift * 2) + fl * 0.0015 * sinf(flPh * 2 * .pi)
            let play = line.read(t * mod)
            let r = rec.next(), f = fb.next(), e = echo.next(Glide.switchRate), g = outG.next()
            let xl = b.left[i], xr = b.right[i]
            // Record head: input plus feedback, saturated by the tape.
            let into = (xl + xr) * 0.5 * e + last * f
            let taped = Shaper.tanhFast(into * r) / r * 1.2       // loud: tape squash; quiet: unity
            line.push(taped)
            let played = toneLP.process(play)
            let out = headBump.process(played)
            last = loopHP.process(played)
            let wet = out * e
            b.left[i] = (xl + wet) * g
            b.right[i] = (xr + wet) * g
        }
        readoutValue = 375 / max(60, time.value / fs * 1000)   // reel speed relative to 375 ms
    }
}
