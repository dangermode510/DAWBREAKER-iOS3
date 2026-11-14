import Foundation
// MS26: each continuous panel knob audited by Taper (READOUT, TRAVEL, EVEN, RESPONSE) on the real
// voice bank in POLY, rendered as AudioEngineHost.renderFrames runs it (256-frame blocks; a knob
// reaches the voices at the next block, as from the panel, MIDI or the host's automation). The
// readout is the panel's own (`MS26Stock.text` → `MS26ValueText`), the travel the host's
// (`MS26Stock.parameterSpec`, the panel's law). A four-note chord is struck every 0.23 s.
// A MOD AMOUNT knob is heard only with a cord in its jack: it is judged in the first factory patch
// that has one. KT_ONLY=ID[,ID…] (panel ids, e.g. lpfCutoff) for some knobs, KT_SKIP=travel|response.
let env = ProcessInfo.processInfo.environment
let only = env["KT_ONLY"].map { $0.split(separator: ",").map(String.init) }, skipPart = env["KT_SKIP"] ?? ""

/// A patch as the engine installs it (AudioEngineHost.applyPresetValues / renderFrames).
struct MS26Patch {
    var values: [Float]
    var routing: PanelRouting
    let flags: PanelRoutingFlags
    let espNeeded: Bool
    init(_ raw: [Float], _ rawCables: [PanelCable]) {
        let cables = PanelCable.sanitized(rawCables)
        values = PanelPresetMigration.clampedToSafeRanges(PanelPresetMigration.values(raw, cables: cables))
        MS26ModAmount.copyCableAmounts(cables, into: &values)
        routing = PanelRouting(cables)
        flags = PanelRoutingFlags(routing)
        _ = routing.applyModAmounts(values)
        espNeeded = values[MS26ParamID.followGateOn.rawValue] > 0.5 || flags.espPatched || values[MS26ParamID.extLevel.rawValue] > 0.0001
    }
}

/// The INIT patch, as tools/cpu/check.sh builds it.
let initValues: [Float] = {
    var v = [Float](repeating: 0, count: MS26ParamID.totalParameterCount)
    for spec in PanelLayout.shared.knobs where v.indices.contains(spec.parameter) { v[spec.parameter] = Float(spec.defaultValue) }
    v[MS26ParamID.masterVolume.rawValue] = 1
    v[MS26ParamID.vco2PulseWidth.rawValue] = 0.5
    v[MS26ParamID.mgShape.rawValue] = 0.5
    v[MS26ParamID.espLow.rawValue] = 50
    MS26ParamDefaults.applyFaceplateDefaults(to: &v)
    v[MS26ParamID.soundEngineRevision.rawValue] = MS26ParamDefaults.currentSoundEngineRevision
    v[MS26ParamID.pwShapesAllWaves.rawValue] = 1
    return v
}()
let factory = MS26FactoryBank.makeAll()

let lb = UnsafeMutablePointer<Double>.allocate(capacity: Taper.frames), rb = UnsafeMutablePointer<Double>.allocate(capacity: Taper.frames)
let chord: [UInt8] = [48, 55, 60, 64]

/// The output with `base` (and `set`), jumping one knob at `Taper.jumpFrame`; `instant`: every
/// smoothed value jumps there too (the reference).
func render(_ base: MS26Patch, _ set: (Int, Float)?, jump: (Int, Float)? = nil, instant: Bool = false) -> ([Float], [Float]) {
    var p = base
    if let (i, v) = set { p.values[i] = v; _ = p.routing.applyModAmounts(p.values) }
    let play = MS26PlayState()
    play.reset(polyphonic: true)
    play.change { $0.sampleRate = Taper.rate }
    let bank = MS26VoiceBank(maxFrames: Taper.frames)
    var outL = [Float](repeating: 0, count: Taper.count), outR = outL
    var i = 0, block = 0
    let strike = 43, hold = 24          // blocks: struck every 0.23 s, held 0.13 s; none near the jump
    var changed = true
    while i < Taper.count {
        if block % strike == 0 { for n in chord { _ = play.press(n &+ UInt8((block / strike) % 2 * 5), velocity: 100) } }
        if block % strike == hold { for n in chord { _ = play.release(n &+ UInt8((block / strike) % 2 * 5)) } }
        var routingChanged = changed
        if let (k, v) = jump, i == Taper.jumpFrame {
            p.values[k] = v
            routingChanged = p.routing.applyModAmounts(p.values) || routingChanged
            changed = true
        }
        let n = min(Taper.frames, Taper.count - i)
        for k in 0..<n { lb[k] = 0; rb[k] = 0 }
        bank.follow(play, parameters: p.values, routing: p.routing, flags: p.flags, espNeeded: p.espNeeded)
        if bank.needsRendering(initialGainOn: p.values[MS26ParamID.initialGain.rawValue] > 0.0001, flags: p.flags) {
            bank.prepareVoices(parameters: changed ? p.values : nil, routing: routingChanged ? p.routing : nil, flags: p.flags, espNeeded: p.espNeeded)
            if instant && jump != nil && i == Taper.jumpFrame { bank.skipGlide() }
            bank.render(start: 0, end: n, panPatched: p.flags.panPatched, left: lb, right: rb)
        } else if changed || routingChanged {
            bank.prepareIdle(parameters: changed ? p.values : nil, routing: routingChanged ? p.routing : nil, flags: p.flags, espNeeded: p.espNeeded)
        }
        changed = false
        for k in 0..<n { outL[i + k] = Float(lb[k]); outR[i + k] = Float(rb[k]) }
        i += n; block += 1
    }
    return (outL, outR)
}

