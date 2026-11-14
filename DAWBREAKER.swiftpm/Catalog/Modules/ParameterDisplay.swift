// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - What a knob really does, in real units
//
// Many face knobs store a 0 … 10 dial position (as printed on the hardware) and the module turns
// that into a real quantity: dB, Hz, octaves, seconds. A value tag that shows "5.00" for those
// tells you nothing. This table holds, for each such parameter, the module's own formula, so the
// tag (and the host's readout) shows what the audio actually gets: "+0.0 dB", "1.41 Hz", "3.5 s".
//
// Formatting only. Every formula here is copied from the module's update() and must change with
// it; the DSP never reads this file. Parameters that are true dial amounts (amp tone stacks,
// blends, "how much") keep their 0 … 10 dial reading. tools/dsp_test prints every readout at
// minimum, default and maximum so the two can be checked side by side.
//
// A few readouts depend on another control (a SYNC key turns a rate into a note value; a ROOM
// picks the decay multiplier). `context(of:)` names that control; the face passes its value.

enum ParameterDisplay {
    typealias Law = (_ spec: ParameterSpec, _ value: Double, _ context: Double?) -> String

    /// The control this parameter's readout depends on, if any.
    static func context(of id: ParameterID) -> ParameterID? { contexts[id] }

    /// The readout for `value`, or nil to use the unit's standard formatting.
    static func text(_ spec: ParameterSpec, _ value: Double, context: Double?) -> String? {
        laws[spec.id].map { $0(spec, value, context) }
    }

    /// Outputs whose module mutes at the bottom of the knob (`<= -59.5 ? 0 : dbToLin`).
    static let mutesAtMinimum: Set<ParameterID> = [
        "dd.output", "fl.output", "fm.output", "mc.output", "sp.output", "sl.output", "te.output",
        "fm2.output", "fr.output", "lf.output", "di.levell", "di.levelr", "di.output",
    ]

    // MARK: Number formats

    static func hz(_ f: Double) -> String {
        if f >= 10_000 { return String(format: "%.1f kHz", f / 1000) }
        if f >= 1000 { return String(format: "%.2f kHz", f / 1000) }
        if f >= 100 { return String(format: "%.0f Hz", f) }
        if f >= 10 { return String(format: "%.1f Hz", f) }
        return String(format: "%.2f Hz", f)
    }
    static func ms(_ m: Double) -> String {
        if m >= 1000 { return seconds(m / 1000) }
        if m <= 0 { return "0 ms" }
        if m < 1 { return String(format: "%.0f µs", m * 1000) }
        if m < 10 { return String(format: "%.2f ms", m) }
        return String(format: "%.1f ms", m)
    }
    static func seconds(_ s: Double) -> String {
        if s < 1 { return String(format: "%.0f ms", s * 1000) }
        if s < 10 { return String(format: "%.2f s", s) }
        return String(format: "%.1f s", s)
    }
    static func db(_ d: Double) -> String {
        if !d.isFinite || d <= -120 { return "-inf dB" }
        return String(format: "%+.1f dB", abs(d) < 0.05 ? 0 : d)
    }
    /// A linear gain as dB.
    static func gain(_ g: Double) -> String { db(g <= 1e-6 ? -.infinity : 20 * log10(g)) }
    static func ratio(_ r: Double) -> String { String(format: r < 10 ? "%.1f:1" : "%.0f:1", r) }
    static func q(_ q: Double) -> String { String(format: "Q %.1f", q) }
    static func octaves(_ o: Double, signed: Bool = false) -> String { String(format: signed ? "%+.1f oct" : "%.1f oct", abs(o) < 0.05 ? 0 : o) }
    static func degrees(_ d: Double) -> String { String(format: "%.0f°", d) }
    static func dial(_ v: Double) -> String { String(format: "%.1f", v) }
    static func percent(_ p: Double) -> String { String(format: "%.0f %%", p) }

