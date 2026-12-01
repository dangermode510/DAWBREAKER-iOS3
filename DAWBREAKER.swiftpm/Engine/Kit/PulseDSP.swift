// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - PULSE: drawable rhythmic modulation (stock Audio FX)
//
// Four lanes, each a curve drawn over one cycle: VOLUME, PAN, FILTER and PITCH. A curve is a row of
// points joined by Bézier segments (each segment has one control point that bends it; two points
// at the same place in time make a jump). A lane plays either one of the built-in SHAPEs or the
// curve drawn on the face (DRAWN, saved in the song). The main thread turns every curve into a
// table (`Pulse.render`); the audio thread only reads tables.
//   CYCLE      SYNC on: RATE in note values at the song's tempo; off: HZ.
//   TRIGGER    SONG (the cycle follows the song's beat; free-running while stopped), AUDIO (the
//              input crossing THRESHOLD starts the cycle over), MIDI (each note played on the
//              track starts it over, at its sample: `KitNoteTriggerDSP`, fed by the engine from the
//              track's MIDI out), SIDECHAIN (the key's level crossing THRESHOLD).
//   MODE       LOOP or ONE SHOT (one cycle per trigger, then the curve's last value is held; with
//              SONG it loops).
//   SMOOTH     a glide on every lane's value (jumps without clicks).
//   VOLUME     y = 1 is full level, y = 0 is DEPTH down (100 % = silent).
//   PAN        y = ½ centre, 0 left, 1 right, as far as DEPTH (a balance: the centre is untouched).
//   FILTER     a state-variable LOW PASS / HIGH PASS / BAND PASS whose cutoff the curve moves
//              between LOW and HIGH (on a log scale), with RESONANCE.
//   PITCH      y = ½ no change, 1 up DEPTH semitones, 0 down: a two-tap rotating delay (40 ms
//              window); while the lane sits at no change the direct sound plays (no delay).
// MIX against the dry, OUTPUT. No latency. Nothing allocates in `process`; the tables come in
// through `take` (`PulseCurves`), made on the main thread.

enum Pulse {
    static let typeID = "danger.pulsecurve"
    static let lanes = ["VOLUME", "PAN", "FILTER", "PITCH"]
    static let laneKeys = ["vol", "pan", "filter", "pitch"]
    static let triggers = ["SONG", "AUDIO", "MIDI", "SIDECHAIN"]
    static let modes = ["LOOP", "ONE SHOT"]
    static let rates = ["1/32", "1/16T", "1/16", "1/8T", "1/8", "1/4T", "1/4", "1/2", "1 BAR", "2 BARS", "4 BARS"]
    /// Each RATE's length in beats (a bar is the song's bar, given here for 4 beats).
    static let rateBeats: [Double] = [0.125, 1.0 / 6, 0.25, 1.0 / 3, 0.5, 2.0 / 3, 1, 2, 4, 8, 16]
    static let filterTypes = ["LOW PASS", "HIGH PASS", "BAND PASS"]
    static let shapeNames = ["DRAWN", "DUCK", "PUMP", "GATE", "STUTTER", "RAMP UP", "RAMP DOWN", "TRIANGLE", "SINE", "SWELL", "BOUNCE", "STAIRS"]

