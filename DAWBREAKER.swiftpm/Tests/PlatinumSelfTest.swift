// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - PLATINUM SYNTH regression test (tools/platinum/check.sh)
//
// Offline renders of every engine, source isolation, filter routing (series / parallel, source
// and main), direct-to-FX routing past the main filters, the arpeggiator's timing and note
// release, automation, saved state round trips, no stuck notes (note off, pedal, stealing,
// panic, transport stop, preset change) and the CPU of a typical and a worst-case load.

enum PlatinumSelfTest {
    static let rate = 48_000.0
    static let block = 256

    struct Note { let key: Int; let on: Double; let off: Double; let vel: Int }
    struct Render { var l: [Float]; var r: [Float]; var synth: PlatinumSynth; var busy: TimeInterval = 0 }

    static func values(_ set: [String: Double]) -> [Double] {
        var v = Platinum.ix.defaults
        for (k, x) in set {
            guard let i = Platinum.ix.lookup(k) else { preconditionFailure("PLATINUM test: no parameter \(k)") }
            v[i] = Platinum.params[i].spec.clamped(x)
        }
        return v
    }

    static let loader = PlatinumLoader { _, _, _ in nil }

    static func assets(_ files: [String: (file: String, mode: String)], _ v: [Double]) -> PlatinumAssets {
        let list: [PlatinumLoader.Source?] = Platinum.sources.map { s in
            files[s].map { PlatinumLoader.Source(file: $0.file, name: PlatinumGenerated.name($0.file), mode: $0.mode == "sample" ? .sample : .full) }
        }
        let types = Platinum.slots.map { Int(v[$0.type].rounded()) }
        return loader.assets(list, slotTypes: types, rate: rate).0
    }

    /// Renders `seconds` with notes, controllers and an optional value change part-way.
    static func render(_ set: [String: Double], files: [String: (file: String, mode: String)] = [:], seconds: Double,
                       notes: [Note], cc: [(Double, Int, Int)] = [], raw: [(Double, UInt8, UInt8, UInt8)] = [], playing: Bool = false, stopAt: Double? = nil, tempo: Double = 120,
                       change: (Double, [String: Double])? = nil, synth given: PlatinumSynth? = nil) -> Render {
        let synth = given ?? PlatinumSynth()
        let clock = HostClockBox()
        clock.tempo = tempo
        clock.playing = playing
        clock.sampleRate = rate
        synth.prepare(sampleRate: rate, maximumFrames: block, clock: clock)
        var v = values(set)
        synth.take(assets(files, v))
        let total = Int(seconds * rate)
        var l = [Float](repeating: 0, count: total), r = [Float](repeating: 0, count: total)
        // events: (frame, status, d1, d2)
        var events: [(Int, UInt8, UInt8, UInt8)] = []
        for n in notes {
            events.append((Int(n.on * rate), 0x90, UInt8(n.key), UInt8(n.vel)))
            events.append((Int(n.off * rate), 0x80, UInt8(n.key), 0))
        }
        for c in cc { events.append((Int(c.0 * rate), 0xB0, UInt8(c.1), UInt8(c.2))) }
        for m in raw { events.append((Int(m.0 * rate), m.1, m.2, m.3)) }
        events.sort { $0.0 < $1.0 || ($0.0 == $1.0 && $0.1 == 0x80 && $1.1 != 0x80) }
        let bl = UnsafeMutablePointer<Float>.allocate(capacity: block), br = UnsafeMutablePointer<Float>.allocate(capacity: block)
        defer { bl.deallocate(); br.deallocate() }
        var e = 0, at = 0
        var changed = false
        var busy: TimeInterval = 0
        while at < total {
            let n = min(block, total - at)
            if let change, !changed, Double(at) / rate >= change.0 {
                changed = true
                for (k, x) in change.1 { v[Platinum.ix[k]] = Platinum.params[Platinum.ix[k]].spec.clamped(x) }
            }
            if let stopAt, clock.playing, Double(at) / rate >= stopAt { clock.playing = false }
            for i in 0..<n { bl[i] = 0; br[i] = 0 }
            let t0 = Date()
            v.withUnsafeBufferPointer { vp in
                let kv = KitValues(base: vp.baseAddress!)
                var done = 0
                while done < n {
                    while e < events.count && events[e].0 <= at + done {
                        let x = events[e]
                        synth.midi(KitMIDI.decode(status: x.1, x.2, x.3), kv)
                        e += 1
                    }
                    let next = e < events.count ? min(n, max(done + 1, events[e].0 - at)) : n
                    synth.render(bl, br, from: done, to: next, kv)
                    done = next
                }
            }
            busy += Date().timeIntervalSince(t0)
            for i in 0..<n { l[at + i] = bl[i]; r[at + i] = br[i] }
            if clock.playing { clock.beat += Double(n) / rate * tempo / 60 }
            at += n
        }
        return Render(l: l, r: r, synth: synth, busy: busy)
    }

    static func rms(_ x: ArraySlice<Float>) -> Float {
        guard !x.isEmpty else { return 0 }
        var s: Float = 0
        for v in x { s += v * v }
        return (s / Float(x.count)).squareRoot()
    }
    static func slice(_ x: [Float], _ a: Double, _ b: Double) -> ArraySlice<Float> {
        x[max(0, Int(a * rate))..<min(x.count, Int(b * rate))]
    }
    static func sane(_ x: [Float]) -> Bool { x.allSatisfy { $0.isFinite && abs($0) < 8 } }
    /// Zero crossings per second (upward) in a stretch: the pitch of a simple tone.
    static func pitch(_ x: ArraySlice<Float>) -> Double {
        // Normalised autocorrelation: the first lag whose match is within 10 % of the best one
        // (so a strong second harmonic can't win), refined between samples by a parabola.
        let a = Array(x), n = a.count
        let lo = Int(rate / 2000), hi = min(Int(rate / 40), n / 2)
        guard hi > lo + 2 else { return 0 }
        var r = [Double](repeating: 0, count: hi + 2)
        for lag in lo...(hi + 1) {
            var xy = 0.0, xx = 0.0, yy = 0.0
            for i in 0..<(n - lag) {
                let p = Double(a[i]), q = Double(a[i + lag])
                xy += p * q; xx += p * p; yy += q * q
            }
            r[lag] = xx > 0 && yy > 0 ? xy / sqrt(xx * yy) : 0
        }
        let best = r[lo...hi].max() ?? 0
        guard best > 0.3 else { return 0 }
        var lag = lo + 1
        while lag < hi {
            if r[lag] >= best * 0.9 && r[lag] >= r[lag - 1] && r[lag] >= r[lag + 1] { break }
            lag += 1
        }
        let y0 = r[lag - 1], y1 = r[lag], y2 = r[lag + 1]
        let d = y0 - 2 * y1 + y2
        let shift = d != 0 ? 0.5 * (y0 - y2) / d : 0
        return rate / (Double(lag) + shift)
    }
    /// The biggest jump between two samples, against the stretch's level: a click detector.
    static func jump(_ x: ArraySlice<Float>) -> Float {
        var m: Float = 0
        var prev = x.first ?? 0
        for v in x.dropFirst() { m = max(m, abs(v - prev)); prev = v }
        return m
    }
    /// Energy above `hz` against the whole, through a high pass of `poles` one-pole stages (one
    /// leaks the fundamental, so it can't tell a dark sound from a very dark one; use four there).
    static func brightness(_ x: ArraySlice<Float>, above hz: Double = 3000, poles: Int = 1) -> Float {
        let a = Float(1 - exp(-2 * Double.pi * hz / rate))
        var lp = [Float](repeating: 0, count: max(poles, 1))
        var hi: Float = 0, all: Float = 0
        for v in x {
            var y = v
            for k in 0..<poles { lp[k] += (y - lp[k]) * a; y -= lp[k] }
            hi += y * y; all += v * v
        }
        return all > 0 ? hi / all : 0
    }

