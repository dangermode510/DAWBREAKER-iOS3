// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - MOTION PAD: touch performance effects on an XY pad (stock Audio FX)
//
// (Named MOTION PAD: the 500 RACK already has a MOTION module, tremolo and auto-pan.)
//
// Hold a finger on the pad and the effect plays; X and Y play its two controls; let go and it
// returns over RELEASE (HOLD keeps it on). Five units, always in this order: REPEAT (loops the
// last slice, X its length on the song's grid, at a pitch), TAPE (slows to a stop and spins back
// up), GATE (stutters on the grid, at a width), FILTER (one knob: low-pass below the centre,
// high-pass above, open in the middle, with resonance) and ECHO (a tempo-locked delay the touch
// throws sound into: its tail rings on after the finger lifts). A MODE is a performance macro: it
// says which units play and what X and Y move. CUSTOM picks X's and Y's control from the list.
// SYNC (on) puts every time on the song's grid; off, times run free in milliseconds.
// GESTURE: RECORD keeps X, Y and the touch over 1–8 bars; PLAY plays them back in time with the
// song. The recording is saved in the song (extras numbers "gesture": 3 × 256 points).
// No latency; fixed memory (a 4-second ring for REPEAT and TAPE, 2.5 seconds of ECHO).

enum MotionPad {
    static let typeID = "danger.motionpad"
    static let modes = ["FILTER", "ECHO", "REPEAT", "STUTTER", "TAPE STOP", "DUB", "BREAKDOWN", "CUSTOM"]
    enum Mode: Int { case filter = 0, echo, repeatLoop, stutter, tapeStop, dub, breakdown, custom }
    /// The controls X and Y can play in CUSTOM.
    static let targets = ["—", "FILTER", "RESONANCE", "ECHO TIME", "ECHO FEEDBACK", "REPEAT LENGTH", "REPEAT PITCH",
                          "GATE RATE", "GATE WIDTH", "TAPE STOP"]
    enum Target: Int { case none = 0, filter, resonance, echoTime, echoFeedback, repeatLength, repeatPitch, gateRate, gateWidth, tapeStop }
    /// Note lengths X steps through with SYNC (beats), longest first.
    static let echoBeats: [Double] = [2, 1.5, 1, 0.75, 2.0 / 3, 0.5, 0.375, 1.0 / 3, 0.25, 0.1875, 0.125]
    static let repeatBeats: [Double] = [2, 1, 0.5, 1.0 / 3, 0.25, 1.0 / 6, 0.125, 0.0625, 0.03125]
    static let gateBeats: [Double] = [1, 0.5, 1.0 / 3, 0.25, 1.0 / 6, 0.125, 1.0 / 12, 0.0625, 0.03125]
    static let tapeBeats: [Double] = [8, 4, 2, 1, 0.5, 0.25]
    static let gestureModes = ["OFF", "RECORD", "PLAY"]
    static let gestureLengths = ["1 BAR", "2 BARS", "4 BARS", "8 BARS"]
    static let gestureBars: [Double] = [1, 2, 4, 8]
    static let gesturePoints = 256
    static let ringSeconds = 4.0, echoSeconds = 2.5

    static let params: [KitParam] = [
        .steps("mp.mode", "MODE", modes, 0),
        .knob("mp.x", "X", 0, 100, 50, .percent),
        .knob("mp.y", "Y", 0, 100, 50, .percent),
        .toggle("mp.touch", "TOUCH"),
        .toggle("mp.hold", "HOLD"),
        .steps("mp.xtarget", "X CONTROL", targets, 1),
        .steps("mp.ytarget", "Y CONTROL", targets, 2),
        .toggle("mp.sync", "SYNC", on: true),
        .knob("mp.echo", "ECHO LEVEL", 0, 100, 60, .percent),
        .time("mp.release", "RELEASE", 2000, 120),
        .steps("mp.gesture", "GESTURE", gestureModes, 0, auto: false),
        .steps("mp.gestureLen", "LENGTH", gestureLengths, 1, auto: false),
        .knob("mp.mix", "MIX", 0, 100, 100, .percent),
        .knob("mp.output", "OUTPUT", -24, 12, 0, .decibels),
    ]
    static let ix = KitIndex(params)
    static let mode = ix["mp.mode"], x = ix["mp.x"], y = ix["mp.y"], touch = ix["mp.touch"], hold = ix["mp.hold"]
    static let xTarget = ix["mp.xtarget"], yTarget = ix["mp.ytarget"], sync = ix["mp.sync"], echo = ix["mp.echo"]
    static let release = ix["mp.release"], gesture = ix["mp.gesture"], gestureLen = ix["mp.gestureLen"]
    static let mix = ix["mp.mix"], output = ix["mp.output"]

