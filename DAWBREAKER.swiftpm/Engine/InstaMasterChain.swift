// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Insta-Master's mastering chain: every stage set from what the song measures
//
// The Master track's Insta-Master key (Model/Session+InstaMaster.swift) renders the song once,
// then builds a mastering chain from the stock plug-ins the song needs, each one only when what
// the song measures calls for it (a plug-in with nothing to do is left out and the card says why),
// in this order:
//
//   CONSOLE E        channel strip: INPUT (LINE) stages the mix to −18 LUFS so every stage after
//                    it works at the level it was designed for; a 24 dB/oct high-pass under the
//                    music (higher when rumble is heard); LMF cuts mud and HMF cuts a broad harsh
//                    lift, each only when the song sits over the CHARACTER's balance there.
//                    Left out when the mix already sits within 0.5 dB of −18 LUFS with no rumble,
//                    mud or edge.
//   DEFUSE           resonance suppressor: DEPTH from how far single rings stand out of the
//                    spectrum between 800 Hz and 12 kHz, and how harsh 2–6 kHz is; lows left alone.
//                    Only when there are rings or harshness to tame (DEPTH over 2.5 dB).
//   OPTO             leveler, for a song whose loudness swings wide (loudness range over 8 LU):
//                    PEAK REDUCTION found by running it over the loudest 20 seconds until they get
//                    1.5–3 dB of smooth optical reduction (more for a wider song), GAIN gives it back.
//   BUS COMP         glue: 2:1, AUTO release, sidechain filter at 90 Hz; THRESHOLD found by running
//                    the compressor over the song's loudest 20 seconds until the loud parts get the
//                    CHARACTER's gain reduction (about 1–2 dB, half for a mix already dense);
//                    MAKE-UP gives that back. Left out for a mix already squashed (loudness range
//                    under 3 LU and peaks under 8 dB over its loudness).
//   VINTAGE TUBE EQ  colour: a low shelf boost where the song lacks weight (60 or 100 Hz) and an
//                    air boost where it lacks top (10 or 12 kHz), boosts only (tube EQ is for lift).
//                    Only when there is weight or air missing.
//   EXCITER          for a top still dull after the tube EQ (more than 2 dB under the balance from
//                    9 to 16 kHz): AIR harmonics above 6.5 kHz (8 kHz for OPEN), more the duller.
//   SCORCH           saturation: four bands of TUBE (low) and TAPE (above) at the CHARACTER's
//                    drives, fully wet (its bands sum back as an allpass, so a part-dry blend would
//                    dip at the crossovers); lighter for a mix already dense, left out of a dense
//                    mix with the CLEAN character.
//   FINISHER         the mastering suite: ASSIST tone and LOUDNESS GAIN as before
//                    (Engine/Kit/FinisherInstaMaster.swift), landed by running FINISHER itself;
//                    CEILING at most −1 dBTP with TRUE PEAK on; the IMAGER narrows the low band
//                    when the bass is wide (mono-safe low end).
//   LUFS METER       the delivery check: integrated loudness, range and true peak of the master,
//                    measured by running the meter over FINISHER's output.
//
// Each stage is decided from the song as it leaves the stage before (every stage is run over the
// render here, offline, the same DSP the master plays), so what the window shows and what plays
// are the same numbers. Off the main thread; `progress` reports each stage as it is decided.

enum InstaMasterChain {
    static let consoleE = "danger.consoleechannel", defuse = "danger.defuse", busComp = "danger.buscomp"
    static let tubeEQ = "danger.studiotubeeq", scorch = "danger.scorch", finisher = "danger.finisher"
    static let lufsMeter = "danger.lufsmeter", opto = "danger.opto", exciter = "danger.stockexciter"
    /// Every plug-in the chain may use, in the order the master plays them.
    static let order = [consoleE, defuse, opto, busComp, tubeEQ, exciter, scorch, finisher, lufsMeter]
    /// The level CONSOLE E's INPUT stages the mix to (integrated LUFS).
    static let stagingLUFS = -18.0
    /// The slot name the chain's plug-ins carry on the master, so a second press finds them.
    static let slotMark = "Insta-Master"

    /// One control moving on the window: travel 0…1 from where it was to where it is set.
    struct Move: Equatable {
        let label: String
        let from: Double
        let to: Double
        let text: String
    }

    /// One plug-in of the chain as decided.
    struct Stage: Equatable, Identifiable {
        var id: String { typeID }
        let typeID: String
        let name: String
        /// What it does in the chain (CHANNEL STRIP, RESONANCES…).
        let role: String
        /// The controls set (full parameter IDs); every other control at its default.
        var values: [String: Double]
        var moves: [Move]
        /// One plain line: what was heard and what was done (or, left out, why).
        var note: String
        /// Its whole value list as it plays (set when it is run).
        var full: [Double] = []
        /// False: the song doesn't need it; it is left out of the chain.
        var needed = true
    }

    /// The finished master as LUFS METER reads it.
    struct Verdict: Equatable {
        var lufs: Double
        var truePeak: Double
        var range: Double
        var aim: Double
        var ceiling: Double
        var loudnessOK: Bool { abs(lufs - aim) <= 1 }
        var peakOK: Bool { truePeak <= ceiling + 0.05 }
        var ready: Bool { loudnessOK && peakOK }
    }