    /// Source A only, VA saw, everything else neutral: the baseline.
    static let bare: [String: Double] = ["pt.fx.main.1.type": 0, "pt.mf1.on": 0, "pt.mf2.on": 0, "pt.a.sf.on": 0,
                                         "pt.env1.a": 0, "pt.env1.s": 100, "pt.env1.r": 30, "pt.env1.vel": 0, "pt.a.route": 0]

    static func run(_ check: (Bool, String) -> Void) {
        params(check)
        engines(check)
        isolation(check)
        filters(check)
        directFX(check)
        arp(check)
        stuckNotes(check)
        stateAndAutomation(check)
        presets(check)
        controls(check)
    }

    // MARK: Parameters

    static func params(_ check: (Bool, String) -> Void) {
        // The spectral transform matches the shared reference FFT, both ways.
        let N = PlatinumSourceData.specSize
        let fast = PlatinumFFT(size: N), ref = KitFFT(size: N)
        let ar = UnsafeMutablePointer<Float>.allocate(capacity: N), ai = UnsafeMutablePointer<Float>.allocate(capacity: N)
        let br = UnsafeMutablePointer<Float>.allocate(capacity: N), bi = UnsafeMutablePointer<Float>.allocate(capacity: N)
        defer { ar.deallocate(); ai.deallocate(); br.deallocate(); bi.deallocate() }
        var fftGap: Float = 0
        for inverse in [false, true] {
            for i in 0..<N { ar[i] = sinf(Float(i) * 0.37) + Float(i % 7) * 0.1; ai[i] = cosf(Float(i) * 0.11) * 0.5; br[i] = ar[i]; bi[i] = ai[i] }
            fast.transform(ar, ai, inverse: inverse); ref.transform(br, bi, inverse: inverse)
            for i in 0..<N { fftGap = max(fftGap, abs(ar[i] - br[i]), abs(ai[i] - bi[i])) }
        }
        check(fftGap < 1e-3, "R PLATINUM FFT: the spectral transform matches the reference (\(fftGap))")
        let ids = Platinum.params.map(\.spec.id.rawValue)
        check(Set(ids).count == ids.count, "R PLATINUM PARAMS: every id is unique (\(ids.count))")
        check(ids.allSatisfy { $0.hasPrefix("pt.") }, "R PLATINUM PARAMS: every id starts with pt.")
        check(Platinum.params.allSatisfy { $0.spec.clamped($0.spec.defaultValue) == $0.spec.defaultValue },
              "R PLATINUM PARAMS: defaults sit inside their ranges")
        check(Platinum.modDests.count == Platinum.Dest.count && Platinum.fxKnobs.count == Platinum.fxTypes.count
              && Platinum.fxDefaults.count == Platinum.fxTypes.count && Platinum.divisionBeats.count == Platinum.divisions.count,
              "R PLATINUM PARAMS: tables line up")
        check(!Platinum.allowed(source: 3, dest: Platinum.Dest.reverbMix) && Platinum.allowed(source: 13, dest: Platinum.Dest.reverbMix)
              && Platinum.allowed(source: 3, dest: Platinum.Dest.mf1Cutoff),
              "R PLATINUM PARAMS: per-voice sources never reach the FX racks; global ones do")
    }

    // MARK: Every engine renders on its own