    /// What X and Y play in a mode (CUSTOM: the chosen controls).
    static func axes(_ mode: Mode, x xt: Target, y yt: Target) -> (Target, Target) {
        switch mode {
        case .filter: return (.filter, .resonance)
        case .echo: return (.echoTime, .echoFeedback)
        case .repeatLoop: return (.repeatLength, .repeatPitch)
        case .stutter: return (.gateRate, .gateWidth)
        case .tapeStop: return (.tapeStop, .none)
        case .dub: return (.filter, .echoFeedback)
        case .breakdown: return (.repeatLength, .filter)
        case .custom: return (xt, yt)
        }
    }
    /// The units a target belongs to (bit 0 REPEAT, 1 TAPE, 2 GATE, 3 FILTER, 4 ECHO).
    static func unit(_ t: Target) -> Int {
        switch t {
        case .none: return 0
        case .repeatLength, .repeatPitch: return 1
        case .tapeStop: return 2
        case .gateRate, .gateWidth: return 4
        case .filter, .resonance: return 8
        case .echoTime, .echoFeedback: return 16
        }
    }
    static func pick(_ list: [Double], _ amount: Double) -> Double {
        list[min(list.count - 1, max(0, Int(amount * Double(list.count))))]
    }
    static func gestureBeats(_ index: Int, beatsPerBar: Double) -> Double {
        gestureBars[min(max(index, 0), gestureBars.count - 1)] * max(1, beatsPerBar)
    }

    /// What the face reads.
    enum Meter { static let x = 0, y = 1, touch = 2, phase = 3, hasGesture = 4, level = 5, units = 6 }
}

/// A saved GESTURE for the audio thread (nil points = none recorded).
final class MotionPadGesture {
    let points: [Float]?
    init(_ points: [Float]?) { self.points = points.flatMap { $0.count == 3 * MotionPad.gesturePoints ? $0 : nil } }
}

final class MotionPadDSP: KitEffectDSP {
    var latencySamples: Int { 0 }
    var silentTailSeconds: Double { MotionPad.echoSeconds * 4 }

    private var sampleRate: Double = 48_000
    // REPEAT / TAPE ring.
    private var ringL: UnsafeMutablePointer<Float> = .allocate(capacity: 1)
    private var ringR: UnsafeMutablePointer<Float> = .allocate(capacity: 1)
    private var ringSize = 1, mask = 0, write = 0
    // ECHO line.
    private var echoL: UnsafeMutablePointer<Float> = .allocate(capacity: 1)
    private var echoR: UnsafeMutablePointer<Float> = .allocate(capacity: 1)
    private var echoSize = 1, echoMask = 0, echoWrite = 0
    private var echoDelay: Double = 0          // frames, glides toward the target
    private var echoToneL = DAWOnePole(), echoToneR = DAWOnePole()
    // Each unit's envelope (0 = not heard): REPEAT, TAPE, GATE, FILTER, ECHO.
    private let env: UnsafeMutablePointer<Float> = {
        let p = UnsafeMutablePointer<Float>.allocate(capacity: 5)
        p.initialize(repeating: 0, count: 5)
        return p
    }()
    // REPEAT: where the loop was caught and how far into it.
    private var repeatStart = 0
    private var repeatPos: Double = 0
    private var repeatArmed = false
    // TAPE: how far behind the write head the tape reads, and its speed.
    private var tapeLag: Double = 0
    private var tapeSpeed: Double = 1
    // FILTER.
    private var ic1L: Float = 0, ic2L: Float = 0, ic1R: Float = 0, ic2R: Float = 0
    private var mixRamp = GainRamp(1), outRamp = GainRamp(1)
    // The song's place.
    private var beatPos: Double = 0
    private var lastHostBeat: Double = -1
    private var wasPlaying = false
    private var freeBeat: Double = 0
    // GESTURE.
    let gesture: UnsafeMutablePointer<Float> = {
        let p = UnsafeMutablePointer<Float>.allocate(capacity: 3 * MotionPad.gesturePoints)
        p.initialize(repeating: 0, count: 3 * MotionPad.gesturePoints)
        return p
    }()
    private(set) var hasGesture = false
    private var gestureWritten = 0
    private var lastGestureIndex = -1
    private var gestureClock: Double = 0
    // Shown.
    private var shownX: Float = 0.5, shownY: Float = 0.5, shownTouch: Float = 0, shownPhase: Float = -1
    private var level: Float = 0

