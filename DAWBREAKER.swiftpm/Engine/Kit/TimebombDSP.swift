// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - TIMEBOMB: time-bending and volume patterns locked to the song (stock Audio FX)
//
// Everything that comes in is recorded into a 16-second history. A pattern runs on the song's
// grid, LENGTH long (1 BEAT, 2 BEATS, 1 BAR, 2 BARS), and loops with the song. It has two lines:
//
//   TIME    how far back in the history the sound plays from. At the top of the screen the sound
//           plays as it comes in; at the bottom it plays from a whole LENGTH ago. Lowering the
//           line half way for the second half of a bar plays the first half again; a line that
//           slopes down plays slower (half speed when it falls half a LENGTH over a LENGTH), one
//           that falls twice as fast as time goes plays backwards, one that rises plays faster
//           (it catches up). Curves bend the speed (tape stops, scratches), stairs replay a part
//           again and again.
//   VOLUME  the level: at the top full, at the bottom silent. TENSION bends how the height turns
//           into level, ATTACK and RELEASE smooth its rises and falls (never under 0.7 ms).
//
// A line is nodes joined by segments; each node sets the shape of the segment that ends at it:
// LINE, CURVE (bent by its handle), S-CURVE (bent at both ends), STAIRS (its handle sets 2 to 32
// steps) or HOLD (stays, then jumps at the node). The laws are here (`TimebombPattern.value`),
// used by the audio, the face and the self-test alike.
//
// Twelve SLOTS each hold a TIME and a VOLUME pattern: a factory pattern (36 of each,
// Engine/Kit/TimebombPatterns.swift) or the slot's own (edited on the face, saved in the
// state's extras). SLOT switches between them live, on the next sample; automate it to
// switch on the grid. TIME MIX blends the original with the time-bent sound, VOLUME MIX how
// much of the volume pattern is heard (both through MixLaw). The face's jog wheel scratches by
// hand: it pulls the sound back up to a LENGTH while held, at most 6 times normal speed, and
// lets go back to the pattern.
//
// Click-free: a jump of the TIME line (a HOLD or STAIRS step, a slot switch, the pattern
// starting over, a jump of the song) crossfades the old read and the new one over SMOOTH
// (equal power, 0.7 to 50 ms). Inside a segment the read glides sample by sample (4-point
// Hermite), so slopes and curves are smooth speed changes, never steps. Nothing is added
// to the signal's delay: TIMEBOMB only ever reads back in time (latency 0). With every line
// at the top it passes the input bit for bit.
//
// The pattern is read every 16 samples (lines between) so a pattern costs the same whatever
// its node count. Allocation only in `prepare` and on the main thread (`TimebombProgram`).

enum TimebombShape: Int, CaseIterable, Equatable {
    case line = 0, curve, sCurve, stairs, hold
    var name: String { ["LINE", "CURVE", "S-CURVE", "STAIRS", "HOLD"][rawValue] }
    /// The handle's starting value when a segment takes this shape.
    var startAmount: Double { [0, 0.5, 0.5, 0.2, 0][rawValue] }
    /// Shapes with a handle (bend or step count).
    var hasHandle: Bool { self == .curve || self == .sCurve || self == .stairs }
}

/// One node: where it is (x 0…1 through the pattern, y 0…1 from the bottom of the screen to the
/// top) and the shape of the segment that ends at it. `amount`: CURVE / S-CURVE bend −1…1,
/// STAIRS 0…1 → 2…32 steps.
struct TimebombNode: Equatable {
    var x: Double
    var y: Double
    var shape: TimebombShape = .line
    var amount: Double = 0
}

struct TimebombPattern: Equatable {
    var nodes: [TimebombNode]

    static let maxNodes = 64
    /// At the top all the way: nothing changes.
    static let flat = TimebombPattern(nodes: [TimebombNode(x: 0, y: 1), TimebombNode(x: 1, y: 1)])