    static func engines(_ check: (Bool, String) -> Void) {
        let a3 = [Note(key: 57, on: 0, off: 0.8, vel: 100)]
        // VA: a saw at A3 sounds at 220 Hz.
        let va = render(merge(bare, ["pt.a.va.wave": 4]), seconds: 1, notes: a3)
        check(sane(va.l) && abs(pitch(slice(va.l, 0.2, 0.7)) - 220) < 3, "R PLATINUM VA: A3 sine at 220 Hz (\(pitch(slice(va.l, 0.2, 0.7))))")
        // VA unison and sync change the sound.
        let uni = render(merge(bare, ["pt.a.va.uniOn": 1, "pt.a.va.uniVoices": 4, "pt.a.va.uniDetune": 40]), seconds: 1, notes: a3)
        let saw = render(bare, seconds: 1, notes: a3)
        check(rms(slice(uni.l, 0.2, 0.7)) > 0.01 && abs(rms(slice(uni.l, 0.2, 0.7)) - rms(slice(saw.l, 0.2, 0.7))) > 0.001,
              "R PLATINUM VA: unison voices sound")
        // Additive: a drawn saw at A3, and the partial count shapes it.
        let addSet = merge(bare, ["pt.a.va.on": 0, "pt.a.add.on": 1, "pt.a.add.shape": 3, "pt.a.add.partials": 1])
        let add1 = render(addSet, seconds: 1, notes: a3)
        check(sane(add1.l) && abs(pitch(slice(add1.l, 0.2, 0.7)) - 220) < 3, "R PLATINUM ADDITIVE: one partial plays A3 (\(pitch(slice(add1.l, 0.2, 0.7))))")
        let add64 = render(merge(addSet, ["pt.a.add.shape": 1, "pt.a.add.partials": 64]), seconds: 1, notes: a3)
        check(brightness(slice(add64.l, 0.2, 0.7)) > brightness(slice(add1.l, 0.2, 0.7)) * 4 + 0.01,
              "R PLATINUM ADDITIVE: 64 partials are brighter than one")
        // Additive from an analysed sound.
        let addA = render(merge(bare, ["pt.a.va.on": 0, "pt.a.add.on": 1, "pt.a.add.shape": 0]), files: ["a": ("gen:voice", "full")],
                          seconds: 1, notes: [Note(key: 48, on: 0, off: 0.8, vel: 100)])
        check(sane(addA.l) && rms(slice(addA.l, 0.2, 0.7)) > 0.005, "R PLATINUM ADDITIVE: an analysed voice resynthesises (\(rms(slice(addA.l, 0.2, 0.7))))")
        // Spectral (both modes).
        for mode in [0.0, 1.0] {
            let sp = render(merge(bare, ["pt.a.va.on": 0, "pt.a.spec.on": 1, "pt.a.spec.mode": mode, "pt.a.spec.fx1On": 0]),
                            files: ["a": ("gen:voice", "full")], seconds: 1, notes: a3)
            check(sane(sp.l) && rms(slice(sp.l, 0.2, 0.7)) > 0.002, "R PLATINUM SPECTRAL: mode \(Int(mode)) sounds (\(rms(slice(sp.l, 0.2, 0.7))))")
        }
        // Spectral without an analysed sound is silent (the element is unavailable).
        let spNone = render(merge(bare, ["pt.a.va.on": 0, "pt.a.spec.on": 1]), seconds: 0.5, notes: a3)
        check(rms(slice(spNone.l, 0, 0.5)) == 0, "R PLATINUM SPECTRAL: no sound without an analysed sample")
        // Sampler: the plucked string at its root (C3) and an octave up.
        let s1 = render(merge(bare, ["pt.a.va.on": 0, "pt.a.smp.on": 1]), files: ["a": ("gen:string", "sample")], seconds: 0.8,
                        notes: [Note(key: 48, on: 0, off: 0.7, vel: 100)])
        let s2 = render(merge(bare, ["pt.a.va.on": 0, "pt.a.smp.on": 1]), files: ["a": ("gen:string", "sample")], seconds: 0.8,
                        notes: [Note(key: 60, on: 0, off: 0.7, vel: 100)])
        let p1 = pitch(slice(s1.l, 0.05, 0.4)), p2 = pitch(slice(s2.l, 0.05, 0.4))
        check(sane(s1.l) && rms(slice(s1.l, 0.05, 0.4)) > 0.01 && abs(p2 / max(p1, 1) - 2) < 0.1,
              "R PLATINUM SAMPLER: root plays the sound, an octave up doubles it (\(p1) → \(p2))")
        // Sampler loop keeps sounding; without the loop the sound ends.
        let loopOn = render(merge(bare, ["pt.a.va.on": 0, "pt.a.smp.on": 1, "pt.a.smp.loopOn": 1, "pt.a.smp.loopMode": 1]),
                            files: ["a": ("gen:tape", "sample")], seconds: 6, notes: [Note(key: 48, on: 0, off: 5.8, vel: 100)])
        let loopOff = render(merge(bare, ["pt.a.va.on": 0, "pt.a.smp.on": 1]), files: ["a": ("gen:tape", "sample")], seconds: 6,
                             notes: [Note(key: 48, on: 0, off: 5.8, vel: 100)])
        check(rms(slice(loopOn.l, 5, 5.6)) > 0.5 * rms(slice(loopOn.l, 0.5, 1.1)) && rms(slice(loopOff.l, 5, 5.6)) < 1e-4,
              "R PLATINUM SAMPLER: the loop sustains past the sound's end; no loop ends it")
        // Granular
        let gr = render(merge(bare, ["pt.a.va.on": 0, "pt.a.gran.on": 1]), files: ["a": ("gen:choir", "sample")], seconds: 1, notes: a3)
        check(sane(gr.l) && rms(slice(gr.l, 0.2, 0.7)) > 0.003, "R PLATINUM GRANULAR: grains sound (\(rms(slice(gr.l, 0.2, 0.7))))")
        // Pitch: the correction moves the resynthesised pitch line.
        let pOff = render(merge(bare, ["pt.a.va.on": 0, "pt.a.add.on": 1, "pt.a.add.shape": 0, "pt.a.pitch.on": 0]),
                          files: ["a": ("gen:voice", "full")], seconds: 1, notes: [Note(key: 48, on: 0, off: 0.9, vel: 100)])
        let pOn = render(merge(bare, ["pt.a.va.on": 0, "pt.a.add.on": 1, "pt.a.add.shape": 0, "pt.a.pitch.on": 1, "pt.a.pitch.amount": 100, "pt.a.pitch.speed": 100]),
                         files: ["a": ("gen:voice", "full")], seconds: 1, notes: [Note(key: 48, on: 0, off: 0.9, vel: 100)])
        check(sane(pOn.l) && maxGap(pOff.l, pOn.l) > 1e-3, "R PLATINUM PITCH: following the analysed pitch line changes the sound")
        // Formant: synthesized vowels change the spectrum.
        let fA = render(merge(bare, ["pt.a.va.on": 0, "pt.a.add.on": 1, "pt.a.form.on": 1, "pt.a.form.select": 1, "pt.a.form.size": 100]),
                        seconds: 0.6, notes: a3)
        let fI = render(merge(bare, ["pt.a.va.on": 0, "pt.a.add.on": 1, "pt.a.form.on": 1, "pt.a.form.select": 3, "pt.a.form.size": 100]),
                        seconds: 0.6, notes: a3)
        check(abs(brightness(slice(fA.l, 0.1, 0.5)) - brightness(slice(fI.l, 0.1, 0.5))) > 0.02,
              "R PLATINUM FORMANT: vowel A and vowel I differ (\(brightness(slice(fA.l, 0.1, 0.5))) vs \(brightness(slice(fI.l, 0.1, 0.5))))")
        // Every FX type runs on a held note and stays finite.
        for t in 1..<Platinum.fxTypes.count {
            let fx = render(merge(bare, ["pt.fx.main.1.type": Double(t), "pt.fx.main.1.p1": 60, "pt.fx.main.1.p2": 60, "pt.fx.main.1.p3": 60]),
                            seconds: 1, notes: a3)
            check(sane(fx.l) && rms(slice(fx.l, 0.2, 0.7)) > 0.005 && maxGap(fx.l, saw.l) > 1e-3,
                  "R PLATINUM FX: \(Platinum.fxTypes[t]) changes the sound and stays finite")
        }
    }

    static func merge(_ a: [String: Double], _ b: [String: Double]) -> [String: Double] { a.merging(b) { $1 } }
    static func maxGap(_ a: [Float], _ b: [Float]) -> Float {
        var m: Float = 0
        for i in 0..<min(a.count, b.count) { m = max(m, abs(a[i] - b[i])) }
        return m
    }

    // MARK: Source isolation

