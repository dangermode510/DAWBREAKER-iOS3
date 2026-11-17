// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// TIMEBOMB audit: every line prints what it measured and the limit; any miss fails the check.
// The song clock is driven block by block as the engine does (HostClockBox: tempo, beat at the
// block's first frame, playing), so timing is measured against the song's grid.

var failures = 0
func line(_ ok: Bool, _ text: String) {
    print((ok ? "  ok    " : "  FAIL  ") + text)
    if !ok { failures += 1 }
}

let rate = 48_000.0
func noise(_ seed: UInt32) -> (Int) -> Float {
    { i in
        var x = UInt32(truncatingIfNeeded: i) &* 2_654_435_761 &+ seed &* 40_503
        x ^= x >> 15; x = x &* 2_246_822_519; x ^= x >> 13; x = x &* 3_266_489_917; x ^= x >> 16
        return Float(x) / Float(UInt32.max) * 2 - 1
    }
}
let nL = noise(1), nR = noise(7)
/// A ramp that rises over 10 s: every sample says where in time it came from.
func stamp(_ i: Int, _ r: Double = rate) -> Float { Float(Double(i) / (10 * r)) - 0.5 }
/// A stamp error as samples of time (the ramp rises 1 / (10 × rate) a sample).
func samples(_ e: Float, _ r: Double = rate) -> Double { Double(e) * 10 * r }
func sine(_ hz: Double, _ a: Float = 0.5, _ r: Double = rate) -> (Int) -> (Float, Float) {
    { i in let s = a * Float(sin(2 * Double.pi * hz * Double(i) / r)); return (s, s) }
}

/// Runs a TIMEBOMB with the song clock: `tempo`, starting at `startBeat`, playing or not.
/// `program`: slot patterns (index = slot - 1); `change`: values set from a time on.
/// `beforeBlock`: called with the frame about to play (move the clock, the jog).
func run(time: [TimebombPattern] = [], volume: [TimebombPattern] = [], _ set: [String: Double] = [:], seconds: Double,
         r: Double = rate, tempo: Double = 120, startBeat: Double = 0, playing: Bool = true, beatsPerBar: Double = 4, block: Int = 256,
         change: (Double, [String: Double])? = nil, dsp given: TimebombDSP? = nil,
         beforeBlock: ((Int, HostClockBox, TimebombDSP) -> Void)? = nil,
         _ sig: (Int) -> (Float, Float)) -> ([Float], [Float]) {
    let clock = HostClockBox()
    clock.tempo = tempo; clock.beatsPerBar = beatsPerBar; clock.playing = playing; clock.sampleRate = r
    ModuleClock.host = clock
    let dsp = given ?? TimebombDSP()
    var t = Array(repeating: TimebombPattern.flat, count: Timebomb.slotCount), v = t
    for (i, p) in time.enumerated() { t[i] = p }
    for (i, p) in volume.enumerated() { v[i] = p }
    dsp.take(TimebombProgram(time: t, volume: v))
    var values = Timebomb.ix.defaults
    for (k, x) in set { values[Timebomb.ix[k]] = x }
    let mailbox = KitMailbox(values: values)
    dsp.prepare(sampleRate: r, maximumFrames: block)
    let total = Int(seconds * r)
    var outL = [Float](), outR = [Float]()
    outL.reserveCapacity(total); outR.reserveCapacity(total)
    let l = UnsafeMutablePointer<Float>.allocate(capacity: block), rr = UnsafeMutablePointer<Float>.allocate(capacity: block)
    defer { l.deallocate(); rr.deallocate() }
    var n = 0
    while n < total {
        let frames = min(block, total - n)
        clock.beat = startBeat + Double(n) / r * tempo / 60
        if let change, n <= Int(change.0 * r), n + frames > Int(change.0 * r) {
            for (k, x) in change.1 { values[Timebomb.ix[k]] = x }
            mailbox.publish(values)
        }
        beforeBlock?(n, clock, dsp)
        for i in 0..<frames { let s = sig(n + i); l[i] = s.0; rr[i] = s.1 }
        dsp.process(StereoBlock(left: l, right: rr, frames: frames), mailbox.pull { dsp.take($0) })
        for i in 0..<frames { outL.append(l[i]); outR.append(rr[i]) }
        n += frames
    }
    return (outL, outR)
}