    init(nodes: [TimebombNode]) {
        self.nodes = nodes
        sanitize()
    }

    /// Ends at x 0 and 1, x never going back, every value in range, 2 to 64 nodes.
    mutating func sanitize() {
        var n = nodes.filter { $0.x.isFinite && $0.y.isFinite && $0.amount.isFinite }
        if n.count > TimebombPattern.maxNodes { n = Array(n.prefix(TimebombPattern.maxNodes)) }
        if n.isEmpty { n = TimebombPattern.flat.nodes }
        if n.count == 1 { n.append(TimebombNode(x: 1, y: n[0].y)) }
        var last = 0.0
        for i in n.indices {
            n[i].x = min(max(n[i].x, last), 1)
            last = n[i].x
            n[i].y = min(max(n[i].y, 0), 1)
            n[i].amount = n[i].shape == .stairs ? min(max(n[i].amount, 0), 1) : min(max(n[i].amount, -1), 1)
        }
        n[0].x = 0
        n[n.count - 1].x = 1
        nodes = n
    }

    var isFlatTop: Bool { nodes.allSatisfy { $0.y >= 1 } }

    // MARK: Saving (the state's extras: four numbers a node)

    var numbers: [Double] { nodes.flatMap { [$0.x, $0.y, Double($0.shape.rawValue), $0.amount] } }

    init?(numbers: [Double]) {
        guard numbers.count >= 8, numbers.count % 4 == 0 else { return nil }
        var n: [TimebombNode] = []
        for k in stride(from: 0, to: numbers.count, by: 4) {
            n.append(TimebombNode(x: numbers[k], y: numbers[k + 1],
                                  shape: TimebombShape(rawValue: Int(numbers[k + 2].isFinite ? numbers[k + 2].rounded() : 0)) ?? .line,
                                  amount: numbers[k + 3]))
        }
        self.init(nodes: n)
    }

    // MARK: The laws

    /// STAIRS: the handle (0…1) as a step count, 2 … 32.
    @inline(__always) static func stairs(_ amount: Double) -> Int { 2 + Int((min(max(amount, 0), 1) * 30).rounded()) }

    /// How far (0…1) a segment of this shape has gone from its start value to its end at t (0…1).
    @inline(__always) static func segment(_ shape: TimebombShape, _ amount: Double, _ t: Double) -> Double {
        let t = min(max(t, 0), 1)
        switch shape {
        case .line:
            return t
        case .curve:
            // Bend up (positive) holds back and rushes at the end; bend down rushes, then settles
            // (t^(1/k), the line the face draws for it).
            let k = 1 + 5 * abs(amount)
            return amount >= 0 ? pow(t, k) : pow(t, 1 / k)
        case .sCurve:
            let k = 1 + 5 * abs(amount)
            let u = t < 0.5 ? 2 * t : 2 - 2 * t
            let half = amount >= 0 ? pow(u, k) : 1 - pow(1 - u, k)
            return t < 0.5 ? 0.5 * half : 1 - 0.5 * half
        case .stairs:
            // n levels from the start to the end, the last one reached for the segment's last 1/n
            // (the stairs the face draws).
            let n = Double(stairs(amount))
            return min((t * n).rounded(.down) / (n - 1), 1)
        case .hold:
            return t >= 1 ? 1 : 0
        }
    }

    /// The line's height at x (0…1). `cursor`: the segment the last call ended in (the audio's
    /// walk through a pattern is forwards, so this is a step or two at most).
    @inline(__always) static func value(_ p: UnsafePointer<TimebombNode>, _ count: Int, _ x: Double, cursor: inout Int) -> Double {
        guard count >= 2 else { return count == 1 ? p[0].y : 1 }
        if cursor >= count - 1 || x < p[cursor].x { cursor = 0 }
        while cursor < count - 2 && x >= p[cursor + 1].x { cursor += 1 }
        let a = p[cursor], b = p[cursor + 1]
        let w = b.x - a.x
        if w <= 0 || x >= b.x { return b.y }
        let t = (x - a.x) / w
        return a.y + (b.y - a.y) * segment(b.shape, b.amount, t)
    }

