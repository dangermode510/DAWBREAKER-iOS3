// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - DETONATOR: step effects (stock Audio FX, MODULATION)
//
// Four step sequencers in time with the song, each driving one effect: FILTER (the cutoff per
// step), DRIVE (how hard each step is driven), PAN (where each step sits) and GATE (each step's
// volume). Draw the steps on the face; each lane has its own ON, LENGTH (1–16 steps), RATE
// (1/4 … 1/32 and triplets) and GLIDE (0 % jumps at the step, 100 % slides over the whole step).
//
// Signal order: DRIVE → FILTER → PAN → GATE, then MIX (MixLaw) and OUTPUT.
//   FILTER: a 12 dB state-variable filter (LOW, BAND or HIGH, RESONANCE); a step's value is the
//     cutoff from 40 Hz (0 %) to 18 kHz (100 %) on a log scale; DEPTH pulls the steps toward fully
//     open (LOW) or fully closed (HIGH) so 0 % depth leaves the sound alone.
//   DRIVE: a step's value × DRIVE MAX (0–36 dB) into a soft clip, the level brought back down so a
//     louder step is denser, not louder.
//   PAN: a step's value −100 % (left) … +100 % (right), equal-power balance.
//   GATE: a step's value is its volume (0 % silent … 100 % full).
// Time: the song's beat while it plays (each new block takes the host's place), between blocks and
// while stopped it runs on its own at the song tempo. Coefficients move every 16 samples.
// Meters: 0…3 the step each lane is on (0-based; −1 off), 4 the cutoff now (Hz), 5 the gain
// of the gate now (0…1), 6 the pan now (−1…1), 7 the drive now (dB).

enum Detonator {
    static let lanes = ["FILTER", "DRIVE", "PAN", "GATE"]
    static let laneIDs = ["filter", "drive", "pan", "gate"]
    static let steps = 16
    static let rates = ["1/4", "1/8", "1/16", "1/32", "1/8T", "1/16T"]
    static let rateBeats: [Double] = [1, 0.5, 0.25, 0.125, 1.0 / 3, 1.0 / 6]
    static let filterTypes = ["LOW", "BAND", "HIGH"]