    static func isolation(_ check: (Bool, String) -> Void) {
        let n = [Note(key: 57, on: 0, off: 0.5, vel: 100)]
        let a = merge(bare, ["pt.a.va.wave": 0])
        let b = merge(bare, ["pt.a.on": 0, "pt.b.on": 1, "pt.b.va.wave": 1, "pt.b.route": 0, "pt.b.sf.on": 0, "pt.b.tune": 7])
        let both = merge(a, ["pt.b.on": 1, "pt.b.va.wave": 1, "pt.b.route": 0, "pt.b.sf.on": 0, "pt.b.tune": 7])
        let ra = render(a, seconds: 0.6, notes: n), rb = render(b, seconds: 0.6, notes: n), rab = render(both, seconds: 0.6, notes: n)
        var worst: Float = 0
        for i in 0..<ra.l.count { worst = max(worst, abs(ra.l[i] + rb.l[i] - rab.l[i])) }
        check(rms(slice(ra.l, 0.1, 0.4)) > 0.01 && rms(slice(rb.l, 0.1, 0.4)) > 0.01 && worst < 1e-4,
              "R PLATINUM ISOLATION: A + B rendered together equals A and B alone (\(worst))")
        // A source that is off adds nothing, whatever its elements say.
        let off = render(merge(both, ["pt.b.on": 0]), seconds: 0.6, notes: n)
        check(maxGap(off.l, ra.l) < 1e-6, "R PLATINUM ISOLATION: a source switched off is silent")
        // An element switched off fades out and leaves the others alone.
        // (A sine under it, so a click would stand out against the wave's own smallest steps.)
        let sine = merge(bare, ["pt.a.va.wave": 4])
        let alone = render(sine, seconds: 0.6, notes: n)
        let two = render(merge(sine, ["pt.a.add.on": 1, "pt.a.add.shape": 0]), seconds: 0.6, notes: n, change: (0.3, ["pt.a.add.on": 0]))
        let stepAt = jump(slice(two.l, 0.29, 0.32)), stepBefore = jump(slice(two.l, 0.26, 0.29))
        check(maxGap(Array(two.l[Int(0.32 * rate)...]), Array(alone.l[Int(0.32 * rate)...])) < 1e-4 && stepAt < stepBefore * 1.5,
              "R PLATINUM ISOLATION: an element turned off fades out without a click (step \(stepAt) vs \(stepBefore))")
    }

    // MARK: Filters

    static func filters(_ check: (Bool, String) -> Void) {
        let n = [Note(key: 45, on: 0, off: 0.5, vel: 100)]
        // Source filters: LP 400 then HP 4000 in series leaves almost nothing; in parallel both bands pass.
        let base = merge(bare, ["pt.a.sf.on": 1, "pt.a.sf1.on": 1, "pt.a.sf1.type": 1, "pt.a.sf1.cutoff": 400, "pt.a.sf1.res": 0,
                                "pt.a.sf2.on": 1, "pt.a.sf2.type": 3, "pt.a.sf2.cutoff": 4000, "pt.a.sf2.res": 0, "pt.a.sf3.on": 0])
        let series = render(merge(base, ["pt.a.sf.routing": 0]), seconds: 0.6, notes: n)
        let parallel = render(merge(base, ["pt.a.sf.routing": 1]), seconds: 0.6, notes: n)
        let rs = rms(slice(series.l, 0.1, 0.4)), rp = rms(slice(parallel.l, 0.1, 0.4))
        check(rp > rs * 3, "R PLATINUM FILTERS: source filters in series narrow the sound; parallel passes both bands (\(rs) vs \(rp))")
        // Main filters: the same law.
        let mBase = merge(bare, ["pt.mf1.on": 1, "pt.mf1.type": 1, "pt.mf1.cutoff": 400, "pt.mf1.res": 0,
                                 "pt.mf2.on": 1, "pt.mf2.type": 3, "pt.mf2.cutoff": 4000, "pt.mf2.res": 0, "pt.a.route": 2])
        let mSeries = render(merge(mBase, ["pt.mf.routing": 1]), seconds: 0.6, notes: n)
        let mParallel = render(merge(mBase, ["pt.mf.routing": 0]), seconds: 0.6, notes: n)
        let ms = rms(slice(mSeries.l, 0.1, 0.4)), mp = rms(slice(mParallel.l, 0.1, 0.4))
        check(mp > ms * 3, "R PLATINUM FILTERS: main filters in series narrow the sound; parallel passes both (\(ms) vs \(mp))")
        // Route F2 skips F1 in parallel.
        let toF2 = render(merge(mBase, ["pt.mf.routing": 0, "pt.a.route": 1]), seconds: 0.6, notes: n)
        check(brightness(slice(toF2.l, 0.1, 0.4)) > brightness(slice(render(merge(mBase, ["pt.mf.routing": 0, "pt.a.route": 0]), seconds: 0.6, notes: n).l, 0.1, 0.4)) * 2,
              "R PLATINUM FILTERS: route F2 goes through the high pass only, F1 through the low pass only")
        // Every filter type runs finite.
        for t in 0..<Platinum.filterTypes.count {
            let x = render(merge(bare, ["pt.mf1.on": 1, "pt.mf1.type": Double(t), "pt.mf1.res": 90]), seconds: 0.4, notes: n)
            check(sane(x.l), "R PLATINUM FILTERS: \(Platinum.filterTypes[t]) at full resonance stays finite")
        }
    }

    // MARK: Direct to FX

