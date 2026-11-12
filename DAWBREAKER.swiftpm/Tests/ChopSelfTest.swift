// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: DANGER CHOP (R CHOP)
//
// The real voices through the kit's host in 128-frame blocks, on a made-up song whose four stems
// are four tones (VOCALS 880 Hz, MELODY 440 Hz, BASS 110 Hz, DRUMS clicks): pads map from C3,
// play exactly their chop, TRIGGER / GATE / LOOP, REVERSE, CHOKE, LEVEL, FILTER, PITCH and
// KEYS mode, stems switch off without clicks, chops end without clicks, OUT 2 … OUT 5 leave the
// main output, the host sleeps and wakes; auto-chop (FIND, RANDOM, SLICER) keeps to its rules;
// the coloured overview puts lows at red and highs at blue; a saved state comes back exactly.
// Pure: also run on Linux by tools/chop/check.sh (`--cpu` prints the cost while playing).

enum ChopSelfTest {
    static let block = 128
    static let rate = 48_000.0
    static let seconds = 8.0
    static let stemHz = [880.0, 440.0, 110.0]

    /// The four stems (the drums are a click every half second) and their sum.
    static func song() -> (mix: KitSampleData, stems: [KitSampleData]) {
        let n = Int(seconds * rate)
        var stems: [[Float]] = []
        for hz in stemHz { stems.append((0..<n).map { Float(0.2 * sin(2 * Double.pi * hz * Double($0) / rate)) }) }
        stems.append((0..<n).map { i in i % 24_000 < 48 ? Float(0.6 * (1 - Double(i % 24_000) / 48)) : 0 })
        var mix = [Float](repeating: 0, count: n)
        for s in stems { for i in 0..<n { mix[i] += s[i] } }
        return (KitSampleData(left: mix, right: mix, name: "mix"), stems.map { KitSampleData(left: $0, right: $0, name: "stem") })
    }

    static func values(_ set: [String: Double] = [:], pads: [ChopCut] = [ChopCut(start: 0.1, end: 0.2), ChopCut(start: 0.5, end: 0.6)]) -> [Double] {
        var v = Chop.ix.defaults
        Chop.place(pads, into: &v)
        for (k, x) in set { v[Chop.ix[k]] = Chop.params[Chop.ix[k]].spec.clamped(x) }
        return v
    }

    final class Rig {
        let host: KitSynthHost
        let mailbox: KitMailbox
        let dsp = ChopSynth()
        let l = UnsafeMutablePointer<Float>.allocate(capacity: ChopSelfTest.block)
        let r = UnsafeMutablePointer<Float>.allocate(capacity: ChopSelfTest.block)
        let events = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 16)
        var aux: [[Float]] = Array(repeating: [], count: Chop.auxOutputs)

        init(_ v: [Double], stems: Bool = true, source: Bool = true) {
            mailbox = KitMailbox(values: v)
            host = KitSynthHost(index: Chop.ix, dsp: dsp, mailbox: mailbox)
            let clock = HostClockBox()
            host.prepare(sampleRate: ChopSelfTest.rate, maximumFrames: ChopSelfTest.block, clock: clock)
            if source {
                let s = ChopSelfTest.song()
                dsp.take(ChopSource(mix: s.mix, stems: stems ? s.stems : []) ?? ChopEmpty())
            }
        }
        deinit { l.deallocate(); r.deallocate(); events.deallocate() }

