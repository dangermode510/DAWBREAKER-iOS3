import Foundation
// Every stock plug-in (Engine/Kit): each continuous knob audited by Taper (READOUT, TRAVEL, EVEN,
// RESPONSE) on the real DSP through the real host (KitEffectProcessor / KitSynthHost and their
// mailbox, so the glide is the one the app runs), 256-frame blocks. Effects play the program
// material; instruments a four-note chord struck every 0.23 s (drum kits: every piece at once, as often).
// PITCHLINE is left out here (its own engine, its own thread of work).
// KT_ONLY=NAME[,NAME…] for some plug-ins, KT_SKIP=travel|response to leave a part out.
let env = ProcessInfo.processInfo.environment
// Every noise source starts from the same seed, so two renders of one setting are identical.
AudioRandom.fixedSeed = 1
let onlyParam = env["KT_PARAM"]
let only = env["KT_ONLY"].map { $0.split(separator: ",").map(String.init) }, skipPart = env["KT_SKIP"] ?? ""

/// One stock plug-in as the audit drives it.
struct Rig {
    let name: String
    let index: KitIndex
    let effect: (() -> KitEffectDSP)?
    let synth: (() -> KitSynthDSP)?
    let pitched: Bool
    /// Values set before the audit, and which knobs it audits.
    var preset: [String: Double] = [:]
    var audits: (ParameterSpec) -> Bool = { _ in true }

    var defaults: [Double] {
        var d = index.defaults
        for (id, v) in preset { d[index[id]] = v }
        return d
    }
}

let rigs: [Rig] = KitSelfTest.allEffects.filter { !$0.0.hasPrefix("PITCHLINE") }.flatMap { e -> [Rig] in
    let rig = Rig(name: e.0, index: e.2, effect: e.1, synth: nil, pitched: false)
    guard e.0 == "FINISHER" else { return [rig] }
    return finisherRigs(rig)
} + KitInstrumentList.all.map { Rig(name: $0.0, index: $0.2, effect: nil, synth: $0.1, pitched: $0.3 != nil) }

/// FINISHER as two rigs. FINISHER: ASSIST, MAXIMIZER and IN / OUT at the defaults (TARGET LUFS
/// only steers TARGET LOCK's ride, which starts after a second of sound, longer than the render:
/// tools/finisher measures it). FINISHER MODULES: the DYNAMICS, EXCITER and IMAGER knobs with
/// all three on and working in every band (each band compressing and limiting, excited, wider,
/// STEREOIZE on),
/// as a knob there only acts with its module on and, for a ratio or knee, its band crossing the
/// threshold.
func finisherRigs(_ rig: Rig) -> [Rig] {
    func module(_ s: ParameterSpec) -> Bool { [".dyn.", ".exc.", ".img."].contains { s.id.rawValue.contains($0) } }
    var main = rig
    main.audits = { !module($0) && $0.id.rawValue != "finisher.lufs" }
    var modules = Rig(name: "FINISHER MODULES", index: rig.index, effect: rig.effect, synth: nil, pitched: false)
    modules.preset = ["finisher.dyn.on": 1, "finisher.exc.on": 1, "finisher.img.on": 1, "finisher.img.st.on": 1]
    for b in 1...4 {
        modules.preset["finisher.dyn.cthr\(b)"] = -36; modules.preset["finisher.dyn.lthr\(b)"] = -24
        modules.preset["finisher.img.width\(b)"] = 150
    }
    // LINK BANDS only moves the face's WIDTH knobs together: no sound of its own to audit.
    modules.audits = { module($0) && $0.id.rawValue != "finisher.img.link" }
    return [main, modules]
}

/// Plug-ins whose curve is designed on the main thread and handed over (the app does it when a
/// knob moves; here it is handed with the value).
let designs: [String: (KitEffectDSP, [Double]) -> Void] = [
    "TRUEPHASE EQ": { dsp, v in dsp.take(TruePhaseEQ.kernel(v, sampleRate: Taper.rate)) },
]