    struct Result {
        var stages: [Stage]
        /// The plug-ins the song didn't need, with why.
        var passed: [Stage]
        /// FINISHER's whole value list as set (every page).
        var finisherValues: [Double]
        var finisher: Finisher.InstaMaster
        /// The mix as it came in.
        var heardLUFS: Double
        var verdict: Verdict
    }

    // MARK: The plug-ins

    static func params(_ typeID: String) -> [KitParam] {
        switch typeID {
        case consoleE: return ConsoleEChannel.params
        case defuse: return Defuse.params
        case busComp: return CompBus.params
        case opto: return CompOpto.params
        case exciter: return StockExciter.params
        case tubeEQ: return VintageTubeEQ.params
        case scorch: return Scorch.params
        case finisher: return Finisher.params
        case lufsMeter: return LufsMeter.params
        default: return []
        }
    }

    static func makeDSP(_ typeID: String) -> KitEffectDSP? {
        switch typeID {
        case consoleE: return ConsoleEChannelDSP()
        case defuse: return DefuseDSP()
        case busComp: return CompBusDSP()
        case opto: return CompOptoDSP()
        case exciter: return StockExciterDSP()
        case tubeEQ: return VintageTubeEQDSP()
        case scorch: return ScorchDSP()
        case finisher: return FinisherDSP()
        case lufsMeter: return LufsMeterDSP()
        default: return nil
        }
    }

    /// A stage's whole value list: its defaults with `values` on top.
    static func values(_ typeID: String, _ set: [String: Double]) -> [Double] {
        KitIndex(params(typeID)).values(from: set)
    }

    /// The saved state of a stage: its whole value list by parameter ID, and `extras`.
    static func state(_ typeID: String, _ values: [Double], extras: KitExtras = KitExtras()) -> KitState {
        var v: [String: Double] = [:]
        for (i, p) in params(typeID).enumerated() where i < values.count { v[p.spec.id.rawValue] = values[i] }
        return KitState(values: v, extras: extras)
    }

    // MARK: Mastering

    /// Masters a render in place (`left`/`right` end up as the finished master). `character`,
    /// `finisherValues` (FINISHER's settings now: CHARACTER, LOUDNESS TARGET, every page) and the
    /// reference (when LOUDNESS TARGET is REFERENCE) steer it. Nil when the song is silent or too
    /// short, or when `cancelled` turns true. Any thread but the audio thread.
    static func master(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: Int, sampleRate: Double,
                       finisherValues: [Double], referenceSpectrum: [Double]? = nil, reference: Finisher.Dynamics? = nil,
                       cancelled: () -> Bool = { false }, progress: (Stage) -> Void = { _ in }) -> Result? {
        guard finisherValues.count == Finisher.params.count else { return nil }
        let character = Int(finisherValues[Finisher.character].rounded())
        let dry = Finisher.hear(left: left, right: right, frames: frames, sampleRate: sampleRate)
        guard dry.dynamics.lufs > -70, dry.envelope.count >= 40 else { return nil }
        var stages: [Stage] = [], passed: [Stage] = []
        /// Runs a needed stage over the song and reports it; a stage not needed is noted only.
        func step(_ s: Stage) -> Bool {
            guard s.needed else { passed.append(s); return !cancelled() }
            var s = s
            s.full = values(s.typeID, s.values)
            guard run(s.typeID, s.full, left: left, right: right, frames: frames, sampleRate: sampleRate,
                      cancelled: cancelled) else { return false }
            stages.append(s); progress(s)
            return !cancelled()
        }
        func heard() -> Finisher.Heard { Finisher.hear(left: left, right: right, frames: frames, sampleRate: sampleRate) }

        // CONSOLE E (from the mix as it came in).
        guard step(consoleStage(dry, character: character)) else { return nil }
        // DEFUSE.
        guard step(defuseStage(heard(), character: character)) else { return nil }
        // OPTO: its peak reduction found on the loudest part.
        guard step(optoStage(heard(), character: character, left: left, right: right, frames: frames, sampleRate: sampleRate))
        else { return nil }
        // BUS COMP: its threshold found on the loudest part.
        guard step(busCompStage(heard(), mixIn: dry.dynamics, character: character, left: left, right: right, frames: frames, sampleRate: sampleRate))
        else { return nil }
        // VINTAGE TUBE EQ, then EXCITER for a top the tube EQ could not lift enough.
        let glued = heard()
        guard step(tubeStage(glued, character: character, sampleRate: sampleRate)) else { return nil }
        guard step(exciterStage(heard(), character: character)) else { return nil }
        // SCORCH.
        guard step(scorchStage(glued, character: character)) else { return nil }

        // FINISHER: what it receives now is the render as it stands.
        let fed = Finisher.hear(left: left, right: right, frames: frames, sampleRate: sampleRate)
        var fv = finisherValues
        let before = finisherValues
        fv[Finisher.ceiling] = min(fv[Finisher.ceiling], -1)
        fv[FinisherSuite.truePeak] = 1
        let wide = lowSideDB(left: left, right: right, frames: frames, sampleRate: sampleRate)
        let lowWidth = FinisherSuite.imgBand(0) + 2
        if wide > -20 {
            fv[FinisherSuite.imgOn] = 1
            fv[FinisherSuite.imgX1] = 120
            fv[lowWidth] = wide > -12 ? 25 : 60
        }
        guard let fm = Finisher.instaMaster(fed, values: fv, left: left, right: right, frames: frames, sampleRate: sampleRate,
                                            referenceSpectrum: referenceSpectrum, reference: reference), !cancelled() else { return nil }
        for i in 0..<6 { fv[Finisher.eq1 + i] = fm.eq[i] }
        fv[Finisher.gain] = fm.gain
        fv[FinisherSuite.input] = fm.input
        if let g = fm.glue { fv[Finisher.glue] = g }
        fv[FinisherSuite.targetLUFS] = min(max(fm.aimLUFS, -24), -5)
        fv[FinisherSuite.assistOn] = 1; fv[FinisherSuite.maxOn] = 1; fv[Finisher.power] = 1
        fv[Finisher.analyze] = 0; fv[FinisherSuite.gainMatch] = 0
        guard run(finisher, fv, left: left, right: right, frames: frames, sampleRate: sampleRate, cancelled: cancelled) else { return nil }
        var finisherStage = finisherStageOf(fm, before: before, after: fv, lowSide: wide)
        finisherStage.full = fv
        stages.append(finisherStage); progress(finisherStage)

        // LUFS METER: the master as delivered.
        let read = meter(left: left, right: right, frames: frames, sampleRate: sampleRate)
        let verdict = Verdict(lufs: read.lufs, truePeak: read.truePeak, range: read.range, aim: fm.aimLUFS, ceiling: fv[Finisher.ceiling])
        var meterStage = meterStageOf(verdict)
        meterStage.full = values(lufsMeter, meterStage.values)
        stages.append(meterStage); progress(meterStage)
        return Result(stages: stages, passed: passed, finisherValues: fv, finisher: fm, heardLUFS: dry.dynamics.lufs, verdict: verdict)
    }