func factoryTime(_ name: String) -> TimebombPattern { TimebombFactory.timePatterns.first { $0.name == name }!.pattern }
func factoryVolume(_ name: String) -> TimebombPattern { TimebombFactory.volumePatterns.first { $0.name == name }!.pattern }
func level(_ y: Double) -> TimebombPattern { TimebombPattern(nodes: [TimebombNode(x: 0, y: y), TimebombNode(x: 1, y: y)]) }
/// Largest sample-to-sample step in a stretch.
func largestStep(_ x: [Float], _ range: Range<Int>) -> Float {
    var m: Float = 0
    for i in range.lowerBound + 1..<range.upperBound { m = max(m, abs(x[i] - x[i - 1])) }
    return m
}
/// Frequency from zero crossings (rising) over a stretch.
func frequency(_ x: [Float], _ range: Range<Int>, _ r: Double = rate) -> Double {
    var first = -1, last = -1, count = 0
    for i in range.lowerBound + 1..<range.upperBound where x[i - 1] < 0 && x[i] >= 0 {
        if first < 0 { first = i } else { count += 1 }
        last = i
    }
    return count > 0 ? Double(count) / (Double(last - first) / r) : 0
}

print("TIMEBOMB audit (48 kHz, 120 BPM, 4/4, LENGTH 1 BAR unless shown)")

// 1. Flat lines: the input bit for bit, at every rate.
for r in [44_100.0, 48_000, 96_000, 192_000] {
    let (l, rr) = run(seconds: 2.5, r: r) { i in (nL(i) * 0.5, nR(i) * 0.5) }
    var worst: Float = 0
    for i in l.indices { worst = max(worst, abs(l[i] - nL(i) * 0.5), abs(rr[i] - nR(i) * 0.5)) }
    line(worst == 0, String(format: "Flat at %.1f kHz: the input bit for bit (largest error %.1e)", r / 1000, worst))
}

// 2. Timing against the song: a repeat plays exactly the audio it should, at several tempos,
//    rates, LENGTHs, bar lengths and starting places (the song starting mid-bar).
do {
    struct Case { let tempo: Double; let r: Double; let length: Int; let bpb: Double; let start: Double }
    let cases = [Case(tempo: 120, r: 48_000, length: 2, bpb: 4, start: 0), Case(tempo: 87, r: 44_100, length: 2, bpb: 4, start: 1.5),
                 Case(tempo: 140, r: 96_000, length: 3, bpb: 4, start: 0), Case(tempo: 100, r: 48_000, length: 2, bpb: 3, start: 0),
                 Case(tempo: 160, r: 192_000, length: 0, bpb: 4, start: 0.25), Case(tempo: 75, r: 48_000, length: 1, bpb: 4, start: 5)]
    var worst: Float = 0
    var text: [String] = []
    for c in cases {
        let lengthBeats = Timebomb.lengthBeats(c.length, beatsPerBar: c.bpb)
        let seconds = (2 * lengthBeats + 0.5) * 60 / c.tempo + 0.2
        let (l, _) = run(time: [factoryTime("First Half Twice")], ["timebomb.length": Double(c.length)], seconds: seconds, r: c.r,
                         tempo: c.tempo, startBeat: c.start, beatsPerBar: c.bpb) { i in let s = stamp(i, c.r); return (s, s) }
        // In the second LENGTH after the start: its second half plays its first half again.
        let fpb = c.r * 60 / c.tempo
        let firstStart = ((c.start / lengthBeats).rounded(.down) + 1) * lengthBeats       // the next LENGTH on the grid
        let a = Int(((firstStart - c.start) * fpb).rounded())
        let halfExact = lengthBeats / 2 * fpb
        let half = Int(halfExact.rounded())
        var e: Float = 0
        let guardFrames = Int(0.006 * c.r)
        for j in guardFrames..<(half - guardFrames) where a + half + j < l.count {
            // What should play: the sound from exactly half a LENGTH earlier (a fraction of a sample, read between samples).
            let want = Float((Double(a + half + j) - halfExact) / (10 * c.r)) - 0.5
            e = max(e, abs(l[a + half + j] - want))
        }
        worst = max(worst, Float(samples(e, c.r)))
        text.append(String(format: "%.0f BPM %@ %.0f/4 at %.1f kHz from beat %.2f: %.3f samples off", c.tempo, Timebomb.lengths[c.length].name, c.bpb, c.r / 1000, c.start, samples(e, c.r)))
    }
    for t in text { print("        " + t) }
    line(worst < 0.1, String(format: "Repeats land on the song's grid at every tempo, rate, LENGTH and bar (worst %.3f samples, limit 0.1)", worst))
}