    static let params: [KitParam] = [
        .steps("pu.trigger", "TRIGGER", triggers, 0),
        .steps("pu.mode", "MODE", modes, 0),
        .toggle("pu.sync", "SYNC", on: true),
        .steps("pu.rate", "RATE", rates, 6),
        .knob("pu.hz", "HZ", 0.05, 20, 2, .hertz, log: true),
        .knob("pu.threshold", "THRESHOLD", -60, 0, -24, .decibels),
        .knob("pu.smooth", "SMOOTH", 0, 50, 3, .milliseconds),
        .toggle("pu.volOn", "VOLUME", on: true),
        .steps("pu.volShape", "VOLUME SHAPE", shapeNames, 1),
        .knob("pu.volDepth", "VOLUME DEPTH", 0, 100, 100, .percent),
        .toggle("pu.panOn", "PAN"),
        .steps("pu.panShape", "PAN SHAPE", shapeNames, 8),
        .knob("pu.panDepth", "PAN DEPTH", 0, 100, 60, .percent),
        .toggle("pu.filterOn", "FILTER"),
        .steps("pu.filterShape", "FILTER SHAPE", shapeNames, 5),
        .steps("pu.filterType", "FILTER TYPE", filterTypes, 0),
        .knob("pu.filterLow", "LOW", 20, 20_000, 300, .hertz, log: true),
        .knob("pu.filterHigh", "HIGH", 20, 20_000, 8000, .hertz, log: true),
        .knob("pu.reso", "RESONANCE", 0, 100, 20, .percent),
        .toggle("pu.pitchOn", "PITCH"),
        .steps("pu.pitchShape", "PITCH SHAPE", shapeNames, 7),
        .knob("pu.pitchDepth", "PITCH DEPTH", 0, 24, 12),
        .knob("pu.mix", "MIX", 0, 100, 100, .percent),
        .knob("pu.output", "OUTPUT", -24, 12, 0, .decibels),
    ]
    static let ix = KitIndex(params)
    static let trigger = ix["pu.trigger"], mode = ix["pu.mode"], sync = ix["pu.sync"], rate = ix["pu.rate"], hz = ix["pu.hz"]
    static let threshold = ix["pu.threshold"], smooth = ix["pu.smooth"]
    static let laneOn = [ix["pu.volOn"], ix["pu.panOn"], ix["pu.filterOn"], ix["pu.pitchOn"]]
    static let laneShape = [ix["pu.volShape"], ix["pu.panShape"], ix["pu.filterShape"], ix["pu.pitchShape"]]
    static let laneDepth = [ix["pu.volDepth"], ix["pu.panDepth"], -1, ix["pu.pitchDepth"]]
    static let filterType = ix["pu.filterType"], filterLow = ix["pu.filterLow"], filterHigh = ix["pu.filterHigh"], reso = ix["pu.reso"]
    static let mix = ix["pu.mix"], output = ix["pu.output"]
    static let laneOnIDs = ["pu.volOn", "pu.panOn", "pu.filterOn", "pu.pitchOn"]
    static let laneShapeIDs = ["pu.volShape", "pu.panShape", "pu.filterShape", "pu.pitchShape"]

    /// Where a lane's drawn curve is saved (`KitExtras.numbers`).
    static func curveKey(_ lane: Int) -> String { "pulse.curve." + laneKeys[lane] }
    /// Points in a table (one cycle).
    static let tableSize = 512
    /// The most points a drawn curve keeps.
    static let maxPoints = 32

    /// What the face reads: the cycle's place (0–1), each lane's value now (0–1), triggers so far,
    /// and whether the sidechain key is sounding (1) or not (0).
    enum Meter { static let phase = 0, lanes = 1, triggers = 5, keyLive = 6 }

    // MARK: Curves

    /// A curve: points (x 0–1 in the cycle, y 0–1) with, for each segment from a point to the next,
    /// one Bézier control point (cx, cy). Stored flat: x, y, cx, cy per point (the last point's
    /// control is not used). The first point sits at x 0 and the last at x 1.
    struct Curve: Equatable {
        var x: [Double], y: [Double], cx: [Double], cy: [Double]
        var count: Int { x.count }

        init(_ flat: [Double]) {
            let n = flat.count / 4
            x = []; y = []; cx = []; cy = []
            for k in 0..<n {
                x.append(flat[4 * k]); y.append(flat[4 * k + 1]); cx.append(flat[4 * k + 2]); cy.append(flat[4 * k + 3])
            }
            normalise()
        }
        /// Straight segments through `points` (controls at the middles).
        init(points: [(Double, Double)]) {
            self.init(points.flatMap { [$0.0, $0.1, 0, 0] })
            for k in 0..<(count - 1) { straighten(k) }
        }
        var flat: [Double] { (0..<count).flatMap { [x[$0], y[$0], cx[$0], cy[$0]] } }

        /// Ends at 0 and 1, points in time order, everything inside 0–1, controls inside their
        /// segment's time (so a segment never runs backwards in time), at most `maxPoints`.
        mutating func normalise() {
            if count < 2 { x = [0, 1]; y = [0.5, 0.5]; cx = [0.5, 0]; cy = [0.5, 0] }
            if count > Pulse.maxPoints { x.removeLast(count - Pulse.maxPoints); y.removeLast(count - Pulse.maxPoints)
                cx.removeLast(count - Pulse.maxPoints); cy.removeLast(count - Pulse.maxPoints) }
            for k in 0..<count {
                x[k] = min(max(x[k].isFinite ? x[k] : 0, 0), 1); y[k] = min(max(y[k].isFinite ? y[k] : 0.5, 0), 1)
                cy[k] = min(max(cy[k].isFinite ? cy[k] : 0.5, 0), 1)
            }
            for k in 1..<count where x[k] < x[k - 1] { x[k] = x[k - 1] }
            x[0] = 0; x[count - 1] = 1
            for k in 0..<(count - 1) { cx[k] = min(max(cx[k].isFinite ? cx[k] : 0, x[k]), x[k + 1]) }
        }
        mutating func straighten(_ k: Int) {
            cx[k] = (x[k] + x[k + 1]) / 2; cy[k] = (y[k] + y[k + 1]) / 2
        }