    // MARK: The stages

    /// The deviation from the CHARACTER's balance, smoothed over a third of an octave.
    static func deviation(_ h: Finisher.Heard, character: Int) -> [Double] {
        let d = Finisher.balanceDeviation(spectrum: h.spectrum, character: character)
        let reach = 2      // bands each side (MirrorEQ has 12 bands an octave)
        return d.indices.map { b in
            let lo = max(0, b - reach), hi = min(d.count - 1, b + reach)
            return d[lo...hi].reduce(0, +) / Double(hi - lo + 1)
        }
    }

    /// The band (and its deviation) furthest over the balance between `lo` and `hi` Hz.
    static func peak(_ dev: [Double], from lo: Double, to hi: Double) -> (hz: Double, db: Double) {
        var best = (hz: lo, db: -Double.infinity)
        for b in dev.indices {
            let hz = MirrorEQ.bandHz(b)
            if hz >= lo, hz <= hi, dev[b] > best.db { best = (hz, dev[b]) }
        }
        return best
    }

    /// The mean deviation between `lo` and `hi` Hz.
    static func mean(_ dev: [Double], from lo: Double, to hi: Double) -> Double {
        let picked = dev.indices.filter { MirrorEQ.bandHz($0) >= lo && MirrorEQ.bandHz($0) <= hi }.map { dev[$0] }
        return picked.isEmpty ? 0 : picked.reduce(0, +) / Double(picked.count)
    }

    static func half(_ x: Double) -> Double { (x * 2).rounded() / 2 }

    static func consoleStage(_ h: Finisher.Heard, character: Int) -> Stage {
        let dev = deviation(h, character: character)
        let raw = Finisher.balanceDeviation(spectrum: h.spectrum, character: character)
        let line = min(max(half(stagingLUFS - h.dynamics.lufs), -20), 20)
        // Rumble: what sits under 28 Hz against the 40–90 Hz body.
        let rumble = mean(raw, from: 16, to: 28) - mean(raw, from: 40, to: 90)
        let hpf: Double = rumble > -6 ? 32 : 24
        var v: [String: Double] = ["cee.line": line, "cee.hpfin": 1, "cee.hpf": hpf, "cee.hpfslope": 2]
        var notes = [String(format: "Input %+.1f dB to −18 LUFS", line), "rumble cut under \(Int(hpf)) Hz"]
        let mud = peak(dev, from: 180, to: 600)
        var lmf = 0.0, hmf = 0.0
        if mud.db > 1 {
            lmf = -min(4, half((mud.db - 0.5) * (character == 1 ? 0.4 : 0.8)))
            if lmf < 0 {
                v["cee.lmf"] = lmf; v["cee.lmffreq"] = min(max(mud.hz, 200), 2500); v["cee.lmfq"] = 0.8
                notes.append(String(format: "%.1f dB of mud at %@", lmf, hzText(mud.hz)))
            }
        }
        let harsh = peak(dev, from: 2000, to: 5000)
        if harsh.db > 1.5 {
            hmf = -min(3, half((harsh.db - 1) * 0.7))
            if hmf < 0 {
                v["cee.hmf"] = hmf; v["cee.hmffreq"] = min(max(harsh.hz, 600), 7000); v["cee.hmfq"] = 1
                notes.append(String(format: "%.1f dB of edge at %@", hmf, hzText(harsh.hz)))
            }
        }
        if lmf == 0 && hmf == 0 { notes.append("tone already balanced") }
        var stage = Stage(typeID: consoleE, name: "CONSOLE E", role: "CHANNEL STRIP", values: v,
                          moves: moves(consoleE, v, ["cee.line", "cee.hpf", "cee.lmf", "cee.hmf"]), note: notes.joined(separator: " · "))
        if abs(line) < 0.5 && rumble <= -12 && lmf == 0 && hmf == 0 {
            stage.needed = false
            stage.note = "Already at −18 LUFS with no rumble, mud or edge"
        }
        return stage
    }