    static func directFX(_ check: (Bool, String) -> Void) {
        let n = [Note(key: 45, on: 0, off: 0.5, vel: 100)]
        // A low pass at 150 Hz on the main filters darkens routed sources; a direct route skips it.
        let dark = merge(bare, ["pt.mf1.on": 1, "pt.mf1.type": 0, "pt.mf1.cutoff": 150, "pt.mf.routing": 1])
        let viaMain = render(merge(dark, ["pt.a.route": 0]), seconds: 0.6, notes: n)
        let direct = render(merge(dark, ["pt.a.route": 4]), seconds: 0.6, notes: n)
        let bm = brightness(slice(viaMain.l, 0.1, 0.4), above: 1000, poles: 4), bd = brightness(slice(direct.l, 0.1, 0.4), above: 1000, poles: 4)
        check(bd > bm * 10, "R PLATINUM DIRECT FX: a source sent to FX A skips the main filters (\(bm) vs \(bd))")
        // ... and only that rack's effect touches it.
        let rackA = merge(dark, ["pt.a.route": 4, "pt.fx.a.1.type": 4, "pt.fx.a.1.p1": 100, "pt.fx.a.1.p3": 100])
        let rackB = merge(dark, ["pt.a.route": 4, "pt.fx.b.1.type": 4, "pt.fx.b.1.p1": 100, "pt.fx.b.1.p3": 100])
        check(maxGap(render(rackA, seconds: 0.6, notes: n).l, direct.l) > 1e-3 && maxGap(render(rackB, seconds: 0.6, notes: n).l, direct.l) < 1e-6,
              "R PLATINUM DIRECT FX: FX A runs on the direct source; FX B does not")
        // The direct path still ends with the note (amp envelope applies).
        check(rms(slice(direct.l, 0.56, 0.6)) < 1e-4, "R PLATINUM DIRECT FX: the direct path releases with the note")
        // Per-voice modulation can't reach a rack; a macro can.
        let voiceRow = merge(rackA, ["pt.mx1.src": 3, "pt.mx1.dst": Double(Platinum.Dest.driveAmount), "pt.mx1.amt": 100, "pt.fx.a.1.p1": 0])
        let flat = merge(rackA, ["pt.fx.a.1.p1": 0])
        check(maxGap(render(voiceRow, seconds: 0.6, notes: n).l, render(flat, seconds: 0.6, notes: n).l) < 1e-6,
              "R PLATINUM MOD: an LFO 1 row aimed at the FX does nothing (per-voice sources stay in the voice)")
        let macroRow = merge(flat, ["pt.mx1.src": 13, "pt.mx1.dst": Double(Platinum.Dest.driveAmount), "pt.mx1.amt": 100, "pt.macro1": 100])
        check(maxGap(render(macroRow, seconds: 0.6, notes: n).l, render(flat, seconds: 0.6, notes: n).l) > 1e-3,
              "R PLATINUM MOD: a macro row drives the FX")
    }

    // MARK: Arpeggiator

    static func onsets(_ x: [Float], threshold: Float = 0.02) -> [Double] {
        var out: [Double] = []
        var gate = false
        var quiet = 0
        for (i, v) in x.enumerated() {
            if abs(v) > threshold {
                if !gate { out.append(Double(i) / rate); gate = true }
                quiet = 0
            } else {
                quiet += 1
                if quiet > 200 { gate = false }
            }
        }
        return out
    }

    static func arp(_ check: (Bool, String) -> Void) {
        // 1/16 at 120 BPM: a step every 0.125 s, gate 50 % (notes end at half the step).
        let set = merge(bare, ["pt.arp.on": 1, "pt.arp.div": 5, "pt.arp.gate": 50, "pt.arp.swing": 0, "pt.env1.r": 2,
                               "pt.a.va.wave": 4])
        let r = render(set, seconds: 1.2, notes: [Note(key: 60, on: 0, off: 1.0, vel: 100), Note(key: 64, on: 0, off: 1.0, vel: 100)],
                       playing: true)
        let o = onsets(r.l)
        let steps = zip(o, o.dropFirst()).map { $1 - $0 }
        check(o.count >= 7 && steps.allSatisfy { abs($0 - 0.125) < 0.004 }, "R PLATINUM ARP: 1/16 steps every 0.125 s at 120 BPM (\(o.prefix(4)))")
        check(rms(slice(r.l, 0.08, 0.12)) < 1e-3, "R PLATINUM ARP: the gate ends each note at half the step")
        check(rms(slice(r.l, 1.1, 1.2)) < 1e-4 && r.synth.sounding == 0, "R PLATINUM ARP: letting go of the keys stops the arp, nothing left sounding")
        // Synced to the song: the first step waits for the grid when the key comes between steps.
        let late = render(set, seconds: 0.6, notes: [Note(key: 60, on: 0.05, off: 0.5, vel: 100)], playing: true)
        let lo = onsets(late.l)
        check(lo.first.map { abs($0 - 0.125) < 0.004 || abs($0 - 0.05) < 0.004 } ?? false, "R PLATINUM ARP: steps sit on the song grid (\(lo.first ?? -1))")
        // Latch: notes keep stepping after the keys are let go; transport stop ends them.
        let latch = render(merge(set, ["pt.arp.latch": 1]), seconds: 1.6, notes: [Note(key: 60, on: 0, off: 0.2, vel: 100)], playing: true, stopAt: 1.0)
        check(rms(slice(latch.l, 0.5, 0.9)) > 0.01 && rms(slice(latch.l, 1.3, 1.6)) < 1e-4,
              "R PLATINUM ARP: latch holds after release; stopping the song lets go")
        // Free rate (SYNC off) runs while the song is stopped.
        let free = render(merge(set, ["pt.arp.sync": 0, "pt.arp.rate": 10]), seconds: 0.6, notes: [Note(key: 60, on: 0, off: 0.55, vel: 100)])
        let fo = onsets(free.l)
        check(fo.count >= 5 && zip(fo, fo.dropFirst()).allSatisfy { abs($1 - $0 - 0.1) < 0.004 }, "R PLATINUM ARP: free rate 10 Hz steps every 0.1 s")
        // Swing pushes the off-beat steps late.
        let sw = render(merge(set, ["pt.arp.swing": 50]), seconds: 0.6, notes: [Note(key: 60, on: 0, off: 0.55, vel: 100)], playing: true)
        let so = onsets(sw.l)
        check(so.count >= 3 && so[1] - so[0] > 0.14, "R PLATINUM ARP: swing delays the off-beat step (\(so.prefix(3)))")
    }

    // MARK: No stuck notes, no clicks