        /// The curve's value at `t` (0–1).
        func value(_ t: Double) -> Double {
            let t = min(max(t, 0), 1)
            // The last segment that starts at or before t and has length (a jump has none).
            var k = 0
            for j in 0..<(count - 1) where x[j] <= t && x[j + 1] > x[j] { k = j }
            let x0 = x[k], x1 = x[k + 1]
            guard x1 > x0 else { return y[k + 1] }
            if t >= x1 { return y[k + 1] }
            // Solve x(u) = t for the quadratic Bézier's u, then its y.
            let a = x0 - 2 * cx[k] + x1, b = 2 * (cx[k] - x0), c = x0 - t
            var u: Double
            if abs(a) < 1e-12 { u = b != 0 ? -c / b : 0 } else {
                let d = max(0, b * b - 4 * a * c).squareRoot()
                let u1 = (-b + d) / (2 * a), u2 = (-b - d) / (2 * a)
                u = (0...1).contains(u1) ? u1 : u2
            }
            u = min(max(u, 0), 1)
            return (1 - u) * (1 - u) * y[k] + 2 * u * (1 - u) * cy[k] + u * u * y[k + 1]
        }
    }

    /// The built-in SHAPEs (index 1…; 0 is DRAWN).
    static func shape(_ index: Int) -> Curve {
        switch index {
        case 1:   // DUCK: down on the beat, curving back up by six tenths of the cycle
            var c = Curve(points: [(0, 0), (0.6, 1), (1, 1)]); c.cx[0] = 0.12; c.cy[0] = 0.98; return c
        case 2:   // PUMP: down on the beat, rising all the cycle long, fast first
            var c = Curve(points: [(0, 0), (1, 1)]); c.cx[0] = 0.06; c.cy[0] = 0.92; return c
        case 3:   // GATE: open for the first half
            return Curve(points: [(0, 1), (0.5, 1), (0.5, 0), (1, 0)])
        case 4:   // STUTTER: four short openings
            var p: [(Double, Double)] = []
            for k in 0..<4 { let s = Double(k) / 4; p += [(s, 1), (s + 0.15, 1), (s + 0.15, 0), (s + 0.25, 0)] }
            return Curve(points: p)
        case 5: return Curve(points: [(0, 0), (1, 1)])                       // RAMP UP
        case 6: return Curve(points: [(0, 1), (1, 0)])                       // RAMP DOWN
        case 7: return Curve(points: [(0, 0), (0.5, 1), (1, 0)])             // TRIANGLE
        case 8:   // SINE: from the centre, up, down, back (eight bent segments)
            var points: [(Double, Double)] = []
            for k in 0...8 {
                let t: Double = Double(k) / 8
                points.append((t, 0.5 + 0.5 * Foundation.sin(2 * Double.pi * t)))
            }
            var c = Curve(points: points)
            for k in 0..<8 {
                // The control where the two end tangents meet (exact for a sine within 0.2 %).
                let t0: Double = 2 * Double.pi * Double(k) / 8
                let t1: Double = 2 * Double.pi * Double(k + 1) / 8
                let h: Double = 1.0 / 8
                let s0: Double = Double.pi * Foundation.cos(t0), s1: Double = Double.pi * Foundation.cos(t1)
                let y0: Double = c.y[k], y1: Double = c.y[k + 1]
                if Swift.abs(s0 - s1) > 1e-9 {
                    let rise: Double = y1 - y0 - s1 * h
                    let xm: Double = rise / (s0 - s1)
                    c.cx[k] = c.x[k] + min(max(xm, 0), h); c.cy[k] = y0 + s0 * (c.cx[k] - c.x[k])
                }
            }
            c.normalise(); return c
        case 9:   // SWELL: slow, then fast up
            var c = Curve(points: [(0, 0), (1, 1)]); c.cx[0] = 0.92; c.cy[0] = 0.08; return c
        case 10:  // BOUNCE: three falls, each smaller
            var c = Curve(points: [(0, 1), (0.4, 0), (0.4, 0.6), (0.7, 0), (0.7, 0.3), (1, 0)])
            c.cx[0] = 0.05; c.cy[0] = 0.2; c.cx[2] = 0.43; c.cy[2] = 0.1; c.cx[4] = 0.72; c.cy[4] = 0.05
            return c
        case 11:  // STAIRS: four steps up
            return Curve(points: [(0, 0), (0.25, 0), (0.25, 1.0 / 3), (0.5, 1.0 / 3), (0.5, 2.0 / 3), (0.75, 2.0 / 3), (0.75, 1), (1, 1)])
        default: return Curve(points: [(0, 0.5), (1, 0.5)])
        }
    }