// 3. Speeds: half speed halves the pitch, double speed doubles it, reverse plays backwards.
do {
    let fpb = rate / 2
    let (half, _) = run(time: [factoryTime("Half Speed Back Half")], seconds: 4.2, sine(1000))
    let f1 = frequency(half, Int(4 * fpb + 2.2 * fpb)..<Int(4 * fpb + 3.8 * fpb))
    line(abs(f1 - 500) < 2, String(format: "Half Speed Back Half: 1 kHz plays at %.1f Hz (limit 500 ± 2)", f1))
    let (twice, _) = run(time: [factoryTime("Double Speed Catch-Up")], seconds: 4.2, sine(400))
    let f2 = frequency(twice, Int(4 * fpb + 2.2 * fpb)..<Int(4 * fpb + 3.8 * fpb))
    line(abs(f2 - 800) < 3, String(format: "Double Speed Catch-Up: 400 Hz plays at %.1f Hz (limit 800 ± 3)", f2))
    let (rev, _) = run(time: [factoryTime("Reverse Last Beat")], seconds: 4.2) { i in let s = stamp(i); return (s, s) }
    var e: Float = 0
    let beat3 = Int(4 * fpb + 3 * fpb)
    for j in 600..<Int(fpb) - 600 { e = max(e, abs(rev[beat3 + j] - stamp(beat3 - j))) }
    line(samples(e) < 0.1, String(format: "Reverse Last Beat: beat 4 plays beat 3 backwards (%.3f samples off, limit 0.1)", samples(e)))
    let (stop, _) = run(time: [factoryTime("Tape Stop")], seconds: 4.2, sine(1000))
    let early = frequency(stop, Int(4 * fpb + 2.05 * fpb)..<Int(4 * fpb + 2.3 * fpb))
    let late = frequency(stop, Int(4 * fpb + 3.6 * fpb)..<Int(4 * fpb + 3.9 * fpb))
    line(early > 850 && late < 260 && late > 0, String(format: "Tape Stop slows to a stop: %.0f Hz early, %.0f Hz late in the back half", early, late))
    let (prev, _) = run(time: [factoryTime("Last Bar Again")], seconds: 4.2) { i in let s = stamp(i); return (s, s) }
    var silent: Float = 0, e2: Float = 0
    for i in 0..<Int(4 * fpb) - 64 { silent = max(silent, abs(prev[i])) }
    for i in Int(4 * fpb) + 64..<Int(8 * fpb) { e2 = max(e2, abs(prev[i] - stamp(i - Int(4 * fpb)))) }
    line(silent == 0 && samples(e2) < 0.1, String(format: "Last Bar Again: silence for the first bar, then the bar before (%.3f samples off)", samples(e2)))
}

// 4. Click-free: every jump crossfades. The largest step a 220 Hz sine takes is its own slope;
//    patterns that only jump (they keep normal speed between jumps) never step more than
//    3 times that, even at SMOOTH 0 (its 0.7 ms floor); a hard cut can step 70 times that.
do {
    let a: Float = 0.8
    let own = a * Float(2 * Double.pi * 220 / rate)
    var worst: Float = 0, name = ""
    for p in ["Sixteenth Stutter", "Thirty-Second Roll", "Glitch One", "Freeze Eighths", "Bounce", "Swing Drag", "Last Beat Roll"] {
        for smooth in [0.0, 4, 50] {
            let (l, _) = run(time: [factoryTime(p)], ["timebomb.smooth": smooth], seconds: 4.5, sine(220, a))
            let s = largestStep(l, 2000..<l.count) / own
            if s > worst { worst = s; name = "\(p), SMOOTH \(Int(smooth)) ms" }
        }
    }
    line(worst < 3, String(format: "No clicks at TIME jumps (worst %@: %.2f × the sine's own slope, limit 3; a hard cut: up to 70)", name, worst))
    // The song jumping somewhere else, and the slot switching mid-note.
    let (jump, _) = run(time: [factoryTime("Two Beats Late")], seconds: 3, beforeBlock: { n, c, _ in
        if n >= Int(rate) { c.beat = 13.37 + Double(n - Int(rate)) / rate * 2 }
    }, sine(220, a))
    let s1 = largestStep(jump, 2000..<jump.count) / own
    line(s1 < 2.2, String(format: "No click when the song jumps (%.2f × the sine's slope, limit 2.2)", s1))
    let (sw, _) = run(time: [.flat, factoryTime("Two Beats Late")], seconds: 3, change: (1.3, ["timebomb.slot": 1]), sine(220, a))
    let s2 = largestStep(sw, 2000..<sw.count) / own
    line(s2 < 2.2, String(format: "No click when SLOT switches while it plays (%.2f × the sine's slope, limit 2.2)", s2))
}