    /// The dial's 0 … 1 position (the modules' `tenths`).
    @inline(__always) static func t(_ v: Double) -> Double { min(1, max(0, v / 10)) }

    /// A SYNC'd LFO: the note value the module picks for this knob position (FXSync.hz).
    static func syncName(_ spec: ParameterSpec, _ v: Double) -> String {
        let i = min(FXSync.names.count - 1, max(0, Int(spec.normalized(v) * Double(FXSync.names.count))))
        return FXSync.names[i]
    }
    /// A free-running rate that SYNC can turn into a note value.
    static func rate(_ hzOf: @escaping (Double) -> Double) -> Law {
        { spec, v, sync in (sync ?? 0) >= 0.5 ? syncName(spec, v) : hz(hzOf(v)) }
    }
    /// Plain Hz for a rate stored in Hz, or the note value with SYNC on.
    static let rateHz: Law = rate { $0 }

    // MARK: Which readouts depend on another control

    static let contexts: [ParameterID: ParameterID] = [
        "am.rate": "am.sync", "ap.rate": "ap.sync", "ch.rate": "ch.sync", "fl.rate": "fl.sync",
        "fm.modrate": "fm.sync", "mc.rate": "mc.sync", "ot.rate": "ot.sync", "tr.rate": "tr.sync",
        "lf.rate": "lf.sync", "fp.rate": "fp.sync", "dd.timel": "dd.sync", "dd.timer": "dd.sync",
        "iv.rise": "iv.sync",
        "cr.decay": "cr.room", "rr.decay": "rr.room", "st.decay": "st.space",
        "fr.env": "fr.polarity", "c1.input": "c1.level",
    ]

    // MARK: The laws (formula source in the comment)