    /// One cycle of `curve` into `table` (`tableSize` + 1 points: the last repeats the cycle's end).
    static func render(_ curve: Curve, into table: UnsafeMutablePointer<Float>) {
        for i in 0...tableSize { table[i] = Float(curve.value(Double(i) / Double(tableSize))) }
    }
}

/// Every lane's table for the DSP (made on the main thread, handed over whole).
final class PulseCurves {
    /// Per lane: tableSize + 1 values.
    let tables: UnsafeMutablePointer<Float>
    init(_ curves: [Pulse.Curve]) {
        let stride = Pulse.tableSize + 1
        tables = .allocate(capacity: stride * 4)
        for lane in 0..<4 { Pulse.render(curves[min(lane, curves.count - 1)], into: tables + lane * stride) }
    }
    deinit { tables.deallocate() }
}

final class PulseDSP: KitEffectDSP, KitSidechainDSP, KitNoteTriggerDSP {
    var latencySamples: Int { 0 }

    private var sampleRate = 48_000.0
    /// Built-in shapes' tables (index 0 unused: DRAWN comes from `drawn`).
    private var shapeTables: UnsafeMutablePointer<Float> = .allocate(capacity: (Pulse.tableSize + 1) * Pulse.shapeNames.count)
    private var drawn: PulseCurves?
    private var phase = 0.0, running = true, triggers: Float = 0
    private var beatPos = 0.0, lastHostBeat = -1.0, wasPlaying = false
    private var lane: (Float, Float, Float, Float) = (1, 0.5, 0, 0.5)
    private var env: Float = 0, armed = true, keyLive: Float = 0
    private var key: (UnsafePointer<Float>?, UnsafePointer<Float>?, Int) = (nil, nil, 0)
    /// This block's note-ons (offsets), filled before `process`.
    private var notes: UnsafeMutablePointer<Int32> = .allocate(capacity: 64)
    private var noteCount = 0
    private var filter: (SVFSection, SVFSection) = (SVFSection(), SVFSection())
    private var filterAmt = Glide1(), pitchAmt = Glide1()
    private let pitchL = DelayLine(), pitchR = DelayLine()
    private var glideCoef: Float = 0.01
    private var shiftPhase: Float = 0
    private var mixRamp = GainRamp(), outRamp = GainRamp()