/// The patch a knob is heard in: INIT; a SUSTAIN with its envelope's DECAY at 10 ms (so the
/// 0.13 s notes reach it); otherwise (a MOD AMOUNT knob, an LFO or envelope 2 that only a cord
/// brings in, GLIDE) the first factory patch where the knob changes the sound, MOD AMOUNT knobs
/// only in patches with a cord in their jack.
func context(_ k: PanelKnobSpec) -> (MS26Patch, String?) {
    var start = initValues
    if k.id == "env1Sustain" { start[MS26ParamID.eg1Decay.rawValue] = 0.01 }
    if k.id == "env2Sustain" { start[MS26ParamID.eg2Decay.rawValue] = 0.01 }
    let initPatch = MS26Patch(start, [])
    let lo = Float(k.minimum), hi = Float(k.maximum)
    func heard(_ p: MS26Patch) -> Bool {
        let a = render(p, (k.parameter, lo)), b = render(p, (k.parameter, hi))
        return KD.db(Taper.power(b, minus: a) / max(Taper.power(a), 1e-12)) > -60
    }
    let jack = MS26ModAmount.destination(ofParameter: k.parameter)
    if jack == nil && heard(initPatch) { return (initPatch, k.id.hasSuffix("Sustain") ? "DECAY 10 ms" : nil) }
    for f in factory {
        let cables = f.cables ?? []
        if let jack, !cables.contains(where: { $0.input == jack }) { continue }
        var values = f.values
        if k.id == "env1Sustain" { values[MS26ParamID.eg1Decay.rawValue] = 0.01 }
        if k.id == "env2Sustain" { values[MS26ParamID.eg2Decay.rawValue] = 0.01 }
        let p = MS26Patch(values, cables)
        if heard(p) { return (p, "patch \(f.name)") }
    }
    return (initPatch, nil)
}

// The panel's own readout, with SYNC (the context of LFO RATE) on or off.
Taper.face = { s, v, ctx in
    guard let i = Int(s.id.rawValue.dropFirst("ms26.".count)), let k = PanelLayout.shared.knobs.first(where: { $0.parameter == i }) else { return s.formatted(v) }
    return MS26Stock.text(k, Float(v), lfoSynced: (ctx ?? 0) > 0.5)
}

var failed: [String] = []
var audited = 0, notesCount = 0
print("== MS26")
for k in PanelLayout.shared.knobs where k.values == nil && (only == nil || only!.contains(k.id)) {
    let s = MS26Stock.parameterSpec(k)
    audited += 1
    var problems: [String] = []
    let contexts: [Double?] = k.id == "modRate" ? [0, 1] : [nil]
    for c in contexts { problems += Taper.readout(s, context: c).map { c == nil ? $0 : "\($0) (SYNC \(c! > 0.5 ? "ON" : "OFF"))" } }
    var line = "  reads " + [0.0, 0.5, 1.0].map { Taper.text(s, s.denormalized($0), context: nil) }.joined(separator: " | ")
    let even = KnobClass.isAmount(s)
    let (base, with) = context(k)
    if let with { line += "  (in \(with))" }
    let at = { (u: Double) in Float(s.denormalized(u)) }
    if !skipPart.contains("travel") {
        let sw = Taper.sweep(even: even) { u in render(base, (k.parameter, at(u))) }
        if sw.silent { line += "  travel n/a (heard only with outside audio in, or in no factory patch)" } else {
            line += "  moved " + sw.line
            for q in sw.problems {
                if let why = KnobClass.travelExcuse(q, s, even: even, context: nil, renderSeconds: 0.25) { line += " (\(q): \(why))"; notesCount += 1; continue }
                if let why = KnobClass.evenByConstruction[s.id], q.hasPrefix("uneven") || q.hasPrefix("dead low") || q.hasPrefix("falls back") { line += " (\(q): \(why))"; notesCount += 1; continue }
                if !even, let why = KnobClass.quietByDesign[s.id], q.hasPrefix("flat") || q.hasPrefix("1 %") { line += " (\(q): \(why))"; notesCount += 1; continue }
                problems.append(q)
            }
        }
    }
    if !skipPart.contains("response") {
        var rs = Taper.response { a, b, instant, _ in
            render(base, (k.parameter, at(a)), jump: b.map { (k.parameter, at($0)) }, instant: instant)
        }
        line += rs.ms.map { String(format: "  response %.1f ms", $0) } ?? "  response n/a (keeps memory)"
        if rs.clickDB > -100 { line += String(format: " click %+.0f dB", rs.clickDB) }
        if let why = KnobClass.glideByDesign[s.id], !rs.problems.isEmpty { line += " (glide by design: \(why))"; rs.problems.removeAll() }
        for q in rs.problems {
            if q.hasPrefix("slow") && KnobClass.setsATime(s) { line += " (sets a time)"; continue }
            if q.hasPrefix("slow") && KnobClass.setsAPitch(s) { line += " (sets a pitch: heard at once; the oscillators' phase keeps the move until the next note)"; continue }
            if q.hasPrefix("slow"), let why = KnobClass.settlesByDesign[s.id] { line += " (settles: \(why))"; continue }
            if let why = KnobClass.clickByDesign[s.id] { line += " (by design: \(why))"; continue }
            problems.append(q)
        }
    }
    print("  \(problems.isEmpty ? "ok  " : "FAIL") \(s.label) [\(k.id)]\(even ? " (amount)" : "")\(line)")
    for q in problems { print("         \(q)") }
    if !problems.isEmpty { failed.append("MS26 \(s.label) [\(k.id)]") }
}
print("R KNOB TAPER (MS26): \(audited) knobs, \(failed.count) failing, \(notesCount) notes\(failed.isEmpty ? ": pass" : "")")
if !failed.isEmpty { exit(1) }