    static func stuckNotes(_ check: (Bool, String) -> Void) {
        let held = merge(bare, ["pt.env1.r": 50])
        // note off → silence after the release
        let r1 = render(held, seconds: 1, notes: [Note(key: 60, on: 0, off: 0.3, vel: 100)])
        check(rms(slice(r1.l, 0.6, 1)) < 1e-5 && r1.synth.sounding == 0, "R PLATINUM NOTES: note off ends the voice")
        // sustain pedal holds, pedal up releases
        let r2 = render(held, seconds: 1.4, notes: [Note(key: 60, on: 0, off: 0.2, vel: 100)], cc: [(0.1, 64, 127), (0.8, 64, 0)])
        check(rms(slice(r2.l, 0.4, 0.7)) > 0.01 && rms(slice(r2.l, 1.1, 1.4)) < 1e-5, "R PLATINUM NOTES: the pedal sustains, pedal up releases")
        // 64 fast notes with 4-voice unison: stealing stays clean and everything ends.
        var many: [Note] = []
        for k in 0..<64 { many.append(Note(key: 36 + k % 48, on: Double(k) * 0.01, off: Double(k) * 0.01 + 0.4, vel: 100)) }
        let r3 = render(merge(held, ["pt.unison": 4, "pt.voices": 16]), seconds: 1.8, notes: many)
        check(sane(r3.l) && rms(slice(r3.l, 1.5, 1.8)) < 1e-5 && r3.synth.sounding == 0, "R PLATINUM NOTES: voice stealing under load, nothing stuck")
        check(jump(slice(r3.l, 0, 1)) < 1.2, "R PLATINUM NOTES: stealing fades (largest step \(jump(slice(r3.l, 0, 1))))")
        // panic (CC 123) fades everything within 10 ms
        let r4 = render(merge(held, ["pt.env1.r": 2000, "pt.a.va.wave": 4]), seconds: 0.6, notes: [Note(key: 60, on: 0, off: 0.55, vel: 100)], cc: [(0.3, 123, 0)])
        let panicStep = jump(slice(r4.l, 0.29, 0.32)), sineStep = jump(slice(r4.l, 0.26, 0.29))
        check(rms(slice(r4.l, 0.312, 0.6)) < 1e-6 && panicStep <= sineStep * 1.05,
              "R PLATINUM NOTES: panic fades out in a few ms, no click (step \(panicStep) vs \(sineStep))")
        // a preset change while a note plays doesn't click
        let r5 = render(held, seconds: 0.6, notes: [Note(key: 60, on: 0, off: 0.55, vel: 100)],
                        change: (0.3, ["pt.a.va.wave": 3, "pt.a.vol": -12, "pt.master": -12]))
        check(sane(r5.l) && jump(slice(r5.l, 0.28, 0.33)) < 0.3, "R PLATINUM NOTES: changing many values mid-note stays smooth (\(jump(slice(r5.l, 0.28, 0.33))))")
        // mono legato: three keys, one voice group, back to the held key on release
        let r6 = render(merge(held, ["pt.mono": 1, "pt.a.va.wave": 4]), seconds: 1.2,
                        notes: [Note(key: 57, on: 0, off: 1.0, vel: 100), Note(key: 69, on: 0.3, off: 0.6, vel: 100)])
        check(abs(pitch(slice(r6.l, 0.35, 0.55)) - 440) < 5 && abs(pitch(slice(r6.l, 0.7, 0.95)) - 220) < 5 && rms(slice(r6.l, 1.1, 1.2)) < 1e-5,
              "R PLATINUM NOTES: mono legato moves to the new key and back to the held one")
    }

    // MARK: Saved state, automation

    static func stateAndAutomation(_ check: (Bool, String) -> Void) {
        // A state saved and read back plays the same, sample for sample.
        var state = KitState()
        for (i, p) in Platinum.params.enumerated() { state.values[p.spec.id.rawValue] = values(PlatinumPresets.all[0].values)[i] }
        state.extras.strings["file.a"] = "gen:glass"
        guard let data = state.encoded(), let back = KitState.decoded(data) else { check(false, "R PLATINUM STATE: encodes"); return }
        let restored = Platinum.ix.values(from: back.values)
        check(restored == values(PlatinumPresets.all[0].values) && back.extras.strings["file.a"] == "gen:glass",
              "R PLATINUM STATE: every value and the source file survive save and reopen")
        // An unknown (future) id is ignored; a missing one comes back at its default.
        var partial = back.values
        partial["pt.a.vol"] = nil
        partial["pt.future.knob"] = 3
        let v2 = Platinum.ix.values(from: partial)
        check(v2[Platinum.src[0].vol] == Platinum.params[Platinum.src[0].vol].spec.defaultValue, "R PLATINUM STATE: missing values load at their default")
        // Automation: the same change through the host's automated value moves the sound.
        let mailbox = KitMailbox(values: Platinum.ix.defaults)
        let host = KitSynthHost(index: Platinum.ix, dsp: PlatinumSynth(), mailbox: mailbox)
        let clock = HostClockBox()
        host.prepare(sampleRate: rate, maximumFrames: block, clock: clock)
        let l = UnsafeMutablePointer<Float>.allocate(capacity: block), r = UnsafeMutablePointer<Float>.allocate(capacity: block)
        let ev = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 1)
        defer { l.deallocate(); r.deallocate(); ev.deallocate() }
        mailbox.audition(0x90, 57, 100)
        func energy(_ blocks: Int) -> Float {
            var e: Float = 0
            for _ in 0..<blocks {
                host.render(StereoBlock(left: l, right: r, frames: block), midi: ev, midiCount: 0)
                for i in 0..<block { e += l[i] * l[i] }
            }
            return e
        }
        let before = energy(20)
        var mask = [Bool](repeating: false, count: Platinum.ix.count)
        mask[Platinum.master] = true
        mailbox.setAutomated(mask)
        host.setAutomatedValue("pt.master", -40)
        _ = energy(4)
        let after = energy(20)
        check(before > 0.01 && after < before * 0.05, "R PLATINUM AUTOMATION: an automated MASTER moves the level (\(before) → \(after))")
    }

    // MARK: Presets

    static func presets(_ check: (Bool, String) -> Void) {
        check(PlatinumPresets.all.count >= 16 && Set(PlatinumPresets.all.map(\.name)).count == PlatinumPresets.all.count,
              "R PLATINUM PRESETS: \(PlatinumPresets.all.count) presets, names unique")
        for p in PlatinumPresets.all {
            let unknown = p.values.keys.filter { Platinum.ix.lookup($0) == nil }
            let r = render(p.values, files: p.files, seconds: 1.2, notes: [Note(key: 48, on: 0, off: 0.7, vel: 100), Note(key: 55, on: 0, off: 0.7, vel: 100)])
            let loud = rms(slice(r.l, 0.05, 0.7))
            check(unknown.isEmpty && sane(r.l) && loud > 0.003 && loud < 1.5,
                  "R PLATINUM PRESETS: \(p.name) plays (\(loud))\(unknown.isEmpty ? "" : " unknown \(unknown)")")
            check(PlatinumPreset.categories.contains(p.category) && PlatinumPreset.subcategories.contains(p.subcategory)
                  && PlatinumPreset.characters.contains(p.character) && (1...5).contains(p.rating),
                  "R PLATINUM PRESETS: \(p.name) is filed in the browser's columns")
        }
    }

    // MARK: CPU

    /// Percent of one core for a preset playing `notes` held keys (48 kHz, 256-frame blocks).
    static func cpu(_ set: [String: Double], files: [String: (file: String, mode: String)], keys: [Int], seconds: Double = 3) -> Double {
        let notes = keys.map { Note(key: $0, on: 0, off: seconds - 0.2, vel: 100) }
        // Only the audio thread's share: MIDI and render calls (loading and analysis run off it).
        // Best of three runs: this box's timings swing with whatever else it is doing.
        var best = Double.infinity
        for _ in 0..<3 { best = min(best, render(set, files: files, seconds: seconds, notes: notes).busy / seconds * 100) }
        return best
    }

    static func cpuReport() -> [(String, Double)] {
        // The kit instruments' rule: an 8-note chord held (a preset's own voice limit still applies).
        let chord = [48, 52, 55, 59, 60, 64, 67, 71]
        var out: [(String, Double)] = []
        // One untimed warm-up first: the first seconds of a run read high on this box (clock ramp,
        // first touches of memory), which would make whichever preset happens to come first look heavy.
        for p in PlatinumPresets.all.prefix(4) { _ = render(p.values, files: p.files, seconds: 1, notes: chord.map { Note(key: $0, on: 0, off: 0.9, vel: 100) }) }
        out.append(("init saw, 8 notes", cpu([:], files: [:], keys: chord)))
        for p in PlatinumPresets.all { out.append(("\(p.name), 8 notes", cpu(p.values, files: p.files, keys: chord))) }
        // Worst case: every element of all four sources on, unison 4, 16 keys (the 32-voice pool),
        // all five racks full of plates and delays.
        var worst: [String: Double] = ["pt.unison": 4, "pt.voices": 16]
        for s in Platinum.sources {
            for e in ["add", "spec", "pitch", "form", "gran", "smp", "va"] { worst["pt.\(s).\(e).on"] = 1 }
            worst["pt.\(s).on"] = 1; worst["pt.\(s).add.partials"] = 600; worst["pt.\(s).va.uniOn"] = 1; worst["pt.\(s).va.uniVoices"] = 4
            worst["pt.\(s).spec.fx2On"] = 1; worst["pt.\(s).spec.fx2Type"] = 3
        }
        for r in Platinum.rackIDs { for k in 1...4 { worst["pt.fx.\(r).\(k).type"] = Double(k % 2 == 0 ? 3 : 2) } }
        let files: [String: (file: String, mode: String)] = ["a": ("gen:voice", "full"), "b": ("gen:choir", "full"), "c": ("gen:glass", "full"), "d": ("gen:string", "full")]
        out.append(("worst case, 16 notes", cpu(worst, files: files, keys: Array(40..<56))))
        return out
    }
}