    func value(at x: Double) -> Double {
        var c = 0
        return nodes.withUnsafeBufferPointer { TimebombPattern.value($0.baseAddress!, $0.count, x, cursor: &c) }
    }
}

enum Timebomb {
    static let typeID = "danger.timebomb"
    static let slotCount = 12
    /// Factory patterns per line (TIME and VOLUME each).
    static let factoryCount = 36
    /// The history kept: 2 BARS of 4/4 down to 30 BPM.
    static let historySeconds = 16.0
    /// How fast the jog may move the sound (times normal speed).
    static let jogSpeed = 6.0

    static let lengths: [(name: String, beats: Double, bars: Bool)] = [("1 BEAT", 1, false), ("2 BEATS", 2, false), ("1 BAR", 1, true), ("2 BARS", 2, true)]
    /// SNAP: where nodes land (beats; 0 = free). The face uses it; the sound doesn't.
    static let snaps: [(name: String, beats: Double)] = [("OFF", 0), ("1/2", 2), ("1/4", 1), ("1/8", 0.5), ("1/16", 0.25), ("1/32", 0.125),
                                                         ("1/8T", 1.0 / 3), ("1/16T", 1.0 / 6)]

    /// Slots 2 … 12 start with a pattern each, so the SLOT keys do something the moment
    /// TIMEBOMB is in; slot 1 starts flat (TIMEBOMB passes the sound until something is picked).
    static func defaultTime(_ slot: Int) -> Int { (2...7).contains(slot) ? slot - 1 : 0 }
    static func defaultVolume(_ slot: Int) -> Int { (8...12).contains(slot) ? slot - 7 : 0 }

    static let params: [KitParam] = {
        var p: [KitParam] = [
            .steps("timebomb.slot", "SLOT", (1...slotCount).map { "\($0)" }, 0),
            .steps("timebomb.length", "LENGTH", lengths.map(\.name), 2),
            .knob("timebomb.timemix", "TIME MIX", 0, 100, 100, .percent),
            .knob("timebomb.volmix", "VOLUME MIX", 0, 100, 100, .percent),
            .time("timebomb.attack", "ATTACK", 200, 1),
            .time("timebomb.release", "RELEASE", 500, 5),
            .knob("timebomb.tension", "TENSION", -100, 100, 0, .percent),
            .time("timebomb.smooth", "SMOOTH", 50, 4),
            .steps("timebomb.snap", "SNAP", snaps.map(\.name), 2, auto: false),
        ]
        for s in 1...slotCount {
            p.append(.count("timebomb.time\(s)", "SLOT \(s) TIME", 0, factoryCount, defaultTime(s), auto: false))
            p.append(.count("timebomb.vol\(s)", "SLOT \(s) VOLUME", 0, factoryCount, defaultVolume(s), auto: false))
        }
        return p
    }()
    static let ix = KitIndex(params)
    static let slot = ix["timebomb.slot"], length = ix["timebomb.length"], timeMix = ix["timebomb.timemix"], volMix = ix["timebomb.volmix"]
    static let attack = ix["timebomb.attack"], release = ix["timebomb.release"], tension = ix["timebomb.tension"]
    static let smooth = ix["timebomb.smooth"], snap = ix["timebomb.snap"]
    static func timeID(_ slot: Int) -> String { "timebomb.time\(slot)" }
    static func volumeID(_ slot: Int) -> String { "timebomb.vol\(slot)" }
    /// The slot's own (edited) pattern in the extras.
    static func timeKey(_ slot: Int) -> String { "time\(slot)" }
    static func volumeKey(_ slot: Int) -> String { "vol\(slot)" }