    /// The steps each lane starts with (0…1; PAN −1…1).
    static let startSteps: [[Double]] = [
        [0.9, 0.35, 0.6, 0.25, 0.8, 0.3, 0.55, 0.2, 0.95, 0.4, 0.65, 0.3, 0.75, 0.25, 0.5, 0.15],
        [0.8, 0, 0.3, 0, 0.6, 0, 0.3, 0.1, 0.8, 0, 0.3, 0, 0.6, 0.2, 0.4, 0.1],
        [-0.8, 0.8, -0.4, 0.4, -0.8, 0.8, -0.4, 0.4, -0.8, 0.8, -0.4, 0.4, -0.8, 0.8, -0.4, 0.4],
        [1, 0, 0.7, 0, 1, 0.3, 0.7, 0, 1, 0, 0.7, 0, 1, 0.5, 0.7, 0.2]
    ]
    static let params: [KitParam] = {
        var p: [KitParam] = []
        for (l, id) in laneIDs.enumerated() {
            p.append(.toggle("det.\(id).on", "\(lanes[l]) ON", on: l == 0 || l == 3))
            p.append(.count("det.\(id).length", "LENGTH", 1, steps, steps))
            p.append(.steps("det.\(id).rate", "RATE", rates, 2))
            p.append(.knob("det.\(id).glide", "GLIDE", 0, 100, l == 0 ? 35 : 5, .percent))
            for s in 1...steps {
                if l == 2 { p.append(.knob("det.\(id).s\(s)", "STEP \(s)", -100, 100, startSteps[l][s - 1] * 100, .percent)) }
                else { p.append(.knob("det.\(id).s\(s)", "STEP \(s)", 0, 100, startSteps[l][s - 1] * 100, .percent)) }
            }
        }
        p.append(.steps("det.filtertype", "FILTER TYPE", filterTypes, 0))
        p.append(.knob("det.resonance", "RESONANCE", 0, 100, 35, .percent))
        p.append(.knob("det.depth", "FILTER DEPTH", 0, 100, 100, .percent))
        p.append(.knob("det.drivemax", "DRIVE MAX", 0, 36, 18, .decibels))
        p.append(.knob("det.mix", "MIX", 0, 100, 100, .percent))
        p.append(.knob("det.output", "OUTPUT", -12, 12, 0, .decibels))
        p.append(.steps("det.keythreshold", "KEY THRESHOLD", ["-48 dB", "-36 dB", "-24 dB", "-12 dB", "-6 dB"], 2))
        return p
    }()
    static let ix = KitIndex(params)
    static func on(_ lane: Int) -> Int { ix["det.\(laneIDs[lane]).on"] }
    static func length(_ lane: Int) -> Int { ix["det.\(laneIDs[lane]).length"] }
    static func rate(_ lane: Int) -> Int { ix["det.\(laneIDs[lane]).rate"] }
    static func glide(_ lane: Int) -> Int { ix["det.\(laneIDs[lane]).glide"] }
    /// The first step's index of a lane (its steps follow in order).
    static func firstStep(_ lane: Int) -> Int { ix["det.\(laneIDs[lane]).s1"] }
    static func stepID(_ lane: Int, _ step: Int) -> String { "det.\(laneIDs[lane]).s\(step + 1)" }
    static let filterType = ix["det.filtertype"], resonance = ix["det.resonance"], depth = ix["det.depth"]
    static let driveMax = ix["det.drivemax"], mix = ix["det.mix"], output = ix["det.output"]
    static let keyThreshold = ix["det.keythreshold"]
    enum Meter { static let step = 0, cutoff = 4, gate = 5, pan = 6, drive = 7 }

    /// A filter step (0…1) as a cutoff: 40 Hz … 18 kHz, log.
    @inline(__always) static func cutoff(_ x: Double) -> Double { 40 * pow(450, min(max(x, 0), 1)) }
    @inline(__always) static func rateBeats(_ step: Int) -> Double {
        switch min(max(step, 0), 5) {
        case 0: return 1
        case 1: return 0.5
        case 2: return 0.25
        case 3: return 0.125
        case 4: return 1.0 / 3
        default: return 1.0 / 6
        }
    }
}