/// The notes an instrument plays over the render, by block: (offset in block, status, key, velocity).
func notes(_ rig: Rig) -> [Int: [AUv3Unit.MIDIEventBytes]] {
    var out: [Int: [AUv3Unit.MIDIEventBytes]] = [:]
    func add(_ frame: Int, _ status: UInt8, _ key: Int, _ vel: Int) {
        out[frame / Taper.frames, default: []].append(.init(sampleOffset: Int32(frame % Taper.frames), length: 3, b0: status, b1: UInt8(key), b2: UInt8(vel)))
    }
    if rig.pitched {
        // Struck every 0.23 s (on C, then F: a glide has somewhere to go) and held 0.125 s, so
        // attack, decay, sustain and release all sound inside the measured part of the render,
        // and no note starts or ends within 45 ms of the knob's jump (Taper.jumpFrame).
        var f = 0, strike = 0
        while f < Taper.count {
            for key in [48, 55, 60, 64].map({ $0 + (strike % 2) * 5 }) { add(f, 0x90, key, 100); if f + 6000 < Taper.count { add(f + 6000, 0x80, key, 0) } }
            f += 11_000; strike += 1
        }
    } else {
        // Every piece (notes 36 … 59) struck together every 1/8 at 120 BPM, so each piece's knobs
        // sound inside the measured part of the render; none within 45 ms of the jump.
        var f = 0
        while f < Taper.count {
            for key in 36...59 { add(f, 0x90, key, 110); add(f + 2400, 0x80, key, 0) }
            f += 11_000
        }
    }
    for k in out.keys { out[k]!.sort { $0.sampleOffset < $1.sampleOffset } }
    return out
}

func render(_ rig: Rig, _ base: [Double], _ set: (Int, Double)?, _ input: ([Float], [Float]), jump: (Int, Double)? = nil, instant: Bool = false) -> ([Float], [Float]) {
    var values = base
    if let (i, v) = set { values[i] = v }
    let mailbox = KitMailbox(values: values)
    var l = input.0, r = input.1
    let fl = UnsafeMutablePointer<Float>.allocate(capacity: Taper.frames), fr = UnsafeMutablePointer<Float>.allocate(capacity: Taper.frames)
    let ev = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 64)
    defer { fl.deallocate(); fr.deallocate(); ev.deallocate() }
    let fx = rig.effect.map { KitEffectProcessor(typeID: rig.name, index: rig.index, dsp: $0(), mailbox: mailbox) }
    let synth = rig.synth.map { KitSynthHost(index: rig.index, dsp: $0(), mailbox: mailbox) }
    let clock = HostClockBox()
    clock.sampleRate = Taper.rate
    fx?.prepare(sampleRate: Taper.rate, maximumFrames: Taper.frames)
    let design = fx.flatMap { f in designs[rig.name].map { d in { (v: [Double]) in d(f.dsp, v) } } }
    design?(values)
    fx?.reset()
    synth?.prepare(sampleRate: Taper.rate, maximumFrames: Taper.frames, clock: clock)
    let played = synth == nil ? [:] : notes(rig)
    var i = 0
    while i < l.count {
        if let (k, v) = jump, i == Taper.jumpFrame {
            values[k] = v
            mailbox.publish(values)
            design?(values)
            if instant { _ = mailbox.pull { _ in }; mailbox.skipGlide() }
        }
        let n = min(Taper.frames, l.count - i)
        for k in 0..<n { fl[k] = l[i + k]; fr[k] = r[i + k] }
        if let fx { fx.process(StereoBlock(left: fl, right: fr, frames: n)) }
        if let synth {
            let e = played[i / Taper.frames] ?? []
            for (k, m) in e.enumerated() { ev[k] = m }
            synth.render(StereoBlock(left: fl, right: fr, frames: n), midi: ev, midiCount: e.count)
        }
        for k in 0..<n { l[i + k] = fl[k]; r[i + k] = fr[k] }
        i += n
    }
    return (l, r)
}