    /// LENGTH in beats (quarter notes) in this time signature.
    static func lengthBeats(_ index: Int, beatsPerBar: Double) -> Double {
        let l = lengths[min(max(index, 0), lengths.count - 1)]
        return l.bars ? l.beats * min(max(beatsPerBar, 1), 16) : l.beats
    }

    /// TIME: the height (1 = top) as beats back.
    @inline(__always) static func beatsBack(_ y: Double, lengthBeats: Double) -> Double { (1 - min(max(y, 0), 1)) * lengthBeats }

    /// VOLUME: the height (0…1) as gain, bent by TENSION (−100 … 100 %): 0 straight, up keeps it
    /// loud longer (height^0.25 at 100 %), down drops it sooner (height^4 at −100 %).
    @inline(__always) static func gain(_ y: Double, tension: Double) -> Double {
        let h = min(max(y, 0), 1)
        let e = pow(2, -min(max(tension, -100), 100) / 50)
        return e == 1 ? h : pow(h, e)
    }

    /// ATTACK / RELEASE / SMOOTH never shorter than this (no click on a hard step).
    static let shortestMs = 0.7
    @inline(__always) static func coefficient(ms: Double, sampleRate: Double) -> Double {
        exp(-1 / (max(ms, shortestMs) * 0.001 * sampleRate))
    }
    static func smoothFrames(ms: Double, sampleRate: Double) -> Int { max(Int(max(ms, shortestMs) * 0.001 * sampleRate), 16) }

    /// A slot's patterns: the factory one it names, or its own from the extras (flat if none).
    static func patterns(slot: Int, values: (String) -> Double, extras: KitExtras) -> (time: TimebombPattern, volume: TimebombPattern) {
        let t = Int(values(timeID(slot)).rounded()), v = Int(values(volumeID(slot)).rounded())
        let time = t > 0 ? TimebombFactory.time(t).pattern
                         : extras.numbers[timeKey(slot)].flatMap { TimebombPattern(numbers: $0) } ?? .flat
        let volume = v > 0 ? TimebombFactory.volume(v).pattern
                           : extras.numbers[volumeKey(slot)].flatMap { TimebombPattern(numbers: $0) } ?? .flat
        return (time, volume)
    }

    /// Every slot's two patterns as one program for the audio (values in parameter order).
    static func program(values: [Double], extras: KitExtras) -> TimebombProgram {
        let value: (String) -> Double = { id in ix.lookup(id).map { values[$0] } ?? 0 }
        var time: [TimebombPattern] = [], volume: [TimebombPattern] = []
        for s in 1...slotCount {
            let p = patterns(slot: s, values: value, extras: extras)
            time.append(p.time); volume.append(p.volume)
        }
        return TimebombProgram(time: time, volume: volume)
    }

    /// The face's meters.
    enum Meter {
        static let phase = 0, depth = 1, gain = 2, slot = 3, jog = 4, lengthBeats = 5, playing = 6
    }
}

/// Every slot's two patterns as the audio reads them. Built on the main thread, handed over.
final class TimebombProgram {
    let time: UnsafeMutablePointer<TimebombNode>
    let volume: UnsafeMutablePointer<TimebombNode>
    let timeCount: UnsafeMutablePointer<Int>
    let volumeCount: UnsafeMutablePointer<Int>

    init(time: [TimebombPattern], volume: [TimebombPattern]) {
        let n = Timebomb.slotCount, m = TimebombPattern.maxNodes
        self.time = .allocate(capacity: n * m); self.time.initialize(repeating: TimebombNode(x: 0, y: 1), count: n * m)
        self.volume = .allocate(capacity: n * m); self.volume.initialize(repeating: TimebombNode(x: 0, y: 1), count: n * m)
        timeCount = .allocate(capacity: n); timeCount.initialize(repeating: 2, count: n)
        volumeCount = .allocate(capacity: n); volumeCount.initialize(repeating: 2, count: n)
        for s in 0..<n {
            let t = s < time.count ? time[s] : .flat, v = s < volume.count ? volume[s] : .flat
            timeCount[s] = t.nodes.count; volumeCount[s] = v.nodes.count
            for (k, node) in t.nodes.enumerated() { self.time[s * m + k] = node }
            for (k, node) in v.nodes.enumerated() { self.volume[s * m + k] = node }
        }
    }

