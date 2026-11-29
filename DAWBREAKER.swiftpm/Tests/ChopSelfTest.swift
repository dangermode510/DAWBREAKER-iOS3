// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: KARATE SAMPLER (R CHOP)
//
// The real voices through the kit's host in 128-frame blocks, on a made-up song whose four stems
// are four tones (VOCALS 880 Hz, MELODY 440 Hz, BASS 110 Hz, DRUMS clicks): pads map from C3,
// play exactly their chop, TRIGGER / GATE / LOOP, REVERSE, CHOKE, LEVEL, FILTER, PITCH and
// KEYS mode, stems switch off without clicks, chops end without clicks, OUT 2 … OUT 5 leave the
// main output, the host sleeps and wakes; auto-chop (FIND, RANDOM, SLICER) keeps to its rules;
// the coloured overview puts lows at red and highs at blue; a saved state comes back exactly.
// Banks: 4 × 16 pads, a stem bank's pad plays its stem alone, tools write one bank, the shown
// bank's pads light; no pitch, loop length or new render can read outside the sound; ← / → move
// a cut by the snap; the typing keyboard's pad / bank / cut keys (R CHOP KEYS); IMPORT LINK's rules;
// PLAY (wakes a sleeping instrument, plays the shown bank's sound sample for sample from where it
// is asked, stops, ends at the sound's end without a click); the waveform's zoom.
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
        banks(check)
        safety(check)
        cuts(check)
        keys(check)
        links(check)
        preview(check)
        zoom(check)
    }

    // MARK: The map

    private final class HeldSource {
        let id: Int
        let released: (Int) -> Void
        init(_ id: Int, released: @escaping (Int) -> Void) { self.id = id; self.released = released }
        deinit { released(id) }
    }

    static func mapping(_ check: (Bool, String) -> Void) {
        let handoffs = KitMailbox(values: [])
        var currentSource: AnyObject?
        var inPull = false
        var released: [Int] = [], releasedInPull: [Int] = []
        let release: (Int) -> Void = { id in
            released.append(id)
            if inPull { releasedInPull.append(id) }
        }
        handoffs.hand(HeldSource(1, released: release))
        _ = handoffs.pull { currentSource = $0 }
        for id in 2...20 { handoffs.hand(HeldSource(id, released: release)) }
        check(released.count == 18 && !released.contains(1), "R CHOP: unseen handoffs retire without losing the playing source")
        inPull = true
        _ = handoffs.pull { currentSource = $0 }
        _ = handoffs.pull { currentSource = $0 }
        inPull = false
        handoffs.hand(HeldSource(21, released: release))
        check(releasedInPull.isEmpty && released.contains(1) && (currentSource as? HeldSource)?.id == 20,
              "R CHOP: burst source swaps release old buffers on the publisher, never inside an audio pull")
        let mailbox = KitMailbox(values: [0, 0])
        mailbox.setAutomated([true, false])
        mailbox.setAutomated(index: 0, 0.75)
        _ = mailbox.pull { _ in }
        _ = mailbox.pull { _ in }
        check(mailbox.automatedNow()[0] == 0.75, "R CHOP: unchanged automation stays visible across idle blocks")
        mailbox.setAutomated([false, false])
        _ = mailbox.pull { _ in }
        check(mailbox.automatedNow()[0].isNaN, "R CHOP: removing an automation lane clears its readout")
        let ids = Chop.params.map(\.spec.id.rawValue)
        check(Set(ids).count == ids.count && Chop.params.count == 30 + Chop.padCount * Chop.fieldCount && Chop.padCount == 64,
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
        // A ramp with opposite-valued ends exposes both discontinuities and a one-frame-short loop.
        let ramp = (0..<256).map { Float($0) / 255 - 0.5 }
        let seam = KitSampleData(left: ramp, right: ramp.map { -$0 }, name: "seam")
        for reverse in [0.0, 1.0] {
            let test = Rig(values(["chop.play": 2, "chop.p1.reverse": reverse], pads: [ChopCut(start: 0, end: 1)]), source: false)
            test.dsp.take(ChopSource(mix: seam, stems: []) ?? ChopEmpty())
            let result = test.run(0.04, [(0, 0x90, 48)])
            let index = 256 * 5 + 96
            let expected = ramp[reverse == 0 ? 96 : 159]
            check(jump(result.0[240..<320]) < 0.04 && jump(result.1[240..<320]) < 0.04
                  && abs(result.0[index] - expected) < 1e-5 && abs(result.1[index] + expected) < 1e-5,
                  "R CHOP: loop seams stay smooth and on pitch in both directions")
        }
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

        let mono: [Float] = stride(from: 0, to: n - 1, by: 2).map { i in
            let first = x[i] + x[i], second = x[i + 1] + x[i + 1]
            return (first + second) * 0.25
        }
        let reference = ChopSlicer.onsets(mono, sampleRate: rate / 2).map { $0.frame * 2 }
        let streamed = x.withUnsafeBufferPointer { p in
            ChopSlicer.stereoOnsets(left: p.baseAddress!, right: p.baseAddress!, frames: n, sampleRate: rate,
                                    factor: 2, prefix: Array(mono.prefix(12345)))
        }
        check(streamed.map(\.frame) == reference, "R CHOP: streamed stereo analysis preserves detected transient frames")
        let found = ChopSlicer.find(on, frames: n, sampleRate: rate, bpm: 120, count: 8)
        let sorted = zip(found, found.dropFirst()).allSatisfy { $0.start < $1.start && $0.end <= $1.start + 1e-9 }
        let phrase = Double(ChopSlicer.phraseFrames(bpm: 120, sampleRate: rate)) / Double(n)
        let spaced = zip(found, found.dropFirst()).allSatisfy { $1.start - $0.start >= min(phrase, 1.0 / 8) - 1e-9 }
        check(found.count >= 6 && found.count <= 8 && sorted && spaced && found.allSatisfy { $0.end > $0.start && $0.end <= 1 },
              "R CHOP: FIND gives up to FIND chops in time order, a phrase apart, each to the next")
        let onHits = found.filter { c in hits.contains { abs(Double($0) / Double(n) - c.start) < 0.003 } }.count
        check(onHits >= 6, "R CHOP: FIND starts its chops on the hits (\(onHits) of \(found.count))")

        let awkward = (0..<8).map { ChopOnset(frame: 300 + $0 * 960, strength: 1) }
        for length in [64, 1001, 8192] {
            let cuts = ChopSlicer.importBank(awkward.filter { $0.frame < length }, frames: length, sampleRate: rate, bpm: 0)
            check(cuts.count == 16 && cuts.allSatisfy { $0.start >= 0 && $0.end <= 1 && ($0.end - $0.start) * Double(length) >= 3.5 }
                  && zip(cuts, cuts.dropFirst()).allSatisfy { $0.end <= $1.start },
                  "R CHOP: a new import fills all sixteen pads with playable regions")
        }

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

    // MARK: Banks

    static func banks(_ check: (Bool, String) -> Void) {
        check(Chop.bankCount == 4 && Chop.bankSize == 16 && Chop.pads(ofBank: 2) == 32..<48 && Chop.bank(ofPad: 47) == 2,
              "R CHOP: 4 banks of 16 pads")
        check(Chop.stemBanks.map { Chop.sources[$0] } == ["MELODY", "VOCALS", "BASS", "DRUMS"],
              "R CHOP: stems go to bank 1 MELODY, 2 VOCALS, 3 BASS, 4 DRUMS")
        // Bank 2 (pads 17 …, from E4) plays its stem alone: VOCALS 880 Hz, nothing of the others.
        var v = values(["chop.b2.source": 1])
        Chop.place([ChopCut(start: 0.1, end: 0.2)], into: &v, bank: 1)
        let w = 4000..<20000
        let vox = Rig(v).run(0.5, [(0, 0x90, 48 + 16)])
        check(tone(vox.0[w], 880) > 0.05 && tone(vox.0[w], 440) < tone(vox.0[w], 880) * 0.01 && tone(vox.0[w], 110) < tone(vox.0[w], 880) * 0.01,
              "R CHOP: a VOCALS bank's pad plays the vocal alone")
        var bassBank = values(["chop.b3.source": 3])
        Chop.place([ChopCut(start: 0.1, end: 0.2)], into: &bassBank, bank: 2)
        let bass = Rig(bassBank).run(0.5, [(0, 0x90, 48 + 32)])
        check(tone(bass.0[w], 110) > 0.05 && tone(bass.0[w], 880) < tone(bass.0[w], 110) * 0.01, "R CHOP: a BASS bank's pad plays the bass alone")
        // Its stem's switch and level still count while STEMS is on.
        var quiet = v
        quiet[Chop.stemLevel[0]] = 50
        let half = Rig(quiet).run(0.5, [(0, 0x90, 48 + 16)])
        let ratio = tone(half.0[w], 880) / max(tone(vox.0[w], 880), 1e-9)
        check(abs(ratio - 0.5) < 0.03, "R CHOP: VOCALS LEVEL 50 % halves a VOCALS bank's pad (\(ratio))")
        // Before the split a stem bank plays the whole sound.
        let early = Rig(v, stems: false).run(0.5, [(0, 0x90, 48 + 16)])
        check(tone(early.0[w], 440) > 0.05 && tone(early.0[w], 880) > 0.05, "R CHOP: before the split a stem bank plays the whole sound")
        // A MIX bank is untouched by another bank's source.
        let mix = Rig(v).run(0.5, [(0, 0x90, 48)])
        check(tone(mix.0[w], 440) > 0.05 && tone(mix.0[w], 880) > 0.05, "R CHOP: bank 1 on MIX still plays every stem")
        // Tools write one bank; the others stay.
        var t = values()
        Chop.place([ChopCut(start: 0.3, end: 0.4)], into: &t, bank: 3)
        check(Chop.isSet(t, pad: 0) && Chop.isSet(t, pad: 1) && Chop.isSet(t, pad: 48) && !Chop.isSet(t, pad: 49) && !Chop.isSet(t, pad: 16),
              "R CHOP: chops placed on bank 4 leave banks 1 … 3 alone")
        Chop.place([], into: &t, bank: 0)
        check(!Chop.isSet(t, pad: 0) && Chop.isSet(t, pad: 48), "R CHOP: CLEAR empties the shown bank only")
        // The shown bank's pads light; another bank's voice doesn't.
        var lit = v
        lit[Chop.bankIndex] = 2
        let rig = Rig(lit)
        _ = rig.run(0.05, [(0, 0x90, 48 + 16)])
        check(rig.mailbox.meters[ChopMeters.pads] > 0.1, "R CHOP: the shown bank's pad 1 lights while it plays")
        let other = Rig(v)
        _ = other.run(0.05, [(0, 0x90, 48 + 16)])
        check(other.mailbox.meters[ChopMeters.pads] == 0, "R CHOP: …and a pad of a bank not shown doesn't light the shown one")
        check(ChopMeters.stemsPlaying < KitFaceMeters.held && ChopMeters.heads + ChopMeters.headCount <= ChopMeters.stemsPlaying,
              "R CHOP: the meters fit the mailbox")
        check(Chop.keptByPresets("chop.b3.source") && Chop.keptByPresets("chop.bank") && !Chop.keptByPresets("chop.bass"),
              "R CHOP: presets keep the banks and their sources")
    }

    // MARK: Nothing reads outside the sound

    static func safety(_ check: (Bool, String) -> Void) {
        // A 3-frame chop looped two octaves up with the pitch wheel all the way up: every step is
        // far longer than the loop. The reads stay inside (a read outside would crash here).
        let n = Int(seconds * rate)
        let tiny = ChopCut(start: Double(n - 3) / Double(n), end: 1)
        var v = values(["chop.play": 2, "chop.stems": 0, "chop.bend": 24, "chop.p1.pitch": 24], pads: [tiny, ChopCut(start: 0, end: 3.0 / Double(n))])
        v[Chop.padIndex(1, .reverse)] = 1
        let rig = Rig(v)
        let bent = rig.run(0.3, [(0, 0x90, 48), (0, 0x90, 49)])
        check(bent.0.allSatisfy { $0.isFinite }, "R CHOP: a tiny chop looped high forwards and backwards stays inside the sound")
        // A new, shorter render arrives while voices play (the stems cut to one length).
        let s = song()
        let short = KitSampleData(left: Array(UnsafeBufferPointer(start: s.mix.left, count: 1000)), right: Array(UnsafeBufferPointer(start: s.mix.right, count: 1000)), name: "short")
        let moving = Rig(values(["chop.play": 2, "chop.stems": 0], pads: [ChopCut(start: 0.9, end: 1)]))
        _ = moving.run(0.1, [(0, 0x90, 48)])
        moving.dsp.take(ChopSource(mix: short, stems: []) ?? ChopEmpty())
        let after = moving.run(0.1)
        check(after.0.allSatisfy { $0.isFinite }, "R CHOP: voices moved into a shorter render stay inside it")
        let tooShort = KitSampleData(left: [0, 0, 0], right: [0, 0, 0], name: "tiny")
        moving.dsp.take(ChopSource(mix: tooShort, stems: []) ?? ChopEmpty())
        _ = moving.run(0.05, [(0, 0x90, 48)])
        check(moving.mailbox.meters[ChopMeters.voices] == 0, "R CHOP: a sound too short to play stops its voices")
    }

    // MARK: ← / →

    static func cuts(_ check: (Bool, String) -> Void) {
        // Pads 1 … 3 joined: 0.1–0.2, 0.2–0.3, 0.3–0.4.
        var v = values(pads: [ChopCut(start: 0.1, end: 0.2), ChopCut(start: 0.2, end: 0.3), ChopCut(start: 0.3, end: 0.4)])
        check(Chop.moveCut(&v, pad: 1, by: 0.01), "R CHOP: → moves the selected pad's cut")
        check(abs(v[Chop.padIndex(1, .start)] - 0.21) < 1e-12 && abs(v[Chop.padIndex(0, .end)] - 0.21) < 1e-12
              && abs(v[Chop.padIndex(1, .end)] - 0.3) < 1e-12, "R CHOP: …the pad before it follows, its own end stays")
        _ = Chop.moveCut(&v, pad: 1, by: -0.03)
        check(abs(v[Chop.padIndex(1, .start)] - 0.18) < 1e-12 && abs(v[Chop.padIndex(0, .end)] - 0.18) < 1e-12, "R CHOP: ← moves it back earlier")
        _ = Chop.moveCut(&v, pad: 1, by: -1)
        check(v[Chop.padIndex(1, .start)] > v[Chop.padIndex(0, .start)], "R CHOP: a cut never passes the pad before's start")
        _ = Chop.moveCut(&v, pad: 1, by: 1)
        check(v[Chop.padIndex(1, .start)] < v[Chop.padIndex(1, .end)], "R CHOP: …nor its own end")
        var first = values(pads: [ChopCut(start: 0, end: 0.1)])
        check(!Chop.moveCut(&first, pad: 0, by: -0.01), "R CHOP: a cut at the start doesn't move earlier")
        var empty = values(pads: [])
        check(!Chop.moveCut(&empty, pad: 0, by: 0.01), "R CHOP: an empty pad has no cut to move")
        // One step = the snap at the sound's tempo: a 1/16 at 120 BPM in an 8 s sound.
        let step = Chop.snapStep(beats: 0.25, bpm: 120, frames: Int(8 * rate), sampleRate: rate)
        check(abs(step - 0.125 / 8) < 1e-12, "R CHOP: one step is the snap length at the sound's tempo")
        check(Chop.snapStep(beats: .infinity, bpm: 0, frames: 48_000, sampleRate: rate) > 0, "R CHOP: without a snap or tempo a step is still a 1/16")
    }

    // MARK: Typing keyboard

    static func keys(_ check: (Bool, String) -> Void) {
        let order = [29, 27, 6, 25, 4, 22, 7, 9, 20, 26, 8, 21, 30, 31, 32, 33]     // Z X C V A S D F Q W E R 1 2 3 4
        check(order.enumerated().allSatisfy { ChopKeys.role(hid: $1, modified: false, typing: false) == .pad($0) },
              "R CHOP KEYS: Z X C V / A S D F / Q W E R / 1 2 3 4 play pads 1 … 16")
        check(ChopKeys.padLetters.joined() == "ZXCVASDFQWER1234", "R CHOP KEYS: the pads are labelled with their keys")
        for bank in 0..<Chop.bankCount {
            let pads = Chop.pads(ofBank: bank)
            let notes = order.compactMap { hid -> Int? in
                guard case .pad(let local) = ChopKeys.role(hid: hid, modified: false, typing: true) else { return nil }
                return Chop.rootNote + pads.lowerBound + local
            }
            check(notes == pads.map { Chop.rootNote + $0 } && Set(notes).count == 16,
                  "R CHOP KEYS: bank \(bank + 1) maps all sixteen physical keys to distinct consecutive pad notes")
        }
        check(ChopKeys.role(hid: 47, modified: false, typing: false) == .bankDown && ChopKeys.role(hid: 48, modified: false, typing: true) == .bankUp,
              "R CHOP KEYS: [ and ] change bank")
        check(ChopKeys.role(hid: 80, modified: false, typing: false) == .cutLeft && ChopKeys.role(hid: 79, modified: false, typing: false) == .cutRight,
              "R CHOP KEYS: ← and → move the cut")
        check(ChopKeys.role(hid: 44, modified: false, typing: true) == .none && ChopKeys.role(hid: 44, modified: false, typing: false) == .none,
              "R CHOP KEYS: Space is never a pad (always Play / Stop)")
        check(ChopKeys.role(hid: 10, modified: false, typing: true) == .blocked && ChopKeys.role(hid: 51, modified: false, typing: true) == .blocked
              && ChopKeys.role(hid: 18, modified: false, typing: true) == .blocked,
              "R CHOP KEYS: with musical typing on, the other note keys (G ; O …) do nothing")
        check(ChopKeys.role(hid: 10, modified: false, typing: false) == .none && ChopKeys.role(hid: 16, modified: false, typing: false) == .none,
              "R CHOP KEYS: with typing off, the other keys keep their shortcuts")
        check(ChopKeys.role(hid: 6, modified: true, typing: false) == .none && ChopKeys.role(hid: 80, modified: true, typing: false) == .none,
              "R CHOP KEYS: with ⌘ / ⌥ / ⌃ / Shift held a key is its shortcut")
        check(ChopKeys.standsAside(input: "c", modified: false) && ChopKeys.standsAside(input: "R", modified: false)
              && ChopKeys.standsAside(input: "]", modified: false) && !ChopKeys.standsAside(input: "c", modified: true)
              && !ChopKeys.standsAside(input: " ", modified: false) && !ChopKeys.standsAside(input: "m", modified: false),
              "R CHOP KEYS: C, R, [ ] … stand aside from their shortcuts; Space, M and ⌘C don't")
        check(ChopKeys.bank(from: 0, up: false) == 0 && ChopKeys.bank(from: 0, up: true) == 1 && ChopKeys.bank(from: 3, up: true) == 3,
              "R CHOP KEYS: [ and ] stop at banks 1 and 4")
        check(Set(ChopKeys.padHID.keys).count == 16 && Set(ChopKeys.padHID.values) == Set(0..<16), "R CHOP KEYS: one key per pad")
    }

    // MARK: IMPORT LINK

    static func links(_ check: (Bool, String) -> Void) {
        check(ChopLink.url("example.com/beats/loop.wav")?.absoluteString == "https://example.com/beats/loop.wav"
              && ChopLink.url("  https://example.com/a.mp3 \n") != nil && ChopLink.url("not a link") == nil && ChopLink.url("ftp://x.com/a.wav") == nil,
              "R CHOP: IMPORT LINK takes web links only")
        check(ChopLink.kind(mime: "audio/wav", pathExtension: "") == .audio("wav") && ChopLink.kind(mime: "audio/mpeg", pathExtension: "x") == .audio("mp3")
              && ChopLink.kind(mime: "application/octet-stream", pathExtension: "AIFF") == .audio("aiff")
              && ChopLink.kind(mime: nil, pathExtension: "m4a") == .audio("m4a"),
              "R CHOP: an audio file is taken, by its type or its name")
        check(ChopLink.kind(mime: "text/html; charset=utf-8", pathExtension: "wav") == .page && ChopLink.kind(mime: "video/mp4", pathExtension: "") == .movie("mp4")
              && ChopLink.kind(mime: "application/zip", pathExtension: "zip") == .other,
              "R CHOP: a movie is converted and pages and archives are refused")
        let reportedLink = "https://m.youtube.com/watch?v=4jOtXYw4M64&list=RDATgyle&index=3&pp=8AUB0gcJCTcIAYcqIYzv"
        check(ChopLink.url(reportedLink).flatMap(ChopLink.videoID) == "4jOtXYw4M64", "R CHOP: reported mobile watch link ignores playlist and tracking parameters")
        let id = "Ab8_dEf-012"
        for link in ["youtu.be/\(id)?t=41", "www.youtube.com/watch?v=\(id)&list=abc", "m.youtube.com/shorts/\(id)", "youtube.com/live/\(id)"] {
            check(ChopLink.url(link).flatMap(ChopLink.videoID) == id, "R CHOP: video links identify the same original")
        }
        for link in ["youtube.com/watch?v=abc", "youtube.com.fake.org/watch?v=\(id)", "youtube.com/playlist?list=\(id)", "youtu.be/\(id)/extra"] {
            check(ChopLink.url(link).flatMap(ChopLink.videoID) == nil, "R CHOP: unrelated URLs cannot select a saved original")
        }
        check(ChopLink.name(URL(string: "https://example.com/a/My%20Loop%2090bpm.wav")!) == "My Loop 90bpm", "R CHOP: the sound is named after the link's file")
    }

    // MARK: PLAY

    /// PLAY from `from` (nil = stop), the face's way: the request, then the wake message.
    static func ask(_ rig: Rig, _ from: Double?) {
        rig.dsp.preview(from: from)
        let w = ChopSynth.wake
        rig.mailbox.audition(w.0, w.1, w.2)
    }

    static func preview(_ check: (Bool, String) -> Void) {
        let n = Int(seconds * rate)
        let s = song().mix
        // Asleep after two quiet seconds, PLAY still starts, sample for sample from where it was asked.
        let rig = Rig(values(["chop.stems": 0]))
        _ = rig.run(2.5)
        check(rig.host.isAsleep, "R CHOP: the instrument sleeps when nothing plays")
        let start = Int(0.25 * Double(n))
        ask(rig, 0.25)
        let out = rig.run(0.5)
        var err: Float = 0
        for i in 400..<20_000 { err = max(err, abs(out.0[i] - s.left[start + i])) }
        check(err < 1e-4, "R CHOP: PLAY wakes the instrument and plays the sound sample for sample from where it was asked")
        let head = Double(rig.mailbox.meters[ChopMeters.preview])
        let expected = Double(start + Int(0.5 * rate)) / Double(n)
        check(abs(head - expected) < 0.001, "R CHOP: PLAY's head is where it plays (\(head) of \(expected))")
        // It takes no pad: no pad lights, no pad playhead.
        let padsLit = (0..<Chop.bankSize).contains { rig.mailbox.meters[ChopMeters.pads + $0] > 0 }
        check(!padsLit && rig.mailbox.meters[ChopMeters.heads] < 0, "R CHOP: PLAY lights no pad and draws no pad playhead")
        // STOP: silent within a few milliseconds, the head gone.
        ask(rig, nil)
        let stopped = rig.run(0.1)
        check(rms(stopped.0[400...]) == 0 && rig.mailbox.meters[ChopMeters.preview] < 0 && jump(stopped.0[...]) < 0.05,
              "R CHOP: STOP fades PLAY out at once, without a click")
        // To the end of the sound, then it stops by itself without a click.
        let tail = Rig(values(["chop.stems": 0]))
        ask(tail, 0.98)
        let end = tail.run(0.4)
        let last = lastSound(end.0)
        check(abs(last - Int(0.02 * Double(n))) < 64 && tail.mailbox.meters[ChopMeters.preview] < 0,
              "R CHOP: PLAY stops at the sound's end (\(last) frames)")
        check(jump(end.0[max(last - 200, 0)...]) < 0.05, "R CHOP: PLAY ends without a click")
        // A stem bank shown: PLAY plays that stem alone, and follows the bank shown.
        let w = 4000..<20_000
        let vox = Rig(values(["chop.b2.source": 1, "chop.bank": 2]))
        ask(vox, 0.1)
        let v = vox.run(0.5)
        check(tone(v.0[w], 880) > 0.05 && tone(v.0[w], 440) < tone(v.0[w], 880) * 0.01 && tone(v.0[w], 110) < tone(v.0[w], 880) * 0.01,
              "R CHOP: PLAY plays a VOCALS bank's vocal alone")
        let mixBank = values(["chop.b2.source": 1, "chop.bank": 1])
        let follow = vox.run(0.5, change: (0, mixBank))
        check(tone(follow.0[w], 440) > 0.05 && tone(follow.0[w], 110) > 0.05, "R CHOP: PLAY follows the bank shown (back to the whole sound)")
        // The pitch wheel and a pad's PITCH leave PLAY at the sound's own pitch.
        let bent = Rig(values(["chop.stems": 0, "chop.p1.pitch": 7]))
        bent.dsp.midi(.bend(1), Chop.ix.defaults.withUnsafeBufferPointer { KitValues(base: $0.baseAddress!) })
        ask(bent, 0.25)
        let b = bent.run(0.3)
        var errB: Float = 0
        for i in 400..<10_000 { errB = max(errB, abs(b.0[i] - s.left[start + i])) }
        check(errB < 1e-4, "R CHOP: PLAY ignores the pitch wheel")
    }

    // MARK: Zoom

    static func zoom(_ check: (Bool, String) -> Void) {
        let frames = 48_000 * 60
        var z = ChopZoom()
        check(!z.isZoomed && z.x(0.5, minX: 10, width: 200) == 110 && z.fraction(atX: 110, minX: 10, width: 200) == 0.5,
              "R CHOP: unzoomed the waveform shows the whole sound")
        // Zoom around a point: what was under it stays under it.
        let before = z.fraction(atX: 70, width: 400)
        z.zoom(by: 8, around: 70.0 / 400, frames: frames)
        check(abs(z.span - 0.125) < 1e-12 && abs(z.fraction(atX: 70, width: 400) - before) < 1e-12,
              "R CHOP: pinch zooms around the fingers (what is under them stays)")
        // A cue maps to the same place both ways at any zoom, to the sample.
        let cue = z.lo + z.span * 0.37
        let back = z.fraction(atX: z.x(cue, minX: 10, width: 980), minX: 10, width: 980)
        check(abs(back - cue) * Double(frames) < 0.01, "R CHOP: cues stay exact when zoomed")
        // Never past the ends, never closer than 64 samples across.
        var edge = ChopZoom()
        edge.zoom(by: 4, around: 1, frames: frames)
        edge.pan(byViewFraction: 3)
        check(abs(edge.hi - 1) < 1e-12 && edge.lo >= 0, "R CHOP: zoomed, the view stops at the sound's end")
        edge.pan(byViewFraction: -9)
        check(edge.lo == 0, "R CHOP: and at its start")
        var deep = ChopZoom()
        deep.zoom(by: 1e9, around: 0.5, frames: frames)
        check(abs(deep.span * Double(frames) - ChopZoom.fewestFrames) < 1e-6, "R CHOP: the closest zoom shows 64 samples across")
        var out = deep
        out.zoom(by: 1e-9, around: 0.3, frames: frames)
        check(out == ChopZoom(), "R CHOP: zooming all the way out shows the whole sound")
        var short = ChopZoom()
        short.zoom(by: 4, around: 0.5, frames: 40)
        check(!short.isZoomed, "R CHOP: a sound shorter than 64 samples doesn't zoom")
        // − / + around PLAY's head when it is in view, else the middle.
        check(z.keyAnchor(head: z.lo + z.span * 0.25) == 0.25 && z.keyAnchor(head: nil) == 0.5 && z.keyAnchor(head: z.hi + 0.01) == 0.5,
              "R CHOP: − / + zoom around PLAY's head when it is in view")
        // PLAY's head pages the view on when it runs off the right edge.
        var page = ChopZoom()
        page.zoom(by: 4, around: 0, frames: frames)
        page.follow(0.2)
        check(page.lo == 0, "R CHOP: the view stays while PLAY's head is in view")
        page.follow(0.3)
        check(page.lo < 0.3 && page.hi > 0.3 && page.lo > 0.25, "R CHOP: PLAY's head running off the view pages it on")
        var shown = page
        shown.reveal(start: page.lo + page.span * 0.5, end: page.hi)
        check(shown == page, "R CHOP: a chop in view leaves the view where it is")
        shown.reveal(start: 0.8, end: 0.85)
        check(shown.lo < 0.8 && shown.hi > 0.8 && abs(shown.span - page.span) < 1e-12, "R CHOP: picking a chop out of view brings it into view")
        check(ChopZoom().label == "×1" && { var q = ChopZoom(); q.zoom(by: 16, around: 0.5, frames: frames); return q.label }() == "×16",
              "R CHOP: the zoom reads ×1, ×16")
        // Overview columns under each view column cover the view, in order, at least one each.
        var cover = ChopZoom()
        cover.zoom(by: 3, around: 0.4, frames: frames)
        let n = 6400, cols = 900
        var ok = true, prev = -1
        for c in 0..<cols {
            let r = cover.overviewRange(column: c, of: cols, n: n)
            if r.isEmpty || r.lowerBound < prev - 1 || r.upperBound > n { ok = false }
            prev = r.lowerBound
        }
        check(ok, "R CHOP: every point of the zoomed view draws from the overview under it")
        // Finer than the overview: each point's peak read from the sound itself, true height.
        let len = 480_000
        var left = [Float](repeating: 0, count: len)
        left[240_123] = 0.9
        left[240_500] = -0.7
        let base = ChopSlicer.Overview(peaks: [Float](repeating: 0.1, count: n), hues: [Float](repeating: 0.3, count: n))
        var fine = ChopZoom()
        fine.zoom(by: 100, around: 0.5, frames: len)
        let d = left.withUnsafeBufferPointer { p in fine.detail(left: p.baseAddress!, right: p.baseAddress!, frames: len, columns: 900, base: base) }
        check(d?.peaks.count == 900 && d?.peaks.max() == 0.9 && d?.peaks.contains(0.7) == true && d?.hues.allSatisfy { $0 == 0.3 } == true,
              "R CHOP: zoomed in past the overview, the waveform reads every sample (peaks at full height)")
        let coarse = left.withUnsafeBufferPointer { p in ChopZoom().detail(left: p.baseAddress!, right: p.baseAddress!, frames: len, columns: 900, base: base) }
        check(coarse == nil, "R CHOP: unzoomed, the overview is drawn")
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