/// The settings a knob is heard in: the defaults, or (when the knob does nothing there: its band
/// or section is switched off, its source is another mode) the first single switch or step change
/// that brings it in, trying the switches that share its number or name first. Returns the base
/// values and what was changed, for the report.
func context(_ rig: Rig, _ pi: Int) -> ([Double], String?) {
    let s = rig.index.params[pi].spec
    func heard(_ base: [Double]) -> Bool {
        let a = render(rig, base, (pi, s.minimum), Taper.music), b = render(rig, base, (pi, s.maximum), Taper.music)
        return KD.db(Taper.power(b, minus: a) / max(Taper.power(a), 1e-12)) > -60
    }
    let defaults = rig.defaults
    if heard(defaults) { return (defaults, nil) }
    let id = s.id.rawValue
    let digits = String(id.reversed().prefix { $0.isNumber }.reversed())
    let stem = id.split(separator: ".").last.map { String($0.prefix { !$0.isNumber }).lowercased() } ?? ""
    func related(_ j: Int) -> Int {
        let o = rig.index.params[j].spec.id.rawValue
        if !digits.isEmpty && o.hasSuffix(digits) { return 0 }
        if stem.count > 1 && o.lowercased().contains(String(stem.prefix(3))) { return 1 }
        return 2
    }
    let switches = rig.index.params.indices.filter { $0 != pi && rig.index.params[$0].spec.isSwitch }.sorted { related($0) < related($1) }
    for j in switches {
        let o = rig.index.params[j].spec
        let options = o.unit == .toggle ? [defaults[j] >= 0.5 ? 0.0 : 1.0]
            : (Array(stride(from: o.minimum, through: min(o.maximum, o.minimum + 7), by: 1)) + [o.maximum]).filter { $0 != defaults[j] }
        for v in options {
            var b = defaults
            b[j] = v
            if heard(b) { return (b, "\(o.label) \(o.formatted(v))") }
        }
    }
    // A band's frequency or Q does nothing at 0 dB of gain: another knob at its ends, its own
    // band's first (with its band's switch flipped too).
    let knobs = rig.index.params.indices.filter { $0 != pi && !rig.index.params[$0].spec.isSwitch }.sorted { related($0) < related($1) }
    for j in knobs {
        let o = rig.index.params[j].spec
        for v in [o.maximum, o.minimum] where v != defaults[j] {
            var b = defaults
            b[j] = v
            if heard(b) { return (b, "\(o.label) \(o.formatted(v))") }
            for k in switches where related(k) == 0 && rig.index.params[k].spec.unit == .toggle {
                b[k] = defaults[k] >= 0.5 ? 0 : 1
                if heard(b) { return (b, "\(o.label) \(o.formatted(v)), \(rig.index.params[k].spec.label) \(rig.index.params[k].spec.formatted(b[k]))") }
                b[k] = defaults[k]
            }
        }
    }
    return (defaults, nil)
}

