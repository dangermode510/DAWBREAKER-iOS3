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
    /// The two lines, their taps (a new time crossfades to the new tap in 5 ms: a rack digital
    /// delay's jump, no pitch sweep), the loop's filters and the FEEDBACK / WIDTH / OUTPUT glides:
    /// the sample loop runs in the native core (Native/Delays.cpp).
    private var d = DAWDigitalDelay(left: DAWDelay(), right: DAWDelay(), tapLeft: CrossfadeTap(), tapRight: CrossfadeTap(),
                                    lowCut: DAWBiquadLanes(), highCut: DAWBiquadLanes(), feedback: DAWRamp(value: 0.4, target: 0.4),
                                    width: DAWRamp(value: 0.5, target: 0.5), output: DAWRamp(value: 1, target: 1), fadeStep: 0)
    deinit { d.left.free(); d.right.free() }
    private var tap = TapTempo()
    private var tapTime: Double = 0          // seconds, 0 = knobs rule
    private var knobsAtTap: (Float, Float) = (0, 0)
    private var lastLC: Float = 0, lastHC: Float = 0
    /// The longest echo: the rack keeps it awake this long after the input stops (no cut echoes).
    override var silentTailSeconds: Double { 5.1 }
    override func prepareFX() {
        d.left.prepare(maxSeconds: silentTailSeconds, sampleRate: sampleRate); d.right.prepare(maxSeconds: silentTailSeconds, sampleRate: sampleRate)
        d.fadeStep = CrossfadeTap.fadeStep(sampleRate: sampleRate)
        lastLC = 0; lastHC = 0
    }
    override func reset() {
        super.reset(); d.left.reset(); d.right.reset(); d.lowCut.reset(); d.highCut.reset(); d.tapLeft.snap(); d.tapRight.snap()
    }
    /// A TIME knob's position as a note value from syncDivisions (skipping FREE), in seconds.
    static func synced(_ ms: Float, tempo: Double) -> Double {
        let k = log(Double(ms) / 20) / log(250)
        let i = 1 + min(syncDivisions.count - 2, max(0, Int(k * Double(syncDivisions.count - 1))))
        return syncDivisions[i].1 * 60 / tempo
    }
    /// The left and right delays in seconds before TAP (SYNC, LINK), as the module plays them
    /// and its face draws them.
    static func seconds(timeL: Float, timeR: Float, sync: Bool, link: Bool, tempo: Double) -> (Double, Double) {
        let sl = sync ? synced(timeL, tempo: tempo) : Double(timeL) / 1000
        let sr = link ? sl : (sync ? synced(timeR, tempo: tempo) : Double(timeR) / 1000)
        return (sl, sr)
    }
    override func update() {
        let fs = sampleRate
        if tap.check(p(I.tap) >= 0.5 ? 1 : 0, sampleRate: fs) { tapTime = tap.seconds; knobsAtTap = (p(I.timeL), p(I.timeR)) }
        if tapTime > 0 && (abs(p(I.timeL) - knobsAtTap.0) > 1 || abs(p(I.timeR) - knobsAtTap.1) > 1) { tapTime = 0 }
        let link = on(I.link)
        var (sl, sr) = Self.seconds(timeL: p(I.timeL), timeR: p(I.timeR), sync: on(I.sync), link: link, tempo: ModuleClock.tempo)
        if tapTime > 0 { let r = sr / max(sl, 0.001); sl = tapTime; sr = link ? tapTime : tapTime * r }
        d.tapLeft.set(Float(min(5, sl) * fs), sampleRate: fs); d.tapRight.set(Float(min(5, sr) * fs), sampleRate: fs)
        d.feedback.target = tenths(p(I.feedback)) * 0.98
        d.width.target = p(I.width) / 100
        d.output.target = p(I.output) <= -59.5 ? 0 : dbToLin(p(I.output))
        if p(I.lowCut) != lastLC { lastLC = p(I.lowCut); d.lowCut.set(.highpass, frequency: Double(lastLC), q: 0.707, sampleRate: fs) }
        if p(I.highCut) != lastHC { lastHC = p(I.highCut); d.highCut.set(.lowpass, frequency: Double(lastHC), q: 0.707, sampleRate: fs) }
    }
    override func renderFX(_ b: StereoBlock) {
        tap.advance(b.frames)
        daw_digital_delay_run(&d, b.left, b.right, b.frames)
        readoutValue = d.tapLeft.delay / Float(sampleRate) * 1000      // ms: the TIME display and the TAP lamp's flash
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
    /// Both heads, the tilt's split, the glides and the feedback: the sample loop runs in the
    /// native core (Native/Delays.cpp).
    private var v = DAWReverse(l: ReverseReader(), r: ReverseReader(), splitL: daw_onepole(), splitR: daw_onepole(),
                               feedback: DAWRamp(0.25), low: DAWRamp(1), high: DAWRamp(1), output: DAWRamp(1),
                               lastL: 0, lastR: 0, freeze: false)
    deinit { v.l.free(); v.r.free() }
    /// The longest echo: the rack keeps it awake this long after the input stops (no cut echoes).
    override var silentTailSeconds: Double { 4.1 }
    override func prepareFX() {
        v.l.prepare(maxSeconds: silentTailSeconds, sampleRate: sampleRate); v.r.prepare(maxSeconds: silentTailSeconds, sampleRate: sampleRate)
        v.splitL.setLowpass(frequency: 900, sampleRate: sampleRate); v.splitR.setLowpass(frequency: 900, sampleRate: sampleRate)
    }
    override func reset() { super.reset(); v.l.reset(); v.r.reset(); v.splitL.reset(); v.splitR.reset(); v.lastL = 0; v.lastR = 0 }
    override func update() {
        let bpm = on(I.sync) ? ModuleClock.tempo : 120
        let sec = ReverseModule.beats[min(4, max(0, step(I.time)))] * 60 / bpm
        let len = Float(min(4, sec * Double(p(I.window)) / 100) * sampleRate)
        v.l.lengthTarget = len; v.r.lengthTarget = len
        let f = p(I.crossfade) / 100 * 0.5
        v.l.fade = f; v.r.fade = f
        v.feedback.target = p(I.feedback) / 100 * 0.9
        let t = p(I.tone) / 12          // tilt: −1 dark … +1 bright, about ±6 dB at the ends
        v.low.target = dbToLin(-t * 6); v.high.target = dbToLin(t * 6)
        v.output.target = dbToLin(p(I.output))
        v.freeze = on(I.freeze)
    }
    override func renderFX(_ b: StereoBlock) {
        daw_reverse_run(&v, b.left, b.right, b.frames)
        readoutValue = v.l.progress     // 0 … 1 through the window: the screen's play head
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
    /// The tape loop, its heads' mono filters (TONE low-pass, head bump, loop high-pass), the
    /// glides (TIME in samples) and the motor's wow, flutter and drift: the sample loop runs in
    /// the native core (Native/Delays.cpp).
    private var t = DAWTapeEcho(line: DAWDelay(), tone: daw_biquad(), headBump: daw_biquad(), loopHP: daw_biquad(),
                                time: DAWRamp(value: 18000, target: 18000), feedback: DAWRamp(value: 0.4, target: 0.4),
                                record: DAWRamp(value: 1, target: 1), wow: DAWRamp(value: 0, target: 0), flutter: DAWRamp(value: 0, target: 0),
                                echo: DAWRamp(value: 1, target: 1), output: DAWRamp(value: 1, target: 1),
                                wowPhase: 0, flutterPhase: 0, drift: 0, last: 0, wowStep: 0, flutterStep: 0,
                                noise: AudioRandom(seed: 0x7E57).state)
    deinit { t.line.free() }
    private var tap = TapTempo()
    private var tapTime: Double = 0, knobAtTap: Float = 0, lastTone: Float = -1
    /// The longest echo: the rack keeps it awake this long after the input stops (no cut echoes).
    override var silentTailSeconds: Double { 4.3 }
    override func prepareFX() {
        t.line.prepare(maxSeconds: silentTailSeconds, sampleRate: sampleRate)
        t.headBump.set(.peak, frequency: 110, q: 0.9, gainDB: 2.5, sampleRate: sampleRate)
        t.loopHP.set(.highpass, frequency: 90, q: 0.6, sampleRate: sampleRate)
        let fs = Float(sampleRate)
        t.wowStep = 0.7 / fs; t.flutterStep = 6.5 / fs
        lastTone = -1
    }
    override func reset() {
        super.reset(); t.line.reset(); t.tone.reset(); t.headBump.reset(); t.loopHP.reset(); t.last = 0; t.time.value = t.time.target
    }
    override func update() {
        let fs = sampleRate
        if tap.check(p(I.tap) >= 0.5 ? 1 : 0, sampleRate: fs) { tapTime = min(4, max(0.06, tap.seconds)); knobAtTap = p(I.time) }
        if tapTime > 0 && abs(p(I.time) - knobAtTap) > 1 { tapTime = 0 }
        let sec = tapTime > 0 ? tapTime : Double(p(I.time)) / 1000
        t.time.target = Float(sec * fs)
        t.feedback.target = p(I.feedback) / 100 * 0.95            // at 100 the repeats ring on for many seconds
        t.record.target = 0.4 + tenths(p(I.record)) * 2.6
        t.wow.target = tenths(p(I.wow)); t.flutter.target = tenths(p(I.flutter))
        t.echo.target = on(I.echoOn) ? 1 : 0
        t.output.target = p(I.output) <= -59.5 ? 0 : dbToLin(p(I.output))
        if p(I.tone) != lastTone {
            lastTone = p(I.tone)
            t.tone.set(.lowpass, frequency: Double(1500 * powf(8, tenths(lastTone))), q: 0.6, sampleRate: fs)  // 1.5 … 12 kHz
        }
    }
    override func renderFX(_ b: StereoBlock) {
        tap.advance(b.frames)
        daw_tape_echo_run(&t, b.left, b.right, b.frames)
        readoutValue = 375 / max(60, t.time.value / Float(sampleRate) * 1000)   // reel speed relative to 375 ms
    }
}