    static func defuseStage(_ h: Finisher.Heard, character: Int) -> Stage {
        let raw = Finisher.balanceDeviation(spectrum: h.spectrum, character: character)
        let smooth = deviation(h, character: character)
        // Rings: bands standing out of their own third-octave neighbourhood.
        var rings: [(hz: Double, db: Double)] = []
        for b in raw.indices {
            let hz = MirrorEQ.bandHz(b)
            if hz >= 800, hz <= 12000 { rings.append((hz, max(0, raw[b] - smooth[b]))) }
        }
        rings.sort { $0.db > $1.db }
        let top = rings.prefix(5)
        let ring = top.isEmpty ? 0 : top.map(\.db).reduce(0, +) / Double(top.count)
        let harsh = max(0, mean(smooth, from: 2000, to: 6000))
        let depth = min(max(half(2 + 0.8 * ring + 0.8 * harsh), 2), 8)
        let v: [String: Double] = ["defuse.depth": depth, "defuse.low": 400, "defuse.select": 60]
        let at = top.first.map { hzText($0.hz) } ?? "—"
        let note = depth <= 2.5 ? String(format: "Few rings heard · a light %.1f dB safety touch above 400 Hz", depth)
                                : String(format: "Rings heard around %@ · tamed up to %.1f dB as they happen", at, depth)
        var stage = Stage(typeID: defuse, name: "DEFUSE", role: "RESONANCES", values: v,
                          moves: moves(defuse, v, ["defuse.depth", "defuse.low", "defuse.select"]), note: note)
        if depth <= 2.5 { stage.needed = false; stage.note = "No rings or harshness to tame" }
        return stage
    }

    /// The gain reduction (dB) BUS COMP gives the CHARACTER: punchier characters glue more; a
    /// mix already dense (small loudness range, low peak-to-loudness) gets half.
    static func glueTarget(_ d: Finisher.Dynamics, character: Int) -> Double {
        let base = [1.0, 1.5, 2.0, 1.0][min(max(character, 0), 3)]
        let dense = d.lra < 4 || d.peakDB - d.lufs < 9
        return dense ? base / 2 : base
    }

    static func busCompStage(_ h: Finisher.Heard, mixIn: Finisher.Dynamics, character: Int, left: UnsafePointer<Float>, right: UnsafePointer<Float>,
                             frames: Int, sampleRate: Double) -> Stage {
        let target = glueTarget(h.dynamics, character: character)
        // Squashed as mixed (CONSOLE E's high-pass can lift the peaks of a clipped mix a little).
        if squashed(mixIn) || squashed(h.dynamics) {
            return Stage(typeID: busComp, name: "BUS COMP", role: "GLUE", values: [:], moves: [],
                         note: String(format: "Mix already squashed (range %.1f LU) · no more compression", h.dynamics.lra), needed: false)
        }
        var v: [String: Double] = ["buscomp.ratio": 0, "buscomp.attack": character == 2 || character == 3 ? 5 : 4,
                                   "buscomp.release": 4, "buscomp.hpf": 90]
        let part = loudest(left: left, right: right, frames: frames, sampleRate: sampleRate, seconds: 20)
        func reduction(_ threshold: Double) -> Double {
            var w = v; w["buscomp.threshold"] = threshold; w["buscomp.makeup"] = 0
            return gainReduction(busComp, values(busComp, w), left: left + part.start, right: right + part.start,
                                 frames: part.frames, settle: part.settle, sampleRate: sampleRate)
        }
        var lo = -15.0, hi = 15.0, threshold: Double
        if reduction(hi) >= target { threshold = hi }
        else if reduction(lo) <= target { threshold = lo }
        else {
            for _ in 0..<7 {
                let mid = (lo + hi) / 2
                if reduction(mid) > target { lo = mid } else { hi = mid }
            }
            threshold = half((lo + hi) / 2)
        }
        let got = reduction(threshold)
        v["buscomp.threshold"] = threshold
        v["buscomp.makeup"] = min(max(half(got), 0), 15)
        let note = String(format: "2:1 glue · %.1f dB on the loud parts, given back with make-up · %@ attack, auto release",
                          got, character == 2 || character == 3 ? "30 ms" : "10 ms")
        return Stage(typeID: busComp, name: "BUS COMP", role: "GLUE", values: v,
                     moves: moves(busComp, v, ["buscomp.threshold", "buscomp.ratio", "buscomp.attack", "buscomp.makeup"]), note: note)
    }

