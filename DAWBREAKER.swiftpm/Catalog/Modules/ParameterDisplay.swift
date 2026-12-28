// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - What a knob really does, in real units
//
// Many face knobs store a 0 … 10 dial position (as printed on the hardware) and the module turns
// that into a real quantity: dB, Hz, octaves, seconds. A value tag that shows "5.00" for those
// tells you nothing. This table holds, for each such parameter, the module's own formula, so the
// tag (and the host's readout) shows what the audio actually gets: "+0.0 dB", "1.41 Hz", "3.5 s".
//
// Where a dial's real quantity is worked out by a formula, the formula lives once in `DialLaw`
// (bottom of this file): the module's DSP and this readout both call it, so the two can never
// disagree. Older laws below still restate their module's formula; tools/knobtaper/check.sh
// renders every knob at every 1 % and holds each readout to the sound (EXACT) and to its units.
// A dial with no single physical quantity (an amount, a character: DAMP, WIDTH, a tone stack)
// reads as a percentage of its travel, which is a percentage of its effect (EVEN in the same
// check); a bipolar one (BIAS, BALANCE) as a signed percentage.
//
// A few readouts depend on another control (a SYNC key turns a rate into a note value; a ROOM
// picks the decay multiplier). `context(of:)` names that control; the face passes its value.

enum ParameterDisplay {
    typealias Law = (_ spec: ParameterSpec, _ value: Double, _ context: Double?) -> String

    /// The control this parameter's readout depends on, if any.
    static func context(of id: ParameterID) -> ParameterID? { contexts[id] }