// MARK: - Every control is heard

extension PlatinumSelfTest {
    /// Controls a note and a held chord can't reveal, and why.
    static let inaudible: [String: String] = [
        "pt.bend": "heard only with a pitch bend (R PLATINUM BEND below)"
    ]

    /// What a control needs around it to be heard: its source on with its element and the
    /// element's own switch, a sound loaded, a matrix row for a modulator, a type in an FX slot.
    static func context(_ id: String) -> [String: Double] {
        var c = bare
        c["pt.a.route"] = 3          // FX Main: past the main filters, which would hide brightness
        let part = id.split(separator: ".").map(String.init)
        guard part.count >= 2 else { return c }
        if let s = Platinum.sources.firstIndex(of: part[1]) {
            let p = "pt.\(part[1])"
            for o in Platinum.sources where o != part[1] { c["pt.\(o).on"] = 0 }
            c["\(p).on"] = 1; c["\(p).route"] = 3; c["\(p).sf.on"] = 0
            guard part.count >= 4 else { return c }
            let element = part[2], knob = part[3]
            if Platinum.elementKeys.contains(element) {
                if element != "va" { c["\(p).va.on"] = 0 }
                c["\(p).\(element).on"] = 1
                // Pitch and formant shape the resynthesised partials.
                if element == "pitch" || element == "form" { c["\(p).add.on"] = 1; c["\(p).add.shape"] = 0 }
                if element == "form" { c["\(p).form.size"] = 100 }
                let switches: [String: [String]] = [
                    "add.pitchOn": ["pitchMode", "pAmount", "pPartial", "pTuned"],
                    "add.panOn": ["panMode", "panAmount", "ramp", "rate", "cycles"],
                    "spec.fx2On": ["fx2Mix", "fx2Len", "fx2Var", "fx2Gate"],
                    "smp.loopOn": ["loopMode", "loopStart", "loopEnd", "xfade"],
                    "va.uniOn": ["uniMode", "uniVoices", "uniDetune", "uniSpread"]
                ]
                for (sw, knobs) in switches where sw.hasPrefix(element + ".") && knobs.contains(knob) { c["\(p).\(sw)"] = 1 }
                if element == "spec" && knob.hasPrefix("fx2") { c["\(p).spec.fx2Type"] = 1 }
                if element == "va" && knob.hasPrefix("uni") { c["\(p).va.uniVoices"] = knob == "uniVoices" ? 2 : 4 }
                // Knobs that act only with another set: a short loop region, a fixed keymap, a
                // stereo VA output (unison), a shaping amount away from neutral.
                if element == "smp" && (knob.hasPrefix("loop") || knob == "xfade") {
                    c["\(p).smp.loopOn"] = 1; c["\(p).smp.loopMode"] = 1; c["\(p).smp.loopStart"] = 5; c["\(p).smp.loopEnd"] = 15
                    c["pt.env1.r"] = 800      // SUSTAIN and CONTINUOUS differ after the key lets go
                }
                if element == "smp" && knob == "keyOn" { c["\(p).smp.keyMode"] = 1 }
                if element == "va" && knob.hasPrefix("out") || element == "va" && knob == "width" { c["\(p).va.uniOn"] = 1; c["\(p).va.uniVoices"] = 4 }
                if element == "add" && knob == "ampOn" { c["\(p).add.fund"] = 100; c["\(p).add.oct"] = 60 }
                if element == "add" && knob == "pTuned" { c["\(p).add.pitchOn"] = 1; c["\(p).add.pPartial"] = 1 }
                if element == "pitch" && knob == "mode" { c["\(p).pitch.mask"] = 516 }     // D and A only: not the keys played
                if element == "gran" && knob == "stretch" { c["\(p).gran.timeMode"] = 1 }
                if element == "gran" && knob == "shapeOn" { c["\(p).gran.shape"] = 90 }
                _ = s
            } else if element.hasPrefix("sf") {
                c["\(p).sf.on"] = 1
                c["\(p).sf1.on"] = element == "sf1" ? 1 : 0; c["\(p).sf2.on"] = element == "sf2" ? 1 : 0; c["\(p).sf3.on"] = element == "sf3" ? 1 : 0
                if element == "sf" { c["\(p).sf1.on"] = 1 }
            }
            return c
        }
        func row(_ src: Int, _ dst: Int, _ amt: Double = 80) {
            c["pt.mx16.src"] = Double(src); c["pt.mx16.dst"] = Double(dst); c["pt.mx16.amt"] = amt
            c["pt.a.route"] = 0; c["pt.mf1.on"] = 1; c["pt.mf1.cutoff"] = 900
        }
        switch part[1] {
        case "mf1": c["pt.a.route"] = 0; c["pt.mf1.on"] = 1; c["pt.mf1.cutoff"] = 900
        case "mf2": c["pt.a.route"] = 1; c["pt.mf2.on"] = 1; c["pt.mf2.cutoff"] = 900
        case "mf": c["pt.a.route"] = 2; c["pt.mf1.on"] = 1; c["pt.mf2.on"] = 1
        case "env1": c["pt.env1.s"] = 40
        case "env2": row(1, Platinum.Dest.mf1Cutoff)
        case "env3": row(2, Platinum.Dest.mf1Cutoff)
        case "lfo1", "lfo2", "glfo":
            row(["lfo1": 3, "lfo2": 4, "glfo": 10][part[1]]!, Platinum.Dest.mf1Cutoff); c["pt.\(part[1]).rate"] = 6
            if part.count > 2 && part[2] == "div" { c["pt.\(part[1]).sync"] = 1 }
        case "mseg":
            row(5, Platinum.Dest.mf1Cutoff); c["pt.mseg.time"] = 0.3; c["pt.mseg.points"] = 8
            // Eight points spread over the time, so each point's time and level shape the curve.
            for k in 1...8 { c["pt.mseg.t\(k)"] = Double(k - 1) * 100 / 7; c["pt.mseg.v\(k)"] = k % 2 == 0 ? 90 : 10 }
        case "seq": row(6, Platinum.Dest.mf1Cutoff); c["pt.seq.div"] = 7; c["pt.env1.r"] = 1500
        case "morph":
            c["pt.morph.on"] = 1; c["pt.b.on"] = 1; c["pt.b.va.wave"] = 4; c["pt.c.on"] = 1; c["pt.c.va.wave"] = 1
            c["pt.d.on"] = 1; c["pt.d.va.wave"] = 3
            for s in ["b", "c", "d"] { c["pt.\(s).route"] = 3 }
        case "arp":
            c["pt.arp.on"] = 1; c["pt.arp.div"] = 7; c["pt.arp.latch"] = 1; c["pt.env1.vel"] = 100   // step levels are velocities
            if part.count > 2 && part[2] == "rate" { c["pt.arp.sync"] = 0 }
        case "unison", "detune", "spread", "wide": c["pt.unison"] = 3
        case "glide": c["pt.mono"] = 1
        default:
            if part[1].hasPrefix("mx"), let k = Int(part[1].dropFirst(2)) {
                c["pt.mx\(k).src"] = 3; c["pt.mx\(k).dst"] = Double(Platinum.Dest.pitch); c["pt.lfo1.rate"] = 6
            } else if part[1].hasPrefix("macro") || part[1].hasPrefix("xy") {
                c = merge(PlatinumPresets.base(), c)
                c["pt.a.route"] = 0; c["pt.mf1.on"] = 1; c["pt.mf1.cutoff"] = 900
                // Every macro and pad target in play: additive, grains, and a morph between sources.
                c["pt.a.add.on"] = 1; c["pt.a.gran.on"] = 1; c["pt.morph.on"] = 1
                c["pt.b.on"] = 1; c["pt.b.va.wave"] = 4; c["pt.b.route"] = 0
                c["pt.fx.main.2.p3"] = 40; c["pt.fx.main.3.p3"] = 40
            } else if part[1] == "fx", part.count >= 4 {
                let rack = part[2], slot = part[3]
                if let r = Platinum.rackIDs.firstIndex(of: rack), r > 0 { c["pt.a.route"] = Double(3 + r) }
                c["pt.fx.\(rack).\(slot).type"] = 4      // drive: all three knobs act
                c["pt.fx.\(rack).\(slot).p3"] = 60
            }
        }
        return c
    }