    static let laws: [ParameterID: Law] = {
        var l = [ParameterID: Law]()

        // SENDS. Stored as gain 0 … 1; read in dB like every send control (SendLevel).
        l[SendLevel.parameterID] = { _, v, _ in SendLevel.text(v) }

        // AMPS. Tube-amp tone stacks, gain and master are interactive: they stay 0 … 10 dials.
        l["jazz.bass"] = { _, v, _ in db(t(v) * 30 - 15) }                 // FXAmps: lowShelf 120 Hz
        l["jazz.middle"] = { _, v, _ in db(t(v) * 24 - 12) }               // peak 700 Hz
        l["jazz.treble"] = { _, v, _ in db(t(v) * 30 - 15) }               // highShelf 3.2 kHz
        l["jazz.rate"] = { _, v, _ in hz(0.1 * pow(80, t(v))) }            // 0.1 … 8 Hz
        l["jazz.depth"] = { _, v, _ in ms(t(v) * 3.2) }                    // chorus depth
        l["jazz.volume"] = { _, v, _ in db(t(v) * 30 - 18) }               // volume = dbToLin(v·30 − 18)
        l["svt.bass"] = { _, v, _ in db(t(v) * 30 - 15) }                  // lowShelf 40 Hz
        l["svt.treble"] = { _, v, _ in db(t(v) * 30 - 15) }                // highShelf 5 kHz
        l["pre.drive"] = { _, v, _ in gain(0.4 + t(v) * 3.6) }             // tube stage drive
        l["cab.distance"] = { _, v, _ in String(format: "%.1f m", v) }

        // CHANNEL STRIP
        l["cs.ratio"] = { _, v, _ in ratio(v) }
        l["eqc.ratio"] = { _, v, _ in ratio(v) }
        l["eqc.release"] = { _, v, _ in seconds(v) }                       // relK from seconds
        l["peq.lowboost"] = { _, v, _ in db(t(v) * 13.5) }
        l["peq.lowatten"] = { _, v, _ in db(-t(v) * 17.5) }
        l["peq.highboost"] = { _, v, _ in db(t(v) * 16) }
        l["peq.highatten"] = { _, v, _ in db(-t(v) * 16) }
        l["peq.bandwidth"] = { _, v, _ in q(2.2 / max(1, v)) }             // q: 2.2 / bw
        l["si.locontour"] = { _, v, _ in db(t(v) * 12) }
        l["si.tune"] = { _, v, _ in hz(1200 * pow(5, t(v))) }

        // SATURATION / DISTORTION
        l["dd.drive"] = { _, v, _ in db(t(v) * 36) }
        l["dd.clip"] = { _, v, _ in db(-24 + t(v) * 24) }                  // clip ceiling
        l["dd.bits"] = { _, v, _ in String(format: "%.1f bit", v) }
        l["tc.saturation"] = { _, v, _ in gain(0.6 + t(v) * 3.4) }
        l["tc.wow"] = { _, v, _ in "±" + ms(TapeWobble.deck(v) * 9) }
        l["tc.flutter"] = { _, v, _ in "±" + ms(TapeWobble.deck(v) * 0.8) }
        l["phono.wobble"] = { _, v, _ in "±" + ms(t(v) * 2.2) }
        l["crush.bits"] = { _, v, _ in String(format: "%.1f bit", v) }
        l["crush.drive"] = { _, v, _ in gain(1 + t(v) * t(v) * 15) }
        l["crush.tone"] = { _, v, _ in hz(800 * pow(25, t(v))) }           // low-pass
        l["dist.drive"] = { _, v, _ in db(20 * (t(v) * 3.35 * 0.98 + 0.05)) }
        l["dist.tone"] = { _, v, _ in hz(475 * pow(67, t(v))) }            // passive low-pass
        l["dist.bias"] = { _, v, _ in String(format: "%+.2f", v) }
        l["lofi.bits"] = { _, v, _ in String(format: "%.1f bit", v) }
        l["lofi.tone"] = { _, v, _ in hz(2500 * pow(7, t(v))) }
        l["lofi.drive"] = { _, v, _ in gain(1 + t(v) * 5) }
        l["lofi.wow"] = { _, v, _ in "±" + ms(TapeWobble.dial(v) * 12) }
        l["lofi.flutter"] = { _, v, _ in "±" + ms(TapeWobble.dial(v) * 1) }
        l["os.drive"] = { _, v, _ in gain(1 + (51_000 + t(v) * t(v) * 500_000) / 4_700) }
        l["os.level"] = { _, v, _ in db(-30 + t(v) * 30 + 20 * log10(1.8)) }
        l["satx.low"] = { _, v, _ in gain(1 + t(v) * t(v) * 15) }
        l["satx.mid"] = { _, v, _ in gain(1 + t(v) * t(v) * 15) }
        l["satx.high"] = { _, v, _ in gain(1 + t(v) * t(v) * 15) }

        // MODULATION
        l["am.rate"] = rate { 0.05 * pow(200, t($0)) }
        l["ap.rate"] = rateHz
        l["ap.phase"] = { _, v, _ in degrees(v) }
        l["ap.offset"] = { _, v, _ in PanReadout.text(v) }
        l["ch.rate"] = rateHz
        l["c1.input"] = { _, v, hi in db(-12 + t(v) * 24 + ((hi ?? 0) >= 0.5 ? 10 : 0)) }
        l["c1.vibrate"] = { _, v, _ in hz(0.5 * pow(16, t(v))) }
        l["c1.vibdepth"] = { _, v, _ in ms(t(v) * 2.5) }
        l["ens.rate"] = { _, v, _ in String(format: "×%.2f", 0.4 + t(v) * 1.2) }
        l["ens.drive"] = { _, v, _ in gain(1 + t(v) * 4) }
        l["ens.presence"] = { _, v, _ in db(t(v) * 12 - 6) }               // highShelf 3.5 kHz
        l["fl.rate"] = rateHz
        l["fm.modrate"] = rateHz
        l["fm.feedback"] = { _, v, _ in String(format: "%+.2f", v) }
        l["mc.rate"] = rateHz
        l["mc.detune"] = { _, v, _ in percent(v) }                         // LFO rate spread, detune / 100
        l["mc.voices"] = { _, v, _ in String(format: "%.0f", max(1, min(16, v.rounded()))) }
        l["ot.rate"] = rate { max(0.05, $0) }
        l["ot.bias"] = { _, v, _ in String(format: "%+.2f", v) }
        l["p90.speed"] = { _, v, _ in hz(0.08 * pow(100, t(v))) }
        l["p90.output"] = { _, v, _ in gain(t(v) * 2) }
        l["p10.speed"] = { _, v, _ in hz(0.05 * pow(160, t(v))) }
        l["p10.stages"] = { _, v, _ in String(format: "%d", max(2, min(10, Int((v / 2).rounded()) * 2))) }
        l["p10.output"] = { _, v, _ in gain(t(v) * 2) }
        l["rot.slow"] = { _, v, _ in hz(0.3 + t(v) * 1.2) }
        l["rot.fast"] = { _, v, _ in hz(4.5 + t(v) * 3) }
        l["rot.accel"] = { _, v, _ in seconds(0.3 + (1 - t(v)) * 2.7) }
        l["rot.balance"] = { _, v, _ in String(format: "%+.2f", v) }
        l["tr.rate"] = rateHz
        l["tr.phase"] = { _, v, _ in degrees(v) }

        // DELAY
        l["dd.feedback"] = { _, v, _ in percent(t(v) * 98) }
        l["dd.timel"] = { spec, v, sync in (sync ?? 0) >= 0.5 ? delaySync(v) : ms(v) }
        l["dd.timer"] = { spec, v, sync in (sync ?? 0) >= 0.5 ? delaySync(v) : ms(v) }
        l["te.record"] = { _, v, _ in gain(0.4 + t(v) * 2.6) }             // record head drive
        l["te.wow"] = { _, v, _ in String(format: "±%.2f %%", t(v) * 0.6) }      // tape speed: 1 + w·0.006·sin
        l["te.flutter"] = { _, v, _ in String(format: "±%.2f %%", t(v) * 0.15) } // 1 + f·0.0015·sin
        l["te.tone"] = { _, v, _ in hz(1500 * pow(8, t(v))) }              // 1.5 … 12 kHz low-pass

        // FILTERS
        l["aw.sens"] = { _, v, _ in gain(2 * pow(30, t(v))) }
        l["aw.range"] = { _, v, _ in octaves(1 + t(v) * 4) }
        l["aw.q"] = { _, v, _ in q(1 + t(v) * 9) }
        l["aw.decay"] = { _, v, _ in seconds(0.05 + t(v) * 0.75) }
        l["ef.sens"] = { _, v, _ in gain(2 * pow(30, t(v))) }
        l["ef.res"] = { _, v, _ in q(0.6 + t(v) * 11) }
        l["ef.depth"] = { _, v, _ in octaves(t(v) * 5) }
        l["fc.res"] = { _, v, _ in q(0.55 + t(v) * 14) }
        l["fc.drive"] = { _, v, _ in gain(1 + t(v) * 5) }
        l["fc.env"] = { _, v, _ in octaves(v / 10 * 5, signed: true) }
        l["ff.vowela"] = { _, v, _ in vowel(t(v) * 4) }
        l["ff.vowelb"] = { _, v, _ in vowel(t(v) * 4) }
        l["ff.morph"] = { _, v, _ in percent(t(v) * 100) }                 // A … B
        l["ff.res"] = { _, v, _ in q(3 + t(v) * 17) }
        l["ff.output"] = { _, v, _ in gain(t(v) * 1.4) }
        l["fm2.contour"] = { _, v, _ in octaves(t(v) * 5) }
        l["fm2.drive"] = { _, v, _ in gain(1 + t(v) * 6) }
        l["fp.cutoff"] = { _, v, _ in hz(60 * pow(200, t(v))) }
        l["fp.res"] = { _, v, _ in q(0.6 + t(v) * 9) }
        l["fp.rate"] = rate { 0.05 * pow(200, t($0)) }
        l["fp.feedback"] = { _, v, _ in percent(t(v) * 85) }
        l["fp.depth"] = { _, v, _ in "±" + octaves(t(v) * 3) }
        l["fp.output"] = { _, v, _ in gain(t(v) * 1.4) }
        l["fr.env"] = { _, v, pol in octaves(v / 10 * 5 * ((pol ?? 1) >= 0.5 ? 1 : -1), signed: true) }
        l["lf.res"] = { _, v, _ in q(0.6 + t(v) * 11) }
        l["lf.rate"] = rateHz
        l["lf.phase"] = { _, v, _ in degrees(v) }
        l["wah.range"] = { _, v, _ in
            let r = t(v), lo = 450 / (1 + r * 0.8), hi = 1500 * (1 + r * 0.9)
            return String(format: "%.0f–%.1fk Hz", lo, hi / 1000)
        }
        l["wah.q"] = { _, v, _ in q(1.5 + t(v) * 8) }
        l["wah.position"] = { _, v, _ in percent(t(v) * 100) }
        l["wah.output"] = { _, v, _ in gain(t(v) * 1.6) }

        // REVERB (RT60 in seconds, as the FDN is set)
        l["am.decay"] = { _, v, _ in seconds(v) }
        l["cr.size"] = { _, v, _ in String(format: "×%.2f", v) }
        l["cr.decay"] = { _, v, room in
            let vs = ConveroomModule.voice
            let k = Double(vs[min(vs.count - 1, max(0, Int((room ?? 1).rounded())))].1)
            return seconds(min(60, v * k))
        }
        l["dr.decay"] = { _, v, _ in seconds(v) }
        l["gr.size"] = { _, v, _ in String(format: "×%.2f", v) }
        l["gr.diffusion"] = { _, v, _ in percent(v * 100) }
        l["hr.decay"] = { _, v, _ in seconds(logScale(v / 100, 0.8, 12)) }
        l["hr.predelay"] = { _, v, _ in ms(v / 100 * 200) }
        l["hr.output"] = { _, v, _ in gain(v / 70) }
        l["iv.tail"] = { _, v, _ in seconds(v) }
        l["iv.rise"] = { _, v, sync in
            guard (sync ?? 0) >= 0.5 else { return ms(v) }
            var best = 0, err = Double.infinity
            for i in 0..<NoteValues.beats.count { let e = abs(log(NoteValues.seconds(i) / max(0.001, v / 1000))); if e < err { err = e; best = i } }
            return NoteValues.names[best]
        }
        l["rr.decay"] = { _, v, room in
            let vs = RoomReverbModule.voice
            return seconds(logScale(v / 100, 0.2, 4) * Double(vs[min(2, max(0, Int((room ?? 1).rounded())))].2))
        }
        l["sr.dwell"] = { _, v, _ in gain(0.3 + t(v) * 2.5) }
        l["sr.tone"] = { _, v, _ in db((t(v) - 0.5) * 18) }                // highShelf 2.5 kHz
        l["st.decay"] = { _, v, space in
            let vs = StudioReverbModule.voice
            return seconds(logScale(t(v), 0.2, 5) * Double(vs[min(2, max(0, Int((space ?? 0).rounded())))].1))
        }

        // IMAGING
        l["im.balance"] = { _, v, _ in v == 0 ? "C" : String(format: v < 0 ? "L %.0f %%" : "R %.0f %%", abs(v)) }

        // DYNAMICS (the original modules)
        l["glue.ratio"] = { _, v, _ in ratio(max(1, v)) }
        l["glue.release"] = { _, v, _ in seconds(v) }                      // envFast release in s
        l["fast.release"] = { _, v, _ in seconds(v / 10) }                 // env release = value / 10 s
        l["master.glue"] = { _, v, _ in "thr " + db(-2 - v * 1.8) }         // GLUE threshold −2 − 1.8·v dB
        l["glow.peak"] = { _, v, _ in "thr " + db(-v) }                    // thresholdDB = -peak
        l["glow.gain"] = { _, v, _ in db(v - 10) }                         // makeup = gain - 10 dB
        l["bandpress.ratio"] = { _, v, _ in ratio(v) }
        l["desk.comp.ratio"] = { _, v, _ in ratio(v) }
        l["desk.gate.range"] = { _, v, _ in db(-v) }                       // floor = -range dB
        l["sibil.range"] = { _, v, _ in db(-v) }                           // cut up to -range dB
        l["restore.amount"] = { _, v, _ in db(-v) }                        // reduce = -amount dB

        // PITCH / UTILITY
        l["note.semitones"] = { _, v, _ in String(format: "%+.1f st", v) }
        l["note.cents"] = { _, v, _ in String(format: "%+.0f ct", v) }
        l["shift.detune"] = { _, v, _ in String(format: "±%.0f ct", v) }   // ±detune/100 semitones
        l["voxform.formant"] = { _, v, _ in String(format: "%+.1f st", v) }
        l["tuner.reference"] = { _, v, _ in String(format: "%.1f Hz", v) }

        // Switches whose names are bare numbers: add the unit (the names on the face stay as printed).
        func named(_ suffix: String, _ off0: Bool = false) -> Law {
            { spec, v, _ in
                let i = Int(v.rounded())
                if off0 && i == 0 { return "OFF" }
                return (spec.stepNames.indices.contains(i) ? spec.stepNames[i] : "\(i)") + suffix
            }
        }
        l["b76.ratio"] = named(":1")
        l["fast.ratio"] = named(":1")
        l["pre.hpf"] = named(" Hz", true)                                   // step 0: high-pass off
        l["pre.impedance"] = named(" Ω")
        l["svt.midfreq"] = named(" Hz")
        l["peq.lowfreq"] = named(" Hz")
        l["peq.highfreq"] = named(" Hz")
        l["peq.attenfreq"] = named(" Hz")
        l["fm2.poles"] = named(" dB/oct")
        l["phono.rpm"] = named(" rpm")
        l["reel.speed"] = named(" ips")
        return l
    }()