    /// A mix already squashed: loudness range under 3 LU and peaks under 8 dB over its loudness.
    static func squashed(_ d: Finisher.Dynamics) -> Bool { d.lra < 3 && d.peakDB - d.lufs < 8 }

    /// OPTO's smooth reduction (dB) on the loud parts of a song whose loudness swings wide.
    static func levelTarget(_ d: Finisher.Dynamics) -> Double { min(3, 1.5 + max(0, d.lra - 8) * 0.4) }

    static func optoStage(_ h: Finisher.Heard, character: Int, left: UnsafePointer<Float>, right: UnsafePointer<Float>,
                          frames: Int, sampleRate: Double) -> Stage {
        var v: [String: Double] = ["opto.mode": 0, "opto.emphasis": 0, "opto.gain": 50, "opto.peak": 0]
        guard h.dynamics.lra > 8 else {
            return Stage(typeID: opto, name: "OPTO", role: "LEVELER", values: v, moves: [],
                         note: String(format: "Loudness range %.1f LU · no leveling needed", h.dynamics.lra), needed: false)
        }
        let target = levelTarget(h.dynamics)
        let part = loudest(left: left, right: right, frames: frames, sampleRate: sampleRate, seconds: 20)
        func reduction(_ peak: Double) -> Double {
            var w = v; w["opto.peak"] = peak
            return gainReduction(opto, values(opto, w), left: left + part.start, right: right + part.start,
                                 frames: part.frames, settle: part.settle, sampleRate: sampleRate)
        }
        // More PEAK REDUCTION, more reduction: halve towards the target.
        var lo = 0.0, hi = 100.0
        if reduction(hi) <= target { lo = hi } else {
            for _ in 0..<7 {
                let mid = (lo + hi) / 2
                if reduction(mid) < target { lo = mid } else { hi = mid }
            }
        }
        let peak = ((lo + hi) / 2).rounded()
        let got = reduction(peak)
        // GAIN gives the reduction back: its pot is unity at 50 and rises with an audio taper.
        var g0 = 50.0, g1 = 100.0
        for _ in 0..<12 {
            let mid = (g0 + g1) / 2
            if CompOpto.gainDB(mid) < got { g0 = mid } else { g1 = mid }
        }
        v["opto.peak"] = peak
        v["opto.gain"] = half((g0 + g1) / 2)
        let note = String(format: "Loudness swings %.1f LU · %.1f dB of smooth optical leveling on the loud parts, given back", h.dynamics.lra, got)
        return Stage(typeID: opto, name: "OPTO", role: "LEVELER", values: v,
                     moves: moves(opto, v, ["opto.peak", "opto.gain"]), note: note)
    }

    /// The boost (dB) the tube EQ gives a sine at `hz` with `set`, against the EQ left flat:
    /// measured by running the EQ, because its passive network's knobs are far from linear.
    static func tubeGainDB(_ set: [String: Double], hz: Double, sampleRate: Double) -> Double {
        let n = max(Int(sampleRate * 0.25), Int(sampleRate * 12 / hz))
        let l = UnsafeMutablePointer<Float>.allocate(capacity: n), r = UnsafeMutablePointer<Float>.allocate(capacity: n)
        defer { l.deallocate(); r.deallocate() }
        func level(_ v: [String: Double]) -> Double {
            for i in 0..<n { let x = Float(sin(2 * Double.pi * hz * Double(i) / sampleRate)) * 0.05; l[i] = x; r[i] = x }
            run(tubeEQ, values(tubeEQ, v), left: l, right: r, frames: n, sampleRate: sampleRate)
            var e = 0.0
            for i in (n / 2)..<n { e += Double(l[i]) * Double(l[i]) }
            return 10 * log10(max(e, 1e-20))
        }
        return level(set) - level([:])
    }

    /// The knob (0…10, tenth steps) whose boost is nearest `db`, by halving (`make` turns a knob
    /// into the stage's settings).
    static func tubeKnob(for db: Double, hz: Double, sampleRate: Double, _ make: (Double) -> [String: Double]) -> (knob: Double, db: Double) {
        guard db > 0.1 else { return (0, 0) }
        var lo = 0.0, hi = 10.0
        for _ in 0..<8 {
            let mid = (lo + hi) / 2
            if tubeGainDB(make(mid), hz: hz, sampleRate: sampleRate) < db { lo = mid } else { hi = mid }
        }
        let tenth = { (k: Double) in (k * 10).rounded() / 10 }
        let pick = [tenth(lo), tenth(hi)].map { k in (knob: k, db: tubeGainDB(make(k), hz: hz, sampleRate: sampleRate)) }
        return pick.min { abs($0.db - db) < abs($1.db - db) }!
    }