    /// The context value a face passes to the readout, reading other controls with `value`.
    /// TAPGRID's tap times read SYNC and GRID together (`TapGridTiming.context`).
    static func contextValue(of id: ParameterID, _ value: (ParameterID) -> Double) -> Double? {
        if id.rawValue.hasPrefix("tapgrid.time") { return TapGridTiming.context(sync: value("tapgrid.sync"), grid: value("tapgrid.grid")) }
        return context(of: id).map(value)
    }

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
    /// "1 voice", "4 voices".
    static func count(_ n: Int, _ noun: String) -> String { "\(n) \(noun)\(n == 1 ? "" : "s")" }
    /// Any control as a percentage of its travel (what a character or amount dial does, when the
    /// module scales its effect in step with the knob).
    static let travelPercent: Law = { spec, v, _ in percent(spec.normalized(v) * 100) }
    /// A 0 … 10 dial as a percentage of its travel.
    static let dialPercent: Law = { _, v, _ in percent(v * 10) }
    /// A −1 … +1 control as a signed percentage ("+40 %", "0 %", "−40 %").
    static let signedPercent: Law = { _, v, _ in abs(v) < 0.005 ? "0 %" : String(format: "%+.0f %%", v * 100) }
    /// A frequency control whose bottom (or top) switches its filter out.
    static func offBelow(_ edge: Double) -> Law { { _, v, _ in v <= edge ? "OFF" : hz(v) } }
    static func offAbove(_ edge: Double) -> Law { { _, v, _ in v >= edge ? "OFF" : hz(v) } }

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
        "iv.rise": "iv.sync", "flange.rate": "flange.sync",
        "cr.decay": "cr.room", "cr.size": "cr.room", "rr.decay": "rr.room", "st.decay": "st.space",
        "fr.env": "fr.polarity", "c1.input": "c1.level",
        "quadpress.x2": "quadpress.x1", "quadpress.x3": "quadpress.x2",
    ]

    // MARK: The laws (formula source in the comment)

    static let laws: [ParameterID: Law] = {
        var l = [ParameterID: Law]()

        // SENDS. Stored as gain 0 … 1; read in dB like every send control (SendLevel).
        l[SendLevel.parameterID] = { _, v, _ in SendLevel.text(v) }

        // AMPS. Tone stacks are interactive (a percentage of the pot); gain and master read the dB they apply (below).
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
        l["fm.feedback"] = signedPercent                                  // ±1 → phase feedback × 0.6
        l["mc.rate"] = rateHz
        l["mc.detune"] = { _, v, _ in percent(v) }                         // LFO rate spread, detune / 100
        l["mc.voices"] = { _, v, _ in count(max(1, min(16, Int(v.rounded()))), "voice") }
        l["ot.rate"] = rate { max(0.05, $0) }
        l["ot.bias"] = signedPercent
        l["p90.speed"] = { _, v, _ in hz(0.08 * pow(100, t(v))) }
        l["p90.output"] = { _, v, _ in gain(t(v) * 2) }
        l["p10.speed"] = { _, v, _ in hz(0.05 * pow(160, t(v))) }
        l["p10.stages"] = { _, v, _ in count(max(2, min(10, Int((v / 2).rounded()) * 2)), "stage") }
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
        // SIZE scales the room by its square root, up to the tank's ×3 limit (which a large ROOM
        // reaches sooner): the readout is the room's real scale, so it stops where the sound does.
        l["cr.size"] = { _, v, room in
            let vs = ConveroomModule.voice
            let base = Double(vs[min(vs.count - 1, max(0, Int((room ?? 1).rounded())))].0)
            return String(format: "×%.2f", min(3, base * max(v, 0).squareRoot()) / base)
        }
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
            guard (sync ?? 0) >= 0.5 else { return ms(max(10, v)) }      // the reader's shortest window: 10 ms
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

        // DESK / GLUE / FAST: a filter at the end of its travel is switched out.
        l["desk.hpf"] = offBelow(21); l["desk.lpf"] = offAbove(19_900)
        l["glue.schpf"] = offBelow(21); l["fast.hpf"] = offBelow(61)
        l["desk.comp.ratio"] = { _, v, _ in ratio(v) }

        // SPACE, PLATE, SPRING (DialLaw)
        l["space.size"] = { _, v, _ in String(format: "×%.2f", DialLaw.spaceRoom(v)) }   // every delay in the tank scaled
        for id in ["space.decay", "space.damp", "space.width", "plate.damp", "plate.width", "plate.mix",
                   "spring.tension", "spring.decay", "spring.mix"] { l[ParameterID(id)] = dialPercent }
        l["plate.decay"] = { _, v, _ in seconds(DialLaw.plateDecaySeconds(v)) }
        l["plate.predelay"] = { _, v, _ in ms(DialLaw.platePredelayMs(v)) }
        l["spring.tone"] = { _, v, _ in hz(DialLaw.springToneHz(v)) }

        // OVER, CRUSH
        l["over.drive"] = { _, v, _ in gain(DialLaw.overDrive(v)) }
        l["over.tone"] = { _, v, _ in hz(DialLaw.overToneHz(v)) }
        l["over.level"] = { _, v, _ in gain(DialLaw.overLevel(v)) }
        l["crush.drive"] = { _, v, _ in gain(DialLaw.crushDrive(v)) }

        // FOLLOW, VOWEL, SWEEP, FLANGE (retired modules that still load)
        l["follow.resonance"] = { _, v, _ in q(DialLaw.followQ(v)) }
        l["follow.depth"] = { _, v, _ in "+" + octaves(DialLaw.followOctaves(v)) }
        l["vowel.morph"] = { _, v, _ in vowel(v, names: ["U", "E", "A", "I", "O"]) }
        l["vowel.resonance"] = { _, v, _ in q(DialLaw.vowelQ(v)) }
        l["vowel.shift"] = { _, v, _ in String(format: "%+.1f st", v) }
        l["vowel.env"] = dialPercent
        l["sweep.rate"] = { _, v, _ in hz(v) }
        l["sweep.depth"] = dialPercent; l["sweep.mix"] = dialPercent
        l["sweep.feedback"] = { _, v, _ in percent(v * 9) }                // fb = v / 10 · 0.9
        l["flange.rate"] = { spec, v, sync in (sync ?? 0) >= 0.5 ? FlangeSync.names[FlangeSync.index(normalized: spec.normalized(v))] : hz(v) }
        l["flange.depth"] = dialPercent; l["flange.mix"] = dialPercent
        l["flange.delay"] = { _, v, _ in ms(DialLaw.flangeDelayMs(v)) }
        l["flange.feedback"] = { _, v, _ in percent(v * 9) }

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
        l["ph.pitch"] = { _, v, _ in String(format: "%+.1f st", v) }
        l["al.decay"] = { _, v, _ in seconds(v) }
        l["pu.pitchDepth"] = { _, v, _ in String(format: "±%.1f st", v) }
        l["rs.decay"] = { _, v, _ in seconds(v) }
        l["sp.tilt"] = { _, v, _ in String(format: "%+.1f dB/oct", v) }
        l["sp.ratio"] = { _, v, _ in String(format: "%.1f:1", v) }
        l["ls.rotate"] = { _, v, _ in String(format: "%+.0f°", v) }
        l["ls.delay"] = { _, v, _ in String(format: "%+.2f ms", v) }
        l["hush.decay"] = { _, v, _ in seconds(v) }
        l["miccheck.distance"] = { _, v, _ in String(format: v < 9.95 ? "%.1f cm" : "%.0f cm", v) }
        l["miccheck.axis"] = { _, v, _ in String(format: "%.0f°", v) }
        l["rs.voices"] = { _, v, _ in count(Int(v.rounded()), "voice") }
        l["voxform.formant"] = { _, v, _ in String(format: "%+.1f st", v) }
        l["tuner.reference"] = { _, v, _ in String(format: "%.1f Hz", v) }
        l["studiobpm.lowbpm"] = { _, v, _ in String(format: "%.0f BPM", v) }
        l["studiobpm.highbpm"] = { _, v, _ in String(format: "%.0f BPM", v) }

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
        // DIALS WITH NO SINGLE QUANTITY (2026-11-14 audit): an amount or a character the module
        // scales in step with the knob reads as a percentage of its travel; a bipolar one as a
        // signed percentage; a gain as the dB it applies (formula in DialLaw where the DSP shares it).
        for id: ParameterID in ["btl.treble", "btl.middle", "btl.bass", "flexi.bass", "flexi.mid", "flexi.treble",   // passive tone stack
                                "si.process", "phono.age", "phono.crackle", "phono.noise", "tc.noise", "lofi.noise",
                                "c1.intensity", "ens.depth", "ens.voice", "fm.index", "ot.shape", "p10.intensity", "tr.shape",
                                "fm2.emphasis", "fr.res", "os.tone", "st.size", "st.damping", "sr.decay"] {
            l[id] = travelPercent
        }
        for id: ParameterID in ["dist.bias", "rot.balance"] { l[id] = signedPercent }
        for id: ParameterID in ["btl.gain", "flexi.gain"] { l[id] = { _, v, _ in gain(DialLaw.ampGainPot(t(v))) } }
        for id: ParameterID in ["btl.master", "flexi.master"] { l[id] = { _, v, _ in gain(DialLaw.ampMasterPot(t(v))) } }
        for id: ParameterID in ["btl.presence", "flexi.presence"] { l[id] = { _, v, _ in db(t(v) * 10 - 3) } }   // presence shelf
        l["svt.gain"] = { _, v, _ in gain(DialLaw.svtGainPot(t(v))) }
        l["svt.master"] = { _, v, _ in gain(DialLaw.svtDrive(t(v))) }          // into the power stage
        l["jazz.reverb"] = { _, v, _ in gain(t(v) * 0.6) }                     // spring return level
        l["tape.drive"] = { _, v, _ in gain(1 + v * 0.5) }                     // TAPE ECHO: into the tape
        l["sr.tension"] = { _, v, _ in String(format: "×%.2f", 1.3 - t(v) * 0.6) }   // spring length
        // AMP ROOM: shelves and bells ±12 dB, presence ±8 dB, gain and master as applied.
        l["amp.gain"] = { _, v, _ in gain(1 + v * v * 0.9) }
        for id: ParameterID in ["amp.bass", "amp.mid", "amp.treble"] { l[id] = { _, v, _ in db((v - 5) * 2.4) } }
        l["amp.presence"] = { _, v, _ in db((v - 5) * 1.6) }
        l["amp.master"] = { _, v, _ in gain(v / 10 * 0.8) }
        // HERITAGE: the shelves and bell in dB, BANDWIDTH as the bell's Q.
        l["heritage.lowboost"] = { _, v, _ in db(v * 1.4) }
        l["heritage.lowcut"] = { _, v, _ in db(-v * 1.2) }
        l["heritage.highboost"] = { _, v, _ in db(v * 1.5) }
        l["heritage.highcut"] = { _, v, _ in db(-v * 1.6) }
        l["heritage.bandwidth"] = { _, v, _ in q(0.4 + (10 - v) * 0.2) }
        l["field.rotate"] = { _, v, _ in abs(v) < 0.5 ? "0°" : String(format: "%+.0f°", v) }
        for id: ParameterID in ["ensemble.rate", "motion.rate"] { l[id] = { _, v, _ in hz(v) } }
        // Clamps the DSP applies, shown where they act.
        l["sl.duty"] = { _, v, _ in percent(max(5, v)) }                  // the gate stays open 5 % at least
        l["rv.crossfade"] = { _, v, _ in percent(max(4, v)) }             // seams soften over 2 % of the window at least
        l["cs.hpf"] = offBelow(21)                                         // hpOn = hz > 21
        l["field.bassmono"] = offBelow(25)                                 // monoOn = hz > 25

        // STOCK PLUG-INS (Engine/Kit): plain-number knobs read what the DSP does with them.
        let secondsLaw: Law = { _, v, _ in seconds(v) }                    // envelope and decay times, in seconds
        for id in ["chamber.attack", "chamber.release", "hornline.attack", "hornline.release",
                   "grain.aA", "grain.aD", "grain.aR",
                   "spectra.mA", "spectra.mD", "spectra.mR", "spectra.aA", "spectra.aD", "spectra.aR", "spectra.pA", "spectra.pD",
                   "spectra.pR", "spectra.fA", "spectra.fD", "spectra.fR", "vector.fA", "vector.fD", "vector.fR", "vector.aA",
                   "vector.aD", "vector.aR", "volt.fA", "volt.fD", "volt.fR", "volt.aA", "volt.aD", "volt.aR", "halo.decay"] {
            l[ParameterID(id)] = secondsLaw
        }
        let semis: Law = { _, v, _ in String(format: abs(v - v.rounded()) < 0.05 ? "%+.0f st" : "%+.1f st", abs(v) < 0.05 ? 0 : v) }
        l["volt.syncPitch"] = { _, v, _ in String(format: "%.1f st", v) }  // slave above the master
        l["grain.pitchScatter"] = { _, v, _ in String(format: "%.1f st", v) }
        l["volt.fine"] = { _, v, _ in String(format: "%+.0f ct", v) }
        l["chamber.spread"] = { _, v, _ in String(format: "%.0f ct", v) }  // each player ± spread / 100 st
        l["hornline.spread"] = { _, v, _ in String(format: "%.0f ct", v) }
        l["halo.lowmult"] = { _, v, _ in String(format: "%.2f×", v) }      // low decay = DECAY × this
        l["halo.highmult"] = { _, v, _ in String(format: "%.2f×", v) }
        l["halo.modrate"] = { _, v, _ in hz(v) }
        l["mirror.smooth"] = travelPercent
        for p in ["chamber", "hornline", "pt"] {
            l[ParameterID("\(p).bend")] = { _, v, _ in String(format: "%.0f st", v) }   // pitch-bend range
        }
        // PLATINUM SYNTH: tunings in semitones and cents, grain density in grains per grain length.
        let cents: Law = { _, v, _ in abs(v) < 0.5 ? "0 ct" : String(format: "%+.0f ct", v) }
        l["pt.detune"] = { _, v, _ in String(format: "%.0f ct", v) }
        for s in ["a", "b", "c", "d"] {
            for id in ["tune", "smp.tune", "va.coarse", "form.shift"] { l[ParameterID("pt.\(s).\(id)")] = semis }
            for id in ["fine", "smp.fine", "va.fine"] { l[ParameterID("pt.\(s).\(id)")] = cents }
            l[ParameterID("pt.\(s).va.uniDetune")] = { _, v, _ in String(format: "%.0f ct", v) }
            l[ParameterID("pt.\(s).gran.density")] = { _, v, _ in String(format: "%.1f×", v) }
            l[ParameterID("pt.\(s).va.phase")] = { _, v, _ in String(format: "%.0f°", v) }
        }
        // Stock FX controls report the units actually used by their DSP. These are only
        // display laws; stored values, taper, automation and face geometry stay unchanged.
        l["shape.fine"] = cents; l["dust.fine"] = cents
        l["shape.dbl.detune"] = { _, v, _ in String(format: "%.0f ct", v) }
        l["shape.formant"] = semis
        let bipolarPan: Law = { _, v, _ in abs(v) < 0.5 ? "0 %" : String(format: "%+.0f %%", v) }
        l["shape.leadpan"] = bipolarPan
        for n in 1...4 {
            l[ParameterID("shape.h\(n).formant")] = semis
            l[ParameterID("shape.h\(n).pan")] = bipolarPan
        }
        l["dust.density"] = { _, v, _ in String(format: "%.1f /s", v) } // free-mode grain triggers/s
        l["dust.pscatter"] = { _, v, _ in String(format: "%.1f st", v) }
        l["shrapnel.width"] = { _, v, _ in octaves(v) }
        l["shrapnel.depth"] = { _, v, _ in "±" + octaves(v) }
        l["scanner.phase"] = { _, v, _ in degrees(v) }
        l["flanger.stereo"] = { _, v, _ in degrees(v) }
        l["phaser.stereo"] = { _, v, _ in degrees(v) }
        for id in ["ss.input", "ss.output", "ss.drv.drive", "ss.noise"] { l[ParameterID(id)] = { _, v, _ in db(v) } }
        l["ss.bits"] = { _, v, _ in String(format: "%.1f bit", v) }
        l["wiretap.q"] = { _, v, _ in String(format: "Q %.2f", v) } // Q factor relative to band spacing
        for b in 1...8 { l[ParameterID("truephase.q\(b)")] = { _, v, _ in String(format: v < 1 ? "Q %.2f" : "Q %.1f", v) } }
        l["formant.shift"] = semis
        l["formant.pitch"] = semis
        for b in 1...4 { l[ParameterID("quadpress.ratio\(b)")] = { _, v, _ in ratio(v) } }
        // FINISHER: the band ratios, EXCITER drive; MAX CHARACTER as the release it sets (FinisherSuite.releaseMs);
        // TARGET in LUFS.
        for b in 1...4 {
            l[ParameterID("finisher.dyn.cratio\(b)")] = { _, v, _ in ratio(v) }
            l[ParameterID("finisher.dyn.lratio\(b)")] = { _, v, _ in ratio(v) }
            // EXCITER AMOUNT as the drive into its curve (FinisherSuite.exciterDriveDB).
            l[ParameterID("finisher.exc.amount\(b)")] = { _, v, _ in String(format: "+%.1f dB", 24 * (max(v, 0) / 10).squareRoot()) }
        }
        l["finisher.max.char"] = { _, v, _ in ms(80 * pow(2, (v - 3) * 0.5)) }
        l["finisher.lufs"] = { _, v, _ in String(format: "%.1f LUFS", v) }
        for t in 1...26 {
            l[ParameterID("tapgrid.pitch\(t)")] = semis
            // With SYNC on (context GRID + 1) the time the tap plays: whole steps of GRID at the tempo.
            l[ParameterID("tapgrid.time\(t)")] = { _, v, c in
                let g = Int((c ?? 0).rounded())
                return ms(g > 0 ? TapGridTiming.playedMs(v, sync: true, grid: g - 1, tempo: ModuleClock.tempo) : v)
            }
        }
        // QUADPRESS keeps its crossovers a third of an octave apart (QuadPress.crossovers): a
        // crossover set under the one below it plays (and reads) a third above that one.
        let third = pow(2, 1.0 / 3)
        l["quadpress.x2"] = { _, v, below in hz(max(v, (below ?? 120) * third)) }
        l["quadpress.x3"] = { _, v, below in hz(min(max(v, (below ?? 1000) * third), 20_000)) }

        // Q-SAMPLER (Engine/QuickSamplerDSP.swift, QSAuto): the face and the host read these.
        let qsTime: Law = { _, v, _ in ms(v * 1000) }                     // stored in seconds
        let qsShare: Law = { _, v, _ in percent(v * 100) }                // stored 0 … 1
        let qsCents: Law = { _, v, _ in String(format: "%+.0f ct", abs(v) < 0.5 ? 0 : v) }
        for k in ["glide", "pitchEnvTime", "filterAttack", "filterDecay", "filterRelease", "ampAttack", "ampDecay", "ampRelease"] {
            l[ParameterID("qs.\(k)")] = qsTime
        }
        for k in ["resonance", "drive", "filterKeyTracking", "filterSustain", "ampSustain", "velocity", "loopCrossfade"] {
            l[ParameterID("qs.\(k)")] = qsShare                           // X-FADE: a share of the longest crossfade the loop allows
        }
        for k in ["filterEnvDepth", "lfo1Amount", "lfo2Amount", "mod1Amount", "mod2Amount", "mod3Amount", "mod4Amount"] {
            l[ParameterID("qs.\(k)")] = signedPercent
        }
        l["qs.start"] = { _, v, _ in String(format: "%.1f %%", v * 100) }  // of the sample
        l["qs.end"] = { _, v, _ in String(format: "%.1f %%", v * 100) }
        l["qs.rootCents"] = qsCents
        l["qs.fine"] = qsCents
        l["qs.coarse"] = semis
        l["qs.pitchEnvDepth"] = semis
        l["qs.lfo1Rate"] = { _, v, _ in hz(v) }
        l["qs.lfo2Rate"] = { _, v, _ in hz(v) }

        // VINTAGE COMPRESSORS (Engine/Kit/VintageCompDSP.swift; tools/vintagecomp holds each readout to its DSP formula)
        // OPTICAL (Engine/Kit/OpticalDSP.swift: Optical.gainLinear / thresholdDBu, written out here so
        // this file stands alone; tools/optical holds them to the DSP's own readouts).
        l["optical.gain"] = { _, v, _ in
            if v <= -30 { return "OFF" }
            let g = v >= -10 ? v : 20 * log10(pow(10, -10.0 / 20) * (v + 30) / 20)
            return String(format: "%@%.1f dB", g > 0.05 ? "+" : "", abs(g) < 0.05 ? 0 : g)
        }
        l["optical.threshold"] = { _, v, _ in
            v > 20.5 ? "OFF" : String(format: "%@%.1f dBu", min(v, 20) > 0.05 ? "+" : "", min(max(v, -40), 20))
        }
        l["optical.ratio"] = { _, v, _ in String(format: "%.1f:1", min(max(v, 2), 10)) }
        l["optical.attack"] = { _, v, _ in ms(v) }
        l["optical.release"] = { _, v, _ in ms(v) }
        l["opto.gain"] = { _, v, _ in                                      // CompOpto.gainDB: audio-taper pot, unity at 50
            v <= 0 ? "-inf dB" : db(20 * log10((pow(10, 2 * min(v, 100) / 100) - 1) / (pow(10, 1.0) - 1)))
        }
        // PEAK REDUCTION is the side-chain pot's gain into the lamp, not the amount of
        // gain reduction (which depends on the signal and the optical cell's memory).
        l["opto.peak"] = { _, v, _ in // CompOpto.sideChainDB
            v <= 0 ? "OFF" : db(20 * log10(100 * (pow(10, 2 * min(v, 100) / 100) - 1) / 99))
        }
        // Hardware attenuation, relative to full clockwise (CompFet.attenuationDB).
        // Keep this formatter independent of the DSP for standalone parameter tools.
        let fetAttenuation: (Double) -> String = { v in
            if v <= -12 { return "−∞ dB" }
            let d = v < 0 ? -48 + 20 * log10((v + 12) / 12) : min(v, 48) - 48
            return String(format: "%.1f dB", d == 0 ? 0 : d)
        }
        l["fet.input"] = { _, v, _ in fetAttenuation(v) }
        l["fet.output"] = { _, v, _ in fetAttenuation(v) }
        l["fet.attack"] = { _, v, _ in                                     // CompFet.attackSeconds: 800 µs … 20 µs
            v < 0.5 ? "OFF" : ms(1000 * 0.000_8 * pow(0.020 / 0.8, (min(max(v, 1), 7) - 1) / 6))
        }
        l["fet.release"] = { _, v, _ in ms(1000 * 1.1 * pow(0.05 / 1.1, (min(max(v, 1), 7) - 1) / 6)) }   // 1.1 s … 50 ms
        l["vca.threshold"] = { _, v, _ in v >= 1000 ? String(format: "%.2f V", v / 1000) : String(format: "%.0f mV", v) }
        l["vca.ratio"] = { _, v, _ in                                      // CompVca.ratio: marks 1 … ∞, linear in slope
            let marks: [Double] = [1, 1.5, 2, 3, 4, 6, 10, 20]
            let p = min(max(v, 0), 8), i = min(Int(p), 7), f = p - Double(i)
            let s0 = 1 - 1 / marks[i], s1 = i + 1 < marks.count ? 1 - 1 / marks[i + 1] : 1
            let s = s0 + (s1 - s0) * f
            return s >= 0.9995 ? "∞:1" : ratio(1 / (1 - s))
        }
        l["buscomp.hpf"] = { _, v, _ in v < 20.5 ? "OFF" : hz(v) }         // CompBus.filterOff
        l["buscomp.rate"] = { _, v, _ in seconds(v) }
        l["redcomp.attack"] = { _, v, _ in ms(0.3 * pow(300, min(max(v, 0), 10) / 10)) }   // CompRed.attackMs: 300 µs … 90 ms
        l["redcomp.release"] = { _, v, _ in seconds(v) }
        l["redcomp.threshold"] = { _, v, _ in String(format: "%+.1f dBu", abs(v) < 0.05 ? 0 : v) }   // CompRed.thresholdDBFS

        return l
    }()

    @inline(__always) static func logScale(_ t: Double, _ lo: Double, _ hi: Double) -> Double { lo * pow(hi / lo, min(1, max(0, t))) }

    /// DIGITAL DELAY's SYNC: the note value its synced() picks for a TIME knob (20 … 5000 ms).
    static func delaySync(_ ms: Double) -> String {
        let k = log(max(20, ms) / 20) / log(250)
        let i = 1 + min(syncDivisions.count - 2, max(0, Int(k * Double(syncDivisions.count - 1))))
        return syncDivisions[i].0
    }

    /// FILTER FORMANT: position 0 … 4 across A E I O U (VOWEL's dial runs U E A I O).
    static func vowel(_ x: Double, names v: [String] = ["A", "E", "I", "O", "U"]) -> String {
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

/// TAPGRID's grid (the stock plug-in, Engine/Kit/TimeFXDSP.swift): with SYNC on every tap plays
/// at whole steps of GRID. Here so its DSP and its TIME readouts share one rule.
enum TapGridTiming {
    static let grids = ["1/64", "1/32", "1/16T", "1/16", "1/8T", "1/8", "1/4T", "1/4", "1/2"]
    /// Each grid step in quarter notes.
    static let beats: [Double] = [1.0 / 16, 1.0 / 8, 1.0 / 6, 1.0 / 4, 1.0 / 3, 1.0 / 2, 2.0 / 3, 1, 2]
    static let maxMs = 4000.0
    /// A tap's time in ms as it plays (snapped to the grid when synced, at least one step).
    static func playedMs(_ ms: Double, sync: Bool, grid: Int, tempo: Double) -> Double {
        guard sync else { return ms }
        let step = beats[min(max(grid, 0), beats.count - 1)] * 60_000 / max(tempo, 20)
        return min(maxMs, max(step, (ms / step).rounded() * step))
    }
    /// The readout's context for a tap time: 0 with SYNC off, GRID + 1 with it on.
    static func context(sync: Double, grid: Double) -> Double { sync >= 0.5 ? grid + 1 : 0 }
}

/// The formulas that turn a dial into what the DSP uses, shared by the module and its readout
/// (`ParameterDisplay`), so the number shown is the number the sound gets. Pure functions of the
/// stored value; add one here instead of writing a formula twice.
enum DialLaw {
    @inline(__always) static func t(_ v: Double) -> Double { min(1, max(0, v / 10)) }
    /// SPACE SIZE: every delay in the tank scaled ×0.4 … ×1.6.
    static func spaceRoom(_ v: Double) -> Double { 0.4 + t(v) * 1.2 }
    /// PLATE DECAY: 0.5 s (damper on the plate) … 6 s, log scale.
    static func plateDecaySeconds(_ v: Double) -> Double { 0.5 * pow(12, t(v)) }
    /// PLATE PRE-DELAY: 0 … 120 ms.
    static func platePredelayMs(_ v: Double) -> Double { t(v) * 120 }
    /// SPRING TONE: the tank's low-pass, 1 … 6 kHz.
    static func springToneHz(_ v: Double) -> Double { 1000 * pow(6, t(v)) }
    /// OVER DRIVE: the stage's gain ×1 … ×81 (0 … +38 dB).
    static func overDrive(_ v: Double) -> Double { 1 + v * v * 0.8 }
    /// OVER TONE: the low-pass corner, 800 Hz … 12.8 kHz.
    static func overToneHz(_ v: Double) -> Double { 800 * pow(16, t(v)) }
    /// OVER LEVEL: output gain, silent … ×0.9.
    static func overLevel(_ v: Double) -> Double { t(v) * 0.9 }
    /// CRUSH DRIVE: gain into the quantiser ×1 … ×7.
    static func crushDrive(_ v: Double) -> Double { 1 + v * 0.6 }
    /// FOLLOW RESONANCE: Q 0.5 … 11.5; ENV DEPTH: the sweep's top, 0 … 4 octaves above CUTOFF.
    static func followQ(_ v: Double) -> Double { 0.5 + v * 1.1 }
    static func followOctaves(_ v: Double) -> Double { t(v) * 4 }
    /// VOWEL RESONANCE: Q 2 … 20.
    static func vowelQ(_ v: Double) -> Double { 2 + v * 1.8 }
    /// FLANGE DELAY: the sweep's shortest delay, 0.2 … 10.2 ms.
    static func flangeDelayMs(_ v: Double) -> Double { 0.2 + v }
    /// Tube heads' GAIN pot (audio taper, after the first stage) and MASTER (into the power
    /// stage), from the dial's 0 … 1 position.
    static func ampGainPot(_ t: Double) -> Double { pow(max(t, 0), 2) * 0.98 + 0.02 }
    static func ampMasterPot(_ t: Double) -> Double { pow(max(t, 0), 1.6) }
    /// SVT CLASSIC: GAIN pot and the drive MASTER gives the power stage.
    static func svtGainPot(_ t: Double) -> Double { t * t * 0.95 + 0.05 }
    static func svtDrive(_ t: Double) -> Double { 0.6 + t * 2.4 }
}

/// FLANGE's SYNC note values (slowest first), picked by where RATE sits on its travel; the
/// module and its readout both read this.
enum FlangeSync {
    static let names = ["4 BARS", "2 BARS", "1 BAR", "1/2", "1/4", "1/8", "1/16"]
    static let beats: [Double] = [16, 8, 4, 2, 1, 0.5, 0.25]
    static func index(normalized n: Double) -> Int { min(names.count - 1, max(0, Int((n * Double(names.count)).rounded(.down)))) }
}