    static var flat: TimebombProgram {
        TimebombProgram(time: Array(repeating: .flat, count: Timebomb.slotCount), volume: Array(repeating: .flat, count: Timebomb.slotCount))
    }

    deinit {
        time.deallocate(); volume.deallocate(); timeCount.deallocate(); volumeCount.deallocate()
    }
}

final class TimebombDSP: KitEffectDSP, KitClockedEffect {
    var transportClock: HostClockBox?
    private var sampleRate = 48_000.0
    private var program = TimebombProgram.flat
    private var histL: UnsafeMutablePointer<Float>
    private var histR: UnsafeMutablePointer<Float>
    private var capacity: Int
    /// Samples written since the last reset (the next one's absolute index).
    private var written: Int64 = 0

    // Where the pattern is.
    private var beatPos = 0.0
    private var lastHostBeat = -1.0
    private var wasPlaying = false
    private var timeCursor = 0, volumeCursor = 0

    // The read: how far back (frames) it is right now, and the head fading out after a jump.
    private var offset = 0.0
    private var started = false
    private var oldRead = 0.0
    private var fadeT = 0, fadeLength = 0
    private var fading = false

    // Volume.
    private var level = 1.0
    // Jog (beats back, as the audio has got there).
    private var jogNow = 0.0
    /// Main thread → audio: [0] how far back the jog wants the sound (beats), [1] 1 while a
    /// finger is on the jog. One word each, no lock.
    let jog: UnsafeMutablePointer<Double>

    // For the face.
    private var shownPhase = 0.0, shownDepth = 0.0, shownSlot = 0, shownLength = 4.0

    var latencySamples: Int { 0 }
    /// It plays back what it holds after the input stops (up to the whole history).
    var silentTailSeconds: Double { Timebomb.historySeconds }

    init() {
        capacity = 16
        histL = .allocate(capacity: capacity); histL.initialize(repeating: 0, count: capacity)
        histR = .allocate(capacity: capacity); histR.initialize(repeating: 0, count: capacity)
        jog = .allocate(capacity: 2); jog.initialize(repeating: 0, count: 2)
        // Static tables are made on first use: make them here, never on the audio thread.
        _ = Timebomb.params.count + Timebomb.lengths.count + Timebomb.ix.count
        _ = TimebombFactory.timePatterns.count + TimebombFactory.volumePatterns.count
    }