    init() {
        for s in 1..<Pulse.shapeNames.count { Pulse.render(Pulse.shape(s), into: shapeTables + s * (Pulse.tableSize + 1)) }
        Pulse.render(Pulse.shape(0), into: shapeTables)
        notes.initialize(repeating: 0, count: 64)
    }
    deinit { shapeTables.deallocate(); notes.deallocate() }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        self.sampleRate = sampleRate
        pitchL.prepare(maxSeconds: 0.05, sampleRate: sampleRate); pitchR.prepare(maxSeconds: 0.05, sampleRate: sampleRate)
        glideCoef = Float(1 - exp(-1 / (0.01 * sampleRate)))
        reset()
    }

    func reset() {
        phase = 0; running = true; triggers = 0; beatPos = 0; lastHostBeat = -1; wasPlaying = false
        lane = (1, 0.5, 0, 0.5); env = 0; armed = true; noteCount = 0
        filter.0.reset(); filter.1.reset()
        filterAmt = Glide1(); pitchAmt = Glide1(); filterAmt.coef = glideCoef; pitchAmt.coef = glideCoef
        pitchL.reset(); pitchR.reset(); shiftPhase = 0
        mixRamp = GainRamp(); outRamp = GainRamp()
    }

    func take(_ object: AnyObject) {
        if let c = object as? PulseCurves { drawn = c }
    }

    func setSidechain(left: UnsafePointer<Float>?, right: UnsafePointer<Float>?, frames: Int) { key = (left, right, frames) }

    func noteOn(sampleOffset: Int, note: UInt8, velocity: UInt8) {
        guard velocity > 0, noteCount < 64 else { return }
        notes[noteCount] = Int32(max(0, sampleOffset)); noteCount += 1
    }

    func meter(_ out: UnsafeMutablePointer<Float>) {
        out[Pulse.Meter.phase] = Float(phase)
        out[Pulse.Meter.lanes] = lane.0; out[Pulse.Meter.lanes + 1] = lane.1
        out[Pulse.Meter.lanes + 2] = lane.2; out[Pulse.Meter.lanes + 3] = lane.3
        out[Pulse.Meter.triggers] = triggers
        out[Pulse.Meter.keyLive] = keyLive
    }

    /// The table a lane plays: its SHAPE, or the drawn curve.
    @inline(__always) private func table(_ laneIndex: Int, _ shape: Int) -> UnsafeMutablePointer<Float> {
        if shape == 0, let d = drawn { return d.tables + laneIndex * (Pulse.tableSize + 1) }
        return shapeTables + min(max(shape, 0), Pulse.shapeNames.count - 1) * (Pulse.tableSize + 1)
    }

    @inline(__always) private static func read(_ t: UnsafeMutablePointer<Float>, _ phase: Double) -> Float {
        let p = Float(phase) * Float(Pulse.tableSize)
        let i = min(Int(p), Pulse.tableSize - 1)
        let f = p - Float(i)
        return t[i] + (t[i + 1] - t[i]) * f
    }

    func process(_ block: StereoBlock, _ v: KitValues) {
        let n = block.frames
        keyLive = key.0 != nil && key.2 > 0 ? 1 : 0
        defer { noteCount = 0; key = (nil, nil, 0) }
        guard n > 0 else { return }
        let sr = sampleRate
        let host = ModuleClock.host
        let tempo = ModuleClock.tempo
        let playing = host?.playing ?? false
        if playing, let hb = host?.beat, hb != lastHostBeat || !wasPlaying { beatPos = hb; lastHostBeat = hb }
        wasPlaying = playing
        let beatStart = beatPos
        beatPos += Double(n) / sr * tempo / 60
        let bpb = host?.beatsPerBar ?? 4

        let trigger = v.int(Pulse.trigger)
        let oneShot = v.int(Pulse.mode) == 1 && trigger != 0
        // The cycle's length in samples.
        let cycleBeats: Double = {
            let k = min(max(v.int(Pulse.rate), 0), Pulse.rateBeats.count - 1)
            let b = Pulse.rateBeats[k]
            return b >= 4 ? b / 4 * bpb : b
        }()
        let cycleSeconds = v.on(Pulse.sync) ? cycleBeats * 60 / tempo : 1 / max(v[Pulse.hz], 0.01)
        let step = 1 / (cycleSeconds * sr)
        let followSong = trigger == 0 && v.on(Pulse.sync) && playing
        if followSong { phase = (beatStart / cycleBeats).truncatingRemainder(dividingBy: 1); running = true }
        if trigger == 0 { running = true }
        let threshold = Float(pow(10, v[Pulse.threshold] / 20))
        let rearm = threshold * 0.5                               // 6 dB under the threshold
        let envFall = Float(1 - exp(-1 / (0.05 * sr)))
        let smoothMs = v[Pulse.smooth]
        let smooth: Float = smoothMs < 0.05 ? 1 : Float(1 - exp(-1 / (smoothMs * 0.001 * sr)))

        let on = (v.on(Pulse.laneOn[0]), v.on(Pulse.laneOn[1]), v.on(Pulse.laneOn[2]), v.on(Pulse.laneOn[3]))
        let tVol = table(0, v.int(Pulse.laneShape[0])), tPan = table(1, v.int(Pulse.laneShape[1]))
        let tFilter = table(2, v.int(Pulse.laneShape[2])), tPitch = table(3, v.int(Pulse.laneShape[3]))
        let volDepth = Float(v[Pulse.laneDepth[0]] / 100), panDepth = Float(v[Pulse.laneDepth[1]] / 100)
        let pitchDepth = Float(v[Pulse.laneDepth[3]])
        let fType = v.int(Pulse.filterType)
        let fLow = max(20, v[Pulse.filterLow]), fHigh = max(20, v[Pulse.filterHigh])
        let q = 0.6 + v[Pulse.reso] / 100 * 9
        filterAmt.target = on.2 ? 1 : 0
        let shiftWindow = Float(0.04 * sr)
        mixRamp.set(MixLaw.wet(Float(v[Pulse.mix] / 100)))
        outRamp.set(Float(pow(10, v[Pulse.output] / 20)))
        mixRamp.begin(frames: n); outRamp.begin(frames: n)

        // Sorted note offsets are not needed: each is checked at its sample.
        var nextNote = 0
        var ratio: Float = 1, shiftStep: Float = 0
        for i in 0..<n {
            let inL = block.left[i], inR = block.right[i]
            // Triggers.
            var fire = false
            switch trigger {
            case 1, 3:
                var a: Float
                if trigger == 1 { a = max(abs(inL), abs(inR)) } else {
                    a = 0
                    if i < key.2, let kl = key.0 { a = abs(kl[i]); if let kr = key.1 { a = max(a, abs(kr[i])) } }
                }
                if a > env { env = a } else { env += (a - env) * envFall }      // instant rise: the hit's own sample
                if armed && env > threshold { fire = true; armed = false } else if !armed && env < rearm { armed = true }
            case 2:
                while nextNote < noteCount && Int(notes[nextNote]) <= i { if Int(notes[nextNote]) == i { fire = true }; nextNote += 1 }
                // (offsets past the block's end land on its last sample)
                if i == n - 1 && nextNote < noteCount { fire = true; nextNote = noteCount }
            default: break
            }
            if fire { phase = 0; running = true; triggers += 1 }
            // This sample's place in the cycle, then the cycle moves on.
            let p = min(phase, 1)
            if running {
                phase += step
                if phase >= 1 { if oneShot { phase = 1; running = false } else { phase -= floor(phase) } }
            }
            // Lanes (smoothed).
            let yv = PulseDSP.read(tVol, p), yp = PulseDSP.read(tPan, p), yf = PulseDSP.read(tFilter, p), yq = PulseDSP.read(tPitch, p)
            lane.0 += (yv - lane.0) * smooth; lane.1 += (yp - lane.1) * smooth
            lane.2 += (yf - lane.2) * smooth; lane.3 += (yq - lane.3) * smooth
            var l = inL, r = inR
            // FILTER (coefficients every 16 samples).
            let fa = filterAmt.next()
            if fa > 0 {
                if i & 15 == 0 {
                    let hz = fLow * pow(fHigh / fLow, Double(lane.2))
                    filter.0.set(cutoff: hz, q: q, sampleRate: sr); filter.1.set(cutoff: hz, q: q, sampleRate: sr)
                }
                let fl: Float, fr: Float
                switch fType {
                case 1: fl = filter.0.high(l); fr = filter.1.high(r)
                case 2: fl = filter.0.band(l); fr = filter.1.band(r)
                default: fl = filter.0.low(l); fr = filter.1.low(r)
                }
                l += (fl - l) * fa; r += (fr - r) * fa
            }
            // PITCH: two taps sweeping through a 40 ms window, half a window apart (sin² windows).
            let semis = on.3 ? (lane.3 * 2 - 1) * pitchDepth : 0
            pitchAmt.target = abs(semis) > 0.01 ? 1 : 0
            let pa = pitchAmt.next()
            pitchL.push(l); pitchR.push(r)
            if pa > 0 {
                if i & 15 == 0 { ratio = exp2f(semis / 12); shiftStep = (1 - ratio) / shiftWindow }
                shiftPhase += shiftStep
                if shiftPhase >= 1 { shiftPhase -= 1 } else if shiftPhase < 0 { shiftPhase += 1 }
                let p2 = shiftPhase + 0.5 >= 1 ? shiftPhase - 0.5 : shiftPhase + 0.5
                let w = sinf(Float.pi * shiftPhase), g1 = w * w, g2 = 1 - g1
                let d1 = 1 + shiftPhase * shiftWindow, d2 = 1 + p2 * shiftWindow
                let sl = pitchL.read(d1) * g1 + pitchL.read(d2) * g2
                let sr2 = pitchR.read(d1) * g1 + pitchR.read(d2) * g2
                l += (sl - l) * pa; r += (sr2 - r) * pa
            }
            // PAN (a balance).
            if on.1 {
                let pan = (lane.1 * 2 - 1) * panDepth
                if pan > 0 { l *= 1 - pan } else { r *= 1 + pan }
            }
            // VOLUME.
            if on.0 { let g = 1 - volDepth * (1 - lane.0); l *= g; r *= g }
            let wet = mixRamp.next(), o = outRamp.next()
            block.left[i] = (inL * (1 - wet) + l * wet) * o
            block.right[i] = (inR * (1 - wet) + r * wet) * o
        }
    }
}