// 5. SLOT switches live: slot 2's pattern is heard from the switch (within 16 samples + SMOOTH).
do {
    let (l, _) = run(time: [.flat, factoryTime("Last Bar Again")], seconds: 4.2, change: (2.5, ["timebomb.slot": 1])) { i in let s = stamp(i); return (s, s) }
    let at = Int(2.5 * rate) + 16 + Timebomb.smoothFrames(ms: 4, sampleRate: rate) + 16
    var e: Float = 0
    for i in at..<at + 4000 { e = max(e, abs(l[i] - stamp(i - Int(2 * rate)))) }
    var before: Float = 0
    for i in Int(2 * rate)..<Int(2.5 * rate) - 300 { before = max(before, abs(l[i] - stamp(i))) }
    line(samples(e) < 0.1 && before == 0, String(format: "SLOT switch is heard within %d samples (%.3f samples off after, error before %.1e)", at - Int(2.5 * rate), samples(e), before))
}

// 6. VOLUME: the line's height is the level; TENSION bends it; ATTACK / RELEASE time it.
do {
    func rmsLevel(_ x: [Float], _ range: Range<Int>) -> Double {
        var s = 0.0
        for i in range { s += Double(x[i]) * Double(x[i]) }
        return (s / Double(range.count)).squareRoot() / (0.5 / 2.0.squareRoot())
    }
    var bad: [String] = []
    for (tension, want) in [(0.0, 0.5), (100, pow(0.5, 0.25)), (-100, 0.0625), (50, pow(0.5, 0.5))] {
        let (l, _) = run(volume: [level(0.5)], ["timebomb.tension": tension], seconds: 1, sine(997))
        let got = rmsLevel(l, 24_000..<48_000)
        if abs(got - want) > 0.005 { bad.append(String(format: "TENSION %.0f: %.3f (want %.3f)", tension, got, want)) }
        print(String(format: "        height 0.5, TENSION %4.0f %%: level %.3f (law %.3f)", tension, got, want))
    }
    line(bad.isEmpty, "VOLUME height × TENSION law" + (bad.isEmpty ? "" : ": " + bad.joined(separator: "; ")))
    // Gate: on steps full, off steps silent.
    let (g, _) = run(volume: [factoryVolume("Quarter Gate")], seconds: 4.2, sine(997))
    let fpb = Int(rate / 2)
    let on = rmsLevel(g, 4 * fpb + 400..<4 * fpb + 3 * fpb / 4 - 400), off = rmsLevel(g, 4 * fpb + 3 * fpb / 4 + 2000..<5 * fpb - 100)
    line(on > 0.99 && off < 0.001, String(format: "Quarter Gate: on %.3f, off %.4f", on, off))
    // ATTACK / RELEASE: 63 % of a step in the time set (±10 %).
    var times: [String] = []
    var ok = true
    for (attack, release) in [(5.0, 20.0), (50, 200), (0, 0)] {
        let dsp = TimebombDSP()
        let (s, _) = run(volume: [factoryVolume("Half Bar Mute")], ["timebomb.attack": attack, "timebomb.release": release], seconds: 4.2,
                         dsp: dsp) { _ in (0.5, 0.5) }
        let bar = 4 * fpb
        func crossing(from: Int, rising: Bool) -> Double {
            for i in from..<s.count where rising ? s[i] >= 0.5 * 0.632 : s[i] <= 0.5 * 0.368 { return Double(i - from) / rate * 1000 }
            return 999
        }
        let fall = crossing(from: bar + 2 * fpb, rising: false), rise = crossing(from: 2 * bar, rising: true)
        let wantA = max(attack, Timebomb.shortestMs), wantR = max(release, Timebomb.shortestMs)
        ok = ok && abs(rise - wantA) <= max(0.1 * wantA, 0.4) && abs(fall - wantR) <= max(0.1 * wantR, 0.4)
        times.append(String(format: "%.0f/%.0f ms → %.2f/%.2f ms", attack, release, rise, fall))
    }
    line(ok, "ATTACK / RELEASE reach 63 % in their time (0 ms = 0.7 ms, no click): " + times.joined(separator: ", "))
}