    init() {}
    deinit { ringL.deallocate(); ringR.deallocate(); echoL.deallocate(); echoR.deallocate(); gesture.deallocate(); env.deallocate() }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        self.sampleRate = sampleRate
        var size = 1
        while Double(size) < MotionPad.ringSeconds * sampleRate { size <<= 1 }
        if size != ringSize {
            ringL.deallocate(); ringR.deallocate()
            ringL = .allocate(capacity: size); ringR = .allocate(capacity: size)
            ringSize = size; mask = size - 1
        }
        var e = 1
        while Double(e) < MotionPad.echoSeconds * sampleRate + 4 { e <<= 1 }
        if e != echoSize {
            echoL.deallocate(); echoR.deallocate()
            echoL = .allocate(capacity: e); echoR = .allocate(capacity: e)
            echoSize = e; echoMask = e - 1
        }
        reset()
    }

    func reset() {
        ringL.initialize(repeating: 0, count: ringSize); ringR.initialize(repeating: 0, count: ringSize)
        echoL.initialize(repeating: 0, count: echoSize); echoR.initialize(repeating: 0, count: echoSize)
        write = 0; echoWrite = 0; echoDelay = 0
        echoToneL.reset(); echoToneR.reset()
        env.initialize(repeating: 0, count: 5)
        repeatArmed = false; tapeLag = 0; tapeSpeed = 1
        ic1L = 0; ic2L = 0; ic1R = 0; ic2R = 0
        level = 0; freeBeat = 0
    }

    func take(_ object: AnyObject) {
        guard let g = object as? MotionPadGesture else { return }
        if let p = g.points {
            for i in 0..<p.count { gesture[i] = p[i].isFinite ? min(1, max(0, p[i])) : 0 }
            hasGesture = true
        } else {
            hasGesture = false
        }
    }

    /// The GESTURE just recorded (nil until a whole loop has been written).
    func recordedGesture() -> [Float]? {
        guard hasGesture else { return nil }
        return (0..<(3 * MotionPad.gesturePoints)).map { gesture[$0] }
    }

    var readout: Float { level }

    func meter(_ out: UnsafeMutablePointer<Float>) {
        out[MotionPad.Meter.x] = shownX
        out[MotionPad.Meter.y] = shownY
        out[MotionPad.Meter.touch] = shownTouch
        out[MotionPad.Meter.phase] = shownPhase
        out[MotionPad.Meter.hasGesture] = hasGesture ? 1 : 0
        out[MotionPad.Meter.level] = level
        var heard: Float = 0
        for k in 0..<5 where env[k] > 0.001 { heard += Float(1 << k) }
        out[MotionPad.Meter.units] = heard
    }

    func process(_ block: StereoBlock, _ v: KitValues) {
        let n = block.frames
        guard n > 0 else { return }
        let sr = sampleRate
        let host = ModuleClock.host
        let tempo = ModuleClock.tempo
        let playing = host?.playing ?? false
        if playing, let hb = host?.beat, hb != lastHostBeat || !wasPlaying {
            beatPos = hb
            lastHostBeat = hb
        }
        wasPlaying = playing
        let beatsPerFrame = tempo / 60 / sr
        let blockBeats = Double(n) * beatsPerFrame
        let beat0 = playing ? beatPos : freeBeat
        defer {
            if playing { beatPos += blockBeats } else { freeBeat += blockBeats }
        }

        // X, Y and the touch: the pad, or the GESTURE playing back.
        var px = v[MotionPad.x] / 100, py = v[MotionPad.y] / 100
        var touched = v.on(MotionPad.touch) || v.on(MotionPad.hold)
        runGesture(v, beat: beat0, blockBeats: blockBeats, playing: playing, x: &px, y: &py, touched: &touched)
        shownX = Float(px); shownY = Float(py); shownTouch = touched ? 1 : 0

        // What the mode plays.
        let mode = MotionPad.Mode(rawValue: min(max(v.int(MotionPad.mode), 0), MotionPad.modes.count - 1)) ?? .filter
        let xt = MotionPad.Target(rawValue: min(max(v.int(MotionPad.xTarget), 0), MotionPad.targets.count - 1)) ?? .none
        let yt = MotionPad.Target(rawValue: min(max(v.int(MotionPad.yTarget), 0), MotionPad.targets.count - 1)) ?? .none
        let (ax, ay) = MotionPad.axes(mode, x: xt, y: yt)
        var units = MotionPad.unit(ax) | MotionPad.unit(ay)
        if mode == .dub { units |= 16 }
        let sync = v.on(MotionPad.sync)
        // Each control: from X or Y when an axis plays it, else its resting value.
        func amount(_ t: MotionPad.Target, _ rest: Double) -> Double { ax == t ? px : (ay == t ? py : rest) }
        let filterPos = amount(.filter, mode == .breakdown ? 0.3 : 0.5)
        let resonance = amount(.resonance, 0.3)
        let echoAmt = amount(.echoTime, 0.55), feedback = amount(.echoFeedback, 0.45)
        let repeatAmt = amount(.repeatLength, 0.4), repeatPitch = amount(.repeatPitch, 0.5)
        let gateAmt = amount(.gateRate, 0.45), gateWidth = amount(.gateWidth, 0.5)
        let tapeAmt = amount(.tapeStop, 0.5)

        let echoFrames: Double = sync ? MotionPad.pick(MotionPad.echoBeats, echoAmt) / beatsPerFrame
                                      : (0.03 + 1.2 * pow(1 - echoAmt, 2)) * sr
        let repeatFrames = max(32, sync ? MotionPad.pick(MotionPad.repeatBeats, repeatAmt) / beatsPerFrame
                                        : (0.01 + 0.99 * pow(1 - repeatAmt, 2)) * sr)
        let repeatRate = pow(2, (repeatPitch - 0.5) * 2)       // an octave down to an octave up
        let gateLen = sync ? MotionPad.pick(MotionPad.gateBeats, gateAmt) : (0.6 - 0.58 * gateAmt) * tempo / 60
        let width = 0.1 + 0.8 * gateWidth
        let tapeFrames = max(64, sync ? MotionPad.pick(MotionPad.tapeBeats, tapeAmt) / beatsPerFrame : (2.5 - 2.4 * tapeAmt) * sr)
        let echoLevel = Float(v[MotionPad.echo] / 100)
        let fb = Float(min(0.95, feedback * 1.05))
        // FILTER: below the centre a low-pass closing to 60 Hz, above it a high-pass opening to 12 kHz.
        let lowSide = filterPos < 0.5
        let depth = min(1, abs(filterPos - 0.5) * 2 / 0.96)
        let fc = lowSide ? 20_000 * pow(60.0 / 20_000, depth) : 20 * pow(12_000.0 / 20, depth)
        let g = Float(tan(Double.pi * min(fc, 0.45 * sr) / sr))
        let k = Float(2 - 1.85 * resonance)
        let filterLive: Float = depth > 0.02 ? 1 : 0
        // Envelopes: 4 ms in, RELEASE out.
        let attack = Float(1 / max(1, 0.004 * sr))
        let releaseStep = Float(1 / max(1, v[MotionPad.release] * 0.001 * sr))
        let on = touched ? units : 0
        if touched && units & 1 != 0 && !repeatArmed {
            // REPEAT catches the slice just played.
            repeatArmed = true
            repeatStart = write
            repeatPos = 0
        }
        if !touched || units & 1 == 0 { if env[0] <= 0 { repeatArmed = false } }

        mixRamp.set(MixLaw.wet(v.f(MotionPad.mix) / 100)); mixRamp.begin(frames: n)
        outRamp.set(powf(10, v.f(MotionPad.output) / 20)); outRamp.begin(frames: n)
        echoToneL.setLowpass(frequency: 5_500, sampleRate: sr); echoToneR.setLowpass(frequency: 5_500, sampleRate: sr)
        let tapeDecel = 1 / tapeFrames
        let sizeD = Double(ringSize)
        let L = block.left, R = block.right
        var peak: Float = 0
        for i in 0..<n {
            let dl = L[i], dr = R[i]
            ringL[write] = dl; ringR[write] = dr
            for u in 0..<5 {
                let t: Float = on & (1 << u) != 0 ? 1 : 0, e = env[u]
                env[u] = t > e ? min(t, e + attack) : max(t, e - releaseStep)
            }
            var l = dl, r = dr
            // REPEAT.
            if env[0] > 0 {
                let len = min(repeatFrames, sizeD * 0.45)
                repeatPos += repeatRate
                if repeatPos >= len { repeatPos -= len * floor(repeatPos / len) }
                let p = Double(repeatStart) - len + repeatPos
                let (a, b) = read(p, sizeD)
                // Fade the loop's seam over 2 ms.
                let seam = Float(min(1, min(repeatPos, len - repeatPos) / max(1, 0.002 * sr)))
                let e = env[0]
                l += (a * seam - l) * e; r += (b * seam - r) * e
            }
            // TAPE: slow down while held, spin back up as it lets go.
            if env[1] > 0 || tapeLag > 0 {
                let want = on & 2 != 0 ? 0.0 : 1.0
                tapeSpeed += max(-tapeDecel, min(tapeDecel * 2, want - tapeSpeed))
                tapeLag = max(0, min(sizeD * 0.9, tapeLag + 1 - tapeSpeed))
                let (a, b) = read(Double(write) - tapeLag, sizeD)
                let e = env[1]
                let gain = Float(min(1, tapeSpeed * 4))      // the sound dies as the tape stops
                l += (a * gain - l) * e; r += (b * gain - r) * e
                if env[1] <= 0 { tapeLag = 0; tapeSpeed = 1 }
            }
            // GATE on the grid.
            if env[2] > 0 {
                let beat = beat0 + Double(i) * beatsPerFrame
                let phase = (beat / gateLen) - floor(beat / gateLen)
                let edge = 0.003 * sr * beatsPerFrame / gateLen   // 3 ms as a share of the gate
                let open = Float(max(0, min(1, min(phase / max(edge, 1e-9), (width - phase) / max(edge, 1e-9)))))
                let e = env[2]
                l += (l * open - l) * e; r += (r * open - r) * e
            }
            // FILTER.
            if env[3] > 0 {
                let fl = svf(l, g, k, &ic1L, &ic2L, high: !lowSide), fr = svf(r, g, k, &ic1R, &ic2R, high: !lowSide)
                let e = env[3] * filterLive
                l += (fl - l) * e; r += (fr - r) * e
            } else if ic1L != 0 || ic2L != 0 {
                ic1L = 0; ic2L = 0; ic1R = 0; ic2R = 0
            }
            // ECHO: the touch throws into it; the tail rings on.
            let want = echoFrames.isFinite ? min(echoFrames, Double(echoSize - 4)) : 4
            // A fresh echo starts at its time; a moving X glides there (the tape-echo pitch bend).
            if echoDelay < 4 { echoDelay = want } else { echoDelay += (want - echoDelay) * 0.0004 }
            let (el, er) = readEcho(Double(echoWrite) - max(4, echoDelay))
            let send = env[4]
            let inL = l * send + echoToneL.process(el) * fb, inR = r * send + echoToneR.process(er) * fb
            echoL[echoWrite] = softClip(inL); echoR[echoWrite] = softClip(inR)
            echoWrite = (echoWrite + 1) & echoMask
            l += el * echoLevel; r += er * echoLevel

            let m = mixRamp.next(), o = outRamp.next()
            L[i] = (dl + (l - dl) * m) * o
            R[i] = (dr + (r - dr) * m) * o
            peak = max(peak, abs(L[i]), abs(R[i]))
            write = (write + 1) & mask
        }
        level = max(peak, level * 0.8)
        if !level.isFinite { level = 0 }
    }

    /// RECORD writes X, Y and the touch into the loop; PLAY reads them back on the song's grid.
    private func runGesture(_ v: KitValues, beat: Double, blockBeats: Double, playing: Bool,
                            x: inout Double, y: inout Double, touched: inout Bool) {
        let mode = v.int(MotionPad.gesture)
        let loopBeats = MotionPad.gestureBeats(v.int(MotionPad.gestureLen), beatsPerBar: ModuleClock.host?.beatsPerBar ?? 4)
        let phase: Double
        if playing { phase = (beat / loopBeats).truncatingRemainder(dividingBy: 1) } else {
            gestureClock = (gestureClock + blockBeats / loopBeats).truncatingRemainder(dividingBy: 1)
            phase = gestureClock
        }
        let n = MotionPad.gesturePoints
        if mode == 1 {
            let idx = min(n - 1, max(0, Int(phase * Double(n))))
            if lastGestureIndex < 0 { gestureWritten = 0 }
            var k = lastGestureIndex < 0 || lastGestureIndex == idx ? idx : (lastGestureIndex + 1) % n
            var count = 0
            while count < n {
                gesture[k] = Float(x); gesture[n + k] = Float(y); gesture[2 * n + k] = touched ? 1 : 0
                count += 1
                if k == idx { break }
                k = (k + 1) % n
            }
            gestureWritten = min(n, gestureWritten + count)
            if gestureWritten >= n { hasGesture = true }
            lastGestureIndex = idx
            shownPhase = Float(phase)
        } else {
            lastGestureIndex = -1
            if mode == 2 && hasGesture {
                let p = phase * Double(n)
                let i = Int(p) % n, j = (i + 1) % n
                let f = Float(p - floor(p))
                x = Double(gesture[i] + (gesture[j] - gesture[i]) * f)
                y = Double(gesture[n + i] + (gesture[n + j] - gesture[n + i]) * f)
                touched = gesture[2 * n + i] >= 0.5
                shownPhase = Float(phase)
            } else {
                shownPhase = -1
            }
        }
    }

    @inline(__always) private func read(_ pos: Double, _ sizeD: Double) -> (Float, Float) {
        var p = pos.truncatingRemainder(dividingBy: sizeD)
        if p < 0 { p += sizeD }
        let i = Int(p)
        let f = Float(p - Double(i))
        let a = i & mask, b = (i + 1) & mask
        return (ringL[a] + (ringL[b] - ringL[a]) * f, ringR[a] + (ringR[b] - ringR[a]) * f)
    }

    @inline(__always) private func readEcho(_ pos: Double) -> (Float, Float) {
        var p = pos
        if p < 0 { p += Double(echoSize) }
        let i = Int(p)
        let f = Float(p - Double(i))
        let a = i & echoMask, b = (i + 1) & echoMask
        return (echoL[a] + (echoL[b] - echoL[a]) * f, echoR[a] + (echoR[b] - echoR[a]) * f)
    }

    /// Keeps the echo's feedback loop bounded (gentle above ±1).
    @inline(__always) private func softClip(_ x: Float) -> Float {
        guard x.isFinite else { return 0 }
        let a = abs(x)
        return a < 1 ? x : (x > 0 ? 1 : -1) * (1 + (a - 1) / (1 + (a - 1)))
    }

    /// One step of a trapezoidal state-variable filter (low-pass or high-pass).
    @inline(__always) private func svf(_ x: Float, _ g: Float, _ k: Float, _ ic1: inout Float, _ ic2: inout Float, high: Bool) -> Float {
        let a1 = 1 / (1 + g * (g + k)), a2 = g * a1, a3 = g * a2
        let v3 = x - ic2
        let v1 = a1 * ic1 + a2 * v3
        let v2 = ic2 + a2 * ic1 + a3 * v3
        ic1 = 2 * v1 - ic1; ic2 = 2 * v2 - ic2
        let y = high ? x - k * v1 - v2 : v2
        return y.isFinite ? y : 0
    }
}