    deinit { histL.deallocate(); histR.deallocate(); jog.deallocate() }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        transportClock = ModuleClock.host
        self.sampleRate = sampleRate > 0 ? sampleRate : 48_000
        let wanted = Int(Timebomb.historySeconds * self.sampleRate) + 8
        if wanted != capacity {
            histL.deallocate(); histR.deallocate()
            capacity = wanted
            histL = .allocate(capacity: capacity); histL.initialize(repeating: 0, count: capacity)
            histR = .allocate(capacity: capacity); histR.initialize(repeating: 0, count: capacity)
        }
        reset()
    }

    func reset() {
        histL.update(repeating: 0, count: capacity)
        histR.update(repeating: 0, count: capacity)
        written = 0
        beatPos = 0; lastHostBeat = -1; wasPlaying = false
        timeCursor = 0; volumeCursor = 0
        offset = 0; started = false; fading = false; fadeT = 0
        level = 1; jogNow = 0
    }

    func take(_ object: AnyObject) {
        if let p = object as? TimebombProgram { program = p }
    }

    /// 4-point Hermite read at an absolute (fractional) position; before the history starts: silence.
    @inline(__always) private func read(_ h: UnsafeMutablePointer<Float>, _ pos: Double) -> Float {
        let newest = written - 1
        let i = Int64(pos.rounded(.down))
        let f = Float(pos - Double(i))
        let cap = Int64(capacity)
        @inline(__always) func at(_ k: Int64) -> Float {
            let c = min(k, newest)
            return c < 0 ? 0 : h[Int(c % cap)]
        }
        let x0 = at(i)
        if f == 0 { return x0 }
        let xm1 = at(i - 1), x1 = at(i + 1), x2 = at(i + 2)
        let c1 = 0.5 * (x1 - xm1)
        let c2 = xm1 - 2.5 * x0 + 2 * x1 - 0.5 * x2
        let c3 = 0.5 * (x2 - xm1) + 1.5 * (x0 - x1)
        return ((c3 * f + c2) * f + c1) * f + x0
    }

    func process(_ block: StereoBlock, _ v: KitValues) {
        let n = block.frames
        guard n > 0 else { return }
        let host = transportClock
        let tempo = max(20, host?.tempo ?? 120)
        let bpb = host?.beatsPerBar ?? 4
        let playing = host?.playing ?? false
        let framesPerBeat = sampleRate * 60 / tempo
        // The song's place: taken from the host at each new block it plays; between (the kit
        // slices a block while a knob glides, and while the song is stopped) it runs on itself.
        if playing, let hb = host?.beat, hb != lastHostBeat || !wasPlaying {
            beatPos = hb
            lastHostBeat = hb
        }
        wasPlaying = playing

        let slot = min(max(v.int(Timebomb.slot), 0), Timebomb.slotCount - 1)
        let lengthBeats = Timebomb.lengthBeats(v.int(Timebomb.length), beatsPerBar: bpb)
        let lengthFrames = lengthBeats * framesPerBeat
        let m = TimebombPattern.maxNodes
        let tNodes = UnsafePointer(program.time + slot * m), tCount = program.timeCount[slot]
        let vNodes = UnsafePointer(program.volume + slot * m), vCount = program.volumeCount[slot]
        if slot != shownSlot { timeCursor = 0; volumeCursor = 0 }

        let timeWet = Float(MixLaw.wet(v[Timebomb.timeMix] / 100))
        let volumeWet = MixLaw.wet(v[Timebomb.volMix] / 100)
        let tension = v[Timebomb.tension]
        let up = Timebomb.coefficient(ms: v[Timebomb.attack], sampleRate: sampleRate)
        let down = Timebomb.coefficient(ms: v[Timebomb.release], sampleRate: sampleRate)
        let smoothFrames = Timebomb.smoothFrames(ms: v[Timebomb.smooth], sampleRate: sampleRate)
        let deepest = Double(capacity - 8)
        let sub = 16
        // A change of read position faster than 16 times normal speed in one 16-sample step is a
        // jump (crossfaded); slower ones glide.
        let jumpLimit = Double(sub) * 16
        // The jog: where the finger wants it, moved there at most `jogSpeed` times normal speed.
        let jogTarget = jog[1] >= 0.5 ? min(max(jog[0].isFinite ? jog[0] : 0, 0), lengthBeats) : 0
        let jogStep = Timebomb.jogSpeed * Double(sub) / framesPerBeat

        @inline(__always) func phase(_ beat: Double) -> Double {
            let p = (beat / lengthBeats).truncatingRemainder(dividingBy: 1)
            return p < 0 ? p + 1 : p
        }
        @inline(__always) func wantedOffset(_ x: Double, jog: Double) -> Double {
            let y = TimebombPattern.value(tNodes, tCount, x, cursor: &timeCursor)
            return min((Timebomb.beatsBack(y, lengthBeats: lengthBeats) + jog) * framesPerBeat, deepest)
        }

        var done = 0
        while done < n {
            let k = min(sub, n - done)
            let stepBeats = Double(k) / framesPerBeat
            let x0 = phase(beatPos), x1 = phase(beatPos + stepBeats)
            // Jog, slew-limited.
            let jogStart = jogNow
            jogNow += min(max(jogTarget - jogNow, -jogStep), jogStep)
            if jogTarget == 0 && abs(jogNow) < 1e-9 { jogNow = 0 }
            let o0 = wantedOffset(x0, jog: jogStart)
            var o1 = wantedOffset(x1, jog: jogNow)
            // A jump inside this step waits for the next one (where it is crossfaded).
            if abs(o1 - o0) > jumpLimit || x1 < x0 { o1 = o0 }
            if !started {
                offset = o0; started = true
            } else if abs(o0 - offset) > jumpLimit {
                // Crossfade: the old read goes on at normal speed while the new one comes in.
                oldRead = Double(written) - offset
                fading = true; fadeT = 0; fadeLength = smoothFrames
            }
            offset = o0
            let dOffset = (o1 - o0) / Double(k)
            let vy = TimebombPattern.value(vNodes, vCount, x0, cursor: &volumeCursor)
            let target = Timebomb.gain(vy, tension: tension)
            for j in 0..<k {
                let i = done + j
                let xl = block.left[i], xr = block.right[i]
                let w = Int(written % Int64(capacity))
                histL[w] = xl; histR[w] = xr
                written += 1
                let pos = Double(written - 1) - offset
                var wl = read(histL, pos), wr = read(histR, pos)
                if fading {
                    let t = Float(fadeT) / Float(fadeLength)
                    let gIn = sinf(t * .pi / 2), gOut = cosf(t * .pi / 2)
                    wl = wl * gIn + read(histL, oldRead) * gOut
                    wr = wr * gIn + read(histR, oldRead) * gOut
                    oldRead += 1
                    fadeT += 1
                    if fadeT >= fadeLength { fading = false }
                }
                offset += dOffset
                // Volume: ATTACK rising, RELEASE falling.
                level = target + (level - target) * (target > level ? up : down)
                let g = Float(1 + volumeWet * (level - 1))
                block.left[i] = (xl + timeWet * (wl - xl)) * g
                block.right[i] = (xr + timeWet * (wr - xr)) * g
            }
            offset = o1
            beatPos += stepBeats
            done += k
        }
        if beatPos > 1e7 { beatPos = 0 }
        shownPhase = phase(beatPos)
        shownDepth = lengthFrames > 0 ? offset / lengthFrames : 0
        shownSlot = slot
        shownLength = lengthBeats
    }

    func meter(_ out: UnsafeMutablePointer<Float>) {
        out[Timebomb.Meter.phase] = Float(shownPhase)
        out[Timebomb.Meter.depth] = Float(shownDepth)
        out[Timebomb.Meter.gain] = Float(level)
        out[Timebomb.Meter.slot] = Float(shownSlot)
        out[Timebomb.Meter.jog] = Float(jogNow)
        out[Timebomb.Meter.lengthBeats] = Float(shownLength)
        out[Timebomb.Meter.playing] = wasPlaying ? 1 : 0
    }

    var readout: Float { Float(level) }
}

extension TimebombDSP {
    /// A TIMEBOMB whose slot 1 plays the factory TIME pattern of this name (self-tests, CPU check).
    static func playing(_ timeName: String, volume volumeName: String? = nil) -> TimebombDSP {
        let d = TimebombDSP()
        var time = Array(repeating: TimebombPattern.flat, count: Timebomb.slotCount)
        var volume = time
        if let t = TimebombFactory.timePatterns.first(where: { $0.name == timeName }) { time[0] = t.pattern }
        if let n = volumeName, let v = TimebombFactory.volumePatterns.first(where: { $0.name == n }) { volume[0] = v.pattern }
        d.take(TimebombProgram(time: time, volume: volume))
        return d
    }
}