    @inline(__always) static func logScale(_ t: Double, _ lo: Double, _ hi: Double) -> Double { lo * pow(hi / lo, min(1, max(0, t))) }

    /// DIGITAL DELAY's SYNC: the note value its synced() picks for a TIME knob (20 … 5000 ms).
    static func delaySync(_ ms: Double) -> String {
        let k = log(max(20, ms) / 20) / log(250)
        let i = 1 + min(syncDivisions.count - 2, max(0, Int(k * Double(syncDivisions.count - 1))))
        return syncDivisions[i].0
    }

    /// FILTER FORMANT: position 0 … 4 across A E I O U.
    static func vowel(_ x: Double) -> String {
        let v = ["A", "E", "I", "O", "U"]
        let i = min(3, max(0, Int(x.rounded(.down)))), f = x - Double(i)
        if f < 0.15 { return v[i] }
        if f > 0.85 { return v[i + 1] }
        return String(format: "%@–%@ %.0f%%", v[i], v[i + 1], f * 100)
    }
}

/// The WOW / FLUTTER dials of LO-FI (`dial`, a 1.5-power curve) and TAPE CASSETTE (`deck`, a
/// square curve) for the DSP and the readout: 0 … 10 → 0 … 1, so the first half of the dial
/// stays close to a real transport and the top half goes seasick.
enum TapeWobble {
    @inline(__always) static func dial(_ x: Double) -> Double { let t = min(1, max(0, x / 10)); return t * t.squareRoot() }
    @inline(__always) static func dial(_ x: Float) -> Float { Float(dial(Double(x))) }
    /// The cassette deck's curve: t², so the low numbers stay a healthy deck and 10 still
    /// reaches the same chewed tape as `dial`.
    @inline(__always) static func deck(_ x: Double) -> Double { let t = min(1, max(0, x / 10)); return t * t }
    @inline(__always) static func deck(_ x: Float) -> Float { Float(deck(Double(x))) }
}