    static func tubeStage(_ h: Finisher.Heard, character: Int, sampleRate: Double) -> Stage {
        let dev = deviation(h, character: character)
        var v: [String: Double] = [:]
        var notes: [String] = []
        let low60 = mean(dev, from: 45, to: 75), low100 = mean(dev, from: 75, to: 130)
        // Boosts only, about 60 % of what is missing, at most 4 dB; WARM always leans in a little
        // weight and OPEN a little air.
        let lowWant = min(max(-min(low60, low100) * 0.6, character == 1 ? 1 : 0), 4)
        if lowWant > 0.25 {
            let at60 = low60 <= low100, hz = at60 ? 60.0 : 100.0
            // PUNCH: the boost-and-cut-together trick keeps the weight tight.
            let make = { (k: Double) -> [String: Double] in
                var s: [String: Double] = ["vtube.lowfreq": at60 ? 2 : 3, "vtube.lowboost": k]
                if character == 2 { s["vtube.lowatten"] = (k * 5).rounded() / 10 }
                return s
            }
            let got = tubeKnob(for: lowWant, hz: hz, sampleRate: sampleRate, make)
            if got.knob > 0 {
                v.merge(make(got.knob)) { $1 }
                notes.append(String(format: "weight at %.0f Hz %+.1f dB", hz, got.db))
            }
        }
        let air = mean(dev, from: 9000, to: 16000)
        let airWant = min(max(-air * 0.6, character == 3 ? 1.5 : 0), 4)
        if airWant > 0.25 {
            let hz = character == 3 ? 12000.0 : 10000.0
            let make = { (k: Double) -> [String: Double] in
                ["vtube.highfreq": character == 3 ? 5 : 4, "vtube.highboost": k, "vtube.bandwidth": 5]
            }
            let got = tubeKnob(for: airWant, hz: hz, sampleRate: sampleRate, make)
            if got.knob > 0 {
                v.merge(make(got.knob)) { $1 }
                notes.append(String(format: "air at %.0f kHz %+.1f dB", hz / 1000, got.db))
            }
        }
        let note = notes.isEmpty ? "Lows and top already full · nothing to lift" : "Tube lift: " + notes.joined(separator: " · ")
        return Stage(typeID: tubeEQ, name: "VINTAGE TUBE EQ", role: "TONE", values: v,
                     moves: moves(tubeEQ, v, ["vtube.lowboost", "vtube.lowatten", "vtube.highboost"]), note: note, needed: !notes.isEmpty)
    }

    /// How far the top (9–16 kHz) sits under the CHARACTER's balance (dB, 0 when it doesn't).
    static func airDeficit(_ h: Finisher.Heard, character: Int) -> Double {
        max(0, -mean(deviation(h, character: character), from: 9000, to: 16000))
    }

    static func exciterStage(_ h: Finisher.Heard, character: Int) -> Stage {
        let deficit = airDeficit(h, character: character)
        let hz = character == 3 ? 8000.0 : 6500.0
        let harmonics = min(max(half(10 + 6 * (deficit - 2)), 10), 40)
        let v: [String: Double] = ["exciter.color": 1, "exciter.frequency": hz, "exciter.drive": 30,
                                   "exciter.harmonics": harmonics, "exciter.mix": 100, "exciter.output": 0]
        guard deficit > 2 else {
            return Stage(typeID: exciter, name: "EXCITER", role: "AIR", values: v, moves: [],
                         note: "Top bright enough · no harmonics added", needed: false)
        }
        return Stage(typeID: exciter, name: "EXCITER", role: "AIR", values: v,
                     moves: moves(exciter, v, ["exciter.frequency", "exciter.harmonics", "exciter.mix"]),
                     note: String(format: "Top still %.1f dB dull · %.0f %% air harmonics above %@", deficit, harmonics, hzText(hz)))
    }

    static func scorchStage(_ h: Finisher.Heard, character: Int) -> Stage {
        let c = min(max(character, 0), 3)
        // Fully wet: SCORCH's bands sum back as an allpass, so a part-dry blend would dip at
        // each crossover; DRIVE alone sets how much (the level is set back after each curve).
        let drives: [[Double]] = [[1, 0.5, 0.5, 0], [3, 2, 1.5, 0.5], [2.5, 2, 1.5, 0.5], [1, 0.5, 1, 1.5]]
        let dense = h.dynamics.peakDB - h.dynamics.lufs < 9
        let scale = dense ? 0.6 : 1.0
        var v: [String: Double] = ["scorch.mix": 100]
        for b in 0..<Scorch.bandCount {
            v["scorch.drive\(b + 1)"] = half(drives[c][b] * scale)
            v["scorch.type\(b + 1)"] = b == 0 ? 1 : 0
        }
        let note = String(format: "Tube warmth on the lows (+%.1f dB drive), tape on the mids and top%@",
                          v["scorch.drive1"] ?? 0, dense ? " · lighter, the mix is already dense" : "")
        if dense && c == 0 {
            return Stage(typeID: scorch, name: "SCORCH", role: "SATURATION", values: v, moves: [],
                         note: "Dense mix, CLEAN character · no saturation", needed: false)
        }
        return Stage(typeID: scorch, name: "SCORCH", role: "SATURATION", values: v,
                     moves: moves(scorch, v, ["scorch.drive1", "scorch.drive2", "scorch.drive3", "scorch.drive4"]), note: note)
    }