final class DetonatorDSP: KitEffectDSP, KitClockedEffect, KitSidechainDSP {
    private var externalKey = ExternalDetectorKey()
    private var keyArmed = true, wasKeyed = false
    private var keyCooldown = 0
    private var keyEnv: Float = 0
    func setSidechain(left: UnsafePointer<Float>?, right: UnsafePointer<Float>?, frames: Int) {
        externalKey.set(left: left, right: right, frames: frames)
    }
    var transportClock: HostClockBox?
    private var rate = 48_000.0
    private var svfL = KitSVF(), svfR = KitSVF()
    private var beatPos = 0.0
    private var lastHostBeat = -1.0
    private var wasPlaying = false
    /// Each lane's value now (glided), and the step it is on.
    private var now: (Double, Double, Double, Double) = (1, 0, 0, 1)
    private var stepOn: (Int, Int, Int, Int) = (-1, -1, -1, -1)
    private var primed = false
    private var tickRemaining = 0
    private var mixRamp = GainRamp(), outRamp = GainRamp()
    private var shownCutoff: Float = 18_000, shownGate: Float = 1, shownPan: Float = 0, shownDrive: Float = 0
    var latencySamples: Int { 0 }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        transportClock = ModuleClock.host
        rate = sampleRate
        reset()
    }
    func reset() {
        svfL.reset(); svfR.reset()
        beatPos = 0; lastHostBeat = -1; wasPlaying = false; primed = false; tickRemaining = 0
        keyArmed = true; wasKeyed = false; keyCooldown = 0; keyEnv = 0; externalKey.clear()
        mixRamp.snap(); outRamp.snap()
    }

    /// A lane's target and step at a beat: the step's value (PAN −1…1, the rest 0…1).
    @inline(__always) private func target(_ lane: Int, _ beat: Double, _ v: KitValues) -> (value: Double, step: Int) {
        let len = min(max(v.int(Detonator.length(lane)), 1), Detonator.steps)
        let per = Detonator.rateBeats(v.int(Detonator.rate(lane)))
        let pos = beat / per + 1e-9
        let wrapped = pos - floor(pos / Double(len)) * Double(len)
        let s = min(Int(wrapped), len - 1)
        return (v[Detonator.firstStep(lane) + s] / 100, s)
    }

    func process(_ block: StereoBlock, _ v: KitValues) {
        defer { externalKey.clear() }
        let n = block.frames
        guard n > 0 else { return }
        let host = transportClock
        let playing = host?.playing ?? false
        let keyed = externalKey.connected
        if keyed != wasKeyed {
            keyArmed = true; keyCooldown = 0; keyEnv = 0
            if keyed { beatPos = 0 } else { lastHostBeat = -1 }; tickRemaining = 0
            wasKeyed = keyed
        }
        if !keyed, playing, let hb = host?.beat, hb != lastHostBeat || !wasPlaying {
            // Resync on transport jumps, not every ordinary callback boundary.
            if !wasPlaying || abs(hb - beatPos) > 1e-6 { beatPos = hb; tickRemaining = 0 }
            lastHostBeat = hb
        }
        wasPlaying = playing
        let keyDB: Float
        switch v.int(Detonator.keyThreshold) {
        case 0: keyDB = -48
        case 1: keyDB = -36
        case 3: keyDB = -12
        case 4: keyDB = -6
        default: keyDB = -24
        }
        let keyThreshold = KitMath.dbGain(keyDB)
        let keyRelease = keyThreshold * 0.5
        let keyDecay = Float(exp(-1 / (rate * 0.015)))
        let refractory = max(1, Int(rate * 0.025))
        let beatsPerSample = max(20, host?.tempo ?? 120) / 60 / rate
        mixRamp.set(MixLaw.wet(v.f(Detonator.mix) / 100)); mixRamp.begin(frames: n)
        outRamp.set(KitMath.dbGain(v.f(Detonator.output))); outRamp.begin(frames: n)
        let laneOn = (v.on(Detonator.on(0)), v.on(Detonator.on(1)), v.on(Detonator.on(2)), v.on(Detonator.on(3)))
        let mode = KitSVF.mode(v.int(Detonator.filterType) == 0 ? 0 : (v.int(Detonator.filterType) == 1 ? 1 : 2))
        let lowPass = v.int(Detonator.filterType) == 0
        let res = v.f(Detonator.resonance) / 100 * 0.92
        let depth = v[Detonator.depth] / 100
        let driveMax = v[Detonator.driveMax]
        // Glide per lane: a one-pole over GLIDE × the lane's step length (per 16-sample tick).
        @inline(__always) func coef(_ lane: Int) -> Double {
            let stepSamples = Detonator.rateBeats(v.int(Detonator.rate(lane))) / beatsPerSample
            let g = v[Detonator.glide(lane)] / 100 * stepSamples / 3
            return g < 1 ? 0 : exp(-16 / g)
        }
        let c = (coef(0), coef(1), coef(2), coef(3))
        if !primed {
            now = (target(0, beatPos, v).value, target(1, beatPos, v).value, target(2, beatPos, v).value, target(3, beatPos, v).value)
            primed = true
        }
        var drive: Float = 1, makeUp: Float = 1, panL: Float = 1, panR: Float = 1, gate: Float = 1
        var i = 0
        while i < n {
            // Keep the fixed-rate control clock across callbacks. A key hit is consumed
            // exactly once, on its own sample, even when it bisects a control slice.
            if keyed {
                let level = max(externalKey.peak(i, 0, 0), keyDecay * keyEnv)
                keyEnv = level
                if keyArmed && keyCooldown <= 0 && level >= keyThreshold {
                    beatPos = 0; tickRemaining = 0; keyArmed = false; keyCooldown = refractory
                } else if level < keyRelease && keyCooldown <= 0 { keyArmed = true }
                if keyCooldown > 0 { keyCooldown -= 1 }
            }
            let updateControls = tickRemaining == 0 || i == 0
            if tickRemaining == 0 {
                let t0 = target(0, beatPos, v), t1 = target(1, beatPos, v), t2 = target(2, beatPos, v), t3 = target(3, beatPos, v)
                stepOn = (t0.step, t1.step, t2.step, t3.step)
                now.0 = t0.value + c.0 * (now.0 - t0.value)
                now.1 = t1.value + c.1 * (now.1 - t1.value)
                now.2 = t2.value + c.2 * (now.2 - t2.value)
                now.3 = t3.value + c.3 * (now.3 - t3.value)
                tickRemaining = 16
            }
            // With a connected key, scan one sample at a time for exact trigger edges.
            // Coefficients are computed only at a new tick or first sample of a callback
            // (the cached controls remain constant within the tick).
            let m = keyed ? 1 : min(tickRemaining, n - i)
            if updateControls {
                // FILTER: the step pulled toward fully open (LOW) or fully closed (other types) by DEPTH.
                let rest = lowPass ? 1.0 : 0.0
                let cut = Detonator.cutoff(rest + (now.0 - rest) * depth)
                svfL.set(cutoff: Float(cut), resonance: res, sampleRate: Float(rate))
                svfR.set(cutoff: Float(cut), resonance: res, sampleRate: Float(rate))
                let driveDB = laneOn.1 ? now.1 * driveMax : 0
                drive = Float(pow(10, driveDB / 20))
                makeUp = drive > 1.001 ? 1 / tanhf(drive) * 1 / drive * min(drive, 1 + (drive - 1) * 0.35) : 1
                let (pl, pr) = laneOn.2 ? KitMath.pan(Float(now.2)) : (0.707_106_8, 0.707_106_8)
                panL = pl * 1.414_213_6; panR = pr * 1.414_213_6
                gate = laneOn.3 ? Float(min(max(now.3, 0), 1)) : 1
                shownCutoff = laneOn.0 ? Float(cut) : 18_000
                shownGate = gate; shownPan = laneOn.2 ? Float(now.2) : 0; shownDrive = Float(driveDB)
            }
            for j in i..<(i + m) {
                let dl = block.left[j], dr = block.right[j]
                var l = dl, r = dr
                if laneOn.1 && drive > 1.001 { l = tanhf(l * drive) * makeUp * drive; r = tanhf(r * drive) * makeUp * drive }
                if laneOn.0 { l = svfL.processFast(l, mode); r = svfR.processFast(r, mode) }
                l *= panL * gate; r *= panR * gate
                let mix = mixRamp.next(), out = outRamp.next()
                block.left[j] = (dl + mix * (l - dl)) * out
                block.right[j] = (dr + mix * (r - dr)) * out
            }
            beatPos += beatsPerSample * Double(m)
            tickRemaining -= m
            i += m
        }
        svfL.settle(); svfR.settle()
        if !laneOn.0 { stepOn.0 = -1 }
        if !laneOn.1 { stepOn.1 = -1 }
        if !laneOn.2 { stepOn.2 = -1 }
        if !laneOn.3 { stepOn.3 = -1 }
    }

    func meter(_ out: UnsafeMutablePointer<Float>) {
        out[0] = Float(stepOn.0); out[1] = Float(stepOn.1); out[2] = Float(stepOn.2); out[3] = Float(stepOn.3)
        out[Detonator.Meter.cutoff] = shownCutoff
        out[Detonator.Meter.gate] = shownGate
        out[Detonator.Meter.pan] = shownPan
        out[Detonator.Meter.drive] = shownDrive
    }
}