// 7. MIX knobs: TIME MIX 0 is the input with the volume line on it; VOLUME MIX 0 leaves the level alone.
do {
    let (t0, _) = run(time: [factoryTime("Eighth Stutter")], volume: [level(0.5)], ["timebomb.timemix": 0], seconds: 2.5) { i in (nL(i) * 0.5, 0) }
    var e: Float = 0
    for i in 4000..<t0.count { e = max(e, abs(t0[i] - nL(i) * 0.25)) }
    line(e < 1e-6, String(format: "TIME MIX 0: the input, at the volume line's level (error %.1e)", e))
    let (v0, _) = run(time: [factoryTime("Eighth Stutter")], volume: [level(0)], ["timebomb.volmix": 0, "timebomb.timemix": 0], seconds: 2.5) { i in (nL(i) * 0.5, 0) }
    e = 0
    for i in 4000..<v0.count { e = max(e, abs(v0[i] - nL(i) * 0.5)) }
    line(e < 1e-6, String(format: "VOLUME MIX 0 with the line at the bottom: full level (error %.1e)", e))
    // Half way: between the two (MixLaw).
    let (half, _) = run(volume: [level(0)], ["timebomb.volmix": 50], seconds: 1) { _ in (0.5, 0.5) }
    let want = 0.5 * (1 - MixLaw.wet(0.5))
    line(abs(Double(half[40_000]) - want) < 1e-4, String(format: "VOLUME MIX 50 %%: level %.3f (MixLaw %.3f)", half[40_000], want))
}

// 8. The jog: pulls the sound back while held, no faster than 6 times normal speed, and lets go.
do {
    let fpb = rate / 2
    let (l, _) = run(seconds: 4, beforeBlock: { n, _, d in
        if n >= Int(rate) && n < Int(2.5 * rate) { d.jog[0] = 1; d.jog[1] = 1 } else { d.jog[1] = 0 }
    }) { i in let s = stamp(i); return (s, s) }
    var e: Float = 0
    for i in Int(1.6 * rate)..<Int(2.5 * rate) { e = max(e, abs(l[i] - stamp(i - Int(fpb)))) }
    var back: Float = 0
    for i in Int(3.2 * rate)..<l.count { back = max(back, abs(l[i] - stamp(i))) }
    // Speed: the read moves back 6 samples a sample, so a beat back takes a sixth of a beat.
    var reached = 0
    for i in Int(rate)..<Int(2.5 * rate) where samples(abs(l[i] - stamp(i - Int(fpb)))) < 0.1 { reached = i - Int(rate); break }
    let want = Int(fpb / 6)
    line(samples(e) < 0.1 && samples(back) < 0.1 && abs(reached - want) < 300,
         String(format: "Jog: held 1 beat back plays a beat back (%.3f samples off), gets there in %d samples (6×: %d), lets go (%.3f samples off)",
                samples(e), reached, want, samples(back)))
}

