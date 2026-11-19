// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - OUTPOST: hardware insert through the audio interface (stock Audio FX, UTILITY)
//
// The track's sound goes out of an interface output pair (SEND 3-4 … 15-16) into outboard gear
// (a compressor, a pedal, a tape machine, a summing box) and comes back on an input pair (RETURN
// 1-2 … 15-16), in place of the sound, live. The way out and back is Engine/Kit/OutboardIO.swift.
//
// The round trip (the interface's output and input latency plus the buffers between them) is
// measured with PING: one click goes out instead of the sound, and the samples until it comes
// back are the LATENCY (samples; also set by hand). OUTPOST reports that as its latency, so the
// rest of the song is delayed to match (plug-in delay compensation), and the dry path inside it
// is delayed the same, so MIX blends dry and return without combing.
//   SEND LEVEL  −24…+12 dB into the gear      RETURN LEVEL −24…+24 dB back from it
//   INVERT      flips the return's polarity    MIX          dry → return (100 % = return only)
// While PING runs (at most 1 s) the output is silent and the send is the click. Offline renders
// (bounce, freeze, export) can't play through the gear: they get the dry, delayed by LATENCY so
// everything stays lined up; the face says so.
// Meters: 0 send level, 1 return level (peaks, 0…1), 2 PING state (0 idle, 1 listening, 2 heard,
// 3 nothing came back), 3 the round trip PING heard (samples).

enum Outpost {
    static let sends = ["3-4", "5-6", "7-8", "9-10", "11-12", "13-14", "15-16"]
    static let returns = ["1-2", "3-4", "5-6", "7-8", "9-10", "11-12", "13-14", "15-16"]
    /// The longest round trip (samples): 400 ms at 48 kHz.
    static let maxLatency = 19_200
    static let params: [KitParam] = [
        .steps("outpost.send", "SEND", sends, 0, auto: false),
        .steps("outpost.return", "RETURN", returns, 1, auto: false),
        .knob("outpost.sendlevel", "SEND LEVEL", -24, 12, 0, .decibels),
        .knob("outpost.returnlevel", "RETURN LEVEL", -24, 24, 0, .decibels),
        .count("outpost.latency", "LATENCY", 0, maxLatency, 0, auto: false),
        .toggle("outpost.invert", "INVERT"),
        .knob("outpost.mix", "MIX", 0, 100, 100, .percent)
    ]
    static let ix = KitIndex(params)
    static let send = ix["outpost.send"], ret = ix["outpost.return"], sendLevel = ix["outpost.sendlevel"]
    static let returnLevel = ix["outpost.returnlevel"], latency = ix["outpost.latency"], invert = ix["outpost.invert"], mix = ix["outpost.mix"]
    enum Meter { static let send = 0, ret = 1, ping = 2, measured = 3 }
    enum PingState { static let idle: Float = 0, listening: Float = 1, heard: Float = 2, failed: Float = 3 }
    /// Handed to the DSP (KitMailbox.hand): send one click and time its way back.
    final class Ping {}
    /// How loud the click must come back to count (a return 40 dB down still does).
    static let pingThreshold: Float = 0.01
}

final class OutpostDSP: KitEffectDSP {
    private var rate = 48_000.0
    private let io: OutboardIO
    /// Main thread: the latency the engine compensates (set from LATENCY by the definition's onChange).
    var reportedLatency = 0
    var latencySamples: Int { reportedLatency }

    private let dryL = KitStore(repeating: Float(0), count: 32_768), dryR = KitStore(repeating: Float(0), count: 32_768)
    private let dryMask = 32_767
    private var w = 0
    private var scratch: (UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>)?
    private var scratchFrames = 0
    private var sendRamp = GainRamp(), returnRamp = GainRamp(), mixRamp = GainRamp()
    // PING (audio side).
    private var pinging = false
    private var pingAge = 0
    private var pingState = Outpost.PingState.idle
    private var measured: Float = 0
    private var sendPeak: Float = 0, returnPeak: Float = 0

