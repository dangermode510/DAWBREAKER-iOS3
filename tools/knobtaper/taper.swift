import Foundation
// The knob taper audit's measurements (tools/knobtaper/check.sh), shared by every plug-in family.
// For each continuous control, at every 1 % of its travel (0 … 100):
//   READOUT  the text the knob shows has its unit (%, dB, Hz, ms, s, st, ct …), reads back to the
//            same travel, and moves one way only.
//   TRAVEL   rendered on the program material (KD.music): no 10 % span is flat (the sound must
//            keep changing), the first 1 % already moves it, and it never falls back.
//   EVEN     amount knobs (their readout is a percentage of the effect: MIX, DEPTH, AMOUNT …):
//            how far the sound has moved from 0 % (difference signal, RMS against the full
//            0 → 100 % difference) stays within EVEN.band points of the readout, and 10 % already
//            gives at least EVEN.firstTen of it. A Mix knob's wet share follows MixLaw, which
//            stays inside the band (23 % → 36 %, 50 % → 67 %).
//   EXACT    controls with a physical readout (dB of level, Hz of a corner, ms of a delay …):
//            the quantity measured from the output equals what the readout says (probes.swift).
//   RESPONSE the control jumped from 20 % to 80 % (and back) mid-sound: the output gets 90 % of
//            the way to the steady 80 % sound within RESPONSE.limitMs, and the jump adds no click
//            (energy above 8 kHz over what either steady setting has there).
enum Taper {
    static let rate = 48_000.0, frames = 256
    /// Short renders: 0.8 s, measured after 0.3 s.
    static let count = Int(0.8 * rate), skip = Int(0.3 * rate)
    static let music: ([Float], [Float]) = (Array(KD.music.0.prefix(count)), Array(KD.music.1.prefix(count)))
    /// 200 Hz at −18 dBFS: next to nothing above 8 kHz, so a click shows.
    static let lowSine: ([Float], [Float]) = {
        let l = (0..<count).map { Float(sin(Double($0) * 2 * .pi * 200 / rate) * 0.125) }
        return (l, l)
    }()
    static let percents = Array(0...100)
    /// The readout a knob shows: its spec's formatting, unless a family's face has its own text
    /// (MS26's panel readouts, `MS26ValueText`), which its runner sets here.
    nonisolated(unsafe) static var face: ((ParameterSpec, Double, Double?) -> String)? = nil
    static func text(_ s: ParameterSpec, _ v: Double, context: Double?) -> String { face?(s, v, context) ?? s.formatted(v, context: context) }

    // MARK: READOUT