        /// Renders `seconds`; `notes` are (frame, status, note).
        func run(_ seconds: Double, _ notes: [(Int, UInt8, Int)] = [], change: (Int, [Double])? = nil) -> ([Float], [Float]) {
            let total = Int(seconds * ChopSelfTest.rate)
            var outL: [Float] = [], outR: [Float] = []
            outL.reserveCapacity(total); outR.reserveCapacity(total)
            for k in 0..<aux.count { aux[k].removeAll(keepingCapacity: true) }
            var n = 0
            while n < total {
                let frames = min(ChopSelfTest.block, total - n)
                if let change, change.0 >= n && change.0 < n + frames { mailbox.publish(change.1) }
                var c = 0
                for (at, st, note) in notes where at >= n && at < n + frames {
                    events[c] = .init(sampleOffset: Int32(at - n), length: 3, b0: st, b1: UInt8(note), b2: st == 0x90 ? 127 : 0)
                    c += 1
                }
                host.render(StereoBlock(left: l, right: r, frames: frames), midi: events, midiCount: c)
                for i in 0..<frames { outL.append(l[i]); outR.append(r[i]) }
                for k in 0..<aux.count {
                    let o = host.auxOutput(k)
                    for i in 0..<frames { aux[k].append(o.left[i]) }
                }
                n += frames
            }
            return (outL, outR)
        }
    }

    static func rms(_ x: ArraySlice<Float>) -> Float {
        guard !x.isEmpty else { return 0 }
        var s: Float = 0
        for v in x { s += v * v }
        return sqrtf(s / Float(x.count))
    }

    /// Energy at one frequency (Goertzel), normalised by length.
    static func tone(_ x: ArraySlice<Float>, _ hz: Double) -> Double {
        let w = 2 * Double.pi * hz / rate
        let k = 2 * cos(w)
        var s1 = 0.0, s2 = 0.0
        for v in x { let s0 = Double(v) + k * s1 - s2; s2 = s1; s1 = s0 }
        let p = s1 * s1 + s2 * s2 - k * s1 * s2
        return sqrt(max(p, 0)) / Double(max(x.count, 1))
    }

    /// The largest sample-to-sample jump (a click).
    static func jump(_ x: ArraySlice<Float>) -> Float {
        var m: Float = 0
        var prev = x.first ?? 0
        for v in x { m = max(m, abs(v - prev)); prev = v }
        return m
    }

    static func lastSound(_ x: [Float]) -> Int { x.lastIndex { abs($0) > 1e-4 } ?? -1 }

    static func run(_ check: (Bool, String) -> Void) {
        mapping(check)
        playing(check)
        stems(check)
        modes(check)
        routing(check)
        slicing(check)
        colours(check)
    }

    // MARK: The map

    static func mapping(_ check: (Bool, String) -> Void) {
        let ids = Chop.params.map(\.spec.id.rawValue)
        check(Set(ids).count == ids.count && Chop.params.count == 25 + Chop.padCount * Chop.fieldCount,
              "R CHOP: one parameter map, every id once (\(Chop.params.count) parameters)")
        var allAt = true
        for p in 0..<Chop.padCount {
            for f in Chop.PadField.allCases where Chop.ix[Chop.padID(p, f)] != Chop.padIndex(p, f) { allAt = false }
        }
        check(allAt, "R CHOP: every pad's settings sit where the voices read them")
        check(Chop.params.filter(\.automatable).count == 15, "R CHOP: the pads' settings are not offered as automation lanes")
        var v = values(["chop.key": 3, "chop.p7.level": -9, "chop.vocalsOn": 0])
        v[Chop.padIndex(5, .reverse)] = 1
        var x = KitExtras()
        x.strings["file"] = "QuickSampler-x.wav"
        x.strings["out3"] = "AUX-ID"
        let state = KitState(values: Dictionary(uniqueKeysWithValues: zip(ids, v)), extras: x)
        let back = KitState.decoded(state.encoded())
        check(back.map { Chop.ix.values(from: $0.values) } == v && back?.extras == x, "R CHOP: a saved state comes back exactly")
        check(Chop.auxRoutes(x) == ["", "AUX-ID", "", ""], "R CHOP: OUT 2 … OUT 5 read their auxes from the state")
        check(Chop.rootNote == 48, "R CHOP: pad 1 and KEYS mode's own pitch sit on C3")
        check(Chop.filter(0).mode == 0 && Chop.filter(-50).mode == 1 && Chop.filter(50).mode == 2
              && Chop.filter(-100).cutoff < Chop.filter(-20).cutoff && Chop.filter(100).cutoff > Chop.filter(20).cutoff,
              "R CHOP: FILTER is low-pass below 0, off at 0, high-pass above")
    }

    // MARK: Pads

    static func playing(_ check: (Bool, String) -> Void) {
        let n = Int(seconds * rate)
        // Silent without a sound, and on empty pads.
        let empty = Rig(values(), source: false).run(0.5, [(0, 0x90, 48)])
        check(rms(empty.0[...]) == 0, "R CHOP: no sound loaded: silent")
        let unset = Rig(values()).run(0.5, [(0, 0x90, 50)])
        check(rms(unset.0[...]) == 0, "R CHOP: a pad with no chop is silent")

        // Pad 1 plays exactly its chop (0.1 … 0.2 of the sound), through to its end (TRIGGER).
        let rig = Rig(values(["chop.stems": 0]))
        let out = rig.run(1.2, [(0, 0x90, 48), (2000, 0x80, 48)])
        let len = Int(0.1 * Double(n))
        let end = lastSound(out.0)
        check(abs(end - len) < 64, "R CHOP: TRIGGER plays the whole chop after the key is let go (\(end) of \(len) frames)")
        let s = song().mix
        var maxErr: Float = 0
        for i in 200..<4000 { maxErr = max(maxErr, abs(out.0[i] - s.left[Int(0.1 * Double(n)) + i])) }
        check(maxErr < 1e-4, "R CHOP: a pad plays its chop sample for sample")
        check(jump(out.0[(end - 200)...]) < 0.05, "R CHOP: a chop ends without a click")
        // Pad 2 on C#3.
        let p2 = Rig(values(["chop.stems": 0])).run(0.2, [(0, 0x90, 49)])
        var err2: Float = 0
        for i in 200..<4000 { err2 = max(err2, abs(p2.0[i] - s.left[Int(0.5 * Double(n)) + i])) }
        check(err2 < 1e-4, "R CHOP: pad 2 sits on C#3, one key up")

        // LEVEL: −6 dB.
        let loud = Rig(values(["chop.stems": 0])).run(0.3, [(0, 0x90, 48)])
        let soft = Rig(values(["chop.stems": 0, "chop.p1.level": -6.0206])).run(0.3, [(0, 0x90, 48)])
        let ratio = rms(soft.0[2000..<12000]) / max(rms(loud.0[2000..<12000]), 1e-9)
        check(abs(ratio - 0.5) < 0.01, "R CHOP: pad LEVEL −6 dB halves it (\(ratio))")

        // FILTER: low-pass takes the 880 Hz down, high-pass the 110 Hz.
        let lp = Rig(values(["chop.stems": 0, "chop.p1.filter": -70])).run(0.4, [(0, 0x90, 48)])
        let hp = Rig(values(["chop.stems": 0, "chop.p1.filter": 70])).run(0.4, [(0, 0x90, 48)])
        let plain = loud
        check(tone(lp.0[4000..<14000], 880) < tone(plain.0[4000..<14000], 880) * 0.3, "R CHOP: FILTER below 0 is a low-pass")
        check(tone(hp.0[4000..<14000], 110) < tone(plain.0[4000..<14000], 110) * 0.3, "R CHOP: FILTER above 0 is a high-pass")

        // REVERSE: the chop backwards.
        let rev = Rig(values(["chop.stems": 0, "chop.p1.reverse": 1])).run(0.2, [(0, 0x90, 48)])
        var errR: Float = 0
        let last = Int(0.2 * Double(n)) - 1
        for i in 200..<4000 { errR = max(errR, abs(rev.0[i] - s.left[last - i])) }
        check(errR < 1e-4, "R CHOP: REVERSE plays the chop backwards")

        // PITCH +12: twice the speed, so the 110 Hz bass shows at 220 Hz.
        let up = Rig(values(["chop.stems": 0, "chop.p1.pitch": 12])).run(0.6, [(0, 0x90, 48)])
        check(tone(up.0[2000..<10000], 220) > tone(up.0[2000..<10000], 110) * 4, "R CHOP: pad PITCH +12 plays an octave up")
        let upEnd = lastSound(up.0)
        check(abs(upEnd - len / 2) < 96, "R CHOP: an octave up the chop lasts half as long (\(upEnd) of \(len / 2))")

        // ATTACK / RELEASE.
        let slow = Rig(values(["chop.stems": 0, "chop.p1.attack": 200])).run(0.4, [(0, 0x90, 48)])
        check(rms(slow.0[0..<960]) < rms(slow.0[12000..<14000]) * 0.3, "R CHOP: ATTACK fades the chop in")
        let gate = Rig(values(["chop.stems": 0, "chop.play": 1, "chop.p1.release": 100]))
        let g = gate.run(1, [(0, 0x90, 48), (9600, 0x80, 48)])
        let gEnd = lastSound(g.0)
        check(gEnd > 9600 && gEnd < 9600 + Int(0.25 * rate), "R CHOP: GATE ends with the key, over its RELEASE (\(gEnd))")
    }

    // MARK: Stems

    static func stems(_ check: (Bool, String) -> Void) {
        let all = Rig(values()).run(0.5, [(0, 0x90, 48)])
        let noVox = Rig(values(["chop.vocalsOn": 0])).run(0.5, [(0, 0x90, 48)])
        let w = 4000..<20000
        check(tone(all.0[w], 880) > 0.05 && tone(noVox.0[w], 880) < tone(all.0[w], 880) * 0.02,
              "R CHOP: VOCALS off takes the vocal out")
        check(abs(tone(noVox.0[w], 440) - tone(all.0[w], 440)) < tone(all.0[w], 440) * 0.05,
              "R CHOP: the other stems stay as they were")
        let halfBass = Rig(values(["chop.bass": 50])).run(0.5, [(0, 0x90, 48)])
        let b = tone(halfBass.0[w], 110) / max(tone(all.0[w], 110), 1e-9)
        check(abs(b - 0.5) < 0.03, "R CHOP: BASS LEVEL 50 % halves the bass (\(b))")
        let off = Rig(values(["chop.stems": 0, "chop.vocalsOn": 0])).run(0.5, [(0, 0x90, 48)])
        check(tone(off.0[w], 880) > tone(all.0[w], 880) * 0.95, "R CHOP: STEMS off plays the original")
        // Switching a stem off mid-note glides (no click).
        var v = values()
        v[Chop.stemOn[1]] = 0
        let rig = Rig(values())
        let sw = rig.run(0.5, [(0, 0x90, 48)], change: (12_000, v))
        check(jump(sw.0[11_000..<14_000]) < 0.08, "R CHOP: a stem switched off mid-note never clicks")
        check(tone(sw.0[16_000..<22_000], 440) < tone(all.0[16_000..<22_000], 440) * 0.05, "R CHOP: …and is gone ~5 ms later")
        // A sound with no stems yet plays the original whatever the switches say.
        let none = Rig(values(["chop.vocalsOn": 0]), stems: false).run(0.5, [(0, 0x90, 48)])
        check(tone(none.0[w], 880) > 0.05, "R CHOP: before the split the pads play the whole sound")
    }

    // MARK: Modes

    static func modes(_ check: (Bool, String) -> Void) {
        // KEYS: one pad across the keyboard; C3 as recorded, C4 an octave up.
        let keys = Rig(values(["chop.mode": 1, "chop.keysPad": 1, "chop.stems": 0]))
        let c4 = keys.run(0.3, [(0, 0x90, 60)])
        check(tone(c4.0[2000..<10000], 220) > tone(c4.0[2000..<10000], 110) * 4, "R CHOP: KEYS mode plays the pad chromatically")
        let c3 = Rig(values(["chop.mode": 1, "chop.stems": 0])).run(0.3, [(0, 0x90, 48)])
        check(tone(c3.0[2000..<10000], 110) > tone(c3.0[2000..<10000], 220) * 4, "R CHOP: KEYS mode plays C3 as recorded")
        let chord = Rig(values(["chop.mode": 1, "chop.stems": 0])).run(0.3, [(0, 0x90, 48), (0, 0x90, 52), (0, 0x90, 55)])
        check(rms(chord.0[2000..<10000]) > rms(c3.0[2000..<10000]) * 1.3, "R CHOP: KEYS mode plays chords")
        // LOOP: keeps going while held.
        let loop = Rig(values(["chop.play": 2, "chop.stems": 0])).run(2.2, [(0, 0x90, 48), (Int(1.8 * rate), 0x80, 48)])
        check(rms(loop.0[Int(1.2 * rate)..<Int(1.7 * rate)]) > 0.05 && lastSound(loop.0) < Int(2.1 * rate),
              "R CHOP: LOOP repeats the chop while held and stops on release")
        // CHOKE: pad 2 cuts pad 1.
        let choke = Rig(values(["chop.choke": 1, "chop.stems": 0])).run(0.6, [(0, 0x90, 48), (9600, 0x90, 49)])
        let free = Rig(values(["chop.stems": 0])).run(0.6, [(0, 0x90, 48), (9600, 0x90, 49)])
        check(rms(choke.0[12000..<20000]) < rms(free.0[12000..<20000]) * 0.85, "R CHOP: CHOKE cuts the pad before")
        check(jump(choke.0[9500..<10500]) <= jump(free.0[9500..<10500]) + 0.02, "R CHOP: …with a short fade, not a click")
        // Retriggering a pad cuts its own last hit.
        let again = Rig(values(["chop.stems": 0]))
        _ = again.run(0.2, [(0, 0x90, 48), (4800, 0x80, 48), (4800, 0x90, 48)])
        check(Int(again.mailbox.meters[ChopMeters.voices]) <= 2, "R CHOP: a retriggered pad doesn't stack up")
        // VOICES: a limit.
        let one = Rig(values(["chop.mode": 1, "chop.voices": 1, "chop.stems": 0]))
        _ = one.run(0.3, [(0, 0x90, 48), (0, 0x90, 52), (0, 0x90, 55)])
        check(one.mailbox.meters[ChopMeters.voices] <= 1, "R CHOP: VOICES limits the voices")
        // Sleeps after two seconds of silence, wakes on the next note.
        let sleepy = Rig(values(["chop.stems": 0]))
        _ = sleepy.run(4, [(0, 0x90, 48)])
        let asleep = sleepy.host.isAsleep
        let wake = sleepy.run(0.1, [(0, 0x90, 48)])
        check(asleep && rms(wake.0[...]) > 0.05, "R CHOP: sleeps when silent, wakes on the next note")
    }

    // MARK: Outputs

    static func routing(_ check: (Bool, String) -> Void) {
        let rig = Rig(values(["chop.stems": 0, "chop.p1.out": 2]))
        let out = rig.run(0.4, [(0, 0x90, 48)])
        check(rms(out.0[...]) == 0 && rms(rig.aux[1][...]) > 0.05 && rms(rig.aux[0][...]) == 0,
              "R CHOP: a pad on OUT 3 leaves the main output and plays on OUT 3 only")
        check(rig.host.auxOutputCount == Chop.auxOutputs, "R CHOP: four extra outputs")
        let mixed = Rig(values(["chop.stems": 0, "chop.p2.out": 4]))
        let m = mixed.run(0.4, [(0, 0x90, 48), (0, 0x90, 49)])
        check(rms(m.0[...]) > 0.05 && rms(mixed.aux[3][...]) > 0.05, "R CHOP: pads split between MAIN and OUT 5 at once")
        // Sounding only on an extra output still keeps the instrument awake.
        let held = Rig(values(["chop.stems": 0, "chop.play": 2, "chop.p1.out": 1]))
        _ = held.run(3, [(0, 0x90, 48)])
        check(!held.host.isAsleep, "R CHOP: a pad on an extra output keeps the instrument awake")
    }

    // MARK: Auto-chop

    static func slicing(_ check: (Bool, String) -> Void) {
        // Clicks every 0.5 s over a quiet hum: onsets land on them.
        let n = Int(8 * rate)
        var x = [Float](repeating: 0, count: n)
        for i in 0..<n { x[i] = 0.01 * Float(sin(Double(i) * 0.01)) }
        let hits = stride(from: 12_000, to: n - 1000, by: 24_000).map { $0 }
        for h in hits { for k in 0..<400 { x[h + k] += Float(0.8 * exp(-Double(k) / 80) * sin(Double(k) * 1.7)) } }
        let on = ChopSlicer.onsets(x, sampleRate: rate)
        let near = hits.filter { h in on.contains { abs($0.frame - h) <= ChopSlicer.hop * 2 } }.count
        check(near == hits.count && on.count <= hits.count + 2, "R CHOP: onsets land on the hits (\(near) of \(hits.count), \(on.count) found)")

        let found = ChopSlicer.find(on, frames: n, sampleRate: rate, bpm: 120, count: 8)
        let sorted = zip(found, found.dropFirst()).allSatisfy { $0.start < $1.start && $0.end <= $1.start + 1e-9 }
        let phrase = Double(ChopSlicer.phraseFrames(bpm: 120, sampleRate: rate)) / Double(n)
        let spaced = zip(found, found.dropFirst()).allSatisfy { $1.start - $0.start >= min(phrase, 1.0 / 8) - 1e-9 }
        check(found.count >= 6 && found.count <= 8 && sorted && spaced && found.allSatisfy { $0.end > $0.start && $0.end <= 1 },
              "R CHOP: FIND gives up to FIND chops in time order, a phrase apart, each to the next")
        let onHits = found.filter { c in hits.contains { abs(Double($0) / Double(n) - c.start) < 0.003 } }.count
        check(onHits >= 6, "R CHOP: FIND starts its chops on the hits (\(onHits) of \(found.count))")

        let r1 = ChopSlicer.random(on, frames: n, sampleRate: rate, bpm: 120, count: 12, seed: 7)
        let r2 = ChopSlicer.random(on, frames: n, sampleRate: rate, bpm: 120, count: 12, seed: 7)
        let r3 = ChopSlicer.random(on, frames: n, sampleRate: rate, bpm: 120, count: 12, seed: 8)
        check(r1 == r2 && r1 != r3 && r1.count == 12 && r1.allSatisfy { $0.start >= 0 && $0.end <= 1 && $0.end > $0.start }
              && zip(r1, r1.dropFirst()).allSatisfy { $0.start <= $1.start },
              "R CHOP: RANDOM is repeatable for a seed, in range, in time order")

        let sl = ChopSlicer.slicer(from: 0.25, frames: n, sampleRate: rate, bpm: 120, count: 8, beats: 1)
        let beat = 0.5 * rate / Double(n)
        check(sl.count == 8 && abs(sl[0].start - 0.25) < 1e-9 && sl.allSatisfy { abs(($0.end - $0.start) - beat) < 1e-9 },
              "R CHOP: SLICER cuts SLICES slices of SLICE LENGTH from the selected pad")
        let even = ChopSlicer.slicer(from: 0, frames: n, sampleRate: rate, bpm: 0, count: 4, beats: 1)
        check(even.count == 4 && abs(even[3].end - 1) < 1e-9, "R CHOP: without a tempo SLICER splits the rest evenly")
        var v = Chop.ix.defaults
        Chop.place(sl, into: &v)
        check((0..<8).allSatisfy { Chop.isSet(v, pad: $0) } && !(8..<Chop.padCount).contains { Chop.isSet(v, pad: $0) },
              "R CHOP: chops land on pads 1, 2, … and the rest empty")
    }

    // MARK: Colours

    static func colours(_ check: (Bool, String) -> Void) {
        func hue(_ hz: Double) -> Float {
            let n = 48_000
            let x = (0..<n).map { Float(0.5 * sin(2 * Double.pi * hz * Double($0) / rate)) }
            return x.withUnsafeBufferPointer { p in
                let o = ChopSlicer.overview(left: p.baseAddress!, right: p.baseAddress!, frames: n, sampleRate: rate, columns: 10)
                return o.hues[5]
            }
        }
        let low = hue(60), mid = hue(1000), high = hue(9000)
        check(low < 0.2 && mid > low + 0.2 && high > mid + 0.15 && high > 0.8,
              "R CHOP: the waveform is red in the lows, blue in the highs (\(low), \(mid), \(high))")
        let red = ChopSlicer.rgb(0), blue = ChopSlicer.rgb(1)
        check(red.0 > 0.9 && red.2 < 0.2 && blue.2 > 0.9 && blue.0 < 0.2, "R CHOP: hue 0 is red, 1 is blue")
    }

    // MARK: CPU

    /// Percent of one core at 48 kHz / 256 frames.
    static func cpu(seconds: Double = 6) -> [(String, Double)] {
        let rows: [(String, [String: Double], [Int])] = [
            ("1 PAD", ["chop.stems": 0], [48]),
            ("1 PAD STEMS MIX", ["chop.vocalsOn": 0], [48]),
            ("8-NOTE CHORD KEYS", ["chop.mode": 1, "chop.stems": 0], [48, 52, 55, 59, 60, 64, 67, 71]),
            ("8-NOTE CHORD STEMS", ["chop.mode": 1, "chop.vocalsOn": 0, "chop.p1.filter": -40], [48, 52, 55, 59, 60, 64, 67, 71]),
        ]
        let frames = 256
        var out: [(String, Double)] = []
        let l = UnsafeMutablePointer<Float>.allocate(capacity: frames), r = UnsafeMutablePointer<Float>.allocate(capacity: frames)
        let events = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 16)
        defer { l.deallocate(); r.deallocate(); events.deallocate() }
        let s = song()
        for (name, set, notes) in rows {
            var best = Double.infinity
            for _ in 0..<3 {
                let dsp = ChopSynth()
                let mailbox = KitMailbox(values: values(set.merging(["chop.play": 2]) { a, _ in a }, pads: [ChopCut(start: 0.1, end: 0.9)]))
                let host = KitSynthHost(index: Chop.ix, dsp: dsp, mailbox: mailbox)
                host.prepare(sampleRate: rate, maximumFrames: frames, clock: HostClockBox())
                dsp.take(ChopSource(mix: s.mix, stems: s.stems) ?? ChopEmpty())
                let blocks = Int(seconds * rate) / frames
                var spent: UInt64 = 0
                for b in 0..<blocks {
                    var c = 0
                    if b == 0 { for nt in notes { events[c] = .init(sampleOffset: 0, length: 3, b0: 0x90, b1: UInt8(nt), b2: 110); c += 1 } }
                    let t0 = DispatchTime.now().uptimeNanoseconds
                    host.render(StereoBlock(left: l, right: r, frames: frames), midi: events, midiCount: c)
                    spent += DispatchTime.now().uptimeNanoseconds - t0
                }
                best = min(best, Double(spent) / 1e9 / (Double(blocks * frames) / rate) * 100)
            }
            out.append((name, best))
        }
        return out
    }
}