    init(io: OutboardIO = .shared) { self.io = io }
    deinit {
        dryL.free(); dryR.free()
        if let s = scratch { s.0.deallocate(); s.1.deallocate(); s.2.deallocate(); s.3.deallocate() }
        io.release(ObjectIdentifier(self))
    }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        rate = sampleRate
        let n = max(maximumFrames, 4096)
        if n != scratchFrames {
            if let s = scratch { s.0.deallocate(); s.1.deallocate(); s.2.deallocate(); s.3.deallocate() }
            func make() -> UnsafeMutablePointer<Float> { let p = UnsafeMutablePointer<Float>.allocate(capacity: n); p.initialize(repeating: 0, count: n); return p }
            scratch = (make(), make(), make(), make())
            scratchFrames = n
        }
        reset()
    }

    func reset() {
        for i in 0...dryMask { dryL[i] = 0; dryR[i] = 0 }
        w = 0
        sendRamp.snap(); returnRamp.snap(); mixRamp.snap()
        pinging = false
    }

    func take(_ object: AnyObject) {
        guard object is Outpost.Ping else { return }
        pinging = true; pingAge = 0; pingState = Outpost.PingState.listening
    }

    /// Main thread: the pairs this OUTPOST uses (the engine opens them).
    func use(send: Int, ret: Int) { io.use(ObjectIdentifier(self), sendPair: send + 1, returnPair: ret) }

    func process(_ block: StereoBlock, _ v: KitValues) {
        guard let s = scratch else { return }
        let total = block.frames
        var done = 0
        while done < total {
            let n = min(total - done, scratchFrames)
            run(StereoBlock(left: block.left + done, right: block.right + done, frames: n), v, s)
            done += n
        }
    }

    private func run(_ block: StereoBlock, _ v: KitValues, _ s: (UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>)) {
        let n = block.frames
        let sendPair = min(max(v.int(Outpost.send), 0), Outpost.sends.count - 1) + 1
        let retPair = min(max(v.int(Outpost.ret), 0), Outpost.returns.count - 1)
        let delay = min(max(v.int(Outpost.latency), 0), Outpost.maxLatency)
        sendRamp.set(KitMath.dbGain(v.f(Outpost.sendLevel))); sendRamp.begin(frames: n)
        let flip: Float = v.on(Outpost.invert) ? -1 : 1
        returnRamp.set(KitMath.dbGain(v.f(Outpost.returnLevel)) * flip); returnRamp.begin(frames: n)
        mixRamp.set(MixLaw.wet(v.f(Outpost.mix) / 100)); mixRamp.begin(frames: n)
        let (sl, sr, rl, rr) = s
        // The dry, delayed by the round trip, so it lines up with the return (and with the song).
        for i in 0..<n {
            dryL[w] = block.left[i]; dryR[w] = block.right[i]
            let at = (w - delay) & dryMask
            sl[i] = block.left[i]; sr[i] = block.right[i]
            block.left[i] = dryL[at]; block.right[i] = dryR[at]
            w = (w + 1) & dryMask
        }
        if RenderContext.offline { return }      // the gear can't play faster than real time: the dry
        // Out to the gear (or PING's click).
        var sp: Float = 0
        for i in 0..<n {
            let g = sendRamp.next()
            if pinging { let x: Float = pingAge + i == 0 ? 1 : 0; sl[i] = x; sr[i] = x } else { sl[i] *= g; sr[i] *= g }
            sp = max(sp, abs(sl[i]), abs(sr[i]))
        }
        io.send(pair: sendPair, sl, sr, frames: n)
        // Back from it: never more than two device blocks waiting, so the round trip holds still.
        io.trimReturn(pair: retPair, keeping: max(io.callbackFrames, n) * OutboardIO.returnBacklog)
        io.takeReturn(pair: retPair, rl, rr, frames: n)
        var rp: Float = 0
        for i in 0..<n { rp = max(rp, abs(rl[i]), abs(rr[i])) }
        if pinging {
            // The click's way back: the loudest sample past the threshold, timed from the click.
            if pingState == Outpost.PingState.listening {
                for i in 0..<n where max(abs(rl[i]), abs(rr[i])) > Outpost.pingThreshold {
                    measured = Float(pingAge + i)
                    pingState = Outpost.PingState.heard
                    break
                }
            }
            pingAge += n
            if pingState == Outpost.PingState.heard && Double(pingAge) > Double(measured) + 0.05 * rate || Double(pingAge) > rate {
                if pingState == Outpost.PingState.listening { pingState = Outpost.PingState.failed }
                pinging = false
            }
            for i in 0..<n { block.left[i] = 0; block.right[i] = 0 }
        } else {
            for i in 0..<n {
                let g = returnRamp.next(), mix = mixRamp.next()
                let dl = block.left[i], dr = block.right[i]
                block.left[i] = dl + mix * (rl[i] * g - dl)
                block.right[i] = dr + mix * (rr[i] * g - dr)
            }
        }
        sendPeak = max(sp, sendPeak * 0.9); returnPeak = max(rp, returnPeak * 0.9)
    }

    func meter(_ out: UnsafeMutablePointer<Float>) {
        out[Outpost.Meter.send] = min(sendPeak, 1)
        out[Outpost.Meter.ret] = min(returnPeak, 1)
        out[Outpost.Meter.ping] = pingState
        out[Outpost.Meter.measured] = measured
    }
}