    /// The number in a readout, signed the way the knob moves (L / R and cut / boost), or nil
    /// when the text is a name (a note value, a vowel, OFF).
    static func number(_ text: String) -> Double? {
        if text.contains("inf") || text.contains("∞") { return text.hasPrefix("-") || text.hasPrefix("−") ? -.infinity : .infinity }
        var t = text
        var sign = 1.0
        if t.hasPrefix("L") && !t.hasPrefix("LO") { sign = -1; t.removeFirst() } else if t.hasPrefix("R") && !t.hasPrefix("RE") { t.removeFirst() }
        if t == "C" || t == "" { return 0 }
        let scalars = Array(t.unicodeScalars)
        var i = 0
        while i < scalars.count, !(CharacterSet.decimalDigits.contains(scalars[i]) || ((scalars[i] == "-" || scalars[i] == "+" || scalars[i] == "−") && i + 1 < scalars.count && CharacterSet.decimalDigits.contains(scalars[i + 1]))) { i += 1 }
        guard i < scalars.count else { return nil }
        var j = i + 1
        while j < scalars.count, CharacterSet.decimalDigits.contains(scalars[j]) || scalars[j] == "." { j += 1 }
        let raw = String(String.UnicodeScalarView(scalars[i..<j])).replacingOccurrences(of: "−", with: "-")
        guard var v = Double(raw) else { return nil }
        let rest = String(String.UnicodeScalarView(scalars[j...]))
        if rest.hasPrefix(" kHz") || rest.hasPrefix("k") { v *= 1000 }
        if rest.hasPrefix(" s") { v *= 1000 }            // seconds read as ms, so 900 ms → 1.00 s still rises
        if rest.hasPrefix(" µs") { v /= 1000 }
        return v * sign
    }
    static let units = ["%", "dB", "Hz", "ms", "µs", " s", "st", "ct", "oct", ":1", "°", "×", "bit", "Q ", " m", "ips", "rpm", "Ω", "voice", "stage", "taps", "cents", "semitones", "BPM", " /s"]
    /// A readout that is a name rather than a quantity (a note value, a vowel, a pan position).
    static func isName(_ text: String) -> Bool {
        text.range(of: #"^(FREE|OFF|OUT|MONO|AUTO|HOLD|C|[LR] ?[0-9]+( %)?|[0-9]+/[0-9]+[TD.]?|[0-9]+ BARS?|1 BAR|[AEIOU](–[AEIOU] [0-9]+%)?)$"#, options: .regularExpression) != nil
    }

    /// Problems with the readout over the whole travel.
    static func readout(_ s: ParameterSpec, context: Double? = nil) -> [String] {
        var out: [String] = []
        var last: Double? = nil, direction = 0.0
        for p in percents {
            let u = Double(p) / 100, v = s.denormalized(u)
            let back = s.normalized(v)
            let text = Taper.text(s, v, context: context)
            // A detent (a filter's OUT stretch) reads back to its start: fine when it shows the same.
            if abs(back - u) > 1e-6 && Taper.text(s, s.denormalized(back), context: context) != text { out.append(String(format: "%d %% reads back as %.4f %%", p, back * 100)); break }
            if !units.contains(where: { text.contains($0) }) && !isName(text) { out.append("\(p) %: \"\(text)\" has no unit"); break }
            guard !isName(text), let n = number(text) else { continue }
            if let l = last, n != l {
                let d: Double = n > l ? 1 : -1
                if direction == 0 { direction = d } else if d != direction { out.append("\(p) %: \"\(text)\" turns back"); break }
            }
            last = n
        }
        return out
    }

    // MARK: TRAVEL and EVEN

    static func power(_ a: ([Float], [Float]), minus b: ([Float], [Float])? = nil) -> Double {
        var e = 0.0
        for i in skip..<a.0.count {
            let x = Double(a.0[i] - (b?.0[i] ?? 0)), y = Double(a.1[i] - (b?.1[i] ?? 0))
            e += (x * x + y * y) / 2
        }
        return e / Double(max(1, a.0.count - skip))
    }

    struct Sweep {
        /// Per percent: RMS of the difference from 0 %, as a share (0 … 1) of the 0 → 100 % one.
        var moved: [Double] = []
        /// Per percent: the heard change from 0 % (KD.delta score, dB).
        var heard: [Double] = []
        /// The whole 0 → 100 % difference against the 0 % sound, dB.
        var swingDB = -120.0
        var problems: [String] = []
        var silent: Bool { swingDB < -60 }
        func share(_ p: Int) -> Double { 100 * moved[p] }
        var line: String { [1, 5, 10, 20, 25, 50, 75, 90].map { String(format: "%d:%.0f", $0, share($0)) }.joined(separator: " ") }
    }

    static let flatDiffDB = -30.0, flatHeardShare = 0.015, flatHeardDB = 0.1, firstPercentDB = -50.0
    enum EVEN { static let band = 20.0, firstTen = 4.0 }

    /// `render(u)`: the output with the control at travel u (0 … 1). `even`: hold it to EVEN too.
    static func sweep(even: Bool, _ render: (Double) -> ([Float], [Float])) -> Sweep {
        let outs = percents.map { render(Double($0) / 100) }
        var r = Sweep()
        let ref = max(power(outs[0]), 1e-12)
        let swing = max(power(outs[100], minus: outs[0]), 1e-24)
        r.swingDB = KD.db(swing / ref)
        r.moved = outs.map { (power($0, minus: outs[0]) / swing).squareRoot() }
        let tone = KD.Tone(wobbleCents: 0, amDB: 0)
        let shots = outs.map { (KD.shot($0.0, $0.1, skip: Double(skip) / rate), tone) }
        r.heard = shots.map { KD.delta(shots[0], $0).score }
        if r.silent { return r }
        let heardMax = r.heard.max() ?? 0
        for p in stride(from: 0, through: 90, by: 1) {
            let d = KD.db(power(outs[p + 10], minus: outs[p]) / swing), h = KD.delta(shots[p], shots[p + 10]).score
            if d < flatDiffDB && h < max(flatHeardDB, flatHeardShare * heardMax) {
                r.problems.append(String(format: "flat %d→%d %% (%.0f dB of the swing, heard %.2f dB)", p, p + 10, d, h)); break
            }
        }
        let first = KD.db(power(outs[1], minus: outs[0]) / swing)
        if first < firstPercentDB && r.heard[1] < 0.01 { r.problems.append(String(format: "1 %% does nothing (%.0f dB of the swing)", first)) }
        if even {
            if r.share(10) < EVEN.firstTen { r.problems.append(String(format: "dead low end: 10 %% gives %.0f %% of the effect", r.share(10))) }
            var worst = 0, worstGap = 0.0
            for p in 5...95 { let gap = r.share(p) - Double(p); if abs(gap) > abs(worstGap) { worst = p; worstGap = gap } }
            if abs(worstGap) > EVEN.band { r.problems.append(String(format: "uneven: %d %% gives %.0f %% of the effect", worst, r.share(worst))) }
        }
        // An amount moves away from 0 %: never back by more than a fifth of the swing. (A time,
        // rate or size changes the sound everywhere at once: no direction to keep.)
        var best = 0.0
        for p in percents where p > 0 && even {
            if r.moved[p] < best - 0.2 { r.problems.append(String(format: "falls back at %d %% (%.0f %% after %.0f %%)", p, 100 * r.moved[p], 100 * best)); break }
            best = max(best, r.moved[p])
        }
        return r
    }

    // MARK: RESPONSE

    /// limitMs: the glide's lag behind an instant jump (90 % of a step in 4.6 ms, the last few %
    /// of a large level rise read in linear amplitude take a little longer). A click: a 1 ms burst
    /// above 8 kHz over 6 dB louder than either steady setting has there AND above clickFloorDB,
    /// 40 dB under the −18 dBFS test tone (or under the louder steady setting, when the knob
    /// raises the level above it).
    enum RESPONSE { static let limitMs = 8.0, clickDB = 6.0, clickFloorDB = -58.0, settleMs = 300.0 }
    struct Response {
        /// Milliseconds to 90 % of the way, nil when the sound carries memory of the old setting
        /// (echoes, a tail, an LFO's phase) and never meets the steady render.
        var ms: Double?
        /// Worst high-band excess the jump adds (dB over the steady renders), and its level (dBFS).
        var clickDB = -120.0, clickLevelDB = -120.0, clickFloorDB = RESPONSE.clickFloorDB
        var problems: [String] = []
    }
    /// Frame the jump lands on (a block boundary, 0.4 s in).
    static let jumpFrame = Int(0.4 * rate) / frames * frames

    /// Milliseconds after the jump until `jumped` stays within 10 % of the way from `steadyB`
    /// (the distance between the two steady settings = 100 %); nil when it never settles there.
    static func arrival(_ jumped: ([Float], [Float]), _ steadyA: ([Float], [Float]), _ steadyB: ([Float], [Float])) -> Double? {
        // 0.5 ms steps: the jumped output's distance from the steady 80 % one over the next
        // 1 ms, against the two steady settings' distance over the 10 ms around it.
        let w = Int(0.0005 * rate), near = Int(0.001 * rate), span = Int(0.005 * rate)
        var reached: Double? = nil
        var i = jumpFrame
        var below = 0
        while i + span < jumped.0.count && Double(i - jumpFrame) / rate * 1000 < RESPONSE.settleMs {
            var num = 0.0, den = 0.0, sig = 0.0
            for k in i..<(i + near) {
                let x = Double(jumped.0[k] - steadyB.0[k]), y = Double(jumped.1[k] - steadyB.1[k])
                num += x * x + y * y
            }
            for k in (i - span)..<(i + span) {
                let u = Double(steadyA.0[k] - steadyB.0[k]), v = Double(steadyA.1[k] - steadyB.1[k])
                den += u * u + v * v
                sig += Double(steadyB.0[k] * steadyB.0[k] + steadyB.1[k] * steadyB.1[k])
            }
            num /= Double(near); den /= Double(2 * span); sig /= Double(2 * span)
            // The two settings sound alike here (under −80 dB of the program apart).
            if den < max(1e-14, sig * 1e-8) { reached = 0; break }
            if (num / den).squareRoot() < 0.1 { below += 1; if below == 1 { reached = Double(i + near - jumpFrame) / rate * 1000 } } else { below = 0; reached = nil }
            if below >= 20 { break }
            i += w
        }
        if below < 20 && reached != 0 { reached = nil }
        return reached
    }

    /// `render(start, jumpTo, instant, input)`: the output starting at travel `start`, jumping to
    /// `jumpTo` at `jumpFrame` (nil: no jump); `instant`: with no glide (the reference: what the
    /// sound itself needs to get there, a low filter's ring, a detector's attack).
    static func response(_ render: (Double, Double?, Bool, ([Float], [Float])) -> ([Float], [Float])) -> Response {
        var r = Response()
        var worstMs: Double? = 0
        for (a, b) in [(0.2, 0.8), (0.8, 0.2)] {
            let steadyB = render(b, nil, false, music), steadyA = render(a, nil, false, music)
            let glided = arrival(render(a, b, false, music), steadyA, steadyB)
            let instant = arrival(render(a, b, true, music), steadyA, steadyB)
            // No instant arrival: the sound itself never meets the steady render (a resonance
            // ringing on, a tail): it keeps memory, as when the glided one never arrives.
            let lag: Double? = instant == nil ? nil : glided.map { $0 - instant! }
            switch (worstMs, lag) {
            case (.some(let o), .some(let n)): worstMs = max(o, n)
            default: worstMs = nil
            }
            // Click: 8 kHz high-pass energy, 1 ms windows over the 30 ms after the jump.
            let jl = render(a, b, false, lowSine), sa = render(a, nil, false, lowSine), sb = render(b, nil, false, lowSine)
            func hp(_ x: [Float]) -> [Double] {
                var f = KDBiquad(highpass: 8000, q: 0.707)
                return x.map { f.run(Double($0)) }
            }
            let hj = hp(jl.0), ha = hp(sa.0), hb = hp(sb.0)
            let cw = Int(0.001 * rate)
            // The floor sits 40 dB under the louder steady setting (the −18 dBFS tone at unity: −58
            // dBFS), so a knob that raises the level by 14 dB is held to the same 40 dB margin.
            var loud = 0.0
            for m in jumpFrame..<(jumpFrame + Int(0.03 * rate)) { loud = max(loud, Double(sa.0[m] * sa.0[m]), Double(sb.0[m] * sb.0[m])) }
            let floor = max(RESPONSE.clickFloorDB, KD.db(loud / 2) - 40)
            for k in stride(from: jumpFrame - cw, to: jumpFrame + Int(0.03 * rate), by: cw) {
                var ej = 0.0, ea = 0.0, eb = 0.0
                for m in k..<(k + cw) { ej += hj[m] * hj[m]; ea += ha[m] * ha[m]; eb += hb[m] * hb[m] }
                let over = KD.db(ej / max(ea, eb, 1e-14)), level = KD.db(ej / Double(cw))
                if level > floor && over > r.clickDB { r.clickDB = over; r.clickLevelDB = level; r.clickFloorDB = floor }
            }
        }
        r.ms = worstMs
        if let ms = worstMs, ms > RESPONSE.limitMs { r.problems.append(String(format: "slow: %.1f ms to 90 %%", ms)) }
        if r.clickDB > RESPONSE.clickDB && r.clickLevelDB > r.clickFloorDB { r.problems.append(String(format: "click: +%.0f dB above 8 kHz (%.0f dBFS)", r.clickDB, r.clickLevelDB)) }
        return r
    }
}

extension KDBiquad {
    init(highpass f: Double, q: Double) {
        self.init(bandpass: f, q: q)
        let w = 2 * Double.pi * f / KD.rate, al = sin(w) / (2 * q), a0 = 1 + al, c = cos(w)
        b0 = (1 + c) / 2 / a0; b1 = -(1 + c) / a0; b2 = (1 + c) / 2 / a0; a1 = -2 * c / a0; a2 = (1 - al) / a0
    }
}

/// Which knobs are amounts: their readout is a percentage of the whole effect (so EVEN applies).
enum KnobClass {
    /// Knobs that set a time constant (a detector's attack or release, a gate's hold): what they
    /// change unfolds over that time, so RESPONSE times only their clicks.
    static let timeWords = ["ATTACK", "DECAY", "RELEASE", "HOLD", "RECOVERY", "SMOOTH", "DUTY"]
    static func setsATime(_ s: ParameterSpec) -> Bool { timeWords.contains { s.label.uppercased().contains($0) } }
    /// An instrument's pitch controls: after a move the oscillators run at the new pitch at once,
    /// but their phase differs from a render that started there, so no arrival time exists.
    static let pitchWords = ["TUNE", "FINE", "RATIO", "PITCH", "SPREAD", "DETUNE"]
    static func setsAPitch(_ s: ParameterSpec) -> Bool { pitchWords.contains { s.label.uppercased().contains($0) } }
    /// Controls whose every move is a click by nature, with the reason the report gives.
    static let clickByDesign: [ParameterID: String] = [
        "phono.crackle": "the crackle itself is clicks",
        "crush.rate": "sample-rate reduction: each new rate re-steps the waveform",
        "crush.bits": "bit depth: each new depth re-steps the waveform",
        "dd.rate": "sample-rate reduction: each new rate re-steps the waveform",
        "dd.bits": "bit depth: each new depth re-steps the waveform",
        "lofi.bits": "bit depth: each new depth re-steps the waveform",
        "mc.voices": "a whole voice joins or leaves",
        "p10.stages": "a pair of all-pass stages joins or leaves (a different notch count)",
        "vector.lfo1": "an LFO's rate: its phase runs on from where it was, so the sound sits elsewhere than in a steady render; nothing jumps",
        "vector.lfo2": "an LFO's rate: its phase runs on from where it was, so the sound sits elsewhere than in a steady render; nothing jumps",
        "pulse.crush": "sample-rate and bit reduction: each new setting re-steps the waveform",
        "volt.lfoRate": "an LFO's rate: its phase runs on from where it was, so the filter sits elsewhere than in a steady render; nothing jumps",
        "volt.tableEnv": "sweeps through the wavetable's frames on the way: a fast move is heard as a short sweep",
        "volt.table": "sweeps through the wavetable's frames on the way: a fast move is heard as a short sweep",
        "btl.gain": "the power supply sags about 12 ms after a gain rise, so the first moment is hotter (a 30 ms glide still does it)",
    ]
    /// Controls whose sound is a deliberate glide (a tape motor's inertia): a move bends the
    /// pitch on the way, so RESPONSE neither times nor click-tests them.
    static let glideByDesign: [ParameterID: String] = [
        "te.time": "tape motor: the repeats bend in pitch while the speed changes",
        "tape.time": "tape motor: the repeats bend in pitch while the speed changes",
        "lofi.wow": "moves a modulated delay: glides about 20 ms so the pitch bends instead of zipping",
        "lofi.flutter": "moves a modulated delay: glides about 20 ms so the pitch bends instead of zipping",
        "ch.delay": "moves a modulated delay: glides about 20 ms so the pitch bends instead of zipping",
        "mc.delay": "moves a modulated delay: glides about 20 ms so the pitch bends instead of zipping",
        "fm.carrier": "sets the FM swing's delay: glides about 20 ms so the pitch bends instead of zipping",
        "flange.delay": "moves a modulated delay: glides 10 ms so the pitch bends instead of zipping",
        "tc.wow": "moves a modulated delay: glides about 20 ms so the pitch bends instead of zipping",
        "tc.flutter": "moves a modulated delay: glides about 20 ms so the pitch bends instead of zipping",
        "spring.tension": "sets the springs' delay length: glides 20 ms so the tank bends instead of zipping",
        "halo.size": "sets the tank's line lengths: they move a quarter sample per sample, so the tail bends instead of clicking",
    ]
    /// Knobs whose glide is the usual 1.5 ms but whose filter takes longer to settle at the new
    /// setting (a low crossover's phase, a resonant or formant filter's ring): RESPONSE reports the
    /// time and does not fail it (the knob itself is heard at once).
    static let settlesByDesign: [ParameterID: String] = [
        "fc.cutoff": "resonant ladder: the cutoff glides 3.5 ms so the resonance sweeps instead of zapping, then rings in",
        "fc.env": "resonant ladder: the ring at the old sweep dies away",
        "ff.vowela": "three formant resonances ring in at the new vowel",
        "ff.morph": "three formant resonances ring in at the new vowel",
        "vowel.morph": "three formant resonances ring in at the new vowel",
        "follow.cutoff": "resonant filter: the ring at the old cutoff dies away",
        "im.bassfreq": "a 20 to 250 Hz crossover: its phase settles over a few cycles of the bass",
        "dist.lowcut": "a 20 to 500 Hz high-pass ahead of the clipper: its phase settles over a few cycles",
        "finisher.eq1": "a 60 Hz shelf: its phase settles over a few cycles of the bass",
        "finisher.eqamount": "scales every band; the test turns SUB up, and its 60 Hz shelf's phase settles over a few cycles of the bass",
        "spectra.colorB": "COLOR switches the ADDITIVE engine's even partials in and out: one coming back starts at a different phase than in a steady render (the tone is heard at once)",
        "grain.start": "grains already playing finish at the old START; new ones (24 a second) start at the new one",
        "grain.end": "grains already playing finish at the old END; new ones (24 a second) play to the new one",
    ]
    /// Words of controls that act only on what crosses a level (a threshold, a detector's
    /// timing, a limiter's drive): on the test program part of their travel has nothing to act on.
    static let levelWords = ["THRESH", "RATIO", "ATTACK", "RELEASE", "SENS", "RANGE", "PEAK", "CEILING", "KNEE", "RECOVERY"]
    /// Why a TRAVEL finding is not a dead zone, or nil when it is one. Amounts get no excuse.
    static func travelExcuse(_ problem: String, _ s: ParameterSpec, even: Bool, context: Double?, renderSeconds: Double) -> String? {
        guard !even else { return nil }
        // The span's ends, in travel percent ("flat 40→50 %", or the first 1 %).
        var from = 0, to = 1
        if problem.hasPrefix("flat"), let r = problem.range(of: #"[0-9]+→[0-9]+"#, options: .regularExpression) {
            let parts = problem[r].split(separator: "→").compactMap { Int($0) }
            if parts.count == 2 { from = parts[0]; to = parts[1] }
        } else if !problem.hasPrefix("1 %") { return nil }
        let a = Taper.text(s, s.denormalized(Double(from) / 100), context: context), b = Taper.text(s, s.denormalized(Double(to) / 100), context: context)
        if a == b { return "stepped: the readout stays \(a) across it" }
        if a.hasSuffix("Hz"), let hz = Taper.number(b), hz > 0, 1 / hz > 2 * renderSeconds { return "a rate whose cycle (\(String(format: "%.0f", 1 / hz)) s) is far longer than the \(String(format: "%.2f", renderSeconds)) s test render" }
        if setsATime(s), let x = Taper.number(b), (b.hasSuffix(" ms") || b.hasSuffix("µs")), x <= 12 { return "an envelope segment of 12 ms or less (\(a) … \(b)): shorter than a cycle of most notes" }
        if a.hasSuffix(" ms") || a.hasSuffix(" s") {
            if let ms = Taper.number(a), ms >= renderSeconds * 1000 * 0.5 { return "a time past what the \(String(format: "%.2f", renderSeconds)) s test render can hear" }
        }
        if levelWords.contains(where: { s.label.uppercased().contains($0) }) { return "acts on what crosses a level: little to act on in the test program there" }
        if let x = Taper.number(a), (s.unit == .decibels || a.hasSuffix("dB")), x <= -40 { return "a level near silence (\(a))" }
        return nil
    }
    /// Modulation depths that are even in their own quantity (the module scales the sweep's
    /// milliseconds, octaves or dB in step with the knob, checked in the code): a waveform
    /// difference grows fast at small depths for any modulation, so EVEN's measure reads high.
    static let evenByConstruction: [ParameterID: String] = {
        var m: [ParameterID: String] = [:]
        let ms = "the sweep's delay swing (ms) is in step with the knob; any sweep moves the waveform at once"
        for id: ParameterID in ["ch.depth", "fl.depth", "c1.intensity", "ens.depth", "mc.depth", "ensemble.depth", "flange.depth", "dr.moddepth"] { m[id] = ms }
        m["lf.depth"] = "the sweep's octaves are in step with the knob; any sweep moves the waveform at once"
        m["sweep.depth"] = "the sweep's range is in step with the knob; any sweep moves the waveform at once"
        m["ot.depth"] = "the dip is in step with the knob in dB (100 % = 30 dB, 50 % = 15 dB), as the opto cell's"
        m["tune.amount"] = "the correction in cents is in step with the knob (distance × AMOUNT); any pitch shift moves the waveform at once"
        m["vowel.env"] = "the envelope moves MORPH in step with the knob, up to the last vowel"
        m["halo.moddepth"] = ms
        m["volt.fmDepth"] = "the FM index is in step with the knob (0 … 10); FM's sidebands move the waveform at once and fold back and forth as the index grows"
        m["mangle.envamt"] = "the sweep's octaves (±5) are in step with the knob; any sweep moves the waveform at once"
        return m
    }()
    /// Spans where the circuit itself changes little (checked by ear and in the code), with the
    /// reason; reported, not failed. Amount, depth and mix knobs never get this.
    static let quietByDesign: [ParameterID: String] = [
        "chop.p1.start": "a marker: past the pad's END (12.5 % in the test) the pad holds no chop; the face keeps START before END",
        "chop.p1.end": "a marker: before the pad's START (5 % in the test) the pad holds no chop, and past what the test's notes play of it nothing changes",
        "qs.end": "a marker: it acts only where a note plays up to it, and the 0.2 s test notes reach about half the sample",
        "qs.filterSustain": "with ENV DEPTH at +100 % the envelope's six octaves carry a 2 kHz cutoff to the top of the range (0.45 × the sample rate) from about 60 % sustain: the filter is fully open there",
        "btl.bass": "passive tone stack: its bass pot does little near the top and at the very bottom, as the circuit does",
        "flexi.bass": "passive tone stack: its bass pot does little near the top and at the very bottom, as the circuit does",
        "btl.master": "the power stage is saturated near the top: more MASTER adds little",
        "flexi.master": "the power stage is saturated near the top: more MASTER adds little",
        "amp.gain": "the preamp is saturated near the top: more GAIN adds little",
        "dist.drive": "the op-amp is clipping fully above 75 %: more gain adds little",
        "pre.drive": "a line preamp's clean range: −8 … −2 dB into the tube stays clean (the readout says so)",
        "crush.drive": "+0.5 dB more into the quantiser at 1 %",
        "crush.bits": "each bit halves the noise: the top bits change it 6 dB each, far under the 4-bit swing",
        "dd.bits": "each bit halves the noise: the top bits change it 6 dB each, far under the 4-bit swing",
        "lofi.bits": "each bit halves the noise: the top bits change it 6 dB each, far under the 4-bit swing",
        "cr.early": "early reflections at −24 dB sit under the tail",
        "rr.early": "early reflections at −24 dB sit under the tail",
        "st.early": "early reflections at −12 dB sit under the tail",
        "bandpress.lowt": "a threshold: acts on what crosses it",
        "bandpress.midt": "a threshold: acts on what crosses it",
        "bandpress.hight": "a threshold: acts on what crosses it",
        "brick.gain": "more gain into a fixed ceiling: the limiter holds the peaks",
        "fast.hpf": "filters the detector only (what the compressor listens to)",
        "glue.schpf": "filters the detector only (what the compressor listens to)",
        "ef.cutoff": "the envelope sweep already opens the filter past the program's top there",
        "ap.shape": "between sine and triangle the pan swing barely changes shape",
        "finisher.glue": "a bus compressor from −8 dB: it acts on the peaks that cross it",
        "finisher.gain": "more gain into a fixed ceiling: the limiter holds the peaks",
        "vector.y": "the triangle's mix weighs each corner by its distance: near the top OSC 1 already has almost all of it, and at the bottom edge the dot is level with OSCs 2 and 3",
        "vector.cut1": "a low-pass above the chord's harmonics: the top of its range opens past what the notes have there",
        "vector.fEnv": "the envelope pushes the cutoff past the top of its range there, where it stops",
        "spectra.fEnv": "the envelope pushes the cutoff past the top of its range there, where it stops",
        "vault.fEnv": "the envelope pushes the cutoff past the top of its range there, where it stops",
        "ms26.52": "the envelope pushes the cutoff past the top of its range there, where it stops",
        "ms26.85": "the cord pushes the resonance to its top there, where it stops",
        "ms26.87": "the cord pushes the amp to full there, where it stops",
        "consolee.22": "BROWN's EQ stops at ±15 dB: the knob's outer 3 dB at each end act only in BLACK (open question in docs/KNOB_TAPER.md)",
        "consolee.25": "BROWN's EQ stops at ±15 dB: the knob's outer 3 dB at each end act only in BLACK (open question in docs/KNOB_TAPER.md)",
        "consolee.28": "BROWN's EQ stops at ±15 dB: the knob's outer 3 dB at each end act only in BLACK (open question in docs/KNOB_TAPER.md)",
        "consolee.31": "BROWN's EQ stops at ±15 dB: the knob's outer 3 dB at each end act only in BLACK (open question in docs/KNOB_TAPER.md)",
        "redclip.18": "BROIL's soft curve bends with the square of the amount, so the first per cent is all but straight (open question in docs/KNOB_TAPER.md)",
        "ms26.84": "a negative depth pulls the high-pass resonance below zero, where it stops: in the patch it sits at the bottom",
        "ms26.86": "a negative depth pulls the filter drive below zero, where it stops: in the patch it sits at the bottom",
        "ms26.90": "ENV 2 TRIG fires on a rising cord: a negative depth never crosses the trigger level",
        "spectra.morph": "MORPH ENV adds to MORPH: near the top the sum passes B, where it stops",
        "spectra.perfX": "PERFORM X adds −50 … +50 % to MORPH (30 %): its bottom pushes the morph past A, where it stops",
        "spectra.perfY": "PERFORM Y moves the cutoff ±2 octaves: at the top it opens past what the notes have there",
        "vector.amt3": "the filter envelope pushes its target past the end of its range there, where it stops",
        "grand.sustain": "past about 160 % the strings ring longer than the 0.125 s test notes, which are damped before the difference shows",
        "kitroom.decay6": "a ring longer than the 0.23 s between the test's hits there: the next hit comes before the difference shows",
        "kitroom.decay10": "a ring longer than the 0.23 s between the test's hits there: the next hit comes before the difference shows",
        "kitroom.decay12": "a ring longer than the 0.23 s between the test's hits there: the next hit comes before the difference shows",
        "kitroom.decay13": "a ring longer than the 0.23 s between the test's hits there: the next hit comes before the difference shows",
        "pulse.decay7": "a ring longer than the 0.23 s between the test's hits there: the next hit comes before the difference shows",
        "pulse.decay9": "a ring longer than the 0.23 s between the test's hits there: the next hit comes before the difference shows",
        "kitroom.drive": "with every piece struck at once (the test) the kit is clipping hard by the middle: more DRIVE adds little",
        "pulse.snap4": "SNAP adds the clap's click only past 40 % (kept so old songs sound the same; open question)",
        "pulse.snap10": "SNAP adds the cowbell's stick click only past 40 % (kept so old songs sound the same; open question)",
        "grain.reverse": "the share of grains played backwards: the test hears about a dozen grains, so a 10 % span can add none",
        "vault.reso": "the filter's resonance starts to peak above 10 %; below that it only shapes the corner",
        "subline.tone": "the sub's sine has almost nothing above the tone filter at its dark end",
        "subline.sustain": "past about 200 % the ring outlasts the 0.125 s test notes, which are released before the difference shows",
        "volt.tableEnv": "bipolar: below about −15 % the envelope pushes the table position past its first frame, where it stops",
        "volt.cutoff": "a low-pass above the chord's harmonics: the top of its range opens past what the notes have there",
        "volt.fmEnv": "bipolar: below −20 % the envelope pulls the FM index under zero, where FM stops (no negative index)",
    ]
    static let amountWords = ["MIX", "BLEND", "WET", "DEPTH", "AMOUNT", "INTENSITY"]
    /// A bipolar control (−100 … +100 %) is not an amount from its bottom end: its zero is the
    /// middle, so EVEN does not apply (TRAVEL still does).
    static func isAmount(_ s: ParameterSpec) -> Bool {
        s.minimum >= 0 && s.formatted(s.defaultValue).hasSuffix("%") && amountWords.contains { s.label.uppercased().contains($0) }
    }
}