    /// R PLATINUM CONTROLS: every automatable control, set in its context, changes the sound.
    static func controls(_ check: (Bool, String) -> Void) {
        let files: [String: (file: String, mode: String)] = ["a": ("gen:voice", "full"), "b": ("gen:voice", "full"),
                                                               "c": ("gen:voice", "full"), "d": ("gen:voice", "full")]
        let notes = [Note(key: 48, on: 0, off: 0.45, vel: 90), Note(key: 55, on: 0.05, off: 0.5, vel: 90)]
        func play(_ set: [String: Double], long: Bool) -> [Float] {
            let r = render(set, files: files, seconds: long ? 1.3 : 0.8, notes: notes, playing: true)
            return zip(r.l, r.r).flatMap { [$0, $1] }
        }
        func differs(_ a: [Float], _ b: [Float]) -> Bool {
            var s = 0.0
            for i in 0..<min(a.count, b.count) { let d = Double(a[i] - b[i]); s += d * d }
            return 10 * log10(max(s / Double(max(1, a.count)), 1e-30)) > -80
        }
        var plains: [String: [Float]] = [:]
        var silent: [String] = [], tested = 0
        for p in Platinum.params where p.automatable {
            let id = p.spec.id.rawValue
            guard inaudible[id] == nil else { continue }
            tested += 1
            let c = context(id)
            let long = id.hasPrefix("pt.seq") || id.hasPrefix("pt.arp")
            let key = c.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ",")
            let plain = plains[key] ?? play(c, long: long)
            plains[key] = plain
            let now = c[id] ?? p.spec.defaultValue, lo = p.spec.minimum, hi = p.spec.maximum
            var tries = p.spec.stepNames.count > 1 ? (0..<p.spec.stepNames.count).map { lo + Double($0) } : [hi, lo, (lo + hi) / 2]
            tries.sort { abs($0 - now) > abs($1 - now) }
            let heard = tries.filter { abs($0 - now) > 1e-9 }.prefix(2).contains { v in differs(play(merge(c, [id: v]), long: long), plain) }
            if !heard { silent.append(id) }
        }
        // BEND RANGE: a full bend up raises A3 by the range.
        func bent(_ range: Double) -> Double {
            let r = render(merge(bare, ["pt.a.va.wave": 4, "pt.bend": range]), seconds: 0.8, notes: [Note(key: 57, on: 0, off: 0.75, vel: 100)],
                           raw: [(0.05, 0xE0, 127, 127)])
            return pitch(slice(r.l, 0.3, 0.7))
        }
        let b2 = bent(2), b12 = bent(12)
        check(abs(b2 - 220 * pow(2, 2.0 / 12)) < 4 && abs(b12 - 440) < 6, "R PLATINUM BEND: a full bend raises by the range (\(b2), \(b12) Hz)")
        check(silent.isEmpty, "R PLATINUM CONTROLS: every automatable control changes the sound (\(tested) tested; silent: \(silent.joined(separator: ", ")))")
    }
}