// Shard only the rig inventory, never the readout/travel/response assertions.
// With no explicit environment this remains the original complete standalone audit.
let shardCount = env["KT_SHARD_COUNT"].map { Int($0) ?? 0 } ?? 1
let shardIndex = env["KT_SHARD_INDEX"].map { Int($0) ?? -1 } ?? 0
if shardCount < 1 || shardCount > rigs.count || shardIndex < 0 || shardIndex >= shardCount ||
   (shardCount > 1 && (only != nil || onlyParam != nil || !skipPart.isEmpty)) {
    print("Invalid full kits shard selection or incompatible partial-control filter")
    exit(2)
}
let allRigIndices = Array(rigs.indices)
let partitions = (0..<shardCount).map { shard in allRigIndices.filter { $0 % shardCount == shard } }
if partitions.flatMap({ $0 }).sorted() != allRigIndices || partitions.contains(where: { $0.isEmpty }) {
    print("Kits shard partition must cover every rig exactly once")
    exit(2)
}
let selectedRigIndices = partitions[shardIndex].filter { only == nil || only!.contains(rigs[$0].name) }
let selectedRigs = selectedRigIndices.map { rigs[$0] }
let expectedKnobs = selectedRigs.reduce(0) { count, rig in
    count + rig.index.params.filter { p in
        !p.spec.isSwitch && rig.audits(p.spec) && (onlyParam == nil || p.spec.id.rawValue == onlyParam!)
    }.count
}
print("KITS SHARD \(shardIndex)/\(shardCount): \(selectedRigs.count)/\(rigs.count) rigs, expected \(expectedKnobs) knobs, rig indices \(selectedRigIndices)")
var failed: [String] = []
var audited = 0, notesCount = 0
for rig in selectedRigs {
    print("== \(rig.name)")
    for (pi, p) in rig.index.params.enumerated() where !p.spec.isSwitch && rig.audits(p.spec) && (onlyParam == nil || p.spec.id.rawValue == onlyParam!) {
        let s = p.spec
        audited += 1
        var problems: [String] = []
        // The readout, alone and with the control it depends on at each of its settings.
        let ctxIndex = ParameterDisplay.context(of: s.id).flatMap { rig.index.lookup($0.rawValue) }
        let ctxSpec = ctxIndex.map { rig.index.params[$0].spec }
        // TAPGRID's tap times read SYNC and GRID together: free (0) and every grid (1 … 9).
        let combined = ctxSpec == nil && ParameterDisplay.contextValue(of: s.id, { _ in 0 }) != nil
        let contexts: [Double?] = combined ? (0...TapGridTiming.grids.count).map { Optional(Double($0)) }
            : ctxSpec.map { c in c.isSwitch ? stride(from: c.minimum, through: c.maximum, by: 1).map { Optional($0) }
                                            : [c.minimum, c.defaultValue, c.maximum].map { Optional($0) } } ?? [nil]
        for c in contexts { problems += Taper.readout(s, context: c).map { c == nil ? $0 : "\($0) (context \(ctxSpec?.formatted(c!) ?? String(c!)))" } }
        var line = "  reads " + [0.0, 0.5, 1.0].map { s.formatted(s.denormalized($0)) }.joined(separator: " | ")
        let even = KnobClass.isAmount(s)
        let (base, with) = context(rig, pi)
        let ctxNow = ParameterDisplay.contextValue(of: s.id) { base[rig.index[$0.rawValue]] }
        if let with { line += "  (with \(with))" }
        if !skipPart.contains("travel") {
            let sw = Taper.sweep(even: even) { u in render(rig, base, (pi, s.denormalized(u)), Taper.music) }
            if sw.silent { line += "  travel n/a (no change on the program at the other defaults)" } else {
                line += "  moved " + sw.line
                for q in sw.problems {
                    if let why = KnobClass.travelExcuse(q, s, even: even, context: ctxNow, renderSeconds: rig.synth == nil ? Double(Taper.count) / Taper.rate : 0.25) { line += " (\(q): \(why))"; notesCount += 1; continue }
                    if let why = KnobClass.evenByConstruction[s.id], q.hasPrefix("uneven") || q.hasPrefix("dead low") || q.hasPrefix("falls back") { line += " (\(q): \(why))"; notesCount += 1; continue }
                    if !even, let why = KnobClass.quietByDesign[s.id], q.hasPrefix("flat") || q.hasPrefix("1 %") { line += " (\(q): \(why))"; notesCount += 1; continue }
                    problems.append(q)
                }
            }
        }
        if !skipPart.contains("response") {
            var rs = Taper.response { a, b, instant, input in
                render(rig, base, (pi, s.denormalized(a)), input, jump: b.map { (pi, s.denormalized($0)) }, instant: instant)
            }
            line += rs.ms.map { String(format: "  response %.1f ms", $0) } ?? "  response n/a (keeps memory)"
            if rs.clickDB > -100 { line += String(format: " click %+.0f dB", rs.clickDB) }
            if let why = KnobClass.glideByDesign[s.id], !rs.problems.isEmpty { line += " (glide by design: \(why))"; rs.problems.removeAll() }
            for q in rs.problems {
                if q.hasPrefix("slow") && KnobClass.setsATime(s) { line += " (sets a time)"; continue }
                if q.hasPrefix("slow") && rig.synth != nil && KnobClass.setsAPitch(s) { line += " (sets a pitch: heard at once; the oscillators' phase keeps the move until the next note)"; continue }
                if q.hasPrefix("slow"), let why = KnobClass.settlesByDesign[s.id] { line += " (settles: \(why))"; continue }
                if let why = KnobClass.clickByDesign[s.id] { line += " (by design: \(why))"; continue }
                problems.append(q)
            }
        }
        print("  \(problems.isEmpty ? "ok  " : "FAIL") \(s.label) [\(s.id.rawValue)]\(even ? " (amount)" : "")\(line)")
        for q in problems { print("         \(q)") }
        if !problems.isEmpty { failed.append("\(rig.name) \(s.label) [\(s.id.rawValue)]") }
    }
}
if audited != expectedKnobs || (shardCount > 1 && audited == 0) { failed.append("Kits shard control count differs from its exact inventory") }
print("R KNOB TAPER (stock plug-ins): \(audited) knobs, \(failed.count) failing, \(notesCount) notes\(failed.isEmpty ? ": pass" : "")")
if !failed.isEmpty { exit(1) }