    static func finisherStageOf(_ fm: Finisher.InstaMaster, before: [Double], after: [Double], lowSide: Double) -> Stage {
        let ids = ["finisher.gain", "finisher.eq1", "finisher.eq3", "finisher.eq6", "finisher.img.width1", "finisher.ceiling"]
        let p = Finisher.params
        var mv: [Move] = []
        for id in ids {
            let i = Finisher.ix[id], spec = p[i].spec
            guard id == "finisher.gain" || before[i] != after[i] || id == "finisher.ceiling" else { continue }
            mv.append(Move(label: spec.label, from: spec.normalized(before[i]), to: spec.normalized(after[i]), text: spec.formatted(after[i])))
        }
        let aim = fm.matched ? "matched the reference" : String(format: "aimed at %.0f LUFS", fm.aimLUFS)
        let mono = lowSide > -20 ? " · bass under 120 Hz narrowed" : ""
        let note = String(format: "Tone set, %@ · LOUDNESS GAIN %+.1f dB · ceiling %.1f dBTP%@", aim, fm.gain, after[Finisher.ceiling], mono)
        var set: [String: Double] = [:]
        for (i, prm) in p.enumerated() where before[i] != after[i] { set[prm.spec.id.rawValue] = after[i] }
        return Stage(typeID: finisher, name: "FINISHER", role: "MASTERING", values: set, moves: mv, note: note)
    }

    static func meterStageOf(_ v: Verdict) -> Stage {
        let target = LufsMeter.targetValues.enumerated().min { abs($0.element - v.aim) < abs($1.element - v.aim) }?.offset ?? 0
        let set: [String: Double] = ["lufs.target": Double(target)]
        let mv = [Move(label: "INTEGRATED", from: 0, to: min(max((v.lufs + 30) / 25, 0), 1), text: String(format: "%.1f LUFS", v.lufs)),
                  Move(label: "TRUE PEAK", from: 0, to: min(max((v.truePeak + 12) / 12, 0), 1), text: String(format: "%.1f dBTP", v.truePeak)),
                  Move(label: "RANGE", from: 0, to: min(max(v.range / 20, 0), 1), text: String(format: "%.1f LU", v.range))]
        let note = v.ready ? "Ready to deliver: on target, peaks under the ceiling"
                           : (v.peakOK ? "Peaks safe; loudness off the target" : "Peaks over the ceiling")
        return Stage(typeID: lufsMeter, name: "LUFS METER", role: "DELIVERY CHECK", values: set, moves: mv, note: note)
    }

    /// The moves for the listed controls (from their defaults to the stage's values); controls
    /// the stage leaves at their default are not shown.
    static func moves(_ typeID: String, _ set: [String: Double], _ ids: [String]) -> [Move] {
        let index = KitIndex(params(typeID))
        return ids.compactMap { id in
            guard let i = index.lookup(id), let to = set[id] else { return nil }
            let spec = index.params[i].spec
            return Move(label: spec.label, from: spec.normalized(spec.defaultValue), to: spec.normalized(to), text: spec.formatted(to))
        }
    }

    static func hzText(_ hz: Double) -> String {
        hz >= 1000 ? String(format: "%.1f kHz", hz / 1000) : String(format: "%.0f Hz", hz)
    }

    // MARK: Running plug-ins offline

    /// Runs one stage over the song in place, its latency taken back out so the song stays where
    /// it was (the tail is flushed with silence). False when cancelled.
    @discardableResult
    static func run(_ typeID: String, _ values: [Double], left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>,
                    frames: Int, sampleRate: Double, cancelled: () -> Bool = { false }) -> Bool {
        guard let dsp = makeDSP(typeID), values.count == params(typeID).count else { return false }
        let block = 512
        dsp.prepare(sampleRate: sampleRate, maximumFrames: block)
        let latency = dsp.latencySamples
        let l = UnsafeMutablePointer<Float>.allocate(capacity: block), r = UnsafeMutablePointer<Float>.allocate(capacity: block)
        defer { l.deallocate(); r.deallocate() }
        var finished = true
        values.withUnsafeBufferPointer { vp in
            let kv = KitValues(base: vp.baseAddress!)
            let total = frames + latency
            var at = 0, blocks = 0
            while at < total {
                blocks += 1
                if blocks & 255 == 0, cancelled() { finished = false; return }
                let n = min(block, total - at)
                for i in 0..<n {
                    let j = at + i
                    l[i] = j < frames ? left[j] : 0; r[i] = j < frames ? right[j] : 0
                }
                dsp.process(StereoBlock(left: l, right: r, frames: n), kv)
                for i in 0..<n {
                    let j = at + i - latency
                    if j >= 0 && j < frames { left[j] = l[i]; right[j] = r[i] }
                }
                at += n
            }
        }
        return finished
    }