// 9. Every factory pattern: finite, bounded, and doing something; the shape laws.
do {
    var bad: [String] = []
    for p in TimebombFactory.timePatterns {
        let (l, r) = run(time: [p.pattern], seconds: 4.2) { i in (nL(i) * 0.5, nR(i) * 0.5) }
        var peak: Float = 0, diff: Float = 0
        for i in l.indices { peak = max(peak, abs(l[i]), abs(r[i])); diff = max(diff, abs(l[i] - nL(i) * 0.5)) }
        if !peak.isFinite || peak > 0.5 * 1.5 || diff < 0.01 { bad.append("\(p.name) (peak \(peak), change \(diff))") }
    }
    for p in TimebombFactory.volumePatterns {
        let (l, _) = run(volume: [p.pattern], seconds: 2.2) { i in (nL(i) * 0.5, nR(i) * 0.5) }
        var peak: Float = 0, diff: Float = 0
        for i in l.indices { peak = max(peak, abs(l[i])); diff = max(diff, abs(l[i] - nL(i) * 0.5)) }
        if !peak.isFinite || peak > 0.5 + 1e-6 || diff < 0.01 { bad.append("\(p.name) (peak \(peak), change \(diff))") }
    }
    line(bad.isEmpty && TimebombFactory.timePatterns.count == Timebomb.factoryCount && TimebombFactory.volumePatterns.count == Timebomb.factoryCount,
         "All \(TimebombFactory.timePatterns.count) TIME and \(TimebombFactory.volumePatterns.count) VOLUME factory patterns play, stay bounded and change the sound"
            + (bad.isEmpty ? "" : ": " + bad.prefix(5).joined(separator: "; ")))
    let names = TimebombFactory.timePatterns.map(\.name) + TimebombFactory.volumePatterns.map(\.name)
    line(Set(names).count == names.count, "Factory pattern names are unique")
    var laws = true
    for shape in TimebombShape.allCases {
        for amount in [-1.0, -0.5, 0, 0.3, 1] {
            let a = TimebombPattern.segment(shape, amount, 0), b = TimebombPattern.segment(shape, amount, 1)
            var last = -1.0, mono = true
            for k in 0...100 { let v = TimebombPattern.segment(shape, amount, Double(k) / 100); if v < last - 1e-12 { mono = false }; last = v }
            if a != 0 || b != 1 || !mono { laws = false; print("        \(shape.name) \(amount): starts \(a), ends \(b), rising \(mono)") }
        }
    }
    line(laws && TimebombPattern.stairs(0) == 2 && TimebombPattern.stairs(1) == 32,
         "Every shape goes from its start to its end and never turns back; STAIRS 2 … 32 steps")
    let p = TimebombPattern(nodes: [TimebombNode(x: 0.3, y: 2), TimebombNode(x: 0.1, y: -1, shape: .stairs, amount: 3), TimebombNode(x: 0.9, y: 0.5, shape: .curve, amount: -0.4)])
    let back = TimebombPattern(numbers: p.numbers)
    line(p.nodes.first!.x == 0 && p.nodes.last!.x == 1 && p.nodes[1].x >= p.nodes[0].x && p.nodes[0].y == 1 && p.nodes[1].y == 0
         && p.nodes[1].amount == 1 && back == p,
         "A pattern keeps its ends at 0 and 1, never runs backwards, clamps every value, and saves / loads exactly")
}

// 10. CPU (48 kHz, 256-frame blocks, noise): the busiest patterns.
do {
    var worst = 0.0, worstName = ""
    for (t, v) in [("Thirty-Second Roll", "Sixteenth Chop"), ("Scratch Eighths", "Tremolo Sixteenths"), ("Wobble", "Trance Gate One")] {
        var best = 99.0
        for _ in 0..<3 {
            let clock = HostClockBox()
            clock.playing = true
            ModuleClock.host = clock
            let dsp = TimebombDSP()
            var time = Array(repeating: TimebombPattern.flat, count: Timebomb.slotCount), vol = time
            time[0] = factoryTime(t); vol[0] = factoryVolume(v)
            dsp.take(TimebombProgram(time: time, volume: vol))
            dsp.prepare(sampleRate: rate, maximumFrames: 256)
            let mailbox = KitMailbox(values: Timebomb.ix.defaults)
            let l = UnsafeMutablePointer<Float>.allocate(capacity: 256), r = UnsafeMutablePointer<Float>.allocate(capacity: 256)
            defer { l.deallocate(); r.deallocate() }
            let blocks = Int(4 * rate) / 256
            var spent = 0.0
            for b in 0..<blocks {
                clock.beat = Double(b * 256) / rate * 2
                for j in 0..<256 { l[j] = 0.3 * nL(b * 256 + j); r[j] = 0.3 * nR(b * 256 + j) }
                let t0 = DispatchTime.now().uptimeNanoseconds
                dsp.process(StereoBlock(left: l, right: r, frames: 256), mailbox.pull { _ in })
                spent += Double(DispatchTime.now().uptimeNanoseconds - t0)
            }
            best = min(best, spent / 1e9 / 4 * 100)
        }
        print(String(format: "        CPU %@ + %@: %.2f %% of one core", t, v, best))
        if best > worst { worst = best; worstName = t }
    }
    line(worst < 2, String(format: "CPU under 2 %% of one core (worst %.2f %%, %@)", worst, worstName))
}

print(failures == 0 ? "TIMEBOMB: all passed" : "TIMEBOMB: \(failures) failed")
exit(failures == 0 ? 0 : 1)