    /// The song's loudest stretch of `seconds` (mid level per second), with up to a second
    /// before it to settle a compressor: where it starts, its length and the settle frames.
    static func loudest(left: UnsafePointer<Float>, right: UnsafePointer<Float>, frames: Int, sampleRate: Double,
                        seconds: Double) -> (start: Int, frames: Int, settle: Int) {
        let second = max(1, Int(sampleRate))
        let want = Int(seconds) * second
        guard frames > want + second else { return (0, frames, 0) }
        var energy: [Double] = []
        var at = 0
        while at + second <= frames {
            var s = 0.0
            for i in at..<(at + second) { let m = Double(left[i] + right[i]); s += m * m }
            energy.append(s); at += second
        }
        let span = Int(seconds)
        var best = 0, bestSum = -1.0, sum = energy.prefix(span).reduce(0, +)
        for s in 0...(energy.count - span) {
            if s > 0 { sum += energy[s + span - 1] - energy[s - 1] }
            if sum > bestSum { bestSum = sum; best = s }
        }
        let settle = best > 0 ? second : 0
        return (best * second - settle, want + settle, settle)
    }

    /// The average gain reduction (dB) a plug-in gives the loud parts of a stretch: input against
    /// output level per 100 ms, over the blocks within 10 dB of the loudest, after `settle` frames.
    static func gainReduction(_ typeID: String, _ values: [Double], left: UnsafePointer<Float>, right: UnsafePointer<Float>,
                              frames: Int, settle: Int, sampleRate: Double) -> Double {
        let l = UnsafeMutablePointer<Float>.allocate(capacity: frames), r = UnsafeMutablePointer<Float>.allocate(capacity: frames)
        defer { l.deallocate(); r.deallocate() }
        l.update(from: left, count: frames); r.update(from: right, count: frames)
        run(typeID, values, left: l, right: r, frames: frames, sampleRate: sampleRate)
        let step = max(1, Int(sampleRate / 10))
        var pairs: [(inDB: Double, outDB: Double)] = []
        var at = settle
        while at + step <= frames {
            var a = 0.0, b = 0.0
            for i in at..<(at + step) {
                a += Double(left[i]) * Double(left[i]) + Double(right[i]) * Double(right[i])
                b += Double(l[i]) * Double(l[i]) + Double(r[i]) * Double(r[i])
            }
            pairs.append((10 * log10(max(a, 1e-20)), 10 * log10(max(b, 1e-20))))
            at += step
        }
        guard let top = pairs.map(\.inDB).max() else { return 0 }
        let loud = pairs.filter { $0.inDB > top - 10 }
        return loud.isEmpty ? 0 : loud.map { $0.inDB - $0.outDB }.reduce(0, +) / Double(loud.count)
    }

    /// Side against mid below 150 Hz (dB): how wide the bass is. −120 for a mono song.
    static func lowSideDB(left: UnsafePointer<Float>, right: UnsafePointer<Float>, frames: Int, sampleRate: Double) -> Double {
        // RBJ low-pass, Q 0.707, at 150 Hz, on mid and side.
        let w = 2 * Double.pi * 150 / sampleRate, alpha = sin(w) / (2 * 0.70710678)
        let a0 = 1 + alpha
        let b0 = (1 - cos(w)) / 2 / a0, b1 = (1 - cos(w)) / a0, a1 = -2 * cos(w) / a0, a2 = (1 - alpha) / a0
        var m = (0.0, 0.0, 0.0, 0.0), s = (0.0, 0.0, 0.0, 0.0)     // x1, x2, y1, y2
        var em = 0.0, es = 0.0
        for i in 0..<frames {
            let xm = Double(left[i] + right[i]) * 0.5, xs = Double(left[i] - right[i]) * 0.5
            let ym = b0 * xm + b1 * m.0 + b0 * m.1 - a1 * m.2 - a2 * m.3
            m = (xm, m.0, ym, m.2)
            let ys = b0 * xs + b1 * s.0 + b0 * s.1 - a1 * s.2 - a2 * s.3
            s = (xs, s.0, ys, s.2)
            em += ym * ym; es += ys * ys
        }
        guard em > 1e-12 else { return -120 }
        return es > 1e-20 ? 10 * log10(es / em) : -120
    }

    /// LUFS METER run over the song: integrated loudness, loudness range, true peak (both sides).
    static func meter(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: Int,
                      sampleRate: Double) -> (lufs: Double, range: Double, truePeak: Double) {
        let dsp = LufsMeterDSP()
        let block = 512
        dsp.prepare(sampleRate: sampleRate, maximumFrames: block)
        let v = values(lufsMeter, [:])
        let out = UnsafeMutablePointer<Float>.allocate(capacity: KitMailbox.meterCount)
        defer { out.deallocate() }
        out.initialize(repeating: 0, count: KitMailbox.meterCount)
        v.withUnsafeBufferPointer { vp in
            let kv = KitValues(base: vp.baseAddress!)
            var at = 0
            while at < frames {
                let n = min(block, frames - at)
                dsp.process(StereoBlock(left: left + at, right: right + at, frames: n), kv)
                at += n
            }
        }
        dsp.meter(out)
        typealias M = LufsMeter.Meter
        return (Double(out[M.integrated]), Double(out[M.range]), Double(max(out[M.truePeakL], out[M.truePeakR])))
    }
}
